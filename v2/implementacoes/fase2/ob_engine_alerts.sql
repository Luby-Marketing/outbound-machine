-- Sistema de alertas de SAÚDE DO MOTOR ob_* (heartbeat do motor) — 28/07/2026.
--
-- ██ NÃO REAPLIQUE ESTE ARQUIVO. ██ (aviso de 2026-09-10, tarefa 8.0 do engajamento)
--    O `create or replace function public.ob_engine_alerts()` abaixo é o detector de
--    **9 condições** de 29/07. O detector VIVO tem **13**: o `batch_stuck` entrou
--    depois e as três do engajamento (`eng_account_down`, `eng_error`, `eng_stale`) na
--    8.0. Reaplicar este arquivo **apaga as quatro em silêncio** — é uma função sql de
--    um `union all` só, não há como acrescentar sem reescrever o corpo inteiro.
--    A definição viva está em `engajamento/012_ob_eng_alerts.sql`, que carrega o
--    detector COMPLETO. Use aquele arquivo; deste, leia só as tabelas
--    `ob_alert_state`/`ob_alert_log` e o histórico de por que cada condição existe.
--
-- ⚠️ ATUALIZAÇÃO 29/07: o reconcile foi UNIFICADO com o do warm-up — `ob_engine_alert_reconcile()`
--    virou wrapper de `ob_alert_reconcile('engine')` (genérico, escopado por `source`). Ver
--    `ob_alert_reconcile_unified.sql`. A definição standalone do reconcile abaixo é HISTÓRICA.
--    Também: webhook_silent:email_inbound agora conta só `status='sent'` no last_open (uma queda
--    do Resend = failed opens → dispara resend_down, não webhook_silent).
-- Notifica no Discord (canal DISCORD_WEBHOOK_URL) no modelo "caiu -> voltou": só posta na
-- ABERTURA e na RECUPERAÇÃO de cada condição (sem spam por ciclo). Cron a cada 15 min.
--
-- Peças: tabelas ob_alert_state (abertos agora) + ob_alert_log (auditoria) ·
--   RPC ob_engine_alerts() (detector) · RPC ob_engine_alert_reconcile() (diff/estado/log) ·
--   edge ob-engine-alert (posta as transições notify=true) · cron ob_engine_alert (jobid 38).
--
-- notify=false => a condição é REGISTRADA (estado + log) mas NÃO vai pro Discord.
--   (falhas de envio individuais, e-mail/LinkedIn/bounce — pedido da Karime p/ não lotar).
--
-- Sinais de e-mail derivados do WARM-UP como sonda end-to-end (NENHUM edge de produção é
-- editado p/ isso): warmup_log 'open' = envio (Resend outbound), 'reply' = processado pelo
-- email-inbound (Resend Receiving inbound). Único edge tocado: warmup-send passou a carimbar
-- sent_at nas FALHAS (p/ o resend_down contar falhas com timestamp).

CREATE TABLE IF NOT EXISTS public.ob_alert_state (
  alert_key    text PRIMARY KEY,
  severity     text NOT NULL,
  title        text NOT NULL,
  detail       text,
  opened_at    timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  notify       boolean NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS public.ob_alert_log (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  ts         timestamptz NOT NULL DEFAULT now(),
  transition text NOT NULL,               -- 'open' | 'recover'
  alert_key  text NOT NULL,
  severity   text, title text, detail text
);
CREATE INDEX IF NOT EXISTS ob_alert_log_ts_idx ON public.ob_alert_log (ts DESC);
GRANT SELECT ON public.ob_alert_state, public.ob_alert_log TO service_role, authenticated;

-- ── DETECTOR: conjunto de problemas AGORA (0 linhas = saudável) ──
CREATE OR REPLACE FUNCTION public.ob_engine_alerts()
 RETURNS TABLE(alert_key text, severity text, title text, detail text, notify boolean)
 LANGUAGE sql SECURITY DEFINER SET search_path TO 'public'
AS $function$
  -- 1-3) Falhas de envio (LinkedIn/e-mail/bounce) — REGISTRA, NÃO notifica (notify=false)
  select 'send_error:linkedin', 'error', 'Falha de envio no LinkedIn',
         'falhas recentes: ' || count(*) || coalesce(' · ex: ' || max(error_reason), ''), false
  from ob_enrollments
  where status = 'error' and assigned_linkedin_account is not null and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  select 'send_error:email', 'error', 'Falha de envio no e-mail',
         'falhas recentes: ' || count(*) || coalesce(' · ex: ' || max(error_reason), ''), false
  from ob_enrollments
  where status = 'error' and assigned_email_sender_id is not null and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  select 'email_bounce', 'error', 'Bounce de e-mail', 'bounces recentes: ' || count(*), false
  from ob_enrollments where status = 'bounced' and error_at > now() - interval '2 hours'
  having count(*) > 0
  union all
  -- 4) Conta LinkedIn desconectada — NOTIFICA
  select 'li_account_down:' || coalesce(account,'?'), 'error', 'Conta LinkedIn desconectada',
         'sender ' || sender || ' (conta ' || coalesce(account,'?') || ')', true
  from ob_sender_health where channel = 'linkedin' and flag = 'disconnected_recent'
  union all
  -- 5) Sender inativo com fila — NOTIFICA
  select 'sender_stuck:' || channel || ':' || coalesce(account,'?'), 'warn', 'Sender inativo com fila',
         channel || ' · ' || sender || ' · ' || coalesce(assigned_live,0) || ' enrollments parados', true
  from ob_sender_health where flag = 'inactive_with_queue'
  union all
  -- 6) Webhook inbound e-mail mudo — warm-up enviando (open fresco) mas reply parado 2h — NOTIFICA
  select 'webhook_silent:email_inbound', 'error', 'Webhook de inbound (e-mail) mudo',
         'warm-up enviando mas 0 respostas processadas há 2h (Resend Receiving/email-inbound?)', true
  from (select max(sent_at) filter (where direction='open' and status='sent')  as last_open,
               max(sent_at) filter (where direction='reply') as last_reply from warmup_log) w
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and w.last_open > now() - interval '45 minutes'
    and (w.last_reply is null or w.last_reply < now() - interval '2 hours')
  union all
  -- 7) Webhook inbound LinkedIn mudo — frescor do li_webhook_raw (só com campanha LI ativa) — NOTIFICA
  select 'webhook_silent:unipile', 'error', 'Webhook de inbound (LinkedIn) mudo',
         'último evento ' || coalesce(to_char(m.last at time zone 'UTC','YYYY-MM-DD HH24:MI'),'nunca') || ' UTC', true
  from (select max(received_at) as last from li_webhook_raw) m
  where extract(isodow from now()) between 1 and 5
    and extract(hour from now() at time zone 'UTC') between 13 and 23
    and coalesce(m.last, 'epoch'::timestamptz) < now() - interval '6 hours'
    and exists (select 1 from ob_enrollments where status in ('active','waiting') and assigned_linkedin_account is not null)
  union all
  -- 8) Campanha ativa sem dispatch há >26h — NOTIFICA
  select 'campaign_stale:' || campaign_id, 'error', 'Campanha sem envio há >26h', campaign_name, true
  from ob_campaign_health where campaign_status = 'active' and flow_flag = 'stale_gt_26h'
  union all
  -- 9) Resend / envio de e-mail com falha — >=2 falhas de warm-up (Resend) em 30min — NOTIFICA
  select 'resend_down', 'error', 'Resend / envio de e-mail com falha',
         'falhas de envio de warm-up (Resend) em 30min: ' || count(*)
           || coalesce(' · ex: ' || left(max(error),120), ''), true
  from warmup_log
  where direction='open' and status='failed' and sent_at > now() - interval '30 minutes'
  having count(*) >= 2;
$function$;
REVOKE ALL ON FUNCTION public.ob_engine_alerts() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ob_engine_alerts() TO service_role;

-- ── RECONCILIADOR: diff estado × atual, devolve só as transições, atualiza estado + log ──
CREATE OR REPLACE FUNCTION public.ob_engine_alert_reconcile()
 RETURNS TABLE(transition text, alert_key text, severity text, title text, detail text, notify boolean)
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
  CREATE TEMP TABLE _cur ON COMMIT DROP AS SELECT * FROM ob_engine_alerts();
  CREATE TEMP TABLE _out (transition text, alert_key text, severity text, title text, detail text, notify boolean) ON COMMIT DROP;

  WITH del AS (
    DELETE FROM ob_alert_state s
    WHERE NOT EXISTS (SELECT 1 FROM _cur c WHERE c.alert_key = s.alert_key)
    RETURNING s.alert_key, s.severity, s.title, s.detail, s.notify
  )
  INSERT INTO _out SELECT 'recover', del.alert_key, del.severity, del.title, del.detail, del.notify FROM del;

  WITH ins AS (
    INSERT INTO ob_alert_state (alert_key, severity, title, detail, notify)
    SELECT c.alert_key, c.severity, c.title, c.detail, c.notify
    FROM _cur c
    WHERE NOT EXISTS (SELECT 1 FROM ob_alert_state s WHERE s.alert_key = c.alert_key)
    RETURNING ob_alert_state.alert_key, ob_alert_state.severity, ob_alert_state.title, ob_alert_state.detail, ob_alert_state.notify
  )
  INSERT INTO _out SELECT 'open', ins.alert_key, ins.severity, ins.title, ins.detail, ins.notify FROM ins;

  UPDATE ob_alert_state s SET detail = c.detail, last_seen_at = now()
  FROM _cur c WHERE s.alert_key = c.alert_key;

  INSERT INTO ob_alert_log (transition, alert_key, severity, title, detail)
  SELECT o.transition, o.alert_key, o.severity, o.title, o.detail FROM _out o;

  RETURN QUERY SELECT o.transition, o.alert_key, o.severity, o.title, o.detail, o.notify FROM _out o;
END;
$function$;
REVOKE ALL ON FUNCTION public.ob_engine_alert_reconcile() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ob_engine_alert_reconcile() TO service_role;

-- ── CRON (jobid 38) ──
-- select cron.schedule('ob_engine_alert', '*/15 * * * *', $$
--   select net.http_post(
--     url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-engine-alert',
--     headers := jsonb_build_object('Content-Type','application/json','x-li-secret',
--                (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET')),
--     body := '{}'::jsonb, timeout_milliseconds := 60000);
-- $$);
-- Testar canal: POST ob-engine-alert body {"test":true} (header x-li-secret).
-- Pausar: select cron.unschedule('ob_engine_alert');
