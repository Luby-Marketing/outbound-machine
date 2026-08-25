-- ============================================================
-- MIGRATION 005 — Segurança (RLS) — sem cron  (CORRIGIDO — Fase 1)
-- Correções: sem GUC de service-role (#3 — usamos Vault/x-ob-secret no ob_tick);
--   activities append-only REALMENTE service-only (#): sem policy de INSERT p/
--   anon/authenticated; NENHUM cron agendado (DESLIGADO até o smoke passar).
-- ============================================================

-- ── Helper de autorização (Google OAuth do time) ────────────
-- Em public (o schema auth é do supabase_auth_admin; migration não pode criar lá).
CREATE OR REPLACE FUNCTION public.is_luby_team()
RETURNS BOOLEAN LANGUAGE sql STABLE
SET search_path = public AS $$
  SELECT COALESCE(
    (auth.jwt() ->> 'email') LIKE '%@luby.com.br'
    OR (auth.jwt() ->> 'email') LIKE '%@nearsmarter.com',
    FALSE)
$$;

-- ── RLS: leitura = time; escrita = service_role (via SECURITY DEFINER) ──
DO $rls$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'public.ob_campaigns','public.ob_sequences','public.ob_steps',
    'public.ob_campaign_senders','public.ob_leads','public.ob_enrollments',
    'public.ob_suppression','public.ob_email_templates',
    'public.email_senders','public.email_outbox'
  ] LOOP
    EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('DROP POLICY IF EXISTS team_read ON %s', t);
    EXECUTE format('CREATE POLICY team_read ON %s FOR SELECT TO authenticated USING (public.is_luby_team())', t);
  END LOOP;
END
$rls$;

-- ── ob_activities: append-only, escrita só service_role ─────
ALTER TABLE public.ob_activities ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS team_read   ON public.ob_activities;
DROP POLICY IF EXISTS append_only ON public.ob_activities;
CREATE POLICY team_read   ON public.ob_activities FOR SELECT TO authenticated USING (public.is_luby_team());
CREATE POLICY append_only ON public.ob_activities FOR INSERT TO service_role WITH CHECK (TRUE);
-- Sem policy de UPDATE/DELETE = negado a todos (append-only). service_role faz BYPASSRLS.

-- ─────────────────────────────────────────────────────────────
-- CRON — NADA agendado nesta migration (DESLIGADO).
-- Go-live (rodar SÓ após o smoke passar):
--
--   SELECT cron.schedule('ob_tick','*/10 * * * 1-5',
--          $$ SELECT public.ob_tick(false, 50, false) $$);
--   SELECT cron.schedule('email_reply_check','*/5 * * * 1-5',
--          $$ SELECT net.http_post(
--               url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-reply-check',
--               headers := jsonb_build_object('Content-Type','application/json','x-ob-secret',
--                          (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='OB_PUSH_SECRET')),
--               body := '{}'::jsonb, timeout_milliseconds := 30000) $$);
--
-- Padrão idempotente p/ (re)agendar (#15):
--   DO $$ BEGIN
--     IF EXISTS (SELECT 1 FROM cron.job WHERE jobname='ob_tick') THEN
--       PERFORM cron.unschedule('ob_tick'); END IF;
--   END $$;
-- ─────────────────────────────────────────────────────────────
