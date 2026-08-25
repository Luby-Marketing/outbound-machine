# Warm-up machine — como funciona + comandos

> **🟢 NO AR desde 28/07/2026.** Sistema caseiro de aquecimento de e-mail, isolado do motor de campanhas. Card Trello: **Warm-up machine** (https://trello.com/c/T7hIjkkD). Supabase *nearsmart* `pbvjsixlqnuzcnqahbxu`.

---

## 1. Objetivo
Gerar **tráfego 2-way orgânico** entre as nossas próprias caixas (enviar → entregar → **responder**), pela **MESMA via dos envios reais** (Resend/SES + nossos domínios), pra **construir/manter reputação** e reduzir spam no cold outreach. Prioridade: domínios novos (`nearsmarter.com`, `lubysoftware.co`) e senders de baixa reputação.

## 2. Como funciona (o loop)
1. **Pool auto-alimentado** — a tabela `warmup_mailboxes` se abastece sozinha de `email_senders.warmup_active = true`, via `warmup_sync_pool()` + **trigger blindado** no `email_senders` (dispara só na flag `warmup_active`/INSERT — o token bucket não aciona; erro no sync nunca quebra escrita do motor). Ligar a flag num sender o coloca no pool; desligar o tira (**soft-disable** — preserva o `warmup_started_at`, então religar retoma o ramp). Hoje: **31 caixas internas + 3 sementes externas Gmail/Outlook (receive-only) = 34** em 4 domínios (todos com Resend Receiving ⇒ a malha interna fecha o loop sozinha).
2. **Envio** — o cron **`warmup_tick`** chama a edge **`warmup-send`**, que:
   - pega remetentes elegíveis (RPC `warmup_due_senders` — respeita ramp + intervalo de 15min),
   - pareia **cross-domínio** (prefere outro domínio),
   - envia um 'open' curto (banco `warmup_templates`) com **tag Resend `type=warmup`** + headers `X-Warmup` / `X-Warmup-Id` / `X-Warmup-Depth`,
   - loga em `warmup_log` (direction='open').
3. **Auto-resposta** — a caixa destino recebe pelo **`email-inbound` (v14)**, que detecta o warm-up (header `X-Warmup` OU remetente ∈ pool) e **auto-responde ~80%** em thread real (In-Reply-To), multi-turno até **profundidade 3** (`X-Warmup-Depth`). Loga em `warmup_log` (direction='reply'). NÃO toca campanha (nem match/stop-on-reply/inbox/forward).
4. **Isolamento** — warm-up **NUNCA** entra no `outbound_events` das campanhas: **guard dentro da RPC `ingest_outbound_event`** (choke point único). Detecta por **3 vias**: (1) tag `type=warmup` no payload (vem como `{"type":"warmup"}`), (2) `email_id` ∈ `warmup_log`, (3) **`email.received` pool→pool** (remetente **E** destinatário ∈ `warmup_mailboxes`). A via 3 foi adicionada em **28/07** porque o webhook `email.received` do Resend é um objeto novo (a resposta) que NÃO carrega a tag nem o `email_id` do envio — só o `received` vazava (145 linhas limpas; `sent`/`delivered`/`opened` nunca vazaram). Resposta real de prospect vem de endereço externo ⇒ nunca é pulada. Migration `fase2/ingest_outbound_event_warmup_received_guard.sql`.

## 3. Peças
- **Tabelas:** `warmup_mailboxes` (pool) · `warmup_templates` (open/reply, pt/en) · `warmup_log` (auditoria/métrica).
- **Edges:** `warmup-send` (envio; gate `x-li-secret`) · `email-inbound` **v14** (auto-reply) · `resend-webhook` **v14** (skip local) · `warmup-alert` (alerta Discord; gate `x-li-secret`).
- **RPCs:** `warmup_sync_pool()` · `warmup_due_senders(p_limit)` (com jitter) · `warmup_health_alerts()` · guard no `ingest_outbound_event`.
- **Views:** `warmup_health` (por caixa) · `warmup_health_by_domain` (rollup).
- **Cron:** `warmup_tick` = `*/10 11-23 * * 1-5` (jobid 36) · `warmup_health_alert` = `0 14,16,18,20,22 * * 1-5` (jobid 37, só posta em problema).
- **Fontes (repo):** `v2/implementacoes/fase2/warmup_foundation.sql`, `warmup_fase1_rpcs.sql`, `warmup-send.index.ts`, `email-inbound.index.ts`, `resend-webhook.index.ts`.

## 4. Ramp (por domínio desde 28/07)
Começa **2/dia por caixa** e sobe sozinho (base `warmup_started_at`, curva na `warmup_due_senders`). O **passo** é por caixa (`warmup_mailboxes.ramp_step`), o **teto** é `daily_cap`:
- **Estabelecidos** (`lubysoftware.com`, `.com.br`): **+2/dia, teto 30** → D0=2, D+7=16, D+14=30.
- **Novos/risco** (`nearsmarter.com`, `lubysoftware.co`): **+1/dia, teto 15** → D0=2, D+7=9, D+14=15.
- **Default de caixa nova** (via `warmup_sync_pool`): conservador (`ramp_step=1`, `daily_cap=15`).

Ajustar uma caixa: `update warmup_mailboxes set ramp_step=1, daily_cap=15 where address='...';`. Migration `fase2/warmup_ramp_por_dominio.sql`.

## 5. Comandos (SQL no Supabase nearsmart)
- **Pausar TUDO:** `select cron.unschedule('warmup_tick');`
- **Religar:** recriar o cron `warmup_tick` (ver §3 / migration).
- **Tirar/incluir uma caixa:** `update email_senders set warmup_active=false where from_email='...';` (o pool auto-sincroniza pelo trigger)
- **Baixar volume de uma caixa:** `update warmup_mailboxes set daily_cap=10 where address='...';`
- **Ver o que rodou hoje:** `select direction, count(*) from warmup_log where sent_at::date=current_date group by 1;`
- **Saúde por domínio (ramp x realizado):** `select * from warmup_health_by_domain;`
- **Saúde por caixa:** `select address, flag, days_in_ramp, daily_target, opens_today, replies_today, errors_today from warmup_health order by domain, address;`
- **Últimas threads:** `select direction, from_addr, to_addr, status, sent_at from warmup_log order by sent_at desc limit 20;`
- **Forçar envio agora (teste):** POST em `warmup-send` com body `{"limit":N}` (header `x-li-secret`), ou `{"from":"a@..","to":"b@.."}` p/ um par fixo.

## 6. Validação (28/07)
E2E real: **4 opens → 4 replies** (1 thread foi a **depth 2**, multi-turno), **0 vazamentos** no `outbound_events`, guard provado deterministicamente (tag→skip, warmup_log→skip). Descoberta: a **Resend Receiving recebe os próprios e-mails auto-enviados** (sem loop-prevention) ⇒ a malha interna fecha o loop.

## 7. Próximo (Fase 2 / 3) — no checklist do card
- **Fase 2:**
  - ✅ **ramp por domínio** (28/07) — novos segurados em +1/dia teto 15; ver §4.
  - ✅ **view `warmup_health`** (28/07) — `warmup_health` (por caixa) + `warmup_health_by_domain` (rollup); ver §5.
  - ✅ **rotação de templates** — já existe (o `warmup-send` sorteia um template `open` por par).
  - ✅ **sementes Gmail/Outlook (receive-only)** (28/07) — 3 contas registradas em `warmup_mailboxes` (`source='external_seed'`, `can_send=false`, `can_receive=true`). SEM deploy: caixa `enabled+can_receive` já entra como destino do `warmup-send`. Caminho pool→semente provado E2E. Respostas delas = Fase 3 (IMAP). Adicionar mais = mesmo INSERT (`fase2/warmup_seeds_receive_only.sql`). ⚠️ Sem cap por receptor (as pessoais recebem trickle crescente com o volume).
  - ✅ **alertas Discord** (28/07) — RPC `warmup_health_alerts()` (erros / domínio parado / motor caído) + edge `warmup-alert` que **só posta quando há problema** no canal `DISCORD_WEBHOOK_URL` (geral/BR) + cron `warmup_health_alert` (jobid 37, `0 14,16,18,20,22 * * 1-5`). Testar canal: POST `warmup-alert` body `{"test":true}`.
  - ✅ **jitter de horário** (28/07) — intervalo por caixa sorteado 8–35 min (era fixo 15) + cron 20→10 min; envios de uma caixa deixam de bater sempre no mesmo minuto.
- **Fase 3 (por último):** resgate de spam via IMAP (marcar "não é spam" / mover pra inbox) + loop de inbox-placement.
- **Discord:** 2 webhooks nos edge secrets — `DISCORD_WEBHOOK_URL` (geral/BR) e `DISCORD_WEBHOOK_URL_US` (US). Mapeados via a sonda `discord-probe` (já NEUTRALIZADA, 410; remover pelo painel).

## 8. Decisões (Karime, 27–28/07)
Aquecer **todos** (`warmup_active=true`) · ramp a critério (§4) · **incluir** sementes Gmail/Outlook (Fase 2) · **build caseiro** (aquece a via Resend real, ao contrário do warm-up do lemlist que aquece a infra deles) · Fase 3 (IMAP) por último.
