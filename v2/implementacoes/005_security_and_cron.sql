-- ============================================================
-- MIGRATION 005 — Segurança (RLS + políticas) e pg_cron
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- ============================================================


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO DE AUTORIZAÇÃO (helper para todas as policies)
-- Permite @luby.com.br e @nearsmarter.com via Google OAuth
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION auth.is_luby_team()
RETURNS BOOLEAN LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    auth.jwt() ->> 'email' LIKE '%@luby.com.br'
    OR auth.jwt() ->> 'email' LIKE '%@nearsmarter.com',
    FALSE
  )
$$;


-- ─────────────────────────────────────────────────────────────
-- RLS — tabelas V3
-- Leitura: qualquer membro do time
-- Escrita: service_role apenas (via SECURITY DEFINER functions)
-- ─────────────────────────────────────────────────────────────

DO $rls$ DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'public.ob_campaigns',
    'public.ob_sequences',
    'public.ob_steps',
    'public.ob_campaign_senders',
    'public.ob_leads',
    'public.ob_enrollments',
    'public.ob_suppression',
    'public.ob_email_templates',
    'public.email_senders',
    'public.email_outbox'
  ] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format(
      'CREATE POLICY "team_read" ON %s FOR SELECT USING (auth.is_luby_team())', t);
    -- INSERT/UPDATE/DELETE: apenas service_role (sem policy = negado para outros roles)
  END LOOP;
END;
$rls$;

-- ob_activities: append-only — nenhum role pode UPDATE ou DELETE
ALTER TABLE public.ob_activities ENABLE ROW LEVEL SECURITY;
CREATE POLICY "team_read"    ON public.ob_activities FOR SELECT USING (auth.is_luby_team());
CREATE POLICY "append_only"  ON public.ob_activities FOR INSERT WITH CHECK (TRUE);
-- Ausência de UPDATE/DELETE policy = operação negada para todos

-- ─────────────────────────────────────────────────────────────
-- CONFIGURAÇÕES DE APLICAÇÃO (current_setting)
-- Executar via Supabase SQL Editor com service_role
-- Substituir <...> pelos valores reais
-- ─────────────────────────────────────────────────────────────

-- ATENÇÃO: estas configurações ficam no banco, não em env vars das Edge Functions
-- Para valores sensíveis (API keys), usar Supabase Vault

/*
ALTER DATABASE postgres SET
  app.email_push_url    = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-push';
ALTER DATABASE postgres SET
  app.li_screen_post_url= 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/li-screen-post';
ALTER DATABASE postgres SET
  app.unipile_push_url  = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-push';
ALTER DATABASE postgres SET
  app.service_role_key  = '<SERVICE_ROLE_JWT>';
ALTER DATABASE postgres SET
  app.li_push_secret    = '<LI_PUSH_SECRET>';   -- mesmo valor do Vault
*/


-- ─────────────────────────────────────────────────────────────
-- pg_cron — todos os jobs agendados
-- Requer: extensão pg_cron habilitada no projeto Supabase
-- ─────────────────────────────────────────────────────────────

-- 0. Remover jobs existentes se houver (idempotente)
SELECT cron.unschedule(jobname)
FROM cron.job
WHERE jobname IN (
  'li_tick',
  'ob_tick',
  'email_reply_check',
  'ob_accept_fallback_poll_1',
  'ob_accept_fallback_poll_2',
  'email_senders_daily_reset',
  'li_cancel_stale_invites'
)
ON CONFLICT DO NOTHING;


-- 1. li_tick — LinkedIn Engine V2 (inalterado)
--    Seg-Sex, 9h-18h ET → controlado internamente pela função
SELECT cron.schedule(
  'li_tick',
  '*/10 * * * 1-5',
  $$ SELECT public.li_tick(false) $$
);

-- 2. ob_tick — Orquestrador V3 multicanal
SELECT cron.schedule(
  'ob_tick',
  '*/10 * * * 1-5',
  $$ SELECT public.ob_tick(false, 50, false) $$
);

-- 3. email_reply_check — Polling IMAP para replies
--    A cada 5 minutos, dias úteis (Edge Function cuida do horário)
SELECT cron.schedule(
  'email_reply_check',
  '*/5 * * * 1-5',
  $$ SELECT net.http_post(
       url     := current_setting('app.email_push_url', TRUE)
                  || '/../email-reply-check',
       headers := jsonb_build_object(
         'Authorization','Bearer ' || current_setting('app.service_role_key', TRUE),
         'Content-Type','application/json'
       ),
       body    := '{}'::TEXT
     ) $$
);

-- 4. ob_accept_fallback_poll — Fallback de aceite LinkedIn (Fase 2)
--    2x por dia em horários aleatorizados (10h e 15h ET)
SELECT cron.schedule(
  'ob_accept_fallback_poll_1',
  '0 14 * * 1-5',   -- 14h UTC = 10h ET (winter) / 9h ET (summer)
  $$ SELECT public.ob_accept_fallback_poll() $$
);
SELECT cron.schedule(
  'ob_accept_fallback_poll_2',
  '0 19 * * 1-5',   -- 19h UTC = 15h ET (winter) / 14h ET (summer)
  $$ SELECT public.ob_accept_fallback_poll() $$
);

-- 5. Reset diário de contadores de email_senders
--    Todo dia às 05:00 UTC (antes do primeiro ob_tick)
SELECT cron.schedule(
  'email_senders_daily_reset',
  '5 5 * * *',
  $$ SELECT public.email_senders_daily_reset() $$
);

-- 6. li_cancel_stale_invites — Cancela convites pendentes > 21 dias (Fase 2)
--    Toda segunda-feira às 06h UTC
SELECT cron.schedule(
  'li_cancel_stale_invites',
  '0 6 * * 1',
  $$ SELECT net.http_post(
       url     := current_setting('app.unipile_push_url', TRUE),
       headers := jsonb_build_object(
         'Authorization','Bearer ' || current_setting('app.service_role_key', TRUE),
         'X-Luby-Secret', current_setting('app.li_push_secret', TRUE),
         'Content-Type','application/json'
       ),
       body    := '{"action":"cancel_stale_invites","days_old":21}'::TEXT
     ) $$
);


-- ─────────────────────────────────────────────────────────────
-- VERIFICAÇÃO
-- ─────────────────────────────────────────────────────────────
-- Após executar, confirmar com:
-- SELECT jobname, schedule, command, active FROM cron.job ORDER BY jobname;
