# Tarefa 7.0: RPCs de operação — parar, editar e status

> **Escopo alterado em 2026-09-09:** a RPC **`ob_eng_undo` saiu desta tarefa** junto com o RF-11
> (o provedor não tem rota de remoção de reação — ver `prd.md` § *Fora do escopo* e o contrato #15
> do README do `engajamento/`). Em vez de desfazer, esta tarefa entrega a **lista de remoção
> manual** dentro do `ob_eng_status`. **Não reintroduza `ob_eng_undo`** sem que a rota exista.

## Visão geral

Implementar as RPCs de controle que a skill chama por baixo: **`ob_eng_stop`** (para ações futuras, não desfaz — RF-10), **`ob_eng_edit_*`** (duração, reação, contas, leads; edições valem daqui pra frente; remover conta redistribui — RF-12) e **`ob_eng_status`** (relatório dos 4 blocos do RF-14, incluindo a lista do que foi curtido por lead). O status lê a view `ob_eng_health` (Tarefa 2.0) e o ledger `ob_eng_actions`.

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — semântica de parar (não-destrutivo), `bloqueio-empresas`, receitas SQL.
- **`outbound-campaigns:status-campanha-outbound`** — formato de report pt-BR (reaproveitado no `ob_eng_status`).
- **`supabase-postgres-best-practices`** — plpgsql, idempotência, transações.
- **`testing-boss`** — testes de edição em andamento e de fidelidade do status.
</skills>

<requirements>
- **`ob_eng_stop(p_routine_id, p_dry_run)`** — interrompe **apenas ações futuras** (rotina→`paused`/parada); **não** remove reações (RF-10). Emite evento de ciclo de vida (Tarefa 8.0). O retorno tem de dizer **quantas reações permanecem no ar**, porque a skill precisa avisar o usuário de que parar não reverte nada.
- **`ob_eng_edit_*`** — alterar **duração** (recalcula `ends_at`), **reação**, **contas** (adicionar/remover; remover → redistribui leads via `ob_eng_load_targets`) e **leads** (adicionar/remover). Edições valem **daqui pra frente**; não alteram o já feito (RF-12).
- **`ob_eng_status(p_routine_id)`** — retorna jsonb com os 4 blocos do RF-14: progresso/tempo restante; volume (reações, posts, leads alcançados); **detalhe por lead** (`post_url` + `reacted_at` de cada reação `reacted`, ordenado por lead) — que é a **lista de remoção manual**; erros/saúde (falhas, leads sem post, uso do teto) — lendo `ob_eng_health`.
- **Não implementar `ob_eng_undo`.** Marcar `undone` sem confirmação do provedor seria mentira no ledger: `undone` tem de significar "saiu do LinkedIn", nunca "pedimos que saísse". O status `undone` e a coluna `undone_at` ficam **reservados** no banco.
- Todas idempotentes e seguras para dry-run; emitir eventos de ciclo de vida onde aplicável (parar/editar).
</requirements>

## Subtarefas

- [x] 7.1 Implementar `ob_eng_stop` (só futuras) + evento de ciclo de vida + contagem de reações que permanecem.
- [x] 7.2 Implementar `ob_eng_edit_*` (duração/reação/contas/leads) com redistribuição ao remover conta (reusa 5.0).
- [x] 7.3 Implementar `ob_eng_status` lendo `ob_eng_health` e o ledger, montando os 4 blocos do RF-14.
- [x] 7.4 Garantir que o bloco "detalhe por lead" sirva como lista de remoção manual (`post_url` presente e clicável, agrupado por lead).
- [x] 7.5 Escrever e rodar testes (edição em andamento, status fiel, parar não toca no ledger).

## Detalhes de implementação

Ver `techspec.md` § "Principais interfaces" (`ob_eng_status`), § "Abordagem de testes → unitários" e § "Monitoramento" (view `ob_eng_health` alimenta o status). Reusar o formato de report de `status-campanha-outbound`. **Não reproduzir a implementação.**

## Critérios de sucesso

- Parar: **nenhuma** ação nova após o stop; reações existentes permanecem (RF-10) e o retorno diz quantas são.
- Editar: duração/reação/contas/leads mudam só o futuro; remover conta redistribui os leads sem perda/duplicação (RF-12).
- Status: os 4 blocos do RF-14 batem com o ledger e a `ob_eng_health` para uma rotina sintética.
- **Lista de remoção manual:** para uma rotina com N reações, o status devolve as N URLs de post agrupadas por lead — nenhuma reação do ledger fica de fora (é o que substitui o RF-11).

## Testes da tarefa

- [x] **Testes unitários** (SQL) — `stop` não mexe no ledger; `edit_*` recalcula `ends_at` e redistribui ao remover conta; `status` monta os 4 blocos corretamente; a contagem de reações no retorno do `stop` bate com o ledger.
- [x] **Testes de integração** — rotina sintética com reações no ledger: editar contas no meio redistribui; parar bloqueia ações do próximo tick (integra com 6.0); o detalhe por lead do status lista todas as reações `reacted`.
- [x] **Testes E2E** — n/a isolado (o fluxo conversacional é a 10.0).

## Arquivos relevantes

- RPCs `ob_eng_stop` / `ob_eng_edit_*` / `ob_eng_status` — **novas**.
- Depende de: ledger/health (2.0), `ob_eng_load_targets` (5.0).
- `.../motor-outbound-base/references/sql-receitas.md` e `status-campanha-outbound` (report).
- `../../README.md` — contratos #1 (ledger sagrado), #15 (sem rota de remoção) e #16 (escrita só via `ob_eng_record_action`).
