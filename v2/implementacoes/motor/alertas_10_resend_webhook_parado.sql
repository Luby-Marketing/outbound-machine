-- =============================================================================
-- alertas_10_resend_webhook_parado  |  tarefa 10.0 de prd-alertas-acionaveis (aprovada pela Karime em 11/11/2026)
--
-- Projeto nearsmart (pbvjsixlqnuzcnqahbxu). Parte do estado da 8.0b + 9.0 (20261109184940, 20261109202036):
--   ob_email_health_alerts 561c2823…, ob_alert_motivo 2fd40e72…, ob_email_events_parado 252f5a92….
--
-- POR QUÊ
--   O resend-webhook (a nossa edge) recebe os eventos do Resend e grava o outbound_events (provider 'resend', canal
--   'email'), o email_outbox (status, delivered/opened/clicked/bounced_at) e o ob_activities, e chama o
--   ob_stop_on_bounce / ob_stop_on_complaint. A 8.0b avisa quando o cano EXTERNO (email_events) para, comparando os
--   dois pela chave email_events.dedupe_key = outbound_events.dedupe_key ('resend:' || svix-id). Se o NOSSO cano
--   para, não sobra evento nosso sem par e a 8.0b fica muda: nada avisava. Esta chave fecha esse buraco.
--
-- A REGRA (chave resend_webhook_parado, 🟡 warn, fonte email, qualquer dia e hora)
--   (A) eventos que o sistema externo gravou no email_events nas últimas H horas, há mais de M min, sem o par no
--       outbound_events gravado antes de p_agora (o espelho da 8.0b no sentido contrário). Ficam de fora os mesmos
--       eventos que o ingest_outbound_event descarta de propósito (warm-up e ops-alert), senão o warm-up, se voltar,
--       abriria a chave para sempre (de 28/07 a 28/09 foram ~78 mil eventos assim).
--   (B) e-mails que o motor enviou (email_outbox.sent_at) nas últimas H horas, há mais de M min, sem nenhum evento
--       nosso (outbound_events com o provider_message_id do e-mail) gravado antes de p_agora. Não depende do cano
--       externo: pega os dois canos mortos ao mesmo tempo, que (A) e a 8.0b não pegam.
--   Abre com (A) ≥ N ou (B) ≥ N; retém (p_aberta) enquanto (A) ≥ 1 ou (B) ≥ 1. N, M e H em
--   ob_resend_webhook_parado_limites(): 3, 30 min, 24 h (os da 8.0b).
--   Reprodução de 03/06 a 11/11 a cada 15 min: 2 aberturas — sex 24/07 17:00 (o outbound_events até 8 h 27 min
--   atrasado) e sex 14/08 12:00 (4 eventos que nunca chegaram ao nosso cano) — e nada mais; ver 10_task.md.
--
-- O QUE MUDA
--   ob_resend_webhook_parado_limites()          nova, immutable: o único lugar dos limites.
--   ob_resend_webhook_parado(p_agora, p_aberta) nova, stable, invoker: a chave.
--   ob_email_health_alerts                      patch âncora-aborta: a chave depois da do email_events_parado.
--   ob_alert_motivo                             patch âncora-aborta: 🟢 com a hora do primeiro evento que faltava e
--                                               chegou ao nosso cano depois da abertura; ⚪ sem ele.
-- NÃO MUDA: ob_email_events_parado (252f5a92) e os limites dela, ob_engine_alerts, ob_tick, crons, campanhas,
--   matrículas, remetentes, supressões, a edge resend-webhook e a edge ob-engine-alert. Nenhum índice novo.
-- ROLLBACK: motor/alertas_10_rollback.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Guarda: o estado de partida é o da 8.0b + 9.0
-- -----------------------------------------------------------------------------
do $guarda$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '561c28239bde84ace02390aacea854d9'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '2fd40e72c50afa2d8a3a50eb718d4724'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_email_events_parado_limites()', '1df3d105e00683703d5b08a2bcc41f18'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_10: % mudou (esperado %): migração abortada', r.f, r.m;
    end if;
  end loop;
  if exists (select 1 from pg_proc p
              where p.pronamespace = 'public'::regnamespace
                and p.proname in ('ob_resend_webhook_parado', 'ob_resend_webhook_parado_limites')) then
    raise exception 'alertas_10: as funções da chave resend_webhook_parado já existem: migração abortada';
  end if;
  if exists (select 1 from ob_alert_state s where s.alert_key = 'resend_webhook_parado') then
    raise exception 'alertas_10: já há estado da chave resend_webhook_parado: migração abortada';
  end if;
end;
$guarda$;

-- -----------------------------------------------------------------------------
-- 1) Limites
-- -----------------------------------------------------------------------------
create function public.ob_resend_webhook_parado_limites()
returns table (eventos_minimos integer, minutos_sem_par integer, horas_busca integer)
language sql
immutable
parallel safe
set search_path = ''
as $$
  -- Aviso "o nosso resend-webhook parou" (tarefa 10.0). ÚNICO lugar dos limites; a regra, o texto do aviso e o
  -- motivo do fechamento leem daqui. Os mesmos números da 8.0b (o outro sentido da mesma comparação):
  --   eventos_minimos 3 · minutos_sem_par 30 · horas_busca 24 (a janela em que se procuram os eventos sem par).
  -- 3: o máximo que ainda pega o 24/07 (3 eventos atrasados ao mesmo tempo); com 4 ele não abre. 30 min: desde
  -- agosto o primeiro evento nosso de um e-mail chegou no máximo 5 min 31 s depois do envio, e o nosso par de um
  -- evento do email_events no máximo 1 min 56 s depois dele. 24 h: cobre a parada que começa no fim de semana
  -- (desde agosto todo intervalo de 24 h teve ≥ 4 eventos no email_events).
  -- Mudar um limite é trocar este corpo (decisão da Karime).
  select 3, 30, 24
$$;

comment on function public.ob_resend_webhook_parado_limites() is
  'Tarefa 10.0 (prd-alertas-acionaveis): único lugar dos limites do aviso resend_webhook_parado (3 eventos sem par ou 3 e-mails sem evento nosso há mais de 30 min, nas últimas 24 h).';
revoke all on function public.ob_resend_webhook_parado_limites() from public, anon, authenticated;
grant execute on function public.ob_resend_webhook_parado_limites() to service_role;

-- -----------------------------------------------------------------------------
-- 2) A chave
-- -----------------------------------------------------------------------------
create function public.ob_resend_webhook_parado(p_agora timestamp with time zone, p_aberta boolean default false)
returns table (alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
set search_path = public
as $fn$
declare
  l         record;
  v_lim     integer;
  v_a       integer;
  v_a_desde timestamptz;
  v_b       integer;
  v_b_desde timestamptz;
  v_b_ext   integer := 0;
  v_ultimo  timestamptz;
begin
  -- Chave resend_webhook_parado da fonte email (tarefa 10.0). O nosso resend-webhook grava o outbound_events
  -- (provider 'resend', canal 'email'); o sistema externo grava o email_events com os mesmos eventos do Resend e a
  -- mesma chave (email_events.dedupe_key = outbound_events.dedupe_key, índice único outbound_events_dedupe_key_key).
  --   (A) eventos do email_events recebidos em [p_agora − H, p_agora − M) sem o par no outbound_events gravado antes
  --       de p_agora, fora o que o ingest_outbound_event descarta de propósito (warm-up, ops-alert);
  --   (B) e-mails do motor enviados em [p_agora − H, p_agora − M) sem nenhum evento nosso gravado antes de p_agora.
  -- Abre: (A) ≥ N ou (B) ≥ N, em qualquer dia e hora (ob_resend_webhook_parado_limites: N, M, H). Retenção
  -- (p_aberta): continua emitida enquanto (A) ≥ 1 ou (B) ≥ 1. created_at e sent_at são horas de gravação, então a
  -- avaliação vale para qualquer p_agora (reprodução histórica).
  -- LGPD: só contagens e horários; nenhum endereço.
  if p_agora is null then
    raise exception 'ob_resend_webhook_parado: p_agora é obrigatório' using errcode = 'invalid_parameter_value';
  end if;
  select * into l from public.ob_resend_webhook_parado_limites();
  v_lim := case when coalesce(p_aberta, false) then 1 else l.eventos_minimos end;

  -- (A) o email_events não tem índice só em created_at: varredura solta pelo índice (event_type, created_at desc),
  -- um tipo por vez; o par pelo índice único do outbound_events; o filtro do warm-up só nos que ficaram sem par
  with recursive tipos (t) as (
    select min(e.event_type) from email_events e
    union all
    select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
      from tipos
     where tipos.t is not null
  ), sem_par as materialized (
    select e.created_at, e.provider_message_id, lower(e.email_from) as de, lower(e.email_to) as para,
           (e.payload -> 'data' -> 'tags')::text as tags
      from tipos
      cross join lateral (
        select e.created_at, e.dedupe_key, e.provider_message_id, e.email_from, e.email_to, e.payload
          from email_events e
         where e.event_type = tipos.t
           and e.created_at >= p_agora - make_interval(hours => l.horas_busca)
           and e.created_at <  p_agora - make_interval(mins => l.minutos_sem_par)
      ) e
     where tipos.t like 'email.%'
       and not exists (select 1
                         from outbound_events o
                        where o.dedupe_key = e.dedupe_key
                          and o.created_at < p_agora)
  )
  select count(*)::integer, min(s.created_at) into v_a, v_a_desde
    from sem_par s
   where not (coalesce(s.tags ilike '%warmup%' or s.tags ilike '%ops-alert%', false)
              or exists (select 1 from warmup_log w where w.resend_email_id = s.provider_message_id)
              or (exists (select 1 from warmup_mailboxes m where lower(m.address) = s.de)
                  and exists (select 1 from warmup_mailboxes m where lower(m.address) = s.para)));

  -- (B) o email_outbox não tem índice só em sent_at: uma caixa de envio por vez (email_senders, a FK do sender_id)
  -- pelo índice (sender_id, sent_at); os eventos nossos do período num conjunto (o outbound_events não tem índice em
  -- provider_message_id), com 1 h de folga antes da janela (o email.sent pode chegar antes de o sent_at ser gravado)
  with enviados as materialized (
    select x.resend_email_id, x.sent_at
      from email_senders c
      cross join lateral (
        select x.resend_email_id, x.sent_at
          from email_outbox x
         where x.sender_id = c.id
           and x.sent_at is not null
           and x.sent_at >= p_agora - make_interval(hours => l.horas_busca)
           and x.sent_at <  p_agora - make_interval(mins => l.minutos_sem_par)
      ) x
     where x.resend_email_id is not null
  ), nossos as materialized (
    select distinct o.provider_message_id as pm
      from outbound_events o
     where o.provider = 'resend'
       and o.channel = 'email'
       and o.created_at >= p_agora - make_interval(hours => l.horas_busca + 1)
       and o.created_at <  p_agora
       and o.provider_message_id is not null
  )
  select count(*)::integer, min(v.sent_at) into v_b, v_b_desde
    from enviados v
   where not exists (select 1 from nossos n where n.pm = v.resend_email_id);

  if v_a < v_lim and v_b < v_lim then
    return;
  end if;

  if v_b > 0 then
    -- desses e-mails sem evento nosso, quantos o sistema externo recebeu (0 = nenhum dos dois canos recebeu)
    with sem_evento as materialized (
      select x.resend_email_id
        from email_senders c
        cross join lateral (
          select x.resend_email_id
            from email_outbox x
           where x.sender_id = c.id
             and x.sent_at is not null
             and x.sent_at >= p_agora - make_interval(hours => l.horas_busca)
             and x.sent_at <  p_agora - make_interval(mins => l.minutos_sem_par)
        ) x
       where x.resend_email_id is not null
         and not exists (select 1
                           from outbound_events o
                          where o.provider = 'resend'
                            and o.channel = 'email'
                            and o.created_at >= p_agora - make_interval(hours => l.horas_busca + 1)
                            and o.created_at <  p_agora
                            and o.provider_message_id = x.resend_email_id)
    )
    select count(*)::integer into v_b_ext
      from sem_evento s
     where exists (select 1
                     from email_events e
                    where e.provider_message_id = s.resend_email_id
                      and e.created_at < p_agora);
  end if;

  select max(o.created_at) into v_ultimo
    from outbound_events o
   where o.provider = 'resend'
     and o.channel = 'email'
     and o.created_at < p_agora;

  return query
  select 'resend_webhook_parado'::text,
         'warn'::text,
         'O nosso webhook do Resend parou de registrar os eventos de e-mail'::text,
         concat_ws(' ',
           case when v_a > 0
                then format('%s evento(s) do Resend que o sistema externo gravou na tabela email_events nas últimas %s h não chegaram ao nosso webhook depois de %s min (o mais antigo é de %s UTC).',
                            public.ob_alert_num_texto(v_a), l.horas_busca, l.minutos_sem_par,
                            to_char(v_a_desde at time zone 'UTC', 'DD/MM "às" HH24:MI')) end,
           case when v_b > 0
                then format('%s e-mail(s) que o motor enviou nas últimas %s h estão há mais de %s min sem nenhum evento do Resend no nosso webhook (o mais antigo saiu em %s UTC)%s',
                            public.ob_alert_num_texto(v_b), l.horas_busca, l.minutos_sem_par,
                            to_char(v_b_desde at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                            case when v_b_ext = 0 then ', e o sistema externo também não gravou evento nenhum deles.'
                                 else '.' end) end)
         || E'\n'
         || case when v_ultimo is null then 'O nosso webhook não tem nenhum evento registrado.'
                 else format('O último evento que o nosso webhook registrou é de %s UTC (%s).',
                             to_char(v_ultimo at time zone 'UTC', 'DD/MM "às" HH24:MI'),
                             public.ob_alert_idade_texto(p_agora - v_ultimo)) end
         || case when v_a = 0 and v_b > 0 and v_b_ext = 0
                 then ' Como o sistema externo também não recebeu, o problema pode estar no próprio Resend, que deixou de mandar os eventos.'
                 else '' end
         || E'\n' || 'Enquanto isso, o motor não fica sabendo de entrega, abertura, clique, bounce nem reclamação de spam: o andamento das campanhas para de se atualizar, e quem der bounce definitivo ou reclamar pode continuar recebendo os próximos toques da cadência. O aviso de que o sistema externo parou também fica mudo. Os envios continuam saindo e as respostas continuam chegando (vêm por outro caminho).'
         || E'\n' || 'O que fazer: no painel do Resend, em Webhooks, conferir se o endpoint do nosso webhook (resend-webhook) está ativo e se as entregas a ele estão falhando; nos registros da função resend-webhook no Supabase, ver se ela está respondendo erro. Quando ele voltar, o Resend tenta reenviar sozinho os eventos que falharam e o andamento se atualiza; os que não voltarem podem ser reenviados pelo painel do Resend.'
         || E'\n' || format('O aviso fecha quando não restar, das últimas %s h, evento do email_events sem o par no nosso webhook nem e-mail do motor sem evento nosso.', l.horas_busca),
         true;
end;
$fn$;

comment on function public.ob_resend_webhook_parado(timestamptz, boolean) is
  'Tarefa 10.0 (prd-alertas-acionaveis): chave resend_webhook_parado da fonte email — eventos do email_events (alimentador externo) sem o par no outbound_events do nosso resend-webhook, ou e-mails do motor sem nenhum evento nosso; p_aberta = retenção enquanto restar 1.';
revoke all on function public.ob_resend_webhook_parado(timestamptz, boolean) from public, anon, authenticated;
grant execute on function public.ob_resend_webhook_parado(timestamptz, boolean) to service_role;

-- -----------------------------------------------------------------------------
-- 3) Patches âncora-aborta: cada par (de, para) aparece 1 vez antes e depois; prova reversa = md5 de antes
-- -----------------------------------------------------------------------------
create or replace function pg_temp._a10_patch(p_sig regprocedure, p_md5_antes text, p_trocas text[])
returns text
language plpgsql
as $p$
declare
  v_src  text;
  v_novo text;
  v_rev  text;
  v_def  text;
  v_attr text;
  v_i    int;
begin
  select p.prosrc,
         format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
    into v_src, v_attr
    from pg_proc p where p.oid = p_sig;
  if md5(v_src) is distinct from p_md5_antes then
    raise exception '%: mudou (md5 % <> %): patch abortado', p_sig, md5(v_src), p_md5_antes;
  end if;
  v_novo := v_src;
  for v_i in 1 .. array_length(p_trocas, 1) / 2 loop
    if (length(v_novo) - length(replace(v_novo, p_trocas[2 * v_i - 1], ''))) / length(p_trocas[2 * v_i - 1]) <> 1 then
      raise exception '%: âncora % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_novo := replace(v_novo, p_trocas[2 * v_i - 1], p_trocas[2 * v_i]);
  end loop;
  v_rev := v_novo;
  for v_i in reverse array_length(p_trocas, 1) / 2 .. 1 loop
    if (length(v_rev) - length(replace(v_rev, p_trocas[2 * v_i], ''))) / length(p_trocas[2 * v_i]) <> 1 then
      raise exception '%: trecho novo % não aparece exatamente 1 vez: patch abortado', p_sig, v_i;
    end if;
    v_rev := replace(v_rev, p_trocas[2 * v_i], p_trocas[2 * v_i - 1]);
  end loop;
  if md5(v_rev) <> p_md5_antes then
    raise exception '%: prova reversa falhou: patch abortado', p_sig;
  end if;
  v_def := pg_get_functiondef(p_sig);
  if (length(v_def) - length(replace(v_def, v_src, ''))) / length(v_src) <> 1 then
    raise exception '%: corpo não encontrado 1 vez na definição: patch abortado', p_sig;
  end if;
  execute replace(v_def, v_src, v_novo);
  if (select md5(p.prosrc) from pg_proc p where p.oid = p_sig) <> md5(v_novo) then
    raise exception '%: o corpo gravado não é o corpo novo', p_sig;
  end if;
  if (select format('secdef=%s vol=%s cfg=%s ret=%s lang=%s strict=%s par=%s cost=%s rows=%s owner=%s acl=%s',
                    p.prosecdef, p.provolatile, p.proconfig, pg_get_function_result(p.oid), p.prolang, p.proisstrict,
                    p.proparallel, p.procost, p.prorows, p.proowner::regrole, p.proacl)
        from pg_proc p where p.oid = p_sig) <> v_attr then
    raise exception '%: atributos ou grants mudaram', p_sig;
  end if;
  return md5(v_novo);
end;
$p$;

-- 3a) ob_email_health_alerts: a chave nova depois da do email_events_parado
select pg_temp._a10_patch('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)'::regprocedure,
  '561c28239bde84ace02390aacea854d9',
  array[$h1$    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;
$h1$,
        $k1$    from public.ob_email_events_parado(p_agora, v_abertos ? 'email_events_parado') z;

  -- tarefa 10.0: o NOSSO resend-webhook parou (eventos do email_events sem o par no outbound_events, ou e-mails do
  -- motor sem nenhum evento nosso); retenção pela chave já aberta (v_abertos). Avaliável em qualquer p_agora.
  return query
  select w.alert_key, w.severity, w.title, w.detail, w.notify
    from public.ob_resend_webhook_parado(p_agora, v_abertos ? 'resend_webhook_parado') w;
$k1$]);

-- 3b) ob_alert_motivo: o ramo da chave, antes do "else" final
select pg_temp._a10_patch('public.ob_alert_motivo(text, text, timestamptz)'::regprocedure,
  '2fd40e72c50afa2d8a3a50eb718d4724',
  array[$m1$
    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$m1$,
        $n1$
    -- tarefa 10.0: 🟢 quando o que faltava chegou ao nosso webhook — o primeiro evento gravado no outbound_events
    -- depois da abertura que é o par de um evento do email_events ou o evento de um e-mail do motor que já estavam
    -- sem evento nosso nela (na janela de busca até M min antes da abertura)
    elsif p_alert_key = 'resend_webhook_parado' then
      select l.horas_busca, l.minutos_sem_par into v_horas, v_minutos from public.ob_resend_webhook_parado_limites() l;
      with recursive tipos (t) as (
        select min(e.event_type) from email_events e
        union all
        select (select min(e.event_type) from email_events e where e.event_type > tipos.t)
          from tipos
         where tipos.t is not null
      )
      select min(o.created_at) into v_quando
        from tipos
        cross join lateral (
          select e.dedupe_key
            from email_events e
           where e.event_type = tipos.t
             and e.created_at >= p_opened_at - make_interval(hours => v_horas)
             and e.created_at <  p_opened_at - make_interval(mins => v_minutos)
        ) e
        join outbound_events o on o.dedupe_key = e.dedupe_key
       where tipos.t like 'email.%'
         and o.created_at > p_opened_at;
      with enviados as materialized (
        select x.resend_email_id
          from email_senders c
          cross join lateral (
            select x.resend_email_id
              from email_outbox x
             where x.sender_id = c.id
               and x.sent_at is not null
               and x.sent_at >= p_opened_at - make_interval(hours => v_horas)
               and x.sent_at <  p_opened_at - make_interval(mins => v_minutos)
          ) x
         where x.resend_email_id is not null
      )
      select least(v_quando, min(o.created_at)) into v_quando
        from outbound_events o
       where o.provider = 'resend'
         and o.channel = 'email'
         and o.created_at > p_opened_at
         and o.provider_message_id in (select v.resend_email_id from enviados v);
      if v_quando is not null then
        classe := 'resolvido';
        motivo := 'O nosso webhook voltou a registrar os eventos que faltavam (o primeiro chegou em '
                  || to_char(v_quando at time zone 'UTC', 'DD/MM "às" HH24:MI')
                  || ' UTC). O andamento das campanhas se atualiza com os eventos que o Resend reenviar.';
      else
        classe := 'encerrado';
        motivo := format('Encerrado sem prova de solução: os eventos e os e-mails sem registro saíram da janela de %s h sem chegar ao nosso webhook.', v_horas);
      end if;

    else
      classe := 'encerrado';
      motivo := 'A condição deixou de aparecer, sem prova de solução.';
    end if;
  exception when others then
$n1$]);

-- -----------------------------------------------------------------------------
-- 4) Conferência: corpos gravados, grants e as peças intocadas
-- -----------------------------------------------------------------------------
do $confere$
declare
  r record;
begin
  for r in
    select * from (values
      ('public.ob_resend_webhook_parado(timestamptz, boolean)', 'd0bd532bf9002de39d300686eee377da'),
      ('public.ob_resend_webhook_parado_limites()', '38601f1995b029eeb5d84528db7c0025'),
      ('public.ob_email_health_alerts(timestamptz, jsonb, jsonb)', '0ad45f1cb9d9aec5e61c1c594a46f8ca'),
      ('public.ob_alert_motivo(text, text, timestamptz)', '8b143e3e55a61f0024f447ab941702ae'),
      ('public.ob_email_events_parado(timestamptz, boolean)', '252f5a92d85d73dbb2e41be766fd5ae2'),
      ('public.ob_email_events_parado_limites()', '1df3d105e00683703d5b08a2bcc41f18'),
      ('public.ob_engine_alerts()', '85efb7fe788471b59bcbeeb408e77154'),
      ('public.ob_tick(boolean, integer, boolean, text[])', '066a986c4aecb2dc61daae7a534b951c'),
      ('public.ob_email_respostas_mudas(timestamptz, boolean)', '7a8132360b23f8e0cebaf62869083cb1'),
      ('public.ob_motor_limite_sem_envio(numeric)', 'ee20aee4096e228bed32bdcdedfa7829'),
      ('public.ob_alert_reconcile_v2(text)', '10357d91ae8b5f1f643e004e30cdfbba'),
      ('public.ob_alert_reconcile_v2_aplicar(text, jsonb)', 'f6338b6f90ef4a38833a7875bbc07899'),
      ('public.ob_alert_reconcile_email()', '7730e9fe1b304b0ea3da7bdb024408f8'),
      ('public.ob_email_higiene_eventos_v2(timestamptz, uuid, timestamptz, integer)', '8da6fbf1823db37a688ace50bbb7252f'),
      ('public.ob_email_higiene_tick(boolean, timestamptz, timestamptz)', '8a16d92034aca0baaa772a962f2591c2'),
      ('public.ob_email_higiene_vigia(timestamptz)', 'c0c5cbecffaf41efcd1dd750d9a0b0e0'),
      ('public.ob_alert_digest(integer)', 'd4773d05d7f3ffcc0d825d4a0d4c3247'),
      ('public.ingest_outbound_event(jsonb)', '5db1047aec8ddc983c6621c416c5797b')) v(f, m)
  loop
    if (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure) is distinct from r.m then
      raise exception 'alertas_10: % com md5 % (esperado %)', r.f,
        (select md5(p.prosrc) from pg_proc p where p.oid = r.f::regprocedure), r.m;
    end if;
  end loop;
  if (select p.proacl::text from pg_proc p where p.oid = 'public.ob_resend_webhook_parado_limites()'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}'
     or (select p.proacl::text from pg_proc p where p.oid = 'public.ob_resend_webhook_parado(timestamptz, boolean)'::regprocedure)
       is distinct from '{postgres=X/postgres,service_role=X/postgres}' then
    raise exception 'alertas_10: grants diferentes do esperado';
  end if;
end;
$confere$;
