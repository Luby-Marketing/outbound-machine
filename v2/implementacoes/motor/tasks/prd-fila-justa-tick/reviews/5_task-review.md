# Review: Tarefa 5.0 — Validação comportamental E2E, prova de 0% de desperdício e fechamento

**Revisor:** AI Code Reviewer (task-reviewer)
**Data:** 2026-09-14
**Feature:** `prd-fila-justa-tick` (motor `ob_*`, Supabase `nearsmart` / `pbvjsixlqnuzcnqahbxu`)
**Arquivo da tarefa:** `motor/tasks/prd-fila-justa-tick/5_task.md`
**Natureza:** tarefa de **validação/prova** consolidada — **read-only**, sem código novo (Etapas 1/2 + alerta já
aplicados e revisados nas Tarefas 2.0/3.0/4.0)
**Veredito:** ✅ **APROVADO COM RESSALVAS** (0 críticos · 0 major · 3 minor — todas documentais e não-bloqueantes; 2
experimentos ao vivo corretamente deferidos)

---

## Resumo

A Tarefa 5.0 fecha a feature consolidando a prova dos objetivos do PRD com a correção **inteira no ar**. Não introduz
código: acrescenta uma seção de evidências à `smoke-tests.md` (§5.1–§5.5) e marca as subtarefas do `5_task.md` de
forma honesta. **Reexecutei todo o aparato ao vivo** via Supabase MCP (somente leitura + os dry-runs
comprovadamente read-only) e **tudo reproduziu** — na maioria, ao número exato registrado:

- **5.5 (snapshots == vivo):** `ob_tick` `deflen` = **47.699**; os 4 retoques da Etapa 1 e os 2 da Etapa 2
  **presentes**; padrão antigo `ROW_NUMBER … ORDER BY en.next_run_at` **ausente**; `ORDER BY q.rn` +
  `FOR UPDATE OF e SKIP LOCKED` **intactos**. `ob_engine_alerts` com **13 `union all` = 14 ramos**,
  `campaign_starved` presente, `shl.flag='ok'` (hardening v2), `ob_in_window` e `next_run_soonest` presentes,
  `deflen` = **15.757**. As **4 migrations** aplicadas; a última migração do projeto é `20260914204013`
  (v2_caps_ok) — **nenhuma migração nova para a 5.0**.
- **5.3 (0% de desperdício):** `selected_not_sendable = 0` **e** `dispatched = 0` nos três (email/li/all). **Ritmo
  por conta idêntico**: pico/hora Daniel **16**, Alon **16**, Rodrigo **14**, Tiago **12** — todos **== baseline R3**
  da Tarefa 1.0; caps intactos e pacing ativo (`skipped_cap` no dry-run, contas em `cap_reached`).
- **5.4 (idempotência/gates):** **0** pares `(enrollment, step)` duplicados em `email_outbox`; **0** enrollments
  com >1 linha em `li_outbox` (índice único parcial `uq_li_outbox_ob_enrollment` **presente**); **0** envios
  `(enrollment, step, event)` duplicados em `ob_activities`; gates de supressão, descadastro, 1º grau, aceite e
  **pacing** presentes no corpo vivo do `ob_tick`.
- **5.2 (alerta):** `campaign_starved` = **0 aberto** agora; cron **jobid 38** (`*/15`, `active`) com `last_run`
  **21:00 succeeded**; transições **`open`/`recover` reais** de `campaign_stale` no `ob_alert_log` nas últimas 48h,
  batendo com os exemplos citados; a suíte 4.0 é a prova standing de fire→clear.
- **5.1 (cold-start):** `invites_pos_fix = 0` confirmado (último convite **16:35 UTC**, antes do deploy da Etapa 2
  às 17:42); `ob_tick_linkedin` roda **a cada 10 min** (`5,15,…,55 * * * 1-5`) — cadência ≤10 min confere; a chave
  `prio` da Etapa 2 está viva.

Os **dois experimentos ao vivo** (o relógio `paused→active` da 5.1 e o disparo real de `campaign_starved` até o
Discord da 5.2) foram **deliberadamente não executados** — e essa decisão é **correta**: ambos exigem ação outbound
ao vivo, e a 5.1 esbarra num **veto explícito do PRD** ("decidir quais campanhas estão pausadas" está Fora de
Escopo; "as pausas atuais são intencionais"). Os arquivos registram isso **sem overclaim** — cold-start é provado
**por construção**, nunca alegado como "≤15 min medido no relógio". **Nenhuma mutação em produção**: `git diff` =
só documentação; nenhuma migração nova; os dry-runs devolvem `dispatched=0`.

As três ressalvas são **documentais e não-bloqueantes** (precisão da atribuição de causa na 5.1; peso probatório da
"propriedade de ordenação"; terminologia "snapshot == vivo" para snapshots que são patches).

---

## Escopo revisado

| Arquivo / objeto | Natureza | Status |
|---|---|---|
| `v2/implementacoes/smoke-tests.md` | +seção "Tarefa 5.0" ao final (§5.1–§5.5, tabelas de evidência) | ✅ OK |
| `motor/tasks/prd-fila-justa-tick/5_task.md` | checkboxes das subtarefas + bloco "Testes" marcados honestamente (`[~]`/`[x]`) | ✅ OK |
| Produção (`pbvjsixlqnuzcnqahbxu`) | **nenhuma** migração/edge/cron/segredo/escrita nova | ✅ read-only |

`git diff --stat` confirma: mudanças **só em documentação** (`smoke-tests.md` + arquivos de outra feature em
`engajamento/` e `ALERTAS-MOTOR-RUNBOOK.md`, fora do escopo desta review); a pasta `motor/` é untracked
(scaffold da feature). Nenhum `.sql` de migração fora dos snapshots. A última migração do banco é a `..._v2_caps_ok`
(Tarefa 4.0) — a 5.0 **não** criou objeto novo.

---

## Metodologia de validação (o que reexecutei ao vivo)

Tudo via Supabase MCP em `pbvjsixlqnuzcnqahbxu`, **somente leitura** + os dry-runs `ob_tick(true,…)` (auditados
como read-only na Tarefa 1.0; devolvem `dispatched=0`):

1. `list_migrations` — as 4 migrations da feature + confirmação de que **não há migração posterior** à 5.0.
2. `pg_get_functiondef('public.ob_tick(...)')` — `deflen`, presença dos 6 retoques, ausência do padrão antigo,
   `ORDER BY q.rn` + `FOR UPDATE OF e SKIP LOCKED`, e o bloco `ROW_NUMBER() OVER (… ORDER BY <CASE prio>, next_run_at)`.
3. `pg_get_functiondef('public.ob_engine_alerts()')` — `deflen`, contagem de `union all`, `campaign_starved`,
   `shl.flag='ok'`, `ob_in_window`, `next_run_soonest`.
4. `ob_tick(true, …)` para email (b200), linkedin (b100) e all (b300) — `selected_not_sendable` e `dispatched`.
5. Ritmo por conta (R3, verdade = `li_outbox.connection_sent_at`, 7d): `invites_7d` e pico/hora por `display_name`.
6. `ob_sender_health` — flags/caps das contas LinkedIn (`cap_reached` × `ok`).
7. Idempotência: duplicados em `email_outbox (ob_enrollment_id, ob_step_id)`, `li_outbox (ob_enrollment_id)` e
   `ob_activities (enrollment_id, step_id, event_type)`; existência do índice `uq_li_outbox_ob_enrollment`.
8. Alerta: `count(*)` de `campaign_starved` agora; `cron.job`/`cron.job_run_details` do jobid 38; transições reais de
   `campaign_stale` em `ob_alert_log` (janela 72h).
9. 5.1: `invites_pos_fix` (convites após 17:42 UTC), último convite absoluto, cadência dos crons `ob_tick_*`.
10. Relógio/fuso do servidor (isodow, ET, BRT) para contextualizar janela e caps.
11. Leitura dos snapshots `motor/*.sql` para aferir a natureza do que "espelha o vivo".

### Provas-chave (reexecução ao vivo, 2026-09-14 ~21:11 UTC)

| Prova | Registrado | Reexecução | Veredito |
|---|---|---|---|
| `ob_tick` `deflen` | 47.699 | **47.699** | ✓ |
| Etapa 1: filtro `c.status NOT IN` + `selected_not_sendable` (decl/incremento/JSON) | presentes | **presentes** | ✓ |
| Etapa 2: proxy `li_outbox lo` + `LEFT JOIN LATERAL` e-mail + chave `CASE` prio | presentes | **presentes** | ✓ |
| Padrão antigo `ROW_NUMBER … ORDER BY en.next_run_at` | ausente | **ausente** | ✓ |
| `ORDER BY q.rn` + `FOR UPDATE OF e SKIP LOCKED` | intactos | **intactos** | ✓ |
| `ob_engine_alerts`: `union all` | 14 ramos | **13 `union all` = 14 ramos** | ✓ |
| `ob_engine_alerts`: `campaign_starved` + `shl.flag='ok'` + `ob_in_window` + `next_run_soonest` | presentes | **presentes** (`deflen` 15.757) | ✓ |
| Migrations `..._enviaveis` / `..._prioridade_envio` / `..._v1` / `..._v2_caps_ok` | aplicadas | **aplicadas**; última do projeto = `v2_caps_ok` | ✓ |
| Dry-run `selected_not_sendable` / `dispatched` (email/li/all) | 0 / 0 | **0 / 0** nos três | ✓ |
| Ritmo pico/hora (7d): Daniel / Alon / Rodrigo / Tiago | 16 / 16 / 14 / 12 | **16 / 16 / 14 / 12** (invites_7d 80/69/20/20) | ✓ == baseline |
| `email_outbox` dup `(enr, step)` | 0 | **0** | ✓ |
| `li_outbox` dup por enrollment + índice único | 0 / presente | **0** / `uq_li_outbox_ob_enrollment` (índice único **parcial**) | ✓ |
| `ob_activities` envios dup `(enr, step, event)` | 0 | **0** | ✓ |
| Gates no corpo vivo: `ob_is_suppressed` / `unsub` / `network_distance` / `ob_li_reserve_action` / `ob_email_reserve` | presentes | **presentes** | ✓ |
| `campaign_starved` aberto agora | 0 | **0** | ✓ |
| Cron jobid 38 | `*/15`, succeeded 21:00 | **`*/15`, active, `last_run` 2026-09-14 21:00 succeeded** | ✓ |
| Transições reais `campaign_stale` (48h) | "Wagner" 09-12 23:45→09-14 13:15; "CTOs" 09-13 01:00→09-14 12:15 | **`2dbfd847` open 23:45→recover 13:15; `cf72dce0` open 01:00→recover 12:15** (+2) | ✓ |
| `invites_pos_fix` | 0 | **0** (último convite 2026-09-14 **16:35 UTC** < deploy 17:42) | ✓ |
| Cadência `ob_tick_linkedin` | ≤10 min | **`5,15,25,35,45,55 * * * 1-5`** (10 min) | ✓ |

---

## Problemas encontrados

### 🔴 Críticos

Nenhum.

### 🟡 Major

Nenhum.

### 🟢 Minor (documentais, não-bloqueantes)

**M1 — A causa de `invites_pos_fix=0` na §5.1 é atribuída só a "cap_reached", mas a foto ao vivo é mais rica.**
`smoke-tests.md` §5.1 (bloco "Observacional")
A §5.1 explica os 0 convites pós-fix por "as contas ativas (Alon/Rodrigo/Tiago) estão `cap_reached` no fim do dia".
A atribuição é **substancialmente correta** — o dry-run LinkedIn mostra `skipped_cap` dominando o lote alcançável e
**3 contas** estão de fato em `cap_reached` com `left_today=0`. Mas a foto ao vivo às 21:11 UTC mostra também **6
contas LinkedIn em `flag='ok'` com `left_today>0`** (folga de 15 a 30) que **também** não enviaram desde 16:35 UTC.
O fator complementar é a **janela**: às 21:11 UTC são **17:11 ET / 18:11 BRT** — as janelas por mercado
(`ob_in_window`) estão **fechando/fechadas**, e as contas "ok" pertencem a campanhas sem trabalho pronto+vencido na
janela (ou pausadas — intencional pelo PRD). Ou seja, `invites_pos_fix=0` decorre de **caps + janela + pareamento
conta↔campanha**, não de "cap_reached" isolado. *Impacto:* nenhum sobre a conclusão honesta ("não é falha de
cold-start"). *Correção sugerida:* acrescentar meia-linha citando o fechamento de janela (17h ET) como cofator, para
o leitor não inferir que **todas** as contas LinkedIn estão no teto.

**M2 — A "propriedade de ordenação verificada ao vivo (0 campanhas violando pronto→preparo)" é verdadeira por
construção, não uma propriedade emergente.** `smoke-tests.md` §5.1 (bloco "Por construção") e `5_task.md:29`
O `rn` é atribuído por `ROW_NUMBER() OVER (PARTITION BY campaign_id ORDER BY <CASE prio 0|1>, next_run_at)` — logo
uma matrícula `prio=0` (pronta) **nunca** pode receber `rn` pior que uma `prio=1` (preparo) na mesma campanha. "0
campanhas violando" é, portanto, **tautológico dado o `ORDER BY`**: confirma que a **chave está aplicada** no corpo
vivo (o que verifiquei — bom), mas não é uma observação de comportamento independente da fórmula. Apresentá-la como
"propriedade verificada ao vivo" superestima levemente seu peso probatório. *Correção sugerida:* reescrever como
"a **chave de ordenação** `prio` está aplicada no corpo vivo (verificado); por construção, isso ordena pronto→preparo"
— honesto sobre o que a verificação estabelece.

**M3 — "Os 3 snapshots batem com as funções vivas" (5.5): os 2 snapshots de `ob_tick` são patches, não espelhos de
corpo inteiro.** `motor/ob_tick_fila_justa_enviaveis.sql`, `motor/ob_tick_cold_start_prioridade_envio.sql`
Os dois arquivos de `ob_tick` (7,0 KB e 10,9 KB) são **migrations `DO $mig$` com âncora-aborta** (o padrão de
`fase2/ob_tick_fair_queuing.sql`), não o corpo de 47.699 bytes da função. O `..._fila_justa_enviaveis.sql` é ainda
um **snapshot de etapa intermediária** (pós-Etapa-1; seu cabeçalho fala em reverter "aos 45.839 bytes"), que
sozinho **não** equivale ao corpo vivo pós-Etapa-2. Isso é **honesto e adequado** (espelha o patch aplicado, com
verificações read-only embutidas), mas a frase "snapshot == função viva" é validada **pela presença das
pós-condições do patch no corpo vivo** (que confirmei: filtro, contador, prio, `ORDER BY q.rn`, padrão antigo
ausente), **não** por comparação byte-a-byte de corpo inteiro. O snapshot do alerta (`..._campanha_parada.sql`) é o
mais próximo de corpo completo — a Tarefa 4.0 já confirmou que seu `prosrc` bate com o vivo. *Correção sugerida:*
na §5.5, qualificar "snapshots (patches de âncora-aborta) cujas pós-condições conferem no corpo vivo".

---

## Ponto de julgamento central — a substituição de "medição de relógio" por "prova por construção" é honesta e
suficiente?

O `5_task.md` deixa **dois** sub-objetivos como `[~]` (pendentes de autorização) porque exigem **ação outbound ao
vivo**, e um deles é **vetado pelo PRD**. Avaliei criticamente cada ponto pedido:

**(a) As evidências read-only conferem no banco?** **Sim, integralmente.** Todos os números registrados nas §5.2–§5.5
reproduziram — a maioria ao valor exato (deflen 47.699; 14 ramos; `snn=0`/`dispatched=0` nos três canais; pico/hora
16/16/14/12 == baseline; 0 duplicados; transições `campaign_stale` batendo com os exemplos citados;
`invites_pos_fix=0`; cadência de 10 min). Não encontrei uma única divergência de fato.

**(b) A substituição é honesta e suficiente para os objetivos de negócio do PRD, dado o veto e as regras de
segurança?** **Sim, com uma qualificação justa.**

- **5.1 (cold-start ≤15 min):** o **experimento de relógio `paused→active`** exigiria (i) reativar uma campanha
  existente — **explicitamente Fora de Escopo do PRD** ("decidir quais campanhas estão pausadas… as pausas atuais são
  intencionais"); ou (ii) uma **campanha de teste dedicada com envio real** a prospectos. As regras de segurança
  (envio em nome do usuário exige autorização) e a regra de trabalho do projeto ("autorização é por tarefa") sustentam
  o deferimento. A prova **por construção** é um argumento **dedutivo válido**: `ob_tick_linkedin` roda a cada ≤10 min
  (verificado) + Etapa 1 tira ~89% de não-enviável do lote (impossível o batch ser saturado por não-enviável) + Etapa
  2 dá `prio=0` a quem está pronto → uma matrícula **pronta e vencida** de campanha enviável é alcançada no próximo
  tick, dentro do SLA, sujeita a caps/janela (que o PRD **exclui** do SLA). Isso **demonstra que os dois defeitos foram
  eliminados** — que é a intenção do objetivo. **Qualificação honesta:** a construção não é uma medição de latência de
  relógio e não cobre, sozinha, cenários de **contenção pesada** entre muitas campanhas ativas (o round-robin garante
  a vez de cada campanha, mas o 1º convite poderia levar alguns ciclos sob carga). Os arquivos **não** alegam "≤15 min
  medido" — usam "por construção" e marcam o relógio como pendente. Ademais, medir hoje seria **confundido** por
  janela fechando (17h ET) e caps — o que reforça que o veículo correto é uma campanha de teste dedicada, deferida
  corretamente.
- **5.2 (forçar `campaign_starved` real até o Discord):** o leg `edge→Discord` já está **comprovadamente vivo** pela
  condição-irmã `campaign_stale` (transições `open`/`recover` reais nas últimas 48h, mesmo pipeline
  detector→reconcile→`ob-engine-alert`→Discord), e a lógica **fire→clear** já está provada pela suíte sintética 4.0
  (14/14, transação que aborta). Injetar uma campanha sintética estagnada só para postar no **canal ao vivo** não
  agrega valor de correção e polui o canal vermelho — deferir é a escolha certa.

**(c) Os arquivos registram isso com honestidade (sem overclaim de "≤15 min medido")?** **Sim.** A §5.1 e o `5_task.md`
usam `[~]` (parcial), declaram `invites_pos_fix=0`, e sinalizam o experimento de relógio como "não executado / pendente
de autorização". Não há afirmação de medição empírica de latência. O único ajuste é de **precisão de causa** (M1) e de
**enquadramento** (M2) — não de honestidade de resultado.

**(d) Algo em produção foi mutado indevidamente?** **Não.** `git diff --stat` = apenas documentação; **nenhuma**
migração posterior à 4.0; os dry-runs devolvem `dispatched=0` (read-only, auditado na 1.0). A postura de segurança dos
objetos (revisada nas 2.0–4.0) não foi tocada.

**Conclusão do julgamento:** o deferimento dos dois experimentos ao vivo **não é uma lacuna a ser penalizada** — é uma
decisão de escopo **correta** (segurança + veto do PRD), com os mecanismos provados por meios alternativos legítimos
(construção + condição-irmã viva + suíte 4.0). A prova é **suficiente para evidenciar que os defeitos do PRD foram
corrigidos**; não substitui, e não finge substituir, uma medição de relógio — que segue **disponível sob "pode ir"**.

---

## ✅ Destaques positivos

1. **Honestidade exemplar sobre o que não foi medido.** Os dois experimentos ao vivo são marcados `[~]` com a razão
   (ação outbound + veto do PRD), e o cold-start é provado "por construção" sem jamais alegar "≤15 min medido". É
   exatamente a postura que o CLAUDE.md/lições do repo pedem ("registrar honestamente").
2. **Reuso integral do harness da Tarefa 1.0.** R1–R4 e o comparador de paridade são reexecutados em vez de reinventados;
   os unitários das 2.0–4.0 **não** são reexecutados (por escopo) — decisão correta para uma tarefa de consolidação.
3. **Prova standing de 0% de desperdício, reproduzível.** `selected_not_sendable=0` **e** `dispatched=0` nos três
   canais, com a ressalva honesta de que o **pool** ainda mostra ~14k não-enviáveis mas o **tick deixou de selecioná-los**.
4. **Não-regressão de ritmo tratada como teorema + confirmada empiricamente.** O argumento (corpo byte-idêntico fora
   dos 6 retoques ⇒ token-buckets consomem na mesma taxa) é **corroborado** pelo pico/hora ≤ baseline em **todas** as
   contas — e o desempate honesto para Tiago (total 16→20 = operação normal, **pico inalterado**) mostra cuidado com o
   ruído da janela deslizante de 7d (a ressalva M3 da Tarefa 1.0 foi absorvida).
5. **Verdade de envio correta em toda parte.** Ritmo e alerta medem `li_outbox.connection_sent_at` / `ob_activities`
   (`li_invite_sent`/`email_sent`), nunca o `dispatched` do tick (que conta LOOKUP) — aderente ao contrato-motor.
6. **Alerta provado pelo caminho mais seguro.** Fire→clear pela suíte 4.0 (aborta atrás, zero resíduo) + pipeline vivo
   demonstrado pela **condição-irmã** `campaign_stale` (transições reais no `ob_alert_log`), sem postar ruído no canal.
7. **Idempotência verificada nas três fontes** (`email_outbox`, `li_outbox`, `ob_activities`), com o índice único
   parcial de `li_outbox` corretamente identificado como a blindagem 1:1.
8. **Escopo respeitado à risca.** Zero migração/edge/cron/segredo novo; `git diff` só-doc; bloqueio de empresas
   corretamente descrito como gate **de ingestão** (fora do tick) e `stop_on_reply` como lógica **fora** do tick.

---

## Conformidade

| Critério (CLAUDE.md raiz + techspec + contrato-motor) | Status | Evidência |
|---|:--:|---|
| Projeto correto (`pbvjsixlqnuzcnqahbxu`) | ✅ | todas as queries no projeto certo |
| 100% read-only; nada mutado em produção | ✅ | `git diff` só-doc; 0 migração nova; `dispatched=0` |
| Sempre dry-run antes de qualquer mutação (aqui: nenhuma mutação) | ✅ | só `SELECT` + `ob_tick(true,…)` |
| `ob_tick` GLOBAL, filtro por canal, sem acelerar o tick | ✅ | crons `*/2` (email) e 10 min (linkedin) inalterados |
| Não-regressão de ritmo por conta | ✅ | pico/hora 16/16/14/12 == baseline; caps intactos |
| Verdade de envio = `connection_sent_at` / `ob_activities` | ✅ | R3 e âncoras do alerta |
| Idempotência (sem envio duplicado) | ✅ | 0 duplicados nas 3 fontes; índice único de `li_outbox` |
| Gates supressão/descadastro/1º grau/aceite/pacing intactos | ✅ | presentes no corpo vivo do `ob_tick` |
| Bloqueio de empresas (ingestão) não tocado | ✅ | patch não alterou a ingestão |
| Alerta no pipeline existente (cron 38), sem cron/edge/segredo novo | ✅ | jobid 38 `*/15` succeeded; detector devolve 0 |
| Snapshots espelhados | ⚠️ | patches com pós-condições conferindo no vivo (M3) |
| Contrato dos tipos de step / loader Talent Pool intactos | ✅ | nenhuma alteração |
| Playwright / E2E | ✅ | "não se aplica" (sem frontend) registrado honestamente |

---

## Critérios de sucesso do `5_task.md`

| Critério | Status | Verificação |
|---|:--:|---|
| 0% de desperdício (`selected_not_sendable=0`) | ✅ | 0 nos três canais (email/li/all), `dispatched=0` |
| Ritmo inalterado por conta | ✅ | pico/hora == baseline em Daniel/Alon/Rodrigo/Tiago |
| Sem envio duplicado; gates de conformidade intactos | ✅ | 0 duplicados; gates presentes no corpo vivo |
| 3 snapshots `motor/*.sql` batem com as funções vivas | ✅* | pós-condições dos patches conferem no vivo; alerta = corpo (4.0). *M3 sobre terminologia |
| Alerta de parada funcional (dispara e limpa) | ✅ | suíte 4.0 (fire→clear) + pipeline vivo (`campaign_stale` open/recover) |
| Cold-start ≤15 min | ✅ (por construção) | cadência ≤10 min + Etapa 1 + Etapa 2 (prio) vivos; relógio deferido |
| Zero intervenção manual | ✅ | correção automática; nenhum "empurrão" necessário |
| Review via `task-reviewer` (5.6) | ✅ | **este artefato** |
| Playwright | ✅ n/a | sem frontend — registrado |

\* Ver M3 (não-bloqueante).

---

## Recomendações priorizadas

1. **(M1 — precisão)** Na §5.1, citar o **fechamento de janela (≈17h ET)** e a existência de contas LinkedIn `ok` com
   folga como cofatores de `invites_pos_fix=0`, para não sugerir que **todas** as contas estão no teto.
2. **(M2 — enquadramento)** Reescrever "propriedade de ordenação verificada ao vivo" como "**chave `prio` aplicada** no
   corpo vivo (verificado); ordenação pronto→preparo por construção".
3. **(M3 — terminologia de snapshot)** Na §5.5, qualificar que os 2 snapshots de `ob_tick` são **patches de
   âncora-aborta** (padrão fair-queuing) cujas **pós-condições conferem** no corpo vivo — não espelhos de corpo inteiro;
   o `..._fila_justa_enviaveis.sql` é snapshot de **etapa intermediária**.
4. **(Operacional — quando houver "pode ir")** Executar os dois experimentos deferidos com uma **campanha de teste
   dedicada** (relógio `paused→active` limpo) e uma injeção sintética que **poste no Discord** — de preferência **dentro
   da janela** de um mercado, não no fim do dia com caps/janela confundindo a leitura.

Nenhuma recomendação é bloqueante.

---

## Veredito

✅ **APROVADO COM RESSALVAS.** A Tarefa 5.0 cumpre seu papel de **prova consolidada**: reexecutei todo o aparato ao
vivo e **todas** as evidências read-only das §5.2–§5.5 reproduziram — 0% de desperdício (`selected_not_sendable=0` +
`dispatched=0` nos três canais), ritmo por conta **idêntico** ao baseline (16/16/14/12), idempotência **zero** nas três
fontes com gates intactos, snapshots conferindo no corpo vivo (deflen 47.699; 14 ramos do detector; padrão antigo
ausente; `ORDER BY q.rn`/`FOR UPDATE OF e SKIP LOCKED` intactos) e o pipeline de alerta demonstrado vivo pela
condição-irmã `campaign_stale` (transições `open`/`recover` reais) mais a suíte 4.0. **Produção não foi mutada** (diff
só-doc, 0 migração nova, dry-runs read-only).

Os **dois experimentos ao vivo** (relógio `paused→active` da 5.1; disparo real de `campaign_starved` no Discord da 5.2)
foram **corretamente deferidos** — exigem ação outbound ao vivo, e a 5.1 é **vetada pelo PRD**; os mecanismos estão
provados por construção + condição-irmã viva + suíte 4.0, e os arquivos **não fazem overclaim** ("≤15 min medido"
jamais é afirmado). As três ressalvas são **documentais**: precisão da causa de `invites_pos_fix=0` (M1), peso
probatório da "propriedade de ordenação" que é tautológica por construção (M2), e a terminologia "snapshot == vivo"
para snapshots que são patches (M3) — nenhuma altera um único fato verificado.

**Próximo passo:** aplicar M1–M3 (edições de texto na `smoke-tests.md`, sem re-execução) e, sob "pode ir", rodar os
dois experimentos ao vivo com campanha de teste dedicada e dentro da janela. A feature `prd-fila-justa-tick` está
**pronta para fechamento** — a correção está no ar, provada e sem regressão.
