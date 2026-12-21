# Bugfix — `422 errors/invalid_recipient` no lookup/convite/mensagem da `unipile-push` (2026-12-21)

Edge: `unipile-push` (marco **v28** no código). Contrato: **#189** do `engajamento/README.md` (continuação do #188).
Review: `fase2/bugfix_unipile_push_invalid_recipient_review.md` (aprovado com observações) — tratado na seção
"Tratamento do review", com a **regra do 2º erro seguido** decidida pela dona.
Estado: **publicado em 21/12/2026 17:02:50 UTC (plataforma v45, pelo `deploy_edge_function` do MCP)**, conferido por bytes: `files[0].content` md5 `455e9b1f9c5cd946e4e0ce523f87ba4f` (34.801 bytes) = arquivo; `verify_jwt=false`. Regra: encerra no 2º erro seguido (decisão da dona em 21/12). Só esta edge muda: `ob-li-engage` (versão 21, `d5e40b7c…`) e
`ob-eng-scan-posts` (versão 19, `4498aa42…`) **não** precisam ser republicadas.

## O problema

O #188 (PR #25) tirou o `422 errors/invalid_recipient` ("Recipient cannot be reached": id inválido ou perfil
bloqueado) da conta e o pôs no **lead**, mas só na `ob-li-engage`. Os mesmos dois leads da campanha
`85ba9024-826d-4c8a-9dbe-0a1c1b9805df` ("Luby US Signals LinkedIn - Wagner - Dec/26", conta `Y8rpPa1ITSiXbNEg812hpg`)
chegaram ao passo de **convite** e terminaram em `error` `li_max_attempts`: na `unipile-push`, `classifyLiError` dá
`unknown` para esse `type`, `applyFailurePolicy` soma 1 em `li_outbox.attempts`, e o lead só sai quando o backstop do
`ob_tick` (`attempts >= 6`) o encerra.

## Medição do caso real (banco e logs, só leitura, 21/12)

**O 422 veio do LOOKUP do perfil, não do POST do convite.** As duas fichas (`li_outbox`) estão com
`network_distance` e `provider_id` nulos, `attempts = 6`, `error_reason = 'lookup 422 [unknown]'` e **nenhuma**
linha em `li_outbox_steps` — o convite nunca foi postado. No `ob_tick` vivo (`md5(prosrc) 066a986c…`), com
`network_distance` nulo o passo de convite dispara `{"action":"lookup","outbox_id":…}` (sem `ob_enrollment_id`) e
empurra a matrícula 3 min; o balde (`ob_li_budget` + `ob_li_reserve_action`) só é consultado **depois** do lookup.

| Matrícula | Visita (`ob-li-engage`) | Fim da espera de 2 dias | Lookups (`function_edge_logs`, corpo de 73 bytes) | Fim |
|---|---|---|---|---|
| `d8fc1f2f…` | 11/12 adiada, 14/12 `failed` | 16/12 14:00 UTC | **6**: 14:02, 14:05, 14:09, 14:13, 14:17, 14:23 (ficha atualizada 14:23:02) | 14:27 `error` `li_max_attempts` |
| `cce1b68b…` | 15/12 adiada, 16/12 `failed` | 18/12 14:00 UTC | **6**: 14:02, 14:05, 14:09, 14:13, 14:17, 14:21 (ficha atualizada 14:21:02) | 14:25 `error` `li_max_attempts` |

- **Tentativas:** 6 por lead (não 3), de 3 a 6 min uma da outra — a cadência do `ob_tick_linkedin` (minutos ímpares) com
  o `+3 min` do lookup. Encerramento ~4 min depois da 6ª.
- **Fichas e cota da conta: nenhuma.** O lookup vem antes do balde e da cota diária; o que se gastou foram **12 chamadas
  de leitura** à Unipile pela conta (6 por lead). Se o 422 viesse no POST do convite, cada tentativa reservaria uma
  ficha antes do disparo: 6 fichas por lead (a suíte reproduz contra o código publicado).
- **O que ficou gravado:** `ob_enrollments` `error`/`li_max_attempts`/`next_run_at` nulo; um `enrollment_error` do
  backstop em `ob_activities` (step = o convite); **nada** do lookup em `ob_activities` (o `logOb` do lookup só grava com
  `ob_enrollment_id` no corpo, e o `ob_tick` não manda); `li_outbox.error_reason = 'lookup 422 [unknown]'`. Desde a v27
  o corpo da resposta de lookup com erro **não é gravado**, então o `type` destas 12 respostas é inferência — a mesma
  conta recebeu `invalid_recipient` na visita a esses perfis, em dias diferentes (11/12 e 15/12, com `payload.type`
  gravado pela `ob-li-engage`).

**Tamanho no histórico inteiro** (corrigido no review, M1 — viés de sobrevivência):

- **Antes da v27** o lookup gravava o corpo do erro em `prompt_inputs.person`, e um lookup bem-sucedido **sobrescrevia**
  esse `person`. Há **28 fichas** com `person.type = errors/invalid_recipient` (14/07 → 11/11). Elas são, **por
  construção**, as que nunca resolveram: um `invalid_recipient` que passou sozinho apagou o próprio rastro. O que esse
  grupo mostra é só que, **quando persiste, persiste muito** (27 das 28 por mais de um dia, mediana 56 dias, máximo
  120) — **não** mede quantos resolvem. Destino delas: 11 encerradas à mão em 11/11 com
  `error_reason = 'li_lookup_422_profile_unreachable'` (Talent Pool), 12 `active` numa campanha pausada, 4 `expired` por
  remoção manual, 1 `completed`.
- **A amostra sem viés é a de depois da v27** (11/11): o sucesso do lookup não limpava `li_outbox.error_reason`, então o
  `'lookup 422 [unknown]'` ficava gravado mesmo quando resolvia. **26 fichas**, em 8 campanhas e 8 contas: **25**
  terminaram em `li_max_attempts` em ~20 min (≈150 lookups, ≈125 inúteis) e **1** (Talent Pool, conta `e9Z0o05a…`,
  24/11) **resolveu no lookup seguinte** — o convite saiu em 27/11. O `type` desse 422 é **irrecuperável** (corpo não
  gravado; `function_edge_logs` não guarda 27 dias; `net._http_response` ~6 h). Teto medido de falso positivo de uma
  regra "encerra na 1ª": **1 em 26 (~4 %)**. **Foi por isso que a dona escolheu encerrar só no 2º erro seguido.**
- `invalid_recipient` em `li_outbox_steps.error_reason` (o POST de convite/mensagem): **0**. Em `ob_activities`: só os 4
  eventos da visita do #188 (e e-mails `bounced` cujo texto do provedor tem a palavra — outro canal). `ob_eng_actions`
  (curtida v1): **0**.

## A decisão (com o tratamento do review)

1. **Regra só na `unipile-push`, sem tocar o `classifyLiError`.** A edge ganhou o `classifyLeadFailure`, **cópia byte a
   byte** do da `ob-li-engage` (status **422** e `type` **exatamente** `errors/invalid_recipient`), consultado no
   `applyFailurePolicy` **antes** do `classifyLiError`, que segue idêntico nas três edges (asserção 107 da `ob-li-engage`
   e 02 da suíte nova). Mudar o `classifyLiError` (`unknown` → `permanent`) não resolveria: `permanent` só põe
   `attempts=6`, e o `ob_tick` encerraria com o mesmo `li_max_attempts` — além de exigir republicar as três edges.
2. **Encerra no 2º erro SEGUIDO** (decisão da dona, decisão 1 do review), em `lookup`, `invite` e `message`/`inmail`:
   - **1ª ocorrência:** o caminho de hoje (`classifyLiError` = `unknown` → `attempts+1`, a nova tentativa vem no próximo
     ciclo do `ob_tick`: +3 min no lookup, +5 min no convite), mas com a **marca** no rótulo:
     `li_outbox.error_reason = '<ação> 422 [invalid_recipient]'`.
   - **2ª seguida** — o `error_reason` da ficha **já terminava** em `[invalid_recipient]` antes desta resposta —:
     `endUnreachableLead` (abaixo).
   - **"Seguida" é literal:** um **sucesso** do provedor entre as duas apaga a marca (`clearLeadMark`: lookup 2xx, convite
     ou mensagem enviados gravam `error_reason = null` **só** quando ele era a marca — nenhum outro motivo muda; o sucesso
     não limpava `error_reason` antes, por isso a marca precisa ser apagada pela edge, e isso não exige banco); **outro
     erro** a sobrescreve com o rótulo dele (inclusive o `catch` geral, que grava `String(e)`). Nos dois casos a próxima
     `invalid_recipient` volta a ser a 1ª. O `[unknown:errors/invalid_recipient]` de um 400 com o mesmo `type` não conta
     como marca (`endsWith("[invalid_recipient]")`, colchete incluso).
3. **`endUnreachableLead`, duas travas independentes, nesta ordem:**
   - **a ficha:** `li_outbox.attempts = 6`, `error_reason` mantém a marca. Se o passo seguinte falhar, o backstop do
     `ob_tick` encerra no próximo ciclo (como `li_max_attempts`) **sem chamar a Unipile de novo**;
   - **a matrícula:** `status='error'`, `error_at=now()`, `next_run_at=null`,
     `error_reason='li_<ação>_422_profile_unreachable'` — **só** se ela ainda estiver `active` ou `waiting` (guarda dentro
     do próprio `UPDATE`; quem já saiu não é sobrescrito). A matrícula vem do corpo ou, no lookup, da ficha
     (`li_outbox.ob_enrollment_id`). E **um** `enrollment_error` em `ob_activities` com o passo atual e
     `payload {action, ok:false, account, motivo, http:422, type}`; quando ele grava, o `logOb` genérico não grava o
     segundo (review m1).
   - Cada escrita confere o `error` do supabase-js e o `console.error` leva **só ids** (`outbox=`, `enrollment=`).
4. **Estado `error`, não outro:** é o estado em que esses leads já terminam hoje (só que mais tarde e com mais chamadas),
   então status da campanha, contagens e leitores ficam consistentes; muda só o motivo. `expired` é do convite não aceito
   em 30 dias, `do_not_contact` diria que a pessoa pediu para não ser contatada, `completed` inflaria o funil. Nenhum
   estado novo, nenhuma mudança em SQL vivo (`ob_tick`, RPCs, CHECKs): `ob_enrollments` não tem CHECK de `error_reason`
   nem trigger. **Padrão novo, aceito conscientemente** (review, decisão 2): a edge passa a ser a segunda escritora de
   `ob_enrollments.status`; a análise de corrida do review não achou dano.
5. **O motivo:** `li_lookup_422_profile_unreachable` **já existe** (as 11 matrículas da Talent Pool encerradas à mão em
   11/11, exatamente por este caso). O padrão `li_<ação>_422_profile_unreachable` o mantém no lookup (onde 100 % dos
   casos medidos aconteceram) e diz a ação nos outros (`li_invite_…`, `li_message_…`, `li_inmail_…`). **Leitores:**
   - a skill `status-campanha-outbound` mostra `status, error_reason` agrupado e cru; a tradução entrou no contrato do
     motor (`plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`, gotcha 15, review m4);
   - a lista de cold call não lê esse campo;
   - **`ob_engine_alerts`, ramo `send_error:linkedin`** (review m3): conta matrículas `error` com conta LinkedIn e
     `error_at` nas últimas 2 h e mostra `'ex: ' || max(error_reason)`, `notify=false`. A **contagem não muda** (os mesmos
     leads viram `error`); o exemplo do texto pode mudar (`'li_message_…' > 'li_max_attempts'` na ordem do texto, então
     vira o "ex:" quando os dois estão na janela; `'li_lookup_…'` não aparece se houver um `li_max_attempts` junto).
     Cosmético;
   - nenhuma outra função compara `li_max_attempts` ou `enrollment_error` fora do `ob_tick` (conferido em `pg_proc`).
6. **Diagnóstico (recomendação do review):** o rótulo `[unknown]` da ficha passa a levar o `type` da Unipile —
   `'<ação> <status> [unknown:errors/xyz]'`, só `[a-z0-9_/.-]`, no máximo 60 caracteres; sem `type`, fica `[unknown]`. É
   um código do provedor, não dado do lead. **Nada parseia esse texto:** no banco, só o `ob_eng_tick` lê rótulos entre
   colchetes, e é o `error_reason` do ledger de curtida (`ob_eng_actions`, `react … [permanent]`), que esta correção não
   toca; `li_outbox.error_reason` não é lido por função, view nem skill (o `ob_sender_health` lê
   `li_outbox_steps.error_reason`, o corpo cru, com `%disconnected_account%`, inalterado); docs e o repo da Talent Pool
   não filtram pelo literal `[unknown]`. `[transient]` e `[permanent]` continuam iguais.
7. **Fora do bugfix, nada muda:** 422 de outro `type` (inclusive parecido), o mesmo `type` com status ≠ 422, 429/5xx
   (transitório, backoff de 2 h), `cannot_invite_attendee`/`no_connection` (permanente pelo backstop), sucesso, `withdraw`
   e o `react` da rotina v1 (o ledger segue `react 422 [unknown]`, 502). A suíte prova cada um **igual ao publicado**,
   comparando banco final e resposta contra o rollback (com o `[unknown:<type>]` normalizado; o `type` é conferido à parte).

### Riscos registrados

- **Falso positivo (review M1/decisão 1):** com a regra do 2º erro, o caso de 24/11 (resolveu no ciclo seguinte) teria
  sido salvo. Resta o lead cujo `invalid_recipient` dura mais que um ciclo (3–5 min) e depois passa: seria encerrado. Não
  há como medir isso hoje; o rótulo novo do `[unknown]` e o motivo próprio deixam esses casos contáveis daqui em diante.
  O encerramento é reversível à mão (matrícula de volta a `active`, `li_outbox.attempts = 0`, `error_reason = null`).
- **Custo da 2ª tentativa:** 1 lookup a mais por lead (2 em vez de 1; eram 6). Se o 422 vier no POST do convite, 2 fichas
  do balde em vez de 1 (eram 6).
- **Encerramento e atividade não são atômicos (review m2):** `UPDATE ob_enrollments` e `INSERT ob_activities` são dois
  HTTP; o backstop do `ob_tick` faz os dois numa transação. Se o insert falhar, a matrícula fica `error` sem o evento — o
  `console.error` com o id é o rastro, e o `logOb` do convite/mensagem grava o genérico (asserção 14). Atômico exigiria
  RPC nova (SQL vivo); não vale para um evento que ninguém lê.
- **Campanha pausada com chamada já no pg_net:** a v28 encerra a matrícula (o publicado só somava `attempts`). Nada vai ao
  LinkedIn; é o registro de um lead que o backstop encerraria na reativação.
- **Multicanal com e-mail depois do LinkedIn** perde o e-mail quando o perfil é inalcançável (o `error` encerra a matrícula
  inteira — igual ao backstop de hoje). Hoje 2 campanhas ativas têm essa forma, ambas com 0 matrículas vivas.

## Arquivos e md5

| | md5 | bytes |
|---|---|---|
| publicado hoje (**versão 44** da plataforma; marco `v27` no código; o INDEX dizia v41) = repo antes da correção, conferido pela CLI (`functions download`) | `37d781f2322056590a0ed8c714218c8e` | 28.671 |
| 1ª versão da correção (encerrava na 1ª), **superada, não publicar** | `9ffa0bca835712912b31d1facd0e1a73` | 32.712 |
| **novo** `edge-functions/unipile-push/index.ts` (marco v28, regra do 2º erro) | **`455e9b1f9c5cd946e4e0ce523f87ba4f`** | **34.801** |
| espelho duplicado `fase2/unipile-push.index.ts` (mantido idêntico ao de cima) | `455e9b1f9c5cd946e4e0ce523f87ba4f` | 34.801 |
| rollback `edge-functions/unipile-push/index.v44.rollback.ts` (cópia byte a byte do publicado) | `37d781f2322056590a0ed8c714218c8e` | 28.671 |

Os arquivos estão em LF, sem CR, sem U+2028/U+2029; o novo tem os mesmos 15 caracteres fora do ASCII do publicado (a
correção não acrescentou nenhum).

**Qual espelho é o canônico:** `fase2/edge-functions/unipile-push/index.ts` — é o que o `INDEX.md` aponta e o que a
suíte da `ob-li-engage` lê (asserções 107 e 110). O `fase2/unipile-push.index.ts` é um duplicado antigo, idêntico antes
e depois; os dois foram atualizados juntos.

Terreno conferido antes de editar (21/12): `unipile-push` versão 44 = `37d781f2…` (download da CLI = arquivo do repo);
`ob-eng-scan-posts` versão 19 = `4498aa42…` (= repo); `ob-li-engage` versão 21 = `d5e40b7c…` (`get_edge_function` →
`files[0].content`). As três com `verify_jwt=false`, arquivo de entrada `index.ts`.

## Testes

Suíte `fase2/unipile-push.unit.test.mjs` (Node 24, sem Deno): carrega o `index.ts` do espelho, troca o `supabase-js` por
um banco falso e o `fetch` por uma Unipile falsa, e chama o handler do `Deno.serve`. Um mini `ob_tick` (`simTick`)
reproduz só as regras do `ob_tick` vivo que decidem quantas chamadas um lead recebe. Rodar de dentro de `fase2/`.

| Suíte | Antes | Depois |
|---|---|---|
| `node unipile-push.unit.test.mjs` | não existia | **25/25** |
| a mesma contra o PUBLICADO (`UNIPILE_PUSH_SRC=edge-functions/unipile-push/index.v44.rollback.ts`) | — | **8/25**: reprovam 01, 03–18 (as do bugfix e do diagnóstico; a 16 reprova pelo `status` esperado, não por log); passam 02 e 19–25 (classificador intocado e tudo fora do bugfix), de propósito |
| `node unipile-push.mutantes.mjs` | — | **23/23** pegos, cada um por uma asserção de comportamento nomeada |
| `node ../engajamento/ob-li-engage.unit.test.mjs` (cwd `engajamento`) | 191/191 | **191/191** (a 107 lê o `classifyLiError` da `unipile-push`) |
| `node ob-li-engage.mutantes.mjs` (cwd `engajamento`) | 90/90 | **90/90** |
| `node ob-eng-scan-posts.unit.test.mjs` (cwd `engajamento`) | 67/67 | **67/67** |
| suítes de skill que leem o contrato do motor: `034` / `013` (engajamento), `036` (conexões) | 62/62 · 56/56 · 34/34 | **62/62 · 56/56 · 34/34** |

O que a suíte prova: 01 cópia byte a byte do `classifyLeadFailure`; 02 `classifyLiError` idêntico nas três edges e no
publicado; 03 diagnóstico (`[unknown:<type>]` limpo e cortado, `[unknown]` sem type); **04 a 1ª ocorrência não encerra e
grava a marca**; **05 a 2ª seguida encerra** (ficha, matrícula pela ficha, um evento); 06 ciclo do `ob_tick`: **2 chamadas
em vez de 6, 0 fichas**; 07 convite: **2 fichas em vez de 6, um só `enrollment_error` no encerramento**; 08 mensagem e
inmail; **09 um sucesso entre as duas zera a contagem** (lookup, convite e mensagem enviados apagam a marca; o sucesso não
mexe em outro motivo); **10 a 1ª depois de outro erro não encerra** (429, `[unknown:errors/invalid_recipient]` de um 400,
`[unknown]`, exceção); 11 matrícula que já saiu não é sobrescrita; 12 `waiting` também encerra; 13 erro do PostgREST ao
encerrar → log só com id e o backstop fecha **sem nova chamada**; 14 erro ao gravar a atividade → log, e o convite cai no
evento genérico; 15 ficha sem matrícula; 16 nenhum log nas duas respostas do convite; 17–25 fora do bugfix, iguais ao
publicado.

Mutantes (todos pegos): classificador aceita qualquer status / `type` parecido; encerra já na 1ª; nunca encerra; marca
reconhecida por `includes`; 1ª sem a marca; sucesso não apaga a marca; sucesso apaga qualquer motivo; `[unknown]` sem o
type / sem limpeza / sem o corte de 60; ficha soma 1 em vez de 6; matrícula só pelo corpo; sem a guarda de status;
guarda sem `waiting`; motivo `li_max_attempts`; sem zerar `next_run_at`; sem `enrollment_error`; atividade sem o passo;
evento genérico também no encerramento (m1); `logOb` silenciado mesmo quando a atividade falhou; os dois `console.error`
engolidos. Equivalente registrado no cabeçalho: inverter a ordem ficha → matrícula.

## Publicar (depois do "sim" da dona)

34.801 bytes: cabe no `deploy_edge_function` do MCP. Configuração atual da edge: `verify_jwt=false`, `import_map=false`,
arquivo de entrada `index.ts` (único arquivo).

- **Pelo MCP** — `mcp__supabase__deploy_edge_function` com exatamente:
  - `project_id`: `"pbvjsixlqnuzcnqahbxu"`
  - `name`: `"unipile-push"`
  - `entrypoint_path`: `"index.ts"`
  - `verify_jwt`: **`false`** (o padrão da ferramenta é `true` — passar explícito para manter a configuração de hoje; a
    edge se protege pelo `x-li-secret`)
  - `files`: `[{"name": "index.ts", "content": <o texto de fase2/edge-functions/unipile-push/index.ts lido do disco>}]`
    (sem `import_map_path`). O arquivo tem 15 caracteres fora do ASCII nos comentários antigos: passe o texto lido do
    disco, não redigitado.
- **Pela CLI** (alternativa que lê do disco; layout `supabase/functions/<slug>/index.ts` relativo à pasta atual):
  ```powershell
  $d = "C:\Users\karime-luby\AppData\Local\Temp\claude\s\166010757517\scratchpad\deploy-unipile-push\novo"
  New-Item -ItemType Directory -Force "$d\supabase\functions\unipile-push" | Out-Null
  Copy-Item "<repo>\v2\implementacoes\fase2\edge-functions\unipile-push\index.ts" "$d\supabase\functions\unipile-push\index.ts"
  cd $d; npx supabase functions deploy unipile-push --project-ref pbvjsixlqnuzcnqahbxu --no-verify-jwt
  ```
- **Conferir por bytes:** `get_edge_function` → md5 de `files[0].content` = **`455e9b1f9c5cd946e4e0ce523f87ba4f`** e
  `verify_jwt=false`; ou `npx supabase functions download unipile-push --project-ref pbvjsixlqnuzcnqahbxu` numa pasta
  vazia e `(Get-FileHash -Algorithm MD5 .\supabase\functions\unipile-push\index.ts).Hash` = `455E9B1F9C5CD946E4E0CE523F87BA4F`.
  A versão passa de 44 para 45.
- **Depois de publicar:** trocar no `INDEX.md` o "pronto e NÃO publicado" pela versão e o md5 conferidos. Para ver a regra
  agir: `select error_reason, count(*) from ob_enrollments where error_reason like 'li\_%\_422\_profile\_unreachable' and
  error_at > '<publicação>' group by 1;`, a marca da 1ª em `li_outbox.error_reason like '% [invalid_recipient]'` e o
  diagnóstico em `li_outbox.error_reason like '%[unknown:%'`. A tradução do motivo no contrato do motor só chega ao time
  na próxima versão do plugin (`/plugin marketplace update`).

## Rollback

Republicar `fase2/edge-functions/unipile-push/index.v44.rollback.ts` como `index.ts` da `unipile-push` (mesmo
procedimento, `verify_jwt=false`) e conferir o md5 `37d781f2322056590a0ed8c714218c8e`. Nada no banco a desfazer: a
correção não tocou função, tabela, CHECK nem cron. Fichas com a marca `[invalid_recipient]` ou com `[unknown:<type>]`
continuam válidas para a v44 (ela não lê o rótulo); as matrículas que a v28 tiver encerrado ficam com o motivo novo.

## Não feito, de propósito

- **Os dados antigos não foram mexidos** (tarefa só leitura): as duas matrículas do caso seguem `li_max_attempts`, e as
  25 de `lookup 422 [unknown]` também (o `type` delas não foi gravado). Alinhar as duas do caso ao motivo novo é um
  `UPDATE` de 2 linhas — decisão da dona.
- **Marcar o lead como inalcançável para outras campanhas/contas:** fora daqui (o "profile is locked" pode ser só para
  esta conta).
- **O `react` da rotina v1** (`ob_eng_*`) continua com o `classifyLiError`: o `type` nunca apareceu em curtida.

## Tratamento do review (`bugfix_unipile_push_invalid_recipient_review.md`, aprovado com observações)

| Achado | O que foi feito | Prova |
|---|---|---|
| **Decisão 1** — 1ª × 2ª ocorrência | Dona decidiu **2º erro seguido**. 1ª: caminho de hoje + marca `[invalid_recipient]`; 2ª com a marca: `endUnreachableLead`. O sucesso não limpava `error_reason` (conferido no código: lookup, convite e mensagem só gravam os próprios campos), então a edge apaga a marca no sucesso (`clearLeadMark`), só quando o motivo é a marca. Nada no banco | 04, 05, 06, 07, 09, 10; mutantes "encerra já na 1ª", "nunca encerra", "marca por includes", "1ª sem a marca", "sucesso não apaga a marca", "sucesso apaga qualquer motivo" |
| **M1** — viés de sobrevivência | Parágrafo do histórico reescrito aqui e no #189: as 28 de antes da v27 mostram só que persiste quando persiste; a amostra sem viés é 1 em 26 que resolveu, e é a razão da regra do 2º erro | leitura |
| **Recomendação 3** — diagnóstico do `[unknown]` | `unknownLabel`: `[unknown:<type>]`, `[a-z0-9_/.-]`, ≤ 60; leitores conferidos (decisão 6) | 03, 17, 18; mutantes do rótulo |
| **m1** — dois `enrollment_error` | `leadEndLogged`: o `logOb` não grava o genérico quando o encerramento já gravou o seu; se o insert do encerramento falhar, o genérico grava | 07, 08 (contagem do encerramento = 1), 14 |
| **m2** — encerramento e atividade não atômicos | Registrado em "Riscos" | 14 |
| **m3** — `send_error:linkedin` | Acrescentado à decisão 5 | leitura |
| **m4** — tradução do motivo | Gotcha 15 no `contrato-motor.md` (tradução de `li_*_422_profile_unreachable`, `li_max_attempts`, `invite_not_accepted_30d`, `linkedin_sender_inactive`) | suítes de skill 034/013/036 verdes |
| Decisões 2–4 do review | Registradas em "Decisão" 4 e "Riscos"; as 2 matrículas antigas ficam para a dona | — |

Placar final: `unipile-push` **25/25** (8/25 contra o publicado), **23/23** mutantes; `ob-li-engage` 191/191 e 90/90;
`ob-eng-scan-posts` 67/67. md5 final do `index.ts`: **`455e9b1f9c5cd946e4e0ce523f87ba4f`** (34.801 bytes).
