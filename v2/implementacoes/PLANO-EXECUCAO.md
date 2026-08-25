# PLANO DE EXECUÇÃO — Luby Outbound Machine (V3)

> **Handoff para sessão de build limpa.** Escrito 02/07/2026 por Claude (arquiteto) após ler todos os arquivos de `v2/implementacoes/`.
> Projeto Supabase: nearsmart (`pbvjsixlqnuzcnqahbxu`). Ler junto: a memória `v2-unipile-canal-linkedin.md` (estado do motor `li_*` validado E2E hoje) e `ARQUITETURA-v2-unipile-canal-linkedin.md`.
> ✅ Spec canônico `luby-outbound-machine-v3.md` **incorporado 02/07** (o usuário adicionou). Ele RESOLVE a decisão central — ver §1 e o alinhamento em §10.

---

## ⭐ REGRA DE OURO — NÃO REGREDIR (contexto da Karime, 02/07)

O `luby-outbound-machine-v3.md` foi escrito sobre **documentação DESATUALIZADA** do nosso engine — então em vários pontos ele é **pior/retrógrado** que o que já construímos (janela hardcoded, contadores em vez de ledger, fire-and-forget, etc.). **A intenção é MELHORAR, não regredir. É por isso que a tarefa é difícil.**

**Governança do plano:** o V3 é a **VISÃO** (multicanal unificado, enrollment, branching, event-log, e-mail). Onde o rascunho do V3 for **pior ou mais hardcoded** que o `li_*` atual, **MANTÉM O NOSSO** e sobe as ideias do V3 por cima. **Nunca colar o SQL do V3 cru** sem passar por esta régua. Alvo = **supremo dos dois** (nosso `li_*` já melhorado ⊕ a camada de unificação do V3), nunca o mínimo.

**MVP = 100% no BANCO** (SQL + Edge Functions + pg_cron + plpgsql), validado por smoke-tests/SQL. **UI só no FUTURO**, depois do motor pronto e funcionando (decisão Karime 02/07).

### O que NÃO pode regredir (preservar/portar do `li_*` atual)
| Melhoria nossa (li_*, 02/07) | Onde o rascunho V3 regride | Ação |
|---|---|---|
| **Janela por mercado** (`li_market_config`: tz/horário/dias) | `ob_tick` hardcoda ET 9–18 e ignora os campos da campanha | **Portar `li_market_config`** pro `ob_tick`; não reimplementar hardcoded |
| **Pacing por sender do LEDGER** (conta de `li_outbox`/`li_outbox_steps`; `burst_per_tick` por conta) | v3 assume `today_*_count` armazenados (não existem) + burst GLOBAL/tick | Manter ledger-derived; **burst por conta** |
| **Proveniência por toque** (`li_outbox_steps.prompt_version`; `messages_received.prompt_version` FK) | v3 só tem `ob_activities` (event-log) | Manter as FKs de prompt; `ob_activities` COMPLEMENTA, não substitui |
| **Cadência = dado** (`li_sequence_steps`, linear) | `ob_steps` é evolução VÁLIDA (árvore/branch/condição) | Ok evoluir p/ `ob_steps` — mas manter o **ledger-por-toque** |
| **TRAVA de correlação** + **Discord por mercado** + nome real da campanha + formato configurável (tudo 02/07) | v3 não incorpora nossas melhorias de 02/07 | Manter/portar tudo |
| **Idempotência** (`unipile-push` não re-envia passo `sent`; clear-lock no `gen-li-copy`) | — | Manter |
| **`temperature` por prompt** (`prompt_configs`) | v3 não menciona | Manter |
| **Secrets no Vault** (`LI_PUSH_SECRET`) | v3 põe service-role key em GUC | Preferir Vault |
| **fire-and-confirm no e-mail** (nossa impl `004` já faz) | spec faz fire-and-forget | Manter o confirm |
| SECURITY DEFINER + service_role-only nos RPCs | v3 concorda (ADR-08) ✓ | Alinhado (manter) |

---

## 0. O que é e a relação com o que já temos

**Luby Outbound Machine (V3)** = sequenciador de outbound **multicanal unificado** (e-mail via Resend + LinkedIn via Unipile) num único motor de *enrollment*, com UI própria (Next.js em `outboundmachine.luby.com.br`).

- Schema novo `ob_*`: `ob_campaigns → ob_sequences (A/B) → ob_steps (árvore c/ branching + condicionais) → ob_enrollments (state machine por lead×campanha) → ob_activities (event log append-only)`. Mais `ob_leads`, `ob_suppression`, e o canal de e-mail (`email_senders`, `ob_email_templates`, `email_outbox`).
- Motor `ob_tick()` (pg_cron): pega enrollments prontos (`FOR UPDATE SKIP LOCKED`), despacha por tipo de step. E-mail = **fire-and-confirm**. LinkedIn no `ob_tick` **hoje é só stub (TODOs)**.
- **Reusa** do nosso `li_*`: `prompts`/`prompt_configs` (copy), `unipile-push`/`gen-li-copy`/`unipile-webhook`, `li_senders`, e `li_outbox` como ledger de execução.

**O `ob_*` é um superconjunto que ABSORVE o `li_*` que validamos hoje.** O motor de sequência de hoje (`li_sequence_steps`/`li_outbox_steps`/`li_tick`) fica **parcialmente superseded**; o executor + copy + TRAVA são reaproveitados.

---

## 1. 🎯 DECISÃO CENTRAL — RESOLVIDA pelo spec (ADR-02/03)

Com o `luby-outbound-machine-v3.md` em mãos, a reconciliação `ob_*` ↔ `li_*` **não é escolha em aberto** — está decidida: **Opção A (unificação), FASEADA.**

- **`ob_tick` é o motor mestre do V3.** O único schema-change no LinkedIn Engine é `li_outbox.ob_enrollment_id` (ADR-03).
- **`li_tick` = LEGADO-ONLY:** processa só linhas `ob_enrollment_id IS NULL`. **`ob_tick` gerencia** as linhas `ob_enrollment_id IS NOT NULL` — cria a entrada em `li_outbox` para o step LinkedIn, chama `unipile-push` (patch), e lê `li_outbox.status` p/ avançar o enrollment. (`li_tick` NÃO é o executor do V3.)
- **Fase 1 (e-mail) NÃO toca no `li_*`** (ADR-02) — por isso é a de menor risco e a primeira.

**O que sobra não é "A vs B", e sim os DETALHES de reconciliação dentro de A** (§4/§5): pacing do `li_senders` (#7), header (#6), dual-tick (#5), D+1 pós-aceite, janela por timezone. Esses continuam sendo o "difícil".

> Nota de arquiteto: como construímos o `li_*` **market-aware (`li_market_config`) em 02/07** — DEPOIS do spec (01/07) — a "janela por timezone" da Fase 2 deve **reusar `li_market_config`** em vez de reimplementar (ver §10).

---

## 2. 🔴 CORREÇÕES OBRIGATÓRIAS antes de produção (dívida do design entregue)

> Estes arquivos foram entregues como rascunho. **Nada vai pra produção sem esta seção.** Ordenado por severidade.

### Segurança
1. **`email-push` e `li-screen-post` sem auth.** Adicionar shared-secret (header, ex. `X-Luby-Secret`) **ou** `verify_jwt`. Hoje qualquer um que alcance a URL dispara envio/lookup. Padronizar o nome do header em TODO o sistema (ver #4).
2. **`resend-webhook` verifica Svix só se o secret existir** (`if (secret){…}`). Trocar p/ **hard-fail 401** quando `RESEND_WEBHOOK_SECRET` ausente. Sem isso, bounce forjado pausa enrollment + suprime lead.
3. **Secrets em GUC do banco** (`app.service_role_key`, `app.li_push_secret` via `ALTER DATABASE`). Mover p/ **Vault** (padrão que o `li_tick` já usa). Service-role JWT em `current_setting` é secret-em-catálogo.

### Correção da janela comercial (regressão do que consertamos hoje)
4. **`ob_tick` hardcoda `America/New_York` 9–18h** (linhas ~57–64) e **IGNORA** os campos `timezone`/`start_hour`/`end_hour`/`active_days` da própria `ob_campaigns` no gate de janela. Tornar market/timezone-aware — usar os campos da campanha e/ou reutilizar a `li_market_config` que criamos. (Os `wait` já respeitam a agenda via `ob_next_sending_day`; só o gate intra-tick está errado.)

### Integração LinkedIn (se/quando Fase 2)
5. **Patch do `unipile-push` (Blocos B/C) está COMENTADO** em `unipile-push-patch.ts`, MAS o `005` **já agenda** `li_cancel_stale_invites` (Bloco B) e `ob_accept_fallback_poll` chama `check_relation` (Bloco C). → Ou aplicar os blocos ao `unipile-push` real ANTES de agendar, ou não agendar. Hoje esses crons quebrariam.
6. **Mismatch de header:** `ob_accept_fallback_poll`/patch usam `X-Luby-Secret`; o `unipile-push` deployado (v6, validado hoje) valida `x-li-secret`. Padronizar um só.
7. **Modelo de pacing do `li_senders` diverge:** `006` (`ob_linkedin_sender_available`, `li_senders_daily_reset`) assume colunas `today_invite_count`/`today_message_count`/`today_visit_count`/`last_reset_date` em `li_senders`. **Essas colunas NÃO existem** — o nosso `li_tick` computa contagem do ledger (`li_outbox`/`li_outbox_steps`) num budget temp. Escolher UM modelo antes de rodar dois motores sobre o mesmo `li_senders` (senão o pacing duplica/diverge).

### E-mail / correção & compliance
8. **Caps não-atômicos:** `ob_email_sender_available` (check) + `ob_increment_email_count` não são atômicos → dois ticks/pg_net concorrentes estouram `daily_limit`. E o `email-push` **nunca chama a gate** (só o `ob_tick`, assumido). Tornar atômico + gate no ponto de envio.
9. **Double-send:** se o Resend envia mas o UPDATE seguinte do outbox falha, o catch marca `failed` → retry reenvia. Usar **idempotency key** do Resend (ou não marcar failed após 2xx do Resend).
10. **`complained` + soft-bounce não suprimem/pausam** (só hard bounce). Gap de compliance (CAN-SPAM/CASL) — complaint TEM que suprimir. Tratar no `resend-webhook`.
11. **Webhook last-writer-wins:** `delivered` atrasado sobrescreve `opened`/`clicked`/`replied`. Ordenar transições de status (não rebaixar).
12. **`ob_stop_on_bounce`** omite `do_not_contact`/`error` do guard (o `ob_stop_on_reply` não) → bounce pode rebaixar um enrollment já terminal. Alinhar o set terminal.

### Reply detection (o elo mais frágil)
13. **`email-reply-check` só olha `In-Reply-To`** — muitos clientes populam só `References`. Checar ambos. Confirmar que o `email-push` seta `Reply-To` p/ a caixa monitorada (`outbound-replies@luby.com.br`) e que o `Message-ID` injetado sobrevive ao Resend.
14. **`imapflow` no runtime Deno/Edge** não é garantido (TCP/TLS/streams). **Validar que roda** antes de depender; senão, plano B (webhook de e-mail de entrada, ou serviço externo de IMAP).

### Menores (não bloqueiam, mas corrigir)
15. `cron.unschedule(...) ON CONFLICT DO NOTHING` — malformado (unschedule é set-returning, não INSERT). Reescrever o padrão idempotente.
16. Regex do slug de `ob_email_templates` (`^em-[a-z0-9]+-[a-z]+-v[0-9]+$`) **rejeita** o próprio exemplo `em-cold-ai-v1` (2 segmentos no meio). Corrigir p/ a convenção `{canal}-{propósito}-{modo}-v{n}`.
17. `email_outbox` sem FK em `ob_enrollment_id`/`ob_step_id`/`template_id` (órfãos possíveis). Adicionar quando estabilizar.
18. `deno.json` com ranges `^` → builds não-reprodutíveis. Pinar versões exatas.
19. Templates de e-mail vão p/ `ob_email_templates` (tabela nova), fora do `prompts` central — tensão com a visão do Gardin (registro único). Decidir se e-mail também referencia `prompts` (channel='email') p/ o robô de insight.
20. Anti-rajada do `ob_tick` (`v_li_count`) é **global por tick**, não por conta (o `li_tick` é por sender). Ajustar p/ por-conta quando houver >1 sender.

---

## 3. FASE 1 — E-mail standalone no `ob_*` (comum às duas estratégias) ✅ construir primeiro

**Objetivo:** mandar/rastrear e-mail sequenciado, isolado, sem tocar no `li_*` que está no ar.

**Ordem (aplicar migrations JÁ COM as correções da seção 2 embutidas — não colar cru):**
1. `001_email_channel.sql` — `ob_email_templates` (+corrigir regex #16), `email_senders`, `email_outbox` (+FKs #17), funções de rate-limit (+atomicidade #8).
2. `002_unified_sequence.sql` — `ob_campaigns/sequences/steps/leads/enrollments/activities/suppression` + views.
3. `003_helpers.sql` — `ob_next_step`, `ob_next_sending_day`, `ob_evaluate_condition`, `ob_is_suppressed`, `ob_skip_step`, `ob_stop_on_reply`, `ob_stop_on_bounce` (+guard #12).
4. `004_ob_tick.sql` — `ob_tick` (+janela market-aware #4), `ob_load_campaign`, `ob_accept_fallback_poll` (Fase 2). Ramos LinkedIn ficam stub por ora.
5. `005_security_and_cron.sql` — RLS (ok: team-read + service-only write + activities append-only), secrets→Vault (#3), crons (+corrigir #15; **NÃO agendar** os jobs de LinkedIn/`check_relation` ainda).

**Edge Functions (deploy):** `email-push` (root `index.ts`; +auth #1, +idempotency #9), `resend-webhook` (+hard-fail #2, +complaint #10, +ordering #11), `email-reply-check` (+References #13, +validar imapflow #14). Copiar `deno.json` (pinado #18) p/ `supabase/functions/`.

**Config/secrets:** `RESEND_API_KEY`, `RESEND_WEBHOOK_SECRET` (Svix), `IMAP_REPLY_HOST/PORT/USER/PASS`; registrar a URL do `resend-webhook` no Resend Dashboard; domínio verificado no Resend (`nearsmarter.com`). GUCs `app.*` → migrar p/ Vault.

**Validação (seguir `smoke-tests.md` §1.1–1.8):** schema/funções → criar campanha+sequência (Email→Wait 1d→Email→End) + 5 leads internos → dry-run loader/tick → tick real (`p_skip_window=true`) → confirmar `email_outbox` sent + `ob_activities` `email_sent` → testar **stop-on-reply** (responder de verdade) e **bounce**. Só então agendar `ob_tick` + `email_reply_check` no cron.

**Critério de aceite Fase 1:** 5 e-mails saem, reply para a sequência de um lead, bounce suprime, nenhuma corrida de cap, nenhuma URL disparável sem auth.

---

## 4. GATE → decidir Opção A vs B (seção 1) com a Fase 1 no ar

Antes de escrever qualquer código de Fase 2, resolver no papel: **pacing (#7), header (#6), dual-tick (#5), secrets (#3)**. Sem isso, não começar.

---

## 5. FASE 2 — LinkedIn no `ob_*` (SE Opção A) — decision-gated

- `006_fase2_linkedin_extension.sql`: `ALTER li_outbox ADD ob_enrollment_id`; **editar `li_tick`** p/ `AND ob_enrollment_id IS NULL` (⚠️ mexer na função validada hoje — cuidado); `ob_linkedin_sender_available` + reset (⚠️ reconciliar modelo de pacing #7); `ob_li_accepted_today` (D+1); seeds `li-screen-post-v1`, `li-comment-post-ai-v1`.
- **Implementar os TODOs do `ob_tick`** (ramos LinkedIn: criar `li_outbox` c/ `ob_enrollment_id`, chamar `unipile-push`, D+1 pós-aceite, caps).
- **Aplicar os Blocos A/B/C do patch** ao `unipile-push` (bridge p/ `ob_activities`, `cancel_stale_invites`, `check_relation`) — resolvendo header #6 — ANTES de agendar os crons correspondentes.
- Validação: `smoke-tests.md` §2.1–2.4.

---

## 6. Engajamento em post (react/comment/reply) — in-design, 🔴 ALTO RISCO ToS

**Faz parte do V3 por design** (ADR-11/12/13 do doc corrigido): `li-screen-post` (filtro-LLM fail-closed) é injetado pelo `ob_tick` antes de qualquer react/comment/reply. Priorização do doc: **`li_react_post` = Fase 2** (baixo risco); **`li_comment_post`/`reply_comment` = Fase 4** (médio). ⚠️ **Bandeira de arquiteto:** automatizar engajamento **público** em contas **Recruiter** é o item de MAIOR risco de banimento — o filtro reduz risco de PR (não comentar em post de luto), **não** o de ToS/detecção. Recomendo: **sequenciar tarde, volume baixo, jitter, só depois do core estável**, e alinhar o apetite de risco das contas antes de ligar. Manter o `li-screen-post` como guarda obrigatória.

---

## 7. UI — ❗REMANEJADA PARA O FUTURO (não faz parte do MVP)

**Decisão Karime 02/07: o MVP roda 100% no banco; a UI só vem depois do motor pronto e funcionando.** Não é trilha paralela — é pós-motor. Toda a operação da Fase 1/2 é via SQL/RPC/smoke-tests (criar campanha/sequência/steps por INSERT; `ob_load_campaign`; monitorar por views/queries). Quando chegar a hora: `README.md` tem o setup (Next.js 14 + Supabase SSR + Vercel, `outboundmachine.luby.com.br`, OAuth `@luby.com.br`, lê `ob_activities`/`ob_campaign_funnel` via RLS team-read).

---

## 8. Ranking consolidado de riscos (não esquecer)
1. **ToS/ban do LinkedIn** (invite/message + react/comment via Unipile; caps são advisory). — Fase 2/3.
2. **`email-push`/`li-screen-post` sem auth**; **`resend-webhook` verify condicional**. — Fase 1, bloqueante.
3. **Secrets em GUC** (mover Vault). — Fase 1.
4. **Janela ET hardcoded no `ob_tick`** (regressão BR). — Fase 1.
5. **Caps não-atômicos / double-send** (e-mail). — Fase 1.
6. **Reply detection frágil** (In-Reply-To só; imapflow no Deno; caixa compartilhada). — Fase 1.
7. **Compliance:** complaint/soft-bounce não suprimem. — Fase 1.
8. **Patch não aplicado vs crons agendados**; **header `x-li-secret`≠`X-Luby-Secret`**; **pacing `li_senders` divergente**; **dual-tick sobre `li_outbox`**. — Fase 2.
9. `ob_leads` como 3ª representação de lead (ponte c/ `people`/`li_outbox`).

---

## 9. Ordem sugerida de sessões de build
- **Sessão B1:** correções seção 2 (itens de e-mail/segurança) + Fase 1 completa + validação smoke §1. (não toca no `li_*` vivo)
- **Sessão B2:** rodar Fase 1 em produção com e-mails internos; observar; decidir o GATE (A vs B).
- **Sessão B3 (se A):** reconciliação (pacing/header/dual-tick) + Fase 2 + patch + smoke §2.
- **Sessão B4+:** UI; depois Fase 3 (post-engagement) se aprovado o risco.
- Regra transversal: **dry-run antes de mutar produção**; reler `get_edge_function` antes de deployar (concorrência com o Gardin); manter tudo desligado até o smoke passar.

---

## 10. Alinhamento com o spec canônico (`luby-outbound-machine-v3.md`, incorporado 02/07)

O doc **CORRIGIDO (02/jul, 1520 linhas)** confirma e reenquadra. Ele formalizou o engajamento social (ADR-11 `li-screen-post` como **guarda interna** do motor; ADR-12 **descarta** job-posting/search/endorse — bom, corta escopo; ADR-13 `li_cancel_stale_invites` como cron de manutenção) + cadências warm-up (Situações A–D) + tabela de risco por step. **Mas NÃO corrigiu as regressões vs o nosso engine** (janela ET, contadores `today_*`, fire-and-forget, burst global, secrets em GUC — essa versão até pôs o `li_push_secret` em GUC). **A régua de ouro + a lista de preservação (acima) seguem sendo a governança.** Deltas:

- **Reconciliação `ob_*`↔`li_*`: RESOLVIDA** (ADR-02/03) — ver §1. Não é gate aberto; é **A-faseado**. O trabalho é executar A com segurança (os detalhes de §4/§5).
- **Janela ET hardcoded (#4): TODO ASSUMIDO da Fase 2**, não descuido — o spec lista "janela por `ob_campaigns.timezone`" na Fase 2 e "janela por sender (br vs us)" no backlog (Fase 4). ✅ **Oportunidade:** reusar a `li_market_config` que construímos em 02/07 (o spec é anterior a ela).
- **Templates de e-mail fora do `prompts` (#19): INTENCIONAL** (ADR-04 — não estender `prompt_configs` p/ não arriscar o V2). Insight cruza os dois via `step_id → ob_steps.content.prompt_id|template_id`. **Retirado da lista de "corrigir".**
- **`resend-webhook` verify condicional (#2): DESVIO da intenção do spec** (o spec diz "Verificar assinatura SVIX", sem condicional). Continua must-fix.
- **Auth ausente no `email-push` (#1): o próprio código do spec também não tem auth** → omissão de DESIGN, não só de implementação. Continua must-fix (segredo/verify_jwt).
- **Implementação À FRENTE do spec no e-mail:** o `004_ob_tick.sql` entregue usa **fire-and-confirm** (outbox queued → recheck 5min → retry); o spec usa fire-and-forget. **Manter a implementação** (é melhor).
- **`react/comment/reply_comment` + `li-screen-post` AGORA são in-design** (ADR-11/12/13) — **corrijo minha leitura anterior** (não são mais "além do spec"). Enquadre do doc: `li_react_post` = Fase 2 (baixo risco, com o guarda LLM `li-screen-post` fail-closed injetado antes); `li_comment_post`/`reply_comment` = Fase 4 (médio). ⚠️ **Bandeira de arquiteto que MANTENHO:** automatizar engajamento **público** em contas **Recruiter** é o de MAIOR risco de banimento (o guarda LLM reduz risco de PR, não de ToS/detecção). Sequenciar **tarde, volume baixo**, e alinhar o apetite de risco das contas ANTES de ligar. Manter o `li-screen-post` como guarda obrigatória.
- **HubSpot:** citado na topologia (`ob_activities + Discord + HubSpot`) e em `ob_leads.hubspot_contact_id`, mas **sem implementação** — backlog.
- **IMAP é stopgap reconhecido:** o backlog (Fase 4) prevê "Unipile email API para reply detection (elimina IMAP)". Reforça #13/#14 — não superinvestir no poller.
- **Secrets em GUC (#3):** o spec põe `app.service_role_key` em GUC de propósito, mas manda `LI_PUSH_SECRET` vir do Vault. Manter a recomendação de Vault, mas ciente de que o GUC do service-role é escolha (consciente) do design.

### Faseamento OFICIAL do spec (usar esta numeração p/ não confundir)
| Fase | Escopo | Prazo spec |
|---|---|---|
| **0** | Go-live do LinkedIn Engine (`li_*`) — **onde estamos** | esta semana, zero código |
| **1** | E-mail V3 standalone (`ob_*`) — não toca no `li_*` | 1–2 semanas |
| **2** | Integração LinkedIn no V3 (`li_outbox.ob_enrollment_id`, cases LI no `ob_tick`, patch, fallback poll, **janela por timezone**) | 2–3 sem após Fase 1 estável |
| **3** | **UI** (Next.js/Vercel) — ❗**REMANEJADA p/ o FUTURO** (Karime 02/07: MVP roda 100% no banco; UI só depois do motor pronto — NÃO é paralela) | pós-motor |
| **4** | Avançado: condições por engajamento, A/B, robô de insight, Unipile-email-API, janela por sender, `criar_campanha()` | backlog |

⚠️ **MVP é DB-only:** SQL + Edge Functions + pg_cron + plpgsql, validado por smoke-tests; sem UI até o motor funcionar. E "engajamento em post" (§6) é extra fora do roadmap oficial (além do spec, alto risco ToS).

**Critério de sucesso da Fase 1 (spec):** campanha `[email → wait 2d → email → end]` com **10 leads reais**, verificando delivery + reply detection + stop-on-reply.
