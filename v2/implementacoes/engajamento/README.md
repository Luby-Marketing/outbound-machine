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

`fired` não é invenção: é o que `ob_bounce_watch` e `ob_bounce_guard` já usam para alerta **one-shot**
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

**53. A supressão de runtime é uma FUNÇÃO só (`ob_eng_lead_suppression`), não uma cópia.** Duas cópias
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
aí está a armadilha: **`ob_bounce_watch` e `ob_bounce_guard` também gravam `transition='fired'`
nessa tabela** (39 linhas quando a 8.0 começou). Uma varredura por `transition='fired'` postaria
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
