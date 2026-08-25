# ARQUITETURA v2 — CANAL LINKEDIN VIA UNIPILE (Supabase-native)
### Coexistência independente com v1/Lemlist (à la carte) · push síncrono (REST) + webhooks · **orquestração 100% no Supabase (Edge Functions + pg_cron), sem n8n** · Supabase como source of truth

> **O que é este documento:** o desenho arquitetural para executar o braço de **LinkedIn** via **Unipile** (API-first, nuvem), com **toda a lógica orquestrada dentro do Supabase** (Edge Functions + pg_cron + pgmq + Postgres), sem n8n. Mantém o worker **Lemlist (v1)** vivo e religável. Decisões travadas (Seção 1). Itens a verificar antes do build na Seção 12.
> **Gerado em:** 29/06/2026. Substitui: o desenho LinkedHelper (SUPERSEDED) e a versão Unipile/n8n (este doc agora é Supabase-native).

---

## Estado da implementação (atualizado 03/07/2026)

> **⚡ Marcos DEPOIS de 02/07 (este doc descreve o motor `li_*` standalone; abaixo o que veio por cima):**
> - **Market-aware (BR-ready):** janela/Discord/caps por mercado via `li_market_config`, burst por sender, `temperature` por prompt. BR populado e testado (Discord 204).
> - **✅ TESTE E2E REAL passou (02/07):** lookup → (skip 1º grau) → copy IA → **envio real** → resposta → TRAVA → inbox → Discord.
> - **✅ Fase 2 — merge no motor unificado `ob_*` (03/07):** o LinkedIn agora também roda **dentro do `ob_*`** (e-mail + LinkedIn na MESMA sequência, tipo Lemlist; um funil/supressão/inbox). **Dual-tick:** coluna-ponte `li_outbox.ob_enrollment_id`; o `li_tick` vira **legado-only** (processa só `ob_enrollment_id IS NULL`); o `ob_tick` dirige os steps `linkedin_*` **reusando este executor** (`unipile-push`/`gen-li-copy`) e o pacing do ledger, sem regredir nada. O `unipile-webhook` (**v22**) sobe aceite/resposta pro `ob_enrollments` (stop-on-reply cross-canal) + grava no inbox unificado ob-aware. Detalhe: **`PLANO-FASE2-merge-linkedin.md`** + ADR-005.
> - **Versões atuais das edges:** `unipile-push` **v16**, `unipile-webhook` **v22**, `gen-li-copy` **v21** (as v6/v7/v10 citadas abaixo são do retrato de 02/07). Tudo **DESLIGADO** (sem cron); go-live inalterado.

Construído e **deployado no Supabase (nearsmart)**. Validado ao vivo o que está marcado ✅.

**Tabelas:**
- `li_outbox` — ledger **por lead** (1 linha por lead/campanha): alvo + estado + ponteiro `current_step` + handshake da conexão + resposta. Status agora é **ciclo-de-vida** (`li_queued → li_running → li_replied`/`li_completed`). Chaves de match do webhook: `unipile_chat_id` (primária), `unipile_account_id`+`provider_id` (fallback). Tem `network_distance` (roteia 1º grau).
- `li_sequence_steps` (**NOVA, 02/07**) — o **molde da cadência**, 1 linha por toque por campanha (`step_no`, `action` invite|message|inmail, `prompt_version` da copy do passo, `wait_days`, `stop_on_reply`). É o que torna a campanha **modular** (A=2 toques, B=4). Um trigger semeia o padrão (convite seco + 1 msg) em toda campanha nova.
- `li_outbox_steps` (**NOVA, 02/07**) — o **histórico**, 1 linha por toque **executado** (copy renderizada real + `prompt_version` + `sent_at` + ids Unipile + proveniência LLM). É a **proveniência por toque** que o robô de insight lê.
- `li_senders` — contas Unipile (Talent Specialists) + config operacional (market, feature, caps de pacing, priority, warmup, active). FK ← `li_outbox.unipile_account_id`.
- `li_campaigns` + função `li_load_campaign(campaign_id, limit, dry_run)` — define campanha (market, `audience_kind` offer|query, prompt_version, `invite_note_mode`, daily_intake, pool de senders) e o **loader** (enfileira `li_queued` com dedup global + round-robin de sender).
- `prompts` + `prompt_configs` (split) — copy **versionada** (texto puro + config de LLM). Copy = dado, não código (muda sem deploy). Seeds vivos: `li-offer-ai-v1` (ai), `li-offer-tpl-v1` (template).
- `messages_received` (já existia) — inbox unificado; o v2 faz dual-write idempotente (unique `reply_key`).
- `li_webhook_raw` / `li_admin_log` — logs de trial/admin (descartáveis).

**Edge Functions (Supabase) — todas step-aware (canal v3):**
- `unipile-webhook` v7 ✅ — TRAVA de correlação (só grava/notifica se casar com `li_outbox`; ignora echo via `is_sender`); `message_received`→`li_replied`+dual-write+Discord (1ª resposta), `approach_*` vem do **último toque enviado** (`li_outbox_steps`); `new_relation`→grava `connection_accepted_at`.
- `unipile-push` v6 — `lookup` ✅ (read-only, guarda perfil+`network_distance`) · `invite`/`message` por `step_no` (lê a copy do `li_outbox_steps`, grava sent/failed no ledger, **avança `current_step`**; travados por `LI_PUSH_SECRET`; suporta `inmail`).
- `gen-li-copy` v10 — gera a copy de **um passo** (`step_no`): invite→`connection_note`, message→`first_message`, a partir de `prompts`+`prompt_configs`; grava `body_text`+proveniência no `li_outbox_steps` (espelha no `li_outbox` p/ back-compat).
- `unipile-accounts` ✅ — hosted-auth (`link` gera o link de onboarding; `notify` cadastra o sender em `li_senders` sozinho).
- `unipile-admin` — TEMPORÁRIA (registra webhooks/gera links); travar/remover antes do go-live.

**Validado ao vivo:** TRAVA (resposta real do Wagner → ledger + `messages_received` + Discord), lookup de perfil, onboarding por link (Wagner conectou), loader (audiência offer = **1.218 leads**). **Senders ativos:** Wagner (`Y8rpPa1ITSiXbNEg812hpg`, us, classic).

**Webhooks Unipile registrados:** messaging `YzOpP7jfQlq2CA6g13HVAQ`, users `5S75IdKuQNa6Yvf1CrCC7Q` → `…/functions/v1/unipile-webhook`. DSN `api50.unipile.com:18017`.

**Tick = MOTOR DE SEQUÊNCIA GENÉRICO** (reescrito 02/07): a função `li_tick()` **não tem mais cadência escrita nela** — lê os passos da campanha do lead em `li_sequence_steps` e avança o `current_step` (lookup → gen_copy do passo → invite → espera aceite → message no prazo `wait_days` → …). Mantém pacing (agora conta do `li_outbox_steps`), anti-rajada `v_burst=3`, e a **janela comercial US** (America/New_York, seg-sex 9-18h, DST-correto) validada **dentro da própria função** (cron pode rodar 10/10min; off-hours = no-op). Validado em dry-run com campanha sintética de 4 steps (classificação 100%). **Todas as peças core estão prontas.**

**Falta só o GO-LIVE** (toggles operacionais, sem código novo): (1) copiar `LI_PUSH_SECRET` do Vault → **Edge Secret** de mesmo nome (hoje só no Vault → envios tomam 403, safe-by-default); (2) onboardar+ativar **Carol+time** (hoje só Wagner ativo); (3) **carregar a campanha** (`select li_load_campaign(<id>, <limit>, false)`); (4) **agendar o cron** (`select cron.schedule('li_tick','*/10 * * * *', $$ select public.li_tick(false) $$)`); (5) travar/remover `unipile-admin`.

> **Operação no dia a dia:** ver `MANUAL-configurar-campanha.md` (passo a passo simples).

---

## 0. Nomenclatura

| Rótulo | O que é | Estado |
|---|---|---|
| **v.0** | Branch roxo desativado do worker n8n: e-mail com copy de IA, push síncrono Lemlist. | Histórico |
| **v1-worker** | "US - Linkedin/Email Campaign - Talent Pool" (n8n + Lemlist), push síncrono, e-mail. | **Ativo — não descartar** |
| **v2-engine** | **NOVO.** Motor de **LinkedIn via Unipile**, rodando **dentro do Supabase** (Edge Functions + pg_cron). Objeto deste doc. | A construir |
| **Cérebro (Card 1)** | Geração de copy único por IA (3 contextos → 1 msg). No v2 roda como **Edge Function** (modelo v.0). | Em build |

> **Mudança chave vs versões anteriores:** o orquestrador **não é o n8n**. É o **próprio Supabase** — pg_cron agenda, Postgres guarda estado/pacing, Edge Functions falam com Unipile/LLM/Discord. Decidido porque (a) o time **já opera outbound em Edge Functions** (`cto-lemlist-push`, `cto-apollo-pull`, `apply-rules-outreach`, `sync-outbound-journey`…), (b) as extensões necessárias já estão instaladas, (c) a MCP do Supabase tem **escrita** (deploy/migration) enquanto a do n8n é read-only.

Docs relacionados:
- `campanhas/talent-pool/_historico/Arquitetura Supabase — Campanha de Oferta (Talent Pool).md` → pipeline medalhão + v1. Verdade do upstream.
- `HANDOFF-...md` / `runbook-...md` → cérebro (Card 1) + senders (Card 2, Talent Specialists).
- `ARQUITETURA-v2-linkedhelper-canal-linkedin.md` → **SUPERSEDED** (alternativa rejeitada, ADR-002).

---

## 1. Decisões travadas

| # | Decisão | Escolha |
|---|---|---|
| 1 | **Executor do canal LinkedIn** | **Unipile** (API-first, nuvem; push síncrono REST + webhooks) |
| 2 | **Substrato de orquestração** | **Supabase-native** (Edge Functions + pg_cron + pgmq + Postgres). **Sem n8n.** |
| 3 | **Topologia de canais** | Coexistência independente (à la carte): v1 (Lemlist/e-mail) e v2 (Unipile/LinkedIn) autônomos; usa-se um OU outro |
| 4 | **Senders (round-robin)** | **Talent Specialists** (Carol + time). Carol = LinkedIn Recruiter (pode usar InMail → pula o aceite) |
| 5 | **Cadência** | **Modular por campanha** (`li_sequence_steps`): N toques (convite/mensagem/inmail), cada um com copy e `wait_days`. Padrão = convite + 1 msg após aceite. *(Atualizado 02/07: follow-ups já suportados — Seção 5.)* |
| 6 | **Geração da copy** | Inline, como Edge Function (modelo v.0). Guarda `prompt_rendered` p/ insights |
| 7 | **Trava de resposta** | Só grava/notifica se a conversa **casar com um `li_outbox`** (nasceu de prompt nosso). Sem match → **descarte silencioso** |
| 8 | **Notificação Discord** | **Só na 1ª resposta** de cada conversa (as seguintes só gravam) |

---

## 2. Princípio central: o Supabase deixa de ser só SoT e vira o orquestrador

O v1 (Lemlist) tinha o sequenciador embutido. O Unipile dá só **primitivas** (enviar convite/mensagem, lookup, buscar, rastrear convites, webhooks de aceite/resposta). Alguém precisa orquestrar a cadência — e esse alguém é o **Supabase**, não o n8n:

```
pg_cron (agenda) ─► Postgres (decide: estado + pacing) ─► Edge Function (faz a ação no Unipile) ─► grava de volta
Unipile (evento) ─► Edge Function unipile-webhook (TRAVA) ─► grava/notifica só se casar
```

Pilares:
1. **Supabase é o único elo entre v1 e v2 — e passivo.** Os dois não se coordenam; cada um lê o upstream no seu fluxo. Ligar o v2 não exige o v1.
2. **Estado e pacing vivem no Postgres.** A máquina de estados `li_*`, os locks e a contagem de convites/dia por conta são funções SQL — determinístico e auditável.
3. **Edge Functions são adaptadores finos.** Falam com Unipile (fetch síncrono → pega `invite_id`/`chat_id` de volta), com o LLM e com o Discord. Escrevem o resultado de volta no `li_outbox` com service role.
4. **pg_cron é o relógio.** Dispara o "tick" da cadência e o poll de fallback do aceite. **pgmq** (opcional) dá fila + retry + visibility entre o tick e os envios.

---

## 3. Topologia (Supabase-native)

```
   +----------------------------------------------------------------------------------+
   |                                   SUPABASE                                        |
   |                                                                                  |
   |  Postgres:  people/targets/jobs · li_outbox · messages_received                  |
   |             funções li_* (estado, lock, pacing)  ·  Vault (segredos)             |
   |                                                                                  |
   |  pg_cron ── li_tick (a cada ~N min) ──► (plpgsql decide) ──► pg_net.http_post ──┐ |
   |  pg_cron ── li_poll_invites (fallback do aceite) ──────────────────────────────┤ |
   |                                                                                 v |
   |  Edge Functions:                                                                  |
   |    · gen-li-copy     (LLM: nota ≤300 + 1ª msg; grava prompt_rendered)             |
   |    · unipile-push    (lookup / enviar convite / enviar mensagem)  ── fetch ──────────►  UNIPILE ──► LinkedIn
   |    · unipile-webhook (entrada: aceite / message.received)         ◄── webhook ──────────  UNIPILE ◄──
   |          │   TRAVA DE CORRELAÇÃO: processa só se casar com li_outbox              |
   |          ▼                                                                        |
   |    li_outbox  +  messages_received  +  Discord (só 1ª resposta)                   |
   +----------------------------------------------------------------------------------+
                         (v1 / Lemlist segue separado no n8n — à la carte)
```

Cada Edge Function escreve de volta no Postgres com service role, então o fluxo é assíncrono-mas-rastreável: o estado sempre reflete a verdade no `li_outbox`.

---

## 4. Modelo de dados

> ⚠️ Não toca no `people.offer_status` (v1). **Nomes são proposta** — confirmar reais antes de DDL.

### 4.1 `li_outbox` (NOVA) — ledger da cadência

**Identidade / alvo / Unipile**
| Campo | Tipo | Notas |
|---|---|---|
| `id` | uuid (PK) | id interno da cadência |
| `person_id` | fk → people | quem |
| `linkedin_url` / `public_identifier` | text | alvo |
| `provider_id` | text | id do perfil no LinkedIn (do lookup Unipile) — **chave de match no webhook** |
| `unipile_account_id` | text | conta sender (round-robin) — **chave de match no webhook** |
| `unipile_invite_id` | text | retorno do envio de convite |
| `unipile_chat_id` | text | id do chat (após 1ª msg/aceite) — **chave primária de match no webhook** |

**Geração / proveniência (habilita insights)**
| Campo | Tipo | Notas |
|---|---|---|
| `prompt_version` | text | **referência ao prompt usado** (= `prompts.id`, Seção 4.3) — chave do robô de insight |
| `prompt_rendered` | text | *(legado)* prompt exato enviado ao LLM — **não gravado por padrão** (`gen-li-copy` v4+); a referência `prompt_version` basta |
| `prompt_inputs` | jsonb | os 3 contextos (vaga/pessoa/cv) |
| `llm_model` | text | ex.: `gemini-flash` |
| `llm_raw_output` | jsonb | opcional |
| `elementos_usados` | jsonb | elementos de conexão citados |
| `generated_at` | timestamptz | |

**Copy (formato LinkedIn)**
| Campo | Tipo | Notas |
|---|---|---|
| `connection_note` | text | convite ≤ **300 chars** |
| `first_message` | text | 1ª msg (após aceite) |
| `char_count_note` / `char_count_msg` | int | validação |
| `language` | text | `pt-BR`/`en-US` |

**Cadência / estado**
| Campo | Tipo | Notas |
|---|---|---|
| `status` | text | **ciclo-de-vida do lead** (`li_queued`/`li_running`/`li_replied`/`li_completed`/`li_error`/`do_not_contact` — Seção 5) |
| `current_step` | int | **ponteiro do passo atual** na sequência (default 1) |
| `connection_sent_at` / `connection_accepted_at` | timestamptz | handshake da conexão (convite enviado / aceite) |
| `msg1_sent_at` | timestamptz | *(legado/espelho)* — o detalhe por toque agora vive no `li_outbox_steps` |
| `locked_at` / `locked_by` | — | lock atômico do tick |
| `attempts` / `error_reason` | int / text | retry + erro |

**Resposta**
| Campo | Tipo | Notas |
|---|---|---|
| `replied_at` | timestamptz | 1ª resposta |
| `reply_text` | text | a resposta do lead |
| `webhook_raw` | jsonb | payload cru (LGPD: só o necessário) |

> **Proveniência p/ insights (Card 4):** desde 02/07 o carimbo do prompt é **por toque** em `li_outbox_steps.prompt_version` (Seção 4.5) — o robô cruza **resposta × copy-do-passo × prompt** agrupando por passo. Requer prompts versionados/imutáveis (Seção 4.3).

### 4.2 `messages_received` (JÁ EXISTE) — inbox unificado (dual-write)
O v2 grava aqui **além** do `li_outbox` (só no match — Seção 7). Já tem `approach_*` (copy enviada) e `ai_interest*`. Mapa (colunas reais confirmadas — nearsmart):

| Coluna real | v2 grava |
|---|---|
| `reply_key` (NOT NULL) | `uni:` + `unipile_chat_id` + `:` + id da msg (idempotente) |
| `channel` | `'linkedin'` |
| `lead_id` | `li_outbox.id` (**elo pro ledger**) |
| `contact_id` | `person_id` |
| `first_name`/`last_name`/`company`/`linkedin_url` | do `li_outbox` |
| `reply_at` | `replied_at` |
| `reply_message_text` | a resposta do lead |
| `reply_type` | `'linkedin_reply'` |
| `send_user_name` | conta sender (Talent Specialist) |
| `campaign_name` | `'v2_unipile_talent_pool'` |
| `approach_message_text` | `connection_note` / `first_message` |
| `approach_template_name` | `prompt_version` |
| `approach_type` | `'linkedin_invite'` / `'linkedin_message'` |
| `approach_sent_at` | `connection_sent_at` / `msg1_sent_at` |
| `ai_interest` / `ai_interest_level` | nulo no MVP |
| `updated_at` | `now()` |

> Divisão: `messages_received` = inbox multi-fonte (sem prompt). `li_outbox` = ledger v2 + proveniência (referência `prompt_version`). Elo: `messages_received.lead_id = li_outbox.id`.

### 4.3 `prompts` + `prompt_configs` (SPLIT) — copy de outbound
A copy vive em **duas tabelas** (split 01/07, pedido do CTO): `prompts` guarda só o **texto** (registro puro, referenciado pelos ledgers e pelo robô de insight); `prompt_configs` guarda a **config de execução do LLM** (1:1 por `prompt_id`). Copy é **dado, não código** — editar não exige deploy.

**`prompts`** (registro puro)
| Campo | Tipo | Notas |
|---|---|---|
| `id` | text (PK) | id/slug do prompt — referenciado por `li_campaigns.prompt_version` e `li_outbox.prompt_version` |
| `prompt` | text | o texto (modo `ai` = system prompt; **nulo** p/ modo template) |

**`prompt_configs`** (config de execução — 1:1, `prompt_id` FK → prompts.id on delete cascade)
| Campo | Tipo | Notas |
|---|---|---|
| `channel` | text | `linkedin` \| `email` \| … |
| `mode` | text | `ai` (LLM) \| `template` (`{vars}`) |
| `template_note` / `template_message` | text | modo `template` |
| `note_char_limit` / `msg_char_limit` | int | limites (LinkedIn 300 / 500) |
| `llm_model` | text | modelo (modo `ai`) |
| `active` | bool | liga/desliga |

**Convenção de `id` (slug):** `{canal}-{propósito}-{modo}-v{n}` — `li-offer-ai-v1`, `li-offer-tpl-v1`, `em-offer-ai-v1`, … **Regra de ouro:** versionado e **imutável** (mudou → novo `id`), pra manter a referência em `li_outbox.prompt_version` fiel.

**Placeholders** — `ai`: `{person}`/`{lead}`, `{vaga}`, `{cv}`, `{company}`, `{language}`, `{note_limit}`. `template`: `{qualquer_coluna_de_people}` + `{company}`. **Contrato `ai`:** JSON com `connection_note`, `first_message`, `elementos_usados`.

**Modo do convite (`li_campaigns.invite_note_mode`, cadência Rodrigo):** `none` (convite **seco**, default) → `gen-li-copy` grava `connection_note` vazio; `generic` → nota fixa (`li_campaigns.generic_connection_note`); `copy` → nota personalizada. A copy personalizada é sempre a **mensagem pós-aceite** (`first_message`, enviada no **dia seguinte** ao aceite).

Referências (ambas FK, `on update cascade`): `li_campaigns.prompt_version → prompts.id` (**on delete set null**); `li_outbox.prompt_version → prompts.id` (**on delete RESTRICT** — protege a trilha do robô de insight). `prompt_version` NULLable (linhas `li_queued` antes do `gen-li-copy`). *(Nota: com o motor de sequência, o carimbo forte passa a ser `li_outbox_steps.prompt_version` — Seção 4.5.)*

### 4.4 `li_sequence_steps` (NOVA, 02/07) — o molde da cadência (por campanha)
A sequência de toques é **dado**, não código. 1 linha por passo, por campanha. É o que permite campanha A ter 2 toques e B ter 4.

| Campo | Tipo | Notas |
|---|---|---|
| `campaign_id` | fk → li_campaigns | on delete cascade |
| `step_no` | int | ordem (1,2,3,…); UNIQUE(campaign_id, step_no) |
| `action` | text | `invite` \| `message` \| `inmail` |
| `prompt_version` | fk → prompts.id | a copy **daquele passo** (nulo = convite seco) |
| `wait_days` | int | espera antes do passo (na 1ª msg conta do aceite; nas seguintes, do passo anterior) |
| `stop_on_reply` | bool | responder encerra a sequência |
| `active` | bool | liga/desliga o passo |

> **Trigger `li_campaigns_seed_steps`** (AFTER INSERT em `li_campaigns`): toda campanha nova nasce com o padrão (step1 invite seco + step2 message `wait_days=1`), então o fluxo simples do manual não quebra. Para N toques, é só inserir as linhas 3, 4, ….

### 4.5 `li_outbox_steps` (NOVA, 02/07) — o histórico (1 linha por toque executado)
A **proveniência por toque** (o que o robô de insight passa a ler). `li_outbox` = o lead; `li_outbox_steps` = cada toque que efetivamente saiu.

| Campo | Tipo | Notas |
|---|---|---|
| `outbox_id` | fk → li_outbox | on delete cascade; UNIQUE(outbox_id, step_no) |
| `step_no` / `action` | int / text | qual passo |
| `prompt_version` | fk → prompts.id | **carimbo do prompt daquele toque** — chave do insight |
| `status` | text | `pending`/`copy_ready`/`sent`/`skipped`/`failed` |
| `body_text` / `char_count` | text / int | a copy **renderizada** que foi enviada |
| `sent_at` | timestamptz | quando saiu (base do pacing e do `wait_days` seguinte) |
| `unipile_invite_id` / `unipile_message_id` / `unipile_chat_id` | text | ids do Unipile |
| `llm_model` / `llm_raw_output` / `prompt_inputs` / `elementos_usados` | — | proveniência LLM do toque |
| `error_reason` | text | falha |

> **Robô de insight (atualizado):** cruza **resposta × copy-do-passo (`body_text`) × prompt (`prompt_version`)** agrupando por passo — junta `li_outbox_steps.prompt_version = prompts.id`. (Antes era 1 carimbo no `li_outbox`; agora é por toque.)

---

## 5. Máquina de estados — ciclo-de-vida do lead + motor de passos

Desde 02/07 a cadência é **modular** (`li_sequence_steps`): cada campanha define seus toques. O `li_outbox.status` deixou de marcar o passo específico e virou um **ciclo-de-vida do lead**; o passo atual é o ponteiro `current_step`, e o detalhe de cada toque vive no ledger `li_outbox_steps`.

```
[li_queued]  (carregado; current_step=1)
     │  li_tick (motor genérico) lê o passo (step_no ≥ current_step) em li_sequence_steps
     ▼
[li_running]  ← percorre os passos da campanha, 1 ação por tick:
     · lookup (se network_distance nulo) → guarda provider_id / network_distance
     · action=invite  → (1º grau pula) → unipile-push → connection_sent_at → espera o aceite
                        (webhook new_relation → connection_accepted_at)
     · action=message → gate: aceito? + passou wait_days? + não respondeu?
                        → gen-li-copy(step_no) → unipile-push(step_no) → sent_at no ledger, current_step++
     · action=inmail  → mensagem via InMail (Recruiter), sem exigir aceite
     ▼
[li_replied]   ← unipile-webhook message_received (com TRAVA) → messages_received + Discord (1ª resposta)
[li_completed] ← acabaram os passos sem resposta

   Falha → [li_error] (retry via attempts; backstop attempts<6)   ·   opt-out/DNC → [do_not_contact]
```

**`wait_days` (timing):** na 1ª mensagem conta a partir do **aceite** (`connection_accepted_at`); nas seguintes, a partir do `sent_at` do toque anterior (em dias, fuso ET). Ex.: cadência do Rodrigo = `wait_days=1` na mensagem pós-aceite ("dia seguinte").

**Idempotência:** o tick faz lock atômico (`locked_at`, stale 5min) antes de agir; o `unipile-push` não re-envia um passo já `sent` (checa `li_outbox_steps.status`) e limpa o lock ao concluir. Estado nunca rebaixa. Webhook repetido é no-op (via `reply_key`).

> Os status granulares antigos (`li_copy_ready`/`li_invite_sent`/`li_accepted`/`li_msg1_sent`) seguem no CHECK por back-compat, mas o motor novo **não os usa**.

---

## 6. Motor de execução (Edge Functions + pg_cron)

### 6.1 Componentes
| Componente | Tipo | Faz |
|---|---|---|
| `li_tick` | **pg_cron** (~a cada 10 min) | **motor genérico**: lê os passos da campanha (`li_sequence_steps`) e avança o `current_step` de cada lead |
| motor | **plpgsql** | seleciona leads por estado + pacing, faz lock, resolve o passo atual, dispara a Edge Function certa via `pg_net.http_post` |
| `gen-li-copy` | **Edge Function** | gera a copy de **um passo** (`step_no`): LLM (OpenRouter) ou template → grava `body_text`+proveniência no `li_outbox_steps` |
| `unipile-push` | **Edge Function** | `fetch` Unipile: lookup de perfil, enviar convite, enviar mensagem. Grava `provider_id`/`invite_id`/`chat_id` + novo estado |
| `unipile-webhook` | **Edge Function** (`verify_jwt:false`) | recebe aceite + `message.received`; aplica a **TRAVA** (Seção 7); grava + Discord |
| `li_poll_invites` | **pg_cron** (fallback) | via `unipile-push`, lista convites aceitos → `li_accepted` (caso o webhook de aceite falhe) |
| segredos | **Vault** | Unipile API key (DSN), OpenRouter key, Discord webhook URL |
| fila (opcional) | **pgmq** | `li_send_q` entre o tick e os envios → retry/visibility |

> **Padrão a clonar:** `cto-lemlist-push` (push pra Lemlist via Edge Function) é o gabarito direto do `unipile-push`. Ler essa função no build pra herdar convenções (auth, service role, error handling).

### 6.2 O tick (motor genérico, por passo)
```
li_tick (pg_cron) → motor plpgsql, p/ cada lead li_queued/li_running (lock + pacing):
  0) network_distance nulo ─► dispara lookup (unipile-push)
  1) resolve o passo atual (step_no ≥ current_step, ativo) em li_sequence_steps
  2) action=invite:  1º grau → pula (marca aceito) ; senão convite (unipile-push) → connection_sent_at
  3) action=message: gate aceite + gate wait_days + não-respondeu
        ─► sem copy do passo? dispara gen-li-copy(step_no)
        ─► com copy?         dispara unipile-push(message, step_no) ─► sent_at no ledger, current_step++
  4) passo > último ─► li_completed
```
- Cada Edge Function escreve o resultado de volta (estado + ids + ledger do passo) com **service role** — não precisa da resposta HTTP no SQL (resolve o "pg_net é assíncrono").
- pg_cron → plpgsql → `net.http_post(<func_url>, body {outbox_id, step_no}, headers com anon + x-li-secret do Vault)`.

### 6.3 Contrato das chamadas Unipile (dentro de `unipile-push`)
| Ação | Chamada | Grava |
|---|---|---|
| Lookup de perfil | GET por url/identifier | `provider_id`, `public_identifier`, headline, network_distance, premium/recruiter |
| Enviar convite | POST (`account_id`, `provider_id`, `connection_note`) | `unipile_invite_id` → `li_invite_sent` |
| Enviar 1ª mensagem | `POST /chats/{id}/messages` (ou iniciar chat) com `first_message` | `unipile_chat_id` → `li_msg1_sent` |
| Listar convites aceitos | GET (poll) | avança `li_accepted` (fallback) |

A copy vai **direto no corpo** — sem passo de variável.

---

## 7. Webhook de entrada + TRAVA DE CORRELAÇÃO (o filtro)

O `message.received` do Unipile dispara pra **toda** conversa que a conta da Talent recebe (inclusive papo orgânico). A `unipile-webhook` só age se a conversa **nasceu de um prompt nosso** — e isso é provado pela existência de um `li_outbox` que casa (toda linha do `li_outbox` é uma abordagem por prompt).

### 7.1 Lógica da trava (na Edge Function `unipile-webhook`)
```
on message.received:
  0. Direção: se a mensagem foi enviada por NÓS (echo da conta sender) → ignora.
  1. MATCH no li_outbox:
       PRIMÁRIO:  unipile_chat_id = payload.chat_id
       FALLBACK:  unipile_account_id = payload.account_id
                  AND provider_id   = payload.sender.provider_id
                  AND status ∈ (li_invite_sent, li_accepted, li_msg1_sent, li_replied)
  2. SEM match → DESCARTE SILENCIOSO. Não grava em messages_received, não toca o
     li_outbox, não notifica o Discord. (Sem log — decisão #7. O match TEM que ser confiável.)
  3. COM match:
       - li_outbox: se ainda não respondeu → status=li_replied, replied_at, reply_text
         (captura unipile_chat_id se faltava)
       - insert messages_received (dual-write; reply_key idempotente)
       - Discord: notifica SÓ se for a 1ª resposta da conversa (li_replied recém-setado).
         Respostas seguintes só gravam em messages_received, sem novo ping.
```

### 7.2 Webhook de aceite
```
on new_relation (aceite):
  match li_outbox por (account_id, provider_id) com connection_sent_at ≠ null
  e connection_accepted_at = null  →  grava connection_accepted_at
  (o próximo li_tick manda a mensagem do passo seguinte, respeitando wait_days)
```

### 7.3 Por que o match precisa ser confiável (decisão #7)
Como o descarte é **silencioso e sem log**, um match que falhe = resposta perdida de vez. Mitigações no build:
- Sempre capturar `unipile_chat_id` no envio da 1ª mensagem (match primário forte).
- Garantir `provider_id` gravado no lookup (match de fallback).
- Normalizar identifiers (provider_id estável; cuidado com vanity vs numérico).
- Testar no trial os dois caminhos (responder antes e depois do aceite).

---

## 8. Pacing e throughput (no Postgres + pg_cron)

Teto = LinkedIn (~20–25 convites/dia/conta, limite semanal). Pacing é nosso:
- Função de pacing conta convites enviados por `account_id` no dia/semana; o tick só envia se abaixo do cap.
- Round-robin entre os seats Talent Specialists; contas novas com cap menor (aquecimento, Card 2); Carol (Recruiter) = maior cadência.
- Unipile repassa rate-limit headers → ao bater limite, `unipile-push` reagenda (incrementa `attempts`, deixa pro próximo tick).
- **Segurança da conta depende do pacing** (reverse engineering).

---

## 9. Roteamento de resposta

```
reply e-mail (Lemlist, v1)        ─┐
                                   ├─► DISCORD (canal outbound) ─► Wagner / Maise fecham
reply LinkedIn (unipile-webhook)  ─┘     + dual-write messages_received + li_outbox  (só no match; só 1ª resposta)
```
`messages_received` = inbox unificado (todas as fontes). Discord só na 1ª resposta de cada conversa (decisão #8).

---

## 10. Rollout

| Fase | Escopo |
|---|---|
| **0 — Trial/spike** | Trial 7 dias Unipile: conectar 1 conta; testar via `unipile-push` rascunho: lookup + convite + mensagem; e o `message.received` (ver payload: `chat_id`? direção? `provider_id`?). |
| **1 — MVP** | Migration `li_outbox` + funções de estado/pacing; Edge Functions `gen-li-copy`, `unipile-push`, `unipile-webhook`; pg_cron `li_tick`/`li_poll_invites`; Vault. Cadência convite + 1ª msg após aceite. Copy revisada (amostra c/ Rodrigo). |
| **2 — Follow-ups** | ✅ **Feito (02/07):** cadência modular via `li_sequence_steps` (N passos por campanha, cada um com `wait_days`+copy). A/B de copy por passo via `prompt_version`. |
| **3 — Insights (Card 4)** | Rotina cruza resposta × copy × `prompt_rendered`; grava `insights`. Campos do `li_outbox` já gravam tudo. |

---

## 11. Custos
- **Unipile:** $55/mês até 10 contas (chamadas ilimitadas; pós-pago pelo pico). ~3 contas Talent = piso de $55.
- **Supabase:** sem custo extra de orquestração (sem n8n no v2; usa Edge Functions/pg_cron já existentes).

---

## 12. Riscos e itens a VERIFICAR antes do build

| # | Item | Por que importa |
|---|---|---|
| 1 | **Payload do `message.received`**: traz `chat_id`? direção (quem enviou)? `provider_id` do remetente? | É a base da TRAVA. Sem isso o match falha e a resposta some (descarte silencioso). |
| 2 | **`chat_id` no envio**: o Unipile devolve `chat_id` ao enviar a 1ª msg? | Match primário. Se não, dependemos do fallback (account+provider). |
| 3 | **Detecção de aceite**: webhook nativo vs só poll | Define o gatilho de `li_accepted`. |
| 4 | **Nomes reais** de tabelas/colunas no Supabase | Validar-antes-de-escrever. |
| 5 | **Carol = Recruiter** | InMail pode pular o aceite → ramo alternativo da cadência. |
| 6 | **Conexão white-label** das contas Talent no Unipile | Cada conta autentica 1× (avisar Gi/Carol — Card 2). |
| 7 | **pg_net → Edge Function auth** | service key no Vault; headers corretos no `net.http_post`. |
| 8 | **Pacing seguro** | convites/dia + limite semanal por conta; reverse engineering = risco de bloqueio. |
| 9 | **Dedup entre canais** (só se v1 e v2 rodarem juntos) | Baixa prioridade (à la carte). |

---

## 13. Decisões de arquitetura (ADRs)

**ADR-002 — Unipile como executor de LinkedIn (substitui LinkedHelper).** Aceito 29/06. Unipile preserva o push síncrono do v.0/v1 (REST + webhooks), na nuvem. LinkedHelper rejeitado (inverte p/ CSV+async, máquina ligada).

**ADR-003 — Orquestração Supabase-native (sem n8n) para o v2.** Aceito 29/06.
- **Contexto:** o Unipile dá primitivas, não sequenciador. Precisa de orquestrador. O time já opera outbound em Edge Functions; extensões (pg_cron, pg_net, pgmq, vault) já instaladas; MCP Supabase tem escrita, n8n é read-only.
- **Decisão:** orquestrar a cadência inteira no Supabase — pg_cron (relógio) + Postgres (estado/pacing) + Edge Functions (adaptadores Unipile/LLM/Discord) + pgmq (fila opcional). n8n fica só com o v1.
- **Consequências (+):** um sistema só (SoT + lógica); versionável por migration/deploy; herda padrões já provados (`cto-lemlist-push`); sem custo extra.
- **Consequências (−):** observabilidade/retry você constrói (status, attempts, pgmq, logs de function) — sem o log visual do n8n; LLM chain vira código TS.

**ADR-004 — Cadência como DADO (motor de sequência), não hardcoded no tick.** Aceito 02/07.
- **Contexto:** o MVP tinha a cadência (convite→msg1) escrita no plpgsql do `li_tick` e parava em 1 mensagem. Pedido: campanhas modulares (A=2 toques, B=4), "replicar o lemlist".
- **Decisão:** "todo toque é step". A sequência vira **dado** em `li_sequence_steps` (molde por campanha) + `li_outbox_steps` (ledger por toque executado, com proveniência). O `li_tick` vira um **motor genérico** que percorre os passos; o `li_outbox.status` vira ciclo-de-vida e o passo atual é o ponteiro `current_step`.
- **Consequências (+):** número/ordem/copy/espera de cada toque é config (sem deploy); proveniência **por toque** enriquece o robô de insight; um trigger semeia o padrão em campanha nova (fluxo simples não quebra).
- **Consequências (−):** mais uma tabela (o ledger por toque); as 3 Edge Functions viraram step-aware; os status granulares antigos ficam só como legado no CHECK.

**ADR-005 — Merge do LinkedIn no motor unificado `ob_*` (Fase 2).** Aceito 03/07.
- **Contexto:** o e-mail já roda no `ob_*` (V3). Para o modelo Lemlist (e-mail + LinkedIn na mesma sequência, com funil/supressão/inbox únicos), o LinkedIn precisa ser dirigido pelo mesmo motor — sem jogar fora o `li_*` já validado.
- **Decisão: dual-tick.** Coluna-ponte única `li_outbox.ob_enrollment_id`. O `li_tick` vira **legado-only** (processa só linhas `ob_enrollment_id IS NULL`); o `ob_tick` passa a dirigir os steps `linkedin_*` (invite/message/inmail) **reusando** o executor `unipile-push`/`gen-li-copy` e o pacing do ledger (`ob_li_budget`), espelhando a lógica do `li_tick` (janela por mercado, D+1 pós-aceite, burst por conta). O `unipile-webhook` (v22) sobe aceite/resposta pro `ob_enrollments` (stop-on-reply **cross-canal**) e grava no inbox unificado `messages_received` (ob-aware).
- **Consequências (+):** uma sequência, um funil, uma supressão, um event-log (`ob_activities`) pros 2 canais; reuso total do executor LinkedIn (não duplica); pacing compartilhado pelo ledger; `li_*` legado intacto.
- **Consequências (−):** dois ticks convivendo (mitigado com **cron escalonado**: `li_tick` nos min 0,10,20…; `ob_tick` nos 5,15,25…); a copy do convite ob-driven começa "seca" (nota IA vem depois).
- **Detalhe:** `PLANO-FASE2-merge-linkedin.md`. Complemento: a **Fase 2d** trouxe IA de copy pro e-mail (`gen-email-copy`), simétrica ao `gen-li-copy` — ver `ARQUITETURA-v3-outbound-email.md §4.3.1`.

---

## 14. Recursos / IDs (preencher no build)

| Recurso | Valor |
|---|---|
| Projeto Supabase | `nearsmart` (`pbvjsixlqnuzcnqahbxu`, us-east-2) |
| Extensões (instaladas) | `pg_cron` 1.6.4 · `pg_net` 0.19.5 · `pgmq` 1.4.4 · `supabase_vault` · (`http` disponível) |
| Edge Functions novas | `gen-li-copy` · `unipile-push` · `unipile-webhook` |
| Padrão a clonar | `cto-lemlist-push` (push externo via Edge Function) · `submit-lead` (webhook receiver, `verify_jwt:false`) |
| pg_cron jobs | `li_tick` (cadência) · `li_poll_invites` (fallback aceite) |
| Vault | Unipile DSN/key · OpenRouter key · Discord webhook URL |
| Unipile | `account_id` por Talent Specialist (preencher) |
| Tabelas | `li_outbox` (nova) · `messages_received` (existe) · `people`/`targets` (upstream) |
| Router de resposta | Discord (canal outbound) → Wagner / Maise |

---

*Documento de arquitetura — Time Growth Luby. v2 (Unipile, Supabase-native, **cadência modular por steps** desde 02/07). Go-live: copiar `LI_PUSH_SECRET` pro Edge Secret, ativar senders, carregar campanha (`li_load_campaign`), agendar o cron `li_tick`.*
