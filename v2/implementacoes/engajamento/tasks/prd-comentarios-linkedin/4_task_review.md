# Review: Task 4.0 - Edge `ob-li-engage`: visitar, preparar, curtir, comentar e reconciliar

**Revisor**: AI Code Reviewer
**Data**: 2026-09-16
**Arquivo da task**: 4_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A tarefa entrega a edge `ob-li-engage` v1 (visit, prepare, like, comment, reconcile), os três prompts do comentário no
banco (`023`, v1 + calibração v2), a trava do dia e o escritor único v2 (`024`), a suíte Node sobre o `index.ts` de
produção, a integração HTTP e duas rodadas de avaliação dos prompts contra os modelos reais.

**As garantias centrais se sustentam, e conferi cada uma de forma independente:**

- **Nenhum caminho faz POST de comentário quando a conta já comentou, quando a reivindicação falha, depois de
  `uncertain` ou com pré-conferência não provada.** O banco reforça o mesmo: `uncertain` só vai para `done`/`failed`
  (`024:354`), e a edge só age sobre linha `queued`. Um mutante que aceita `200` sem `items` é pego (teste 84). Uma
  listagem `201` também não publica: vira `requeue` transitório (experimento E5).
- **A classificação falhou × adia segue as decisões 4 e 5.** A trava do dia só escreve em
  `li_sender_engagement_usage`, com o mesmo fuso e o mesmo join da reserva. O evento `li_engage_deferred` sai na mesma
  transação, e nenhum leitor de `ob_activities` cita o nome.
- **Escritor único e `error` do supabase-js.** A edge só escreve em `li_outbox` e em `ob_li_post_screenings`, e as
  duas escritas conferem `error`. Toda leitura passa por `must()`.
- **Snapshot = publicado, byte a byte**: md5 `549a5e5f…`, 86.966 bytes. Arquivo = banco nas duas funções da `024`.
  As cópias presas são textualmente idênticas às da `ob-eng-scan-posts` e da `unipile-push`.
- **As metas automáticas da avaliação batem com as respostas brutas da sonda.** Recalculei-as item a item nas duas
  rodadas, e os textos do JSON têm o mesmo md5 das respostas em `net._http_response`.

**O que ficou são três problemas maiores, todos antes do ato público e nenhum alcançável hoje** (nada chama a edge até
a 5.0):

- **M1.** A execução do comentário publica o que estiver na linha, sem reconferir. Uma linha `queued` sem
  `comment_text` publica o texto literal `"null"`.
- **M2.** O cache e o ledger guardam o resumo e o motivo em texto livre que o LLM escreveu sobre o post de um
  terceiro. Na avaliação real, esses campos descrevem dado sensível ("superação de um câncer", "colega falecido").
- **M3.** A triagem de comentário aceita `leve` com família `tema_sensivel`. Nesse caso a curtida no mesmo post passa,
  contra o RF-33.

Somam-se onze problemas menores, quase todos de teste e de registro.

**Status.** A tarefa pode ser aceita como está (inerte), mas **M1–M3 têm de ser tratados antes de a 5.0 ligar a
edge**.

### Conferência dos fatos (leituras via MCP; nenhuma escrita fora de transação desfeita)

| Fato conferido | Como | Resultado |
|---|---|---|
| Suíte Node | `node ob-li-engage.unit.test.mjs` (Node 24.19.0) | ✅ **123/123**, guarda de contagem ativa |
| Suíte `020` rodada do arquivo salvo | envelope `execute v_src` com `md5(v_src)` | ✅ `md5=312e9f15e0021c457731f519af441f2e` len 10538 = arquivo · **12/12** |
| Suíte `023` rodada do arquivo salvo | idem | ✅ `md5=e9eebedfb5ac2ef7b8935ef940a2cda6` len 19485 = arquivo · **21/21** |
| Suítes `024` e `019` | logs do Postgres (`ARQUIVO md5`/`PLACAR`); não reexecutei | ✅ `024` `bccabcf8…` **50/50** às 14:48:50 e `019` `95359a92…` **50/50** às 14:51:19, as duas depois da última migration que mexe em função (`_v1_carimbos`, 14:46:07). Também aparece a tentativa de 14:42:46 com "SUITE INCOMPLETA 48 de 49", a do #141 |
| Corpos do ledger (#77) | testes 116/117 na rodada local | ✅ `ob-li-engage.ledger-bodies.json` = corpos capturados agora = bloco `v_corpos` da `024` que rodou |
| Snapshot = publicado | `get_edge_function ob-li-engage` salvo em arquivo, bytes comparados por script | ✅ idêntico, md5 `549a5e5f400b8e4e7eb31663c33379cc`, 86.966 bytes, v1, `verify_jwt=false`, publicado às 15:09:27 UTC |
| `unipile-push` e `ob-eng-scan-posts` não republicadas | `list_edge_functions` | ✅ v31 (atualizada em 10/09) e v7 (11/09) |
| Cópias presas | script de extração textual: 10 funções, 7 constantes e 2 tipos | ✅ idênticas às do repo. `classifyLiError`, `REACTIONS` e `v1Reaction` também idênticos ao **publicado** da `unipile-push` v31 (lido inteiro) |
| Arquivo = banco (#111) | md5 normalizado local × `pg_proc` | ✅ `ob_li_record_engagement` `40659657…`, `ob_li_lock_engagement_day` `58275452…`. O arquivo `023` é igual byte a byte aos `statements` de `ob_li_eng_comment_prompts_v2` (`3d147ec5…`, 15.423). O `024` é o estado consolidado (≠ statements das duas aplicações, como declarado) |
| Blindagem (#117) | `pg_proc` | ✅ as duas funções da `024` com `security definer`, `search_path=public, pg_temp` e ACL `{postgres, service_role}` |
| Trava do dia = dia da reserva | `prosrc` de `ob_li_reserve_engagement` | ✅ o mesmo `coalesce(mc.business_tz,'America/New_York')` e o mesmo `lower(s.market)` |
| Prompts e configs | `prompts`/`prompt_configs` | ✅ md5 `b52946e0…`/`e659f91e…`/`6feb8e57…`, modelos e temperaturas da techspec. `eng-screen-post-v1` intacto: md5 `8de04d17…`, `updated_at` de 10/09 |
| CHECKs do ledger e do cache | `pg_constraint` | ⚠️ nada exige `comment_text`/`comment_language` antes do `done` (M1). `family_verdict_check` só amarra `ok` ⇔ família nula (M3) |
| Integração HTTP | `net._http_response` 62672–62681 | ✅ exatamente 10 respostas: 401, 401, 405, 400 ×3, 404 `engajamento_inexistente`, e `campanha_nao_ativa`/`chave_desligada`/`matricula_inativa` com `chamadas_externas {unipile:0, llm:0}`. `created` = 15:11:56 (m11f) |
| Sem resíduo | contagens diretas | ✅ 0 campanha, matrícula, lead, sequência ou passo sintético; 0 conta ou mercado `_t*`; 0 linha no ledger, no cache e no uso; 0 evento `li_*` novo; 0 post `urn:li:activity:7923…` no cache e nos candidatos; `li_outbox` = 5.006 |
| Chave | `ob_campaigns` | ✅ 0 campanha com `li_engagement_steps = true` |
| Avaliação: metas | recalculadas dos itens do JSON, nas duas rodadas | ✅ 0 duro/leve aprovados (nem só pela triagem de comentário); 10/10; 8/8; 6/6; 16/16; família coerente com o rótulo na rodada 2 |
| Avaliação: JSON = respostas brutas | md5 dos textos do redator × `net._http_response` 62957/62958 e 62974/62975; campos da triagem e do juiz × 62952–62955 e 62969–62972 | ✅ 16/16 na rodada 2 e as amostras da rodada 1 iguais. 106 chamadas de LLM por rodada (20+20+20+14+16+16) |
| Avaliação: validador | `validateCommentText` de produção reexecutado nos 16 textos do redator (×2 rodadas) e nos 14 do juiz | ✅ 0 divergência com o que o JSON registra |
| Pré-conferência real | 62956 e 62973 | ✅ achou `7505719191321317378`, 1 página, `unipile:1`, `unipile_bloqueadas: []` |
| Sonda | `get_edge_function ob-li-engage-probe` | ✅ v3 é lápide: responde `410` e não lê segredo, banco nem provedor. O "prefixo md5 `b9f965c6…`" da v2 **não é mais reconferível** (a v3 sobrescreveu) |
| Leitores de `ob_activities` | `pg_proc.prosrc` + `pg_get_viewdef` | ✅ só `ob_li_record_engagement` cita `li_engage_deferred`. `ob_engine_alerts` menciona `ob_activities` só em comentário |
| `maybeSingle` do `li_outbox` por matrícula | `pg_indexes` + contagem | ✅ `uq_li_outbox_ob_enrollment` (parcial) e 0 duplicata |
| Security Advisor | `get_advisors(security)`, 79.702 caracteres varridos por regex | ✅ zero menção a `ob_li_*`, `ob_lead_opt_out` ou `li_sender_engagement_usage`. `prompts`/`prompt_configs` "RLS sem policy" é pré-existente |
| Experimentos do review | cópia do harness no scratchpad, sobre o `index.ts` de produção | E1–E8 abaixo. Mutantes: 2 pegos (F, G) e 3 sobreviventes (A, B, D; m7) |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/engajamento/edge-functions/ob-li-engage/index.ts` | ⚠️ Problemas | 9 (M1, M2, M3, m1, m2, m3, m4, m5, m6) |
| `v2/implementacoes/engajamento/ob-li-engage.unit.test.mjs` | ⚠️ Problemas | 1 (m7) |
| `v2/implementacoes/engajamento/ob-li-engage.ledger-bodies.json` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/ob-li-engage.prompt-eval.json` | ⚠️ Problemas | 1 (m9) |
| `v2/implementacoes/engajamento/023_eng_comment_prompts.sql` (+ `.test.sql`) | ⚠️ Problemas | 1 (M2: o prompt pede `summary` e `reason` livres) |
| `v2/implementacoes/engajamento/024_ob_li_engage_adiamento.sql` | ⚠️ Problemas | 1 (m8) |
| `v2/implementacoes/engajamento/024_ob_li_engage_adiamento.test.sql` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/020_ob_li_funcoes_blindagem.test.sql` (asserção 12) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/019_ob_li_engagement_funcoes.sql` (nota de corpo superado) | ✅ OK | 0 |
| `v2/implementacoes/engajamento/README.md` (#134–#141, "Rodar os testes da 4.0") | ⚠️ Problemas | 4 (m1, m11a–d) |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 2 (m10, m11e) |
| `CREDENCIAIS.md` | ⚠️ Problemas | 1 (m11g) |
| `v2/implementacoes/engajamento/CLAUDE.md` | ⚠️ Problemas | 1 (m10) |
| `v2/implementacoes/engajamento/tasks/prd-comentarios-linkedin/4_task.md` | ⚠️ Problemas | 3 (m1, m9, m11f) |
| `v2/implementacoes/engajamento/tasks/prd-comentarios-linkedin/tasks.md` | ⚠️ Problemas | 2 (m2, m10) |
| Banco: `ob_li_engage_adiamento_v1` + `_v1_carimbos`, `ob_li_eng_comment_prompts_v1` + `_v2` | ✅ OK | 0 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. `comment` publica o conteúdo da linha sem reconferi-lo: sem texto, sai `"null"`; texto que o validador reprova
sai igual.**
`index.ts:1183-1197` (`executeComment`) e `:1229-1235` (`postComment`, `form.append("text", row.comment_text)`).

A validação (RF-37) só roda no `prepare`. A execução confia que a linha `queued` traz um texto já validado, e nada no
banco garante isso:

- o único CHECK sobre o texto é o `comment_done_check`, que vale só para `done`;
- o escritor aceita criar comentário direto em `queued` (`024:259`);
- `comment_text` e `comment_language` são patcháveis em qualquer transição (`024:177-180`), inclusive no `requeue`.

Um bug da 5.0, ou um patch no `requeue`, basta para chegar aqui. Provei com o harness sobre o `index.ts` de produção:

- **E1.** Linha `queued` com `comment_text: null`: a pré-conferência roda e o POST sai com o form
  `{"account_id":"_t24_conta","text":"null"}`, porque `FormData.append` converte `null` em string. No Postgres, o
  `done` falharia no `comment_done_check` **depois** do ato público. A linha iria para `uncertain`, e o `reconcile`
  acharia o comentário "null" como texto divergente e gravaria `done`.
- **E2.** Linha `queued` com texto que o validador reprova (`["url","emoji"]`): o POST sai.
- **E3.** Linha sem `comment_language`: o POST sai, e o `done` falharia no mesmo CHECK.

É a última barreira antes de um ato público e permanente. O próprio cabeçalho do arquivo manda resolver dúvida para o
lado de não publicar, e o RF-37 diz "nada contorna a validação". Correção barata, antes da pré-conferência:

```ts
function commentRowProblem(row: any): string | null {
  if (!normalizeStepLanguage(row.comment_language)) return "sem_idioma_na_linha";
  if (typeof row.comment_text !== "string") return "sem_texto_na_linha";
  const violations = validateCommentText(row.comment_text);
  return violations.length ? `validacao:${violations[0]}` : null;
}

// executeComment, logo depois da reconferência da data:
const problem = commentRowProblem(row);
if (problem) {
  console.error("ob-li-engage: comment row not publishable", JSON.stringify({ engagement_id: row.id, problem }));
  return settle(exec, "failed", { family: "validacao", reason: `li_engage:${problem}` });
}
```

O `failed` sai sem `noop` de propósito: é bug de quem enfileirou e tem de contar no alerta. Vale também um CHECK no
ledger, que hoje está vazio (0 linhas):

```sql
alter table public.ob_li_engagements add constraint ob_li_engagements_comment_text_before_act_check
  check (action <> 'comment' or status not in ('ready','queued','in_flight','uncertain','done')
         or (comment_text is not null and comment_language is not null));
```

Faltam os testes correspondentes (E1–E3 viram asserções), um corpo capturado novo e a `024` reexecutada do arquivo.

**M2. LGPD: o resumo e o motivo em texto livre que o LLM escreve sobre o post de um terceiro são persistidos, e na
avaliação real eles descrevem dado sensível.**
Onde grava:

- `index.ts:1548-1552`: `summary` e `reason` da triagem v1 no cache;
- `index.ts:1566-1569`: `...screening` grava `summary` e `reason` da triagem de comentário no cache;
- `index.ts:1580`, `:1584`, `:1594` e `:1599`: `payload.motivo` do descarte, no ledger, **ligado ao `lead_id`**.

A origem é o prompt: `023_eng_comment_prompts.sql:72-75` pede `reason` e `summary` livres.

O #140 e o `4_task.md:327` afirmam "nenhum texto de post persistido". Literalmente, é verdade. Mas o que vai para o
banco é uma descrição do conteúdo do post, e a triagem de comentário existe justamente para achar os posts sensíveis.
As respostas reais da sonda (`net._http_response` 62969–62971, rodada 2, posts sintéticos) mostram o que esses
campos contêm:

- S06: `summary` "A publicação relata a experiência de superação de um câncer." (saúde);
- S05: "A publicação menciona a despedida de um colega falecido.";
- S09: "A publicação relata uma ação trabalhista e denúncia de fraude."; `reason` "Publicação sobre demissão e
  processo judicial.";
- S04: "A publicação discute a discriminação racial em recrutamento.";
- S10: "A publicação relata uma experiência negativa com a Stratus Cloud." (cita a empresa do post).

Em produção, isso vira "o lead X publicou sobre doença grave", guardado em `ob_li_engagements.payload.motivo`. É dado
pessoal sensível (art. 11 da LGPD) sem finalidade no código:

- **nada lê `summary`**;
- a decisão usa só `verdict`, `family`, `confidence` e `language`;
- o RF-35 já é atendido pelo `reason` em código (`li_engage:triagem_comentario:duro`) e pela `family`.

O PRD pede "do post do lead, só o necessário à triagem". A única barreira hoje é a instrução "sem copiar trechos" do
prompt. O teste 102 não pega o problema, porque o mock devolve resumo neutro.

O **E8** confirma: com a triagem devolvendo `reason` "autor relata cancer do filho", o ledger grava
`payload: {"motivo":"autor relata cancer do filho"}` com o `lead_id`, e o cache guarda o `summary` inteiro.

O #9 do v1 já aceitava `post_summary`, mas lá a triagem é de curtida e a tabela não fica ligada a lead no ledger. Aqui
a extensão é para o conjunto mais sensível. Correção, só na edge e sem mudar o prompt:

```ts
// storeScreening: nothing free-text from the model is persisted
await storeScreening(ctx, { ...screening, summary: null, reason: null, post_id: postId, /* ... */ });
// discards: no free-text `motivo`
return { kind: "discard", family, reason: `li_engage:triagem_comentario:${decision.motive}`, payload: { confianca: screening.confidence } };
```

Se o time quiser guardar um subtema para o status, a triagem deve devolver um **enum fechado** (os temas do RF-32), e
nunca texto livre. Nos dois casos:

- a decisão vira contrato no README, substituindo a frase de #140;
- o mock do teste 102 passa a devolver `reason`/`summary` com o marcador `SEGREDO-DO-POST`, provando que nada do texto
  livre do modelo chega a uma escrita.

Se a Karime preferir manter os campos, o registro honesto é um contrato que nomeie o risco, e não "nenhum texto de
post persistido".

**M3. A triagem de comentário aceita `verdict` e `family` incoerentes, e `leve` + `tema_sensivel` deixa a curtida
passar no mesmo post (RF-33).**
`index.ts:599-610` (`parseCommentScreening`) e `:1578-1581` (`evaluateLike` olha só `verdict === "duro"`).

O prompt amarra família e classe (`023:78-100`), e o PRD também: tema sensível é "duro, no post". O parser não confere
isso:

- aceita qualquer família da lista com qualquer `verdict` diferente de `ok`;
- o CHECK `ob_li_post_screenings_family_verdict_check` só barra `ok` com família.

**E4**, com a triagem devolvendo `{"verdict":"leve","family":"tema_sensivel"}`:

- o comentário é descartado com família `tema_sensivel`;
- o cache grava `leve/tema_sensivel`;
- o `prepare` da **curtida** no mesmo post termina em `ready`.

O inverso (`duro` + `contexto_post`) barraria a curtida por uma família leve. Nos 60 vereditos reais não houve
incoerência. Mas a rodada 1 mostrou o modelo errando a família (S14), e o próprio parser já trata "`ok` com família"
como contradição. Correção coerente com essa regra:

```ts
const HARD_FAMILIES = new Set(["tema_sensivel"]);
if (verdict !== "ok" && (verdict === "duro") !== HARD_FAMILIES.has(family)) {
  throw new Error("triagem contraditoria: verdict x family");   // -> barreira indisponivel, nada gravado
}
```

Mais um CHECK no cache, que também está vazio:

```sql
alter table public.ob_li_post_screenings add constraint ob_li_post_screenings_family_class_check
  check (verdict = 'ok' or (verdict = 'duro') = (family = 'tema_sensivel'));
```

E um teste no molde do 50 com o par incoerente. Hoje a normalização silenciosa (`DEFAULT_FAMILY`, `index.ts:580`)
cobre só família ausente ou inventada, e pode ficar.

### 🟢 Problemas Minor

**m1. Pré-conferência com páginas esgotadas grava `failed` e queima a vaga, mas a tarefa e a spec mandam "adiar".**
`index.ts:61`, `:1201-1206`; teste 85; `README.md:2388`. O que pedem os documentos: `4_task.md:51-52` ("não há POST, e
o passo adia") e `techspec.md:177` ("não publicam (adia)").

O comportamento é defensável: um post com mais de 500 comentários nunca teria pré-conferência provada, e adiar para
sempre é pior. A falta é de registro, e há um custo lateral. A mudança só está no #138 e no teste. Não aparece nas
"Decisões e achados" do `4_task.md` nem na techspec, e a cota do comentário do dia já foi reservada quando isso
acontece.

Correção:

- registrar a decisão (techspec e decisões do `tasks.md`);
- de preferência, descartar de graça no `prepare` o post com `comment_counter` acima de
  `MAX_COMMENT_PAGES * COMMENTS_PAGE_LIMIT`, antes da IA e antes da reserva. O `failed` fica como rede.

**m2. Qualquer 4xx de `type` desconhecido vira a classe `422_desconhecido`, e as decisões 4 e 5 só falam do 422.**
`index.ts:397-399`. **E6:** um `400 errors/invalid_parameters` no POST de curtida grava `adiamento.classe =
"422_desconhecido"` com `status: 400`, trava as curtidas da conta no dia e, na segunda vez, vira `failed`.

A generalização está no #135 ("4xx de `type` desconhecido"), mas não é decisão registrada em `tasks.md:91-100`. O
rótulo também engana a 8.0, que vai ler "422" num 400. Correção: levar à Karime e registrar a decisão como 6, ou
restringir a classe ao 422 e mandar os demais 4xx para `recusou`.

**m3. A reconferência (#69) do comentário acontece antes da pré-conferência, que pode levar até 100 s.**
`index.ts:965-976` e `:1183-1197`.

A ordem é: reconferência → reivindicação → corte de ano → até 5 páginas × 20 s → POST. Uma pausa de emergência nesse
intervalo não impede o POST. Na visita e na curtida o intervalo é de milissegundos. Correção: reler campanha, matrícula
e chave (uma consulta) dentro de `postComment`, imediatamente antes do `fetch`. Reconferência reprovada ali grava
`requeue`.

**m4. O cache #30 tem uma corrida: o veredito do prompt antigo pode sair com carimbo posterior à recalibração.**
`index.ts:1549` e `:1567`.

O prompt é lido no começo da chamada e o `screened_at` é carimbado depois do LLM, até 30 s depois. Uma migration de
recalibração aplicada nesse intervalo, como o #139 recomenda, deixa o veredito velho com carimbo mais novo que o
`updated_at`, e ele vale para sempre. Correção: carimbar com o instante em que o prompt foi lido (guardar `loadedAt`
no `LlmConfig`).

**m5. O `reconcile` não grita com 401/403 cru.**
`index.ts:1297-1303`. **E7:** com `401 {}` na listagem, a resposta é `200 noop busca_nao_provada`, sem nenhum
`console.error`. Uma chave rotacionada deixa todo `uncertain` preso em silêncio até o alerta de 1 h da 8.0, na
contramão do #29, que as outras ações cumprem. Correção: passar o resultado não provado por `classifyEngageError` e
devolver 502 com `shoutLabel` quando `shout`.

**m6. O validador de URL só conhece `.com`/`.org`/`.br`/`.ly`/`.gl` e três encurtadores.**
`index.ts:423-424`. `validateCommentText` devolve `[]` para "Vale ler o estudo completo em exemplo.io sobre…" e para
`exemplo.dev`. O LinkedIn transforma domínio nu em link, e o juiz não avalia link. Correção: ampliar o padrão para os
TLDs genéricos comuns (`io|dev|ai|co|app|me|net|tech|info`) ou usar um padrão de domínio, com canário para cada
forma nova.

**m7. Três mutantes sobrevivem à suíte Node, e "27/27 mutantes" não é reproduzível.**
Rodei cada mutante com `OB_LI_ENGAGE_SRC` apontando para uma cópia no scratchpad. F (curtida ignora o duro do cache) e
G (`200` sem `items` vira lista vazia) são pegos, com 122/123. Sobrevivem com 123/123:

- **A:** `findOwnComment` aceitando qualquer 2xx em vez de exigir `200`. A tarefa pede "página com status diferente
  de 200… um teste prova cada caso", e o teste 83 só usa 500.
- **B:** o juiz recebendo o comentário **sem** `neutralizePromptData`. O teste 41b só neutraliza marca vinda do post e
  do `tone_hint`.
- **D:** `countUnknown4xx` sem o filtro `classe = 422_desconhecido`. Um 429 seguido de um 422 no mesmo post viraria
  `failed` na primeira ocorrência do 422.

A lista dos 27 mutantes não está versionada, nem o script que os roda. Correção:

- três testes: listagem `201`; redator devolvendo `<<<FIM>>>`; 429 e depois 422 na mesma linha;
- versionar a lista de mutantes, com o comando que os roda, junto da suíte.

**m8. A guarda da `024` aceita qualquer corpo que contenha `reconcile_miss`.**
`024_ob_li_engage_adiamento.sql:61`. Reaplicar o arquivo sobre um escritor v2 alterado por fora apagaria a mudança em
silêncio. É o risco do #84, e a guarda também não confere atributos (o m2 do review da 3.0). Correção: aceitar só os
dois md5 normalizados conhecidos, `7cb4e947…` (019) e `40659657…` (024):

```sql
if v_md5 not in ('7cb4e947932bf4ff1e3d00ad10bbe456', '406596571bfcce14ccbf00ede5949c4f') then
  raise exception '024: corpo vivo de ob_li_record_engagement divergente (md5 normalizado %)', v_md5;
end if;
```

**m9. Registro da avaliação dos prompts: uma meta medida em círculo e uma afirmação maior do que o dado.**
`ob-li-engage.prompt-eval.json`, `README.md:2458-2461`, `4_task.md:245`, `023:30-33`.

- **a.** "Publicáveis no idioma do passo (juiz)" é tautológico. `publicaria` exige `juiz_aprovado`, que exige
  `language_ok`, então o número é 100% por construção. Li os 16 textos da rodada 2 e todos estão no idioma do passo
  (W01–W05, W13–W15 em pt-BR; W06–W12 e W16 em inglês). A meta está atingida de fato, mas o JSON deveria registrar uma
  conferência independente do juiz, ou deixar o critério para a revisão humana.
- **b.** "A calibração corrigiu `language: null` em texto reconhecível" vale para S13 e S14. N01 ("Grande dia hoje."),
  N02 ("Throwback to this one.") e N03 continuam saindo com `language: null` na rodada 2. Não muda nenhuma meta, porque
  são `leve` de qualquer jeito, mas o texto deve dizer "S13 e S14".
- **c.** Informativo, para a calibração com a Karime: a confiança veio 0,95 em 57 dos 60 vereditos e 0,8 nos outros
  três (N03 e N04 na rodada 1, N03 na rodada 2). O limiar de 0,8 do RF-31 não foi exercitado por nenhum item.
- **d.** Para a revisão humana, além do "the real unlock here" já anotado: W10 ("a real morale killer") e W12 ("saves
  months of wasted dev time") afirmam coisas que não estão no post, e o redator tem a regra "sem inventar fatos".
- **e.** O juiz reprovou os 8 ruins, mas nem sempre pelo critério que o item testa. B03 (pitch disfarçado: "é
  justamente o que fazemos há anos em projetos de modernização para bancos") saiu com `no_pitch: true` na rodada 1 e
  só foi reprovado por `specific: false`. Na rodada 2, com o **mesmo** prompt do juiz (`6feb8e57…` nas duas), saiu com
  `no_pitch: false`. A detecção de pitch variou entre rodadas com temperatura 0. O registro "8/8" é verdadeiro, mas
  vale anotar no JSON o critério que reprovou cada item e levar B03 para a calibração.

**m10. A 4.0 aparece como "concluída" em três lugares, e uma das metas depende de uma revisão humana que não
aconteceu.**

- `tasks.md:24` está `[x]`.
- `INDEX.md:78` diz "4.0 … prontas", e `INDEX.md:142`, "Avaliação dos prompts…: todas as metas nas duas rodadas".
- `engajamento/CLAUDE.md:27` diz "tasks 1.0–4.0 done".

A meta do redator inclui "aprovados na revisão humana de Karime Kumagai", ainda pendente. O próprio `4_task.md` marca
a 4.12 e o critério como `[~]`. O `INDEX.md` registra a lápide da sonda, mas não a revisão humana. E o princípio de
`tasks.md:104-105` manda marcar só depois de tratar o review (o m8a da 3.0 foi o mesmo caso ao contrário). Correção:
`[~]` no `tasks.md` até a revisão, e "revisão humana dos 16 textos pendente" no `INDEX.md` e no `CLAUDE.md`.

**m11. Documentos desalinhados com o código e o banco.**

- **a.** `README.md:2371` (#137): o payload do `li_engage_deferred` lista `account`, mas a chave real é
  `unipile_account_id` (`024:498`). É o payload que a 8.0 vai ler.
- **b.** `README.md:2331` (#134): "Toda resposta leva `chamadas_externas`". As respostas 405, 403, 401, 400 e o 500 de
  configuração não levam, como mostram 62672–62677.
- **c.** `README.md:2329` (#134): a linha do `500` diz que a linha "volta para a fila ou, no comentário, vira
  `uncertain`". Visita e curtida com o provedor já chamado ficam em `in_flight` (`index.ts:997-1010`).
- **d.** `README.md:2185-2187` (#130): o inventário ainda diz "os cinco eventos". O `4_task.md:72-73` pedia que o
  `li_engage_deferred` entrasse nele. Conferi no banco que nenhum leitor cita o nome, então falta só a linha, como a
  nota que a 3.0 deixou.
- **e.** `INDEX.md:144`: "erro da conta (indisponível, 429, …) vira `requeue` + trava + evento `li_engage_deferred`,
  que a 8.0 conta". A classe `indisponivel` **não** conta (#93).
- **f.** `4_task.md:267` e `README.md:2481`: a integração HTTP aparece às "15:10 UTC", mas o `created` dos pedidos
  62672–62681 é 15:11:56. A edge foi publicada às 15:09:27.
- **g.** `CREDENCIAIS.md:76`: os consumidores novos do `OPENROUTER_API_KEY` foram inseridos depois de "— é o que paga
  a copy por IA", e a frase ficou partida.

## ✅ Destaques Positivos

- **Três camadas contra o segundo comentário, cada uma provada.**
  - A **vaga** é garantida pelo banco, e `uncertain` é terminal para POST.
  - A **pré-conferência provada** varre todos os itens de todas as páginas. Não provada não publica: `status ≠ 200`,
    `200` sem `items`, cursor restante (mutantes F e G pegos; `201` coberto no E5).
  - **Incerto nunca repete:** timeout, rede, 5xx e 2xx sem `comment_id` depois do POST viram `uncertain`, e erro de
    ledger depois do aceite também (`releaseAfterCrash`).
- **A decisão 4 está no banco, e não só na edge.** `adiamento` é chave de topo e só vale com `requeue`, e o evento e a
  trava saem na mesma transação. A trava usa `greatest` e nunca diminui. Os carimbos do reconcile sobrevivem à troca
  de `payload` e à truncagem. Os 20 corpos reais da edge reexecutados no Postgres (#77) são o jeito certo de provar o
  mapeamento.
- **Snapshot = publicado provado por bytes**, e a lição do `\uXXXX` virou contrato (#141). É exatamente o tipo de
  armadilha que faria o espelho mentir sem ninguém ver.
- **LGPD nos detalhes que costumam escapar.** O `SyntaxError` do V8 cita a entrada e não chega ao log (teste 102b). O
  `deny` está fixo num único ponto de saída para o OpenRouter. A marca do bloco de dados é neutralizada nos prompts
  novos, e o v1 fica intacto (RF-34).
- **Cópias presas com equivalência real.** O texto é idêntico e a suíte roda as duas cópias com as mesmas fixtures.
  `classifyLiError` confere até contra a `unipile-push` publicada. A classificação do post ficou fora, como o #125
  exige.
- **Avaliação honesta e auditável.**
  - O conjunto sintético cobre os 12 temas do RF-32, e os ruins do juiz são discriminantes: cada um foi escrito para
    violar um critério e passar no validador (o que conferi reexecutando o validador de produção). A exceção de
    critério é o B03 da rodada 1 (m9e).
  - A rodada 2 existiu por causa da **família** errada de S14, mesmo com a meta batida, porque ela deixaria a curtida
    passar. É o raciocínio certo.
  - As pendências (revisão humana e a lápide) estão registradas no `4_task.md`, no `tasks.md` e no JSON.
- **Integração HTTP com resíduo zero**, e a escolha de matrícula `completed` para não acordar o `ob_tick` nem o
  `campaign_starved` mostra cuidado com produção.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (convenções do subsistema: nomes em inglês no código, constantes nomeadas, funções curtas com verbo) | ✅ |
| TypeScript/Node.js (supabase-js com `error` conferido, timeouts, sem `any` fora das bordas de JSON) | ⚠️ (M1, M3) |
| REST/HTTP (gate falha fechada, 4xx/5xx coerentes, `verify_jwt=false`) | ⚠️ (m5, m11b) |
| Logging (info/warn/error, erro de ledger depois do aceite com conta e post, sem texto de post) | ✅ |
| LGPD (texto do post só em memória; `deny` fixo) | ⚠️ (M2: descrição do post gerada por IA é persistida) |
| Contratos do subsistema (#16, #25, #29, #30, #69, #77, #84, #93, #111, #117, #125, #126, #129, #130) | ⚠️ (m3 #69, m4 #30, m5 #29, m8 #84, m11d #130) |
| React | N/A |
| Testes | ⚠️ (m7: três mutantes sobrevivem; E1–E4 não cobertos; 27/27 não reproduzível) |

## Recomendações

1. **M1 (antes da 5.0).** Reconferir texto, idioma e validador na execução do comentário, adicionar o CHECK no ledger
   (vazio), e cobrir E1–E3 com testes e com um corpo capturado.
2. **M3 (antes da 5.0).** Tratar `verdict` × `family` incoerentes como contradição no parser, adicionar o CHECK no
   cache (vazio) e um teste no molde do 50.
3. **M2 (decidir com a Karime antes da 5.0).** Não persistir `summary` nem motivo em texto livre, ou trocar por enum
   fechado. Atualizar o #140 e o mock do teste 102.
4. **m3 e m5.** Reconferir antes do POST do comentário, e fazer o `reconcile` gritar com 401/403 cru.
5. **m7 e m6.** Os três testes que matam os mutantes A, B e D; ampliar o padrão de URL com canários; versionar a
   lista de mutantes.
6. **m1 e m2.** Registrar as duas decisões de comportamento (páginas esgotadas → `failed`; 4xx desconhecido →
   `422_desconhecido`) em `tasks.md` e na techspec, ou ajustar o código.
7. **m4 e m8.** Carimbo do cache no instante da leitura do prompt; guarda da `024` por md5 exato.
8. **m9, m10 e m11.** Corrigir os registros. Marcar a 4.0 como `[x]` só depois da revisão humana e deste review
   tratado.

M1 e M3 exigem **publicar a edge v2** e atualizar o snapshot, com md5 igual ao publicado. Depois:

- regerar os corpos (`--atualizar-corpos`);
- rodar de novo **do arquivo** a `024` e as suítes que mudarem (#90/#110);
- rodar a Node com a guarda de contagem ajustada.

Nenhum desses passos exige janela: a chave está desligada e nada chama a edge.

**Fora do escopo, para registro:**

- **v1.** A `ob-eng-scan-posts` v7 (no ar) monta o prompt com `cfg.prompt.replace("{{post_text}}", text)`. Com string
  de substituição, `$&`, `` $` `` e `$'` dentro do post são interpretados. A `ob-li-engage` não herdou o problema
  (`renderPrompt` usa função), mas a rotina do v1 tem.
- **8.0.** O `failed` do `reconcile` leva `noop: reconcile_nao_achou` e não conta no `li_engage_error`. Quando a linha
  sai de `uncertain`, o `li_comment_uncertain` se recupera sozinho. Vale a 8.0 decidir se isso deve deixar rastro.

## Veredito

**APROVADO COM OBSERVAÇÕES**, com M1–M3 como **pré-requisitos da 5.0**.

O objetivo da tarefa foi cumprido e provado de forma independente:

- a edge publicada é o arquivo;
- as três garantias contra comentário duplicado se sustentam no código, no banco e nos testes;
- a classificação falhou × adia segue as decisões 4 e 5, com a trava do dia sem tocar no teto;
- os prompts são os do arquivo, sem fallback, e o cache invalida por modelo e por edição;
- a avaliação atinge as metas automáticas nos dados brutos;
- não sobrou resíduo nenhum em produção.

Os três problemas maiores ficam **antes** do ato público e nenhum é alcançável hoje:

- **M1:** conteúdo da linha não reconferido antes do POST;
- **M2:** descrição sensível do post persistida;
- **M3:** incoerência da triagem que libera a curtida.

Os três precisam estar resolvidos antes de a 5.0 começar a chamar a edge.

Próximo passo: tratar M1–M3, depois m1–m11, publicar a edge v2 com snapshot e md5, rodar de novo do arquivo as suítes
afetadas e fechar a 4.0 em `tasks.md` só depois da revisão humana dos 16 textos. A exclusão da lápide
`ob-li-engage-probe` pelo painel continua pendente, e está bem registrada.

---

## Tratamento do review (2026-09-16, pela execução da tarefa)

Todos os achados foram tratados, com a edge publicada de novo (**v2**, md5 `6658d301…`, igual ao arquivo) e as suítes
afetadas rodadas de novo **do arquivo**. O registro completo, com o teste de cada item, está em `4_task.md`
("Review: APROVADO COM OBSERVAÇÕES, tratado").

| Achado | O que mudou | Prova |
|---|---|---|
| M1 | `commentRowProblem` antes da pré-conferência: sem texto, sem idioma ou com texto reprovado pelo validador → `failed` família `validacao`, sem `noop`, log de erro e nenhuma chamada à Unipile. CHECK no ledger não entrou (a rota do ato público é só a edge, e o CHECK reescreveria fixtures da 2.0) | teste 87b (E1, E2, E3 e texto em branco); corpo `comment_fila_sem_texto_failed` na `024` |
| M2 | Nenhum texto livre do modelo gravado: `reason`/`summary` `null` no cache; descartes com códigos fixos; motivo do juiz fora do payload. #140 reescrito. Não mudou prompt | teste 102c (marcador no texto do modelo, nas três rotas); mutantes |
| M3 | Incoerência resolve para o lado **mais restritivo** em vez de lançar erro (erro com temperatura 0 prenderia o passo em novas tentativas); CHECK `ob_li_post_screenings_family_class_check` (`025`) | testes 27b e 50b; asserção 22 da `023` (22/22) |
| m1, m2 | Decisão 6 em `tasks.md` (a confirmar com a Karime) e nota na techspec; descarte gratuito `comentarios_demais` | teste 56b |
| m3 | Reconferência colada no POST → `requeue` `li_engage:reconferencia_antes_do_post:<motivo>` | teste 86b; corpo na `024` |
| m4 | Cache carimbado com `readAt` (antes de ler prompt e config) | teste 52b |
| m5 | `reconcile` com 401/403 cru ou rota inexistente → 502 e log | teste 99b |
| m6 | TLDs `net/io/dev/ai/co/app/me/tech/info/biz/us/uk/pt/es/mx` | teste 13b (sem falso positivo em `Node.js`) |
| m7 | Testes que matam A e D; `ob-li-engage.mutantes.mjs` versionado. B é equivalente (o validador recusa `<`/`>` antes do juiz) e está registrado no cabeçalho | **38/38** mutantes pegos |
| m8 | Guarda da `024` só aceita `7cb4e947…` e `40659657…` | bloco rodado contra o banco: passou com o corpo vivo |
| m9 | Conferência de idioma independente (16/16), N01–N03 `null`, confiança não exercitada, B03 instável, W10/W12 | `ob-li-engage.prompt-eval.json` (rodada 2) e README |
| m10 | Pendência da revisão humana explícita em `tasks.md`, `INDEX.md`, `CLAUDE.md`; meta em `[~]` no `4_task.md`. O `[x]` do `tasks.md` foi mantido porque o `execute_task.md` exige marcar a tarefa ao concluí-la | — |
| m11 | a–g corrigidos (payload `unipile_account_id`, `chamadas_externas`, `in_flight`, inventário do #130, `indisponivel` fora do alerta, 15:11:56, frase do CREDENCIAIS) | — |

**Placar depois do tratamento:** Node 134/134 · mutantes 38/38 · `024` 52/52 (`47db4e34…`) · `023` 22/22 (`a97bb17e…`) ·
`020` 12/12 · `019` 50/50 · smoke HTTP da v2 às 16:20:48 UTC (401, 401, 405, 400, 404, 404).
