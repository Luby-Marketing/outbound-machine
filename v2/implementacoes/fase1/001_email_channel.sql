-- ============================================================
-- MIGRATION 001 — Canal Email  (CORRIGIDO — Fase 1)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- Correções embutidas vs rascunho: #8 (caps atômicos), #16 (regex slug),
--   #17 (FKs), + coluna email_outbox.lead_id (robustez do webhook).
-- Idempotente e aditivo. NÃO toca no li_*.
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- TEMPLATES DE EMAIL
-- Convenção de slug: {canal}-{propósito}-{modo}-v{n}  (ex.: em-offer-tpl-v1)
-- #16: regex permissiva o suficiente p/ propósitos multi-segmento
--      (em-follow-up-ai-v1) mantendo o formato canal/…/vN.
-- Imutável: mudança de copy = novo slug.
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_email_templates (
  id           TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  subject      TEXT NOT NULL,
  body_html    TEXT NOT NULL,
  variables    TEXT[]        DEFAULT '{}',
  created_at   TIMESTAMPTZ   DEFAULT NOW(),
  CONSTRAINT chk_slug CHECK (id ~ '^em-[a-z0-9]+(-[a-z0-9]+)*-v[0-9]+$')
);

-- Trigger que impede UPDATE após inserção (imutabilidade)
CREATE OR REPLACE FUNCTION public._fn_block_template_update()
RETURNS TRIGGER LANGUAGE plpgsql
SET search_path = public AS $$
BEGIN
  RAISE EXCEPTION 'ob_email_templates is immutable. Create a new slug instead.';
END;
$$;

DROP TRIGGER IF EXISTS trg_block_template_update ON public.ob_email_templates;
CREATE TRIGGER trg_block_template_update
  BEFORE UPDATE ON public.ob_email_templates
  FOR EACH ROW EXECUTE FUNCTION public._fn_block_template_update();


-- ─────────────────────────────────────────────────────────────
-- SENDERS DE EMAIL
-- reply_to_email é OBRIGATÓRIO e explícito (sem default footgun):
--   deve apontar p/ uma caixa monitorada (Zoho) do poller de replies.
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.email_senders (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  display_name        TEXT          NOT NULL,
  from_email          TEXT          NOT NULL UNIQUE,
  reply_to_email      TEXT          NOT NULL,       -- caixa Zoho monitorada (Reply-To)
  resend_domain       TEXT          NOT NULL,       -- domínio verificado no Resend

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
-- EMAIL OUTBOX  — ledger de execução por step de email (análogo ao li_outbox)
-- +lead_id (denormalizado p/ o webhook não depender de join)
-- FK template_id → ob_email_templates (mesma migration, tabela já existe acima).
-- FK ob_enrollment_id/ob_step_id são adicionadas em 002 (após aquelas tabelas).
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.email_outbox (
  id                  UUID          PRIMARY KEY DEFAULT gen_random_uuid(),
  ob_enrollment_id    UUID          NOT NULL,     -- → ob_enrollments.id (FK em 002)
  ob_step_id          UUID          NOT NULL,     -- → ob_steps.id       (FK em 002)
  lead_id             UUID,                        -- → ob_leads.id (snapshot p/ webhook)
  template_id         TEXT          NOT NULL REFERENCES public.ob_email_templates(id),
  sender_id           UUID          NOT NULL REFERENCES public.email_senders(id),
  lead_email          TEXT          NOT NULL,

  -- Copy renderizada (preenchida pelo email-push antes do envio)
  subject_rendered    TEXT          NOT NULL DEFAULT '',
  body_rendered       TEXT          NOT NULL DEFAULT '',

  -- Correlação Resend + reply
  resend_email_id     TEXT          UNIQUE,
  -- Message-ID: <{ob_enrollment_id}-{ob_step_id}@{from_domain}>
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

CREATE INDEX IF NOT EXISTS idx_email_outbox_enrollment
  ON public.email_outbox(ob_enrollment_id, ob_step_id);
CREATE INDEX IF NOT EXISTS idx_email_outbox_resend
  ON public.email_outbox(resend_email_id) WHERE resend_email_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_email_outbox_msgid
  ON public.email_outbox(message_id_header) WHERE message_id_header IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_email_outbox_recovery
  ON public.email_outbox(status, created_at) WHERE status IN ('queued','sending');
CREATE INDEX IF NOT EXISTS idx_email_outbox_sender_day
  ON public.email_outbox(sender_id, sent_at) WHERE sent_at IS NOT NULL;


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO: Reset diário de contadores (belt-and-suspenders).
-- Com ob_email_try_reserve fazendo o rollover inline, este cron é
-- OPCIONAL. Mantido p/ observabilidade/uso manual; NÃO agendado em 005.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.email_senders_daily_reset()
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
BEGIN
  UPDATE public.email_senders
  SET today_sent_count = 0,
      last_reset_date  = CURRENT_DATE
  WHERE last_reset_date < CURRENT_DATE
     OR last_reset_date IS NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.email_senders_daily_reset() FROM anon, authenticated, public;


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO (read-only): disponibilidade do sender — p/ diagnóstico/UI.
-- O gate REAL de envio é ob_email_try_reserve (atômico). Esta é só leitura.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_email_sender_available(p_sender_id UUID)
RETURNS TABLE(ok BOOLEAN, reason TEXT)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  s public.email_senders;
BEGIN
  SELECT * INTO s FROM public.email_senders WHERE id = p_sender_id;

  IF NOT FOUND OR s.status <> 'active' THEN
    RETURN QUERY SELECT FALSE, 'sender_inactive'; RETURN;
  END IF;
  IF s.today_sent_count >= s.daily_limit THEN
    RETURN QUERY SELECT FALSE, 'daily_limit_reached'; RETURN;
  END IF;
  IF s.reputation_score < 70 AND s.today_sent_count >= (s.daily_limit / 2) THEN
    RETURN QUERY SELECT FALSE, 'reputation_throttle'; RETURN;
  END IF;
  IF s.last_sent_at IS NOT NULL
     AND EXTRACT(EPOCH FROM (NOW() - s.last_sent_at)) / 60 < s.min_interval_min THEN
    RETURN QUERY SELECT FALSE, 'min_interval_not_elapsed'; RETURN;
  END IF;

  RETURN QUERY SELECT TRUE, NULL::TEXT;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_email_sender_available(UUID) FROM anon, authenticated, public;


-- ─────────────────────────────────────────────────────────────
-- FUNÇÃO: RESERVA ATÔMICA de um slot de envio (#8).
-- Substitui o par check+increment não-atômico. Num único UPDATE
-- (sob row-lock) faz: rollover do dia no fuso da campanha, gate de
-- cap (metade se reputação < 70), gate de min_interval, e incrementa.
-- Retorna TRUE se reservou; FALSE se cap/intervalo/inativo.
-- Direção conservadora: se o envio depois falhar de vez, o slot fica
-- "gasto" (subconta capacidade) — seguro p/ warmup.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_email_try_reserve(
  p_sender_id UUID,
  p_timezone  TEXT DEFAULT 'America/New_York'
)
RETURNS BOOLEAN
LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_today DATE := (NOW() AT TIME ZONE p_timezone)::DATE;
  v_ok    BOOLEAN;
BEGIN
  UPDATE public.email_senders s
  SET
    today_sent_count = CASE WHEN s.last_reset_date IS DISTINCT FROM v_today
                            THEN 1 ELSE s.today_sent_count + 1 END,
    last_reset_date  = v_today,
    last_sent_at     = NOW()
  WHERE s.id = p_sender_id
    AND s.status = 'active'
    -- cap (usa a contagem PRÉ-update; 0 se virou o dia)
    AND (CASE WHEN s.last_reset_date IS DISTINCT FROM v_today THEN 0
              ELSE s.today_sent_count END)
        < (CASE WHEN COALESCE(s.reputation_score,100) < 70
                THEN s.daily_limit / 2 ELSE s.daily_limit END)
    -- min_interval (dispensado no 1º envio do dia / nunca enviou)
    AND (
      s.last_sent_at IS NULL
      OR s.last_reset_date IS DISTINCT FROM v_today
      OR EXTRACT(EPOCH FROM (NOW() - s.last_sent_at)) / 60 >= s.min_interval_min
    )
  RETURNING TRUE INTO v_ok;

  RETURN COALESCE(v_ok, FALSE);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_email_try_reserve(UUID, TEXT) FROM anon, authenticated, public;


-- ─────────────────────────────────────────────────────────────
-- SEED: template de exemplo (idempotente)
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
ON CONFLICT (id) DO NOTHING;
