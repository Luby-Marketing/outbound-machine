-- Cold call: a lista de ligacao aproveita o que a base ja tem, sem gastar credito (pedido do dono em
-- 14/10/2026). So a view ob_cold_call_queue muda: nenhuma tabela, nenhum objeto do motor, nem
-- ob_leads/people/targets.
-- * title: ob_leads.title; vazio, people.role (o cargo em people mora em role; nao existe people.title).
--   O valor do lead sai byte a byte, sem normalizar.
-- * linkedin_url (da pessoa): o primeiro nao vazio de ob_leads.linkedin_url ->
--   ob_leads.variables->>'person linkedin url' -> people.linkedin_page.
-- * Duas colunas novas, NO FIM (create or replace view so aceita coluna nova no fim; a ordem, os nomes
--   e os tipos das 33 colunas da 018 nao mudam):
--   - company_domain: SO o dominio do site da empresa, por ob_norm_domain (minusculo, sem esquema, sem
--     www., sem caminho nem consulta). Primeiro nao vazio: ob_leads.variables->>'domain' ->
--     targets.domain (via people.company_id) -> dominio de targets.url -> dominio do e-mail do lead,
--     so se nao for provedor gratuito. A lista de provedores gratuitos e' a MESMA de
--     ob_enrich_candidates e ob_cold_call_enrich_candidates (constante c_free, 16 dominios): ela vive
--     dentro dessas funcoes e nao pode ser chamada, por isso foi copiada aqui. Mudou la, mude aqui.
--   - company_linkedin_url: ob_leads.variables->>'company linkedin url' -> targets.linkedin_page.
-- * Regra geral: dado da campanha (lead) primeiro; o do cadastro (people/targets) so preenche vazio
--   (nulo ou so espacos). Nunca troca um valor nao vazio do lead por outro.
-- * LinkedIn (pessoa e empresa) sai como URL completa: valor sem esquema ganha 'https://'; valor com
--   esquema fica como veio (o Apollo exporta 'http://www.linkedin.com/...'; trocar para https mudaria o
--   valor do lead). Espacos nas pontas saem.
-- A regua nao muda: as outras 31 colunas ficam iguais as da 018 (prova linha a linha no README).
-- create or replace preserva permissoes e comentario; o with (...) repete security_invoker, que o
-- create or replace substituiria por vazio.
--
-- Rollback (as colunas novas ficam no fim e create or replace nao remove coluna). Antes, voltar a
-- skill para nao ler company_domain/company_linkedin_url. Depois, numa transacao:
--   begin;
--   drop view public.ob_cold_call_queue;
--   -- reaplicar o bloco "create or replace view public.ob_cold_call_queue ... ) hs;" da 018
--   -- (018_ob_cold_call_marca_nao_ligar.sql, linhas 11 a 250; ja traz security_invoker = true)
--   comment on view public.ob_cold_call_queue is 'Cold call: fila de ligacao por engajamento real (motor ob_*). Uma linha por pessoa (pk = people_id, ou ob_leads.id se nulo) com abertura ou clique real nos ultimos 30 dias; pts_7d/pts_14d nulos = sem evento real naquela janela. Unica fonte de leitura da skill /cold-call. security_invoker; sem acesso para anon/authenticated (carrega telefone).';
--   revoke all on table public.ob_cold_call_queue from public, anon, authenticated, service_role;
--   grant select on table public.ob_cold_call_queue to service_role;
--   commit;
-- O revoke e' obrigatorio: o create depois do drop recebe os privilegios padrao do schema (anon e
-- authenticated). Conferir: reloptions = {security_invoker=true}; relacl =
-- {postgres=arwdDxtm/postgres,service_role=r/postgres}; md5(pg_get_viewdef(oid, true)) =
-- bb07c3bd9969023e9a3cfd1a205ad1f1 (o da 018).

create or replace view public.ob_cold_call_queue
with (security_invoker = true)
as
with camp as (
  -- mercado da campanha: registry; sem registry (ou valor fora de br/us), o fuso da campanha
  select c.id as campaign_id,
         case when lower(r.market) in ('br','us') then lower(r.market)
              when c.timezone like 'Brazil/%'
                or c.timezone in ('America/Sao_Paulo','America/Bahia','America/Fortaleza','America/Recife',
                                  'America/Maceio','America/Belem','America/Araguaina','America/Santarem',
                                  'America/Manaus','America/Cuiaba','America/Campo_Grande','America/Porto_Velho',
                                  'America/Boa_Vista','America/Rio_Branco','America/Eirunepe','America/Noronha')
              then 'br'
              else 'us' end as market
    from ob_campaigns c
    left join ob_campaign_registry r on r.campaign_id = c.id
),
ev as (
  -- aberturas e cliques da janela de 30 dias (as de 7 e 14 estao contidas nela)
  select a.enrollment_id, a.step_id, a.event_type, a.created_at,
         coalesce((a.payload->'open'->>'timestamp')::timestamptz,
                  (a.payload->'click'->>'timestamp')::timestamptz, a.created_at) as ts,
         coalesce(a.payload->'open'->>'userAgent', a.payload->'click'->>'userAgent', '') as ua
    from ob_activities a
   where a.event_type in ('email_opened', 'email_clicked')
     and a.created_at > now() - make_interval(days => 30)
),
reais as (
  -- filtro de robo: 5 minutos depois do envio e user agent diferente de 'Mozilla/5.0'
  select ev.enrollment_id, ev.step_id, ev.event_type, ev.ts,
         (ev.created_at > now() - make_interval(days => 14) and ev.ts > now() - make_interval(days => 14)) as w14,
         (ev.created_at > now() - make_interval(days => 7)  and ev.ts > now() - make_interval(days => 7))  as w7
    from ev
   cross join lateral (
     select min(x.created_at) as sent_at
       from ob_activities x
      where x.enrollment_id = ev.enrollment_id
        and x.step_id = ev.step_id
        and x.event_type = 'email_sent'
   ) s
   where ev.ts - s.sent_at >= interval '5 minutes'
     and ev.ua <> 'Mozilla/5.0'
     and ev.ts > now() - make_interval(days => 30)
),
base as (
  -- exclusoes do motor
  select coalesce(l.people_id::text, l.id::text) as pk, l.id as lead_id, cm.market, r.*
    from reais r
    join ob_enrollments e on e.id = r.enrollment_id
    join ob_leads l on l.id = e.lead_id
    join camp cm on cm.campaign_id = e.campaign_id
   where not coalesce(l.unsubscribed, false)
     and not coalesce(l.hard_bounced, false)
     and not coalesce(l.do_not_contact, false)
     and e.replied_at is null
),
agg as (
  select b.pk,
         max(b.lead_id::text)::uuid as lead_id,
         array_agg(distinct b.lead_id) as lead_ids,
         max(b.ts) as last_signal_at,
         (array_agg(b.market order by b.ts desc, b.market))[1] as market,
         count(*) filter (where b.event_type = 'email_opened')::int as aberturas,
         count(distinct b.ts::date) filter (where b.event_type = 'email_opened')::int as dias,
         count(distinct b.step_id) filter (where b.event_type = 'email_opened')::int as emails,
         bool_or(b.event_type = 'email_clicked') as clicou,
         bool_or(b.event_type = 'email_opened') as abriu,
         bool_or(b.w14) as na_14,
         count(*) filter (where b.w14 and b.event_type = 'email_opened')::int as aberturas_14,
         count(distinct b.ts::date) filter (where b.w14 and b.event_type = 'email_opened')::int as dias_14,
         count(distinct b.step_id) filter (where b.w14 and b.event_type = 'email_opened')::int as emails_14,
         coalesce(bool_or(b.event_type = 'email_clicked') filter (where b.w14), false) as clicou_14,
         coalesce(bool_or(b.event_type = 'email_opened') filter (where b.w14), false) as abriu_14,
         bool_or(b.w7) as na_7,
         count(*) filter (where b.w7 and b.event_type = 'email_opened')::int as aberturas_7,
         count(distinct b.ts::date) filter (where b.w7 and b.event_type = 'email_opened')::int as dias_7,
         count(distinct b.step_id) filter (where b.w7 and b.event_type = 'email_opened')::int as emails_7,
         coalesce(bool_or(b.event_type = 'email_clicked') filter (where b.w7), false) as clicou_7,
         coalesce(bool_or(b.event_type = 'email_opened') filter (where b.w7), false) as abriu_7
    from base b
   group by b.pk
),
li as (
  select coalesce(l.people_id::text, l.id::text) as pk, max(o.connection_accepted_at) as aceito_em
    from li_outbox o
    join ob_enrollments e on e.id = o.ob_enrollment_id
    join ob_leads l on l.id = e.lead_id
   where o.connection_accepted_at > now() - make_interval(days => 30)
   group by 1
),
pontos as (
  -- pts_14d e pts_7d ficam NULOS para quem nao tem evento real naquela janela:
  -- e' o caso em que a consulta da regua nao devolveria a pessoa.
  select a.*,
         (li.pk is not null and a.abriu) as aceitou_li,
         (case when a.aberturas >= 3 then 2 else 0 end)
       + (case when a.dias >= 2 then 1 else 0 end)
       + (case when a.emails >= 2 then 1 else 0 end)
       + (case when a.clicou then 3 else 0 end)
       + (case when li.pk is not null and a.abriu then 2 else 0 end) as pts_30d,
         case when a.na_14 then
           (case when a.aberturas_14 >= 3 then 2 else 0 end)
         + (case when a.dias_14 >= 2 then 1 else 0 end)
         + (case when a.emails_14 >= 2 then 1 else 0 end)
         + (case when a.clicou_14 then 3 else 0 end)
         + (case when li.aceito_em > now() - make_interval(days => 14) and a.abriu_14 then 2 else 0 end)
         end as pts_14d,
         case when a.na_7 then
           (case when a.aberturas_7 >= 3 then 2 else 0 end)
         + (case when a.dias_7 >= 2 then 1 else 0 end)
         + (case when a.emails_7 >= 2 then 1 else 0 end)
         + (case when a.clicou_7 then 3 else 0 end)
         + (case when li.aceito_em > now() - make_interval(days => 7) and a.abriu_7 then 2 else 0 end)
         end as pts_7d
    from agg a
    left join li on li.pk = a.pk
)
select
  p.pk, p.lead_id, l.people_id,
  l.first_name, l.last_name, l.company, cad.title, l.email, cad.linkedin_url,
  p.pts_7d, p.pts_14d, p.pts_30d,
  fx.faixa,
  p.aberturas, p.dias, p.emails, p.clicou, p.aceitou_li,
  concat_ws(' · ',
    case when p.aberturas > 0 then
      'abriu ' || p.aberturas || '× em ' || p.dias || case when p.dias = 1 then ' dia' else ' dias' end
      || ', ' || p.emails || case when p.emails = 1 then ' e-mail' else ' e-mails' end end,
    case when p.clicou then 'clicou' end,
    case when p.aceitou_li then 'aceitou convite no LinkedIn' end) as motivo,
  p.last_signal_at,
  p.market,
  amb.market_ambiguo,
  pe.country,
  ph.phone,
  case when ph.phone is not null then 'ok'
       when ctl.status = 'pending' then 'pendente'
       when ctl.status in ('not_found', 'no_match') then 'nao_encontrado'
       else 'nao_tentado' end as phone_status,
  case when ent.primeira_entrega_em is null then 'novo' else 'antigo' end as status_lista,
  ent.primeira_entrega_em,
  ent.ultima_entrega_em,
  ent.faixa_ultima_entrega,
  (ent.faixa_ultima_entrega is not null
     and fx.ordem > case ent.faixa_ultima_entrega
                      when 'ligar_urgente' then 4 when 'ligar' then 3 when 'aquecer' then 2 else 1 end) as subiu_de_faixa,
  blk.nota as nota_bloqueio,
  hs.nota as nota_hubspot,
  -- 018: o numero mostrado esta na lista de nao-ligar do Apollo (true), nao esta (false) ou nao se sabe (nulo)
  ctl.phone_dnc,
  -- 019: site e LinkedIn da empresa, do que a base ja tem (ver cad, no fim)
  cad.company_domain,
  cad.company_linkedin_url
from pontos p
join ob_leads l on l.id = p.lead_id
left join people pe on pe.id = l.people_id
left join targets t on t.id = pe.company_id
cross join lateral (
  select case when p.pts_30d >= 5 then 'ligar_urgente' when p.pts_30d = 4 then 'ligar'
              when p.pts_30d = 3 then 'aquecer' else 'cadencia' end as faixa,
         case when p.pts_30d >= 5 then 4 when p.pts_30d = 4 then 3 when p.pts_30d = 3 then 2 else 1 end as ordem
) fx
cross join lateral (
  -- todos os leads da pessoa: os que tem sinal na janela e os demais leads do mesmo people_id
  select p.lead_ids || coalesce((select array_agg(x.id) from ob_leads x where x.people_id = l.people_id),
                                '{}'::uuid[]) as ids
) fam
cross join lateral (
  -- ambiguo: os leads da pessoa tem matricula em campanhas dos dois mercados
  select count(distinct cm.market) > 1 as market_ambiguo
    from ob_enrollments e2
    join camp cm on cm.campaign_id = e2.campaign_id
   where e2.lead_id = any (fam.ids)
) amb
cross join lateral (
  -- o pk muda de ob_leads.id para people_id quando o enriquecimento cria a pessoa: casa por pk,
  -- por lead e por people_id. Situacao = tentativa mais recente; telefone = reserva mais recente.
  select (array_agg(c.status order by c.attempted_at desc, c.pk))[1] as status,
         (array_agg(ob_clean_phone(c.phone) order by c.attempted_at desc, c.pk)
            filter (where ob_clean_phone(c.phone) is not null))[1] as phone,
         (array_agg(c.phone_dnc order by c.attempted_at desc, c.pk)
            filter (where c.phone_dnc is not null))[1] as phone_dnc
    from ob_cold_call_phone_enrich c
   where c.pk = p.pk or c.lead_id = any (fam.ids) or c.people_id = l.people_id
) ctl
cross join lateral (
  select coalesce(ob_clean_phone(pe.phones), ctl.phone) as phone
) ph
cross join lateral (
  select min(d.delivered_at) as primeira_entrega_em,
         max(d.delivered_at) as ultima_entrega_em,
         (array_agg(d.faixa order by d.delivered_at desc,
                    case d.faixa when 'ligar_urgente' then 4 when 'ligar' then 3 when 'aquecer' then 2 else 1 end desc,
                    d.id desc))[1] as faixa_ultima_entrega
    from ob_cold_call_deliveries d
   where d.pk = p.pk or d.lead_id = any (fam.ids)
) ent
left join lateral (
  -- casamento canonico (bloqueio-empresas.md, secao 4): dominio do e-mail (certeza) ou, so para
  -- lead sem e-mail, nome normalizado (provavel). norm_name(b.company_name) calculado na hora:
  -- nunca a coluna gerada name_norm, nunca is_blocked().
  select b.company_name || ' · ' || coalesce(b.motivo, 'não informado') || ' · '
         || case x.nivel when 'dominio' then 'domínio do e-mail (certeza)'
                         else 'nome parecido (pode ser homônimo)' end as nota
    from block_company b
   cross join lateral (
     select case
       when nullif(btrim(l.email), '') is not null
            and b.domain_norm is not null
            and norm_domain(split_part(lower(l.email), '@', 2)) = b.domain_norm then 'dominio'
       when nullif(btrim(l.email), '') is null
            and norm_name(b.company_name) is not null
            and norm_name(l.company) = norm_name(b.company_name) then 'nome'
     end as nivel
   ) x
   where b.blocked and x.nivel is not null
   order by (x.nivel = 'dominio') desc, b.created_at, b.id
   limit 1
) blk on true
cross join lateral (
  -- espelho local do HubSpot, tres fontes; nenhuma chamada ao HubSpot
  select nullif(concat_ws(' · ',
    (select 'negócio aberto no HubSpot'
            || case when count(distinct hl.hubspot_deal_id) > 1
                    then ' (' || count(distinct hl.hubspot_deal_id) || ')' else '' end
       from hubspot_contacts hc
       join hubspot_deal_contacts dc on dc.hubspot_contact_id = hc.hubspot_contact_id
       join hubspot_leads hl on hl.hubspot_deal_id = dc.hubspot_deal_id
      where nullif(btrim(l.email), '') is not null
        and lower(btrim(hc.email)) = lower(btrim(l.email))
        and hl.closed_at_hubspot is null
        and not hl.ignored
     having count(*) > 0),
    (select 'passado ao BDR em ' || to_char(max(h.pushed_at) at time zone 'America/Sao_Paulo', 'DD/MM/YYYY')
       from bdr_handoff h
      where h.person_id = l.people_id
     having count(*) > 0),
    (select 'reunião marcada (' || to_char(max(m.meeting_date), 'DD/MM/YYYY') || ')'
       from meeting_requests m
      where m.status = 'booked'
        and nullif(btrim(l.email), '') is not null
        and lower(btrim(m.email)) = lower(btrim(l.email))
     having count(*) > 0)
  ), '') as nota
) hs
cross join lateral (
  -- 019: o que a base ja tem, sem gastar credito. Dado da campanha (lead) primeiro; o do cadastro
  -- (people/targets) so preenche vazio e nunca troca um valor nao vazio do lead.
  select case when nullif(btrim(l.title), '') is not null then l.title
              else nullif(btrim(pe.role), '') end as title,
         -- URL completa: sem esquema, ganha https://; com esquema, fica como veio
         case when u.li_pessoa ~* '^[a-z][a-z0-9+.-]*://' then u.li_pessoa
              else 'https://' || u.li_pessoa end as linkedin_url,
         -- so o dominio (ob_norm_domain); o do e-mail so se nao for provedor gratuito. A lista e' a
         -- mesma de ob_enrich_candidates e ob_cold_call_enrich_candidates (constante c_free)
         coalesce(ob_norm_domain(l.variables->>'domain'),
                  ob_norm_domain(t.domain),
                  ob_norm_domain(t.url),
                  case when split_part(ob_norm_email(l.email), '@', 2)
                            <> all (array['gmail.com','googlemail.com','hotmail.com','outlook.com','live.com',
                                          'yahoo.com','yahoo.com.br','icloud.com','me.com','aol.com','proton.me',
                                          'protonmail.com','uol.com.br','bol.com.br','terra.com.br','msn.com'])
                       then nullif(split_part(ob_norm_email(l.email), '@', 2), '') end) as company_domain,
         case when u.li_empresa ~* '^[a-z][a-z0-9+.-]*://' then u.li_empresa
              else 'https://' || u.li_empresa end as company_linkedin_url
    from (select coalesce(nullif(btrim(l.linkedin_url), ''),
                          nullif(btrim(l.variables->>'person linkedin url'), ''),
                          nullif(btrim(pe.linkedin_page), '')) as li_pessoa,
                 coalesce(nullif(btrim(l.variables->>'company linkedin url'), ''),
                          nullif(btrim(t.linkedin_page), '')) as li_empresa) u
) cad;
