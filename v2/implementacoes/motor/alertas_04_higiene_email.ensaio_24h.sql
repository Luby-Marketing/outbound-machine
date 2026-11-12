-- 4.3 de prd-alertas-acionaveis: ensaio de ob_email_higiene_tick nas últimas 24 h × uma consulta independente.
-- A consulta independente não usa nenhuma função da 4.0 nem ob_bounce_categoria: refaz a regra de domínio morto
-- (Transient + expiração + DNS/conexão, sem 5.4.3xx, fora MailboxFull/ContentRejected), as exceções do RF-13 e a
-- ordem por evento direto sobre email_events/ob_suppression/ob_dominios_publicos/ob_alert_log. Só leitura.
-- 1ª rodada, 06/11 ~13:23 UTC, regra antes do review (sem região): "iguais": true — 24 eventos, 5 domínios
-- (atriawealth.com, hma.com, sonera.io, tantiv4.com, vastly.is), 4 repetidos, 3 endereços por entrega recente
-- (conceptcompany.com, mt.gov), 12 outros bounces, 0 reclamações.
-- Depois do review (A1/M1) a consulta independente ganhou o grupo revisado e a região: domínio inteiro só com bounce de
-- domínio morto pela us-east-1 (caixa nearsmarter.com) nos 90 dias. Resultado da 2ª rodada no 4_task.md.
with par as (
  select date_trunc('minute', now()) - interval '1 minute' as ate,
         date_trunc('minute', now()) - interval '1 minute' - interval '24 hours' as de
), tick as (
  select public.ob_email_higiene_tick(true, par.de, par.ate) as j from par
), ev as (
  select e.id, e.created_at, e.event_type,
         nullif(lower(btrim(coalesce(substring(e.email_to from '<([^<>]+)>'), e.email_to))), '') as addr,
         coalesce(e.payload #> '{data,bounce}', e.payload -> 'bounce') as bb
    from email_events e, par
   where e.event_type in ('email.bounced', 'email.complained') and e.created_at >= par.de and e.created_at < par.ate
), ev2 as (
  select ev.*,
         case when position('@' in coalesce(ev.addr, '')) > 0 then split_part(ev.addr, '@', 2) end as dom,
         case jsonb_typeof(ev.bb -> 'diagnosticCode')
           when 'array' then (select string_agg(v, ' ') from jsonb_array_elements_text(ev.bb -> 'diagnosticCode') v)
           else ev.bb ->> 'diagnosticCode' end as diag
    from ev
), ev90 as materialized (
  -- bounces de domínio morto pela us-east-1 nos 90 dias até o fim da janela (região pela caixa: nearsmarter.com)
  select distinct x.dom
    from email_events e
    join email_outbox o on o.resend_email_id = e.provider_message_id
    join email_senders s on s.id = o.sender_id and lower(s.from_email) like '%@nearsmarter.com'
    cross join par
    cross join lateral (
      select split_part(lower(btrim(coalesce(substring(e.email_to from '<([^<>]+)>'), e.email_to))), '@', 2) as dom,
             coalesce(e.payload #> '{data,bounce}', e.payload -> 'bounce') as bb) x
    cross join lateral (
      select case jsonb_typeof(x.bb -> 'diagnosticCode')
               when 'array' then (select string_agg(v, ' ') from jsonb_array_elements_text(x.bb -> 'diagnosticCode') v)
               else x.bb ->> 'diagnosticCode' end as diag) d
   where e.event_type = 'email.bounced' and e.created_at >= par.ate - interval '90 days' and e.created_at < par.ate
     and lower(x.bb ->> 'type') = 'transient'
     and lower(coalesce(x.bb ->> 'subType', '')) not in ('mailboxfull', 'contentrejected')
     and d.diag ~* '(message expired|unable to deliver in|exceeded max time)'
     and d.diag !~ '(^|[^0-9.])5\.4\.3[0-9]{2}'
     and d.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|failed to establish connection|cannot connect|could not connect|unable to connect|connection timed out|connection refused|no route to|could not find a mail server)'
), morto as (
  select ev2.*,
         exists (select 1 from ob_suppression s where s.type = 'domain' and s.value = ev2.dom) as pre_dom,
         exists (select 1 from ob_suppression s where s.type = 'email' and s.value = ev2.addr) as pre_end,
         case when exists (select 1 from ob_dominios_publicos p where p.dominio = ev2.dom and p.grupo = 'luby') then 'dominio_luby'
              when exists (select 1 from ob_dominios_publicos p where p.dominio = ev2.dom and p.grupo = 'revisado') then 'revisado_manual'
              when exists (select 1 from ob_dominios_publicos p where p.dominio = ev2.dom) then 'provedor_publico'
              when exists (select 1 from email_events d, par
                            where d.event_type = 'email.delivered' and d.created_at >= ev2.created_at - interval '30 days'
                              and d.created_at < par.ate and lower(d.email_to) like '%@' || ev2.dom || '%'
                              and split_part(lower(btrim(coalesce(substring(d.email_to from '<([^<>]+)>'), d.email_to))), '@', 2) = ev2.dom)
                then 'entrega_recente'
              -- review A1: domínio inteiro só se algum bounce de domínio morto dele saiu pela us-east-1 (90 dias)
              when not exists (select 1 from ev90 u where u.dom = ev2.dom) then 'so_regiao_sa' end as exc
    from ev2
   where ev2.event_type = 'email.bounced'
     and lower(ev2.bb ->> 'type') = 'transient'
     and lower(coalesce(ev2.bb ->> 'subType', '')) not in ('mailboxfull', 'contentrejected')
     and ev2.diag ~* '(message expired|unable to deliver in|exceeded max time)'
     and ev2.diag !~ '(^|[^0-9.])5\.4\.3[0-9]{2}'
     and ev2.diag ~* '(lookup dns|dns lookup|dns query failed|nxdomain|host not found|failed to establish connection|cannot connect|could not connect|unable to connect|connection timed out|connection refused|no route to|could not find a mail server)'
), m2 as (
  select morto.*,
         min(case when exc is null and not pre_dom then created_at end) over (partition by dom) as t_supr
    from morto where dom is not null
), m3 as (
  select m2.*,
         case when pre_dom or (t_supr is not null and created_at > t_supr) then 'dominio_ja'
              when exc is null and created_at = t_supr then 'suprimir_dominio'
              else 'endereco' end as acao
    from m2
), m4 as (
  select m3.*,
         case when acao = 'endereco' and not pre_end
                   and row_number() over (partition by addr, acao order by created_at, id) = 1 then 'novo' end as end_novo
    from m3
), indep as (
  select jsonb_build_object(
    'eventos', (select count(*) from ev2),
    'dominios', (select count(*) from m4 where acao = 'suprimir_dominio'),
    'dominios_ja_suprimidos', (select count(*) from m4 where acao = 'dominio_ja'),
    'enderecos', (select count(*) from m4 where end_novo = 'novo'),
    'enderecos_ja_suprimidos', (select count(*) from m4 where acao = 'endereco' and end_novo is null),
    'excecoes', (select coalesce(jsonb_object_agg(exc, n), '{}'::jsonb) from (select exc, count(*) n from m4 where acao = 'endereco' group by exc) z),
    'sem_dominio', (select count(*) from morto where dom is null),
    'outros_bounces', (select count(*) from ev2 where event_type = 'email.bounced') - (select count(*) from morto),
    'reclamacoes', (select count(*) from ev2 where event_type = 'email.complained'
                      and not exists (select 1 from ob_alert_log l where l.alert_key = 'spam_complaint:' || ev2.id::text)),
    'reclamacoes_ja_registradas', (select count(*) from ev2 where event_type = 'email.complained'
                      and exists (select 1 from ob_alert_log l where l.alert_key = 'spam_complaint:' || ev2.id::text)),
    'dominios_lista', (select coalesce(jsonb_agg(dom order by dom), '[]'::jsonb) from m4 where acao = 'suprimir_dominio'),
    'dominios_excecao', (select coalesce(jsonb_agg(distinct dom || ':' || exc), '[]'::jsonb) from m4 where acao = 'endereco')) as j
)
select jsonb_build_object(
  'janela', (select jsonb_build_object('de', de, 'ate', ate) from par),
  'rotina', (select (t.j - 'lista') || jsonb_build_object(
               'dominios_lista', (select coalesce(jsonb_agg(x ->> 'dominio' order by x ->> 'dominio'), '[]'::jsonb) from jsonb_array_elements(t.j -> 'lista') x where x ->> 'acao' = 'suprimir_dominio'),
               'dominios_excecao', (select coalesce(jsonb_agg(distinct (x ->> 'dominio') || ':' || (x ->> 'excecao')), '[]'::jsonb) from jsonb_array_elements(t.j -> 'lista') x where x ? 'excecao'))
             from tick t),
  'independente', (select j from indep),
  'iguais', (select (t.j - 'lista' - 'de' - 'ate' - 'cursor' - 'ok' - 'dry_run' - 'restante' - 'disparo')
                    || jsonb_build_object(
                      'dominios_lista', (select coalesce(jsonb_agg(x ->> 'dominio' order by x ->> 'dominio'), '[]'::jsonb) from jsonb_array_elements(t.j -> 'lista') x where x ->> 'acao' = 'suprimir_dominio'),
                      'dominios_excecao', (select coalesce(jsonb_agg(distinct (x ->> 'dominio') || ':' || (x ->> 'excecao')), '[]'::jsonb) from jsonb_array_elements(t.j -> 'lista') x where x ? 'excecao'))
                    = (select j from indep)
               from tick t));
