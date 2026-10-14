# Tarefa 1.0: Prova de premissa na instância real da Unipile

## Visão geral

Antes de qualquer migration, provar na instância dedicada da Unipile que existe o que a feature inteira pressupõe:
visita notificada, comentário que devolve `comment_id`, listagem de comentários com o autor, resposta listada pelo
`comment_id` e a pré-conferência que acha o nosso comentário sem um segundo POST.

O v1 perdeu o RF-11 porque uma rota documentada não existia nesta instância (#15). Se alguma premissa falhar, **a
construção para**, e o PRD e a spec são revistos com Karime Kumagai antes da 2.0.

A prova produz **atos públicos e permanentes**: uma visita notificada e um comentário que a API não apaga.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`context7`** — rotas e parâmetros da API v1 da Unipile (perfil com `notify`, posts, comentários), conferidos no dia.
- **`supabase`** — publicar a edge de sonda, Edge Secrets e logs da edge.
- **`outbound-campaigns:motor-outbound-base`** — padrão das edges do motor (gate `x-li-secret`, `classifyLiError`) e
  `li_contas_status()`.
- **`verification-before-completion`** — premissa só conta como provada com evidência registrada.
</skills>

<requirements>
- **Só os perfis de teste controlado da spec.** A conta de Karime Kumagai (`WFlzk3F2QFi2V9_nfDJyLA`, conectada na
  Unipile e `active=false` no motor; em 2026-09-14 as 3 contas `br` seguiam inativas) e o perfil e um post de Rodrigo
  Gardin. Nenhum outro perfil.
- **Autorização explícita de Karime** imediatamente antes da visita e do comentário, e Rodrigo Gardin disponível para
  conferir a visita e responder.
- **O texto do comentário de teste** é aprovado por Karime antes do envio e já obedece ao RF-36, porque fica público.
- **A sonda é uma edge temporária e separada.** Não é a `unipile-push` nem a futura `ob-li-engage`, não escreve em
  nenhuma tabela do motor, falha fechada em `x-li-secret` e só faz ato público quando a chamada pede explicitamente.
- **O post escolhido** é autoral, do ano corrente, não é repost e aceita comentário.
- **Premissas a provar**, cada uma com status HTTP, ids e horário registrados:
  1. `GET /users/{id}?notify=true` responde 200 e Rodrigo Gardin vê a visita da conta de Karime.
  2. A listagem de posts traz os campos que a seleção usa: `social_id`, autor, data, `is_repost`,
     `permissions.can_react`, `permissions.can_post_comments` e `user_reacted`.
  3. Antes do envio, a listagem de comentários do post não tem comentário da conta de Karime.
  4. `POST /posts/{social_id}/comments` devolve 201 com `comment_id`.
  5. A listagem traz o nosso comentário com `author_details.id` igual ao `li_senders.provider_id` da conta de Karime.
     A pré-conferência e o `reconcile` dependem dessa igualdade.
  6. A pré-conferência, rodada de novo, acha o comentário, e nenhum segundo POST sai.
  7. A resposta de Rodrigo Gardin aparece em `GET /posts/{social_id}/comments?comment_id=…` com o autor identificável.
     Registrar quanto tempo levou para aparecer.
- **Formato de erro sem ato público:** registrar a resposta de listar e de comentar num `social_id` inexistente, que a
  4.0 classifica como falha do post.
- **Visita que não aparece** (a conta de Karime em modo privado, ou o limite de visitantes de conta gratuita) é
  registrada e decidida com Karime: a visibilidade é aviso no RF-42, não garantia.
- **Divergência** entre a resposta real e a spec (nome de campo, formato, rota) é corrigida na `techspec.md` antes da
  2.0.
- **Ao fim**, a sonda é apagada. O MCP publica edge, mas não apaga; combinar no dia o caminho (painel ou CLI). A visita
  e o comentário ficam públicos, com a URL registrada.
</requirements>

## Subtarefas

- [x] 1.1 Conferir as pré-condições: conta de Karime conectada (`li_contas_status()`), `provider_id` dela em
  `li_senders`, conta fora do modo privado, Rodrigo Gardin disponível e o post escolhido.
- [x] 1.2 Conferir na documentação da Unipile v1 as rotas e os parâmetros de "Pontos de integração" da spec.
- [x] 1.3 Escrever e publicar a sonda.
- [x] 1.4 Rodar as checagens sem ato público: premissas 2 e 3 e os formatos de erro.
- [x] 1.5 Com a autorização e o texto aprovado, rodar as premissas 1 e 4.
- [x] 1.6 Rodar as premissas 5, 6 e 7. A 7 espera a resposta de Rodrigo Gardin. *(5 e 6 no sentido Karime → Rodrigo; a 7,
  e a confirmação humana da 1, no teste inverso decidido pela Karime: ver "Desvios decididos".)*
- [x] 1.7 Registrar a evidência neste arquivo e o contrato no `../../README.md`, corrigir a spec se houver divergência e
  apagar a sonda. *(Contratos #123 a #126; `techspec.md` corrigida; sonda apagada pela Karime no painel às 20:46 UTC.)*
- [x] 1.8 Decidir com Karime: seguir para a 2.0 ou rever o escopo. *(Decisão de 2026-09-15: seguir para a 2.0. A 2.0 só
  começa com uma nova autorização.)*

## Detalhes de implementação

Ver `techspec.md` § "Pontos de integração" (Unipile v1 e "Prova de premissa"), § "Dependências técnicas" e
§ "Riscos conhecidos" (instância dedicada). O molde de prova real, com a armadilha do 404 de rota × 404 de recurso, é
a seção "3.6b executada" de `../prd-engajamento-linkedin/3_task.md`. **Não reproduzir aqui o código da sonda.**

## Critérios de sucesso

- As sete premissas provadas com evidência, ou um "não segue" documentado com o que falhou e a decisão de escopo.
- Exatamente uma visita notificada e um comentário no post, confirmados pela listagem. *(Não cumprido literalmente: saíram
  uma visita e um comentário em cada sentido, mais uma resposta manual. Ver "Desvios decididos pela Karime".)*
- Nenhuma tabela do motor alterada, nenhum segredo em arquivo e a sonda apagada.
- A spec reflete o formato real das respostas, que vira fixture da suíte Node da 4.0.

## Testes da tarefa

- [x] **Testes unitários** — não se aplica: a sonda é descartável. No lugar, cada premissa tem uma verificação objetiva
  sobre a resposta real (status, presença de `comment_id`, igualdade de autor, presença da resposta). *(Além disso, as
  travas da sonda passaram numa suíte local com `fetch` simulado antes de cada deploy, 45/45 na v3, e três mutantes foram
  pegos. A suíte é descartável como a sonda.)*
- [x] **Testes de integração** — a ida e volta contra a instância real (premissas 1 a 7), mais as duas confirmações
  humanas de Rodrigo Gardin: a visita e a resposta. *(Ida e volta feita nos dois sentidos. As duas confirmações humanas
  vieram da Karime, no teste inverso: ela viu a visita do Rodrigo e respondeu ao comentário dele.)*
- [x] **Testes E2E** — não se aplica.

## Arquivos relevantes

- `techspec.md` § "Pontos de integração" e § "Dependências técnicas".
- `../../../fase2/edge-functions/unipile-push/index.ts` — gate, DSN e `classifyLiError` (só leitura).
- `../prd-engajamento-linkedin/3_task.md` — como a 3.6b provou premissa no v1.
- `../../README.md` — contratos #13 (`social_id`), #15 (rota documentada que não existia) e #19 (não há conta sandbox).
- `../../../../../CREDENCIAIS.md` — onde vivem `UNIPILE_API_KEY` e `UNIPILE_DSN`.
- **Saída:** evidência neste arquivo e contrato novo no `../../README.md`.

---

## Evidência da prova (2026-09-15)

**Status:** as sete premissas estão provadas na instância real. As premissas 1 e 7 fecharam num **teste inverso**, decidido
pela Karime: a conta do Rodrigo visitou e comentou, e a Karime conferiu e respondeu (ver "Desvios decididos"). As
divergências entre a resposta real e a spec estão corrigidas na `techspec.md`.
- **Sonda apagada** pela Karime no painel às 20:46 UTC. Conferido: ela não está mais em `list_edge_functions`, e a chamada
  devolve `404 {code:"NOT_FOUND", message:"Requested function was not found"}`. A `unipile-push` (v31) e a
  `ob-eng-scan-posts` (v7) seguem nas versões do início da sessão.
- **Decisão da 1.8:** seguir para a 2.0.

### Preparação (1.1 a 1.3)

**Pré-condições, conferidas no banco às 19:25 UTC:**
- **Conta da Karime.** `li_contas_status()` mostra `WFlzk3F2QFi2V9_nfDJyLA` com `status_unipile=OK` e `ativo=false`, e o
  `li_senders.provider_id` é `ACoAADly2YwBdG3pqr6_tjy3oqAIwVCkKRDdTV8` (`market=br`).
- **Perfil do Rodrigo.** `li_senders.provider_id` é `ACoAAAjTxMMBB3c3I-J6YaPvqXaHEC7MSO38xHQ` e o `public_identifier` é
  `rodrigo-vieira-gardin`.
- **Declarado pela Karime às 20:07 UTC,** junto com a autorização: a conta dela não navega em modo privado, e o Rodrigo
  está disponível.

**Documentação da Unipile v1, conferida na referência às 19:30 UTC:**
- **Comentar:** `POST /api/v1/posts/{post_id}/comments`, `multipart/form-data`, com `account_id` e `text` de 1 a 1250
  caracteres. Devolve `201 {object:"CommentSent", comment_id}`.
- **Listar comentários:** `GET /api/v1/posts/{post_id}/comments` aceita `cursor`, `limit` de 1 a 100, `sort_by`
  (`MOST_RECENT`/`MOST_RELEVANT`) e `comment_id`, que lista as respostas.
- **Perfil:** `GET /api/v1/users/{identifier}` aceita `notify` (boolean, padrão `false`).
- **Posts do usuário:** `GET /api/v1/users/{identifier}/posts`.

Tudo bate com "Pontos de integração" da spec.

**Sonda publicada:** edge temporária `ob-li-comment-probe`, em três versões.

| Versão | Horário (UTC) | O que mudou |
|---|---|---|
| v1 | 19:37 | Só o par Karime → Rodrigo |
| v2 | 20:27 | Teste inverso. Dois pares fixos no código (`karime_to_rodrigo`, `rodrigo_to_karime`), `pair` obrigatório e uma frase de confirmação própria para cada par |
| v3 | 20:30 | Aceita `social_id` `urn:li:ugcPost:`, formato dos posts autorais da Karime (ver divergência 1) |

- **Isolamento.** Não importa supabase-js nem lê `SUPABASE_*`. Nenhuma conta nem perfil vem do corpo da chamada. O
  `social_id` vem, validado por regex ancorada e pelo autor do post.
- **Portões.** Falha fechada em `x-li-secret`. Visita e comentário exigem a frase de confirmação exata do par. O
  comentário passa pelo validador determinístico do RF-36, reconfere o post (autor do par, repost, ano e
  `can_post_comments`) e roda a pré-conferência antes do POST. Se uma página da pré-conferência voltar com status diferente
  de `200`, não há POST. Os casos em que ela ainda falhava aberta estão em "Limitações conhecidas da sonda".
- **Testes locais antes de cada deploy,** com `fetch` simulado: 25/25 na v1, 41/41 na v2 e 45/45 na v3. Três mutantes
  (pré-conferência ignorada, frase ignorada, par ignorado na visita) foram todos pegos.
- **Portões no ar.** Segredo errado deu `401`, ação inválida deu `400`, visita sem confirmação deu `400`, chamada sem
  `pair` deu `400` e frase de outro par deu `400`. Nenhum desses chamou a Unipile.
- **Invocação.** Por `net.http_post`, com o `LI_PUSH_SECRET` lido do Vault dentro do próprio SQL. O segredo não passou
  pela conversa nem por arquivo. O código da sonda não é reproduzido aqui; ele existiu só no scratchpad da sessão.

### Premissas

**Post escolhido:** `urn:li:activity:7498558229036331009`, do Rodrigo Gardin, sobre a palestra na Febraban Tech. Tem
`parsed_datetime` 2026-08-27T01:53:18Z, `is_repost=false` e `can_post_comments=true`. Dos 14 posts listados, é o **único**
autoral do ano corrente com até 60 dias. O seguinte, de 07/07, tinha 70 dias. É o mesmo post da curtida de teste da 3.6b
(`user_reacted=LIKE`), e o RF-26 permite curtir e comentar a mesma publicação.

URL: https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009

| # | Premissa | Resultado | HTTP e ids | Horário (UTC) |
|---|---|---|---|---|
| 1 | Visita notificada | **API provada neste sentido;** a confirmação humana veio no teste inverso (abaixo). O Rodrigo não chegou a conferir esta visita | `GET /users/rodrigo-vieira-gardin?notify=true` → `200` em 2779 ms; `provider_id` igual ao do `li_senders`; `network_distance=FIRST_DEGREE` | 20:07:39.418 |
| 2 | Campos da listagem de posts | **Provada** | `200` em 2459 ms. Presentes: `social_id`, `author.id`, `parsed_datetime`, `is_repost`, `permissions.can_react`, `permissions.can_post_comments` e `user_reacted` | 19:38:24.419 |
| 3 | Nenhum comentário da Karime antes | **Provada** | Listagem `200`: `total_items=1`, de terceiro; pré-conferência `found=false`. Repetida dentro do `comment`, logo antes do POST: `found=false` | 19:39:36.736 · 20:08:23.018 |
| 4 | POST devolve `comment_id` | **Provada** | `201 {object:"CommentSent", comment_id:"7505719191321317378"}` em 1744 ms | 20:08:23.630 |
| 5 | Listagem traz o nosso comentário com o autor certo | **Provada** | O item tem `id` `7505719191321317378`, igual ao `comment_id`, e `author_details.id` igual ao `li_senders.provider_id` da Karime, com texto idêntico. `date` 20:08:24.731; `total_items=2` | 20:08:59.075 |
| 6 | Pré-conferência acha e não há segundo POST | **Provada** | A pré-conferência deu `found=true`, com o mesmo id. O `comment` repetido com `expect_no_post` devolveu `posted:false, already_commented:true`. Nos logs, 2 chamadas `comment` e **1** `comment_result` | 20:09:28.848 · 20:10:00.058 (log da edge; a página da pré-conferência é das 20:10:01.369) |
| 7 | Resposta listada por `comment_id` | **Sem resposta neste sentido.** A prova veio no teste inverso (abaixo). Serve como formato de "sem resposta" | `GET …/comments?comment_id=7505719191321317378` → `200`, `items=[]`, `total_items=null`. Às 20:40:01 o `reply_counter` desse comentário seguia 0 | 20:10:59.158 |

**Texto publicado,** aprovado pela Karime (opção A, 200 caracteres), em pt-BR:
> Gostei do ponto de que o trabalho humano sai da parte braçal e vai para decisão de arquitetura e validação. Em legado
> financeiro, é essa validação que dá segurança para modernizar sem parar o negócio.

### Teste inverso: a conta do Rodrigo age e a Karime confere na hora

**Por que existiu.** Às 20:12 UTC o Rodrigo ainda não tinha conferido a visita nem respondido. A Karime propôs inverter os
papéis para confirmar na hora. Isso também é o caso real da `watch`: uma pessoa diferente da conta que comentou responde.

**Post escolhido:** `urn:li:ugcPost:7429868623978020864`, da Karime (certificação em Inteligência Artificial), de
2026-02-18T12:45:20Z.
- **Por que este.** Tem `is_repost=false` e `can_post_comments=true`, e é autoral do ano corrente. A Karime só tem dois
  posts autorais em 2026, os dois de 18/02.
- **Em produção seria pulado:** tem 209 dias e só 110 caracteres ("texto curto demais", RF-32). Aqui serviu só para provar a
  API, não a triagem.

URL: https://www.linkedin.com/feed/update/urn:li:ugcPost:7429868623978020864

| # | Premissa | Resultado | HTTP e ids | Horário (UTC) |
|---|---|---|---|---|
| 1 | Visita notificada | **Provada ponta a ponta** | `GET /users/karime-arrigo-kumagai-a9094a22a?notify=true` pela conta do Rodrigo → `200` em 3522 ms; `provider_id` igual ao `li_senders.provider_id` da Karime; `FIRST_DEGREE`. **A Karime viu "Rodrigo Gardin" em "Quem viu seu perfil"** | 20:33:43.012 |
| 3 | Nenhum comentário do Rodrigo antes | **Provada** | `GET /posts/urn:li:ugcPost:…` → `200`, sem problemas; listagem `200`: `total_items=1`, de terceiro. Pré-conferência logo antes do POST: `found=false` | 20:30:27.612 · 20:35:09.356 |
| 4 | POST devolve `comment_id` | **Provada, com `ugcPost`** | `201 {object:"CommentSent", comment_id:"7505725928765984768"}` em 1588 ms | 20:35:09.969 |
| 5 | Listagem com o autor certo | **Provada** | O item tem `id` `7505725928765984768`, igual ao `comment_id`, e `author_details.id` igual ao `li_senders.provider_id` do Rodrigo, com texto idêntico; `date` 20:35:11.063 | 20:35:42.634 |
| 7 | Resposta listada por `comment_id` | **Provada** | `GET …/comments?comment_id=7505725928765984768` → `200` com 1 item: `id` `7505726583668842496`, `thread_id` igual ao `comment_id` do Rodrigo, `author_details.id` igual ao `li_senders.provider_id` da **Karime** e `author` "Karime Arrigo Kumagai". A resposta foi criada às 20:37:47.204 e **já estava na API na primeira consulta**, no máximo 89 s depois. Às 20:40:01 o `reply_counter` do comentário do Rodrigo na listagem principal era 1 | 20:39:16.436 |

A premissa 6 não foi repetida neste sentido. Ela já estava provada no primeiro, e a pré-conferência da v2/v3 foi testada
localmente nos dois pares.

**Texto publicado pela conta do Rodrigo,** autorizado pelo Rodrigo e aprovado pela Karime (opção A, 147 caracteres):
> Parabéns pela certificação em Inteligência Artificial na Escola Conquer. Levar esse conhecimento para a automação de
> receita é onde ele mais rende.

**Resposta da Karime,** escrita à mão no LinkedIn: começa com a menção automática ao autor do comentário ("Rodrigo Vieira
Gardin …"). Aqui fica registrado só o formato; o texto não é guardado.

### Formato de erro sem ato público

Usado um `social_id` inexistente, `urn:li:activity:1000000000000000001`. O relógio embutido nesse id aponta para 1977.

| Chamada | Resposta |
|---|---|
| `GET /posts/{inexistente}` | `404 {type:"errors/resource_not_found", title:"Resource not found."}`, ou seja, **recurso** ausente |
| `GET /posts/{inexistente}/comments` | `404 {type:"errors/resource_not_found"}` |
| `POST /posts/{inexistente}/comments` | **`422 {type:"errors/invalid_post", title:"Post cannot be found", detail:"Requested post might not be accessible, or has a misspelled ID."}`** |
| Controle de rota inexistente (`…/commentz`) | `404 {message:"Cannot GET /api/v1/…", error:"Not Found", statusCode:404}`, ou seja, **rota** ausente, sem `type` |

O `POST` só saiu depois de o `GET` do mesmo id devolver `404 resource_not_found`.

### Divergências entre a resposta real e a spec (corrigidas na `techspec.md`)

1. **`social_id` também vem como `urn:li:ugcPost:`.** Os quatro posts autorais da Karime nesse formato vieram assim (os
   dois de 2026 e dois antigos), e também dois reposts da listagem do Rodrigo.
   - **O `id` pode diferir.** Nos `ugcPost` autorais, o `id` do post (`7429868624682651648`) é diferente do número do
     `social_id` (`7429868623978020864`). Nos reposts `ugcPost`, coincidiu. Que o formato venha de post com mídia é
     hipótese: a sonda não capturou `attachments`.
   - **Consequência.** O `social_id` nunca pode ser derivado do `id` nem da URL (`activity-<id>`). Um `GET`, a listagem
     de comentários e o POST com `urn:li:ugcPost:` responderam `200`/`201`. A CHECK `like 'urn:li:%'` do ledger já cobre.
2. **422 não é só limite.** Comentar num post inexistente devolve `422 errors/invalid_post`. A spec dizia "o 422 de limite
   adia"; a classificação tem de olhar o `type`, e `errors/invalid_post` é falha do post: tenta o próximo.
3. **Não dependa da ordem da Unipile.**
   - **Posts.** Entre os autorais, as duas listagens vieram em ordem decrescente de `parsed_datetime`. A única inversão
     vista é um repost (o item de 20/04 veio antes de um autoral de 25/04). No repost, `parsed_datetime` é o relógio do
     post original, e o item traz também `repost_parsed_datetime`, que a sonda não capturou.
   - **Comentários.** O mais antigo veio primeiro com `sort_by=MOST_RECENT` (post da Febraban Tech) e sem `sort_by`
     (post da Karime), com 2 comentários em cada.
   - **Consequência.** A seleção ordena por `parsed_datetime`, e a pré-conferência e o `reconcile` varrem todos os itens.
4. **`parsed_datetime` é o relógio do id,** exato ao milissegundo (`7498558229036331009 >> 22` = 2026-08-27T01:53:18.277Z;
   no `ugcPost` autoral, é o relógio do `id`, não do número do `social_id`). No post, o campo `date` é relativo ("2w",
   "6mo"); no comentário, é ISO.
5. **Formato do item de comentário.** Estes campos não aparecem:
   - `thread_id`, `parent_comment_id`, `user_reacted` e `picture_url`, que a doc lista, não vêm nos comentários de
     primeiro nível. `impressions_counter` veio às vezes (nas listagens das 20:40, não nas anteriores).
   - O item vem com `author` (nome, string), `author_details{id, headline, is_company, network_distance,
     profile_picture_url, profile_url}`, `date`, `id`, `object:"Comment"`, `post_id` (número curto), `post_urn`,
     `reaction_counter`, `reply_counter` e `text`.
   - Nas **respostas** (listagem com `comment_id`) vem também `thread_id`, igual ao id do comentário pai.
   - A listagem de respostas vazia devolve `items=[]` e `total_items=null`.
6. **`author_details.network_distance` não serve para nada:** veio `DISTANCE_3` até para conexão de primeiro grau (a Karime
   vista pela conta do Rodrigo, que a visita classificou como `FIRST_DEGREE`). A distância confiável é a do perfil.
7. **`author_details.id` é o `provider_id`.** É essa igualdade que sustenta a pré-conferência, o `reconcile` e a
   `watch`. Como foi provada:
   - **Cada conta leu o próprio comentário** com o seu `li_senders.provider_id`.
   - **Leitura por outra conta, no caso da `watch`:** a resposta da Karime, lida pela conta do Rodrigo, veio com o id dela.
   - **No outro sentido,** o id do Rodrigo lido pela conta da Karime veio de `post.author.id` e da visita, não de um item
     de comentário.
8. **`reply_counter` do comentário de primeiro nível sobe com a resposta.** Foi de 0 para 1, visto na listagem principal.
   É um sinal barato para a 6.0 decidir se lista as respostas.
9. **A resposta escrita no LinkedIn começa com a menção ao autor** do comentário pai. Isso vale para o aviso no Discord
   (decisão 3 de `tasks.md`).
10. **`user_reacted` pode faltar.** No `GET` de um post não reagido pela conta, a chave não vem. "Vazio" é ausente ou
    nulo.

O que **confirmou** a spec sem mudança:
- **Comentar.** O POST em `multipart/form-data` devolve `201 {object, comment_id}`.
- **Ids.** O `comment_id` é igual ao `id` listado.
- **Visita.** `notify=true` devolve `provider_id` e `network_distance` (a visita pode gravar os dois no `li_outbox`, sem
  lookup à parte).
- **Formatos de 404.** O 404 de recurso tem `type`, e o 404 de rota tem `message: "Cannot GET …"`, sem `type`.

### Desvios decididos pela Karime

- **Teste inverso com uma conta viva.** A spec reservava os atos públicos para a conta da Karime (`active=false`). No
  inverso, visita e comentário saíram pela conta do Rodrigo (`SxEfOKhcRTqu5vB_xkn_oQ`, `active=true`, mercado `us`), com
  autorização dele. A Karime informou essa autorização entre 20:30 e 20:33 UTC, antes da visita.
  - **Fora dos baldes.** As chamadas da sonda passaram por fora dos baldes do motor (`action_tokens`/`read_tokens`): 1
    visita, 1 comentário e 12 leituras (posts, post e comentários).
  - **Concorrência com a rotina.** A conta seguia rodando a rotina `Engagement Networking - Rodrigo - Set/26`, que a usou
    às 20:19:04 e às 20:29:05 (`ob_eng_actions`, `screened_out`), entre as leituras da sonda.
- **Mais de um ato público.** O critério falava em uma visita e um comentário. Saíram duas visitas e dois comentários, um
  em cada sentido, mais a resposta manual da Karime.
- **A premissa 1 foi confirmada pela Karime,** não pelo Rodrigo: a visita confirmada é a do inverso.
  - **Ressalva:** a confirmação não tem o horário mostrado pelo LinkedIn. O Rodrigo é conexão de primeiro grau e estava
    ativo no teste, então uma visita manual dele produziria a mesma linha em "Quem viu seu perfil". O impacto é baixo: o
    RF-42 trata a visibilidade como aviso. A visita da conta da Karime ao Rodrigo segue sem confirmação humana.

### Limitações conhecidas da sonda (não afetaram a prova; ficam como lição para a 4.0)

- **A pré-conferência falhava aberta em dois casos.** Com 3 páginas esgotadas e `cursor` ainda presente, ou com `200` sem
  `items` em array, a v3 devolveria "não achou" e publicaria. Não ocorreu, porque os posts tinham 1 ou 2 comentários e o
  formato já tinha sido conferido. A suíte local não cobria esses casos. A 4.0 herdou a regra oposta: pré-conferência
  não provada não publica.
- **Idempotência.** As frases de confirmação eram estáticas e não havia trava de concorrência: repetir o mesmo SQL repetiria
  a visita, e duas chamadas `comment` simultâneas passariam as duas pela pré-conferência. A garantia contra duplicata na
  4.0 é a vaga reservada antes da chamada.
- **Portão do `error_formats`.** Aceitava qualquer 4xx do `GET` como "post inexistente". Foi inofensivo com um id de
  1977; o portão certo é `404` com `type` igual a `errors/resource_not_found`.
- **LGPD assimétrica.** Os comentários de terceiros saíam mascarados, mas o `list_posts` devolvia autor e 280 caracteres
  de texto também de reposts de terceiros. Esses dados ficaram só no `net._http_response`, que é transitório, e no
  transcript.
- **Só a v3 ficou no scratchpad.** A v1, que fez a primeira visita e o primeiro comentário, é atestada pelas respostas
  gravadas (campos `ours_count`/`is_ours`/`is_rodrigo`). A v3 mantém a regressão do par original na suíte.

### Atos públicos deixados pela prova (lista de remoção manual)

| Ato | Conta | Onde | Id | Horário (UTC) |
|---|---|---|---|---|
| Visita notificada | Karime Kumagai | perfil `rodrigo-vieira-gardin` | — | 20:07:39 |
| Comentário | Karime Kumagai | [post do Rodrigo, Febraban Tech](https://www.linkedin.com/feed/update/urn:li:activity:7498558229036331009) | `7505719191321317378` | 20:08:23 |
| Visita notificada | Rodrigo Gardin | perfil `karime-arrigo-kumagai-a9094a22a` | — | 20:33:43 |
| Comentário | Rodrigo Gardin | [post da Karime, certificação de IA](https://www.linkedin.com/feed/update/urn:li:ugcPost:7429868623978020864) | `7505725928765984768` | 20:35:09 |
| Resposta (manual, fora da API) | Karime Kumagai | thread do comentário acima | `7505726583668842496` | 20:37:47 |

A curtida de teste da 3.6b continua no post da Febraban Tech, como já estava.

### O que não mudou

- **Tabelas do motor.** Nenhuma foi alterada: a sonda não tem cliente de banco. As únicas escritas no banco são as filas
  internas do `pg_net` (`net.http_request_queue` e `net._http_response`), que o próprio `pg_net` limpa.
- **Segredos.** Nenhum em arquivo nem na conversa. Nenhum segredo novo.
- **Edges de produção.** A `unipile-push` e a `ob-eng-scan-posts` não foram tocadas.

---

## Resposta ao review (`1_task_review.md`), aplicada em 2026-09-15

O review saiu **APROVADO COM OBSERVAÇÕES**, com 0 críticos, 3 major e 15 minor. O revisor conferiu a evidência contra as
respostas brutas em `net._http_response`, sem divergência nas tabelas de premissas, e rodou a suíte das travas (45/45).
Todos os achados eram de texto. Foram corrigidos assim:

| # | Achado | Correção |
|---|---|---|
| **M1** | A ordem da Unipile foi afirmada além da evidência: a inversão citada é um repost, e só um post usou `sort_by` | Divergência 3, contrato #126 e `techspec.md` reescritos. A fixture "posts fora de ordem" virou duas fixtures de repost |
| **M2** | A pré-conferência da sonda falhava aberta (páginas esgotadas com `cursor`, `200` sem `items`) e o registro dizia o contrário | Registrado em "Limitações conhecidas". `techspec.md` (ação `comment` e fixtures) e `4_task.md` ganharam a regra "pré-conferência não provada não publica", com teste |
| **M3** | O #125 conflitava com a equivalência do `classifyLiError` e a `4_task.md` ainda dizia "o 422 de limite adia" | A classificação por post vai para uma função própria, fora do `classifyLiError`. `techspec.md`, `4_task.md` e #125 corrigidos. **O padrão para 422 de `type` desconhecido, e o destino da vaga nesse caso, ficam para a Karime decidir antes da 4.0** |
| m1 | "Nenhum id vem do corpo" | Agora: nenhuma conta nem perfil vem do corpo; o `social_id` vem, validado |
| m2 | 15 posts | 14 |
| m3 | `impressions_counter` "não vem" | "Veio às vezes" |
| m4 | "No `ugcPost`, o `id` difere" e "com mídia" | Só nos autorais; nos reposts coincidiu. "Com mídia" marcado como hipótese |
| m5 | Leitura cruzada de `author_details.id` "nos dois sentidos" | Registrado o que foi provado de fato; o caso da `watch` é o provado |
| m6 | "`date` é relativo" | No post, sim; no comentário, é ISO |
| m7 | Confirmação da visita sem horário | Ressalva registrada |
| m8 | Desvio omitia a rotina ativa e a hora da autorização | Registrados |
| m9 | Critério sem nota do desvio | Nota inline |
| m10 | A v1 não foi preservada | Registrado em "Limitações conhecidas" |
| m11–m13 | Portão do `error_formats`, LGPD assimétrica, idempotência | Registrados em "Limitações conhecidas" como lição para a 4.0. A sonda já foi apagada |
| m14 | A 6.0 usaria de novo a conta viva | `6_task.md`: a leitura sai pela conta da Karime; a do Rodrigo é desvio com autorização |
| m15 | 1.0 desmarcada em `tasks.md` | Marcada |
