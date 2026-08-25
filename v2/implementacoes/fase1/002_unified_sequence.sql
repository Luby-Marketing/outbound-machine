-- ============================================================
-- MIGRATION 002 — Sequência Unificada (ob_*)  (CORRIGIDO — Fase 1)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- Correções: FKs de integridade com ON DELETE coerente (teardown de
--   campanha/lead limpo) + FKs diferidas do email_outbox (#17).
-- Aditivo/idempotente. NÃO toca no li_*.
-- ============================================================

-- ── CAMPANHAS ────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_campaigns (
  id                      UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  name                    TEXT    NOT NULL,
  description             TEXT,
  status                  TEXT    NOT NULL DEFAULT 'draft'
                          CHECK (status IN ('draft','active','paused','completed','archived')),
  -- Janela de envio (por campanha — resolve #4: nada de ET hardcoded)
  active_days             INTEGER[] NOT NULL DEFAULT '{1,2,3,4,5}',
  start_hour              INTEGER   NOT NULL DEFAULT 9  CHECK (start_hour BETWEEN 0 AND 23),
  end_hour                INTEGER   NOT NULL DEFAULT 18 CHECK (end_hour   BETWEEN 0 AND 23),
  timezone                TEXT      NOT NULL DEFAULT 'America/New_York',
  -- Comportamento
  stop_on_reply           BOOLEAN   NOT NULL DEFAULT TRUE,
  stop_on_bounce          BOOLEAN   NOT NULL DEFAULT TRUE,
  -- LinkedIn (herdado da Cadência Rodrigo — usado só na Fase 2)
  invite_note_mode        TEXT      NOT NULL DEFAULT 'none'
                          CHECK (invite_note_mode IN ('none','generic','copy')),
  generic_connection_note TEXT,
  created_by              TEXT,
  created_at              TIMESTAMPTZ DEFAULT NOW(),
  updated_at              TIMESTAMPTZ DEFAULT NOW(),
  CONSTRAINT chk_generic_note
    CHECK (invite_note_mode <> 'generic' OR generic_connection_note IS NOT NULL),
  CONSTRAINT chk_hour_order CHECK (end_hour > start_hour)
);

-- ── SENDERS POR CAMPANHA ─────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_campaign_senders (
  id                    UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id           UUID    NOT NULL REFERENCES public.ob_campaigns(id) ON DELETE CASCADE,
  email_sender_id       UUID    REFERENCES public.email_senders(id) ON DELETE CASCADE,
  linkedin_account_id   TEXT,     -- → li_senders.unipile_account_id (Fase 2)
  rotation_strategy     TEXT    NOT NULL DEFAULT 'round_robin'
                        CHECK (rotation_strategy IN ('round_robin','first_available')),
  is_active             BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT chk_has_sender
    CHECK (email_sender_id IS NOT NULL OR linkedin_account_id IS NOT NULL)
);

-- ── SEQUÊNCIAS (A/B — Fase 4) ────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_sequences (
  id           UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id  UUID    NOT NULL REFERENCES public.ob_campaigns(id) ON DELETE CASCADE,
  name         TEXT    NOT NULL DEFAULT 'Sequência A',
  version      TEXT    NOT NULL DEFAULT 'A' CHECK (version IN ('A','B')),
  is_active    BOOLEAN NOT NULL DEFAULT TRUE,
  created_at   TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (campaign_id, version)
);

-- ── STEPS — grafo de adjacência (árvore c/ branching) ────────
CREATE TABLE IF NOT EXISTS public.ob_steps (
  id                UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  sequence_id       UUID    NOT NULL REFERENCES public.ob_sequences(id) ON DELETE CASCADE,
  parent_step_id    UUID    REFERENCES public.ob_steps(id) ON DELETE CASCADE,
  branch_direction  TEXT    CHECK (branch_direction IN ('yes','no')),
  sort_order        INTEGER NOT NULL DEFAULT 0,
  type              TEXT    NOT NULL CHECK (type IN (
    'email',
    'linkedin_visit','linkedin_invite','linkedin_message','linkedin_inmail',
    'linkedin_react_post','linkedin_comment_post','linkedin_reply_comment',
    'wait','condition','end'
  )),
  content           JSONB   NOT NULL DEFAULT '{}',
  is_active   BOOLEAN     NOT NULL DEFAULT TRUE,
  created_at  TIMESTAMPTZ DEFAULT NOW(),
  updated_at  TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ob_steps_tree
  ON public.ob_steps(sequence_id, parent_step_id, sort_order);

-- ── LEADS ────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_leads (
  id                  UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  people_id           UUID,             -- → people.id (nullable)
  first_name          TEXT,
  last_name           TEXT,
  email               TEXT,
  linkedin_url        TEXT,
  company             TEXT,
  title               TEXT,
  variables           JSONB   DEFAULT '{}',
  hubspot_contact_id  TEXT,
  unsubscribed        BOOLEAN NOT NULL DEFAULT FALSE,
  unsubscribed_at     TIMESTAMPTZ,
  hard_bounced        BOOLEAN NOT NULL DEFAULT FALSE,
  do_not_contact      BOOLEAN NOT NULL DEFAULT FALSE,
  created_at          TIMESTAMPTZ DEFAULT NOW(),
  updated_at          TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ob_leads_email    ON public.ob_leads(email)        WHERE email IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ob_leads_linkedin ON public.ob_leads(linkedin_url) WHERE linkedin_url IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ob_leads_people   ON public.ob_leads(people_id)    WHERE people_id IS NOT NULL;

-- ── ENROLLMENTS — state machine por lead × campanha ──────────
CREATE TABLE IF NOT EXISTS public.ob_enrollments (
  id                          UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id                     UUID    NOT NULL REFERENCES public.ob_leads(id) ON DELETE CASCADE,
  campaign_id                 UUID    NOT NULL REFERENCES public.ob_campaigns(id) ON DELETE CASCADE,
  sequence_id                 UUID    NOT NULL REFERENCES public.ob_sequences(id) ON DELETE CASCADE,
  assigned_email_sender_id    UUID    REFERENCES public.email_senders(id) ON DELETE SET NULL,
  assigned_linkedin_account   TEXT,   -- → li_senders.unipile_account_id (Fase 2)
  status                      TEXT    NOT NULL DEFAULT 'enrolled'
                              CHECK (status IN (
                                'enrolled','active','waiting',
                                'completed','replied','bounced',
                                'unsubscribed','do_not_contact','error'
                              )),
  current_step_id             UUID    REFERENCES public.ob_steps(id) ON DELETE SET NULL,
  next_step_id                UUID    REFERENCES public.ob_steps(id) ON DELETE SET NULL,
  next_run_at                 TIMESTAMPTZ,
  steps_executed              INTEGER NOT NULL DEFAULT 0,
  steps_skipped               INTEGER NOT NULL DEFAULT 0,
  retry_count                 INTEGER NOT NULL DEFAULT 0,
  active_li_outbox_id         UUID,   -- → li_outbox.id (Fase 2)
  enrolled_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  launched_at                 TIMESTAMPTZ,
  completed_at                TIMESTAMPTZ,
  replied_at                  TIMESTAMPTZ,
  error_at                    TIMESTAMPTZ,
  error_reason                TEXT,
  UNIQUE (lead_id, campaign_id)
);

CREATE INDEX IF NOT EXISTS idx_ob_enrollments_ready
  ON public.ob_enrollments(next_run_at, status) WHERE status IN ('active','waiting');
CREATE INDEX IF NOT EXISTS idx_ob_enrollments_lead
  ON public.ob_enrollments(lead_id, campaign_id);

-- ── ACTIVITIES — event log append-only ───────────────────────
CREATE TABLE IF NOT EXISTS public.ob_activities (
  id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id   UUID        NOT NULL REFERENCES public.ob_enrollments(id) ON DELETE CASCADE,
  lead_id         UUID        NOT NULL,
  campaign_id     UUID        NOT NULL REFERENCES public.ob_campaigns(id) ON DELETE CASCADE,
  step_id         UUID        REFERENCES public.ob_steps(id) ON DELETE SET NULL,
  channel         TEXT        CHECK (channel IN ('email','linkedin','system')),
  event_type      TEXT        NOT NULL,
  payload         JSONB       NOT NULL DEFAULT '{}',
  external_id     TEXT,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_ob_activities_enrollment
  ON public.ob_activities(enrollment_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ob_activities_lead
  ON public.ob_activities(lead_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ob_activities_campaign
  ON public.ob_activities(campaign_id, event_type, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_ob_activities_external
  ON public.ob_activities(external_id) WHERE external_id IS NOT NULL;

-- ── SUPRESSÃO GLOBAL ─────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_suppression (
  id         UUID  PRIMARY KEY DEFAULT gen_random_uuid(),
  type       TEXT  NOT NULL CHECK (type IN ('email','domain','linkedin_url')),
  value      TEXT  NOT NULL,
  reason     TEXT  CHECK (reason IN ('unsubscribe','bounce','complaint','manual','concorrente')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (type, value)
);

-- ── FKs DIFERIDAS do email_outbox (#17) — tabelas alvo agora existem ──
DO $fk$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_email_outbox_enrollment') THEN
    ALTER TABLE public.email_outbox
      ADD CONSTRAINT fk_email_outbox_enrollment
      FOREIGN KEY (ob_enrollment_id) REFERENCES public.ob_enrollments(id) ON DELETE CASCADE;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_email_outbox_step') THEN
    ALTER TABLE public.email_outbox
      ADD CONSTRAINT fk_email_outbox_step
      FOREIGN KEY (ob_step_id) REFERENCES public.ob_steps(id) ON DELETE CASCADE;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_email_outbox_lead') THEN
    ALTER TABLE public.email_outbox
      ADD CONSTRAINT fk_email_outbox_lead
      FOREIGN KEY (lead_id) REFERENCES public.ob_leads(id) ON DELETE SET NULL;
  END IF;
END
$fk$;

-- ── VIEWS DE RELATÓRIO (security_invoker → respeitam a RLS do chamador) ──
CREATE OR REPLACE VIEW public.ob_campaign_funnel
  WITH (security_invoker = true) AS
SELECT
  c.id                                                          AS campaign_id,
  c.name                                                        AS campaign_name,
  c.status                                                      AS campaign_status,
  COUNT(DISTINCT e.id) FILTER (WHERE e.status <> 'enrolled')    AS total_launched,
  COUNT(DISTINCT a.enrollment_id)
    FILTER (WHERE a.event_type = 'email_sent')                  AS total_emailed,
  COUNT(DISTINCT a.enrollment_id)
    FILTER (WHERE a.event_type = 'email_opened')                AS total_opened,
  COUNT(DISTINCT a.enrollment_id)
    FILTER (WHERE a.event_type IN ('email_replied','li_message_replied'))
                                                                AS total_replied,
  COUNT(DISTINCT e.id) FILTER (WHERE e.status = 'completed')    AS total_completed,
  COUNT(DISTINCT e.id) FILTER (WHERE e.status = 'error')        AS total_errors,
  ROUND(
    100.0 * COUNT(DISTINCT a.enrollment_id)
      FILTER (WHERE a.event_type IN ('email_replied','li_message_replied'))
    / NULLIF(COUNT(DISTINCT a.enrollment_id) FILTER (WHERE a.event_type = 'email_sent'), 0)
  , 1)                                                          AS reply_rate_pct
FROM public.ob_campaigns c
LEFT JOIN public.ob_enrollments e ON e.campaign_id = c.id
LEFT JOIN public.ob_activities  a ON a.campaign_id = c.id
GROUP BY c.id, c.name, c.status;

CREATE OR REPLACE VIEW public.ob_enrollment_detail
  WITH (security_invoker = true) AS
SELECT
  e.id, e.status, e.next_run_at, e.steps_executed, e.steps_skipped,
  e.enrolled_at, e.replied_at, e.error_reason,
  l.first_name, l.last_name, l.email, l.company,
  s.type   AS current_step_type,
  ns.type  AS next_step_type,
  c.name   AS campaign_name
FROM public.ob_enrollments e
LEFT JOIN public.ob_leads     l  ON l.id = e.lead_id
LEFT JOIN public.ob_steps     s  ON s.id = e.current_step_id
LEFT JOIN public.ob_steps     ns ON ns.id = e.next_step_id
LEFT JOIN public.ob_campaigns c  ON c.id = e.campaign_id;
