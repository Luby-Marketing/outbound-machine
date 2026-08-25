# Alertas de saúde do MOTOR ob_* (heartbeat) — RUNBOOK

> **🟢 NO AR desde 28/07/2026.** Notifica no **Discord** quando o motor `ob_*` tem problema, no
> modelo **"caiu → voltou"**: só posta na **abertura** de uma condição e na **recuperação** dela
> (nunca repete a cada ciclo). Card Trello: **Luby outbound machine** (`6a4291269e0f9913ae714dea`).
> Supabase *nearsmart* `pbvjsixlqnuzcnqahbxu`. Canal: env `DISCORD_WEBHOOK_URL` (geral/BR).
> Não confundir com os alertas do **warm-up** (`warmup-alert`/`warmup_health_alerts`), que são separados.

## Como funciona
1. Cron **`ob_engine_alert`** (jobid 38, `*/15 * * * *`) chama a edge **`ob-engine-alert`** (gate `x-li-secret`).
2. A edge chama a RPC **`ob_engine_alert_reconcile()`**, que:
   - roda o detector **`ob_engine_alerts()`** (conjunto de problemas AGORA; 0 linhas = saudável),
   - faz o **diff** contra `ob_alert_state` (o que já estava aberto),
   - devolve só as **transições** (`open` / `recover`), atualiza o estado e loga em `ob_alert_log`.
3. A edge posta no Discord só as transições com **`notify=true`** (embed vermelho=erro / amarelo=warn / verde=recuperado).

**Robustez:** se o Discord falhar na hora de uma abertura, a edge desfaz aquela abertura no `ob_alert_state`
para ela **reabrir** no próximo ciclo (não perde alerta).

## Condições (9) e o que notifica

| # | alert_key | Notifica? | Dispara quando |
|---|---|---|---|
| 1 | `send_error:linkedin` | ❌ registra | enrollments em `error` (conta LI) nas últimas 2h |
| 2 | `send_error:email` | ❌ registra | enrollments em `error` (sender e-mail) nas últimas 2h |
| 3 | `email_bounce` | ❌ registra | enrollments em `bounced` nas últimas 2h |
| 4 | `li_account_down:<conta>` | 🔴 sim | `ob_sender_health` flag `disconnected_recent` (conta Unipile caiu) |
| 5 | `sender_stuck:<canal>:<conta>` | 🟡 sim | `ob_sender_health` flag `inactive_with_queue` (sender off com fila) |
| 6 | `webhook_silent:email_inbound` | 🔴 sim | warm-up **enviando** (open<45min) mas **0 respostas** processadas há 2h |
| 7 | `webhook_silent:unipile` | 🔴 sim | `li_webhook_raw` sem evento há >6h (com campanha LI ativa, janela útil) |
| 8 | `campaign_stale:<id>` | 🔴 sim | campanha ativa com `flow_flag='stale_gt_26h'` (sem dispatch há >26h) |
| 9 | `resend_down` | 🔴 sim | ≥2 falhas de envio de warm-up (via Resend) em 30min |

**Falhas de envio individuais (1-3) NÃO notificam** (pedido da Karime — lotariam o Discord). Ficam
**registradas** em `ob_alert_state`/`ob_alert_log` e, na origem, em `ob_enrollments` (`status`, `error_at`, `error_reason`).

## A sacada: o warm-up é a sonda end-to-end do e-mail
O loop do warm-up manda via Resend o tempo todo e recebe de volta pelo `email-inbound` (Resend Receiving).
O `warmup_log` registra os dois lados — `open`=envio, `reply`=processado pelo email-inbound. Por isso os
sinais de **webhook inbound mudo** (6) e **Resend com falha** (9) saem **sem editar o `email-inbound`**
(edge crítico). Único edge tocado: **`warmup-send` v3**, que passou a carimbar `sent_at` nas FALHAS
(pra o `resend_down` contar falhas com timestamp).

**Gotcha:** "sem envio de warm-up há X min" NÃO serve pra `resend_down` — o warm-up cumpre a cota diária
e para de propósito. Por isso o `resend_down` conta **falhas**, não ausência de sucesso.

## Comandos
- **Testar o canal:** `POST /functions/v1/ob-engine-alert` body `{"test":true}` (header `x-li-secret`).
- **Ver problemas agora:** `select * from ob_engine_alerts();`
- **Ver abertos:** `select * from ob_alert_state order by opened_at;`
- **Histórico (caiu/voltou):** `select ts, transition, alert_key, detail from ob_alert_log order by ts desc limit 50;`
- **Pausar os alertas:** `select cron.unschedule('ob_engine_alert');`
- **Mudar de canal:** setar env `OB_ENGINE_ALERT_DISCORD_WEBHOOK` na edge (default = `DISCORD_WEBHOOK_URL`).
- **Ajustar limiares:** editar `ob_engine_alerts()` (as 2h de "webhook mudo", >26h de campanha stale, ≥2 falhas do Resend, etc.).

## Peças / fontes (repo `v2/implementacoes/fase2/`)
- `ob_engine_alerts.sql` — tabelas `ob_alert_state`/`ob_alert_log` + RPCs `ob_engine_alerts()` e `ob_engine_alert_reconcile()`.
- `ob-engine-alert.index.ts` — edge (posta as transições; `{"test":true}` valida canal).
- `warmup-send.index.ts` — v3 (carimba `sent_at` nas falhas).
- Reusa views existentes: `ob_sender_health`, `ob_campaign_health` (Fase 1 de métricas).
