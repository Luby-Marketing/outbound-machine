# Tarefa 5.0: Validação comportamental E2E, prova de 0% de desperdício e fechamento

## Visão geral

Consolidar a prova dos objetivos do PRD com a correção inteira no ar (Etapas 1 e 2 + alerta). Como **não há frontend**, o "E2E" é **comportamental** — Playwright **não se aplica** (registrar honestamente) — e percorre os dois fluxos do PRD: (1) o analista ativa a campanha e vê envios em minutos no `status-campanha-outbound`; (2) o operador recebe o alerta de estagnação e o vê **limpar** quando a campanha volta a enviar. Fecha com a prova de **0% de desperdício** (`selected_not_sendable=0`), **ritmo idêntico** por conta e **idempotência/conformidade**, mais o review via `task-reviewer`.

<skills>
### Conformidade com skills

Não há `@.claude/skills` no repo (skills no plugin `outbound-campaigns` e em `~/.claude`). Aplicáveis:

- `outbound-campaigns:status-campanha-outbound` — o fluxo do analista (envios começando em minutos).
- `outbound-campaigns:motor-outbound-base` — `references/contrato-motor.md` (idempotência, gates, verdade de envio).
- `.claude/agents/task-reviewer.md` — **review final** desta feature.
</skills>

<requirements>
- **E2E comportamental** (sem frontend; Playwright n/a — registrar honestamente).
- **Fluxo do analista:** campanha `paused → active` com alvo elegível → envios em minutos, visíveis no `status-campanha-outbound`; cold-start **≤15 min**.
- **Fluxo do operador:** observar a condição de estagnação → alerta no Discord → campanha volta a enviar → alerta **limpa**.
- **Prova de 0% de desperdício:** `selected_not_sendable=0` em ciclo real; e **ritmo por conta idêntico** antes×depois (comparador da Tarefa 1.0).
- **Idempotência e conformidade:** sem envio duplicado; gates de supressão, descadastro/one-click, aceite de convite, 1º grau e lista de bloqueio de empresas **intactos**.
- Confirmar que os **3 snapshots** `motor/*.sql` batem com as funções vivas.
- **Review** via `.claude/agents/task-reviewer.md`.
</requirements>

## Subtarefas

- [~] 5.1 Cold-start **≤15 min** provado por **construção + propriedade de ordenação verificada ao vivo** (tick ≤10 min + Etapa 2 prio=0 p/ pronto + Etapa 1 lote não-diluído; 0 campanhas violando pronto→preparo). Medição de relógio (`invites_pos_fix=0` hoje — contas LinkedIn em `cap_reached`, pacing correto): o **experimento controlado `paused→active`** exige envio real e o PRD veta reativar campanha existente ⇒ **pendente de autorização** (não é decisão minha). Ver `smoke-tests.md §5.1`.
- [~] 5.2 Fire→clear provado pela **suíte 4.0** (`campanha-parada.test.sql` 14/14, txn que aborta: abre → `reconcile` guarda em `ob_alert_state` → sem spam → "voltou" limpa) + **pipeline vivo agora** (cron 38 21:00 `succeeded`; `open`/`recover` reais da condição-irmã `campaign_stale` nas últimas 48h, mesmo edge→Discord). `campaign_starved` **saudável (0 aberto)**. Forçar fire **real no Discord** ⇒ pendente de autorização. Ver `§5.2`.
- [x] 5.3 **0% de desperdício** (`selected_not_sendable=0` email/li/all; `dispatched=0`) e **ritmo idêntico** (pico/hora ≤ baseline em Daniel 16, Alon 16, Rodrigo 14, Tiago 12; caps intactos, pacing ativo). Ver `§5.3`.
- [x] 5.4 **Idempotência**: 0 pares `(enr,step)` duplicados em `email_outbox`, 0 em `li_outbox` (unique presente), **0 envios duplicados** em `ob_activities`. **Gates** supressão/descadastro/1º grau/aceite + pacing presentes no corpo vivo; bloqueio-empresa é na ingestão (não tocada). Ver `§5.4`.
- [x] 5.5 **Snapshots == funções vivas**: `ob_tick` deflen **47.699** + 6 retoques presentes + padrão antigo ausente; `ob_engine_alerts` **14 ramos** + `campaign_starved` + caps-ok v2; 4 migrations aplicadas. Ver `§5.5`.
- [x] 5.6 Review final via `task-reviewer`; Playwright **não se aplica** (sem frontend) — registrado.

## Review (@task-reviewer)

✅ **APROVADO COM RESSALVAS** (0 críticos · 0 major · 3 minor documentais) — artefato: `reviews/5_task-review.md`.
Reviewer reexecutou todo o aparato ao vivo (só leitura + dry-runs comprovadamente read-only) e confirmou cada
número: `ob_tick` deflen **47.699** + 6 retoques; `ob_engine_alerts` 14 ramos + `campaign_starved` + caps-ok v2;
`selected_not_sendable=0` **e** `dispatched=0` (email/li/all); pico/hora **16/16/14/12 == baseline**; 0 duplicados
(`email_outbox`/`li_outbox`/`ob_activities`); pipeline vivo (cron 38 21:00 `succeeded`, `campaign_stale`
open/recover reais). `git diff --stat` = **só docs**, 0 migração nova. Confirmou que **deferir os 2 experimentos
ao vivo é correto** (exigem ação outbound; a 5.1 é vetada pelo PRD) e que os arquivos **não fazem overclaim**
("≤15 min medido" nunca é alegado). As 3 ressalvas minor foram **resolvidas** em `smoke-tests.md`: M1 cofatores
do `invites_pos_fix=0` (janela fechando + contas `ok` sem backlog, além de `cap_reached`); M2 "0 violações" ⇒
confirma a chave aplicada, não propriedade emergente; M3 nota de que os 2 snapshots de `ob_tick` são patches
âncora-aborta (valida por pós-condições no corpo vivo).

## Detalhes de implementação

Ver `techspec.md` → **"Abordagem de testes › Testes E2E"** (os dois fluxos comportamentais) e **"Testes de integração"** (paridade, ritmo, cold-start). Reutilizar integralmente o comparador e as métricas da Tarefa 1.0. **Não reexecutar** os testes unitários das Tarefas 2–4 aqui; esta tarefa valida o **comportamento consolidado** e os objetivos de negócio do PRD.

## Critérios de sucesso

- Objetivos do PRD atingidos e evidenciados: **cold-start ≤15 min**, **0% de desperdício**, **ritmo inalterado** por conta, alerta de parada funcional (dispara e limpa), **zero intervenção manual**.
- Sem envio duplicado; todos os gates de conformidade intactos.
- Os 3 snapshots `motor/*.sql` batem com as funções vivas.
- Review do `task-reviewer` aprovado.

## Testes da tarefa

- [x] **Testes unitários** — não introduz novos (cobertos nas Tarefas 2.0–4.0; não reexecutados aqui, por escopo).
- [x] **Testes de integração** — comparador de paridade da 1.0 reexecutado: `selected_not_sendable=0` (email/li/all) e **ritmo idêntico** (pico/hora ≤ baseline em todas as contas); idempotência (0 duplicados) e gates verificados. **PASS**.
- [~] **Testes E2E** — comportamental. Fluxo do analista: envio previsível refletido em `ob_campaign_health`/status (cold-start por construção + 0 violações de ordenação). Fluxo do operador: fire→clear provado (suíte 4.0) + pipeline vivo (`campaign_stale` open/recover reais). **Playwright não se aplica** (sem frontend, registrado). Os **dois experimentos ao vivo** (relógio `paused→active`; fire real no Discord) ficam **pendentes de autorização** — envio outbound real / PRD veta reativar campanha pausada.

## Arquivos relevantes

- `v2/implementacoes/motor/tasks/prd-fila-justa-tick/prd.md`, `.../techspec.md`.
- Os 3 snapshots: `motor/ob_tick_fila_justa_enviaveis.sql`, `motor/ob_tick_cold_start_prioridade_envio.sql`, `motor/ob_engine_alerts_campanha_parada.sql`.
- `fase2/ob-engine-alert.index.ts` + `fase2/ALERTAS-MOTOR-RUNBOOK.md` — pipeline de alerta.
- `v2/implementacoes/smoke-tests.md` — roteiros/baseline da Tarefa 1.0.
- `.claude/agents/task-reviewer.md` — agente de review.
