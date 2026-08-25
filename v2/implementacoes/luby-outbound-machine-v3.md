# Luby Outbound Machine — Arquitetura V3 (Unified Multichannel)

**Atualizado:** 02 jul 2026  
**Projeto Supabase:** nearsmart (`pbvjsixlqnuzcnqahbxu`)  
**Stack:** Supabase-native (Postgres + Edge Functions + pg_cron) · Unipile (LinkedIn) · Resend (email) · Next.js (UI)  
**Escopo desta revisão:** ajustes ao V2 (01/07) + ações LinkedIn expandidas — steps de engajamento social (`li_react_post`, `li_comment_post`, `li_reply_comment`); triagem LLM obrigatória antes de engajamento (`li_screen_post`, injetado automaticamente); descarte de Job Posting e Search; priorização LinkedIn revisada; novos ADRs; `006_fase2_linkedin_extension.sql`

---

## ⚠️ Disambiguação de nomenclatura

O documento do LinkedIn Engine foi internamente rotulado "v3" na atualização de 01/07. Para evitar colisão:

| Termo | O que é |
|---|---|
| **LinkedIn Engine** | O sistema V2 de LinkedIn (tabelas `li_*`, `prompts`, `prompt_configs`). Atualização 01/07 = revisão interna desse engine. |
| **V3 Unified / Outbound Machine V3** | Este documento. Camada de orquestração multicanal (email + LinkedIn) por cima do LinkedIn Engine. |

---

## Estado de partida — LinkedIn Engine (atualizado 01/07)

O LinkedIn Engine está deployado e **desligado** (sem cron, `li_outbox` vazio, envios gated por `LI_PUSH_SECRET`). Não tocar nas peças abaixo.

| Artefato | Status | Notas da revisão 01/07 |
|---|---|---|
| `prompts` | ✅ | **Novo split.** Só id (slug) + prompt (texto). Imutável — mudança = novo slug |
| `prompt_configs` | ✅ | **Novo split.** Config de execução 1:1 por `prompt_id`: mode, llm_model, template_note/message, char_limits, channel, active |
| `li_outbox` | ✅ | Timestamps renomeados: `connection_sent_at`, `connection_accepted_at`, `msg1_sent_at`. Lock: `locked_at/locked_by`. Match: `unipile_chat_id` (1ª), `unipile_account_id + provider_id` (fallback) |
| `li_senders` | ✅ | Caps: `daily_invite_cap`, `daily_message_cap`, `weekly_invite_cap`. Wagner: `daily_invite_cap=30` |
| `li_campaigns` | ✅ | **Novos campos:** `invite_note_mode` (none\|generic\|copy, default=none), `generic_connection_note` |
| `li_tick()` v2 | ✅ validado dry-run | **Novos comportamentos:** anti-rajada (max 3/conta/tick); mensagem **só D+1** após aceite; `p_dry_run=true` por default; **SECURITY DEFINER, só service_role** |
| `li_load_campaign()` | ✅ | **SECURITY DEFINER, só service_role** |
| `gen-li-copy` v9 | ✅ | Respeita `invite_note_mode`: none→note vazia; generic→nota fixa; copy→personalizada |
| `unipile-push` v5 | ✅ | Idempotente; trata falha non-2xx; gated por `LI_PUSH_SECRET` |
| `unipile-webhook` v6 | ✅ | TRAVA de correlação; `new_relation`→`li_accepted`; `message_received`→`li_replied` + Discord (1ª) |
| `unipile-accounts` | ✅ | Onboarding via link |
| `unipile-admin` | ⚠️ temp | Remover antes do go-live |
| `messages_received` | ✅ | Dual-write idempotente por `reply_key` |
| Webhooks Unipile registrados | ✅ | messaging `YzOpP7jfQlq2CA6g13HVAQ` + users `5S75IdKuQNa6Yvf1CrCC7Q` |

### Convenção de slug (`prompts.id`)
`{canal}-{propósito}-{modo}-v{n}` → ex.: `li-offer-ai-v1`, `li-offer-tpl-v1`, `em-offer-tpl-v1`  
Prompts são **imutáveis**. Mudança de copy = novo slug. Referenciado por campanhas, `li_outbox` e pelo robô de insight futuro.

### Gaps conhecidos no LinkedIn Engine (herdados pelo V3)
| Gap | Risco | Solução no V3 |
|---|---|---|
| **Sem poll de fallback de aceite** | Webhook `new_relation` pode ser perdido → lead travado em `li_invite_sent` indefinidamente | `ob_accept_fallback_poll()` (seção 8) |
| Janela comercial hardcoded em ET | Errada para futuros senders `market=br` | `ob_campaigns.timezone` + lógica de janela por campanha no `ob_tick()` |
| `li_error` sem backoff automático | Falhas isoladas não se recuperam | Retry com jitter no `ob_tick()` para steps LinkedIn |

---

## O que a V3 adiciona

| | LinkedIn Engine | V3 Unified |
|---|---|---|
| Canais | LinkedIn only | Email (Resend) + LinkedIn (via LinkedIn Engine) |
| Sequência | Estado hardcoded em `li_outbox.status` | Grafo de steps em `ob_steps` (dados, não código) |
| Orquestrador | `li_tick()` | `ob_tick()` — cria entradas em `li_outbox` para steps LinkedIn; chama `email-push` para email |
| Copy email | — | `ob_email_templates` (slug `em-*`) |
| Event log | `messages_received` + Discord | `ob_activities` (append-only, todos os canais) + Discord + HubSpot |
| UI | Nenhuma | Next.js em `outboundmachine.luby.com.br` |
| Fasing | ativo (go-live pendente) | **Fase 1:** email standalone · **Fase 2:** integração unificada com LinkedIn Engine |

---

## Decisões arquiteturais (ADRs)

**ADR-01 · Supabase é o único orquestrador**  
`ob_tick()` é plpgsql chamada via pg_cron (10min). `pg_net` chama Edge Functions como adaptadores finos. Sem n8n. Mesmo princípio do LinkedIn Engine.

**ADR-02 · Fase 1 = email standalone; integração LinkedIn na Fase 2**  
O LinkedIn Engine está funcionando e perto do go-live. Acoplá-lo ao `ob_tick()` antes de validar o email introduz risco desnecessário. Na Fase 2, `ob_tick()` criará entradas em `li_outbox` para steps LinkedIn, e `li_tick()` continuará sendo responsável pela execução. Os dois orquestradores coexistem — `li_tick()` processa apenas entradas sem `ob_enrollment_id`; `ob_tick()` gerencia entradas com `ob_enrollment_id`.

**ADR-03 · `li_outbox.ob_enrollment_id` como elo de integração (Fase 2)**  
Adicionar uma coluna `ob_enrollment_id UUID REFERENCES ob_enrollments(id)` em `li_outbox` é o único schema change no LinkedIn Engine para suportar V3. Com ela: `li_tick()` ignora linhas onde `ob_enrollment_id IS NOT NULL` (gerenciadas pelo `ob_tick()`); `ob_tick()` lê `li_outbox.status` para saber se o step LinkedIn finalizou e avança o enrollment.

**ADR-04 · `prompts` + `prompt_configs` para LinkedIn; `ob_email_templates` para email**  
Não estender `prompt_configs` com campos de email (risco de quebrar V2). Email templates ficam em `ob_email_templates` com slug `em-{propósito}-v{n}` no campo `id`, seguindo a mesma convenção. Robô de insight unificado (futuro) cruza ambas as fontes via `step_id → ob_steps.content.prompt_id|template_id`.

**ADR-05 · Convenção `invite_note_mode` é por campanha, não por step**  
Preservar a decisão do LinkedIn Engine: `invite_note_mode` fica em `li_campaigns` (ou equivalente `ob_campaigns` na Fase 2). O `ob_steps.content` para `linkedin_invite` referencia o `prompt_id` para a nota/mensagem, mas o modo de envio é herdado da campanha.

**ADR-06 · Anti-rajada e D+1 são invariantes operacionais do LinkedIn**  
Esses comportamentos existem por uma razão de negócio comprovada (Cadência Rodrigo). O `ob_tick()` deve respeitar os mesmos limites: max 3 ações LinkedIn/conta/ciclo de tick; mensagem de primeiro contato só no dia seguinte ao aceite.

**ADR-07 · Fallback poll de aceite é obrigatório no V3**  
O gap do LinkedIn Engine (sem poll de fallback) é tolerável em V2 (só LinkedIn). No V3, um aceite não detectado trava toda a sequência multicanal do lead. `ob_accept_fallback_poll()` (pg_cron, 2x/dia, horário aleatório) varre enrollments com step `li_invite_sent` > 8h e consulta a relation list do Unipile.

**ADR-08 · `ob_tick()` e todos os RPCs V3 = SECURITY DEFINER + service_role**  
Mesma política do LinkedIn Engine. `anon` e `authenticated` sem acesso de execução.

**ADR-09 · Resend para envio; IMAP polling para detecção de reply**  
Resend não detecta replies. Todos os emails V3 enviam com `Reply-To: outbound-replies@luby.com.br` e `Message-ID: <enrollment_id>-<step_id>@outboundmachine.luby.com.br>`. A Edge Function `email-reply-check` (pg_cron a cada 5min) faz IMAP polling nessa caixa, extrai `enrollment_id` do header `In-Reply-To` e executa stop-on-reply.

**ADR-10 · Stop-on-reply é idempotente e prioritário**  
`UPDATE ob_enrollments SET status='replied', next_run_at=NULL WHERE id=$1 AND status NOT IN ('replied','bounced','completed','unsubscribed')`. Se 0 linhas afetadas → já encerrado. Sem activity duplicada. Executado sincronamente antes de qualquer outro processamento do enrollment.

**ADR-11 · `li_screen_post` é um step interno do motor, nunca configurado pelo usuário**  
Antes de qualquer step de engajamento social (`li_react_post`, `li_comment_post`, `li_reply_comment`), o `ob_tick()` injeta automaticamente uma triagem LLM via Edge Function `li-screen-post`. O resultado fica em `ob_activities` com `event_type='li_post_screened'`. No próximo ciclo, se `safe=true` executa a ação; se `safe=false` registra `step_skipped` com `reason='post_screened_out:{motivo}'` e avança. O usuário nunca vê esse step na UI — é uma guarda implícita do motor. Custo por call: ~$0.00006 (Gemini Flash). Para 100 triagens/dia/conta: ~$0.006/dia — irrelevante.

**ADR-12 · Steps de Job Posting, busca de pessoas e endosso descartados**  
`li_job_applicants`, `li_resume_download`, `li_search` e `li_endorse_skill` não serão implementados no V3. Não se encaixam no fluxo de cadência outbound. Removidos do catálogo de steps disponíveis na UI.

**ADR-13 · `li_cancel_stale_invites` é job de manutenção automático, não step de sequência**  
Cancelamento de convites pendentes >21 dias roda via pg_cron semanal (segunda, 06h UTC), aplicado a todos os senders ativos. Não é configurável por campanha. Protege reputação de contas de forma transversal.

---

## Topologia geral

```
┌──────────────────────────────────────────────────────────────────────────┐
│                         SUPABASE (nearsmart)                             │
│                                                                          │
│  POSTGRES                                                                │
│  ┌───────────────────────────────────┬────────────────────────────────┐ │
│  │  LinkedIn Engine (V2)             │  V3 Unified (novo)             │ │
│  │  prompts  prompt_configs          │  ob_campaigns  ob_sequences    │ │
│  │  li_outbox  li_senders            │  ob_steps      ob_enrollments  │ │
│  │  li_campaigns  messages_received  │  ob_activities ob_email_tmpl   │ │
│  │  li_webhook_raw  li_admin_log     │  email_outbox  email_senders   │ │
│  └───────────────────────────────────┴────────────────────────────────┘ │
│                                                                          │
│  pg_cron                                                                 │
│  ├── */10 * * * *  →  li_tick()                [V2 LinkedIn — inalterado]│
│  ├── */10 * * * *  →  ob_tick()                [V3 — NOVO]              │
│  ├── */5  * * * *  →  email_reply_check_tick() [V3 — NOVO]              │
│  ├── 2x/dia (random) → ob_accept_fallback_poll() [V3 gap fix — NOVO]   │
│  └── seg 06h UTC    → li_cancel_stale_invites() [V3 manutenção — NOVO] │
│                                                                          │
│  EDGE FUNCTIONS                                                          │
│  ┌─────────────────────────────────────────────────────────────────────┐ │
│  │  V2 LinkedIn Engine (existentes)   V3 (novas)                      │ │
│  │  unipile-webhook v6                email-push      [Fase 1]        │ │
│  │  unipile-push v5 ←── ob_tick()     resend-webhook  [Fase 1]        │ │
│  │      (patch: ob_enrollment_id +    email-reply-check [Fase 1]      │ │
│  │       cancel_stale + check_rel.)   li-screen-post  [Fase 2] ◄──┐  │ │
│  │  gen-li-copy v9                                                  │  │ │
│  │  unipile-accounts                  ob_tick() injeta antes de    │  │ │
│  │                                    react/comment/reply steps ───┘  │ │
│  └──────────────┬──────────────────────────┬───────────────────────────┘ │
└─────────────────┼──────────────────────────┼────────────────────────────┘
                  │                          │
           ┌──────▼──────┐           ┌───────▼──────┐
           │   UNIPILE   │           │    RESEND    │
           │  (LinkedIn) │           │   (email)    │
           └──────┬──────┘           └───────┬──────┘
                  │                          │
           ┌──────▼──────┐           ┌───────▼──────────┐
           │  LinkedIn   │           │  Inbox IMAP      │
           └─────────────┘           │  outbound-replies│
                                     └──────────────────┘

┌──────────────────────────────────────────────────┐
│  UI — Next.js (Vercel)                            │
│  outboundmachine.luby.com.br                     │
│  Supabase client-js · Auth Google @luby.com.br   │
└──────────────────────────────────────────────────┘
```

---

## Modelo de dados — tabelas V3 (novas)

As tabelas do LinkedIn Engine (`prompts`, `prompt_configs`, `li_*`, `messages_received`) **não são tocadas** na Fase 1. O único schema change no LinkedIn Engine é a coluna `ob_enrollment_id` em `li_outbox` — e isso é Fase 2.

### 1. Canal email

```sql
-- ─────────────────────────────────────────────────────────────
-- TEMPLATES DE EMAIL
-- Slug convention: em-{propósito}-{modo}-v{n}
-- ex.: em-offer-tpl-v1, em-cold-ai-v1
-- Imutável: mudança de copy = novo id (mesma regra dos prompts)
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_email_templates (
  id           TEXT PRIMARY KEY,  -- slug: em-offer-tpl-v1
  name         TEXT NOT NULL,
  subject      TEXT NOT NULL,
  body_html    TEXT NOT NULL,     -- suporta Liquid syntax: {{firstName}}, {% if %}
  variables    TEXT[] DEFAULT '{}', -- variáveis esperadas (doc, não enforçado)
  created_at   TIMESTAMPTZ DEFAULT NOW(),
  -- Imutabilidade: proibir UPDATE após criação via trigger ou política de processo
  CONSTRAINT slug_format CHECK (id ~ '^em-[a-z0-9]+-[a-z0-9]+-v[0-9]+$')
);

-- ─────────────────────────────────────────────────────────────
-- SENDERS DE EMAIL
-- ─────────────────────────────────────────────────────────────
CREATE TABLE email_senders (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  display_name        TEXT NOT NULL,
  from_email          TEXT NOT NULL UNIQUE,
  reply_to_email      TEXT NOT NULL DEFAULT 'outbound-replies@luby.com.br',
  resend_domain       TEXT NOT NULL,  -- domínio verificado no Resend

  -- Rate limiting (análogo aos caps de li_senders)
  daily_limit         INTEGER NOT NULL DEFAULT 80,
  min_interval_min    INTEGER NOT NULL DEFAULT 10,
  today_sent_count    INTEGER NOT NULL DEFAULT 0,
  last_sent_at        TIMESTAMPTZ,
  last_reset_date     DATE,

  -- Reputação (análogo ao warmup do LinkedIn Engine)
  reputation_score    NUMERIC(5,2) DEFAULT 100.00,  -- 0-100
  warmup_active       BOOLEAN DEFAULT FALSE,
  status              TEXT NOT NULL DEFAULT 'active', -- active|paused|suspended
  notes               TEXT,
  created_at          TIMESTAMPTZ DEFAULT NOW()
);

-- ─────────────────────────────────────────────────────────────
-- EMAIL OUTBOX (ledger de execução — análogo ao li_outbox)
-- ─────────────────────────────────────────────────────────────
CREATE TABLE email_outbox (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ob_enrollment_id    UUID NOT NULL,               -- → ob_enrollments.id
  ob_step_id          UUID NOT NULL,               -- → ob_steps.id
  template_id         TEXT NOT NULL,               -- → ob_email_templates.id (slug)
  sender_id           UUID NOT NULL REFERENCES email_senders(id),
  lead_email          TEXT NOT NULL,

  -- Copy renderizada (após Liquid render)
  subject_rendered    TEXT NOT NULL,
  body_rendered       TEXT NOT NULL,

  -- Correlação com Resend
  resend_email_id     TEXT UNIQUE,                 -- ID retornado pelo Resend
  message_id_header   TEXT UNIQUE,                 -- SMTP Message-ID injetado
  -- Formato: <{ob_enrollment_id}-{ob_step_id}@outboundmachine.luby.com.br>
  -- Permite extração direta do enrollment_id do header In-Reply-To

  -- Estado
  status TEXT NOT NULL DEFAULT 'queued',
  -- queued → sent → delivered
  --       ↘ failed
  -- sent → opened → clicked
  --      → replied    (detectado via IMAP)
  --      → bounced_hard | bounced_soft | complained

  -- Timestamps por evento
  sent_at             TIMESTAMPTZ,
  delivered_at        TIMESTAMPTZ,
  opened_at           TIMESTAMPTZ,   -- Fase 2: pixel tracking
  clicked_at          TIMESTAMPTZ,   -- Fase 2: link redirect
  replied_at          TIMESTAMPTZ,
  bounced_at          TIMESTAMPTZ,
  bounce_type         TEXT,          -- hard|soft
  error_message       TEXT,

  created_at          TIMESTAMPTZ DEFAULT NOW(),
  updated_at          TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_email_outbox_enrollment ON email_outbox(ob_enrollment_id);
CREATE INDEX idx_email_outbox_msgid      ON email_outbox(message_id_header)
  WHERE message_id_header IS NOT NULL;
CREATE INDEX idx_email_outbox_resend     ON email_outbox(resend_email_id)
  WHERE resend_email_id IS NOT NULL;
```

### 2. Sequência unificada

```sql
-- ─────────────────────────────────────────────────────────────
-- CAMPANHAS
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_campaigns (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name             TEXT NOT NULL,
  description      TEXT,
  status           TEXT NOT NULL DEFAULT 'draft',
  -- draft | active | paused | completed | archived

  -- Agenda de envio (sending days — por campanha, não global)
  active_days      INTEGER[] NOT NULL DEFAULT '{1,2,3,4,5}', -- 0=Dom..6=Sáb
  start_hour       INTEGER NOT NULL DEFAULT 9,
  end_hour         INTEGER NOT NULL DEFAULT 18,
  timezone         TEXT NOT NULL DEFAULT 'America/New_York',
  -- Suporte a futuros market=br: timezone='America/Sao_Paulo'

  -- Comportamento
  stop_on_reply    BOOLEAN NOT NULL DEFAULT TRUE,
  stop_on_bounce   BOOLEAN NOT NULL DEFAULT TRUE,

  -- LinkedIn (herdado da Cadência Rodrigo)
  invite_note_mode TEXT NOT NULL DEFAULT 'none',
  -- none=convite seco | generic=nota fixa | copy=personalizada
  generic_connection_note TEXT,  -- usado quando invite_note_mode='generic'

  created_by       TEXT,
  created_at       TIMESTAMPTZ DEFAULT NOW(),
  updated_at       TIMESTAMPTZ DEFAULT NOW(),

  CONSTRAINT invite_note_mode_valid
    CHECK (invite_note_mode IN ('none','generic','copy')),
  CONSTRAINT generic_note_required
    CHECK (invite_note_mode != 'generic' OR generic_connection_note IS NOT NULL)
);

-- ─────────────────────────────────────────────────────────────
-- SENDERS POR CAMPANHA
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_campaign_senders (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id           UUID NOT NULL REFERENCES ob_campaigns(id),
  email_sender_id       UUID REFERENCES email_senders(id),
  linkedin_account_id   TEXT,  -- → li_senders.unipile_account_id (Fase 2)
  rotation_strategy     TEXT NOT NULL DEFAULT 'round_robin',
  is_active             BOOLEAN NOT NULL DEFAULT TRUE,
  CONSTRAINT has_at_least_one
    CHECK (email_sender_id IS NOT NULL OR linkedin_account_id IS NOT NULL)
);

-- ─────────────────────────────────────────────────────────────
-- SEQUÊNCIAS
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_sequences (
  id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id  UUID NOT NULL REFERENCES ob_campaigns(id),
  name         TEXT NOT NULL DEFAULT 'Sequência A',
  version      TEXT NOT NULL DEFAULT 'A',  -- A|B (A/B test — futuro)
  is_active    BOOLEAN NOT NULL DEFAULT TRUE,
  created_at   TIMESTAMPTZ DEFAULT NOW()
);

-- ─────────────────────────────────────────────────────────────
-- STEPS (grafo de adjacência)
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_steps (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sequence_id       UUID NOT NULL REFERENCES ob_sequences(id),

  -- Árvore (lista de adjacência)
  parent_step_id    UUID REFERENCES ob_steps(id),
  branch_direction  TEXT,      -- NULL | 'yes' | 'no'
  sort_order        INTEGER NOT NULL DEFAULT 0,

  type              TEXT NOT NULL CHECK (type IN (
    'email',
    'linkedin_visit',
    'linkedin_invite',
    'linkedin_message',
    'linkedin_inmail',
    'linkedin_react_post',     -- curtir post mais recente [Fase 2] — li_screen_post injetado antes
    'linkedin_comment_post',   -- comentar post mais recente [Fase 3] — li_screen_post + gen-li-copy
    'linkedin_reply_comment',  -- responder comentário [Fase 3] — li_screen_post + gen-li-copy
    'wait',
    'condition',
    'end'
  )),
  /*
    NOTA sobre engajamento social (react/comment/reply):
    O ob_tick() injeta li_screen_post automaticamente antes desses steps.
    O usuário não configura nem vê o li_screen_post — ele é uma guarda interna.
    Se o post não passar na triagem LLM, o step é pulado e a sequência avança.
  */

  content           JSONB NOT NULL DEFAULT '{}',
  /*
    email: {
      "template_id":  "em-offer-tpl-v1",   -- → ob_email_templates.id (slug)
      "sender_override_id": null            -- UUID de email_senders (opcional)
    }
    linkedin_visit: {}

    linkedin_invite: {
      "prompt_id": "li-offer-ai-v1"        -- → prompts.id (slug)
      -- invite_note_mode herdado de ob_campaigns.invite_note_mode (none|generic|copy)
    }
    linkedin_message | linkedin_inmail: {
      "prompt_id":  "li-offer-ai-v1",      -- → prompts.id (slug)
      "inmail":     false                   -- true para Recruiter/Sales Nav
    }
    linkedin_react_post: {
      "reaction_type": "LIKE"
      -- Valores: LIKE | PRAISE | APPRECIATION | EMPATHY | INTEREST | ENTERTAINMENT
      -- post_id resolvido pelo ob_tick via li_screen_post (não configurável aqui)
    }
    linkedin_comment_post | linkedin_reply_comment: {
      "prompt_id": "li-comment-post-ai-v1" -- → prompts.id (slug)
      -- post_text passado ao gen-li-copy pelo ob_tick a partir do payload do li_post_screened
    }
    wait: {
      "days": 3                             -- em sending days (não dias corridos)
    }
    condition: {
      "type":           "has_email"         -- has_email | has_linkedin_url | custom_variable
      "variable_name":  null,               -- para custom_variable
      "expected_value": null
    }
  */

  is_active         BOOLEAN NOT NULL DEFAULT TRUE,
  created_at        TIMESTAMPTZ DEFAULT NOW(),
  updated_at        TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_ob_steps_sequence_tree
  ON ob_steps(sequence_id, parent_step_id, sort_order);

-- ─────────────────────────────────────────────────────────────
-- LEADS
-- DECISÃO: usar people.id existente como lead_id se os leads
-- já estão na tabela people (V2). Adicionar ob_leads apenas
-- se necessário para leads sem correspondência em people.
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_leads (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  people_id           UUID,             -- → people.id (nullable se lead novo)
  first_name          TEXT,
  last_name           TEXT,
  email               TEXT,
  linkedin_url        TEXT,
  company             TEXT,
  title               TEXT,
  variables           JSONB DEFAULT '{}',   -- icebreaker, setor, city, etc.
  hubspot_contact_id  TEXT,
  -- Supressão global
  unsubscribed        BOOLEAN NOT NULL DEFAULT FALSE,
  unsubscribed_at     TIMESTAMPTZ,
  hard_bounced        BOOLEAN NOT NULL DEFAULT FALSE,
  do_not_contact      BOOLEAN NOT NULL DEFAULT FALSE,
  created_at          TIMESTAMPTZ DEFAULT NOW(),
  updated_at          TIMESTAMPTZ DEFAULT NOW()
);

-- ─────────────────────────────────────────────────────────────
-- ENROLLMENTS — state machine por lead por campanha
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_enrollments (
  id                          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  lead_id                     UUID NOT NULL,  -- → ob_leads.id ou people.id
  campaign_id                 UUID NOT NULL REFERENCES ob_campaigns(id),
  sequence_id                 UUID NOT NULL REFERENCES ob_sequences(id),

  -- Senders atribuídos no enrollment (imutáveis depois)
  assigned_email_sender_id    UUID REFERENCES email_senders(id),
  assigned_linkedin_account   TEXT,  -- → li_senders.unipile_account_id

  -- State machine
  status TEXT NOT NULL DEFAULT 'enrolled',
  /*
    enrolled   → ativação manual (via ob_launch_campaign)
    active     → percorrendo a sequência
    waiting    → em nó wait; aguarda next_run_at
    completed  → chegou ao step 'end' ou esgotou todos os steps
    replied    → resposta detectada (email ou LinkedIn)
    bounced    → hard bounce de email
    unsubscribed
    do_not_contact
    error      → falha não recuperável (max retries excedido)
  */

  -- Ponteiros de navegação
  current_step_id     UUID REFERENCES ob_steps(id),  -- step que acabou de executar
  next_step_id        UUID REFERENCES ob_steps(id),  -- pré-calculado
  next_run_at         TIMESTAMPTZ,

  -- Contadores
  steps_executed      INTEGER NOT NULL DEFAULT 0,
  steps_skipped       INTEGER NOT NULL DEFAULT 0,
  retry_count         INTEGER NOT NULL DEFAULT 0,

  -- Integração LinkedIn Engine (Fase 2)
  -- Quando ob_tick() cria uma li_outbox entry para step LinkedIn,
  -- guarda o ID aqui para tracking de estado
  active_li_outbox_id UUID,  -- → li_outbox.id (Fase 2)

  -- Timeline
  enrolled_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  launched_at         TIMESTAMPTZ,
  completed_at        TIMESTAMPTZ,
  replied_at          TIMESTAMPTZ,
  error_at            TIMESTAMPTZ,
  error_reason        TEXT,

  UNIQUE(lead_id, campaign_id)
);

-- Hot path: consultado a cada ciclo do ob_tick()
CREATE INDEX idx_ob_enrollments_ready
  ON ob_enrollments(next_run_at, status)
  WHERE status IN ('active', 'waiting');

-- ─────────────────────────────────────────────────────────────
-- ACTIVITIES — event log append-only (fonte da verdade)
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_activities (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  enrollment_id   UUID NOT NULL REFERENCES ob_enrollments(id),
  lead_id         UUID NOT NULL,
  campaign_id     UUID NOT NULL REFERENCES ob_campaigns(id),
  step_id         UUID REFERENCES ob_steps(id),
  channel         TEXT,  -- 'email' | 'linkedin' | 'system'

  event_type      TEXT NOT NULL,
  /*
    ── Email ──────────────────────────────────────────────────
    email_sent      email_delivered  email_opened  email_clicked
    email_replied   email_bounced_hard  email_bounced_soft
    email_complained  email_failed  email_unsubscribed

    ── LinkedIn (Fase 2) ────────────────────────────────────
    li_lookup_done    li_lookup_failed
    li_copy_generated
    li_visit_done     li_visit_failed
    li_invite_sent    li_invite_accepted    li_invite_failed
    li_message_sent   li_message_replied    li_message_failed
    li_accept_recovered   -- detectado via fallback poll

    ── LinkedIn Engajamento Social (Fase 2/3) ───────────────
    li_post_screened      -- payload: { safe, screen_reason, post_summary,
                          --   post_id, post_url, post_text }
                          -- Sempre gerado antes de react/comment/reply
    li_react_done         li_react_failed
    li_comment_done       li_comment_failed
    li_stale_invite_cancelled  -- job semanal de manutenção

    ── Motor ────────────────────────────────────────────────
    step_skipped    wait_started    condition_evaluated
    enrollment_started  enrollment_completed
    enrollment_stopped_reply  enrollment_stopped_bounce
    enrollment_stopped_unsubscribe  enrollment_error
    enrollment_retry
  */

  payload         JSONB NOT NULL DEFAULT '{}',
  external_id     TEXT,   -- resend_email_id | li_outbox.id | unipile event ID
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Append-only: nenhuma role pode UPDATE/DELETE
ALTER TABLE ob_activities ENABLE ROW LEVEL SECURITY;
CREATE POLICY "insert_only" ON ob_activities FOR INSERT WITH CHECK (TRUE);
-- Sem policy de UPDATE ou DELETE = operação negada para todas as roles

CREATE INDEX idx_ob_activities_enrollment ON ob_activities(enrollment_id, created_at DESC);
CREATE INDEX idx_ob_activities_lead        ON ob_activities(lead_id, created_at DESC);
CREATE INDEX idx_ob_activities_event       ON ob_activities(event_type, created_at DESC);
CREATE INDEX idx_ob_activities_external    ON ob_activities(external_id)
  WHERE external_id IS NOT NULL;

-- ─────────────────────────────────────────────────────────────
-- SUPRESSÃO GLOBAL
-- ─────────────────────────────────────────────────────────────
CREATE TABLE ob_suppression (
  id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  type       TEXT NOT NULL,  -- 'email' | 'domain' | 'linkedin_url'
  value      TEXT NOT NULL,
  reason     TEXT,           -- 'unsubscribe' | 'bounce' | 'manual' | 'concorrente'
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE(type, value)
);

-- ─────────────────────────────────────────────────────────────
-- VIEWS DE RELATÓRIO
-- ─────────────────────────────────────────────────────────────
CREATE VIEW ob_campaign_funnel AS
SELECT
  c.id                           AS campaign_id,
  c.name                         AS campaign_name,
  COUNT(e.id) FILTER (WHERE e.status != 'enrolled')  AS total_launched,
  COUNT(DISTINCT a.enrollment_id) FILTER (WHERE a.event_type = 'email_sent')
                                                       AS total_emailed,
  COUNT(DISTINCT a.enrollment_id) FILTER (WHERE a.event_type = 'email_opened')
                                                       AS total_opened,
  COUNT(DISTINCT a.enrollment_id) FILTER (
    WHERE a.event_type IN ('email_replied','li_message_replied'))
                                                       AS total_replied,
  ROUND(
    100.0 * COUNT(DISTINCT a.enrollment_id) FILTER (
      WHERE a.event_type IN ('email_replied','li_message_replied'))
    / NULLIF(COUNT(DISTINCT a.enrollment_id) FILTER (WHERE a.event_type = 'email_sent'), 0),
    1
  )                                                    AS reply_rate_pct,
  COUNT(e.id) FILTER (WHERE e.status = 'error')       AS total_errors
FROM ob_campaigns c
LEFT JOIN ob_enrollments e ON e.campaign_id = c.id
LEFT JOIN ob_activities  a ON a.campaign_id = c.id
GROUP BY c.id, c.name;
```

---

## Funções do motor

### `ob_tick()` — orquestrador principal

```sql
CREATE OR REPLACE FUNCTION public.ob_tick(
  p_dry_run      BOOLEAN DEFAULT TRUE,   -- seguro por default, igual ao li_tick
  p_batch_size   INTEGER DEFAULT 50,
  p_skip_window  BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER  -- só service_role executa (igual ao li_tick v2)
AS $$
DECLARE
  r_enrollment  ob_enrollments%ROWTYPE;
  r_step        ob_steps%ROWTYPE;
  r_lead        ob_leads%ROWTYPE;
  r_campaign    ob_campaigns%ROWTYPE;
  v_now_local   TIMESTAMPTZ;
  v_day         INTEGER;
  v_hour        INTEGER;
  v_li_tick     INTEGER := 0;  -- ações LinkedIn neste ciclo (anti-rajada global)
  v_processed   INTEGER := 0;
  v_skipped     INTEGER := 0;
BEGIN
  -- ── Janela comercial (por timezone da campanha; simplificado: first campaign timezone) ──
  -- Na Fase 2, avaliar janela por campanha individualmente
  IF NOT p_skip_window THEN
    v_now_local := NOW() AT TIME ZONE 'America/New_York';
    v_day  := EXTRACT(DOW FROM v_now_local);
    v_hour := EXTRACT(HOUR FROM v_now_local);
    IF v_day NOT IN (1,2,3,4,5) OR v_hour < 9 OR v_hour >= 18 THEN
      RETURN jsonb_build_object('status','off_hours','ts', NOW());
    END IF;
  END IF;

  -- ── Selecionar enrollments prontos ────────────────────────────────
  FOR r_enrollment IN
    SELECT * FROM ob_enrollments
    WHERE status IN ('active', 'waiting')
      AND next_run_at <= NOW()
    ORDER BY next_run_at ASC
    LIMIT p_batch_size
    FOR UPDATE SKIP LOCKED   -- previne processamento paralelo
  LOOP
    SELECT * INTO r_step     FROM ob_steps    WHERE id = r_enrollment.next_step_id;
    SELECT * INTO r_lead     FROM ob_leads    WHERE id = r_enrollment.lead_id;
    SELECT * INTO r_campaign FROM ob_campaigns WHERE id = r_enrollment.campaign_id;

    -- ── Sem step → completed ────────────────────────────────────────
    IF r_step IS NULL THEN
      IF NOT p_dry_run THEN
        UPDATE ob_enrollments SET status='completed', completed_at=NOW()
          WHERE id = r_enrollment.id;
        INSERT INTO ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type)
          VALUES(r_enrollment.id, r_enrollment.lead_id, r_enrollment.campaign_id,
                 'system','enrollment_completed');
      END IF;
      v_processed := v_processed + 1;
      CONTINUE;
    END IF;

    -- ── Dispatch por tipo ────────────────────────────────────────────
    CASE r_step.type

      WHEN 'end' THEN
        IF NOT p_dry_run THEN
          UPDATE ob_enrollments SET status='completed', completed_at=NOW()
            WHERE id = r_enrollment.id;
          INSERT INTO ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id)
            VALUES(r_enrollment.id,r_enrollment.lead_id,r_enrollment.campaign_id,
                   'system','enrollment_completed',r_step.id);
        END IF;

      WHEN 'wait' THEN
        IF NOT p_dry_run THEN
          UPDATE ob_enrollments SET
            status           = 'waiting',
            current_step_id  = r_step.id,
            next_step_id     = ob_next_step(r_step.id),
            next_run_at      = ob_next_sending_day(
                                 (r_step.content->>'days')::INTEGER,
                                 r_campaign.active_days,
                                 r_campaign.start_hour,
                                 r_campaign.timezone)
          WHERE id = r_enrollment.id;
          INSERT INTO ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
            VALUES(r_enrollment.id,r_enrollment.lead_id,r_enrollment.campaign_id,
                   'system','wait_started',r_step.id,
                   jsonb_build_object('days', r_step.content->>'days'));
        END IF;

      WHEN 'condition' THEN
        DECLARE
          v_result     TEXT;
          v_next_step  UUID;
        BEGIN
          v_result    := ob_evaluate_condition(r_step.content, r_lead);
          v_next_step := ob_branch_step(r_step.id, v_result);
          IF NOT p_dry_run THEN
            UPDATE ob_enrollments SET
              current_step_id = r_step.id,
              next_step_id    = v_next_step,
              next_run_at     = NOW()  -- processa imediatamente no próximo ciclo
            WHERE id = r_enrollment.id;
            INSERT INTO ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
              VALUES(r_enrollment.id,r_enrollment.lead_id,r_enrollment.campaign_id,
                     'system','condition_evaluated',r_step.id,
                     jsonb_build_object('result',v_result,'type',r_step.content->>'type'));
          END IF;
        END;

      WHEN 'email' THEN
        -- Verificações de pré-condição
        IF r_lead.email IS NULL OR r_lead.hard_bounced OR r_lead.unsubscribed
           OR ob_is_suppressed(r_lead.email, 'email') THEN
          IF NOT p_dry_run THEN PERFORM ob_skip_step(r_enrollment, r_step, 'suppressed_or_no_email'); END IF;
          v_skipped := v_skipped + 1;
        ELSIF NOT ob_email_sender_available(r_enrollment.assigned_email_sender_id) THEN
          -- Rate limit atingido — requeue para amanhã
          IF NOT p_dry_run THEN
            UPDATE ob_enrollments SET
              next_run_at = ob_next_sending_day(1, r_campaign.active_days,
                              r_campaign.start_hour, r_campaign.timezone)
            WHERE id = r_enrollment.id;
          END IF;
        ELSE
          IF NOT p_dry_run THEN
            -- Chama email-push via pg_net (fire-and-forget)
            PERFORM net.http_post(
              url     := current_setting('app.email_push_url'),
              headers := jsonb_build_object(
                'Authorization', 'Bearer ' || current_setting('app.service_role_key'),
                'Content-Type',  'application/json'
              ),
              body    := jsonb_build_object(
                'enrollment_id', r_enrollment.id,
                'step_id',       r_step.id,
                'lead_id',       r_lead.id
              )::TEXT
            );
            UPDATE ob_enrollments SET
              current_step_id = r_step.id,
              next_step_id    = ob_next_step(r_step.id),
              next_run_at     = ob_next_sending_day(0, r_campaign.active_days,
                                  r_campaign.start_hour, r_campaign.timezone),
              steps_executed  = steps_executed + 1
            WHERE id = r_enrollment.id;
          END IF;
        END IF;

      -- LinkedIn steps (Fase 2 — placeholder seguro na Fase 1)
      WHEN 'linkedin_visit', 'linkedin_invite', 'linkedin_message' THEN
        IF NOT p_dry_run THEN
          -- Fase 1: skip com reason; não trava o enrollment
          PERFORM ob_skip_step(r_enrollment, r_step, 'linkedin_phase2_not_implemented');
        END IF;
        v_skipped := v_skipped + 1;
        /*
          Fase 2 — lógica:
          1. Verificar li_senders caps (daily_invite_cap / daily_message_cap)
          2. Anti-rajada: v_li_tick < 3 por conta por ciclo
          3. Verificar linkedin_url + ob_suppression
          4. Criar/verificar li_outbox entry (ob_enrollment_id = r_enrollment.id)
          5. Chamar unipile-push (patch: passa ob_enrollment_id + ob_step_id)
          6. Para linkedin_message pós-aceite: verificar D+1
          7. li_accept_fallback_poll() cuida de aceites não detectados pelo webhook
        */

    END CASE;

    v_processed := v_processed + 1;
  END LOOP;

  RETURN jsonb_build_object('processed',v_processed,'skipped',v_skipped,'dry_run',p_dry_run,'ts',NOW());
END;
$$;

-- Revogar acesso de execução de anon e authenticated
REVOKE EXECUTE ON FUNCTION public.ob_tick FROM anon, authenticated;
```

### `ob_load_campaign()` — enfileira leads

```sql
CREATE OR REPLACE FUNCTION public.ob_load_campaign(
  p_campaign_id  UUID,
  p_lead_ids     UUID[],
  p_dry_run      BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER  -- mesmo nível de segurança que li_load_campaign
AS $$
DECLARE
  v_lead_id     UUID;
  v_seq_id      UUID;
  v_first_step  UUID;
  v_sender_email UUID;
  v_sender_li   TEXT;
  v_enrolled    INTEGER := 0;
  v_skipped     INTEGER := 0;
BEGIN
  -- Busca sequência ativa
  SELECT id INTO v_seq_id FROM ob_sequences
    WHERE campaign_id = p_campaign_id AND is_active = TRUE LIMIT 1;

  IF v_seq_id IS NULL THEN
    RAISE EXCEPTION 'Campanha % não tem sequência ativa', p_campaign_id;
  END IF;

  -- Primeiro step da sequência (raiz da árvore)
  SELECT id INTO v_first_step FROM ob_steps
    WHERE sequence_id = v_seq_id AND parent_step_id IS NULL
    ORDER BY sort_order ASC LIMIT 1;

  -- Sender round-robin (simplificado: pega o primeiro ativo)
  SELECT email_sender_id, linkedin_account_id
    INTO v_sender_email, v_sender_li
    FROM ob_campaign_senders
    WHERE campaign_id = p_campaign_id AND is_active = TRUE LIMIT 1;

  FOREACH v_lead_id IN ARRAY p_lead_ids LOOP
    -- Dedup: mesmo lead não entra na mesma campanha duas vezes
    IF EXISTS (SELECT 1 FROM ob_enrollments
               WHERE lead_id=v_lead_id AND campaign_id=p_campaign_id) THEN
      v_skipped := v_skipped + 1;
      CONTINUE;
    END IF;

    -- Verificar supressão global
    IF EXISTS (SELECT 1 FROM ob_leads
               WHERE id=v_lead_id AND (do_not_contact OR hard_bounced OR unsubscribed)) THEN
      v_skipped := v_skipped + 1;
      CONTINUE;
    END IF;

    IF NOT p_dry_run THEN
      INSERT INTO ob_enrollments(
        lead_id, campaign_id, sequence_id,
        assigned_email_sender_id, assigned_linkedin_account,
        status, next_step_id, next_run_at, launched_at)
      VALUES(
        v_lead_id, p_campaign_id, v_seq_id,
        v_sender_email, v_sender_li,
        'active', v_first_step, NOW(), NOW());

      INSERT INTO ob_activities(enrollment_id, lead_id, campaign_id, channel, event_type)
        SELECT id, v_lead_id, p_campaign_id, 'system', 'enrollment_started'
          FROM ob_enrollments WHERE lead_id=v_lead_id AND campaign_id=p_campaign_id;
    END IF;

    v_enrolled := v_enrolled + 1;
  END LOOP;

  RETURN jsonb_build_object(
    'enrolled', v_enrolled, 'skipped', v_skipped,
    'dry_run',  p_dry_run,  'campaign_id', p_campaign_id);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_load_campaign FROM anon, authenticated;
```

### Funções auxiliares (contratos)

```sql
-- Calcula próximo timestamp de envio em sending days
-- Respeita active_days e start_hour da campanha (não dias corridos)
CREATE OR REPLACE FUNCTION ob_next_sending_day(
  p_days       INTEGER,
  p_active_days INTEGER[],
  p_start_hour INTEGER,
  p_timezone   TEXT
) RETURNS TIMESTAMPTZ ...;

-- Retorna o próximo step na árvore (filho direto ou próximo sibling)
CREATE OR REPLACE FUNCTION ob_next_step(p_step_id UUID) RETURNS UUID ...;

-- Retorna o filho de um step de condição para o ramo dado
CREATE OR REPLACE FUNCTION ob_branch_step(p_step_id UUID, p_branch TEXT) RETURNS UUID ...;

-- Avalia condição imediata contra dados do lead (MVP: has_email, has_linkedin_url, custom_variable)
CREATE OR REPLACE FUNCTION ob_evaluate_condition(p_content JSONB, p_lead ob_leads)
  RETURNS TEXT ...;   -- 'yes' | 'no'

-- Verifica se value está na ob_suppression
CREATE OR REPLACE FUNCTION ob_is_suppressed(p_value TEXT, p_type TEXT) RETURNS BOOLEAN ...;

-- Verifica disponibilidade do sender de email (daily_limit + min_interval)
CREATE OR REPLACE FUNCTION ob_email_sender_available(p_sender_id UUID) RETURNS BOOLEAN ...;

-- Registra step_skipped e avança o enrollment
CREATE OR REPLACE FUNCTION ob_skip_step(
  p_enrollment ob_enrollments,
  p_step       ob_steps,
  p_reason     TEXT
) RETURNS VOID ...;
```

---

## `ob_accept_fallback_poll()` — solução para o gap do LinkedIn Engine

Este é o ponto mais crítico a ser resolvido antes de colocar steps de LinkedIn numa sequência V3. O webhook `new_relation` do Unipile tem latência de até 8h **e pode ser perdido**. No V2 (LinkedIn-only) isso significa um lead travado mas recuperável manualmente. No V3, trava toda a cadência multicanal do lead.

### Solução

```sql
-- Chamada 2x/dia via pg_cron em horários aleatorizados (ex: 10h e 15h ET)
-- select cron.schedule('ob_accept_poll_1','0 14 * * 1-5', $$ select public.ob_accept_fallback_poll() $$);
-- select cron.schedule('ob_accept_poll_2','0 19 * * 1-5', $$ select public.ob_accept_fallback_poll() $$);

CREATE OR REPLACE FUNCTION public.ob_accept_fallback_poll()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  r  RECORD;
  v_recovered INTEGER := 0;
BEGIN
  -- Busca enrollments (V3 Fase 2) ou li_outbox entries (V2) presos em invite_sent > 8h
  -- Fase 2: filtrar por li_outbox WHERE status='li_invite_sent' AND ob_enrollment_id IS NOT NULL
  --         AND connection_sent_at < NOW() - INTERVAL '8 hours'
  FOR r IN
    SELECT lo.id, lo.unipile_account_id, lo.provider_id, lo.ob_enrollment_id
    FROM li_outbox lo
    WHERE lo.status = 'li_invite_sent'
      AND lo.connection_sent_at < NOW() - INTERVAL '8 hours'
      AND lo.ob_enrollment_id IS NOT NULL  -- só V3 enrollments
    LIMIT 50
  LOOP
    -- Chamar Unipile GET /relations para verificar se lead aceitou
    -- Se sim: UPDATE li_outbox SET status='li_accepted', connection_accepted_at=NOW()
    --         INSERT ob_activities(..., 'li_accept_recovered', ...)
    --         UPDATE ob_enrollments SET next_run_at=NOW() WHERE id=r.ob_enrollment_id
    -- Implementação real via pg_net → Edge Function 'unipile-push' com action='check_relation'
    PERFORM net.http_post(
      url  := current_setting('app.unipile_push_url'),
      body := jsonb_build_object(
        'action',        'check_relation',
        'li_outbox_id',  r.id,
        'account_id',    r.unipile_account_id,
        'provider_id',   r.provider_id,
        'enrollment_id', r.ob_enrollment_id
      )::TEXT
    );
    v_recovered := v_recovered + 1;
  END LOOP;

  RETURN jsonb_build_object('checked', v_recovered, 'ts', NOW());
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_accept_fallback_poll FROM anon, authenticated;
```

**Implicação no `unipile-push`:** Adicionar um case `action='check_relation'` que chama `GET /api/v1/relations?account_id=...` no Unipile, filtra pelo `provider_id`, e se encontrar: atualiza `li_outbox` + `ob_activities` + `ob_enrollments`. **Não interfere com nenhum fluxo existente** — é um case novo e isolado.

---

## Canal Email — Edge Functions V3

### `email-push`

```typescript
// supabase/functions/email-push/index.ts
import { Resend } from 'npm:resend';
import { createClient } from 'jsr:@supabase/supabase-js@2';
import { Liquid } from 'npm:liquidjs';

// Dependências via import maps (deno.json do projeto)

Deno.serve(async (req: Request) => {
  const supabase = createClient(
    Deno.env.get('SUPABASE_URL')!,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );
  const resend  = new Resend(Deno.env.get('RESEND_API_KEY')!);
  const liquid  = new Liquid();

  const { enrollment_id, step_id, lead_id } = await req.json();

  // ── Busca dados ────────────────────────────────────────────
  const { data: enrollment } = await supabase.from('ob_enrollments')
    .select('*, ob_campaigns(*)').eq('id', enrollment_id).single();

  const { data: step } = await supabase.from('ob_steps')
    .select('*, ob_email_templates(*)').eq('id', step_id).single();

  const { data: lead } = await supabase.from('ob_leads')
    .select('*').eq('id', lead_id).single();

  const { data: sender } = await supabase.from('email_senders')
    .select('*').eq('id', enrollment.assigned_email_sender_id).single();

  // ── Render Liquid (mesma sintaxe dos prompts do LinkedIn Engine) ─
  const ctx = {
    firstName: lead.first_name ?? '',
    lastName:  lead.last_name  ?? '',
    company:   lead.company    ?? '',
    title:     lead.title      ?? '',
    ...lead.variables          // variáveis customizadas do lead
  };
  const subject  = await liquid.parseAndRender(step.ob_email_templates.subject, ctx);
  const bodyHtml = await liquid.parseAndRender(step.ob_email_templates.body_html, ctx);

  // ── Message-ID único para correlação de reply ─────────────
  // Formato: <{enrollment_id}-{step_id}@outboundmachine.luby.com.br>
  // O IMAP poller extrai enrollment_id diretamente do In-Reply-To
  const messageId = `<${enrollment_id}-${step_id}@outboundmachine.luby.com.br>`;

  // ── Criar email_outbox (estado inicial) ───────────────────
  const { data: outboxEntry } = await supabase.from('email_outbox').insert({
    ob_enrollment_id:  enrollment_id,
    ob_step_id:        step_id,
    template_id:       step.content.template_id,
    sender_id:         enrollment.assigned_email_sender_id,
    lead_email:        lead.email,
    subject_rendered:  subject,
    body_rendered:     bodyHtml,
    message_id_header: messageId,
    status:            'queued'
  }).select().single();

  // ── Envio via Resend ──────────────────────────────────────
  const { data: sent, error } = await resend.emails.send({
    from:     `${sender.display_name} <${sender.from_email}>`,
    to:       [lead.email],
    subject,
    html:     bodyHtml,
    reply_to: sender.reply_to_email,
    headers:  { 'Message-ID': messageId },
    tags:     [{ name: 'enrollment_id', value: enrollment_id }]
  });

  if (error || !sent) {
    await supabase.from('email_outbox').update({
      status: 'failed', error_message: error?.message
    }).eq('id', outboxEntry.id);
    await supabase.from('ob_activities').insert({
      enrollment_id, lead_id, campaign_id: enrollment.campaign_id,
      step_id, channel: 'email', event_type: 'email_failed',
      payload: { error: error?.message }
    });
    return new Response('error', { status: 500 });
  }

  // ── Atualiza outbox + grava activity ─────────────────────
  await supabase.from('email_outbox').update({
    resend_email_id: sent.id, status: 'sent', sent_at: new Date().toISOString()
  }).eq('id', outboxEntry.id);

  await supabase.from('ob_activities').insert({
    enrollment_id, lead_id, campaign_id: enrollment.campaign_id,
    step_id, channel: 'email', event_type: 'email_sent',
    external_id: sent.id,
    payload: { subject, from_email: sender.from_email, message_id: messageId }
  });

  // ── Incrementa contador diário do sender ─────────────────
  await supabase.rpc('ob_increment_email_count', {
    p_sender_id: enrollment.assigned_email_sender_id
  });

  return new Response('ok', { status: 200 });
});
```

### `resend-webhook`

Recebe eventos de entrega (delivered, opened, clicked, bounced, complained). Verificar assinatura SVIX.

```typescript
// event_type → ob_activities.event_type
const EVENT_MAP: Record<string, string> = {
  'email.delivered':  'email_delivered',
  'email.opened':     'email_opened',
  'email.clicked':    'email_clicked',
  'email.bounced':    'email_bounced_hard',  // checar bounce_type no payload
  'email.complained': 'email_complained'
};

// Fluxo:
// 1. Verificar assinatura (RESEND_WEBHOOK_SECRET)
// 2. resend_email_id → buscar email_outbox
// 3. Se não encontrar → 200 silencioso (não é nosso)
// 4. Atualizar email_outbox.status + timestamp
// 5. Inserir ob_activities
// 6. Se hard bounce → ob_leads.hard_bounced=true
//                   → UPDATE ob_enrollments SET status='bounced', next_run_at=NULL
//                   → INSERT ob_activities('enrollment_stopped_bounce')
```

### `email-reply-check`

Edge Function chamada por pg_cron a cada 5min via `pg_net` ou diretamente via `cron.schedule`.

```typescript
// Fluxo:
// 1. Conectar IMAP em outbound-replies@luby.com.br
// 2. Buscar emails não lidos das últimas 24h (ou com flag \Unseen)
// 3. Para cada email:
//    a. Extrair header In-Reply-To
//    b. Parse do enrollment_id a partir do formato:
//       <{enrollment_id}-{step_id}@outboundmachine.luby.com.br>
//       (regex: /^<([0-9a-f-]{36})-([0-9a-f-]{36})@outboundmachine/)
//    c. Se enrollment_id encontrado:
//       - EXECUTE ob_stop_on_reply(enrollment_id, reply_snippet, 'imap')
//       - Marcar email como lido no IMAP
//    d. Se não encontrado: ignorar (reply para outra caixa)

// ob_stop_on_reply (plpgsql — idempotente):
// UPDATE ob_enrollments
//   SET status='replied', replied_at=NOW(), next_run_at=NULL, next_step_id=NULL
//   WHERE id=enrollment_id
//     AND status NOT IN ('replied','bounced','completed','unsubscribed')
// RETURNING id INTO v_updated;
// IF FOUND THEN
//   INSERT ob_activities(..., 'email_replied', ..., 'enrollment_stopped_reply', ...)
// END IF;
-- Se 0 linhas afetadas: already stopped → noop (sem activity duplicada)
```

---

## `li-screen-post` — Triagem LLM de engajamento social (Fase 2)

Edge Function chamada automaticamente pelo `ob_tick()` antes de qualquer step `linkedin_react_post`, `linkedin_comment_post` ou `linkedin_reply_comment`. **Nunca chamada diretamente pelo usuário.**

### Fluxo de execução no `ob_tick()`

```
ob_tick() encontra enrollment com next_step = linkedin_react_post:
  ↓
Verifica ob_activities: existe li_post_screened para (enrollment_id, step_id)?
  ├── NÃO → chama li-screen-post via pg_net
  │         define next_run_at = NOW() + 2min
  │         CONTINUE (não executa a ação ainda)
  └── SIM → lê payload.safe
        ├── false → ob_skip_step(reason='post_screened_out:{reason}')
        └── true  → executa li_react_post com post_id do payload
```

### Campos do payload de `li_post_screened`

```jsonc
{
  "post_id":       "urn:li:ugcPost:...",
  "post_url":      "https://www.linkedin.com/posts/...",
  "post_text":     "texto completo do post (até 2000 chars)",
  "post_summary":  "LLM: resumo neutro de 1 frase",
  "safe":          true,
  "screen_reason": null    // preenchido apenas quando safe=false
}
```

### Casos de `screen_reason` (safe=false)

| Reason | O que disparou |
|---|---|
| `provider_id_not_resolved` | Não conseguiu resolver o LinkedIn ID do lead |
| `posts_fetch_failed` | Unipile retornou erro ao buscar posts |
| `no_recent_posts` | Lead não tem posts públicos recentes |
| `post_has_no_text` | Post mais recente não tem texto (só imagem/vídeo) |
| `llm_error` | Falha na chamada OpenRouter (conservador: skip) |
| `llm_flagged` | LLM retornou safe=false (motivo genérico) |
| `Política partidária` | Motivo específico retornado pelo LLM |
| `Guerra, conflitos armados` | idem |
| `Religião, crenças religiosas` | idem |
| ... | qualquer outro classificado pelo prompt |

Em todos os casos de `safe=false`, o enrollment **avança** (não para). Apenas aquele step específico é pulado.

### Prompt de triagem (slug `li-screen-post-v1` em `prompts`)

Ver seed em `006_fase2_linkedin_extension.sql`.  
Modelo: `google/gemini-flash-1.5` via OpenRouter.  
Custo: ~$0.00006/call. Para 100 calls/dia/conta: ~$0.006/dia.

### Reutilização do `post_text` para comentários

Quando o step seguinte após `li_react_post` for `li_comment_post`, o `ob_tick()` passa o `post_text` do payload de `li_post_screened` diretamente ao `gen-li-copy`. O comentário é gerado com contexto real do post, não de um template genérico. Slug de prompt: `li-comment-post-ai-v1` (seed em `006`).

---

## Integração com o LinkedIn Engine (Fase 2)

### Schema change mínimo em `li_outbox`

```sql
-- Única alteração no LinkedIn Engine para suportar V3
ALTER TABLE li_outbox
  ADD COLUMN IF NOT EXISTS ob_enrollment_id UUID REFERENCES ob_enrollments(id);

CREATE INDEX idx_li_outbox_enrollment ON li_outbox(ob_enrollment_id)
  WHERE ob_enrollment_id IS NOT NULL;
```

`li_tick()` processa linhas onde `ob_enrollment_id IS NULL` (campanhas V2). `ob_tick()` gerencia as linhas onde `ob_enrollment_id IS NOT NULL` (campanhas V3).

### Patch mínimo em `unipile-push` v5

```typescript
// Adicionar ao FINAL do handler existente (após execução bem-sucedida)
// Não toca em nenhuma lógica V2 — apenas um bloco aditivo

if (body.ob_enrollment_id && body.ob_step_id) {
  // Mapear ação → event_type para ob_activities
  const eventMap: Record<string, string> = {
    'lookup':   'li_lookup_done',
    'invite':   'li_invite_sent',
    'message':  'li_message_sent',
    'visit':    'li_visit_done',
    'check_relation': 'li_accept_recovered'
  };
  const eventType = eventMap[body.action] ?? `li_${body.action}_done`;

  await supabase.from('ob_activities').insert({
    enrollment_id: body.ob_enrollment_id,
    lead_id:       body.lead_id,
    campaign_id:   /* buscar via ob_enrollments */,
    step_id:       body.ob_step_id,
    channel:       'linkedin',
    event_type:    eventType,
    external_id:   unipileResult?.id,
    payload:       { action: body.action, result: unipileResult }
  });
}
```

### Lógica de D+1 no `ob_tick()` para steps LinkedIn (Fase 2)

A mensagem pós-aceite só é enviada no **dia seguinte** ao `connection_accepted_at`. O `ob_tick()` verifica:

```sql
-- Dentro do case 'linkedin_message':
-- Se este step segue um linkedin_invite, verificar D+1
IF EXISTS (
  SELECT 1 FROM li_outbox lo
  WHERE lo.ob_enrollment_id = r_enrollment.id
    AND lo.status = 'li_accepted'
    AND lo.connection_accepted_at::DATE >= CURRENT_DATE  -- aceitou hoje
) THEN
  -- Requeue para amanhã (mesma hora de início)
  UPDATE ob_enrollments SET
    next_run_at = ob_next_sending_day(1, r_campaign.active_days,
                    r_campaign.start_hour, r_campaign.timezone)
  WHERE id = r_enrollment.id;
  -- Não grava skip; é comportamento esperado
END IF;
```

---

## Priorização de steps LinkedIn para o V3

| Step | Fase | Risco | Notas |
|---|---|---|---|
| `linkedin_visit` | 2 | Baixo | ~100/dia/conta |
| `linkedin_invite` | 2 | Baixo | 15–30/dia/conta (conservador) |
| `linkedin_message` | 2 | Baixo | ~40/dia/conta; só 1º grau |
| `linkedin_inmail` | 2 | Baixo | Só Sales Nav / Recruiter; verificar saldo |
| `linkedin_react_post` | 2 | Baixo | li_screen_post injetado automaticamente antes |
| `linkedin_comment_post` | 4 | Médio | Exige LLM contextualizado ao post; mal feito é pior que nada |
| `linkedin_reply_comment` | 4 | Médio | Idem ao comment |
| *(interno)* `li_screen_post` | 2 | Mínimo | Não aparece na UI; injeção automática do motor |
| *(manutenção)* `li_cancel_stale_invites` | 2 | Mínimo | pg_cron semanal; não é step de sequência |

**Descartados permanentemente:** `li_search`, `li_job_applicants`, `li_resume_download`, `li_endorse_skill`.

## Cadências warm-up revisadas

### Situação A — 2º/3º grau, sem post público recente
```
D0  li_visit_profile
D2  li_invite          (convite seco — invite_note_mode=none)
    → aguarda aceite (webhook até 8h; fallback poll 2x/dia)
D+1 li_message
```

### Situação B — 2º/3º grau, com post público recente
```
D0  li_visit_profile
D1  [auto: li_screen_post] → safe? ──────────────────────────┐
                                                             ↓ safe=true
D1  li_react_post           (curtida — usa post_id do screen)│
D3  li_invite               (lead já viu seu nome 2x)        │
    → aguarda aceite                                         │
D+1 li_message              (pode citar post_summary)         │
                                              safe=false ↓    │
                            step_skipped → avança direto para │
                            li_invite (D2)                    │
```

### Situação C — 1º grau (já conectado)
```
D0  [auto: li_screen_post] → safe=true
D0  li_react_post
D1  li_message
```

### Situação D — Email + LinkedIn sequencial (cadência multicanal padrão)
```
D0   email (template em-offer-tpl-v1)
D2   wait
D2   li_visit_profile
D3   wait
D3   [auto: li_screen_post] → safe?
D3   li_react_post (se safe) | skip (se unsafe)
D4   wait
D4   li_invite
     → aguarda aceite
D+1  li_message
```

---

## UI — `outboundmachine.luby.com.br`

### Stack e justificativas

| Camada | Tecnologia | Motivo |
|---|---|---|
| Framework | Next.js 14 App Router | SSR para métricas estáticas; RSC + client components para real-time |
| UI | shadcn/ui + Tailwind | Consistência com outros projetos Luby; shadcn tem tabelas, forms e charts built-in |
| Auth | Supabase Auth (Google OAuth) | SSO com `@luby.com.br`; zero infra extra; RLS honrado automaticamente |
| DB client | `@supabase/ssr` | Cookies-based session; RLS funciona server-side |
| Charts | Recharts | Leve, declarativo, funciona com RSC via client boundary |
| Hosting | Vercel | Deploy por push; custom domain em 2 clicks; preview por PR |
| Domínio | `outboundmachine.luby.com.br` | CNAME → `cname.vercel-dns.com` no DNS da Luby |

### Estrutura de rotas

```
/                               Dashboard global
  → KPIs: campanhas ativas, leads em sequência, respostas 24h, reply rate
  → Feed real-time: ob_activities (Supabase Realtime)
  → Gráfico: atividade diária últimos 14 dias

/campaigns                      Lista de campanhas (status + métricas sumárias)
/campaigns/new                  Wizard 3 passos (Info → Sequence → Review)
/campaigns/[id]                 Detalhe: funil + tabela de leads + timeline
/campaigns/[id]/sequence        Editor de sequência (lista vertical de steps)
/campaigns/[id]/leads           Import CSV + status por lead

/activity                       Feed de atividades filtráveis
/settings
  /settings/email-senders       Mailboxes Resend (CRUD)
  /settings/linkedin-accounts   li_senders — read-only (onboarding via unipile-accounts)
  /settings/suppression         ob_suppression CRUD
  /settings/templates           ob_email_templates (subject + body_html + preview)
```

### Sequence Editor (MVP — sem drag-and-drop)

```
┌─────────────────────────────────────────────────────────┐
│  Sequência A                            [+ Adicionar step]│
├─────────────────────────────────────────────────────────┤
│  1. 📧 Email         "em-offer-tpl-v1"     [Editar][✕] │
│     ↓ Wait 2 dias                                       │
│  2. ⏱  Wait          2 sending days       [Editar][✕]   │
│     ↓                                                   │
│  3. 🔀 Condition     has_linkedin_url?    [Editar][✕]   │
│     ├── YES: 4. 🔗 LI Visit              [Fase 2]       │
│     └── NO:  5. 📧 Email follow-up       [Editar][✕]   │
│                 ↓ Wait 3 dias                           │
│              6. ⏱  Wait         3 days                  │
│              7. 🔚 End                                  │
└─────────────────────────────────────────────────────────┘
```

Steps LinkedIn mostrados mas marcados `[Fase 2]` na Fase 1. Ao tentar adicionar, UI mostra tooltip: *"Canal LinkedIn disponível em breve."*

### RLS para acesso à UI

```sql
-- Acesso de leitura para usuários @luby.com.br e @nearsmarter.com
-- ob_tick e ob_load_campaign exigem service_role (não acessíveis via client-js)

CREATE OR REPLACE FUNCTION auth.is_luby_team() RETURNS BOOLEAN AS $$
  SELECT auth.jwt() ->> 'email' LIKE '%@luby.com.br'
      OR auth.jwt() ->> 'email' LIKE '%@nearsmarter.com'
$$ LANGUAGE sql STABLE;

-- Aplicar em todas as tabelas ob_* e email_*
ALTER TABLE ob_campaigns ENABLE ROW LEVEL SECURITY;
CREATE POLICY "team_only" ON ob_campaigns USING (auth.is_luby_team());
-- Replicar para ob_sequences, ob_steps, ob_enrollments, ob_activities,
--              ob_leads, email_outbox, email_senders, ob_email_templates
```

---

## Infraestrutura e variáveis de ambiente

### Supabase Vault + Edge Secrets

| Chave | V2 / V3 | Status |
|---|---|---|
| `UNIPILE_API_KEY` | V2 | ✅ existe |
| `UNIPILE_DSN` | V2 | ✅ existe |
| `LI_PUSH_SECRET` | V2 | ⚠️ **Copiar Vault → Edge Secret no go-live V2** |
| `OPENROUTER_API_KEY` | V2 | ✅ existe |
| `DISCORD_WEBHOOK_URL_US` | V2 | ✅ existe |
| `RESEND_API_KEY` | V3 | 🆕 adicionar |
| `RESEND_WEBHOOK_SECRET` | V3 | 🆕 adicionar (SVIX signature) |
| `IMAP_REPLY_HOST` | V3 Fase 1 | 🆕 servidor IMAP de `outbound-replies@luby.com.br` |
| `IMAP_REPLY_PORT` | V3 Fase 1 | 🆕 ex.: `993` |
| `IMAP_REPLY_USER` | V3 Fase 1 | 🆕 |
| `IMAP_REPLY_PASS` | V3 Fase 1 | 🆕 app password da conta Google |

### Configurações Postgres (`current_setting`)

```sql
-- Executar com service_role. Substituir <project> por pbvjsixlqnuzcnqahbxu
ALTER DATABASE postgres SET
  app.email_push_url     = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-push';
ALTER DATABASE postgres SET
  app.li_screen_post_url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/li-screen-post';
ALTER DATABASE postgres SET
  app.unipile_push_url   = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-push';
ALTER DATABASE postgres SET
  app.service_role_key   = '<SERVICE_ROLE_JWT>';
ALTER DATABASE postgres SET
  app.li_push_secret     = '<LI_PUSH_SECRET>';
```

### DNS (`outboundmachine.luby.com.br`)

```
# No DNS da Luby (Cloudflare ou registrador atual):
outboundmachine    CNAME  cname.vercel-dns.com.    TTL 300

# Para receber replies de email:
outboundmachine    MX     10  mail.luby.com.br.    TTL 300
# OU: Cloudflare Email Routing (free) → encaminha para caixa IMAP monitorada
```

---

## Roadmap

### Fase 0 — Go-live do LinkedIn Engine (esta semana, zero código)
1. `LI_PUSH_SECRET`: Vault → Edge Secret
2. Onboardar Carol + time via `unipile-accounts`
3. `SELECT li_load_campaign(<id>, <limit>, false)`
4. `SELECT cron.schedule('li_tick','*/10 * * * *', $$ SELECT public.li_tick(false) $$)`
5. Remover `unipile-admin`

### Fase 1 — Email V3 standalone (1–2 semanas)
- [ ] Tabelas: `ob_email_templates`, `email_senders`, `email_outbox`, `ob_campaigns`, `ob_sequences`, `ob_steps`, `ob_enrollments`, `ob_activities`, `ob_suppression`
- [ ] Funções plpgsql: `ob_tick()`, `ob_load_campaign()`, `ob_next_step()`, `ob_next_sending_day()`, `ob_evaluate_condition()`, `ob_is_suppressed()`, `ob_skip_step()`, `ob_stop_on_reply()`
- [ ] Edge Functions: `email-push`, `resend-webhook`, `email-reply-check`
- [ ] pg_cron: `ob_tick` a cada 10min + `email_reply_check_tick` a cada 5min + reset diário de `email_senders.today_sent_count`
- [ ] RLS + `auth.is_luby_team()`
- [ ] **Smoke test**: campanha `[email → wait 2d → email → end]` com 10 leads reais; verificar delivery, reply detection e stop-on-reply

### Fase 2 — Integração LinkedIn core no V3 (2–3 semanas após Fase 1 estável)
- [ ] Migration `006_fase2_linkedin_extension.sql` (`ALTER li_outbox` + caps + `ob_linkedin_sender_available` + `ob_li_accepted_today` + seeds de prompts)
- [ ] Patch em `unipile-push v5`: blocos A (ob_activities), B (cancel_stale_invites), C (check_relation)
- [ ] Edge Function `li-screen-post` deployada
- [ ] `app.li_screen_post_url` configurado via `ALTER DATABASE`
- [ ] `ob_tick()`: cases `linkedin_visit`, `linkedin_invite`, `linkedin_message`, `linkedin_inmail` com caps + D+1 + anti-rajada
- [ ] `ob_tick()`: cases `linkedin_react_post` com injeção automática de `li_screen_post`
- [ ] `ob_accept_fallback_poll()` + pg_cron (2x/dia, horários aleatorizados)
- [ ] `li_cancel_stale_invites` via pg_cron semanal (segunda, 06h UTC)
- [ ] Patch em `unipile-webhook v6`: escrever em `ob_activities` quando `li_outbox.ob_enrollment_id IS NOT NULL`
- [ ] `ob_linkedin_sender_available()` integrada ao `ob_tick()`
- [ ] Janela comercial por campanha (`ob_campaigns.timezone`) no `ob_tick()`
- [ ] `li_senders_daily_reset()` pg_cron diário
- [ ] **Smoke test A**: campanha `[email D1 → wait 2d → li_visit → wait 1d → li_react_post → wait 1d → li_invite → end]`
- [ ] **Smoke test B**: campanha com convite → aceite → mensagem D+1

### Fase 3 — UI (2–3 semanas, paralela à Fase 1)
- [ ] Setup Next.js 14 + Supabase SSR + Vercel + domínio `outboundmachine.luby.com.br`
- [ ] Google OAuth restrito a `@luby.com.br` e `@nearsmarter.com`
- [ ] Dashboard: KPIs + Activity Feed realtime + DailyChart
- [ ] Campaign wizard 3 passos (Info → Sequence Editor → Senders + Review)
- [ ] Sequence Editor: lista vertical de steps, Sheet lateral de config, badge `[Em breve]` para steps LinkedIn
- [ ] Leads import: CSV + field mapper + preview + batch insert
- [ ] Funil por campanha (Recharts)
- [ ] Settings: email senders, templates, suppression
- [ ] `supabase gen types` integrado ao CI

### Fase 4 — Engajamento comentário + operacional avançado (backlog)
- `linkedin_comment_post` e `linkedin_reply_comment`: casos completos no `ob_tick()` com gen-li-copy usando `post_text` do `li_post_screened` como contexto adicional
- Condições de engajamento em tempo real: `email_opened`, `email_clicked`, `li_invite_accepted` (`evaluation_mode: wait_until | within`)
- A/B testing de sequências (`ob_sequences.version = 'B'`)
- Robô de insight: cruza `ob_activities.event_type` × `ob_steps.content.prompt_id/template_id` — identifica quais prompts e templates geram mais resposta por campanha e ICP
- Unipile email API para reply detection (elimina IMAP poller customizado)
- Janela comercial por sender individual (market=br vs us no mesmo tick)
- `criar_campanha()` RPC rápido (roadmap do LinkedIn Engine)

---

## Resumo — o que existe vs o que construir

```
EXISTENTE (LinkedIn Engine)      FASE 1 (email V3)            FASE 2 (LI core + react)
────────────────────────         ──────────────────────        ──────────────────────────
prompts + prompt_configs         001_email_channel.sql         006_fase2_li_extension.sql
li_outbox (li_* states)          002_unified_sequence.sql      li_outbox.ob_enrollment_id
li_senders (invite_cap)          003_helpers.sql               ob_tick() LI cases + caps
li_campaigns (invite_note_mode)  004_ob_tick.sql               ob_accept_fallback_poll()
li_tick() SECURITY DEFINER       005_security_and_cron.sql     li_cancel_stale_invites
li_load_campaign() SEC DEF       ob_tick() (email only)        patch unipile-push (A+B+C)
gen-li-copy v9                   ob_load_campaign()            patch unipile-webhook
unipile-webhook v6               email-push EF                 li-screen-post EF ← NOVO
unipile-push v5 (gated)          resend-webhook EF             injeção automática
unipile-accounts                 email-reply-check EF            react/comment/reply
messages_received                pg_cron: ob_tick + reply      ob_linkedin_sender_avail()
Webhooks Unipile registrados     Reset diário email_senders    ob_li_accepted_today()
Wagner ativo (cap 30/dia)        RLS auth.is_luby_team()       D+1 logic
                                 Smoke test 001-007            li_senders_daily_reset
                                                               Smoke test 201-204

FASE 3 (UI)                      FASE 4 (backlog)
────────────────────────         ──────────────────────────────
Next.js 14 App Router            li_comment_post (Fase 3 step)
outboundmachine.luby.com.br      Condições em tempo real
Google OAuth @luby.com.br        A/B testing sequências
Campaign wizard                  Robô de insight cross-canal
Sequence editor                  Unipile email → reply detect
Leads CSV import                 Janela comercial por sender
Activity feed realtime           criar_campanha() RPC
Funil Recharts
```
