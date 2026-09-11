# Alertas de saúde do MOTOR ob_* (heartbeat) — RUNBOOK

> **🟢 NO AR desde 28/07/2026.** Notifica no **Discord** quando o motor `ob_*` tem problema, no
> modelo **"caiu → voltou"**: só posta na **abertura** de uma condição e na **recuperação** dela
> (nunca repete a cada ciclo). Card Trello: **Luby outbound machine** (`6a4291269e0f9913ae714dea`).
> Supabase *nearsmart* `pbvjsixlqnuzcnqahbxu`. Canal: env `DISCORD_WEBHOOK_URL` (geral/BR).
> Não confundir com os alertas do **warm-up** (`warmup-alert`/`warmup_health_alerts`), que são separados.
>
> **Atualizado em 2026-09-10 (tarefa 8.0 do engajamento):** o mesmo pipeline passou a cobrir as
> **rotinas de engajamento** (`ob_eng_*`), em duas faixas — as 3 condições `eng_*` de saúde/erro
> (abaixo) e uma faixa nova de **ciclo de vida** (one-shot). Sem cron novo e sem edge nova.

## Como funciona
1. Cron **`ob_engine_alert`** (jobid 38, `*/15 * * * *`) chama a edge **`ob-engine-alert`** (gate `x-li-secret`).
2. A edge chama a RPC **`ob_engine_alert_reconcile()`**, que:
   - roda o detector **`ob_engine_alerts()`** (conjunto de problemas AGORA; 0 linhas = saudável),
   - faz o **diff** contra `ob_alert_state` (o que já estava aberto),
   - devolve só as **transições** (`open` / `recover`), atualiza o estado e loga em `ob_alert_log`.
3. A edge posta no Discord só as transições com **`notify=true`** (embed vermelho=erro / amarelo=warn / verde=recuperado).
4. **Em seguida, no mesmo ciclo,** a edge varre os eventos de **ciclo de vida** do engajamento que
   ainda não chegaram ao Discord (`ob_eng_lifecycle_claim()`) e posta os pendentes — é a
   **retentativa** da faixa 2. Ver a seção *Ciclo de vida* abaixo.

**Robustez:** se o Discord falhar na hora de uma abertura, a edge desfaz aquela abertura no `ob_alert_state`
para ela **reabrir** no próximo ciclo (não perde alerta). Na faixa 2 a simetria é exata: a edge
*reivindica* o evento antes de postar e, se o Discord recusar, chama `ob_eng_lifecycle_unclaim()` —
o evento volta para a fila e sai no ciclo seguinte. Dois detalhes que o review da 8.0 acrescentou: o
`fetch` **lança** em falha de rede (que é como o Discord costuma cair visto de uma edge), então ele
roda dentro de `try/catch` com timeout de 15s — sem isso o throw matava a request antes do desfazer, e
o evento ficava com `posted_at` carimbado sem embed nenhum. E o desfazer é **parcial por lote de 10**:
o que o Discord já aceitou fica postado, senão o ciclo seguinte duplicaria esses embeds. Quando o POST das transições falha, a edge **não
tenta** a faixa 2 no mesmo ciclo (o Discord acabou de recusar; reivindicar para devolver seria churn).

## Condições (13) e o que notifica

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
| 10 | `batch_stuck` | 🔴 sim | ≥1 linha em `email_outbox.status='batching'` há >45min, em dia útil (cron `ob_drain_email` / edge `email-push-batch`) |
| 11 | `eng_account_down:<conta>` | 🔴 sim | conta de rotina **ativa** com alvo `active` esperando por ela e um de **três** defeitos: PAUSADA em `li_senders`, DESCONECTADA nas 24h, ou com o **balde de leitura morto** (`read_tokens < 1` e `read_tokens_refilled_at` nulo — nesse estado ela nunca varre) |
| 12 | `eng_error:<rotina>` | 🔴 sim | **taxa** de falha de reação ≥30% com ≥5 tentativas nas últimas 2h, **agregada por rotina**, lida do append-only `ob_eng_events` e **ignorando os no-op do RF-15** (`payload->>'noop'` não nulo) |
| 13 | `eng_stale:<rotina>` | 🔴 sim | rotina `active` há >4h, janela da **mesma** conta aberta **agora e** há ≥4h hoje, publicação aprovada e nunca tentada esperando, cota do dia sobrando — e **nenhuma reação há 4h** |

**Falhas de envio individuais (1-3) NÃO notificam** (pedido da Karime — lotariam o Discord). Ficam
**registradas** em `ob_alert_state`/`ob_alert_log` e, na origem, em `ob_enrollments` (`status`, `error_at`, `error_reason`).
O mesmo valor vale para **reação**: falha individual não posta nada — só o agregado da condição 12.
Notificação *por reação* está **fora do escopo** pelo PRD do engajamento.

**A condição 10 já estava no banco e não estava neste documento** (achado da 8.0): o runbook dizia 9
condições e `ob_engine_alerts()` tinha 10. Conferir a definição viva antes de confiar na tabela.

### Por que as 3 condições do engajamento erram para MENOS
Este canal é 🔴. Alarme falso não é barulho — é perda de confiança no canal, e depois do terceiro
"não era nada" ninguém abre. No engajamento o silêncio **legítimo** é o caso comum (RF-15: "sem ação
não é erro"): lead que não publica, teto do dia consumido (RF-07 *adia*), janela fechada, alvo
exaurido. Por isso:

- **`eng_account_down` não é redundante com a 4.** A condição 4 exige `flag='disconnected_recent'`, e
  esse flag do `ob_sender_health` só existe quando `li_senders.active = true`. Conta **pausada** cai em
  `'inactive'`; e a 5 (`inactive_with_queue`) conta fila em `ob_enrollments`, que rotina de engajamento
  **não tem** (ela é standalone). Antes da 11, pausar um sender deixava a rotina muda para sempre, sem
  um único alerta. Para uma conta desconectada as duas disparam — overlap deliberado: a 4 diz "a conta
  caiu", a 11 diz "a rotina X está cega e N leads esperam". O **terceiro** motivo (balde morto) é o
  que fecha o buraco de uma conta **recém-adicionada**: `read_tokens` e `read_tokens_refilled_at` são
  nullable e sem default, e o `ob_li_reserve_read` só escreve quando o saldo já é ≥1 — sendo ele o
  único escritor do `refilled_at`. Conta nova fica com saldo 0 **para sempre**: nunca varre, nunca
  reage, e antes disto nada alertava (ela está `active` e conectada, e o `eng_stale` exige fila
  aprovada, que só existe se a varredura rodou).
- **`eng_error` vem de `ob_eng_events`, não do ledger.** O ledger é reescrito no retry, então um
  `failed` que virou `reacted` desaparece dele. O piso de 5 tentativas existe para matar o "1 de 1 =
  100%". **Não confundir com a meta do PRD** (falha < 5%): aquela se mede na rotina inteira
  (`ob_eng_health.failure_pct`, que o `ob_eng_status` devolve); esta é operacional, em 2h, e existe
  para apontar conta restrita ou segredo quebrado. E **no-op do RF-15 não é falha**: a `unipile-push`
  devolve 200 em `account_unavailable`/`post_not_found` mas grava `failed` no ledger — sem o filtro por
  `payload->>'noop'`, conta desconectada daria 100% e um lead que apagou os posts abriria 🔴 sem
  defeito nenhum.
- **`eng_stale` é a sentinela de morte silenciosa** — cron desagendado, edge quebrada, segredo
  trocado, balde de leitura nunca semeado. Nenhum desses dá erro em lugar nenhum. Ela só abre com
  trabalho **comprovadamente** na fila; o predicado é de propósito mais estrito que o do
  `ob_eng_tick`, e o `detail` aponta conta com o balde morto. **Mas ela não vigia a varredura**, e isso
  é estrutural: a fila que ela exige é PRODUZIDA pela varredura, então uma varredura que nunca roda
  deixa a fila vazia e a condição muda. Quem cobre esse lado é a 11 (terceiro motivo) — uma condição
  que depende do produto de uma etapa não pode vigiar aquela etapa.

## A sacada: o warm-up é a sonda end-to-end do e-mail
O loop do warm-up manda via Resend o tempo todo e recebe de volta pelo `email-inbound` (Resend Receiving).
O `warmup_log` registra os dois lados — `open`=envio, `reply`=processado pelo email-inbound. Por isso os
sinais de **webhook inbound mudo** (6) e **Resend com falha** (9) saem **sem editar o `email-inbound`**
(edge crítico). Único edge tocado: **`warmup-send` v3**, que passou a carimbar `sent_at` nas FALHAS
(pra o `resend_down` contar falhas com timestamp).

**Gotcha:** "sem envio de warm-up há X min" NÃO serve pra `resend_down` — o warm-up cumpre a cota diária
e para de propósito. Por isso o `resend_down` conta **falhas**, não ausência de sucesso.

## Faixa 2 — ciclo de vida da rotina de engajamento (one-shot)

Começar, pausar, parar e encerrar uma rotina **não são problemas, são decisões** — não têm "abriu" e
"recuperou". Então não passam pelo reconcile: saem **uma vez**, em embed **azul**, no ato do gesto.

| Evento | `alert_key` | Quem grava | Posta? |
|---|---|---|---|
| iniciar | `eng_lifecycle:activated:<rotina>` | `ob_eng_activate` | ▶️ sim |
| pausar | `eng_lifecycle:paused:<rotina>` | `ob_eng_stop` (modo `pausar`) | ⏸️ sim |
| parar | `eng_lifecycle:stopped:<rotina>` | `ob_eng_stop` (modo `encerrar`) | ⏹️ sim |
| encerrar por duração | `eng_lifecycle:completed:<rotina>` | `ob_eng_tick` (RF-13) | 🏁 sim |
| editar | `eng_lifecycle:edited:<rotina>` | os três `ob_eng_edit_*` | **não** — é auditoria |

**`edited` não posta, e isso é decisão explícita:** ele sai em toda edição de duração, reação, teto,
conta e lead; postar viraria spam a cada ajuste. A lista de quem posta vive em **um lugar só**,
`ob_eng_lifecycle_notifiable()` — lida tanto por quem dispara quanto por quem varre.

**Como chega lá:** `ob_eng_lifecycle_log()` grava a linha em `ob_alert_log` (`transition='fired'`,
`severity='info'`) e, se o evento for notificável, dispara `net.http_post` para a edge com
`{"mode":"event"}`. O corpo **não carrega o evento** — a edge lê as linhas pendentes do próprio
`ob_alert_log`, então o embed nunca pode divergir da auditoria.

- **A auditoria nunca depende do Discord.** O insert acontece sempre; webhook fora do ar só deixa
  `posted_at` NULL, e o ciclo de 15 min reenvia. Falha ao enfileirar também não derruba o gesto — um
  pause tem de pausar de qualquer jeito (o aviso vai para o log do Postgres).
- **`ob_alert_log.posted_at` só significa algo para estas linhas.** Outros subsistemas (`ob_bounce_watch`,
  `ob_bounce_guard`) também gravam `transition='fired'` nesta tabela e ficam com `posted_at` NULL de
  propósito — quem posta aquelas é outro código. É por isso que a claim filtra por
  `alert_key like 'eng_lifecycle:%'` e **nunca** por `transition='fired'` sozinho.
- **Eventos com mais de 24h não são entregues.** Um "rotina pausada" que chega três dias depois não é
  alerta, é confusão; se o Discord passar o dia fora, esses eventos ficam só na auditoria.

## Comandos
- **Testar o canal:** `POST /functions/v1/ob-engine-alert` body `{"test":true}` (header `x-li-secret`).
  ⚠️ **posta de verdade** no canal.
- **Ver problemas agora:** `select * from ob_engine_alerts();`
- **Ver abertos:** `select * from ob_alert_state order by opened_at;`
- **Histórico (caiu/voltou):** `select ts, transition, alert_key, detail from ob_alert_log order by ts desc limit 50;`
- **Ciclo de vida pendente de Discord:**
  ```sql
  select id, ts, alert_key, title from ob_alert_log
   where transition='fired' and posted_at is null
     and starts_with(alert_key,'eng_lifecycle:') order by ts;
  ```
  (`edited` aparece aqui para sempre — é auditoria, não fila.)
- **Forçar o reenvio do ciclo de vida:** `POST /functions/v1/ob-engine-alert` body `{"mode":"event"}`.
  É idempotente: posta só o que ainda não foi postado.
- **Pausar os alertas:** `select cron.unschedule('ob_engine_alert');`
- **Mudar de canal:** setar env `OB_ENGINE_ALERT_DISCORD_WEBHOOK` na edge (default = `DISCORD_WEBHOOK_URL`).
- **Ajustar limiares:** editar `ob_engine_alerts()` (as 2h de "webhook mudo", >26h de campanha stale, ≥2 falhas do Resend,
  os ≥5/30% do `eng_error`, as 4h do `eng_stale`, etc.).

## Peças / fontes (repo `v2/implementacoes/`)
- `fase2/ob_engine_alerts.sql` — tabelas `ob_alert_state`/`ob_alert_log` + histórico das condições. ⚠️ **o detector ali é o de 9 condições, de 29/07: NÃO reaplique** (apagaria 4 condições vivas). O detector vivo é o do `012`.
- `fase2/ob_alert_reconcile_unified.sql` — o reconcile genérico por `source` (motor + warm-up).
- `fase2/ob-engine-alert.index.ts` — edge **v6**: transições + modo de evento (`{"mode":"event"}`) + varredura de retentativa.
- `fase2/warmup-send.index.ts` — v3 (carimba `sent_at` nas falhas).
- `engajamento/012_ob_eng_alerts.sql` — as 3 condições `eng_*`, `posted_at`, a whitelist e claim/unclaim.
- `engajamento/012_ob_eng_alerts.test.sql` — 60 asserções (banco) · `engajamento/ob-engine-alert.unit.test.mjs` — 32 (edge, webhook mockado).
- Reusa views existentes: `ob_sender_health`, `ob_campaign_health` (Fase 1 de métricas) e `ob_eng_health` (engajamento).
