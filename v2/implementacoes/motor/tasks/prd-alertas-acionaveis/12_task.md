# Tarefa 12.0: A espera da corrida do envio e quem reclamou, no `resend-webhook` (decisões K11.1, K11.3 e K12.2)

**Status:** no ar — observação pendente (junto da 7.0/8.0/10.0/11.0, até 20/11). Edge `resend-webhook` **v31** às
19:03:40 UTC de 12/11 (K11.1), **v32** às 19:21:54 (K11.3/OB4) e **v33** às 19:56:03 (K12.2 opção a, depois do review);
md5 publicado = espelho nas três. Sem migração; esta tarefa não escreveu no banco. **Review** (`12_task_review.md`,
12/11): aprovado com ajustes, sem achado crítico; ajustes aplicados em 12/11 (seção *Ajustes do review*, no fim).

## Visão geral

O review da 11.0 (ME1) mostrou que a corrida do envio não acabou. O motor (`email-push` e `email-push-batch`) só grava o
`resend_email_id` e o `sent_at` no `email_outbox` quando a resposta do Resend volta. No lote, ele grava as linhas uma a uma
(`markSent` em sequência). Um evento do Resend pode chegar antes disso. O `resend-webhook` procura o e-mail pelo
`resend_email_id`, não acha e responde `not_found` em silêncio. O evento fica no `outbound_events`, mas o `email_outbox` não
recebe `delivered_at`/`bounced_at`/status, o `ob_activities` não ganha a linha e, no bounce definitivo, o `ob_stop_on_bounce`
não roda. Em ago/set isso perdeu o reflexo de 249 eventos de entrega e bounce (são as 10 aberturas do lado (C) na reprodução
da 11.0).

A Karime aprovou a opção (a) do review em 12/11 ("siga como achar melhor"): na edge, tentar o `select` do `email_outbox`
de novo depois de alguns segundos, só para os tipos que atualizam o e-mail. Publicado como **v31**.

Depois, ainda em 12/11, ela aprovou a K11.3 ("Sim, os dois"). O **OB4** entrou nesta tarefa: o `ob_stop_on_complaint` só
grava o endereço em `ob_suppression` quando consegue parar a matrícula. Se a matrícula já terminou ou respondeu, ele
devolve `false` antes do `insert`, e outra campanha pode prospectar de novo quem reclamou. A correção fica na edge, sem
mexer na função viva: depois da chamada a ela, a edge grava ela mesma a supressão. Publicado como **v32**. O **OB5**
(revogar o `EXECUTE` do `ingest_outbound_event` de `PUBLIC`/`anon`/`authenticated`) ficou com o orquestrador e não é
desta ficha; ver *Pendências*.

O review (M1) mostrou que a supressão sozinha não fecha o furo: o `ob_load_campaign` não lê `ob_suppression`, e os passos
de LinkedIn do `ob_tick` só olham a supressão por `linkedin_url`. A Karime aprovou a opção (a) da K12.2, dentro da
aprovação do OB4: a edge também marca o lead como descadastrado, como o `ob_stop_on_complaint` já faz no caso ativo.
Publicado como **v33**.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato do motor, item 13).
- `supabase` (edge function, supabase-js não lança: `{data, error}`).
</skills>

<requirements>
- Espera só onde a corrida pode existir: tipo que atualiza o e-mail, 1º `select` sem linha e sem erro, evento do motor.
- Esperas que cubram o atraso medido com folga, sem passar do prazo do Resend.
- Uma linha `resend-webhook passo=email_outbox_select_retry achado=sim` quando a nova tentativa acha o e-mail, sem PII,
  no formato das linhas `passo=` da v30.
- Resposta sempre 200; nenhum valor gravado muda.
- (OB4) Reclamação de e-mail do motor grava `ob_suppression (type='email', value=lower(lead_email), reason='complaint')`
  com `on conflict (type, value) do nothing`, checando o `error` com o `logErro`; o `ob_stop_on_complaint` não muda e
  continua sendo chamado como antes.
- (K12.2 a) Na mesma reclamação, depois da supressão, `ob_leads.unsubscribed = true` (e `unsubscribed_at`) do lead do
  e-mail — só o que o `ob_stop_on_complaint` marca no lead —, com `logErro` próprio.
- Harness com os casos novos, rodado e salvo; publicada = arquivo; espelho.
- Sem migração, sem escrita no banco, sem tocar campanha, matrícula, remetente, supressão nem cron.
</requirements>

## Subtarefas

- [x] 12.1 Medição: atraso entre o evento e o `sent_at`, por período e tipo; a marca do motor no payload; quantos
  `not_found` por dia passariam a esperar.
- [x] 12.2 Edge `resend-webhook` v31 (`ESPERAS_MS`, `temMarcaDoMotor`, `buscarOutboxComEspera`).
- [x] 12.2b Edge `resend-webhook` v32 (OB4: `suprimirReclamacao`), depois do "Sim, os dois" da K11.3.
- [x] 12.2c Edge `resend-webhook` v33 (K12.2 a: `descadastrarReclamacao`), depois do review.
- [x] 12.3 Harness (`fase2/resend-webhook.harness.ts`, com a seção ponta a ponta desde o review) e mutantes do harness
  (`fase2/resend-webhook.mutantes.py`).
- [x] 12.4 Publicar e conferir (md5, logs, `resend_webhook_parado`).
- [x] 12.5 Docs: runbook, INDEX, `CLAUDE.md`, `tasks.md`, e as decisões K11 na `11_task.md`.

## O que os dados mostraram (12.1)

Tudo por `execute_sql` (só leitura), sobre o `outbound_events` (resend/e-mail) casado com o `email_outbox` pelo
`provider_message_id = resend_email_id`, de 03/06 a 12/11/2026. "Adiantamento" = `email_outbox.sent_at −
outbound_events.created_at`. O `created_at` é a hora em que a edge gravou o evento (o `ingest_outbound_event`), logo antes
do `select`, então a conta é conservadora.

**Quais tipos passam pelo `select`.** Só os de `EVENT_ACTIVITY`: `delivered`, `opened`, `clicked`, `bounced`, `complained`,
`failed` e `delivery_delayed`. Todos escrevem no `email_outbox` (status, hora, `bounce_type`, `error_message`,
`provider_message_id` ou só `updated_at`) e no `ob_activities`. O `email.sent`, o `email.received` e o `email.suppressed`
saem antes, em `ignored`, e não esperam nada. A espera fica nesse ponto do código, então vale para esses sete tipos.

**Eventos que chegaram antes do `sent_at`, desses sete tipos:**

| Período | Eventos | Bounce/reclamação | ≤ 1 s | ≤ 2,5 s | ≤ 5 s | > 5 s | Máximo |
|---|---|---|---|---|---|---|---|
| ago (04/08–28/08) | 76 | 0 | 4 | — | 7 | 69 | 68,1 s |
| set (01/09–29/09) | 241 | 2 | 214 | — | **241** | 0 | **4,45 s** |
| total | 317 (286 entregas, 29 aberturas, 2 bounces) | 2 | 218 | 242 | **248** | 69 | 68,1 s |
| desde 01/10 | **0** | 0 | | | | | |

Por dia, a cauda de agosto é de quatro dias: 04/08 (7,3 s), 06/08 (2 com mais de 10 s), 24/08 (23, todos com mais de 10
s, até 68 s) e 28/08 (36 com mais de 10 s). Em setembro, só 4 passaram de 2 s (04/09: 2 entre 3 e 5 s; 29/09: 3,06 s e
um entre 2 e 3 s). Os 2 bounces (08/09 e 29/09) chegaram 0,5 s e 0,84 s antes. Desde 01/10, só o `email.sent` chega antes
(18 vezes, até 1,16 s; p50 0,45 s), e ele não passa pelo `select`. O review mediu a entrega mais rápida 0,94 s depois do
`sent_at`.

**A marca do motor.** O `email-push` e o `email-push-batch` põem em todo envio as tags `enrollment_id`, `step_id` e
`campaign_id`. O Resend as devolve no webhook como **objeto** (`data.tags = {enrollment_id: …}`), não como lista (o que já
explicava o OB7 da 10.0). Nos últimos 3 dias: 4.179 eventos com essas três chaves, todos com o e-mail no `email_outbox`; 427
sem tags e 17 com tags de outro sistema (`ebook`, `kind`), nenhum no `email_outbox`.

**Quantos `not_found` passariam a esperar.** Nos últimos 30 dias, dos sete tipos: **943 eventos sem e-mail no
`email_outbox` (31 por dia), nenhum com a marca do motor** (931 sem tags, 12 com tags de outro sistema). Se a espera valesse
para todo `not_found`, seriam 31 requisições por dia segurando 5 s à toa. Com a marca, **zero**. De 03/06 até 30 dias atrás
houve **56 eventos com a marca e sem e-mail** (julho 14, agosto 30, setembro 12; nenhum depois). Esses esperam os 5 s e
saem `achado=nao`: cerca de 11 por mês na pior época, nenhum agora. **Todos os 56 são de matrículas apagadas** (review M2,
conferido de novo em 12/11): nenhum tem a matrícula da tag em `ob_enrollments`, e os 56 têm o `email.sent` do mesmo
`email_id` — 19 e-mails que o motor enviou e registrou, de 03/07 a 15/09, cuja matrícula e cujo `email_outbox`
não existem mais. Esse e-mail nunca vai existir. Apagar uma campanha grande faz cada abertura ou clique tardio
dos e-mails dela esperar 5 s e deixar um `achado=nao`, por semanas.

**Tempo de resposta de hoje** (v30, `function_edge_logs`, 1.257 chamadas de 11/11 18:56 a 12/11 18:48): todas 200, p50
788 ms, p99 2,58 s, máximo 4,47 s.

## A forma escolhida (12.2)

```ts
const ESPERAS_MS = [1000, 1500, 2500];          // novas tentativas com 1 s, 2,5 s e 5 s acumulados
function temMarcaDoMotor(tags): boolean         // tag enrollment_id, objeto (forma real) ou lista [{name, value}]
async function buscarOutboxComEspera(buscar, ctx, doMotor, dormir = setTimeout, relogio = Date.now)
```

1. O 1º `select` é o de antes, com o `logErro("email_outbox_select", …)` da v30.
2. Achou, deu erro ou o evento não tem a marca do motor: devolve na hora (com erro ou sem marca, `not_found` como na v30).
   Com erro não espera, porque o `logErro` já registrou e insistir num timeout só piora.
3. Senão, até 3 novas tentativas, depois de 1 s, 1,5 s e 2,5 s. A que achar registra
   `resend-webhook passo=email_outbox_select_retry achado=sim tentativa=<2..4> espera_ms=<ms desde o 1º select> evento=<svix-id> email_id=<id do Resend> tipo=<tipo>`
   (`console.log`) e segue o caminho normal: `update`, `ob_activities`, `ob_stop_*`.
4. Erro numa nova tentativa: `logErro("email_outbox_select_retry", …)` (com a natureza, como as linhas da v30) e
   `not_found`, sem insistir.
5. Nenhuma achou: `resend-webhook passo=email_outbox_select_retry achado=nao tentativa=4 espera_ms=… evento=… email_id=…
   tipo=…` (`console.warn`) e `not_found`. É um e-mail com a marca do motor que não está no `email_outbox`. Em todo o
   histórico, isso foi **matrícula apagada** (o e-mail nunca vai existir; nada a fazer). Só com a matrícula existente é a
   corrida com mais de 5 s (o e-mail aparece depois) ou um envio que o motor perdeu (ver a consulta no runbook).

**Por que 1 s, 2,5 s e 5 s.** O 5 s cobre todos os 241 eventos adiantados de setembro (máximo 4,45 s), 248 dos 317 de
ago/set e os 2 bounces. A 1ª tentativa em 1 s já pega 218 dos 317, e cada `select` extra é barato (índice único do
`resend_email_id`). Esperar mais não ajuda: a cauda de agosto (24/08 e 28/08, de 10 a 68 s) foi outro regime, e uma
espera de 70 s passa do prazo em que o Resend (Svix) dá a entrega por falha (~15 s) e reenvia. O reenvio de um evento
já aplicado repete a linha do `ob_activities`, que não tem dedupe. No pior caso, a requisição de um evento do motor que
não acha o e-mail leva os 5 s mais o tempo de hoje (máximo 4,47 s): cerca de 9,5 s, dentro dos ~15 s. A espera é
`setTimeout`, que não gasta o tempo de CPU da edge.

**Por que só com a marca do motor.** Os `not_found` de hoje são todos de e-mails que não são do motor (31 por dia). Sem a
marca, a v31 se comporta como a v30. O warm-up já sai antes (`warmup_skipped`), e um evento do motor sem a tag não existe
(as duas edges de envio sempre a põem).

**O que não muda.** Resposta 200 em todos os caminhos; nenhum valor gravado muda; o `email.sent` não espera; as linhas
`passo=` da v30 continuam iguais (o `logErro` não mudou).

**O diff contra a v30 viva** (`b2898c8c…`, conferida com `get_edge_function` antes de começar): o cabeçalho v31, as três
declarações novas entre o `logErro` e o `j`, e no handler as 3 linhas do `select` direto trocadas pela chamada
`buscarOutboxComEspera(() => sb.from("email_outbox").select("*").eq("resend_email_id", emailId).maybeSingle(), ctx,
temMarcaDoMotor(data.tags))`. 56 linhas novas, 3 removidas, nada mais (a v32 soma o OB4; ver *Publicação*).

## A supressão de quem reclamou — OB4 (12.2b, v32)

**O esquema** (conferido em 12/11 por `execute_sql`): `ob_suppression (id, type, value, reason, created_at, origem,
detalhe)`, com `unique (type, value)` (`ob_suppression_type_value_key`), `check` de `reason` que aceita `complaint` e de
`type` que aceita `email`; RLS ligado com só uma política de leitura (`team_read`), que o `service_role` ignora; o
`service_role` tem `INSERT` e `SELECT`. Nenhum gatilho na tabela.

**O que o `ob_stop_on_complaint` vivo faz** (md5 `8c582b345eda31b623ea16107f57b8e4`, igual ao da 11.0; não foi tocado):
para a matrícula se ela não está `replied`/`bounced`/`completed`/`unsubscribed`/`do_not_contact`/`error`; se não parou,
`return false` antes de tudo; se parou, marca o lead como descadastrado, grava `ob_suppression ('email',
LOWER(ob_leads.email), 'complaint') on conflict (type, value) do nothing` e a atividade `enrollment_stopped_complaint`.

**O endereço.** A edge usa o `email_outbox.lead_email`, o endereço para o qual o e-mail foi de fato enviado. Conferido nos
76.381 envios com `resend_email_id`: nenhum sem `lead_email`, nenhum sem lead, **nenhum diferente de `ob_leads.email`**
(em minúsculas), nenhum com maiúscula ou espaço. Em minúsculas pelo `toLowerCase()` do JS, que é o `LOWER` do Postgres
para endereços ASCII.

**O código** (`suprimirReclamacao`, chamada dentro do `if (isComplaint)`, **depois** do `rpc("ob_stop_on_complaint")` e do
`logErro` dele, que ficaram iguais à v30):

```ts
await suprimirReclamacao(
  (linha) => sb.from("ob_suppression").upsert(linha, { onConflict: "type,value", ignoreDuplicates: true }).select("id"),
  ctx, outbox.lead_email);
// linha = { type: "email", value: lower(lead_email), reason: "complaint", origem: "resend_webhook_reclamacao",
//           detalhe: { fonte: "resend-webhook", tarefa: "12.0", evento: <svix-id>, email_id: <id do Resend> } }
```

O `upsert` com `ignoreDuplicates` é o `insert … on conflict (type, value) do nothing` do PostgREST. Com o `.select("id")`,
só voltam as linhas inseridas. Assim:

- **matrícula ativa:** o `ob_stop_on_complaint` grava primeiro, como sempre, e o `upsert` da edge vira duplicado. Nada
  muda em relação à v31, e nenhuma linha de log;
- **matrícula terminada ou respondida (o furo):** o `ob_stop_on_complaint` devolve `false`, e a edge grava a supressão com
  `origem='resend_webhook_reclamacao'`. Fica uma linha `resend-webhook passo=ob_suppression_complaint gravado=sim
  evento=… email_id=… tipo=email.complained` (nível `log`);
- **endereço já suprimido** (por descadastro, bounce, manual): nada muda, nenhuma linha;
- **erro no `insert`:** `logErro("ob_suppression_complaint", …)` com a natureza (a mensagem passa pela troca de `@`);
- **e-mail sem `lead_email`** (não existe hoje): linha `gravado=sem_endereco` (`warn`), nada gravado.

**Por que depois da chamada, e por que a `origem`.** Com a matrícula ativa, a linha continua sendo a que a função grava
(sem `origem`), igual a antes. A edge só preenche o buraco, e a `origem` diz quem gravou quando foi ela. Nenhuma função
viva filtra `ob_suppression` por `origem` de um jeito que essa nova pegue (`ob_desfazer_supressao_dominio` só desfaz
`origem='dominio_morto'`; a higiene e as cargas do `ob_cx_*` só gravam ou copiam a delas). O `ob_is_suppressed` olha
`type`/`value`. O `detalhe` não leva endereço.

**O que a v32 sozinha não fazia (review M1).** Ela não marcava o lead. A supressão bloqueia o e-mail no `ob_tick`
(`r_lead.unsubscribed OR ob_is_suppressed(email)`) e as cargas do `ob_cx_*` e do engajamento (`ob_lead_opt_out` e
`ob_cx_carga_vetos` leem `reason in ('unsubscribe','complaint','manual')`). Mas não bloqueia o `ob_load_campaign`, que só
pula `do_not_contact OR hard_bounced OR unsubscribed`, nem os toques de LinkedIn do `ob_tick`, que só olham
`ob_is_suppressed(linkedin_url, 'linkedin_url')`. Por isso veio a v33, abaixo. Não houve migração.

**Volume esperado:** muito baixo. Só houve 2 reclamações na história (19–20/08), as duas já em `ob_suppression`.

## O descadastro de quem reclamou — K12.2 opção (a) (12.2c, v33)

**O que o `ob_stop_on_complaint` marca no lead** (corpo vivo `8c582b34…`, relido em 12/11): `UPDATE public.ob_leads SET
unsubscribed = TRUE, unsubscribed_at = NOW() WHERE id = v_enr.lead_id`. Só isso; não toca `do_not_contact`,
`hard_bounced` nem outra coluna. A v33 espelha essas duas colunas e nada mais.

**O banco** (conferido em 12/11 por `execute_sql`): `ob_leads.unsubscribed boolean not null default false` (nenhum nulo;
30 leads com `true` hoje), `unsubscribed_at timestamptz` nulável. O `service_role` tem `UPDATE`/`SELECT` na tabela e nas
duas colunas e `rolbypassrls=true` (a tabela tem RLS). **Nenhum gatilho em `ob_leads`.**

**Quem lê `unsubscribed`** (`pg_proc.prosrc`): `ob_load_campaign` (pula o lead), `ob_tick` (bloqueia o toque de e-mail),
`ob_lead_opt_out` e `ob_eng_load_targets` (opt-out do engajamento), `ob_cx_activate`, `ob_cx_carga_vetos`,
`ob_cx_leads_da_pessoa`, `ob_cx_screen`, `ob_cx_build_campaign_exec`, `ob_copy_fixa_status`, `ob_enrich_candidates` e
`fn_cto_ob_push` — todos para **excluir** o lead. Marcar é o efeito desejado em todos.

**O código** (`descadastrarReclamacao`, no `if (isComplaint)`, depois da supressão):

```ts
await descadastrarReclamacao(
  (leadId, quando) => sb.from("ob_leads").update({ unsubscribed: true, unsubscribed_at: quando })
    .eq("id", leadId).eq("unsubscribed", false).select("id"),
  ctx, outbox.lead_id ?? enr?.lead_id);
```

- **Só lead ainda não descadastrado** (`.eq("unsubscribed", false)`). Com a matrícula ativa, o `ob_stop_on_complaint` já
  marcou e o `update` da edge não pega nenhuma linha: o estado é o da v30, inclusive o `unsubscribed_at` que ele gravou.
  Quem já tinha se descadastrado antes mantém o `unsubscribed_at` antigo. (O `ob_stop_on_complaint` reescreve o
  `unsubscribed_at` com `NOW()`; o `ob_unsubscribe_by_enrollment` usa `coalesce(unsubscribed_at, now())`. A edge segue o
  segundo, que preserva a hora do primeiro descadastro.)
- `unsubscribed_at` = a hora da edge (`new Date().toISOString()`), não o `now()` do banco: a diferença é de milissegundos.
- O lead é o `email_outbox.lead_id` (nunca nulo nos 76.381 envios), com o da matrícula como reserva, igual ao `insert` do
  `ob_activities`.
- Linha `resend-webhook passo=ob_leads_unsubscribe gravado=sim evento=… email_id=… tipo=email.complained` quando foi a
  edge que marcou; erro em `logErro("ob_leads_unsubscribe", …)`; sem lead, `gravado=sem_lead` (`warn`). A resposta segue
  200.
- O descadastro roda mesmo se a supressão ou o `ob_stop_on_complaint` deram erro (cada um tem a sua linha `passo=`).

**O que fica coberto, e o que não.** Com a v33, quem reclamou com a matrícula já encerrada não recebe mais e-mail de
nenhuma matrícula (`ob_tick` lê `unsubscribed` e a supressão), não entra em campanha nova (`ob_load_campaign`) e sai das
cargas do `ob_cx_*`, do engajamento e do enriquecimento. **Continua aberto um caso:** se a mesma pessoa já tiver outra
matrícula **ativa** com passos de LinkedIn (numa campanha multicanal), esses passos seguem, porque o `ob_tick` não lê
`unsubscribed` nos toques de LinkedIn (`r_lead.unsubscribed` aparece uma vez, no ramo do e-mail). Isso é igual no caminho
ativo de hoje, em que o `ob_stop_on_complaint` só para a matrícula do e-mail reclamado. Fechar exigiria mexer no `ob_tick`
(função viva): fica registrado para a Karime, sem proposta de fazer agora (nunca houve caso). ⚠️ O comentário da v33 no
`if (isComplaint)` diz "para nenhuma carga nova nem toque de LinkedIn o alcançar": a parte do LinkedIn só vale para
matrículas novas. O comentário fica para a próxima publicação da edge (não republiquei só por ele).

## Harness (12.3)

`fase2/resend-webhook.harness.ts` (md5 `8ba7c41755cf7f5550ef88f68a03fc82`). Ele não guarda cópia de nada: **recorta do
espelho** o trecho de `function natureza(` até `function j(` e o importa como módulo (`data:` URL), e, desde o review
(MI1), **importa também o arquivo inteiro** — o do espelho e o de rollback da v30 — com só 4 trocas mecânicas, cada uma
conferida pela contagem: os 2 `import` da esm.sh, o `Deno.serve` e o `Deno.env.get` viram ganchos do harness. O cliente
do supabase é um falso que executa, em tabelas na memória, exatamente as chamadas que a edge faz, e o
`ob_stop_on_complaint` falso segue o corpo vivo (`8c582b34…`).

**59/59 com a v33** (`fase2/resend-webhook.harness.saida.txt`, md5 `225b6804abfc649b111ccf69597fb28c`; `deno check
--no-config` dos dois arquivos com código 0; deno 2.9.6 via `npx`):

- **unidade** — os 8 da v30 (natureza de 7 erros, endereço trocado por `<email>`, `error` nulo); 8 da marca do motor;
  `ESPERAS_MS`; a espera (achado na 1ª, na 2ª e na 4ª; não achado; erro no 1º `select` não espera; erro numa nova
  tentativa encerra; sem a marca; o padrão real com `setTimeout`, achado na 2ª em ~1,0 s); a supressão (6 casos) e o
  descadastro (4 casos: marca com a hora, lead já descadastrado não registra, erro em `passo=ob_leads_unsubscribe` sem
  endereço, sem lead);
- **ponta a ponta, cada cenário nas duas versões** (a v30 do arquivo de rollback e a atual), comparando o estado final do
  banco, a resposta e as linhas de log:
  - **iguais à v30** (o que a 12.0 não muda): entrega achada na 1ª; abertura com o Message-ID real; bounce temporário; bounce
    definitivo (com `ob_stop_on_bounce`); `email.failed`; `email.sent` em `ignored`; warm-up; sem a marca e sem e-mail
    (`not_found` na hora, sem espera); erro no 1º `select`; erro no feed; assinatura inválida (401); **reclamação com a
    matrícula ativa** (o `ob_stop_on_complaint` faz tudo e a edge não muda nada, nem a `origem` nem o `unsubscribed_at`);
    reclamação de quem já tinha se descadastrado e saído da cadência (nada muda, nem a hora antiga);
  - **diferentes de propósito**: a corrida (o e-mail aparece no 2º `select`: a v30 perdia, a atual aplica depois de ~1 s,
    com a linha `achado=sim`); e-mail do motor que não aparece (4 `select`s, ~5 s, `achado=nao`, banco igual ao da v30);
    **reclamação com a matrícula `completed` e `replied`** (a v30 não fazia nada; a atual suprime com
    `origem='resend_webhook_reclamacao'` e descadastra o lead, com as duas linhas `gravado=sim`); erro no
    `ob_stop_on_complaint` (registra e mesmo assim suprime e descadastra); erro na supressão (o descadastro roda); erro no
    descadastro (a supressão fica, resposta 200);
  - nenhuma das 38 linhas de log com `@`.

**Mutantes do harness: 23 de 23 mortos** (`fase2/resend-webhook.mutantes.py`, review MI2: copia o espelho mutado, o
harness e o rollback da v30 para uma pasta temporária e roda o mesmo harness; resultado na saída salva). Os 12 de antes,
os 4 do review (o `if (eSc)` antes da supressão, que sobrevivia à conferência por ordem de texto, agora cai em 4
asserções ponta a ponta; sem `.select("id")`; `insert` puro; marca que aceita qualquer objeto com chaves), o
`if (!eSc)`, e 6 do descadastro: sem ele; sem o filtro `unsubscribed=false`; sem `unsubscribed_at`; filtro invertido;
erro sem `logErro`; dentro do `if (eSc)`.

**O que o harness não prova:** o PostgREST de verdade. Que o `upsert(…, {ignoreDuplicates: true}).select("id")` vira
`insert … on conflict (type, value) do nothing returning id` e devolve só as linhas inseridas é o comportamento
documentado do supabase-js/PostgREST, não medido aqui (não há reclamação real desde agosto, e a tarefa não escreve no
banco). Se ele devolvesse também o duplicado, o efeito seria só uma linha `gravado=sim` a mais, nunca uma supressão
errada: a supressão em si é o `on conflict do nothing`, garantido pelo `unique (type, value)`.

## Publicação e conferência (12.4)

Pela ferramenta MCP `deploy_edge_function` (`verify_jwt=false`, como antes; arquivo único `index.ts`), fora das janelas
proibidas (:00/:15/:30/:45 ± 2, minuto terminado em 0, 12:00–12:10 UTC):

| Versão | Publicada (UTC, `updated_at`) | md5 do arquivo (LF) | Bytes | `ezbr_sha256` |
|---|---|---|---|---|
| v30 (antes, conferida no início) | 12/11 14:24:13 | `b2898c8c50e6c2227bebfde25bd46528` | 12.184 | `c8228dda…` |
| **v31** (K11.1) | **12/11 19:03:40** | **`9e1840f33253c595e1872d412ca2fe78`** | 16.005 | `731744b6…` |
| **v32** (K11.1 + OB4) | **12/11 19:21:54** | **`da27bd4dc5d8c307325bd281384ae014`** | 18.789 | `df1d47aa…` |
| **v33** (+ K12.2 a) | **12/11 19:56:03** | **`9e357af6d8e828278bcad64504accc21`** | 21.139 | `7c7fdf69…` |

**Publicada = arquivo, por bytes.** O `get_edge_function` devolveu o conteúdo inline, e o transcript desta sessão o guarda
verbatim. O script `fase2/resend-webhook.confere_publicado.py` (no repo desde o review, MI2) lê o JSON da resposta direto
do transcript, calcula o md5 do `files[0].content` e compara byte a byte com o espelho `fase2/resend-webhook.index.ts`:
v30 `b2898c8c…` (o mesmo md5 registrado na 11.0), v31 `9e1840f3…` e v32 `da27bd4d…` iguais ao espelho na hora de cada
uma, v33 `9e357af6…` = espelho atual (`igual_ao_espelho=True`), sem CR. Nada foi redigitado para a conferência.

**Rollback por arquivo (review M3).** A v30 só existia no scratchpad; agora está em `fase2/resend-webhook.v30.rollback.ts`
(md5 `b2898c8c…`, o mesmo do publicado na época) e a v32 em `fase2/resend-webhook.v32.rollback.ts` (`da27bd4d…`). Como
republicar: runbook, *Rollback da 12.0*.

**Diff contra a v30:** 3 linhas saíram (o `select` direto do `email_outbox` e o `logErro` dele) e 88 entraram até a v32
(os cabeçalhos v31 e v32, `ESPERAS_MS`, `temMarcaDoMotor`, `buscarOutboxComEspera`, `suprimirReclamacao`, a chamada da
espera e a da supressão); a v33 soma 28 (o cabeçalho, `descadastrarReclamacao` e a chamada dele; 116 contra a v30 no total). Nenhuma resposta,
`return`, valor gravado ou chamada da v30 mudou; o que se grava a mais é só no ramo da reclamação.

**Depois de publicar:**

- **Respostas** (`query_logs`, `function_edge_logs`, `request.pathname` `%resend-webhook%`): v31, de 19:06:03 a 19:17:15,
  **11 chamadas, todas 200** (p50 1.225 ms, máx. 1.689 ms); v32, de 19:24:04 a 19:24:08 (até 19:26), **7 chamadas, todas
  200** (p50 1.171 ms, máx. 1.743 ms). Antes, a v30 tinha p50 788 ms e máx. 4,47 s em 1.257 chamadas: o p50 maior agora
  vem de poucas chamadas, com partida a frio logo depois de cada deploy, e nenhuma esperou (ver abaixo).
- **Linhas `passo=`** (`function_logs`, de 19:03:30 a 19:26): **0** — nenhuma nova tentativa, nenhum erro, nenhuma
  supressão gravada pela edge.
- **No banco** (`outbound_events` × `email_outbox`, desde 19:03:40): v31 recebeu 11 eventos (5 `sent`, 4 `delivered`, 1
  `opened`, 1 `delayed`), v32 7 (3 `sent`, 2 `delivered`, 2 `opened`) — todos de e-mails do motor, **todos com o reflexo
  no `email_outbox`**, nenhum antes do `sent_at`. Nenhuma reclamação no período (o caminho do OB4 não rodou de verdade).
- **`resend_webhook_parado` fechada** (19:15 e 19:26): `ob_resend_webhook_parado(now(), false)` 0 linhas,
  `ob_email_health_alerts()` 0 linhas, nenhum estado em `ob_alert_state`, nenhuma linha nova no `ob_alert_log` desde
  19:03:40; cron 38 `succeeded` às 19:15. Só leituras; nada postado no Discord.
- `ob_stop_on_complaint` com o md5 de antes (`8c582b345eda31b623ea16107f57b8e4`).
- **Até 19:52 (review e depois):** v32 com 30 chamadas, todas 200 (p50 1.019 ms, máx. 2.214 ms); 0 linhas `passo=`; 0
  linhas com `@` nos `function_logs`; cron 38 `succeeded` às 19:15, 19:30, 19:45 e 20:00; nenhuma supressão com
  `origem='resend_webhook_reclamacao'`.
- **v33 (19:56:03):** de 20:02:03 a 20:02:06 (consultado até 20:06), **4 chamadas, todas 200** (p50 1.017 ms, máx. 1.278 ms); 4 eventos (3 `sent`, 1 `delivered`), todos do motor e refletidos; 0 linhas `passo=` e 0 com `@` nos `function_logs`; `resend_webhook_parado` fechada (0 linhas, sem estado, nada no `ob_alert_log` desde 19:03:40), `ob_email_health_alerts()` vazio; nenhuma supressão nem descadastro pela edge (não houve reclamação); `ob_stop_on_complaint` `8c582b34…`. Pouco tráfego (noite).

## Desvios

1. **Duas publicações, v31 e v32, em vez de uma.** O OB4 chegou como escopo extra (K11.3, "Sim, os dois") depois de a
   v31 já estar no ar (19:03:40). O pedido dizia "OB4 entra na edge v31"; como a v31 já estava publicada, ele saiu na
   **v32** (19:21:54), que é a v31 mais a supressão. As duas foram conferidas por bytes.
2. **O protocolo `execute_task.md` pede o `task-reviewer` e o Context7.** Não chamei nenhum dos dois: o review fica com o
   orquestrador, num subagente novo, como nas tarefas anteriores (memória "cada tarefa num subagente novo: executar →
   review → ajustar"). O comportamento do supabase-js usado (`{data, error}`, `upsert` com `ignoreDuplicates`) é o mesmo da
   v30 e da documentação conhecida, sem consulta nova.
3. **O prazo do Resend (~15 s) não foi medido.** É o prazo de entrega do Svix (o serviço de webhooks do Resend) que
   conheço da documentação; a escolha dos 5 s não depende dele ser exato (pior caso ~9,5 s).
4. **A prova "publicada = arquivo" lê o transcript da sessão**, não um arquivo de `tool-results/`: a resposta do
   `get_edge_function` veio inline e não foi gravada em arquivo. O transcript (JSONL do subagente) guarda a resposta da
   ferramenta verbatim, e o script tira dela o conteúdo sem redigitar. Se o review preferir, a mesma conferência sai do
   `functions download` da CLI (fora do banco), que não usei por causa da regra "nada de token pessoal".
5. **O harness mudou de forma.** Na 11.0 ele guardava uma cópia das funções e conferia que era igual ao espelho; agora
   importa o trecho e o arquivo inteiro do espelho. Os 8 casos da v30 continuam (mesmas entradas e saídas). Os scripts
   dos mutantes e da conferência estavam no scratchpad na 1ª entrega; desde o review estão no repo (MI2).
6. **Três publicações.** Depois do review veio a v33 (19:56:03, K12.2 a). Ela saiu às 19:56, dentro da janela (fora de
   :00 ± 2 e de minuto terminado em 0).
7. **Um comentário da v33 promete mais do que ela faz.** No `if (isComplaint)`, "para nenhuma carga nova nem toque de
   LinkedIn o alcançar": a parte do LinkedIn só vale para matrículas novas (ver *O que fica coberto*). Não republiquei só
   pelo comentário; corrigir na próxima publicação da edge.
8. **O banco falso do harness não é o PostgREST.** A seção ponta a ponta prova a lógica e a ligação da edge, não a
   tradução do supabase-js em SQL (o `upsert … ignoreDuplicates` e o `update … eq … select`).

## Critérios de sucesso

- Espera só para evento do motor que atualiza o e-mail, sem erro no `select`: ✅ desenho e harness (casos sem marca, com
  erro, `email.sent` em `ignored`).
- Esperas cobrindo o observado com folga: ✅ 5 s cobrem todo setembro (máx. 4,45 s) e 248 de 317; ⚠️ a cauda de agosto
  (69 eventos, de 5 a 68 s) fica de fora, de propósito (ver *A forma escolhida*).
- Custo: ✅ 0 esperas nos últimos 30 dias pelo desenho (nenhum `not_found` com a marca); pior caso ~9,5 s, dentro do prazo
  do Resend.
- Linha `achado=sim` sem PII, no formato `passo=`: ✅ harness.
- Resposta 200 e valores gravados iguais aos da v30 (fora a supressão nova do OB4, só em reclamação): ✅ diff e harness.
- Harness rodado e salvo, mutantes: ✅ 59/59 (com ponta a ponta contra a v30), 23/23; scripts no repo (v31 sozinha:
  31/31, 6/6; v32: 39/39, 12/12).
- (K12.2 a) Reclamação com a matrícula encerrada descadastra o lead, só as colunas do `ob_stop_on_complaint`, sem
  reescrever quem já estava descadastrado: ✅ harness ponta a ponta; ⚠️ fica aberta a matrícula ativa noutra campanha com
  passos de LinkedIn.
- (OB4) Reclamação suprime qualquer que seja a matrícula, sem mexer no `ob_stop_on_complaint`: ✅ harness (ativa,
  terminada, já suprimida, erro), md5 do corpo vivo `8c582b34…` igual; ⚠️ sem reclamação real para observar.
- Publicada = arquivo, espelho: ✅ v31 `9e1840f3…`, v32 `da27bd4d…` e v33 `9e357af6…`, comparadas byte a byte com o
  `get_edge_function`; `verify_jwt=false` nas três. Rollback em arquivo (v30, v32): ✅.
- Logs depois de publicar e `resend_webhook_parado` fechada: ✅ 11 + 7 chamadas, todas 200; 0 linhas `passo=`; todos os
  eventos refletidos; a chave fechada e nada no `ob_alert_log`. ⚠️ Pouco tráfego (noite): a observação segue até 20/11.
- Banco só lido por esta tarefa, pelo MCP: ✅ (nenhuma escrita, nenhuma migração, nenhuma CLI; a única mudança de produção foram os dois deploys da edge).

## Pendências e decisões abertas (para a Karime)

- **Observação da v31–v33** junto da 7.0/8.0/10.0/11.0, até 20/11: quantas linhas `achado=sim` (corridas salvas),
  `achado=nao`, `ob_suppression_complaint gravado=sim` e `ob_leads_unsubscribe gravado=sim` aparecem (consultas no
  runbook), e o tempo de resposta com o tráfego do dia (a v30 tinha p50 788 ms). Esperado: perto de zero de todas,
  porque desde 01/10 nenhum evento desses tipos chegou antes do envio e só houve 2 reclamações na história. Para cada
  `achado=nao`, rodar antes a consulta da matrícula do runbook (review M2): sem (C) aberto, é quase sempre matrícula
  apagada, e não há nada a fazer.
- **K12.2 — decidida em 12/11: opção (a)**, dentro da aprovação do OB4 ("Sim, os dois"): a edge também descadastra o lead
  (v33). Fica aberto, sem proposta agora: outra matrícula **ativa** da mesma pessoa com passos de LinkedIn segue, porque o
  `ob_tick` não lê `unsubscribed` nos toques de LinkedIn (fechar exige mexer no `ob_tick`, função viva; nunca houve caso).
- **Observações do review, para a Karime (nada implementado):** (OB5 do review) o endereço do bounce temporário de 08/09
  (md5 truncado `fca48e80`) deu bounce nos 5 envios seguintes e não está suprimido; as matrículas estão `completed`, nada
  vai sair; é regra de higiene ou K4, não desta tarefa. (OB4 do review) `anon` e `authenticated` têm `INSERT`/`UPDATE`/
  `DELETE` em `ob_suppression` (e em `ob_leads`), barrados só pelo RLS, cuja única política é de leitura.
- **K11.3 / OB5** — aprovado com o OB4 ("Sim, os dois", 12/11) e aplicado pelo orquestrador, fora desta ficha:
  migração `alertas_12_ob5_revoke_ingest` (`20261112190841`, 19:08:41 UTC), `statements[1]` md5 `26971652…` = o arquivo
  [`alertas_12_ob5_revoke_ingest.sql`](../../alertas_12_ob5_revoke_ingest.sql) (rollback
  [`alertas_12_ob5_rollback.sql`](../../alertas_12_ob5_rollback.sql), `a1f6718f…`). Antes: medido no `edge_logs` das 24 h
  anteriores, as 1.361 chamadas a `rpc/ingest_outbound_event` vinham todas do runtime de edge com a chave secreta
  (`sb_secret_…`), nenhuma com a pública; o gatilho `li_webhook_raw_ingest` é `SECURITY DEFINER` de dono `postgres`.
  Ensaio numa transação desfeita (`do` + `raise`): depois do revoke `anon=f authenticated=f service_role=t postgres=t`; o
  rollback devolve `anon=t` (mesma ACL, outra ordem). Depois de aplicada: `proacl` `{postgres=X/postgres,service_role=X/postgres}`,
  `md5(prosrc)` `5db1047a…` inalterado, e 13 eventos do `resend-webhook` (19:10–19:24) e 3 do `unipile-push` gravados em
  `outbound_events` normalmente. O `ingest_email_event_v1` (o alimentador externo, que chama com outra chave) não foi tocado.
- **A cauda longa não é coberta.** Um evento que chegue mais de 5 s antes de o motor gravar o envio continua `not_found`
  (agora com a linha `achado=nao`, que antes não existia). Se ela aparecer, as saídas são do lado do motor (gravar o
  `resend_email_id` antes de mandar, ou em lote numa só escrita no `email-push-batch`), não da espera.
- **K12.1 (proposta nova, não implementada) — o `resend-webhook` ignora `email.suppressed`.** Quando o Resend se recusa a
  mandar para um endereço da lista de supressão dele, chega `email.suppressed`. A edge grava no `outbound_events` e sai em
  `ignored` (o tipo não está em `EVENT_ACTIVITY`). Desde 03/06 houve **145** desses eventos; **28 de e-mails do motor**, de
  **17 endereços**, **10 deles fora do `ob_suppression`** (refeito em 12/11 depois do reparo da K11.2, que suprimiu um
  deles; nenhuma dessas matrículas está ativa hoje). O `email_outbox` desses
  fica `status='sent'`: o motor conta como enviado um e-mail que o Resend não mandou, e a cadência segue para os próximos
  toques, que também serão bloqueados. Proposta: tratar `email.suppressed` como um bounce definitivo para o motor — status
  próprio no `email_outbox` (ou `failed` com `error_message='resend_suppressed'`), uma linha `email_suppressed` no
  `ob_activities`, `ob_stop_on_bounce` na matrícula e o endereço no `ob_suppression` — e, à parte, uma carga única dos 10
  endereços que estão fora. Mexe na edge e no estado de matrículas e supressões: decisão da Karime.
- O espelho `fase1/edge-functions/resend-webhook/index.ts` continua uma versão antiga (o vivo é o da `fase2/`).

## Arquivos relevantes

- edge: `fase2/resend-webhook.index.ts` (v33); rollback `fase2/resend-webhook.v32.rollback.ts`,
  `fase2/resend-webhook.v30.rollback.ts`
- harness: `fase2/resend-webhook.harness.ts`, `fase2/resend-webhook.harness.saida.txt`, `fase2/resend-webhook.mutantes.py`,
  `fase2/resend-webhook.confere_publicado.py`
- review: `12_task_review.md`
- docs: `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `INDEX.md`, `CLAUDE.md` (raiz), `tasks.md`, `11_task.md` (decisões K11)

## Ajustes do review (12/11/2026)

- **M1 + K12.2 (a)** — implementado na **v33** (19:56:03): a reclamação também marca `ob_leads.unsubscribed`/
  `unsubscribed_at`, só em lead ainda não descadastrado (as colunas que o `ob_stop_on_complaint` marca). Conferido antes:
  as colunas, os grants do `service_role` (e `rolbypassrls`), nenhum gatilho em `ob_leads`, e quem lê `unsubscribed`.
  A frase "a supressão basta" saiu da ficha, do runbook e do `CLAUDE.md`, trocada pelo alcance real.
- **M2** — o `achado=nao` com os três casos (matrícula apagada, o de todo o histórico; o motor gravou depois; o motor
  perdeu o envio), a consulta que os distingue sem endereço, e a regra "com (C) é a corrida, sem (C) é quase sempre
  matrícula apagada": ficha, runbook e `CLAUDE.md`.
- **M3** — `fase2/resend-webhook.v30.rollback.ts` (`b2898c8c…`) e `fase2/resend-webhook.v32.rollback.ts` (`da27bd4d…`),
  idênticos ao publicado (a conferência por bytes lista as três versões); o rollback do runbook aponta para eles.
- **MI1** — a ligação no handler é provada ponta a ponta (o arquivo inteiro contra um banco falso, comparado com a v30);
  o mutante `if (eSc)` cai em 4 asserções, e o equivalente do descadastro (M22) também.
- **MI2** — `fase2/resend-webhook.mutantes.py` (23 mutantes) e `fase2/resend-webhook.confere_publicado.py` no repo,
  rodados de novo; saída em `fase2/resend-webhook.harness.saida.txt`.
- **MI3** — o OB5 no runbook (perto do feed) e no `CLAUDE.md` (*Working conventions*, junto dos segredos): migração
  `20261112190841`, só `postgres`/`service_role` executam, e o aviso do `pg_default_acl` (recriar a função reabre).
- **MI4** — runbook: 3 envios depois do bounce de 29/09 (não 1); K12.1: 10 endereços fora da supressão (refeito);
  `11_task.md`: o "nenhuma implementada" agora diz o que veio depois.
- **K12.2** registrada como decidida (opção a). As observações OB5 (endereço do bounce temporário de 08/09) e OB4 (grants
  de `anon` em `ob_suppression`) do review ficam para a Karime, sem implementar. OB1 (corrida de status entre eventos que
  esperam juntos), OB2 (pior caso com banco lento), OB3 (a supressão também vale como opt-out do LinkedIn no `ob_cx_*`) e
  OB6 (janelas de publicação): registrados, nada a fazer.
