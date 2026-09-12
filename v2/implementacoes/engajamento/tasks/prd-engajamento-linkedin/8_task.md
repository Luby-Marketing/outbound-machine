# Tarefa 8.0: Alertas Discord — saúde/erro + ciclo de vida

## Visão geral

Estender o **pipeline de alertas do motor já existente** (não criar cron/edge novos) para cobrir a rotina de engajamento, em duas faixas: **saúde/erro (reconcile)** — novas condições `eng_*` no detector `ob_engine_alerts()`, no modelo "caiu→voltou" (`ob_alert_state`/`ob_alert_log`); e **ciclo de vida (one-shot)** — um **modo de evento** na edge `ob-engine-alert` que emite um embed único ao **iniciar/pausar/parar/encerrar**. *(O evento "desfazer" saiu com o RF-11 em 2026-09-09 — ver `prd.md` § Fora do escopo.)* Observabilidade operacional apenas — notificação *por reação* fica **fora de escopo** (PRD).

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — `ALERTAS-MOTOR-RUNBOOK.md`, padrão "caiu→voltou", `ob_sender_health`, gate `x-li-secret`.
- **`supabase`** — deploy da edge, `pg_cron` existente (jobid 38), Vault/Edge Secret do webhook.
- **`vitest`** / **`testing-boss`** — simular conta caída, taxa de falha > limiar, embeds de ciclo de vida (mock do webhook).
</skills>

<requirements>
- **Reconcile (saúde/erro)** — adicionar ao `ob_engine_alerts()` as condições:
  - `eng_account_down:<conta>` (🔴, via `ob_sender_health`);
  - `eng_error:<rotina>` (🔴, **taxa** de falha de reação > limiar em 2h — **agregado, nunca por ação**);
  - `eng_stale:<rotina>` (🔴, rotina ativa na janela sem reação há > X h).
  - Devem **abrir e recuperar** como as demais (diff em `ob_alert_state`).
- **Ciclo de vida (one-shot)** — **iniciar / pausar / parar / desfazer / encerrar-por-duração** emitem **1 embed** (azul/info) no ato, chamados pelas RPCs `ob_eng_*` via **modo de evento** da edge `ob-engine-alert`, com registro em `ob_alert_log` (auditoria). **Não** usa reconcile.
- **Reúso total** do pipeline `ob_engine_alert` (cron jobid 38 `*/15`, `ob_engine_alert_reconcile()`); **sem** edge/cron novos.
- Respeitar o **anti-spam**: falhas individuais de reação **não** postam (só o agregado por limiar).
- Webhook por env `OB_ENGINE_ALERT_DISCORD_WEBHOOK` (fallback `DISCORD_WEBHOOK_URL`; por mercado via `li_market_config`); validar canal com `{"test":true}` sem postar de verdade nos testes.
</requirements>

## Subtarefas

- [x] 8.1 Estender `ob_engine_alerts()` com as condições `eng_account_down`/`eng_error`/`eng_stale` (abrir/fechar). — detector de 10 para 13 condições (migration `ob_eng_alerts_v1`); as 10 do motor reproduzidas sem alteração, conferidas contra a definição viva antes de aplicar.
- [x] 8.2 Adicionar o **modo de evento** (one-shot) na edge `ob-engine-alert` + registro em `ob_alert_log`. — edge **v6**: `{"mode":"event"}`, embed azul com ícone por gesto, `ob_alert_log.posted_at` como prova de entrega, `claim`/`unclaim` para reivindicar-antes-de-postar e varredura de retentativa no próprio ciclo do cron.
- [x] 8.3 Ligar as emissões de ciclo de vida nas RPCs `ob_eng_*` (iniciar/pausar/parar/encerrar). — `ob_eng_lifecycle_log` passou a avisar a edge por `pg_net`; o `ob_eng_tick` abandonou o INSERT próprio e usa o mesmo helper (`p_source='ob_eng_tick'`), então o `completed` do RF-13 também notifica. `edited` **não** notifica, por decisão registrada.
- [x] 8.4 Validar canal (`{"test":true}`) e conferir o modelo "caiu→voltou" no `ob_alert_state`. — **canal validado** em 2026-09-10 20:03 UTC com autorização explícita da Karime: `{"ok":true,"test":true,"posted":true,"discord_status":204}`. **"caiu→voltou" verificado** no bloco 6 da suíte (abre, não repete no 2º ciclo, recupera, e a linha sai do `ob_alert_state`). O modo de evento foi exercitado contra a edge viva com a fila vazia (HTTP 200, `claimed:0`) — zero mensagem postada nesse teste.
- [x] 8.5 Escrever e rodar os testes (reconcile + ciclo de vida, com webhook mockado). — `012_ob_eng_alerts.test.sql` **60/60 PASS** (banco, sem resíduo) e `ob-engine-alert.unit.test.mjs` **32/32 PASS** (edge de produção carregada no Node, webhook e supabase-js mockados, com guarda de contagem). Reconfirmadas depois do patch no tick: 6.0 **77/77**, teto duro **12/12**, 7.0 **93/93** (esta só passou depois de corrigir o `v_ts2`, que faltava no arquivo versionado).
- [x] 8.6 *(acrescentada pelo review)* Corrigir os achados — 1 crítico, 4 major, 5 minor. Detalhe nos contratos **#92 a #95** do README do engajamento; resumo em `tasks.md`. Migration `ob_eng_alerts_v2_review`, edge **v7**, +7 asserções no banco e +5 na edge.

## Detalhes de implementação

Ver `techspec.md` § "Componentes modificados" (`ob_engine_alerts()` + `ob-engine-alert`) e § "Monitoramento e observabilidade" (duas faixas). Estender `../../../../../v2/implementacoes/fase2/ob_engine_alerts.sql` e `.../fase2/ob-engine-alert.index.ts`; seguir `.../fase2/ALERTAS-MOTOR-RUNBOOK.md`. **Não reproduzir a implementação.**

## Critérios de sucesso

- Conta caída e taxa de falha > limiar **abrem** alerta e depois **recuperam** (diff em `ob_alert_state`), sem repetir por ciclo.
- `eng_error` só dispara no **agregado** (2h); falhas individuais nunca postam.
- Iniciar/parar/desfazer/encerrar emitem **um** embed de ciclo de vida e gravam em `ob_alert_log`.
- Nenhuma notificação *por reação* é emitida (respeita o PRD).
- Nenhum cron/edge novo criado (reúso do jobid 38 / `ob-engine-alert`).

## Testes da tarefa

- [x] **Testes unitários** — detector abre/fecha cada condição `eng_*` conforme thresholds; modo de evento monta o embed correto por tipo de ciclo de vida. *(32/32 na edge + os blocos 3–5 e 7 das 60 do banco; cada limiar testado nas duas bordas — 4 falhas em 4 não abre, 2 em 5 abre, 1 em 5 não abre — e cada achado do review com o lado positivo ao lado do negativo, para nenhuma asserção passar por vacuidade.)*
- [x] **Testes de integração** — simular conta caída + taxa de falha > limiar → `ob_engine_alerts()` abre e depois recupera; disparar iniciar/parar/encerrar → embed de ciclo de vida (mock do webhook, **sem** postar). Conferir `ob_alert_state`/`ob_alert_log`. *(bloco 6: `ob_alert_reconcile('engine')` abre, não repete no 2º ciclo, recupera e limpa o estado. Nenhum embed real foi postado: o `net.http_post` é transacional e a suíte aborta.)*
- [x] **Testes E2E** — n/a isolado. *(o que dava para fechar ponta a ponta sem postar foi feito: `{"mode":"event"}` contra a edge viva com a fila vazia → HTTP 200, `claimed:0`, zero mensagem no Discord.)*

## Arquivos relevantes

- `../../012_ob_eng_alerts.sql` — **onde as condições `eng_*` e a
  faixa de ciclo de vida realmente ficaram.** O enunciado mandava estender o `fase2/ob_engine_alerts.sql`,
  mas o detector é uma função sql de um `union all` só: não há como acrescentar sem reescrever o corpo
  inteiro, então a definição viva passou a ser esta — e o arquivo de 29/07 ganhou um aviso em bloco,
  porque **reaplicá-lo apagaria as 3 condições novas e o `batch_stuck`**.
- `.../fase2/ob_engine_alerts.sql` — histórico das 9 condições originais. ⚠️ **não reaplique.**
- `../../../../../v2/implementacoes/fase2/ob-engine-alert.index.ts` — **modificado** (modo de evento,
  varredura de retentativa, `try/catch` + timeout no fetch, desfazer parcial). Edge **v7** no ar.
- `.../engajamento/009_ob_eng_tick.sql` — **patch de uma linha**: o INSERT próprio em `ob_alert_log`
  virou chamada ao `ob_eng_lifecycle_log` (um escritor só).
- `.../engajamento/011_ob_eng_ops.sql` — o helper de 4 parâmetros ali está **superseded**; aviso no topo
  do bloco, porque recriar a sobrecarga só falha **em runtime**.
- `.../fase2/ALERTAS-MOTOR-RUNBOOK.md` — padrão "caiu→voltou", canais, comandos — **atualizado** (13
  condições + a faixa de ciclo de vida).
- Reúso, sem tocar: `ob_alert_state`, `ob_alert_log`, `ob_sender_health`, `ob_eng_health`, cron jobid 38.
