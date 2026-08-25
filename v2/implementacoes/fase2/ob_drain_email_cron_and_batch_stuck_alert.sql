-- P3 do Resend Batch — CRON do drainer + ALERTA de drainer parado
-- (aplicada 16/08/2026, migration ob_drain_email_cron_and_batch_stuck_alert)

-- 1) ALERTA: linha presa em 'batching' = drainer/cron caiu. E' a UNICA rede de protecao do modo
--    batch, porque o ob_tick nao faz retry de 'batching' de proposito (retry la correndo com o
--    drainer poderia enviar 2x). notify=true => posta no Discord no modelo caiu->voltou.
DO $mig$
DECLARE v_src TEXT; v_n INTEGER; v_old TEXT; v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE p.proname='ob_engine_alerts' AND n.nspname='public';
  IF v_src IS NULL THEN RAISE EXCEPTION 'ob_engine_alerts nao encontrada'; END IF;
  IF position('batch_stuck' IN v_src) > 0 THEN RAISE EXCEPTION 'alerta batch_stuck ja existe'; END IF;

  v_old := $a$  where direction='open' and status='failed' and sent_at > now() - interval '30 minutes'
  having count(*) >= 2;$a$;

  v_new := $a$  where direction='open' and status='failed' and sent_at > now() - interval '30 minutes'
  having count(*) >= 2
  union all
  select 'batch_stuck', 'error', 'Drainer de e-mail em lote parado',
         'linhas presas em batching: ' || count(*)
           || ' · mais antiga ha ' || round(extract(epoch from (now() - min(created_at)))/60) || 'min'
           || ' (cron ob_drain_email / edge email-push-batch)', true
  from email_outbox
  where status = 'batching'
    and created_at < now() - interval '45 minutes'
    and extract(isodow from now()) between 1 and 5
  having count(*) > 0;$a$;

  v_n := (length(v_src) - length(replace(v_src, v_old, ''))) / length(v_old);
  IF v_n <> 1 THEN RAISE EXCEPTION 'ancora do alerta casou % vezes (esperado 1)', v_n; END IF;
  EXECUTE replace(v_src, v_old, v_new);
END
$mig$;

-- 2) CRON do drainer (jobid 42). Minutos IMPARES fora da grade do warmup_tick (1,11,21,31,41,51) e
--    fora dos minutos PARES do ob_tick_email (*/2) => o drainer nunca dispara junto com outro emissor
--    (o ponto todo do P3 e nao estourar os 10 req/s da conta Resend).
SELECT cron.schedule(
  'ob_drain_email',
  '3,13,23,33,43,53 * * * 1-5',
  $$ SELECT net.http_post(
       url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-push-batch',
       headers := jsonb_build_object('Content-Type','application/json',
                   'x-ob-secret',(SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='OB_PUSH_SECRET')),
       body := '{"limit":100}'::jsonb,
       timeout_milliseconds := 120000); $$);

-- Desligar o drainer:  select cron.unschedule('ob_drain_email');
-- Ritmo: 6 drains/hora x 100 = 600/h de teto. A 2k/dia (~222/h) sobra folga.
