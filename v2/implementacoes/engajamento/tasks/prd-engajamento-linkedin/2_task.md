# Tarefa 2.0: Migração e modelo de dados `ob_eng_*`

## Visão geral

Criar, via `apply_migration` no Supabase `nearsmart`, a base de dados do subsistema: as **4 tabelas** `ob_eng_routines`, `ob_eng_accounts`, `ob_eng_targets` e `ob_eng_actions` (o ledger), mais a **coluna `li_senders.daily_react_cap`** (cota de reações separada), os **índices** de operação e a **view `ob_eng_health`**. É a base de tudo — nenhuma outra tarefa roda sem ela. Migration **aditiva e de baixo risco** (só cria objetos novos + 1 coluna com default).

<skills>
### Conformidade com skills

- **`supabase`** — `apply_migration`, RLS, deploy no projeto certo (`pbvjsixlqnuzcnqahbxu`).
- **`supabase-postgres-best-practices`** — tipos de coluna, índices, defaults, constraints, nomenclatura.
- **`outbound-campaigns:motor-outbound-base`** — contrato do motor: FK para `ob_leads`/`li_senders`, padrão de caps, `contrato-motor.md`.
- **`testing-boss`** — desenho dos testes de schema/constraint no próprio banco/branch.
</skills>

<requirements>
- Criar `ob_eng_routines`, `ob_eng_accounts`, `ob_eng_targets`, `ob_eng_actions` conforme § "Modelos de dados" da techspec (colunas, defaults, status enumerados por texto).
- Ledger `ob_eng_actions` com **`UNIQUE(target_id, post_id)`** (idempotência: 1 reação por post/lead) — é o coração de status/dedup (RF-14) e, desde que o RF-11 saiu do v1, a única lista de remoção manual.
- `ob_eng_targets` com **`UNIQUE(routine_id, lead_id)`**, `assigned_account_id` (RF-06), `provider_id` em cache, contadores e `next_poll_at`/`locked_at`.
- Adicionar **`li_senders.daily_react_cap int default 80`** (Q4 / RF-07) — cota **separada** de convites/mensagens.
- Índices: `targets(routine_id, status, next_poll_at)` e `actions(routine_id, status)` (§ Ordem de construção, item 1).
- View **`ob_eng_health`** (por rotina: % leads com ≥1 reação, reações/dia, % falha, uso do teto/conta, leads sem post, tempo restante) — alimenta RF-14.
- FKs corretas para `ob_leads` (targets) e ponte para `li_senders` (accounts). **LGPD:** guardar o mínimo (`post_id`, url, tipo, conta, timestamps; `post_summary` curto e opcional; **não** persistir texto do post).
- Definir RLS coerente com as demais tabelas `ob_*` do projeto.
</requirements>

## Subtarefas

- [x] 2.1 Inspecionar o schema atual (`list_tables`, definição de `li_senders`, `ob_leads`) antes de escrever a migration.
- [x] 2.2 Escrever a migration `ob_eng_*` (4 tabelas + constraints + FKs) seguindo § "Modelos de dados" da techspec.
- [x] 2.3 Adicionar coluna `li_senders.daily_react_cap` (default 80) e os índices de operação.
- [x] 2.4 Criar a view `ob_eng_health`.
- [x] 2.5 Aplicar RLS e conferir advisors de segurança/performance (`get_advisors`).
- [x] 2.6 Escrever e rodar os testes de schema/constraint.

## Detalhes de implementação

DDL completa em `techspec.md` § "Modelos de dados" e § "Sequenciamento do desenvolvimento" (item 1). **Não reproduzir aqui** — seguir a spec. Espelhar padrões de `.../motor-outbound-base/references/sql-receitas.md`. Aplicar sempre pela MCP do Supabase apontada em `pbvjsixlqnuzcnqahbxu`.

## Critérios de sucesso

- Migration aplica limpa; as 4 tabelas, a coluna, os índices e a view existem (confirmado por `list_tables`/`list_migrations`).
- `UNIQUE(target_id, post_id)` e `UNIQUE(routine_id, lead_id)` rejeitam duplicatas (provado por teste).
- `li_senders.daily_react_cap` default 80 presente em todas as linhas; não afeta caps de convite/mensagem.
- `ob_eng_health` retorna as métricas do RF-14 para uma rotina sintética.
- `get_advisors` sem novos alertas críticos de segurança (RLS) atribuíveis às tabelas novas.

## Testes da tarefa

- [x] **Testes unitários** — constraints: inserir 2 reações mesmo `(target_id, post_id)` → 2ª falha; `(routine_id, lead_id)` duplicado → falha; defaults aplicados (`status='paused'`, `reaction_type='linkedin_like'`, `daily_react_cap=80`).
- [x] **Testes de integração** — em branch/schema de teste: seed de rotina + contas + targets + ações e `SELECT * FROM ob_eng_health` conferindo os cálculos (% ≥1 reação, % falha, uso de teto). FKs barram `lead_id`/sender inexistentes.
- [x] **Testes E2E** — n/a (coberto na 10.0).

**Resultado (2026-09-09): 68/68 asserções PASS**, sem resíduo (`ob_leads` voltou a 24.142,
as 4 tabelas com 0 linhas). Suíte em
`../../001_ob_eng_schema.test.sql` — roda no
próprio banco, com cenário sintético criado e apagado no fim (inclusive se abortar).

Cobre: defaults · os 3 UNIQUE · todos os CHECK · as FKs simples e compostas · `ends_at`
derivado · trigger `moddatetime` · privilégios de `anon`/`authenticated` · RLS efetiva
(`set local role authenticated` → 0 linhas) · caminho LGPD · os 20 campos da view.
Testes negativos são presos ao **SQLSTATE** esperado (23505/23503/23514) — capturar
`when others` faria um erro de digitação passar por "constraint funcionou".

## Arquivos relevantes

- Migrations **aplicadas** em `nearsmart`: `ob_eng_schema_v1` · `ob_eng_health_view` ·
  `ob_eng_hardening_v1` · `ob_eng_ends_at_trigger_fix` · `ob_eng_health_view_v2`.
  Snapshot em `../../`:
  `001_ob_eng_schema.sql` · `002_ob_eng_health_view.sql` · `003_ob_eng_hardening.sql` ·
  `001_ob_eng_schema.test.sql` · `README.md`.
- `techspec.md` § "Modelos de dados" — fonte da DDL.
- `.../motor-outbound-base/references/contrato-motor.md` — caps de `li_senders`, FK `ob_leads`.
- `.../motor-outbound-base/references/sql-receitas.md` — padrões de índice/registro a espelhar.

## Decisões tomadas na implementação (além da spec)

Todas registradas em `COMMENT` no banco e no README do snapshot:

1. **FKs do ledger são `NO ACTION`, não `CASCADE`.** Apagar rotina/target com ledger falha
   de propósito — linha perdida = reação que nunca mais se desfaz. `lead_id` é `CASCADE`
   (LGPD); como `NO ACTION` é checado no fim do comando, apagar o lead não trava. Testado
   nos dois sentidos (testes 45 e 47).
2. **Sentinelas de `error_reason`** (`no_posts`, `profile_not_found`, `account_unavailable`)
   viraram contrato: `ob_eng_health.leads_no_post` lê `no_posts` literalmente. Tarefas 4.0/6.0
   têm de gravar exatamente essas strings.
3. **`market` com FK para `li_market_config`** em vez de CHECK com lista fixa — a janela é a
   fonte de verdade e novos mercados passam a valer sozinhos. Rejeita mercado sem janela (RF-08).
4. **CHECKs extras** que a spec não pedia mas o PRD implica: `max_per_lead_per_day <= max_per_lead`,
   `duration_days > 0`, `ends_at > starts_at`, `undone_at` exige `reacted_at`, `market = lower(market)`,
   e `post_summary <= 280` (LGPD, encoda a regra em vez de só comentá-la).
5. **View com `security_invoker=true`** (convenção nova do projeto) — evita o alerta
   `security_definer_view`, que hoje tem 9 ocorrências e não ganhou uma décima.
6. **RLS**: `team_read`/`is_luby_team()` como nas demais `ob_*`, mas com grant só de `SELECT`
   para `authenticated` e nada para `anon` (padrão das tabelas novas, ex. `ob_alert_state`),
   e o predicado embrulhado em `(select ...)` — por isso as 4 tabelas ficaram **fora** das 51
   ocorrências de `auth_rls_initplan`.
7. **`accounts_usage` é jsonb** dentro da view: o uso do teto é por conta (dimensão aninhada),
   e conta o dia **global** da conta — o teto do Unipile é por conta, não por rotina.
8. **`updated_at` por trigger `moddatetime`**, convenção das tabelas `li_*`.

## Correções vindas do review (`003_ob_eng_hardening.sql`)

O review pegou dois defeitos reais que os advisors não mostram:

1. **Grants (crítico).** O `grant select` da migration original era **no-op**: o
   `ALTER DEFAULT PRIVILEGES` do schema `public` já tinha dado **ALL a `anon`** nas tabelas
   novas — incluindo `TRUNCATE`, que **não passa por RLS**, no ledger que o CLAUDE.md
   declara insubstituível. Minha verificação inicial não pegou porque
   `information_schema.role_table_grants` só mostra grants visíveis ao papel atual;
   `has_table_privilege()` é a fonte confiável. Corrigido com o `revoke` do padrão
   `s2b_rls_e_grants_ob_alert_state`. Hoje: `anon` sem nenhum privilégio, `authenticated`
   só com SELECT.
2. **Ledger incompleto (crítico).** Nada exigia `reacted_at`/`unipile_account_id`/
   `reaction_type` numa linha `reacted`. Uma linha assim (a) não entra no `used_today`, então
   a conta parece ter teto sobrando e pode estourar o limite do provedor, e (b) é uma reação
   viva no LinkedIn **sem como desfazer**. Fechado por CHECK. *(A justificativa original citava
   o `DELETE` do Unipile, que a 3.0 provou não existir — o CHECK segue valendo, e por um motivo
   ainda mais forte: sem esses campos a curtida não aparece na lista de remoção manual do RF-14.)*

Mais quatro melhorias aplicadas: FKs compostas garantindo coerência ledger↔target e o
**RF-06 no schema** (a conta fixa tem de ser conta *daquela* rotina); CHECK nas sentinelas de
`error_reason`; `ends_at` derivado por trigger, para que editar a duração (RF-12) não seja
silenciosamente ignorado pelo RF-13; e a view degradando com honestidade em vez de reportar
"0 contas" para quem não enxerga `li_senders`, mais `coverage_reachable_pct` (a meta de ≥90%
do PRD não pode ser refém de lead sem perfil, que é inalcançável por definição).

O próprio teste 10 pegou um erro na minha primeira versão do trigger de `ends_at`: com
`update OF starts_at, duration_days`, um `set ends_at = <lixo>` não disparava o trigger e o
valor grudava. Corrigido tirando a lista de colunas.

**Pendências deixadas para as tarefas seguintes** (registradas no README do snapshot):
a erasure LGPD de um lead exige **descurtir antes** — a 2.0 escreveu isto como "rodar
`ob_eng_undo` antes", mas o RF-11 saiu do escopo do v1 em 2026-09-09 e **não existe
`ob_eng_undo`**: a remoção é manual, pela lista de `post_url` do ledger, e tem de acontecer
antes do `DELETE` (depois dele o `post_id` some e a curtida fica pública e inalcançável);
4.0/6.0 devem limpar `error_reason` no sucesso; 7.0 precisa de
`ob_eng_status` como `SECURITY DEFINER`; 8.0 **não** pode calcular taxa de falha a partir de
`failure_pct` (o retry é `UPDATE`, então a falha some do histórico).
