# Bugfix — `422 errors/invalid_recipient` na visita travava a conta (2026-12-21)

Contrato: **#188** do `engajamento/README.md`. Edge: `ob-li-engage`. Estado: **publicado em 21/12/2026 14:21:08 UTC (versão 21 da plataforma)**, conferido por bytes: `get_edge_function` → `files[0].content` md5 `d5e40b7cabaf2b2fb3198c79b888bc80` (141.349 bytes) = arquivo do repo; `verify_jwt=false`. Publicação pela CLI (`supabase@3.7.0`), rodada pela Karime no terminal dela.

## O problema

Em **11/12** e **15/12/2026** a Unipile respondeu a uma **visita** da conta `Y8rpPa1ITSiXbNEg812hpg` com:

```json
{"status":422,"type":"errors/invalid_recipient","title":"Recipient cannot be reached",
 "detail":"Make sure that the recipient ID is valid and that the corresponding profile is not locked."}
```

Esse `type` não estava no contrato (#125). Caiu no `else` 4xx de `classifyEngageError` → origem `conta_recusou`,
classe `422_desconhecido` → `requeue` + `ob_li_lock_engagement_day` (a visita da conta travada até a virada do dia)
+ alerta `li_engage_error` "A CONTA RECUSOU / RESPOSTA NOVA DA UNIPILE". No dia útil seguinte a mesma linha deu o
mesmo 422 e virou `failed` `li_engage:422_desconhecido` (`MAX_UNKNOWN_4XX_PER_ROW = 2`).

| Linha (engagement) | 1ª ocorrência (`li_engage_deferred`) | 2ª (`li_engage_failed`) |
|---|---|---|
| `6a9ff046…` | 2026-12-11 15:37 UTC | 2026-12-14 15:11 UTC |
| `b6d04f09…` | 2026-12-15 15:05 UTC | 2026-12-16 14:05 UTC |

Efeito: a conta parou de visitar às 15:37 e às 15:05 UTC (14 visitas no dia em vez de ~30), e o alerta abriu e
fechou "encerrado sem prova de solução". São os **dois únicos** adiamentos `422_desconhecido` do histórico
(`ob_activities`, conferido em 21/12). Depois, o **convite** do mesmo lead falhou por `li_max_attempts` na
`unipile-push` — fora do escopo daqui (ver "O que ficou de fora").

O erro é do **lead** (perfil inválido ou bloqueado), não da conta: tentar de novo dá o mesmo 422, e travar a
conta castiga todos os outros leads dela.

## A decisão

1. **Classificação nova, `classifyLeadFailure`:** status **422** e `type` exatamente `errors/invalid_recipient` →
   origem **`lead`** no `classifyEngageError`, sem `deferClass` e sem grito. Fica:
   - **fora do `classifyPostFailure`**: o `reconcile` e a `watch` o usam para decidir "o post/comentário sumiu"; um
     "destinatário inalcançável" ali não prova isso (mutante dedicado);
   - **fora do `classifyLiError`**: a cópia dele continua idêntica à da `unipile-push` (#125; asserção 107 verde).
2. **Visita → `skipped`** com o `profileNotFoundPatch` já existente: família `nao_avaliavel`, motivo
   `li_engage:perfil_nao_encontrado`, `payload {http:422, type:"errors/invalid_recipient"}`. Por quê:
   - é o mesmo destino que a visita já dá ao `404 resource_not_found` (perfil inexistente);
   - o motivo é o existente **de propósito**: a base do plugin já traduz ("não consegui abrir o perfil dessa
     pessoa" — que é o que aconteceu); um motivo novo (`perfil_inalcancavel`) sem tradução repetiria o BUG-06 e
     obrigaria a mexer no plugin. Quem precisa separar os dois casos lê `payload.type`;
   - `skipped` e não `failed`: o `ob_li_engage_step` pula o passo nos dois casos (linhas 3 e 3b do #144), mas
     `skipped` não grava evento em `ob_activities`, então fica fora do `li_engage_error` por construção, sem
     depender de `noop`.
3. **Curtida e comentário → `failed` com `payload.noop = "invalid_recipient"`**, mesma família e motivo. O `type`
   nunca apareceu nessas ações; a regra é a mesma por ser propriedade do lead. O `noop` tira o evento da taxa do
   alerta (#93). **O preparo seguinte do mesmo passo pula o passo** (`skipped` `perfil_nao_encontrado`,
   `payload.origem = invalid_recipient`) ao achar essa linha, antes de ler o LinkedIn — ver "Tratamento do review", M1.
4. **Leitura do preparo (`readFailure`):** origem `lead` vira `null` → o passo é pulado com
   `perfil_nao_encontrado`, como o 404, no lookup do perfil (112g) e na listagem de posts (112h). Antes, o 422 de
   `type` desconhecido numa leitura dava no-op `lookup_indisponivel`/`posts_indisponivel` e a 5.0 dispararia o preparo
   de novo, reservando leitura a cada vez.
5. **O resto:** um 422 de `type` desconhecido **de verdade** continua adiando, travando o dia e abrindo o alerta na 1ª
   ocorrência (teste 112e). A **prévia** muda de leve, pelo mesmo `readFailure`: o lead inalcançável sai como
   `sem_exemplo` `perfil_nao_encontrado` em vez de `lookup_indisponivel`. `reconcile` e `watch` não mudam: só leem
   `err.shout` e `limite_429`, e a origem `lead` não grita, como a antiga classe `422_desconhecido`.
6. **Cota:** a visita pulada **consome 1 das 30 visitas do dia** da conta, como o 404 de perfil inexistente já
   consumia — a reserva vem antes do disparo e a Unipile foi de fato chamada.

## Efeito no alerta `li_engage_error`

O detector (`ob_engine_alerts`, ramo 15, `033_…v2_review.sql`) **não foi tocado**. Ele conta, por (conta, ação), em
2 h: `li_engage_failed` **sem** `payload.noop` e `li_engage_deferred` com `payload.conta_recusou='true'`, sobre um
denominador que soma `li_profile_visited`/`li_post_liked`/`li_post_commented`. O `invalid_recipient` agora:
- na visita: `skipped` → **nenhum evento** → nem numerador nem denominador;
- na curtida/comentário: `li_engage_failed` **com** `noop` → filtrado (o escritor copia o `payload` da linha para o
  evento; conferido no corpo vivo do `ob_li_record_engagement`, md5 `69b2823b…`);
- nunca `li_engage_deferred` → o "A CONTA RECUSOU" e o "RESPOSTA NOVA DA UNIPILE" não abrem mais por ele.

## md5 e arquivos

| | md5 | bytes |
|---|---|---|
| publicado hoje (versão **20** da plataforma, a "v8" do INDEX) = repo antes da correção | `da22f879b44ec8189cf971d555a3fc69` | 138.010 |
| novo `edge-functions/ob-li-engage/index.ts` (com o tratamento do review) | `d5e40b7cabaf2b2fb3198c79b888bc80` | 141.349 |
| 1ª versão da correção, antes do review (superada, não publicar) | `b4b26fd793446b13262cd5fc34056ae8` | 139.955 |
| rollback `edge-functions/ob-li-engage/index.v20.rollback.ts` (cópia byte a byte do publicado) | `da22f879b44ec8189cf971d555a3fc69` | 138.010 |

Publicado = repo conferido antes da edição: `get_edge_function` (versão 20, `ezbr_sha256 023bb949…`), `files[0].content`
com md5 `da22f879…`. Os três arquivos estão em LF, sem U+2028/U+2029.

Alterados: `index.ts` (cabeçalho FALHOU x ADIA, `ErrorOrigin`, `classifyLeadFailure`, `classifyEngageError`,
`settleProviderError`, `readFailure`, `handlePrepare` + `stepHasUnreachableLead`), `ob-li-engage.unit.test.mjs`, `ob-li-engage.mutantes.mjs`,
`engajamento/README.md` (#125, #135, #188), `fase2/ALERTAS-MOTOR-RUNBOOK.md` (linha do `li_engage_error`),
`INDEX.md`.

## Placar

| Suíte | Antes | Depois |
|---|---|---|
| `node ob-li-engage.unit.test.mjs` | **183/183** | **191/191** (+112c a 112j) |
| novas contra o código ANTIGO (`OB_LI_ENGAGE_SRC=index.v20.rollback.ts`) | — | 185/191: **112c, 112d, 112f, 112g, 112h, 112i reprovam**; a 112e (o 422 desconhecido de verdade continua adiando) e a 112j (outra falha de post segue para o próximo post) passam nos dois, de propósito |
| `node ob-li-engage.mutantes.mjs` | **81/81** | **90/90** (+9) |

Mutantes novos (todos pegos): o `invalid_recipient` volta a ser 422 desconhecido; o classificador aceita qualquer
status com o `type`; o `type` lido como falha de POST; a origem `lead` sem ramo próprio; a visita vira `failed` (com
`noop`) em vez de pulo; curtida/comentário sem `noop`; a leitura do preparo vira no-op; o preparo ignora a linha
`failed` com `noop=invalid_recipient` (M1); qualquer `failed` do passo encerra como perfil inalcançável (M1).
Equivalentes registrados no cabeçalho do arquivo de mutantes: tirar a guarda "o passo tem `failed`" ou o
`.eq("status","failed")` da consulta só muda o custo, não o resultado.

Nenhum cenário novo foi **capturado** (`capture()`): os corpos de `ob-li-engage.ledger-bodies.json` e as cópias
embutidas nas suítes de banco `024`/`031` não mudaram (116/117/117c verdes), então nenhuma suíte de banco precisa
ser repontada nem rodada. O corpo que a visita passa a mandar (`skipped` + `profileNotFoundPatch`) é o mesmo formato
que a `035` já prova no Postgres com o 404 (linha 382).

## Publicar (é a Karime quem roda — o classificador barra deploy em produção)

O arquivo tem 141.349 bytes e não cabe no `deploy_edge_function` (#162). A CLI lê do disco o layout
`supabase/functions/<slug>/index.ts` relativo à pasta atual. A árvore pronta (cópia byte a byte do repo) está em
`C:\Users\karime-luby\AppData\Local\Temp\claude\s\166010757517\scratchpad\deploy-li422\novo`. Se o scratchpad tiver
sido limpo, recrie copiando `v2/implementacoes/engajamento/edge-functions/ob-li-engage/index.ts` para
`<pasta>\supabase\functions\ob-li-engage\index.ts`.

```powershell
cd "C:\Users\karime-luby\AppData\Local\Temp\claude\s\166010757517\scratchpad\deploy-li422\novo"
npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt
```

Conferir por bytes (numa pasta vazia, para o download não sobrescrever a árvore de deploy):

```powershell
New-Item -ItemType Directory -Force "C:\Users\karime-luby\AppData\Local\Temp\claude\s\166010757517\scratchpad\deploy-li422\conferencia" | Out-Null
cd "C:\Users\karime-luby\AppData\Local\Temp\claude\s\166010757517\scratchpad\deploy-li422\conferencia"
npx supabase functions download ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu
(Get-FileHash -Algorithm MD5 .\supabase\functions\ob-li-engage\index.ts).Hash   # esperado D5E40B7CABAF2B2FB3198C79B888BC80
```

(Alternativa: `get_edge_function` pelo MCP e md5 de `files[0].content` por script, esperando `d5e40b7c…` — a versão
passa de 20 para 21.)

Depois de publicar: trocar no `INDEX.md` o "Pronto e NÃO publicado" e o aviso da linha da tabela de edges pela
versão nova e o md5 conferido.

## Rollback

```powershell
cd "C:\Users\karime-luby\AppData\Local\Temp\claude\s\166010757517\scratchpad\deploy-li422\rollback"
npx supabase functions deploy ob-li-engage --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt
```

A árvore `deploy-li422\rollback` traz `supabase\functions\ob-li-engage\index.ts` = `index.v20.rollback.ts`
(md5 `da22f879…`); se sumir, recrie a partir desse arquivo do repo. Conferência igual à de cima, esperando
`DA22F879B44EC8189CF971D555A3FC69`. O rollback não precisa de nada no banco: a correção não tocou em função, tabela
nem cron.

## O que ficou de fora

- **O convite do mesmo lead** (`unipile-push`): lá o `classifyLiError` dá `unknown` para `invalid_recipient` e a linha
  só termina em `li_max_attempts`. Mudar exige mexer nas duas cópias do `classifyLiError` (a equivalência é presa pela
  asserção 107) — outra edge e outra decisão.
  → **Feito depois, em 21/12** (contrato #189, `fase2/bugfix_unipile_push_invalid_recipient.md`): o 422 vinha do
  **lookup**, e a regra (encerrar no 2º erro seguido, decisão da dona depois do review) entrou só na `unipile-push`,
  sem tocar o `classifyLiError`.
- **As duas linhas já `failed` de 11/12 e 15/12** ficam como estão: as duas matrículas já saíram do passo de visita
  e estão em `error` (conferido em 21/12), o que bate com o convite em `li_max_attempts`.

## Tratamento do review (`bugfix_invalid_recipient_review.md`, aprovado com observações)

| Achado | O que foi feito | Prova |
|---|---|---|
| **M1** — "o preparo seguinte para no perfil" não estava garantido: com o `provider_id` já no `li_outbox` não há lookup, e a listagem de posts pode seguir em 200 | Saída 1 do review, **só na edge**: `handlePrepare` consulta (`stepHasUnreachableLead`: `status=failed` e `payload->>noop=invalid_recipient` no mesmo passo e matrícula, `limit 1`) e, achando, pula o passo com `skipped` `nao_avaliavel` `li_engage:perfil_nao_encontrado`, `payload.origem=invalid_recipient` — antes de ler o LinkedIn, sem IA, sem reserva. A consulta só roda quando o passo já tem `failed`, e vem antes do teto de 3 posts (o motivo certo ganha do `sem_post_elegivel`). Nada no banco: o filtro `payload->>…` é o mesmo do `countUnknown4xx` | 112i (curtida e comentário: 422 no POST, depois preparo com posts em 200 → pulo, 0 chamadas à Unipile, 0 à IA, só a RPC do registro, nenhuma vaga do dia); 112j (um `invalid_post` no passo segue para o próximo post e dá `ready`); mutantes "preparo ignora a linha" (pego pela 112i) e "qualquer failed encerra" (pego pela 112j) |
| **m1** — cabeçalho dizia "sem evento" para as três ações | Cabeçalho FALHOU x ADIA reescrito: visita sem evento; curtida/comentário com `li_engage_failed` + `noop`, fora da taxa; nas três sem trava, sem `li_engage_deferred`, sem grito | leitura |
| **m2** — nome do mutante da visita dizia o contrário | Renomeado para "visita com perfil inalcancavel vira failed (com noop) em vez de pulo" | rodada 90/90 |
| **m3** — "nada mais muda" omitia a prévia | Decisão 5 e #188 registram a mudança da prévia (`sem_exemplo` `perfil_nao_encontrado` em vez de `lookup_indisponivel`) e que `reconcile`/`watch` não mudam | leitura |
| **m4** — só o lookup tinha teste, não a listagem de posts | 112h: `provider_id` já gravado, listagem com 422 `invalid_recipient` → pulo, sem lookup e sem IA | 112h reprova no código antigo |
| Recomendação 3 — a cota da visita pulada | Item 6 das decisões e #188: a visita pulada consome 1 das 30 do dia, como o 404 | leitura (`ob_li_reserve_engagement`, conferido pelo review) |

**Não feito, por decisão da dona (fica para ela):** a classificação na `unipile-push` (convite) e marcar o lead como
inalcançável para outras campanhas. Seguem em "O que ficou de fora".

Placar depois do tratamento: Node **191/191**, mutantes **90/90**, código antigo **185/191** (as 6 reprovações
esperadas). md5 final do `index.ts`: **`d5e40b7cabaf2b2fb3198c79b888bc80`** (141.349 bytes); a árvore
`deploy-li422\novo` foi refeita e é idêntica ao repo (`cmp`).
