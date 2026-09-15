# Tarefa 3.0: Etapa 2 — Prioridade "pronto-para-enviar" no `ob_tick` (LinkedIn + e-mail IA)

## Visão geral

Destravar o **cold-start**: dentro de uma campanha, as matrículas cuja próxima ação é o **envio** passam a ter precedência sobre as que ainda dependem de **etapa preparatória** (lookup do grau no LinkedIn; geração de copy no e-mail IA), para que o 1º envio não espere toda a fila de preparação drenar. É a chave `ORDER BY prio, next_run_at` **dentro** do `PARTITION BY campaign_id`. Cobre a **Feature 2** e o SLA de cold-start (**≤15 min**) das Features 7 do PRD. Depende do bloco-âncora **já alterado pela Etapa 1** (o patch da 3.0 lê o corpo pós-Etapa-1).

<skills>
### Conformidade com skills

Não há `@.claude/skills` no repo (skills no plugin `outbound-campaigns` e em `~/.claude`). Aplicáveis:

- `outbound-campaigns:motor-outbound-base` — `references/contrato-motor.md` (tipos de step LinkedIn/e-mail; `dispatched` conta LOOKUP, não envio).
- `outbound-campaigns:status-campanha-outbound` — onde o cold-start aparece (envios em minutos).
- `.claude/agents/task-reviewer.md` — review ao fim da tarefa.
</skills>

<requirements>
- Patch sobre o corpo **pós-Etapa-1** (reler o corpo vivo antes). Só o bloco-âncora muda; assinatura inalterada.
- Chave da janela vira `ORDER BY prio, next_run_at`, com `prio=0` (pode tentar **envio** agora) e `prio=1` (depende de **preparação**). Ordenação externa continua `q.rn, q.next_run_at` (round-robin entre campanhas) e o desempate final continua `next_run_at` (FIFO **dentro de cada fase**).
- Semântica de `prio` por tipo do próximo passo — ver techspec: LinkedIn (`lo.id IS NULL` ou `lo.network_distance IS NULL`), e-mail IA (`eo.id IS NULL` ou `eo.status='awaiting_copy'`); e-mail template / `wait`/`condition`/`end`/demais → `prio=0`.
- `LEFT JOIN li_outbox` (por `ob_enrollment_id`, já **unique**) e `email_outbox` (por `ob_enrollment_id, ob_step_id`, já indexado). **Sem índice novo** — confirmar o plano no dry-run.
- **Não aumentar** `p_batch_size` nem os crons (subir o cron global multiplicaria o convite do LinkedIn ao vivo).
- Publicar por **patch cirúrgico âncora-aborta**; **espelhar** em `v2/implementacoes/motor/ob_tick_cold_start_prioridade_envio.sql`.
</requirements>

## Subtarefas

- [x] 3.1 Reler o corpo vivo do `ob_tick` **pós-Etapa-1** e confirmar a âncora. → corpo vivo **deflen 46.323**; `FOR r_enr IN` e `ROW_NUMBER()` cada 1×; a chave era `ORDER BY en.next_run_at` com `LEFT JOIN ob_steps st` + filtro `p_channels` já presentes. Âncoras escolhidas: `ROW_NUMBER()…ORDER BY en.next_run_at) AS rn` e a linha `LEFT JOIN public.ob_steps st…` (ambas únicas, sem whitespace ambíguo).
- [x] 3.2 Capturar paridade dry-run pré-mudança (harness da 1.0). → email b200 `processed=30 would_send=0 waiting=25 completed=5`; li b100 `processed=100 would_send=50 skipped_cap=22`; all b300 `processed=300 would_send=181`; `selected_not_sendable=0`/`dispatched=0` nos três.
- [x] 3.3 Implementar a chave `prio` na subquery (LinkedIn lookup + e-mail IA copy), incluindo os `LEFT JOIN` proxy `li_outbox`/`email_outbox`. → chave `ORDER BY (CASE…prio…), next_run_at`. `li_outbox` por `LEFT JOIN` direto (unique → 1:1). **`email_outbox` por `LEFT JOIN LATERAL … LIMIT 1`** (desvio consciente da techspec: o índice `(enr,step)` **não é unique** → join direto poderia processar a matrícula 2× no tick = envio duplicado; LATERAL blinda a idempotência). `awaiting_copy` confirmado como o status real que o modo-AI grava.
- [x] 3.4 Confirmar o **plano de execução** no dry-run (índices existentes suficientes; sem seq scan novo custoso). → `EXPLAIN`: `idx_ob_enrollments_ready` dirige; `li_outbox` Hash Join 1-passada (~1019); `email_outbox` LATERAL usa `idx_email_outbox_enrollment` (Index Cond nos 2 campos, ~2.51/linha). **Sem índice novo.**
- [x] 3.5 Publicar via patch âncora-aborta e espelhar em `motor/ob_tick_cold_start_prioridade_envio.sql`. → `apply_migration('ob_tick_cold_start_prioridade_envio')` **success**; 2 âncoras únicas, pré-req Etapa 1 + guarda de idempotência + pós-condições OK; plpgsql compilou; snapshot espelhado.
- [x] 3.6 Testes (unitários e de integração). → todos **PASS** (ver abaixo).

## Detalhes de implementação

Ver `techspec.md` → **"Design de implementação › Principais interfaces"** (esqueleto do bloco-âncora com `<prio_pronto_para_enviar>` e a **"Semântica de `<prio_pronto_para_enviar>`"** completa) e **"Modelos de dados"** (índices já existentes). **Não reproduzir a lógica de `prio` aqui** — ela está integral na techspec.

## Critérios de sucesso

- Dentro da campanha, a linha **pronta-para-enviar** (lookup feito / copy pronta) vem **antes** da que precisa de preparação.
- **FIFO preservado dentro de cada fase**; com uma campanha só e mesma fase, ordem **idêntica** à de hoje.
- Round-robin **entre** campanhas intacto.
- **Cold-start:** 1º convite em **≤15 min** após entrar na janela (havendo alvo elegível e respeitando caps/pacing).
- **Ritmo por conta inalterado**; plano de execução sem regressão custosa.

## Testes da tarefa

- [x] **Testes unitários** (SQL, fixtures sintéticos determinísticos) — **PASS**. (b) `b_ready_beats_prep=true` + `b_all_prep_after_ready=true` (a linha pronta, mesmo com `next_run_at` mais NOVO, é rn=1); (c) `c_fifo_within_phase=true` + `c_ready_block_before_prep=true`; (d) `d_single_phase_identical=true` (campanha de fase única → ordem idêntica à antiga).
- [~] **Testes de integração** — **PASS no que a Etapa 2 controla**; a medição literal de minutos fica na 5.0. Ordem cold-start ao vivo: **0 campanhas violando** (3 com as duas fases). Same-phase ao vivo (1 snapshot MVCC): `divergences_single_phase=0`. Sem fan-out: **909=909** matrículas distintas. Ritmo por conta idêntico **por construção** (reversão byte-a-byte → 46.323). Plano confirmado (3.4). ⚠️ **`paused→active` medindo minutos até o 1º convite** depende do timestamp de ativação que **não existe** hoje (achado da Tarefa 1.4) → **consolidado na Tarefa 5.0**.
- [x] **Testes E2E** — não se aplica (validação comportamental `paused→active` consolidada na Tarefa 5.0). Registrado honestamente.

## Status

✅ **CONCLUÍDA** (2026-09-14) — Etapa 2 aplicada ao vivo via `apply_migration('ob_tick_cold_start_prioridade_envio')`.
Corpo do `ob_tick` **46.323 → 47.699** bytes (só os 2 retoques; reversão devolve **byte-a-byte** aos 46.323).
Cold-start destravado (pronto-para-enviar precede preparo dentro da campanha), round-robin entre campanhas e FIFO
por fase intactos, `selected_not_sendable=0`/`dispatched=0`, idempotência blindada (LATERAL+LIMIT 1), sem índice novo.
Snapshot: `motor/ob_tick_cold_start_prioridade_envio.sql`; registro: `smoke-tests.md` (seção Etapa 2).
Pendência de escopo (não desta tarefa): SLA cold-start ≤15 min medido em minutos → **Tarefa 5.0**.

### Review (@task-reviewer)

✅ **APROVADO** (0 críticos · 0 major · 2 minor) — artefato: `reviews/3_task-review.md`. Reexecução ao vivo (read-only)
confirmou tudo: reversão byte-a-byte → 46.323 (0 vestígio); assinatura/`SECURITY DEFINER`/`search_path` intactos;
fan-out eliminado (`913=913`); 0 campanhas violando cold-start; `selected_not_sendable=0`/`dispatched=0`; `EXPLAIN`
sem índice novo; **nenhuma constraint unique** sobre `(enrollment, step)` (0 duplicatas hoje → defesa LATERAL é
prospectiva); `awaiting_copy` casado com o lifecycle real. As 2 ressalvas minor (higiene documental em `smoke-tests.md`:
carimbar/marcar números voláteis; anexar a medição da defesa prospectiva) foram **resolvidas**.

## Arquivos relevantes

- **Função viva `public.ob_tick`** (pós-Etapa-1) — alvo da Etapa 2.
- **Novo snapshot:** `v2/implementacoes/motor/ob_tick_cold_start_prioridade_envio.sql`.
- Tabelas proxy: `li_outbox` (`ob_enrollment_id` unique), `email_outbox` (`ob_enrollment_id, ob_step_id`); `ob_steps`.
- Reutilizados: `ob_li_reserve_action`, `ob_email_reserve`; harness da Tarefa 1.0.
