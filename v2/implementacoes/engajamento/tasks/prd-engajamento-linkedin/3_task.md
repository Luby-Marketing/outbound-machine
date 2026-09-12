# Tarefa 3.0: Executor `unipile-push` — ações `react`/`unreact`

## Visão geral

Estender a edge `unipile-push` (Deno, arquivo único) com a ação de escrita **`react`** (POST `/api/v1/posts/reaction`), gravando **atomicamente no ledger `ob_eng_actions`** (RF-04, RF-15). É o componente isolável e testável **antes** do motor.

> **Como a tarefa terminou diferente do que começou.** A 3.0 foi escrita para entregar `react` **e**
> `unreact` (RF-11). O teste real (3.6b, abaixo) provou que o `DELETE .../reactions` da techspec **não
> existe** nesta instância, e em 2026-09-09 o usuário decidiu **tirar o RF-11 do escopo do v1**. A
> entrega final é: `react` provado ponta a ponta, e `unreact` como **recusa explícita** na edge v30.
> Não existe conta sandbox (contrato #19) — o teste real usou contas da Luby, com autorização.

<skills>
### Conformidade com skills

- **`context7`** — contrato exato da API Unipile (endpoints de reação/undo, strings de `reaction_type`). **Verificar no build** a inconsistência `linkedin_insightful` vs `insighful` da doc do provedor.
- **`supabase`** — `deploy_edge_function`, Edge Secrets, Vault.
- **`vitest`** / **`testing-boss`** — mock só do fetch Unipile; classes de erro; guarda de idempotência.
- **`outbound-campaigns:motor-outbound-base`** — reúso de `classifyLiError`, gate `x-li-secret`, padrão das edges.
</skills>

<requirements>
- Implementar `action:'react'` e `action:'unreact'` com o contrato de entrada de `techspec.md` § "Principais interfaces" (`ReactBody`), incluindo `routine_id/target_id/lead_id/account_id/post_id/reaction_type`.
- **Conta fixa do lead** (`account_id`) sempre respeitada (RF-06) — o executor não escolhe conta.
- Gravar no ledger `ob_eng_actions`: `react` → `status='reacted'` + `reacted_at` + `post_id/post_url`; `unreact` → `status='undone'` + `undone_at`; falha → `status='failed'` + `error_reason`.
- **Idempotência:** respeitar `UNIQUE(target_id, post_id)` como guarda (não duplicar reação; segunda tentativa é no-op registrado).
- Ações de escrita **travadas por `x-li-secret == LI_PUSH_SECRET`** (igual a invite/message).
- Reusar **`classifyLiError`** (transiente × permanente + backoff). "Sem post"/"perfil não encontrado"/"conta indisponível" = **no-op registrado**, sem lançar erro (RF-15).
- Espelhar eventos em `ob_activities` (`li_post_reacted`, `li_reaction_undone`, `li_react_failed`).
- Confirmar as 6 `reaction_type` suportadas (`linkedin_like|celebrate|support|love|insightful|funny`).
</requirements>

## Subtarefas

- [x] 3.1 Ler o `unipile-push.index.ts` atual e mapear onde plugar as novas ações sem regredir invite/message.
- [x] 3.2 Implementar `react` (POST reaction) com gravação no ledger e espelho em log de eventos.
- [x] 3.3 ~~Implementar `unreact` (DELETE reaction) marcando `undone`.~~ **Implementado e depois retirado**: a 3.6b provou que a rota não existe nesta instância e o RF-11 saiu do escopo do v1 (2026-09-09). Hoje o `unreact` é **recusa seca** (`501`, sem chamar o provedor, sem escrever no ledger) — edge v30. Nada marca `undone`.
- [x] 3.4 Ligar `classifyLiError` + tratamento no-op dos casos "sem ação" (RF-15).
- [x] 3.5 Validar strings de `reaction_type` contra a doc Unipile; resolver `insightful`/`insighful`.
- [x] 3.6a Deploy em `nearsmart` e snapshot espelhado em `fase2/` — **v28** (implementação) → **v29** (correções do review) → **v30** (`unreact` vira recusa, RF-11 fora de escopo). Os dois snapshots estão byte a byte idênticos ao que está no ar.
- [x] 3.6b **Teste real contra a Unipile** — executado em 2026-09-09 com o `social_id` fornecido pelo usuário (`urn:li:activity:7498558229036331009`). `react` **provado** (`201`, ledger, idempotência sem 2ª chamada); `unreact` **reprovado em 11 formas**, o que derrubou o RF-11. Resultado completo na seção *3.6b executada* abaixo. ⚠️ Deixou **uma curtida viva** para remover à mão.

## Detalhes de implementação

Contrato e endpoints em `techspec.md` § "Principais interfaces", § "Endpoints da API" e § "Pontos de integração". Modificar `../../../../../v2/implementacoes/fase2/unipile-push.index.ts` (reúso de `classifyLiError`). **Não reproduzir a implementação** — seguir a spec e o padrão das ações existentes.

## Critérios de sucesso

- `react`/`unreact` executam contra sandbox Unipile e gravam a linha correta no ledger (1 linha por post/lead).
- Reagir ao **mesmo** post 2× não cria 2ª linha nem 2ª chamada efetiva (idempotência provada).
- Chamada sem `x-li-secret` válido → **401** (fail-closed). *Corrigido de 403 para 401 na implementação: 401 é o padrão do motor para `invite`/`message` e é o que o código faz. 403 fica só para `LI_PUSH_SECRET` ausente na edge, que é outra situação.*
- Casos "sem post"/"perfil não encontrado" → ledger/status registram no-op, **sem** erro propagado (RF-15).
- Invite/message continuam funcionando (sem regressão).

## Testes da tarefa

- [x] **Testes de banco** — **61/61 PASS** (`engajamento/004_005_executor.test.sql`): gravação no ledger para sucesso/falha, `UNIQUE(target_id, post_id)` como guarda, idempotência sequencial, não-rebaixamento, undo, RLS/grants, LGPD e as invariantes vindas do review.
- [x] **Testes de integração HTTP** — 16 cenários contra a edge implantada (gate, validações, RF-06, dry-run, idempotência sem 2ª chamada, e as 3 guardas críticas do review). Registrados nas tabelas acima.
- [ ] **Testes unitários da edge (`*.test.ts`)** — **não feitos, e é dívida consciente (M-5 do review).** Não há runtime Deno neste ambiente para escrever/rodar, e extrair `v1Reaction`/`v2Reaction`/`reactionNoop`/`classifyLiError` para um módulo testável quebra a convenção "edge = arquivo único" do motor — decisão que vale tomar junto com a 4.0. *(O gatilho original desta dívida — "obrigatório antes de simplificar o `unreact`" — caiu com o RF-11: o `unreact` virou recusa seca na v30 e não tem mais lógica a testar. A dívida **continua de pé** pelo `react`: `v1Reaction`, `reactionNoop` e `classifyLiError` decidem se uma reação irreversível acontece, e hoje nada os testa automaticamente.)*
- [ ] **Testes E2E** — n/a isolado (entra no fluxo da 10.0).

## Arquivos relevantes

- `../../../../../v2/implementacoes/fase2/unipile-push.index.ts` — **modificar** (ações `react`/`unreact`, `classifyLiError`).
- `../../../../../v2/implementacoes/deno.json` — pins de import compartilhados.
- Tabela `ob_eng_actions` (Tarefa 2.0) — destino do ledger.
- `techspec.md` § "Principais interfaces" / "Pontos de integração" — contrato.


---

## Descobertas contra a API real (2026-09-09) — a techspec errou 3 pontos

Verificado na doc do provedor, **não** de memória. Estes viram contrato para as tarefas 4.0–7.0.

| Techspec dizia | Realidade |
|---|---|
| `unreact` = `DELETE /api/v1/posts/{post_id}/reactions` | A referência da **v1 não tem rota de remover reação** — só `addpostreaction` e `listallreactions`. Remover só existe na **v2**: `DELETE https://api.unipile.com/v2/{account_id}/posts/{post_id}/reactions` com body `{reaction}`. O `unipile-push` é 100% v1. |
| `reaction_type` = `linkedin_like`… no fio | A **v1 usa o valor nu**: `like, celebrate, support, love, insightful, funny`. O prefixo `linkedin_*` é vocabulário da **v2**. O banco guarda `linkedin_*` (CHECK da 2.0), então a edge **traduz** nos dois sentidos. |
| `post_id` = "id base64 do post" | A doc é explícita: o LinkedIn tem **vários ids para o mesmo post** e só o **`social_id`** (`urn:li:activity:...`) é confiável em interação. **A 4.0 tem de gravar o `social_id`** — com o id curto o dedup racha e o undo não acha o que remover. |

**`insightful` × `insighful`:** o typo é **real na v2** (a doc grafa `linkedin_insighful` de forma consistente).
Na **v1** é `insightful`, correto. Como o nosso vocabulário é `linkedin_insightful`, o typo só apareceria se
usássemos a v2 — por isso a edge tem `v2Reaction()`, que injeta o typo de propósito. **Não "corrija".**

Como a v1 pode ter a rota de remover sem documentar (o `GET .../posts/{id}/reactions` existe), o `unreact`
tenta **v1 → v2-dsn → v2-shared** e grava em `ob_eng_events.payload.variant` qual funcionou. Tentar é
inofensivo (remover reação inexistente não apaga nada). **Quando o teste real disser qual é a boa, simplificar.**

Outros achados:
- **Não existe conta sandbox.** As 13 `li_senders` são perfis reais de pessoas em uso no outbound ao vivo.
  O teste real foi autorizado com **Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`, br, `active=false`) reagindo
  em post de **Rodrigo Gardin** — ambas contas da própria Luby.
- **A conta da Karime está conectada** (lookup do Rodrigo por ela: `200`, `provider_id`
  `ACoAAAjTxMMBB3c3I-J6YaPvqXaHEC7MSO38xHQ`, `FIRST_DEGREE`). DSN: `api50.unipile.com:18017`.

## Desvio de escopo: `ob_activities` não aceita evento de engajamento

`ob_activities.enrollment_id` e `campaign_id` são **NOT NULL** com FK para `ob_enrollments`/`ob_campaigns`.
Uma rotina **standalone** (RF-02) não tem nem um nem outro — o requisito "espelhar em `ob_activities`" é
**impossível** como escrito.

Decisão (aprovada pelo usuário em 2026-09-09): **tabela própria `ob_eng_events`**, append-only, em vez de
afrouxar os NOT NULL de uma tabela viva com ~137k linhas lida por `ob_tick` e 3 views do motor. Além do
risco menor, resolve o **contrato #11 do README**: como o ledger é reescrito por UPDATE no retry, a taxa de
falha da 8.0 precisa de um histórico imutável — que é exatamente o que esta tabela é.

## Escrita atômica: RPC `ob_eng_record_action`

O CLAUDE.md exige gravar o `post_id` **atomicamente no sucesso**. Pelo PostgREST cada tabela é um HTTP
separado: se a edge grava o ledger e morre antes de atualizar o contador, o estado fica torto. A RPC faz
**ledger + contador do target + evento** na mesma transação, e é onde o CLAUDE.md manda a regra de negócio
morar (plpgsql; edge = adaptador fino). A 4.0 reusa a mesma RPC com `outcome='screened_out'` — não deve
existir um segundo caminho de escrita do ledger.

Duas regras que ela encoda:
- **Nunca rebaixa `reacted`/`undone` para `failed`.** Um erro tardio apagaria a única prova de que há
  curtida a desfazer no LinkedIn.
- **Sucesso limpa a sentinela do target** (contrato #4): sem isso o lead que estava `no_posts` e voltou a
  publicar fica em `leads_no_post` para sempre.

## Resultado dos testes

**Banco — 57/57 PASS** (`engajamento/004_005_executor.test.sql`), sem resíduo. Cobre idempotência, contador
por lead, não-rebaixamento, undo preservando `reacted_at`, limpeza de sentinela, append-only, RLS/grants e o
caminho LGPD.

Um defeito real foi pego pelo próprio teste (nº 51): a versão inicial de `ob_eng_events` cascateava a erasure
pela FK **composta** `(target_id, lead_id) → ob_eng_targets`, o que conflita com a FK `NO ACTION` irmã (as
duas apontam para a mesma tabela) e fazia o `DELETE` do lead falhar com `23503`. Corrigido em
`ob_eng_events_lead_cascade_fix`: o cascade vem **direto de `ob_leads`**, exatamente como no ledger.

**Edge (HTTP, sem tocar no LinkedIn) — 10/10:**

| Cenário | Resultado |
|---|---|
| `react`/`unreact` sem `x-li-secret`, e com segredo errado | `401` fail-closed, antes de qualquer chamada ao provedor |
| `reaction_type` inválido (`linkedin_insighful`) | `400` com a lista dos 6 válidos |
| Sem `routine_id`/`target_id`/`lead_id`/`post_id` | `400` |
| `target_id` inexistente | `404` |
| Conta ≠ conta fixa do lead | `409` (RF-06 barrado) |
| DRY-RUN `react` `linkedin_like` | `POST …/api/v1/posts/reaction` com `reaction_type:"like"` |
| DRY-RUN `react` `linkedin_insightful` | `reaction_type:"insightful"` (tradução v1 provada) |
| `unreact` sem linha no ledger | `200 {noop:"nothing_recorded"}` (RF-15) — *comportamento da v28/v29* |
| `react` em post já reagido | `200 {skipped:"already_reacted"}` — **sem 2ª chamada ao provedor** |
| DRY-RUN `unreact` | as 3 rotas candidatas, na ordem — *comportamento da v28/v29* |

> As duas linhas marcadas descrevem a **v28/v29** e **não valem mais**. Na **v30** o `unreact` recusa
> sempre, em `501`, antes de ler o banco. Reconferido em produção depois do deploy: `unreact` → `501`
> `unreact_out_of_scope_v1` · `react` com rotina pausada → `200 {noop:"routine_paused"}` · ação
> inválida → `400` já **sem** `unreact` na lista · ledger e eventos inalterados.

## ✅ Pendência (3.6b) — resolvida em 2026-09-09

*Estava bloqueada por falta de um `social_id` de publicação: nenhuma edge implantada lista posts de um
usuário (isso é a `ob-eng-scan-posts` da 4.0), a `ob-profile-insights` busca os posts mas **descarta o
id** no mapeamento, e `linkedin_top_posts` está vazia.*

**Destravou pela saída (a):** o usuário informou a URL do post e o `social_id` saiu do id dela —
`urn:li:activity:7498558229036331009`. O round-trip rodou e o resultado está na seção *3.6b executada*
logo abaixo: `react` provado, `unreact` reprovado em 11 formas, RF-11 retirado do escopo do v1.

**Fica como contrato para a 4.0:** a varredura tem de gravar o `social_id`, não o id curto — e é ela
que passa a ser a fonte desse id no fluxo normal.


---

## Resposta ao review (`3_task_review.md`) — aplicada em 2026-09-09

O review foi **MUDANÇAS SOLICITADAS**: 3 críticos, 6 major, 5 minor. Todos os críticos e os
major de código foram corrigidos; edge redeployada como **v29**, RPC como
`ob_eng_record_action_v2`.

O padrão dos três críticos era o mesmo — **guardas que falhavam abertas** num subsistema que
aciona contas de LinkedIn reais — e é exatamente a lição que o `CLAUDE.md` já registrava sobre
o poller IMAP: *fallback silencioso vira diagnóstico errado permanente*.

| # | Defeito | Correção | Provado por |
|---|---|---|---|
| **C-1** | `unreact` devolvia `200 {ok:true}` quando nenhuma rota confirmava, com a **curtida ainda viva** no post do prospect — dizia "desfeito" na única ação que o `CLAUDE.md` manda confirmar | No undo não existe no-op de sucesso: sempre `502 {ok:false, undone:false}` + rastro das rotas. Campo **`undone`** agora é explícito em *todo* retorno, e é o que a skill (9.0) deve ler | `unreact` real → `502`, `undone:false`, `tried:[v1 404, v2-dsn 404]`, e o ledger **continua `reacted`** (direito de desfazer preservado) |
| **C-2** | RF-06 era *fail-open* com `assigned_account_id IS NULL` — estado que a `003` declara suportado e que é a janela da redistribuição do RF-12 | Sem conta fixa não há reação: `noop:"no_assigned_account"` | conta nula → `{ok:true, noop:"no_assigned_account"}`, sem tocar o provedor |
| **C-3** | Nada lia `ob_eng_routines.status` nem `ob_eng_targets.status`: a parada de emergência do `CLAUDE.md` não alcançava o que o `pg_net` já tinha enfileirado (drena ~2 min depois, em rajada) | `react` exige rotina **e** target `active`. *(A assimetria que deixava o `unreact` valer com a rotina pausada morreu com o RF-11 na v30 — hoje o `unreact` recusa sempre.)* | rotina `paused` → `noop:"routine_paused"`; target `stopped` → `noop:"target_stopped"` — **reconferido na v30** |
| **M-1** | `reactions_done` contava em dobro sob concorrência (leitura antes do upsert, READ COMMITTED) | Contador **derivado** do ledger (`count(*)`), não incrementado — exato e imune à corrida | teste 61 |
| **M-2** | `401/403` cru virava `account_unavailable`: uma `UNIPILE_API_KEY` rotacionada marcaria **todo** lead como "conta indisponível" e mandaria reconectar contas sadias | Só é no-op por lead o que o **provedor** identifica como problema daquela conta; 401/403 sem tipo sobe como erro | inspeção; o caminho 401 deixou de existir com a remoção da `v2-shared` |
| **M-3** | Sucesso no provedor + falha na RPC não deixava rastro em lugar nenhum (`row` é sempre null aqui, então o `catch` global não gravava nada) — reação viva e invisível. E o CHECK de tamanho do **payload de log** podia abortar a transação e **descartar a linha do ledger** | `console.error` com `post_id`/conta antes de propagar; e a RPC **trunca** o payload em vez de deixar o CHECK derrubar o ledger | testes 59 e 60 |
| **M-4** | A RPC aceitava `undone` sem linha prévia e **fabricava `reacted_at`**: consumia `daily_react_cap` de uma conta viva e bloqueava o `react` daquele post para sempre | `raise exception` (22023). A invariante mora na RPC porque o contrato #16 a declara caminho único — a 4.0/6.0 herdam | teste 58 |
| **M-6** | README: contrato #11 (da 2.0) mandava a taxa de falha sair de `ob_activities`, contradizendo os #17/#20 que a 3.0 acrescentou | #11 reescrito apontando para `ob_eng_events` | — |
| **m-1** | Variante `v2-shared` mandava a chave da instância dedicada para `api.unipile.com` — só sabia produzir 401, e era esse 401 que disparava o C-1 | **Removida.** Restam `v1` e `v2-dsn`, ambas no DSN configurado | — |
| **m-2** | Sem timeout no laço de variantes | `AbortSignal.timeout(15000)` nos fetches novos | — |
| **m-3** | `already_reacted` gravado como nosso podia ser curtida manual do dono da conta | `payload.origin='pre_existing'` para o RF-14 diferenciar | — |
| **m-4** | Critério dizia 403, código faz 401 | Critério corrigido (o código estava certo) | — |
| **m-5** | Bookkeeping dos checkboxes | Corrigido | — |

**Não corrigido, de propósito:** **M-5** (testes unitários `*.test.ts` da edge) — ver a seção
*Testes da tarefa*. É dívida registrada, e o review tem razão de que ela precisa ser paga
**antes** de alguém simplificar o `unreact` para uma rota só.

O review também confirmou, contra o banco vivo e não contra os docs, o que mais importava não
quebrar: **`invite`, `message`, `withdraw` e `lookup` estão intactos** (a v28 implantada era
byte-idêntica ao snapshot, e os blocos antigos não foram tocados), a segurança está limpa (RLS,
grants, `SECURITY DEFINER` com `search_path`, zero advisors novos) e `get_advisors(security)`
não retorna nenhuma menção a `ob_eng*`.

### Dado novo para a 3.6b

No teste real do `unreact`, **as duas rotas devolveram `404`** para um post inexistente:

```
v1     : DELETE {DSN}/api/v1/posts/{social_id}/reactions?account_id=...  -> 404
v2-dsn : DELETE {DSN}/api/v2/{account_id}/posts/{social_id}/reactions    -> 404
```

Isso **não** decide nada: 404 é ambíguo entre "a rota não existe" e "não há reação nesse post"
— e o post era falso. Só um `social_id` real, com reação real feita antes, separa os dois casos.


---

## 3.6b executada — e o resultado tirou o RF-11 do v1

Rodada em 2026-09-09 com a conta **Karime Kumagai** (`WFlzk3F2QFi2V9_nfDJyLA`) no post
`urn:li:activity:7498558229036331009` do **Rodrigo Gardin**, ambos da Luby, autorizados pelo usuário.

### O que funcionou — o `react` está provado ponta a ponta

| Passo | Resultado |
|---|---|
| `react` real | **`201` da Unipile.** Ledger `reacted`, `reactions_done=1`, `last_reacted_on` no fuso da conta, evento `li_post_reacted` com `payload {api:v1, http:201}` |
| Tradução do vocabulário | `linkedin_like` → `like` no fio, confirmada contra a API real |
| `post_id` = `social_id` | Aceito pela API; a leitura de controle devolve a reação com o mesmo `urn:li:activity:…` |
| Idempotência | 2º `react` no mesmo post → `skipped:"already_reacted"`, **sem 2ª chamada ao provedor** |

### O que NÃO existe: remover reação

O `unreact` falhou, e a investigação foi até o fim. **Onze formas testadas, todas contra um post
que comprovadamente tem a nossa curtida** (a leitura de controle
`GET /api/v1/posts/{urn}/reactions` devolve `PostReaction value:"LIKE"` de "Karime Arrigo Kumagai"):

| Tentativa | Resultado |
|---|---|
| `DELETE {DSN}/api/v1/posts/{urn}/reactions` | `404 Cannot DELETE …` |
| `DELETE {DSN}/api/v1/posts/{id_curto}/reactions` | `404 Cannot DELETE …` |
| `DELETE {DSN}/api/v1/posts/reaction` (body e query) | `404 Cannot DELETE …` |
| `DELETE {DSN}/api/v2/{acct}/posts/{urn}/reactions` | `404 Cannot DELETE …` |
| `DELETE {DSN}/v2/{acct}/posts/{urn|id_curto}/reactions` | `404 Cannot DELETE …` |
| `DELETE https://api.unipile.com/v2/{acct}/posts/{urn}/reactions` | **`401 Invalid API Key`** |
| `POST /posts/reaction` **sem** `reaction_type` (a doc marca opcional) | `201 ReactionAdded` — **não limpa**, curtida continua |
| `POST` com `reaction_type` `none` / `""` / `null` | `400 invalid_parameters` |
| `POST` a mesma reação de novo (toggle?) | `201 ReactionAdded` — **não é toggle**, curtida continua |

O `404` aqui é do roteador (`{"message":"Cannot DELETE /...","error":"Not Found"}`), ou seja
**rota inexistente** — não é "reação não encontrada". E o `401` do host compartilhado confirma que a
chave desta instância dedicada não vale em `api.unipile.com`.

**Conclusão: a Unipile v1 nesta instância não tem como remover uma reação.** A premissa do PRD
(*"Desfazer é viável: o Unipile suporta remover/descurtir reação, o que habilita o desfazer do v1"*)
é **falsa** para a instância que o motor usa. A remoção só existe na **v2**, num host onde a nossa
chave não autentica.

### Consequência imediata: há uma curtida viva para remover à mão

A curtida da Karime no post do Rodrigo **continua no LinkedIn** e não sai por API. A rotina de teste
foi **deixada no banco de propósito**, pausada e renomeada
`_eng3_real_36b_CURTIDA_VIVA_REMOVER_A_MAO` — apagar o ledger seria exatamente o *"linha perdida =
reação que nunca mais se desfaz"* que o `CLAUDE.md` proíbe. Depois de descurtir no LinkedIn, limpar com:

```sql
delete from ob_eng_events   where routine_id='066443b8-1f52-4ffd-b398-bb64ca3dfb61';
delete from ob_eng_actions  where routine_id='066443b8-1f52-4ffd-b398-bb64ca3dfb61';
delete from ob_eng_targets  where routine_id='066443b8-1f52-4ffd-b398-bb64ca3dfb61';
delete from ob_eng_accounts where routine_id='066443b8-1f52-4ffd-b398-bb64ca3dfb61';
delete from ob_eng_routines where id='066443b8-1f52-4ffd-b398-bb64ca3dfb61';
delete from ob_leads where last_name like '%_eng3_real%';
```

### ✅ Decisão de produto tomada em 2026-09-09: **tirar o RF-11 do escopo do v1**

Os quatro caminhos que estavam na mesa eram: (1) migrar o motor para a API v2 da Unipile, (2) pedir
à Unipile a rota nesta instância dedicada, (3) **tirar o RF-11 do v1 e ajustar o PRD**, (4) desfazer
manual assistido. **O usuário escolheu o (3).**

O que foi feito em consequência — tudo aplicado, não é plano:

| Artefato | Mudança |
|---|---|
| `prd.md` | RF-11 marcado como **removido** (número **reservado**, não reaproveitar); premissa "Desfazer é viável" **corrigida** para o que a API realmente faz; entrada nova em *Fora do escopo* com motivo, substituto e o que reabre o tema; RF-10/RF-14/RF-16 e a seção de UX reescritos para não sugerir reversão; meta "parada e desfazer efetivos" virou "parada efetiva" + rastreabilidade de 100% das reações |
| `techspec.md` | fora: ação `unreact`, RPC `ob_eng_undo`, evento de ciclo de vida "desfazer", passo de desfazer no E2E. Corrigidos de quebra o `DELETE` inexistente, `post_id`=`social_id`, vocabulário v1×v2, segredos como Edge Secret e `ob_eng_events` no lugar de `ob_activities` |
| `tasks.md` | 7.0 vira "parar, editar e status"; linha do RF-11 vira 🚫 fora do escopo; RF-14 ganha o papel de lista de remoção manual |
| `7_task.md` | `ob_eng_undo` **removida**; no lugar, a lista de remoção manual dentro do `ob_eng_status`; `ob_eng_stop` passa a devolver quantas reações permanecem no ar |
| `9_task.md` | não existe comando de desfazer; a skill **recusa com clareza** e entrega a lista; o resumo de ativação passa a avisar que a reação é irreversível |
| `8_task.md` / `10_task.md` | evento e passo de desfazer removidos; E2E ganha o caso "pedido de desfazer é recusado sem mexer no ledger" |
| `CLAUDE.md` (projeto) | não-negociável reescrito: **não existe desfazer, reação é irreversível**; `undone` é status reservado; ordem obrigatória da erasure LGPD; lição nova sobre premissa de viabilidade não testada |
| `engajamento/README.md` | aviso no topo; contratos #1, #3, #8, #13, #15 e #16 atualizados; seção final reescrita para 4.0/7.0/9.0 |
| **edge `unipile-push` v30** | `unreact` virou **recusa seca**: `501 {undone:false, reason:"unreact_out_of_scope_v1"}`, **sem tocar no provedor e sem escrever no ledger** |

**Por que a edge mudou junto.** Em v29 cada `unreact` varria onze rotas — onze `404` contra a Unipile
a partir de uma conta viva de outbound, com zero chance de sucesso. Isso deixou de ser diagnóstico e
virou só tráfego de risco contra o perfil. A recusa também **não grava `failed`**: recusa de escopo
não é falha de reação, e poluiria a taxa de erro do alerta `eng_error` da 8.0.

Verificado em produção depois do deploy:

| Chamada | Resultado |
|---|---|
| `unreact` na fixture | **`501`** `unreact_out_of_scope_v1` — nenhuma chamada ao provedor |
| `react` com a rotina pausada | **`200`** `noop:"routine_paused"` — parada de emergência intacta |
| ação inválida | **`400`**, e `unreact` **não** aparece mais na lista de ações |
| ledger / eventos | inalterados: 1 linha `reacted`, 1 `li_post_reacted`, 1 `li_react_failed` |
| `li_outbox` com erro na última hora | **0** |

**O que continua valendo, e ficou mais crítico.** O ledger é agora a **única** lista do que precisa
ser descurtido à mão — gravar `post_id` e `post_url` atomicamente no sucesso deixou de ser sobre
"desfazer" e passou a ser sobre *conseguir encontrar* a curtida. E a triagem da 4.0 virou a única
barreira antes de um ato público e permanente.

**O que reabre o tema:** migração para a v2 ou a Unipile habilitar a rota aqui. Aí o RF-11 volta como
versão própria — o número está reservado e a variante v1 do `DELETE` está preservada no histórico.
