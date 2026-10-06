# Luby Outbound Machine — Índice de Implementação

**Projeto Supabase:** nearsmart (`pbvjsixlqnuzcnqahbxu`, us-east-2)
**Última atualização:** 19 ago 2026 (**envio em LOTE validado em produção e LIGADO** na Teste Wagner Signals — ver o bloco do Resend Batch abaixo; o recurso ficara inerte desde 16/08)
**Anterior:** 11 ago 2026 (reconciliação completa contra o banco — e-mail AO VIVO em escala, warm-up + alertas de saúde no ar, ingestão CSV server-side, Discord de resposta de e-mail)

> ⚠️ **Este índice reflete o que foi REALMENTE construído** (migrations `ob_fase1_*`/`ob_fase2_*`/`ob_fase2d_*` + `li_*`), não o rascunho original (`001`–`006`, secrets em GUC, `li-screen-post`, `unipile-push-patch`) — esse rascunho foi **superado** (as regressões dele estão documentadas em `PLANO-FASE2-merge-linkedin.md §2`). Secrets ficam no **Vault** (não `ALTER DATABASE ... GUC`).

---

## 🟢 Estado atual (11/08/2026) — LinkedIn **e** e-mail AO VIVO
| Camada | O que é | Estado |
|---|---|---|
| **`ob_*` LinkedIn** | Canal LinkedIn no motor unificado. Campanha real: **Talent Pool US (offer)**. | 🟢 **AO VIVO** — **~1.569 enrollments** (1.241 na fila, 11 responderam), **8 senders** (`li_senders`: 7 US + **Juliana Maruo BR**; **~800 convites/semana** somados). **Ler `../campanhas/talent-pool/RUNBOOK-talent-pool-live.md` antes de mexer.** |
| **`ob_*` e-mail** 🆕 | Canal e-mail no motor unificado (Resend + webhook de recebimento). | 🟢 **AO VIVO (go-live 10/08)** — campanha **"Teste Wagner Signals"** (~**4.804 enrollments**, 2.518 na fila, 9 responderam). ⚠️ Foi ao ar com **copy TEMPLATE**; o swap p/ IA (`em-offer-ai-v1`; hoje é o placeholder `em-test-ai-v2`) é **melhoria futura, não bloqueador**. |
| **`li_*`** | Motor LinkedIn standalone (Unipile). Cadência por steps, market-aware, copy IA (`gen-li-copy`), trava de resposta. | E2E real ✅ · **off DE PROPÓSITO** (a Talent roda no `ob_*`; **não** carregar a mesma audiência nos 2 motores) |
| **`ob_*` Fase 2 / 2d** | Merge LinkedIn (dual-tick) + IA de copy do e-mail (`gen-email-copy`). | Fase 2 **em produção** (LinkedIn) · 2d E2E ✅ (o prompt real ainda é placeholder) |
| **Warm-up de e-mail** 🆕 | Loop caseiro send→receive→auto-reply isolado do motor (header `X-Warmup`), p/ reputação. | 🟢 **NO AR (28/07)** — **32 caixas** (29 enviam), ramp por domínio, alertas Discord. Cron `warmup_tick`. Doc: `../plano-warmup-emails.md`. |
| **Alertas de saúde do motor** 🆕 | "Caiu → voltou" no Discord (conta LI caída, webhook mudo, Resend down, campanha stale, sender preso). | 🟢 **NO AR (28/07)** — `ob_engine_alerts` → edge `ob-engine-alert` → cron `ob_engine_alert */15`. Doc: `fase2/ALERTAS-MOTOR-RUNBOOK.md`. |
| **Plataforma de campanhas** | Motor como **plataforma**: **CSV → `ob_leads` → `ob_load_campaign`** (sem `people`), governança (`ob_campaign_registry`), **plugin `outbound-campaigns`** (criar/adicionar/status) + **ingestão CSV server-side** (endpoint `ob-ingest-leads`). | ✅ **No ar** — plugin **`v0.4.2` publicado** (a **`0.5.0`**, com visitar/curtir/comentar na cadência, está escrita mas **sem merge** até a piloto); ingestão **CSV-only** (10–11/08); **lista de bloqueio de empresas** conferida na entrada de leads (28/08) — o `ob_tick` **não** a consulta. |

> **Crons ATIVOS hoje (verificado no banco, 11/08):**
> — **`ob_tick_email`** (motor e-mail, `*/2 * * * 1-5`, batch 200) · **`ob_tick_linkedin`** (motor LinkedIn, **`*/2 * * * 1-5`**, batch 100 — era `5,15,25,35,45,55` até **2026-09-18 20:32 UTC**; o valor novo foi aceito em 22/09, e o que ele muda para os passos de engajamento está no `CLAUDE.md` da raiz). **Substituíram o antigo `ob_tp_tick`** (tick por canal, desde 24/07 — o tick continua **GLOBAL**, serve todas as campanhas do canal).
> — **`ob_tp_sync`** (`offer_status` da Talent, `*/15 * * * 1-5`) · **`ob_tp_load`** (auto-feed da Talent, terças `0 12 * * 2`).
> — **`ob_li_accept_reconcile`** (fallback de aceite 2e, `0 */6 * * 1-5`) · **`ob_reply_mailboxes_sync`** (cobertura das caixas p/ restore do poller, `7 * * * *`).
> — **`ob_engine_alert`** (`*/15 * * * *`) · **`warmup_tick`** (`1,11,21,31,41,51 11-23 * * 1-5` — movido de `*/10` p/ minutos ímpares em 14/08, p/ não bunchar com o `ob_tick_email`) · **`warmup_health_alert`** (`0 14,16,18,20,22 * * 1-5`).
> — 🆕 **`ob_drain_email`** (drainer do envio em LOTE, `3,13,23,33,43,53 * * * 1-5`, jobid 42, desde 16/08) — invoca a edge `email-push-batch`. 🟢 **ATIVO DE VERDADE desde 19/08** (`Teste Wagner Signals` com `batch_send=true`); ficou **inerte de 16 a 19/08**, quando nenhuma campanha tinha a flag. Minutos ímpares fora da grade do `warmup_tick` e dos minutos pares do `ob_tick_email` ⇒ nunca dispara junto com outro emissor (limite Resend = 10 req/s por conta).
> ⚠️ **O poller IMAP `email_reply_check` foi DESLIGADO (28/07)** — o webhook `email-inbound` é a fonte primária de resposta (restore documentado no `fase2/webhook-recebimento-RUNBOOK.md`).

---

## 🆕 Como nasce uma campanha NOVA (caminho genérico — não é o da Talent)
A Talent Pool usa `ob_load_from_people` (acoplado ao pipeline `people`/`offer_status`). **Campanha nova NÃO usa
isso.** O caminho genérico é:

**CSV → `ob_leads` (com `people_id` NULL) → `ob_load_campaign(campaign_id, lead_ids[], dry_run)` → enrollments.**

- `ob_leads.people_id` é **nullable**: audiência arbitrária entra direto, sem passar por `people`/`offer_*`.
- `ob_leads` **não tem `campaign_id`** — é um pool. O vínculo com a campanha é o **`ob_enrollments`**.
- **`ob_tick` é GLOBAL** (varre todas as campanhas): campanha nova **não precisa de cron de tick próprio**.
- ⚠️ **`draft` NÃO trava envio** (o tick só pula `paused/archived/completed`) e o loader cria enrollments
  `active`+`next_run_at=now()` ⇒ **carregar leads numa campanha não-pausada dispara no próximo tick**. Padrão
  seguro: criar **`paused`** → revisar → ativar.
- ⚠️ **Idioma da copy** é por toque (`ob_steps.content.language`). Sem ele: LinkedIn cai no **mercado do sender**
  (hoje o pool é 7 US + 1 BR ⇒ sender US → **inglês**, sender BR → **português**) e **e-mail cai em `en-US` FIXO**
  (não deriva de mercado). ⇒ e-mail em PT-BR **só sai** com `content.language='pt-BR'`. **Sempre grave o idioma explícito.**
- ⚠️ Nota personalizada em convite de LinkedIn **não é suportada** no `ob_*` (só `note_mode:"none"`).

> Detalhe completo (contrato dos toques, receitas SQL, copy/variáveis, CSV): **`../../plugins/outbound-campaigns/`**.

---

## Docs canônicos (ler estes, não o rascunho)
| Doc | Cobre |
|---|---|
| **`../campanhas/talent-pool/RUNBOOK-talent-pool-live.md`** | 🟢 **OPERAÇÃO da campanha AO VIVO** — os 3 crons, o flag (`offer_status='queued'`), senders/caps, como escalar/pausar/remanejar, **gotchas do motor**, troubleshooting. **Leia antes de tocar na campanha.** |
| **`../../plugins/outbound-campaigns/`** 🆕 | **Como se CRIA campanha hoje** (plugin do Claude Code p/ o time). A skill-base `motor-outbound-base` concentra a doc viva do motor: `contrato-motor.md` (grafo, schemas, **contrato dos tipos de toque**, gotchas), `sql-receitas.md` (SQL por fase), `copy-guia.md` (variáveis por canal/modo + **idioma**), `csv-leads.md`, `enriquecimento-people.md`, `como-falar-com-usuario.md`. |
| **`PLANO-ob-enrich-leads.md`** ✅ | **CONSTRUÍDO (23/07)** — enriquecimento de leads via Apollo numa edge function, substituindo o caminho MCP manual da Fase 5b. Virou **registro da decisão**: contrato, mapeamento, custos, e o **§11 com o que o schema real desmentiu da spec**. Código: `enriquecimento/`. |
| `../ARQUITETURA-v3-outbound-email.md` | Arquitetura do canal e-mail (`ob_*`) + **IA de copy §4.3.1** + ADRs-E |
| `../MANUAL-campanha-email.md` | Mão na massa: criar campanha/sequência/template de e-mail, ativar caixa, go-live |
| `../ARQUITETURA-v2-unipile-canal-linkedin.md` | O motor LinkedIn `li_*` (Unipile) |
| `../MANUAL-configurar-campanha.md` | Mão na massa: campanha de LinkedIn (steps, senders, `li_gerar_link`) |
| `../PLANO-FASE2-merge-linkedin.md` | Merge LinkedIn no `ob_*` (dual-tick, ponte, reconciliação) |
| `fase2d/HANDOFF-2d.md` | IA de copy do e-mail (arquitetura + como-fazer + smoke) |
| `smoke-tests.md` | Roteiros de validação (sempre dry-run antes de mutar produção) |
| `luby-outbound-machine-v3.md` | Spec canônico da visão V3 (ADRs, roadmap) |

---

## 🧩 Onde mora cada feature

Duas convenções convivem. As pastas **`fase*`** são cronológicas (o que subiu quando) e são **arquivo
histórico**; as pastas **por feature** são a regra going-forward — plano (`spec/`) e código na mesma pasta.

| Feature / assunto | Arquivos |
|---|---|
| **Rotina de Engajamento LinkedIn** (`ob_eng_*`, curtir/reagir) | **`engajamento/`** — `tasks/prd-engajamento-linkedin/` (PRD, techspec, 10 tarefas, reviews, QA, bugs), `001`–`016`, `edge-functions/ob-eng-scan-posts/`, `GO-LIVE.md`, `CLAUDE.md`, `README.md` (registro vivo dos contratos) |
| **Visitar, curtir e comentar como passos da cadência** (`ob_li_*`, RF-18+) | **`engajamento/tasks/prd-comentarios-linkedin/`** — PRD, `techspec.md`, `tasks.md` + `1..10_task.md`. **Em construção:** 1.0 (prova de premissa na Unipile), 2.0 (esquema, tetos e funções base), 3.0 (opt-out com dono único) prontas; 4.0 (edge `ob-li-engage` + prompts do comentário) feita e revisada, recalibrada com as decisões da Karime (decisões 7–9) e **fechada em 21/09 com a revisão humana dos textos: o acréscimo leve que sobrou foi aceito e será medido na piloto (decisão 13), com o limite de gramática registrado**; migrations `017`–`019` e `021`–`028` aplicadas (a `020` é só suíte). Edge **`edge-functions/ob-li-engage/`** publicada (v6): os atos só saem pelo `ob_li_engage_step`, com a chave ligada; a ação `watch` (só leitura) sai pelo cron `ob_li_comment_watch`, **que não olha a chave**. **Nada liga até a piloto da 10.0** — `ob_campaigns.li_engagement_steps` está `false` em toda campanha. **5.0 concluída (17/09):** `026` (`ob_li_engage_step`, v2 do review), **`027_ob_tick_ramo_engajamento.sql` — agora o último patch do `ob_tick`** (o próximo patch parte dele) — e `028` (`ob_campaign_health`) aplicadas; as duas decisões que ficaram para antes da 8.0 foram tomadas em 21/09 — **preparo sem prazo e sem alerta virou a condição 18 do detector (decisão 10a) e a cota gasta em devolução fica como está, a medir na piloto (decisão 11)**. **6.0 concluída (17/09):** `029` (escritor v4 e `ob_li_comment_watch`, v2 do review) e `030` (cron) aplicadas, com o opt-out encerrando o acompanhamento (decisão 12). **7.0 (17/09):** `031` (`ob_li_engagement_status`) aplicada, com as chaves e as fórmulas em contrato (#158–#162); a ação `preview` foi publicada na **v7** (21/09) pela CLI do Supabase (#162), publicado = snapshot conferido byte a byte. **8.0 concluída (21/09):** detector de alertas de 14 para **18 condições** (`032` + `033` do review). **9.0 concluída (21/09):** plugin **0.5.0** — `criar-campanha-outbound` monta os três toques e exige o resumo do RF-42 antes do "sim", `status-campanha-outbound` os mostra junto de convite e mensagem (com a lista de remoção manual), e o contrato mora nas referências da base. ⚠️ **Fica numa branch sem merge em `main`** (`feat/passos-engajamento-plugin-0.5.0`): publicar é o gesto que deixa o time criar campanha com comentário em qualquer conta, e isso só acontece depois da piloto da 10.0 |
| **Enriquecimento via Apollo** (`ob-enrich-leads`) | `enriquecimento/` + `PLANO-ob-enrich-leads.md` |
| Canal e-mail (`ob_*`, Resend + IMAP) | `fase1/` · `fase2/` · `../ARQUITETURA-v3-outbound-email.md` |
| Canal LinkedIn (`li_*`, Unipile) + merge no `ob_*` | `fase2/` · `../ARQUITETURA-v2-unipile-canal-linkedin.md` · `../PLANO-FASE2-merge-linkedin.md` |
| Alertas de saúde do motor (`ob_engine_alerts`, Discord) | `fase2/ob_engine_alerts.sql` · `fase2/ob-engine-alert.index.ts` · `fase2/ALERTAS-MOTOR-RUNBOOK.md` · **detector vivo em `motor/ob_engine_alerts_campanha_parada.sql`** (**18 condições** desde 21/09, um `union all` só; md5 do corpo `b8a9f22c…`). ⚠️ `engajamento/012_ob_eng_alerts.sql` (13) e `fase2/ob_engine_alerts.sql` (9) são **históricos — não reaplique** |
| IA de copy do e-mail | `fase2d/` + `fase2d/HANDOFF-2d.md` |
| Lista de bloqueio de empresas (`block_company`) | `fase2/` (6 migrations) + `../../plugins/tarefas/bloqueio-empresas/` (as 18 tarefas) |
| **Como especificar e construir uma feature nova** | **`engajamento/create_*.md` e `engajamento/execute_*.md`** — PRD → techspec → tarefas → execução → review → QA → bugfix. Genéricos; `engajamento/` é o modelo a copiar |

---

## Migrations aplicadas (no nearsmart), por fase
**Fase 1 — e-mail** (`fase1/`): `ob_fase1_001_email_channel` · `_002_unified_sequence` · `_003_helpers` · `_003b_next_step_flat_chain` · `_004_ob_tick` · `_005_security` · `_005b_advisor_fixes` · `_006_reply_mailboxes` · `_007_reply_mailbox_cursor` · `_008_sender_default_paused`.

**Fase 2 — merge LinkedIn** (`fase2/`): `ob_fase2_001_li_outbox_bridge` (ponte `li_outbox.ob_enrollment_id`) · `_002_li_tick_dualtick` (li_tick vira legado-only) · `_003_li_helpers` (`ob_li_budget`/`ob_li_in_window`) · `_004_ob_tick_linkedin` (ramos LinkedIn no `ob_tick`) · `_005_ob_tick_body_obids` · `_006_messages_received_ob_aware` (inbox unificado).

**Fase 2d — IA de copy do e-mail** (`fase2d/`): `ob_fase2d_001_email_outbox_ai_copy` (`email_outbox` += `prompt_version`, `template_id` nullable, status `awaiting_copy`) · `ob_fase2d_002_ob_tick_email_ai_branch` (ramo e-mail AI de 2 fases no `ob_tick`).

**Go-live da Talent Pool** (`fase2/`, 07–14/07): `ob_campaign_senders_linkedin_fk` · `ob_load_from_people_and_offer_status_sync` (loader + sync do `offer_status`) · `ob_enrollments_status_expired` · `ob_tick_first_degree_skip_and_invite_timeout` (1º grau pula a cordial + timeout 30d c/ withdraw) · **`ob_stop_on_reply_step_aware`** (resposta à cordial não interrompe → a oferta ainda vai) · **`ob_load_campaign_active_and_weighted_pool`** (pool exige `li_senders.active` + round-robin **ponderado** por `weekly_invite_cap`) · `offer_candidates_cv_url_propagate_trigger` (trigger que propaga a URL do CV — **é da campanha, mora no repo `talent-pool`**). As demais estão salvas em `fase2/*.sql`.

**Robustez p/ envio em massa** (`fase2/`, 24/07 — "o motor aguenta 2.000/dia?"): `ob_email_reserve_with_reason` + `ob_tick_defer_minutes_not_days` (falha de intervalo adia MINUTOS, não 24h) · **token bucket** (`email_senders_token_bucket` + `ob_email_reserve_token_bucket` + `ob_tick_defer_by_token_clock` — capacidade por TEMPO, não por execução do cron) · **tick por canal** (`ob_tick_por_canal_v2` — habilita `ob_tick_email`/`ob_tick_linkedin` separados, aposentando o `ob_tp_tick`) · **descadastro One-Click** (`ob_unsubscribe_by_enrollment` + `ob_unsubscribe_respeita_taxonomia_supressao`) · **detecção de resposta consertada** (`ob_match_reply_enrollment` + `email_outbox_provider_message_id` + `ob_match_reply_by_message_id_parte_local` — o SES reescreve o Message-ID; casa pelo `provider_message_id` real) · **webhook de recebimento** (`ob_inbound_domains_webhook_registry`) · `email_senders_signature_title` · `ob_tick_fair_queuing` (round-robin entre campanhas — antes a campanha grande levava 100/100). Teste de carga: **2.000 enrollments em 1,2s**.

**Itens de motor (tier-a, risco/bug)** (`fase2/`, 27/07): `ob_tick_paused_sender_guard` (sender desativado com fila não vira órfão silencioso — status `paused_sender` + auto-resume) · `ob_li_reconcile_accepts` (fallback de aceite 2e via edge `unipile-accept-reconcile` — a 1ª rodada achou 5 aceites reais perdidos) · `ob_li_token_bucket` (ritmo do LinkedIn por tempo, desacoplado do cron) · `ob_metrics_health_views` (`ob_campaign_metrics`/`ob_campaign_health`/`ob_sender_health` — substituem a `ob_campaign_funnel` bugada) · `li_webhook_raw_to_outbound_events` + `li_webhook_ingest_epoch_ts_fix` (feed do `outbound_events` no NOSSO lado; o n8n Unipile/Resend foi retirado).

**Ritmo derivado do LIMITE DIÁRIO** (`fase2/`, 27/08 — `email_sender_pace_from_daily_limit.sql` / migration `ob_email_pace_from_daily_limit`): o backfill do token bucket (24/07) preservou o ritmo de então (`refill = 60/min_interval_min`) e **ninguém amarrou o refill ao `daily_limit`** — os dois viraram campos independentes que discordavam. Sintoma: **10 caixas com `daily_limit=200` entregavam 54/dia** (6/h × janela de 9h); soma dos limites 3.035/dia contra teto REAL de 1.480/dia. Editar o limite diário não produzia efeito nenhum enquanto ele fosse maior que `refill × horas`. Agora **`daily_limit` é a única entrada**: `trg_email_senders_pace` (BEFORE INSERT/UPDATE OF `daily_limit`) deriva `send_refill_per_hour = daily_limit / horas_da_janela`, `send_tokens_max` (folga 1..5) e `min_interval_min`. ⚠️ **A janela não é da caixa, é da CAMPANHA** (`ob_campaigns.start_hour/end_hour`) — a caixa adota a **mais larga** entre as campanhas não arquivadas dela (fallback 9h), e `trg_ob_campaigns_pace` reajusta as caixas quando o horário da campanha muda (senão o descolamento voltava pela outra ponta). Ferramentas: **`ob_email_pace_recalc(p_dry_run)`** (confere/repara em massa) e a view **`ob_email_capacity`** (`limite_e_ficcao=true` ⇒ limite cadastrado maior do que a caixa entrega). `min_interval_min` continua **legado** (só `ob_email_sender_available`/`ob_email_try_reserve`, órfãs, o leem) mas passa a ser mantido honesto. **Ativação CONGELOU o volume**: `daily_limit := teto efetivo atual` em 17 caixas (200/80/55 → 54; 2 caixas de janela 10h → 60) + `ob_email_pace_recalc(false)` em 23 caixas (25 → 2,78/h, 50 → 5,56/h — mesmo total diário, só distribuído na janela inteira em vez de queimar em 4h). Envio segue em **~1.480/dia**; subir para 2.000 virou uma edição consciente de `daily_limit`. Testes com ROLLBACK: limite 90 → 10/h + folga 2 + 6min ✅ · limite 25 → 2,78/h ✅ · janela 9h→12h nas 15 caixas da campanha → refill 6,00→4,50/h, total diário intacto ✅.

**Lista de bloqueio de empresas** (`fase2/`, 27–28/08 — a Luby tinha **54 empresas em `block_company`** que não devem ser prospectadas, a função `is_blocked()` existia e **nenhuma parte do motor a chamava**; na prática uma lista com pessoas de um cliente ativo entrava numa campanha e recebia cold e-mail normalmente). **8 migrações aplicadas**, todas espelhadas em `fase2/`: `block_company_rastro_motivo` (colunas `atualizado_por`/`nota` + `motivo` fechado em **6 valores** — `cliente`, `empresa do grupo`, `parceiro`, `concorrente`, `ex-cliente`, `opt-out`; `null` = "não informado", 3 linhas hoje) · `ob_import_staging_block_decision` (colunas `block_decision`/`block_company_id`/`block_match`, **nullable e sem default de propósito** — a edge `ob-ingest-leads` faz `insert` sem conhecê-las e **não foi republicada**) · `ob_block_check_job` (o cruzamento do lote) · `ob_block_apply_decision` (grava a decisão, marca lead no caso "nunca contatar") · `ob_import_enroll_block_decision` (**uma linha** no `where` do `ob_import_enroll`: quem tem `block_decision` em `excluir_campanha`/`nunca_contatar` não é matriculado; **assinatura congelada**, a edge chama por parâmetro nomeado e lê `load_result`) · `ob_block_scan_enrollments` (varredura) · `ob_block_stop_enrollments` (para, por campanha escolhida) · `ob_block_undo_e_reactivate` (desfaz + reativa; o espelho é `ob_block_undo.sql`, o único cujo nome de arquivo difere do da migração).
> ⚠️ **O `ob_tick` NÃO consulta a lista de bloqueio — não há checagem no envio.** A conferência acontece em **dois** momentos: na **entrada de leads** (skills `criar-campanha-outbound` Fase 5a e `adicionar-leads-campanha` passo 4a, entre o `process` e o `confirm`) e ao **bloquear uma empresa** (a varredura). **Quem já estava matriculado antes de a empresa ser bloqueada continua recebendo** até alguém rodar a varredura. Fechar isso exigiria mexer no `ob_tick` — ficou de fora deste ciclo, de propósito. Não descreva o motor como "protegido no envio".
> ⚠️ **Gotcha que custa caro: nunca use a coluna gerada `block_company.name_norm`.** Ela é `CASE WHEN norm_domain(domain) IS NULL THEN norm_name(company_name) ELSE NULL END` ⇒ fica **`NULL` sempre que a empresa tem domínio (52 das 54 linhas)**. Quem casar por `name_norm` faz o nível "provável" **nunca** casar e devolve zero **parecendo** que ninguém está bloqueado. Todas as RPCs novas usam `norm_name(b.company_name)` **calculado na hora**. ⚠️ **A `is_blocked(text,text)` antiga tem exatamente esse defeito** — acerta o casamento por domínio e erra o por nome em silêncio. Continua sem nenhum chamador; não a use como atalho.
> ⚠️ **O trigger `trg_clients_sync_block` NÃO preenche `atualizado_por`** (descoberto no teste E2E de 28/08): quem cadastra pelo caminho `clients` tem que carimbar o dono num `update` logo depois, senão a empresa entra na lista **sem dono** — o problema que o rastro veio resolver. O ramo de `UPDATE` do trigger também **não mexe em `blocked`** ⇒ `clients.is_active=false` **não desbloqueia**.

| RPC (assinatura conferida no banco) | Escreve? | O que faz |
|---|---|---|
| `ob_block_check_job(p_job_id uuid)` | ✍️ só carimba o **staging** | Cruza o lote com a lista; devolve **agregado por empresa** (`match` `dominio`\|`nome`). Idempotente. Job inexistente = **exceção**, não zero. |
| `ob_block_apply_decision(p_job_id uuid, p_block_id uuid, p_decisao text)` | ✍️ **staging + `ob_leads`** | `excluir_campanha`\|`nunca_contatar`\|`ignorar`. Só o 2º marca `do_not_contact` + marcador `_dnc_origem`/`_dnc_block_id`. **Nunca adota `do_not_contact` de terceiro** (opt-out não pode ser liberado depois). Escopo preso ao `job_id`. |
| `ob_block_scan_enrollments(p_block_id uuid)` | — **só leitura** | Quem da empresa já está matriculado, por campanha, com `ja_receberam`. ⚠️ `total_pessoas` é **distinct**: somar a coluna "pessoas" relata gente demais. |
| `ob_block_stop_enrollments(p_block_id uuid, p_campaign_ids uuid[], p_por text)` | ✍️ **`ob_enrollments`** | Para **só** nas campanhas passadas. Array vazio/nulo = **exceção** ("vazio" nunca significa "todas"). `p_por` obrigatório. Marca `error_reason='bloqueio:<id>'` (a chave de reversão) e **preserva `next_run_at`**. Não toca em `ob_leads`. |
| `ob_block_undo(p_block_id uuid)` | ✍️ **`ob_leads`** | Libera **só** quem carrega `_dnc_origem='block_company'` **E** `_dnc_block_id=<este>` — filtro duplo, para nunca liberar quem pediu opt-out. **Lista** as matrículas paradas e **não reativa nada**. |
| `ob_block_reactivate_enrollments(p_block_id uuid, p_campaign_ids uuid[], p_por text)` | ✍️ **`ob_enrollments`** | Reativa só o que **este** bloqueio parou, só nas campanhas escolhidas. ⚠️ **Duas perdas deliberadas:** volta como `active` (waiting/paused_sender **não** é restaurado) e `next_run_at=now()` (o agendamento se perde) ⇒ campanha no ar dispara no próximo ciclo. |

Todas são `security definer` **com** `set search_path to 'public'`, sem SQL dinâmico, e **sem `execute` para `anon`** (só `service_role`/`authenticated`). Todas as que varrem matrícula **excluem a Talent Pool no próprio `where`**. **Nenhuma edge function foi criada ou republicada neste ciclo.**
> 📌 **Verificado E2E contra produção em 28/08** (campanha de teste `paused` e sem remetente, 5 contatos fictícios, tudo apagado depois): o cruzamento acusou **2 empresas** — uma por `dominio` e uma por `nome` —, `enrolled` caiu de 5 (preview) para **2**, os marcadores ficaram só em "nunca contatar", a parada gravou o `error_reason` exato, e um lead de opt-out **sem** marcador **sobreviveu ao undo**. **Zero mensagens enviadas.**
> 🕰️ A primeira tentativa (27/08, 19:27) aplicou M1/M2/M3 em 3 migrações grandes e foi **revertida** 6 min depois (`revert_bloqueio_empresas_m1_m2_m3`); refeita em 8 migrações pequenas, cada uma com rollback próprio. O ledger guarda as duas.

Superfície de time: plugin **`outbound-campaigns` v0.3.0** — skill `bloqueio-empresas` + comando `/bloqueio` (adicionar · remover · consultar), e o reference `motor-outbound-base/references/bloqueio-empresas.md` como **fonte única** da regra. ⚠️ O gerador offline `plugins/outbound-campaigns/scripts/csv_to_ob_leads.py` **não confere bloqueio** (avisa isso na própria saída — `--help`, relatório e topo do `.sql`).

**Envio de e-mail em LOTE / Resend Batch API** (`fase2/`, 16/08 — destrava 2.000/dia; o teto era o limite de **10 req/s por conta** do Resend, não as caixas): `ob_batch_send_foundation` (flag opt-in **`ob_campaigns.batch_send`** + novo status **`email_outbox.status='batching'`** + índice parcial + RPC `ob_batch_drain_candidates`) · **`ob_tick_batch_send_handoff`** (patch ancorado no `ob_tick`: campanha flagada **reserva o token normalmente** mas **não faz o push per-send** — a linha vai p/ `batching` e o drainer colapsa até 100 num request. ⚠️ **Patcha os DOIS caminhos de e-mail** — o de IA *e* o de TEMPLATE, que é onde a campanha ao vivo realmente envia) · `ob_drain_email_cron_and_batch_stuck_alert` (cron `ob_drain_email` + alerta `batch_stuck`). Edge: **`email-push-batch` v2**. Canário E2E aprovado e com teardown: `fase2/p3_batch_canary.sql`. **Pacing, cap diário e fair queuing ficam IDÊNTICOS** — o lote só colapsa o HTTP. `batching` **nunca** vira retry no tick (evita envio duplo correndo com o drainer); a rede de proteção é o alerta.
> 🟢 **EM PRODUÇÃO desde 19/08/2026, 14:58 UTC** — `batch_send=true` na **Teste Wagner Signals** (`2dbfd847-b4a2-490c-a615-2eafa7a4c9ef`), a única campanha de e-mail com volume (~615/dia). **Canário em produção aprovado** às 15:06→15:13 UTC pelo caminho **TEMPLATE**: 15 linhas nasceram em `batching`, o drainer colapsou as 15 numa **única** request (`{"ok":true,"mode":"batch","sent":15,"orphan":0,"lost":0,"invalid_count":0}`), **15 `resend_email_id` distintos** (zero duplicado), 15/15 entregues, zero falha, zero linha presa, `batch_stuck` nunca abriu.
> ⚠️ **Custo do modo lote = LATÊNCIA:** o drainer roda de 10 em 10 min ⇒ **até ~10 min** entre a linha nascer e o e-mail sair (medido: 7 min). Irrelevante em cold outreach, mas não prometa envio imediato em campanha flagada. Teto de vazão: 6 drains/h × 100 = **600/h**.
> ⚠️ **De 16 a 19/08 o recurso ficou INERTE** — 375 execuções do cron no vazio, porque nenhuma campanha tinha a flag. Lição: recurso construído + canário sintético + flag desligada = dívida silenciosa; validar em produção num dia calmo, não no dia do empurrão de volume.
> ✅ **O lote TAMBÉM matou o 429 do warm-up** (diagnosticado 19/08, depois de ligar): o `resend_down` recorrente (19/08, 14/08, 13/08, 12/08, 07/08) não era culpa do `warmup-send` — era **colisão**. Às 14:01:58 o **pg_net despachou 17 `net.http_post` num único segundo** (os `email-push` que o tick das 14:00 enfileirou, 1 request por e-mail) e o tick do warm-up caiu em cima, levando 8 × 429 em 753 ms. ⚠️ **O escalonamento dos crons não protege**: ele separa o *enfileiramento*, não o *envio* — o pg_net esvazia a fila em rajada, aqui ~2 min depois do tick. Medido ~2 h antes × ~2 h depois da flag: segundos acima de 10 req/s **11 → 1**, média 4,61 → 2,02 chamadas/s, falhas de warm-up **8 → 0 em 18 ticks**.
> ✅ **`warmup-send` v4 (19/08)** — fecha o que faltava, independente da colisão: o v3 fazia `catch → loga failed → SEGUE` (os 8 e-mails do incidente foram **perdidos de vez**, e warm-up perdido é rampa de reputação perdida). O v4 traz **retry com backoff** (3 tentativas, 500/1500 ms) só em falha **transitória** (429/5xx/rede) — **permanente** (domínio não verificado, endereço inválido) falha na hora sem queimar retry —, **pacing próprio** de 150 ms entre envios (~6,6 req/s, folga sob os 10/s da conta) e **orçamento de run** de 110 s com o resto devolvido como `skipped_run_budget` em vez de estourar os 150 s da plataforma. Smoke E2E: gate 401/405/401 ✅ · `sent:2, failed:0, retried:0, attempts:1` ✅ · caminho permanente `kind:"permanent", attempts:1` com teardown da linha de teste ✅. O `error` do log mantém a mensagem original **primeiro** (é o `ex:` do Discord) e o diagnóstico `[kind, Nx]` no fim. Ver a memória `[[warmup-429-resend]]`.

**Visitar, curtir e comentar como passos da cadência — esquema base** (`engajamento/`, 16/09, tarefa 2.0 de `prd-comentarios-linkedin`): `ob_li_engagements_schema_v1` (espelho `017_ob_li_engagements_schema.sql` — o ledger **`ob_li_engagements`**, 4 vagas e 14 CHECKs, o cache de triagem `ob_li_post_screenings` e a reserva `li_sender_engagement_usage`) · `ob_li_tetos_e_chave_v1` (`018_…` — **altera duas tabelas vivas**: `li_senders` += `daily_visit_cap` 30 / `daily_step_like_cap` 15 / `daily_comment_cap` 8, e `ob_campaigns` += **`li_engagement_steps`** com o trigger `trg_ob_campaigns_li_engagement_key`) · `ob_li_engagement_funcoes_v1` (`019_…` — `ob_li_reserve_engagement` e `ob_li_record_engagement`) · `ob_li_campaign_key_guard_espelho_do_snapshot` (só comentários: o corpo aplicado tinha divergido do arquivo) · **`ob_li_review_2_0`** (as correções do review — ver abaixo). Suítes: `017` **56/56**, `019` **50/50**, `020` (blindagem de catálogo `ob_li_*`) **10/10**.
> 🔴 **O review achou um furo real no RF-27, e ele era do escritor, não do índice:** `action`, `unipile_account_id` e `post_id` estão no **predicado** das vagas, e `ob_li_record_engagement` deixava o patch trocar qualquer um dos três. Um comentário `queued` em (conta, post) que virasse `like` **saía do índice único sem ninguém apagar nada**, e um segundo comentário no mesmo post entrava. Agora os três são imutáveis depois de definidos (conta e post podem ser definidos a partir de `null`, que é o que a reserva faz), e para **comentário** `discarded`/`skipped` só valem **antes** da reserva — depois dela, quem não sabe se o POST saiu termina em `uncertain`, que queima a vaga. **Lição: um índice único parcial só vale enquanto ninguém puder editar o predicado dele.**
> 🔒 **TUDO INERTE.** Nada no motor chama as peças novas: o ramo do `ob_tick` é da 5.0 e a edge `ob-li-engage` é da 4.0. `ob_tick(true,50,false)` deu **contadores idênticos** antes e depois das migrations, e a chave nasce `false` em toda campanha — inclusive nas que estão no ar. É isso que garante "0 passos novos em campanha anterior à feature".
> ⚠️ **As quatro vagas do ledger são índices únicos PARCIAIS, não constraints** — quem for conferir procura em `pg_indexes`, não em `pg_constraint`. A do **comentário inclui `uncertain` e `failed`**: a vaga queima na primeira tentativa, de propósito, porque não existe rota de apagar comentário nesta instância. Os CHECKs `acted_account`/`acted_post` existem só para sustentar isso: `NULL` não colide com `NULL`, então uma linha já disparada sem conta ou sem `post_id` escaparia do índice em silêncio.
> ⚠️ **Espaçamento por ação** (contrato #127, decidido com a Karime): visita 3 min, curtida 5 min, comentário 15 min. O teto limita o **volume**; o espaçamento limita o **ritmo** — sem ele os 8 comentários do dia sairiam em 24 minutos. **Teto zero é a parada de emergência por conta** e devolve `cap`, nunca `spacing`.

**Visitar, curtir e comentar como passos da cadência — opt-out com dono único** (`engajamento/`, 16/09, tarefa 3.0 de `prd-comentarios-linkedin`): `ob_lead_opt_out_v1` (espelho `021_ob_lead_opt_out.sql` — **`ob_lead_opt_out(uuid[])`**, dono único de "pediu para parar", com as quatro fontes do contrato #35 e sem prioridade de motivo) · **`ob_eng_lead_suppression_opt_out_v1`** (`022_…` — a supressão da **rotina do v1, que está no ar**, passa a chamar o dono; só o predicado de opt-out mudou, com guarda e prova por md5 dentro da própria migration). Suítes: `021` **33/33**, `022` **14/14**, `020` ampliada **11/11**, `019` **50/50**; regressão do v1 do arquivo: `008` 72/72, `009` 83/83, `010` 12/12, `011` 98/98, `012` 60/60, `013` 31/31, `014` 45/45, `016` 10/10 — `015` **não executável** (não rodada: exige conta BR ativa, e as 3 estão inativas).
> 🔧 **Janela de manutenção 1:** as rotinas `Engagement Networking - Rodrigo - Set/26` e `- Tiago - Set/26` ficaram **pausadas das 12:46:19 às 13:05:12 UTC**, com autorização da Karime (dentro da janela comercial das contas, por decisão dela). Religadas com o mesmo resumo (368 e 370 pessoas, teto 80, fim em 02/10); **nenhuma reação saiu durante a pausa**.
> ✅ **Resultado idêntico para todo lead:** a `022` compara o corpo novo com uma cópia congelada do corpo de antes, **linha a linha e num statement só**, nos 744 leads das rotinas e nos **25.483 leads reais de `ob_leads`** (140 suprimidos) — diferença zero. O hash da supressão sobre todos os leads foi o mesmo antes (12:35) e depois (12:47) do patch.
> ⚠️ **Por que o passo não usa o motivo da supressão:** lá o bloqueio vem antes do opt-out (#41), e bloqueio não barra passo (RF-32). **Um lead real** hoje tem opt-out escondido atrás de `empresa_bloqueada`: o dono devolve 34 opt-outs, o motivo único mostra 33.

**Visitar, curtir e comentar como passos da cadência — edge e prompts** (`engajamento/`, 16/09, tarefa 4.0 de `prd-comentarios-linkedin`): `ob_li_engage_adiamento_v1` + `_v1_carimbos` (espelho `024_ob_li_engage_adiamento.sql` — **`ob_li_lock_engagement_day(conta, ação)`**, a trava do dia, **segunda escritora** de `li_sender_engagement_usage`, e o `ob_li_record_engagement` **v2**: evento `li_engage_deferred` + trava na mesma transação quando o `requeue` leva `adiamento`, transição `reconcile_miss` e carimbos do reconcile) · `ob_li_eng_comment_prompts_v1` + `_v2` + `_v3` + `_v4` + `_v5` + **`_v5b`** (espelho `023_eng_comment_prompts.sql` — `eng-screen-comment-v1`, `eng-write-comment-v1`, `eng-judge-comment-v1`; a v2 calibra a triagem depois da 1ª rodada; v3–v5b são a calibração pedida pela Karime contra repetição e afirmação fora do post, e na v5 o juiz lista `afirmacoes_fora_da_publicacao` antes de decidir). Do review: **`ob_li_screenings_family_class_v1`** (`025_…` — CHECK no cache: tema sensível é sempre duro). Edge **`ob-li-engage` v4** (v3: a curtida da cadência roda também a triagem de comentário, decisão 7; v4: lista do juiz preenchida reprova). Suítes: Node **136/136** (40/40 mutantes, `ob-li-engage.mutantes.mjs`), `024` **52/52**, `023` **22/22**, `020` **12/12**, `019` **50/50**. Avaliação dos prompts contra os modelos reais (`ob-li-engage.prompt-eval.json`): todas as metas **automáticas** nas cinco rodadas; na rodada 5 a leitura do review ainda acha acréscimo leve em 6 dos 24 textos publicáveis (eram 16 de 32) — **os 6 foram revisados pela Karime em 21/09 contra a publicação de origem e o nível foi ACEITO, para ser medido na piloto (decisão 13)**, com dois registros: o padrão a vigiar (2 dos 6 são a mesma fórmula de permanência sobre o mesmo post) e o limite de que **o validador não confere gramática**, então a rede é a prévia do RF-42. A `ob-eng-scan-posts` **não** foi republicada para o `$&` (decisão 9).
> 🔒 **Continua tudo inerte.** A edge está publicada, mas nada a chama; a chave segue `false` em toda campanha. A `unipile-push` (v31) e a `ob-eng-scan-posts` (v7) **não** foram republicadas, e o `eng-screen-post-v1` da curtida está intacto (RF-34).
> ⚠️ **Falhou × adia:** erro do **post** vira `failed`; erro da **conta** (indisponível, 429, 401/403, 4xx de `type` desconhecido) vira `requeue` + trava do dia + evento `li_engage_deferred` — a 8.0 conta os de conta **recusou** (`conta_recusou=true`), nunca os de conta **indisponível** (#93); só o que **pode ter saído** vira `uncertain`. A trava nunca zera `daily_*_cap`: ela enche o `reserved_count` do dia.
> ⚠️ **A sonda `ob-li-engage-probe` foi recriada para as rodadas 3–5 e voltou a ser lápide (v3, responde 410)** — o MCP não apaga edge. **Apagar de novo pelo painel.**
> 🔒 **LGPD:** nem o texto do post nem o que o modelo escreve sobre ele (motivo, resumo) são gravados; o cache guarda só a decisão.

**Visitar, curtir e comentar como passos da cadência — passo na cadência** (`engajamento/`, 16–17/09, tarefa 5.0 de `prd-comentarios-linkedin`): `ob_li_engage_step_v1` + **`_v2_review`** (espelho `026_ob_li_engage_step.sql`, o estado final — **`ob_li_engage_step`**, a máquina de estados do passo, e os calendários da conta `ob_li_next_window_open` / `ob_li_business_days_after`; a v2 faz a visita `failed` encerrar o passo e trava em `NOWAIT`) · **`ob_tick_ramo_engajamento_v1`** (`027_…`, 17/09 01:22 UTC — **o último patch do `ob_tick`**: o ramo que pulava visita, curtida e comentário com `linkedin_step_deferred` continua pulando com a chave desligada; com a chave ligada roda o prelúdio de LinkedIn e delega à função. Guarda por âncora que aborta e prova dentro da migration: recortar o ramo novo devolve o md5 **bruto** de antes, `a81f149a…` → `c2445bab…`) · `ob_campaign_health_engajamento_v1` (`028_…` — `last_dispatch_at` conta também `li_profile_visited`, `li_post_liked` e `li_post_commented`; igual linha a linha para as 32 campanhas). Suítes do arquivo, depois do review: `026` **51/51** (11/11 mutantes), `027` **25/25** (`ob_tick` real numa transação desfeita), paridade do dry-run **7/7**, `028` **9/9**, `019` **50/50**, `024` **53/53**, `020` **13/13** e `motor/ob_engine_alerts_campanha_parada` **14/14**; edge Node **137/137**. Contratos #143–#150 em `engajamento/README.md`.

> 🔒 **Produção idêntica:** a chave segue `false` nas 32 campanhas e nenhuma sequência tem passo de engajamento (RF-44). Os dry-runs de e-mail, LinkedIn e todos os canais deram os mesmos contadores antes e depois do patch, e os crons `ob_tick_linkedin`/`ob_tick_email` rodaram sem erro com o corpo novo. Nenhum horário de cron, lote ou balde mudou.

> ⚠️ **O `li_outbox` criado por um passo de engajamento leva o idioma da primeira mensagem ou InMail da sequência** (#147): a `gen-li-copy` escreve pelo `li_outbox.language`, não pelo passo. O ramo de convite mantém a regra antiga, então um convite sem `language` antes de uma mensagem pt-BR, numa conta `us`, ainda gera a mensagem em inglês.

> ⚠️ **Classificador de segurança:** a aplicação da `027` (função de produção que os crons usam) foi negada duas vezes pelo classificador do Claude Code, inclusive depois do "sim"; nada foi contornado e ela só entrou com a sessão fora do modo automático.

**Visitar, curtir e comentar como passos da cadência — alertas do motor** (`engajamento/`, 21/09, tarefa 8.0 de `prd-comentarios-linkedin`): **`ob_engine_alerts_li_engage_18_condicoes`** (espelho `engajamento/032_ob_engine_alerts_li_engage.sql`, e o **detector vivo** passa a ser `motor/ob_engine_alerts_campanha_parada.sql` com **18 condições**, md5 do corpo `b1671827…` → `b8a9f22c…`). Quatro condições novas, todas por conta (15-17) ou por campanha (18), todas agregando para não estourar o `ob_alert_state` (#89): **`li_engage_error`** (≥30% de falha com ≥5 tentativas em 2 h, `noop` fora do numerador **e** do denominador (#93), adiamento com `conta_recusou` dentro (#137), e 4xx de `type` desconhecido abrindo na **1ª ocorrência** com status/`type`/corpo no embed — decisões 4, 5 e 6), **`li_comment_uncertain`** (comentário sem reconciliar há >1 h, ancorado em `payload.incerto_desde` e **nunca** em `updated_at`, que o `reconcile_miss` reescreve a cada busca), **`li_comment_watch`** (o buraco m7 do review da 6.0: quatro sinais, sendo "3+ despachos com ZERO leitura provada" o único que pega o 502, porque `watch_dispatched` avança a agenda no disparo, #151) e **`li_engage_sem_progresso`** (decisão 10a: matrícula em passo de curtir/comentar **sem nenhuma linha no ledger** há >3 h com a janela da conta aberta — o `prepare` em no-op não gravava nada e a campanha parava em silêncio, #150). **Patch âncora-aborta:** a migration lê o corpo vivo, confere o md5 e anexa os ramos, então as 14 anteriores ficam byte a byte iguais **por construção**; a prova reversa (recortar 15-18 e devolver o `;`) volta ao md5 de antes. Suítes **do arquivo**: `032` **45/45** (md5 do corpo executado conferido: `de420a94…`, 31.478 bytes), `motor/ob_engine_alerts_campanha_parada` **14/14**, `012` **60/60**, `016` **10/10**, `014` **45/45**. Janela de manutenção 15:07–15:21 UTC, autorizada pela Karime, com as duas rotinas religadas com o mesmo resumo. Contratos #163–#168 em `engajamento/README.md`.
> 🔒 **Inerte:** com a chave `li_engagement_steps` desligada nas 32 campanhas e o ledger vazio, nenhuma das 4 abre. O cron 38 rodou às 15:15 já com as 18 condições e devolveu **o mesmo conjunto de alertas abertos de antes** (4 chaves, todas com `opened_at` anterior à janela) — nenhum alerta foi aberto nem recuperado pela troca.
> 🔧 **O review da 8.0 corrigiu as condições 15 e 18 no mesmo dia** (`ob_engine_alerts_li_engage_v2_review`, espelho `engajamento/033_ob_engine_alerts_li_engage_v2_review.sql`, corpo **`b8a9f22c…` → `684c0890…`** — o detector vivo agora é este). **C1:** a 18 abria no instante em que a matrícula *chegava* ao passo (depois de um `wait` de 3 dias o último evento dela já nasce velho e ainda não há linha), com 🔴 "parada há 72h" e diagnóstico errado; a âncora passou a ser o **relógio da campanha** ("há quanto tempo esta campanha não grava nada no registro"), porque a falha perseguida é sistêmica e `ob_enrollments` não guarda quando a matrícula entrou no passo. **M1:** a recusa era quase invisível — `ob_li_lock_engagement_day` põe `reserved_count = cap cheio`, então existe no máximo **1 evento de recusa por (conta, ação) por dia** e o limiar de 5 nunca era alcançado; agora **recusa abre na 1ª ocorrência**. **M2:** a taxa passou a ser **por (conta, ação)** (tetos 30/15/8 faziam a visita esconder comentário quebrado), com a chave ainda por conta (#89). A `033` **recorta** as faixas 1-14 e 16-17 do corpo vivo e reescreve só os dois ramos, com guarda de md5 na faixa 16+17 (`651633b9…`). Suíte `033` **50/50** (supersede a da `032`); aplicada fora de janela, porque só toca o detector e as 4 condições estavam inertes. ⚠️ Ressalva registrada: o texto rodado difere do arquivo em linhas de comentário (47 bytes), então esta suíte **não** tem a prova byte-a-byte da `032`.

**Visitar, curtir e comentar como passos da cadência — status e prévia** (`engajamento/`, 17/09, tarefa 7.0 de `prd-comentarios-linkedin`): **`ob_li_engagement_status_v1`** (espelho `031_ob_li_engagement_status.sql` — **`ob_li_engagement_status(p_campaign_id, p_lead_id default null)`**, `stable` e só leitura: volume por tipo de passo (registro + eventos `step_skipped`), **`comentarios_publicados`** (a lista de remoção manual do RF-41: todo comentário `done`, **sem limite**, com post, texto exato, data e a conta que COMENTOU, tirada do registro e não da conta de hoje da matrícula), `pode_ter_sido_publicado` (comentário `uncertain` ou `in_flight`), pulados por motivo, descartes por família, falhas por motivo, respostas aos comentários, cotas por conta e tipo **no dia da conta**, as duas métricas do PRD e os dados do resumo de ativação). Suítes do arquivo: `031` **37/37**, `020` **15/15**; Node **182/182** e **79/79** mutantes. Contratos #158–#162 em `engajamento/README.md`. Review aprovado com observações e tratado no mesmo dia (`_v2_review`): a lista irmã passou a incluir o comentário devolvido à fila depois de reivindicado, as duas triagens contam separadas, e a bandeira do balde de leitura virou a fórmula da reserva.
> ✅ **A edge foi publicada na v7 em 21/09, pela CLI do Supabase:** a ação **`preview`** (exemplos reais do RF-42, só leitura; a única escrita é a reserva de leitura) está no ar. O `index.ts` (136.417 bytes) **não cabe numa chamada de `deploy_edge_function`** (#162) — o caminho que funciona é `npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt`, que lê do disco. Publicado = snapshot, conferido por bytes (md5 `2ddb879d…`). Portas conferidas em produção: segredo errado **401**, campanha inexistente **404**, campanha sem passo de comentário **409** — as duas últimas com `chamadas_externas: {unipile:0, llm:0}` e zero resíduo no ledger.
> 📐 **As duas fórmulas (#159):** taxa de resposta = leads com resposta ÷ leads comentados; aproveitamento da triagem = publicações aprovadas na triagem ÷ publicações analisadas pela IA (o que o validador ou o juiz reprovam PASSOU na triagem). `pct` nulo quando não há o que dividir.

**Visitar, curtir e comentar como passos da cadência — leitura das respostas aos comentários** (`engajamento/`, 17/09, tarefa 6.0 de `prd-comentarios-linkedin`): **`ob_li_comment_watch_v1`** e **`ob_li_comment_watch_v2_review`** (espelho `029_ob_li_comment_watch.sql` — `li_market_config.discord_template_comment` semeado em `br`/`us`; `ob_li_record_engagement` **v4**: a transição `done` de comentário agenda a leitura da thread em +2 h, 6 h, 1, 2, 4, 7, 10 e 14 dias, e oito transições de acompanhamento sem mudar status — `watch_dispatched` (a última checagem volta em 1 h, até 2 vezes, até uma leitura provada), `watch_read` (leitura provada sem resposta), `watch_expired` (prazo ou opt-out), `reply_received`, `reply_claim`, `reply_unclaim`, `reply_abandoned` (aviso que não sai mais, com motivo) e `comment_gone`; e **`ob_li_comment_watch(p_batch, p_dry_run)`**, a função do cron: opt-out encerra, o lote conta só o que sai, 10 por conta, e aviso de comentário sumido ou conta inativa sai sem reler) · **`ob_li_comment_watch_cron_v1`** (`030_…` — **cron novo `ob_li_comment_watch` em `37 * * * *`**, minuto escolhido pela medição do dreno do `pg_net`, registrada no arquivo). Edge **`ob-li-engage` v6** (ação `watch`). Suítes do arquivo: `029` **47/47** (e 13/13 mutantes), `019` **50/50**, `020` **14/14**, `024` **53/53**, `027` **25/25**; Node **166/166** e **65/65** mutantes. Contratos #151–#157 em `engajamento/README.md`.
> 🔒 **Inerte na prática:** o ledger está vazio e a chave segue `false` em toda campanha; o cron roda (14:37 e 15:37 `succeeded`) e não acha comentário para ler.
> ⛔ **Opt-out para a leitura:** lead no `ob_lead_opt_out()` tem a checagem encerrada e o aviso pendente abandonado, sem ler a thread (decisão 12, #157).
> ⚠️ **Resposta a comentário NÃO é resposta da campanha:** avisa no Discord do mercado da conta (entrega única: reivindica antes do POST, desfaz só o que não saiu) e grava só `li_comment_reply_received` (ids e horário), que nenhum leitor conta. O **texto da resposta não fica em tabela nenhuma**, nem em `net._http_response`.
> 🛑 **Parada de emergência do acompanhamento:** `select cron.unschedule('ob_li_comment_watch');` (não para campanha nem apaga nada). De uma conta: `li_senders.active = false`. **O cron não olha a chave:** desligar `li_engagement_steps` depois da piloto não para a leitura nem o aviso.
> 📏 **Dreno do `pg_net` medido em 17/09:** as chamadas do `ob_tick_linkedin` chegam às edges em até ~5 s do minuto e terminam até ~12 s; as do `ob_eng_tick`, em 0,4 s. Com o `pg_net` 0.19.5 o dreno é de **segundos**, não os ~2 min registrados em 19/08 (outro momento, outra versão) — **medir de novo antes de confiar em qualquer um dos dois**.
> ⚠️ **A sonda `ob-li-engage-probe` foi recriada duas vezes (detecção real e aviso de teste, 204 em `br` e `us`, autorizado pela Karime) e voltou a lápide (v7, 410). Apagar pelo painel.**

**BUGFIX pós-piloto — o que o QA de 25/09 achou no contrato #180** (`engajamento/`, 25/09, a partir de `tasks/prd-comentarios-linkedin/qa_report.md` e `bugs.md`): **`ob_li_status_origem_pre_conferencia`** (espelho `036_ob_li_status_origem_pre_conferencia.sql`, **supersede o corpo do `031`** — `85ac35fe…` → `f56a720b…` normalizado) e **`ob_li_record_engagement_nao_acompanha_herdado`** (espelho `037_ob_li_record_engagement_herdado.sql`, `ob_li_record_engagement` **v4 → v5**, `19582e53…` → `ba5ef611…`). As duas são **patch âncora-aborta derivado do corpo vivo** (#84/#111): leem o `prosrc`, conferem o md5, trocam 3 e 2 trechos, e só aplicam se o resultado bater byte a byte com o arquivo — o resto do corpo fica idêntico **por construção**. Sem cron, sem edge, sem segredo novo; a feature seguia inerte fora da piloto (pausada).
> 🎯 **A raiz é uma só: uma linha `done` NÃO significa que aquela campanha publicou.** Quando a pré-conferência do RF-27 acha um comentário que a conta já tinha feito no post, a linha nasce `done` com `payload.achado_por` e **nada foi publicado**. O QA achou **cinco leitores** tratando essa linha como publicação; três foram corrigidos: a **taxa de resposta** (excluía nada — na piloto dava 3 quando eram 2, inflando o denominador da meta de ≥8% do PRD), a **lista de remoção do RF-41** (agora cada item traz `origem`: `campanha` | `ja_estava_no_ar`) e o **acompanhamento de 14 dias** (agendava sobre o comentário herdado; a thread já tinha sido lida 2×, e uma resposta viraria aviso no Discord dizendo "Comentário que publicamos"). O quarto leitor — o evento `li_post_commented` — **já carregava** `achado_por` no payload e não precisou mudar; o quinto era a documentação.
> ⛔ **O discriminador é `payload.achado_por`, e só ele.** A linha **não** tem `payload.posted`: esse campo só existe no corpo da resposta HTTP da edge. Quatro documentos afirmavam o contrário até 25/09 (BUG-04) — uma auditoria escrita a partir deles devolve zero linhas.
> 🔧 **A linha da piloto foi encerrada pelo ESCRITOR ÚNICO** (#16): `ob_li_record_engagement(id,'watch_expired','{"motivo":"herdado"}')`, nunca por `UPDATE`. `herdado` entrou em `c_end_motives`, o que também impede o re-despacho. `respostas.em_acompanhamento` caiu de 3 para 2.
> ⚠️ **Suítes que fixavam os corpos antigos foram repontadas** (`031`, `024`, `029` test) e as duas migrations viraram **registro histórico** com cabeçalho de SUPERADO — a lição da `032`, aplicada no dia. Node: `034` **61/61** (5 regressões novas) e `ob-li-engage` **183/183** (o caminho de texto divergente **não tinha teste nenhum** até agora, e é justamente o que reescreve o `comment_text`).
> ✅ **Edge `ob-li-engage` v8** (25/09, publicada pela CLI — 138.010 bytes, fora do `deploy_edge_function` como o #162 previa): quando a pré-conferência acha um comentário de texto divergente, `payload.texto_que_sairia` guarda o que a campanha tinha escrito e aprovado, que antes se perdia. **Publicado = snapshot byte a byte** (`da22f879…`, `cmp`/`diff` limpos). ⚠️ `comment_language` continua descrevendo o idioma do **passo**, de propósito: numa linha herdada ele pode divergir do `comment_text`, e é `origem` + `texto_que_sairia` que contam a história.
> 🚧 **Aberto:** só o **BUG-12** — `achado_por` virou o discriminador de três leitores, mas a truncagem de 2 KB do payload o descarta (ela preserva só os carimbos da função, e ele não é um). Hoje inalcançável, com guarda dupla: `clip(…, 400)` na edge e a asserção 82b da suíte Node. A correção de raiz **não** é pô-lo em `c_stamps` (isso impediria a edge de gravá-lo).

**C1 do review desse bugfix** (`engajamento/`, **01/10**): **`ob_li_status_herdado_so_pre_conferencia`** (espelho `038`, supersede o `036`) e **`ob_li_record_engagement_herdado_so_pre_conferencia`** (espelho `039`, escritor **v5 → v6**). As duas são patch âncora-aborta derivado do corpo vivo; corpos novos `5ef61363…` (status, normalizado `f41faa2f…`) e `69b2823b…` (escritor). Sem cron, sem edge, sem segredo novo, e **nenhuma linha viva mudou de classificação**.
> 🎯 **O discriminador era a PRESENÇA de `payload.achado_por`, e essa chave tem DOIS autores na edge** (contrato **#187**): `pre_conferencia` (a conta já tinha o comentário — a campanha não publicou) e **`reconcile`** (o POST **saiu**, deu timeout/5xx e a linha virou `uncertain`; a pré-conferência provada já havia dito que a conta não tinha comentário ali, então o que o reconcile acha é **o nosso**). Pela presença, a linha do `reconcile` saía da taxa de resposta pelos dois lados, era rotulada "a campanha não publicou nada" na lista de remoção do RF-41 e **nascia sem a agenda de 14 dias** — RF-39 e RF-40 deixavam de valer **em silêncio** justo no comentário de envio incerto. Agora o teste é pelo **valor**, nos três leitores; valor desconhecido = "a campanha publicou".
> ⚠️ **Dois registros corrigidos no mesmo passe:** (M2) `herdado` em `c_end_motives` **não** impede o re-despacho pela guarda do `watch_dispatched` (ela nem lê a lista) — quem impede é `next_watch_at = null`; e (M1) `volume.comentario.concluidos` **continua** contando a linha herdada de propósito (o passo terminou), com a skill de status obrigada a escrever a diferença na mesma linha.
> 🧪 **Testes:** Node `ob-li-engage` **183/183** (a asserção 97 passou a fixar `achado_por` e captura o cenário `comment_reconcile_achou_o_nosso`), **81/81 mutantes** (+2 para o caminho da v8), `034` Node **62/62** (+1 para o M1). As suítes de banco `024` (+1 cenário, 54), `029` e `031` (+1 asserção, **39**) estão repontadas para os md5 novos e **pendentes de rodada**.

**Análise de perfil do prospect** (`fase2/`, 12/08 — feature OPCIONAL LinkedIn, default OFF): `profile_insights_foundation` (tabela `ob_profile_insights` — cache 30d, chave `provider_id` + **read bucket** `li_senders.read_*` + `ob_li_reserve_read` + flag governança `ob_campaign_registry.profile_analysis`) · `prompt_li_profile_digest_v1` (prompt destilador interno) · **`ob_tick_profile_insights_hook`** (patch guardado — hook ANTES do `gen-li-copy`; gatilho `content.profile_analysis=true` + cache-miss `prompt_inputs.insights IS NULL`; pacing na edge, não no tick). Edges: `ob-profile-insights` (nova) + `gen-li-copy` **v28** (injeta `{profile_insights}`). Validado E2E (copy COM insights citou os posts reais do prospect × SEM insights só o headline). **`with_sections` (deep sections) NÃO funciona no nosso `/api/v1`** ⇒ o coletor usa **posts + Apollo `employment_history`**; deep sections + canal e-mail = **melhorias futuras**. Plano: `~/.claude/plans/breezy-scribbling-castle.md`.

**Catálogo de LPs** (`fase2/`, 27/07): `landing_pages_fix_remove_target_add_market` + `ob_campaign_registry_add_landing_page_url` (anexar landing page ao e-mail). Ver a memória `[[lp-catalog-email-attach]]`.

**Warm-up de e-mail** (`fase2/`, 28–29/07 — reputação): `warmup_foundation` (tabelas `warmup_mailboxes`/`warmup_templates`/`warmup_log` + `warmup_sync_pool`) · `warmup_due_senders` (+ `_jitter`) · `warmup_ramp_por_dominio` · `warmup_health_views` (+ `_by_domain`) · `warmup_health_alerts_rpc` (+ fix do falso-positivo `engine_down`) · **isolamento do `outbound_events`** (`ingest_outbound_event_warmup_guard` + `_received_guard` + `_skip_ops_alert`). Edges `warmup-send`/`warmup-alert`. Doc: `../plano-warmup-emails.md`.

**Alertas de saúde do motor** (`fase2/`, 28–29/07 — "caiu → voltou"): `ob_engine_alert_foundation` (tabelas `ob_alert_state`/`ob_alert_log`) · `ob_engine_alerts_detector_reconcile` · `_notify_flag_and_resend` · `_warmup_canary` · `_resend_down_by_failures` · **unificação com o warm-up** (`unify_alert_reconcile_add_source` + `ob_alert_reconcile_temp_table_guard` + `ob_engine_alerts_webhook_silent_sent_only`). Edge `ob-engine-alert`. Doc: `fase2/ALERTAS-MOTOR-RUNBOOK.md`.

> 🕰️ **HISTÓRICO — o POLLER IMAP foi DESLIGADO em 28/07** (o webhook `email-inbound` é a fonte primária de resposta). O bloco a seguir (poller v17–v20, quarentena, diagnóstico credencial-vs-serviço) é **registro de engenharia** — vale como lição, mas o poller **não roda** hoje. O cron `ob_reply_mailboxes_sync` segue mantendo a tabela pronta para restore.

**Detecção de resposta de e-mail** (23/07): **`ob_sync_reply_mailboxes(dry_run)`** — mantém `ob_reply_mailboxes` em sincronia com os **senders ativos** (fim do hard-code). Invariante: *sender de e-mail ativo ⇒ caixa lê respostas, DESDE QUE exista a senha IMAP no Vault* (`imappw-<email>`); sem senha ⇒ `active=false` (**estaciona**, em vez de o poller errar toda rodada). Conservador: nunca apaga, nunca zera o cursor (`last_uid`/`uid_validity`), e **não toca em caixas fora do escopo** (ex.: `alon@`, `daniel.*`, `samuel.*` — só reporta). Crons: `email_reply_check` (`*/10 * * * 1-5`) + `ob_reply_mailboxes_sync` (`7 * * * *`). 1ª execução real: 18 caixas, 34 msgs, **0 erros**.
> ⚠️ **Caveat — ALIAS vs caixa real:** o sync assume `imap_user = from_email` (1 caixa = 1 login = 1 senha de app). Se um endereço for **alias** de outra caixa, ele não tem login próprio: a resposta cai na caixa-mãe. Nesse caso a linha fica estacionada (sem senha) e é preciso ajustar à mão (`imap_user`/`imap_secret_name` da caixa-mãe) ou simplesmente confiar que a caixa-mãe já lê. Como saber: no Zoho, usuário≠alias; ou empiricamente, caixas reais distintas têm **cursores IMAP distintos** (`last_uid`).

**`email-reply-check` v17/v18 — resiliência do poller** (23/07): ao passar de 18 → **24 caixas**, TODA rodada
começou a morrer em **`504 IDLE_TIMEOUT`** — a plataforma de Edge Functions **mata a requisição em 150s**, e
UMA caixa pendurada no login IMAP consumia o orçamento inteiro. Efeito grave e **silencioso**: os lotes finais
nunca rodavam ⇒ caixas boas ficavam sem varredura (respostas passariam despercebidas) e o **erro por caixa
nunca aparecia** (a resposta só é montada no fim, que nunca chegava).

O fix (não toca em matching nem em cursor):
1. **Timeout por caixa** (`BOX_TIMEOUT_MS = 20s`) via `Promise.race` + `client.close()` → a caixa lenta vira
   `{"error":"timeout_20000ms"}` **visível** no `perBox` e o run segue.
2. **Timeouts explícitos** no `ImapFlow` (`connectionTimeout` 12s / `greetingTimeout` 8s / `socketTimeout` 20s).
3. **`CHUNK` 5 → 8** (mais paralelismo).
4. **Ordem por `updated_at ASC`** — a caixa mais atrasada é varrida PRIMEIRO ⇒ nenhuma caixa fica starved.
5. **Orçamento do run** (`RUN_BUDGET_MS = 115s`) — o que não couber volta como `skipped_run_budget` (contado
   em `skipped`) em vez de estourar os 150s e **perder a resposta inteira**.

> 📌 **Resultado (3 rodadas seguidas):** `200 OK`, **24/24 caixas**, **~23s** (era 150s+ e 504), `errors: 1`.
> ⚠️ **A hipótese antiga de "5 caixas quebradas" era FALSA** — as outras 4 (`w.lopes@`, `wagner.l@`,
> `juliana@`, `juliana.maruo@`) conectam em **~1s**; elas só apareciam paradas porque o run morria antes de
> chegar nelas. **A única caixa realmente quebrada é `wagner.lopes@lubysoftware.com`** — a única ainda no
> segredo LEGADO do Edge (`IMAP_PW_WAGNER`), fora da convenção `imappw-<email>` do Vault.
> **Onde ela trava:** TCP/TLS/greeting passam (senão os timeouts de 12s/8s do ImapFlow disparariam antes dos
> 20s) ⇒ ela **pendura no LOGIN**.

### ✅ RESOLVIDA às 14:50 — era o IMAP da CONTA, não a senha
Sequência do que foi feito e o que cada passo provou:
1. **Repontar a linha para o Vault** (`IMAP_PW_WAGNER` → `imappw-wagner.lopes@lubysoftware.com`).
   ⚠️ **Pegadinha que vale para sempre:** o segredo já existia no Vault desde 13:54, **mas a linha ainda
   apontava para o legado**. O poller lê o **NOME** do segredo em `ob_reply_mailboxes.imap_secret_name` ⇒
   **criar o segredo sozinho não tem efeito nenhum; tem que repontar a linha.**
2. Com o segredo novo: **ainda `timeout_20000ms`** (2 rodadas). Segredo íntegro (12 chars, sem espaço/quebra,
   mesmo formato de 2 caixas que funcionam) ⇒ **não era senha.** Prova: senha errada faz o Zoho responder
   `NO AUTHENTICATIONFAILED` em ~1s e o ImapFlow lança na hora; aqui o servidor **não respondia ao LOGIN**.
3. **Karime desativou e reativou o IMAP dessa caixa no Zoho** → **resolveu na primeira rodada.**
   Cron 14:50: **`errors: 0`, 24/24 caixas, 4,2s**; a caixa conectou em **1,0s**.

> 🔬 **Regra de diagnóstico que sai daqui:** o *tempo* da falha diz a natureza dela. **~1s = credencial**
> (o servidor respondeu `NO`). **20s de silêncio = conta/serviço** (IMAP desabilitado, conta bloqueada).
> Não gaste tempo trocando senha quando o sintoma é silêncio.

> ⚠️ **Efeito colateral do toggle: o Zoho RESETOU o `UIDVALIDITY`** (`1` → `2`). O poller detecta e
> **re-baselina em vez de varrer o histórico** (`baseline: 126`) — proteção contra re-ler a caixa inteira.
> ⇒ **o que chegou nessa caixa durante a queda (12:46–14:50) não foi varrido.** Impacto real ≈ nulo aqui
> (o canal e-mail está desligado; só **1** enrollment no sistema toca e-mail). **Mas, com o e-mail ao vivo,
> reativar IMAP de uma caixa = janela cega.** Se um dia importar, é preciso baixar o `last_uid` à mão —
> lembrando que os UIDs mudam com o `UIDVALIDITY`, então `messages_received` (chave `email:<caixa>:<uid>`)
> ganharia linhas duplicadas das mensagens já registradas.

### ✅ QUARENTENA DE CAIXA (v20 + migration `ob_reply_mailbox_quarantine`, 23/07)
**O problema que ela resolve:** `active=false` na mão **não grudava** — o `ob_sync_reply_mailboxes` roda de
hora em hora e força `active = (existe o segredo canônico no Vault)`, então uma caixa quebrada voltava sozinha
e seguia martelando login falho no Zoho (o que pode ser justamente o que mantém a conta bloqueada).

**A ideia:** separar **INTENÇÃO** de **ESTADO OPERACIONAL**. O `active` continua sendo do humano/do sync;
a quarentena é um campo à parte que só o poller enxerga. Assim os dois **não brigam** — não foi preciso
mexer no sync.

| Campo (em `ob_reply_mailboxes`) | Para quê |
|---|---|
| `consecutive_failures` | falhas IMAP seguidas; zera em qualquer varredura boa |
| `quarantined_until` | enquanto `> now()`, o poller **pula** a caixa |
| `quarantine_reason` · `last_error` · `last_error_at` · `last_ok_at` | diagnóstico |

- **Escada:** 3 falhas → 30 min · 6 → 2 h · 10+ → 12 h. Abaixo de 3, nada (falha isolada acontece).
- **Falha de infra NOSSA não pune a caixa:** `secret_lookup_failed` e `skipped_run_budget` são registrados
  mas **não contam** para a escada — senão um soluço do Vault estacionaria caixa boa.
- ⚠️ **`updated_at` continua significando "última varredura BEM-SUCEDIDA"** — é a chave da ordenação
  `updated_at ASC` da v17. **Falha nunca toca em `updated_at`** (verificado no teste).
- **Operação:**
  ```sql
  SELECT * FROM public.ob_reply_mailboxes_health WHERE situacao <> 'ok';  -- painel
  SELECT public.ob_reply_mailbox_release('<email>');                      -- soltar da quarentena
  ```
  E `POST {"force":true}` no poller ignora a quarentena (para testar logo após consertar uma caixa).
- **Validado (23/07):** escada 1→2→3 com quarentena só na 3ª · não-contável não incrementa ·
  sucesso zera e solta · `updated_at` intacto · run real **24 caixas, 24 varridas, 0 quarentena,
  `errors: 0`, 5,7s**.

**`email-reply-check` v19 — o 2º defeito, achado PORQUE a v17 tornou o erro visível.** Numa rodada, 8 caixas
(exatamente uma leva de `CHUNK`) voltaram `secret_ausente` em **8ms**, sendo que 1 minuto antes liam normal.
Causa: o `resolvePass` fazia
`try { const {data} = await sb.rpc("ob_reply_secret", …); if (data) return data } catch {}` — e o **supabase-js
NÃO lança** em erro do PostgREST: devolve `{data:null, error}`. Como o `error` era descartado, **falha na
CONSULTA ao Vault era reportada como "o segredo não existe"** e a caixa ficava sem varredura naquela rodada.
Diagnóstico falso da mesma família do mito das "5 caixas quebradas".
Fix: `resolvePass` devolve `{pass, err}`, **tenta 2×** (falha transitória) e o `perBox` passa a distinguir
**`secret_lookup_failed:<segredo>:<msg>`** (transitório — a caixa existe) de **`secret_ausente:<segredo>`**
(config — falta cadastrar). A ordenação `updated_at ASC` da v17 já faz a caixa pulada ir para a frente da
fila na rodada seguinte, então o dado se recupera sozinho.

> 🧭 **Lição transversal (vale para o motor inteiro):** `catch {}` vazio + fallback silencioso transforma
> **falha transitória** em **diagnóstico permanente errado**. Nos dois casos aqui o sintoma apontava para
> "caixa/segredo quebrado" quando a causa era orçamento de tempo e erro de RPC engolido.

**Enriquecimento de audiência** (23/07, `enriquecimento/`): `ob_norm_helpers` (normalizadores canônicos de
domínio/LinkedIn/e-mail — antes a regex vivia inline e duplicada) · `ob_jsonb_text_join_helper` · **`ob_enrich_candidates`**
(LEITOR puro: classifica em reuse/enrich/skip **antes** de gastar crédito) · **`ob_enrich_apply`** (ESCRITOR único:
`targets`→`people`→liga `ob_leads.people_id`, atômico por lead, **só preenche campo vazio**).
> 💡 **A economia mora no reuso:** a base tem ~19k `people` já enriquecidos, então boa parte de um lote típico
> se resolve com **0 crédito**. E ⚠️ **o cargo é `people.role`** — `people` não tem coluna `title`.

**Plataforma de campanhas** (22/07): **`ob_campaign_registry`** (registro imutável por campanha: quem criou, canais, mercado, objetivo, snapshot de senders + cadência, lote, `lead_count`, `went_live_at`) · **`ob_campaign_overview_security_invoker`** (view de painel que junta o registro com o **status AO VIVO** do `ob_campaigns` — sem duplicação que defasa; `security_invoker=true`) · **`ob_campaign_registry_team_read_policy`** (RLS no padrão de todo `ob_*`: `team_read` p/ `authenticated` com `is_luby_team()`; escrita via service_role).

**Notificação Discord de resposta de e-mail** (11/08, `fase2/`): **`li_market_config_discord_template_email`** — coluna nova `discord_template_email` (template PT **próprio de e-mail**; o `discord_template` existente é LinkedIn-worded) + seed br/us; **reusa** o `discord_webhook_url` por mercado (br e us são canais diferentes). O `email-inbound` **v16** posta no Discord na 1ª resposta que casa enrollment (mercado por `ob_campaigns.timezone`), **só no match + 1ª resposta**, best-effort. Espelha o `unipile-webhook` do LinkedIn. E2E: POST real 204 nos 2 canais.

**Ingestão de leads em massa** (10–11/08, `fase2/`): **`ob_ingest_leads`** (endpoint server-side `ob-ingest-leads` — CSV → Storage → parse/dedup/enroll no servidor; resolve o erro "Claude atingiu o tamanho máximo da mensagem") + **`ob_ingest_leads_perf`** (índices funcionais `lower(email)`/`lower(linkedin)` em `ob_leads` + `statement_timeout` nas RPCs — enroll de 500 vs campanha de 4.805 = 0,3s, antes timeout). **Endpoint v4 = CSV-only** (XLSX estourava `WORKER_RESOURCE_LIMIT`). Ver `[[ob-ingest-leads-endpoint]]` na memória + `ob-ingest-leads.index.ts`.

> Motor LinkedIn base (`li_*`, pré-Fase-1): `li_outbox_create`, `li_senders_*`, `li_campaigns_and_loader`, `li_tick_*`, `li_sequence_engine`, `li_market_config_and_knobs`, `prompts`/`prompt_configs` (`unify`/`split`), etc.

---

## Edge Functions (todas `verify_jwt=false`, fail-closed)
| Função | Canal | Papel |
|---|---|---|
| `email-push` (v17) | e-mail | Envia via Resend; **template Liquid OU copy da IA** (por `prompt_version`). **v13 texto+HTML + assinatura · v14 backoff 429/5xx · v15 header List-Unsubscribe One-Click** |
| `gen-email-copy` (v5) | e-mail | **IA de copy** (subject+body por lead) — Fase 2d |
| `resend-webhook` (v15) | e-mail | delivered/opened/clicked/bounced/complained/**failed** → outbox + stop + feed `outbound_events`. Assinatura de 10 tipos (e-mail standalone no nosso lado) |
| `email-reply-check` (v24) | e-mail | Poller IMAP (Zoho), casa resposta → `ob_stop_on_reply`. **v17 timeout por caixa · v19 erro de Vault ≠ segredo ausente · v20 quarentena** — ver o histórico abaixo. **⚠️ CRON DESLIGADO 28/07** (o webhook `email-inbound` é a fonte primária; a edge fica deployada p/ restore) |
| `email-inbound` (v17) | e-mail | **Recebimento por WEBHOOK** (Resend Receiving) — casa resposta → `ob_stop_on_reply` + `messages_received` + encaminha p/ `forward_to`. **v16 (11/08): NOTIFICAÇÃO DISCORD na 1ª resposta** (mercado por `ob_campaigns.timezone`; `li_market_config.discord_webhook_url` + coluna nova `discord_template_email`; só no match + 1ª resposta; best-effort). **v17 (20/08): notificação sem HTML** — o `{senderText}` ia cru do `email_outbox.body_rendered` e a mensagem no Discord mostrava a `<div style=...>`; agora passa pelo `clean()`, que virou conversor HTML→texto de verdade (mata `script`/`style`/comentário, `<br>`/`</p>`/`</div>`/`<li>` viram quebra de linha, decodifica entidades, e só age se a string tiver TAG de verdade — texto puro com `<fulano@empresa.com>` não perde o endereço). Também melhora o `reply_message_text` gravado na `messages_received`. Ver `fase2/webhook-recebimento-RUNBOOK.md`. |
| `ob-enrich-leads` (v3) 🆕 | audiência | **Enriquecimento de leads via Apollo** (people/bulk_match + organizations/bulk_enrich) → `people`/`targets` + liga `ob_leads.people_id`. Só I/O: quem grava são as RPCs `ob_enrich_candidates` (lê) e `ob_enrich_apply` (escreve). Ver `enriquecimento/`. |
| `ob-ingest-leads` (v4) 🆕 | audiência | **Ingestão de leads em massa** (CSV → Storage → parse/dedup/enroll no SERVIDOR via RPCs `ob_import_dedup_insert`/`ob_import_enroll`). **CSV-only** (XLSX estourava a memória do isolate). Resolve o erro "Claude atingiu o tamanho máximo da mensagem". Ver `[[ob-ingest-leads-endpoint]]`. |
| `email-unsubscribe` (v4) | e-mail | **Descadastro One-Click** — valida token HMAC → `ob_suppression` (suprime o endereço globalmente). Header emitido pelo `email-push` v15. |
| `ob-engine-alert` (v1) 🆕 | motor | **Alertas de saúde** ("caiu → voltou" no Discord). Detector `ob_engine_alerts` + reconcile de estado. Cron `ob_engine_alert` (`*/15`). Ver `fase2/ALERTAS-MOTOR-RUNBOOK.md`. **+ 16/08: condição `batch_stuck`** (linha presa em `batching` >45min = drainer caído). |
| `email-push-batch` (v2) 🆕 | e-mail | **DRAINER do envio em LOTE** — colapsa até 100 linhas `batching` numa única `/emails/batch` do Resend (contorna os 10 req/s por conta; destrava 2k/dia). Espelha a renderização do `email-push` v17 byte-a-byte; correlação por `resend_email_id` (NÃO por tags); claim atômico `batching→sending` com `.select()` (dois drains não duplicam); fallback 1-a-1 se o lote atômico cair. Cron `ob_drain_email`. **Só processa campanha com `batch_send=true`** (RPC `ob_batch_drain_candidates`). |
| `warmup-send` (v4) | warm-up | Envia e-mail de warm-up (ramp por domínio, jitter de horário). Cron `warmup_tick`. **v4 (19/08): retry com backoff em falha TRANSITÓRIA (429/5xx/rede), permanente falha na hora sem queimar retry · pacing de 150 ms entre envios · orçamento de run 110 s (`skipped_run_budget`).** Antes disso, falha = e-mail perdido em silêncio. |
| `warmup-alert` (v5) 🆕 | warm-up | Alerta de saúde do warm-up no Discord. Cron `warmup_health_alert`. Unificado com o motor via `ob_alert_reconcile(source)`. |
| `unipile-push` (v23) | LinkedIn | lookup/invite/message/inmail (Unipile). **v20 emite `linkedin_invite_sent`. v22 (11/08) CLASSIFICA erro de envio: transitório (`cannot_resend_yet`/`disconnected`/429/5xx) → backoff 2h; permanente (`cannot_invite_attendee`/`already_invited`) → `attempts=6`. v23 (12/08): + `no_connection_with_recipient`/`not_first_degree` → permanente (mensagem p/ não-conexão/2º grau nunca vai; falha rápido).** |
| `gen-li-copy` (v29) | LinkedIn | IA/template de copy (nota/mensagem). **v25: fallback p/ `ob_leads` quando `people_id` é NULL. v28 (12/08): resolve `{profile_insights}` de `li_outbox.prompt_inputs.insights` — no-op se o prompt não cita o token ⇒ Talent `li-offer-ai-v2` inalterada. v29 (24/08): TRAVA ANTI-FABRICAÇÃO DO FECHO** — descarta o ÚLTIMO parágrafo quando ele abre como comentário sobre post (`I noticed`/`I saw`/`I found`/`your recent`/`by the way`) e não é a frase de convite. **Condição: `insights.has_recent_post === false`** (NÃO `!== true` — digest antigo não tem o campo e seria cortado por engano). ⚠️ **O reconhecedor é só em INGLÊS** ⇒ campanha pt-BR (IA Agêntica) fica SEM rede. O trecho cortado vai para `li_outbox_steps.elementos_usados.closing_stripped` + resposta HTTP. Ver `[[FEATURE-analise-perfil-do-prospect]] §10.1`. |
| `gen-li-copy-preview` (v1) 🆕 | LinkedIn | **Bancada de teste de prompt. NÃO ESCREVE NADA.** Gate `x-li-secret`. `POST {prompt_id, campaign_id|lead_ids[], limit, offset, language, temperature?}` → gera a copy de N leads REAIS e devolve o texto na resposta. Reproduz verbatim o caminho de geração do `gen-li-copy` v29 (ramo `ob_leads`, `action=message`): mesmo `personCtx`, mesma substituição de `{person}`/`{language}`/`{char_limit}`, mesmo modelo e temperatura de `prompt_configs`, mesmo `parseLoose`, mesmo corte no limite. Não cria `li_outbox` nem `li_outbox_steps` ⇒ nada entra na fila do `unipile-push`. Fora de escopo: convite, modo template, ramo `people`, análise de perfil (`{profile_insights}` sai `{}`). ⚠️ **é uma CÓPIA** do bloco de geração: se o `gen-li-copy` mudar esse bloco, atualizar as duas. Cópia em `fase2/edge-functions/gen-li-copy-preview/index.ts`. |
| `ob-profile-insights` (v3.1) 🆕 | LinkedIn | **Análise de perfil do prospect** (feature 12/08, opcional). Read-only, gate `x-li-secret`. Monta dossiê (perfil raso + Apollo `employment_history` + **3 posts** `GET /api/v1/users/{id}/posts`) → destila (prompt `li-profile-digest-v1`) → digest em `ob_profile_insights` (cache 30d, chave `provider_id`) + espelho em `prompt_inputs.insights`. Disparada pelo `ob_tick` (toque com `content.profile_analysis=true`, sob demanda). Pacing `ob_li_reserve_read`. Modo `debug`. **`with_sections` NÃO funciona no nosso `/api/v1`.** **v2 (24/08): FILTRO DE RECÊNCIA** — só posts do ANO VIGENTE (override `body.posts_since`); contadores `posts_fetched`/`posts_dropped_stale`/`posts_error` na resposta. **v3.1 (24/08): sem post elegível, o digest perde `hooks` e `recent_activity_summary` e ganha `has_recent_post:false`** (tone/themes/summary ficam). ⇒ **contrato novo p/ prompt de campanha: use `has_recent_post` como portão binário do fecho; `hooks`/`recent_activity_summary` SÓ existem quando é `true`.** ⚠️ **O cache é chaveado só por `provider_id`, sem idioma** — pessoa analisada numa campanha BR reaproveita o digest em português numa campanha US. |
| `unipile-webhook` (v25) | LinkedIn | Aceite + resposta (TRAVA) → `li_outbox` + ponte `ob_enrollments` + inbox. **+ `message_read`→`linkedin_opened`, feed do `outbound_events`, grava `campaign_id`, Discord na 1ª resposta (`li_market_config`)** |
| `unipile-accept-reconcile` (v2) 🆕 | LinkedIn | **Fallback de aceite (2e)** — lista as próprias conexões (`GET /users/relations`), casa `member_id`==`provider_id` se o webhook `new_relation` falhar. Cron `ob_li_accept_reconcile` (`0 */6 * * 1-5`). |
| `ob-li-engage` (v7) 🆕 | LinkedIn | **Visitar, curtir e comentar como passos da cadência** (16/09, tarefa 4.0 de `prd-comentarios-linkedin`; v5 e v6 em 17/09, tarefa 6.0 e o review dela). Ações `visit` (única com `notify=true`) · `prepare` (escolhe o post, as duas triagens, redator, validador determinístico e juiz → `ready`/`discarded`/`skipped`) · `like` · `comment` (pré-conferência **provada** antes do POST; incerto vira `uncertain`) · `reconcile` · **`watch`** (`{engagement_ids}` de uma conta, chamada pelo cron `ob_li_comment_watch`; lê as respostas ao nosso comentário, grava `watch_read` na leitura provada sem resposta, registra a do lead e avisa UMA vez no Discord do mercado da conta, sem gravar o texto; 429 da Unipile para só aquela conta; tetos de 100, 120 e 140 s). Gate `x-li-secret`; lê `LI_PUSH_SECRET`, `UNIPILE_API_KEY`, `UNIPILE_DSN`, `OPENROUTER_API_KEY` (sempre `data_collection:"deny"`). Toda escrita do ledger via `ob_li_record_engagement`. **Atos inertes enquanto a chave estiver desligada:** `visit`, `prepare`, `like`, `comment` e `reconcile` só saem pelo `ob_li_engage_step` (5.0), pelo ramo do `ob_tick`, em campanha com `li_engagement_steps`. **A `watch` não olha a chave:** o cron `ob_li_comment_watch` a chama para todo comentário publicado, mesmo depois de a chave ser desligada (parada: `cron.unschedule`). ✅ **Snapshot = publicado (21/09):** no ar está a **v7** (md5 `2ddb879d…`, 136.417 bytes), com a ação **`preview`**, conferida byte a byte contra o arquivo. ⚠️ **Não republique por `deploy_edge_function`** — o arquivo não cabe numa chamada (#162); use `npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt`, que lê do disco, e **confira por bytes** depois. Contratos #134–#142, #151–#157 e #161–#162 no `engajamento/README.md`. |
| `unipile-admin` (v17) | LinkedIn | Admin do trial (registrar/listar webhooks). **Travada com header `x-li-secret`** (27/07). Ociosa. |
| `unipile-accounts` (v18) 🆕 | LinkedIn | Conexão de conta (`hosted-link`/`account-notify`). **v17 (11/08): auth POR AÇÃO** — `link`/`list` exigem `x-li-secret` (chamados pelos helpers SQL `li_gerar_link`/`li_sync_senders`, que agora mandam o header do Vault); **`notify` fica ABERTO** (callback da Unipile, sem header nosso). **v18 (19/08): ação `reconnect`** (mesmo gate) — `type:"reconnect"` + `reconnect_account=<id>` para conta que caiu (`status='CREDENTIALS'`), **preservando o `unipile_account_id`**; `link` (`type:"create"`) devolveria um id NOVO e orfanaria `li_outbox`/`ob_enrollments`/`ob_campaign_senders`, que guardam o id como texto. Helpers: `li_contas_status()` (quem caiu + o account_id) e `li_reconectar_link('<account_id EXATO>')` — `fase2/li_reconectar_link.sql`. ⚠️ o `notify` da reconexão grava `active=false` → reativar à mão. |

## Secrets (no **Vault**, não GUC)
- `OB_PUSH_SECRET` (header `x-ob-secret`) — e-mail (`email-push`, `gen-email-copy`) **e ingestão** (`ob-ingest-leads`).
- `LI_PUSH_SECRET` (header `x-li-secret`) — LinkedIn (`unipile-push`, `unipile-admin`, `unipile-accept-reconcile`, `warmup-send`, `warmup-alert`, `ob-engine-alert`).
- `imappw-<email>` — app passwords IMAP, lidas pela RPC restrita `ob_reply_secret`.
- Edge secrets: `RESEND_API_KEY`, `RESEND_WEBHOOK_SECRET`, `RESEND_INBOUND_SECRET` (recebimento), `OPENROUTER_API_KEY`, `UNIPILE_*`.
- **Discord**: alertas do motor/warm-up = `DISCORD_WEBHOOK_URL` (geral/BR) + `DISCORD_WEBHOOK_URL_US`. **Resposta (LinkedIn e e-mail)** = `li_market_config.discord_webhook_url` por mercado (fallback env `DISCORD_WEBHOOK_URL_<MARKET>`).
- ✅ **Sondas removidas (11/08):** `discord-probe` e `unipile-probe` (neutralizadas em 410, só mapearam webhooks) removidas pelo painel. (Não há tool de MCP p/ deletar edge — foi manual.)

---

## Go-live — o que JÁ FOI e o que FALTA

### ✅ LinkedIn (`ob_*`) — AO VIVO (13–14/07)
**8 senders** (`li_senders`: **Wagner** + **Juliana Maruo (BR)** 30/150 · Amanda/Carol/Marine/Maise 20/100 · Millena/Leticia 10/50 = **~800 convites/semana** somados) · Talent Pool US (**~1.569 enrollments**) · crons `ob_tick_linkedin` + `ob_tp_sync` + `ob_tp_load` (auto-feed às terças) · copy real (cordial fixa + oferta IA com os highlights dos CVs). **Operação, caps e gotchas: `../campanhas/talent-pool/RUNBOOK-talent-pool-live.md`.**

### ✅ E-mail (`ob_*`) — AO VIVO (go-live 10/08)
Campanha **"Teste Wagner Signals"** (**~4.804 enrollments**, 9 respostas). **29 caixas `active`** (4 `paused`) · **token bucket** + **tick por canal** (`ob_tick_email */2`) · **webhook de recebimento** nos 4 domínios (poller desligado) · **descadastro One-Click** · **warm-up + alertas de saúde no ar**. ⚠️ **Foi ao ar com copy TEMPLATE** (não a IA).

### 🔨 Melhorias de e-mail (pós go-live — NÃO bloqueiam)
1. **Copy por IA real** (`em-offer-ai-v1`) — trocar o placeholder `em-test-ai-v2` no step. *(decisão Karime: não priorizar.)*
2. **Deliverability/reputação** — warm-up ramp em curso; monitorar bounce/spam. **É o bloqueador nº1 histórico** (o teste caiu em spam por reputação, não autenticação). Karime toca.
3. ✅ **Notificação Discord de resposta de e-mail** — FEITO (11/08, `email-inbound` v16).
4. **Hardening 2e/2f** — fallback poll de aceite ✅; **falta** hardening do lead + trim da citação no corpo.
5. ✅ **Limpeza FEITA (11/08)** — sondas `discord-probe`/`unipile-probe` removidas; `unipile-accounts` v17 com **auth por ação** (`link`/`list` gated via `x-li-secret`; `notify` aberto p/ a Unipile). Os helpers `li_gerar_link`/`li_sync_senders` mandam o header do Vault (workflow inalterado). `li_sync_senders` agora também **semeia o token bucket** em conta nova.

---

## 🕰️ HISTÓRICO — 1º E2E do canal e-mail (23/07/2026) + as 4 correções (JÁ IMPLEMENTADAS)

> ✅ **As 4 correções abaixo FORAM IMPLEMENTADAS e estão no ar** (`email-push` v13 texto+HTML+assinatura · fair queuing no `ob_tick` · contrato `company_name`×`company_profile` no `gen-email-copy` v3). O **canal e-mail está AO VIVO em escala desde 10/08** (ver §Estado atual). Bloco mantido como registro do 1º E2E e das armadilhas.

A campanha de teste **`7634357d…` "Fintech US — Engineering Squads"** (1 lead interno) fechou o ciclo do
canal e-mail: **copy gerada por IA (`gpt-4o-mini`) → enviada 19:15 → entregue 19:15 → aberta 19:24**, 0 erros.
⇒ **o canal e-mail funciona de ponta a ponta.** O teste expôs 4 itens (todos aprovados e **desde então implementados**):

| # | O quê | Causa raiz |
|---|---|---|
| 1 | **E-mail chega sem formatação** (um parágrafo só) | `gen-email-copy` emite **texto puro com `\n`**; `email-push` entrega no campo **`html`** do Resend ⇒ quebras colapsam. Fix: **o remetente é dono do formato** — converte texto→HTML e envia **também o `text`**. |
| 2 | **IA inventa `[Your Name]`** na despedida | Ninguém é dono da assinatura. Fix: coluna de assinatura em `email_senders` (**simples: nome + cargo**), anexada **no envio**, + prompt proibido de escrever despedida. ⚠️ **Não reusar as assinaturas do `outbound_accounts`** — são documentos HTML completos (não aninháveis) e pesadas p/ toque frio. |
| 3 | **Copy usou a empresa errada** | **Colisão de chave** no `gen-email-copy`: `{...leadCtx, profile, company}` — o objeto enriquecido **esmaga** o `company` do CSV. Prova: `title` (sem colisão) veio do CSV, `company` (com colisão) veio do enriquecido. Fix: contrato explícito `company_name` (escalar) × `company_profile` (objeto). |
| 4 | **1 e-mail levou ~44 min / 3 ticks** | **Head-of-line blocking**: o `ob_tick` seleciona numa **FIFO única com teto global** ⇒ a Talent (200+ vencidos) monopoliza o batch. Fix: **fair queuing** (`ROW_NUMBER() PARTITION BY campaign_id` → `ORDER BY rn, next_run_at`) = round-robin entre campanhas, FIFO dentro de cada uma. **Subir o batch é band-aid.** |

> ⚠️ **NÃO é bug:** o Gmail mostrar o e-mail no lugar do nome do remetente. O header saiu correto
> (`From: Wagner Lopes <w.lopes@lubysoftware.com>`, confirmado no Resend) — é a proteção anti-spoofing do
> Workspace, porque o nome existe no diretório interno e veio de domínio externo. **Não ocorre com prospect real.**

> Detalhe completo de cada fix (com o SQL/JS e as armadilhas) está no **handoff no topo da memória
> `ob-campaign-platform`**.

---

## 🕰️ REVISÃO DE PRONTIDÃO — "dá para rodar uma campanha hoje?" (SNAPSHOT 23/07/2026)

> 🕰️ **SNAPSHOT HISTÓRICO (23/07).** Desde então: **e-mail foi ao vivo (10/08)**, o LinkedIn subiu para **8 senders / ~800 convites/semana** (Juliana Maruo BR entrou), e-mail com **29 caixas `active`**. Os NÚMEROS abaixo são daquele dia; a leitura de **método** (capacidade por conta, dedup por pessoa, supressão por endereço, skips nomeados) continua válida.

Revisão ponta a ponta pedida antes de o time testar o plugin. **Veredito: SIM para E-MAIL; para
MULTICANAL, o LinkedIn está sem capacidade de convite esta semana** (detalhe em §Capacidade).

### ✅ O que está pronto e foi verificado
| Item | Evidência |
|---|---|
| **Domínios de envio** | `lubysoftware.com`, `lubysoftware.com.br`, `nearsmarter.com` — os 3 **`verified`** no Resend, sending enabled |
| **Webhook do Resend** | `.../functions/v1/resend-webhook` **enabled**, 5 eventos (delivered/opened/clicked/bounced/complained) |
| **Caixas de envio** | **19 `active`** ⇒ **475 e-mails/dia** de teto (`daily_limit` 25 × 19); `min_interval_min` 10 |
| **Detecção de resposta** | **24/24 caixas lendo, `errors: 0`** (poller v20) |
| **Supressão no envio** | o `ob_tick` chama `ob_is_suppressed(email)` **antes de enviar** — cobre bounce/complaint **por endereço**, então vale inclusive para campanha NOVA com a pessoa vinda de outro CSV |
| **Cap por caixa** | `ob_email_try_reserve` é atômico (rollover + teto + intervalo mínimo num único UPDATE) |
| **Falta de dado não quebra** | os skips são defensivos e nomeados: `no_email_or_suppressed`, `no_email_sender_assigned`, `no_linkedin_url`, `no_linkedin_account_assigned`, `linkedin_suppressed` |
| **Schema × receitas do plugin** | todas as colunas usadas nas receitas `§1–§8` existem; a view `ob_campaign_overview` responde |
| **Tick** | `ob_tick` é **global** (`ob_tick_email` e `ob_tick_linkedin`, os dois em `*/2 * * * 1-5`) — campanha nova **não precisa de cron próprio** |

### 🛠️ Corrigido nesta revisão
1. **Contato duplicado (`ob_load_campaign`)** — o dedup era por `lead_id`. Dois CSVs com sobreposição =
   duas linhas em `ob_leads` para a mesma pessoa ⇒ **cadência 2× na mesma campanha**, em silêncio.
   Agora deduplica **por pessoa** (e-mail case/space-insensitive · URL de LinkedIn normalizada · `people_id`)
   e devolve **`skipped_pessoa_duplicada`**. Testado com lote sobreposto: `enrolled 1, skipped 1`.
2. **🔴 Kill-switch exposto ao anon** — `ob_tp_pilot_stop()` (resíduo do piloto) **pausa a campanha Talent
   AO VIVO e faz `cron.unschedule` de `ob_tp_tick`/`ob_tp_sync`**, e estava com `EXECUTE` para
   `PUBLIC`/`anon`/`authenticated`. Com a chave anon (pública em qualquer front) dava para derrubar a
   operação sem rastro. **Revogado** (só `service_role`) + `search_path` fixo. **Candidato a `DROP`.**
3. **`ob_sync_reply_mailboxes`** — mesma exposição (SECURITY DEFINER mutante aberto ao anon). Revogado.
4. **`ob_tp_rebalance_backup_20260723`** — tabela pública **sem RLS** (advisor ERROR). RLS ligada.

### ⚠️ Capacidade — o gargalo real do MULTICANAL
- **E-mail: sobra.** 475/dia de teto, `email_outbox` zerado, nenhuma caixa usada hoje.
- **LinkedIn: esgotado.** As 7 contas são as **mesmas da Talent Pool** e o budget é **por conta, global** —
  campanha nova **rouba** da Talent. Medição de 23/07: **5 das 7 contas com `invites_left = 0`** e
  **~156 convites restantes na semana** (Leticia 2 · Millena 4 · Carol 15 · Amanda 16 · Marine 21 ·
  Wagner 26 · Maise 72), com a Talent ainda com **541 leads na fila** (~0,9 semana).
  ⇒ Uma campanha multicanal criada hoje teria os toques de LinkedIn em `skipped_cap` até os caps virarem,
  **e atrasaria a Talent**. Fazer LinkedIn agora só com **contas novas** ou **aceitando o atraso da Talent**.

### 📋 Ainda em aberto (não bloqueiam um piloto pequeno)
- **List-Unsubscribe + página de descadastro** — `ob_suppression` só é alimentada por bounce/complaint;
  **não existe caminho de descadastro**. Abaixo de 5k/dia não é exigência do Gmail/Yahoo, mas é o próximo
  item antes de escalar volume.
- **Envio de e-mail não é exercitado desde 03/07** (`email_outbox` = 0 linhas). O encanamento está todo
  verificado estaticamente, mas o último envio REAL ponta a ponta foi no smoke de 03/07 ⇒ **vale um
  disparo controlado para 1 endereço interno antes da 1ª campanha de verdade.**
- **`prompt_configs` de e-mail estão todos `active=false`** e 6 dos 7 apontam para
  `google/gemini-2.0-flash-001`, que dá **404 no OpenRouter**. Não é bloqueio (o `gen-email-copy` **não
  filtra por `active`**), mas **copy nova tem que nascer com `openai/gpt-4o-mini`** — como a receita §4b
  já manda. O `active` aqui é **decorativo** para o e-mail (só serve para a listagem de "reusar").
- **Limites desiguais:** `juliana@` e `juliana.maruo@lubysoftware.com.br` estão com `daily_limit = 80` e
  `warmup_active = false`, contra 25 + warm-up das outras 17. Para cold outreach isso é risco de
  reputação — nivelar antes de usá-las.
- **Mesma pessoa em 2 campanhas ao mesmo tempo** continua permitido (o dedup é por campanha). É decisão
  de quem opera, não do motor.

---

## Referências rápidas (monitor, service_role no SQL Editor)
```sql
-- Dry-run SEMPRE antes de mutar produção:
SELECT public.ob_tick(true);              -- e-mail + LinkedIn (motor unificado), projeta
SELECT public.li_tick(true);              -- LinkedIn legado (linhas ob_enrollment_id IS NULL)

-- Métricas / saúde (as views novas SUBSTITUEM a ob_campaign_funnel bugada):
SELECT * FROM public.ob_campaign_metrics;   -- funil cross-canal por campanha
SELECT * FROM public.ob_campaign_health;    -- fluxo: live/due/overdue/erros/parkeados
SELECT * FROM public.ob_sender_health;      -- por sender: cap usado/left, token, contas LI caídas
SELECT * FROM public.warmup_health_by_domain;         -- ramp do warm-up por domínio
SELECT event_type, channel, payload, created_at FROM public.ob_activities ORDER BY created_at DESC LIMIT 30;

-- Outbox com problema:
SELECT * FROM public.email_outbox WHERE status IN ('failed','awaiting_copy') AND created_at < NOW()-INTERVAL '15 minutes';

-- Crons:
SELECT jobname, schedule, active, last_run_time, next_run_time FROM cron.job ORDER BY jobname;
```

> **UI** = futuro (não construída; o MVP roda 100% no banco).
