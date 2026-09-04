-- Índices de email_outbox (Fase 2A / A.2) — APLICADOS no nearsmart em 2026-09-04.
-- ⚠️ CONCURRENTLY: NÃO roda em transação. Rodar cada statement solto (não em BEGIN...COMMIT).
-- Pré-check antes do UNIQUE: 0 grupos duplicados em message_id_header (23.230/23.230 preenchidos).
CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS ux_email_outbox_message_id_header
  ON public.email_outbox (message_id_header);

CREATE INDEX CONCURRENTLY IF NOT EXISTS ix_email_outbox_lead_email_sent
  ON public.email_outbox (lower(lead_email), sent_at DESC);
