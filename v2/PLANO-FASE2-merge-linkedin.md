# PLANO DE EXECUÇÃO — FASE 2: MERGE do LinkedIn no motor unificado `ob_*` (+ `gen-email-copy`)

> **Handoff para sessão de build limpa.** Escrito 03/07/2026 por Claude (arquiteto), após ler ao vivo os dois motores (`li_tick` deployado, `ob_tick` da Fase 1) e o rascunho `006`.
> Projeto Supabase: **nearsmart** (`pbvjsixlqnuzcnqahbxu`, us-east-2).
> **Ler junto (obrigatório antes de codar):** `PLANO-EXECUCAO.md` (§1/§4/§5 = a decisão A-faseada + os itens de reconciliação), `ARQUITETURA-v2-unipile-canal-linkedin.md` (o motor `li_*` que NÃO pode regredir), `ARQUITETURA-v3-outbound-email.md` (o `ob_*` da Fase 1), e o spec canônico `implementacoes/luby-outbound-machine-v3.md` (ADR-11/12/13 = engajamento social, que fica **fora** desta fase).
> ⭐ **RÉGUA DE OURO:** o rascunho V3 (`implementacoes/006_fase2_linkedin_extension.sql`) foi escrito sobre docs desatualizadas e **regride** o nosso `li_*` em pontos concretos (abaixo). **Alvo = supremo dos dois**, nunca colar o `006` cru.

---

## ✅ ESTADO DO BUILD (03/07/2026) — 2a, 2b, 2c FEITAS + VALIDADAS (dry-run/DB) · DESLIGADO

Aplicado no nearsmart, aditivo, **sem cron** (nada dispara). `li_*` legado intacto.

| Sub-fase | Artefato | Status |
|---|---|---|
| **2a** | `ob_fase2_001` (ponte `li_outbox.ob_enrollment_id` + unique 1:1 + FK CASCADE) · `ob_fase2_002` (`li_tick` legado-only: `AND o.ob_enrollment_id IS NULL`, edição cirúrgica) | ✅ verificado (predicado 1×; `tmp_li_budget` intacto; `li_tick(true)` sem regressão) |
| **2b** | `ob_fase2_003` (helpers `ob_li_budget`/`ob_li_in_window` = espelho do `tmp_li_budget`, ledger compartilhado) · `ob_fase2_004` (ramos LinkedIn no `ob_tick`: invite/message/inmail, fire-and-confirm, cap/burst/janela/D+1; reusa `unipile-push`+`gen-li-copy` SEM alterá-los) | ✅ **6 cenários dry-run, errors:0** (create/lookup/invite-dispatch/invite-advance/1º-grau/gate-aceite+D+1/gen-copy/skip) |
| **2c** | `unipile-webhook` v20 (ponte→`ob_enrollments`: reply→`ob_stop_on_reply`, accept→acelera tick) · `ob_fase2_005` (ob ids nos bodies) · `unipile-push` v16 (Bloco A → `ob_activities`) | ✅ ponte validada no DB (reply→enrollment `replied`, idempotente, `detection_method='linkedin'`); edges `verify_jwt=false` preservado |

**Decisões confirmadas com evidência ao vivo:** pacing = ledger (`li_senders` NÃO tem `today_*` → `006` descartado); header `x-li-secret`; janela por `li_market_config`; `ob_leads.linkedin_url` é a fonte do alvo; `ob_enrollments.active_li_outbox_id` já existia (ponteiro). **Convite = SÓ seco (`note_mode=none`)** por ora — nota AI/genérica no ob-driven fica p/ depois (o `gen-li-copy` assume `li_campaigns`; ob-driven manda `campaign_id=NULL` → default `action=message`, `version=row.prompt_version`).

### Smoke 1 (LinkedIn puro) — ✅ PASSOU E2E (03/07 · alvo real = Karime · sender = Wagner)
Fluxo real, 100% manual (sem cron): lookup (1º grau) → convite pulado → `gen-li-copy` (IA) → **mensagem real via Unipile** → **resposta real → `ob_stop_on_reply` → enrollment `replied`** → `message2` **halted (nunca enviou)**. Event-log unificado completo (`enrollment_started` → `li_message_sent` → `enrollment_stopped_reply` method=linkedin). Sintético limpo depois; `li_*` legado intacto.

**2 achados do smoke:**
1. 🐛 **Bug do merge — CORRIGIDO (`unipile-webhook` v21):** o match do `li_outbox` fazia `.limit(1)` **sem ordenação** → com 2+ linhas no mesmo `unipile_chat_id` (re-contato / legado vs ob) pegava a errada e a resposta **não subia** pro enrollment. Fix: `order by created_at desc` (linha mais recente vence) no match primário **e** no fallback. Validado reprocessando o evento real.
2. ⚠️ **Config de produção (NÃO é do merge) — pendente decisão da Karime:** **os 11 `prompt_configs` (e-mail + LinkedIn) apontam pro modelo `google/gemini-2.0-flash-001`, que dá `404 no endpoints` no OpenRouter** → **toda copy IA está quebrada hoje** (afeta o `li_*` também). `openai/gpt-4o-mini` funciona (testado, ~$0.0003/msg). Troquei **só** `li-offer-ai-v1`→`gpt-4o-mini` p/ destravar o smoke. **Falta padronizar o modelo em todos os prompts** (custo/qualidade = escolha da Karime).

### Smoke 2 (híbrido email + LinkedIn) — ✅ PASSOU E2E (03/07 · alvo real = Karime)
Um enrollment só, sequência `[email(template) → linkedin_invite → linkedin_message → linkedin_message2 → end]`. Event-log unificado real: `enrollment_started → email_sent → email_delivered → email_opened → li_message_sent → enrollment_stopped_reply(method=imap_from_fallback)`. Provou: **(a)** e-mail real entregue **+** mensagem LinkedIn real enviada **no mesmo enrollment** (troca de canal); **(b)** funil/log/supressão únicos; **(c)** **stop unificado CROSS-CANAL** — a **resposta de e-mail** (poller IMAP) **cancelou o `message2` do LinkedIn** (pendente, nunca saiu). É a promessa central do V3 funcionando. Sintético limpo; `li_*` legado intacto.

> **Modelo:** Karime decidiu deixar os prompts gemini legados como estão (não fazer bulk-fix). `li-offer-ai-v1` fica em `openai/gpt-4o-mini` (ativo, funciona) — é o prompt de copy LinkedIn usado nas campanhas reais.

### 2g — Inbox unificado (`messages_received` ob-aware) — ✅ FEITO + validado (03/07)
Achado da Karime: (1) o inbox gravava replies keados no `li_outbox`/`li_campaigns`, **sem link ob** → atribuição errada (a resposta do Smoke 1 caiu na campanha legada "ZZ E2E TEST"); (2) respostas de **e-mail não entravam** no inbox (o poller só chamava `ob_stop_on_reply`). Fix:
- Migration `ob_fase2_006`: `messages_received += ob_enrollment_id` (+ índice parcial).
- `unipile-webhook` **v22**: p/ linhas ob-driven grava `ob_enrollment_id` + `campaign_name` de `ob_campaigns` (não o default legado).
- `email-reply-check` **v16**: no match faz **dual-write no `messages_received`** (channel=email, ob-aware, + contexto do e-mail enviado) e **extrai texto limpo** (parte text/plain + decode quoted-printable/UTF-8) em vez de MIME cru.
- Validado E2E nos 2 canais: LinkedIn (smokes) + e-mail (re-lendo a resposta REAL via reset de cursor UID). Inbox agora unificado e ob-aware.
- **Decisão Karime:** detecção de e-mail fica **IMAP por ora**; migração futura → **Unipile** (um provedor p/ os 2 canais), NÃO Zoho. (Zoho Mail tem API/webhook de e-mail recebido e **não** é via Zoho Assist — fica p/ o futuro se mudar de ideia.)

### Falta (próxima sessão)
- ✅ **2d `gen-email-copy` FEITO + VALIDADO E2E (03/07) · DESLIGADO.** Detalhe pleno em `implementacoes/fase2d/HANDOFF-2d.md`. Migrations `ob_fase2d_001` (email_outbox: +`prompt_version` FK, `template_id` nullable, status `awaiting_copy`) + `ob_fase2d_002` (ob_tick ramo email AI, 2 fases; template no ELSE byte-a-byte). Edges: `gen-email-copy` (v1, nova), `email-push` (v12: AI vs template). Smoke real = e-mail-IA `delivered` p/ Karime, proveniência `prompt_version` no outbox/`ob_activities`, cap reservado, enrollment `completed`; teardown limpo. Modelo `gpt-4o-mini`; prompt de teste = `em-test-ai-v2` (placeholder-poema) → **produção precisa de `em-offer-ai-v1` (copy real) + `msg_char_limit` maior; swap de 1 linha no `prompt_id` do step.**
- Daqui é feature/hardening: **2e opcional**, **2f hardening do lead**, **cron escalonado no go-live**. Polish menor: trim do histórico citado no corpo da resposta (hoje vem a resposta + o quote embaixo). Belt-and-suspenders: 1 envio template p/ re-confirmar não-regressão (preservado byte-a-byte, já validado na Fase 1).

---

## ▶️ ARRANQUE DO 2d — `gen-email-copy` (IA de copy do e-mail) · para SESSÃO NOVA
> **Começar por:** ler ESTE doc inteiro + a memória `v3-outbound-machine.md`. Confirmar o estado AO VIVO (edge functions + `pg_get_functiondef`) antes de editar qualquer coisa. Objetivo: simetria de IA nos 2 canais (e-mail com `gen-email-copy`, LinkedIn já com `gen-li-copy`).

### Regras não-negociáveis (herdadas de toda a Fase 2 — a Karime cobra isso)
- **NÃO regredir o validado** (Fase 1 e-mail: `email-push` v11, `ob_tick`, `ob_email_try_reserve`; e o `li_*`). **Reusar, não reescrever.** Alvo = supremo dos dois.
- **SEM gambiarra** — motor robusto: fire-and-confirm, idempotência, fail-closed, safe-by-default.
- **Ler a fonte AO VIVO** (`get_edge_function` / `pg_get_functiondef`) ANTES de qualquer redeploy ou `CREATE OR REPLACE` (concorrência com o Gardin no mesmo projeto). Edições cirúrgicas e idempotentes com guarda de âncora (padrão usado no 2b/2c/2g).
- **Dry-run como GATE** em cada passo; **NADA dispara** (sem cron; secrets fail-closed) até o smoke. Teardown sintético limpo; `li_*`/Fase 1 intactos.
- MVP 100% no banco. Secrets no Vault; e-mail usa `x-ob-secret`.

### Decisão de entrada da Karime (copy + modelo) — pedir ANTES de codar a copy
- Os `em-*` atuais são **gemini morto (404) e legados**. O 2d precisa de um **prompt de e-mail IA NOVO** (ex. `em-offer-ai-v1`) num modelo que funciona (**`openai/gpt-4o-mini`** testado, ou o que a Karime escolher). `prompt_configs`: `channel='email'`, `mode='ai'`, limites de subject/body. **O texto do system prompt é decisão de copy dela.**

### Contrato do `gen-email-copy` (Edge NOVO — espelho do `gen-li-copy` v21)
- `verify_jwt=false`, fail-closed. Input `{ enrollment_id, step_id, lead_id }` + header `x-ob-secret`. Reusa OpenRouter (mesma infra do `gen-li-copy`).
- Contexto por lead: `ob_leads` (+ `people_id`→`people`/`targets` quando houver; `people_id` é opcional). Idioma pela campanha/mercado.
- Gera **subject + body**, grava em `email_outbox.subject_rendered`/`body_rendered` (= "copy_ready" do e-mail) + proveniência (`prompt_version`). **Idempotente** (não regenera se já há copy).

### Pontos de edição (nesta ordem, com dry-run entre cada)
1. **Modo pelo `ob_steps.content`:** `{"template_id":"…"}` = Liquid (atual, **inalterado**); `{"prompt_id":"em-offer-ai-v1"}` = IA. Sem novo campo de schema.
2. **`ob_tick` ramo `email`:** quando `content.prompt_id` (modo IA) e a copy ainda não está pronta no outbox → disparar `gen-email-copy` (fire-and-confirm: reagenda +Xmin, confirma copy) **antes** do `email-push`. Modo `template_id` segue o caminho atual intacto. Editar cirúrgico sobre a fonte ao vivo; re-rodar os cenários dry-run + o smoke de e-mail.
3. **`email-push` (LER a fonte v11 AO VIVO ANTES):** se o `email_outbox` já tem `body_rendered`/`subject_rendered` (veio da IA) → **enviar essa copy** (não re-renderizar Liquid); senão renderizar o template (atual). Manter idempotency-key Resend + status sem-downgrade + `x-ob-secret`.

### Teste (mesma disciplina dos smokes 1/2)
- Campanha `ob_*` só e-mail com step IA (`prompt_id`), 1 lead real (ex. Karime). Dry-run → gera copy → **revisar o texto ANTES do envio** (o fire-and-confirm permite) → enviar real → `delivered`. Teardown; baseline. Bônus: 1 campanha híbrida e-mail-IA + LinkedIn-IA.

### Aceite do 2d
Copy de e-mail **personalizada por lead** (não só Liquid), gerada pelo `gen-email-copy`, enviada pelo `email-push`, com proveniência no outbox/`ob_activities`; **template Liquid segue funcionando**; nada quebrado no `li_*`/Fase 1. Nada ligado (sem cron) até o smoke passar.
- **2d — `gen-email-copy`** (IA de copy do e-mail, simétrica ao `gen-li-copy`; Karime pediu dentro da v2). Nova Edge Function + seed `em-offer-ai-v1` + integrar no ramo `email` do `ob_tick` (gerar antes do `email-push`, como o `gen_copy` do LinkedIn). Requer cuidado no `email-push` (usar a copy AI vs template Liquid por modo).
- **2e (opcional)** — `ob_accept_fallback_poll` + Blocos B/C (`check_relation`/`cancel_stale_invites`) no `unipile-push` + crons de manutenção (só agendar após os cases existirem).
- **Cron / go-live (só após Smoke 2 + fix do modelo):** agendar `ob_tick` **escalonado** com `li_tick` (`li_tick` nos min 0,10,20…; `ob_tick` nos 5,15,25…) para não colidir no burst. Até lá, tudo roda manual.
- **Convite real + aceite reais** ainda não exercitados (o alvo do Smoke 1 já era 1º grau → convite pulado). Testar com um alvo **não-conexão** do Wagner quando houver.
- **2f — Hardening do modelo de lead (APÓS o smoke; não é blocker).** Decisão de arquitetura 03/07: `people` é a **bronze** da Karime; não rodar OLTP com estado em cima dela. `ob_leads` fica como **serving/snapshot** (o que já é), mas **afinar**: (1) `people_id` como link de regra (nullable só p/ lead externo) + `ob_load_from_people(...)` que faz snapshot people→ob_leads e inscreve; (2) **tirar os flags redundantes** `unsubscribed/hard_bounced/do_not_contact` da `ob_leads` → supressão só na `ob_suppression` (repontar a checagem do `ob_tick`); (3) `people` nunca recebe estado de outbound. **Mais robusto que people-direto** (isolamento da churn da bronze, snapshot no envio, compliance durável, blast-radius menor, hot-path leve). Passe próprio, com dry-run — não misturar com o merge já validado.

---

## 0. Objetivo e escopo

**Fase 2 = trazer o canal LinkedIn (hoje no motor separado `li_*`) para dentro do motor unificado `ob_*`**, para que uma campanha possa ter steps de e-mail **e** LinkedIn na mesma sequência (modelo Lemlist), com **um** funil, **uma** supressão, **um** event-log (`ob_activities`).

**Dentro do escopo desta fase (decisão Karime 03/07):**
- Merge do LinkedIn: `linkedin_invite`, `linkedin_message`, `linkedin_inmail`, `linkedin_visit` (lookup) dirigidos pelo `ob_tick`.
- **`gen-email-copy`** — a IA de copy do e-mail, **simétrica** ao `gen-li-copy` (os dois canais com copy por IA). Karime pediu explicitamente que isto viva "dentro da v2" (o motor unificado), não como trilha solta.

**Fora do escopo (fica para depois):**
- Engajamento social (`linkedin_react_post`/`comment`/`reply_comment` + guarda `li-screen-post`) — ADR-11/12/13. **Maior risco de ToS**; sequenciar tarde, volume baixo. Os TIPOS já existem no CHECK de `ob_steps` e o `ob_tick` já faz safe-skip deles; manter safe-skip nesta fase.
- Go-live (campanha real + cron de e-mail) — operacional, à parte, **despriorizado agora**.
- UI, A/B por sequência, robô de insight.

**Critério de sucesso da Fase 2:** uma campanha `ob_*` com sequência `[linkedin_invite → (aguarda aceite) → linkedin_message → end]` roda E2E com ~5–10 leads reais: convite sai respeitando pacing/janela, aceite propaga (`connection_accepted_at`), D+1 dispara a mensagem, **resposta no LinkedIn PARA o enrollment** (`ob_enrollments.status=replied`), e o pacing é **compartilhado** com eventuais linhas legadas do `li_tick` sem estourar cap. **Bônus (gen-email-copy):** um step `email` mode=`ai` gera copy personalizada por lead e envia.

---

## 1. Estado confirmado AO VIVO (03/07) — a base do plano

| Fato | Verificado |
|---|---|
| Migrations `ob_fase1_001..008` aplicadas; Fase 1 (e-mail) validada E2E e **desligada** | ✅ |
| **Ponte `li_outbox.ob_enrollment_id` NÃO existe** → Fase 2 não começou | ✅ (a coluna é o schema-change único do merge) |
| `li_senders` tem `daily_invite_cap/daily_message_cap/weekly_invite_cap/burst_per_tick` e **NÃO** tem `today_invite_count/today_message_count/today_visit_count/last_reset_date` | ✅ (por isso o `006` quebraria) |
| `li_tick(boolean,integer,boolean,integer)` deployado, pacing **do ledger** via `tmp_li_budget`, header **`x-li-secret`**, janela por `li_market_config` | ✅ (li fonte da verdade) |
| `li_sequence_steps` + `li_outbox_steps` presentes (cadência modular + proveniência por toque) | ✅ |
| `ob_enrollments.assigned_linkedin_account` + `ob_campaign_senders.linkedin_account_id` já existem; `ob_load_campaign` já faz round-robin de senders LinkedIn | ✅ **loader já Fase-2-ready** |
| `ob_tick` faz **safe-skip** dos 7 tipos `linkedin_*` (linhas ~282-285 do `fase1/004_ob_tick.sql`) | ✅ (é o que a Fase 2 substitui) |
| Edge: `unipile-push` v15, `unipile-webhook` v19, `gen-li-copy` v21, `email-push` v11 — todos ativos | ✅ |
| `ob_accept_fallback_poll` / `li_cancel_stale_invites` **não existem** (crons não agendados) | ✅ |

---

## 2. As regressões do rascunho `006` — o que NÃO copiar

| No `006` | Por que regride | O que fazer no lugar |
|---|---|---|
| `li_senders_daily_reset()` + colunas `today_*_count`/`last_reset_date` | Essas colunas **não existem**; o pacing real é **ledger-derived** (conta `li_outbox`/`li_outbox_steps` do dia/semana). Somar contadores = 2ª fonte da verdade divergente. | **Descartar.** O `ob_tick` replica o `tmp_li_budget` do `li_tick` (conta do ledger). Sem reset diário, sem colunas novas. |
| `ob_linkedin_sender_available(...)` lendo `today_*_count` | Idem — leria colunas inexistentes. | Reescrever como **cap do ledger** (mesma conta do `li_tick`) OU deixar o `ob_tick` computar o budget inline (preferível: 1 temp table como o `li_tick`). |
| Header `X-Luby-Secret` (patch + `006`) | O `unipile-push` deployado valida **`x-li-secret`**. | Padronizar **`x-li-secret`** em toda chamada LinkedIn do `ob_tick`. |
| `ob_li_accepted_today()` (só compara data do aceite) | É uma reimplementação pobre do gate que o `li_tick` já faz (base-time = aceite; `wait_days` no fuso do mercado). | Espelhar a lógica de `wait_days`/base-time do `li_tick` (Seção 4.2). Pode manter `ob_li_accepted_today` como guarda extra, não como o único gate. |
| `005` agenda crons de `cancel_stale_invites`/`check_relation` mas os **cases não existem** no `unipile-push` | Cron quebraria. | Aplicar os Blocos B/C ao `unipile-push` **antes** de agendar (Seção 4.5), ou não agendar. |

**O que preservar do nosso `li_*` (não regredir):** pacing ledger-derived + `burst_per_tick` por conta; janela por `li_market_config`; proveniência por toque (`li_outbox_steps.prompt_version`); TRAVA de correlação do `unipile-webhook`; idempotência (`unipile-push` não re-envia passo `sent`); secrets no Vault.

---

## 3. Decisões de reconciliação — RESOLVIDAS (com evidência)

Estas eram "o difícil" (PLANO §4). Agora estão fechadas:

- **3.1 Dual-tick (ADR-03).** `li_tick` vira **legado-only**: adicionar `AND o.ob_enrollment_id IS NULL` ao `SELECT ... FROM li_outbox o` do loop principal (achei a query; é 1 predicado). `ob_tick` gerencia as linhas `ob_enrollment_id IS NOT NULL`. Único schema-change no `li_*` = a coluna-ponte.
- **3.2 Pacing = ledger, compartilhado.** Como o `tmp_li_budget` conta **todas** as linhas de `li_outbox`/`li_outbox_steps` do sender (independe de `ob_enrollment_id`), os dois ticks lendo o mesmo ledger respeitam o cap diário/semanal **conjuntamente**. Divergência só no `burst_per_tick` (temp table por invocação). **Mitigação:** escalonar os crons (`li_tick` em `*/10` nos minutos `0,10,20…`; `ob_tick` nos `5,15,25…`) — nunca no mesmo minuto. Caps do LinkedIn são advisory com folga; aceitável no MVP.
- **3.3 Header = `x-li-secret`** (Vault `LI_PUSH_SECRET`). E-mail continua `x-ob-secret` (Vault `OB_PUSH_SECRET`). O `ob_tick` passa a usar **os dois secrets**, um por canal.
- **3.4 Janela.** Steps **LinkedIn** → `li_market_config` por **mercado do sender** (igual `li_tick`; uma campanha pode ter senders de mercados diferentes por round-robin). Steps **e-mail** → janela por **campanha** (`ob_campaigns`, como na Fase 1). Cada canal usa a janela que faz sentido pra ele.
- **3.5 D+1 pós-aceite.** Espelhar o `li_tick`: `action=message` só dispara se `connection_accepted_at` existe **e** `((base_time no fuso)::date + wait_days) <= hoje`; base_time do 1º pós-convite = `connection_accepted_at`. (Não usar só `ob_li_accepted_today`.)
- **3.6 Reply/aceite → enrollment (o elo que os rascunhos NÃO especificam bem — ⚠️ ver 4.3).** Hoje o `unipile-webhook` escreve em `li_outbox` (`li_replied`, `connection_accepted_at`) e no `messages_received`, mas **não conhece** `ob_enrollments`. No merge, a resposta/ aceite precisa **subir** para o enrollment. É o ponto de integração mais importante da fase.

---

## 4. O trabalho de código (por artefato)

> Sub-fases 2a→2e (Seção 5). Aplicar migrations **já corrigidas** (não colar `006` cru). Reler `get_edge_function` antes de qualquer deploy (concorrência com o Gardin no mesmo projeto).

### 4.1 Migration `ob_fase2_001_bridge_and_dualtick` (schema mínimo)
- `ALTER TABLE public.li_outbox ADD COLUMN IF NOT EXISTS ob_enrollment_id UUID;` + índice parcial `WHERE ob_enrollment_id IS NOT NULL` (igual `006` item 1 — essa parte do `006` está OK).
- **Editar `li_tick`**: no `SELECT ... FROM li_outbox o ... WHERE o.status in ('li_queued','li_running') ...`, adicionar `AND o.ob_enrollment_id IS NULL`. ⚠️ Função validada — mexer com cuidado, `CREATE OR REPLACE`, e re-rodar o dry-run do `li_*` depois.
- **NÃO** criar `li_senders_daily_reset`, `today_*`, nem agendar reset (§2).
- (Opcional) FK `li_outbox.ob_enrollment_id → ob_enrollments(id) ON DELETE SET NULL` para teardown limpo.

### 4.2 `ob_tick` — implementar os ramos LinkedIn (hoje safe-skip)
Substituir o `WHEN 'linkedin_visit','linkedin_invite','linkedin_message','linkedin_inmail' ...` pelo executor real. **Padrão: espelhar o `li_tick`, mas dirigido por `ob_steps` em vez de `li_sequence_steps`, escrevendo no `li_outbox` com a ponte.** Por enrollment cujo `next_step_id` é um step LinkedIn:
1. **Resolver/garantir a linha `li_outbox`** deste enrollment (match por `ob_enrollment_id = r_enr.id`). Se não existe, criar com: `ob_enrollment_id`, `unipile_account_id = r_enr.assigned_linkedin_account`, alvo do lead. ⚠️ **Gap de dados (ver risco R4):** `ob_leads` **não** tem `linkedin_url/public_identifier` — buscar via `ob_leads.people_id → people` ou `ob_leads.variables`. Sem identificador LinkedIn ⇒ `ob_skip_step('no_linkedin_identifier')`.
2. **Budget do ledger** (mesma conta do `li_tick`, temp table ou função): checar `invites_left`/`messages_left`/`weekly` + `burst_per_tick` por conta. Sem saldo → reagendar (não estourar cap).
3. **Janela** por `li_market_config` do mercado do sender.
4. **Despacho** (fire-and-confirm, como o e-mail já faz): `lookup` se `network_distance` nulo → `gen-li-copy(step_no)` se copy não pronta → `unipile-push` com **`x-li-secret`**. Ler `li_outbox.status`/`li_outbox_steps` de volta para **avançar** `ob_enrollments.next_step_id` (via `ob_next_step`).
5. **Gate de mensagem** = D+1 pós-aceite (§3.5). 1º grau pula o convite (como o `li_tick`).
6. Cada ação grava `ob_activities` (o `unipile-push` faz isso via Bloco A, 4.4).

Reusa **como está**: `unipile-push` (lookup/invite/message/inmail), `gen-li-copy`, a TRAVA do `unipile-webhook`, o `burst_per_tick`.

### 4.3 ⚠️ Ponte `unipile-webhook` → `ob_enrollments` (o elo crítico)
Patch no `unipile-webhook`: depois de casar a TRAVA e atualizar o `li_outbox`, **se `li_outbox.ob_enrollment_id IS NOT NULL`**:
- Em **`message_received`** (resposta do lead): chamar `ob_stop_on_reply(ob_enrollment_id)` → `ob_enrollments.status=replied`, `next_run_at=NULL`, `ob_activities(replied)`. É o que **unifica** o "stop-on-reply" dos dois canais (e-mail via IMAP poller; LinkedIn via webhook) num só funil.
- Em **`new_relation`** (aceite): já grava `connection_accepted_at` no `li_outbox`; o `ob_tick` lê isso no próximo tick e libera o step de mensagem (D+1). Opcional: `next_run_at=now()` no enrollment para acelerar.
- Idempotente (resposta repetida = no-op, como já é via `reply_key`).

### 4.4 `unipile-push` — Bloco A (bridge p/ `ob_activities`)
Aplicar o **Bloco A** do `implementacoes/unipile-push-patch.ts` (grava `ob_activities` quando `ob_enrollment_id` presente). É aditivo, não muda o fluxo do `li_*`. **Padronizar o header em `x-li-secret`** ao aplicar (o patch fala em `X-Luby-Secret` — ignorar).

### 4.5 Fallback de aceite + manutenção (opcional no MVP, mas se agendar, aplicar os cases antes)
- **Bloco C** (`check_relation`) no `unipile-push` + função `ob_accept_fallback_poll` → backstop caso o webhook `new_relation` falhe. O webhook já cobre o caminho feliz; o poll é rede de segurança.
- **Bloco B** (`cancel_stale_invites`, ADR-13) no `unipile-push` + cron de manutenção (cancela convites pendentes >21d). Higiene de conta.
- **Regra:** só agendar os crons **depois** que os cases existirem no `unipile-push` deployado (senão quebram — foi o bug do `005`/`006`).

### 4.6 `gen-email-copy` (a IA de copy do e-mail, simétrica ao `gen-li-copy`)
Nova Edge Function, `verify_jwt=false`, fail-closed:
- Lê `prompts` + `prompt_configs` (`channel='email'`, `mode='ai'`) via OpenRouter — mesma infra do `gen-li-copy`. Slug de exemplo: `em-offer-ai-v1` (a convenção `{canal}-{propósito}-{modo}-v{n}` já suporta).
- Gera **subject + body personalizados por lead** (icebreaker/contexto a partir de vaga/pessoa/CV, como o LinkedIn) e grava em `email_outbox.subject_rendered`/`body_rendered` (o análogo do `li_outbox_steps.body_text`).
- **Integração no `ob_tick`:** para um step `email` cujo template/step é `mode=ai`, o `ob_tick` dispara `gen-email-copy` **antes** do `email-push` (passo de copy separado, espelhando o `gen_copy` do `li_tick`) — mantém o fire-and-confirm. Templates Liquid (`mode=template`) seguem funcionando como na Fase 1 (o modo é por step/campanha).
- **Simetria alcançada:** e-mail e LinkedIn com o mesmo padrão (copy versionada em `prompts`, gerada por Edge, proveniência no ledger). Alavanca direta de taxa de resposta.

---

## 5. Ordem de execução (com gates de dry-run)

| Sub-fase | Entrega | Gate antes de seguir |
|---|---|---|
| **2a** | `ob_fase2_001` (ponte + edit `li_tick`) | `li_tick(true)` dry-run continua idêntico (só ignora linhas com ponte); `li_*` legado intacto |
| **2b** | Ramos LinkedIn no `ob_tick` + budget do ledger + gate D+1 + janela | `ob_tick(true, …)` dry-run projeta invite/message corretos numa campanha LinkedIn sintética; **nada dispara** |
| **2c** | Ponte `unipile-webhook`→`ob_enrollments` (4.3) + Bloco A no `unipile-push` (4.4) | Simular reply/aceite numa linha com `ob_enrollment_id` → enrollment vira `replied`/avança |
| **2d** | `gen-email-copy` (4.6) + integração no ramo `email` do `ob_tick` | Preview de copy AI por lead; `mode=template` inalterado |
| **2e** | (Opcional) Bloco B/C + `ob_accept_fallback_poll` + crons de manutenção | Cases existem no `unipile-push` **antes** de agendar |

**Regra transversal:** dry-run antes de mutar produção; `CREATE OR REPLACE` + reler o deployado antes; manter tudo desligado (sem cron `ob_tick`) até o smoke passar; **não tocar** no `li_*` além do 1 predicado.

---

## 6. Validação / smoke (Fase 2)
Espelhar o smoke do `li_*` + o funil unificado. Campanha sintética `ob_*` LinkedIn-only, 1 sender (Wagner, o único `li_senders` ativo), 3 leads com `linkedin_url` real:
1. `ob_load_campaign(dry_run=true)` → enrollments projetados com `assigned_linkedin_account`.
2. `ob_tick(dry_run=true)` → projeta `lookup`/`invite` na janela, respeitando budget.
3. `ob_tick(false, skip_window=true)` controlado → cria `li_outbox` com ponte, `unipile-push` invite real → `connection_sent_at`.
4. Aceite (real ou via Bloco C) → `connection_accepted_at` → próximo tick manda a mensagem D+1.
5. **Responder de verdade no LinkedIn** → `unipile-webhook` (TRAVA) → `ob_stop_on_reply` → `ob_enrollments.status=replied`, sequência parada.
6. Confirmar **pacing compartilhado**: rodar `li_tick` legado + `ob_tick` no mesmo dia sem estourar `daily_invite_cap` (ledger conjunto).
7. Teardown por cascade; `li_*` legado intacto.

---

## 7. Riscos (ranqueados)
1. **ToS/ban do LinkedIn** — invite/message via Unipile; caps são advisory. Pacing seguro + burst por conta + janela. (Engajamento social fica fora desta fase justamente por isso.)
2. **Ponte webhook→enrollment (4.3) mal-feita** — se a resposta não subir pro enrollment, a sequência não para (spam no lead que já respondeu). É o teste #5 do smoke; tratar como bloqueante.
3. **Double-spend de cap no dual-tick** — dois ticks no mesmo minuto. Mitigado por cron escalonado (§3.2); reavaliar reserva atômica se escalar senders.
4. **`ob_leads` sem identificador LinkedIn (data gap)** — resolver a origem (`people` via `people_id`, ou `variables`) na sub-fase 2b; sem isso o step LinkedIn não tem alvo. (Liga ao PLANO risco #9: `ob_leads` como 3ª representação de lead.)
5. **Editar o `li_tick` validado** — 1 predicado, mas é a função no ar; dry-run de regressão obrigatório (gate 2a).
6. **Crons órfãos** (Bloco B/C) — só agendar após os cases existirem (§4.5).

---

## 8. Depois da Fase 2 (fora de escopo agora)
- **Engajamento social** (`react/comment/reply_comment` + guarda `li-screen-post` fail-closed, ADR-11/12/13) — os seeds `li-screen-post-v1` e `li-comment-post-ai-v1` do `006` (itens 6/7) já servem quando chegar a hora. Tarde, volume baixo, apetite de risco alinhado.
- **Go-live** (e-mail e/ou LinkedIn unificado): copy real + sequência + leads + agendar crons escalonados.
- UI, A/B por `ob_sequences.version`, robô de insight (cruza `ob_activities` × copy × prompt), HubSpot, Unipile-email-API (elimina IMAP).

---

*Handoff — Time Growth Luby. Fase 2 = merge do LinkedIn no `ob_*` + `gen-email-copy`. Base: `li_tick`/`ob_tick` lidos ao vivo em 03/07. Régua de ouro: supremo dos dois, nunca regredir o `li_*`.*
