# Review: Bugfix #189 — `422 errors/invalid_recipient` na `unipile-push` (marco v28)

**Revisor**: AI Code Reviewer
**Data**: 2026-12-21
**Arquivo da task**: `fase2/bugfix_unipile_push_invalid_recipient.md` (contrato #189 em `engajamento/README.md`)
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A correção acrescenta à `unipile-push` o `classifyLeadFailure` (cópia byte a byte do da `ob-li-engage`, #188), consultado
no `applyFailurePolicy` **antes** do `classifyLiError` (que segue intocado), e um `endUnreachableLead` que, na 1ª
ocorrência de `422 errors/invalid_recipient` em lookup/invite/message/inmail, trava a ficha (`li_outbox.attempts=6`,
`'<ação> 422 [invalid_recipient]'`) e encerra a matrícula (`error`, `li_<ação>_422_profile_unreachable`) só se ela estiver
`active`/`waiting`, gravando um `enrollment_error` com o motivo.

Reproduzi tudo de forma independente: suítes, mutantes, espelhos, rollback (por bytes, pela CLI) e `classifyLiError` nas
três edges (vivas e repo). O diff só **acrescenta** linhas (0 removidas). A análise de corrida no banco vivo não achou
cenário em que a escrita direta da edge em `ob_enrollments` cause dano: o `UPDATE` é atômico com a guarda de status, o
`ob_tick` já se protege de mudança concorrente (ON externo de 21/10) e a ficha é 1:1 com a matrícula (índice único,
100 % medido). Não há problema crítico.

O que fica para a dona é uma **decisão de produto**, não um defeito: o argumento da ficha de que o `invalid_recipient`
"não passa sozinho" se apoia em dados com viés de sobrevivência; a única amostra sem viés (26 lookups 422 desde a v27)
tem 1 caso que resolveu no ciclo seguinte, com `type` hoje irrecuperável. Encerrar na 1ª ocorrência aceita um teto de
~4 % de falso positivo; encerrar na 2ª custaria 1 lookup a mais por lead e teria salvo esse caso, se ele fosse
`invalid_recipient`.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `fase2/edge-functions/unipile-push/index.ts` (canônico, `9ffa0bca…`) | ⚠️ Problemas | 2 minor |
| `fase2/unipile-push.index.ts` (duplicado) | ✅ OK | 0 (idêntico, `cmp`) |
| `fase2/edge-functions/unipile-push/index.v44.rollback.ts` | ✅ OK | 0 (= publicado v44 por bytes) |
| `fase2/unipile-push.unit.test.mjs` | ⚠️ Problemas | 1 minor |
| `fase2/unipile-push.mutantes.mjs` | ✅ OK | 0 |
| `fase2/bugfix_unipile_push_invalid_recipient.md` (ficha) | ⚠️ Problemas | 1 major, 1 minor |
| `engajamento/README.md` (#189 e nota no #188) | ⚠️ Problemas | herda o major da ficha |
| `engajamento/tasks/prd-comentarios-linkedin/bugfix_invalid_recipient.md` | ✅ OK | 0 |
| `INDEX.md` | ✅ OK | 0 |

## Verificação independente (o que rodei e o que deu)

| Verificação | Resultado |
|---|---|
| `node fase2/unipile-push.unit.test.mjs` (cwd `fase2`) | **22/22** |
| a mesma com `UNIPILE_PUSH_SRC=edge-functions/unipile-push/index.v44.rollback.ts` | **11/22**: reprovam 01 e 03–12; passam 02 e 13–22 — exatamente o declarado |
| `node unipile-push.mutantes.mjs` (cwd `fase2`; o script lê caminho relativo, de outra pasta dá `ENOENT`) | **14/14** pegos, cada um por asserção de comportamento |
| `node engajamento/ob-li-engage.unit.test.mjs` / `.mutantes.mjs` (cwd `engajamento`) | **191/191** / **90/90** |
| `node engajamento/ob-eng-scan-posts.unit.test.mjs` | **67/67** |
| md5 dos espelhos | `index.ts` = `unipile-push.index.ts` = `9ffa0bca835712912b31d1facd0e1a73` (32.712 B); `cmp` idêntico |
| rollback × publicado | `get_edge_function`: versão **44**, `verify_jwt=false`, `import_map=false`; `npx supabase functions download unipile-push` → md5 **`37d781f2322056590a0ed8c714218c8e`**, 28.671 B = `index.v44.rollback.ts` = `git show HEAD:` do canônico |
| `classifyLiError` nas 3 edges (recorte da função por script, md5) | `bc426e49bd…` em `unipile-push` (viva, repo e novo), `ob-li-engage` (viva `d5e40b7c…` = repo) e `ob-eng-scan-posts` (viva `4498aa42…` = repo) |
| `classifyLeadFailure` | `ca3327b661…` na `ob-li-engage` viva, no repo e na `unipile-push` nova |
| bytes do novo | 0 CR, 0 U+2028/2029, **15** caracteres fora do ASCII (os mesmos 15 do publicado — a correção não acrescentou nenhum) |
| `ob_tick` vivo | `md5(prosrc)` = `066a986c4aecb2dc61daae7a534b951c` (53.981 chars) — o mesmo que a ficha cita |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1 — O argumento "o `invalid_recipient` não passa sozinho" tem viés de sobrevivência** (ficha, seção "Tamanho no
histórico", 1º item; repetido no #189 "27 delas repetiram o mesmo 422… sem resolver" e na seção "Risco registrado").

- **Prova:** antes da v27 o lookup gravava o corpo do erro em `prompt_inputs.person`, e um lookup bem-sucedido
  **sobrescrevia** esse `person` (a própria ficha diz isso). Logo, as 28 fichas com
  `person.type='errors/invalid_recipient'` são, por construção, as que **nunca** resolveram; um `invalid_recipient`
  transitório que resolveu depois ficou invisível. Conferido no banco: hoje só existe esse par `422`/`invalid_recipient`
  em `person` (28 linhas) — nenhum outro erro sobreviveu, pelo mesmo motivo. "0 de 28 resolveram" não mede a taxa de
  transitórios; mede só que, quando persiste, persiste muito.
- **A amostra sem viés é a de depois da v27:** o caminho de sucesso do lookup não limpa `li_outbox.error_reason`, então
  `'lookup 422 [unknown]'` fica gravado mesmo quando resolve. Resultado: **26** fichas, **25** morreram em
  `li_max_attempts` em ~20 min e **1** (`4735cb79…`, Talent Pool, conta `e9Z0o05a…`, ficha criada 24/11 14:23) resolveu
  no lookup seguinte (`attempts=1`, `network_distance` preenchido, convite enviado 27/11, matrícula hoje `waiting`).
- **Cenário concreto:** se aquele 422 era `invalid_recipient`, a v28 o teria encerrado como
  `li_lookup_422_profile_unreachable` — um lead alcançável da Talent Pool ao vivo perdido sem alerta (o `send_error:linkedin`
  só registra, não notifica). Teto medido: 1/26 ≈ 4 % dos lookups 422.
- **Correção sugerida:** reescrever o parágrafo na ficha e no #189 para dizer o que o dado sustenta ("as 28 de antes da v27
  persistiram por 56–120 dias, mas não dá para saber quantas resolveram — o sucesso apagava o corpo; a única amostra sem
  viés é 25 de 26 desde a v27, uma resolveu, `type` desconhecido") e levar a escolha 1ª × 2ª ocorrência para a dona com
  esse número (ver "Decisões da dona").

### 🟢 Problemas Minor

**m1 — Convite/mensagem gravam DOIS `enrollment_error` para o mesmo encerramento** (`index.ts`, `endUnreachableLead` +
`logOb` depois do `applyFailurePolicy`, nas ações `invite` e `message`).

- **Prova:** o `ob_tick` manda `ob_enrollment_id` no corpo do convite e da mensagem (lido no corpo vivo:
  `jsonb_build_object('action','invite',…,'ob_enrollment_id',r_enr.id,…)`), e o `logOb` grava `enrollment_error` em
  toda falha que não é `withdraw`. Rodei a suíte numa cópia de rascunho imprimindo `ob_activities` na asserção 06:
  `[["enrollment_error","li_invite_422_profile_unreachable"],["enrollment_error",null]]`. A asserção 06 filtra
  `payload?.motivo` e não vê o segundo.
- **Impacto:** baixo. Nenhuma função, view ou skill conta `enrollment_error` (só o `ob_tick` o grava — conferido em
  `pg_proc`, `pg_views`, `pg_matviews` e no plugin). E é **menos** ruído que hoje: o publicado grava 1 genérico por
  tentativa (6) + 1 do backstop = 7 por lead.
- **Correção sugerida (opcional):** no `logOb`, não gravar quando o `applyFailurePolicy` devolveu `invalid_recipient`
  (por exemplo, `if (cls !== "invalid_recipient") await logOb(...)`), e uma asserção de contagem na 06/07. Ou só registrar
  na ficha que o par é esperado.

**m2 — Encerramento e atividade não são atômicos** (`endUnreachableLead`: `UPDATE ob_enrollments` e `INSERT ob_activities`
são dois HTTP separados). O backstop do `ob_tick` faz os dois na mesma transação. Se o insert falhar, a matrícula fica
`error` sem o evento — o `console.error` com o id é o único rastro (a asserção 11 prova o log). Aceitável para um evento
que ninguém lê; fazer atômico exigiria uma RPC nova (SQL vivo), o que não vale aqui. Só registrar.

**m3 — A lista de leitores da ficha omite o `send_error:linkedin` do `ob_engine_alerts`** (ficha, decisão 4: "nenhuma
função do banco compara `li_max_attempts` ou `enrollment_error` fora do `ob_tick`" — correto, mas incompleto).

- **Prova:** o ramo 1 do detector vivo (`95932fce…`) conta `ob_enrollments` com `status='error'`,
  `assigned_linkedin_account` não nulo e `error_at` nas últimas 2 h, e mostra `'ex: ' || max(error_reason)`, com
  `notify=false`. A **contagem não muda** (os mesmos leads viram `error`, só ~20 min antes), mas o exemplo do texto pode
  mudar: `'li_message_…' > 'li_max_attempts'` na ordem do texto, então um encerramento de mensagem passa a ser o "ex:"
  quando houver os dois na janela; `'li_lookup_…' < 'li_max_…'`, então o do lookup não aparece se houver um
  `li_max_attempts` junto. Cosmético, só registro. Numa campanha multicanal com remetente de e-mail atribuído, o mesmo
  encerramento entra também no `send_error:email` (comportamento de hoje, não desta correção).
- **Correção sugerida:** acrescentar esta linha à decisão 4 da ficha.

**m4 — A skill de status mostra `error_reason` cru** (`plugins/outbound-campaigns/skills/status-campanha-outbound/SKILL.md`
linha 65: `SELECT status, error_reason, count(*) …`). Não é defeito desta correção — o modelo já traduz `li_max_attempts`
por conta própria — mas `li_*_422_profile_unreachable` é a primeira razão que diz *por que* o lead saiu; uma linha no
contrato do motor ("`li_<ação>_422_profile_unreachable` = perfil do LinkedIn inalcançável para aquela conta: id inválido
ou perfil bloqueado") garante a tradução igual para o time. Fica para quando o plugin for mexido.

## Respostas às perguntas do pedido

### 2. A edge escrever em `ob_enrollments.status` é padrão novo? Há corrida?

**É novo.** Até aqui toda mudança de `status` de matrícula mora em plpgsql (`ob_tick`, `ob_stop_on_reply`,
`ob_stop_on_complaint`, `ob_block_*`, `ob_skip_step`); as edges chamam essas RPCs. A única escrita direta de edge em
`ob_enrollments` era o `next_run_at` do backoff transitório desta mesma `unipile-push` (grep em todas as
`edge-functions/*/index.ts`). O precedente mais próximo é a `resend-webhook` v33, que escreve `ob_leads`/`ob_suppression`
direto — estado, mas não `status` de matrícula.

**Como o `ob_tick` chama:** `PERFORM net.http_post(...)` dentro do laço; o pg_net só envia depois do commit do tick. No
lookup o corpo é só `{"action":"lookup","outbox_id":…}` e a matrícula é empurrada `+3 min`; no convite `+5 min`, com
`ob_enrollment_id` no corpo. A edge roda, portanto, sempre **depois** do commit que a disparou.

| Concorrente | Análise | Risco |
|---|---|---|
| **o próprio `ob_tick`** | A guarda está **no `UPDATE`** (`.eq("id").in("status",["active","waiting"])` = um único `UPDATE … WHERE id=$1 AND status = ANY(…) RETURNING`), não é ler-depois-escrever. Se o tick estiver com a linha travada, a edge espera e o Postgres reavalia o `WHERE` na versão nova. No sentido contrário, o `ob_tick` seleciona `status`/`next_run_at` em `q` e o ON externo de 21/10 compara a linha travada com a selecionada ("um webhook parou, etc." — comentário vivo), então uma matrícula que a edge encerrou entre a seleção e a trava sai do lote. Se o pg_net atrasar mais de 3 min e o tick redisparar o lookup, a 2ª chamada encontra `status='error'`, atualiza 0 linhas e não grava atividade. | nenhum |
| **resposta do lead** (`li_webhook_raw` → `ob_stop_on_reply`) | O `ob_stop_on_reply` vivo (`db857730…`) só marca `replied` se `status NOT IN ('replied','bounced','unsubscribed','do_not_contact','error')`. Resposta **antes**: a edge vê `replied` e não sobrescreve (asserção 08). Resposta **depois**: a matrícula fica `error`, a resposta não vira `replied` — **igual a hoje** com o `li_max_attempts`, só que a janela abre ~20 min antes. Um perfil inalcançável no LinkedIn só responderia por e-mail, numa campanha multicanal. | igual ao publicado |
| **pausa/arquivamento** | O `ob_tick` só seleciona campanha fora de `paused/archived/completed`, mas uma chamada já enfileirada no pg_net chega à edge depois da pausa. A v28 então encerra a matrícula de uma campanha pausada (o publicado só somava 1 em `attempts`). Não há ação no LinkedIn nisso — é só o registro de um lead que o backstop encerraria na reativação. | aceitável; só registrar |
| **ficha compartilhada** | `li_outbox` tem `uq_li_outbox_ob_enrollment` (único parcial em `ob_enrollment_id`). Medi todas as matrículas com `active_li_outbox_id`: **100 %** apontam para uma ficha cuja `ob_enrollment_id` é a própria matrícula (nenhuma órfã, nenhuma de outra). O `body.ob_enrollment_id` do convite/mensagem e o `row.ob_enrollment_id` são sempre o mesmo id. Outro chamador do lookup: só o `li_tick` legado, que **não tem cron** e filtra `o.ob_enrollment_id IS NULL` (asserção 12 cobre). | nenhum |

**A alternativa de menor raio** — só travar a ficha (`attempts=6` + `'[invalid_recipient]'`) e deixar o backstop encerrar:

- **Chamadas à Unipile e fichas do balde: iguais** (1 e 0). O backstop (`attempts >= 6`) roda **antes** do
  `ob_li_budget`/`ob_li_reserve_action` no corpo vivo, então o convite seguinte não gasta ficha.
- **Motivo: perdido.** O backstop grava o literal `'li_max_attempts'`. Preservar o motivo exigiria mudar o `ob_tick`
  (ex.: `error_reason = CASE WHEN r_lo.error_reason LIKE '%[invalid_recipient]' THEN … END`) — SQL vivo de 54 KB, com md5
  fixado em suítes, que a dona já recusou mexer para correções desse tamanho. Sem isso, o motivo só aparece com join em
  `li_outbox.error_reason`, que a skill de status não faz.
- **Ganho de segurança: pequeno.** A análise acima não achou corrida real; o que a alternativa elimina é só o par
  não-atômico (m2) e o evento duplicado (m1).

**Veredito da pergunta 2:** a abordagem escolhida é melhor **dado o limite de não tocar o `ob_tick`**: mesmo custo de
API, motivo próprio visível no status, e as guardas certas (condição no `UPDATE`, ficha travada antes como rede, `error`
conferido em cada escrita). O padrão novo deve ficar registrado como exceção consciente (ficha e #189 já explicam).

### 3. O `invalid_recipient` pode ser transitório?

Medido: **não dá para descartar.**

- O corpo do caso de 24/11 não existe mais: `function_edge_logs` de 24/11 14:15–15:00 volta vazio (a retenção não chega
  a 27 dias; 16/12 ainda tem logs), `net._http_response` guarda ~6 h, e a v27 deixou de gravar o corpo do erro. O `type`
  é irrecuperável.
- O que o distingue: Talent Pool, conta `e9Z0o05a…`, ficha nova (o lookup usou o identificador da URL, que não tem `%`,
  não-ASCII, maiúscula nem barra final — nada de formato). Como o caminho de erro não grava `provider_id`/
  `public_identifier`, a 2ª chamada usou **o mesmo identificador** e recebeu outra resposta: o 422 foi transitório do lado
  da Unipile/LinkedIn, qualquer que fosse o `type`.
- A favor da regra: os dois leads do caso falharam com `invalid_recipient` em **dias diferentes** (visita da
  `ob-li-engage` 11/12 e 15/12, 3 tentativas cada, `payload.type` gravado; lookups 16/12 e 18/12, 6 cada) — persistiram
  5 e 3 dias. E o `type` exato com status 422 é o único que entra; qualquer outro 422 segue o caminho de hoje (asserções
  14–16).
- Contra: o viés do M1, e 1/26 resolvido sem diagnóstico.

### 4. Mensagem/inmail/convite, `withdraw`/`react`, LGPD, `error` conferido

- **Coerente nas três ações:** mesmo classificador, mesmo efeito, motivo com a ação (`li_invite_…`, `li_message_…`,
  `li_inmail_…`); o passo de convite/mensagem fica `failed` como hoje (`li_outbox_steps` gravado antes do
  `applyFailurePolicy`). Ressalva: m1.
- **`withdraw` intacto** (não chama `applyFailurePolicy`; diff não toca o bloco). **`react` intacto** (usa
  `classifyLiError` direto, sem `applyFailurePolicy`; asserção 22 compara com o v44).
- **LGPD:** os três `console.error` novos levam só `outbox=`/`enrollment=`, a ação, o motivo e o `message` do PostgREST
  (que traz o nome da restrição, não o valor). O `payload` da atividade grava `type` e `http`, sem URL nem corpo. A
  asserção 10 prova que a URL do lead não vai para o log.
- **`error` conferido:** sim nas três escritas novas. As escritas de antes (`li_outbox_steps.upsert`, o `update` do ramo
  `classifyLiError`, o `insert` do `logOb`) continuam sem conferir — já era assim e está fora do escopo.

### 5. Leitores de `error_reason`

| Leitor | Efeito |
|---|---|
| skill `status-campanha-outbound` | agrupa `status, error_reason` cru; o motivo novo aparece separado de `li_max_attempts` (m4) |
| skill `lista-cold-call` | não lê `ob_enrollments.error_reason` (grep no plugin) |
| `ob_engine_alerts` `send_error:linkedin` | mesma contagem; o "ex:" pode mudar; `notify=false` (m3) |
| digest (cron 80) e alerta (cron 38) | ambos chamam a edge `ob-engine-alert`, que lê o detector; nada específico de `error_reason` |
| `ob_reassign_paused_senders`, `ob_block_*` | comparam só `email_sender_inactive`/`linkedin_sender_inactive`/`bloqueio:<id>` — não afetados; o `ob_block_stop_enrollments` inclui `error` na lista que bloqueia, como hoje |
| `enrollment_error` | escrito só pelo `ob_tick` no banco; nenhum leitor |

### 6. Docs, publicação e rollback

- Ficha, #189, nota no #188, `bugfix_invalid_recipient.md` e `INDEX.md` contam a mesma história e os mesmos md5/bytes.
  A correção "v41 → v44" no INDEX está certa (a plataforma diz 44). Ressalvas: M1 e m3.
- **Publicação pelo MCP:** `entrypoint_path="index.ts"` e `verify_jwt=false` estão certos (o `get_edge_function` mostra o
  caminho interno `/tmp/user_fn_…/source/index.ts`, que é da plataforma; `import_map=false`). O risco real é o conteúdo
  passar pelo modelo: são 32.712 bytes com 15 caracteres fora do ASCII, e já houve caso de escape de 4 dígitos virar
  caractere. A ficha manda conferir o md5 depois — isso basta; a CLI (que lê do disco) é o caminho mais seguro.
- **Rollback:** arquivo = publicado por bytes (provado acima). Nada no banco a desfazer.

## ✅ Destaques Positivos

- A medição foi ao ponto certo: descobriu que o 422 vinha do **lookup**, não do convite — o que muda o custo (0 fichas) e
  a origem da matrícula (a ficha, porque o lookup não traz `ob_enrollment_id`).
- `classifyLiError` intocado nas três edges, com prova por cópia byte a byte (asserção 02 e o recorte por md5 que refiz).
- Duas travas independentes, na ordem certa: a ficha primeiro, então uma falha do PostgREST cai no backstop **sem nova
  chamada** à Unipile (asserção 10).
- Guarda de status dentro do `UPDATE` (atômica), cobrindo `waiting`, e sem sobrescrever quem já saiu.
- Suíte que roda contra o publicado e reprova exatamente as asserções do bugfix — prova de que elas medem a mudança — e
  14 mutantes pegos por comportamento.
- Reaproveitou um motivo que já existia (`li_lookup_422_profile_unreachable`, as 11 da Talent Pool de 11/11).

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (funções com verbo, ≤ 3 parâmetros exceto o `endUnreachableLead` com 4 — mesmo estilo do arquivo; `any` herdado da assinatura do `classifyLiError`) |
| TypeScript/Node.js (supabase-js confere `error`) | ✅ |
| REST/HTTP | ✅ (respostas inalteradas) |
| Logging (LGPD, só ids) | ✅ |
| React | n/a |
| Testes | ⚠️ (m1 escapa da 06/07) |
| Bytes (LF, md5, espelhos, rollback) | ✅ |

## Recomendações

1. Corrigir o parágrafo de viés de sobrevivência na ficha e no #189 (M1) antes de publicar — é o que embasa a decisão.
2. Levar à dona a escolha 1ª × 2ª ocorrência com o número sem viés (1/26).
3. Gravar o `type` no `error_reason` dos lookups `[unknown]` (sugestão da própria ficha) — foi a falta dele que deixou a
   pergunta 3 sem resposta; vale fazer junto ou logo depois.
4. Opcional: evitar o `enrollment_error` duplicado no convite/mensagem e assertar a contagem (m1).
5. Acrescentar o `send_error:linkedin` à decisão 4 da ficha (m3) e, quando o plugin for mexido, a tradução do motivo (m4).
6. Publicar pela CLI (lê do disco) ou, pelo MCP, conferir `md5 = 9ffa0bca…` e `verify_jwt=false` logo depois.

## Decisões da dona

1. **Encerrar na 1ª ou na 2ª ocorrência?** 1ª (como está): 1 lookup por lead, aceita até ~4 % de falso positivo (o caso de
   24/11). 2ª: 2 lookups por lead (eram 6), e no POST de convite 1 ficha a mais; teria salvo o caso de 24/11 se ele era
   `invalid_recipient`. Implementação da 2ª: na 1ª vez, `attempts+1` com `'[invalid_recipient]'`; encerrar só se o
   `row.error_reason` já terminar em `[invalid_recipient]`.
2. **Aceitar a edge como segundo escritor de `ob_enrollments.status`** (padrão novo). A análise de corrida não achou
   dano; a alternativa sem isso perde o motivo ou exige mexer no `ob_tick`.
3. **Campanhas com e-mail depois do LinkedIn** perdem o e-mail quando o perfil é inalcançável (o `error` encerra a
   matrícula inteira — igual ao backstop de hoje). Hoje 2 campanhas ativas têm essa forma, ambas com **0** matrículas
   vivas, então não há exposição agora. Se um dia importar, a saída seria pular o passo LinkedIn em vez de encerrar.
4. As duas matrículas do caso (e as 25 `li_max_attempts`) seguem como estão; alinhar as duas ao motivo novo é um
   `UPDATE` de 2 linhas, se ela quiser.

## Veredito

**APROVADO COM OBSERVAÇÕES.** O código faz o que a ficha diz, está provado por bytes e por comportamento, e não muda
nada fora do `422 invalid_recipient`. Antes de publicar: corrigir o M1 na ficha/#189 e ter a resposta da dona à decisão 1
(se ela mantiver a 1ª ocorrência, o código está pronto como está). Os minors podem ir junto ou depois.
