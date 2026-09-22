# Review: Task 1.0 - Prova de premissa na instância real da Unipile

**Revisor**: AI Code Reviewer
**Data**: 2026-09-15
**Arquivo da task**: 1_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A tarefa não tem código de produção. Ela entrega:
- uma edge de sonda temporária, `ob-li-comment-probe`, em três versões, já apagada;
- a evidência no `1_task.md`;
- os contratos #123 a #126 no `../../README.md`;
- correções na `techspec.md` e ajustes pontuais em `4_task.md` e `6_task.md`.

**A prova vale e a decisão da 1.8 (seguir para a 2.0) se sustenta.** Conferi a evidência contra as respostas brutas que
ainda estavam em `net._http_response`. Todo status HTTP, id, tempo em ms, horário e formato de erro citado nas tabelas de
premissas bate com o corpo gravado. As travas que importam para um ato público e permanente se sustentam: segredo com
falha fechada, pares fixos, frase de confirmação por par, reconferência do post e pré-conferência antes do POST. A sonda
não tem cliente de banco e não houve escrita em tabela do motor.

Os problemas estão em afirmações **secundárias**. Nenhum deles invalida premissa:
- **ordem da Unipile:** o contrato #126 generaliza a partir de uma inversão que é um repost;
- **pré-conferência:** falha aberta em dois casos que não ocorreram na prova, e o texto do `1_task.md` diz o contrário;
- **422:** a correção deixou a `4_task.md` e a regra de equivalência com o `classifyLiError` sem caminho implementável;
- **imprecisões factuais pequenas:** contagens, campos e o sentido de uma leitura.

**Conferência dos fatos (leituras via MCP, sem nenhuma escrita):**

| Fato conferido | Fonte | Resultado |
|---|---|---|
| Sonda fora de `list_edge_functions`; `unipile-push` v31; `ob-eng-scan-posts` v7 | `list_edge_functions` | ✅ |
| `provider_id` da Karime (`ACoAADly2Ywb…TV8`, `br`, `active=false`) e do Rodrigo (`ACoAAAjTxMMB…xHQ`, `us`, `active=true`) iguais aos fixos na sonda | `li_senders` | ✅ |
| Portões no ar: 401, 400 (ação), 400 (visita sem frase), 400 (sem `pair`), 400 (frase de outro par) | 60818–60820, 61015–61016 | ✅ |
| Premissa 2: `200`, 2459 ms, 19:38:24.419, todos os campos pedidos presentes | 60821 | ✅ (vieram **14** itens, não 15) |
| Formatos de erro; o POST (19:38:26.550) só saiu depois do GET `404 resource_not_found` (19:38:24.427) | 60822 | ✅ |
| Premissas 3, 4, 5 e 6 no sentido Karime → Rodrigo | 60844, 60845, 60947, 60948, 60970, 60971 | ✅ (o horário 20:10:00.058 da 6 não está no corpo; a página da pré-conferência é 20:10:01.369) |
| Premissa 1 e premissa 7 vazia no sentido Karime → Rodrigo; `reply_counter=0` às 20:40:01 | 60946, 60972, 61071 | ✅ |
| Inverso: `ugcPost` com `id` ≠ número do `social_id`, `user_reacted` ausente, 110 caracteres, 209 dias | 61039 | ✅ |
| Inverso: premissas 1, 3, 4, 5 e 7, com `thread_id` e autor da resposta; 89,232 s; `reply_counter=1` | 61040, 61043, 61048, 61049, 61069, 61070 | ✅ |
| Sonda apagada: `404 NOT_FOUND` às 20:46:55 | 61077 | ✅ |
| `parsed_datetime` é o relógio (`>> 22`) do `id` da atividade; no `ugcPost`, do `id` (12:45:20.408), não do número do `social_id` (12:45:20.240) | cálculo | ✅ |
| 12 leituras pela conta do Rodrigo | 61017, 61039, 61040 (2), 61048 (2), 61049 (2), 61069 (2), 61070 (2) | ✅ |
| Nenhuma escrita da sonda no motor | leitura do `index.ts`; `ob_activities` 0; `li_outbox` 0; as 8 linhas de `ob_eng_actions` desde 19:25 são das rotinas vivas do Rodrigo e do Tiago | ✅ |
| Textos publicados com 200 e 147 caracteres | cálculo | ✅ |
| Suíte das travas | `node --experimental-strip-types guards.test.mjs` (Node 24.19) | ✅ 45/45 |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `tasks/prd-comentarios-linkedin/1_task.md` | ⚠️ Problemas | 11 (2 major, 9 minor) |
| `README.md` (contratos #123–#126) | ⚠️ Problemas | 4 (1 major, 3 minor) |
| `tasks/prd-comentarios-linkedin/techspec.md` | ⚠️ Problemas | 4 (3 major, 1 minor) |
| `tasks/prd-comentarios-linkedin/4_task.md` | ⚠️ Problemas | 2 (2 major) |
| `tasks/prd-comentarios-linkedin/6_task.md` | ⚠️ Problemas | 1 (minor) |
| `tasks/prd-comentarios-linkedin/tasks.md` | ⚠️ Problemas | 1 (minor, pendência de fechamento) |
| `scratchpad/ob-li-comment-probe/index.ts` (v3, fora do repo) | ⚠️ Problemas | 5 (1 major, 4 minor) |
| `scratchpad/ob-li-comment-probe/guards.test.mjs` (fora do repo) | ⚠️ Problemas | 1 (major, lacuna de cobertura) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. A ordem das listagens da Unipile foi afirmada além da evidência (contrato #126, divergência 3, spec).**
- **Onde:** `1_task.md:235-238`, `README.md:2070-2074`, `techspec.md:187`, `techspec.md:199` e `techspec.md:246`.
- **Posts.** A única inversão citada ("um post de 20/04 veio antes de um de 25/04") é o item 8 da listagem 60821, um
  **repost** (`urn:li:ugcPost:7451996817346416640`, `is_repost=true`). No repost, `parsed_datetime` é o relógio do post
  **original** (`7451996817346416640 >> 22` = 2026-04-20T14:14:52.661Z). As duas listagens trazem também
  `repost_parsed_datetime` e `reposted_by` em `item_keys`, e a sonda não os capturou.
  - Entre os posts **autorais**, as duas listagens vieram em ordem decrescente estrita: 8 na do Rodrigo e 7 na da Karime.
  - A listagem da Karime (61017) veio **inteira** em ordem decrescente.
  - A leitura mais provável é que a Unipile ordena pela data da atividade (o repost entra pela data em que foi
    compartilhado), e não que a ordem é arbitrária.
- **Comentários.** "Com `sort_by=MOST_RECENT`, o mais antigo veio primeiro **nos dois posts**" não se sustenta. Só as
  listagens do post da Febraban Tech usaram `sort_by`. As do post da Karime (61040, 61049, 61070) foram sem `sort_by`
  (`query:{limit:"100"}`), e cada post tinha só 2 comentários.
- **Por que importa.** A decisão de desenho continua certa: ordenar na edge e varrer todos os itens é barato e seguro.
  Mas o #126 é um contrato, e a `techspec.md:246` transforma o fato em fixture ("listagem de posts fora de ordem de
  data"). Uma fixture construída sobre a leitura errada testa um cenário que não foi observado e deixa de fora o que foi.
- **Correção sugerida** para o `README.md:2070-2074`, espelhada no `1_task.md:235-238`:

  > **126. Não dependa da ordem da Unipile; `parsed_datetime` é confiável.**
  > - **Posts.** Entre os autorais, as duas listagens vieram em ordem decrescente de `parsed_datetime`. A única inversão
  >   vista é um repost: no repost, `parsed_datetime` é o relógio do post original, e o item traz também
  >   `repost_parsed_datetime` (não capturado na prova). A edge ordena por `parsed_datetime` mesmo assim.
  > - **Comentários.** O mais antigo veio primeiro com `sort_by=MOST_RECENT` (post da Febraban Tech) e sem `sort_by`
  >   (post da Karime), com 2 comentários em cada. Quem procura o nosso comentário varre todos os itens de todas as
  >   páginas.

- **Fixtures.** Trocar a fixture da `techspec.md:246` por duas:
  - um repost com `parsed_datetime` do original mais antigo que o de um autoral listado depois;
  - um repost com `author.id` igual ao dono do perfil, como o item 7 da 60821 (`urn:li:ugcPost:7457816081378844672`,
    `is_repost=true`, autor = Rodrigo). Só o filtro de `is_repost` o descarta; o de "autor diferente" deixa passar.

**M2. A pré-conferência da sonda falha aberta em dois casos, e o registro diz que não falha.**
- **Onde:** `scratchpad/ob-li-comment-probe/index.ts:13`, `:157-173` (em especial `:160`, `:164` e `:172`),
  `guards.test.mjs:31`, `1_task.md:148-149`, `techspec.md:171-172` e `4_task.md:49-50`.
- **O que o código faz.** A função só recusa o POST quando uma página responde diferente de 200. Há dois outros casos
  em que ela não consegue provar a ausência e mesmo assim devolve `{ok:true, found:false}`, liberando o POST:
  1. **Páginas esgotadas.** Leu 3 páginas de 100 e ainda veio `cursor`: o laço termina e cai no `return` da linha 172.
  2. **Formato inesperado.** HTTP 200 sem `items` em array: a linha 164 vira `[]`, "não achou", e sem `cursor` sai com
     `ok:true`.
- **Impacto na prova: nenhum.** Os dois posts tinham 1 ou 2 comentários, e o formato foi conferido antes. Mas é
  exatamente a classe de trava que falha aberta num ato irreversível.
- **Registro e testes.**
  - O `1_task.md:148-149` afirma "Se a pré-conferência falhar em qualquer página, não há POST", o que só vale para status
    diferente de 200.
  - A suíte não cobre nenhum dos dois casos: o mock devolve sempre `cursor: null` (`guards.test.mjs:31`).
- **O risco real é a 4.0 herdar o padrão.**
  - A spec diz que o `comment` confere "se a conta já comentou" e que o `reconcile` varre "todos os itens das páginas".
  - A 4.0, porém, não diz o que fazer quando não dá para ler todas as páginas.
- **Correção sugerida:**
  - no `1_task.md:148-149`, registrar a limitação ("com 3 páginas esgotadas ou resposta 200 sem `items`, a sonda v3
    publicaria; não ocorreu, porque os posts tinham até 2 comentários");
  - na `4_task.md:49-50` e na `techspec.md:171`, acrescentar: "pré-conferência que não chegou a `cursor` nulo, ou que
    recebeu 200 sem `items` em array, é **não provada**: não publica; adia ou vira `uncertain`, e um teste prova".

  Molde para a 4.0:

  ```ts
  if (response.http !== 200 || !Array.isArray(response.body?.items)) {
    return { proven: false, found: false, reason: "unreadable_page" };
  }
  // ... scan every item on the page ...
  cursor = response.body?.cursor ?? null;
  if (!cursor) return { proven: true, found: false };
  // after the loop:
  return { proven: false, found: false, reason: "pages_exhausted" };
  ```

**M3. A correção do 422 (#125) ficou incompleta e em conflito com a regra de equivalência.**
- **Onde:** `techspec.md:204-207`, `techspec.md:359`, `4_task.md:50` e `4_task.md:67-68`. Referência:
  `../../../fase2/edge-functions/unipile-push/index.ts:89-96`.
- **O que a spec pede ao mesmo tempo:**
  - "a classificação de erro é a mesma da `unipile-push`: `classifyLiError` […] Um teste de equivalência prende a
    cópia" (`4_task.md:67-68`);
  - "`422 errors/invalid_post` é falha do post; só o 422 de limite adia" (`techspec.md:206-207`).
- **Por que não fecha:**
  - O `classifyLiError` da v31 devolve `"unknown"` para `errors/invalid_post` e não conhece tipo nenhum de 422 de limite.
  - O `type` do 422 de limite **nunca foi observado** nem registrado. "Só o 422 de limite adia" não diz como reconhecê-lo.
  - A `4_task.md:50` continua só com "O 422 de limite adia", sem citar o #125. Quem implementar lendo apenas a tarefa
    trata todo 422 como limite, e o passo adia para sempre sobre um post inexistente (o risco que o próprio #125 descreve).
  - A `techspec.md:359` ("o 422 adia em vez de falhar") ficou ambígua depois da correção.
- **Correção sugerida** para a `4_task.md:50`, espelhada na `techspec.md:204-207`. É uma proposta; o default de 422
  desconhecido é decisão a confirmar com a Karime.

  > `comment`: o 422 se classifica pelo `type` (#125). `errors/invalid_post` e o 404 `errors/resource_not_found` são
  > falha do post: tenta o próximo. Um 422 com `type` não reconhecido **adia como falha da conta**, sem queimar a vaga
  > (a vaga de comentário inclui `failed`), loga `warn` com o corpo e conta para `li_engage_error`, até o `type` do limite
  > ser registrado. A classificação por post fica numa função própria, no molde de `reactionNoop`, fora do
  > `classifyLiError`, para o teste de equivalência com a `unipile-push` continuar valendo.

  Na `techspec.md:359`, trocar por "o 422 de limite de perfil, reconhecido pelo `type`, adia em vez de falhar".

### 🟢 Problemas Minor

- **m1. "Nenhum id vem do corpo da chamada" é impreciso.**
  - **Onde:** `1_task.md:145` e `index.ts:9`.
  - **O que acontece:** `social_id`, `comment_id`, `cursor`, `sort_by` e `limit` vêm do corpo (`index.ts:189-190`,
    `:204`, `:231-233`). O que não vem do corpo são **contas e perfis**. O `social_id` é validado por regex ancorada e pelo
    autor do post, e os demais vão por `URLSearchParams`, o que é seguro.
  - **Correção:** "Nenhuma conta nem perfil vem do corpo; o `social_id` vem, validado por regex e pelo autor do post."
- **m2. Contagem errada.**
  - **Onde:** `1_task.md:160`, "Dos 15 posts listados".
  - **O que acontece:** a listagem do Rodrigo (60821) trouxe **14** itens; a de 15 foi a da Karime (61017).
  - **Correção:** trocar por 14.
- **m3. `impressions_counter` aparece, sim, em comentário de primeiro nível.**
  - **Onde:** `1_task.md:243`.
  - **O que acontece:** o texto diz que ele não vem, mas está em `item_keys` das listagens 61070 e 61071 (20:40), e não
    nas anteriores.
  - **Correção:** "`impressions_counter` vem às vezes"; a fixture não deve afirmar ausência.
- **m4. "No `ugcPost`, o `id` difere" vale para os autorais, não para todo `ugcPost`.**
  - **Onde:** `1_task.md:227-230`, `README.md:2050-2053` e `techspec.md:196-197`.
  - **O que acontece:**
    - Os 4 `ugcPost` autorais da Karime têm `id` diferente.
    - Os 2 `ugcPost` reposts do Rodrigo têm `id` **igual** ao número do `social_id`.
    - "Posts autorais **com mídia**" é inferência: a sonda não capturou `attachments`.
  - **Correção:** "nos `ugcPost` autorais vistos, o `id` difere; nos reposts `ugcPost`, coincidiu"; tirar "com mídia"
    ou marcar como hipótese. A conclusão (nunca derivar o `social_id`) fica igual, e mais forte.
- **m5. "Cada uma lida pela outra" vale para um sentido só em `author_details.id`.**
  - **Onde:** `README.md:2040-2042` e `1_task.md:251-252`.
  - **O que acontece:**
    - Como `author_details.id` de comentário, a leitura cruzada provada é só a da Karime pela conta do Rodrigo (61069).
    - O id do Rodrigo lido pela conta da Karime veio de `post.author.id` (60843) e do `provider_id` da visita (60946), não
      de um item de comentário.
    - Cada conta também leu o próprio comentário (60948, 61049).
  - **Correção:** registrar assim. O caso que a `watch` usa, o lead lido pela nossa conta, é justamente o provado.
- **m6. "`date` é relativo" só vale para o post.**
  - **Onde:** `README.md:2075`.
  - **O que acontece:** no item de comentário, `date` é ISO absoluto (`2026-09-15T20:08:24.731Z` em 60948 e 61069), e a
    6.0 lê datas de comentário.
  - **Correção:** "No **post**, `date` é relativo ("2w"); no comentário, é ISO."
- **m7. A confirmação humana da premissa 1 não registra o horário mostrado pelo LinkedIn.**
  - **Onde:** `1_task.md:196` e `1_task.md:276`.
  - **O que acontece:** o Rodrigo é colega, conexão de primeiro grau, e estava ativo no teste naquele momento. Uma visita
    manual dele produziria a mesma linha em "Quem viu seu perfil".
  - **Correção:** anotar o horário relativo que a Karime viu ("há X min"), ou registrar a ressalva ("confirmada, sem
    correlação de horário"). O impacto é baixo: o RF-42 já trata a visibilidade como aviso.
- **m8. O desvio "conta viva" omite a concorrência com a rotina ativa e a hora da autorização do Rodrigo.**
  - **Onde:** `1_task.md:270-273` e `1_task.md:205`.
  - **O que acontece:** a conta `SxEfOKhcRTqu5vB_xkn_oQ` rodava `Engagement Networking - Rodrigo - Set/26`, que a usou
    às 20:19:04 e às 20:29:05 (`ob_eng_actions`, `screened_out`). Isso foi entre as leituras da sonda, fora dos baldes.
  - **Correção:** registrar os dois fatos, e o horário em que o Rodrigo autorizou.
- **m9. O critério de sucesso não tem anotação inline do desvio.**
  - **Onde:** `1_task.md:81`.
  - **O que acontece:** o desvio "2 visitas + 2 comentários + 1 resposta" está honesto em `1_task.md:274-275` e no
    `README.md`, mas o critério continua "Exatamente uma visita notificada e um comentário" sem nota, como já foi feito
    nas subtarefas e nos testes.
  - **Correção:** acrescentar *"(não cumprido literalmente: ver 'Desvios decididos')"*.
- **m10. A v1, que fez a primeira visita e o primeiro comentário, não foi preservada.**
  - **Onde:** `1_task.md:139-150`.
  - **O que acontece:** as respostas da v1 usam `ours_count`/`is_ours`/`is_rodrigo` (60844, 60948), campos que a v3 não
    tem. Logo, o código revisado não é o que agiu às 20:07 e às 20:08, e os "25/25 na v1" não são reproduzíveis. A v3
    tem regressão do par original, e as respostas da v1 mostram o comportamento certo.
  - **Correção:** uma linha: "Só a v3 ficou no scratchpad; a v1 é atestada pelas respostas gravadas."
- **m11. O portão do POST de `error_formats` aceita qualquer 4xx.**
  - **Onde:** `index.ts:261`.
  - **O que acontece:** `safe` é verdadeiro para 429 e 422, que não confirmam post inexistente. Aqui é inofensivo, porque
    o id tem relógio de 1977.
  - **Correção** (molde para uma sonda futura):
    `const safe = getP.http === 404 && getP.body?.type === "errors/resource_not_found";`
- **m12. O cuidado de LGPD da sonda é assimétrico.**
  - **Onde:** `index.ts:78-96`.
  - **O que acontece:**
    - Nos comentários, terceiros saem mascarados.
    - Em `list_posts`, o `summarizePost` devolve `author` cru e 280 caracteres de texto também dos **reposts de
      terceiros** (60821, itens 5, 6, 8, 13 e 14).
    - Esses dados ficaram em `net._http_response`, que é transitório, e no transcript.
  - **Correção:** nenhuma ação na sonda apagada. Na 4.0, o requisito "nenhum texto de post persistido" já cobre; vale
    estender a regra para o log e o corpo de resposta da edge.
- **m13. As frases de confirmação são estáticas, e não há trava de concorrência.**
  - **Onde:** `index.ts:274`, `:284` e `:292-299`.
  - **O que acontece:**
    - Rodar de novo o mesmo SQL repete a visita notificada, que não tem deduplicação.
    - Duas chamadas `comment` simultâneas passariam as duas pela pré-conferência antes de o comentário aparecer na
      listagem. A latência de indexação não foi medida: o comentário foi visto 35 s depois, e isso é só um limite superior.
  - **Correção:** aceitável numa sonda operada à mão. Para a 4.0, registrar que a pré-conferência **não** é a garantia de
    idempotência. A garantia é a vaga reservada antes da chamada, como a spec já desenha.
- **m14. A detecção real da 6.0 usaria de novo a conta viva do Rodrigo.**
  - **Onde:** `6_task.md:112-114`.
  - **O que acontece:** a detecção sobre o comentário `7505725928765984768` sairia "por sonda temporária". Como
    `author_details.id` é igual visto de qualquer conta (#123), a leitura pode sair pela conta da Karime (`active=false`).
  - **Correção:** acrescentar "leitura pela conta da Karime; se precisar da do Rodrigo, é desvio com autorização".
- **m15. A tarefa 1.0 continua desmarcada.**
  - **Onde:** `tasks.md:11`, `[ ] 1.0`.
  - **Correção:** marcar depois de tratar este review, como mandam o `tasks.md:59-60` e o `execute_task.md`.

## ✅ Destaques Positivos

- **Evidência fiel ao dado bruto.** Mais de 20 status, tempos, horários e ids conferidos contra `net._http_response`, sem
  divergência nas tabelas de premissas. A latência da resposta foi registrada como limite superior ("no máximo 89 s"),
  não como medida, o que é o registro honesto.
- **Isolamento de verdade.**
  - A sonda não importa supabase-js e não lê `SUPABASE_*`.
  - Contas e perfis são fixos no código, com `Object.hasOwn`, e a suíte prova que `__proto__`/`constructor` não passam.
  - O `social_id` é validado por regex ancorada e usado com `encodeURIComponent`.
  - O `LI_PUSH_SECRET` foi lido do Vault dentro do próprio SQL.
- **Travas em série antes do comentário:** frase por par, validador do RF-36, reconferência de autor, repost, ano e
  `can_post_comments`, pré-conferência, e `expect_no_post` para provar a premissa 6 sem risco. Resultado incerto
  (`http` nulo ou 5xx) vira `"uncertain"` e nunca é repetido.
- **O formato de erro saiu sem ato público.** O POST só vai depois do GET confirmar `resource_not_found`, com um id
  impossível. O controle de rota inexistente (`/commentz`) aplica a armadilha do #15 e separa 404 de rota de 404 de
  recurso com dado real.
- **Suíte das travas reproduzível:** 45/45 rodando agora. Cada portão afirma "sem `fetch`" e a contagem de POSTs, e os
  mutantes estão documentados.
- **Desvios registrados sem maquiagem:** conta viva, atos a mais, quem confirmou a premissa 1, o post do inverso que
  seria pulado em produção (209 dias e 110 caracteres), e a premissa 6 não repetida no inverso.
- **O caso negativo virou fixture:** a listagem de respostas vazia (`items=[]`, `total_items=null`) e o `reply_counter`
  como sinal barato para a 6.0.
- **Lista de remoção manual** completa, com conta, id, URL e horário, inclusive a resposta feita à mão.
- **Descobertas úteis de verdade:** `ugcPost` como `social_id`, `user_reacted` ausente, `network_distance` do comentário
  não confiável, e `parsed_datetime` exato ao milissegundo.
- **Ajustes com ids concretos** para as provas reais da 4.0 (`4_task.md:99-101`) e da 6.0 (`6_task.md:112-114`).
- **Estado final conferido:** sonda apagada (`list_edge_functions` e 404 às 20:46:55), edges de produção nas mesmas
  versões e nenhuma escrita em tabela do motor.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (repo em pt-BR; edge single-file no estilo da `unipile-push`) | ✅ |
| TypeScript/Node.js (Deno single-file; `any` igual à `unipile-push`, aceitável em sonda descartável) | ✅ |
| REST/HTTP (gate `x-li-secret`, `verify_jwt=false`, classificação de erro) | ⚠️ (M3: regra do 422 sem caminho implementável) |
| Logging (sem segredo; `comment` e `comment_result` separados) | ✅ |
| React | N/A |
| Testes | ⚠️ (45/45 reproduzido; sem cobertura de paginação nem de 200 malformado, M2) |
| `CLAUDE.md` raiz e `engajamento/CLAUDE.md` (banco como fonte de verdade, segredos no Vault, só `pbvjsixlqnuzcnqahbxu`, prova antes de construir) | ✅ |

## Recomendações

1. **(Antes de marcar a 1.0)** Reescrever o #126 e a divergência 3 conforme M1, e trocar a fixture da
   `techspec.md:246` pelas duas de repost.
2. **(Antes de marcar a 1.0)** Corrigir o `1_task.md:148-149` (M2) e as imprecisões m1 a m6 e m9. São edições de texto
   no próprio entregável, porque os contratos viram fixture.
3. **(Antes da 4.0)** Levar para a `4_task.md:49-50` e a `techspec.md:171-172` a regra de "pré-conferência não provada
   não publica", com teste de paginação esgotada e de 200 sem `items` (M2).
4. **(Antes da 4.0, decidir com a Karime)** Fechar a regra do 422 (M3): onde `invalid_post` é classificado, o default
   para 422 de `type` desconhecido, e como isso convive com a equivalência do `classifyLiError`.
5. Completar o registro do desvio com a rotina ativa na conta do Rodrigo e a hora da autorização dele (m8), e a ressalva
   de horário na confirmação da visita (m7).
6. Na 6.0, fazer a leitura da thread de teste pela conta da Karime (m14).
7. Na primeira vez que um 422 de limite aparecer, em piloto ou em produção, registrar o `type` como contrato novo.

## Veredito

**APROVADO COM OBSERVAÇÕES.** As sete premissas estão provadas na instância dedicada. A decisão de seguir para a 2.0 é
sólida, porque nenhum problema achado altera premissa, e a 2.0 (esquema inerte) não consome os pontos corrigidos.

Sobre os pontos pedidos:
- **Premissa 7 no teste inverso: prova o que a feature precisa.** A conta que comentou listou, pelo `comment_id`, a
  resposta de outra pessoa, com `thread_id` igual ao pai e `author_details.id` igual ao `li_senders.provider_id` de quem
  respondeu. É exatamente o caso da `watch`. O tempo foi registrado corretamente como limite superior (≤ 89 s).
- **Premissa 1: provada com ressalva.** A parte da API está provada nos dois sentidos. A confirmação humana existe só no
  inverso e sem correlação de horário (m7). A visita da conta da Karime ao Rodrigo segue sem confirmação, e isso está
  registrado. Como o RF-42 trata a visibilidade como aviso, a ressalva não bloqueia.
- **"Exatamente uma visita e um comentário": registrado como desvio** em "Desvios decididos" e no `README.md`, com a
  lista de remoção completa. Falta só a anotação inline no critério (m9).
- **Fidelidade da spec e dos contratos.** A maior parte é fiel. Três pontos foram afirmados além da evidência: a ordem
  dos posts e dos comentários (M1), o `id` de todo `ugcPost` e "com mídia" (m4), e a leitura cruzada de `author_details`
  (m5). Há ainda um fato contrariado pelo próprio dado (`impressions_counter`, m3). E a correção do 422 ficou sem caminho
  implementável na 4.0 (M3).

**Próximos passos:** aplicar as recomendações 1 e 2, que são edições de texto; marcar a 1.0 em `tasks.md`; e registrar
as recomendações 3 e 4 como condição de entrada da 4.0. A 2.0 só começa com nova autorização.
