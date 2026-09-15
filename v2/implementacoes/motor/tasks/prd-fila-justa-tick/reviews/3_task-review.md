# Review: Tarefa 3.0 — Etapa 2: Prioridade "pronto-para-enviar" (cold-start) no `ob_tick`

**Revisor:** AI Code Reviewer (task-reviewer)
**Data:** 2026-09-14
**Feature:** `prd-fila-justa-tick` (motor `ob_*`, Supabase `nearsmart` / `pbvjsixlqnuzcnqahbxu`)
**Arquivo da tarefa:** `motor/tasks/prd-fila-justa-tick/3_task.md`
**Migração:** `20260914174231_ob_tick_cold_start_prioridade_envio` (registrada; posterior à Etapa 1 `20260914165913_ob_tick_fila_justa_enviaveis`)
**Veredito:** ✅ **APROVADO** (0 críticos · 0 major · 2 minor — ambos de higiene documental, não-bloqueantes)

---

## Resumo

A Tarefa 3.0 entrega **exatamente** o que a techspec especifica para a Etapa 2: um patch **cirúrgico, aditivo e
reversível** na função viva `public.ob_tick`, que passa a ordenar a fila **dentro de cada campanha** por
`prio, next_run_at` — colocando as matrículas **prontas para enviar** (lookup do grau já feito no LinkedIn; copy
de e-mail IA já gerada) **antes** das que ainda dependem de **etapa preparatória**. São **apenas os 2 retoques
prometidos**, ambos **dentro da subquery `q`** do `FOR`: (A) a chave do `ROW_NUMBER()` ganhou o `CASE` de `prio`;
(B) entraram dois `LEFT JOIN` proxy (`li_outbox` direto; `email_outbox` via `LEFT JOIN LATERAL … LIMIT 1`). A trava
`FOR UPDATE OF e SKIP LOCKED`, a ordenação externa `ORDER BY q.rn, q.next_run_at` (round-robin **entre** campanhas)
e a assinatura pública **não** foram tocadas.

**Reexecutei o aparato de verificação ao vivo** (Supabase MCP, read-only, ~2026-09-14). A prova mais forte —
**reverter os 2 retoques devolve o corpo a exatamente 46.323 bytes** (o corpo pós-Etapa-1 comprovado na review 2.0),
**sem um único vestígio das adições** — reproduziu ao byte (`deflen` 47.699 → revertido 46.323; `li_residue=0`,
`lateral_residue=0`, `prio_li_residue=0`, `prio_email_residue=0`; padrão antigo do `ROW_NUMBER` ausente no corpo
vivo). Os três dry-runs (`email`/`linkedin`/`all`) retornaram `selected_not_sendable=0` e `dispatched=0` (Etapa 1
intacta, read-only confirmado). A propriedade cold-start e a ausência de fan-out reproduziram ao vivo (**913 linhas =
913 matrículas distintas**; **0 de 5 campanhas** com as duas fases violando a ordem).

O **desvio consciente da techspec** — usar `LEFT JOIN LATERAL … LIMIT 1` para `email_outbox` em vez do `LEFT JOIN`
direto previsto — foi **auditado a fundo e considerado correto** (ver seção dedicada). Confirmei no schema que
`idx_email_outbox_enrollment (ob_enrollment_id, ob_step_id)` **não é unique** e que `email_outbox` **não tem
nenhuma constraint unique** sobre esse par, portanto o fan-out → envio duplicado é **realmente permitido pelo
schema**; o `LATERAL`+`LIMIT 1` o elimina por construção. As duas ressalvas são de **precisão documental** (números
voláteis de snapshot) e não tocam o código. O patch está pronto para produção — e, na prática, **já está em
produção** desde 2026-09-14.

---

## Escopo revisado

| Arquivo / objeto | Natureza | Status |
|---|---|---|
| **Função viva `public.ob_tick(boolean,integer,boolean,text[])`** (Supabase) | 2 retoques aditivos na subquery `q`; +1.376 bytes (46.323 → 47.699) | ✅ OK |
| `motor/ob_tick_cold_start_prioridade_envio.sql` | snapshot-espelho do patch âncora-aborta | ✅ OK (fiel ao aplicado) |
| `smoke-tests.md` — seção "Etapa 2 (Tarefa 3.0)" (l. 521-563) | +43 linhas anexadas à "Fase Motor" | ⚠️ 2 minor |
| `motor/tasks/prd-fila-justa-tick/3_task.md` | subtarefas 3.1-3.6 + testes marcados `[x]` com resumo honesto | ✅ OK |
| `motor/tasks/prd-fila-justa-tick/tasks.md` | linha `3.0` marcada `[x]` | ✅ OK |
| Produção (`pbvjsixlqnuzcnqahbxu`) | 1 migração (`CREATE OR REPLACE FUNCTION`); nenhum cron/edge/segredo/tabela/índice novos | ✅ escopo respeitado |

---

## Metodologia de validação (o que reexecutei ao vivo)

Tudo via Supabase MCP em `pbvjsixlqnuzcnqahbxu`, **apenas leitura e `ob_tick(true,…)`** (nunca `ob_tick(false,…)`;
a função está ao vivo nos dois canais):

1. `pg_get_functiondef` do corpo vivo + **reversão programática dos 2 retoques** (extraindo os blocos novos do
   próprio corpo por `substring`/`position` e trocando pela forma antiga de 1 linha — prova byte-a-byte robusta a
   transcrição).
2. Metadados de `pg_proc`: assinatura, `prosecdef`, `proconfig`, tipo de retorno, volatilidade, nº de overloads.
3. Índices e constraints de `li_outbox` e `email_outbox` (o pivô do desvio consciente).
4. Contagem de duplicatas `(ob_enrollment_id, ob_step_id)` em `email_outbox` (realidade × schema).
5. Espelho standalone da nova subquery: fan-out (linhas × matrículas distintas) e distribuição `prio`.
6. Propriedade cold-start ao vivo (rn com a nova chave: toda pronta antes de toda preparo, por campanha).
7. Os 3 dry-runs de aceite: `ob_tick(true,200,false,ARRAY['email'])`, `(true,100,false,ARRAY['linkedin'])`, `(true,300,false)`.
8. Confirmação do lifecycle `awaiting_copy` no corpo vivo (o predicado casa com o estado real gravado pelo modo-AI).
9. `EXPLAIN` do plano da subquery de seleção.
10. `list_migrations` (registro das duas migrações e ausência de `ob_tick` posterior).

### Prova "nada mais mudou" (byte-a-byte, reexecutada e independente)

| Métrica | Esperado (snapshot) | Reexecução | Veredito |
|---|---:|---:|---|
| `length` do corpo vivo (`deflen`) | 47.699 | **47.699** | idêntico ✓ |
| `length` após reverter os 2 retoques | 46.323 | **46.323** | idêntico ✓ (= corpo pós-Etapa-1) |
| Delta adicionado | +1.376 | **+1.376** | idêntico ✓ |
| Vestígio de `li_outbox lo … = en.id` após reversão | 0 | **0** | limpo ✓ |
| Vestígio de `LEFT JOIN LATERAL (` após reversão | 0 | **0** | limpo ✓ |
| Vestígio dos `CASE` de `prio` (LinkedIn/e-mail) após reversão | 0 | **0 / 0** | limpo ✓ |
| Padrão antigo `ROW_NUMBER()… ORDER BY en.next_run_at) AS rn` no corpo **vivo** | 0 | **0** | substituído ✓ |
| `ORDER BY q.rn, q.next_run_at` (round-robin externo) no corpo vivo | presente | **presente** | intacto ✓ |
| `FOR UPDATE OF e SKIP LOCKED` no corpo vivo | presente | **presente** | intacto ✓ |
| `selected_not_sendable` (Etapa 1) no corpo vivo | presente | **presente** | intacto ✓ |

> Os dois blocos novos medem `win_new=820` bytes (chave do `ROW_NUMBER` com o `CASE`) e `joins_new=688` bytes (os
> dois `LEFT JOIN` proxy). Reverter **só** esses dois blocos para a forma antiga devolve o corpo **ao byte** aos
> 46.323 originais da Etapa 1 (baseline provado na review 2.0). É a garantia matemática de que **todo** o caminho de
> processamento de **toda** matrícula enviável é bit-a-bit o mesmo de antes — logo os token-buckets de pacing
> (`ob_li_reserve_action`, `ob_email_reserve`) consomem tokens na **mesma taxa**. A Etapa 2 muda **quem** alcança o
> lote primeiro, nunca **quantos** enviam. Não-regressão de ritmo = **teorema, não medição**.

### Assinatura e metadados (inalterados)

`ob_tick(boolean,integer,boolean,text[]) → jsonb` · `SECURITY DEFINER` (`prosecdef=true`) · `proconfig={search_path=public}`
· volátil. **Único overload** — o `ob_tick` que os crons `ob_tick_email`/`ob_tick_linkedin` chamam é este.

### Dry-runs de aceite (reexecutados)

| canal | batch | `selected_not_sendable` | `dispatched` |
|---|---:|---:|---:|
| email | 200 | **0** ✓ | **0** ✓ |
| linkedin | 100 | **0** ✓ | **0** ✓ |
| all | 300 | **0** ✓ | **0** ✓ |

`selected_not_sendable=0` prova que a Etapa 1 continua intacta pós-Etapa-2; `dispatched=0` confirma o read-only do
dry-run (nenhum `net.http_post`/`INSERT`/`UPDATE` alcançado).

### Fan-out + propriedade cold-start (espelho da nova subquery, ao vivo)

| Prova | Resultado reexecutado | Veredito |
|---|---|---|
| Fan-out (linhas × matrículas distintas) | **913 = 913** | sem fan-out ✓ |
| Distribuição `prio` | prio0 (pronto) = **408** · prio1 (preparo) = **505** | coerente ✓ |
| Cold-start (campanhas com as **duas** fases due) | **5** campanhas | — |
| Campanhas violando (alguma preparo antes de alguma pronta) | **0** | propriedade holds ✓ |

> Os números diferem levemente do snapshot da tarefa (909=909, prio0=404, 3 campanhas) por **drift do pool vivo**
> (os crons mutam `next_run_at` a cada ciclo). As **invariantes** — igualdade linhas=matrículas (sem fan-out) e
> **0 violações** — reproduziram.

### `EXPLAIN` (plano da seleção — sem regressão, sem índice novo)

- `idx_ob_enrollments_ready` **dirige** a varredura de matrículas due (`Index Cond: next_run_at <= now()`).
- `ob_campaigns c`: `Seq Scan rows=13` (trivial) com o filtro `status <> ALL('{paused,archived,completed}')` (Etapa 1).
- `ob_steps st`: `Seq Scan rows=192`, hasheado (trivial).
- `li_outbox lo`: **Hash Left Join de 1 passada** (`Seq Scan rows≈4597`, custo ~1019) — 1:1 pela unique, sem fan-out.
- `email_outbox eo_in`: o **`LATERAL`** usa `Index Scan using idx_email_outbox_enrollment` (`Index Cond` nos **dois**
  campos), `Sort created_at DESC`, `LIMIT 1`, custo ~2.51/linha. **Sem índice novo**, exatamente como previsto.

---

## O desvio consciente da techspec (o ponto que exigia escrutínio)

A techspec previa `LEFT JOIN public.email_outbox eo ON eo.ob_enrollment_id=en.id AND eo.ob_step_id=en.next_step_id`
(direto). O implementador usou **`LEFT JOIN LATERAL (SELECT … ORDER BY created_at DESC LIMIT 1) eo`**. Avaliei
criticamente os três pontos pedidos:

**(a) O risco de fan-out é real?** — **Sim, é permitido pelo schema.** Confirmei que `idx_email_outbox_enrollment
(ob_enrollment_id, ob_step_id)` **não é unique** (`indisunique=false`) e que `email_outbox` só tem constraints unique
em `message_id_header` e `resend_email_id` — **nenhuma** sobre `(ob_enrollment_id, ob_step_id)`. Logo o schema
**permite** 2+ linhas por matrícula/step. Como o nível externo é `SELECT e.* FROM ob_enrollments e JOIN q ON q.id=e.id`,
uma subquery que emitisse 2 linhas para a mesma matrícula faria `e` casar **duas vezes** → a matrícula entraria
**2× no laço `FOR`** no mesmo tick → **envio duplicado** (violaria a Feature 5 do PRD e a idempotência exigida para
mudança ao vivo). O raciocínio é sólido. Ressalva honesta: **hoje há 0 duplicatas** (medido: 33.263 pares
`(enrollment, step)`, **0** com >1 linha, `max=1`), então um join direto **não** fanaria out *no dado atual* — o
`LATERAL` é uma **defesa prospectiva** contra um estado que o schema permite, não a correção de um bug já manifesto.
Isso está **honestamente documentado** no snapshot ("0 duplicatas HOJE; o schema PERMITE").

**(b) O `LATERAL` elimina o fan-out de fato?** — **Sim.** O `LIMIT 1` colapsa a subquery correlacionada para **≤1
linha por matrícula**, independentemente de quantas linhas `email_outbox` tenha para o par. Reexecutei o espelho da
subquery ao vivo: **913 linhas = 913 matrículas distintas** — cardinalidade idêntica a uma seleção 1-linha-por-matrícula.
O `li_outbox` fica como `LEFT JOIN` direto com razão: a unique **parcial** `uq_li_outbox_ob_enrollment
(ob_enrollment_id) WHERE ob_enrollment_id IS NOT NULL` garante 1:1, então ali o direto não fana out.

**(c) `ORDER BY created_at DESC … LIMIT 1` é semanticamente correto para o predicado `awaiting_copy`?** — **Sim, e é a
escolha mais segura.** O predicado (`eo.id IS NULL OR eo.status='awaiting_copy'` → prio=1) precisa refletir o estado
**atual** do step. Confirmei o lifecycle no corpo vivo do `ob_tick`: o modo-AI **INSERE** em `email_outbox` com
`status='awaiting_copy'` e depois transiciona a linha (há o ramo `ELSIF v_outbox.status='awaiting_copy' THEN` que faz
o gate do envio). Pegar a linha **mais recente** é o correto: se uma tentativa antiga ficou em `awaiting_copy` mas foi
superada por uma linha mais nova já `queued`/`sent`, a matrícula **não** deve continuar presa em prio=1. A alternativa
(`created_at ASC`) poderia manter a matrícula eternamente em "preparo". Além disso, o `LATERAL` alimenta **apenas** a
chave de ordenação `prio` — **nunca** a decisão de envio (essa relê `email_outbox` no fluxo downstream). Ou seja, mesmo
que a linha escolhida fosse "errada", o efeito máximo seria posição na fila, **jamais** um envio errado ou duplicado.
O subsistema de `prio` é **seguro por construção**: só reordena.

**Parecer sobre o desvio:** **aprovado**. É um desvio que **fortalece** a garantia do PRD (idempotência) sem custo de
plano relevante (index scan `LIMIT 1` ~2.51/linha, confirmado no `EXPLAIN`), e está documentado com honestidade tanto
no snapshot quanto no `3_task.md`. É a decisão de engenharia correta.

---

## Problemas encontrados

### 🔴 Críticos

Nenhum.

### 🟡 Major

Nenhum.

### 🟢 Minor (higiene documental — não-bloqueantes)

**M1 — Números de snapshot voláteis registrados sem carimbo de tempo/volatilidade.**
`smoke-tests.md:544-549` (seção Etapa 2)
A tabela de provas fixa `909 linhas = 909 matrículas`, `prio0=404 / prio1=505`, `3 campanhas com as duas fases` e o
dry-run `email b200 56/41 · li b100 100/4 skip_cap=52 · all b300 300/107`. Na reexecução deram `913=913`,
`prio0=408 / prio1=505`, `5 campanhas` e `would_send` diferente — **drift do pool vivo**, não regressão. As
invariantes de aceite (linhas=matrículas, 0 violações, `selected_not_sendable=0`, reversão byte-a-byte) reproduziram.
O risco é apenas um leitor futuro tratar `909`/`404`/`3` como reproduzíveis e "achar uma regressão" onde só há drift.
*Correção sugerida:* carimbar o horário exato da captura e marcar esses contadores como "snapshot volátil; as
invariantes estáveis são fan-out (linhas=matrículas), 0 violações de cold-start, `selected_not_sendable=0` e a
reversão a 46.323 bytes". É a **mesma** recomendação já aberta nas reviews 1.0 (M3/M4) e 2.0 (M1) — padrão recorrente.

**M2 — A prova de "sem fan-out" ganharia robustez citando a ausência de duplicatas *e* a permissão do schema.**
`smoke-tests.md:534-539`
O texto justifica o `LATERAL` por "o índice não é unique → poderia emitir 2+ linhas". Está correto, mas convém deixar
explícito (como fiz nesta review) que **hoje há 0 duplicatas** (33.263 pares, `max=1`) e que **nenhuma constraint
unique** cobre `(ob_enrollment_id, ob_step_id)` — para que a natureza **prospectiva** da defesa (schema permite, dado
atual não manifesta) fique inequívoca e o `LATERAL` não seja mal-lido como correção de um bug ativo.
*Correção sugerida:* uma frase: "0 duplicatas hoje (medido); a defesa é contra o estado que o schema permite".

---

## ✅ Destaques positivos

1. **Prova byte-a-byte conclusiva e reproduzível.** Reverter os 2 retoques devolve o corpo aos 46.323 bytes da
   Etapa 1, sem vestígio (`li_residue=0`, `lateral_residue=0`, `prio_li_residue=0`, `prio_email_residue=0`; padrão
   antigo do `ROW_NUMBER` ausente no corpo vivo). Transforma a não-regressão de ritmo em teorema.

2. **Método âncora-aborta impecável.** O snapshot lê o corpo vivo com `pg_get_functiondef`, **exige a Etapa 1
   presente** (aborta se `selected_not_sendable` faltar), **bloqueia dupla aplicação** (aborta se o proxy `li_outbox`
   já existir), exige cada âncora **exatamente 1×**, valida **6 pós-condições** (proxies, os dois `CASE` de `prio`,
   `ORDER BY q.rn`, `FOR UPDATE OF e`, ausência do padrão antigo) e só então `EXECUTE`. Idempotente e falha fechado.

3. **Desvio consciente correto e seguro por construção.** O `LEFT JOIN LATERAL … LIMIT 1` blinda a idempotência
   contra o fan-out permitido pelo schema (não-unique confirmado), a custo de plano desprezível, e ainda escolhe a
   linha semanticamente certa (`created_at DESC`) para o predicado `awaiting_copy`. O `li_outbox` fica direto porque a
   unique parcial garante 1:1 — a assimetria entre os dois joins é **justificada pelo schema**, não arbitrária.

4. **Predicado de `prio` casado com o lifecycle real.** Confirmei no corpo vivo que o modo-AI **insere**
   `email_outbox` com `status='awaiting_copy'` e depois transiciona (ramo `ELSIF v_outbox.status='awaiting_copy'`). O
   predicado `eo.id IS NULL OR eo.status='awaiting_copy'` cobre exatamente as duas subfases de "copy ainda não pronta".
   Análogo no LinkedIn: `lo.id IS NULL OR lo.network_distance IS NULL` = "lookup do grau ainda não feito".

5. **`prio` só reordena — nunca decide envio.** As duas junções novas alimentam apenas a chave do `ROW_NUMBER()`; o
   conjunto SELECIONADO (WHERE) é idêntico ao pós-Etapa-1 (cardinalidade 913=913 confirma). Impossível, por
   construção, a Etapa 2 causar um envio a mais, a menos ou duplicado — só muda a ordem dentro da campanha.

6. **Round-robin e FIFO preservados; cold-start comprovado.** `ORDER BY q.rn, q.next_run_at` (entre campanhas) e o
   desempate `next_run_at` (FIFO dentro da fase) intactos; ao vivo, **0 de 5** campanhas com as duas fases violam a
   precedência pronto→preparo. Unitários sintéticos (`b_ready_beats_prep`, `c_fifo_within_phase`,
   `d_single_phase_identical`) registrados PASS.

7. **Sem regressão de plano e sem índice novo.** `EXPLAIN` confirma `idx_ob_enrollments_ready` dirigindo, `li_outbox`
   em hash join de 1 passada e o `LATERAL` de `email_outbox` reusando `idx_email_outbox_enrollment` (Index Cond nos
   dois campos, `LIMIT 1`). Nenhuma varredura sequencial custosa introduzida pela mudança.

8. **Sequenciamento respeitado.** O patch leu o corpo **pós-Etapa-1** (deflen 46.323, como a review 2.0 mandou) e
   não antecipou a Feature 4 (alerta `campaign_starved`, Tarefa 4.0) nem a validação `paused→active` (Tarefa 5.0),
   registrada honestamente como pendência de escopo.

---

## Conformidade

| Critério (CLAUDE.md raiz + techspec + contrato-motor) | Status | Evidência |
|---|:--:|---|
| Projeto correto (`pbvjsixlqnuzcnqahbxu`) | ✅ | todas as operações no projeto certo |
| Sempre dry-run antes de mutar; só `ob_tick(true,…)` na review | ✅ | 3 dry-runs; nenhuma mutação executada |
| Assinatura do `ob_tick` inalterada | ✅ | `boolean,integer,boolean,text[] → jsonb`, único overload |
| `SECURITY DEFINER` + `SET search_path` intactos | ✅ | `prosecdef=true`, `proconfig={search_path=public}` |
| Publicação por patch âncora-aborta | ✅ | migração `ob_tick_cold_start_prioridade_envio`; 2 âncoras únicas + 6 pós-condições |
| Resto do corpo byte-a-byte igual | ✅ | reversão → 46.323 bytes, 0 vestígios |
| Depende do corpo pós-Etapa-1 (não antecipa nada) | ✅ | Etapa 1 exigida na guarda; `selected_not_sendable` intacto (0 nos 3 dry-runs) |
| Não acelerar o tick / caps/pacing/janelas/warm-up intactos | ✅ | reservas por construção (reversão byte-a-byte); `p_batch_size`/crons não tocados |
| Sem cron/edge/segredo/índice novos | ✅ | única mudança é `CREATE OR REPLACE FUNCTION`; `EXPLAIN` sem índice novo |
| Contrato dos tipos de step intacto | ✅ | `prio` só **lê** `st.type`; `CASE r_step.type` de dispatch inalterado (reversão prova) |
| Idempotência / sem envio duplicado (Feature 5) | ✅ | `LATERAL`+`LIMIT 1`; fan-out 913=913; schema não-unique confirmado |
| Loader da Talent Pool (`ob_load_from_people`) intacto | ✅ | nenhuma alteração |
| Snapshot espelhado e fiel | ✅ | `motor/ob_tick_cold_start_prioridade_envio.sql` == aplicado |
| Idioma/estilo de código | ✅ | identificadores em inglês; comentários pt-BR sem acento — convenção do próprio `ob_tick` |

> **Sobre "tamanho de método":** o `ob_tick` é função legada gigante (~47 KB). O padrão genérico de tamanho **não se
> aplica**: PRD/techspec impõem, deliberadamente, a **mínima superfície de mudança** numa função ao vivo. Refatorar
> aqui seria o oposto do pedido e do seguro. O patch fez a escolha arquitetural correta.

---

## Critérios de sucesso do `3_task.md`

| Critério | Status | Verificação |
|---|:--:|---|
| Dentro da campanha, linha pronta-para-enviar vem **antes** da que precisa de preparação | ✅ | 0 de 5 campanhas com as duas fases violando (ao vivo) |
| **FIFO preservado dentro de cada fase**; 1 campanha/mesma fase = ordem idêntica à de hoje | ✅ | desempate `next_run_at` intacto; unitários `c_fifo_within_phase`/`d_single_phase_identical` PASS; integração `divergences_single_phase=0` |
| Round-robin **entre** campanhas intacto | ✅ | `ORDER BY q.rn, q.next_run_at` presente no corpo vivo |
| **Cold-start:** 1º convite em ≤15 min | ⏳ | comportamental — medição em minutos **consolidada na Tarefa 5.0** (não existe timestamp de ativação hoje; achado da 1.4). Registrado honestamente |
| **Ritmo por conta inalterado**; plano sem regressão custosa | ✅ | reversão byte-a-byte (teorema); `EXPLAIN` sem índice novo; reservas intactas |
| Idempotência (sem fan-out / envio duplicado) | ✅ | `LATERAL`+`LIMIT 1`; 913=913; schema não-unique confirmado; 0 duplicatas hoje |

---

## Recomendações priorizadas

1. **(Higiene documental)** M1 — carimbar horário e marcar como snapshot volátil os contadores da seção Etapa 2 do
   `smoke-tests.md` (as invariantes de aceite são fan-out linhas=matrículas, 0 violações, `selected_not_sendable=0`
   e a reversão a 46.323 bytes). Padrão recorrente das reviews 1.0/2.0.
2. **(Higiene documental)** M2 — anexar à justificativa do `LATERAL` a medição "0 duplicatas hoje + nenhuma constraint
   unique sobre `(ob_enrollment_id, ob_step_id)`", deixando explícita a natureza prospectiva da defesa.
3. **(Operacional, para a Tarefa 4.0/5.0)** A Etapa 2 já está no corpo vivo (deflen **47.699**). As tarefas seguintes
   que lerem/alterarem função devem partir deste corpo; a 4.0 mexe em `ob_engine_alerts` (função distinta) e a 5.0
   fará a medição comportamental `paused→active` que fecha o SLA de cold-start (≤15 min) — **único** critério de
   sucesso desta feature ainda não medido em minutos, corretamente deferido.

Nenhuma recomendação é bloqueante.

---

## Veredito

✅ **APROVADO.** O patch cumpre integralmente os requisitos e critérios de sucesso **que a Etapa 2 controla**. É
cirúrgico, aditivo, idempotente e **comprovadamente** preservador do resto da função (reversão **ao byte** para os
46.323 do corpo pós-Etapa-1). A chave `prio, next_run_at` entra **só** na subquery da fila, coloca o pronto-para-enviar
à frente do preparo **dentro** de cada campanha (0 de 5 violando ao vivo), mantém round-robin entre campanhas e FIFO
por fase, e não altera o conjunto selecionado (913 linhas = 913 matrículas — sem fan-out). O **desvio consciente**
(`LEFT JOIN LATERAL … LIMIT 1` para `email_outbox`) foi auditado e é **correto e superior** ao join direto da
techspec: o índice `(enrollment, step)` não é unique e não há constraint unique equivalente — o fan-out → envio
duplicado é permitido pelo schema, e o `LATERAL` o elimina por construção a custo de plano desprezível, escolhendo a
linha semanticamente certa para o predicado `awaiting_copy` (lifecycle confirmado no corpo vivo). Os três dry-runs
retornam `selected_not_sendable=0`/`dispatched=0` (Etapa 1 intacta, read-only), o `EXPLAIN` não introduz índice nem
seq scan custoso, e a assinatura/`SECURITY DEFINER`/`search_path`/loader da Talent Pool/contrato de tipos de step
estão intactos. Não há problema crítico nem major; as duas ressalvas são de precisão documental.

**Próximo passo:** aplicar M1/M2 na `smoke-tests.md` (edições de texto), e seguir para a Tarefa 4.0 (alerta
`campaign_starved` no `ob_engine_alerts`) e a Tarefa 5.0 (validação comportamental `paused→active` que fecha o SLA de
cold-start ≤15 min — a única peça ainda não medida em minutos, corretamente deferida).
