# Tarefa 5.0: RPC `ob_eng_load_targets` (carga de alvos: rodízio + supressão)

## Visão geral

Implementar a RPC plpgsql `ob_eng_load_targets(p_routine_id, p_lead_ids[], p_dry_run)`, análoga ao `ob_load_campaign`: transforma leads (de CSV importado e/ou de uma campanha `ob_*`) em `ob_eng_targets`, fazendo **rodízio de contas mantendo 1 conta fixa por lead** (RF-06), **dedup** e aplicando as **supressões** (empresa bloqueada via `block_company` + opt-out/já-respondeu em `ob_leads`) — RF-03, RF-09. Suporta o modo dry-run (contadores) antes do real, e é reusada na **edição** (adicionar leads / redistribuir ao remover conta — RF-12).

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — supressão (`block_company`, opt-out), `sql-receitas.md` (padrão load dry-run→real), `bloqueio-empresas`.
- **`outbound-campaigns:adicionar-leads-campanha`** / **`criar-campanha-outbound`** — picker de campanha, contrato de CSV, load dry-run→real.
- **`supabase-postgres-best-practices`** — funções plpgsql, `SECURITY DEFINER`, índices de suporte.
- **`testing-boss`** — fixtures no próprio banco/branch (sem mock de Postgres).
</skills>

<requirements>
- Assinatura conforme `techspec.md` § "Principais interfaces": `ob_eng_load_targets(p_routine_id uuid, p_lead_ids uuid[], p_dry_run bool) returns jsonb`.
- **Rodízio de conta** entre `ob_eng_accounts` ativas da rotina, com **1 conta fixa por lead** (`assigned_account_id`) — RF-06.
- **Dedup** por `UNIQUE(routine_id, lead_id)`; reexecutar não duplica targets.
- **Supressão:** excluir leads de **empresas bloqueadas** (`block_company`) e quem **respondeu / pediu parada** (opt-out em `ob_leads`) — RF-09.
- **Dry-run:** retornar contadores (alvos elegíveis, suprimidos por motivo, distribuição por conta) **sem** gravar (RF-16 alimenta o resumo de confirmação).
- **Reúso na edição (RF-12):** adicionar novos leads a uma rotina ativa; **redistribuir** leads órfãos quando uma conta é removida (mantendo dedup e 1-conta-por-lead).
- Marcar `status` inicial do target (`active`) e `provider_id` nulo (cache preenchido depois pelo scan/tick).
</requirements>

## Subtarefas

- [x] 5.1 Estudar `ob_load_campaign` e `sql-receitas.md` para espelhar o padrão de load/supressão/dry-run.
- [x] 5.2 Implementar seleção de leads (por `p_lead_ids`, de CSV importado e/ou campanha `ob_*` de origem via `source_campaign_id`).
- [x] 5.3 Implementar rodízio de conta com fixação por lead e dedup.
- [x] 5.4 Aplicar filtros de supressão (`block_company` + opt-out) reusando as receitas do motor.
- [x] 5.5 Implementar caminho dry-run (contadores) e caminho real (grava targets).
- [x] 5.6 Suportar a redistribuição de leads ao remover conta (chamado pelo `ob_eng_edit_*`).
- [x] 5.7 Escrever e rodar os testes unitários/integração.

## Detalhes de implementação

Ver `techspec.md` § "Principais interfaces", § "Abordagem de testes → unitários" (round-robin, dedup, supressão) e espelhar `.../motor-outbound-base/references/sql-receitas.md`. **Não reproduzir SQL** — seguir a spec e o padrão do `ob_load_campaign`.

## Critérios de sucesso

- Dado N leads e K contas ativas, os targets ficam distribuídos por rodízio com **cada lead sempre na mesma conta**.
- Leads de empresa bloqueada e opt-out/respondeu **não** viram target (RF-09), e aparecem nos contadores de suprimidos por motivo.
- Reexecução não gera duplicatas (dedup por `UNIQUE(routine_id, lead_id)`).
- Dry-run não grava nada e devolve contadores fiéis (usados no resumo de confirmação — RF-16).
- Remover uma conta redistribui seus leads entre as restantes sem perder nem duplicar (RF-12).

## Testes da tarefa

- [x] **Testes unitários** (SQL, fixtures no banco de teste) — rodízio distribui e fixa conta por lead; dedup; supressão `block_company`; supressão opt-out/respondeu; dry-run não escreve; contadores corretos.
- [x] **Testes de integração** — carga real em rotina sintética com 2 contas + ~5 leads (um de empresa bloqueada, um que já respondeu) → targets corretos; depois remover 1 conta e checar redistribuição.
- [ ] **Testes E2E** — n/a isolado (entra na 10.0 via skill).

## Arquivos relevantes

- RPC `ob_eng_load_targets` — **nova** (aplicada em `nearsmart`).
- `.../motor-outbound-base/references/sql-receitas.md` — padrão de load/supressão a espelhar.
- Tabelas `ob_eng_targets`, `ob_eng_accounts` (Tarefa 2.0); `block_company`, `ob_leads` (existentes).
- `techspec.md` § "Principais interfaces" / "Abordagem de testes".
