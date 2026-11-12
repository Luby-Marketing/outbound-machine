# ARQUITETURA V3 — CANAL DE E-MAIL (Outbound Machine, motor unificado `ob_*`)
### Motor multicanal único (e-mail Resend + LinkedIn Unipile) rodando 100% no Supabase (SQL + Edge Functions + pg_cron). **Fase 1 = e-mail.** Envio Resend + rastreio por webhook + **detecção de resposta por WEBHOOK (Resend Receiving)**. Supabase como orquestrador e source of truth.

> 🔄 **ATUALIZAÇÃO 25/07/2026 — a detecção de resposta migrou para WEBHOOK.** As respostas agora chegam pelo **Resend Receiving → edge `email-inbound`** (MX prio 9 no domínio, valor **por região**), que casa o enrollment (Message-ID via `headers` → fallback por endereço), **para a sequência** e **encaminha** para a caixa humana (`email_senders.forward_to`). Ativo e validado E2E nos domínios de outbound; fonte de verdade em **`public.ob_inbound_domains`**. Doc operacional: `v2/implementacoes/fase2/webhook-recebimento-RUNBOOK.md`. Contrato da `messages_received` atualizado: `campaign_id` (uuid), `prompt_version`, e o **corpo** vem da Received Emails API (o webhook só manda metadados).

> 🔄 **ATUALIZAÇÃO 28/07/2026 — poller IMAP DESLIGADO + n8n retirado + alertas de saúde do motor.** (1) O **poller `email-reply-check` foi DESLIGADO** (cron `email_reply_check` unscheduled) — o webhook (Resend Receiving → `email-inbound`) é agora a **ÚNICA** fonte de detecção de resposta, nos **4** domínios (`+lubysoftware.co`). Cobertura verificada (todas as caixas de resposta e domínios de sender em `ob_inbound_domains` com `webhook_enabled=true`). O edge `email-reply-check` segue deployado só para eventual restore. **⇒ As menções abaixo ao poller como "FALLBACK ativo" são HISTÓRICAS.** (2) Os ramos redundantes do **n8n foram retirados**; nosso lado é autossuficiente (só o ramo lemlist fica). (3) **Alertas de saúde do motor** (`ob_engine_alerts` → edge `ob-engine-alert` → Discord, modelo caiu→voltou) monitoram, entre outros, o **webhook de inbound mudo** (e-mail e LinkedIn) e o **Resend com falha** — cobrindo o risco de o webhook virar ponto único. Doc: `v2/implementacoes/fase2/ob_engine_alerts.sql` + `ALERTAS-MOTOR-RUNBOOK.md`.

> Par deste doc: **`MANUAL-campanha-email.md`** (mão na massa). Relacionado: `ARQUITETURA-v2-unipile-canal-linkedin.md` (o motor `li_*` de LinkedIn, que o `ob_*` absorve na Fase 2). Implementação: `v2/implementacoes/fase1/`.

---

## Estado da implementação (03/07/2026)
**Fase 1 (e-mail) CONSTRUÍDA, validada E2E (envio → delivery → reply-stop) e DESLIGADA** (sem cron, sem campanha em produção → nada envia). Aplicado no projeto **nearsmart** (`pbvjsixlqnuzcnqahbxu`), aditivo, **sem tocar no `li_*`**. Migrations `ob_fase1_001..008`. 21 caixas de envio populadas e validadas. Falta só o go-live (copy/sequência/leads de uma campanha real + agendar o cron).

> **Também prontas + validadas E2E + DESLIGADAS (03/07):** **Fase 2** (merge do LinkedIn no `ob_*` — ver `PLANO-FASE2-merge-linkedin.md`) e **Fase 2d** (IA de copy do e-mail — ver `implementacoes/fase2d/HANDOFF-2d.md`). Por causa do 2d, a copy de e-mail agora pode ser **Liquid (template) OU IA** (`gen-email-copy`), escolhida por step — ver **§4.3.1**. Migrations do 2d: `ob_fase2d_001..002`.

---

## 0. Nomenclatura
- **`ob_*`** = motor unificado (**o**ut**b**ound). Tabelas de campanha/sequência/enrollment/atividade valem p/ **todos os canais**.
- **`email_*`** = específico do canal de e-mail (`email_senders`, `email_outbox`).
- **Enrollment** = a "inscrição" de um lead numa campanha (uma máquina de estados por lead × campanha).
- **Step / toque** = um nó da sequência (email, wait, condition, end, e — na Fase 2 — linkedin_*).
- **Outbox** = ledger de execução (1 linha por e-mail disparado), análogo ao `li_outbox`.
- **Caixa de envio (sender)** vs **caixa de resposta (reply mailbox)**: no modelo atual são a mesma (`reply_to = from`; ver §9).

## 1. Decisões travadas
1. Motor **unificado `ob_*`** por cima do `li_*`; **Fase 1 = só e-mail** e **não toca** no LinkedIn.
2. Executor de e-mail = **Resend** (API REST de envio). Sem Lemlist/n8n neste canal.
3. Orquestração **100% no Supabase** (pg_cron → `ob_tick` plpgsql → Edge Functions via `pg_net`).
4. Copy por **template Liquid** (`ob_email_templates`) **ou IA** (`gen-email-copy`, Fase 2d) — escolhida **por step** (`content.template_id` vs `content.prompt_id`). Ver §4.3.1.
5. **Fire-and-confirm** no envio (cria outbox `queued`, confirma `sent` antes de avançar) — não fire-and-forget.
6. **Janela comercial por campanha** (timezone/dias/horas da própria `ob_campaigns`).
7. Detecção de resposta: **WEBHOOK (Resend Receiving)** — poller IMAP foi desligado 28/07 (ver banner). Ver §9.
8. **Secrets no Vault**; funções sensíveis são `SECURITY DEFINER` + só `service_role`; Edge Functions **fail-closed**.
9. **Safe-by-default**: sender novo entra `paused`; Edge Functions recusam sem secret; nada envia sem cron.

### 1.1 "Unificado / multicanal" = UM motor; o canal é escolhido **POR CAMPANHA** (single-channel é 1ª classe)
> Ponto importante pra não confundir. **"Multicanal" descreve o MOTOR** (ele sabe e-mail e LinkedIn), **não obriga misturar os dois numa campanha.** A sequência é só uma lista de `ob_steps`, cada um com um `type`:
> - só steps **`email`** → **campanha de e-mail pura**;
> - só steps **`linkedin_*`** → **campanha de LinkedIn pura**;
> - **misturados** → campanha multicanal (opcional).
>
> Quem decide é a campanha (pelos steps que você cria). **É o modelo do Lemlist:** um sistema só, e você monta email-only, LinkedIn-only **ou** misto — campanha a campanha.
>
> **"Unificado" = uma infra só** (as mesmas tabelas de campanha/sequência/enrollment/atividade, um funil, uma supressão, um lugar de gestão). **NÃO** significa forçar e-mail + LinkedIn juntos.
>
> **Situação atual:** o e-mail já roda no `ob_*`; o **LinkedIn ainda roda no motor separado `li_*`** (tabelas `li_*` + `li_tick`, ver `ARQUITETURA-v2-unipile-canal-linkedin.md`). A **Fase 2** traz o LinkedIn pra dentro do `ob_*` → tudo vira **um sistema só**, com o canal escolhido por campanha. (Dava pra manter os dois à la carte/separados — mas unificar é o que entrega o modelo Lemlist + relatório único.)

## 2. Princípio central: Supabase é o orquestrador
O `ob_tick()` (plpgsql, via pg_cron) é o cérebro: pega os enrollments prontos, decide o próximo passo, e dispara Edge Functions "burras" (adaptadores) via `pg_net`. As Edge Functions falam com o mundo externo (Resend, IMAP) e **escrevem de volta** no banco (com service role) — resolvendo o fato de o `pg_net` ser assíncrono. Todo estado e toda decisão vivem no Postgres.

## 3. Topologia (Supabase-native)
```
pg_cron ─┬─ ob_tick(false)         → processa enrollments, cria email_outbox, chama email-push (pg_net)
         └─ (email-reply-check      → poller IMAP — DESLIGADO 28/07, edge segue deployado p/ restore)

Recebimento (ÚNICA fonte desde 28/07):
  Resend Receiving (MX prio 9) → email.received → email-inbound (casa+para+encaminha)

Saúde do motor:
  ob_engine_alert (cron */15) → ob-engine-alert → Discord (webhook mudo / Resend down / conta LI caída / ...)

Edge Functions (verify_jwt=false, fail-closed):
  email-push        ← ob_tick.        Renderiza Liquid + envia via Resend + grava outbox 'sent' + activity
  resend-webhook    ← Resend.         delivered/opened/clicked/bounced/complained → outbox + activities + stop
  email-inbound     ← Resend Receiving. email.received → casa enrollment, ob_stop_on_reply, encaminha p/ forward_to
  email-reply-check ← (cron DESLIGADO 28/07). Poller IMAP das caixas; kept p/ restore
  ob-engine-alert   ← cron.           Alerta de saúde do motor no Discord (modelo caiu→voltou)

Vault: OB_PUSH_SECRET · (RESEND_* como Edge secrets; RESEND_INBOUND_SECRET p/ o email-inbound) · imappw-<email> (app passwords IMAP) · service key (auto)
```

## 4. Modelo de dados

### 4.1 `ob_campaigns` — a campanha
`id`, `name`, `status` (draft/active/paused/completed/archived), **janela**: `active_days` int[] (1=seg…5=sex), `start_hour`, `end_hour`, `timezone` (ex. America/Sao_Paulo); **comportamento**: `stop_on_reply`, `stop_on_bounce`. (Campos `invite_note_mode`/`generic_connection_note` são herança do LinkedIn — Fase 2.)

### 4.2 `ob_sequences` + `ob_steps` — a cadência (o molde)
- `ob_sequences`: `campaign_id`, `version` (A/B — A/B testing é Fase 4), `is_active`.
- `ob_steps`: grafo. `sequence_id`, `parent_step_id` (nullable), `branch_direction` (yes/no), `sort_order`, **`type`** (`email` · `wait` · `condition` · `end` · `linkedin_*` na Fase 2), **`content`** jsonb por tipo:
  - email (template Liquid): `{"template_id":"em-offer-tpl-v1"}` · **ou e-mail por IA (Fase 2d): `{"prompt_id":"em-offer-ai-v1"}`** (opcional `"language":"pt-BR"`)
  - wait: `{"days":2}`
  - condition: `{"type":"has_email|has_linkedin_url|custom_variable", ...}`
- **Autoria PLANA** (recomendada): todos os steps com `parent_step_id NULL` e `sort_order` 0..n. **Ou autoria em árvore** (parent→child) p/ branching. `ob_next_step()` suporta os dois.

### 4.3 `ob_email_templates` — a copy (Liquid)
`id` (slug `em-{propósito}-{modo}-v{n}`, ex. `em-offer-tpl-v1`), `name`, **`subject`**, **`body_html`** (sintaxe **Liquid**: `{{ firstName }}`, `{% if title contains "CTO" %}…{% endif %}`), `variables` text[]. **Imutável** (trigger bloqueia UPDATE — mudou a copy = novo slug). Variáveis disponíveis no render: `firstName`, `lastName`, `company`, `title`, `senderName` + tudo de `ob_leads.variables`.

### 4.3.1 Copy por IA — `gen-email-copy` (Fase 2d)
Alternativa ao template Liquid: copy **personalizada por lead** (icebreaker/contexto), simétrica ao `gen-li-copy` do LinkedIn. **O modo é por step**, no `ob_steps.content`: `{"template_id":"…"}` = Liquid (§4.3, inalterado) · `{"prompt_id":"…"}` = IA. **Discriminador no envio = `email_outbox.prompt_version IS NOT NULL`.**
- **A copy é DADO** (não código): `prompts.prompt` (o texto/intenção) + `prompt_configs` (`channel='email'`, `mode='ai'`, `llm_model`, `note_char_limit`=limite do subject, `msg_char_limit`=limite do corpo, `temperature`). Versionada/imutável (mudou = novo slug). Modelo em produção: `openai/gpt-4o-mini`.
- **Fluxo de 2 fases (fire-and-confirm, espelha o `gen_copy`→envio do LinkedIn):** o `ob_tick` cria o `email_outbox` em **`awaiting_copy`** e dispara o **`gen-email-copy`** (sem reservar cap); o `gen-email-copy` grava `subject_rendered`/`body_rendered` + `prompt_version` e vira **`queued`**; no próximo tick o `ob_tick` **reserva o cap** e dispara o `email-push`, que **envia a copy da IA como está** (pula o Liquid).
- **`gen-email-copy`** (Edge, `verify_jwt=false`, `x-ob-secret`, fail-closed): contexto por lead = `ob_leads` (+ `people`/`targets` via `people_id`, opcional); chama OpenRouter; **é dono do contrato de saída** (força JSON `{subject, body}` via system message → funciona mesmo com prompt sem instrução de formato). Idempotente (só age em `awaiting_copy`); em falha mantém `awaiting_copy` (o `ob_tick` faz o retry/backoff, até 3×).
- **Proveniência:** `email_outbox.prompt_version` (FK→`prompts.id`) = o elo copy↔envio p/ o robô de insight (análogo ao `li_outbox_steps.prompt_version`).

### 4.4 `email_senders` — as caixas de envio
`id`, `display_name`, `from_email` (unique), **`reply_to_email`** (= `from_email` no modelo atual), **`forward_to`** (destino do encaminhamento da resposta pelo `email-inbound`), `resend_domain` (verificado no Resend), `owner` (pessoa), **pacing**: `daily_limit`, `min_interval_min`, **token bucket** (`send_tokens`, `send_tokens_max`, `send_refill_per_hour`, `send_tokens_refilled_at`), `today_sent_count`, `last_sent_at`, `last_reset_date`, `reputation_score`, `warmup_active`, **`status`** (active/paused/suspended — **default `paused`**, safe-by-default).

### 4.5 `email_outbox` — ledger de execução (1 linha por e-mail)
`ob_enrollment_id`, `ob_step_id`, `lead_id`, `template_id` (**nullable** — vazio no modo IA), **`prompt_version`** (Fase 2d; FK→`prompts.id`, setado no modo IA = proveniência), `sender_id`, `lead_email`, `subject_rendered`/`body_rendered` (pós-Liquid **ou** copy da IA), **`resend_email_id`** (correlação Resend), **`provider_message_id`** (o Message-ID REAL que o SES emitiu, gravado pelo `resend-webhook`; base do match de resposta), **`message_id_header`** (`<{enrollment}-{step}@{dominio}>`), **`status`** (**awaiting_copy** [só IA, antes de `queued`] →queued→sending→sent→delivered→opened→clicked→replied · failed · bounced_hard/soft · complained), `attempts`, timestamps por evento. FKs (cascade) p/ enrollment/step/lead.

### 4.6 `ob_leads` — os leads
`people_id` (→ people, nullable), `first_name`/`last_name`/`email`/`company`/`title`, **`variables`** jsonb (merge extra p/ Liquid), `hubspot_contact_id`, flags globais `unsubscribed`/`hard_bounced`/`do_not_contact`.

### 4.7 `ob_enrollments` — máquina de estados (lead × campanha)
`lead_id`, `campaign_id`, `sequence_id`, `assigned_email_sender_id` (fixado no load), **`status`** (enrolled/active/waiting/completed/replied/bounced/unsubscribed/do_not_contact/error/paused_sender), ponteiros `current_step_id`/`next_step_id`/**`next_run_at`**, `error_at`/`error_reason`, contadores `steps_executed`/`steps_skipped`. **UNIQUE(lead_id, campaign_id)** (dedup).

### 4.8 `ob_activities` — event-log append-only
Fonte da verdade de relatório/debug. `enrollment_id`, `lead_id`, `campaign_id`, `step_id`, `channel`, **`event_type`** (email_sent/delivered/opened/clicked/replied/bounced_*/complained · enrollment_started/completed/stopped_reply/stopped_bounce/stopped_complaint · wait_started · condition_evaluated · step_skipped · enrollment_error/retry · li_invite_sent/li_message_sent), `payload` jsonb, `external_id`. RLS **append-only** (só `service_role` insere; ninguém edita/apaga).

### 4.9 `ob_suppression` — supressão global
`type` (email/domain/linkedin_url), `value` (sempre lowercased), `reason` (unsubscribe/bounce/complaint/manual/concorrente). UNIQUE(type,value). Checada antes de cada envio.

### 4.10 `ob_reply_mailboxes` — caixas de resposta (poller, DESLIGADO 28/07)
`email` (PK, = a caixa que recebe as respostas), `imap_host` (imap.zoho.com), `imap_port` (993), `imap_user`, **`imap_secret_name`** (nome do secret no Vault com a app password), `owner`, `active`, **`last_uid`**/`uid_validity` (cursor incremental), **quarentena** (`quarantined_until`, `consecutive_failures`, `last_error`). O poller foi desligado 28/07 (webhook é a única fonte); a tabela é mantida pronta p/ restore.

### 4.11 `ob_inbound_domains` — domínios com webhook de recebimento (25/07)
`domain` (PK), `webhook_enabled`, `region` (sa-east-1/us-east-1), `migrated_at`, `note`. **Fonte de verdade de "o domínio recebe resposta por webhook"** (esse estado só vivia no Resend). A skill `outbound-campaigns` lê daqui para computar `le_respostas`. **Ao migrar um domínio, inserir a linha** (ver o RUNBOOK). Hoje: 4 domínios (`.com.br`, `.com`, `nearsmarter.com`, `lubysoftware.co`).

### Views
`ob_campaign_funnel` (launched/emailed/opened/replied/reply_rate) · `ob_enrollment_detail` (estado por lead) · `ob_campaign_metrics`/`ob_campaign_health`/`ob_sender_health` (Fase 1 de métricas). Views de campanha `security_invoker`.

## 5. Máquina de estados — ciclo de vida do enrollment
```
enrolled → active ──(step email)──▶ [outbox queued → email-push → sent] ──▶ advance
   │                                                                          │
   ├──(step wait)──▶ waiting (next_run = próximo dia útil na janela)  ◀───────┘
   ├──(step condition)──▶ branch yes/no
   ├──(step end / sem próximo)──▶ completed
   ├──(resposta detectada)──▶ replied   [para a sequência]
   ├──(bounce hard)──▶ bounced          [suprime o e-mail globalmente]
   ├──(complaint)──▶ unsubscribed       [suprime]
   └──(erro 3x / dnc)──▶ error / do_not_contact
```

## 6. Motor de execução

### 6.1 `ob_tick(p_dry_run, p_batch_size, p_skip_window, p_channels)`
plpgsql, `SECURITY DEFINER`, só `service_role`. **Default `dry_run=true`** (projeta contadores, não muta). **`p_channels`** (text[], default NULL) filtra o canal → permite cron separado por canal (`ARRAY['email']` frequente × `ARRAY['linkedin']` no ritmo do warm-up). **Fair queuing**: round-robin entre campanhas, FIFO dentro. Loop com `FOR UPDATE SKIP LOCKED` sobre enrollments `active/waiting` com `next_run_at <= now()`. Por tipo de step:
- **email (template)**: (0) **janela por campanha** (`ob_in_window`); (1) supressão (`ob_is_suppressed`, por endereço); (2) **fire-and-confirm** — se não há outbox: **reserva atômica via token bucket** (`ob_email_reserve` → ok/cap/interval/inactive) → cria `email_outbox` `queued` → dispara `email-push` (pg_net, header `x-ob-secret` do Vault); `interval` adia MINUTOS (não 1 dia), `cap` adia p/ o próximo dia; se outbox já `sent/delivered/opened/clicked/bounced_soft` → **avança**; se `queued/sending/failed` → aguarda/retry (até 3x).
- **email (IA, Fase 2d — `content.prompt_id`)**: mesma preâmbulo, mas em **2 fases** — sem outbox: cria `email_outbox` **`awaiting_copy`** + dispara `gen-email-copy` (**não** reserva cap) → reagenda `+3min`; `awaiting_copy` (copy pronta) vira `queued`; `queued` → **reserva cap** + `email-push`; daí em diante idêntico ao template. Retry da geração até 3× (senão `error`). Ver §4.3.1.
- **wait**: agenda `next_run` via `ob_next_sending_day(days, …)` (dias ÚTEIS na janela) → `waiting`.
- **condition**: avalia (`ob_evaluate_condition`) e desvia (`ob_branch_step`).
- **end / sem step**: `completed`.
- **linkedin_***: executados pelo `ob_tick` (Fase 2 — invite/message/inmail; ver `PLANO-FASE2-merge-linkedin.md`). ⚠️ **Desde 17/09/2026, `linkedin_visit`, `linkedin_react_post` e `linkedin_comment_post` são executados de verdade** — mas **só em campanha com `ob_campaigns.li_engagement_steps = true`** (a chave nasce `false` em toda campanha, inclusive nas antigas, e segue `false` em todas até a piloto). Sem a chave, o skip seguro continua sendo o que acontece. `linkedin_reply_comment` segue em skip seguro sempre. Ver `implementacoes/engajamento/tasks/prd-comentarios-linkedin/` e o contrato dos toques em `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`.
- **guard de sender órfão**: sender desativado COM enrollments atribuídos → enrollment estaciona em `paused_sender` (auto-resume quando o sender volta).
- Retorna jsonb: `dispatched/advanced/waiting/skipped/skipped_cap/deferred_interval/no_secret/out_of_window/completed/errors/secret_present`. ⚠️ `dispatched` conta LOOKUP no LinkedIn, não envio.

### 6.2 `ob_load_campaign(campaign_id, lead_ids[], dry_run)`
Enfileira leads → cria `ob_enrollments` (dedup por UNIQUE **e por pessoa** — e-mail/URL/`people_id`), **round-robin** sobre os `email_senders` ativos vinculados à campanha (`ob_campaign_senders`), pula suprimidos/dnc. Grava `enrollment_started`. Retorna `enrolled/skipped_pessoa_duplicada/...`.

### 6.3 Contrato das chamadas (dentro de `email-push`)
Recebe `{enrollment_id, step_id, lead_id}` + header `x-ob-secret`. Lock otimista `queued→sending` → busca lead/sender. **Modo (v13+):** se `outbox.prompt_version` está setado (IA, Fase 2d) → envia `subject_rendered`/`body_rendered` **como está** (copy já gerada pelo `gen-email-copy`, **não** re-renderiza) + **assina** (nome+cargo de `email_senders.signature_title`); senão → busca o template (`outbox.template_id`) e **renderiza Liquid** (o template já assina no corpo). Sempre envia **`text` junto do `html`**; emite `List-Unsubscribe`/`List-Unsubscribe-Post` (descadastro one-click). Daí: **Resend** (`from`, `to`, `subject`, `html`, `text`, `reply_to`, `Message-ID`, **idempotency key** `enrollment:step`) → grava `sent` + `resend_email_id` + `ob_activities(email_sent)`. **429/5xx do Resend → backoff na edge; se não passar, volta p/ `queued` sem gastar tentativa.** Erro definitivo (400/422) → `failed`.

## 7. Rastreio de eventos — `resend-webhook`
Registrado no Resend (eventos delivered/opened/clicked/bounced/complained/**failed**/delivery_delayed). **Verify SVIX hard-fail** (sem `RESEND_WEBHOOK_SECRET` → 500; assinatura inválida → 401). Casa por `resend_email_id`. **Grava `provider_message_id`** (o Message-ID real do SES) — base do match de resposta. **Status sem downgrade** (rank: um `delivered` atrasado nunca rebaixa `opened`). **Hard bounce** → `ob_stop_on_bounce` (suprime + `bounced`). **Complaint** → `ob_stop_on_complaint` (suprime + `unsubscribed`). **`email.failed`** → sem isso o outbox ficava `sent` e o motor avançava como se tivesse chegado. Soft bounce = registra, não suprime. ⚠️ **Open tracking é ruído** (scanners/proxies do Google inflam "opened" em <1s pós-entrega) — o motor **não** decide por open, só por delivered/reply/bounce. **(28/07: o `resend-webhook` também chama `ingest_outbound_event` p/ todo `email.*` — o feed resend do n8n virou redundante e foi retirado.)**

## 8. Pacing e throughput
**Token bucket por sender** (`ob_email_reserve`): capacidade medida por **TEMPO** (recarga `send_refill_per_hour`, teto `send_tokens_max`), não por execução do cron → o tick pode rodar a cada 1min ou 30min que o ritmo médio não muda. Num único `UPDATE` atômico faz refill + gate de `daily_limit` + consumo — à prova de corrida entre ticks concorrentes. Round-robin no load distribui entre as caixas. **Warm-up**: agora AUTOMÁTICO via a Warm-up machine (card/doc próprios) — pool auto-alimentado, ramp por domínio, alertas. **Teste de carga: 2.000 enrollments processados em 1,2s** (o processamento nunca foi o gargalo; era a lógica de reserva antiga).

## 9. Roteamento de resposta — WEBHOOK (`email-inbound`), ÚNICA fonte desde 28/07
> 🔄 **Desde 24–25/07 o caminho é o WEBHOOK** (`email-inbound`, Resend Receiving) nos 4 domínios de outbound — ver o banner no topo e o RUNBOOK. **Em 28/07 o poller IMAP foi DESLIGADO** (o texto abaixo que o descreve é HISTÓRICO). Com Receiving habilitado (MX prio 9, por região), o Resend recebe e dispara `email.received` → `email-inbound` casa (Message-ID via `headers` → fallback por endereço), para a sequência e encaminha p/ `email_senders.forward_to`. A saúde deste webhook é monitorada pelos alertas do motor (`webhook_silent:email_inbound`), usando o loop do warm-up como sonda.

**Webhook — `email-inbound`** (`verify_jwt=false`, valida SVIX com `RESEND_INBOUND_SECRET`): o webhook `email.received` só manda **metadados** (`email_id`, `from`, `to`, `subject`, `message_id`), **sem corpo nem In-Reply-To**. A edge busca o e-mail completo na **Received Emails API** (`GET /emails/receiving/{email_id}`) para pegar `text`/`html` e os `headers` (In-Reply-To/References). Match: (1) **Message-ID do provedor** (`ob_match_reply_by_message_id`, casa pela PARTE LOCAL do id contra `email_outbox.provider_message_id`); (2) **fallback por endereço** (`ob_match_reply_enrollment`). → `ob_stop_on_reply` + grava `messages_received` (com `campaign_id`, `prompt_version`, corpo real) + **encaminha** p/ `forward_to` (idempotencyKey `fwd:{msgId}:{box}` — inclui a caixa de destino p/ o mesmo e-mail em 2 caixas não colidir).

**Notificação Discord (v16, 11/08)** — na **1ª resposta** de e-mail que casa um enrollment, o `email-inbound` posta no **Discord do mercado**, espelhando o LinkedIn (`unipile-webhook`). Mercado resolvido por **`ob_campaigns.timezone`** (`America/Sao_Paulo`→`br`, senão `us` — `email_senders`/`ob_campaigns` não têm coluna de mercado; o timezone é o sinal por campanha). Webhook + template por mercado em **`li_market_config`**: reusa a coluna `discord_webhook_url` (br e us são **canais diferentes**) + coluna nova **`discord_template_email`** (template PT próprio de e-mail — o `discord_template` existente é LinkedIn-worded); fallback env `DISCORD_WEBHOOK_URL_<MARKET>`. **Só posta no match + 1ª resposta do enrollment** (checa se já há `messages_received` `channel=email` → não spamma a cada follow-up); **best-effort** (falha no Discord NÃO quebra o webhook). Placeholders do template: `{who}`, `{email}`, `{subject}`, `{text}`, `{sender}`, `{campaign}`, `{company}`, `{linkedinUrl}`, `{senderText}` (o `{text}` e o `{senderText}` são truncados p/ caber no limite de 2000 do Discord).

**Poller (HISTÓRICO — DESLIGADO 28/07) — `email-reply-check`:** o cliente do lead costuma responder pro **`From`**, não pro `Reply-To` → modelo **"cada caixa lê a própria"** (`reply_to = from`; o poller lia as **caixas de envio**, igual Instantly/Smartlead).
- Poller **multi-caixa, paralelo (lotes de 5), incremental** por `last_uid` (só varria o novo; **não** marcava Seen). **Não escala** para 40–70 caixas (por isso o webhook virou primário e o poller foi desligado).
- **Senhas das caixas no Vault** (`imappw-<email>`), lidas pela RPC restrita **`ob_reply_secret`** (só prefixo `imappw-`; bloqueia outros secrets).

## 10. Segurança
- **RLS** em todas as tabelas: leitura só do time (`public.is_luby_team()` = e-mail @luby.com.br/@nearsmarter.com), escrita só `service_role` (via `SECURITY DEFINER`). `ob_activities` **append-only**. Views `security_invoker`.
- **Secrets no Vault**: `OB_PUSH_SECRET` (header `x-ob-secret`, fail-closed em toda Edge Function), app passwords IMAP (`imappw-*`). `RESEND_API_KEY`/`RESEND_WEBHOOK_SECRET`/`RESEND_INBOUND_SECRET` como Edge secrets.
- **Safe-by-default**: sender novo `paused`; Edge Functions recusam sem secret; funções sensíveis revogadas de anon/authenticated; `search_path` fixado.

## 11. Custos
Resend (por e-mail; barato) + caixas Zoho (por mailbox) + Supabase (Edge/cron/DB, marginal). **IA de copy (Fase 2d) é opcional:** step com `prompt_id` adiciona o custo do OpenRouter (~US$0,0003/e-mail no `gpt-4o-mini`); step com template Liquid = custo de IA zero. O encaminhamento do `email-inbound` consome cota de envio do domínio (volume baixo: só respostas).

## 12. Riscos e itens a observar
1. **Warm-up / deliverability** — caixas/domínios novos exigem volume baixo crescente; monitorar bounce/spam. **É o bloqueador nº1 do go-live do e-mail** (o teste caiu em spam por reputação, não autenticação). *(28/07: Warm-up machine no ar — pool auto, ramp por domínio, alertas.)*
2. **Open tracking = ruído** (não usar como métrica de engajamento confiável).
3. **Resend/SES reescreve Message-ID** — mitigado gravando o `provider_message_id` real e casando por ele (+ fallback por endereço).
4. **Webhook de inbound = ponto único** (poller desligado) — mitigado por a sonda `email_respostas_mudas` (fonte `email` dos alertas do motor, desde 06/11/2026), que abre 🔴 quando nenhuma resposta chega a `messages_received` (o que o `email-inbound` grava) por 24 h com volume de envio. O alerta antigo `webhook_silent:email_inbound` (que usava o warm-up como sonda) saiu em 06/11/2026: o warm-up não envia desde 28/09.
5. **`imapflow` no Deno/Edge** — só relevante se o poller for restaurado.
6. **Alertas de saúde do motor** — `ob_engine_alerts` → Discord (ver `ALERTAS-MOTOR-RUNBOOK.md`).
7. **lemlist ainda no n8n** — os ramos Unipile/Resend do n8n foram retirados; o lemlist é o legado que resta.

## 13. Decisões de arquitetura (ADRs)
- **ADR-E1** Motor unificado `ob_*` por cima do `li_*`; Fase 1 = e-mail, não toca no LinkedIn.
- **ADR-E2** **Fire-and-confirm** (supera o fire-and-forget do rascunho): só avança com `sent` confirmado; retry 3x.
- **ADR-E3** **Janela por campanha** (campos de `ob_campaigns`) — subsome per-mercado; sem ET hardcoded.
- **ADR-E4** **Reserva de cap via token bucket** (`ob_email_reserve`, por tempo) — no lugar de check+increment não-atômico / "1 por tick".
- **ADR-E5** **Secrets no Vault + header compartilhado** (`x-ob-secret`), não service-key em GUC.
- **ADR-E6** Copy de e-mail = **template Liquid** (`ob_email_templates`) **ou IA** (`prompts`/`prompt_configs` via `gen-email-copy`), escolhida por step. *(IA "fica p/ depois" foi superado: implementado na Fase 2d, 03/07 — ver ADR-E12 e §4.3.1.)*
- **ADR-E7** Detecção de resposta = **WEBHOOK (Resend Receiving)** (`email-inbound`, casa por `provider_message_id`). *(Migrou de IMAP-only em 24–25/07; o poller IMAP de fallback foi DESLIGADO em 28/07 — ver §9 e o RUNBOOK.)*
- **ADR-E8** App passwords IMAP no **Vault** lidas por RPC restrita (`ob_reply_secret`), não N Edge secrets.
- **ADR-E9** `ob_next_step` suporta autoria **plana e em árvore** (o caso linear plano é o comum).
- **ADR-E10** **Safe-by-default**: sender `paused`, Edge fail-closed, append-only, `security_invoker`.
- **ADR-E11** Ramos LinkedIn e `ob_accept_fallback_poll` **adiados p/ Fase 2** (skip seguro no `ob_tick`). *(Fase 2 já implementou invite/message/inmail — ver `PLANO-FASE2-merge-linkedin.md`.)*
- **ADR-E12** (Fase 2d) **IA de copy do e-mail** simétrica ao `gen-li-copy`: modo por step (`prompt_id` vs `template_id`), fluxo de **2 fases** (`awaiting_copy`→`gen-email-copy`→`queued`→`email-push`), **cap reservado só no envio** (após a copy), `gen-email-copy` **dono do contrato JSON** `{subject,body}`. `email_outbox.prompt_version` = proveniência p/ insight. Template Liquid segue intacto.
- **ADR-E13** (28/07) **Alertas de saúde do motor** — `ob_engine_alerts` (detector) → `ob_engine_alert_reconcile` (estado caiu→voltou) → edge `ob-engine-alert` → Discord. O loop do warm-up é a sonda end-to-end do e-mail (cobre webhook inbound mudo + Resend down sem editar o `email-inbound`).
- **ADR-E14** (11/08) **Notificação Discord de resposta de e-mail** — o `email-inbound` (v16) posta no Discord na 1ª resposta que casa enrollment, **espelhando o `unipile-webhook`** (LinkedIn). Reusa `li_market_config` (webhook por mercado, resolvido por `ob_campaigns.timezone`) + coluna nova `discord_template_email` (o `discord_template` existente é LinkedIn-worded — template de e-mail próprio, não reaproveitado). **Só no match + 1ª resposta** (dedup por `messages_received channel=email`); best-effort. Migration `li_market_config_discord_template_email`. Ver §9 e o RUNBOOK.

## 14. Recursos / IDs
- Projeto Supabase: **nearsmart** `pbvjsixlqnuzcnqahbxu`.
- Domínios Resend verificados: `nearsmarter.com`, `lubysoftware.com`, `lubysoftware.com.br`, `lubysoftware.co` (+ luby.co/luby.com.br). **Receiving habilitado** nos 4 de outbound (ver `ob_inbound_domains`).
- Edge Functions: `email-push` (template **ou** copy IA), `gen-email-copy` (Fase 2d), `resend-webhook`, `email-inbound` (recebimento **+ Discord de resposta, v16**), `email-reply-check` (poller — cron desligado), `email-unsubscribe` (descadastro), `ob-engine-alert` (saúde) — todas `verify_jwt=false`, fail-closed.
- Secrets: `OB_PUSH_SECRET` (Vault+Edge), `RESEND_API_KEY`, `RESEND_WEBHOOK_SECRET`, `RESEND_INBOUND_SECRET`, `imappw-<email>` (Vault), `DISCORD_WEBHOOK_URL` (alertas do motor). **Discord de resposta de e-mail**: fonte primária = `li_market_config.discord_webhook_url` por mercado; fallback env `DISCORD_WEBHOOK_URL_<MARKET>` (ex.: `DISCORD_WEBHOOK_URL_US`).
- Implementação: `v2/implementacoes/fase1/` (migrations 001–008 + edge-functions + `HANDOFF-smoke.md`) · **`v2/implementacoes/fase2d/`** (IA de copy) · **`v2/implementacoes/fase2/`** (merge LinkedIn + webhook de recebimento + RUNBOOK + alertas do motor + warm-up).
- **Go-live** (falta, e-mail): resolver deliverability/warm-up + copy real (`em-offer-ai-v1`) + agendar/confirmar crons (`ob_tick_email */2`, `ob_tick_linkedin`). Ver o Manual.
