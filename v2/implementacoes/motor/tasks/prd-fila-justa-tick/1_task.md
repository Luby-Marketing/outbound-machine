# Tarefa 1.0: Instrumentação de medição e baseline de paridade (antes/depois)

## Visão geral

Construir o aparato **read-only** de medição e validação que prova os objetivos do PRD e captura o **baseline congelado** antes de qualquer mudança no motor. É a "prova standing" reutilizada por todas as etapas seguintes: composição da fila vencida por bucket enviável/não-enviável (a medição dos ~89% de desperdício), comparador de paridade dry-run, baseline de ritmo por conta e "minutos até o 1º envio". Cobre a **Feature 6 (Observabilidade da vazão)** do PRD e materializa os roteiros de validação de `smoke-tests.md`. **Não muta produção.**

<skills>
### Conformidade com skills

Não existe pasta `@.claude/skills` neste repo (as skills moram no plugin `outbound-campaigns` e em `~/.claude`) — conforme registrado na techspec. Aplicáveis:

- `outbound-campaigns:motor-outbound-base` — `references/contrato-motor.md` (grafo de objetos, contrato dos tipos de step, gotcha "`dispatched` conta LOOKUP, não envio") e `references/sql-receitas.md`.
- `outbound-campaigns:status-campanha-outbound` — onde o analista **vê** o efeito da vazão.
</skills>

<requirements>
- Tudo via Supabase MCP em `pbvjsixlqnuzcnqahbxu`; **100% read-only**, nenhuma escrita em produção.
- Comparador de **paridade dry-run**: capturar os contadores de `ob_tick(true, 200/100, false, ...)` sobre um snapshot congelado, pronto para rodar **idêntico** antes/depois de cada etapa.
- Query de **composição da fila vencida** por bucket (enviável × não-enviável), por canal — deve reproduzir a ordem de grandeza medida na techspec (~14.232/15.981 ≈ 89% não-enviável).
- **Baseline de ritmo por conta** via `ob_sender_health` (invites/hora, `left_today`, `weekly_left`) — a base da não-regressão.
- Métrica **"minutos até o 1º envio"** por campanha (1º `li_invite_sent`/`email_sent` em `ob_activities` menos a ativação).
- Registrar os roteiros em `smoke-tests.md` e **documentar os números** do baseline capturado.
</requirements>

## Subtarefas

- [x] 1.1 Query de composição da fila vencida por bucket enviável/não-enviável, por canal (reproduz a medição de ~89%). → **14.232/15.761 = 90.3% não-enviável** (email 92.2%, linkedin 89.9%). Roteiro R1 em `smoke-tests.md`.
- [x] 1.2 Comparador de paridade dry-run: capturar `would_send`, `advanced`, `waiting`, `processed`, `selected_not_sendable` de `ob_tick(true, …)` em snapshot congelado. → Roteiro R2 (email batch 200 / linkedin batch 100). `selected_not_sendable` ainda não existe no JSON (chega na Tarefa 2.0); baseline captura o **derivado** `processed − Σ(demais) = 134 (email) / 58 (linkedin)`.
- [x] 1.3 Baseline de ritmo por conta via `ob_sender_health` (invites/hora, `left_today`, `weekly_left`). → Roteiro R3. Pico convites/hora por conta = **16** (Alon, Daniel); trava de não-regressão documentada.
- [x] 1.4 Métrica "minutos até o 1º envio" por campanha a partir de `ob_activities`. → Roteiro R4. **Achado:** sem timestamp de ativação (`launched_at==enrolled_at==load`); SLA de cold-start fica p/ a Tarefa 5.0. Diagnóstico suplementar (lookup→convite) capturado.
- [x] 1.5 Registrar os roteiros em `smoke-tests.md` e documentar os números do baseline. → Seção "Fase Motor — Vazão justa do tick e cold-start" anexada.
- [x] 1.6 Testes (unitários e de integração). → 2 unitários (fixtures sintéticos) + 1 de integração (consistência cruzada), todos **PASS**.

## Detalhes de implementação

Ver `techspec.md` → **"Monitoramento e observabilidade"** (métricas, logs e painéis existentes) e **"Abordagem de testes › Testes de integração"** (paridade dry-run, ritmo por conta, cold-start). As views/RPCs a reutilizar estão listadas em **"Arquivos relevantes e dependentes"**. Nenhuma criação de objeto no banco.

## Critérios de sucesso

- Baseline captura ~89% das matrículas vencidas em campanhas **não-enviáveis** (ordem de grandeza da techspec).
- Todas as queries são **read-only** e **reexecutáveis**: mesmo snapshot → mesmos números.
- Comparador de paridade pronto e documentado, para rodar idêntico antes/depois das Etapas 1 e 2.
- Números do baseline (composição da fila, ritmo por conta, minutos até 1º envio) registrados em `smoke-tests.md`.

## Testes da tarefa

- [x] **Testes unitários** — sobre fixtures sintéticos com buckets conhecidos, cada query retorna as contagens esperadas (enviável × não-enviável; minutos até 1º envio). **PASS** (Unit A: 4/4 buckets; Unit B: 3/3 casos).
- [x] **Testes de integração** — rodar o comparador e as queries no snapshot vivo e conferir consistência cruzada com `ob_campaign_health` e `ob_sender_health`. **PASS** (não-enviável 14232=14232; enviável=due_now ativo; flag `cap_reached` consistente).
- [x] **Testes E2E** — não se aplica (a validação comportamental fica na Tarefa 5.0). Registrado honestamente.

## Review (@task-reviewer)

✅ **APROVADO COM RESSALVAS** (0 críticos · 0 major · 4 minor) — artefato: `reviews/1_task-review.md`.
Read-only confirmado (auditoria linha-a-linha do `ob_tick(true,…)`, 0 migrações novas, `git diff` só-docs); baseline
reexecutado e consistente (14.232 idêntico). As 4 ressalvas minor (todas edição de texto em `smoke-tests.md`) foram
**resolvidas**: M1 fuso 12h ET/EDT; M2 `dispatched` incluído na fórmula derivada; M3 janela deslizante do R3 sinalizada
(usar pico horário); M4 exemplo de drift corrigido (1.529→2.067 em ~11 min).

## Arquivos relevantes

- `v2/implementacoes/smoke-tests.md` — onde os roteiros e o baseline são registrados.
- `v2/implementacoes/motor/tasks/prd-fila-justa-tick/prd.md`, `.../techspec.md`.
- Views/RPCs reutilizadas (sem alteração): `ob_campaign_health`, `ob_sender_health`, `ob_email_capacity`; tabela `ob_activities`.
