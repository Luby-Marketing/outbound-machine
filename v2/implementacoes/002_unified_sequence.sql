-- ============================================================
-- MIGRATION 002 — Sequência Unificada (ob_*)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- Fase: 1
-- ============================================================


-- ─────────────────────────────────────────────────────────────
-- CAMPANHAS
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_campaigns (
  id                      UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  name                    TEXT    NOT NULL,
  description             TEXT,
  status                  TEXT    NOT NULL DEFAULT 'draft'
                          CHECK (status IN ('draft','active','paused','completed','archived')),

  -- Agenda de envio (sending days)
  active_days             INTEGER[] NOT NULL DEFAULT '{1,2,3,4,5}',
  start_hour              INTEGER   NOT NULL DEFAULT 9  CHECK (start_hour BETWEEN 0 AND 23),
  end_hour                INTEGER   NOT NULL DEFAULT 18 CHECK (end_hour   BETWEEN 0 AND 23),
  timezone                TEXT      NOT NULL DEFAULT 'America/New_York',

  -- Comportamento
  stop_on_reply           BOOLEAN   NOT NULL DEFAULT TRUE,
  stop_on_bounce          BOOLEAN   NOT NULL DEFAULT TRUE,

  -- LinkedIn: mode herdado do LinkedIn Engine (Cadência Rodrigo)
  invite_note_mode        TEXT      NOT NULL DEFAULT 'none'
                          CHECK (invite_note_mode IN ('none','generic','copy')),
  generic_connection_note TEXT,

  created_by              TEXT,
  created_at              TIMESTAMPTZ DEFAULT NOW(),
  updated_at              TIMESTAMPTZ DEFAULT NOW(),

  CONSTRAINT chk_generic_note
    CHECK (invite_note_mode != 'generic' OR generic_connection_note IS NOT NULL),
  CONSTRAINT chk_hour_order
    CHECK (end_hour > start_hour)
);

-- ─────────────────────────────────────────────────────────────
-- SENDERS POR CAMPANHA
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_campaign_senders (
  id                    UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id           UUID    NOT NULL REFERENCES public.ob_campaigns(id) ON DELETE CASCADE,
  email_sender_id       UUID    REFERENCES public.email_senders(id),
  linkedin_account_id   TEXT,     -- → li_senders.unipile_account_id (Fase 2)
  rotation_strategy     TEXT    NOT NULL DEFAULT 'round_robin'
                        CHECK (rotation_strategy IN ('round_robin','first_available')),
  is_active             BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT chk_has_sender
    CHECK (email_sender_id IS NOT NULL OR linkedin_account_id IS NOT NULL)
);

-- ─────────────────────────────────────────────────────────────
-- SEQUÊNCIAS (versão A/B — Fase 4)
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_sequences (
  id           UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id  UUID    NOT NULL REFERENCES public.ob_campaigns(id) ON DELETE CASCADE,
  name         TEXT    NOT NULL DEFAULT 'Sequência A',
  version      TEXT    NOT NULL DEFAULT 'A' CHECK (version IN ('A','B')),
  is_active    BOOLEAN NOT NULL DEFAULT TRUE,
  created_at   TIMESTAMPTZ DEFAULT NOW(),
  UNIQUE (campaign_id, version)
);

-- ─────────────────────────────────────────────────────────────
-- STEPS — grafo de adjacência (lista de filhos por parent)
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_steps (
  id                UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  sequence_id       UUID    NOT NULL REFERENCES public.ob_sequences(id) ON DELETE CASCADE,

  -- Árvore
  parent_step_id    UUID    REFERENCES public.ob_steps(id),
  branch_direction  TEXT    CHECK (branch_direction IN ('yes','no')),
  sort_order        INTEGER NOT NULL DEFAULT 0,

  -- Tipo
  type              TEXT    NOT NULL CHECK (type IN (
    'email',
    'linkedin_visit',
    'linkedin_invite',
    'linkedin_message',
    'linkedin_inmail',
    'linkedin_react_post',    -- curtir post (requer li_screen_post automático antes)
    'linkedin_comment_post',  -- comentar post (Fase 3)
    'linkedin_reply_comment', -- responder comentário (Fase 3)
    'wait',
    'condition',
    'end'
  )),

  -- Conteúdo específico por tipo
  content           JSONB   NOT NULL DEFAULT '{}',
  /*
    email: {
      "template_id": "em-offer-tpl-v1",
      "sender_override_id": null
    }

    linkedin_visit: {}

    linkedin_invite: {
      "prompt_id": "li-offer-ai-v1"
      (invite_note_mode herdado de ob_campaigns)
    }

    linkedin_message | linkedin_inmail: {
      "prompt_id":  "li-offer-ai-v1",
      "inmail":     false
    }

    linkedin_react_post: {
      "reaction_type": "LIKE"  -- LIKE | PRAISE | APPRECIATION | EMPATHY | INTEREST | ENTERTAINMENT
    }

    linkedin_comment_post | linkedin_reply_comment: {
      "prompt_id": "li-comment-post-ai-v1"
    }

    wait: {
      "days": 2
    }

    condition: {
      "type":           "has_email" | "has_linkedin_url" | "custom_variable",
      "variable_name":  null,
      "expected_value": null
    }
  */

  is_active   BOOLEAN     NOT NULL DEFAULT TRUE,
  created_at  TIMESTAMPTZ DEFAULT NOW(),
  updated_at  TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_ob_steps_tree
  ON public.ob_steps(sequence_id, parent_step_id, sort_order);


-- ─────────────────────────────────────────────────────────────
-- LEADS
-- Nota: se leads já estão em public.people (V2), usar people.id
-- como ob_leads.people_id e criar a entrada aqui minimamente.
-- ─────────────────────────────────────────────────────────────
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

CREATE INDEX idx_ob_leads_email    ON public.ob_leads(email)        WHERE email IS NOT NULL;
CREATE INDEX idx_ob_leads_linkedin ON public.ob_leads(linkedin_url) WHERE linkedin_url IS NOT NULL;
CREATE INDEX idx_ob_leads_people   ON public.ob_leads(people_id)    WHERE people_id IS NOT NULL;


-- ─────────────────────────────────────────────────────────────
-- ENROLLMENTS — state machine por lead × campanha
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_enrollments (
  id                          UUID    PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id                     UUID    NOT NULL,   -- → ob_leads.id
  campaign_id                 UUID    NOT NULL REFERENCES public.ob_campaigns(id),
  sequence_id                 UUID    NOT NULL REFERENCES public.ob_sequences(id),

  -- Senders atribuídos no momento do enrollment (imutáveis)
  assigned_email_sender_id    UUID    REFERENCES public.email_senders(id),
  assigned_linkedin_account   TEXT,   -- → li_senders.unipile_account_id (Fase 2)

  -- State machine
  status                      TEXT    NOT NULL DEFAULT 'enrolled'
                              CHECK (status IN (
                                'enrolled','active','waiting',
                                'completed','replied','bounced',
                                'unsubscribed','do_not_contact','error'
                              )),

  -- Ponteiros de navegação
  current_step_id             UUID    REFERENCES public.ob_steps(id),
  next_step_id                UUID    REFERENCES public.ob_steps(id),
  next_run_at                 TIMESTAMPTZ,

  -- Contadores
  steps_executed              INTEGER NOT NULL DEFAULT 0,
  steps_skipped               INTEGER NOT NULL DEFAULT 0,
  retry_count                 INTEGER NOT NULL DEFAULT 0,

  -- Integração LinkedIn Engine (Fase 2)
  active_li_outbox_id         UUID,   -- → li_outbox.id

  -- Timeline
  enrolled_at                 TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  launched_at                 TIMESTAMPTZ,
  completed_at                TIMESTAMPTZ,
  replied_at                  TIMESTAMPTZ,
  error_at                    TIMESTAMPTZ,
  error_reason                TEXT,

  UNIQUE (lead_id, campaign_id)
);

-- Hot path: executado a cada ciclo do ob_tick()
CREATE INDEX idx_ob_enrollments_ready
  ON public.ob_enrollments(next_run_at, status)
  WHERE status IN ('active','waiting');

-- Lookup por lead
CREATE INDEX idx_ob_enrollments_lead
  ON public.ob_enrollments(lead_id, campaign_id);


-- ─────────────────────────────────────────────────────────────
-- ACTIVITIES — event log append-only
-- Fonte da verdade para relatórios, debug e reconstrução de estado
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_activities (
  id              UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id   UUID        NOT NULL REFERENCES public.ob_enrollments(id),
  lead_id         UUID        NOT NULL,
  campaign_id     UUID        NOT NULL REFERENCES public.ob_campaigns(id),
  step_id         UUID        REFERENCES public.ob_steps(id),
  channel         TEXT        CHECK (channel IN ('email','linkedin','system')),

  event_type      TEXT        NOT NULL,
  /*
    ── Email ─────────────────────────────────────────────────
    email_sent         email_delivered  email_opened   email_clicked
    email_replied      email_bounced_hard  email_bounced_soft
    email_complained   email_failed   email_unsubscribed

    ── LinkedIn ──────────────────────────────────────────────
    li_lookup_done        li_lookup_failed
    li_post_screened      (payload: safe, reason, post_id, post_text)
    li_visit_done         li_visit_failed
    li_invite_sent        li_invite_accepted  li_invite_failed
    li_message_sent       li_message_replied  li_message_failed
    li_react_done         li_react_failed
    li_comment_done       li_comment_failed
    li_accept_recovered   (detectado via fallback poll)

    ── Motor ─────────────────────────────────────────────────
    step_skipped        wait_started       condition_evaluated
    enrollment_started  enrollment_completed
    enrollment_stopped_reply     enrollment_stopped_bounce
    enrollment_stopped_unsubscribe  enrollment_error
    enrollment_retry
  */

  payload         JSONB       NOT NULL DEFAULT '{}',
  external_id     TEXT,   -- resend_email_id | li_outbox.id | unipile event ID
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Append-only via RLS (configurado em 004_security.sql)
CREATE INDEX idx_ob_activities_enrollment
  ON public.ob_activities(enrollment_id, created_at DESC);
CREATE INDEX idx_ob_activities_lead
  ON public.ob_activities(lead_id, created_at DESC);
CREATE INDEX idx_ob_activities_campaign
  ON public.ob_activities(campaign_id, event_type, created_at DESC);
CREATE INDEX idx_ob_activities_external
  ON public.ob_activities(external_id) WHERE external_id IS NOT NULL;


-- ─────────────────────────────────────────────────────────────
-- SUPRESSÃO GLOBAL
-- ─────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.ob_suppression (
  id         UUID  PRIMARY KEY DEFAULT gen_random_uuid(),
  type       TEXT  NOT NULL CHECK (type IN ('email','domain','linkedin_url')),
  value      TEXT  NOT NULL,
  reason     TEXT  CHECK (reason IN ('unsubscribe','bounce','manual','concorrente')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (type, value)
);

-- ─────────────────────────────────────────────────────────────
-- VIEWS DE RELATÓRIO
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE VIEW public.ob_campaign_funnel AS
SELECT
  c.id                                                           AS campaign_id,
  c.name                                                         AS campaign_name,
  c.status                                                       AS campaign_status,
  COUNT(DISTINCT e.id) FILTER (WHERE e.status != 'enrolled')    AS total_launched,
  COUNT(DISTINCT a.enrollment_id)
    FILTER (WHERE a.event_type = 'email_sent')                   AS total_emailed,
  COUNT(DISTINCT a.enrollment_id)
    FILTER (WHERE a.event_type = 'email_opened')                 AS total_opened,
  COUNT(DISTINCT a.enrollment_id)
    FILTER (WHERE a.event_type IN ('email_replied','li_message_replied'))
                                                                 AS total_replied,
  COUNT(DISTINCT e.id) FILTER (WHERE e.status = 'completed')    AS total_completed,
  COUNT(DISTINCT e.id) FILTER (WHERE e.status = 'error')        AS total_errors,
  ROUND(
    100.0 * COUNT(DISTINCT a.enrollment_id)
      FILTER (WHERE a.event_type IN ('email_replied','li_message_replied'))
    / NULLIF(COUNT(DISTINCT a.enrollment_id) FILTER (WHERE a.event_type = 'email_sent'), 0)
  , 1)                                                           AS reply_rate_pct
FROM public.ob_campaigns c
LEFT JOIN public.ob_enrollments e ON e.campaign_id = c.id
LEFT JOIN public.ob_activities  a ON a.campaign_id = c.id
GROUP BY c.id, c.name, c.status;


CREATE OR REPLACE VIEW public.ob_enrollment_detail AS
SELECT
  e.id,
  e.status,
  e.next_run_at,
  e.steps_executed,
  e.steps_skipped,
  e.enrolled_at,
  e.replied_at,
  e.error_reason,
  l.first_name,
  l.last_name,
  l.email,
  l.company,
  s.type   AS current_step_type,
  ns.type  AS next_step_type,
  c.name   AS campaign_name
FROM public.ob_enrollments e
LEFT JOIN public.ob_leads     l  ON l.id = e.lead_id
LEFT JOIN public.ob_steps     s  ON s.id = e.current_step_id
LEFT JOIN public.ob_steps     ns ON ns.id = e.next_step_id
LEFT JOIN public.ob_campaigns c  ON c.id = e.campaign_id;
