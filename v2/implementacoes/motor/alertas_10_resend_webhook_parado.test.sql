-- =============================================================================
-- alertas_10_resend_webhook_parado · SUÍTE (tarefa 10.0 de prd-alertas-acionaveis, o nosso resend-webhook parado)
--
-- 11/11 (10b): o lado (B) do 🟢 só aceita e-mail que estava sem evento nosso na abertura (asserção 45); c_n1 é o
-- trecho do motivo DEPOIS da 10b (a prova reversa 37 desfaz as duas de uma vez).
-- 12/11 (11.0, alertas_11_lado_c_fechamento): c_n1 é o ramo do motivo da 11.0 (a 37 desfaz 10 + 10b + 11 de uma vez);
-- o evento nosso das fixtures passa a 'opened' (o lado C novo lê 'delivered'/'bounced'/'complained' e acusaria os
-- envios das fixtures); 04 com os textos novos; o fechamento (27, 29–31, 45) pela cópia do motivo vivo com now() = o
-- fechamento (o motivo da 11.0 conta até now(), e com fixtures em 2032 a janela do vivo fica vazia) — 31 vira ⚪ 1 de 3
-- (K10.3: 🟢 só com todos); md5 da chave 0df5d69d e do motivo 87741e39 (38); 3 frases com os limites (42).
--
-- Um `do $suite$` só, que termina SEMPRE em raise exception 'PLACAR …' → a transação volta inteira, com zero
-- resíduo. Sem a palavra de apagar linha (o execute_sql do MCP recusa). Antes de publicar, roda depois do texto da
-- migração na MESMA transação; depois, sozinha. Fora de :00/:15/:30/:45 (o reconcile pega a trava da fonte email).
--
-- Fixtures em março/abril de 2032, cenários com ≥ 2 dias de distância (a janela de busca é 24 h): eventos do
-- alimentador em email_events (dedupe_key 'resend:zzt10-…', tipo 'email.zzt10', que o gatilho de email_events
-- ignora), os nossos em outbound_events (o mesmo dedupe_key quando é par) e envios do motor em email_outbox
-- (resend_email_id 'zzt10-…', na matrícula, passo e caixa de uma linha que já existe; endereço @example.invalid).
-- Cenários (UTC): S1 qua 03/03 15:00 (A abre, texto) · S2 sáb 06/03 03:00 (bordas de A) · S3 qua 10/03 15:00 (o que
--   não conta) · S4 qua 17/03 15:00 (B) · S5 qua 24/03 15:00 (fonte e reconcile) · S6 qua 31/03 15:00 (motivo)
--   · S7 sáb 03/04 03:00 (bordas de B).
-- =============================================================================
do $suite$
declare
  v_r      record;
  v_l      record;
  v_x      text;
  v_n      int;
  v_txt    text;
  v_j      jsonb;
  v_wm     text;
  v_wm2    text;
  v_wl     text;
  v_falhas text[] := '{}';
  v_total  int := 0;
  c_esperado constant int := 45;
  t1 constant timestamptz := '2032-03-03 15:00:00+00';
  t2 constant timestamptz := '2032-03-06 03:00:00+00';
  t3 constant timestamptz := '2032-03-10 15:00:00+00';
  t4 constant timestamptz := '2032-03-17 15:00:00+00';
  t5 constant timestamptz := '2032-03-24 15:00:00+00';
  t6 constant timestamptz := '2032-03-31 15:00:00+00';
  t7 constant timestamptz := '2032-04-03 03:00:00+00';
  -- os trechos da migração, para a prova reversa
  c_h1 constant text := $h1$    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;
$h1$;
  c_k1 constant text := $k1$    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;

  -- tarefa 10.0: o NOSSO resend-webhook parou (eventos do email_events sem o par no outbound_events, ou e-mails do
  -- motor sem nenhum evento nosso); retenção pela chave já aberta (v_abertos). Avaliável em qualquer p_agora.
  return query
  select w.alert_key, w.severity, w.title, w.detail, w.notify
    from public.ob_resend_webhook_parado(p_agora, v_abertos ? 'resend_webhook_parado') w;
$k1$;
  c_m1 constant text := $m1$
    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$m1$;
  c_n1 constant text := $n1$
    -- tarefa 11.0 (K10.3): 🟢 só quando chegou TUDO o que faltou enquanto o aviso esteve aberto. M = os registros que
    -- a chave contou na abertura ou em alguma rodada depois dela, nos três lados: (A) eventos do email_events sem o par
    -- no outbound_events, (B) e-mails do motor sem evento nosso, (C) eventos nossos de entrega, bounce ou reclamação sem
    -- o reflexo no email_outbox. Um registro de [abertura − H, fechamento − M) conta se o par / o 1º evento nosso / o
    -- reflexo não existe ou chegou depois de max(abertura, registro + M min) — quem chegou antes nunca foi contado.
    -- Chegou = existe antes do fechamento (now(): o motivo roda na rodada que fecha). N = os que chegaram; com N = M,
    -- 🟢; senão ⚪ com "N de M" e o que fazer. (Só o conjunto da abertura daria 🟢 falso se o que faltou depois se
    -- perdesse.) Os filtros do (A) são os da chave (o que o ingest_outbound_event descarta); reclamação já refletida não
    -- tem hora no email_outbox e não entra no M. Custo: a leitura cresce com o tempo aberto (~0,1 s por dia a quente,
    -- medido em 12/11) e o query_canceled escapa do "when others"; por isso a conta cobre no máximo os 7 primeiros dias
    -- (v_ate) — aberto há mais tempo, nunca 🟢, e o texto diz que o resto não foi conferido.
    elsif p_alert_key = 'resend_webhook_parado' then
      declare
        v_chegaram    integer;
        v_faltaram    integer;
        v_perdidos_bc integer;
        v_ate         timestamptz := least(now(), p_opened_at + interval '7 days');
      begin
        select l.horas_busca, l.minutos_sem_par into v_horas, v_minutos from public.ob_resend_webhook_parado_limites() l;
        with recursive tipos (t) as (
          select min(e.event_type) from email_events e
          union all
          select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
            from tipos
           where tipos.t is not null
        ), a as materialized (
          select e.event_type as tipo, e.created_at as ts, e.provider_message_id as pm, lower(e.email_from) as de,
                 lower(e.email_to) as para, (e.payload -> 'data' -> 'tags')::text as tags,
                 (select o.created_at
                    from outbound_events o
                   where o.dedupe_key = e.dedupe_key
                     and o.created_at < now()) as chegou
            from tipos
            cross join lateral (
              select e.created_at, e.dedupe_key, e.event_type, e.provider_message_id, e.email_from, e.email_to, e.payload
                from email_events e
               where e.event_type = tipos.t
                 and e.created_at >= p_opened_at - make_interval(hours => v_horas)
                 and e.created_at <  v_ate - make_interval(mins => v_minutos)
            ) e
           where tipos.t like 'email.%'
        ), a_conta as (
          select a.tipo, a.ts, a.chegou
            from a
           where (a.chegou is null or a.chegou >= greatest(p_opened_at, a.ts + make_interval(mins => v_minutos)))
             and not (coalesce(a.tags ilike '%warmup%' or a.tags ilike '%ops-alert%', false)
                      or exists (select 1 from warmup_log w where w.resend_email_id = a.pm)
                      or (exists (select 1 from warmup_mailboxes m where lower(m.address) = a.de)
                          and exists (select 1 from warmup_mailboxes m where lower(m.address) = a.para)))
        ), b_env as materialized (
          select x.resend_email_id, x.sent_at
            from email_senders c
            cross join lateral (
              select x.resend_email_id, x.sent_at
                from email_outbox x
               where x.sender_id = c.id
                 and x.sent_at is not null
                 and x.sent_at >= p_opened_at - make_interval(hours => v_horas)
                 and x.sent_at <  v_ate - make_interval(mins => v_minutos)
            ) x
           where x.resend_email_id is not null
        ), b_nossos as materialized (
          select o.provider_message_id as pm, min(o.created_at) as primeiro
            from outbound_events o
           where o.provider = 'resend'
             and o.channel = 'email'
             and o.created_at >= p_opened_at - make_interval(hours => v_horas + 1)
             and o.created_at <  v_ate
             and o.provider_message_id is not null
           group by o.provider_message_id
        ), c as (
          select o.event_type as tipo, o.created_at as ts,
                 case o.event_type
                   when 'delivered' then x.delivered_at
                   when 'bounced'   then x.bounced_at
                   else case when coalesce(x.status, '') in ('complained', 'replied') then o.created_at end
                 end as chegou
            from outbound_events o
            join email_outbox x on x.resend_email_id = o.provider_message_id
           where o.event_type in ('delivered', 'bounced', 'complained')
             and o.provider = 'resend'
             and o.channel = 'email'
             and o.created_at >= p_opened_at - make_interval(hours => v_horas)
             and o.created_at <  v_ate - make_interval(mins => v_minutos)
        ), itens as (
          select a_conta.tipo, a_conta.ts, a_conta.chegou from a_conta
          union all
          select null::text, v.sent_at, n.primeiro
            from b_env v
            left join b_nossos n on n.pm = v.resend_email_id
          union all
          select c.tipo, c.ts, c.chegou from c
        )
        select (count(*) filter (where i.chegou < now()))::integer,
               count(*)::integer,
               max(i.chegou) filter (where i.chegou < now()),
               (count(*) filter (where not coalesce(i.chegou < now(), false)
                                   and i.tipo in ('email.bounced', 'email.complained', 'bounced', 'complained')))::integer
          into v_chegaram, v_faltaram, v_quando, v_perdidos_bc
          from itens i
         where i.chegou is null
            or i.chegou >= greatest(p_opened_at, i.ts + make_interval(mins => v_minutos));
        if v_faltaram > 0 and v_chegaram = v_faltaram and v_ate = now() then
          classe := 'resolvido';
          motivo := format('O nosso webhook voltou a registrar tudo o que faltava: %s de %s chegaram (o último em %s UTC). O andamento das campanhas está atualizado com eles.',
                           public.ob_alert_num_texto(v_chegaram), public.ob_alert_num_texto(v_faltaram),
                           to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI'));
        elsif v_faltaram > 0 or v_ate < now() then
          classe := 'encerrado';
          motivo := format('Encerrado sem prova de solução: %s de %s registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; %s%s. O que fazer: rodar a consulta por tipo do runbook dos alertas e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação, antes do próximo toque.',
                           public.ob_alert_num_texto(v_chegaram), public.ob_alert_num_texto(v_faltaram),
                           case when v_ate < now()
                                then 'o aviso ficou aberto mais de 7 dias, e a conta cobre só os 7 primeiros (o que faltou depois não foi conferido)'
                                else format('os outros saíram da janela de %s h sem chegar', v_horas) end,
                           case when v_perdidos_bc > 0
                                then format(' (%s de bounce ou reclamação sem chegar)', public.ob_alert_num_texto(v_perdidos_bc))
                                else '' end);
        else
          classe := 'encerrado';
          motivo := 'Encerrado sem prova de solução: o que faltava quando o aviso abriu não foi encontrado.';
        end if;
      end;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$n1$;
  c_ok5 constant text := 'resolvido | O nosso webhook voltou a registrar tudo o que faltava: 3 de 3 chegaram (o último em 24/03 às 15:50 UTC). O andamento das campanhas está atualizado com eles.';
  c_sem constant text := 'encerrado | Encerrado sem prova de solução: 0 de 3 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar. O que fazer: rodar a consulta por tipo do runbook dos alertas e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação, antes do próximo toque.';
begin
  create temp table _t10 (n text, ok boolean, msg text) on commit drop;
  create function pg_temp._ok(p_n text, p_ok boolean, p_msg text) returns void language sql as
    $f$ insert into pg_temp._t10 values (p_n, coalesce(p_ok, false), p_msg) $f$;
  -- a matrícula, o passo e a caixa de uma linha que já existe (as FKs do email_outbox); nada é impresso
  create temp table _fx10 on commit drop as
    select x.ob_enrollment_id as enr, x.ob_step_id as step, x.sender_id as snd
      from email_outbox x
     order by (x.lead_email like '%@example.invalid') desc, x.created_at
     limit 1;
  -- um evento do alimentador (email_events), chave 'resend:' || p_k
  create function pg_temp._ee(p_k text, p_ts timestamptz, p_pm text default null, p_de text default null,
                              p_para text default null, p_tipo text default 'email.zzt10', p_payload jsonb default '{}')
    returns void language sql as $f$
    insert into email_events (provider, event_type, provider_event_id, dedupe_key, provider_message_id, email_from,
                              email_to, payload, created_at)
    values ('resend', p_tipo, p_k, 'resend:' || p_k, p_pm, p_de, p_para, p_payload, p_ts)
  $f$;
  -- um evento do nosso cano (outbound_events), chave 'resend:' || p_k (o par de _ee(p_k) quando a chave é a mesma)
  create function pg_temp._oe(p_k text, p_ts timestamptz, p_pm text default null, p_provider text default 'resend',
                              p_canal text default 'email')
    returns void language sql as $f$
    insert into outbound_events (provider, channel, event_type, provider_event_id, provider_message_id, dedupe_key,
                                 payload, created_at)
    values (p_provider, p_canal, 'opened', p_k, p_pm, 'resend:' || p_k, '{}'::jsonb, p_ts)
  $f$;
  -- um e-mail que o motor enviou (email_outbox), resend_email_id = p_m
  create function pg_temp._env(p_m text, p_ts timestamptz) returns void language sql as $f$
    insert into email_outbox (ob_enrollment_id, ob_step_id, sender_id, lead_email, status, resend_email_id, sent_at,
                              created_at)
    select f.enr, f.step, f.snd, p_m || '@example.invalid', 'sent', p_m, p_ts, p_ts from pg_temp._fx10 f
  $f$;
  create function pg_temp._s(p_t timestamptz, p_aberta boolean) returns int language sql as $f$
    select count(*)::int from public.ob_resend_webhook_parado(p_t, p_aberta)
  $f$;
  create function pg_temp._d(p_t timestamptz, p_aberta boolean) returns text language sql as $f$
    select min(z.detail) from public.ob_resend_webhook_parado(p_t, p_aberta) z
  $f$;
  create function pg_temp._estado_email() returns jsonb language sql as $f$
    select coalesce(jsonb_agg(jsonb_build_object('alert_key', s.alert_key, 'severity', s.severity, 'title', s.title,
                                                 'detail', s.detail, 'notify', s.notify)), '[]'::jsonb)
      from ob_alert_state s
     where s.source = 'email' and s.alert_key <> 'resend_webhook_parado'
  $f$;
  create function pg_temp._fonte_chave(p_t timestamptz) returns jsonb language sql as $f$
    select coalesce(jsonb_agg(to_jsonb(a)), '[]'::jsonb)
      from public.ob_email_health_alerts(p_t) a
     where a.alert_key = 'resend_webhook_parado'
  $f$;
  -- (11.0) a cópia do motivo vivo com now() = teste10.agora, para o fechamento com fixtures em 2032
  create function pg_temp._agora() returns timestamptz language sql stable as $f$
    select current_setting('teste10.agora')::timestamptz
  $f$;
  select prosrc into v_x from pg_proc where oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure;
  execute format('create function pg_temp._motivo10(p_alert_key text, p_source text, p_opened_at timestamptz) returns table (classe text, motivo text) language plpgsql stable set search_path = public as %L',
                 replace(v_x, 'now()', 'pg_temp._agora()'));
  create function pg_temp._mv(p_o timestamptz, p_agora timestamptz) returns text language plpgsql as $f$
  begin
    perform set_config('teste10.agora', p_agora::text, true);
    return (select m.classe || ' | ' || m.motivo from pg_temp._motivo10('resend_webhook_parado', 'email', p_o) m);
  end
  $f$;

  -- ---------------------------------------------------------------- limites
  select * into v_l from public.ob_resend_webhook_parado_limites();
  perform pg_temp._ok('01', v_l.eventos_minimos = 3 and v_l.minutos_sem_par = 30 and v_l.horas_busca = 24
                            and (select count(*) from pg_temp._fx10) = 1,
                      format('limites: 3, 30 min, 24 h (%s, %s, %s); fixture de envio pronta', v_l.eventos_minimos,
                             v_l.minutos_sem_par, v_l.horas_busca));

  -- ---------------------------------------------------------------- S1: (A) abre, texto (qua 03/03)
  perform pg_temp._oe('zzt10-z-ultimo', t1 - interval '3 hours');          -- o último evento nosso: 12:00
  perform pg_temp._ee('zzt10-a-1', t1 - interval '60 minutes');
  perform pg_temp._ee('zzt10-a-2', t1 - interval '59 minutes');
  perform pg_temp._ee('zzt10-a-3', t1 - interval '58 minutes');
  select * into v_r from public.ob_resend_webhook_parado(t1, false);
  perform pg_temp._ok('02', found and v_r.alert_key = 'resend_webhook_parado' and v_r.severity = 'warn' and v_r.notify
                            and v_r.title = 'O nosso webhook do Resend parou de registrar os eventos de e-mail',
                      'abre 🟡 com notify: 3 eventos do alimentador sem o par do nosso cano há mais de 30 min');
  v_txt := v_r.detail;
  perform pg_temp._ok('03', v_txt like '3 evento(s) do Resend que o sistema externo gravou na tabela email_events nas últimas 24 h não chegaram ao nosso webhook depois de 30 min (o mais antigo é de 03/03 às 14:00 UTC).'
                                       || E'\n' || 'O último evento que o nosso webhook registrou é de 03/03 às 12:00 UTC (há 3 h).' || E'\n%',
                      'detalhe: quantos, desde quando e o último evento nosso: ' || left(coalesce(v_txt, '∅'), 320));
  perform pg_temp._ok('04', v_txt like '%' || E'\n' || 'Enquanto isso, o motor pode deixar de saber de entrega, abertura, clique, bounce e reclamação de spam:%'
                            and v_txt like '%' || E'\n' || 'O que fazer: no painel do Resend, em Webhooks, ver as entregas ao endpoint do nosso webhook (resend-webhook). Se estão falhando (erro ou sem resposta)%Se aparecem como entregues, nada volta sozinho%'
                            and v_txt like '%' || E'\n' || 'O aviso fecha quando não restar, das últimas 24 h, evento do email_events sem o par no nosso webhook, e-mail do motor sem evento nosso nem evento nosso sem chegar ao e-mail do motor.%'
                            and (length(v_txt) - length(replace(v_txt, E'\n', ''))) = 4
                            and position('próprio Resend' in v_txt) = 0
                            and position('Nos eventos registrados' in v_txt) = 0,
                      'detalhe: o que fica cego, o que fazer e quando fecha, em 5 linhas (sem a hipótese do Resend, porque o alimentador recebeu)');
  perform pg_temp._ok('05', position('@' in v_txt) = 0 and v_txt !~* 'zzt10',
                      'LGPD: sem endereço nem identificador');
  perform pg_temp._oe('zzt10-a-3', t1 - interval '10 minutes');
  perform pg_temp._ok('06', pg_temp._s(t1, false) = 0 and pg_temp._s(t1, true) = 1,
                      'com o par de 1 dos 3: 2 sem par não abrem; aberta continua (retenção com 1 ou mais)');
  perform pg_temp._oe('zzt10-a-1', t1 - interval '9 minutes');
  perform pg_temp._oe('zzt10-a-2', t1 - interval '8 minutes');
  perform pg_temp._ok('07', pg_temp._s(t1, true) = 0, 'sem evento sem par, nem a aberta emite (fecha)');

  -- ---------------------------------------------------------------- S2: bordas de (A), sábado de madrugada (06/03)
  perform pg_temp._ee('zzt10-b-1', t2 - interval '60 minutes');
  perform pg_temp._ee('zzt10-b-2', t2 - interval '59 minutes');
  perform pg_temp._ee('zzt10-b-3', t2 - interval '30 minutes');           -- 02:30:00
  perform pg_temp._ok('08', pg_temp._s(t2, false) = 0 and pg_temp._s(t2 + interval '1 second', false) = 1,
                      'o evento gravado em exatamente p_agora − 30 min ainda não conta; 1 s depois conta e abre (sábado 03:00)');
  perform pg_temp._oe('zzt10-b-1', t2 + interval '10 minutes');
  perform pg_temp._ok('09', pg_temp._s(t2 + interval '10 minutes', false) = 1
                            and pg_temp._s(t2 + interval '10 minutes 1 second', false) = 0
                            and pg_temp._s(t2 + interval '10 minutes 1 second', true) = 1,
                      'o par gravado em exatamente p_agora ainda não vale; 1 s depois vale (2 sem par: não abre, aberta retém)');
  perform pg_temp._ok('10', pg_temp._s('2032-03-07 02:30:00+00', true) = 1 and pg_temp._s('2032-03-07 02:30:01+00', true) = 0,
                      'janela de 24 h: o evento de 02:30:00 conta até 02:30:00 do dia seguinte; 1 s depois sai e a retenção acaba');
  v_txt := pg_temp._d(t2 + interval '1 second', false);
  perform pg_temp._ok('11', v_txt like '3 evento(s)%depois de 30 min (o mais antigo é de 06/03 às 02:00 UTC).' || E'\n%',
                      'sábado de madrugada: conta os 3: ' || left(coalesce(v_txt, '∅'), 220));

  -- ---------------------------------------------------------------- S3: o que não conta (qua 10/03)
  for v_n in 1 .. 5 loop
    perform pg_temp._ee('zzt10-c-' || v_n, t3 - interval '60 minutes');
    perform pg_temp._oe('zzt10-c-' || v_n, t3 - interval '20 minutes');   -- o nosso 40 min atrasado, mas antes de p_agora
  end loop;
  perform pg_temp._ok('12', pg_temp._s(t3, false) = 0, 'o nosso par atrasado que já chegou não conta (só o que falta em p_agora)');
  select lower(m.address) into v_wm from warmup_mailboxes m order by m.address limit 1;
  select lower(m.address) into v_wm2 from warmup_mailboxes m order by m.address desc limit 1;
  select w.resend_email_id into v_wl from warmup_log w where w.resend_email_id is not null order by w.resend_email_id limit 1;
  for v_n in 1 .. 3 loop
    perform pg_temp._ee('zzt10-w1-' || v_n, t3 - interval '50 minutes', null, null, null, 'email.zzt10',
                        '{"data":{"tags":[{"name":"type","value":"warmup"}]}}');
    perform pg_temp._ee('zzt10-w2-' || v_n, t3 - interval '50 minutes', null, null, null, 'email.zzt10',
                        '{"data":{"tags":[{"name":"kind","value":"ops-alert"}]}}');
    perform pg_temp._ee('zzt10-w3-' || v_n, t3 - interval '50 minutes', v_wl);
    perform pg_temp._ee('zzt10-w4-' || v_n, t3 - interval '50 minutes', null, upper(v_wm), v_wm2);
    perform pg_temp._ee('zzt10-w5-' || v_n, t3 - interval '50 minutes', null, null, null, 'contact.zzt10');
  end loop;
  perform pg_temp._ok('13', v_wm is not null and v_wl is not null and pg_temp._s(t3, false) = 0,
                      'o que o ingest_outbound_event descarta (tag warmup, tag ops-alert, e-mail do warm-up, caixa do warm-up dos dois lados) e tipo fora de email.* não contam');
  for v_n in 1 .. 3 loop
    perform pg_temp._ee('zzt10-w6-' || v_n, t3 - interval '50 minutes', null, v_wm, 'zzt10-alguem@example.invalid');
  end loop;
  perform pg_temp._ok('14', pg_temp._s(t3, false) = 1 and pg_temp._d(t3, false) like '3 evento(s)%',
                      'caixa do warm-up só de um lado conta (o ingest só descarta os dois lados)');
  perform pg_temp._oe('zzt10-u-1', t3 - interval '40 minutes', null, 'unipile', 'linkedin');
  perform pg_temp._ok('15', not exists (select 1 from outbound_events o where o.dedupe_key = 'resend:zzt10-w6-1'),
                      'sanidade da fixture: o evento do outro canal não é par de ninguém');

  -- ---------------------------------------------------------------- S4: (B) e-mails do motor sem evento nosso (qua 17/03)
  perform pg_temp._env('zzt10-m-1', t4 - interval '60 minutes');
  perform pg_temp._env('zzt10-m-2', t4 - interval '59 minutes');
  perform pg_temp._env('zzt10-m-3', t4 - interval '58 minutes');
  select * into v_r from public.ob_resend_webhook_parado(t4, false);
  v_txt := v_r.detail;
  perform pg_temp._ok('16', found and v_r.alert_key = 'resend_webhook_parado'
                            and v_txt like '3 e-mail(s) que o motor enviou nas últimas 24 h estão há mais de 30 min sem nenhum evento do Resend no nosso webhook (o mais antigo saiu em 17/03 às 14:00 UTC), e o sistema externo também não gravou evento nenhum deles.'
                                         || E'\n' || 'O último evento que o nosso webhook registrou é de 10/03 às 14:40 UTC (há 7 dias). Como o sistema externo também não recebeu, o problema pode estar no próprio Resend, que deixou de mandar os eventos.' || E'\n%',
                      'só (B): abre sem o alimentador e diz que nenhum dos dois canos recebeu: ' || left(coalesce(v_txt, '∅'), 400));
  perform pg_temp._ok('17', position('@' in v_txt) = 0 and v_txt !~* 'zzt10' and (length(v_txt) - length(replace(v_txt, E'\n', ''))) = 4,
                      'LGPD e 5 linhas no texto de (B)');
  perform pg_temp._ee('zzt10-x-1', t4 - interval '60 minutes' + interval '5 seconds', 'zzt10-m-1');
  v_txt := pg_temp._d(t4, false);
  perform pg_temp._ok('18', v_txt like '1 evento(s) do Resend que o sistema externo gravou%(o mais antigo é de 17/03 às 14:00 UTC). 3 e-mail(s) que o motor enviou%(o mais antigo saiu em 17/03 às 14:00 UTC).' || E'\n%'
                            and position('próprio Resend' in v_txt) = 0,
                      'o alimentador recebeu 1 desses e-mails: (A) e (B) juntos, sem a hipótese do Resend: ' || left(coalesce(v_txt, '∅'), 400));
  perform pg_temp._oe('zzt10-x-1', t4 - interval '60 minutes' + interval '10 seconds', 'zzt10-m-1');
  perform pg_temp._ok('19', pg_temp._s(t4, false) = 0 and pg_temp._s(t4, true) = 1,
                      'o nosso evento do e-mail 1 (que também é o par do evento do alimentador): 2 sem evento não abrem; aberta retém');
  perform pg_temp._oe('zzt10-y-2', t4 - interval '109 minutes', 'zzt10-m-2');   -- 50 min ANTES do envio: vale (folga de 1 h)
  perform pg_temp._oe('zzt10-y-3', t4, 'zzt10-m-3');                            -- em exatamente p_agora
  perform pg_temp._ok('20', pg_temp._s(t4, true) = 1 and pg_temp._s(t4 + interval '1 second', true) = 0,
                      'o evento que chegou antes do sent_at vale; o gravado em exatamente p_agora ainda não, 1 s depois sim');
  perform pg_temp._env('zzt10-m-5', t4 - interval '50 minutes');
  perform pg_temp._oe('zzt10-v-5', t4 - interval '40 minutes', 'zzt10-m-5', 'lemlist', 'email');
  perform pg_temp._oe('zzt10-v-6', t4 - interval '40 minutes', 'zzt10-m-5', 'resend', 'linkedin');
  perform pg_temp._ok('21', pg_temp._s(t4 + interval '1 second', true) = 1 and pg_temp._s(t4 + interval '1 second', false) = 0,
                      'evento de outro provider (lemlist) ou de outro canal do resend não é evento nosso do e-mail: o e-mail 5 segue sem registro');

  -- ---------------------------------------------------------------- S5: fonte email e reconcile (qua 24/03)
  perform pg_temp._ee('zzt10-e-1', t5 - interval '60 minutes');
  perform pg_temp._ee('zzt10-e-2', t5 - interval '59 minutes');
  perform pg_temp._ee('zzt10-e-3', t5 - interval '58 minutes');
  perform pg_temp._oe('zzt10-e-1', t5 + interval '20 minutes');
  perform pg_temp._oe('zzt10-e-2', t5 + interval '25 minutes');
  perform pg_temp._oe('zzt10-e-3', t5 + interval '50 minutes');
  select count(*), min(a.detail) into v_n, v_txt
    from public.ob_email_health_alerts(t5, '{}'::jsonb) a where a.alert_key = 'resend_webhook_parado';
  perform pg_temp._ok('22', v_n = 1 and v_txt = pg_temp._d(t5, false),
                      'a fonte email emite a chave 1 vez, com o mesmo texto da função (os pares de depois de p_agora não valem)');
  perform pg_temp._ok('23', exists (select 1 from public.ob_email_health_alerts(t5 + interval '30 minutes', '{"resend_webhook_parado":"warn"}'::jsonb) a
                                     where a.alert_key = 'resend_webhook_parado')
                            and not exists (select 1 from public.ob_email_health_alerts(t5 + interval '30 minutes', '{}'::jsonb) a
                                             where a.alert_key = 'resend_webhook_parado'),
                      'retenção pela fonte: às 15:30 resta 1 sem par — aberta continua, fechada não abre');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t5)) x;
  perform pg_temp._ok('24', jsonb_array_length(v_j) = 1
                            and v_j -> 0 ->> 'transition' = 'open' and v_j -> 0 ->> 'alert_key' = 'resend_webhook_parado'
                            and v_j -> 0 ->> 'severity' = 'warn' and (v_j -> 0 ->> 'notify')::boolean,
                      'rodada 1 (15:00): só a abertura 🟡 com notify: ' || left(v_j::text, 200));
  perform pg_temp._ok('25', (select s.source = 'email' and s.severity = 'warn' from ob_alert_state s where s.alert_key = 'resend_webhook_parado'),
                      'estado aberto na fonte email');
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t5 + interval '30 minutes')) x;
  perform pg_temp._ok('26', jsonb_array_length(pg_temp._fonte_chave(t5 + interval '30 minutes')) = 1 and jsonb_array_length(v_j) = 0,
                      'rodada 2 (15:30, 1 sem par): retida pelo estado, sem transição: ' || left(v_j::text, 200));
  update ob_alert_state set opened_at = t5 where alert_key = 'resend_webhook_parado';
  select * into v_r from public.ob_alert_motivo('resend_webhook_parado', 'email', t5);
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_j
    from public.ob_alert_reconcile_v2_aplicar('email', pg_temp._estado_email() || pg_temp._fonte_chave(t5 + interval '60 minutes')) x;
  perform pg_temp._ok('27', jsonb_array_length(v_j) = 1
                            and v_j -> 0 ->> 'transition' = 'recover' and v_j -> 0 ->> 'alert_key' = 'resend_webhook_parado'
                            and v_j -> 0 ->> 'motivo_classe' = v_r.classe and v_j -> 0 ->> 'motivo' = v_r.motivo
                            and (v_j -> 0 ->> 'notify')::boolean
                            and pg_temp._mv(t5, t5 + interval '60 minutes') = c_ok5,
                      '(11.0) rodada 3 (16:00, todos com par): fecha com o motivo vivo; a cópia com o fechamento às 16:00 dá 🟢 3 de 3: '
                      || left(v_j::text, 300) || ' / ' || coalesce(pg_temp._mv(t5, t5 + interval '60 minutes'), '∅'));
  perform pg_temp._ok('28', not exists (select 1 from ob_alert_state where alert_key = 'resend_webhook_parado')
                            and not exists (select a.alert_key from public.ob_email_health_alerts(t5, '{}'::jsonb) a
                                             group by a.alert_key having count(*) > 1),
                      'estado limpo depois do fechamento; a fonte email dá uma linha por chave');

  -- ---------------------------------------------------------------- S6: motivo pelos envios (B) e ⚪ (qua 31/03)
  perform pg_temp._env('zzt10-n-1', t6 - interval '60 minutes');
  perform pg_temp._env('zzt10-n-2', t6 - interval '59 minutes');
  perform pg_temp._env('zzt10-n-3', t6 - interval '58 minutes');
  perform pg_temp._env('zzt10-n-4', t6 - interval '57 minutes');
  perform pg_temp._oe('zzt10-g-4a', t6 - interval '50 minutes', 'zzt10-n-4');   -- este e-mail TINHA evento na abertura
  perform pg_temp._ee('zzt10-f-1', t6 - interval '5 hours');
  perform pg_temp._oe('zzt10-f-1', t6 - interval '2 hours');                    -- par atrasado, mas ANTES da abertura
  perform pg_temp._ok('29', pg_temp._mv(t6, t6 + interval '1 day') = c_sem,
                      'motivo ⚪ 0 de 3 sem evento depois da abertura (o par atrasado de ANTES dela e o e-mail que já tinha evento não entram no M): ' || coalesce(pg_temp._mv(t6, t6 + interval '1 day'), '∅'));
  perform pg_temp._oe('zzt10-g-9', t6 + interval '1 hour');                     -- um evento qualquer depois: não prova
  perform pg_temp._ok('30', pg_temp._mv(t6, t6 + interval '1 day') = c_sem, 'um evento nosso qualquer depois da abertura não prova que o que faltava chegou');
  perform pg_temp._oe('zzt10-g-4b', t6 + interval '30 minutes', 'zzt10-n-4');
  perform pg_temp._ok('45', pg_temp._mv(t6, t6 + interval '1 day') = c_sem,
                      '(10b) um evento novo, depois da abertura, de um e-mail que já tinha evento nosso nela não prova nada: ' || coalesce(pg_temp._mv(t6, t6 + interval '1 day'), '∅'));
  perform pg_temp._oe('zzt10-g-2', t6 + interval '2 hours', 'zzt10-n-2');
  perform pg_temp._ok('31', pg_temp._mv(t6, t6 + interval '1 day') like 'encerrado | Encerrado sem prova de solução: 1 de 3 registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook;%',
                      '(11.0, K10.3) com 1 dos 3 e-mails sem registro de volta: ⚪ 1 de 3 (até a 10b era 🟢): ' || coalesce(pg_temp._mv(t6, t6 + interval '1 day'), '∅'));
  select * into v_r from public.ob_alert_motivo('email_events_parado', 'email', '2032-04-20 00:00+00');
  perform pg_temp._ok('32', v_r.classe = 'encerrado'
                            and v_r.motivo = 'Encerrado sem prova de solução: os eventos sem par saíram da janela de 24 h sem o par chegar ao email_events.',
                      'o ramo vizinho (email_events_parado) segue igual: ' || coalesce(v_r.motivo, '∅'));

  -- ---------------------------------------------------------------- S7: bordas de (B), sábado de madrugada (03/04)
  perform pg_temp._env('zzt10-p-1', t7 - interval '60 minutes');
  perform pg_temp._env('zzt10-p-2', t7 - interval '59 minutes');
  perform pg_temp._env('zzt10-p-3', t7 - interval '30 minutes');               -- 02:30:00
  perform pg_temp._ok('33', pg_temp._s(t7, false) = 0 and pg_temp._s(t7 + interval '1 second', false) = 1,
                      '(B): o e-mail enviado em exatamente p_agora − 30 min ainda não conta; 1 s depois conta e abre');
  perform pg_temp._ok('34', pg_temp._s('2032-04-04 02:30:00+00', true) = 1 and pg_temp._s('2032-04-04 02:30:01+00', true) = 0,
                      '(B): janela de 24 h, o envio de 02:30:00 conta até 02:30:00 do dia seguinte');
  begin
    perform pg_temp._s(null::timestamptz, false);
    perform pg_temp._ok('35', false, 'p_agora nulo devia ser recusado');
  exception when invalid_parameter_value then
    perform pg_temp._ok('35', sqlerrm = 'ob_resend_webhook_parado: p_agora é obrigatório', 'p_agora nulo recusado: ' || sqlerrm);
  end;

  -- ---------------------------------------------------------------- prova reversa e corpos
  v_txt := (select prosrc from pg_proc where oid = 'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure);
  perform pg_temp._ok('36', (length(v_txt) - length(replace(v_txt, c_k1, ''))) / length(c_k1) = 1
                            and md5(replace(v_txt, c_k1, c_h1)) = '561c28239bde84ace02390aacea854d9',
                      'prova reversa da fonte email: desfazer a troca dá 561c2823');
  v_txt := (select prosrc from pg_proc where oid = 'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure);
  perform pg_temp._ok('37', (length(v_txt) - length(replace(v_txt, c_n1, ''))) / length(c_n1) = 1
                            and md5(replace(v_txt, c_n1, c_m1)) = '2fd40e72c50afa2d8a3a50eb718d4724',
                      'prova reversa do motivo: desfazer a troca dá 2fd40e72');
  select string_agg(p.oid::regprocedure::text || '=' || left(md5(p.prosrc), 8), ',' order by p.oid::regprocedure::text collate "C") into v_x
    from pg_proc p
   where p.oid in ('public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure,
                   'public.ob_resend_webhook_parado_limites()'::regprocedure,
                   'public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                   'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure,
                   'public.ob_email_events_parado(timestamptz,boolean)'::regprocedure,
                   'public.ob_email_events_parado_limites()'::regprocedure,
                   'public.ob_engine_alerts()'::regprocedure,
                   'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure,
                   'public.ob_email_respostas_mudas(timestamptz,boolean)'::regprocedure,
                   'public.ob_alert_reconcile_v2_aplicar(text,jsonb)'::regprocedure,
                   'public.ob_alert_reconcile_email()'::regprocedure,
                   'public.ob_email_higiene_tick(boolean,timestamptz,timestamptz)'::regprocedure,
                   'public.ob_alert_digest(integer)'::regprocedure,
                   'public.ingest_outbound_event(jsonb)'::regprocedure);
  perform pg_temp._ok('38', v_x = 'ingest_outbound_event(jsonb)=5db1047a,ob_alert_digest(integer)=d4773d05,ob_alert_motivo(text,text,timestamp with time zone)=87741e39,ob_alert_reconcile_email()=7730e9fe,ob_alert_reconcile_v2_aplicar(text,jsonb)=f6338b6f,ob_email_events_parado(timestamp with time zone,boolean)=252f5a92,ob_email_events_parado_limites()=1df3d105,ob_email_health_alerts(timestamp with time zone,jsonb,jsonb)=0ad45f1c,ob_email_higiene_tick(boolean,timestamp with time zone,timestamp with time zone)=8a16d920,ob_email_respostas_mudas(timestamp with time zone,boolean)=7a813236,ob_engine_alerts()=85efb7fe,ob_resend_webhook_parado(timestamp with time zone,boolean)=0df5d69d,ob_resend_webhook_parado_limites()=38601f19,ob_tick(boolean,integer,boolean,text[])=066a986c',
                      'md5 dos corpos (os novos; 8.0b, detector do motor, ob_tick, higiene e ingest intocados): ' || v_x);
  perform pg_temp._ok('39', (select p.provolatile = 'i' and p.proconfig = array['search_path=""'] and not p.prosecdef
                                    and has_function_privilege('service_role', p.oid, 'execute')
                                    and not has_function_privilege('anon', p.oid, 'execute')
                                    and not has_function_privilege('authenticated', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_resend_webhook_parado_limites()'::regprocedure)
                        and (select p.provolatile = 's' and p.proconfig = array['search_path=public'] and not p.prosecdef
                                    and has_function_privilege('service_role', p.oid, 'execute')
                                    and not has_function_privilege('anon', p.oid, 'execute')
                                    and not has_function_privilege('authenticated', p.oid, 'execute')
                               from pg_proc p where p.oid = 'public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure),
                      'limites immutable com search_path vazio; a chave stable, invoker; as duas só para service_role');
  perform pg_temp._ok('40', (select bool_and(p.prosecdef and p.proconfig = '{search_path=public}' and p.provolatile = 's'
                                         and not has_function_privilege('anon', p.oid, 'execute')
                                         and not has_function_privilege('authenticated', p.oid, 'execute'))
                               from pg_proc p where p.oid in ('public.ob_email_health_alerts(timestamptz,jsonb,jsonb)'::regprocedure,
                                                              'public.ob_alert_motivo(text,text,timestamptz)'::regprocedure)),
                      'fonte email e motivo seguem security definer, stable, search_path=public, fechados para anon/authenticated');
  perform pg_temp._ok('41', (select count(*) from cron.job where active and jobname in
                               ('ob_engine_alert', 'ob_alert_digest', 'ob_email_higiene', 'ob_tick_email', 'ob_tick_linkedin')) = 5
                        and not exists (select 1 from cron.job where command like '%resend_webhook_parado%'),
                      'crons 38, 80, 127 e os 2 ticks ativos; nenhum cron próprio da chave');
  v_x := (select prosrc from pg_proc where oid = 'public.ob_resend_webhook_parado(timestamptz,boolean)'::regprocedure);
  perform pg_temp._ok('42', position('make_interval(hours => l.horas_busca)' in v_x) > 0
                            and position('make_interval(mins => l.minutos_sem_par)' in v_x) > 0
                            and position('l.eventos_minimos' in v_x) > 0
                            and (length(v_x) - length(replace(v_x, 'l.horas_busca, l.minutos_sem_par,', '')))
                                / length('l.horas_busca, l.minutos_sem_par,') = 3
                            and v_x !~ 'últimas 24|depois de 30|últimas \d+ h|depois de \d+ min|mais de \d+ min|, 24, 30,',
                      'os números da regra e dos três textos (A, B e, desde a 11.0, C) vêm dos limites, nada fixo no corpo');
  perform pg_temp._ok('43', (select count(*) from email_outbox where resend_email_id like 'zzt10-%') = 11
                            and (select count(*) from email_outbox x where x.resend_email_id like 'zzt10-%'
                                    and x.lead_email not like '%@example.invalid') = 0,
                      'sanidade das fixtures de envio: 11, todas @example.invalid');
  perform pg_temp._ok('44', (select count(*) from _t10 where n <> '44') = c_esperado - 1, 'contagem de asserções');

  select count(*), coalesce(array_agg(n || ' ' || msg order by n) filter (where not ok), '{}')
    into v_total, v_falhas from _t10;
  raise exception 'PLACAR alertas_10: %/% ok (esperado %)%', v_total - cardinality(v_falhas), v_total, c_esperado,
    case when cardinality(v_falhas) > 0 then E' · FALHAS:\n' || array_to_string(v_falhas, E'\n') else '' end;
end;
$suite$;
