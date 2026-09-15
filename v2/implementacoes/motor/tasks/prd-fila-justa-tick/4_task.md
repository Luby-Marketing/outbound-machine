# Tarefa 4.0: Alerta de estagnação `campaign_starved` no `ob_engine_alerts`

## Visão geral

Fechar o buraco de "parada silenciosa": detectar **campanha ativa + matrículas vencidas + caps disponíveis + 0 envio real por ≥3h dentro da janela** e emitir alerta no canal de saúde existente (Discord), nomeando a campanha, a condição e desde quando. Pega **carona no cron jobid 38** (`*/15`) e no pipeline `ob_alert_reconcile` → `ob-engine-alert` — **sem cron, edge ou segredo novos**. Cobre a **Feature 4** do PRD. Independente das Etapas 1/2 (função distinta), mas costuma subir junto com a 3.0.

<skills>
### Conformidade com skills

Não há `@.claude/skills` no repo (skills no plugin `outbound-campaigns` e em `~/.claude`). Aplicáveis:

- `outbound-campaigns:motor-outbound-base` — `references/contrato-motor.md` (a verdade de envio LinkedIn é `li_outbox.connection_sent_at`, **não** o `dispatched` do tick).
- `.claude/agents/task-reviewer.md` — review ao fim da tarefa.
</skills>

<requirements>
- `ob_engine_alerts()` é um **`union all` único** → estendê-lo é **reescrever a função inteira** (lição do engajamento). Adicionar o ramo `campaign_starved:<campaign_id>`.
- Condição de disparo: `active` + **em janela** (`isodow between 1 and 5` + janela por hora) + **fila vencida** + **caps disponíveis** + **0 envio real ≥ 3h**. Envio real = `li_outbox.connection_sent_at` / `email_sent` — **nunca** o contador `dispatched`.
- Ramo **defensivo**: não pode derrubar o `union all`; reusar as guardas dos ramos existentes.
- **Dedup "caiu→voltou"** via `ob_alert_reconcile` + `ob_alert_state`/`ob_alert_log`, com a chave `campaign_starved:<id>`. ⚠️ Qualquer varredura de `ob_alert_log` filtra **por `alert_key`**, nunca por `transition` (log é multi-subsistema).
- Mensagem em **pt-BR**, autoexplicativa, **sem PII** além de nome da campanha + contagens (ex.: *"Campanha '<nome>' PARADA há 3h: 42 matrículas vencidas, limite disponível, 0 envios na janela"*).
- **Limiar: 3h** (decisão do usuário). Sem segredo/destino/edge novos.
- **Espelhar** em `v2/implementacoes/motor/ob_engine_alerts_campanha_parada.sql`; reconferir a **contagem de ramos** do `union all` pós-reescrita.
</requirements>

## Subtarefas

- [x] 4.1 Reler a definição viva de `ob_engine_alerts` (`fase2/ob_engine_alerts.sql` + `engajamento/012_ob_eng_alerts.sql`) e **contar** os ramos do `union all`. → conferido contra o banco (`pg_get_functiondef`): **13 ramos** (12 `union all`); a definição viva é a do `012`.
- [x] 4.2 Escrever o ramo `campaign_starved` (janela + fila vencida + caps + 0 envio real ≥3h) sobre `ob_campaign_health`/`ob_sender_health`. → envio real por `ob_campaign_health.last_dispatch_at`; janela por campanha via `ob_in_window`; ancora extra `next_run_soonest<now()-3h` contra falso susto de cold-start; caps pelo sender **fixado** na matrícula vencida.
- [x] 4.3 Garantir o dedup no `ob_alert_reconcile` (chave `campaign_starved:<id>`) e a mensagem pt-BR sem PII. → dedup "caiu→voltou" herdado do `ob_alert_reconcile('engine')` (chave única por campanha); mensagem "PARADA há Xh: N matrículas vencidas, limite disponível, 0 envios na janela" (nome + contagens, sem PII).
- [x] 4.4 Publicar a **reescrita completa** da função (defensiva) e espelhar em `motor/ob_engine_alerts_campanha_parada.sql`. → migration `ob_engine_alerts_campaign_starved_v1`; **14 ramos** conferidos no banco; detector devolve **0** `campaign_starved` agora (sem alerta-surpresa no próximo cron).
- [x] 4.5 Testes (unitários e de integração). → `motor/ob_engine_alerts_campanha_parada.test.sql`, **14/14 PASS** (transação que aborta; zero resíduo).

## Detalhes de implementação

Ver `techspec.md` → **"Visão dos componentes"** (`ob_engine_alerts` como `union all` único; reuso de `ob_alert_reconcile`/`ob_alert_state`/`ob_alert_log`, cron jobid 38) e **"Pontos de integração › Discord"** (formato da mensagem, sem PII). Runbook: `fase2/ALERTAS-MOTOR-RUNBOOK.md`. **Não reproduzir o `union all` aqui** — a definição viva é a fonte da verdade.

## Critérios de sucesso

- Dispara **só** com `active` + em janela + fila vencida + caps disponíveis + **0 envio real ≥3h**.
- **Não** dispara fora da janela, com sender no teto (`cap_reached`), nem em audiência toda 1º grau.
- `reconcile` emite **"voltou"** quando a campanha volta a enviar.
- Nenhum ramo existente do `union all` quebrado; a **contagem de ramos** confere pós-reescrita.
- Mensagem em pt-BR, autoexplicativa, legível em texto puro (ex.: "PARADA há 3h"), sem PII além de nome + contagens.

## Testes da tarefa

- [x] **Testes unitários** (SQL, fixtures) — dispara apenas no combo exato; não dispara nos três negativos (fora de janela / `cap_reached` / toda 1º grau); `reconcile` emite "voltou". → asserções 01–11 (positivo LI + e-mail e 8 negativos) e 12–14 (reconcile abre/idempotente/voltou).
- [x] **Testes de integração** — o alerta percorre o pipeline (`ob_engine_alerts` → `ob_alert_reconcile`) e **limpa** quando a campanha volta a enviar; varredura de `ob_alert_log` por `alert_key`. → asserções 12–14; limpeza recortada por `alert_key` (nunca por `transition`). O trecho `ob-engine-alert → Discord` não é exercido para não postar de verdade no canal (validação em janela real fica na 5.0).
- [ ] **Testes E2E** — o fluxo do operador (recebe e vê limpar) é consolidado na Tarefa 5.0.

## Arquivos relevantes

- **Função viva `public.ob_engine_alerts`** — alvo (fonte da verdade).
- `v2/implementacoes/fase2/ob_engine_alerts.sql` + `engajamento/012_ob_eng_alerts.sql` — definição viva.
- `fase2/ob-engine-alert.index.ts` + `fase2/ALERTAS-MOTOR-RUNBOOK.md` — edge/pipeline e runbook.
- **Novo snapshot:** `v2/implementacoes/motor/ob_engine_alerts_campanha_parada.sql`.
- Reutilizados: `ob_campaign_health`, `ob_sender_health`, `ob_alert_reconcile`, `ob_alert_state`, `ob_alert_log`, cron jobid 38.
