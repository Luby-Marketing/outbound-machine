-- ============================================================
-- MIGRATION 001 — Canal Email
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- Fase: 1
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- TEMPLATES DE EMAIL
-- Slug: em-{propósito}-{modo}-v{n}
-- Ex.: em-offer-tpl-v1, em-cold-ai-v1
-- Regra: imutável — mudança de copy = novo slug
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_email_templates (
  id           TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  subject      TEXT NOT NULL,
  body_html    TEXT NOT NULL,
  variables    TEXT[]        DEFAULT '{}',
  created_at   TIMESTAMPTZ   DEFAULT NOW(),
  CONSTRAINT chk_slug CHECK (id ~ '^em-[a-z0-9]+-[a-z]+-v[0-9]+$')
);

-- Trigger que impede UPDATE após inserção (imutabilidade)
CREATE OR REPLACE FUNCTION _fn_block_template_update()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'ob_email_templates is immutable. Create a new slug instead.';
END;
$$;

CREATE TRIGGER trg_block_template_update
  BEFORE UPDATE ON public.ob_email_templates
  FOR EACH ROW EXECUTE FUNCTION _fn_block_template_update();


-- ─────────────────────────────────────────────────────────────
-- SENDERS DE EMAIL
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.email_senders (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  display_name        TEXT          NOT NULL,
  from_email          TEXT          NOT NULL UNIQUE,
  reply_to_email      TEXT          NOT NULL DEFAULT 'outbound-replies@luby.com.br',
  resend_domain       TEXT          NOT NULL,      -- domínio verificado no Resend

  -- Rate limiting (análogo aos caps de li_senders)
  daily_limit         INTEGER       NOT NULL DEFAULT 80,
  min_interval_min    INTEGER       NOT NULL DEFAULT 10,
  today_sent_count    INTEGER       NOT NULL DEFAULT 0,
  last_sent_at        TIMESTAMPTZ,
  last_reset_date     DATE,

  -- Saúde / reputação
  reputation_score    NUMERIC(5,2)  DEFAULT 100.00 CHECK (reputation_score BETWEEN 0 AND 100),
  warmup_active       BOOLEAN       DEFAULT FALSE,
  status              TEXT          NOT NULL DEFAULT 'active'
                      CHECK (status IN ('active','paused','suspended')),
  notes               TEXT,
  created_at          TIMESTAMPTZ   DEFAULT NOW()
);

-- ─────────────────────────────────────────────────────────────
-- EMAIL OUTBOX
-- Ledger de execução por step de email — análogo ao li_outbox
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.email_outbox (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  ob_enrollment_id    UUID          NOT NULL,     -- → ob_enrollments.id (Fase 1: sem FK ainda)
  ob_step_id          UUID          NOT NULL,     -- → ob_steps.id
  template_id         TEXT          NOT NULL,     -- → ob_email_templates.id (slug)
  sender_id           UUID          NOT NULL REFERENCES public.email_senders(id),
  lead_email          TEXT          NOT NULL,

  -- Copy renderizada (após Liquid render — gravada antes do envio)
  subject_rendered    TEXT          NOT NULL,
  body_rendered       TEXT          NOT NULL,

  -- Correlação Resend
  resend_email_id     TEXT          UNIQUE,
  -- Correlação reply (header SMTP injetado)
  -- Formato: <{ob_enrollment_id}-{ob_step_id}@outboundmachine.luby.com.br>
  message_id_header   TEXT          UNIQUE,

  -- Estado
  status              TEXT          NOT NULL DEFAULT 'queued'
                      CHECK (status IN (
                        'queued','sending','sent','delivered',
                        'opened','clicked','replied',
                        'failed','bounced_hard','bounced_soft','complained'
                      )),
  attempts            SMALLINT      NOT NULL DEFAULT 0,
  error_message       TEXT,

  -- Timestamps por evento
  sent_at             TIMESTAMPTZ,
  delivered_at        TIMESTAMPTZ,
  opened_at           TIMESTAMPTZ,
  clicked_at          TIMESTAMPTZ,
  replied_at          TIMESTAMPTZ,
  bounced_at          TIMESTAMPTZ,
  bounce_type         TEXT,

  created_at          TIMESTAMPTZ   DEFAULT NOW(),
  updated_at          TIMESTAMPTZ   DEFAULT NOW()
);

CREATE INDEX idx_email_outbox_enrollment
  ON public.email_outbox(ob_enrollment_id, ob_step_id);
CREATE INDEX idx_email_outbox_resend
  ON public.email_outbox(resend_email_id) WHERE resend_email_id IS NOT NULL;
CREATE INDEX idx_email_outbox_msgid
  ON public.email_outbox(message_id_header) WHERE message_id_header IS NOT NULL;
-- Índice para recovery job (queued antigos)
CREATE INDEX idx_email_outbox_recovery
  ON public.email_outbox(status, created_at) WHERE status IN ('queued','sending');


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO: Reset diário de contadores de email_senders
-- Chamada via pg_cron todo dia às 00:05 (antes do primeiro ob_tick)
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.email_senders_daily_reset()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  UPDATE public.email_senders
  SET today_sent_count = 0,
      last_reset_date  = CURRENT_DATE
  WHERE last_reset_date < CURRENT_DATE
     OR last_reset_date IS NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.email_senders_daily_reset FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO: Verificar disponibilidade de sender de email
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_email_sender_available(p_sender_id UUID)
RETURNS TABLE(ok BOOLEAN, reason TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  s public.email_senders;
BEGIN
  SELECT * INTO s FROM public.email_senders WHERE id = p_sender_id;

  IF NOT FOUND OR s.status != 'active' THEN
    RETURN QUERY SELECT FALSE, 'sender_inactive';
    RETURN;
  END IF;

  IF s.today_sent_count >= s.daily_limit THEN
    RETURN QUERY SELECT FALSE, 'daily_limit_reached';
    RETURN;
  END IF;

  -- Throttle por reputação: abaixo de 70, reduz para metade
  IF s.reputation_score < 70 AND s.today_sent_count >= (s.daily_limit / 2) THEN
    RETURN QUERY SELECT FALSE, 'reputation_throttle';
    RETURN;
  END IF;

  -- Intervalo mínimo entre envios
  IF s.last_sent_at IS NOT NULL
     AND EXTRACT(EPOCH FROM (NOW() - s.last_sent_at)) / 60 < s.min_interval_min THEN
    RETURN QUERY SELECT FALSE, 'min_interval_not_elapsed';
    RETURN;
  END IF;

  RETURN QUERY SELECT TRUE, NULL::TEXT;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_email_sender_available FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO: Incrementar contador de envios do sender
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_increment_email_count(p_sender_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
BEGIN
  UPDATE public.email_senders
  SET today_sent_count = today_sent_count + 1,
      last_sent_at     = NOW()
  WHERE id = p_sender_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_increment_email_count FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- SEED: template de exemplo
-- ─────────────────────────────────────────────────────────────
INSERT INTO public.ob_email_templates (id, name, subject, body_html, variables)
VALUES (
  'em-offer-tpl-v1',
  'Oferta principal — Luby (template)',
  'Quick question, {{ firstName | default: "there" }}',
  '<p>Hi {{ firstName | default: "there" }},</p>
<p>I came across {{ company | default: "your company" }} and noticed
{% if title contains "CTO" or title contains "VP" %}
  you''re leading the engineering side of things —
{% else %}
  your team is doing interesting work in tech —
{% endif %}
wanted to reach out directly.</p>
<p>We''re Luby, a Brazilian software engineering firm with 220+ engineers
focused on fintech and healthtech. We help companies like yours scale
development without the overhead of full-time hiring.</p>
<p>Worth a 15-minute call this week?</p>
<p>{{ senderName | default: "The Luby Team" }}</p>',
  ARRAY['firstName','company','title','senderName']
)
ON CONFLICT DO NOTHING;
