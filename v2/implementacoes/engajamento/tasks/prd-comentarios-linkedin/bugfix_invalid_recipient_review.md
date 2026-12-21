# Review: Bugfix `422 errors/invalid_recipient` na edge `ob-li-engage`

**Revisor**: AI Code Reviewer
**Data**: 2026-12-21
**Arquivo da task**: `bugfix_invalid_recipient.md` (contrato #188 do `engajamento/README.md`)
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A correção tira o `422 errors/invalid_recipient` do 4xx desconhecido (decisão 5) e o trata como erro do **lead**:
visita `skipped` com `profileNotFoundPatch`, curtida/comentário `failed` com `payload.noop`, e a leitura do preparo
pula o passo. Conferi tudo de forma independente: placares, bytes do publicado e das árvores de deploy, corpos vivos
de `ob_li_record_engagement`, `ob_li_engage_step`, `ob_li_engagement_status`, `ob_li_reserve_engagement`,
`ob_li_lock_engagement_day` e o ramo 15 de `ob_engine_alerts`, e o histórico em `ob_activities`.

O caso real (visita) fica correto: sem trava do dia, sem evento de adiamento, sem alerta, e a cadência segue. Não
achei nenhum problema crítico. Há um ponto major que não bloqueia: o código e o README afirmam que, depois de uma
curtida ou comentário com esse 422, "o preparo seguinte para no perfil". No caminho comum isso não está garantido
(achado M1). Há ainda quatro achados minor de texto e cobertura. A publicação é da Karime.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `engajamento/edge-functions/ob-li-engage/index.ts` | ⚠️ Problemas | 1 major (comentário), 1 minor |
| `engajamento/edge-functions/ob-li-engage/index.v20.rollback.ts` (novo) | ✅ OK | 0 |
| `engajamento/ob-li-engage.unit.test.mjs` | ⚠️ Problemas | 1 minor (cobertura) |
| `engajamento/ob-li-engage.mutantes.mjs` | ⚠️ Problemas | 1 minor (nome de mutante) |
| `engajamento/README.md` (#125, #135, #188) | ⚠️ Problemas | ligado ao major M1 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ✅ OK | 0 |
| `INDEX.md` | ✅ OK | 0 |
| `tasks/prd-comentarios-linkedin/bugfix_invalid_recipient.md` | ⚠️ Problemas | 1 minor ("nada mais muda") |

## Verificação independente (o que rodei e o que deu)

| Prova | Resultado |
|---|---|
| `node ob-li-engage.unit.test.mjs` (de dentro de `engajamento/`) | **188 passaram, 0 falharam (188 de 188 esperadas)** |
| `node ob-li-engage.mutantes.mjs` | **88 de 88 mutantes pegos**; os 7 novos são pegos por 112c/112d/112f/112g |
| Suíte contra o código antigo (`OB_LI_ENGAGE_SRC=…/index.v20.rollback.ts`) | **184/188**: falham só 112c, 112d, 112f e 112g. A 112e passa nos dois, como a ficha diz |
| md5 do `index.ts` novo | `b4b26fd793446b13262cd5fc34056ae8`, 139.955 bytes |
| md5 do rollback, do `HEAD` e do **publicado** (`get_edge_function`: versão 20, `verify_jwt=false`, `import_map=false`, `ezbr_sha256 023bb949…`) | todos `da22f879b44ec8189cf971d555a3fc69`, 138.010 bytes |
| `deploy-li422/novo/supabase/functions/ob-li-engage/index.ts` × repo | `cmp` idêntico (`b4b26fd7…`) |
| `deploy-li422/rollback/supabase/functions/ob-li-engage/index.ts` × `index.v20.rollback.ts` | `cmp` idêntico (`da22f879…`) |
| CR, U+2028 e U+2029, contados por bytes em Python nos 8 arquivos alterados ou novos e na árvore de deploy | **0 / 0 / 0** em todos. O `grep -c $'\r'` do Git Bash dá falso positivo (conta linhas), não usar |
| `git diff --check` | limpo |
| `classifyLiError`: md5 do corpo da função no `ob-li-engage` novo, no rollback e na `fase2/edge-functions/unipile-push/index.ts` | os três `13fc6495…` (485 caracteres). A cópia segue idêntica |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. "O preparo seguinte para no perfil" (curtida/comentário) não está garantido no caminho comum**
(`index.ts`, comentário no ramo `err.origin === "lead"` de `settleProviderError`; README #188, item "Curtida e
comentário"; ficha, decisão 3).

- **Prova:** `resolveProviderId` devolve `sc.outbox.provider_id` **sem chamar a Unipile** quando ele já existe:
  `if (sc.outbox?.provider_id) return sc.outbox.provider_id;`. Numa curtida ou num comentário, o próprio preparo
  anterior já gravou o `provider_id` (`saveProfileIdentity`), porque precisou dele para listar os posts. No preparo
  seguinte, então, não há lookup. Resta `listAuthorPosts`, e ele só pula o passo se a **listagem de posts** também
  devolver `422 invalid_recipient`. Ninguém provou isso: o `type` nunca apareceu fora da visita, e nenhum teste roda
  o "preparo depois de um `failed` por `invalid_recipient`". O `ob_li_engage_step` vivo não tem para curtida e
  comentário o pulo por `failed` que tem para a visita (linhas 156–166, só `v_action = 'visit'`). O preparo também
  não olha o motivo das tentativas anteriores, só conta quantas foram
  (`tried = stepRows.filter(status in discarded|failed)`, teto `MAX_POSTS_TRIED_PER_STEP = 3`).
- **Cenário:** um perfil fica bloqueado entre o preparo e o POST de um comentário, e a listagem de posts continua
  respondendo 200. Primeiro POST: `422 invalid_recipient` e `failed` com `noop`. Segundo preparo: lista os posts,
  escolhe **outro** post, roda triagem + redator + juiz (custo de LLM), reserva **mais uma das 8 vagas de comentário
  do dia** da conta e faz o POST, que dá 422 de novo. O mesmo se repete até a 3ª tentativa, quando vira
  `sem_post_elegivel`. No pior caso são 3/8 da cota diária de comentários da conta e 3 rodadas de LLM gastas num lead
  inalcançável. Na curtida, 3/15.
- **Por que não bloqueia:** o comportamento antigo era pior (adiava e travava a ação da conta no dia a cada
  ocorrência), o laço tem fim (3 tentativas), não abre alerta (`noop`) e o `type` nunca foi visto nessas ações.
- **Correção sugerida** (decisão da dona, ver abaixo). Duas saídas:
  1. Fechar o passo já no preparo: antes de `prepareWithPosts`, se alguma linha do passo terminou `failed` com
     `payload.noop = 'invalid_recipient'`, pular com `perfil_nao_encontrado`. Só a edge muda, nada no banco:
     ```ts
     const unreachable = stepRows.some((r) => r.status === "failed" && r.payload?.noop === "invalid_recipient");
     if (unreachable) return recordStepSkip(ctx, base, "nao_avaliavel", "li_engage:perfil_nao_encontrado", { origem: "invalid_recipient" });
     ```
     Mais um teste: curtida com 422, depois preparo com posts em 200, e o passo tem de ser pulado sem reservar nem
     chamar o LLM.
  2. Ou manter o código como está e corrigir o texto: no comentário do `index.ts`, no README #188 e na ficha, dizer
     que o passo para "se a leitura seguinte também der o 422; senão, em até 3 posts tentados".

### 🟢 Problemas Minor

**m1. O cabeçalho "FALHOU x ADIA" diz "sem evento" para as três ações** (`index.ts`, linhas 49–53). A curtida e o
comentário gravam `li_engage_failed` (com `noop`), como o próprio teste 112f confere
(`eq(r.db.ob_activities.map(…), ["li_engage_failed"])`). Correção: "visita sem evento; curtida/comentário com
`li_engage_failed` + `noop`, fora da taxa do alerta".

**m2. O nome do 5º mutante novo diz o contrário do que ele faz** (`ob-li-engage.mutantes.mjs`, nome "visita com
perfil inalcancavel vira failed **sem noop**"). A sabotagem só apaga a linha da visita. A visita cai então no
`failed` de baixo, que **leva** o `noop`. O mutante é útil (a 112d o pega pelo `skipped`), mas o nome engana.
Sugestão: "visita com perfil inalcançável vira failed (com noop) em vez de pulo".

**m3. "Nada mais muda" omite a prévia** (ficha, decisão 5; README #188). O `readFailure` também serve a
`previewLead`. Antes, um `invalid_recipient` na leitura da prévia virava `sem_exemplo` com motivo
`lookup_indisponivel` (pelo `previewReadEnd`). Agora vira `sem_exemplo` com `perfil_nao_encontrado`. A mudança é
inofensiva e até melhor, e o comentário do `readFailure` já fala "(ou da previa)", mas a ficha deveria registrá-la.
`reconcile` e `watch` **não** mudam: só leem `err.shout` e `limite_429`, e a origem `lead` tem `shout=false`, como
a antiga classe `422_desconhecido`.

**m4. A 112g só cobre a leitura do perfil (`lookup`), não a de posts** (`listAuthorPosts` → `readFailure(…, "posts")`).
O mutante "preparo: perfil inalcançável na leitura vira no-op" pega os dois caminhos porque eles passam pela mesma
linha, então não há buraco hoje. Se M1 for resolvido pela opção 2, porém, é justamente a leitura de posts que
sustenta a afirmação, e vale um cenário dela (`router({ posts: reply(422, INVALID_RECIPIENT) })` com
`outbox.provider_id` preenchido).

## Lógica conferida no banco (corpos vivos, md5 de `prosrc`)

| Função | md5 | O que confirma |
|---|---|---|
| `ob_li_record_engagement` | `69b2823b…` | `in_flight → skipped` só vale para `action <> 'comment'` (linhas 411–413). Por isso o comentário **tem** de ir para `failed`, e a escolha da edge está certa. `skipped` não gera evento (o `case` da linha 544 só cobre `done`/`uncertain`/`failed`). O `failed` copia o `payload` da linha (com `noop`) para o `li_engage_failed` (linha 559). A trava do dia só sai com `adiamento` (linha 572), que o ramo `lead` nunca manda |
| `ob_li_engage_step` | `bee9792f…` | Visita `skipped` leva a `ob_skip_step(…, reason)` e `return 'skipped'` (linhas 142–150): o passo é pulado e a cadência segue. Visita `failed` também pula (156–166) |
| `ob_engine_alerts` (ramo 15) | `95932fce…` | Entram só `li_engage_failed` **sem** `noop`, `li_engage_deferred` com `conta_recusou='true'`, e no denominador `li_profile_visited`/`li_post_liked`/`li_post_commented` (linhas 436–440). O `invalid_recipient` fica fora do numerador e do denominador nas três ações. "RESPOSTA NOVA DA UNIPILE" (`classe = '422_desconhecido'`) continua para qualquer outro 4xx |
| `ob_li_engagement_status` | `5ef61363…` | A visita pulada **não fica invisível**: entra em `pulados_no_registro` (linha 38) e em `pulados_por_motivo` como `li_engage:perfil_nao_encontrado`, pelo `step_skipped` do `ob_skip_step` (linhas 171–188). Curtida/comentário aparecem em "falhas por motivo" com `sem_efeito` (linha 228) |
| `ob_li_reserve_engagement` | `518dba78…` | A reserva da visita acontece **antes** do despacho, e `reserved_count` só cresce (`greatest(v_ledger, u.reserved_count) + 1`). A visita pulada consome 1 das 30 do dia, como o 404 de perfil inexistente já consumia. É coerente: a Unipile foi chamada. O "usado" do status mostra isso. Não é defeito, só não está escrito |
| CHECKs de `ob_li_engagements` | — | `failed` com `family='nao_avaliavel'` é aceito. `skipped` exige `family` e `reason`, que o `profileNotFoundPatch` traz |

**Histórico** (`ob_activities` e `ob_li_engagements`, 21/12): os únicos registros com `invalid_recipient` ou classe
`422_desconhecido` são os 4 eventos das 2 linhas da ficha (`6a9ff046…`, `b6d04f09…`). São **leads diferentes**, e a
mesma conta fez 29 visitas em 14/12, o que confirma que o erro é do perfil, não da conta. Nas visitas `done` da conta
foram 14 em 11/12 e 14 em 15/12, contra 29 em 14/12: bate com a ficha. Nunca houve linha com
`li_engage:perfil_nao_encontrado` em produção. `li_outbox`/`li_outbox_steps` não têm nenhum `invalid_recipient`.

**Idempotência e reentrega:** `handleExecution` só age em linha `queued`, e `skipped`/`failed` são terminais
(linha 415 do escritor). Uma reentrega dá no-op `linha_skipped`. Se o ledger cair depois do GET, a visita fica
`in_flight`, a 5.0 a recoloca após 15 min, ela leva o mesmo 422 e é pulada. O caminho é o mesmo de antes.

**Ordem no classificador:** `classifyLeadFailure` vem depois de `classifyPostFailure` e antes de
`isAccountUnavailable`. Exige status 422 **e** `type` exato (com `toLowerCase`, igual ao `classifyPostFailure`). Um
422 de `type` vizinho (`errors/invalid_recipient_x`, teste 112e) continua adiando.

**Plugin:** `li_engage:perfil_nao_encontrado` já tem tradução em `motor-outbound-base/references/como-falar-com-usuario.md:36`
e em `status-campanha-outbound/SKILL.md:176` ("não consegui abrir o perfil dessa pessoa"). Reaproveitar o motivo foi
a escolha certa: um motivo novo sem tradução repetiria o BUG-06.

**Deploy:** comandos certos: `--project-ref pbvjsixlqnuzcnqahbxu` explícito (a conta tem um 2º projeto) e
`--no-verify-jwt` (o publicado está com `verify_jwt=false`). A edge só importa `esm.sh` e o publicado não tem
`import_map`, então a árvore sem `deno.json`/`config.toml` basta, como nas publicações anteriores pela CLI. A
conferência por download numa pasta vazia, separada, está certa.

## ✅ Destaques Positivos

- Prova pelo lado certo: as 4 novas reprovam contra o código publicado e a 112e passa nos dois, o que prova que a
  decisão 5 continua de pé.
- O `type` ficou **fora** do `classifyPostFailure`, porque `reconcile`/`watch` o usam para dar o post como sumido,
  e **fora** do `classifyLiError`, que tem o md5 idêntico ao da `unipile-push`.
- Na visita, `skipped` em vez de `failed`: fica fora do alerta por construção, sem depender do `noop`, e o status
  continua mostrando o pulo.
- O detector não foi tocado: zero mudança no banco, e o rollback é só a edge.
- Rollback versionado no repo, byte a byte igual ao publicado, com árvore de deploy pronta.
- Docs coerentes entre si: README (#125, #135, #188), runbook e INDEX, com o aviso "repo à frente do publicado" na
  linha da edge.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (código em inglês, função com verbo e nome curto, sem número mágico novo; `data: any` segue o padrão dos classificadores vizinhos) |
| TypeScript/Node.js | ✅ |
| REST/HTTP | ✅ (classifica por status **e** `type`, nunca só pelo status) |
| Logging | ✅ (o ramo `lead` não loga dado do lead e não grita) |
| React | n/a |
| Testes | ⚠️ (188/188 e 88/88, mas falta o cenário de M1/m4) |
| Regras do CLAUDE.md (LF, prova por byte, banco como fonte de verdade, sem deploy por agente) | ✅ |

## Recomendações

1. **Decidir M1** (opção 1: fechar o passo no preparo; opção 2: só corrigir o texto) antes de publicar, ou publicar
   assim e abrir a correção depois. As duas são seguras para o caso real, que é a visita.
2. Corrigir os textos de m1, m2 e m3. Não mudam o md5 do `index.ts` se m1 for feito junto com M1. Se só m1 for
   corrigido, o md5 muda e a árvore de deploy e a ficha têm de ser refeitas.
3. Escrever no #188 que a visita pulada consome 1 da cota diária de visitas, como o 404.
4. Depois de publicar: conferir o md5 `b4b26fd7…` por download, e trocar no INDEX o "Pronto e NÃO publicado" e o
   aviso da tabela pela versão 21 e o md5 conferido.

## O que precisa de decisão da dona

1. **Publicar** (só a Karime roda a CLI): com o código atual, ou depois de resolver M1.
2. **M1:** curtida/comentário com `invalid_recipient` encerram o passo na hora (opção 1), ou podem tentar até 3 posts
   (opção 2, só texto)?
3. **Convite do mesmo lead** (fora do escopo, já registrado na ficha): o lead chega ao convite um dia antes do que
   chegava, e o convite continua terminando em `li_max_attempts`, com a matrícula em `error`. Vale abrir a mesma
   classificação na `unipile-push`? Isso mexe nas duas cópias do `classifyLiError` e na asserção 107.
4. **Opcional:** marcar o lead como inalcançável (por exemplo no `li_outbox`) para outras campanhas não tentarem de
   novo. Hoje cada campanha descobre sozinha.

## Veredito

**APROVADO COM OBSERVAÇÕES.** A correção resolve o incidente real (a visita deixa de travar a conta e de abrir o
alerta) sem mexer no banco, prova isso contra o código antigo e mantém intactos a decisão 5, `reconcile`/`watch` e a
cópia do `classifyLiError`. O publicado, o rollback e as duas árvores de deploy batem byte a byte. O único ponto de
substância (M1) está num caminho que nunca aconteceu, tem fim e ainda assim é melhor que antes. Pede uma decisão,
não bloqueia a publicação.
