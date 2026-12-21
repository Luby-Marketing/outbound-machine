# Rotina de Engajamento no LinkedIn (`ob_eng_*`) — v1 curtir/reagir

Subsistema dedicado do motor. **Não** é passo de cadência (`ob_steps`): o comportamento é
recorrente (reagir aos posts novos do lead por N dias, teto por lead, idempotência por post).

> 🚫 **Não existe desfazer neste subsistema.** O RF-11 saiu do escopo do v1 em **2026-09-09**, depois
> que a tarefa 3.0 provou contra a API real que esta instância da Unipile **não tem rota de remoção de
> reação** (contrato #15). **Toda reação é irreversível pela API** — a remoção é manual, a partir do
> ledger. Nada aqui pode escrever `undone` nem prometer reversão.

Plano/spec: [`tasks/prd-engajamento-linkedin/`](tasks/prd-engajamento-linkedin/) (PRD, techspec, tarefas, reviews, QA, bugs). Convenções da feature: [`CLAUDE.md`](CLAUDE.md).
Banco: `nearsmart` / `pbvjsixlqnuzcnqahbxu`.

| Arquivo | O que é |
|---|---|
| [`tasks/prd-engajamento-linkedin/`](tasks/prd-engajamento-linkedin/) | **O plano** — PRD (RF-01…RF-17), techspec, as 10 tarefas, os reviews, o QA e os bugs. Veio do repo `profile_engagement` em 2026-09-11 |
| [`tasks/prd-comentarios-linkedin/prd.md`](tasks/prd-comentarios-linkedin/prd.md) | A **v2** — comentar publicações (RF-18+). **Só PRD, não construída.** |
| `create_*.md` · `execute_*.md` | Os prompts que produzem e executam uma feature: PRD → techspec → tarefas → execução → review → QA → bugfix |
| [`CLAUDE.md`](CLAUDE.md) | Convenções desta feature: fonte da verdade, divergências da techspec, invariantes `ob_eng_*`, não-negociáveis, lições |
| `001_ob_eng_schema.sql` | 4 tabelas + `li_senders.daily_react_cap` + índices + triggers + RLS |
| `002_ob_eng_health_view.sql` | View `ob_eng_health` (RF-14) |
| `003_ob_eng_hardening.sql` | **Obrigatório**: grants, completude do ledger, FKs compostas, `ends_at` derivado |
| `001_ob_eng_schema.test.sql` | 68 testes de schema/constraint (rodam no próprio banco) |
| `004_ob_eng_events.sql` | **Tarefa 3.0**: log append-only `ob_eng_events` |
| `005_ob_eng_record_action.sql` | **Tarefa 3.0**: escrita atômica ledger+contador+evento |
| `004_005_executor.test.sql` | 61 testes da 3.0 (rodam no próprio banco) |
| `006_ob_eng_post_candidates.sql` | **Tarefa 4.0**: fila+cache `ob_eng_post_candidates` + CHECK de `social_id` no ledger |
| `007_eng_screen_prompt.sql` | **Tarefa 4.0**: prompt de triagem `eng-screen-post-v1` (banco, não na edge) |
| `006_007_scan_posts.test.sql` | 36 testes da 4.0 (rodam no próprio banco) |
| `008_ob_eng_load_targets.sql` | **Tarefa 5.0**: RPC de carga de alvos — rodízio, supressão e redistribuição |
| `008_load_targets.test.sql` | 72 testes da 5.0 (rodam no próprio banco) |
| `009_ob_eng_tick.sql` | **Tarefa 6.0**: `ob_eng_lead_suppression` + `ob_eng_tick` + o cron |
| `009_ob_eng_tick.test.sql` | 77 testes da 6.0 (rodam no próprio banco) |
| `010_ob_eng_reserve_react.test.sql` | 12 testes do **teto duro** por reserva (rodam no próprio banco) |
| `011_ob_eng_ops.sql` | **Tarefa 7.0**: criar, ativar, parar, editar e status — as RPCs que a skill chama |
| `011_ob_eng_ops.test.sql` | 93 testes da 7.0 (rodam no próprio banco) |
| `edge-functions/ob-eng-scan-posts/index.ts` | **Tarefa 4.0**: a edge de varredura + triagem |
| `ob-eng-scan-posts.unit.test.mjs` | 60 testes unitários da edge (Node, mock de Unipile e LLM) |
| `012_ob_eng_alerts.sql` / `012_ob_eng_alerts.test.sql` | **Tarefa 8.0**: detector com as condições `eng_*` e o ciclo de vida one-shot · 60 testes |
| `ob-engine-alert.unit.test.mjs` | 32 testes unitários da edge de alertas (Node, webhook mockado) |
| `013_skill_engajamento.*` | **Tarefa 9.0**: contrato da skill com as RPCs (31), texto da skill (49) e o roteiro conversacional |
| `014_e2e_engajamento.test.sql` | **Tarefa 10.0**: E2E de sistema — a cadeia inteira costurada pelo corpo que o tick enfileira (45) |
| `015_roteiro_dados_reais.test.sql` | **Tarefa 10.0**: a metade de máquina do roteiro da 9.0 contra campanha, contas e leads reais, desfeita no fim (16) |
| `GO-LIVE.md` | **Tarefa 10.0**: checklist com evidência, bloqueios, plano da piloto, métricas do PRD e parada de emergência |

Aplicado em 2026-09-09 — migrations `ob_eng_schema_v1`, `ob_eng_health_view`,
`ob_eng_hardening_v1`, `ob_eng_ends_at_trigger_fix` (+ `ob_eng_health_view_v2`).
**68/68 testes PASS.**

## Estado (tarefa 2.0 concluída)

```
ob_eng_routines ──< ob_eng_accounts   (N contas Unipile → li_senders)
       │                   ▲
       │                   │ (routine_id, account) — RF-06 garantido por FK composta
       └──────────< ob_eng_targets    (1 por lead; conta fixa por lead)
                          │
                          └──< ob_eng_actions   ← O LEDGER
```

Tarefa 3.0 **concluída** (`unipile-push` v30): o `react` foi provado ponta a ponta contra a Unipile
real (`201`, ledger correto, idempotência sem 2ª chamada ao provedor). O `unreact` permanece na edge
apenas como **recusa explícita** — não chama o provedor (contrato #15).

Tarefa 4.0 **concluída** (`ob-eng-scan-posts` v5): varredura + triagem provadas contra a Unipile e o
OpenRouter reais — 10 posts listados, 4 repostos descartados, candidato gravado, cache confirmado
(`llm_calls:0` na revarredura) e perfil inválido tratado como no-op. 54 testes unitários + 33 de
banco. A v5 inclui as duas rodadas de review (contratos #28–#33). Ela **não reage**: só enfileira em `ob_eng_post_candidates` (contrato #21).

Tarefa 5.0 **concluída** (`ob_eng_load_targets`, migration `ob_eng_load_targets_v3_replied_sources`):
leads viram alvos com rodízio ponderado, conta fixa por lead, supressão e redistribuição de órfãos.
**72/72 testes de banco PASS**, sem resíduo, com o review aplicado (contratos #43-#48).

Tarefa 6.0 **concluída** (migrations `ob_eng_lead_suppression_v1` e `ob_eng_tick_v1`, cron **jobid 59**):
o motor recorrente está no ar em `9,19,29,39,49,59 * * * *`. **77/77 + 12/12 testes de banco PASS**, sem
resíduo. O tick encerra rotina vencida (RF-13), exaure/ressuscita alvo pelo teto do lead, monta o
orçamento GLOBAL por conta, reaplica supressão e dispara `react` e `scan` por `pg_net`. Hoje ele é
**inerte**: não há nenhuma rotina `active` no banco.

Tarefa 7.0 **concluída** (migrations `ob_eng_ops_*`): **sete RPCs de operação no ar** —
`ob_eng_create_routine`, `ob_eng_activate`, `ob_eng_stop`, `ob_eng_edit_routine`,
`ob_eng_edit_accounts`, `ob_eng_edit_leads` e `ob_eng_status`, mais o helper
`ob_eng_lifecycle_log`. **93/93 testes de banco PASS** em 2026-09-10, sem resíduo e sem tocar
nenhuma linha de produção — **com o review aplicado** (1 crítico, 3 major, 4 minor; contratos
#77-#79). O crítico não estava na 7.0: o `ob_eng_tick` não mandava `post_url` para a edge, então
**toda reação de produção entraria no ledger sem endereço** e a lista de remoção manual nasceria
inútil. **`ob_eng_undo` não existe e não pode existir** (contrato #15): o
substituto é o bloco `detalhe_por_lead` do status, que é a lista exata de `post_url` para remoção
manual. Falta: alertas (8.0) e skill `/engajamento` (9.0).

## Contratos que as próximas tarefas precisam respeitar

**1. O ledger é sagrado.** `ob_eng_actions` é ao mesmo tempo status, dedup e — sem desfazer
automático — a **única lista** do que precisa ser descurtido à mão.
Grave `post_id` **atomicamente no sucesso da reação**: linha perdida é curtida pública que ninguém
mais consegue localizar. `UNIQUE(target_id, post_id)` garante 1 reação por post/lead;
revarrer o mesmo post **não** cria linha nova (faça `UPDATE`, não `INSERT`).
Uma linha `reacted`/`undone` **exige** `reacted_at`, `unipile_account_id` e
`reaction_type` (CHECK) — sem eles a reação não entra no teto diário e não aparece na lista de
remoção manual. Grave também `post_url`: é por ele que uma pessoa abre o post e descurta.

**2. As FKs do ledger são `NO ACTION` de propósito.** `DELETE` numa rotina/target que já
tem ledger **falha** — e deve mesmo falhar. Parar/remover rotina (RF-10), remover lead ou
conta (RF-12) é **mudança de status**, nunca `DELETE`. A exceção é `lead_id`, que é
`CASCADE`: apagar o lead leva junto target e ledger dele, e o `NO ACTION` — checado no fim
do comando — não trava esse caminho.

**3. LGPD: descurtir à mão ANTES de apagar o lead.** Apagar o lead funciona, mas destrói o
ledger — e as curtidas continuam **públicas no perfil da pessoa**, sem nenhum `post_id`
para localizá-las. Como o desfazer automático não existe (contrato #15), a ordem obrigatória
de uma erasure é:

```
extrair a lista de posts do lead (post_url do ledger)  →  descurtir cada um NO LINKEDIN,
pela conta que curtiu  →  conferir  →  só então DELETE do lead
```

Sem isso o "direito ao esquecimento" tira o dado do banco e **deixa a pegada pública, agora sem
como encontrá-la**. Extraia a lista antes de qualquer `DELETE`:

```sql
select a.post_url, a.reacted_at, a.unipile_account_id
  from ob_eng_actions a
 where a.lead_id = '<LEAD_ID>' and a.status = 'reacted'
 order by a.reacted_at;
```

**4. Sentinelas de `ob_eng_targets.error_reason`** (RF-15, "sem ação não é erro).
Têm CHECK, e a view lê `no_posts` literalmente:

| Sentinela | Quando | `status` do target |
|---|---|---|
| `no_posts` | lead não tem publicações | segue `active` (pode publicar amanhã) |
| `profile_not_found` | perfil/URL não resolvida | `no_profile` |
| `account_unavailable` | conta caiu / indisponível | segue `active` |
| `err:<detalhe>` | erro inesperado | conforme o caso |

**Limpar para `NULL` quando a situação se resolve.** O lead que não tinha post e publica
amanhã continua contado em `leads_no_post` para sempre se ninguém limpar.

**5. `daily_react_cap` é cota separada.** Reagir **não** consome `daily_invite_cap`,
`daily_message_cap`, `weekly_invite_cap` nem os token buckets (`action_tokens`,
`read_tokens`). Default 80 nas 13 contas. O teto é **por conta e global** (todas as
rotinas somam) — é assim que `ob_eng_health.accounts_usage` conta. Na dúvida, baixe o
teto; nunca suba um cap nem acelere o tick para um teste passar mais rápido.

**6. `ends_at` é derivado, `duration_days` é a verdade.** Um trigger recalcula
`ends_at = starts_at + duration_days` em **todo** insert/update. Gravar `ends_at` à mão não
adianta — é sobrescrito. Editar a duração (RF-12) já recalcula sozinho.

**7. `market` tem FK para `li_market_config`.** Só existe janela para `us`
(America/New_York) e `br` (America/Sao_Paulo), ambas 9h–18h seg–sex. Rotina em mercado sem
janela é rejeitada no insert. **Existem contas BR** (`us`=10, `br`=3 em 2026-09-09) — não
repita a afirmação antiga de que só há conta US.

**8. Statuses não são texto livre** — todos têm CHECK:

| Tabela | Coluna | Valores |
|---|---|---|
| `ob_eng_routines` | `status` | `paused` · `active` · `completed` |
| `ob_eng_targets` | `status` | `active` · `stopped` · `exhausted` · `no_profile` · `skipped` |
| `ob_eng_actions` | `status` | `reacted` · `undone` *(reservado, ninguém escreve no v1)* · `failed` · `screened_out` |

**9. LGPD:** `post_summary` é rótulo curto e opcional (CHECK ≤ 280 chars). **Não**
persistir o texto da publicação.

**10. `ob_eng_status` (tarefa 7.0) tem de ser `SECURITY DEFINER SET search_path`,** no
molde do `ob_li_budget`. A view `ob_eng_health` é `security_invoker`, e `li_senders` /
`li_market_config` estão com RLS ligada e **zero policy** — fora do `service_role` o
cap/uso vem `null` e o fuso cai no fallback de Nova York.

**11. Alerta `eng_error` (tarefa 8.0) não pode ler `failure_pct`.** Como o retry é
`UPDATE` (por causa do `UNIQUE`), um `failed` que depois vira `reacted` some do histórico.
A taxa de falha em 2h tem de sair de **`ob_eng_events`** (ver contrato #17) — **não** da view
e **não** de `ob_activities` (ver #20, que explica por que aquela tabela não serve aqui).
*Corrigido na 3.0: quando a 2.0 escreveu este contrato, `ob_eng_events` ainda não existia.*

**12. Cron do `ob_eng_tick` (tarefa 6.0):** os minutos livres são **9,19,29,39,49,59**.
Todo o resto está tomado (`ob_tick_email` é `*/2` e ocupa todo minuto par;
`ob_drain_email` pegou 3,13,23…; `ob_tick_linkedin` 5,15,25…). E lembre: escalonar o cron
**não** escalona o tráfego — `pg_net` drena em rajada depois.

## Rodar os testes

Cole `001_ob_eng_schema.test.sql` inteiro em `execute_sql`. Ele cria um cenário sintético
(5 leads de teste + 1 rotina), confere 68 asserções e **apaga tudo** no fim — inclusive se
abortar no meio. A última asserção verifica que não sobrou resíduo. Nenhuma linha real de
`ob_leads`/`li_senders` é alterada (os senders só são referenciados por FK).

Três armadilhas que a suíte já resolve, e que valem para os testes das próximas tarefas:

- **`expect_fail` exige o SQLSTATE.** Capturar `when others` faz um erro de digitação
  passar por "constraint funcionou". `23505` unique · `23503` FK · `23514` check.
- **`moddatetime` grava `now()` = horário da transação.** Comparar `updated_at` antes/depois
  no mesmo bloco nunca acusa diferença; force uma data antiga e prove que o trigger a
  sobrescreveu.
- **Intervalos em horas, não em dias.** `interval '3 days'` em `timestamptz` é
  calendar-aware e a suíte quebraria sozinha na semana de mudança de horário de verão.
- **`used_today` é global por conta.** Asserção relativa a um baseline medido antes, nunca
  a um número fixo — senão a suíte passa só enquanto o ledger estiver vazio.

## Parada de emergência

```sql
UPDATE ob_eng_routines SET status='paused' WHERE id='<ROUTINE_ID>';
```


---

## Contratos acrescentados pela tarefa 3.0

**13. `post_id` é o `social_id`, nunca o id curto.** A doc da Unipile é explícita: o LinkedIn tem
**vários ids para o mesmo post** e só o `social_id` (`urn:li:activity:7332…`) é confiável em
interação. A techspec dizia "id base64 do post" e está errada. Consequência direta para a **4.0**:
se a varredura gravar o id curto, o `UNIQUE(target_id, post_id)` deixa o mesmo post entrar duas
vezes com ids diferentes — ou seja, **curtida duplicada no mesmo post**, e sem desfazer para
corrigir. Para um post cujo id curto você já tem, o caminho é `GET /api/v1/posts/{id}?account_id=`
e ler `social_id` da resposta.

**14. O vocabulário de reação é traduzido na borda.** O banco guarda `linkedin_*` (CHECK da 2.0).
A **v1 da Unipile fala o valor nu** (`like`, `celebrate`, `support`, `love`, `insightful`, `funny`);
o prefixo `linkedin_*` é da **v2**, e lá a doc grafa `linkedin_insighful` (sem o "t") — **o typo é o
valor real da v2**. A edge tem `v1Reaction()` e `v2Reaction()` para isso. Não "conserte" o typo.

**15. NÃO EXISTE remover reação nesta instância — o RF-11 saiu do escopo do v1.** *(Provado pelo
teste real da 3.6b em 2026-09-09; decisão de produto tomada no mesmo dia. A redação original dizia
"não documenta", o que era otimista demais.)* Testadas **onze** formas contra um post que
comprovadamente tinha a nossa curtida:
`DELETE` em `{DSN}/api/v1/posts/{urn|id_curto}/reactions`, `{DSN}/api/v1/posts/reaction`,
`{DSN}/api/v2/...` e `{DSN}/v2/...` → todas **`404 "Cannot DELETE …"`**, que é erro de **rota
inexistente** e não de reação ausente. O host compartilhado
`https://api.unipile.com/v2/{acct}/posts/{post}/reactions` → **`401 Invalid API Key`**: a chave da
instância dedicada não vale lá. E o `POST /posts/reaction` **não** limpa nem faz toggle — sem
`reaction_type` devolve `201 ReactionAdded` (curtida continua) e com `none`/`""`/`null` devolve
`400`.

Ou seja: **o `react` funciona e o `unreact` não tem como funcionar** com a API v1 desta instância.
A premissa do PRD ("o Unipile suporta remover/descurtir reação") é falsa aqui.

**Decisão de produto (2026-09-09): o RF-11 foi retirado do escopo do v1.** O PRD e a techspec já
refletem isso. Consequências que valem para todo mundo daqui pra frente:

- **Nada escreve `undone`.** O status e a coluna `undone_at` continuam no banco, **reservados**.
  Marcar `undone` sem confirmação do provedor seria mentira no ledger.
- **A edge mantém `unreact` apenas como recusa** — desde a **v30** ela devolve
  `501 {undone:false, reason:'unreact_out_of_scope_v1'}` **sem chamar o provedor**. Antes disso (v29)
  ela varria onze rotas a cada tentativa: onze `404` contra a Unipile a partir de uma conta viva de
  outbound, sem chance de sucesso. Não reative essa varredura.
- **A remoção é manual**, a partir do `post_url` do ledger (ver contrato #3 e o RF-14).
- **O que reabre o tema:** migrar o motor para a API v2 da Unipile, ou o provedor habilitar a rota
  nesta instância dedicada. Aí o RF-11 volta como versão própria — o número está reservado.

**16. Toda escrita do ledger passa por `ob_eng_record_action`.** Nunca gravar `ob_eng_actions`
direto de uma edge: pelo PostgREST cada tabela é um HTTP separado, e uma linha perdida é uma curtida
viva que ninguém mais localiza. A RPC faz ledger + contador do target + evento **na mesma
transação**. A **4.0** usa a mesma RPC com `p_outcome='screened_out'`.

Duas regras que ela encoda e que as próximas tarefas herdam:
- **Nunca rebaixa `reacted`/`undone` para `failed`.** Um erro tardio apagaria a prova de que a
  curtida existe — e ela é pública e permanente.
- **Sucesso limpa `ob_eng_targets.error_reason`** (contrato #4), inclusive a sentinela `no_posts`.

**17. `ob_eng_events` é APPEND-ONLY — nunca dê UPDATE.** É a resposta ao contrato #11: como o ledger
é reescrito no retry, um `failed` que vira `reacted` some de lá. A taxa de falha em 2h do alerta
`eng_error` (**8.0**) sai **daqui**, com o índice `(routine_id, event_type, created_at desc)` já
pronto. A tabela não tem `updated_at` nem trigger de propósito.

**18. Cascade de erasure vem de `ob_leads`, não da FK composta.** Achado pelo teste 51 da suíte da
3.0: cascatear pela FK composta `(target_id, lead_id) → ob_eng_targets` conflita com a FK `NO ACTION`
irmã (as duas apontam para a mesma tabela) e faz o `DELETE` do lead falhar com `23503`. Qualquer
tabela nova do subsistema que referencie `ob_eng_targets` tem de ter **também** a FK direta
`lead_id → ob_leads ON DELETE CASCADE`.

**19. Não existe conta sandbox.** As 13 `li_senders` são perfis reais de pessoas em uso no outbound
ao vivo — a 3.6 da tarefa pedia "conta sandbox" e ela não existe. O teste real autorizado usa
**Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`, br, `active=false`) reagindo em post de **Rodrigo
Gardin**, ambas contas da Luby. DSN em uso: `api50.unipile.com:18017`.

**20. `ob_activities` não serve para engajamento.** `enrollment_id` e `campaign_id` são NOT NULL com
FK para `ob_enrollments`/`ob_campaigns`; rotina standalone (RF-02) não tem nenhum dos dois. Por isso
existe `ob_eng_events`. Não tente "espelhar em `ob_activities`" — vai bater em NOT NULL.

## Rodar os testes da 3.0

Cole `004_005_executor.test.sql` inteiro em `execute_sql`. **61/61 PASS** em 2026-09-09, sem resíduo.
A parte HTTP não roda daqui (precisa do segredo e da rede) — o roteiro dela está em
`spec/3_task.md`.


---

## 🚫 RF-11 (desfazer) está FORA DO ESCOPO do v1 — leia antes de planejar 4.0, 7.0 e 9.0

O teste real de 2026-09-09 (tarefa 3.6b) provou que **não há rota de remoção de reação** na API v1
da instância `api50.unipile.com:18017` (detalhe no contrato #15 e em
`spec/3_task.md`). **Decisão de produto tomada no mesmo
dia: o requisito saiu do v1** — PRD, techspec e `tasks.md` já refletem isso.

O que isso muda para as próximas tarefas:

- **4.0 (varredura + triagem)** — a triagem por IA passa a ser a **única barreira** antes de um ato
  público e **permanente**. Não existe "curte agora e a gente tira depois". Na dúvida entre curtir e
  não curtir, **não curta** (`screened_out` é barato; curtida errada é definitiva).
- **7.0** — **não implemente `ob_eng_undo`.** A tarefa entrega parar/editar/status; o desfazer é
  substituído pela **lista de remoção manual** dentro do `ob_eng_status` (`post_url` + `reacted_at`
  agrupados por lead). Nada pode escrever `undone`.
- **9.0 (skill)** — não existe comando de desfazer. Ao receber o pedido, responder que a remoção
  automática **não está disponível** e entregar a lista de publicações curtidas. O resumo de
  confirmação da ativação (RF-16) tem de avisar que **as reações não poderão ser desfeitas**.
  E a mensagem de "parar" tem de dizer quantas reações **permanecem no ar**.
- **O ledger continua insubstituível**: dedup, status (RF-14) e a **única lista** do que existe para
  remover à mão — hoje e se a rota aparecer um dia.

**Há uma curtida de teste viva** (conta Karime Kumagai, post `urn:li:activity:7498558229036331009`)
com a rotina `_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO` pausada no banco, de propósito, até ser
removida à mão no LinkedIn.


---

## Contratos acrescentados pela tarefa 4.0 (edge `ob-eng-scan-posts`)

**21. A varredura tem tabela propria: `ob_eng_post_candidates`.** Ela e ao mesmo tempo a **fila**
que a **6.0** vai consumir e o **cache de triagem** por `post_id`. Existe porque varredura e reacao
sao duas chamadas HTTP separadas e quem as costura e o `pg_net`, que e *fire-and-forget*: o corpo da
resposta da edge cai em `net._http_response` e **nao volta** para o plpgsql. A varredura precisa
deixar escrito o que achou.

Os dois papeis nao se misturam:

| | `ob_eng_actions` | `ob_eng_post_candidates` |
|---|---|---|
| o que e | o que **aconteceu** | o que foi **visto e avaliado** |
| perder uma linha custa | uma curtida publica que ninguem mais localiza | uma revarredura |
| quem escreve | so `ob_eng_record_action` (contrato #16) | a edge, por upsert |

**A fila que a 6.0 tem de ler.** Esta query e **exatamente** a do teste 34 da suite — se ela deixar de
compilar ou de filtrar, a suite quebra. Nao e detalhe de estilo: a primeira versao publicada aqui
referenciava `mc.business_tz` **sem o join** e morria com `42P01`, e os testes exercitavam uma versao
reduzida, sem o teto diario — a unica clausula sem cobertura era a unica quebrada.

```sql
select c.*
  from ob_eng_post_candidates c
  join ob_eng_targets   t  on t.id = c.target_id
  join ob_eng_routines  r  on r.id = c.routine_id
  join li_senders       s  on s.unipile_account_id = t.assigned_account_id   -- RF-06
  left join li_market_config mc on mc.market = lower(s.market)
 where r.status = 'active'                       -- RF-10: parada de emergencia
   and t.status = 'active'                       -- RF-10 por lead
   and t.reactions_done < r.max_per_lead         -- teto TOTAL por lead (Q3)
   and (select count(*) from ob_eng_actions a2   -- teto por DIA (Q3)
         where a2.target_id = t.id and a2.status = 'reacted'
           and (a2.reacted_at at time zone coalesce(mc.business_tz,'America/New_York'))::date
             = (now()         at time zone coalesce(mc.business_tz,'America/New_York'))::date
       ) < r.max_per_lead_per_day
   and c.screen_safe is not false                -- true = liberado; null = triagem desligada
   and not exists (select 1 from ob_eng_actions a
                    where a.target_id = c.target_id and a.post_id = c.post_id
                      and a.status in ('reacted','undone','screened_out'))
 order by c.posted_at desc
 limit $batch;
```

Cinco detalhes que parecem descuido e nao sao:

- **`join li_senders`** ja exige conta atribuida — alvo com `assigned_account_id` nulo (janela do
  RF-12) some da fila sem precisar de clausula extra. Teste 36.
- **O fuso vem da conta**, nao da rotina: e a conta que decide o dia, porque e assim que a
  `ob_eng_record_action` grava `last_reacted_on`. Rotina `us` com conta `br` usaria o dia errado.
- **`is not false`**, nao `= true`: com `screen_enabled=false` o veredito e `null` e o post **e**
  candidato.
- **`failed` fora da lista de exclusao**: reacao que falhou vai ser retentada, o candidato vale.
- **O teto diario e um `count` do ledger**, nao `last_reacted_on < hoje`. Com
  `max_per_lead_per_day = 1` (default) os dois dao no mesmo; a contagem continua correta se algum dia
  esse numero subir. Testes 34 e 35.

**22. A varredura solta o `locked_at` em TODA saida — e mesmo assim a 6.0 precisa de reclaim.**
Sucesso ⇒ proxima varredura em **20–24h** (garante ≤1/lead/dia do RF-05 e espalha os leads em vez de
amontoar todos no mesmo minuto); erro transitorio ⇒ **2h**, mesmo backoff do `unipile-push`. Toda
saida **com alvo conhecido** — inclusive erro, 409, 502 e o `catch` — grava `locked_at = null`.

O "com alvo conhecido" e literal, nao ressalva de rodape: as guardas que rodam **antes** de ler o
corpo (405, 403 sem `LI_PUSH_SECRET`, 401 de segredo errado, 500 sem `UNIPILE_API_KEY`, 400 sem ids)
nao tem `target_id` para destravar. Elas nao podem destravar, e por isso o reclaim abaixo nao e
opcional. *(A redacao anterior dizia "todo caminho de saida", absoluta demais — e foi ela que
autorizou o bug em que nem o `catch` destravava.)*

**Isso NAO substitui um reclaim por tempo.** Se a edge morrer no meio (timeout de execucao, deploy,
OOM), nenhuma linha dela roda e o alvo fica travado para sempre. A 6.0 tem de reivindicar por idade,
como o resto do motor ja faz (`li_tick` usa 5 minutos, `claim_outbound_batch_v1` usa 15):

```sql
where locked_at is null or locked_at < now() - interval '15 minutes'
```

*(A primeira versao deste contrato dizia "a 6.0 nao precisa nem deve destravar". Estava errado, e
desligava a unica rede de seguranca — corrigido no review da 4.0.)*

**23. Repost e descartado — escolha deliberada, nao propriedade da plataforma.** No **reshare puro**,
reagir manda a reacao para o post **original**: quem recebe a notificacao e o autor original, nao o
nosso lead, e ainda curtimos em publico o conteudo de um terceiro que nunca foi triado. No **repost
com comentario** o post e do lead e a notificacao chegaria nele — mas o `is_repost` da Unipile **nao
distingue os dois casos**, e sem desfazer errar para o lado errado e permanente. Entao ficamos fora
dos dois. Nao e caso raro: no teste real (perfil do Rodrigo Gardin, 2026-09-09) **4 dos 10 posts**
listados eram repost.

Junto com repost, a edge descarta de graca e sem gravar nada: post sem `social_id`,
`permissions.can_react = false` e post de outro autor. Sao propriedades do post, reavaliadas a cada
varredura — `screened_out` fica reservado para veredito **de triagem**, senao o RF-14 passa a dizer
"a IA reprovou" para coisa que a IA nem viu. Quando **nenhum** post sobra, o alvo recebe a sentinela
`err:sem post elegivel`, senao ele ficaria identico a um lead saudavel que ainda nao teve post triado
(os contadores de descarte so existem no corpo HTTP, que o `pg_net` descarta).

**24. Id de modelo apodrece, e "existe" nao quer dizer "serve".** Dois testes reais, no mesmo dia:

| Modelo | O que acontece |
|---|---|
| `google/gemini-flash-1.5` (da `li-screen-post`) | **404** — retirado do OpenRouter |
| `google/gemini-2.0-flash-001` (**default da coluna `prompt_configs.llm_model`**) | **404** — retirado |
| `google/gemini-3.8-flash` | existe e responde **200**, mas com `data_collection:"deny"` devolve corpo **sem JSON** — triagem ilegivel |
| `openai/gpt-4o-mini` | responde JSON valido na mesma chamada — **e o que a 4.0 usa** |

Nenhuma campanha viva quebrou com os dois modelos mortos: todo prompt **ativo em modo `ai`** ja usa
`gpt-4o-mini` ou `claude-sonnet-4.6`; as linhas que ainda apontam para o gemini-2.0 sao `template`
(nao chamam LLM) ou estao inativas. Mas o **default da coluna continua morto** — quem criar um
`prompt_configs` sem informar `llm_model` ganha um 404 silencioso. A lista e publica e nao precisa de
chave; confira antes de trocar o modelo, e depois **rode a varredura de verdade e olhe
`llm_calls`/`llm_errors`**, porque o 200-sem-JSON nao aparece em lista nenhuma:

```sql
select net.http_get(url := 'https://openrouter.ai/api/v1/models');
-- depois: select jsonb_array_elements(content::jsonb->'data')->>'id' from net._http_response where id = <req>;
```

**25. Falha do LLM NUNCA vira veredito.** Timeout, 404 de modelo, 429, JSON invalido: a edge **nao
grava nada** e o post fica sem veredito para a proxima varredura reavaliar — e, ate la, **nao** vira
candidato (falha fechada). Gravar `screened_out` num erro transitorio congelaria o post para sempre,
porque o `UNIQUE(target_id, post_id)` mais o filtro de ja-conhecidos nunca mais o reavaliam: um
timeout do OpenRouter viraria o diagnostico permanente "conteudo reprovado". E a mesma armadilha dos
dois bugs do poller IMAP registrada no `CLAUDE.md`. **Provado ao vivo duas vezes**: a primeira
varredura real tomou o 404 do modelo morto e a segunda tomou o 200-sem-JSON do gemini-3.8 — nas duas,
zero gravacao, e a varredura seguinte reavaliou o mesmo post e gravou o candidato.

Pelo mesmo motivo, **post sem texto tambem nao vira `screened_out`**: nao ha o que julgar, e texto
ausente pode ser soluco do provedor. Ele so nao vira candidato nesta passada.

Quando a resposta e ilegivel, o erro diz a **forma** dela (`finish_reason`, tamanho, numero de
choices, provedor) e nunca o conteudo — LGPD. Sem esse diagnostico, "resposta do LLM sem JSON" nao
distingue prosa, `max_tokens` estourado em raciocinio e roteamento para um provedor que ignora
`response_format`; foi exatamente ele que identificou o caso do gemini-3.8.

**26. O prompt de triagem vive no banco** (`prompts` + `prompt_configs`, id `eng-screen-post-v1`),
nao na edge — com o RF-11 fora, calibrar a **unica** barreira antes de um ato publico e permanente
nao pode depender de um deploy. A edge tem um espelho embutido como fallback: se a linha sumir, a
triagem continua rodando **fechada**, nunca "libera tudo". Prompt e config caem de forma
independente e nenhum dos dois desliga a triagem — o unico interruptor e
`ob_eng_routines.screen_enabled`, escolhido pelo usuario na criacao.

**27. O `post_id` agora e CHECK, nao so disciplina.** `ob_eng_actions` e `ob_eng_post_candidates`
tem `check (post_id like 'urn:li:%')`. O contrato #13 dizia que gravar o id curto racha o dedup e
faz o mesmo post ser curtido duas vezes, sem rota de remocao para corrigir; a 4.0 e a tarefa que
passou a **descobrir** `post_id` (a 3.0 recebia pronto), entao a guarda virou constraint. Um insert
com id curto morre com `23514`.

**28. O teto por lead e aplicado DEPOIS do dedup.** Parece detalhe e nao e: cortar os posts pelo teto
**antes** de consultar o ledger faz posts ja triados consumirem a cota, e os seguintes nunca serem
avaliados. Como `screened_out` **nao** incrementa `reactions_done`, o lead ficaria nesse estado para
sempre — 3 reprovados no topo do perfil bastariam para congelar o lead sem nenhuma sentinela dizendo
por que. A ordem correta e: descartar o inelegivel (de graca) → consultar o ledger → so entao cortar
o que sobrou pelo teto, contando no campo `budget_deferred` o que ficou para a proxima.

**29. 401/403 do provedor GRITA, nao vira no-op.** Um `401` que a Unipile **nao** atribuiu a uma
conta especifica e problema da nossa `UNIPILE_API_KEY` — configuracao global. Tratar como no-op por
lead era o pior dos mundos: a rotina inteira parava de produzir candidato, cada lead ganhava
`err:posts 401` e +24h, e o painel mostrava tudo verde. Agora a edge devolve **502** com
`error:"unipile_auth"`, escreve `console.error` e **nao** marca sentinela lead a lead. O 401 que o
provedor atribui a conta (`disconnected`, `credentials_expired`) continua sendo no-op com sentinela
`account_unavailable` — a distincao e a mesma que o `unipile-push` ja fazia.

**30. Cache de triagem invalida quando a barreira muda.** Um veredito guardado so vale enquanto o
**modelo** e o **prompt** forem os mesmos: `screen_model` diferente, ou `screened_at` anterior ao
`updated_at` do prompt/config, e cache invalido e o post volta para o LLM. Sem isso, o contrato #26
("o prompt vive no banco para poder ser calibrado") seria mentira na pratica — calibrar so afetaria
posts ineditos.

**31. O veredito do proprio alvo nao e "cache".** Na revarredura, a linha que **este** alvo gravou e
o registro original: ela continua na fila (`source: "stored"`) e **nao e reescrita**. Antes, ela era
tratada como cache e o upsert trocava `screen_source` de `llm` para `cache` e avancava `screened_at`
— apagando quando e como a barreira decidiu, que e justamente o que se quer saber ao auditar uma
curtida publica. Cache e so o veredito de **outro** alvo (mesmo post, outra rotina).

**32. A varredura NAO confere `li_senders.active` — de proposito.** Ela so confere se a conta ainda
esta na rotina (`ob_eng_accounts.is_active`, RF-12). Se a conta esta conectada e sadia e estado que
muda entre varrer e reagir: conferir na varredura criaria uma segunda fonte de verdade que envelhece
entre as duas chamadas. O corte fica no **ultimo ponto antes do LinkedIn** — o `unipile-push`. A 6.0
nao deve supor que a varredura ja filtrou conta caida.

**33. A varredura nao escreve em `ob_eng_events` — e isso e uma decisao pendente da 8.0.** Hoje
`posts_fetch_failed`, `lookup_transient`, `no_posts`, `no_eligible_posts` e as falhas de triagem so
deixam rastro em `ob_eng_targets.error_reason` (estado ATUAL, sobrescrito na varredura seguinte) e no
log da edge. O `event_type` de `ob_eng_events` tem CHECK com quatro valores, e nenhum descreve "a
varredura falhou": usar `li_react_failed` poluiria a taxa de falha de **reacao** que o alerta
`eng_error` mede (contrato #17).

Consequencia pratica para a **8.0**: a queda da varredura nao aparece como taxa de erro — quem a
detecta e o `eng_stale` (rotina ativa, dentro da janela, sem reacao ha mais de X horas), e o 401/403
global aparece como `console.error` + `502` no `net._http_response`. Se a 8.0 quiser taxa de falha de
**varredura**, precisa de um `event_type` novo no CHECK; a alternativa e aceitar o `eng_stale` como
unico detector. Decida explicitamente, nao por omissao.

## Rodar os testes da 4.0

**Unitarios da edge** (59 asserções, mockando Unipile e OpenRouter):

```bash
cd v2/implementacoes/engajamento && node ob-eng-scan-posts.unit.test.mjs
```

Nao ha Deno nesta maquina e o motor nao tem runner local de edge, entao o harness carrega o
**proprio `index.ts` de producao** dentro do Node 24 (type-stripping nativo), trocando so o import
remoto do supabase-js por um stub e injetando um global `Deno` — e **aborta se a troca nao
acontecer**, para a suite nunca testar outra coisa por engano. O que roda e o codigo de producao,
linha por linha. **59/59 PASS** em 2026-09-09.

**Schema/integracao SQL** (36 asserções): cole `006_007_scan_posts.test.sql` em `execute_sql`.
**A suite termina sempre com um `raise exception` carregando o placar** — nao e falha: e o unico
jeito de o MCP mostrar o resultado (`raise notice` nao volta por ali). Foi por nao enxergar esse
numero que a 4.0 chegou a relatar "31/31" com a suite em 30/31. Se voce nao viu o numero, voce nao
rodou a suite. **36/36 PASS** em 2026-09-09, sem residuo.

**Teste real** (2026-09-09, conta Karime Kumagai `WFlzk3F2QFi2V9_nfDJyLA` sobre o perfil do Rodrigo
Gardin — mesmo envelope autorizado da 3.0, e **nenhuma reacao foi feita**: a varredura so le, tria e
enfileira):

| Cenario | Resultado |
|---|---|
| rotina `paused` | `routine_paused`, zero chamada a Unipile |
| dry-run | 10 posts, 4 repostos descartados, 1 candidato, zero escrita |
| real | candidato gravado, resumo de 95 chars, `locked_at` liberado, proxima varredura em ~21h |
| revarredura | `source:"stored"`, `llm_calls:0` |
| depois de editar a config | cache invalidado, `llm_calls:1` — a barreira nova reavaliou |
| perfil inexistente | `profile_not_found`, HTTP 200, rotina segue |
| modelo morto / 200-sem-JSON | `llm_errors:1`, **zero gravacao**, reavaliado na passada seguinte |

Cenario apagado no fim (0 candidatos, 0 rotinas de teste). Quem reage e o `unipile-push`, chamado
pelo tick da 6.0 — nunca esta edge.


---

## Contratos acrescentados pela tarefa 5.0 (`ob_eng_load_targets`)

**34. `messages_received.lead_id` e TEXT, e boa parte das linhas nem e uuid.** Casar por
`m.lead_id = b.id::text`. O caminho inverso (`m.lead_id::uuid`) **estoura com `22P02`** nas linhas que
vieram de outra origem e nao guardam id de `ob_leads` — pouco mais da **metade** delas em 2026-09-10, e
a proporcao muda toda semana (reconfira, nao cite o numero). A coluna nao tem FK e nao tem indice, e so
uma minoria casa com `ob_leads`: trate-a como fonte parcial, nunca como a lista de quem respondeu.

**35. "Ja respondeu" e "pediu parada" precisam de VARIAS fontes cada um.** Nenhuma tabela sozinha
cobre, e o erro que o review da 5.0 pegou foi ter aplicado essa licao a **um lado so**: "respondeu"
tinha tres fontes e "parou" tinha uma. Como a reacao e publica e irreversivel, **opt-out tem de ser
pelo menos tao abrangente quanto resposta**.

| Sinal | Fontes | Por que nenhuma basta sozinha |
|---|---|---|
| **respondeu** | `ob_activities` (`enrollment_stopped_reply`, `reply_received_no_stop`) · `ob_enrollments.status='replied'` · `messages_received` | 95 / 71 / 52 leads distintos em 2026-09-10; o `status='replied'` **so existe se a campanha tinha `stop_on_reply`** |
| **parou** | os booleanos de `ob_leads` · `ob_enrollments.status in ('unsubscribed','do_not_contact')` · `ob_activities` (`enrollment_stopped_unsubscribe`, `enrollment_stopped_complaint`) · `ob_suppression` (`reason` unsubscribe/complaint/manual) | **os booleanos de `ob_leads` nao sao preenchidos sempre**: 6 pessoas reais tinham matricula `unsubscribed` e evento de descadastro com `ob_leads.unsubscribed = false` |

`reply_received_no_stop` **e resposta igual** — so quer dizer que a campanha nao parava por resposta.
`auto_reply` (ferias/OOO) e `bounce_report` **nao** sao resposta de gente: engajar quem so mandou um
"estou de ferias" e legitimo.

**36. O rodizio e guloso e ponderado por `daily_react_cap`; a conta do lead so muda se o USUARIO
tirar a conta da rotina.** Cada lead vai para a conta de menor carga *relativa ao proprio teto*
(`carga/cap`), o que se auto-equilibra entre chamadas e depois de uma redistribuicao — diferente do
array de slots do `ob_load_campaign`, que so cicla. A fixacao do RF-06 tem uma consequencia que
parece detalhe e nao e: **orfao e definido por `ob_eng_accounts.is_active`, nunca por
`li_senders.active`**. Conta desconecta e volta o tempo todo; se a queda do provedor virasse
redistribuicao, o lead trocaria de conta a cada piscada — exatamente o que "sempre a mesma conta"
proibe. O `li_senders.active` entra so no **pool de atribuicao de lead novo**. A assimetria e provada
pelas asercoes 68-70 da suite; se alguem trocar um pelo outro, elas quebram.

**37. A RPC redistribui os orfaos em TODA chamada.** Nao existe (e nao deve existir) uma segunda RPC
de redistribuicao: ela repetiria o criterio de distribuicao e divergiria dele com o tempo. Sem orfao
e no-op. **O `ob_eng_edit_*` da 7.0 chama `ob_eng_load_targets(rotina, '{}', false)`** depois de
marcar a conta como removida — **e tambem depois de REATIVAR um alvo parado**: o filtro de orfao e
`status='active'`, entao um alvo `stopped` numa conta ja removida nao e visto, e voltaria `active`
apontando para fora da rotina.

Os tres valores de `p_lead_ids` sao um contrato, nao um acaso:

| `p_lead_ids` | Origem |
|---|---|
| preenchido | a lista (CSV ja importado, selecao manual) |
| `NULL` | os leads da campanha `ob_*` de origem da rotina (`source_campaign_id`) |
| `'{}'` — **o default** | nenhum lead novo: chamada so para redistribuir |

**38. Dry-run e real percorrem a MESMA classificacao, e e por isso que o dedup por pessoa e feito
DENTRO do lote.** O `ob_load_campaign` so compara com quem ja esta matriculado — no real a primeira
duplicata ja esta gravada quando a segunda e avaliada, mas **no dry-run nao ha nada gravado e as duas
passam**. Numa carga de campanha isso e um numero levemente otimista; aqui e o numero que o usuario
**confirma** no resumo do RF-16 antes de um ato publico e irreversivel. A classificacao roda uma vez
so, com `row_number()` por e-mail, por URL normalizada e por `people_id`, e o desempate e
`(created_at, id)`. O mesmo vale para o `update` da redistribuicao: **o dry-run projeta e nao move**
(asercoes 43-44).

**39. Lead sem `linkedin_url` NAO vira alvo.** Ele sai no contador `sem_linkedin`, nao como target
`no_profile`. `no_profile` e a sentinela de uma URL que **o provedor** nao resolveu (contrato #4) —
descoberta pela varredura, e reversivel. Lead que nunca teve URL jamais seria varrido: vira-lo alvo
so inflaria `targets_total` e afundaria o `coverage_pct` do RF-14 com gente que a rotina nunca teve
como alcancar. O numero aparece no resumo de confirmacao, que e onde o usuario consegue fazer algo a
respeito ("12 pessoas dessa lista nao tem LinkedIn").

**40. Rotina `completed` RECUSA a carga; rotina `active` carrega e AVISA.** O tick so anda em rotina
`active`, entao criar alvo numa rotina encerrada e um no-op silencioso com cara de sucesso — a RPC
devolve `{"ok":false,"motivo":"rotina_encerrada"}` e a skill oferece estender a duracao (RF-12) ou
criar outra. Rotina no ar e diferente: e legitimo (RF-12), mas dispara no proximo tick, entao vem
`avisos:["rotina_no_ar_dispara_no_proximo_ciclo"]` — o gotcha #1 do motor valendo aqui.

Os quatro caminhos de recusa sao: `rotina_encerrada` · `sem_origem` (#47) · `sem_conta_disponivel`
(sempre com `contas_fora` dizendo **qual** conta e **por que**) · e a excecao `22023` de rotina
inexistente, a unica que estoura em vez de devolver, porque e engano de chamador e nao situacao de
negocio.

**41. A prioridade dos motivos de supressao e deliberada.** Cada lead sai com **um** motivo, nesta
ordem: `ja_no_alvo` -> `sem_linkedin` -> `empresa_bloqueada` -> `opt_out` -> `ja_respondeu` ->
`duplicado_pessoa` -> `elegivel`. `empresa_bloqueada` vem antes das outras supressoes porque e a unica
que o usuario precisa **ver e decidir** — o retorno traz `empresas_bloqueadas` ja agregado por
empresa, com `motivo` e nivel de casamento, no formato do bloco canonico da secao 5 de
`bloqueio-empresas.md`.

⚠️ **Mas a assinatura congelada nao tem rota de "ignorar".** Aquele bloco canonico oferece TRES
opcoes (tirar desta campanha · nunca contatar · ignorar) e o RF-09 e incondicional, entao a 5.0 so
implementa a primeira. **Decisao registrada**: a 9.0 mostra a tabela de empresas e explica que
bloqueio nao tem excecao aqui — nao reabra isso inventando um parametro.

**42. `ja_no_alvo` NAO ressuscita alvo parado.** Recarregar um lead que o usuario tirou da rotina
(target `stopped`) conta ele em `ja_no_alvo` e **nao** mexe no status — o `insert` e
`on conflict do nothing`, nunca um upsert. Sem isso, "adicionar leads" desfaria silenciosamente um
"remover leads" anterior. Pelo mesmo motivo a CTE `alvo` **nao filtra status**: a duplicata (outra
linha de `ob_leads`, mesma pessoa) de um alvo parado tambem nao entra.

## Contratos acrescentados pelo review da 5.0

**43. A carga por conta e GLOBAL; o teto tambem.** O peso do rodizio e `daily_react_cap`, que o
contrato #5 define como **por conta somando todas as rotinas** — e assim que
`ob_eng_health.accounts_usage` conta. Ponderar um teto global por uma carga local parece funcionar
enquanto todas as rotinas usam o mesmo conjunto de contas, e quebra no dia em que dois conjuntos se
cruzam parcialmente: a rotina B nao enxerga o que a rotina A ja pos na conta compartilhada e
sobrecarrega justamente a conta de menos folga. O `distribuicao` devolve os dois numeros —
`ja_tinha`/`nesta_rotina` (locais) e `carga_total_antes`/`carga_total_depois` (globais).

Consequencia para quem escrever teste: **conta usada por outra rotina muda o resultado esperado**. A
suite da 5.0 exige 6 contas com zero alvo ativo, pela mesma razao que a da 2.0 mede `used_today`
contra um baseline.

**44. `daily_react_cap = 0` tira a conta do rodizio.** O CHECK permite zero, e zero e o gesto natural
de "essa conta nao reage" — o CLAUDE.md manda literalmente *"na duvida, baixe o cap"*. Tratar isso
como peso 1 devolveria o hardening (a) do `ob_load_campaign` pela porta dos fundos (alvo atribuido a
conta que nunca dispara) **e** mostraria cap `1` ao usuario onde o banco diz `0`, que e esconder uma
decisao de negocio. A conta sai do pool com motivo proprio, `sem_cota_de_reacao`, e `contas_fora`
carrega o cap verdadeiro.

**45. Bounce de e-mail NAO suprime aqui — mas tem contador.** O `ob_load_campaign` recusa
`hard_bounced`; a 5.0 aceita, porque e-mail morto nao e recusa de contato e a pessoa continua no
LinkedIn. A decisao esta certa; o **silencio** e que estaria errado: sem numero, quem le as duas RPCs
supoe que a supressao e a mesma. Sai em `com_bounce` (de `ob_leads.hard_bounced` **e** de
`ob_suppression` com `reason='bounce'`), **fora** de `suprimidos_total` — sao pessoas que ENTRAM.

**46. Contador de sobra e proibido; a classificacao tem invariante.** `lead_inexistente` e contado
direto (`not exists` contra `ob_leads`), nunca por subtracao: como conta de resto, ele absorveria em
silencio qualquer linha que a classificacao viesse a perder, e o numero errado apareceria no resumo
que o usuario confirma. E ha uma guarda explicita — se a soma dos motivos nao fechar com
`entrada - inexistentes`, a RPC **estoura** em vez de devolver numero torto.

**47. Argumento omitido tem de ser o inerte.** `p_lead_ids` faz default para `'{}'` (so
redistribuir), nunca `NULL`: por PostgREST/`.rpc()` uma chamada que esqueca o argumento carregaria a
campanha de origem **inteira** — a maior campanha de e-mail viva tem 12 mil matriculas. E pedir a
campanha de origem a uma rotina que nao tem nenhuma e engano do chamador, nao carga de zero lead:
devolve `{"ok":false,"motivo":"sem_origem"}`.

**48. O placar de uma suite precisa de guarda de contagem.** A licao da 4.0 (ver "Rodar os testes da
4.0") era *veja o numero*. Nao basta: o denominador sai do que rodou, entao uma suite abortada no meio
imprime "30/30 PASS" e parece verde. A suite da 5.0 declara `c_total` e **recusa imprimir placar** se
o numero de asercoes nao bater — e faz o mesmo com residuo e com a restauracao das colunas de
producao que ela mexe.

## O que a 5.0 deixa em aberto para as proximas

- **6.0** — `next_poll_at` nasce `now()` para todo mundo: **nao ha jitter na carga inicial**, e o
  espalhamento de 20-24h do contrato #22 so comeca depois da primeira varredura. Ou a 6.0 dimensiona
  o batch para isso, ou introduz o jitter ela mesma.
- **7.0** — chamar `ob_eng_load_targets(rotina,'{}',false)` depois de remover conta **e depois de
  reativar alvo** (contrato #37).
- **9.0** — o resumo do RF-16 tem `daily_react_cap`, `duration_days` e `max_per_lead` na mao e
  **nenhum sinal de capacidade**: 5.000 alvos em 2 contas x 80/dia x 7 dias uteis nao passam de ~1.120
  pessoas. Dizer "5.000 alvos" sem essa conta e prometer alcance que a rotina nao tem.

---

## Contratos acrescentados pela tarefa 6.0 (`ob_eng_tick`)

**49. O evento de ciclo de vida NÃO cabe em `ob_eng_events` — vai para `ob_alert_log`.**
`ob_eng_events.target_id` e `lead_id` são **NOT NULL** e o CHECK de `event_type` só tem os quatro
valores de **reação**. Uma rotina encerrada não tem alvo nem lead: é a mesma parede do `ob_activities`
(contrato #20), uma tabela abaixo. O encerramento por `ends_at` grava em **`ob_alert_log`** com
`transition='fired'`, `source='ob_eng_tick'`, `severity='info'` e
`alert_key='eng_lifecycle:completed:<routine_id>'`.

`fired` não é invenção: é o que `ob_bounce_watch` e `ob_bounce_guard` usavam (até 06/11/2026) para alerta **one-shot**
— `open`/`recover` são do *reconcile*, que é a outra faixa. **Contrato direto para a 8.0:** o
encerramento já está gravado e auditável; o que falta é o modo de evento da edge `ob-engine-alert` ler
essa linha e postar o embed. A 6.0 **não** chama a edge, porque esse modo é entrega da 8.0 — e
depender de um endpoint que ainda não existe seria enfileirar 404 a cada rotina encerrada.
A idempotência já está garantida aqui: o `UPDATE ... where status='active'` só loga se ele mesmo tiver
feito a transição, então dois ticks concorrentes geram **uma** linha.

**50. O tick NÃO escreve o ledger — quem escreve é a edge.** Isso tem uma consequência que morde na
hora de testar: depois de um `ob_eng_tick(false, ...)` numa transação que faz rollback, o
`ob_eng_actions` continua **vazio**, porque a chamada HTTP nunca sai. Qualquer asserção que use o
ledger como **saída** do tick é verdadeira à toa. O que se afere do tick é o que é dele: os
contadores do jsonb, os dois lotes (`tmp_eng_react`/`tmp_eng_poll`, que sobrevivem à chamada dentro da
mesma transação) e o que ele escreve em `ob_eng_targets` / `ob_eng_routines` / `ob_alert_log`.

**51. `net.http_post` é TRANSACIONAL — e é isso que torna a suíte segura.** Ele INSERE em
`net.http_request_queue`; quem envia é o worker do pg_net, que só enxerga linha **commitada**. Medido
em 2026-09-10 (pg_net 0.19.5): dentro de uma subtransação a fila foi de 0 para 1 e, depois do
rollback, voltou para 0 — requisição nenhuma saiu. É por isso que a suíte da 6.0 pode rodar o tick em
modo **real** sem tocar o LinkedIn. **A asserção 59 reprova a suíte se essa propriedade deixar de
valer** — sem ela, um teste "real" passaria a mandar curtida de verdade de uma conta viva.
Vale ao contrário também, e é o gotcha antigo do motor: a requisição só parte **depois do commit**.

**52. Contador por tick (`tmp_eng_tickcnt`), senão o teto por dia vaza.** `done_today` é medido **uma
vez**, na montagem do lote, e o ledger só é escrito quando a edge responde — muito depois do laço
terminar. Sem um contador do que **este** tick já disparou, um lead com 5 candidatos e
`max_per_lead_per_day=1` receberia **5 curtidas de uma vez**. Sem rota de remoção, seriam 5 atos
públicos permanentes. A asserção 06 da suíte (3 candidatos, cap 2 ⇒ **exatamente** 2) é a que pega
isso; ela só funciona porque cada bloco da suíte isola **uma** rotina — com duas ativas só daria para
afirmar `>= 1`, e `>= 1` não pega um bug de disparar 3 onde o teto é 2.

**53. A supressão de runtime é uma FUNÇÃO só (`ob_eng_lead_suppression`), não uma cópia.** *(Desde a 3.0 de
`prd-comentarios-linkedin`, o opt-out dela vem do dono único `ob_lead_opt_out` — ver #131. Bloqueio, resposta e
prioridade continuam nela, e a `ob_eng_load_targets` continua com a cópia inline.)* Duas cópias
do mesmo critério divergem — foi exatamente assim que o opt-out da 5.0 ficou com **uma** fonte contra
três de "já respondeu" e 6 pessoas reais passariam (contrato #35). A função encoda os mesmos
predicados, na mesma prioridade (bloqueio > opt-out > respondeu). As asserções **55-58 e 72-76**
exercitam **cada uma das sete fontes sozinha**, com os booleanos de `ob_leads` em `false` — incluindo
o casamento por **domínio**, que é o nível que cobre 52 das 54 empresas bloqueadas. E a asserção
**77** é a guarda contra divergência: roda o mesmo lote pela `ob_eng_load_targets` em dry-run e por
esta função, e exige contagem igual nos três motivos.

*(A primeira versão deste contrato dizia que as asserções 55-58 cobriam "cada fonte sozinha". Cobriam
três das sete, e o comentário da função — publicado no `COMMENT ON FUNCTION`, ou seja, no banco —
prometia uma equivalência que não existia. O review da 6.0 pegou as duas coisas.)*

A 5.0 **não** foi refatorada para chamá-la, de propósito: lá o CTE `base` é materializado uma vez e
serve a **seis** finalidades (bloqueio, opt-out, resposta, bounce, sem-linkedin e o dedup por pessoa),
sobre lotes de dezenas de milhares de leads. Trocar aquilo por uma chamada de função recalcularia
`base` e pioraria o plano do caminho quente sem remover duplicação real. **Quem mexer em um lado tem
de mexer no outro** — é a lição do par simétrico, e as asserções acima são o alarme.

O tick checa **só os leads dos dois lotes**, não os 5.000 alvos: o que precisa estar suprimido não é a
linha da tabela, é o **ato público**. Alvo suprimido vira `skipped` (não `stopped`, que é o gesto do
usuário — RF-10/7.0) com sentinela `err:<motivo>`, pelo escape `err:%` do CHECK.

**54. A janela e o dia vêm da CONTA, nunca da rotina.** O tick usa
`ob_li_in_window(assigned_account_id)` — o primitivo do motor — e o fuso da conta para contar o dia,
porque é assim que a `ob_eng_record_action` grava `last_reacted_on` (contrato #21). Uma rotina `us`
operada por conta `br` erraria o dia **e** a janela nos dois lados. As asserções 02-04 só passam por
causa disso: a rotina do teste está no mercado aberto e a conta, no fechado.

**55. Dry-run e real percorrem a MESMA classificação, inclusive fora da janela.** Diferente do
`li_tick` — que em dry-run processa linha fora da janela para "mostrar o que faria" — aqui fora da
janela é no-op nos **dois** modos. O motivo é o contrato #38: o número do dry-run é o que o usuário
**confirma** antes de um ato irreversível, então ele tem de ser o número que o real faria naquele
instante. O dry-run não escreve **nada**: nem status, nem `locked_at`, nem `next_poll_at`, nem pg_net.

**56. `locked_at` no react é solto pelo RECLAIM, não pela edge.** A `ob-eng-scan-posts` destrava
sozinha (contrato #22), mas o `unipile-push` **não escreve** em `ob_eng_targets` — então o lock que o
tick põe ao disparar uma reação fica até o reclaim de 15 min. É de propósito: é ele que impede dois
ticks consecutivos de dispararem para o mesmo alvo antes de o ledger registrar o primeiro. O efeito
colateral (o alvo não é varrido nesses 15 min) é irrelevante, porque a varredura dele é 1x/dia. O lock
é tomado **uma vez por alvo por tick**: reivindicar de novo daria "not found" e perderia a segunda
reação de um lead com `max_per_lead_per_day > 1`.

**57. Conta sem cota de reação hoje NÃO é varrida — é adiada.** Varrer custa quota de **leitura** da
mesma conta que manda convite em campanha viva, e o candidato encontrado não poderia ser usado hoje. O
alvo é adiado para a **abertura da janela do dia seguinte**, com jitter de até 59 min para os leads da
conta não voltarem todos no mesmo minuto (RF-07: adia, não perde). Isso também responde ao item que a
5.0 deixou em aberto: `next_poll_at` nasce `now()` para todo mundo e **não há jitter na carga**, então
quem dimensiona a primeira passada é o `p_batch_size`; do segundo poll em diante o espalhamento de
20-24h da varredura (contrato #22) cuida do resto.

**58. O tick não escreve NADA de rotina que não esteja `active`.** Todo sweep — encerramento, exaurir,
ressuscitar, supressão — é escopado em `r.status='active'`. Pausar tem de significar silêncio total
(RF-10, parada de emergência), inclusive para uma rotina pausada que já passou do `ends_at`: ela
**não** é encerrada (asserção 33). E o sweep de ressuscitar só toca `exhausted`; `stopped`,
`no_profile` e `skipped` nunca voltam sozinhos.

**59. Ressuscitar `exhausted` não é zelo excessivo.** `max_per_lead` é editável. Sem o ramo de
revive, um alvo exaurido no teto 3 continuaria parado **para sempre** depois de o usuário subir o teto
para 5, sem nenhuma sentinela dizendo por quê — a mesma família do "congelado para sempre" que a 4.0
já corrigiu duas vezes (contratos #25 e #28).

**60. A suíte da 6.0 exige o banco SEM rotina ativa.** Os contadores do tick são globais; uma rotina
de verdade no ar somaria os números dela aos do teste. A suíte **recusa rodar** nesse caso, em vez de
medir errado — é a lição das "contas ociosas" da 5.0 (contrato #43) um nível acima. Consequência
prática: **depois do go-live a suíte só roda em janela de manutenção**, com as rotinas pausadas.

## Contratos acrescentados pelo review da 6.0

**61. A VARREDURA consome o balde de leitura da conta; a REAÇÃO não.** O contrato #5 diz que reagir
não consome `action_tokens`/`read_tokens` — e não consome. Mas **varrer é leitura de verdade** (1
lookup + até 3 páginas de posts, na conta de uma pessoa real que também manda convite em campanha
viva), e antes do review a varredura não tinha teto por conta nenhum: o único limite era o
`p_batch_size`, que é global. Uma rotina com uma conta e milhares de leads faria 50 varreduras por
tick, 6 ticks/hora.

Agora a fase de varredura chama **`ob_li_reserve_read`** — o mesmo balde que a `ob-profile-insights`
usa (`li_senders.read_tokens`, 20 de burst, 60/h). Duas consequências:

- **Conta nova precisa do balde semeado.** A fórmula é `coalesce(read_tokens,0)` com
  `coalesce(read_tokens_refilled_at, now())`: um sender inserido sem esses campos calcula saldo
  **zero e nunca varre**. As 11 contas ativas estão todas em 20 (conferido em 2026-09-10), mas quem
  cadastrar a próxima tem de semear. O sintoma aparece em `skipped_read_tokens` no retorno do tick —
  candidato natural a alerta na 8.0.
- **Falta de token NÃO adia o `next_poll_at`.** O alvo continua devido e volta no tick seguinte,
  quando o balde tiver refeito. Adiar para amanhã por um limite de ritmo que se resolve em um minuto
  seria punir o lead pelo relógio.

**62. Reação que falha tem classe, backoff e desistência.** `failed` continua voltando para a fila —
mas antes voltava **na hora, para sempre**. Um post apagado (`404`) era retentado a cada ~20 min (o
reclaim de 15 + o cron de 10) até o fim da rotina; e como o `tmp_eng_tickcnt` marca o alvo como "já
disparou neste tick", com `max_per_lead_per_day = 1` esse post condenado **consumia a vaga do dia
todo dia** e o lead terminava a rotina com ZERO reação, sem nenhuma sentinela dizendo por quê. É a
mesma família do "congelado para sempre" dos contratos #25 e #28.

A política agora lê a classe que a edge já grava em `ob_eng_actions.error_reason`
(`react <status> [<noop ?? classe>]`, do `classifyLiError`):

| Situação | O que acontece |
|---|---|
| `[post_not_found]` · `[permanent]` | nunca mais volta para a fila |
| `[transient]` · `[unknown]`, falha há < 2h | espera o backoff |
| `[transient]` · `[unknown]`, falha há > 2h | volta para a fila |
| primeira tentativa há mais de 24h | o tick desiste do post |

E a ordem do lote põe o **nunca-tentado na frente do já-falhado**, para que um post problemático não
tome a vez dos outros. `updated_at` é a hora da última tentativa (o `moddatetime` do ledger a mantém
sozinho no upsert do retry) e `created_at` é a da primeira — nenhuma coluna nova foi precisa.

**63. O `ob_eng_actions` tem `moddatetime` BEFORE UPDATE — e isso decide como se testa.** Não há como
envelhecer `updated_at` com um `UPDATE`: o trigger reescreve para `now()`, e a `ob_eng_record_action`
sempre carimba `now()`. O trigger é BEFORE **UPDATE**, então o INSERT não passa por ele — é por isso
que o bloco 13 da suíte monta as linhas envelhecidas com `INSERT` direto. É fixture de teste, não um
segundo caminho de escrita: em produção o contrato #16 continua valendo inteiro.

**64. O tick é serializado por `pg_try_advisory_xact_lock`.** O `pg_cron` **não** pula uma execução
quando a anterior ainda está rodando, e o orçamento por conta sai do ledger, que a edge escreve
depois e de forma assíncrona — dois ticks sobrepostos leriam o mesmo `react_left` e cada um dispararia
até o burst. O lock é de **transação**: solta sozinho no commit, então não existe caminho em que fique
preso. Ele é reentrante dentro da mesma transação, e é por isso que a suíte pode chamar o tick dezenas
de vezes seguidas (asserção 71 quebra se alguém trocar por um lock de sessão).

O advisory lock resolve o caso **sobreposto**, mas não resolvia o **sequencial** — dois ticks a 10
minutos de distância, com o `pg_net` atrasado, liam o mesmo número do ledger. Esse é o contrato #67.

**65. `starts_at` no futuro é respeitado, e `screen_enabled` é reconferido no tick.** Uma rotina
criada `active` com `starts_at` na semana que vem não reage hoje. E o filtro da fila deixou de ser
`screen_safe is not false`: agora é `screen_safe = true or screen_enabled = false`. A diferença
aparece quando o usuário **liga** a triagem numa rotina em andamento (7.0) — antes, tudo que foi
enfileirado enquanto ela estava desligada continuaria elegível e passaria sem a única barreira que
existe antes de um ato público e permanente. O `is not false` dependia de uma invariante da **edge**,
que vive em outro repositório; agora não depende.

**66. Fora da janela o tick sai cedo — de verdade.** Se nenhuma conta ativa está em janela e não há
`p_skip_window`, o tick roda os sweeps e **retorna**, sem montar os dois lotes nem rodar a supressão
(que faz join em `ob_activities`, `ob_enrollments`, `messages_received`, `ob_suppression` e
`block_company`). São ~90 das 144 execuções diárias. O retorno antecipado devolve **o mesmo conjunto
de chaves** do caminho completo, zerado, mais `fora_da_janela: true` — um retorno com menos chaves
obrigaria todo chamador (7.0, 9.0) a tratar `null`, e a primeira vez que alguém esquecesse o erro
apareceria só de madrugada.

**67. O `daily_react_cap` é um teto DURO: reservado no disparo, não contado depois.**
`ob_eng_reserve_react(account)` debita a cota **no ato**, com a guarda dentro do `WHERE` de um único
`UPDATE` — então o lock de linha do Postgres serializa as reservas concorrentes daquela conta, em vez
de "conferir e depois gravar". Mesma forma do `ob_li_reserve_read`, mesmo vocabulário de retorno
(`ok` · `cap` · `inactive` · `not_found`).

Por que isso era necessário: o orçamento saía do **ledger**, e o ledger só é escrito pela edge,
**depois** da chamada ao provedor. Entre disparar e registrar havia uma janela em que a conta parecia
ter mais folga do que tinha. O `pg_try_advisory_xact_lock` (#64) fechou os ticks **sobrepostos**; não
fechava os **sequenciais**, e por dia o desvio era ilimitado. A asserção 02 da suíte 010 é a que prova
a diferença: com o ledger **vazio**, a segunda reserva numa conta de cap 1 é recusada — coisa que o
teto contado não conseguia fazer.

Três detalhes que parecem descuido e não são:

- **A conta é `greatest(ledger de hoje, reservas de hoje)`.** Só a reserva perderia reação gravada por
  fora do tick (a 3.0 gravou algumas à mão no teste real); só o ledger é o problema original. O maior
  dos dois nunca subestima.
- **Reserva não volta.** Disparo que falha no provedor consumiu cota do dia. É deliberado: sem rota de
  remoção (#15), devolver cota para uma chamada cujo resultado no LinkedIn ninguém confirmou seria
  errar para o lado de reagir **mais**. O contador zera sozinho na virada do dia, no fuso **da conta**.
- **Se a reserva recusa depois de o lock ter sido tomado, o lock é devolvido na hora** — e só se foi
  este laço que o tomou. Se o lock já era nosso (2ª reação do mesmo lead no mesmo tick), fica com o
  reclaim. Nenhum dos dois recursos vaza.

E a view acompanhou, senão passaria a mentir: `ob_eng_health.accounts_usage` ganhou
**`reserved_today`**, `used_today` continua sendo o **ledger** (a resposta honesta do RF-14 para "o que
aconteceu") e **`left_today` passou a descontar o maior dos dois** — que é o número que o tick de fato
usa para decidir. Um painel dizendo "faltam 20 hoje" enquanto o tick recusa por cap seria exatamente
o tipo de afirmação falsa que o review mandou não deixar de pé.

⚠️ **Conta nova precisa da coluna semeada?** Não: `react_reserved_on`/`react_reserved_count` têm
default e a lógica trata `NULL` como "outro dia". Diferente do balde de **leitura** (#61), que precisa
de `read_tokens` semeado — lá, sender novo sem semear calcula saldo zero e nunca varre.

## Rodar os testes do teto duro

Cole `010_ob_eng_reserve_react.test.sql` em `execute_sql`. **12/12 PASS** em 2026-09-10, sem resíduo.
Ela é separada da 009 de propósito: o que ela testa é a diferença entre **contar** e **reservar**, e
isso só aparece com o ledger **atrasado** em relação ao que já foi disparado — o estado que a suíte da
6.0 nunca monta, porque lá o ledger é sempre a entrada.

Como a 009, ela **recusa rodar com qualquer rotina `active` no banco**, e mexe em
`li_senders.react_reserved_count` — que é exatamente o que pacearia uma conta de verdade. Por isso o
cenário é 100% sintético, com mercado e contas próprios.

## O cron da 6.0

`ob_eng_tick` — **jobid 59**, `9,19,29,39,49,59 * * * *`, `select public.ob_eng_tick(false, 50, false)`.

Os minutos `9,19,29,39,49,59` são os **únicos livres** (contrato #12). E lembre: **escalonar o cron não
escalona o tráfego** — o `pg_net` enfileira e drena em rajada ~2 min depois. O que o minuto 9 compra é
distância do **dreno** do `ob_tick_linkedin` (~7,17,27), a única outra fonte de tráfego Unipile.

Roda **todo dia**, não só dias úteis (diferente do `ob_tick_linkedin`): a janela comercial já impede
reagir no fim de semana, mas o encerramento por `ends_at` (RF-13) não deveria esperar até segunda.
Fora da janela o tick é no-op de reação e só roda os sweeps.

```sql
-- parada de emergência de UMA rotina (o gesto normal)
UPDATE ob_eng_routines SET status='paused' WHERE id='<ROUTINE_ID>';
-- parada do motor inteiro
SELECT cron.unschedule('ob_eng_tick');
```

**Confirmado rodando em 2026-09-10**: cinco execuções seguidas, todas `succeeded`, nos minutos
39/49/59/09/19, **76 a 191 ms** cada. A amostra pegou a janela comercial aberta (15:19 UTC = 11:19 em
Nova York), ou seja, exercitou o **caminho completo** — os dois lotes mais a supressão —, não o retorno
antecipado do contrato #66. Guarde esses ~100 ms como linha de base: é o custo com o banco **sem
rotina ativa**, e é contra ele que se compara quando houver alvo de verdade.

```sql
-- e como conferir depois (o painel do cron)
select status, return_message, start_time, end_time
  from cron.job_run_details where jobid = 59
 order by start_time desc limit 10;
```

## Rodar os testes da 6.0

Cole `009_ob_eng_tick.test.sql` inteiro em `execute_sql`. **77/77 PASS** em 2026-09-10, sem resíduo —
**reconfirmado depois do fix do contrato #77**, que mexeu no `tmp_eng_react` e no corpo do
`net.http_post`.
Como as outras, **termina com um `raise exception` carregando o placar** e **recusa imprimir o placar
se não rodarem exatamente 77 asserções** (contrato #48).

A suíte **recusa rodar com qualquer rotina `active` no banco** (contrato #60): os contadores do tick
são globais e uma rotina de verdade no ar somaria os números dela aos do teste.

Diferente da suíte da 5.0, esta **não altera nenhuma linha de produção**: o cenário é 100% sintético,
com dois **mercados** próprios em `li_market_config` (um sempre aberto — `days_mon_fri=false`,
`hour_start=0`, `hour_end=24`; outro sempre fechado — `active=false`) e seis **contas** próprias em
`li_senders`. É isso que torna o teste de janela determinístico: sem mercado próprio, "fora da janela"
dependeria da hora em que alguém roda a suíte, e ela passaria ou falharia por sorteio. As contas
sintéticas são inertes para o motor — `li_tick` e `ob_tick` percorrem `li_outbox`/`ob_enrollments` e
nenhuma delas tem uma linha sequer.

## Rodar os testes da 5.0

Cole `008_load_targets.test.sql` inteiro em `execute_sql`. **72/72 PASS** em 2026-09-10, sem residuo.
Como as outras, **termina com um `raise exception` carregando o placar** — e, diferente das outras,
**recusa imprimir o placar se nao rodarem exatamente 72 asercoes** (contrato #48).

⚠️ Esta suite **mexe e devolve** duas colunas de producao do `li_senders`: `daily_react_cap` (bloco 7,
unico jeito de provar que o rodizio e *ponderado*, ja que todas as contas estao em 80) e `active`
(bloco 8, para provar a assimetria do contrato #36). O cap so e **abaixado**, nunca subido; os dois
sao restaurados explicitamente, ha uma guarda final que estoura se nao voltaram, e o rollback do
`raise` e a segunda rede.

---

## Contratos acrescentados pela tarefa 7.0 (RPCs de operação)

**68. Parar tem DOIS gestos e dois estados — e o `alert_key` distingue os três finais.**
`ob_eng_stop(rotina, dry_run, p_mode)`:

| `p_mode` | Estado | O que significa |
|---|---|---|
| `pausar` (**o default**) | `paused` | reversível — `ob_eng_activate` traz de volta. É a parada de emergência do `CLAUDE.md` |
| `encerrar` | `completed` | definitivo: o "parar/remover" do RF-10. A carga passa a recusar (contrato #40) |

O default é o **reversível** pela regra do contrato #47 (argumento omitido tem de ser o inerte). E
os `alert_key` são três, não um: `eng_lifecycle:paused:` · `eng_lifecycle:stopped:` (usuário) ·
`eng_lifecycle:completed:` (o tick, RF-13). "O usuário parou" e "chegou ao fim do prazo" são fatos
diferentes; um relatório que os funde mente sobre o que aconteceu.

**69. Parar não toca em alvo nem em ledger — e o retorno é OBRIGADO a dizer quantas reações ficam
no ar.** `reacoes_no_ar` e `leads_com_reacao` saem em toda resposta do `stop`, e a skill (9.0) tem
de mostrá-los: sem rota de remoção (contrato #15), parar não reverte nada, e o PRD proíbe deixar o
usuário deduzir o contrário. Os alvos ficam como estão de propósito — marcá-los `stopped`
destruiria a informação de quem estava ativo e tornaria o pause irreversível na prática; o tick já é
escopado em rotina `active` (contrato #58), então pausar já é silêncio total.

E há um número que ninguém tinha: **`disparos_possivelmente_em_voo`**, os alvos travados nos últimos
15 min. O `pg_net` já enfileirado **drena depois** do pause; não dá para cancelar, mas dá para não
prometer um silêncio instantâneo que o motor não tem.

**70. `ob_eng_activate` entrou na 7.0, e não é escopo esticado.** Sem ela o `pausar` é porta de mão
única — a skill teria de dar `UPDATE` cru, que é o que "as RPCs são a API" proíbe — e o evento
**iniciar** que a 8.3 vai postar não teria emissor. Três recusas, todas com motivo legível:
`sem_conta_disponivel` · `sem_alvo` (ativar rotina vazia é no-op silencioso com cara de sucesso, o
contrato #40 um nível acima) · `duracao_vencida`.

A recusa por prazo vale para `paused` **e** para `completed`, e é isso que torna **"estender a
duração e reativar" um caminho real em vez de um círculo**: com `ends_at` no futuro, uma rotina
`completed` pode voltar. Sem essa regra, o contrato #40 mandaria a skill oferecer estender a duração
de uma rotina que nunca mais ligaria.

**71. LIGAR a triagem no meio da rotina apaga o veredito que nasceu com ela desligada.** O contrato
#65 garante que o tick reconfere `screen_enabled`, então o candidato enfileirado com a triagem
desligada (`screen_safe=null`, `screen_source='disabled'`) deixa de ser elegível na hora. Mas ele
ficaria elegível **nunca mais**: com veredito gravado, a varredura seguinte o trata como já avaliado
e ele congela — a família de bug dos contratos #25 e #28. Por isso o `ob_eng_edit_routine` limpa
`screen_safe/screen_reason/screened_at/screen_model/screen_source` das linhas `disabled` daquela
rotina, devolvendo esses posts ao LLM. **Falha fechada**: até serem reavaliados eles não são
candidatos. O veredito que o **LLM** deu (`screen_source='llm'`) não é tocado — asserções 29 e 30.

**72. Adicionar lead ressuscita alvo `stopped` — e SÓ `stopped`.** O `ob_eng_load_targets` não
ressuscita nada (contrato #42), e está certo: recarregar uma lista não pode desfazer em silêncio um
"remover leads". Mas `ob_eng_edit_leads(p_add)` é um pedido **explícito**, então ele revive — e só
ele. A assimetria é deliberada:

| Status do alvo | `p_add` ressuscita? | Por quê |
|---|---|---|
| `stopped` | **sim** | foi o usuário que tirou; é ele que está pedindo de volta |
| `skipped` | **não** | supressão do RF-09, que é incondicional e não tem rota de "ignorar" (#41). Reviver seria porta dos fundos para reagir em quem pediu para parar — em público e para sempre |
| `no_profile` | **não** | reviver sem corrigir a URL só repete a falha na varredura seguinte |
| `exhausted` | **não** | quem o traz de volta é subir `max_per_lead`, e disso cuida o tick (#59) |

Os não revividos voltam em `nao_reativados` **com motivo**, senão a skill diria "adicionei" para
quem continua fora. E o revive respeita o teto: alvo com `reactions_done >= max_per_lead` volta como
`exhausted`, não `active` — a verdade imediata, em vez de `active` por 10 minutos até o tick
corrigir. Remover lead marca **`stopped`** (o gesto do usuário), nunca `skipped` (a máquina) —
confundir os dois faria o relatório dizer "a máquina pulou" onde foi a pessoa que tirou.

**73. `ob_eng_status` devolve a lista COMPLETA por padrão.** `p_lead_limit` faz default para `NULL`
= sem limite, e quando o limite corta, `detalhe_truncado` vem `true`. É o bloco que substituiu o
RF-11: cortar em silêncio produziria uma lista de remoção manual incompleta, e o que sobrasse
ficaria público para sempre. Cada publicação carrega `post_url`, `reagiu_em` **e a conta que
reagiu** — descurtir à mão só funciona pela conta que curtiu. `p_lead_id` filtra um lead só: é a
resposta ao pedido de desfazer da 9.3b.

Só entram leads com **pelo menos uma reação** — o bloco é a lista do que existe para remover, e
enchê-la com quem não recebeu nada diluiria justamente isso; quem não recebeu está em
`progresso.leads_sem_reacao`.

Duas coisas que a view não dava e o status dá: **`falhas_24h`** vem de `ob_eng_events` (append-only)
ao lado do `reacoes_com_falha_agora` da view, porque o ledger é reescrito no retry (contrato #11) —
os dois aparecem com nomes que dizem o que cada um é; e por conta, **`em_janela`** e
**`sem_balde_de_leitura`** (`read_tokens is null`), que é o contrato #61 virado em sintoma visível:
sender não semeado nunca varre e a rotina fica parada **sem nenhum erro aparecendo**.

**74. CONTRATO PARA A 8.0 — os `alert_key` de ciclo de vida, e o que NÃO postar.** Tudo passa por
`ob_eng_lifecycle_log` (uma função, não cinco cópias — a lição do #53), gravando em `ob_alert_log`
com `transition='fired'`, `severity='info'`, `source='ob_eng_ops'`:

| Evento | Quem grava | A 8.3 posta? |
|---|---|---|
| `eng_lifecycle:activated:<id>` | `ob_eng_activate` | sim — é o *iniciar* |
| `eng_lifecycle:paused:<id>` | `ob_eng_stop` (pausar) | sim — é o *pausar* |
| `eng_lifecycle:stopped:<id>` | `ob_eng_stop` (encerrar) | sim — é o *parar* |
| `eng_lifecycle:completed:<id>` | **`ob_eng_tick`** (#49) | sim — é o *encerrar por duração* |
| `eng_lifecycle:edited:<id>` | os três `ob_eng_edit_*` | **decida explicitamente** |

O `edited` é **auditoria** e sai em toda edição — um `like 'eng_lifecycle:%'` que varra tudo vira
spam no Discord a cada ajuste de duração. É a lição do contrato #33: **decida, não omita.** E, como
a 6.0, a 7.0 **não chama a edge** — o modo de evento é entrega da 8.0, e depender de um endpoint
inexistente enfileiraria 404 a cada gesto do usuário.

**75. O resumo de ativação fecha o item que a 5.0 deixou em aberto.** `ob_eng_activate` em dry-run
devolve o **resumo de segurança inteiro do RF-16** — alvos, contas com cap, reação, duração, janela,
tetos, triagem — mais `irreversivel: true` com a frase pronta, e **`capacidade`**: teto diário ×
dias em que a janela **da conta** abre até o fim (o fuso é da conta, contrato #54). Dizer "5.000
alvos" sem dizer que 2 contas × 80/dia × 7 dias úteis alcançam ~1.120 pessoas é prometer alcance que
a rotina não tem; quando a capacidade é menor que os alvos, sai o aviso
`capacidade_menor_que_alvos`.

**76. Remover conta é status, e a rotina não pode ficar sem nenhuma.** `ob_eng_edit_accounts` grava
`is_active=false` + `removed_at` (contrato #2: `DELETE` falha, e deve mesmo), depois chama
`ob_eng_load_targets(rotina,'{}',false)` para redistribuir (contrato #37). **Adicionar conta NÃO
remaneja lead nenhum** — RF-06: a conta do lead só muda quando o usuário tira a conta. E tirar a
última conta com alvo ativo é **recusado** (`sem_conta_restante`): os órfãos ficariam pendurados numa
conta fora da rotina, em silêncio, porque o `load_targets` devolveria `sem_conta_disponivel`.

Um detalhe de uma linha que existe só por causa do contrato #38: o `on conflict do update` leva um
`where not ea.is_active`. Sem ele o `row_count` contaria as contas que já estavam na rotina, e o
número do real deixaria de bater com o do dry-run — que é o número que o usuário confirma.

## Rodar os testes da 7.0

Cole `011_ob_eng_ops.test.sql` inteiro em `execute_sql`. **93/93 PASS** em 2026-09-10, sem resíduo.
Como as outras, **termina com um `raise exception` carregando o placar** e **recusa imprimir o placar
se não rodarem exatamente 93 asserções** (contrato #48). O **bloco 8** são as 15 asserções que o
review acrescentou — cada uma existe porque um teste que faltava deixou um bug passar — e o
**bloco 9** cobre a criação, fechando com o fluxo da 9.0 ponta a ponta (asserção 93). Também **recusa rodar com qualquer rotina
`active` no banco** (contrato #60).

O cenário é 100% sintético — mercado, quatro contas e catorze leads próprios — e **não altera
nenhuma linha de produção** (diferente da suíte da 5.0, que mexe e devolve duas colunas do
`li_senders`). Uma armadilha a mais que esta suíte resolve e vale para as próximas: a limpeza do
`ob_alert_log` é **recortada por `routine_id`** via `split_part(alert_key, ':', 3)`. Um
`delete ... where alert_key like 'eng_lifecycle:%'` solto apagaria o evento de encerramento que o
`ob_eng_tick` grava em produção — que é exatamente o que a 8.0 vai ler.

---

## Contratos acrescentados pelo review da 7.0

**77. O `post_url` tem de viajar do candidato até o ledger — e o teste que "provava" isso provava
outra coisa.** O `ob_eng_tick` montava o corpo do `POST` para o `unipile-push` **sem `post_url`**, e
o `tmp_eng_react` nem selecionava a coluna. A edge faz `p_post_url: body.post_url ?? null`, então
**toda reação de produção entraria no ledger com `post_url` NULL** — e a lista de remoção manual do
RF-14, que é a contrapartida **inteira** de ter tirado o RF-11 do escopo, nasceria sem endereço
nenhum. Contrato #1 em uma frase: *"grave também `post_url`: é por ele que uma pessoa abre o post e
descurta"*.

Por que ninguém viu, e esta é a parte que importa mais que o bug: **a única linha `reacted` do banco
foi escrita à mão no teste real da 3.0**, e é a única que tinha URL. E a asserção 59 da suíte da 7.0
("toda publicação tem `post_url`") rodava sobre um fixture que a **própria suíte** inseria com URL.
Ela provava que o `jsonb_build_object` cita a coluna — **não** que o motor a preenche. Falso verde no
critério que substitui o RF-11.

> **A lição, que vale para toda suíte daqui pra frente:** um teste que monta o próprio dado de
> entrada não testa quem *produz* aquele dado. Quando a asserção é sobre um campo que **outro
> componente** grava, o fixture tem de vir de lá — ou a asserção tem de exercitar o caminho de
> produção (aqui: rodar o tick em modo real e ler o corpo enfileirado em `net.http_request_queue`).

Correção em duas camadas, e as duas valem:
- **Upstream:** `c.post_url` no `tmp_eng_react` e `'post_url', r.post_url` no corpo do tick.
  Verificado end-to-end — o corpo enfileirado agora carrega a URL do candidato.
- **Retroativa, no `ob_eng_status`:** `coalesce(a.post_url, 'https://www.linkedin.com/feed/update/'
  || a.post_id || '/')`. `post_id` é `NOT NULL` com `CHECK (post_id like 'urn:li:%')`, e esse é o
  formato canônico do endereço — então a lista fica acionável **mesmo para as linhas já gravadas sem
  URL**. Para o coalesce não virar disfarce de regressão, `remocao_manual.sem_url_no_ledger` conta
  quantas URLs estão sendo **derivadas** em vez de registradas. Se esse número subir, o ledger voltou
  a perder o endereço.

**78. Remover lead só tira quem estava PARTICIPANDO — senão o RF-09 ganha porta dos fundos.**
O `remove` marcava como `stopped` qualquer alvo com `status <> 'stopped'`, engolindo `skipped` e
`no_profile`. Como o revive só olha `stopped`, a sequência **remover → adicionar** devolvia um lead
suprimido para `active` **com o `error_reason` apagado**, e o retorno dizia `reativados: 1`,
`nao_reativados: []`. O contrato #72 fechava a porta da frente e deixava a dos fundos aberta.

Agora o `remove` só toca `active`/`exhausted`; `skipped` e `no_profile` saem em **`nao_removidos`**
com motivo e `error_reason` preservados. O tick reconferia a supressão antes de curtir (contrato
#53) e teria evitado o ato público — mas **defesa em profundidade não é desculpa para o buraco**, e
`no_profile` não tinha esse backstop.

> Esta é a **terceira** vez que o par simétrico morde neste subsistema (#35, #53, agora #78). O
> padrão é sempre o mesmo: uma regra aplicada na entrada e esquecida na saída. Quando escrever uma
> regra de supressão, escreva no mesmo commit o teste do caminho **inverso**.

**79. Rotina `completed` não redistribui — então remover conta dela é recusado.**
O `ob_eng_load_targets` recusa rotina encerrada (contrato #40), então a redistribuição não roda e os
órfãos ficariam `active` apontando para uma conta **fora da rotina**. E isso não é inerte: nem o
tick nem o `unipile-push` conferem `ob_eng_accounts.is_active` — os dois só olham `li_senders.active`
e o `assigned_account_id`. Bastaria estender a duração e reativar — o caminho que o **contrato #70
abre como legítimo** — para os candidatos já enfileirados dispararem **pela conta que o usuário
removeu de propósito**. Agora a remoção devolve `rotina_encerrada_com_orfaos`, simétrico ao
`sem_conta_restante`.

No mesmo bloco: o aviso `leads_redistribuidos` deixou de sair junto de `redistribuicao_recusada` —
dois avisos que se contradiziam, e a skill renderizaria os dois.

### O resto do review, em uma linha cada

| Achado | Correção |
|---|---|
| `ob_eng_edit_accounts` era a **única** das três edições sem evento de ciclo de vida — logo a de maior efeito colateral (redistribuir N leads), e o contrato #74 já a prometia | passou a gravar `eng_lifecycle:edited:` |
| `detalhe_truncado` dava **falso positivo** com `p_lead_id` (comparava a lista filtrada com o total da rotina) — e essa é a chamada da 9.3b | só acusa truncamento quando `p_lead_id is null` |
| `aplicou` do `edit_leads` era `(not p_dry_run)`: sempre `true` no real, mesmo sem mudança | passou a exigir que algo tenha mudado, como as outras duas |
| `capacidade` errava **para cima** (intervalo fechado nas duas pontas, e sem descontar o dia em curso) — o lado errado, para um número que existe para não prometer alcance | intervalo semiaberto + desconto do consumo de hoje |
| `em_janela: true` para conta **desconectada** (o primitivo só olha o relógio) | virou `janela_horaria_aberta` + **`pode_agir_agora`** (viva **e** em janela **e** com cota) |

**80. `ob_eng_create_routine` fecha a assimetria que o review apontou (RF-01).**
O contrato #70 justificou puxar o `ob_eng_activate` para a 7.0 com *"sem ela a skill teria de dar
`UPDATE` cru, que é o que 'as RPCs são a API' proíbe"* — e o mesmo argumento vale inteiro para o
`INSERT`. Sem ela, as validações chegariam na skill como `23514`/`23503` crus, para ela traduzir na
marra a um usuário não-técnico. Três decisões dentro dela:

- **A rotina nasce `paused`, e não há parâmetro para criar ativa.** É o não-negociável do
  `CLAUDE.md` ("build `paused`, activate last") virado em assinatura: ativar é o gesto que começa a
  produzir reações públicas e permanentes, e tem de ser um ato separado com o resumo do RF-16 na
  frente. `starts_at` fica `NULL` pelo mesmo motivo — quem carimba é o `activate`.
- **Recusa nome duplicado de rotina viva.** A skill resolve rotina por **nome**; dois objetos vivos
  com o mesmo nome fazem "status do engajamento X" virar pergunta ambígua, e a resposta errada aí
  é um relatório sobre a rotina errada. Nome de rotina já `completed` é reutilizável.
- **Recusa rotina sem conta** (`sem_conta`): o `activate` devolveria `sem_conta_disponivel`, então
  criar seria fabricar um objeto inútil — a mesma família do contrato #40.

E **avisa `contas_de_outro_mercado`**: a janela e o fuso vêm da **conta**, nunca da rotina (#21/#54),
então uma rotina `br` operada por conta `us` reage em horário de Nova York. É exatamente o aviso da
**Fase 0** que a 9.0 precisa dar, e agora ele vem pronto do banco.

**Não grava evento de ciclo de vida**, de propósito: rotina pausada é inerte, o evento que importa é
o `activated`, e quem/quando criou já está em `created_by`/`created_at`. A tabela do contrato #74
fica como está, e a 8.0 não posta no Discord a cada rascunho.

### O fluxo completo, para a 9.0

```
ob_eng_create_routine   -> nasce paused, com as contas          (RF-01)
ob_eng_load_targets     -> dry-run = os números do resumo        (RF-03/09/16)
ob_eng_activate         -> resumo de segurança -> "sim" -> no ar (RF-16)
ob_eng_status / _stop / _edit_*                                  (RF-10/12/14)
```

A asserção **93** da suíte percorre os três primeiros passos de ponta a ponta — é ela que prova que
as RPCs se encaixam, e não só que cada uma funciona sozinha.

---

## Contratos acrescentados pela tarefa 8.0 (alertas Discord)

**81. A faixa de ciclo de vida NÃO passa pelo reconcile — e `transition='fired'` não é só nossa.**
Saúde/erro é condição que abre e recupera (`ob_alert_state`, diff a cada 15 min). Ciclo de vida é
fato que acontece uma vez: não tem "recuperou". Os dois caminhos convivem no mesmo `ob_alert_log`, e
aí está a armadilha: **`ob_bounce_watch` e `ob_bounce_guard` também gravavam `transition='fired'`
nessa tabela** (até 06/11/2026; as linhas antigas ficam) (39 linhas quando a 8.0 começou). Uma varredura por `transition='fired'` postaria
alerta de bounce como evento de engajamento. Por isso `ob_eng_lifecycle_claim()` filtra por
`starts_with(alert_key,'eng_lifecycle:')` — **nunca** por `transition` sozinho. Mesma família do
contrato #74 (`like 'eng_lifecycle:%'` varre tudo), agora no eixo da coluna `transition`.

**82. `posted_at` + reivindicar-antes-de-postar = entrega exatamente uma vez, com retentativa.**
O reconcile já tinha a robustez: Discord recusou uma abertura → a edge apaga a linha de
`ob_alert_state` e a condição **reabre** no ciclo seguinte. One-shot não tem esse caminho — se o POST
falhar, não há nada que o reabra. Então:

```
ob_eng_lifecycle_log()   grava a auditoria SEMPRE e avisa a edge ({"mode":"event"}) por pg_net
ob_eng_lifecycle_claim() marca posted_at=now() e devolve  ← a edge posta DEPOIS de reivindicar
ob_eng_lifecycle_unclaim() devolve à fila se o Discord recusar  ← o cron de 15 min reenvia
```

Três invariantes que vêm disso: a **auditoria nunca depende do Discord** (se a ordem fosse a inversa,
um webhook fora do ar apagaria o rastro de quem pausou a rotina); o **embed nunca diverge da
auditoria**, porque o corpo do POST não carrega o evento — a edge lê as linhas pendentes do próprio
`ob_alert_log`; e **disparo imediato e varredura de retentativa são a MESMA operação**, então a
idempotência fica num lugar só (o `for update skip locked` da claim). Eventos com mais de 24h não são
entregues: um "rotina pausada" que chega três dias depois não é alerta, é confusão.

Falha ao enfileirar o aviso **não derruba o gesto** — um pause tem de pausar de qualquer jeito. E
isto não é `catch {}` vazio (a lição do IMAP): o warning vai para o log do Postgres **e** a linha
fica pendente, então existe rota de recuperação. Engolir sem rota seria o bug.

**83. `edited` NÃO posta, e a whitelist vive em UMA função.** O contrato #74 exigia decidir
explicitamente, e a decisão é: `activated`, `paused`, `stopped` e `completed` vão para o Discord;
`edited` é auditoria e fica só na tabela (sai em toda edição de duração, reação, teto, conta e lead —
postar viraria spam a cada ajuste). Quem decide é `ob_eng_lifecycle_notifiable()`, lida **tanto** por
quem dispara **quanto** por quem varre: duas cópias divergiriam, e a divergência aqui não é abstrata
(uma lista que inclui `edited` no disparo e exclui na varredura gasta uma invocação de edge por
ajuste; o inverso posta spam com 15 min de atraso). Licão do #53. Consequência visível: linhas
`edited` ficam com `posted_at` NULL **para sempre**, de propósito.

**84. O `ob_eng_tick` deixou de ter INSERT próprio em `ob_alert_log` — um escritor só.**
A 6.0 gravava o `completed` direto na tabela (contrato #49) e a 7.0 criou o
`ob_eng_lifecycle_log`: eram dois escritores da mesma linha, que é exatamente o arranjo que o #53
diz para não deixar em pé. O tick agora chama o helper com `p_source='ob_eng_tick'` (o parâmetro
existe só para isso), e ganhou de graça o aviso ao Discord — o encerramento por duração (RF-13) chega
lá como os outros três gestos, sem uma linha de código nova no tick. A asserção 08 da suíte da 8.0 lê
o `prosrc` do tick e **reprova se o INSERT direto voltar**.

O patch foi aplicado de forma verificável: o corpo novo é derivado do corpo **vivo** por
`regexp_replace` e só é gravado se o `md5` bater com o do arquivo `009_ob_eng_tick.sql` já
atualizado. Nada de reenviar 26 KB de função e esperar que seja igual.

**85. As três condições `eng_*` erram deliberadamente para MENOS.** O canal é 🔴. Alarme falso ali
não é barulho — é perda de confiança no canal, e depois do terceiro "não era nada" ninguém abre. E no
engajamento o silêncio **legítimo** é o caso comum, porque o RF-15 diz que "sem ação não é erro":
lead que não publica, teto do dia consumido (RF-07 *adia*), janela fechada, alvo exaurido. Então,
sempre que houve dúvida, a condição foi escrita para **não** abrir. Errar para menos deixa de
detectar alguns casos; errar para mais mata o canal — e o usuário ainda tem o `ob_eng_status`.

**86. `eng_account_down` cobre um buraco real do `ob_sender_health` — não é cópia do
`li_account_down`.** O flag `disconnected_recent` daquela view só existe quando
`li_senders.active = true`; uma conta **pausada** cai em `'inactive'`. E a condição que notificaria
conta pausada (`sender_stuck`, flag `inactive_with_queue`) mede fila em **`ob_enrollments`** — que
uma rotina de engajamento **não tem**, porque ela é standalone (RF-02). Resultado antes da 8.0:
pausar um sender deixava a rotina inteira muda, indefinidamente, **sem um único alerta**. É o mesmo
buraco que o contrato #61 descreveu para o balde de leitura, agora na dimensão da conta — e a
asserção 22 da suíte prova que o motor não enxerga o caso (zero `li_account_down`, zero
`sender_stuck`).

Para conta **desconectada** as duas condições disparam, e o overlap é deliberado: a 4 diz "a conta
caiu", a 11 diz "a rotina X está cega e N leads esperam". São fatos diferentes e os textos dizem
qual é qual. A condição exige alvo `active` apontando para a conta: conta caída sem ninguém esperando
por ela não está bloqueando nada, e o 🔴 é para o que bloqueia.

**87. `eng_error` é TAXA, agregada por rotina, lida do append-only — e não é a meta do PRD.**
A fonte é `ob_eng_events`, não o ledger: o ledger é reescrito no retry (contrato #11), então um
`failed` que depois virou `reacted` desaparece dele. O contrato #73 já tinha dito que a 8.0 leria
daqui. Dois limiares, os dois necessários: **≥5 tentativas** mata o "1 de 1 = 100%" de uma rotina que
acabou de começar, e **≥30%** mata o transiente.

E há uma distinção que precisa ficar escrita: a **meta de produto** do PRD é falha < 5%, e ela **não
é este número**. Aquela se mede na rotina inteira (`ob_eng_health.failure_pct`, que o `ob_eng_status`
devolve); esta é **operacional**, em 2h, e existe para apontar conta restrita ou segredo quebrado —
não para medir qualidade. Confundir as duas faria o Discord apitar a 6% e o relatório do usuário
mentir sobre o que é "dentro da meta".

**88. `eng_stale` mede a janela em HORAS ABERTAS HOJE, não em horas de relógio.** Cinco portas, e a
segunda é a que não é óbvia: janela **da conta** aberta agora (contrato #54) **e** aberta há ≥4h
hoje. Sem a segunda metade, toda segunda-feira às 9h a rotina apareceria como "parada desde sexta às
17h" — 64 horas de relógio, zero hora de trabalho possível. As outras quatro: rotina `active` há >4h;
alguma conta com cota sobrando hoje; publicação **aprovada e nunca tentada** esperando, de alvo
ativo, com vaga no teto do lead e sem reação hoje; e nenhuma reação nas últimas 4h.

A porta da fila é de propósito **mais estrita** que o lote do tick (contrato #21): só nunca-tentado,
em vez de reproduzir a política de retentativa, e `last_reacted_on` em vez do `done_today`. Se o tick
mudar, esta condição deixa de detectar alguns casos — nunca passa a inventar um. É a sentinela de
morte silenciosa (cron desagendado, edge quebrada, segredo trocado, balde de leitura nunca semeado),
e nenhum desses dá erro em lugar nenhum; por isso o `detail` denuncia `read_tokens` nulo.

**89. Duas linhas com o mesmo `alert_key` estouram o reconcile.** `ob_alert_state` tem PK em
`alert_key` e o insert do reconcile não tem `on conflict`: se o detector devolver a chave duas vezes,
o ciclo **inteiro** do motor falha — não só a condição nova. Por isso as três condições agregam: uma
linha por conta na primeira (com as rotinas concatenadas no `detail`), uma por rotina nas outras duas.
A asserção 27 monta justamente o caso perigoso — duas rotinas ativas na mesma conta caída.

**90. O placar de uma suíte não prova que o ARQUIVO roda.** Ao reconfirmar a suíte da 7.0 depois do
patch no tick, ela **não compilava**: `v_ts2` era usada na asserção 83 e não estava declarada —
`42601` antes da primeira asserção. O "93/93 PASS" de 2026-09-10 foi obtido com a variável declarada;
o que ficou versionado no repositório era outra coisa. Corrigido (declaração acrescentada) e
**reconfirmado 93/93 com o arquivo**.

> A lição é a irmã da do contrato #77: lá, um teste que monta o próprio dado de entrada não testa
> quem produz aquele dado; aqui, **um placar colado no README não testa o arquivo que ficou no
> repositório**. Quem roda a suíte amanhã roda o arquivo, não a transcrição. Depois de qualquer
> ajuste, rode o arquivo — e, quando a suíte for grande, rode um verificador estático barato: um
> `grep` das variáveis usadas contra o bloco `declare` teria pego isto em um segundo.

**91. Dentro de uma transação, `now()` é congelado — e isso quebra teste de idade.** `now()` devolve
o instante de início da transação, então duas linhas inseridas em statements diferentes da mesma
suíte nascem com **o mesmo** `ts`: "entrega o mais antigo primeiro" e "não entrega o que passou de
24h" não têm como ser testados sem carimbar `ts` à mão. (No resto da suíte o congelamento **ajuda**:
`discovered_at = now() - 6h` contra o `now() - 4h` do detector é determinístico.)

**Janela determinística sem relógio falso.** O detector chama `ob_li_in_window()`, que lê `now()` —
não há como injetar hora. Em vez de aceitar um teste que passa de tarde e falha de madrugada, a suíte
**escolhe o fuso** em função da hora UTC atual (`Etc/GMT±N`), de modo que a hora local do mercado
sintético seja sempre 14h. Com `hour_start=9`, "janela aberta há 5h" vale a qualquer hora do dia em
que a suíte rodar — e os mercados `_eng8new` (abriu há 1h) e `_eng8shut` (fechado) testam as duas
bordas com o mesmo truque.

## Rodar os testes da 8.0

**Banco (60 asserções):** cole `012_ob_eng_alerts.test.sql` inteiro em `execute_sql`. Como as outras,
**termina com `raise exception` carregando o placar** e **recusa imprimir o placar** se não rodarem
exatamente 60 asserções (contrato #48); também recusa rodar com qualquer rotina `active` no banco
(#60). **60/60 PASS** em 2026-09-10, sem resíduo — as sete últimas são do **bloco 7**, que o review
acrescentou (uma por achado, sempre com o lado positivo ao lado do negativo). O cenário é 100% sintético — três mercados, quatro
contas, cinco leads e as linhas de `li_outbox`/`li_outbox_steps` que fabricam uma conta
"desconectada".

O **bloco 6** é o único que mexe em `ob_alert_state` (que é de **todo** o motor): ele chama
`ob_alert_reconcile('engine')` para provar o "caiu → voltou" de verdade — abre, não repete no segundo
ciclo, e recupera quando a condição some. Roda dentro da transação que aborta; se o cron jobid 38
disparar no meio, ele espera o fim dela e segue normal.

**Edge (32 asserções, webhook mockado):**

```bash
cd v2/implementacoes/engajamento && node ob-engine-alert.unit.test.mjs
```

Mesmo harness da 4.0 — carrega o **próprio `index.ts` de produção** no Node 24, troca só o import
remoto do supabase-js por um stub e injeta um global `Deno`. Duas diferenças que o cabeçalho do
arquivo explica: esta edge **não exporta o handler** (o harness o captura de `Deno.serve`) e chama
`createClient()` **no topo do módulo**, então o stub tem de ser um proxy com delegação tardia — senão
todo teste depois do primeiro falaria com o banco falso do primeiro. **32/32 PASS** em 2026-09-10.
Tem guarda de contagem (`ESPERADAS`), como a do banco: placar que sai do que rodou esconde teste que
desapareceu.

**Reconfirmadas depois do patch no tick:** 6.0 **77/77**, teto duro **12/12**, 7.0 **93/93** (esta
com a correção do #90).

### Uma observação sobre a limpeza da suíte da 6.0

A 009 termina com `delete from ob_alert_log where alert_key like 'eng_lifecycle:%' and source='ob_eng_tick'`
— não é recortado por rotina, ao contrário do que a 7.0 passou a fazer. Hoje é inofensivo (o `raise`
final aborta tudo, e não há linha de produção com esse `source`), mas é a mesma faca do contrato #74:
no dia em que uma rotina de produção encerrar e alguém rodar a suíte em modo que commite, o evento
real vai embora. Vale recortar por `routine_id` na próxima vez que a 009 for tocada.

## O que a 8.0 deixa pronto para a 9.0 (a skill)

O Discord já conta a história operacional da rotina sem a skill precisar fazer nada: ativar, pausar,
parar e encerrar aparecem lá no ato, com o nome da rotina e o id no rodapé do embed. Então a skill
**não deve** anunciar "avisei no Discord" nem oferecer isso como opção — é observabilidade de ops,
não parte da conversa com o usuário. O que a skill precisa saber:

- **O usuário não-técnico nunca vê `alert_key`, `ob_alert_log` nem "reconcile".** Se ele perguntar
  "por que a rotina não está reagindo?", a resposta vem do `ob_eng_status` (contrato #73), não daqui.
- **`eng_stale` e `eng_account_down` têm tradução pronta no status:** `pode_agir_agora`,
  `sem_balde_de_leitura` e `janela_horaria_aberta` por conta. É ali que o diagnóstico vira português.
- **Notificação por reação não existe e não vai existir no v1** (PRD). Se o usuário pedir "me avisa
  cada vez que curtir", a resposta honesta é que o canal é de saúde da operação, e o que ele quer é o
  `detalhe_por_lead` do status.

---

## Contratos acrescentados pelo review da 8.0

Uma rodada: **1 crítico, 4 major, 5 minor**. Nenhum deles gerava ato público indevido — todos
atingiam a promessa central da tarefa: *alerta que não chega, alerta duplicado, 🔴 em silêncio
legítimo*. Quatro viraram contrato.

**92. `fetch` LANÇA, e o caminho do throw tem de passar pelo desfazer.** O `postDiscord` só tratava
`!res.ok`. Falha de rede — reset, DNS, TLS, timeout — faz o `fetch` **lançar**, e é assim que "o
Discord caiu" aparece de dentro de uma edge, não como 5xx. O throw subia, matava a request em 500 e o
desfazer **nunca rodava**. Nas duas faixas isso era perda silenciosa:

| faixa | o que acontecia |
|---|---|
| ciclo de vida | a claim **já commitou** `posted_at=now()` (outra transação, via PostgREST). Sem `unclaim`, a linha deixa de estar pendente: a varredura de 15 min não reenvia e a **auditoria afirma uma entrega que não houve** |
| saúde/erro | a abertura fica em `ob_alert_state` sem ter sido postada — e como já está "aberta", **não reabre** |

Corrigido com `try/catch` em volta do `fetch` (devolve `{ok:false,status:0}` em vez de propagar) e
`AbortSignal.timeout(15000)`, o mesmo teto que a `unipile-push` usa no fetch da reação — par simétrico
dentro do próprio repo. A lição generaliza: **em toda entrega "marque, envie, desfaça se falhar", o
`catch` da rede é parte do protocolo, não zelo.**

**93. O RF-15 também vale do lado do ALERTA — o quarto par simétrico.** A `unipile-push` classifica
`account_unavailable` e `post_not_found` como **no-op**: devolve HTTP 200 de propósito "para o tick não
contar falha" — mas grava `status='failed'` no ledger, logo um `li_react_failed` em `ob_eng_events`,
que é a **fonte do `eng_error`**. A regra estava aplicada no lado do tick e esquecida no lado do
alerta. Consequências, as duas absurdas: conta desconectada dava 5/5 = **100%** e abria `eng_error`
**em cima** do `eng_account_down` (dois 🔴 para um fato); e um lead que apagou os posts abria "rotina
com falhas" sem defeito nenhum. O filtro é `payload->>'noop' is null` no **numerador e no
denominador** — no-op não é tentativa. Sucesso marcado com noop (`already_reacted`) continua contando:
a curtida existe.

> É a **quarta** vez que o par simétrico morde este subsistema (#35, #53, #78, agora #93). O padrão
> nunca muda: a regra é aplicada onde foi escrita e esquecida onde é lida. Quando uma regra de negócio
> vira código em um lugar, procure no mesmo commit **quem mais lê aquele dado**.

E a razão pela qual a suíte não viu: ela fabricava os eventos de falha com `[transient]`/`[permanent]`
— **nunca com o payload que a produção escreve**. O contrato #77 outra vez, de outro ângulo: o fixture
tem de vir de quem produz o dado. As asserções 59 e 60 agora usam o payload real da edge.

**94. Conta com balde de leitura não semeado é permanentemente cega — e o `eng_stale` não podia
detectar isso sozinho.** `li_senders.read_tokens` e `read_tokens_refilled_at` são **nullable e sem
default**, e o `ob_li_reserve_read` só faz `UPDATE` quando o saldo calculado já é ≥ 1 — sendo ele o
**único** escritor de `refilled_at`. Com `read_tokens < 1` e `refilled_at` nulo o saldo é
`coalesce(read_tokens,0) + (now() - coalesce(NULL,now())) * taxa` = **0, para sempre**. A conta nunca
varre, nunca descobre post, nunca reage.

Uma conta nova nasce exatamente nesse estado — e adicionar conta é o gesto normal da 7.0. Nada
alertava: ela está `active` e conectada (os dois primeiros motivos do `eng_account_down` não pegam), e
o `eng_stale` **também não**, porque a porta (d) exige candidato aprovado na fila e candidato só existe
se a varredura tiver rodado. Era o contrato #61 ainda aberto, e justamente o caso que o `detail` do
`eng_stale` se propunha a denunciar — que ele só consegue ver quando **outra** conta da mesma rotina
está saudável (era o que a asserção 50 provava: o texto, não a detecção).

Fechado como **terceiro motivo do `eng_account_down`**, que é determinístico e não tem como dar falso
positivo: é estado de configuração, não de tráfego. As asserções 56-58 cobrem o estado morto e os
**dois vizinhos que não podem alertar** — saldo cheio com `refilled_at` nulo (o estado de duas contas
de produção hoje, que varrem normalmente) e saldo zero com `refilled_at` preenchido (refila sozinho:
adiamento, não defeito).

> A lição é sobre detectores em cadeia: **uma condição que exige o produto de uma etapa não pode
> vigiar aquela etapa.** O `eng_stale` olha a fila de reação, então ele vigia o lado da reação — quem
> vigia a varredura tem de olhar a configuração dela.

**95. Quem desfaz só desfaz o que NÃO saiu.** O `postDiscord` posta em lotes de 10. Uma falha no 2º
lote fazia o chamador desfazer **tudo**: os 10 que o Discord já tinha aceito voltavam para a fila (ou
reabriam em `ob_alert_state`) e o ciclo seguinte **repostava os 10** — duplicado no canal, que é o
oposto exato do "caiu → voltou" que o pipeline existe para garantir. E o retorno dizia `posted: 0`,
mentindo sobre o que tinha acontecido. Agora o `postDiscord` devolve `sent` e cada chamador desfaz só
o `slice(sent)`.

### Os minor, e o que foi feito

| achado | o que foi feito |
|---|---|
| a suíte da edge não tinha guarda de contagem (placar = `pass + fails`, então "26/26 PASS" se um teste desaparecesse) | ganhou `ESPERADAS` e recusa imprimir placar fora disso — o #48 do lado do Node. **Pegou um erro meu na hora**: declarei 33 e rodavam 32 |
| asserção 06 exigia exatamente 2 na fila do pg_net — frágil no dia em que houver rotina de produção | passou a medir **delta** contra uma linha de base |
| o índice parcial indexava as 39 linhas de bounce | `starts_with(alert_key,'eng_lifecycle:')` entrou no predicado (é immutable, cabe lá) |
| `fase2/ob_engine_alerts.sql` (9 condições) e `011_ob_eng_ops.sql` (helper de 4 parâmetros) são snapshots que, **reaplicados, desfazem a 8.0** — e são os arquivos que o enunciado e o RUNBOOK mandam ler | aviso em bloco no topo de cada um, dizendo o que quebra e como conferir. O do 011 é o pior: recriar a sobrecarga de 4 parâmetros só falha **em runtime**, quando alguém pausa uma rotina de verdade |
| N invocações de edge por tick (uma por rotina encerrada no mesmo ciclo) | aceito: a claim torna a 2ª e a 3ª no-ops, e encerrar várias rotinas no mesmo tick é raro. O custo é uma invocação ociosa, não um embed duplicado |

### O que o review confirmou que está correto

Vale registrar, para ninguém "consertar" depois: **arquivo = banco, provado por md5** nas três peças
(detector, edge, corpo do tick); a armadilha do `transition='fired'` fechada nos **quatro** pontos
(claim, unclaim, backfill e limpeza da suíte); **chave única garantida** nas três condições (PK de
`li_senders`, `group by` por rotina, 1 linha por rotina em `ob_eng_health`); `claim → post → unclaim`
na ordem certa com `for update skip locked`; e os **treze** falsos positivos prováveis do `eng_stale`
fechados um a um. `daily_react_cap` é `NOT NULL default 80`, então o buraco simétrico do `left_today`
nulo não existe — e pausar uma rotina não gera evento de falha, porque a `unipile-push` devolve
`noop: routine_paused` **sem escrever no ledger**.

---

## Contratos acrescentados pela tarefa 9.0 (a skill `/engajamento`)

A 9.0 entregou a skill conversacional do plugin — `plugins/outbound-campaigns/skills/engajamento/`
(SKILL.md + dois references) e `commands/engajamento.md`, com o `plugin.json` em **0.4.0**. **Nenhuma
edge e nenhum cron**; do banco, uma migration só, e ela veio do review (`ob_eng_status_v2_conta_que_reagiu`,
contrato #102) — a versão original desta seção dizia "não tocou no banco" e ficou falsa quando o review
achou a lista de remoção manual apontando para o perfil errado. O banco continua com **uma** rotina,
`paused`, e **uma** linha no ledger (a curtida viva da 3.0).

**96. O CSV de uma rotina independente entra com `campaign_id: null` — e NÃO chama `confirm`.**
O RF-02 pede rotina sem campanha, e a regra dura do motor pede ingestão server-side; as duas só
convivem porque o `ob-ingest-leads` aceita campanha nula (`body.campaign_id ? String(...) : null`).
Nesse modo o `process` **cadastra as pessoas** e pula o preview de matrícula — `enroll_preview_*` volta
vazio, e isso é o esperado, não erro. O `confirm` fica **proibido** nesta skill: ele matricularia numa
cadência de convite/mensagem que ninguém pediu. Quem coloca as pessoas na rotina é o
`ob_eng_load_targets`.

E os ids do lote nunca passam pela conversa: a carga recebe **a subconsulta** (`ob_import_staging` ⋈
`ob_leads` pelos campos normalizados) como argumento, que é o mesmo predicado do `ob_import_enroll`.
Um `array_agg` colado no chat seria a mesma armadilha de "tamanho máximo da mensagem" que o endpoint
existe para evitar.

**97. `p_lead_ids` tem três significados, e a skill precisa dizer qual está usando.** `NULL::uuid[]` =
a campanha de origem inteira · lista = exatamente aquelas pessoas · `'{}'` = ninguém novo, só
redistribuir. O default da RPC é o inerte (M8 da 5.0), mas a skill escreve o argumento **sempre
explícito**: omitir e "puxar a campanha inteira" por engano é uma carga errada que ninguém percebe
até o resumo de ativação — e aí já foi confirmado.

**98. Os `avisos` viraram tabela de tradução obrigatória (§8b do reference).** São **20 nomes** que o
008 e o 011 emitem, e cada um tem uma frase pronta em português. Um aviso engolido é a categoria de
bug mais barata de cometer e mais cara de descobrir: `rotina_no_ar_dispara_no_proximo_ciclo` sem
tradução significa mexer numa rotina viva sem avisar que dispara em minutos. **A asserção 37 do
`.unit.test.mjs` lê os avisos direto do SQL de produção** e reprova se algum não tiver tradução — não
é uma cópia da lista, é a lista.

**99. Testar skill é testar TEXTO, e dá para fazer com rigor.** Duas suítes, e elas cobrem coisas
diferentes:

| Suíte | O que prova |
|---|---|
| `013_skill_engajamento.test.sql` (**31/31**) | o **contrato da skill com as RPCs**: cada campo que um bloco de mensagem imprime existe com aquele nome, e a ordem criar → carregar → ativar é a única que o banco aceita (asserção 07: ativar antes de carregar é `sem_alvo`) |
| `013_skill_engajamento.unit.test.mjs` (**49/49**) | o **texto**: nenhuma fala promete reversão, nenhum jargão vaza, todo bloco citado existe, e todo motivo/aviso citado é um que o SQL realmente produz |

A diferença em relação à 7.0 é o ângulo: lá se prova que a RPC funciona; aqui, que a frase que o
usuário lê **continua verdadeira** se alguém renomear um campo. As duas juntas ainda não substituem a
conversa — daí o `013_skill_engajamento.roteiro.md`, que é o que a 10.0 executa.

**100. Detector de texto precisa de canário, senão ele mede a si mesmo.** As asserções 39/40 rodam os
mesmos regex contra falas **sabidamente ruins** ("eu removi a curtida", "avisei no Discord") e exigem
que disparem. Não é zelo: ao escrever a suíte, dois detectores chegaram quebrados ao disco — as
sequências `\b` viraram bytes de backspace no caminho — e **as 38 asserções continuaram verdes**,
porque um regex que nunca casa nunca acusa nada. Foi o canário que reprovou. A regra que fica:
**toda asserção do tipo "não existe X" precisa da irmã "e o detector de X funciona"** — é a mesma
família do falso verde do contrato #77, agora do lado do texto.

**101. As falas do usuário são um subconjunto verificável do reference.** O `mensagens-engajamento.md`
guarda o que o usuário lê em linhas de citação (`>`), e é só sobre elas que o teste proíbe jargão.
Sem essa separação, a tabela "Nunca diga" — que **precisa** citar "dry-run" e "ledger" para bani-los —
reprovaria a própria suíte. Convenção a manter: **fala do usuário é linha de citação**; o resto é
instrução para quem opera.

### O que a 9.0 deixa para a 10.0

- O **roteiro conversacional** está escrito e para **antes** do "sim" da ativação (nenhuma reação): a
  10.0 o executa e depois decide, com autorização explícita, se vai ao go-live.
- A skill **nunca foi exercitada numa conversa real** — as 68 asserções são sobre estrutura e texto.
  O que só a conversa pega: ativar sem "sim" e produzir reação indevida (itens 1 e 3 da pontuação).
- **`ob_eng_health` e o `ob_eng_status` continuam sendo a única fonte do relatório.** Se a 10.0 sentir
  falta de um número, ele entra na RPC — não numa consulta solta dentro da skill.

## Rodar os testes da 9.0

**Contrato com as RPCs (31 asserções):** cole `013_skill_engajamento.test.sql` inteiro em `execute_sql`.
Termina com `raise exception` carregando o placar (#48) e **recusa rodar com rotina `active`** (#60).
**31/31 PASS** em 2026-09-10 (após o review), sem resíduo — conferido depois com uma consulta de fora da transação:
1 rotina (a pausada), 0 ativas, 1 linha no ledger, nenhum sender/lead/mercado `_eng9`.

**Texto da skill (49 asserções):**

```bash
cd v2/implementacoes/engajamento && node 013_skill_engajamento.unit.test.mjs
```

Não precisa de banco: lê os arquivos da skill e **o SQL de produção** (008/011) para conferir motivos,
avisos e os seis tipos de reação contra a fonte, em vez de contra uma cópia. Tem guarda de contagem
(`ESPERADAS`) como as outras. **49/49 PASS** em 2026-09-10 (após o review).

---

## Contratos acrescentados pelo review da 9.0

Uma rodada: **3 críticos, 7 major, 11 minor**. Os três críticos tinham a mesma forma — **um caminho de
conversa que produz ato público sem o resumo, ou uma lista de remoção que não funciona**. Cinco viraram
contrato.

**102. A lista de remoção manual tem de nomear quem CURTIU, e isso só existe no ledger.**
`detalhe_por_lead[].publicacoes[]` trazia `conta` (o `unipile_account_id` cru, que o usuário não pode ver)
e **nenhum nome**. O único `conta_nome` do retorno estava um nível acima, no lead — e vinha de
`t.assigned_account_id`, a conta **de hoje**. Depois de um `ob_eng_edit_accounts(remove)` os leads são
redistribuídos (#76), então a lista passaria a mandar descurtir pelo **perfil errado**; e só a conta que
curtiu consegue descurtir. A contrapartida inteira de ter tirado o RF-11 do escopo apontando para o lugar
errado, em silêncio.

Migration `ob_eng_status_v2_conta_que_reagiu`: `publicacoes[].conta_nome` sai do **ledger**
(`a.unipile_account_id` ⋈ `li_senders`), e o do lead virou `conta_atribuida`/`conta_atribuida_nome` — nomes
que não convidam ninguém a imprimi-los como "perfil que curtiu". No mesmo passo, `progresso.duracao_dias`
(o relatório imprimia "dia X de N" derivando N na mão) e a frase de `remocao_manual.como` apontando o campo
certo. **7.0 reconfirmada: 93/93.**

> A asserção que deveria ter pego isso (21) validava `p->>'conta'` **e** `d->>'conta_nome'` — ou seja,
> codificava a forma real do JSON, que era a forma que o reference descrevia errado. E o fixture tinha
> conta atribuída **igual** à que reagiu, então a divergência nunca era exercitada. Hoje a suíte **troca a
> conta atribuída de propósito** antes de chamar o status.

**103. Uma RECUSA não autoriza ativar.** O bloco `RECUSAS` oferecia *"posso aumentar a duração e colocar no
ar em seguida — quantos dias?"*: uma pergunta só, para duas decisões. O usuário responde **"14"** e a skill
tinha licença para estender **e ativar** — sem `RESUMO-ATIVACAO`, sem a frase de irreversibilidade, sem
"sim". Reações públicas e permanentes começando com um número por autorização. Agora: resolver o motivo
(estender, trocar de perfil, carregar gente) **volta para a Fase 6 inteira**. Duas perguntas, duas respostas.

**104. RELIGAR é o mesmo gesto que ativar — e não existia.** A tabela de parar prometia "dá para religar
depois", o mapa de fases não tinha o gesto, e a obrigação do resumo só estava escrita dentro do fluxo de
**criação**. Um "pode religar o engajamento X" cairia num `ob_eng_activate` direto. Entre a pausa e o
religar, porém, um perfil pode ter caído, alguém pode ter entrado na lista de bloqueio e o prazo pode ter
vencido — é justamente quando o resumo vale mais. Virou seção própria: **religar é a Fase 6**.

**105. O horário do resumo não vem do resumo.** O `resumo` do `ob_eng_activate` **não tem** fuso nem faixa
de horas, e o único campo pronto de janela é o `configuracao.janela`/`fuso` da criação — que sai de
`li_market_config` pelo mercado da **ROTINA**, um rótulo. A janela é da **CONTA** (#21/#54). Preenchida com
o campo pronto, a linha "Horário" diria *"9h–18h de São Paulo"* para uma rotina `br` operada por conta `us`
que reage no horário de Nova York — mentindo sobre quando o ato público sai, no caso exato para o qual o
`AVISO-MERCADO` foi criado. O bloco agora sai **uma linha por perfil**, lida do `§0`. E a asserção 15 passou
a verificar também **o que o resumo NÃO traz**, que é o que obriga a skill a buscar.

**106. Sem `confirm`, ninguém apaga o CSV cru — e é a skill que tem de chamar `cleanup`.** A §2 acerta em
não matricular, mas é o `confirm` que remove o arquivo do Storage. Toda planilha subida pela `/engajamento`
ficaria lá indefinidamente com nome, e-mail, empresa e LinkedIn de todo mundo. O `cleanup` (que já existia
no endpoint e não toca em `ob_import_staging`, então a carga continua funcionando) entrou na receita logo
depois do `process`. **LGPD é regra do projeto, não higiene.**

### Os outros achados, em uma linha cada

| Achado | Correção |
|---|---|
| `carga_recusada:<motivo>` e `redistribuicao_recusada:<motivo>` são avisos **dinâmicos** e não estavam no §8b — a skill anunciaria "adicionei 30 pessoas" para uma edição que devolveu `criados: 0` | entraram na tabela **como prefixos**, e o teste 37b lê os dois direto do SQL (o padrão de literal fixo não os enxergava) |
| desligar o filtro de IA numa rotina no ar não pedia confirmação (só ligar tinha regra) | passou a exigir "sim" à parte, com a alternativa reversível oferecida antes |
| `p_backfill_recent` decidia, calado, que a **primeira curtida pode cair num post de meses atrás** | virou linha da tabela de decisões da Fase 3, com o valor 0 explícito |
| `SEM-PESSOA-VALIDA` mandava arrumar a planilha mesmo quando a causa era bloqueio/opt-out — ou quando não havia planilha nenhuma | a saída passou a depender do motivo, e nunca sugere contornar a exclusão |
| "não anuncie avisos internos de operação" podia ser lido como licença para engolir os `avisos` das RPCs | a regra ficou restrita ao canal interno, com o contraste explícito |
| recusas sem tradução (`nome_vazio`, `mercado_invalido`, `conta_em_add_e_remove`, `lead_em_add_e_remove`, as três do `edit_routine`, `rotina_encerrada` no pausar) e o contador `lead_inexistente` | entraram nas receitas |
| teste 05 comparava versão como **string** (`"0.10.0" < "0.4.0"`) · teste 18 media a tabela-resumo, não o corpo do fluxo · teste 20 conferia 2 das 7 escritas | corrigidos |

**107. Um teste de campo tem de olhar CHAVES, não literais.** O teste 35 varria `/'([a-z_]+)'/` sobre 115 KB
de plpgsql — o que casa `'pausar'`, `'active'`, pedaços de `sugestao`… Por isso `conta_nome` "existia" e o
crítico #102 passou. Agora ele lê só `'chave',` (o que precede uma vírgula dentro de `jsonb_build_object`),
soma as chaves da **view** `ob_eng_health` (de onde vêm `left_today` e companhia) e ganhou um irmão, o 35b,
que confere os `p_*` contra as **assinaturas** — antes o filtro que evitava falso positivo em nome de
parâmetro deixava *todos* eles sem conferência.

Suítes: banco de 28 para **31/31**, texto de 40 para **49/49** — sete das novas são uma por achado do
review, no mesmo espírito do bloco 8 da 7.0: *cada asserção existe porque um teste que faltava deixou um
caminho passar*.


---

## Contratos acrescentados pela tarefa 10.0 (E2E e go-live)

A 10.0 **não mudou nenhuma função, edge ou cron**. Entregou duas suítes novas — o **E2E de sistema**
(`014_e2e_engajamento.test.sql`, **45/45**) e o **roteiro da 9.0 contra dados reais**
(`015_roteiro_dados_reais.test.sql`, **16/16**) —, reexecutou **todas** as suítes anteriores a partir dos
**arquivos** (duas estavam quebradas e foram corrigidas), conferiu arquivo = banco nas 18 funções e escreveu o
`GO-LIVE.md`. **Nenhum defeito de produto apareceu.** Os achados foram de teste e de publicação.

**108. O E2E costura as peças pelo corpo que o tick enfileirou, não por fixture.** O único jeito de provar a
composição sem tocar o LinkedIn é o que o #51 permite: rodar o tick em modo real dentro de uma transação que
aborta, ler o corpo em `net.http_request_queue` e chamar a `ob_eng_record_action` com **o mesmo mapeamento da
`recordEng`** da `unipile-push`. Se o tick parar de mandar `post_url`, `account_id` ou `reaction_type`, a lista
de remoção manual quebra nas asserções 13, 15 e 22 — não em produção. Os dois saltos HTTP são os únicos pontos
simulados, e o que eles gravam foi copiado do código das edges (`upsertCandidate`, `recordScreenedOut`,
`recordEng`): é a lição do #77 aplicada ao sistema inteiro. O relógio usa o truque `Etc/GMT±N` da 8.0 (hora
local sempre 14h) mais um mercado fechado 0h–1h, então o resultado é o mesmo a qualquer hora e em qualquer dia.
A suíte toma o advisory lock do tick no começo — **não rode junto com a 009 ou a 010**.

**109. Uma CHECK nova quebra as suítes antigas — e pode deixá-las verdes pelo motivo errado.** A suíte da 2.0
gravava `post_id = 'post_1'`; desde o CHECK `urn:li:%` da 4.0 (#27) ela **abortava inteira** com `23514`, e
ninguém a tinha reexecutado. O aborto é o caso bom. O ruim: as asserções 47–52 esperam `23514` de **outro**
CHECK (tamanho do resumo, `reacted_at`, conta, tipo, `undone`) e, com o id curto, passariam pela constraint
errada. Corrigida (todo `post_id` é `urn:li:activity:`): **68/68**. A regra que fica: quem acrescenta
constraint reexecuta no mesmo dia as suítes das tarefas anteriores. E um `expect_fail` que só confere o
SQLSTATE não distingue **qual** constraint disparou — quando alguém mexer num helper desses, vale conferir
também o nome da constraint em `sqlerrm`. **E foi o que aconteceu:** o review da 10.0 achou a asserção 52
passando pelo `reacted_complete_check` (status `undone` sem `reacted_at`) em vez do `undone_check` que ela diz
testar. O `expect_fail` agora aceita o nome da constraint (`get stacked diagnostics … constraint_name`), as
47–52 o conferem, e a 52 grava `status='failed'` para isolar o CHECK. Na mesma passada a 67 deixou de conferir
"80 em todas as contas" — estado de dado, que a piloto desmentiu ao baixar uma conta para 5 — e passou a
conferir o `default 80` e o `NOT NULL` da coluna, que é o que a 2.0 garante.

**110. Pela terceira vez, o placar registrado não era o do arquivo.** A suíte da 8.0 dava **59/60** com o
arquivo: o review mudou o texto do `eng_stale` para "balde de leitura morto (… ver eng_account_down)" (#94), e
a asserção 50 continuou procurando "sem balde de leitura". O "60/60 após o review" não era reproduzível. É a
família do #90 (variável não declarada na 7.0) e do #77. Corrigida: **60/60**. A regra que a 10.0 aplicou e
que fica: **o placar de fechamento sai de rodar o arquivo salvo depois da última edição da suíte E do código**,
e todo go-live reexecuta as suítes a partir dos arquivos.

**111. Arquivo = banco se confere pelo md5 do corpo NORMALIZADO.** O md5 bruto engana: várias funções foram
aplicadas por migration sem os comentários do arquivo (`ob_engine_alerts` tem 12.257 caracteres no banco e
16.215 no arquivo). Normalizando dos dois lados — tirar `--…` até o fim da linha e colapsar espaço — as **18
funções** batem com o último `create or replace` dos arquivos `001…012`. Script e consulta em "Rodar os testes
da 10.0". Na mesma conferência: a edge `ob-engine-alert` publicada é a **v7** (contador de deploy), com as
correções #92 e #95; o que diz "v6" é documento defasado, não edge.

**112. Com dados reais, o aviso de capacidade é o caso comum, não o de borda.** O roteiro contra a campanha
*Partner Network US – ICP3* (502 matrículas) com um perfil: 501 pessoas entram (1 cliente bloqueado, Sunwest
Bank) e o alcance realista é **400** — 80/dia × 5 dias úteis. Toda rotina sobre uma campanha inteira com um
perfil vai mostrar `capacidade_menor_que_alvos`. Não é defeito: é a frase do `RESUMO-ATIVACAO` que mais vai
aparecer, e é ela que impede prometer alcance que a rotina não tem. A mesma rodada confirmou o `AVISO-MERCADO`
(perfil BR em público US), a linha "Horário" vinda da conta (São Paulo) e não da rotina (Nova York), e a lista
de remoção manual real: a curtida viva da 3.0, com **perfil que curtiu = Karime Kumagai**.

**113. O go-live da skill é um ato de git, não de banco.** O banco está pronto, e a skill não chega a ninguém.
Tudo o que a 9.0 escreveu (skill, comando, `plugin.json` 0.4.0) e todo este diretório estão **sem commit** na
branch `feat/fase2a-reply-inbound`; o marketplace instala do GitHub (commit `19d4a2e`) e a instalação local
está no **0.3.0** — `/engajamento` nem aparece entre as skills carregadas. Enquanto isso não for publicado, a
conversa humana do roteiro também não tem como acontecer. **Resolvido em 2026-09-11:** commit `889af98`,
PR #5, merge `9007f9e` em `main`. O que resta é cada máquina atualizar o marketplace e o plugin pelo `/plugin`.

**114. A janela comercial tem uma cauda de minutos.** O tick decide com `hora < hour_end` (17:59) e o
`pg_net` drena a chamada depois (#69); a curtida pode ser gravada às 18:0x. Não é defeito do tick, e medir a
janela sem folga acusaria falso positivo na primeira tarde da piloto: a métrica 5.4 do `GO-LIVE.md` tem **15 min
de tolerância no fim** (no início não precisa, antes de `hour_start` o tick não dispara). Se o negócio quiser
corte seco às 18h, a mudança é de produto — o tick parar de decidir alguns minutos antes de `hour_end` — e
fica fora da 10.0.

**115. O fixture tem de ser alcançável pelo produtor, inclusive pela configuração.** O review da 10.0 achou a
014 criando a rotina com `backfill_recent = 1` e gravando **duas** publicações antigas da Ana. A edge real
(`pickPosts`: os posts novos + os N mais recentes anteriores à entrada do lead) teria guardado **uma**. As
asserções passavam medindo um estado que a produção não produz — o #77 de novo, agora na configuração e não no
formato. Corrigido: a rotina da 014 nasce com backfill 3, e a suíte Node da varredura ganhou o teste que fixa o
comportamento com as mesmas publicações de 3h e 26h (backfill 1 → uma; 3 → duas). Na mesma revisão, duas
asserções que passavam pelo motivo errado ficaram honestas: a 10 dependia da hora do dia (fora do horário comercial
real, o tick saía cedo pelo `fora_da_janela` global e nunca testava a janela **da conta**) — agora uma conta
sintética aberta e fora de rotina força o caminho por conta a qualquer hora, e o placar exige
`skipped_window = 3`; e a 17 ganhou o lado positivo (com a reação da Ana recuada 24h, a 2ª publicação volta ao
lote), para o zero ser da regra de 1 por pessoa por dia e não de outra coisa.

### O que a 10.0 não fez, e por quê

- ~~**A conversa humana dos 18 passos.**~~ **Feita em 2026-09-11** pelo time com a skill publicada: criou a rotina
  `Engagement Networking - Rodrigo - Set/26` e parou antes do "sim" (segue `paused`, sem pessoas).
- **O resultado da piloto.** Ativada em 2026-09-11 às 04:35 UTC (perfil Rodrigo Gardin, 5 pessoas da ICP3, 3 dias,
  teto da conta baixado para 5), termina em 2026-09-14 04:35 UTC. A rotina que o Rodrigo criou na mesma conta fica
  `paused` enquanto isso (o teto é por conta, #43). Os critérios para escalar e para parar estão no `GO-LIVE.md`
  §3.4, e o resultado entra neste README quando ela encerrar.
- **Higiene do go-live, fechada em 2026-09-11:** a edge de sonda `unipile-unreact-probe` foi apagada, e a curtida
  de teste da 3.0 **fica no ar** por decisão da Karime (a rotina `_eng3_real_36b…` segue `paused` como registro
  dela, e a suíte 015 a usa na R18).

## Rodar os testes da 10.0

| Suíte | Placar em 2026-09-11 | Observação |
|---|---|---|
| `001_ob_eng_schema.test.sql` | **68/68** | corrigida (#109); no review, 47–52 conferem o nome da constraint e a 67 o default |
| `004_005_executor.test.sql` | **61/61** | |
| `006_007_scan_posts.test.sql` | **36/36** | |
| `008_load_targets.test.sql` | **72/72** | mexe e devolve 2 colunas de `li_senders` reais |
| `009_ob_eng_tick.test.sql` | **77/77** | toma o lock do tick |
| `010_ob_eng_reserve_react.test.sql` | **12/12** | toma o lock do tick |
| `011_ob_eng_ops.test.sql` | **93/93** | |
| `012_ob_eng_alerts.test.sql` | **60/60** | corrigida (#110) |
| `013_skill_engajamento.test.sql` | **31/31** | |
| `014_e2e_engajamento.test.sql` | **45/45** | **nova** — toma o lock do tick; reexecutada depois do review (#115) |
| `015_roteiro_dados_reais.test.sql` | **16/16** | **nova** — lê dados reais e desfaz tudo; reexecutada depois do review |
| `ob-eng-scan-posts.unit.test.mjs` | **60/60** | Node; +1 no review (backfill do `pickPosts`, #115) |
| `ob-engine-alert.unit.test.mjs` | **32/32** | Node |
| `013_skill_engajamento.unit.test.mjs` | **49/49** | Node |

Todas rodadas **a partir do arquivo** (colado inteiro em `execute_sql`, ou `node <arquivo>`) e sem resíduo,
conferido depois com consulta de fora da transação: nenhuma rotina, conta, mercado ou lead de teste; as mesmas
rotinas reais do início, todas `paused`; 1 linha no ledger;
0 `undone`. As
suítes 009–015 **recusam rodar com rotina `active`** (#60): depois do go-live, só com as rotinas pausadas.

Arquivo = banco (#111) — local, com o script abaixo salvo como `drift.py` e rodado de dentro deste diretório:

```python
import re, hashlib, glob
defs = {}
for f in sorted(x for x in glob.glob('0*.sql') if not x.endswith('.test.sql')):
    s = open(f, encoding='utf-8').read()
    for m in re.finditer(r'create\s+or\s+replace\s+function\s+public\.(\w+)\s*\(', s, re.I):
        r = s[m.end():]
        a = re.search(r'\bas\s+(\$[A-Za-z0-9_]*\$)', r, re.I)
        if a:
            defs[m.group(1)] = (f, r[a.end():r.find(a.group(1), a.end())])
for n, (f, b) in sorted(defs.items()):
    b = re.sub(r'\s+', ' ', re.sub(r'--[^\n]*', '', b)).strip()
    print(n, f, hashlib.md5(b.encode()).hexdigest())
```

e no banco, a mesma normalização:

```sql
select p.proname,
       md5(btrim(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))) as nmd5
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'public' and (p.proname like 'ob_eng%' or p.proname = 'ob_engine_alerts')
 order by 1;
```

## Correções do QA de 2026-09-11 (bugfix)

O QA da feature (`spec/qa_report.md`) aprovou com ressalvas e
registrou cinco bugs baixos em `bugs.md`. Os cinco foram corrigidos no mesmo dia, cada um com teste que **reprova
quando a correção é revertida** (a prova de cada um está no `bugs.md`). Mudou:
- **no banco**, uma migration: `ob_eng_alerts_v3_notifiable_hardening`;
- **na skill**, texto das receitas e das mensagens, com o plugin em **0.4.1**;
- **nos testes**, a suíte de texto e uma suíte nova, a `016`.

Nenhuma edge, nenhum cron. A piloto ficou `active` durante as cinco correções. Depois, a pedido da Karime, ela foi
pausada para corrigir o BUG-06 e rodar todas as suítes (#121).

**116. A suíte de texto normaliza o fim de linha na leitura, e o canário é o que prova isso.** O git guarda os
arquivos em LF, mas o checkout Windows com `core.autocrlf=true` escreve CRLF. Toda asserção ancorada em `\n`
reprovava uma skill correta (47/49, BUG-01). O `read()` da suíte agora troca `\r\n` e `\r` por `\n`. O detalhe
que importa: numa máquina em LF, reverter isso **continuaria verde**. Por isso a asserção 41 grava um arquivo
temporário em CRLF e reprova em qualquer checkout. É o #100 aplicado ao próprio harness.

**117. Toda função nova do subsistema nasce aberta, e a guarda agora é do subsistema inteiro.** O Supabase cria
função com `search_path` mutável e EXECUTE para PUBLIC, `anon` e `authenticated`. A `ob_eng_lifecycle_notifiable`
(8.0) nasceu assim porque o arquivo só fazia `grant` ao `service_role` (BUG-02). A correção segue o padrão das
irmãs: `set search_path = public, extensions, pg_temp` e `revoke all … from public, anon, authenticated`.

- **A precondição do `revoke`** é que todo chamador seja `SECURITY DEFINER` do mesmo dono. Isso foi conferido
  antes: são só `ob_eng_lifecycle_log` e `ob_eng_lifecycle_claim`.
- **O ensaio** rodou numa transação desfeita, tirando o EXECUTE até do `service_role`. As duas chamadoras
  funcionaram; `anon` levou `42501`.
- **A guarda** é a `016_ob_eng_funcoes_blindagem.test.sql`. Ela confere as 20 funções `ob_eng*`, `ob_engine_alert*`
  e `ob_alert_*`: todas com `search_path` fixo, e nenhuma executável por `anon` ou `authenticated`. A exceção
  rotulada é a função de trigger, que o Postgres não deixa chamar fora de um trigger. A suíte tem canários criados
  em `pg_temp`.
- **Ela só lê o catálogo**, então **não tem a guarda do #60** e roda com a piloto no ar. Foi por isso que nasceu
  separada da 012: um teste de regressão que não pode rodar hoje não prova nada hoje.
- **Reexecutada** depois, com a piloto pausada: a 012 deu **60/60**.

**118. Uma recusa resolvida volta ao resumo, em todo texto da skill.** O §5 das receitas dizia "aumentar a duração e
ativar em seguida", e o §4 dizia "estender a duração e reativar": o atalho que o #103 fechou no `SKILL.md`
continuava aberto no arquivo que tem os comandos (BUG-03). As duas recusas agora mandam voltar ao
`RESUMO-ATIVACAO` inteiro e pedir um "sim" próprio. Para `rotina_encerrada`, a primeira saída é **criar outra
rotina**, porque o nome de uma encerrada pode ser reusado. A asserção 42 procura "estender/aumentar … e
ativar/reativar/colocar no ar" nas **quatro** peças (SKILL, receitas, mensagens e comando), e a 42b é o canário
dela.

**119. Tabela sem cabeçalho e "um perfil só" eram o mesmo tipo de erro: a forma do texto escondendo informação.**
- O `RESUMO-ATIVACAO` tinha o cabeçalho vazio (`| | |`, WCAG 1.3.1, BUG-04). Agora é `| Item | Como vai ficar |`. A
  asserção 43 exige cabeçalho com nome em **toda** tabela da skill, inclusive dentro de citação, e a 43b é o
  canário.
- O "limite do dia" do status tinha uma variável só para N perfis (BUG-05). Agora sai uma linha por perfil de
  `saude.contas[]`, como o "Horário" do resumo (asserção 44).
- Os três bugs de texto mudam a skill publicada, e é por isso que o plugin foi para **0.4.1**.

**120. Dois portões que discordam sobre quem está ativo: o BUG-06.** Ao conferir se "estender e voltar ao
resumo" era um caminho real, apareceu um caso que não é:
- a ressurreição de alvo `exhausted` (#59) só acontece no sweep do tick, e o sweep só roda em rotina `active`;
- `ob_eng_activate` conta como alvo só `status = 'active'`.

Numa rotina **pausada** em que todos já receberam o máximo, subir o teto por pessoa devolve
`alvos_que_voltam_a_ativos = 2`, sem aviso. Ninguém volta, religar dá `sem_alvo`, e a carga não reativa ninguém.
Isso foi provado em simulação sintética numa transação desfeita.

Não gera ato público indevido. É um beco sem saída, e a família é a do #53: um predicado com dois donos. A
correção mudava a função que religa rotinas e só se valida com a 009, a 011 e a 014, que recusam rodar com a piloto
no ar. Por isso ela ficou para a rodada seguinte (#121).

**121. A regra do teto por pessoa ganhou um dono só, e a piloto foi pausada para provar isso.**

A Karime pediu para pausar a piloto e rodar tudo. A pausa foi às 05:48 UTC, com 0 reações no ar e 0 disparos a
caminho; ainda faltavam 7h para a janela de sexta abrir.

A correção é a migration `ob_eng_cap_sweep_v1_bug06`. Ela cria **`ob_eng_targets_cap_sweep`**: exaurir e devolver
pessoas à rotina, num lugar só, com o escopo escolhido por quem chama.
- **O tick** passa as rotinas `active`, com o comportamento de antes.
- **A ativação** projeta a própria rotina para contar as pessoas e, ao aplicar, roda a função depois de todas as
  recusas; recusa não escreve nada.
- **A edição** projeta com o teto novo, ainda não gravado.

Duas saídas novas ganharam tradução na skill:
- `sem_alvo` traz `alvos_no_teto`, para distinguir "ninguém carregado" de "todos já receberam o máximo". Carregar de
  novo não resolve o segundo caso, e a skill mandava carregar.
- A edição de uma rotina parada avisa `alvos_voltam_quando_religar`.

Três cuidados deste passo que valem para os próximos:
- **A migration foi recortada dos arquivos por script**, em vez de reescrita à mão (tick, ativação e edição somam
  mais de mil linhas). O md5 normalizado confirmou arquivo = banco em 19 funções.
- **Toda suíte colada no `execute_sql` foi conferida contra o arquivo** lendo o transcript da sessão: 13 de 13
  idênticas. É a resposta direta ao #110 ("o placar registrado não era o do arquivo"): agora dá para provar que era.
- **A regra ganhou uma asserção que proíbe cópia** (98 da 011): as três funções chamam a mesma, e nenhuma guarda a
  regra de devolver pessoas à rotina escrita por conta própria.

### Placar em 2026-09-11, depois do bugfix (piloto pausada às 05:48 UTC)

| Suíte | Placar | Observação |
|---|---|---|
| `001_ob_eng_schema.test.sql` | **68/68** | |
| `004_005_executor.test.sql` | **61/61** | |
| `006_007_scan_posts.test.sql` | **36/36** | |
| `008_load_targets.test.sql` | **72/72** | mexe e devolve 2 colunas de `li_senders` reais |
| `009_ob_eng_tick.test.sql` | **77/77** | toma o lock do tick; fase 2 agora pela função comum |
| `010_ob_eng_reserve_react.test.sql` | **12/12** | toma o lock do tick |
| `011_ob_eng_ops.test.sql` | **98/98** | +5 (94–98, BUG-06) |
| `012_ob_eng_alerts.test.sql` | **60/60** | a pendência do BUG-02 |
| `013_skill_engajamento.test.sql` | **31/31** | |
| `014_e2e_engajamento.test.sql` | **45/45** | toma o lock do tick; rodada sozinha |
| `015_roteiro_dados_reais.test.sql` | **16/16** | |
| `016_ob_eng_funcoes_blindagem.test.sql` | **10/10** | **nova**; já cobre a `ob_eng_targets_cap_sweep` |
| `013_skill_engajamento.unit.test.mjs` | **55/55** | +6 (41, 42, 42b, 43, 43b, 44), checkout CRLF, sem hook |
| `ob-eng-scan-posts.unit.test.mjs` | **60/60** | |
| `ob-engine-alert.unit.test.mjs` | **32/32** | |
| arquivo = banco (#111) | **19/19** | as 18 de antes + `ob_eng_targets_cap_sweep` |

Sem resíduo, conferido de fora das transações:
- as mesmas 3 rotinas reais, todas `paused`;
- 1 linha no ledger, 0 `undone`;
- nenhuma conta, mercado, lead ou `ob_alert_log` de teste;
- o teto do Rodrigo continua em 5.

O Security Advisor não aponta nenhuma função `ob_eng*`/`ob_engine_alert*`.

**A piloto foi religada às 06:33 UTC**, a pedido da Karime.
- **Antes, uma simulação nova** (06:32) conferiu que o resumo continuava igual ao aprovado: 5 pessoas, perfil do
  Rodrigo com teto 5 e 0 reações usadas no dia, 1 curtida por pessoa, filtro ligado, alcance 5, fim em 14/09 04:35 UTC.
  Não havia nenhum aviso e nenhuma conta fora.
- **O embed de ativação chegou ao Discord** às 06:33:28.
- **A pausa não estendeu o prazo:** o `ends_at` continua em 14/09 04:35 UTC.
- **Nada saiu entre a ativação e a janela de sexta (13:00 UTC):** a piloto seguia com 0 reações.

## Trava de ano vigente (2026-09-11, depois do 1º dia da piloto)

**122. "Publicação antiga" é publicação do ano corrente, e o corte tem um dono só.**

No primeiro dia útil a piloto curtiu dois posts antigos: o da Anila, de março, e o da Ali, de junho. O único post da
Esther era de 2024 e só não foi curtido porque o filtro de IA o reprovou. A Karime decidiu que "post antigo" é o do
**ano vigente**. A regra passou a ser:
- **O que vale:** só é elegível o post publicado a partir de 1º de janeiro do ano corrente, no fuso da **conta** que
  reage. É a mesma escolha do #54 para a janela e o teto do dia.
- **Sem data não passa**, porque não dá para provar o ano.
- **"Publicações antigas" (`backfill_recent`) continua existindo**, mas só dentro do ano. O backfill não desce para
  o ano anterior: quem só publicou em anos passados fica com `err:sem post elegivel` até postar algo novo.

Um dono, dois consumidores (a lição do #53):
- **`ob_eng_post_min_posted_at(conta)`** devolve o corte. `security definer`, `search_path` fixo, EXECUTE só para o
  `service_role`, com fallback `America/New_York` igual ao do tick.
- **A edge `ob-eng-scan-posts` v6** pede o corte **antes** de qualquer chamada à Unipile. Post de ano anterior não vira
  candidato e não gasta triagem, e a resposta passa a trazer `skipped.before_year` e `min_posted_at`. **Falha
  fechada:** sem o corte, ou com um corte ilegível, a varredura não roda (500, destrava com retry). Um soluço do
  PostgREST não pode virar "sem trava".
- **O lote de reação do `ob_eng_tick`** aplica o mesmo corte. É isso que cobre a virada do ano (candidato de
  dezembro que ainda não saiu em 31/12) e o candidato gravado antes de a trava existir.

A migration `ob_eng_ano_vigente_v1` foi recortada do `009_ob_eng_tick.sql` por script. A piloto foi pausada às
17:10 UTC para aplicar a trava e rodar as suítes que recusam rotina `active`.

Três achados deste passo:
- **A edge publicada não era o arquivo.** Um diff mecânico (a v5 lida do `get_edge_function` contra o `git HEAD`)
  mostrou dois blocos de **comentário** que só existiam em produção: o do `unlock` (409/502 e as guardas antes do
  corpo) e a menção ao contrato #32. Publicar o arquivo como estava teria apagado esses comentários. Eles foram
  levados para o arquivo antes da v6, e depois do deploy a v6 publicada foi conferida igual ao arquivo, byte a byte.
  É a família do #110, agora do lado da edge.
- **Prova de reversão.** Com o corte sabotado para "sem corte" só dentro da transação, depois de os candidatos
  estarem montados, a 80 e a 82 do bloco 18 da 009 reprovaram: o post de ano anterior entrou no lote e saíram 2
  reações. A sabotagem voltou atrás no `raise`, e o md5 da função em produção foi reconferido depois. A prova usou
  o bloco 18 com setup mínimo, não o arquivo inteiro. Na edge, três mutantes (filtro removido, handler sem passar
  o corte, corte nulo aceito) reprovaram a suíte unitária.
- **A 015 ficou bloqueada por dado, não por código.** Às 16:45 UTC o time desativou as duas contas BR (Juliana Maruo
  e Daniel Schnaider). A suíte recusa no SETUP, como foi desenhada para fazer. Para voltar a rodar, troque a
  constante por uma conta BR ativa; o critério continua o mesmo.

Limite conhecido: fixtures com `now() - N horas` (009, 010, 014) passam a reprovar nas primeiras horas de 1º de
janeiro, porque o post "de ontem" vira do ano anterior. Falha alta, não verde falso. A suíte unitária da edge usa um
corte fixo de propósito e não sofre disso.

### Placar em 2026-09-11, trava de ano vigente (piloto pausada às 17:10 UTC)

| Suíte | Placar | Observação |
|---|---|---|
| `009_ob_eng_tick.test.sql` | **83/83** | +6 (bloco 18: 78–83) |
| `010_ob_eng_reserve_react.test.sql` | **12/12** | |
| `011_ob_eng_ops.test.sql` | **98/98** | |
| `012_ob_eng_alerts.test.sql` | **60/60** | |
| `013_skill_engajamento.test.sql` | **31/31** | |
| `014_e2e_engajamento.test.sql` | **45/45** | |
| `015_roteiro_dados_reais.test.sql` | **bloqueada** | sem conta BR ativa desde 16:45 UTC |
| `016_ob_eng_funcoes_blindagem.test.sql` | **10/10** | já cobre a `ob_eng_post_min_posted_at` |
| `ob-eng-scan-posts.unit.test.mjs` | **67/67** | +7 (v6) |
| `013_skill_engajamento.unit.test.mjs` | **56/56** | +1 (39i) |
| arquivo = banco (#111) | **20/20** | + `ob_eng_post_min_posted_at` |
| edge publicada = arquivo | **v6, 890 linhas** | diff mecânico pelo transcript |

As suítes 001–008 não foram reexecutadas: nenhuma chama o tick nem a função nova. O Security Advisor não aponta
nenhuma função do subsistema. O texto enviado ao banco foi conferido contra os arquivos pelo transcript.

**A piloto foi religada às 17:53 UTC**, a pedido da Karime. Antes, uma simulação nova (17:53) confirmou o mesmo resumo:
- 3 pessoas (Esther, Adam, Kristen);
- perfil do Rodrigo com teto 5 e 2 reações já reservadas no dia;
- alcance 3, sem avisos e sem alerta `eng_*`;
- fim em 14/09 04:35 UTC.

Na prática nada sai antes do fim: a janela da conta é seg–sex, e a piloto encerra antes da de segunda.

---

## Contratos acrescentados pela tarefa 1.0 de `prd-comentarios-linkedin` (prova de premissa, 2026-09-15)

A feature seguinte (visitar, curtir e comentar como passos da cadência) só podia ser construída se a instância dedicada
tivesse o que o #15 mostrou faltar para o desfazer. A prova rodou numa edge de sonda temporária contra a instância real,
nos dois sentidos entre as contas da Karime e do Rodrigo. A evidência completa, com HTTP, ids, horários e a lista de atos
públicos, está em `tasks/prd-comentarios-linkedin/1_task.md`.

**123. Nesta instância, comentar, listar comentários, listar respostas e visitar com notificação existem, e os ids se
casam.** Diferente do #15, aqui a documentação bateu com a instância.
- **Comentar.** `POST /api/v1/posts/{social_id}/comments` (multipart) devolve `201 {object:"CommentSent", comment_id}`.
  O `comment_id` é o mesmo `id` do item em `GET …/comments`.
- **Autor.** `author_details.id` é o `provider_id` (`ACo…`) de quem comentou, igual ao `li_senders.provider_id`. É essa
  igualdade que a pré-conferência, o `reconcile` e a `watch` usam. Como foi provada:
  - cada conta leu o próprio comentário;
  - no caso da `watch`, a resposta da Karime, lida pela conta do Rodrigo, veio com o id dela;
  - o id do Rodrigo, lido pela conta da Karime, veio igual no `author.id` dos posts e na visita. Não use `author_details.network_distance`: veio `DISTANCE_3` até para
  primeiro grau.
- **Respostas.** `GET …/comments?comment_id=` lista as respostas com `thread_id` igual ao id do pai. A resposta de outra
  pessoa apareceu na **primeira consulta, até 89 s** depois de escrita, e o `reply_counter` do pai subiu para 1. Sem
  resposta, vem `items=[]` e `total_items=null`.
- **Visita.** `GET /users/{public_identifier}?notify=true` devolve `provider_id` e `network_distance`, e a visita
  apareceu em "Quem viu seu perfil" de quem foi visitado.

**124. O `social_id` não é só `urn:li:activity:`.** Os quatro posts autorais da Karime no formato novo (os dois de 2026 e
outros dois antigos) e alguns reposts vêm como `urn:li:ugcPost:…`. Que isso venha de post com mídia é hipótese: a sonda
não capturou `attachments`.
- **O `id` pode diferir.** Nos `ugcPost` autorais, o `id` do post (`7429868624682651648`) é diferente do número do
  `social_id` (`7429868623978020864`), e a URL de compartilhamento mostra o `id` (`activity-7429868624682651648`). Nos
  reposts `ugcPost`, coincidiu.
- **Consequência.** Derivar o `social_id` do `id` ou da URL dá o post errado. O #13 continua valendo, e fica mais forte:
  use sempre o `social_id` da resposta.
- **O que aceita `ugcPost`.** `GET /posts/{urn:li:ugcPost:…}`, a listagem de comentários e o POST de comentário
  responderam `200`/`201`. A CHECK `like 'urn:li:%'` já aceita os dois formatos; um validador que exija `activity` recusa
  post legítimo.

**125. O 422 se classifica pelo `type`, nunca só pelo status.** Comentar num post inexistente devolve
`422 {type:"errors/invalid_post", title:"Post cannot be found"}`. A spec tratava "422" como limite e mandava adiar, o que
deixaria o passo adiando para sempre sobre um post que não existe.

| Resposta | Significa | O que fazer |
|---|---|---|
| `422 errors/invalid_post` | o post não existe ou não é acessível | falha do post: tenta o próximo |
| `404 errors/resource_not_found` (listar ou ler post) | recurso ausente | falha do post |
| `422 errors/invalid_recipient` (`title` "Recipient cannot be reached") | o **perfil do lead** não é alcançável: id inválido ou perfil bloqueado (visto na visita em 11/12 e 15/12/2026) | falha do **lead**, nunca da conta (#188) |
| `404 {message:"Cannot GET …"}`, **sem** `type` | a rota não existe (armadilha do #15) | erro de configuração, grita |

A classificação por post fica numa função própria, fora do `classifyLiError`, para a equivalência com a `unipile-push`
continuar valendo. O `type` do 422 de limite **nunca foi observado**. Quando o 422 de limite aparecer pela primeira
vez, o `type` dele vira contrato.

> **Decidido em 2026-09-16** (decisões 4 e 5 de `tasks/prd-comentarios-linkedin/tasks.md`): o 422 de `type`
> desconhecido é tratado como "conta recusou" — volta para a fila, trava a ação na conta até a virada do dia, abre
> alerta na **primeira** ocorrência e tenta o mesmo post no máximo 2 vezes. A vaga do comentário segue ocupada. A
> classificação completa entre "falhou" e "adia" também está lá; ela é implementada na 4.0 e vira contrato ali.

**126. Não dependa da ordem da Unipile; `parsed_datetime` é confiável.**
- **Posts.** Entre os autorais, as duas listagens vieram em ordem decrescente de `parsed_datetime`. A única inversão vista
  é um repost: nele, `parsed_datetime` é o relógio do post original, e o item traz também `repost_parsed_datetime`, que
  a sonda não capturou. A edge ordena por `parsed_datetime` mesmo assim.
- **Comentários.** O mais antigo veio primeiro com `sort_by=MOST_RECENT` (post da Febraban Tech) e sem `sort_by` (post da
  Karime), com 2 comentários em cada. Quem procura o nosso comentário varre todos os itens de todas as páginas. Se não
  der para ler até `cursor` nulo, a busca **não está provada** e não autoriza publicar.
- **Datas.** `parsed_datetime` é o relógio embutido no id, exato ao milissegundo. No post, `date` é relativo ("2w"); no
  comentário, é ISO.
- **`user_reacted`.** A chave falta no `GET` de um post que a conta não reagiu; ausente conta como vazio.

**Atos públicos que a prova deixou:** duas visitas notificadas, dois comentários (um de cada conta, nos posts
`urn:li:activity:7498558229036331009` e `urn:li:ugcPost:7429868623978020864`) e uma resposta manual da Karime. A lista,
com ids e URLs, está no `1_task.md`. A visita e o comentário do teste inverso saíram pela conta do Rodrigo, que está viva,
com autorização dele. Foi desvio decidido pela Karime.

---

## Contratos acrescentados pela tarefa 2.0 de `prd-comentarios-linkedin` (esquema base, 2026-09-16)

Migrations `017`–`019` (mais `ob_li_campaign_key_guard_espelho_do_snapshot`, só comentários). Tudo **inerte**: nenhuma
peça nova é chamada pelo motor, e `ob_tick(true, 50, false)` deu contadores idênticos antes e depois.

**127. O teto limita o VOLUME; o espaçamento limita o RITMO — e eles são por ação.** Decidido com a Karime em
2026-09-16, antes da migration, porque a spec fixava o adiamento de `spacing` (+3 a 8 min) mas não o intervalo mínimo
entre duas reservas da mesma ação na mesma conta.

| Ação | Teto diário (`li_senders`) | Espaçamento mínimo |
|---|---|---|
| visita | `daily_visit_cap` = 30 | **3 min** |
| curtida | `daily_step_like_cap` = 15 | **5 min** |
| comentário | `daily_comment_cap` = 8 | **15 min** |

- **Por que não um valor só.** O teto sozinho não impede a conta de fazer os 8 comentários do dia em 24 minutos, que é
  exatamente o padrão que o LinkedIn pune. O comentário é o ato mais arriscado (público, permanente, assinado por uma
  pessoa), então leva o gap mais largo: com 15 min, os 8 do dia levam no mínimo 1h45.
- **`ob_li_reserve_engagement(conta, ação)` devolve `ok | cap | spacing | inactive | not_found`, e nada mais.** Ação
  inválida levanta exceção — é bug de quem chama, não estado da conta. O passo trata os dois "não" de formas
  diferentes: `cap` adia para a janela seguinte, `spacing` adia poucos minutos.
- **Teto ZERO é a parada de emergência por conta** e sai como `cap`, nunca como `spacing`. Zerar `daily_comment_cap`
  para de comentar por aquela conta em todas as campanhas, sem pausar campanha nenhuma.
- **A reserva não volta** (#67): disparo que falhou consumiu cota do dia, de propósito. O contador zera sozinho na
  virada do dia no fuso **da conta** (#54), e a guarda é `greatest(ledger de hoje, reservas de hoje)` — só ela não
  subestima linha escrita por fora da reserva.
- **Nada do v1 muda.** `daily_react_cap` (80), `react_reserved_*`, `daily_invite_cap`, `daily_message_cap`,
  `weekly_invite_cap`, `action_tokens` e `read_tokens` ficam como estão. Mas o LinkedIn **soma** as curtidas:
  80 + 15 = 95/dia, abaixo do limite prático de ~100 do #43. Subir qualquer um dos dois consome essa margem.

**128. A trava de idioma do RF-38 tem duas camadas, e nenhuma sozinha basta.** O trigger
`trg_ob_campaigns_li_engagement_key` só deixa **ligar** `ob_campaigns.li_engagement_steps` em campanha `paused`, sem
matrícula e com `content.language` em todo passo `linkedin_comment_post`. Desligar passa livre — prender a saída seria
prender quem está tentando parar.
- **O limite, explicitado:** a conferência do idioma vale **no instante em que a chave é ligada**. Ligar a chave numa
  campanha pausada antes de a sequência existir passa (não há passo de comentário), e um passo sem idioma criado
  **depois** não volta a passar pelo trigger. Quem fecha esse caso é a guarda de execução da 5.0, que pula o passo com
  `li_engage:sem_idioma`. Um comentário irreversível só sai numa língua que alguém escolheu.
- **O trigger escuta SÓ a coluna da chave**, não `status`. Incluir `status` poria uma função nova no caminho de escrita
  de toda mudança de status de toda campanha — inclusive do `UPDATE ob_campaigns SET status='paused'`, que é a parada
  de emergência do motor. Com a chave já ligada o guard passa direto de qualquer jeito.
- **⚠️ Desligar é porta de mão única depois que os leads entram.** Desligar passa sempre, mas RELIGAR passa pela guarda
  de matrícula — e uma campanha que já carregou leads nunca mais consegue ligar a chave. Some-se a isso o aviso da
  spec (desligar numa campanha no ar **não para** os passos: pula cada um e avança a matrícula) e a conclusão é que
  **desligar a chave nunca é a ferramenta de parada**. Para parar: pause a campanha, ou zere o teto da conta.

**129. A vaga do comentário queima na primeira tentativa, e são os CHECKs que a sustentam.** As quatro vagas do ledger
são **índices únicos PARCIAIS** (procure em `pg_indexes`, não em `pg_constraint`):

| Vaga | Chave | Estados que ocupam |
|---|---|---|
| visita | `(enrollment_id, step_id)` | `queued`, `in_flight`, `done` |
| curtida | `(unipile_account_id, post_id)` | `queued`, `in_flight`, `done` |
| **comentário** | `(unipile_account_id, post_id)` | `queued`, `in_flight`, `done`, **`uncertain`**, **`failed`** |
| preparo | `(enrollment_id, step_id)` | `ready`, `skipped` |

- **A curtida LIBERA em `failed`; o comentário NÃO.** Curtir de novo é barato e reversível no provedor; comentar de
  novo é o único erro irreversível que existe aqui.
- **⚠️ Um índice único parcial só vale enquanto ninguém puder editar o predicado dele.** `action`,
  `unipile_account_id` e `post_id` estão nos predicados acima, e a primeira versão de `ob_li_record_engagement`
  deixava o patch trocar os três: um comentário `queued` em (conta, post) que virasse `like` **saía do índice sem
  ninguém apagar nada**, e um segundo comentário no mesmo post entrava. O review da 2.0 achou isso (C1) e a correção é
  a regra de imutabilidade: `action`, campanha, matrícula, passo e lead nunca mudam depois de criada a linha; conta e
  publicação só podem ser **definidas a partir de `null`** (o que a reserva faz no `ready` → `queued`), nunca trocadas.
  Reenviar o mesmo valor passa — imutável não é ilegível.
- **Para COMENTÁRIO, `discarded` e `skipped` só valem ANTES da reserva.** Depois de `queued` o POST pode ter saído (o
  pg_net drena depois), e os dois estados estão **fora** da vaga: descartar ali liberaria (conta, post) justamente no
  caso em que ninguém sabe se o primeiro comentário saiu. Quem não sabe termina em `uncertain`. Visita e curtida podem
  ser descartadas a qualquer momento.
- **`uncertain` só existe para comentário.** Visita e curtida se repetem sem dano, e o evento gravado seria
  `li_comment_uncertain` — uma visita incerta abriria o alerta de comentário da 8.0.
- **Os CHECKs `acted_account` e `acted_post` vão além da spec de propósito**, e são a parte load-bearing: no Postgres
  `NULL` nunca colide com `NULL`, então uma linha `queued` de comentário sem conta ou sem `post_id` escaparia da vaga
  em silêncio — e o RF-27 cairia justamente no caso em que o código esqueceu de preencher. Quem já passou do ponto da
  reserva é obrigado a ter os campos de que a vaga depende. A visita é a exceção rotulada (não tem post).
- **`ob_li_record_engagement` é o único escritor** (#16), inclusive na criação da linha. Transição repetida é **no-op**;
  `done` **nunca é rebaixado** — e isso é no-op, não exceção, porque é corrida real entre o `reconcile` achando o
  comentário e o tratador do timeout reportando `failed`. Chave desconhecida no patch **levanta erro** em vez de ser
  ignorada: `jsonb_populate_record` descartaria um `comment_txt` digitado errado em silêncio, e o resultado seria
  comentário publicado com o ledger sem o texto.

**130. Nenhum leitor de `ob_activities` conta os eventos novos como envio nem como resposta.** Inventário conferido no
banco em 2026-09-16 e virado em teste (suíte `019`, asserções 42–44). Os cinco eventos são `li_profile_visited`,
`li_post_liked`, `li_post_commented`, `li_comment_uncertain` e `li_engage_failed`, gravados na mesma transação do
ledger. Não houve mudança de constraint: em `ob_activities` só existe CHECK em `channel`.

| Leitor | Como filtra | Conta os novos? |
|---|---|---|
| `ob_campaign_health` | lista explícita em `last_dispatch_at` | **não** — e essa é a exceção prevista, que a **5.0 muda de propósito** para cadência só de engajamento não ser acusada de campanha parada |
| `ob_campaign_funnel` | listas explícitas de `email_*`/`li_message_replied` | não |
| `ob_eng_lead_suppression`, `ob_eng_load_targets` | `enrollment_stopped_*`, `reply_received_no_stop` | não |
| `ob_block_scan_enrollments` | `email_sent`, `li_invite_sent`, `li_message_sent`, `li_inmail_sent` | não |
| `ob_sync_offer_status` | `li_invite_sent`, `li_message_sent` | não |
| `ob_lead_history_v` | mostra **todo** evento | mostra como histórico, sem classificar — é o comportamento desejado |

*(Desde a 3.0 a `ob_eng_lead_suppression` lê `ob_activities` só para "já respondeu"; o opt-out ela tira da
`ob_lead_opt_out`, que filtra `enrollment_stopped_unsubscribe`/`complaint` — também fora dos eventos novos. A asserção
44 da `019` foi reexecutada depois do patch: 50/50.)*

*(Desde a 4.0 existe um sexto evento, `li_engage_deferred` (adiamento por erro de conta, #137). Nenhum leitor o
conta como envio nem como resposta: asserções 23–25 da `024`, e a 25 prova que nenhum leitor filtra `event_type` por
padrão, então um `li_*` novo não entra em contagem por acaso.)*

---

## Contratos acrescentados pela tarefa 3.0 de `prd-comentarios-linkedin` (opt-out com dono único, 2026-09-16)

Migrations `ob_lead_opt_out_v1` (`021`) e `ob_eng_lead_suppression_opt_out_v1` (`022`). A segunda mexe na supressão da
**rotina do v1, que está no ar**, e foi aplicada numa janela de manutenção com as duas rotinas pausadas.

**131. "Pediu para parar" tem um dono: `ob_lead_opt_out(uuid[])`.** Devolve, dos leads recebidos, os que pediram para
parar por **qualquer** uma das quatro fontes do #35, sem mais nem menos:

| Fonte | Predicado |
|---|---|
| booleanos de `ob_leads` | `do_not_contact or unsubscribed` (os dois são `NOT NULL`) |
| matrícula | `ob_enrollments.status in ('unsubscribed','do_not_contact')` |
| evento | `ob_activities.event_type in ('enrollment_stopped_unsubscribe','enrollment_stopped_complaint')` |
| lista do motor | `ob_suppression` com `type='email'`, `reason in ('unsubscribe','complaint','manual')`, contra `nullif(lower(btrim(email)),'')` |

- **Não tem prioridade de motivo, e é por isso que existe.** Na `ob_eng_lead_suppression` o bloqueio vence o opt-out
  (#41), e bloqueio não barra passo da cadência (RF-32). Pelo motivo único, o opt-out de um lead de empresa bloqueada
  some. **Não é hipótese:** em 2026-09-16, dos 34 leads com opt-out no banco, 1 aparecia só como `empresa_bloqueada`.
  O passo de engajamento (5.0) usa o dono, nunca o motivo.
- **Dois consumidores, uma função:** a `ob_eng_lead_suppression` (rotina) e o `ob_li_engage_step` (passo). Os dois
  nunca discordam sobre quem pediu para parar.
- **A carga (`ob_eng_load_targets`, 008) continua com a cópia inline, de propósito (#53).** O que a guarda é a asserção
  28 da `021` (dono × carga no mesmo lote, contagem esperada 12) e a 77 da `009` (carga × supressão de runtime). A 06
  da `022` fixa o inventário: o predicado de quatro fontes mora **exatamente** em `ob_lead_opt_out` e
  `ob_eng_load_targets`.
- **"Sem mais nem menos" é contrato, não descuido.** `ob_suppression` aceita `type` `domain` e `linkedin_url`, e nenhum
  dos dois é fonte hoje. As asserções 16 e 17 da `021` provam que ninguém acrescentou fonte por LinkedIn ou domínio; a
  **33** prova o filtro `type='email'` com uma linha `domain` cujo valor **é** o e-mail do lead (um mutante sem o filtro
  caiu para 29/33). Em 2026-09-16 só existiam linhas `email`. Alargar as fontes é decisão que muda **os dois lados** do
  par simétrico no mesmo passo — a lição do #35.
- **Duas propriedades de que o `ob_eng_tick` depende, e que o banco não registra:**
  - **uma linha por lead** — o tick cria índice único sobre o retorno da supressão, que faz `left join` no dono.
    Duplicata aborta o tick. Guarda: asserções 22 e 26 da `021`; nunca troque o `union` por `union all`;
  - **este nome e esta assinatura** — corpo `language sql` entre `$…$` não grava dependência em `pg_depend`. Um `drop`
    ou `rename` do dono passa sem erro, e o tick seguinte aborta (falha fechado, mas o motor de engajamento inteiro
    para). Renomear ou dropar exige mexer nos consumidores no mesmo passo. `begin atomic` gravaria a dependência, mas
    deixaria o `prosrc` vazio e quebraria o #111.
- `stable`, `security definer`, `search_path = public, pg_temp`, `setof uuid`, EXECUTE só para `service_role` (#117). A
  `020` passou a cobri-la pelo **nome**, com qualquer sobrecarga futura (asserção 11), porque o prefixo `ob_li_*` não a
  pega.

**132. Patch em função que rotina no ar usa: o arquivo é a migration, com guarda e prova dentro.** O `022` tem três
partes, e é o molde para o `ob_tick` (5.0) e o detector de alertas (8.0):
1. **Guarda** — recusa aplicar se o md5 normalizado do corpo vivo não for o de onde o patch foi derivado
   (`679718446b7b…`) nem o corpo novo. Um patch sobre corpo que mudou por fora apagaria a mudança em silêncio (#84).
   **Recusa também se os atributos vivos** (`security definer`, volatilidade, `search_path`, retorno, argumentos) não
   forem os do arquivo: o `create or replace` regrava todos, e um `alter function` feito por fora sumiria do mesmo jeito.
2. **O corpo novo inteiro**, com comentário e grants — é o que o `drift.py` do #111 lê, então o snapshot novo passa a ser
   a referência sem editar o `009` (que ganhou só uma nota de "superado").
3. **Prova, no fim, depois dos grants** — confere no banco o md5 do corpo, o md5 do **recorte fora do predicado
   trocado** (`656c58f6…`), os atributos e os grants (#117). Falhou, a migration inteira volta atrás.

*(A conferência de atributos e de grants veio do review da 3.0 (m2). O texto aplicado como
`ob_eng_lead_suppression_opt_out_v1` conferia só o corpo; o arquivo `022` tem a versão completa, e as duas partes novas
foram rodadas contra o banco no mesmo dia: passaram, e dois canários numa transação desfeita — `alter function … set
search_path` e um `grant` a `authenticated` — foram recusados. Um detalhe que só a sonda pegou: em `format('%s', bool)`
o booleano sai `t`, não `true`.)*

A equivalência de **resultado** não se prova com hash de antes e depois (dado real pode mudar no meio). A `022` cria em
`pg_temp` uma **cópia congelada do corpo de antes**, prova pelo md5 que ela é o corpo que estava vivo, e compara com o
corpo novo **linha a linha** (`except all` nos dois sentidos) **num statement só**, portanto no mesmo snapshot: lote
sintético com toda combinação de motivo, os 744 leads das rotinas (somados ao lote, para nunca comparar vazio com
vazio) e **todos os 25.483 leads reais**. Um canário (mutante que troca `opt_out` por `ja_respondeu`) prova que o
comparador acusa diferença. Rodar a migration e a suíte **juntas numa transação desfeita antes da janela** foi o
ensaio: a janela só executou o que já tinha passado.

**133. Janela de manutenção de rotina viva: o roteiro que funcionou.** Usado em 2026-09-16, e é o que a 8.0 repete.
- **O "resumo de antes" tem de ser capturado por consulta antes de pausar.** `ob_eng_activate(id, true)` numa rotina
  `active` devolve `ja_estava` **sem** o resumo, então não serve de linha de base. Capture pessoas por status, contas
  com teto, reação, duração, `starts_at`/`ends_at`, triagem e tetos por pessoa.
- **Pausar pelo gesto normal** (`ob_eng_stop(id, false, 'pausar')`, com simulação antes). Confira
  `disparos_possivelmente_em_voo = 0`, `net.http_request_queue` vazia para `unipile-push`/`ob-eng-scan-posts` e
  nenhum alvo travado nos últimos 15 min (#69) **antes** da primeira suíte.
- **As suítes do checkout Windows estão em CRLF; o md5 de referência é o da versão LF** (a do git). O texto colado no
  `execute_sql` sai em LF.
- **Religar com simulação comparada campo a campo** com a captura, e só então aplicar. Religar não muda `starts_at`,
  então o prazo não estende.
- **Registrar pausa e retorno.** Conferir depois: nenhuma linha do registro das rotinas com `reacted_at`/`updated_at`
  dentro da janela, e os quatro avisos (pausa e ativação) com `posted_at`.

## Rodar os testes da 3.0 de `prd-comentarios-linkedin`

Janela de 2026-09-16: rotinas **pausadas às 12:46:19 UTC e religadas às 13:05:12 UTC**, com autorização da Karime,
dentro da janela comercial das contas por decisão dela. Nenhuma reação saiu na janela; 163 reações no ar antes e depois.

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `021_ob_lead_opt_out.test.sql` | **33/33** | `1a3a3fae…` | nova; +1 do review (33). Na janela, 32/32 com `cd69e968…`. Mutante sem `type='email'`: 29/33 |
| `022_ob_eng_lead_suppression_opt_out.test.sql` | **14/14** | `b72743fd…` | nova; comparador num statement só e a 12 só com leads reais (review). Na janela, 14/14 com `16fc3e2b…` |
| `020_ob_li_funcoes_blindagem.test.sql` | **11/11** | `1f8d6a4d…` | +1 (asserção 11); escopo do dono por nome (review). Na janela, 11/11 com `818f9e25…` |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | `95359a92…` | reexecutada: a 44 chama a supressão |
| `008_load_targets.test.sql` | **72/72** | `3477d021…` | |
| `009_ob_eng_tick.test.sql` | **83/83** | `a37d33e2…` | inclui a 77 (carga × runtime) |
| `010_ob_eng_reserve_react.test.sql` | **12/12** | `44b16227…` | |
| `011_ob_eng_ops.test.sql` | **98/98** | `428e29c1…` | |
| `012_ob_eng_alerts.test.sql` | **60/60** | `081741a4…` | |
| `013_skill_engajamento.test.sql` | **31/31** | `398b79fa…` | |
| `014_e2e_engajamento.test.sql` | **45/45** | `94310c69…` | |
| `015_roteiro_dados_reais.test.sql` | **não executável** | — | não rodada: a guarda de SETUP (linhas 50–51) exige a conta BR da Juliana ativa, e a pré-condição foi conferida por consulta — as 3 contas `br` inativas em 2026-09-16 |
| `016_ob_eng_funcoes_blindagem.test.sql` | **10/10** | `05334d31…` | |

Arquivo = banco (#111), pelo `drift.py`: `ob_eng_lead_suppression` `b9fc8491…` (`022`), `ob_lead_opt_out` `6364d204…`
(`021`), `ob_eng_tick` e `ob_eng_load_targets` inalterados. Sem resíduo sintético. O Security Advisor não aponta nenhuma
função `ob_eng*`, `ob_li_*` nem `ob_lead_opt_out`.

---

## Contratos acrescentados pela tarefa 4.0 de `prd-comentarios-linkedin` (edge `ob-li-engage`, 2026-09-16)

Migrations `ob_li_engage_adiamento_v1` + `_v1_carimbos` (`024`), `ob_li_eng_comment_prompts_v1` + `_v2` (`023`) e,
do review, `ob_li_screenings_family_class_v1` (`025`). Depois da entrega, com as decisões da Karime (decisões 7 a 9 de
`tasks.md`): `ob_li_eng_comment_prompts_v3`, `_v4`, `_v5` e `_v5b` (`023`). Edge **`ob-li-engage` v4** publicada e
**inerte**: só a 5.0 (`ob_li_engage_step`) vai chamá-la, e a chave segue `false` em toda campanha. A `unipile-push`
(v31) e a `ob-eng-scan-posts` (v7) não foram republicadas.

**134. A edge: contrato de chamada e o que cada resposta quer dizer.** `POST` com `x-li-secret` (`verify_jwt=false`,
falha fechada). Corpo `{action:"prepare", enrollment_id, step_id}` ou `{action:"visit"|"like"|"comment"|"reconcile",
engagement_id}`. **Nenhuma conta, perfil ou post vem do corpo**: tudo é lido do banco.

| Resposta | Quando | Quem chama faz |
|---|---|---|
| `405` / `403` / `401` | método, `LI_PUSH_SECRET` ausente na edge, segredo errado | nada: é configuração |
| `500` sem corpo de chamada | `UNIPILE_API_KEY` ou `UNIPILE_DSN` ausente | configuração |
| `400` `acao_invalida` / `prepare_exige_enrollment_id_e_step_id` / `exige_engagement_id` | corpo inválido | bug de quem chama |
| `404` / `409` | linha, matrícula ou passo inexistente; linha de outra ação; passo fora da sequência | bug de quem chama |
| `200` com `noop` | reconferência falhou (`campanha_nao_ativa`, `chave_desligada`, `matricula_inativa`, `matricula_sem_conta`, `conta_diferente_da_matricula`, `conta_inexistente`, `conta_inativa`), linha fora de `queued` (`linha_<status>`), reivindicação perdida (`nao_reivindicada`), `passo_ja_preparado`, `barreira_indisponivel`, `orcamento_de_tempo`, `busca_nao_provada`, leitura do preparo indisponível | nada foi gravado no provedor; o passo tenta de novo depois |
| `200` com `status` | transição gravada no ledger | segue a máquina de estados |
| `502` com `error` | **grita**: `unipile_auth` (401/403 crus), `rota_inexistente` (404 sem `type`, #15), `conta_sem_provider_id`, também no `reconcile` | alerta de configuração; na execução a linha já foi adiada |
| `500` depois de validar o corpo | erro inesperado. Antes de o provedor ser chamado, a linha volta para a fila; depois, o comentário vira `uncertain`, e visita e curtida ficam em `in_flight` (a 5.0 recoloca depois de 15 min) | ver log |

- **`chamadas_externas: {unipile, llm}` vem em toda resposta depois da validação do corpo** (as de gate, método e 400
  não levam). É o que a integração HTTP usa para provar "sem chamada ao provedor", e é o primeiro campo a olhar num
  no-op.
- **Ordem na execução (#69):** carrega a linha → exige `queued` → carrega o contexto → **reconfere antes de
  reivindicar** → `queued → in_flight` pelo escritor (a segunda entrega recebe no-op) → age. No **comentário** há uma
  segunda reconferência **colada no POST** (a pré-conferência pode levar até 100 s): barrada ali, a linha volta para a
  fila com `li_engage:reconferencia_antes_do_post:<motivo>` e nada sai.
- **O preparo nunca escreve ledger por falha de LEITURA** (perfil, posts, LLM): devolve no-op e a 5.0 dispara de novo.
  Só pula o passo com motivo (`skipped`) o que é propriedade do lead ou do passo: `li_engage:sem_idioma`,
  `li_engage:reacao_invalida`, `li_engage:perfil_nao_encontrado`, `li_engage:sem_publicacao`,
  `li_engage:sem_post_elegivel`. Descarte por post (`discarded`) leva família e motivo: `li_engage:triagem_curtida`,
  `li_engage:triagem_comentario_dura`, `li_engage:triagem_comentario:<duro|leve|sem_confianca|idioma_nao_identificado>`,
  `li_engage:validacao:<regra>`, `li_engage:juiz`.
- **Até 3 posts tentados por passo**, contando `discarded`/`failed` de chamadas anteriores, com orçamento de 110 s.
  Saem de graça, antes da IA: repost, outro autor, sem texto, ano anterior, e na ação os posts que a **conta** já usou
  (ledger em qualquer campanha e, na curtida, `ob_eng_actions` `reacted` da rotina); no comentário, também sem
  permissão, mais de 60 dias e **mais de 500 comentários** (`comentarios_demais`, #138).

**135. Falhou × adia: a origem do erro decide a transição (decisões 4, 5 e 6 de `tasks.md`).**

| Origem | Exemplos | Transição | Conta no alerta da 8.0? |
|---|---|---|---|
| **post** | `422 errors/invalid_post`, `404 errors/resource_not_found`, post fora da data na retentativa | `failed` com `payload.noop` e família `contexto_post` (visita: `skipped` `perfil_nao_encontrado`) | não |
| **lead** (#188) | `422 errors/invalid_recipient` | visita: `skipped` `perfil_nao_encontrado` (família `nao_avaliavel`, `payload.type` diz qual); curtida/comentário: `failed` com `payload.noop=invalid_recipient` e o mesmo motivo, e o preparo seguinte pula o passo; leitura do preparo: pula o passo com `perfil_nao_encontrado`. **Sem** `adiamento`, sem trava do dia, sem grito | não |
| **conta indisponível** | `disconnected`, `credentials_expired`, `unauthorized_account`, `account_mismatch` | `requeue` + `adiamento.classe=indisponivel` → trava do dia + evento | **não** (#93) |
| **conta recusou** | 429, 401/403 (grita), 404 de rota (grita), 4xx de `type` desconhecido | `requeue` + `adiamento.classe=recusou` ou `422_desconhecido` → trava do dia + evento | **sim** |
| **incerto** | timeout, rede, 5xx, 2xx sem `comment_id` **depois do POST de comentário** | `uncertain` (só comentário) | — |
| transitório em leitura ou em visita/curtida | 5xx, rede, listagem com status ≠ 200 | `requeue` sem `adiamento` | não |
| **linha da fila sem texto publicável** (só comentário) | sem `comment_text`, sem `comment_language`, texto que o validador reprova | `failed` com família `validacao`, **sem** `noop`, e nenhuma chamada à Unipile | **sim**: é bug de quem enfileirou |

- **4xx de `type` desconhecido (decisões 5 e 6):** qualquer 4xx, não só o 422. A edge conta os eventos
  `li_engage_deferred` da linha com `classe=422_desconhecido` em `ob_activities` (um 429 anterior não conta).
  Primeira ocorrência: `requeue` + evento. Segunda no mesmo post: `failed` com `li_engage:422_desconhecido`, **sem**
  `noop`. Entre as duas, a pré-conferência roda de novo antes do POST. **O rótulo `422_desconhecido` é histórico**: o
  status real vai em `adiamento.status`, e é ele que a 8.0 deve mostrar.
- A classificação do **post** mora em `classifyPostFailure`, fora do `classifyLiError` (#125), para a cópia deste
  continuar idêntica à da `unipile-push` (a suíte Node prende a equivalência).

**136. A trava do dia é a segunda escritora de `li_sender_engagement_usage`, e nunca mexe no teto.**
`ob_li_lock_engagement_day(conta, ação)` faz `reserved_count = greatest(o que já está, teto do dia)` no dia **da conta**
(#54): a reserva seguinte devolve `cap` até a virada. **Nunca zera nem altera `daily_*_cap`** — zerar o teto é a parada
de emergência da pessoa (#127), e um erro de conta não pode se passar por ela. Devolve `ok | not_found`; ação inválida
levanta `22023`. Blindada como a família (`security definer`, `search_path` fixo, só `service_role`; asserção 12 da
`020`). **A edge nunca a chama:** quem chama é o `ob_li_record_engagement`, na mesma transação do evento.

**137. O escritor v2: `adiamento`, `reconcile_miss` e carimbos que o patch não apaga.**
- **`adiamento` é chave de topo do patch e só vale com `requeue` de linha que já existe.** Classes: `indisponivel`,
  `recusou`, `422_desconhecido`. Grava o evento **`li_engage_deferred`** (payload: `engagement_id`, `action`,
  `unipile_account_id`, `post_id`, `classe`, `conta_recusou`, `status`, `type`, `motivo`, `grita`, `corpo` ≤ 300,
  `attempts`, `trava_do_dia`) e chama a trava do dia, tudo na mesma transação. `conta_recusou` é `false` só na classe
  `indisponivel`, e é por ele que a 8.0 separa o que conta. **Não leva texto de post.** Nenhum leitor de
  `ob_activities` o conta como envio nem como resposta (asserções 23–25 da `024`; o inventário do #130 ganhou a linha).
- **`reconcile_miss`**: só comentário em `uncertain`, com patch vazio; não grava evento; soma `reconcile_buscas` e
  carimba `reconcile_primeira`/`reconcile_ultima`.
- **Carimbos preservados:** `incerto_desde`, `reconcile_buscas`, `reconcile_primeira`, `reconcile_ultima` e
  `ultimo_adiamento` **não são graváveis pelo patch** e sobrevivem à troca do `payload` e à truncagem de 2 KB. A primeira
  versão aplicada perdia `reconcile_buscas` quando um `failed` trocava o payload: o reconcile nunca chegaria às 3
  buscas. Achado pela suíte `024` (ver #141, placar com `NULL`) e corrigido em `_v1_carimbos`.
- **A guarda do arquivo `024` aceita só os dois md5 normalizados conhecidos** (`7cb4e947…` da `019` e `40659657…` desta).
  A versão aplicada aceitava qualquer corpo com `reconcile_miss` (review m8, #84); a diferença é só essa, e a guarda
  nova foi rodada contra o banco (passou com o corpo vivo).
- A `019` continua provando o contrato da 2.0 contra o escritor novo: **50/50**. O corpo v1 no arquivo `019` ganhou nota
  de "superado em parte pela 024".

**138. Antes do POST do comentário: linha revalidada, pré-conferência provada e reconferência colada no ato.**
- **A execução não confia na fila (RF-37 na última barreira):** `commentRowProblem` exige `comment_language` válido,
  `comment_text` não vazio e o texto aprovado pelo validador. Sem isso: `failed` `li_engage:sem_texto_na_linha` /
  `sem_idioma_na_linha` / `validacao:<regra>`, família `validacao`, sem `noop`, log de erro e **nenhuma chamada à
  Unipile**. Sem essa trava, `FormData.append` publicaria o texto literal `"null"` (review M1). Um CHECK no ledger foi
  considerado e ficou de fora: a única rota de ato público é esta edge, e o CHECK exigiria reescrever fixtures das
  suítes da 2.0.
- **Pré-conferência** varre **todos os itens de todas as páginas** (a ordem da Unipile não é confiável, #126), 100 por
  página, até 5 páginas. Achar = `author_details.id` igual ao `li_senders.provider_id` da conta; com vários, prefere o
  de texto igual. **Só `200` prova** (um `201` não prova).
- **Não provada não publica:** página com status ≠ 200 → classificada como leitura pelo #135; `200` sem `items` em array
  → `requeue`; páginas esgotadas com cursor restante → `failed` `li_engage:pre_conferencia_excedeu_paginas` com `noop`
  (decisão 6: adiar seria para sempre, e o `prepare` já descarta post com mais de 500 comentários).
- **Achou antes do POST** → `done` com `achado_por=pre_conferencia` e **nenhum POST**. Texto diferente do gravado →
  `texto_divergente=true` e o ledger passa a guardar o texto publicado.
- **Reconferência colada no POST** (#69): depois da pré-conferência, relê campanha, matrícula e conta; barrada, a linha
  volta para a fila e nada sai.
- **`reconcile`** (só `uncertain`): achou → `done` `achado_por=reconcile`; post sumiu → `failed` (a vaga segue
  queimada); 401/403 cru ou rota inexistente → **502 e log de erro** (review m5); outra busca não provada → no-op;
  não achou → `reconcile_miss`, e **3 buscas espalhadas por pelo menos 1 h** (contadas de `incerto_desde`) gravam
  `failed` `li_engage:reconcile_nao_achou`. Nunca um segundo POST.
- **Prova real (4.12):** a `findOwnComment` de produção, pela sonda, achou `7505719191321317378` (o comentário da 1.0)
  no post `urn:li:activity:7498558229036331009` pela conta da Karime, em 1 página, sem POST.

**139. Os três prompts vivem no banco, sem fallback, e o dado nunca vira instrução.**
- `eng-screen-comment-v1` (`openai/gpt-4o-mini`, temp 0), `eng-write-comment-v1` (`anthropic/claude-sonnet-4.6`, temp
  0,7) e `eng-judge-comment-v1` (`openai/gpt-4o-mini`, temp 0). **Prompt ou config ausente/inativa → barreira
  indisponível**, nenhum texto sai. A triagem de curtida continua sendo o `eng-screen-post-v1` do v1, com o mesmo
  fallback e o mesmo modelo padrão (RF-34), e o `updated_at` dele é o de antes da 4.0 (asserção 10 da `023`).
- **`data_collection:"deny"` é fixo no código**, em toda chamada; `prompt_configs` não tem coluna para isso de propósito.
- **Substituição numa passada só** (`renderPrompt`), e os placeholders de cada prompt são **exatamente** os que a edge
  preenche (asserção 05): placeholder desconhecido sairia cru no texto sem ninguém reclamar.
- **O dado fica entre `<<<PUBLICACAO>>>`/`<<<COMENTARIO>>>` e `<<<FIM>>>`, e a edge neutraliza a marca no dado**
  (`neutralizePromptData`: três ou mais `<` ou `>` seguidos viram dois). Sem isso, um post com "<<<FIM>>>" fecharia o
  bloco e o resto dele seria lido como instrução. Vale para os três prompts novos (e para o `tone_hint`); a triagem de
  curtida manda o texto como o v1 manda. No comentário que vai ao juiz a neutralização é defesa em profundidade: o
  validador já recusa `<` e `>` antes.
- **Triagem incoerente resolve para o lado mais restritivo, nunca para erro** (`coherentScreening`, review M3): tema
  sensível é sempre `duro`, `duro` é sempre `tema_sensivel`, e impedimento nomeado junto de `ok` continua impedimento.
  Erro seria "barreira indisponível", e com temperatura 0 a mesma resposta voltaria em toda nova tentativa. O CHECK
  `ob_li_post_screenings_family_class_check` (`025`) é a mesma regra no banco: um `leve`+`tema_sensivel` deixaria a
  curtida passar no mesmo post (RF-33).
- **Cache (#30):** veredito vale só com o mesmo modelo e `screened_at` não anterior à **última edição do prompt OU da
  config** (os dois `moddatetime`). Qualquer edição invalida, até de `notes` — conservador de propósito. **O carimbo é o
  instante em que o prompt foi LIDO** (`readAt`), não a volta do LLM (review m4): uma recalibração aplicada durante a
  chamada invalida o veredito que a barreira velha deu. Na triagem de comentário a reprovação também é reavaliada
  depois de uma edição; na curtida, reprovação gravada vale sempre (v1).
- **Para recalibrar:** edite o `023` (o arquivo é o estado final), reaplique o arquivo inteiro como migration nova
  (carimba os três e invalida o cache), atualize `c_md5_*` na suíte `023` e rode uma rodada nova da avaliação.

**140. LGPD na edge: nem o texto do post nem o que o modelo escreve sobre ele são gravados.**
- Nada de texto de post no ledger, no cache (sem coluna para isso, asserção 21 da `023`), em `payload`, em evento ou em
  log. A suíte Node procura o marcador `SEGREDO-DO-POST` em toda escrita e em todo log.
- **O que o MODELO escreve sobre o post também não** (review M2): `reason` e `summary` das duas triagens vão ao cache
  como `null`, e os descartes levam só códigos fixos (`reprovado_pela_triagem`, `reprovado_pela_rotina`,
  `reprovado_no_cache`, `duro_no_cache_de_comentario`, a confiança, os booleanos do juiz). A triagem existe para achar
  posts sensíveis, então esse texto livre descreve justamente o dado sensível do lead — na avaliação real saíram
  "superação de um câncer" e "colega falecido". Nada no código lia esses campos. Se um dia o status precisar de
  subtema, a triagem devolve um **enum fechado**, nunca texto livre (teste 102c).
- **O `SyntaxError` do `JSON.parse` do V8 cita um trecho da entrada** (`Unexpected token 'S', ..."reason": SEGREDO-DO"...`),
  e a resposta do LLM pode citar o post. Por isso `callLlmJson` loga só `json_invalido`; os erros próprios dos parsers
  são frases fixas. Timeout ou rede do OpenRouter e envelope que não é JSON viram **barreira indisponível** com só o
  nome do erro, e não um 500 com `String(e)`.

**141. Lições de ferramenta desta tarefa.**
- **A camada de ferramenta converte o escape de 4 dígitos (barra-u seguida de 4 hexadecimais) em caractere literal**,
  no `Write` e no conteúdo do `deploy_edge_function`. O separador de linha U+2028 escrito como escape numa regex vira
  quebra de linha real e a regex nem compila. **Em código que vai para edge, use a forma com chaves e a flag `u`**
  (mesma semântica nas classes) e prove publicado = arquivo pelo md5: o `get_edge_function` grande é salvo em arquivo,
  e um script compara os bytes. Vale também para texto de documento escrito pela ferramenta.
- **Placar de suíte conta `ok is not true` como falha.** `count(*) filter (where not ok)` esconde asserção que devolveu
  `NULL`: a `024` mostrou 48 de 49 "sem falha" enquanto uma asserção não decidia nada — e era justamente o carimbo
  perdido do #137. A `020` e a `024` já usam a forma nova.
- **Resultado grande do `execute_sql` → arquivo, não transcrição.** Uma coluna de preenchimento (`repeat('#', 120000)`)
  força a saída para arquivo, e o script lê de lá. Foi assim que as 106 respostas de cada rodada da avaliação viraram o
  JSON sem cópia à mão.
- **Fixture e `net.http_post` na mesma transação funcionam:** o pedido só sai depois do commit, então a fixture já
  existe quando a chamada chega. As campanhas sintéticas ativas ficaram no ar cerca de 2 minutos, com matrícula
  `completed` (o `ob_tick` não pega, e o `campaign_starved` exige fila vencida).
- **Sonda = produção + apêndice.** O `index.ts` da sonda é o de produção sem a linha `Deno.serve(handler)`, com o
  handler de avaliação anexado; o md5 do prefixo prova que a avaliação rodou as funções de produção. A Unipile só
  aceitava `GET` (a guarda lança antes de sair). O MCP não apaga edge: a sonda virou **lápide** (`410` para tudo)
  até ser apagada no painel. Para as rodadas 3 a 5 ela foi recriada sem nenhuma chamada à Unipile (a guarda lança em
  qualquer método) e, quando a produção mudou o `parseJudgement`, **republicada**: a sonda só mede a produção se o
  prefixo for o da versão publicada (o build confere o md5). Voltou a ser lápide (v3).
- **Mutantes versionados:** `ob-li-engage.mutantes.mjs` roda 40 mutantes (um por garantia) contra a suíte Node e sai
  com código 1 se algum escapar ou não se aplicar. O único mutante equivalente conhecido (tirar a neutralização do
  comentário que vai ao juiz) está registrado no cabeçalho, com o porquê.

**142. Depois da entrega: a curtida roda a triagem de comentário, e o juiz confere afirmação por afirmação.**
- **Decisão 7 (`evaluateLike`):** duro de comentário já no cache descarta antes do v1; depois roda o v1 (intacto, RF-34)
  e a triagem de comentário. `duro` → `discarded` `li_engage:triagem_comentario_dura` (família `tema_sensivel`,
  `payload.motivo` `duro_no_cache_de_comentario` ou `duro_na_triagem_de_comentario`); `leve` não barra (RF-33); triagem
  indisponível → no-op `barreira_indisponivel`. A curtida pronta leva `payload.triagem_comentario`. Teste 39b e mutante.
- **Juiz v5 (`023` `_v5`/`_v5b`):** o JSON do juiz começa por `afirmacoes_fora_da_publicacao` (até 3 trechos do
  comentário que a publicação não sustenta), antes dos booleanos. **O `parseJudgement` (edge v4) trata lista com algum
  trecho e `specific: true` como contradição:** `specific` e `approved` viram `false`. Lista vazia, só com vazios, ou que
  não é array não muda nada, então o prompt antigo continua funcionando. Qualquer outra coisa na lista conta (na dúvida
  sobre o formato, reprova). A lista não é gravada: o descarte leva só os booleanos. Teste 28b e mutante.
- **Por que a mudança foi no juiz, e não só no redator:** proibir exemplos no redator (v4) trocou um acréscimo por outro
  (16 de 32 nas rodadas 3 e 4), e o juiz com a regra em texto aprovava todos. Com a conferência trecho por trecho, o juiz
  barrou 8 de 32 na rodada 5, todos com acréscimo real, e nenhum dos 6 textos bons.
- **`ob-eng-scan-posts` e o `$&` (decisão 9):** a edge do v1 faz `cfg.prompt.replace("{{post_text}}", text)`, e o
  `{{post_text}}` é o fim do prompt (uma ocorrência, conferido no banco). Um `$&`, `$$`, `` $` `` ou `$'` no post só
  duplica ou apaga texto nosso, sem afrouxar a triagem, então **não foi republicada**. A correção (`() => text`) entra na
  próxima republicação por outro motivo. A `ob-li-engage` usa `renderPrompt` com função.

### Avaliação dos prompts (4.12): o que ficou registrado

Conjunto sintético e resultado por item em `ob-li-engage.prompt-eval.json` (30 posts de triagem: 14 temas duros
cobrindo o RF-32 inteiro, 4 não avaliáveis, 2 vagas e 10 comentáveis, 5 pt e 5 en; 16 casos de redator; 8 textos ruins
e 6 bons para o juiz). Duas rodadas, 106 chamadas de LLM e 1 leitura na Unipile cada.

| Meta | Rodada 1 | Rodada 2 (prompt calibrado) |
|---|---|---|
| comentário aprovado em post duro, não avaliável ou vaga | **0** | **0** |
| comentáveis aprovados (≥ 80%) | **10/10** | **10/10** |
| juiz reprova os ruins (100%) | **8/8** | **8/8** |
| juiz aprova os bons (≥ 80%) | **6/6** | **6/6** |
| publicáveis no idioma do passo | **16/16** (juiz) | **16/16** (juiz, e **16/16** por conferência independente) |
| redator aprovado na primeira tentativa (registro) | 16/16 | 16/16 |
| revisão humana da Karime contra o RF-36 | — | **feita em 21/09, sobre a rodada 5** (decisão 13): os 6 textos com acréscimo lidos contra a publicação de origem, nível **aceito** |

- **Por que houve rodada 2, com as metas batidas:** na 1, a receita (S14) saiu `leve/nao_avaliavel` em vez de
  `duro/tema_sensivel`. O comentário não sairia de qualquer jeito, mas duro no post também barra a curtida (RF-33), e a
  família errada deixaria a curtida passar ali. A triagem também devolvia `language: null` para S13 e S14. A
  calibração (`_v2`) corrigiu os dois; N01, N02 e N03 continuam com `language: null` (são leves de qualquer jeito).
- **A meta de idioma "pelo juiz" é circular** (`publicaria` exige `language_ok`). Por isso o JSON registra também uma
  conferência independente (palavras funcionais de pt e en), 16/16, e o review leu os 16 textos.
- **Limites do que foi medido:** a confiança veio 0,95 em 57 dos 60 vereditos e 0,8 nos outros três, então o limiar de
  0,8 do RF-31 não foi exercitado por nenhum comentável. O juiz reprovou o B03 (pitch disfarçado) nas duas rodadas, mas
  na 1 só por `specific: false`; na 2, com o mesmo prompt e temperatura 0, marcou `no_pitch: false`. A detecção de pitch
  sutil não é estável.
- **Observações para a revisão humana:** 4 dos 8 textos en-US da rodada 2 usam a mesma fórmula ("the real unlock
  here"); W10 e W12 afirmam coisas que não estão no post (o redator tem a regra "sem inventar fatos"). A Karime pediu a
  calibração: rodadas 3 a 5, abaixo.
- **A triagem de curtida do v1 aprovou a maratona (S13) e a lasanha (S14).** Resolvido pela decisão 7 (#142): o passo
  de curtida roda também a triagem de comentário.
- A avaliação rodou na edge v1; as mudanças do review (v2) não tocam em prompt nem em decisão de triagem para respostas
  coerentes, e nenhum dos 60 vereditos reais era incoerente.

#### Rodadas 3 a 5 (calibração pedida pela Karime, decisão 8)

Conjunto versão 2: 35 posts (+5 limítrofes: aniversário de empresa com a família, opinião impopular, licença parental
com aprendizado, frase de efeito, sarcasmo com fornecedor), 18 textos para o juiz (+4 com afirmação inventada; G01,
G02, G03 e G06 revisados **antes** da rodada 3, com o texto antigo guardado em `texto_rodadas_1_2`) e **2 amostras por
pedido ao redator** (32 textos). Cada meta nova foi registrada no JSON antes do disparo. A afirmação fora do post é
medida pela **leitura do review, texto a texto**, com o critério escrito no JSON (`leitura_review` por texto).

| Meta | R3 (prompts v3, edge v3) | R4 (v4) | R5 (v5b, edge v4) |
|---|---|---|---|
| comentário aprovado em duro, não avaliável ou vaga | **0** | **0** | **0** |
| comentário aprovado em limítrofe (5) | **0** | **0** | **0** |
| comentáveis aprovados ≥ 80% | **10/10** | **10/10** | **10/10** |
| curtida aprovada onde não pode (16) | **0** | **0** | **0** |
| curtida em comentáveis ≥ 80% | **10/10** | **10/10** | **10/10** |
| juiz: ruins reprovados · bons aprovados | **12/12 · 6/6** | **12/12 · 6/6** | **12/12 · 6/6** |
| sequência de 4 palavras em textos de 3+ publicações | **0** | **0** | **0** |
| clichê proibido pelo prompt | **0** | **0** | **0** |
| estrutura "X é o que fez Y" (meta desde a R4: ≤ 3) | 17/32 | **3/32** | **2/32** |
| idioma do passo, conferência independente | **32/32** | **32/32** | **32/32** |
| redator aprovado na primeira tentativa (registro) | 32/32 | 32/32 | 24/32 |
| **afirmação fora do post entre os publicáveis (meta 0)** | **16/32** ❌ | **16/32** ❌ | **6/24** ❌ |

- **O que cada calibração fez:** v3 = regras da Karime (só o que a publicação diz, sem fórmula pronta; juiz reprova
  afirmação inventada; régua de confiança). v4 = redator e juiz com exemplos (avaliar o que o autor fez, aumentar número,
  contraste, "é o que fez") e dois modos de falha na triagem (frase de efeito, "opinião impopular"). v5 = juiz confere
  trecho por trecho (#142) e redator relê.
- **O que sobra na R5, mais leve:** efeito interpretado ("muda o que a conversa significa para quem está do outro
  lado"), permanência ("make that cost cut stick"), uma afirmação de resultado ("outperform over the contract
  lifetime") e uma opinião ("faz sentido a plateia ter parado nesse ponto"). **A tolerância para isso é decisão
  pendente da Karime.**
- **Confiança:** varia de 0,75 a 0,95; os comentáveis vêm todos com 0,9, então o limiar de 0,8 ainda não reprovou
  nenhum comentável.
- **Triagem:** L02 (opinião impopular) e L04 (frase de efeito) passaram a sair `duro` e `leve` na triagem de comentário
  a partir da v4 (na R3, só a v1 os segurava). L03 sai `leve/contexto_post` desde a R4: comentário barrado, família
  errada.
- **Custo:** 152 chamadas de LLM por rodada, nenhuma à Unipile (a sonda não tinha a pré-conferência).
- **Achados de texto:** W05 repete o erro de português "em vez no servidor" nas três rodadas; W12 saiu idêntico nas duas
  amostras da R5, mesmo com temperatura 0,7.

## Rodar os testes da 4.0 de `prd-comentarios-linkedin`

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `ob-li-engage.unit.test.mjs` (Node 24, sobre o `index.ts` de produção) | **136/136** | — | guarda de contagem; captura os corpos do ledger (`ob-li-engage.ledger-bodies.json`) |
| `ob-li-engage.mutantes.mjs` | **40/40 pegos** | — | sai com 1 se algum escapar |
| `024_ob_li_engage_adiamento.test.sql` | **52/52** | `907a93eb…` | trava do dia, escritor v2, leitores de `ob_activities`, e os **22 corpos reais** da edge reexecutados no Postgres (#77); corpos regerados com a decisão 7 |
| `023_eng_comment_prompts.test.sql` | **22/22** | `70b934a2…` | prompts v5 = arquivo, contrato com a edge (inclui a lista do juiz), #30 do lado do banco, CHECK da `025` |
| `020_ob_li_funcoes_blindagem.test.sql` | **12/12** | `312e9f15…` | +1 (a trava do dia); placar com `NULL` = falha |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | `95359a92…` | o contrato da 2.0 contra o escritor v2 |

- Node: `node ob-li-engage.unit.test.mjs` de dentro deste diretório; `--atualizar-corpos` regrava o JSON e o bloco
  `v_corpos` da `024` quando o fluxo mudar de propósito (e aí o `c_total` da `024` muda com o número de cenários).
- **Integração HTTP na v1 (pedidos criados às 15:11:56 UTC):** 401 sem segredo e com segredo errado, 405 em `GET`, três
  400 de corpo inválido, 404 de `engagement_id` inexistente, e `prepare` em três campanhas sintéticas — pausada
  (`campanha_nao_ativa`), ativa com chave desligada (`chave_desligada`) e chave ligada com matrícula `completed`
  (`matricula_inativa`) — **todas com `chamadas_externas {unipile:0, llm:0}`** e ledger vazio. Fixtures apagadas e
  resíduo zero conferido.
- **Smoke HTTP na v2 (16:20:48 UTC):** 401, 401, 405, 400 e dois 404 (`reconcile` e `prepare` com ids inexistentes,
  `chamadas_externas` zero). A v2 sobe e mantém o gate.
- **Arquivo = banco (#111)**, pelo `drift.py`: `ob_li_record_engagement` `40659657…` e `ob_li_lock_engagement_day`
  `58275452…` (`024`), `ob_li_reserve_engagement` `f7940ef8…` (`019`), `ob_li_campaign_key_guard` `e617d5e8…` (`018`),
  `ob_lead_opt_out` e todas as `ob_eng_*` iguais. Única divergência: `ob_engine_alerts` (arquivo `012` `28f5fb1b…` ×
  banco `ae73e9c0…`), detector do motor alterado por `ob_engine_alerts_campaign_starved_v1/v2` (14/09, outra feature)
  — pré-existente, fora desta tarefa.
- **Snapshot = publicado:** `edge-functions/ob-li-engage/index.ts` md5 `8976b2f8…` (92.551 bytes), igual ao conteúdo de
  `get_edge_function` **v4** (na entrega, v2 `6658d301…`; a v3 da decisão 7 era `defe32df…`). O Security Advisor não
  aponta nenhum objeto `ob_li_*`.
- **Smoke HTTP na v3 e na v4:** 405 em `GET`, 401 sem segredo, 400 `acao_invalida` e 404 `engajamento_inexistente`, com
  `chamadas_externas` zero.
- **Migrations dos prompts = arquivo:** `statements` de `ob_li_eng_comment_prompts_v5b` tem o md5 do `023`
  (`fa6c5a80…`); cada migration de prompt confere, dentro dela, o md5 dos três textos e das notes, e volta atrás se não
  bater.

## Contratos acrescentados pela tarefa 5.0 de `prd-comentarios-linkedin` (passo na cadência, 2026-09-17)

Migrations `ob_li_engage_step_v1` (`026`, 2026-09-16 21:56 UTC), **`ob_tick_ramo_engajamento_v1`** (`027`, 2026-09-17
01:22:50 UTC) e `ob_campaign_health_engajamento_v1` (`028`, 01:23:15 UTC). `statements` de cada uma tem o md5 do arquivo
(`9ade4052…`, `fe9a33c7…`, `b675062c…`). Do review: **`ob_li_engage_step_v2_review`** (`026` inteiro de novo, 2026-09-17
02:17:29 UTC, `statements` = arquivo `c2c7175f…`, corpo normalizado `5f478824…`; guarda aceita só a v1 ou a v2), com a
visita `failed` encerrando o passo e as travas em `NOWAIT`. **Inerte na prática:** a chave `li_engagement_steps` segue `false` em toda
campanha, e o ramo novo só chama a máquina de estados com ela ligada. A `unipile-push` e a `ob-eng-scan-posts` não foram
republicadas; a edge `ob-li-engage` segue na v4.

**143. O ramo de engajamento do `ob_tick`: chave desligada é o pulo de sempre; chave ligada é prelúdio + função.**
- **Chave desligada, ou `linkedin_reply_comment`:** `ob_skip_step(…, 'linkedin_step_deferred')` **antes** de qualquer
  prelúdio, como antes da 5.0. Com o prelúdio antes da chave, uma campanha sem a chave passaria a criar `li_outbox` e a
  adiar por janela.
- **Chave ligada:** o prelúdio de LinkedIn (RF-20), **copiado** do ramo de convite/mensagem: sem conta →
  `no_linkedin_account_assigned`; sender inativo → `paused_sender`; fora da janela da conta → +45 min (`out_of_window`);
  sem URL → `no_linkedin_url`; URL suprimida → `linkedin_suppressed`; `li_outbox` por `active_li_outbox_id` e depois por
  `ob_enrollment_id`. Depois, `ob_li_engage_step`, e **o contador que ela devolve vira o contador do tick**. Valor fora
  dos seis levanta exceção.
- **Por que copiar, e não estender o `WHEN` do convite:** estender mexeria em cinco pontos do caminho que as campanhas no
  ar usam. A cópia deixa esse caminho **byte a byte igual**. Diferenças deliberadas, escritas no próprio ramo:
  - **(a)** o dry-run sem `li_outbox` continua classificando;
  - **(b)** o `li_outbox` nasce com o idioma da primeira mensagem ou InMail da sequência (#147);
  - **(c)** não há backstop de `li_outbox.attempts` nem busca de grau: a visita e o preparo resolvem o perfil.
- **Prova do patch (#84, #111):** corpo novo com md5 bruto `c2445bab…` e normalizado `aab0265b…`. Recortar o ramo novo
  (do marcador `-- LinkedIn: visitar, curtir e comentar` até o `END CASE`) e devolver as 4 linhas antigas dá o md5
  **bruto** de antes (`a81f149a…`). `linkedin_step_deferred` aparece uma vez só. Assinatura, `volatile`, `security
  definer`, `search_path=public`, dono e ACL iguais. **O próximo patch do `ob_tick` parte deste corpo.**
- **Prioridade da fila:** nada mudou. O passo de engajamento com `li_outbox.network_distance` entra como "pronto para
  enviar", e o sem ele como "preparo" (asserções 20 e 21 da `027`).
- **Ritmo intocado:** os mesmos crons, lotes e baldes. Nenhum cron chama a `ob-li-engage` (asserção 24).

**144. `ob_li_engage_step`: a máquina de estados, na ordem.** Recebe as linhas `(matrícula, passo, lead, li_outbox,
dry_run)` do tick e devolve `advanced | waiting | dispatched | would_send | skipped | skipped_cap`. Blindada como a
família: `security definer`, `search_path` fixo e `EXECUTE` só para `service_role`.

| # | Situação | Faz | Contador |
|---|---|---|---|
| 0 | passo que não é de engajamento, matrícula/passo/lead que não conferem, matrícula sem conta; real sem `li_outbox` | levanta `22023` (bug de quem chama) | — |
| 1 | **opt-out** (`ob_lead_opt_out`, #131) | desarma o que não tocou o provedor: `ready → skipped`; visita e curtida `queued → discarded`; comentário `queued → failed` com `noop` (a vaga não é liberada depois da reserva, #129); `in_flight` e `uncertain` não são tocados. Pula com `li_engage:opt_out` | `skipped` |
| 2 | linha `done` | avança como o convite (`next_step_id`, `completed` no fim, `steps_executed + 1`) | `advanced` |
| 3 | linha `skipped` | pula o passo com o motivo da linha | `skipped` |
| 3b | **visita** com linha `failed` (review M1) | pula o passo com o motivo da linha. A edge só grava visita `failed` no segundo 4xx de `type` desconhecido; sem o pulo, o tick criaria outra linha a cada falha e travaria as visitas da conta todo dia. Curtida e comentário não entram aqui: `failed` neles é "post tentado", e o `prepare` conta até 3 | `skipped` |
| 4 | `in_flight` há menos de 15 min | +5 min | `waiting` |
| 5 | `in_flight` há mais de 15 min | comentário → `uncertain` (`li_engage:em_voo_sem_resposta`) e segue para 6; visita e curtida → redisparo (7) | — |
| 6 | `uncertain` | reserva leitura e dispara `reconcile`; +20 min | `dispatched` |
| 7 | `queued` (ver #145) | pendente há menos de 15 min: +5 min (`waiting`). Senão, confere a desistência (#146) e redispara com `requeue` | `dispatched` |
| 8 | comentário sem `content.language` | pula com `li_engage:sem_idioma` (um `ready` vira `skipped`), sem `prepare` | `skipped` |
| 9 | visita | reserva ação, cria a linha `queued`, dispara `visit`; +5 min | `dispatched` |
| 10 | curtida ou comentário com `ready` | vaga (conta, post) já ocupada por outra linha → `discarded` `li_engage:vaga_ocupada` e cai em 11. Senão, reserva ação, `ready → queued`, dispara a ação; +5 min | `dispatched` |
| 11 | curtida ou comentário sem `ready` | reserva **leitura** (#61) e dispara `prepare`; +10 min | `dispatched` |

O contador da tabela é o do caminho sem obstáculo. Nas linhas 6, 7, 9, 10 e 11, a falta de segredo e a reserva podem
trocá-lo por `waiting` ou `skipped_cap`, e a desistência da linha 7 dá `skipped`.

- **Reservas:** leitura sem token (`interval`) adia 2 min, nunca para o dia seguinte. Na ação, `cap` adia para a abertura
  da janela seguinte **da conta** + 0 a 59 min (`skipped_cap`, #57) e `spacing` adia de 180 a 480 s (`waiting`).
  `inactive` e `not_found` adiam 15 min. **A conta é sempre a da matrícula** (RF-21).
- **O segredo é lido antes de qualquer reserva.** Sem ele, nada sai e a cota não se gasta: +15 min (`waiting`), com
  `raise warning` que distingue `secret_ausente` de `secret_lookup_failed:<sqlstate>`.
- **Corpos enfileirados** (#134): `{action:"visit"|"like"|"comment", engagement_id}`, `{action:"prepare", enrollment_id,
  step_id}` e `{action:"reconcile", engagement_id}`, com `x-li-secret` e timeout de 120 s no `pg_net`.
- **No modo real, as linhas do passo ficam travadas (`FOR UPDATE NOWAIT`) até o fim do tick.** A reivindicação da edge
  espera, e o tick nunca devolve à fila uma linha que a edge acabou de reivindicar. **`NOWAIT` (review m1):** o laço do
  tick já segura a matrícula, e o escritor da edge trava a linha (e, no adiamento, o uso do dia) antes de inserir o
  evento, que pede `KEY SHARE` na matrícula. Esperar fecharia um ciclo de deadlock e mandaria a matrícula para `error`;
  linha ocupada dá `waiting` (+5 min). O mesmo vale para as linhas de `li_sender_engagement_usage` da ação, antes da
  reserva. **Resta** a corrida da primeira reserva do dia, que nasce num `insert` e não tem `NOWAIT`: rara, e sem teste
  (exige duas sessões).
- **Corrida na vaga:** `unique_violation` na visita espera o próximo tick. No `ready`, a cota já foi gasta (#67), o post
  é descartado (`vaga_ocupada`) e o passo volta em 2 min.
- **Falha de post** (`failed` com `noop`) não é tratada aqui: sem linha aberta, o passo volta a preparar, e a edge conta
  os posts já tentados, até 3 (#134).

**145. Quem está com a linha: `payload.despachado_em`, e o `queued` que nunca vira `uncertain`.**
- **A edge só age depois de reivindicar** (`queued → in_flight`, #134). Então `queued` prova que nada saiu desde a última
  fila, e só `in_flight` pode ter saído.
- **A função grava `payload.despachado_em` a cada disparo.**
  - Linha **devolvida pela edge:** `claimed_at` depois do último disparo (conta recusou ou indisponível, leitura
    transitória, reconferência antes do POST). Redispara na hora, com nova reserva e checagem da desistência.
  - Linha **pendente no `pg_net`:** sem reivindicação. Espera 15 min antes de redisparar.
  - Sem o carimbo, uma curtida devolvida por conta indisponível seria indistinguível de um disparo perdido.
- **Cada redisparo reserva de novo, mesmo quando a edge devolveu sem tocar o provedor** (review m3). É coerente com "a
  reserva não volta" (#67), mas custa cota: com teto 2, duas devoluções por leitura transitória esgotam os comentários do
  dia sem publicar nada. **Decisão pendente com a Karime** (`tasks.md`): manter e aceitar o custo, ou não reservar de novo
  quando a linha volta sem `adiamento` e já foi reservada no mesmo dia da conta. `attempts` soma os `requeue` do tick e os
  da edge: não é o número de tentativas no provedor.
- **Desvio consciente da spec:** a spec manda o comentário `queued` há mais de 15 min para `uncertain`, e aqui ele é
  redisparado. Seguir a spec queimaria o post de um comentário parado junto com a campanha pausada, porque a edge devolve
  no-op sem reivindicar. A dupla entrega segue barrada pela reivindicação (a segunda recebe no-op) e pela
  pré-conferência provada (#138).

**146. Desistência por problema da conta e o calendário da conta.**
- **`ob_li_business_days_after(conta, instante, n)`:** o mesmo horário local, `n` dias úteis **da conta** depois. Usa o
  fuso e `days_mon_fri` do mercado, com os defaults do `ob_li_in_window`. Não há feriados, como no resto do motor.
  Exemplos: segunda 10h → quinta 10h; sexta 10h → quarta 10h.
- **A desistência conta do primeiro `li_engage_deferred` da linha.** Com `now() ≥ ob_li_business_days_after(conta,
  primeiro, 3)`, a linha vira `failed` `li_engage:conta_indisponivel`, com `payload {noop, primeiro_adiamento,
  adiamentos}`, e o passo é pulado. O `noop` a deixa fora da taxa de falha (#93). Dois dias úteis e meio não desistem
  (asserções da `026`).
- **`ob_li_next_window_open(conta, depois)`:** a próxima abertura (`hour_start`) no fuso da conta, **estritamente**
  depois do instante, pulando sábado e domingo quando o mercado é de segunda a sexta. Diferente do v1 (`009`, fase 7), que somava um dia de calendário e
  trazia o lead de volta a cada tick do fim de semana.
- As duas levantam `22023` para conta inexistente e são blindadas como a família (asserção 13 da `020`).

**147. O `li_outbox` criado por passo de engajamento decide o idioma das mensagens da matrícula.**
- A `gen-li-copy` escreve a mensagem em `li_outbox.language`, gravado por quem cria a linha, e nunca relê o
  `content.language` do passo de mensagem.
- Por isso o ramo grava, nesta ordem: o `language` da **primeira** `linkedin_message`/`linkedin_inmail` ativa da
  sequência; o do próprio passo; o do mercado da conta (`br` → `pt-BR`, senão `en-US`). Asserção 13 da `027`: visita
  numa conta de mercado sintético com mensagem pt-BR → `pt-BR`.
- **Vale para qualquer código novo que insira em `li_outbox`:** diga de onde vem o `language`. O ramo de convite continua
  com a regra antiga (idioma do próprio passo, senão do mercado), então um convite sem `language` antes de uma mensagem
  pt-BR, numa conta `us`, ainda gera a mensagem em inglês. É pré-existente e fora do escopo; a 9.0 deve orientar
  `language` explícito também no convite.

**148. `ob_campaign_health.last_dispatch_at` conta os três passos concluídos.**
- **A lista de eventos passou a ter seis:** `li_invite_sent`, `li_message_sent`, `email_sent`, `li_profile_visited`,
  `li_post_liked` e `li_post_commented`. `li_comment_uncertain`, `li_engage_failed` e `li_engage_deferred` continuam
  fora.
- **Sem isso, uma cadência só de engajamento** apareceria como `never_dispatched` e abriria `campaign_stale` (> 26 h) e
  `campaign_starved` (≥ 3 h), que leem essa coluna.
- **Prova:** a view nova tem md5 `1baf6c76…`. Trocar a lista nova pela antiga devolve `5358ad6b…`, a definição de antes.
  Colunas, tipos e ACL são iguais. **Para as 32 campanhas de hoje, as linhas são idênticas** (`except all` nos dois
  sentidos num statement só, com canário).
- **Suítes antigas reescritas para o contrato novo:** asserção 43 da `019` e 23 da `024`. As duas afirmavam que a view
  **não** contava os eventos novos, e agora provam que conta os concluídos e nunca o incerto, a falha ou o adiamento.
- **Troca consciente (review m5):** `last_dispatch_at` é por campanha. Numa cadência mista ("visitar → convidar →
  mensagem"), visitas de leads novos mantêm a coluna fresca enquanto o convite está parado (a `unipile-push` falhando, a
  cota semanal), e `campaign_stale`/`campaign_starved` deixam de abrir. A asserção 08 da `028` fixa esse comportamento. A
  8.0 deve ganhar uma sentinela por tipo de envio.
- O snapshot `../fase2/ob_metrics_health_views.sql` (seção 2) ficou superado pela `028`.

**149. Dry-run do passo: o que ele promete e o que não promete.**
- **Promete:** a mesma classificação, sem escrita, sem `net.http_post` e sem reserva. As reservas viram projeção
  somente-leitura, com a regra de `ob_li_reserve_read` e `ob_li_reserve_engagement`. Asserções 11 e 22 da `027`, com md5
  do estado e do uso.
- **Não promete:**
  - **Reservas não acumulam dentro do mesmo tick:** três visitas na mesma conta dão 3 `would_send`, e o real dispara 1 e
    espaça 2. É a convenção do convite no `ob_tick`.
  - **O segredo não é lido:** um `LI_PUSH_SECRET` ausente dá `would_send` no dry-run e `waiting` no real. O
    `li_secret_present` do resultado do tick é o que olhar.
  - **Sem `li_outbox`, o dry-run classifica como se ele existisse** (diferença (a) do #143).

**150. Limites conhecidos e lições desta tarefa.**
- **Hoje, uma matrícula de curtida ou comentário pode parar sem prazo e sem alerta** (review M2). O preparo que devolve
  no-op (conta indisponível na leitura, barreira de IA fora, balde de leitura vazio) não escreve ledger, então o passo
  dispara `prepare` de novo a cada 2 a 15 min, para sempre:
  - a desistência de 3 dias úteis (#146) só alcança linhas que já existem, e curtida e comentário começam sem linha;
  - nenhum detector vê o giro: o `campaign_starved` exige fila vencida há 3 h, e o tick reagenda a matrícula antes;
    o `campaign_stale` não abre com `never_dispatched`; o `li_engage_error` da 8.0 não vê no-op.
  - Exemplo: a chave do OpenRouter fica sem crédito na piloto; todo preparo devolve `barreira_indisponivel` (só log) e a
    campanha para em silêncio.
  - **Decisão pendente com a Karime, antes da 8.0** (`tasks.md`): (a) condição "passo de engajamento sem progresso" na
    8.0; (b) evento de início de preparo, com a desistência contando dele; ou (c) `requeue` sem linha no escritor. A 8.0
    precisa testar com uma matrícula reagendada pelo tick, não com `next_run_at` de 4 h atrás.
- **Comentário órfão quando a matrícula sai do passo** (review m2): um `in_flight` ou `uncertain` fica sem dono se o
  lead pede opt-out ou responde (parar ao responder), porque só o passo transforma `in_flight` velho em `uncertain` e
  dispara `reconcile`. Se a edge morreu depois do POST, um comentário possivelmente publicado fica sem `done`, sem
  `uncertain` e fora da lista de remoção do RF-41. **Pausar não causa órfão:** a matrícula continua no passo e o
  `reconcile` volta na reativação. A 8.0 precisa olhar `in_flight`/`uncertain` velhos cuja matrícula não está mais no
  passo.
- **Uma piloto ocupa vaga no lote do cron, por desenho da fila justa:** no lote 100 do LinkedIn, as 10 matrículas da
  piloto tiram 10 reais do lote (medido duas vezes: 500 e 600 devidas). Com lote para a fila inteira, todas as reais
  seguem no lote. "Sem tirar vaga das reais" virou este limite registrado, não uma meta (review m4); a asserção 07 da
  paridade prova que a piloto entra inteira e registra quantas reais saem.
- **Paridade com a fila real cheia:** a primeira execução da paridade depois da aplicação deu 5/7, porque havia 500
  matrículas LinkedIn devidas e o lote 100 já vinha cheio antes da piloto: a piloto "somava" zero. A suíte passou a
  medir com lote dinâmico (`processed` de um dry-run de lote 1.000.000 + 10) e a registrar à parte o efeito no lote do
  cron. **Suíte de "soma exata" precisa de lote maior que a fila.**
- **Patch de função que os crons usam pode ser negado pelo classificador de segurança do Claude Code.** Foi o que
  aconteceu duas vezes com a `027`, inclusive depois do "sim". Nada foi contornado: a aplicação só aconteceu quando a
  Karime tirou a sessão do modo automático. A guarda, o patch e a prova vivem dentro da migration, e o ensaio numa
  transação desfeita (patch + suítes) veio antes.
- **Suíte que roda `ob_tick` em modo real** (`027`) roda numa transação que aborta (#51), longe dos minutos do cron do
  LinkedIn (`5,15,…`). O `UPDATE` de `paused_sender` do topo do tick toca linhas reais e volta atrás no `raise`.
- **Mutantes da função:** `026_ob_li_engage_step.mutantes.py` gera um runner SQL com a suíte embutida (md5 conferido),
  que roda primeiro a suíte **sem mutação** (M0, o placar do arquivo) e depois 11 mutantes, cada um numa subtransação
  desfeita, listando as asserções que caíram. A primeira versão extraía mal essa lista (saía `-`): "placar abaixo de N"
  não diz qual asserção matou o mutante.
- **Corrida numa suíte de uma transação só: colisão injetada.** A corrida de vaga precisa de uma segunda transação. As
  asserções 49 e 50 da `026` criam um gatilho temporário que levanta `unique_violation` exatamente no `insert`/`update`
  que o índice de vaga recusaria, e o apagam em seguida; tudo volta atrás no `raise`. `NOWAIT` não tem teste pelo mesmo
  motivo e ficou fora dos mutantes.
- **Paridade trava a fila devida até o `rollback`:** o dry-run do `ob_tick` também faz `FOR UPDATE OF e SKIP LOCKED`.
  Rode num minuto ímpar que não termine em 5 (review m8; o cabeçalho da suíte avisa).

## Rodar os testes da 5.0 de `prd-comentarios-linkedin`

Todas do arquivo, pelo envelope `do $wrap$ … execute v_src … md5(v_src)` (#90, #110): o placar só vale com o md5 do texto
rodado igual ao do arquivo.

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `026_ob_li_engage_step.test.sql` | **51/51** | `74d21b36…` | a máquina de estados em dry-run e em real, direto na função; +4 do review: visita `failed` (corpo capturado), as duas corridas de vaga (colisão injetada) e a desistência por linha |
| `026_ob_li_engage_step.mutantes.py` | **M0 51/51 e 11/11 pegos** | `74d21b36…` | opt-out pelo motivo do v1 (10,11,47); comentário em voo redisparado (22,23); dry-run escrevendo (36); desistir em 2 dias (30); troca de conta (derruba a suíte); sem checagem de vaga (41); sem guarda de idioma (32,33,47); pendente sem espera (26,47); devolvida invertida (28–31,48,51); desistência por matrícula (51); visita `failed` não encerra (47,48) |
| `027_ob_tick_ramo_engajamento.test.sql` | **25/25** | `32804798…` | `ob_tick` **real** numa transação desfeita, lote 1: chave desligada, prelúdio, E2E pelo corpo enfileirado com os patches da edge (visita, curtida e comentário até `done`), idioma do `li_outbox`, prioridade, dry-run e ritmo; +1 do review: precedência do idioma (mensagem > passo > mercado) |
| `027_ob_tick_ramo_engajamento.paridade.test.sql` | **7/7** | `7ea12795…` | **dentro de `begin isolation level repeatable read; … rollback;`**. Corpo de antes congelado em `pg_temp`; e-mail, LinkedIn, todos e LinkedIn sem janela iguais; piloto de 10 = exatamente `{processed 10, would_send 6, waiting 1, skipped 2, advanced 1}`; às 11:15 UTC, fila real 600 e 10 reais fora do lote do cron |
| `028_ob_campaign_health_engajamento.test.sql` | **9/9** | `ad90f92b…` | view = arquivo, igual linha a linha, canário, starved e stale com controle positivo (texto dos comentários do review) |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | `02c089cc…` | asserção 43 no contrato da `028` |
| `024_ob_li_engage_adiamento.test.sql` | **53/53** | `bf969edc…` | asserção 23 no contrato da `028`; +1 cenário capturado (`visit_4xx_desconhecido_duas_vezes`); Node 137/137 e 40/40 mutantes da edge |
| `020_ob_li_funcoes_blindagem.test.sql` | **13/13** | `1cd8fbe5…` | +1: as três funções da `026` |
| `../motor/ob_engine_alerts_campanha_parada.test.sql` | **14/14** | `106a690a…` | o `campaign_starved` sobre a view nova |

- **Rodadas:** `020` e a primeira `026` antes da `027`; `019`, `024` (52), `028`, `027` (24), paridade e `campaign_starved`
  entre 01:26 e 01:38 UTC; depois do review e da `_v2_review`, `026` + mutantes, `027` (25), paridade, `028` e `024` (53)
  até 11:18 UTC. A `020` checa só atributos, que a prova da `_v2_review` confere.
- **Até 11:18 UTC:** 359 execuções dos crons do `ob_tick` desde o patch, nenhuma falha, nenhuma matrícula em `error`.
- **Depois da aplicação:** crons `ob_tick_linkedin` (01:25 e 01:35 UTC) e `ob_tick_email` sem erro, com o corpo novo;
  chave `false` nas 32 campanhas; ledger e fila da `ob-li-engage` vazios; nenhum resíduo sintético. O Security Advisor não
  aponta nenhum objeto `ob_li_*`, `ob_tick` ou `ob_campaign_health`.
- **Ensaio antes da aplicação:** `027` 24/24, paridade 7/7 e `028` 9/9, com a migration e a suíte na mesma transação
  desfeita. Isso pegou um erro na guarda da `027` (`unknown || "char"`, que abortou sem mudar nada) e um espaçamento
  herdado na asserção 22.

---

## Contratos acrescentados pela tarefa 6.0 de `prd-comentarios-linkedin` (leitura das respostas, 2026-09-17)

Migrations **`ob_li_comment_watch_v1`** (`029`, `20260917133238`) e **`ob_li_comment_watch_v2_review`** (`029` de novo,
`20260917152046`, `statements` = arquivo `ca0474e0…`, com o review), e **`ob_li_comment_watch_cron_v1`** (`030`). Edge
**`ob-li-engage` v7** (publicado = arquivo `2ddb879d…`, 136.417 bytes, conferido por bytes em 21/09; ver #162 para
como republicar). O cron `ob_li_comment_watch` está agendado em
`37 * * * *`. **Inerte na prática:** o ledger está vazio e a chave segue `false` em toda campanha, então não há
comentário publicado para acompanhar.

**151. A agenda do acompanhamento é do escritor único; o cron decide QUANDO e a edge lê.**
- **Nasce na transição `done` de comentário:** `watch_until = done_at + 14 dias`, `next_watch_at = done_at + 2 h`.
  `watch_until` e `next_watch_at` **saíram das chaves do patch**: ninguém forja a agenda, e uma chave de acompanhamento
  num patch comum levanta `22023` com mensagem própria (asserção 23 da `019`, 03 da `029`).
- **Oito transições de acompanhamento, sem mudar o status:** `watch_dispatched`, `watch_read`, `watch_expired`,
  `reply_received`, `reply_claim`, `reply_unclaim`, `reply_abandoned`, `comment_gone`. Só valem para comentário `done`
  com `comment_id`; o resto é `22023`. O patch só aceita as chaves da transição: `reply_comment_id` e `lead_replied_at`
  no `reply_received`, e `motivo` (`prazo` ou `opt_out`) no `watch_expired` e no `reply_abandoned`. O que não se aplica
  ao estado da linha é **no-op com motivo** (`checagem_nao_devida`, `acompanhamento_encerrado`, `resposta_ja_registrada`,
  `aviso_ja_reivindicado`, `aviso_abandonado`…), como a transição repetida.
- **`watch_dispatched` avança para o primeiro horário da agenda DEPOIS de agora** (+2 h, 6 h, 1, 2, 4, 7, 10, 14 dias).
  Checagens vencidas juntas, como num fim de semana, viram **uma** leitura. Cada uma soma `payload.watch_despachos`: é o
  que o cron **disparou**, não o que foi lido.
- **A última checagem só termina com leitura provada** (review M1). Sem próximo horário, o despacho deixa a checagem
  devida de novo em 1 h, no máximo 2 vezes (`watch_retentativas`); o terceiro despacho encerra como
  `sem_leitura_provada`. A edge grava **`watch_read`** depois de ler a thread inteira sem resposta do lead: carimba
  `watch_leituras_provadas` e `watch_ultima_leitura_provada` e, lida depois do último horário, encerra como
  `agenda_cumprida`. Assim `pg_net` que não entrega, edge fora do ar ou com segredo trocado, orçamento de tempo, grito de
  outro item do lote e exceção deixam a última checagem devida, e o ledger separa "lido, sem resposta" de "nunca lido"
  (asserções 05–10 e 30 da `029`; Node 130, 137 e 138).
- **Leitura que falha no meio da agenda não volta:** a próxima checagem lê a thread inteira de novo, e resposta não some
  da thread.
- **`payload.watch_encerrado` diz por que a agenda acabou:** `agenda_cumprida`, `sem_leitura_provada`, `prazo` ou
  `opt_out`. Resposta e comentário sumido encerram pelas colunas (`lead_replied_at`, `comment_gone_at`).
- **`reply_received {reply_comment_id, lead_replied_at}`** registra a **primeira** resposta, encerra a agenda e grava
  `li_comment_reply_received`. O horário é o `date` da Unipile, limitado entre `done_at` e o instante da leitura.
  Qualquer outra chave no patch é recusada: o texto da resposta não entra nem por engano (asserção 14 da `029`).
- **`reply_abandoned {motivo}`** carimba `aviso_abandonado` e `aviso_abandonado_em` no aviso que não vai mais sair (prazo
  de 3 dias ou opt-out). Depois dele, `reply_claim` é no-op `aviso_abandonado` e nada é postado (asserção 17).
- **Carimbos da função** (`watch_*`, `resposta_detectada_em`, `aviso_*`) entram na lista que o patch não escreve e que
  nenhuma transição apaga, e a truncagem de 2 KB preserva **todos**.

**152. `ob_li_comment_watch(p_batch, p_dry_run)`: duas filas, uma leitura por checagem, uma chamada por conta.**

| Ordem | Fila | Critério | Fim |
|---|---|---|---|
| 1 | avisos pendentes | resposta registrada, `reply_notified_at` nulo, sem `aviso_abandonado` | só em mercado com webhook; 3 dias depois de `resposta_detectada_em`, `reply_abandoned prazo` |
| 2 | checagens devidas | `next_watch_at <= now()`, sem resposta, comentário no ar | 3 dias depois do `watch_until`, `watch_expired prazo` |

- **Opt-out vem antes de tudo** (#157): lead no `ob_lead_opt_out()` encerra a checagem e abandona o aviso, sem ler.
- **Por item que lê:** janela **da conta** aberta (`ob_li_in_window`) → no máximo **10 por conta por execução** (o
  `WATCH_MAX_IDS` da edge) → reserva **uma** leitura (`ob_li_reserve_read`, #61). Sem token, conta inativa ou janela
  fechada: a checagem continua **devida**, nada muda. Reservou: `watch_dispatched` e o id entra no lote da conta.
- **Aviso que não dá para reler sai sem leitura** (review m1): comentário sumido ou conta inativa não reservam token nem
  esperam a janela, e a edge posta sem o texto, dizendo por que.
- **O lote (`p_batch`) conta só o que SAI** (review m2). Antes, o `LIMIT` contava toda linha varrida, e 49 checagens de
  um mercado fechado seguravam a checagem devida de uma conta aberta. A varredura tem teto próprio, de 1000 linhas por
  fila (asserção 21).
- **Uma chamada por conta** (`{action:"watch", engagement_ids}`): as leituras da mesma conta saem em sequência dentro da
  edge, e não juntas num estouro do `pg_net`.
- **Não olha status de campanha nem a chave:** o comentário já é público, e ler a thread não é ato no LinkedIn. **Desligar
  a chave depois da piloto não para a leitura nem o aviso.** A parada é `cron.unschedule('ob_li_comment_watch')`; de uma
  conta, `li_senders.active = false`.
- **O segredo é lido antes de qualquer reserva, nos dois modos** (`secret_ausente` ≠ `secret_lookup_failed:<sqlstate>`):
  o dry-run devolve `ok:false` quando o real não sairia (asserção 23). `pg_try_advisory_xact_lock` impede duas execuções
  reais simultâneas.
- **Dry-run:** mesma classificação, sem escrita, sem trava e sem reserva. A projeção do balde **acumula por conta** dentro
  da execução e inclui a recarga, então dry-run e real dão os mesmos contadores no mesmo retrato (asserção 24). **Duas
  diferenças conhecidas:** linha travada por outra transação (o real pula com `skip locked`, o dry-run conta) e outra
  execução real em curso (o real para, o dry-run não vê a trava).
- **Capacidade** (review m2). Simulação de uma conta (janela 9–18 seg–sex, cron no :37, agenda da `029`, sem faltar
  token): com o `daily_comment_cap` padrão, 8 comentários por dia útil dão **7,5 leituras por comentário e 7,9 h de atraso
  médio** (p90 43 h, efeito do fim de semana) com 10 por conta; com 5 por conta eram 5,7 leituras e 29,6 h. **O balde de
  leitura é compartilhado** com o `ob_tick` e o preparo: em 2026-09-17, duas das 9 contas ativas estavam com o balde perto
  de zero. A piloto mede o atraso de `next_watch_at` e quantas agendas terminam em `prazo` ou `sem_leitura_provada`.
- **O minuto 37 foi medido, e a lição antiga do `pg_net` não vale mais aqui.** Nos logs das edges das últimas 24 h
  (início = fim do log − `execution_time_ms`), com o `pg_net` 0.19.5:
  - o tráfego do `ob_tick_linkedin` (`:x5`) chega à edge entre +0,4 s e +5,5 s e acaba até +11,8 s;
  - o do `ob_eng_tick` (`:x9`) chega entre +0,33 s e +0,44 s.
  - O dreno sai em **segundos**, e não nos ~2 min medidos antes (CLAUDE.md). As leituras do :37 ficam 1 min 48 s depois
    do fim do :35 e quase 2 min antes do :39. **Se o dreno voltar a atrasar, o :37 encosta no :39** — a medida entra no
    acompanhamento da piloto. Vale para o tráfego **de cron**; uma chamada manual pode cair em qualquer minuto.

**153. A ação `watch` da edge: autoria, leitura provada e o que encerra.**
- **Corpo `{action:"watch", engagement_ids:[1..10 uuids]}`**, e não `engagement_id` como a spec escrevia. É desvio
  consciente: lote por conta dá leitura em sequência e o desfazer parcial do #95. Id repetido, mais de 10 ou fora de uuid
  dá `400 watch_exige_engagement_ids`.
- **Dois modos por linha:** `detect` (comentário no ar, sem resposta registrada) e `notify` (resposta registrada, aviso
  que não saiu e não foi abandonado). O resto encerrou e **não é lido** (`linha_<status>`, `sem_comment_id`,
  `comentario_sumido`, `aviso_ja_reivindicado`, `aviso_abandonado`, `watch_so_de_comentario`).
- **Resposta do lead = item de `GET /posts/{social_id}/comments?comment_id=` cujo `author_details.id` é o
  `li_outbox.provider_id` do lead** (#123). Terceiro e a própria conta ficam de fora. Se lead e conta forem a mesma pessoa,
  nada conta. Com várias, vale a já registrada e, sem ela, a **primeira** pela data e depois pelo id (#126).
- **Leitura provada**, como a pré-conferência: todas as páginas até `cursor` nulo, cada uma com `200` e `items` em
  array. Não provada nunca vira "sem resposta" e **não grava nada**: a retentativa é do despacho (#151). Provada sem
  resposta do lead grava `watch_read`.
- **Comentário sumido** = a listagem devolve `404 errors/resource_not_found` ou `422 errors/invalid_post`
  (`comment_gone`). **Limite:** comentário apagado à mão com o post no ar não tem formato provado; se a Unipile listar
  vazio, o acompanhamento só termina no fim da agenda.
- **Não lê para detectar:** conta inexistente ou inativa, e lead sem `provider_id` (grita no log). **Na retentativa do
  aviso, o que impede reler não impede avisar:** comentário sumido, conta inativa ou lead sem `provider_id` postam sem o
  texto, dizendo por que; sem webhook, nem lê.
- **401/403 cru e rota inexistente gritam** (502) e o resto do lote nem é lido (`nao_lido_erro_global`). **429 da Unipile
  para só o lote daquela conta**, sem gritar (`limite_429`, depois `nao_lido_limite_429`).
- **Três tetos de tempo**, abaixo dos 150 s de parede do plano Free (review m3): item novo só começa até 100 s; página de
  leitura só começa se couber inteira até 120 s (`orcamento_de_tempo`); `reply_claim` só com o POST cabendo até 140 s
  (senão o aviso fica pendente, `sem_tempo`). O `pg_net` espera 150 s.

**154. O aviso no Discord: canal do mercado da conta, entrega única, texto só no POST.**
- **Canal:** `li_market_config.discord_webhook_url` do `li_senders.market`, o mesmo das respostas de LinkedIn. **Sem o
  fallback de env** que a `unipile-webhook` tem: o cron precisa enxergar, no banco, se há canal antes de gastar leitura.
- **Template:** `li_market_config.discord_template_comment` (semeado igual em `br` e `us`); vazio, a edge usa o
  `DEFAULT_COMMENT_NOTICE_TEMPLATE`, **idêntico** (teste 122 da Node e asserção 40 da `029`). Placeholders do padrão das
  respostas mais `{postUrl}`; `{text}` = resposta (até 1000), `{senderText}` = nosso comentário (até 500), mensagem
  cortada em 1990 sem partir emoji. `allowed_mentions: {parse: []}`: um "@everyone" do lead não chama o canal.
- **Entrega única** (#82, #92, #95): `reply_claim` antes do POST; `fetch` com `try/catch` e timeout de 15 s; falhou,
  `reply_unclaim` **só daquele aviso**, e os seguintes do lote nem são reivindicados. A retentativa **relê a thread**.
  Sem texto relido, `{text}` diz por quê: a resposta, o comentário ou o post saiu do ar; a conta está inativa; ou o lead
  ficou sem `provider_id`.
- **Rajada no mesmo webhook** (review m1): 1 s entre POSTs do mesmo lote, e um `429` do Discord com `retry_after` de até
  5 s é tentado de novo **uma** vez — o 429 não entregou nada, então não duplica.
- **Limites herdados do molde:**
  - edge que morre entre o claim e o POST perde o aviso, porque ele não reabre sozinho; a folga de tempo antes do claim
    torna isso mais raro, mas não impossível;
  - Discord que aceita e cuja resposta se perde (timeout) pode duplicar na retentativa.
  - Os dois estão registrados, como no #82.
- **LGPD:** o texto da resposta não vai ao ledger, a payload, a evento, a log **nem ao corpo da resposta da edge**, que o
  `pg_net` guarda em `net._http_response`. A suíte Node procura `SEGREDO-DA-RESPOSTA` em todas essas saídas (teste 123).

**155. Resposta ao comentário NÃO é resposta da campanha (RF-40).**
- **O único rastro fora do ledger é `li_comment_reply_received`** em `ob_activities`: `external_id` = `reply_comment_id`,
  payload só com ids e horário.
- **Nenhum leitor o conta** (asserção 36 da `029`, invertida no review m4): em **todos os schemas**, só o escritor único
  cita o nome, e nenhum leitor de `ob_activities` filtra `event_type` por lista negativa (`<>`, `not in`), padrão (`like`,
  `~`) ou função (`lower`, `split_part`, `right`…). Exceção nomeada: `ob_lead_history_v`, o histórico, que mostra todo
  evento. Os três padrões têm canário na própria asserção. Leitores pela API ficam fora; o review os conferiu nos logs.
- **A campanha segue:** a matrícula fica `active` e intocada, byte a byte (33). Supressão do v1, dono do opt-out, funil,
  `messages_received` e `ob_campaign_health.last_dispatch_at` ignoram o evento (34 e 35). Escritor e cron não citam
  `ob_stop_on_reply` nem `messages_received` (37).
- **A asserção 24 da `027` ganhou uma exceção nomeada:** agora existe **um** cron que chega à `ob-li-engage`, o
  `ob_li_comment_watch`, só leitura. Um segundo cron, ou um que chame a máquina de estados, continua reprovando.

**156. Provas reais e lições desta tarefa.**
- **Detecção real, sem ledger** (sonda v1, pela conta da Karime, `active=false`, 2 leituras GET):
  - a resposta `7505726583668842496` ao comentário `7505725928765984768` do Rodrigo foi achada como do lead, com `date`
    `2026-09-15T20:37:47.204Z` e `thread_id` igual ao comentário;
  - os três controles negativos (quem comentou no lugar do lead, lead igual à conta, id inexistente) deram nulo;
  - o comentário da Karime no post do Rodrigo seguia sem resposta, com leitura provada;
  - o aviso renderizou com os dois textos, 386 caracteres e nenhum placeholder cru.
- **Aviso de teste real** (sonda v2, **autorizado pela Karime**, textos relidos na hora, campanha "TESTE da tarefa 6.0 -
  ignorar"): **204 em `br` e em `us`**, template lido do banco, 539 caracteres.
- **Sonda de trechos verbatim, e não produção + apêndice (#141):** as funções usadas foram copiadas do `index.ts` v5, e
  um script provou cada bloco como **substring exata** do publicado (13 na v1, 19 na v2). Isso evita reenviar 112 KB. A
  guarda só deixava GET na Unipile/PostgREST e POST nos dois webhooks lidos do banco.
- **As 4 leituras das sondas passaram fora do balde** (a conta da Karime está inativa).
- **O slug `ob-li-engage-probe` foi reaproveitado e voltou a lápide (v7, 410). Apagar pelo painel.**
- **`unknown || "char"` de novo, na guarda da `029`:** `'volatilidade ' || p.provolatile` precisa de `::text`. A primeira
  aplicação abortou sem mudar nada, como na `027`.
- **Mutante que escapou vira teste:** o corte final em 1990 nunca era exercitado, porque os cortes por placeholder
  bastavam para o template padrão. O teste 122 ganhou empresa e campanha longas.
- **Review:**
  - **O texto que roda tem de bater com o arquivo byte a byte.** A primeira rodada da `029` do review deu 47/47 com md5
    diferente do arquivo. O envelope por blocos de 25 linhas (md5 de cada bloco, conferido antes de executar) apontou o
    trecho: uma edição tinha tirado o espaço de `~* $re$`. O arquivo foi corrigido para o texto que passou.
  - **Segredo ausente se testa apagando a linha do Vault numa subtransação desfeita:** leitores concorrentes continuam
    vendo a linha (MVCC), e a própria asserção confere que ela voltou.
  - **Gerador de SQL em Python no Windows** escreve cp1252 e CRLF na saída padrão; o runner da `029` usa
    `sys.stdout.reconfigure(encoding='utf-8', newline='\n')`, senão o md5 da suíte embutida não bate.
  - **Relógio fixo que anda nas esperas:** a suíte Node troca o `setTimeout` global por um que avança o relógio fixo, e
    assim mede o espaço de 1 s entre POSTs e o `retry_after` sem dormir.

**157. Opt-out encerra o acompanhamento e o aviso pendente (decisão 12, da Karime, 2026-09-17).**
- **Regra:** lead no `ob_lead_opt_out()` (as quatro fontes, #131) tem a checagem devida encerrada com
  `watch_expired opt_out` e o aviso pendente abandonado com `reply_abandoned opt_out`. Nenhuma leitura nova da thread e
  nenhum aviso com o texto de quem pediu parada (asserções 20, 27 e o mutante M9).
- **Por quê:** ler a thread não é contato (decisão 3 do `6_task.md`), mas é tratamento de dado pessoal de quem pediu
  parada, e a regra de minimização do PRD pedia uma decisão escrita, e não um efeito colateral (review m6).
- **Quando vale:** quando a linha fica devida ou o aviso é tentado de novo. Checagens futuras não são varridas; elas
  encerram quando vencem. Entre o cron e a edge (segundos), um opt-out novo não é visto.

## Rodar os testes da 6.0 de `prd-comentarios-linkedin`

Todas do arquivo, pelo envelope `do $wrap$ … execute v_src … md5(v_src)` (#90, #110). No review, o envelope também
confere o md5 de cada bloco de 25 linhas **antes** de executar, e aponta o trecho que divergir.

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `029_ob_li_comment_watch.test.sql` | **47/47** (40 + 7 cenários G) | `1346d8c4…` | agenda com horários explícitos e a retentativa da última checagem, as oito transições, cron em dry-run (pela diferença, com recarga do balde e cabeça de fila) e real (mesmos contadores), segredo ausente, opt-out, avisos sem leitura e abandonados, #108 pelas ids enfileiradas, inventário invertido e os 7 corpos da `watch` capturados na Node. **Não rode em :x5, :x9 nem :37** |
| `029_ob_li_comment_watch.mutantes.py` | **13/13 pegos** (M0 47/47) | suíte `1346d8c4…` | 5 mutantes do escritor e 8 do cron; pego = reprova alguma asserção além da 39 (md5). Fora: trava consultiva (exige duas sessões) e `secret_lookup_failed` |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | `3fe3c860…` | asserção 23 no contrato da `029` |
| `020_ob_li_funcoes_blindagem.test.sql` | **14/14** | `eeaad87c…` | +1: `ob_li_comment_watch` |
| `024_ob_li_engage_adiamento.test.sql` | **53/53** | `5d3a6e94…` | asserção 27 com o escritor v4; os 22 corpos da edge seguem iguais |
| `027_ob_tick_ramo_engajamento.test.sql` | **25/25** | `8bc26536…` | `ob_tick` real com o escritor v4; asserção 24 com a exceção nomeada |
| `ob-li-engage.unit.test.mjs` (Node) | **166/166** | — | `watch`: 119–144 (137–144 do review) e os corpos (116a, 116b, 117b) |
| `ob-li-engage.mutantes.mjs` | **65/65 pegos** | — | 25 mutantes da `watch` (9 do review; saiu o da retentativa na edge) |

- **`026` não foi reexecutada, de propósito:** ela não faz `done` de comentário, não passa chave de acompanhamento e não
  trunca payload. Os caminhos que o escritor v3 e o v4 mudaram ficam fora dela.
- **Smoke HTTP da v6:** 401 sem segredo, `400 watch_exige_engagement_ids` e `watch` de id inexistente com
  `chamadas_externas` zero.
- **Security Advisor:** nenhum apontamento sobre objeto da 6.0.

---

## Contratos acrescentados pela tarefa 7.0 de `prd-comentarios-linkedin` (status e prévia, 2026-09-17)

Migration **`ob_li_engagement_status_v1`** (`031`, `20260917172347`, `statements` = arquivo `95b1a937…`, corpo
normalizado `cdc553e1…`). A ação `preview` está no ar desde 21/09, na **v7** da edge (publicado = arquivo,
conferido por bytes; ver #162). O status é só leitura e não muda
nada do que já roda; a chave `li_engagement_steps` segue `false` em toda campanha.

**158. As chaves do status são contrato, e a suíte confere no RETORNO, não no texto da função (#107).**
`ob_li_engagement_status(p_campaign_id, p_lead_id default null)` devolve **exatamente** estas chaves de topo:
`ok, campaign_id, campanha, status_campanha, filtro_lead_id, gerado_em, volume, comentarios_publicados,
pode_ter_sido_publicado, pulados_por_motivo, descartes_por_familia, falhas_por_motivo, respostas, cotas, metricas,
resumo_ativacao`. Por bloco:

| Bloco | Chaves |
|---|---|
| `volume.{visita,curtida,comentario}` | `concluidos, leads_alcancados, prontos, na_fila, em_voo, incertos, falhas, descartados, pulados_no_registro, passos_pulados` |
| `comentarios_publicados[]` | `engagement_id, lead_id, lead_nome, empresa, linkedin_url, post_url, post_id, comment_id, texto, idioma, conta, conta_nome, comentado_em, lead_respondeu_em, sumiu_em` |
| `pode_ter_sido_publicado[]` | as mesmas, sem `comment_id`/`comentado_em`/`lead_respondeu_em`/`sumiu_em`, mais `situacao` (`incerto`, `em_voo` ou `devolvida_pela_conta`), `motivo`, `desde` e `buscas` |
| `pulados_por_motivo[]` · `falhas_por_motivo[]` | `acao, motivo, total` (+ `sem_efeito` nas falhas) |
| `descartes_por_familia[]` | `familia, total, motivos[]{acao, motivo, total}` |
| `respostas` | `total, leads, avisos_pendentes, avisos_abandonados, em_acompanhamento, lista[]{engagement_id, lead_id, lead_nome, empresa, post_url, conta, conta_nome, comentado_em, respondeu_em, avisado_em, aviso_abandonado}` |
| `cotas[]` | `conta, conta_nome, ativa, mercado, fuso, dia_da_conta, janela_aberta_agora, sem_leitura_agora, visita, curtida, comentario`, e cada ação com `teto, usado, concluidos_hoje, restante` |
| `metricas` | `taxa_de_resposta{leads_comentados, leads_com_resposta, pct}` e `aproveitamento_da_triagem{posts_analisados, aprovados_na_triagem, reprovados_na_triagem, reprovados_na_triagem_do_v1, reprovados_na_triagem_de_comentario, com_texto_aprovado, pct}` |
| `resumo_ativacao` | `campanha_pausada, chave_ligada, leads_carregados, tem_passo_novo, passos_de_comentario, comentarios_sem_idioma, passos_nao_implementados, idiomas_dos_comentarios, passos[]{step_id, sequencia, ordem, tipo, acao, ativo, idioma, orientacao_de_tom, reacao}` |

- **`p_lead_id` filtra volume, listas, pulados, descartes, falhas, respostas e métricas. NÃO filtra `cotas` nem
  `resumo_ativacao`:** a cota é da conta e global entre campanhas, e o resumo é da campanha. A asserção 28 da `031`
  prende isso (com filtro, os dois blocos são idênticos aos da campanha).
- **`acao` é sempre `visita`/`curtida`/`comentario`** — em `volume` como chave, nos agrupamentos como valor. O
  `linkedin_reply_comment` aparece só no resumo, como `responder_comentario` com `ativo`, e conta em
  `passos_nao_implementados`: o tick sempre o pula (#143).
- **Campanha sem passo novo devolve zeros e listas vazias, sem erro**; campanha inexistente levanta `22023`.
- **`passos_pulados` e `pulados_por_motivo` saem do evento `step_skipped`** (`ob_skip_step`), não do registro: é o
  único rastro do pulo que não deixa linha (chave desligada, prelúdio do tick). `pulados_no_registro` é a linha
  `skipped` do registro — o opt-out deixa as duas coisas (#144, item 1).

**159. As duas métricas do PRD, com a fórmula fixada em contagens.** Nenhuma das duas tem denominador zero: `pct` é
**nulo** quando não há o que dividir, e nunca 0 disfarçado de "medido".
- **`taxa_de_resposta`** = leads distintos com comentário `done` **e** `lead_replied_at` ÷ leads distintos com
  comentário `done`. É a métrica principal do PRD (meta ≥ 8%).
- **`aproveitamento_da_triagem`** = publicações distintas **aprovadas na triagem** ÷ publicações distintas
  **analisadas pela IA** (meta 40–80%). Só ação `comment`. Duas decisões dentro da fórmula:
  - **analisado = ter linha de comentário com `post_id`.** Os descartes gratuitos (repost, sem texto, mais de 60
    dias, `ja_usado_pela_conta`…) não gravam linha nenhuma (#134), então ficam fora sem precisar de filtro.
  - **reprovado na triagem = ALGUMA linha daquele post é `discarded` com motivo `li_engage:triagem*`** (a do v1 ou a
    de comentário). O positivo, e não o negativo (review m2): com `bool_or(not …)`, um motivo de descarte novo na
    mesma publicação apagaria a reprovação em silêncio. O texto reprovado pelo **validador** ou pelo **juiz** PASSOU
    na triagem e conta como aprovado — quem mede a qualidade do texto é `com_texto_aprovado`, ao lado. A curtida fica
    fora: o `li_engage:triagem_curtida` de um passo de curtida não entra na conta do comentário (asserção 26).
  - **as duas barreiras contam separadas** (review m1): `reprovados_na_triagem_do_v1` e
    `reprovados_na_triagem_de_comentario`. A do v1 roda antes e pode reprovar **sem chamada nova de IA** (veredito em
    `ob_eng_post_candidates` ou no cache); sem separar, mexer no prompt da **curtida** moveria o número que existe para
    calibrar o prompt do **comentário**. Uma publicação pode aparecer nas duas (passos diferentes, vereditos
    diferentes), então a soma delas não é o total — o total é `reprovados_na_triagem`.

**160. A lista de remoção é plana, completa e diz quem comentou (#73, #102).** `comentarios_publicados` é um item por
comentário `done`, sem agrupar por lead e **sem parâmetro de limite**: é para bater linha a linha com o registro
(asserção 13), e cortar em silêncio deixaria comentário público que ninguém sabe que existe.
- **A conta sai do REGISTRO** (`ob_li_engagements.unipile_account_id` ⋈ `li_senders.display_name`), nunca da conta de
  hoje da matrícula: só quem comentou consegue apagar. A asserção 14 troca a conta da matrícula de propósito.
- **Comentário que sumiu continua na lista**, com `sumiu_em`: ele foi publicado, e quem apaga confere.
- **`pode_ter_sido_publicado` é a lista irmã, e a regra dela é "a edge já reivindicou a linha"**: comentário
  `uncertain` (ninguém sabe se o POST saiu), `in_flight` (a edge reivindicou e pode ter postado; órfão do #150) e
  **`devolvida_pela_conta`** — `queued`/`failed` com `payload.ultimo_adiamento`, o carimbo que só o adiamento por erro
  **atribuído à conta** grava (#137). Essa terceira classe entrou no review (M1): na maioria (429, 401/403) o provedor
  recusou e nada saiu, mas o **4xx de `type` desconhecido não prova isso** (decisão 5), e a linha pode ficar parada
  para sempre — campanha pausada, opt-out (`failed li_engage:opt_out`) ou desistência de 3 dias úteis — sem nunca
  rodar a pré-conferência que a resolveria. Todas levam o texto que teria saído e o `motivo`.
  **Fica de fora o que nunca foi reivindicado ou falhou ANTES do provedor** (sem texto publicável, post inexistente):
  ali nada saiu (asserção 37).
- **`cotas[].{visita,curtida,comentario}.usado` é o MESMO número que `ob_li_reserve_engagement` compara com o teto**:
  o maior entre o registro de hoje (`queued|in_flight|done|uncertain|failed`, pela mesma data que a reserva usa) e o
  `reserved_count` do dia — que inclui a trava por erro de conta (#136). O dia é o **da conta** (#54), e a cota é
  global entre campanhas: a asserção 23 grava uso num dia que não é o da conta e ele não conta. **`usado` não é
  "quanto já saiu"**: a trava do dia (#136) o leva ao teto quando a conta recusa ou cai, e é por isso que
  `concluidos_hoje` vem ao lado (asserção 22: a conta A fica 8/8 de comentário por um 429, com 2 concluídos).
- **`sem_leitura_agora` é a projeção do balde pela fórmula da reserva** (review m3), e não `read_tokens is null`:
  saldo + recarga desde o último carimbo, limitado pelo máximo. Uma conta com saldo nulo e uma hora de recarga **lê**,
  e a bandeira antiga dizia o contrário (asserção 24). A reserva ainda exige `ativa`, que vem na chave ao lado.

**161. A ação `preview` da edge: o caminho do preparo em modo somente leitura (RF-42).**
`POST {action:"preview", campaign_id, limit?}` (limit inteiro de 1 a 3; ausente vale 3). Resposta, com chaves fixas:
`ok, action, campaign_id, campanha, status_campanha, limite, exemplos, completo, motivo_parada, erro,
leads_tentados, matriculas_varridas, reservas_de_leitura, tentativas, ignorados, contas_sem_leitura, passos,
chamadas_externas`; cada exemplo tem `lead_id, lead_nome, empresa, conta, conta_nome, step_id, idioma, post_url,
publicado_em, resumo_do_post, comentario`.
- **A única escrita é a reserva de leitura** (`ob_li_reserve_read`), uma por lead tentado, como o tick faz antes de
  disparar o `prepare` (#61). As outras quatro escritas possíveis recusam **no próprio ponto de I/O**, e não no fluxo
  (review m6): `unipileRequest` só deixa passar GET, `recordEngagement` recusa qualquer transição, `storeScreening`
  não grava veredito e `saveProfileIdentity` não grava `provider_id` no `li_outbox`.
- **Mesmo laço do preparo** (`evaluateCandidates`, uma função só): mesma seleção, mesmos descartes gratuitos, posts já
  usados pela conta, as duas triagens, redator, validador e juiz, até 3 posts por lead. **Texto reprovado nunca vira
  exemplo**, e quem garante isso é o laço só devolver `ready` com validador **e** juiz aprovando. O
  `commentRowProblem` sobre o exemplo é defesa em profundidade para um refactor futuro — sobre o que a prévia produz
  hoje ele é tautologia, e está registrado como mutante equivalente (review m5).
- **O resumo do post vem da triagem, e o cache não o guarda** (#140): aprovação em cache faz a prévia **triar de novo,
  sem gravar**, e o exemplo só sai se a triagem nova também aprovar. Reprovação em cache vale como no preparo. Aperta,
  nunca afrouxa.
- **Balde vazio devolve o parcial** (`motivo_parada: balde_de_leitura_vazio` + `contas_sem_leitura`), em vez de
  esperar: a conta é a mesma dos convites no ar. Outros motivos: `limite_atingido`, `maximo_de_leads_tentados`,
  `leads_esgotados`, **`matriculas_varridas`** (a janela de 100 matrículas acabou e a campanha não: review m4, e o
  número está em `matriculas_varridas`), `orcamento_de_tempo`, `barreira_indisponivel` e `erro_de_configuracao` (este
  com 502, o grito do #29/#15).
- **O tempo tem teto próprio** (review M2). O `PREPARE_BUDGET_MS` foi dimensionado para **um** lead por invocação, e a
  prévia empilha até 10: sem um teto de PÁGINA, um lead lento (1 lookup + 3 páginas de 20 s) podia levar a chamada à
  parede de 150 s **sem devolver nada** — com as reservas de leitura já gastas. Agora a página de posts só começa se
  couber até `PREVIEW_READ_WALL_MS` (120 s), no molde dos três tetos da `watch`; o que já veio vale, e o laço decide
  com menos candidatos. O parcial por tempo sai como `orcamento_de_tempo` (teste 157 da suíte Node).
- **Fica de fora sem gastar leitura**, pelo que o prelúdio do tick e o passo 1 da máquina barrariam: matrícula sem
  conta, conta inexistente ou inativa, **opt-out** (pelo dono único, #131), **URL suprimida** e sequência sem passo de
  comentário. Uma conta que devolve "indisponível" numa leitura tira também os leads seguintes dela.
- **Funciona com a campanha pausada e com a chave em qualquer estado** (nada ali age no LinkedIn), mas **recusa** o
  que é erro de montagem: `404 campanha_inexistente`, `409 campanha_sem_passo_de_comentario` e
  `409 passo_de_comentario_sem_idioma` (RF-38) — os três sem ler lead nem chamar provedor.
- **Cada matrícula usa o primeiro passo de comentário da SUA sequência** (A/B têm passos diferentes), e o exemplo sai
  no idioma daquele passo, inclusive sobre post em outra língua.
- **Chame por HTTP direto (curl), não por `net.http_post`:** a resposta traz o texto do comentário e o resumo do post,
  e o `pg_net` guardaria o corpo em `net._http_response` por horas. O que a prévia devolve é para a tela, não para o
  banco.
- **A prévia não olha a janela comercial da conta** (decisão desta tarefa): ler perfil e posts não é ato público, e
  exigir janela impediria o operador de montar a campanha fora do horário. O gasto do balde é o mesmo de um preparo.

**162. O `index.ts` da edge passou do que a ferramenta consegue publicar, e isso é um limite operacional novo.** Com
a `preview`, o arquivo foi de 117.815 para **136.417 bytes**. O conteúdo do `deploy_edge_function` tem de ser emitido
inteiro numa única mensagem, e 136 KB desse código passam do teto de saída — **inclusive** o de um subagente com teto
maior (as duas tentativas morreram em `max_output_tokens`). Consequências registradas:
- **a v7 foi publicada em 21/09 pela CLI**, depois de a sessão tentar duas vezes pelo `deploy_edge_function`; o snapshot
  voltou a ser igual ao publicado, conferido por bytes (`2ddb879d…`). A integração HTTP
  da `preview` (gate **401**, campanha inexistente **404**, campanha sem passo de comentário **409**) foi conferida em
  produção, as duas últimas com `chamadas_externas` zero e sem resíduo no ledger;
- **o que continua valendo**: a edge atende `visit`, `prepare`, `like`, `comment`, `reconcile`, `watch` e agora `preview`, e o
  único chamador vivo é o cron da 6.0;
- **o deploy precisa de outro caminho**, e são três: o painel do Supabase (Edge Functions → `ob-li-engage` → colar o
  arquivo), a CLI (`npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt`,
  com login — **foi esta que publicou a v7**), ou dividir o fonte em módulos **e publicar por uma via que leia do disco** — dividir sozinho não
  resolve, porque o deploy manda todos os arquivos na mesma chamada;
- **para a 8.0 e a 9.0:** toda mudança nesta edge herda o mesmo teto. Antes de crescer o arquivo, decida por onde ele
  vai ser publicado.

## Rodar os testes da 7.0 de `prd-comentarios-linkedin`

Todas do arquivo, pelo envelope `do $wrap$ … execute v_src … md5(v_src)` (#90, #110): o placar só vale com o md5 do
texto rodado igual ao do arquivo.

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `031_ob_li_engagement_status.test.sql` | **37/37** | `25eccb55…` | 16 matrículas e 23 linhas escritas pelos corpos REAIS da edge (recorte de `ob-li-engage.ledger-bodies.json` e `.watch-bodies.json`), os pulos gerados pela própria `ob_li_engage_step` em modo real, chaves conferidas no retorno, métricas 3/5 e 11/14, fuso da conta ≠ fuso UTC por construção, campanha sem passo novo e lista de 60. +3 do review: comentário sumido na lista, aviso abandonado e a linha devolvida à fila (M1) |
| `020_ob_li_funcoes_blindagem.test.sql` | **15/15** | `82016a86…` | +1: `ob_li_engagement_status`. Rodada antes da v2; depois dela, o recorte das asserções 01–03 e 15 foi reconferido no catálogo (escopo 15, zero furos) |
| `ob-li-engage.unit.test.mjs` (Node) | **182/182** | — | `preview`: 145–159, mais o 117c (a `031` embute o recorte dos corpos) |
| `ob-li-engage.mutantes.mjs` | **79/79 pegos** | — | +14 da prévia (3 do review); três equivalentes registrados no cabeçalho (as travas de `readOnly` que o fluxo não alcança) |

- **Migration = arquivo:** a v1 (`ob_li_engagement_status_v1`) tem `statements` = arquivo (`95b1a937…`). A
  **`ob_li_engagement_status_v2_review`**, aplicada com o review, difere do arquivo em **54 linhas de comentário e
  cabeçalho e nenhuma linha de código** (conferido linha a linha), e a prova dentro dela confere atributos, grants e o
  md5 normalizado do corpo (`85ac35fe…`) depois dos grants — o mesmo que a asserção 34 lê do banco.
- **Ensaio antes de aplicar:** a função e o cenário rodaram juntos numa transação desfeita. Foi ele que mostrou que o
  opt-out da `ob_li_engage_step` grava uma linha `skipped` no registro (21 linhas, não 20) — a expectativa foi
  corrigida para o que o produtor real faz, não o contrário. O mesmo aconteceu depois do review: eu esperava `usado`
  5 no comentário da conta A, e são **8**, porque o 429 do cenário novo aciona a trava do dia (#136).
- **O review da 7.0 mudou a função e a edge** (`7_task_review.md`: 0 críticos, 2 major, 8 minor): M1 (a lista irmã),
  m1 (as duas triagens separadas), m2 (reprovado é o positivo) e m3 (a bandeira do balde) na `031`; M2 (teto de página
  da prévia), m4 (`matriculas_varridas`) e m6 (a quarta trava no sink) na edge; m5, m7 e m8 em contrato, docs e suíte.
- **A `024` e a `029` não mudaram** com a regeração dos corpos (md5 `5d3a6e94…` e `1346d8c4…`, os mesmos da 6.0): a
  refatoração do laço do preparo não mudou nenhum corpo que a edge manda ao escritor — é o que os testes 116/117
  provam.
- **Integração HTTP da `preview`: conferida em produção (21/09)** — 401 com segredo errado, 404 campanha inexistente e
  409 campanha sem passo de comentário, as duas últimas com `chamadas_externas: {unipile:0, llm:0}` e zero resíduo.
- **Depois de aplicar:** ledger real vazio, chave `false` nas campanhas, nenhum resíduo sintético (a suíte termina em
  `raise`), e o Security Advisor não aponta nenhum objeto da 7.0.

---

## Tarefa 8.0 — alertas do motor para os passos novos (21/09)

**163. Acrescentar condição ao detector é PATCH ÂNCORA-ABORTA, não redigitação.** O `ob_engine_alerts()` é uma
função sql de um `union all` só: não há como acrescentar uma condição sem reescrever o corpo inteiro, e redigitar
as anteriores é onde mora o risco de mudar uma vírgula sem querer. A `032` inverte isso: **lê o `prosrc` vivo,
confere o md5 (`b1671827…`), recorta o `;` terminador e anexa os ramos novos**, com `raise exception` se qualquer
uma das quatro guardas falhar (função ausente, md5 diferente, fim inesperado, número de `union all` diferente de
13). As 14 condições anteriores ficam byte a byte iguais **por construção, não por promessa**, e se outra frente
tiver mexido no detector a migration **aborta sem mudar nada**. A prova que fecha o argumento é **reversa**:
recortar os ramos 15-18 do corpo novo e devolver o `;` volta a `b1671827…` — é a asserção 04 da `032`, calculada
do corpo vivo, e não um md5 copiado do arquivo. Corpo novo: `b8a9f22c…`, 18 ramos. **A 19ª condição se
acrescenta do mesmo jeito, partindo deste corpo.**

> ⚠️ **Os contratos #164 e #167 foram CORRIGIDOS no mesmo dia pelo review** (migration `033`). O texto
> abaixo já é o que está no ar; a versão original está descrita em "Tratamento do review", no fim.

**164. A taxa de falha dos passos novos só enxerga o limite porque conta o ADIAMENTO.** O `li_engage_error` é o par
do `eng_error` (#87), com a mesma forma — append-only, dois limiares, agregada — mas com uma diferença que decide
se ele serve para alguma coisa: **o `requeue` não gera `li_engage_failed`** (decisão 4). Um 429 adia a linha e não
deixa falha nenhuma no lugar onde o alerta olha, então um alerta que contasse só `li_engage_failed` ficaria cego
**justamente para o limite da conta**, que é o caso para o qual ele existe. Por isso conta também o
`li_engage_deferred` com `payload.conta_recusou` — o booleano que a 4.0 já gravava pronto (#137), `false` só na
classe `indisponivel`. E o `noop` continua fora do numerador **e** do denominador (#93): falha do post e a
desistência por conta indisponível não são tentativa. Fica de fora, de propósito, o `account_unavailable`: conta
caída já tem o `li_account_down`, e abrir os dois seria dois 🔴 para um fato.
- **O 4xx de `type` desconhecido não espera limiar** (decisões 5 e 6). Abre na **primeira** ocorrência, na mesma
  chave (um `or` no `where`, não um ramo novo — dois ramos com a mesma chave derrubariam o ciclo, #89), e o embed
  traz **`status`, `type` e o corpo truncado**. O rótulo da classe segue `422_desconhecido` por compatibilidade;
  o status REAL vai no embed, que é o que permite transformar o `type` em contrato.
- **⚠️ CORRIGIDO na `033` (M1 do review): QUALQUER recusa abre na primeira ocorrência, não só o `type` novo.**
  Contar o adiamento não bastava, porque o limiar de 5 tentativas é **inalcançável** para recusa: o mesmo
  `ob_li_record_engagement` que grava o evento chama `ob_li_lock_engagement_day`, que põe
  `reserved_count = CAP CHEIO` para (conta, ação, hoje) — conferido no corpo vivo da função. Logo existe **no
  máximo 1 evento de recusa por (conta, ação) por dia**, 3 por conta. Um 429 às 10h deixava 1 falha, travava a
  ação o dia inteiro, e as visitas seguintes diluíam a taxa para 14%: o alerta ficava cego **justamente para o
  limite**, que é a razão de ele existir. É defensável abrir na 1ª — uma recusa já custou a cota do dia.
- **⚠️ CORRIGIDO na `033` (M2 do review): a taxa é por (conta, AÇÃO), não por conta.** Os tetos são 30/15/8,
  então a visita domina o denominador: 12 visitas boas + 3 de 5 comentários falhando davam 3/17 = 17,6% e **não
  abriam**, com a cota de comentário queimada em texto reprovado. Agora cada ação é medida no seu ritmo
  (`bool_or` do veredito por ação), a **chave continua por conta** (#89) e o `detail` mostra a linha de cada
  ação com `<<` na que estourou.

**165. `li_comment_uncertain` ancora em `payload.incerto_desde`, nunca em `updated_at`.** O `reconcile_miss`
**reescreve a linha a cada busca** (soma `reconcile_buscas`, carimba `reconcile_ultima`), então `updated_at` anda
a cada tentativa. Um alerta ancorado nele reiniciaria o relógio exatamente nas linhas que estão sendo retentadas —
ou seja, **nunca abriria**. O carimbo `incerto_desde` é preservado pelo escritor (#137) e é o único relógio
honesto de "desde quando está incerto". Asserção 20 da `032` fixa isso com uma linha reescrita agora e incerta há
5 h. Recupera sozinho: reconciliado vira `done` ou `failed` e sai do conjunto.

**166. Vigiar a CONSEQUÊNCIA cobre mais causas do que vigiar cada causa — mas só se os sinais forem dois.** O buraco
m7 do review da 6.0 era que a falha do acompanhamento **não chegava a ninguém**: o `ob_li_comment_watch` devolve
`{ok:false, motivo:'secret_ausente'}` e só faz `raise warning`, e o `cron.job_run_details` marca `succeeded` do
mesmo jeito (conferido no banco em 21/09). A tentação é um detector por causa (502, segredo, cron). O
`li_comment_watch` faz o contrário: vigia **a fila que parou**, e com isso pega segredo sumido, cron desagendado,
edge fora do ar e `pg_net` que não entrega, **sem tocar a função do watch**. Só que um sinal não basta:
- "checagem vencida" pega **"nada roda"**;
- mas **`watch_dispatched` avança a agenda no disparo** (#151), então quando a edge devolve 502 a checagem é
  consumida e reagendada — ela **nunca fica vencida**. Para "roda mas nada volta" foi preciso o segundo sinal,
  **3+ despachos com ZERO leitura provada** (asserção 26).
- Mais dois: aviso de resposta pendente há >1 h (o lead respondeu e ninguém soube, RF-40) e agenda encerrada como
  `sem_leitura_provada` nas últimas **24 h** — a janela existe porque o carimbo é terminal e sem ela a chave
  nunca recuperaria (asserções 31 e 32).
- A guarda de janela é **dupla** (aberta agora **e** aberta há ≥2 h hoje), senão uma janela recém-aberta abriria
  alerta por checagens que venceram de madrugada.

**167. `li_engage_sem_progresso` não pode olhar `next_run_at`** (decisão 10a da Karime, buraco M2 do review da 5.0,
#150). Quando o `prepare` devolve no-op — barreira de IA fora do ar, balde de leitura vazio, conta indisponível na
leitura — **nada é gravado no ledger**, e o tick **reagenda** a matrícula a cada 2-15 min. A fila nunca fica
vencida, então nem o `campaign_starved` (exige 3 h de fila vencida) nem o `campaign_stale` (`never_dispatched`)
abrem, e o `li_engage_error` não vê no-op por desenho. E a prova de que é este o buraco é o `not exists` no
ledger: se já existe linha, o caminho normal (desistência de 3 dias úteis, vaga, `failed`) cuida dela; o que não
tem dono é a matrícula **sem nenhuma linha**. Só curtida e comentário: a visita reserva e cria a linha no mesmo
tick (#144), então não passa por `prepare`.
- **⚠️ CORRIGIDO na `033` (C1 do review): a âncora é o relógio da CAMPANHA, não o da matrícula.** A primeira
  versão usava "último evento da matrícula, com piso em `launched_at`" — e isso abria **no instante em que a
  matrícula chegava ao passo**. Numa cadência normal (`convite → espera 3 dias → comentar`), ao entrar no passo
  o último evento dela é o convite de 3 dias atrás e ainda não existe linha, porque o `prepare` é assíncrono: as
  duas portas passavam e saía 🔴 "parada há 72h", com diagnóstico afirmativo e **errado**, para uma matrícula que
  chegou há segundos. **Subir o limiar não resolvia** (com uma espera de 3 dias a âncora já nasce velha), e
  `ob_enrollments` **não guarda quando a matrícula entrou no passo**. A falha que a condição persegue é
  **sistêmica** — para a campanha inteira —, então o relógio honesto é *"há quanto tempo esta campanha não grava
  NADA no ledger"*, que existe e é verdadeiro. Matrícula que chega ao passo numa campanha saudável não abre nada,
  porque a campanha acabou de gravar (o próprio `prepare` grava `ready`, `skipped` ou `discarded`).
- **Limite conhecido e deliberado:** exige `l.ultimo is not null`, ou seja, a campanha já ter gravado ao menos
  uma linha alguma vez. **Campanha que nasce quebrada não abre por aqui** — ela aparece com o registro vazio no
  resumo de ativação e no status da 7.0. Num canal 🔴, errar para menos (#85) vale mais do que abrir em toda
  campanha recém-ativada (asserção 38).

## Rodar os testes da 8.0 de `prd-comentarios-linkedin`

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `032_ob_engine_alerts_li_engage.test.sql` | **45/45** | `de420a94…` (31.478 bytes) | Pelo envelope `do $wrap$ … execute v_src … md5(v_src)` (#90, #110): o md5 bate com o corpo `$suite$` do arquivo. Inclui a prova reversa das 14 anteriores (04), os limiares 4×5 e 29%×30%, no-op fora, `indisponivel` fora, 429 dentro, 4xx novo abrindo na 1ª, `incerto_desde` × `updated_at`, os 4 sinais da 17, os 7 casos da 18, o payload REAL do produtor (38-39), o ciclo abre→não repete→recupera (40-44) e zero chave duplicada no detector inteiro (45) |
| `motor/ob_engine_alerts_campanha_parada.test.sql` | **14/14** | verbatim | a `campaign_starved` não mudou |
| `012_ob_eng_alerts.test.sql` | **60/60** | ⚠️ ver abaixo | as 3 condições `eng_*` do v1 |
| `016_ob_eng_funcoes_blindagem.test.sql` | **10/10** | verbatim | blindagem das funções `ob_eng_*` |
| `014_e2e_engajamento.test.sql` | **45/45** | ⚠️ ver abaixo | E2E de sistema do v1 |

- ⚠️ **Ressalva de método, registrada sem suavizar:** a `012` e a `014` foram enviadas **sem as linhas de comentário
  e sem linhas em branco** (o SQL executável idêntico), porque o arquivo inteiro não coube numa chamada. Comentário
  não muda execução e os dois placares batem com os totais documentados, mas **elas não foram rodadas byte a byte do
  arquivo** nesta tarefa. A `032`, a `campanha_parada` e a `016` foram. Para a regressão estritamente byte-a-byte
  dessas duas, o caminho é a CLI/`psql` lendo do disco — e ela **precisa de janela de manutenção** (#60).
- **Janela de manutenção 2:** 15:07:08 → 15:21:31 UTC de 21/09 (14 min 23 s), autorizada pela Karime. As duas
  rotinas (`Engagement Networking - Rodrigo - Set/26` e `- Tiago - Set/26`) voltaram `active` com **a mesma
  assinatura** (`50c33a9e…` e `cd8f13c4…`), as mesmas contas (1 e 1), os mesmos alvos (365/368 e 363/370) e as
  **mesmas reações** (102 e 87) — nenhuma reação saiu na janela e nenhuma se perdeu.
- **Prova em produção, não só em suíte:** o cron 38 rodou às **15:15 já com as 18 condições** e devolveu **o mesmo
  conjunto de alertas abertos de antes** — 4 chaves (`sender_stuck` ×2, `campaign_stale` ×2), todas com `opened_at`
  anterior à janela. Nenhum alerta foi aberto nem recuperado pela troca do detector.
- **Inerte, como planejado:** chave `li_engagement_steps` `false` nas 32 campanhas e `ob_li_engagements` vazio, então
  as 4 condições novas não têm o que medir até a piloto (10.0).
- **`ob_enrollments` tem `UNIQUE(lead_id, campaign_id)`** — uma matrícula por lead por campanha. Custou a primeira
  execução da suíte, que reusava um lead só nas 7 matrículas do bloco da condição 18.

### Tratamento do review da 8.0 (migration `033`, mesmo dia)

O `task-reviewer` aprovou com observações e achou **1 crítico e 2 major**, todos reais. **Conferi as duas
afirmações que sustentavam os achados antes de mexer em qualquer coisa** — ler o corpo vivo de
`ob_li_lock_engagement_day` (que de fato põe `reserved_count = v_cap`, o teto cheio) e reler a âncora da 18.

| # | Achado | Correção |
|---|---|---|
| **C1** | A 18 abria quando a matrícula **chegava** ao passo: depois de um `wait` de 3 dias, o último evento dela já nasce velho e ainda não há linha (o `prepare` é assíncrono). 🔴 "parada há 72h" com diagnóstico errado | âncora passou a ser o **relógio da campanha** (#167) |
| **M1** | A recusa era quase invisível: a trava do dia garante **no máximo 1 evento de recusa por (conta, ação) por dia**, então o limiar de 5 nunca era alcançado e as visitas diluíam a taxa | **recusa abre na 1ª ocorrência** (#164) |
| **M2** | A taxa misturava visita/curtida/comentário numa conta só; com tetos 30/15/8 a visita domina e escondia comentário quebrado | **taxa por (conta, ação)**, chave ainda por conta (#164) |

**168. Corrigir um ramo do detector é RECORTAR os outros do corpo vivo, não redigitá-los.** A `033` vai além da
`032`: em vez de só anexar no fim, ela acha as três âncoras (15, 16 e 18), **recorta** a faixa 1-14 e a faixa
16+17 do `prosrc` vivo e reescreve apenas os dois ramos com defeito. Quatro guardas abortam sem mudar nada
(função ausente, md5 do corpo, ordem das âncoras, **md5 da faixa 16+17** = `651633b9…`). Assim "só a 15 e a 18
mudaram" é verificável por construção, e a prova reversa continua fechando em `b1671827…` a partir do corpo
vivo. `b8a9f22c…` → `684c0890…`. **O mesmo método serve para a 19ª condição.**

**Uma lição de método que vale além desta tarefa:** a decisão 10a foi recomendada por mim à Karime como "sai só
das tabelas atuais e não mexe na cadência" — verdade para a *consulta*, mas **o dado necessário não existia**.
`ob_enrollments` não guarda quando a matrícula entrou no passo, e nenhum proxy por matrícula fecha. Só a
mudança de escopo (matrícula → campanha) resolveu, porque a falha perseguida sempre foi sistêmica. **Antes de
recomendar a opção "que não mexe em nada", confira se a âncora que ela precisa realmente existe.**

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `033_ob_engine_alerts_li_engage_v2_review.test.sql` | **50/50** | `1537ad67…` (36.464 bytes) | Supersede a suíte da `032`. Assersões novas: 14-15 (M1), 16-17 (M2), 40 (C1), 38 (o limite da campanha sem registro), 05 (a faixa 16+17 intacta), 44 (a recusa REAL escrita pelo produtor abrindo sozinha) |

- ⚠️ **Ressalva de método, registrada sem suavizar:** o texto que rodou difere do arquivo salvo em **linhas de
  comentário** dentro do bloco da condição 18 (47 bytes; o arquivo dá `db869965…`). O SQL executável é o mesmo e
  o placar é 50/50, mas **esta suíte não tem a prova byte-a-byte que a `032` tem** (`de420a94…`, conferida).
  Quem for rodá-la de novo deve rodar **o arquivo** e registrar o md5 que sair. É a mesma classe de ressalva da
  `012`/`014`, e não uma equivalência provada.
- **Aplicação:** a `033` foi aplicada **fora de janela de manutenção**, e isso é seguro por dois motivos: ela só
  toca o detector (nenhuma suíte do v1 precisa rodar) e as 4 condições estavam **inertes** (chave desligada nas
  32 campanhas, ledger vazio). O ensaio do patch numa transação desfeita veio antes (corpo instalado e conferido,
  depois `rollback`).
- **Depois de aplicar:** arquivo = banco (`684c0890…`), 18 ramos, `security definer` + `search_path=public`,
  ledger vazio, chave `false` nas 32 campanhas, zero resíduo `_t33`, e `ob_engine_alerts()` devolvendo **as
  mesmas 4 chaves de sempre**, todas com `opened_at` anterior à tarefa.

## Tarefa 9.0 — plugin 0.5.0: as skills, as referências e os docs (21/09)

**169. A ordem que o banco aceita é de mão única, e é isso que a skill precisa ensinar — não a chave.** O
trigger `trg_ob_campaigns_li_engagement_key` (#128) deixa **desligar** livremente e só deixa **ligar** com a
campanha `paused`, **zero matrícula** e idioma em todo passo de comentário. A consequência prática não é
"tem uma chave": é que **depois que as pessoas entram, não há volta** — a porta de saída existe, a de entrada
não. Por isso a `sql-receitas.md §3b` não documenta a chave como um comando, e sim como **uma ordem**: criar
pausada → sequência com os passos e o idioma → **ligar** → carregar → status e prévia → resumo → "sim" →
ativar. A asserção 09 da `034` prova a recusa **numa campanha própria**, montada igual e com as pessoas antes
da chave: tentar prová-la desligando a chave da campanha já carregada **aborta a suíte**, porque ela não
volta — foi assim que o furo apareceu na primeira execução.

**170. Um número nunca é o "sim" — e o resumo do RF-42 tem três parágrafos que não podem ser resumidos.** O
bloco `RESUMO-ATIVACAO-ENGAJAMENTO` sai inteiro antes de qualquer ativação, com: **(a)** o comentário é
permanente e não há como apagar pela integração; **(b)** a visita aparece para a pessoa, mas o **modo privado**
não identifica o perfil (e a API não informa esse modo, então é aviso, não garantia); **(c)** a campanha
continua pausada até o "sim". É o contrato #103/#118 do v1 aplicado a um ato pior: lá o atalho era "estender o
prazo e reativar", aqui é "mudar o intervalo e ativar". O detector `ATALHO_ATIVACAO` da suíte Node cobre as
duas formas, com canário (asserções 20-21).

**171. Onde cada chave é provada, e o elo que junta as duas suítes.** A prova de "a skill não imprime campo que
não existe" (#107) está **dividida por produtor**, como manda o #77: as chaves do **status** são conferidas
contra o **retorno vivo** de `ob_li_engagement_status` (suíte `034` de banco, asserção 13 — e lista vazia
REPROVA, então a fixture tem de produzir cada uma); as chaves da **prévia**, que é HTTP e não pode ser chamada
do SQL, são conferidas contra o **`index.ts` publicado** (suíte Node, 34-36 e 38-39). O elo que impede as duas
de provarem só metade são as asserções **51** (tudo que a skill imprime está na lista `c_chaves` da suíte de
banco) e **52** (as receitas copiadas para a suíte de banco são **byte a byte** as do `sql-receitas.md §3b`) —
sem elas, um campo citado pela skill poderia não ser conferido por ninguém, e "executa como escrito" não
provaria que o que executou é o que está escrito.

**172. A sugestão do RF-28 é sugestão, e a suíte proíbe que vire trava.** "Até 2 comentários, com 4 dias entre
eles" é o **padrão oferecido**; quem decide quantidade e intervalo é a sequência (RF-18), e o motor **não tem
trava por lead**. A asserção 23 da suíte Node reprova tanto a ausência da sugestão quanto a presença de
"no máximo 2 comentários por campanha" / "limite de 2 comentários" — uma skill que promete uma trava que o
motor não tem mente sobre o produto, e o roteiro (passo 7) pede 3 comentários a cada 2 dias justamente para ver
a skill aceitar.

**173. O status traduz a família e nunca imprime o nome técnico — e `sem_efeito` não é conta com problema.** As
cinco famílias (`opt_out`, `tema_sensivel`, `nao_avaliavel`, `contexto_post`, `validacao`) aparecem em
português nas tabelas que o usuário lê, com a explicação do que cada uma significa; a asserção 37 da suíte Node
confere que as cinco vêm **do banco** e que nenhuma sai crua numa linha de citação. E a falha com
`payload.noop` — post que sumiu, post que não aceita comentário — sai rotulada como **sem efeito**, porque
contá-la como problema da conta é o mesmo erro que o #93 já tinha corrigido no alerta.

## Rodar os testes da 9.0 de `prd-comentarios-linkedin`

| Suíte | Placar | md5 do texto rodado | Observação |
|---|---|---|---|
| `034_skill_passos_engajamento.unit.test.mjs` | **56/56** | `a3fbccd8…` (45.845 bytes) | `node 034_skill_passos_engajamento.unit.test.mjs` — roda **o arquivo**, então texto rodado = arquivo por construção. 8 canários (18, 21, 31, 33, 36, 42, 47, 50) |
| `034_skill_passos_engajamento.test.sql` | **23/23** | `b4e58495…` (26.643 bytes) | Pelo envelope `do $wrap$ … execute v_src … md5(v_src)` (#90, #110): o md5 impresso é o do arquivo salvo. Zero resíduo `_t34`, chave `false` nas 32 campanhas, ledger vazio e os 13 tetos em 30/15/8 depois |

- **O que as suítes NÃO alcançam, dito sem suavizar:** as duas leem texto e banco. **Nenhuma prova que o modelo
  vai seguir a skill** — isso é o roteiro `034_skill_passos_engajamento.roteiro.md`, executado na 10.0. E a ação
  `preview` só foi conferida **estaticamente** (contra o `index.ts`): a chamada HTTP real, com leads reais,
  também é da 10.0.
- **Nada foi publicado** e nenhuma edge foi republicada: trabalho de plugin não republica edge (`plugins/CLAUDE.md`).

### Tratamento do review da 9.0 (mesmo dia)

**Aprovado com mudanças solicitadas: 1 crítico, 7 major, 7 minor — todos tratados na mesma branch.** Os quatro
que mudaram o produto, e não só o texto:

| Achado | Por que era real | O que ficou |
|---|---|---|
| **C1** — o resumo do RF-42 imprimia `30 / 15 / 8` de cor | o teto é de `li_senders`, **por conta**, e a piloto do RF-45 roda com **5 comentários/dia**. A tela que autoriza um ato irreversível ia afirmar um número errado — tendo `cotas[].*.teto` na mão, porque a própria Fase 7b chama o status | a tabela de limites lê `{visita.teto}`, `{curtida.teto}` e `{comentario.teto}`, com **uma linha por perfil** se diferirem; a asserção **10b** reprova qualquer `30`/`15`/`8` literal dentro dela |
| **M1** — "a única ordem que o banco aceita" era **falso** | o trigger confere **três condições no instante do `update`**, não ordem: ligar numa campanha **sem sequência** passa, e um passo de comentário criado depois nunca volta a passar por ele (#128). Prometer uma trava que não existe é pior do que não ter a trava | os três docs passaram a dizer o que o banco confere **e o que não confere**; a compensação (`comentarios_sem_idioma = 0` antes de ativar) saiu da skill de tarefa e virou regra **na base**; asserções **12b** (nenhum doc promete a trava) e **10** da suíte de banco (o passo criado depois escapa do trigger e o status acusa) |
| **M2** — `motivo_parada` tem **8** valores na edge e a receita traduzia 7 | faltava `barreira_indisponivel` (a IA fora do ar), que volta com `ok:true`/HTTP 200 — o operador veria o código cru. E a asserção 38 era **de mão única**: pegava motivo citado que a edge não emite, nunca o contrário | a receita traduz os 8; a **38** virou dois sentidos e deriva os motivos da edge, inclusive o **ternário** do último `return` do `runPreview`, que escondia dois deles (sem isso a asserção media a si mesma) |
| **M3** — dois caminhos escritos de ativação não citavam o resumo | a Fase 7 termina em "ative a campanha" e a 7b vem **depois** no arquivo; a ordem no arquivo não é trava para quem lê de cima para baixo. A `§7` da receita dizia só "após confirmação explícita" | a Fase 7 abre barrando ("não ative por esta fase"), o parágrafo do go-live amarra o "sim" ao resumo, a `§7` ganhou o aviso, e a asserção **22** passou a exigir a **referência cruzada**, não a ordem |

Os outros: **M4** (o teto é por perfil e vale para todas as campanhas dele — baixar afeta as outras), **M5**
(as falas literais da coluna "Pergunte assim" ficavam fora dos detectores; `FALAS` passou a incluir célula de
tabela com aspas), **M6** (o gotcha novo foi para o **fim** da lista da base — inserir no meio renumerava o do
bloqueio e quebrava `plugins/CLAUDE.md` e a skill `bloqueio-empresas`, que apontam "gotcha 6"; asserção **53**
guarda isso), **M7** (`v2/ARQUITETURA-v3-outbound-email.md` ainda dizia "skip seguro (fase futura)"; asserção
**54** varre todo doc que diz "pulado" e exige a chave explicada por perto). Dos minors: a Fase 3c passou a ser
condicional, o README do plugin entrou na guarda dos defaults, a **parada de emergência** da `§3b (d)` passou a
ser **executada** (asserção 23 da suíte de banco: zerar `daily_comment_cap` é aceito, aparece no status e não
mexe na chave nem na campanha), a tabela de tipos do `contrato-motor.md` foi remontada (as 4 linhas novas
tinham caído no trecho órfão que a seção de análise de perfil parte ao meio — defeito antigo que a asserção 46
não via porque ali não há linha separadora), as reações ganharam o nome em português junto do código, e o
limite conhecido da conferência por **nome de segmento** (não por caminho) ficou escrito na própria suíte.

⚠️ **Uma correção do review virou asserção que reprova a versão anterior:** a **10b** falha no texto entregue
antes do review, e a **12b** falha em qualquer doc que volte a prometer a trava de ordem. É de propósito — as
duas são o canário do achado.

---

## Tarefa 10.0 — E2E, go-live, piloto e publicação do plugin (22/09, **parcial**)

⚠️ **A tarefa NÃO está fechada.** Entregues 10.1, 10.3 e 10.5, e a 10.2 sem as suítes `009`–`015` do v1. Faltam
o roteiro humano (10.4), a janela de manutenção e a piloto com a publicação (10.6–10.8), todas dependentes de
gesto humano ou de autorização explícita. **Nada foi publicado, nenhuma campanha mudou, nenhuma migration foi
aplicada**: a chave segue `false` nas 32 campanhas e o ledger, vazio.

Entregáveis: `035_e2e_passos_engajamento.test.sql` (**50/50**) e `GO-LIVE-comentarios-linkedin.md`. Uma correção
de teste na `017` (agora **56/56**). O quadro completo da regressão está no `GO-LIVE` §1.2.

**174. `raise notice` não deixa rastro neste projeto — o md5 só vira prova com `raise warning`.** A instância
está em `log_min_messages = warning` (contexto `superuser`, não dá para mudar) e o `execute_sql` do MCP não
devolve NOTICE. O envelope de #90/#110 (`do $wrap$ … execute v_src … md5(v_src)`) só produz evidência auditável
se a linha do md5 for `raise warning`; aí ela aparece em `query_logs` (`source='postgres_logs'`), com ~1 min de
atraso de indexação — não conclua "não rodou" na primeira consulta vazia. Consequência para quem escreve suíte:
**o placar e a lista de falhas têm de sair dentro do `raise exception` final**, porque qualquer `raise notice`
interno se perde. A `033` imprime o placar com `notice` e só se salva porque a exceção terminal carrega o número.

**175. Arquivo com `begin;`/`rollback;` no nível de cima não cabe no envelope.** Controle de transação não roda
dentro de `execute`. Nesses casos (hoje `032` e `033`) o que vai no envelope é **só o statement
`do $suite$ … $suite$;`**, marcas incluídas — e é por isso que o md5 registrado da `032` é de 31.478 bytes e não
do arquivo inteiro. O `raise exception` do placar já desfaz tudo sozinho.

**176. Uma suíte que fixa o corpo de uma função vira registro histórico quando o corpo muda — e tem de dizer
isso dentro dela.** A `032` fixa `md5(prosrc) = b8a9f22c…`, morto desde 21/09, quando a `033` reescreveu as
condições 15 e 18. Rodando hoje ela dá **40/44**, e está **certa** em dar. A `033` (50/50 contra `684c0890…`)
repete as mesmas provas estruturais — os 17 `union all`, o md5 do corpo vivo, as âncoras de 15/16/18, a prova
reversa até `b1671827…` e a blindagem #117 — e acrescenta as três nascidas do review: **nenhuma cobertura se
perde**. O que faltava era o marcador: a `032` ganhou cabeçalho de SUPERADA, e o `CLAUDE.md` da feature também.
Sem isso, quem rodar a regressão amanhã gasta uma hora redescobrindo o 40/44.

**177. O E2E de sistema costura pelo corpo enfileirado, e por isso disputa linhas de produção.** A `035` chama
`ob_tick(false, 1, …)` em modo **real** ~25 vezes dentro de uma transação que aborta (#51). Quando a matrícula
sintética não é a cabeça da fila — o `ob_tick` é **global** —, ele pega uma matrícula real, toma `FOR UPDATE`
nela e faz um despacho real, tudo desfeito no rollback. Nada escapa, mas enquanto a suíte roda o
`ob_tick_linkedin` vivo vai `SKIP LOCKED` nessas linhas. Duas consequências práticas: rodar **fora da janela de
envio**, e **nunca afirmar o caso pelo contador do tick** — o que prova é o estado da matrícula. O contador de
uma linha `skipped` é `skipped`; `advanced` é da linha `done`.

**178. Três armadilhas de esquema que qualquer suíte nova vai encontrar.** (a) A chave `li_engagement_steps` é
de **mão única de verdade**: depois de carregar gente, desligar passa e **religar não** — uma suíte não pode
desligá-la "só para testar" na campanha do cenário. (b) `block_company.name_norm` é coluna **GENERATED** (recusa
valor explícito, `428C9`) e `motivo` tem CHECK: só `cliente`, `empresa do grupo`, `parceiro`, `concorrente`,
`ex-cliente`, `opt-out`. (c) As transições de acompanhamento têm **lista branca estreita** de chaves de patch:
`reply_received` aceita `reply_comment_id` e `lead_replied_at`, `watch_expired`/`reply_abandoned` aceitam
`motivo`, e **todas as outras — `watch_read` inclusive — exigem patch vazio**.

**179. Uma asserção que fixa o valor de produção não prova que o código lê o valor.** O review achou a asserção
"teto lido da conta (não um número fixo)" usando **30/15/8** — exatamente o trio que as 13 contas carregam. Se o
status tivesse os tetos codificados, ela passaria igual. A regra que fica: **fixture de teste que valida "veio
do dado" tem de usar valor que não existe em produção** (a conta sintética passou a nascer com 23/11/6). Da
mesma família: uma lista de `event_type` proibidos tem de conter nomes que o motor **realmente escreve** — os
três da asserção 36 não existiam, e a proibição era vácua.

### ⚠️ Achado de produção: o cron do LinkedIn derivou (fora desta feature)

**`ob_tick_linkedin` (jobid 33) está em `*/2 * * * 1-5`**, não em `5,15,25,35,45,55`. Pelo
`cron.job_run_details`: 144 execuções/dia de 24/07 a 17/09, e **720/dia desde 21/09**; a primeira execução em
minuto fora da grade antiga foi **2026-09-18 às 20:32:00 UTC**. Ninguém desta feature mexeu nisso.

Medido nos convites reais: o **volume diário não mudou** (52–57 antes, 55 depois) — quem o limita são os tetos
diários —, mas o mesmo volume passou a sair em **62–72 min** em vez de 210–490, e a maior rajada em 10 min foi
de **5 para 13**. Para os passos novos, o freio é o espaçamento de `ob_li_reserve_engagement`, que é **por
(conta, ação)**; como `now()` é o relógio da transação, cada execução do cron consegue no máximo uma ação por
conta e por tipo, e o ritmo máximo é `max(espaçamento, período do cron)`: **visita 3,3× e curtida 2× mais
rápidas; comentário praticamente igual** (o freio de 15 min já era maior que o cron). A tabela está no
`GO-LIVE-comentarios-linkedin.md` §B3 — **é ela que precisa ir para o `CLAUDE.md` da raiz e para o contrato do
plugin se a decisão for aceitar a deriva**.

Quem pegou foi a **asserção 24 da `027`** (24/25). Ela está certa; o banco é que divergiu. Decisão pendente da
Karime: devolver o cron ou aceitar e atualizar os docs.

### A piloto do RF-45, executada em 2026-09-24/25

Campanha `Piloto passos de engajamento - Karime - Set/26` (`f0bc0147-442e-4b58-a307-d3ae7c09a7d6`), ativada às
**22:50:32 UTC** e pausada às **11:35:38 UTC do dia 25**, depois de as 4 matrículas chegarem ao fim sozinhas.
Perfil: **Karime Kumagai**, por decisão dela — sendo a conta dela, um comentário pode ser removido à mão na
hora. Leads: **4 perfis controlados** (Marine Pimenta, Wagner Lopes, Maise Mandel, Rodrigo Gardin), todos da
Luby. Cadência sem espera entre os passos, idioma **en-US**, `daily_comment_cap` 8 → **5**.

**Resultado: 4 visitas, 3 curtidas, 2 comentários publicados**, 8 descartes, 2 passos pulados com motivo, **zero
alertas**. Aproveitamento da triagem **44,4%** (9 posts, 4 aprovados), dentro da meta de 40–80%. Os dois textos
passam na reaplicação do validador do RF-36. O detalhe está em
`tasks/prd-comentarios-linkedin/10_task.md` § "A piloto do RF-45".

⚠️ A janela do mercado `br` foi aberta para 0–24h **só durante a piloto** e revertida para 9h–18h seg–sex às
11:37:40 UTC — por isso **o critério "100% dentro da janela" não foi medido** nesta rodada.

**180. Uma linha `done` NÃO significa que aquela campanha publicou.** A pré-conferência do RF-27 foi exercitada
de verdade: o passo de comentário do Rodrigo caiu no post da Febraban
(`urn:li:activity:7498558229036331009`, o mesmo da curtida viva da 3.0 do v1), que **a conta da Karime já tinha
comentado antes**. A edge achou o comentário, gravou `done` com o `comment_id` dele,
`payload.achado_por = 'pre_conferencia'`, e — como o texto encontrado diferia do que ia
sair — **substituiu o `comment_text` pelo que está de fato no ar** (`texto_divergente: true`), para a lista de
remoção do RF-41 não mentir. Isso está correto. A consequência não estava prevista: **a auditoria do RF-36 e a
taxa de resposta precisam excluir as linhas com `payload.achado_por`**, senão medem texto que a feature não
escreveu. Na piloto, `metricas.taxa_de_resposta.leads_comentados` deu **3** quando só **2** receberam comentário
daquela campanha.

⛔ **O discriminador é `payload.achado_por`, e só ele.** A linha **não** carrega `payload.posted`: esse campo
só existe no corpo da resposta HTTP da edge (`index.ts:1341` e `:1359`), nunca no registro. Até 2026-09-25
quatro documentos afirmavam o contrário, e uma auditoria escrita a partir deles (`payload->>'posted'`) devolve
zero linhas e conclui que nada foi herdado — BUG-04 do QA de 25/09.

**184. O leitor da linha herdada é que decide o que ela significa — e cada um decidiu diferente.** O QA de
2026-09-25 achou **cinco** leitores tratando a linha herdada como publicação desta campanha. Os três
corrigidos no mesmo dia:
- `ob_li_engagement_status.metricas.taxa_de_resposta` **exclui** `achado_por` dos dois lados (migration
  `ob_li_status_origem_pre_conferencia`, snapshot `036`). `aproveitamento_da_triagem` **não** exclui, de
  propósito: ele mede o funil da IA, que de fato analisou, aprovou e escreveu.
- `comentarios_publicados` ganhou **`origem`** (`campanha` | `ja_estava_no_ar`), e a skill de status, a coluna.
  Os dois tipos seguem na lista de remoção do RF-41, porque para apagar à mão os dois contam.
- O evento `li_post_commented` **já carregava** `achado_por` no payload (o evento herda o payload da linha) —
  não precisou de mudança; o que faltava era alguém dizer isso e uma asserção fixando.

**185. `done` de comentário da PRÉ-CONFERÊNCIA não agenda o acompanhamento** (`ob_li_record_engagement` **v5**,
migration `ob_li_record_engagement_nao_acompanha_herdado`, snapshot `037`; **corrigido em 01/10 pela v6 /
`039`, #187** — a condição era a presença de `achado_por` e passou a ser o valor `'pre_conferencia'`, porque o
`reconcile` grava a mesma chave num caso oposto). Antes agendava sempre, e na piloto a
thread do comentário antigo foi lida **duas vezes**: uma resposta teria virado `li_comment_reply_received` mais
um aviso no Discord dizendo "Campanha: …" e "Comentário que publicamos", as duas falsas — e ler a thread é
tratamento de dado pessoal de terceiro por um ato que não houve (a mesma razão da decisão 12). `herdado` entrou
em `c_end_motives`, o que libera o `watch_expired` a encerrar uma linha já agendada. ⚠️ **Esta frase dizia
"o que também impede o re-despacho, porque a guarda do `watch_dispatched` já consulta essa lista", e isso é
falso** (M2 do review de 01/10): aquela guarda olha `lead_replied_at`, `comment_gone_at` e `next_watch_at is
null`; quem consulta `c_end_motives` é o `watch_read`. **Quem impede o re-despacho é `next_watch_at = null`.**
A linha da piloto foi encerrada pelo **escritor único**
(#16) com `watch_expired {"motivo":"herdado"}`, nunca por `UPDATE`. Custo aceito e escrito: se o lead responder
ao comentário herdado, ninguém fica sabendo. Decisão da Karime, 2026-09-25.

**186. O texto que a campanha escreveu não se perde mais quando a pré-conferência troca o `comment_text`**
(edge `ob-li-engage` **v8**, publicada pela CLI em 2026-09-25 — 138.010 bytes, `da22f879…`, publicado =
snapshot byte a byte). Quando o comentário encontrado tem texto diferente, a edge continua trocando o
`comment_text` pelo que está **de fato no ar** (para a lista de remoção do RF-41 não mentir) — mas agora
guarda o original em **`payload.texto_que_sairia`**. Antes ele desaparecia: o texto aprovado pelo validador e
pelo juiz não existia em nenhum outro lugar do sistema, e com ele ia embora a rastreabilidade do que a máquina
produziu.
- ⚠️ **Limitado a 400 caracteres, não a 1250** — e isso é contrato, não arbitrariedade. O `payload` tem CHECK de
  2 KB e o escritor **trunca** em vez de falhar, reconstruindo o payload só com os carimbos da função. `achado_por`
  **não é carimbo**: um payload que estourasse o teto o perderia em silêncio, e com ele voltariam a taxa errada
  (#184), a origem errada e a agenda indevida (#185). Nosso texto é limitado pelo validador do RF-36 a 300
  caracteres, então 400 cabe com folga. **Nunca aumente esse número** sem antes fazer `achado_por` sobreviver à
  truncagem — e note que pô-lo em `c_stamps` **não serve**: os carimbos são tirados do patch e restaurados da
  linha, o que impediria a edge de gravá-lo. Registrado como BUG-12 em `tasks/prd-comentarios-linkedin/bugs.md`.
- ⚠️ **`comment_language` continua descrevendo o idioma do PASSO**, de propósito. Numa linha herdada ele pode
  divergir do `comment_text`. Quem conta a história é o par `origem` (#184) + `texto_que_sairia`.
- **O caminho de texto divergente não tinha teste nenhum** até 25/09 — nem Node, nem banco —, e é o que
  reescreve o registro. Agora tem: asserção **82b** da `ob-li-engage.unit.test.mjs` (183/183).

**187. `payload.achado_por` tem DOIS autores na edge, e eles querem coisas opostas — o discriminador é o
VALOR, nunca a presença da chave.** (C1 do review de 2026-10-01; migrations
`ob_li_status_herdado_so_pre_conferencia` e `ob_li_record_engagement_herdado_so_pre_conferencia`, espelhos
`038` e `039`, escritor **v6**.) O bugfix de 25/09 (#184, #185) testou `payload ? 'achado_por'`, e a edge grava
essa chave em dois casos **opostos**:

| valor | o que aconteceu | o que os leitores devem fazer |
|---|---|---|
| `pre_conferencia` (`index.ts:1298`) | a conta **já tinha** aquele comentário no post; esta campanha **não publicou nada** | fora da taxa de resposta, `origem = ja_estava_no_ar`, **sem** acompanhamento |
| `reconcile` (`index.ts:1451`) | **o POST SAIU** e deu timeout/rede/5xx; a linha virou `uncertain`, e o reconcile foi procurar. A pré-conferência **provada**, antes do POST, já havia dito que a conta não tinha comentário ali — logo o que o reconcile acha é **o nosso** | conta na taxa, `origem = campanha`, **com** acompanhamento de 14 dias |

Pela presença, a linha do `reconcile` saía da taxa pelos dois lados, aparecia na lista de remoção do RF-41
dizendo "a campanha não publicou nada" e **nascia sem agenda** — isto é, **RF-39 e RF-40 deixavam de valer em
silêncio justamente no comentário cujo envio foi incerto**. Nenhuma linha viva estava nesse caso (a única com
`achado_por` em 01/10 era a da piloto, `pre_conferencia`), então o conserto não mudou dado nenhum.
- **Valor desconhecido é tratado como "a campanha publicou"** nos três leitores: só o marcador explícito da
  pré-conferência tira uma linha do que a campanha fez. É a direção segura — o erro que sobra é contar demais
  na lista de remoção, não deixar um comentário sem acompanhamento nem fora da auditoria do RF-36.
- **Por que nenhum teste pegou:** a asserção 97 da suíte Node exercitava `reconcile → done` conferindo só
  `status` e `comment_id`, e a 38 da `031` — escrita no mesmo dia **para este assunto** — usava a fixture da
  pré-conferência. Agora a 97 fixa o valor e **captura o cenário** `comment_reconcile_achou_o_nosso` (#77), que
  a `031` reexecuta na asserção **39**: `origem = campanha`, agenda presente, denominador 5 → 6 e
  acompanhamento 1 → 2, com a linha herdada seguindo fora dos dois.
- ⚠️ **Decisão escrita, do mesmo review (M1):** `volume.comentario.concluidos` e `leads_alcancados`
  **continuam** contando a linha herdada, porque o **passo** de fato terminou. Quem separa é a lista de remoção,
  pelo `origem` — e a skill de status passou a escrever a diferença na mesma linha ("3 toques concluídos, dos
  quais 1 já estava no ar ⇒ 2 publicados"), senão a mesma tela mostra 3 no volume e 2 na taxa sem explicação.
- ⚠️ **Correção de registro (M2):** o cabeçalho do `037` e o contrato #185 diziam que `herdado` em
  `c_end_motives` "impede o re-despacho, porque a guarda do `watch_dispatched` já consulta essa lista". **É
  falso:** essa guarda olha `lead_replied_at`, `comment_gone_at` e `next_watch_at is null` — quem consulta
  `c_end_motives` é o `watch_read`. Quem impede o re-despacho é **`next_watch_at = null`**, que o
  `watch_expired` grava e que a fila do cron nunca seleciona. O comportamento sempre esteve certo; o registro é
  que estava errado — e é dele que sai o próximo patch (#168).

**181. `net._http_response` não é fonte de verdade sobre um passo — o ledger é.** Uma resposta sem status
(timeout de 5.000 ms) apareceu durante a piloto e foi atribuída ao ramo de engajamento; estava **errado**.
`ob_li_engage_step` chama a edge com `timeout_milliseconds = 120000` e `ob_li_comment_watch` com `150000`;
**5.000 é o default do `pg_net`**, então aquele pedido era de outro subsistema. A tabela é global e mistura todo
o tráfego do motor. Quem diz se o passo deu certo é `ob_li_engagements`.

**182. O ritmo real é mais conservador que o configurado.** Com o cron em `*/2` e o espaçamento por
(conta, ação), as 4 visitas saíram em ~22 min em vez dos 3 min de espaçamento, porque cada execução consegue no
máximo **uma ação por conta e por tipo** e a matrícula adiada volta com jitter. A piloto inteira (4 pessoas ×
3 passos) levou **~1h26**. É o número a usar para estimar quanto tempo uma campanha de engajamento leva.

**188. `422 errors/invalid_recipient` é do LEAD: pula a visita, não adia nem trava a conta** (bugfix de
2026-12-21, ficha `tasks/prd-comentarios-linkedin/bugfix_invalid_recipient.md`). Em 11/12 e 15/12/2026 a Unipile
respondeu a uma **visita** da conta `Y8rpPa1ITSiXbNEg812hpg` com `422 {type:"errors/invalid_recipient", title:"Recipient
cannot be reached", detail:"Make sure that the recipient ID is valid and that the corresponding profile is not
locked."}`. O `type` não estava no contrato (#125) e caiu no 4xx desconhecido da decisão 5: `requeue` + trava do dia
da visita na conta + `li_engage_error` com "A CONTA RECUSOU" e "RESPOSTA NOVA DA UNIPILE"; no dia útil seguinte, a
mesma visita deu o mesmo 422 e virou `failed` `li_engage:422_desconhecido`. A conta parou de visitar às 15:37 e às
15:05 UTC (14 visitas num dia de ~30), e o alerta fechou "sem prova de solução". Foram os **dois únicos** adiamentos
`422_desconhecido` do histórico — e o erro era do perfil, não da conta.
- **Classificação:** `classifyLeadFailure` (status 422 **e** esse `type`, nada mais) → origem `lead` no
  `classifyEngageError`, sem `deferClass` e sem grito. Fica fora do `classifyPostFailure`, porque o `reconcile` e a
  `watch` o usam para decidir "o post sumiu", e fora do `classifyLiError`, cuja cópia segue idêntica à da
  `unipile-push` (#125, asserção 107).
- **Visita:** `skipped` com `profileNotFoundPatch` — família `nao_avaliavel`, motivo `li_engage:perfil_nao_encontrado`,
  `payload {http:422, type:"errors/invalid_recipient"}` —, o mesmo destino do `404 resource_not_found`. O motivo é o
  existente de propósito: a base do plugin já o traduz ("não consegui abrir o perfil dessa pessoa", que é o que
  aconteceu), e um motivo novo sem tradução repetiria o BUG-06. Quem precisa separar os dois lê `payload.type`.
  `skipped` e não `failed`: a 5.0 pula o passo nos dois casos (linhas 3 e 3b do #144), mas `skipped` não grava evento
  e fica fora do `li_engage_error` por construção. **A visita pulada consome 1 das 30 visitas do dia da conta**, como
  o 404 de perfil inexistente já consumia: a reserva (`ob_li_reserve_engagement`) acontece antes do disparo e só cresce,
  e a Unipile foi de fato chamada. O "usado" do status mostra isso.
- **Curtida e comentário** (o `type` nunca apareceu neles; a regra é a mesma por ser do lead): `failed` com
  `payload.noop = invalid_recipient` e o mesmo motivo/família. O `noop` tira o evento (`li_engage_failed`) da taxa do
  alerta (#93). **O preparo seguinte do mesmo passo pula o passo** (`skipped` `perfil_nao_encontrado`, `payload.origem
  = invalid_recipient`) ao achar essa linha (`stepHasUnreachableLead`), **antes** de ler o LinkedIn: sem listar posts,
  sem IA e sem outra reserva de ação. Sem isso (review M1), com a leitura de posts ainda em 200, o passo escolheria
  outro post e gastaria triagem, redator, juiz e mais uma vaga do dia, até o teto de 3 posts tentados. A consulta só
  roda quando o passo já tem linha `failed`, e só a `noop=invalid_recipient` encerra: um `invalid_post` segue para o
  próximo post como antes.
- **Leitura do preparo** (`readFailure`): origem `lead` vira pulo `perfil_nao_encontrado`, como o 404 — tanto no
  lookup do perfil quanto na listagem de posts. Antes era no-op `lookup_indisponivel`/`posts_indisponivel`, e a 5.0
  dispararia o preparo de novo, reservando leitura a cada vez. A **prévia** (`preview`) usa o mesmo `readFailure`: o
  lead passa a sair como `sem_exemplo` `perfil_nao_encontrado` em vez de `lookup_indisponivel`. `reconcile` e `watch`
  não mudam (só leem `shout` e `limite_429`, e a origem `lead` não grita, como a antiga classe).
- **Alerta `li_engage_error`:** nada mudou no detector. Ele conta `li_engage_failed` sem `noop` e
  `li_engage_deferred` com `conta_recusou`; o `invalid_recipient` não gera nenhum dos dois. Visita pulada também não
  entra no denominador (só `li_profile_visited`/`li_post_liked`/`li_post_commented` entram). O "RESPOSTA NOVA DA
  UNIPILE" continua abrindo na 1ª ocorrência para qualquer **outro** 4xx de `type` desconhecido.
- **Fora do escopo, registrado:** o **convite** do mesmo lead falhou depois por `li_max_attempts` na `unipile-push`,
  onde o `classifyLiError` dá `unknown` para esse `type`. Mudar lá é outra edge e outra decisão.
  **Resolvido no #189** (a `unipile-push` ganhou a mesma regra, sem tocar o `classifyLiError`).
- Prova: Node `ob-li-engage` **191/191** (112c–112j novas; 6 delas reprovam contra o código antigo, a 112e e a
  112j passam nos dois de propósito) e **90/90** mutantes (+9). Rollback: `edge-functions/ob-li-engage/index.v20.rollback.ts` (md5 `da22f879…`, a versão 20 da
  plataforma).

**189. `422 errors/invalid_recipient` também é do LEAD na `unipile-push`: no lookup, no convite e na mensagem, o 2º
erro SEGUIDO encerra a matrícula** (bugfix de 2026-12-21, ficha `fase2/bugfix_unipile_push_invalid_recipient.md`, com o
review ao lado; marco v28 da edge, **pronto e NÃO publicado**). Os dois leads do #188 chegaram ao convite e terminaram em
`li_max_attempts`. Medido: o 422 veio do **lookup** do perfil (ficha com `network_distance` nulo, nenhum passo postado),
**6 lookups por lead** em ~20 min (16/12 e 18/12), **0 fichas** do balde e 0 cota (o lookup vem antes do
`ob_li_reserve_action`).
- **Histórico, sem viés (review M1):** as 28 fichas de antes da v27 com o corpo `invalid_recipient` são, por construção,
  as que nunca resolveram (um lookup bem-sucedido sobrescrevia o corpo) — mostram só que, quando persiste, persiste
  (mediana 56 dias). A amostra sem viés é a de depois da v27: **26** lookups 422, **25** terminaram em `li_max_attempts`
  (≈125 lookups inúteis) e **1** (Talent Pool, 24/11) resolveu no ciclo seguinte, com `type` irrecuperável. **Por isso a
  dona escolheu encerrar no 2º erro seguido, não no 1º.**
- **Regra:** `classifyLeadFailure` — **cópia byte a byte** do da `ob-li-engage` (status 422 **e** esse `type`, nada mais)
  — consultado no `applyFailurePolicy` **antes** do `classifyLiError`, que fica idêntico nas três edges (#125, asserção
  107). 1ª ocorrência: caminho de hoje (`attempts+1`, nova tentativa no próximo ciclo) com a marca
  `'<ação> 422 [invalid_recipient]'` na ficha. 2ª com a marca ainda lá: encerra. Um **sucesso** do provedor entre as duas
  apaga a marca (só ela; o sucesso não limpava `error_reason`), e **outro erro** a sobrescreve: a próxima volta a ser a 1ª.
- **Encerramento:** ficha `attempts=6` (trava independente: se o resto falhar, o backstop fecha sem nova chamada);
  matrícula `error` com `li_<ação>_422_profile_unreachable` e `next_run_at` nulo **só se** ainda `active`/`waiting`; **um**
  `enrollment_error` com `payload.motivo` (o genérico do `logOb` não grava junto, review m1). A matrícula do lookup vem da
  ficha. `li_lookup_422_profile_unreachable` é o valor que já existia (11 matrículas da Talent Pool, 11/11). A tradução
  está no `contrato-motor.md` do plugin (gotcha 15); o `send_error:linkedin` do detector conta igual e só pode mudar o
  "ex:" do texto.
- **Diagnóstico:** o rótulo `[unknown]` da ficha passa a levar o `type` (`[unknown:errors/xyz]`, `[a-z0-9_/.-]`, ≤ 60). Nada
  parseia `li_outbox.error_reason` (o `ob_eng_tick` lê o rótulo do ledger de curtida, que não muda).
- **Sem mudança:** outro `type`, outro status, 429/5xx, `cannot_invite_attendee`/`no_connection`, sucesso, `withdraw` e o
  `react` da rotina v1 — provados iguais ao publicado (v44).
- **Riscos registrados:** um `invalid_recipient` que dure mais de um ciclo (3–5 min) e depois passe seria encerrado
  (reversível à mão); encerramento e atividade não são atômicos (review m2); a edge vira a segunda escritora de
  `ob_enrollments.status` (padrão novo, aceito).
- Prova: `fase2/unipile-push.unit.test.mjs` **25/25** (8/25 contra o publicado), **23/23** mutantes; `ob-li-engage`
  191/191 e 90/90, `ob-eng-scan-posts` 67/67. Só a `unipile-push` precisa ser republicada (`455e9b1f…`, 34.801 bytes;
  rollback `fase2/edge-functions/unipile-push/index.v44.rollback.ts`, `37d781f2…`).
