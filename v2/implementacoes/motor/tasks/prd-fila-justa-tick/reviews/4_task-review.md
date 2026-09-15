# Review: Tarefa 4.0 — Alerta de estagnação `campaign_starved` no `ob_engine_alerts`

**Revisor:** AI Code Reviewer (task-reviewer)
**Data:** 2026-09-14
**Feature:** `prd-fila-justa-tick` (motor `ob_*`, Supabase `nearsmart` / `pbvjsixlqnuzcnqahbxu`)
**Arquivo da tarefa:** `motor/tasks/prd-fila-justa-tick/4_task.md`
**Migração:** `20260914181833_ob_engine_alerts_campaign_starved_v1` (registrada; posterior a `ob_eng_alerts_v3_notifiable_hardening` de 2026-09-11)
**Veredito:** ✅ **APROVADO COM RESSALVAS** (0 críticos · 0 major · 3 minor — todas não-bloqueantes)

---

## Resumo

A Tarefa 4.0 acrescenta a **14ª condição** (`campaign_starved:<campaign_id>`) ao detector `public.ob_engine_alerts()`,
fechando o buraco de "parada silenciosa": campanha **ativa + em janela + fila vencida + caps disponíveis + 0 envio
REAL ≥3h**. Pega carona no pipeline existente (cron jobid 38 → `ob_alert_reconcile('engine')` → edge
`ob-engine-alert`) — **sem cron, edge ou segredo novos** — exatamente como a techspec (Feature 4) e o `4_task.md`
especificam. Reverifiquei **tudo ao vivo** via Supabase MCP (somente leitura + a suíte de teste que aborta a
transação); os pontos centrais reproduziram:

- **Condições 1–13 preservadas VERBATIM.** O md5 do bloco SQL de 1–13 (`select 'send_error:linkedin'` … `left_today')::int, 0) > 0)`)
  do corpo vivo é **idêntico** ao da migração anterior `ob_eng_alerts_v2_review` (`b01edd216689be769eac09ac1b2f068f`
  em ambos). A `v3_notifiable_hardening` sequer menciona `ob_engine_alerts`. Logo a 4.0 não alterou uma vírgula do
  SQL das 13 condições vivas — só anexou a 14ª.
- **14 ramos** (13 `union all`), conferidos programaticamente contra o banco.
- **Detector devolve 0 linhas `campaign_starved` agora** → o próximo cron não gera alerta-surpresa.
- **Suíte 14/14 PASS**, reexecutada por mim; termina em `raise exception` e **rola tudo atrás** (sem resíduo).
- **Envio REAL, não o `dispatched` do tick:** confirmei na definição da view que `ob_campaign_health.last_dispatch_at`
  = `max(created_at) FILTER (event_type IN ('li_invite_sent','li_message_sent','email_sent'))` de `ob_activities`.
  Honra o contrato-motor / lição #5.
- **Segurança/pipeline intactos:** `SECURITY DEFINER`, `search_path=public`, `revoke` de public/anon/authenticated,
  `grant execute` só a `service_role`; comment vivo diz "14 condicoes".

As três ressalvas são **menores e não-bloqueantes**: (1) o snapshot `.sql` diverge do banco **apenas nos comentários**
da condição 14 (o arquivo é mais verboso — a lógica SQL é byte-a-byte idêntica); (2) a cláusula de caps não exclui
sender `disconnected_recent`, abrindo um cenário estreito de alerta **redundante** (co-dispara com a condição 4); e
(3) um falso-negativo de "busy-loop" que só o `campaign_stale` (>26h) pega. A condição está **em produção** desde
2026-09-14 e devolve 0 linhas — deploy seguro.

---

## Escopo revisado

| Arquivo / objeto | Natureza | Status |
|---|---|---|
| **Função viva `public.ob_engine_alerts()`** (Supabase) | reescrita completa; +1 ramo (`union all` 12→13, 14 branches) | ✅ OK |
| `motor/ob_engine_alerts_campanha_parada.sql` | snapshot-espelho | ⚠️ 1 minor (comentário da cond. 14 ≠ DB; SQL = DB) |
| `motor/ob_engine_alerts_campanha_parada.test.sql` | suíte `do $suite$`, 14 asserções, aborta atrás | ✅ OK (14/14 reexecutado) |
| `motor/tasks/prd-fila-justa-tick/4_task.md` | subtarefas 4.1–4.5 + testes marcados `[x]` com resumo honesto | ✅ OK |
| Produção (`pbvjsixlqnuzcnqahbxu`) | 1 migração (`CREATE OR REPLACE FUNCTION`); nenhum cron/edge/segredo/tabela/índice novos | ✅ escopo respeitado |

---

## Metodologia de validação (o que reexecutei ao vivo)

Tudo via Supabase MCP em `pbvjsixlqnuzcnqahbxu`, **somente leitura** + a suíte (que aborta sozinha):

1. `pg_get_functiondef('public.ob_engine_alerts()')` — corpo vivo integral.
2. Contagem de ramos (`union all` = 13 → 14 branches) e ocorrências de `campaign_starved` (1) por `replace()`.
3. **Diff verbatim 1–13**: md5 do bloco SQL comum entre corpo vivo e as migrações `ob_eng_alerts_v1`/`v2_review`
   (`supabase_migrations.schema_migrations.statements`).
4. Colunas reais de `ob_campaign_health`, `ob_sender_health`, `ob_campaigns`, `email_senders`.
5. Definições vivas de `ob_campaign_health`, `ob_sender_health`, `ob_alert_reconcile(text)`.
6. Assinatura de `ob_in_window(text,int[],int,int) → bool`.
7. `count(*)` de `campaign_starved` agora (= 0) + composição das campanhas ativas (ativas / overdue / backlog≥3h).
8. Corpo vivo do `ob_tick` — ramo `invite` (1º grau) e tratamento de conta inativa/erro.
9. Suíte `ob_engine_alerts_campanha_parada.test.sql` reexecutada (14/14).
10. `EXPLAIN (ANALYZE, BUFFERS)` do detector inteiro **e** do ramo 14 isolado.
11. `pg_proc`: `prosecdef`, `proconfig`, `proacl`, comment.
12. `list_migrations` (registro da migração da 4.0).

### Provas-chave

| Prova | Resultado | Veredito |
|---|---|---|
| Ramos do `union all` (corpo vivo) | 13 `union all` → **14 branches** | ✓ contagem confere |
| md5 do SQL das condições 1–13: corpo vivo × `ob_eng_alerts_v2_review` | `b01edd21…` == `b01edd21…` | ✓ **verbatim** |
| `v3_notifiable_hardening` menciona `ob_engine_alerts`? | não | ✓ v2_review era a def viva anterior |
| `count(*) campaign_starved` agora | **0** | ✓ sem alerta-surpresa |
| Suíte de teste | **14/14 PASS · FALHAS: (nenhuma)** | ✓ e aborta → 0 resíduo |
| `last_dispatch_at` (view) | `ob_activities` `li_invite_sent`/`li_message_sent`/`email_sent` | ✓ envio REAL, não `dispatched` |
| `prosecdef` / `proconfig` / `proacl` | `true` / `{search_path=public}` / `service_role`+owner | ✓ postura correta |
| comment vivo | "…14 condicoes…campaign_starved…" | ✓ |
| `EXPLAIN` detector inteiro | 688 ms · 154k buffers · 5 linhas | ✓ ok p/ `*/15` |
| `EXPLAIN` ramo 14 isolado | **61 ms · 20.7k buffers · 0 linhas** | ✓ fração pequena; plano sadio |

### Contrato reutilizado sem alteração (verificado)

- **`ob_alert_reconcile('engine')`**: faz o diff `_cur` (= `ob_engine_alerts()`) × `ob_alert_state` — `DELETE`
  (→ `recover`) e `INSERT WHERE NOT EXISTS` (→ `open`), grava em `ob_alert_log`. A chave `campaign_starved:<id>`
  herda o dedup "caiu→voltou" **de graça**. `ob_alert_state.alert_key` é PK e o `INSERT` **não tem `ON CONFLICT`**;
  como o detector emite **uma linha por campanha** (chave única), não há risco de chave duplicada. ✓
- **Envio real**: `ob_campaign_health.last_dispatch_at` deriva de `ob_activities` (nunca do contador `dispatched`
  do tick, que conta LOOKUP). ✓ (contrato-motor / lição #5).

---

## Problemas encontrados

### 🔴 Críticos

Nenhum.

### 🟡 Major

Nenhum.

### 🟢 Minor (não-bloqueantes)

**M1 — Snapshot `ob_engine_alerts_campanha_parada.sql` diverge do banco no comentário da condição 14.**
`motor/ob_engine_alerts_campanha_parada.sql:286-308`
O **SQL executável** da condição 14 é **byte-a-byte idêntico** ao corpo vivo (conferi linha a linha), e as condições
1–13 (comentários condensados inclusive) batem com o DB. Mas o **bloco de comentário** da condição 14 no arquivo é
**mais verboso** que o aplicado: o arquivo traz crases e parênteses extras que o corpo vivo não tem, p.ex.
- arquivo: `` O `campaign_stale` (condicao 8) `` · banco: `O campaign_stale (condicao 8)`
- arquivo: `a) campanha 'active' (pausada/arquivada nao envia de proposito);` · banco: `a) campanha 'active';`
- arquivo: itens `b)`…`f)` com explicações entre parênteses que o banco não tem.

Ou seja, o texto do arquivo **não é** o texto que foi aplicado (a migração levou a versão condensada). "file = DB"
vale **só na lógica**, como o `4_task.md` de fato pede ("bater byte-a-byte **na lógica**"). É higiene de snapshot:
o arquivo é mais rico, então não engana sobre comportamento, mas contraria o princípio do repo ("mirror the file so
the snapshot stays honest / o banco é a fonte da verdade"). *Correção sugerida:* re-gerar o corpo do snapshot a
partir de `pg_get_functiondef` (ou reaplicar via migração a versão verbosa, se o comentário rico for desejado no DB),
de modo que arquivo e banco coincidam também nos comentários.

**M2 — A cláusula de caps não exclui sender `disconnected_recent` → possível alerta redundante.**
`ob_engine_alerts()` — ramo 14, `exists (...)`
O `exists` exige `shl.active is true and shl.left_today>0 and shl.weekly_left>0`, o que corretamente derruba
`inactive`/`inactive_with_queue` (não-active) e `cap_reached` (left/weekly = 0). Mas **não** exclui
`flag='disconnected_recent'`: uma conta LinkedIn desconectada continua `active=true` em `li_senders` e — por não
estar enviando — mantém `left_today`/`weekly_left` cheios. Então uma campanha parada **por causa da desconexão**
pode abrir `campaign_starved` **em cima** da condição 4 (`li_account_down`), que já alerta o mesmo problema. O PRD
lista "conta desconectada (já tratada por outro fluxo)" como caso de borda que **não** é falha de campanha, e o
techspec trabalha o tempo todo para "errar para MENOS" e não erodir o canal vermelho com ruído.

O gatilho é **estreito** (mitigação honesta): enquanto a conta está desconectada, o tick reagenda as matrículas do
lookup para `now()+3min`, então `next_run_soonest` fica no futuro e a **âncora `next_run_soonest < now()-3h`
bloqueia** o disparo no caso comum. Só abriria se o backlog dessa campanha ficasse ≥3h sem ser alcançado pelo tick
(ex.: saturação de lote) **e** o sender seguisse `active`+cap. Some-se a isso que o techspec declara falsos-positivos
"aceitos e ajustáveis" e que nomear a campanha permite descartar — daí **minor**, não major. *Correção sugerida
(trivial e segura):* trocar o predicado LinkedIn por `shl.flag = 'ok'` (equivale a `active` + `left_today>0` +
`weekly_left>0` **e** exclui `disconnected_recent`) — compatível com as 14 asserções atuais (no teste o sender fica
`flag='ok'`). O lado e-mail não tem conceito de desconexão, então `she.active is true and she.left_today>0` já basta.

**M3 — Falso-negativo do "busy-loop": só o `campaign_stale` (>26h) o pega, não a condição 14.**
`ob_engine_alerts()` — ramo 14, âncoras `overdue_15m>0` + `next_run_soonest<now()-3h`
Se uma campanha ativa está "ocupada porém improdutiva" — matrículas reagendadas a cada poucos minutos (loop de
lookup que nunca confirma `network_distance`, ou deferimentos repetidos de token-bucket) — o `next_run_at` é sempre
empurrado para o futuro próximo, então `next_run_soonest` **não** fica <3h e `overdue_15m` pode ficar 0. A condição
14 **não dispara**, embora não saia envio REAL nenhum por horas. O backstop é a condição 8 (`campaign_stale`,
`last_dispatch_at < now()-26h`), que pega no dia seguinte. Isso é **limitação honesta** (a condição 14 detecta
*backlog vencido*, não *loop ocupado*), não um bug — o critério de sucesso da tarefa é sobre "fila vencida", que ela
cobre. *Recomendação:* registrar essa fronteira no snapshot/runbook para o operador não presumir que a condição 14
captura todo estagnamento no mesmo dia.

---

## ✅ Destaques positivos

1. **Preservação verbatim das 13 condições — provada por hash, não por leitura.** md5 do SQL de 1–13 do corpo vivo ==
   md5 da migração `ob_eng_alerts_v2_review` (a def viva anterior). Nenhum ramo existente foi tocado; a reescrita
   completa (obrigatória num `union all` único) foi feita sem regressão.
2. **Mede envio REAL.** `last_dispatch_at` vem de `ob_activities` (`li_invite_sent`/`li_message_sent`/`email_sent`),
   nunca do `dispatched` do tick (que conta lookup) — exatamente a lição #5 do contrato-motor que a tarefa citou.
3. **Janela por campanha, não coarse UTC.** Usa `ob_in_window(c.timezone, c.active_days, c.start_hour, c.end_hour)`,
   o **mesmo** predicado do `ob_tick`. É mais correto que a guarda 13–23 UTC sugerida no techspec: uma campanha BR e
   uma US têm janelas diferentes, e alertar fora da janela seria alarme falso. Desvio consciente e **superior**.
4. **Âncora anti-cold-start dupla.** Exigir `next_run_soonest < now()-3h` além de `last_dispatch < now()-3h` impede
   que uma campanha recém-ativada (backlog de 20 min, nunca despachou) abra "PARADA há 3h" no susto — o teste 07
   fixa esse comportamento.
5. **Caps de verdade, no sender FIXADO.** O `exists` casa `assigned_linkedin_account`/`assigned_email_sender_id` da
   matrícula vencida com `ob_sender_health`, exigindo folga real (`left_today>0` [+ `weekly_left>0` no LinkedIn]).
   O join de e-mail via `email_senders.from_email = ob_sender_health.account` está **correto** (confirmei na
   definição da view). "Todo sender no teto → não abre" verificado (testes 04 e 10).
6. **1º grau não precisa de guarda — e a leitura do `ob_tick` confere.** No ramo `invite`, `v_is_first`
   (`network_distance` FIRST/DISTANCE_1) marca o passo `skipped`, seta `connection_accepted_at` e **avança/completa**
   a matrícula. Audiência toda 1º grau **drena** — não vira backlog vencido de 3h. O teste 05 modela o estado
   terminal (`completed`), que é honestamente a ponta desse fluxo.
7. **Dedup herdado sem risco de chave duplicada.** `ob_alert_reconcile('engine')` faz o diff; a chave
   `campaign_starved:<id>` é única por campanha (PK de `ob_alert_state`, `INSERT` sem `ON CONFLICT`). Testes 12–14
   provam abre/idempotente/voltou.
8. **Suíte robusta e segura.** 100% sintética, janela determinística sem relógio falso (escolhe o fuso p/ hora local
   14h), **recusa imprimir o placar** se não rodarem as 14 asserções, e **aborta a transação** no fim (garantia
   contra produção). Cobre positivo LI + e-mail e 8 negativos, com limpeza recortada por `alert_key` (nunca por
   `transition`, que é multi-subsistema).
9. **Deploy seguro.** Detector devolve **0** `campaign_starved` agora; nenhum alerta-surpresa no próximo cron.
   Postura de segurança do objeto intacta (`SECURITY DEFINER`, `search_path` pinado, grants fechados).
10. **Performance dentro do orçamento.** Ramo 14 isolado: 61 ms / 20,7k buffers; plano usa `idx_ob_enrollments_lead`
    por `campaign_id` (sem seq scan na tabela grande) e materializa `ob_sender_health` como hash bounded (13 li +
    47 email). Adequado a um cron `*/15`.

---

## Conformidade

| Critério (CLAUDE.md raiz + techspec + contrato-motor) | Status | Evidência |
|---|:--:|---|
| Projeto correto (`pbvjsixlqnuzcnqahbxu`) | ✅ | todas as operações no projeto certo |
| Só leitura na review; suíte aborta atrás | ✅ | nenhuma mutação persistida |
| `union all` único reescrito por inteiro; 1–13 intactas | ✅ | md5 idêntico ao v2_review; 14 branches |
| Sem cron/edge/segredo/tabela/índice novos | ✅ | única mudança é `CREATE OR REPLACE FUNCTION` |
| Envio REAL, não `dispatched` | ✅ | `last_dispatch_at` de `ob_activities` |
| Janela = predicado do tick | ✅ | `ob_in_window(...)` por campanha |
| Dedup "caiu→voltou" por `alert_key`, nunca `transition` | ✅ | reconcile + suíte recorta por `alert_key` |
| Mensagem pt-BR, texto puro, sem PII além de nome+contagens | ✅ | `'<nome> · PARADA ha Xh: N matricula(s)…'`; teste 02 checa ausência de `@` |
| Limiar 3h (decisão da usuária) | ✅ | `interval '3 hours'` nas duas âncoras |
| `SECURITY DEFINER` + `search_path` + grants | ✅ | `prosecdef=true`, `{search_path=public}`, `service_role`+owner |
| Snapshot espelhado | ⚠️ | lógica = DB; **comentário da cond. 14 diverge** (M1) |
| Contrato dos tipos de step / loader Talent Pool intactos | ✅ | nenhuma alteração |
| Idioma/estilo | ✅ | identificadores em inglês; comentários pt-BR sem acento — convenção do próprio detector |

> **Sobre "tamanho de função":** `ob_engine_alerts` é um `union all` único e propositalmente monolítico (estendê-lo
> exige reescrevê-lo). O padrão genérico de tamanho **não se aplica** — a tarefa pede a mínima superfície de mudança
> num detector ao vivo, e foi o que se fez.

---

## Critérios de sucesso do `4_task.md`

| Critério | Status | Verificação |
|---|:--:|---|
| Dispara **só** com active + em janela + fila vencida + caps + 0 envio real ≥3h | ✅ | teste 01 (abre) + 02 (texto); âncoras conferidas |
| **Não** dispara fora da janela | ✅ | teste 03 (`ob_in_window` fecha) |
| **Não** dispara com sender no teto (`cap_reached`) | ✅ | testes 04 e 10 |
| **Não** dispara em audiência toda 1º grau | ✅* | teste 05 (estado terminal `completed`) + drain do `ob_tick` confirmado; *M3 nota a fronteira do "busy-loop" |
| `reconcile` emite "voltou" quando volta a enviar | ✅ | testes 12–14 |
| Nenhum ramo 1–13 quebrado; contagem confere pós-reescrita | ✅ | md5 verbatim; 14 branches |
| Mensagem pt-BR, autoexplicativa, sem PII | ✅ | teste 02; comment vivo |
| Deploy sem alerta-surpresa | ✅ | `count(*)=0` agora |

---

## Recomendações priorizadas

1. **(M1 — higiene de snapshot)** Re-sincronizar `motor/ob_engine_alerts_campanha_parada.sql` com o corpo vivo nos
   **comentários** da condição 14 (regenerar do `pg_get_functiondef`, ou reaplicar a versão verbosa se o comentário
   rico for desejado no DB). Hoje só a lógica bate.
2. **(M2 — refinamento de falso-positivo, opcional)** Trocar o predicado LinkedIn do `exists` por `shl.flag = 'ok'`
   para excluir `disconnected_recent` (evita alerta redundante com a condição 4). Compatível com as 14 asserções.
3. **(M3 — documentação)** Anotar no snapshot/runbook que a condição 14 detecta *backlog vencido*, não *loop
   ocupado*; o `campaign_stale` (>26h) é o backstop deste último.
4. **(Operacional, 5.0)** A validação comportamental em janela real (`ob-engine-alert → Discord`, operador recebe e
   vê limpar) foi corretamente deferida para a Tarefa 5.0 — não exercida aqui para não postar no canal.

Nenhuma recomendação é bloqueante.

---

## Veredito

✅ **APROVADO COM RESSALVAS.** A condição `campaign_starved` cumpre integralmente o que o `4_task.md` e a techspec
(Feature 4) pedem: reescrita completa e **defensiva** do `union all`, com as 13 condições vivas preservadas
**verbatim** (provado por hash contra a migração anterior), a 14ª medindo **envio real** (`ob_activities`, não o
`dispatched` do tick), **janela por campanha** (`ob_in_window`, o predicado do próprio tick), **âncora dupla** contra
o susto de cold-start, **caps no sender fixado** e **dedup herdado** do `ob_alert_reconcile` sem risco de chave
duplicada. Pega carona no cron jobid 38 sem cron/edge/segredo novos, a postura de segurança do objeto está intacta,
o detector devolve **0** linhas agora (deploy sem surpresa) e a suíte reexecutada dá **14/14 PASS** abortando a
transação (zero resíduo). Performance do ramo (61 ms) é uma fração pequena do detector e o plano é sadio.

As três ressalvas são **menores e não-bloqueantes**: (M1) o snapshot `.sql` diverge do banco **apenas nos
comentários** da condição 14 — a lógica é idêntica, mas convém re-sincronizar para o snapshot não mentir; (M2) o
`exists` de caps não exclui sender `disconnected_recent`, abrindo um cenário **estreito e mitigado** de alerta
redundante com a condição 4 (fix trivial e seguro: `shl.flag='ok'`); (M3) um falso-negativo de "busy-loop" que o
`campaign_stale` (>26h) já cobre. Nada disso impede o uso em produção — onde, de fato, a condição já está.

**Próximo passo:** aplicar M1 (re-sync do snapshot) e, se desejado, M2 (refinamento anti-redundância); seguir para a
Tarefa 5.0 (validação comportamental `paused→active` + o alerta percorrendo até o Discord e limpando).

---

## Adendo — ressalvas resolvidas (2026-09-14, pós-review)

As três ressalvas foram tratadas no mesmo dia.

- **M2 — resolvido.** Caps do LinkedIn agora via `shl.flag = 'ok'` (que exige `active` + **conectado** +
  cota diária/semanal), em vez de `left_today>0 and weekly_left>0` cru — assim uma conta
  `disconnected_recent` (que fica `active=true` com cota cheia) **não** conta como "caps disponíveis", e a
  14 não co-dispara com a condição 4. E-mail continua com `left_today>0` (o flag de e-mail não reflete cap).
  Migração **`ob_engine_alerts_campaign_starved_v2_caps_ok`**. Pós-deploy: **14 ramos**, `campaign_starved`
  = **0 linhas agora**; suíte reexecutada **14/14 PASS**.
- **M1 — resolvido.** O snapshot `motor/ob_engine_alerts_campanha_parada.sql` foi regenerado a partir do
  `pg_get_functiondef` vivo: o **corpo da função é byte-a-byte igual ao `prosrc`** (len 15532,
  `md5=b1671827d4046428c8588eaa578e4942` nos dois). O bloco de comentário-cabeçalho (fora do `prosrc`)
  permanece como documentação, sem mais o token literal de delimitador que confundia a extração.
- **M3 — documentado.** A limitação de *busy-loop* (matrículas reagendadas a cada poucos minutos mantêm
  `next_run_soonest` no futuro → só a condição 8 `campaign_stale` cobre) está registrada no
  `fase2/ALERTAS-MOTOR-RUNBOOK.md` e no cabeçalho do snapshot, como limitação intencional (a 14 vigia a
  fila **parada**, não a que gira sem sair).

Nenhuma alteração de produção além do `create or replace` da função (aditivo; detector segue devolvendo 0
`campaign_starved` agora). **Veredito mantido: ✅ aprovado, ressalvas fechadas.**
