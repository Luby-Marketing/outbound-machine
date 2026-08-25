-- ============================================================
-- MIGRATION 006 — Caixas de RESPOSTA multi-inbox (Fase 1)
-- Muitas caixas de envio (email_senders.reply_to_email por linha, +owner)
-- → agrupadas em poucas caixas de resposta (uma por pessoa), lidas pelo poller.
-- A senha (app password) de cada caixa fica num Edge Function secret; a tabela
-- guarda só o NOME do secret (nunca a senha).
-- ============================================================

-- dono/persona da caixa de envio (organizacional; agrupa por pessoa)
ALTER TABLE public.email_senders ADD COLUMN IF NOT EXISTS owner TEXT;

-- Config das caixas de RESPOSTA (o poller itera as ativas)
CREATE TABLE IF NOT EXISTS public.ob_reply_mailboxes (
  email             TEXT PRIMARY KEY,              -- endereço de resposta (= email_senders.reply_to_email)
  imap_host         TEXT NOT NULL DEFAULT 'imap.zoho.com',
  imap_port         INTEGER NOT NULL DEFAULT 993,
  imap_user         TEXT NOT NULL,                 -- login IMAP (normalmente = email)
  imap_secret_name  TEXT NOT NULL,                 -- NOME do Edge Function secret c/ a app password
  owner             TEXT,                          -- pessoa dona (Maise, Carol...)
  active            BOOLEAN NOT NULL DEFAULT TRUE,
  notes             TEXT,
  created_at        TIMESTAMPTZ DEFAULT NOW(),
  updated_at        TIMESTAMPTZ DEFAULT NOW()
);
ALTER TABLE public.ob_reply_mailboxes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS team_read ON public.ob_reply_mailboxes;
CREATE POLICY team_read ON public.ob_reply_mailboxes FOR SELECT TO authenticated USING (public.is_luby_team());

-- Helper: reply_to usados nos senders SEM caixa de resposta ativa configurada
-- (mostra o que ainda falta ter IMAP p/ o poller conseguir ler as respostas).
CREATE OR REPLACE VIEW public.ob_reply_mailboxes_missing
  WITH (security_invoker = true) AS
SELECT DISTINCT s.reply_to_email
FROM public.email_senders s
WHERE s.reply_to_email IS NOT NULL AND s.status = 'active'
  AND NOT EXISTS (
    SELECT 1 FROM public.ob_reply_mailboxes r
    WHERE r.active AND LOWER(r.email) = LOWER(s.reply_to_email));

-- Seed: a caixa central que a Karime já configurou (reaproveita o secret IMAP_REPLY_PASS).
-- Pode desativar/trocar quando migrar p/ caixas por pessoa.
INSERT INTO public.ob_reply_mailboxes(email, imap_host, imap_port, imap_user, imap_secret_name, owner, notes)
VALUES ('noreply@nearsmarter.com','imap.zoho.com',993,'noreply@nearsmarter.com','IMAP_REPLY_PASS','admin',
        'Caixa inicial de smoke; reaproveita o Edge secret IMAP_REPLY_PASS.')
ON CONFLICT (email) DO NOTHING;
