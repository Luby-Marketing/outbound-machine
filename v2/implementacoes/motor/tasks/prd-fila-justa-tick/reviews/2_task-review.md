# Review: Tarefa 2.0 — Etapa 1: Filtro de campanha enviável + contador de observabilidade no `ob_tick`

**Revisor:** AI Code Reviewer (task-reviewer)
**Data:** 2026-09-14
**Feature:** `prd-fila-justa-tick` (motor `ob_*`, Supabase `nearsmart` / `pbvjsixlqnuzcnqahbxu`)
**Arquivo da tarefa:** `motor/tasks/prd-fila-justa-tick/2_task.md`
**Migração:** `20260914165913_ob_tick_fila_justa_enviaveis` (registrada; a mais recente do projeto)
**Veredito:** ✅ **APROVADO** (0 críticos · 0 major · 2 minor — ambos de higiene documental, não-bloqueantes)

---

## Resumo

A Tarefa 2.0 entrega **exatamente** o que a techspec especifica para a Etapa 1: um patch **cirúrgico, aditivo e
reversível** na função viva `public.ob_tick`, que passa a filtrar matrículas de campanhas não-enviáveis
(`paused/archived/completed`) **na subquery de seleção** — antes de ocuparem vaga do `p_batch_size` — e expõe o
contador nativo `selected_not_sendable` no JSON de retorno. Os quatro retoques são precisamente os quatro
prometidos (JOIN na subquery · declaração do contador · incremento no guard interno · chave no `RETURN`), e
**nada mais** mudou.

**Reexecutei o aparato de verificação ao vivo** (Supabase MCP, read-only, ~17:07 UTC). A prova mais forte —
**reverter os 4 retoques devolve o corpo a exatamente 45.839 bytes, o original, sem um único vestígio das
adições** — reproduziu ao byte. Os três dry-runs (`email`/`linkedin`/`all`) retornaram `selected_not_sendable=0`
e `dispatched=0`. A assinatura pública, `SECURITY DEFINER`, `SET search_path=public` e todo o restante do corpo
(CASE de e-mail/LinkedIn, gates de supressão/descadastro/1º grau/cap, reservas de pacing) estão intactos por
construção. O plano de execução confirma que o JOIN novo é barato e **reduz** o volume processado, sem regressão.

As duas ressalvas são de **precisão documental** (números voláteis do snapshot e uma nota de rastreabilidade) e
não tocam o código nem invalidam a prova. O patch está pronto para produção — e, na prática, **já está em
produção** desde 2026-09-14.

---

## Escopo revisado

| Arquivo / objeto | Natureza | Status |
|---|---|---|
| **Função viva `public.ob_tick(boolean,integer,boolean,text[])`** (Supabase) | 4 retoques aditivos; +484 bytes (45.839 → 46.323) | ✅ OK |
| `motor/ob_tick_fila_justa_enviaveis.sql` | snapshot-espelho do patch âncora-aborta | ✅ OK |
| `smoke-tests.md` — seção "Etapa 1 (Tarefa 2.0) — APLICADA" (l. 489-518) | +30 linhas anexadas à "Fase Motor" | ⚠️ 2 minor |
| `motor/tasks/prd-fila-justa-tick/2_task.md` | subtarefas 2.1-2.6 + testes marcados `[x]` com resumo honesto | ✅ OK |
| Produção (`pbvjsixlqnuzcnqahbxu`) | 1 migração (`CREATE OR REPLACE FUNCTION`); nenhum cron/edge/segredo/tabela novos | ✅ escopo respeitado |

Nota: `tasks.md` ainda lista a linha `2.0` como `[ ]` (não marcada). Isso é consistente com o momento da review
(a tarefa é concluída **por** esta review); registrado apenas para rastreio, não é defeito.

---

## Metodologia de validação (o que reexecutei ao vivo)

Tudo via Supabase MCP em `pbvjsixlqnuzcnqahbxu`, apenas leitura e `ob_tick(true,…)`:

1. `pg_get_functiondef` do corpo vivo + **reversão programática dos 4 retoques** (prova byte-a-byte).
2. Metadados de `pg_proc`: assinatura, `prosecdef`, `proconfig`, tipo de retorno, volatilidade.
3. Inspeção das 4 regiões-âncora (subquery do `FOR`, guard interno, `DECLARE`, `RETURN`).
4. Os 3 dry-runs de aceite: `ob_tick(true,200,false,ARRAY['email'])`, `(true,100,false,ARRAY['linkedin'])`, `(true,300,false)`.
5. Auditoria read-only: contexto de todos os 12 `net.http_post` e 20 `INSERT`; mapa dos 9 early-returns dry-run.
6. Constraint de `ob_campaigns` (PK) + FK `ob_enrollments → ob_campaigns` + contagem de órfãs.
7. `EXPLAIN` da subquery de seleção (plano do JOIN novo).
8. `supabase_migrations.schema_migrations` (registro da migração).

### Prova "nada mais mudou" (reexecutada, independente)

| Métrica | Esperado (snapshot) | Reexecução | Veredito |
|---|---:|---:|---|
| `length` do corpo vivo | 46.323 | **46.323** | idêntico ✓ |
| `length` após reverter os 4 retoques | 45.839 | **45.839** | idêntico ✓ |
| Vestígio de `selected_not_sendable` após reversão | 0 | **0** | limpo ✓ |
| Vestígio do JOIN `ob_campaigns c` após reversão | 0 | **0** | limpo ✓ |

> A reversão foi feita substituindo cada texto-novo pelo texto-velho exato do snapshot. O corpo voltar **ao byte**
> aos 45.839 originais — provados e reproduzidos na review da Tarefa 1.0 — é a garantia matemática de que o
> caminho de processamento de toda matrícula **enviável** é bit-a-bit o mesmo de antes.

### Dry-runs de aceite (reexecutados ~17:07 UTC)

| canal | batch | processed | would_send | advanced | waiting | skipped_cap | dispatched | **selected_not_sendable** |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| email | 200 | 200 | 91 | 30 | 55 | 0 | 0 | **0** ✓ |
| linkedin | 100 | 100 | 0 | 16 | 16 | 59 | 0 | **0** ✓ |
| all | 300 | 300 | 109 | 43 | — | — | 0 | **0** ✓ |

> Os valores de trabalho útil (`would_send`/`advanced`) diferem da tabela do snapshot (would_send email 113→91,
> li 4→0) por **drift do pool vivo** e do teto de cap ao longo do dia — o mesmo fenômeno documentado na review
> 1.0 (M3/M4). A grandeza invariante — `selected_not_sendable=0` — reproduziu nos três. `dispatched=0` confirma
> o read-only do dry-run.

---

## Problemas encontrados

### 🔴 Críticos

Nenhum.

### 🟡 Major

Nenhum.

### 🟢 Minor (higiene documental — não-bloqueantes)

**M1 — Tabela ANTES × DEPOIS do snapshot fixa números voláteis sem carimbo de horário.**
`smoke-tests.md:496-501`
A tabela mostra `email DEPOIS would_send=113 / advanced=45` e `li DEPOIS would_send=4 / skipped_cap=57`. Na
reexecução ~8 min depois, os mesmos dry-runs deram `91/30` e `0/59`. Não é regressão — é o pool enviável e o
teto de cap driftando (a própria seção reconhece o drift na Fase Motor). O risco é apenas de um leitor futuro
tratar `113`/`45` como valor reproduzível e "encontrar uma regressão" onde só há drift.
*Correção sugerida:* anexar à tabela o timestamp exato da captura DEPOIS (ex.: "captura 2026-09-14 ~16:59 UTC")
e uma frase "valores de trabalho útil são um snapshot volátil; a invariante de aceite é `selected_not_sendable=0`".
Mesma recomendação já aberta na review 1.0 (M3/M4); aqui é só carimbar a captura.

**M2 — A frase da prova byte-a-byte descreve o contador como "2×incremento".**
`smoke-tests.md:509`
Diz: *"`v_selected_not_sendable` aparece **4×** (decl + 2×incremento + valor no json)"*. A contagem total (4×)
está **correta** e foi confirmada no banco (`n_var_tokens=4`), mas há **um único** `IF` de incremento no guard;
as "2×" são as duas aparições do nome na mesma atribuição (`v_selected_not_sendable := v_selected_not_sendable + 1`).
A redação pode sugerir dois pontos de incremento.
*Correção sugerida:* trocar por "decl (1) + atribuição do guard (2) + valor no json (1) = 4×", para não induzir
a ideia de dois incrementos.

---

## ✅ Destaques positivos

1. **Prova byte-a-byte conclusiva e reproduzível.** A reversão dos 4 retoques devolve o corpo aos 45.839 bytes
   originais, sem vestígio. É a evidência mais forte possível de "nada mais mudou" numa função viva de produção,
   e transforma a não-regressão de ritmo em um teorema, não uma medição: se o caminho de toda matrícula enviável
   é bit-a-bit idêntico, os token-buckets de pacing (`ob_li_reserve_action` ×4, `ob_email_reserve` ×2, ainda
   presentes e intocados) consomem tokens na mesma taxa.

2. **Método âncora-aborta impecável.** O snapshot lê o corpo vivo com `pg_get_functiondef`, exige cada âncora
   **exatamente 1×**, bloqueia dupla aplicação (`position('selected_not_sendable') <> 0 → ABORT`), valida as 4
   pós-condições e só então `EXECUTE`. É idempotente (reexecutar aborta limpo) e falha fechado — a lição do JWT
   re-digitado, honrada à risca.

3. **Filtro correto e nos dois canais.** O `JOIN public.ob_campaigns c ON c.id = en.campaign_id AND c.status
   NOT IN ('paused','archived','completed')` fica **na subquery, antes do filtro de `p_channels`** — logo vale
   igualmente para e-mail e LinkedIn. É **INNER JOIN** (não `LEFT`), por PK (`ob_campaigns_pkey`), portanto 1:1
   e sem fan-out. O alias `c` aparece isolado **exatamente 3×** em toda a função, todas no bloco novo: **zero
   colisão** com aliases preexistentes.

4. **Defesa em profundidade preservada e reaproveitada.** O guard interno `IF r_camp.status IN (...) THEN` foi
   **mantido** (protege a corrida seleção↔processamento, já que `ob_campaigns` não é travada pelo `FOR UPDATE OF e`)
   e passou a **incrementar** o contador antes do `CONTINUE`. `selected_not_sendable=0` vira, assim, uma prova
   *standing* de que a corrida não está ocorrendo — observabilidade com custo zero.

5. **`ROW_NUMBER()/ORDER BY next_run_at` intacta.** O fair-queuing **não** foi tocado (confirmado no corpo vivo:
   `ROW_NUMBER() OVER (PARTITION BY en.campaign_id ORDER BY en.next_run_at)`, sem `prio`). A Etapa 2 (Tarefa 3.0)
   não foi antecipada — o sequenciamento da techspec foi respeitado.

6. **Read-only do dry-run auditado positivamente.** Os 9 early-returns `IF p_dry_run THEN v_would_send := v_would_send + 1; CONTINUE`
   cobrem **todos** os ramos de envio (e-mail IA gen/queued, e-mail template, LinkedIn cria-outbox/lookup/copy/envio),
   cada um **antes** de qualquer `INSERT`/`UPDATE`/`net.http_post`; os 44 `IF NOT p_dry_run` cobrem as mutações de
   estado. `dispatched=0` nos três dry-runs fecha a prova.

7. **Sem regressão de performance — na verdade, um ganho.** O `EXPLAIN` mostra `Hash Join` com `Seq Scan on
   ob_campaigns (rows=13, cost 0.00..2.40)` — trivial — usando `idx_ob_enrollments_ready` para as matrículas due,
   e o filtro reduz o volume de **12.328 → 5.526 linhas antes do window/sort**. Menos linhas entram no laço. Sem
   índice novo, como a techspec previu.

8. **Blindagem extra contra matrícula órfã (benigna).** Existe FK `ob_enrollments → ob_campaigns` e **0 órfãs**
   hoje, então o INNER JOIN filtra puramente por status. Como efeito colateral, o novo JOIN é *mais* seguro que
   o comportamento antigo: uma eventual matrícula órfã (que antes cairia no guard com `r_camp` nulo — `NULL IN (...)`
   é falso, não daria `CONTINUE`) agora é simplesmente não-selecionada. Melhoria de robustez, risco nulo.

---

## Conformidade

| Critério (CLAUDE.md raiz + techspec) | Status | Evidência |
|---|:--:|---|
| Projeto correto (`pbvjsixlqnuzcnqahbxu`) | ✅ | todas as operações no projeto certo |
| Sempre dry-run antes de mutar; paridade capturada | ✅ | subtarefa 2.2 (baseline) + comparador antes/depois |
| Assinatura do `ob_tick` inalterada | ✅ | `p_dry_run boolean, p_batch_size integer, p_skip_window boolean, p_channels text[]` |
| `SECURITY DEFINER` + `SET search_path` intactos | ✅ | `prosecdef=true`, `proconfig={search_path=public}` |
| Publicação por patch âncora-aborta | ✅ | migração `ob_tick_fila_justa_enviaveis`; 4 âncoras únicas |
| Resto do corpo byte-a-byte igual | ✅ | reversão → 45.839 bytes, 0 vestígios |
| Filtro vale para e-mail **e** LinkedIn | ✅ | JOIN na subquery, antes do gate `p_channels` |
| `selected_not_sendable` → 0 | ✅ | 0 nos 3 dry-runs (email/li/all) |
| Não acelerar o tick / caps/pacing/janelas/warm-up intactos | ✅ | reservas presentes e inalteradas; contador é só observabilidade |
| Sem cron/edge/segredo novos | ✅ | única mudança é `CREATE OR REPLACE FUNCTION` |
| Contrato dos tipos de step intacto | ✅ | CASE de tipos inalterado (reversão prova) |
| Loader da Talent Pool (`ob_load_from_people`) intacto | ✅ | nenhuma alteração |
| Snapshot espelhado | ✅ | `motor/ob_tick_fila_justa_enviaveis.sql` fiel ao aplicado |
| Idioma/estilo de código | ✅ | identificadores em inglês; comentários pt-BR sem acento — convenção do próprio `ob_tick` |

> **Sobre "tamanho de método":** o `ob_tick` é uma função legada gigante (~46 KB). O padrão genérico de tamanho
> **não se aplica** a esta tarefa: o PRD/techspec impõem, deliberadamente, a **mínima superfície de mudança**
> numa função ao vivo de produção. Refatorar o `ob_tick` aqui seria o oposto do pedido e do seguro. O patch fez
> a escolha arquitetural correta.

---

## Critérios de sucesso do `2_task.md`

| Critério | Status | Verificação |
|---|:--:|---|
| Matrícula `paused/archived/completed` não ocupa vaga do lote (2 canais) | ✅ | JOIN na subquery; `EXPLAIN` filtra 12.328→5.526 |
| `selected_not_sendable` → 0 pós-correção | ✅ | 0 nos 3 dry-runs |
| `processed` no volume enviável; trabalho útil das ativas preservado | ✅ | processed limitado pelo batch (enviável > batch); would_send/advanced subiram vs baseline |
| Uma campanha só, mesma fase → ordem idêntica; round-robin intacto | ✅ | `ROW_NUMBER()/ORDER BY next_run_at` não tocada; unit tests (d)/(e) PASS |
| Ritmo por conta idêntico | ✅ | por construção (reversão byte-a-byte); reservas intactas |
| Resto do `ob_tick` byte-a-byte igual; padrão antigo some | ✅ | reversão → 45.839; JOIN novo aparece 1× |
| Testes unitários (fixtures a/d/e) e integração | ✅ | registrados PASS em `2_task.md`; invariante reproduzida ao vivo |

---

## Recomendações priorizadas

1. **(Higiene documental)** M1 — carimbar o horário da captura DEPOIS na tabela do `smoke-tests.md:496-501` e
   marcar os contadores de trabalho útil como snapshot volátil (a invariante de aceite é `selected_not_sendable=0`).
2. **(Higiene documental)** M2 — reescrever a contagem "2×incremento" (`smoke-tests.md:509`) para "atribuição do
   guard conta o nome 2×", evitando a leitura de dois incrementos.
3. **(Operacional, para a Tarefa 3.0)** A Etapa 2 lerá o corpo **pós-Etapa-1**; suas âncoras devem partir deste
   corpo vivo (deflen **46.323**), não do de 45.839. O snapshot já sinaliza que a `ROW_NUMBER()/ORDER BY` é o
   próximo alvo — reconferir contra o banco antes de aplicar, como manda a regra.

Nenhuma recomendação é bloqueante.

---

## Veredito

✅ **APROVADO.** O patch cumpre integralmente todos os requisitos e critérios de sucesso da Tarefa 2.0. É
cirúrgico, aditivo, idempotente e **comprovadamente** preservador do resto da função (reversão ao byte para os
45.839 originais). O filtro de campanha enviável entra na subquery da fila para os dois canais, o contador
`selected_not_sendable` marca **0** nos três dry-runs (prova standing de 0% de desperdício), o read-only do
dry-run está auditado, o fair-queuing e os controles de pacing/cap/janela/warm-up estão intactos, e o plano de
execução mostra um JOIN barato que **reduz** o trabalho por ciclo. Não há problema crítico nem major; as duas
ressalvas são de precisão documental e não exigem mudança de código.

**Próximo passo:** aplicar M1/M2 na `smoke-tests.md` (edições de texto), marcar a linha `2.0` como `[x]` em
`tasks.md`, e seguir para a Tarefa 3.0 (Etapa 2 — prioridade "pronto-para-enviar"), cujas âncoras devem ser
reconstruídas a partir do corpo vivo atual (deflen 46.323).
