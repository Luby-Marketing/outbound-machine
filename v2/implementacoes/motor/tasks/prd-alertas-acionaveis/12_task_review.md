# Review: Task 12.0 - A espera da corrida do envio e a supressão de quem reclamou, no `resend-webhook` (K11.1 e K11.3)

**Revisor**: AI Code Reviewer
**Data**: 2026-11-12
**Arquivo da task**: 12_task.md (edge `resend-webhook` v31 às 19:03:40 UTC e v32 às 19:21:54 UTC; junto, fora da ficha: a
migração `alertas_12_ob5_revoke_ingest` `20261112190841` do orquestrador e o reparo manual da K11.2; observação até 20/11)
**Status**: APROVADO COM OBSERVAÇÕES (aprovar com ajustes). Nenhum achado crítico. O que está no ar é o arquivo, byte a
byte, e faz o que a K11.1 pediu. A espera só dispara para evento do motor, e os números da ficha batem. O OB5 não quebrou
nenhum chamador. O reparo da K11.2 é seguro. Três ajustes pedem atenção:

- **M1.** O OB4 fecha só parte do furo. A ficha diz que "a supressão basta para que o motor e as cargas não o prospectem
  de novo", e isso não vale para o `ob_load_campaign` nem para os passos de LinkedIn do `ob_tick`.
- **M2.** O diagnóstico do `achado=nao` está errado para todo o histórico. Os 56 casos são de matrículas que já não
  existem, e não do motor "que não registrou".
- **M3.** O rollback da edge ("republicar a v30, o espelho na revisão anterior à 12.0") não tem revisão para onde
  voltar. A v30 só existe no scratchpad da sessão.

Escala: 🔴 crítico · 🟡 maior · 🟢 menor · 🔵 observação.

## Resumo

- **Publicado = espelho, por bytes.** O `get_edge_function` devolveu `version=32`, `updated_at` 1794511314588
  (12/11 19:21:54,588 UTC), `verify_jwt=false` e `ezbr_sha256` `df1d47aa…`. Um script leu o `files[0].content` direto da
  resposta guardada no transcript desta sessão, sem redigitar. Ele tem md5 `da27bd4dc5d8c307325bd281384ae014` e 18.789
  bytes, sem CR, e `bytes == espelho` deu `True`. A v31 não está mais no ar, então não a conferi.
- **A marca do motor está em todos os eventos do motor.** Medi no `outbound_events` × `email_outbox`, de 24/07 a 12/11.
  Todos os eventos de e-mail do motor trazem `data.tags` como **objeto** com `enrollment_id`, em todos os tipos: 74.986
  `delivered`, 45.659 `opened`, 4.746 `delivery_delayed`, 3.904 `clicked`, 1.973 `bounced`, 2 `complained`, mais
  76.378 `sent` e 28 `suppressed`. Não houve nenhum `email.failed` na história. Em nenhum mês houve evento casado com o
  `email_outbox` sem a marca, então um evento do motor sem a tag não existe hoje.
- **Os números da ficha batem.** Refiz os principais:
  - **317 adiantados**: 76 em agosto e 241 em setembro. São 218 em até 1 s, 242 em até 2,5 s, 248 em até 5 s e 69 com
    mais de 5 s. O máximo foi 68,13 s em agosto e 4,45 s em setembro. Entre eles há 286 entregas, 29 aberturas e 2 bounces.
  - **0 desde 01/10.**
  - **954 `not_found` sem a marca nos últimos 30 dias.** A ficha diz 943, e a diferença vem da janela, que andou. São 931
    sem tags e 23 com tags de outro sistema, e **0 com a marca**.
  - **56 com a marca e sem e-mail**: 14 em julho, 30 em agosto e 12 em setembro.
- **Depois de publicar, tudo calmo.** Medi de 19:03:30 a 19:40:
  - 22 chamadas, todas 200, p50 1.198 ms e máximo 2.214 ms. Nas horas de pouco tráfego de hoje (08h, 11h), a v30 já
    tinha p50 de ~1,05 s, então o p50 maior não é efeito da v31.
  - 0 linhas `passo=` nos `function_logs`. Os registros dessa função chegam lá, porque aparecem os `booted`/`shutdown`.
  - 12 eventos dos sete tipos desde 19:03:40, todos com o e-mail, o reflexo e a linha no `ob_activities`.
  - `ob_resend_webhook_parado(now(), false)` devolve 0 linhas.
  - O cron 38 deu `succeeded` às 19:00, 19:15 e 19:30.
  - Nenhuma linha com `origem='resend_webhook_reclamacao'`.
- **Harness refeito: 39/39.** Rodei o deno 2.9.6 via `npx`. O `deno check --no-config` dos dois arquivos deu código 0, e
  o placar foi `PLACAR harness resend-webhook v32: 39/39`. Meus 5 mutantes deram 4 mortos e 1 vivo (MI1).

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = espelho | `get_edge_function` → JSON do transcript → md5 + comparação de bytes | v32 `da27bd4d…` = espelho, 18.789 B, `verify_jwt=false` |
| A marca por tipo | `outbound_events.payload->'data'->'tags'` × `email_outbox`, por `raw_event_type` | 100% objeto com `enrollment_id` em todos os tipos |
| Adiantados (317/241/0) | `sent_at − created_at` por mês, sete tipos | refeito; igual à ficha |
| `not_found` com e sem marca | anti-join `email_outbox`, excluindo `warmup_log` | 954/0 (30 d); 56 com a marca (jul–set) |
| Os 56 com a marca | tag `enrollment_id` × `ob_enrollments`; `email.sent` do mesmo `email_id` | **0 de 56 com matrícula existente**; 56 de 56 com `email.sent` (M2) |
| Reenvio do Svix já acontece? | `ob_activities` duplicado por `external_id` + tipo, 30 d | 0 duplicados |
| `ob_suppression` | constraints, índices, grants, RLS, políticas, gatilhos, `rolbypassrls` | ver OB4 da ficha: confere; `service_role` com BYPASSRLS; sem gatilho |
| Quem lê a supressão | `pg_proc.prosrc` com `ob_suppression`/`origem`/`complaint`/`unsubscribed` | M1; OB3 |
| OB5 | `statements[1]` × arquivo; `has_function_privilege`; `edge_logs` de 10/11 21:00 a 12/11 21:00 | `26971652…` = arquivo; anon/authenticated `f`; 1.655 + 1.191 + 17 chamadas, todas 200 e do runtime de edge |
| Feed depois do revoke | `outbound_events` por provedor, antes e depois de 19:08:41 | resend 17, unipile 3 depois; nenhum buraco |
| Outros chamadores | `prosrc ilike '%ingest_outbound_event%'` | só `li_webhook_raw_ingest` (definer, dono `postgres`) e as funções do vigia (só leem) |
| K11.2 | a linha `k11_2_reparo` (md5 truncado `bc1b8d5f`), o lead, as matrículas, os envios | ver *K11.2* abaixo |
| PII | `function_logs` com `@` desde 14:20; `detalhe` das supressões; ficha/runbook | 0 linhas com `@`; `detalhe` sem endereço; docs sem endereço |
| Corpos vivos | `md5(prosrc)` | `ingest_outbound_event` `5db1047a…`, `ob_stop_on_complaint` `8c582b34…`, `ob_stop_on_bounce` `6b00e70f…` intocados |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `fase2/resend-webhook.index.ts` (v32, `da27bd4d…` = publicado) | ✅ OK | OB1, OB2 |
| `fase2/resend-webhook.harness.ts` (`24c88cc0…`) | ⚠️ Problemas | MI1 |
| `fase2/resend-webhook.harness.saida.txt` (`0be9e454…`) | ✅ OK | MI2 (mutantes sem script no repo) |
| `motor/alertas_12_ob5_revoke_ingest.sql` (`26971652…` = `statements[1]`) | ✅ OK | MI3 |
| `motor/alertas_12_ob5_rollback.sql` (`a1f6718f…`) | ✅ OK | 0 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ⚠️ Problemas | M1, M2, M3, MI3, MI4 |
| `CLAUDE.md`, `INDEX.md`, contrato item 13 | ⚠️ Problemas | M2 ("a send the engine never recorded"), MI3 |
| `motor/tasks/prd-alertas-acionaveis/12_task.md` | ⚠️ Problemas | M1, M2, M3 |
| `motor/tasks/prd-alertas-acionaveis/11_task.md`, `tasks.md` | ⚠️ Problemas | MI4 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum. A espera só dispara com a marca, sem erro e sem linha. Ela soma no máximo 5 s, e a resposta segue 200 em todos os
caminhos. No banco, todos os eventos do motor trazem a marca, e nenhum `not_found` dos últimos 30 dias a traz. O caminho
normal (achado na 1ª) é o da v30. O `upsert` grava só o que o `unique (type, value)` deixa e não altera linhas antigas.
Nenhuma linha de log nem documento traz endereço.

### 🟡 Problemas Maiores

**M1 — O OB4 só fecha parte do furo. A ficha diz que "a supressão basta para que o motor e as cargas não o prospectem de
novo", e isso é falso para dois caminhos.** Com a matrícula ativa, o `ob_stop_on_complaint` faz três coisas: para a
matrícula, marca `ob_leads.unsubscribed` e grava a supressão. A v32, no caso do furo (matrícula encerrada), faz só a
última. Conferi quem lê o quê:

- **`ob_load_campaign`** pula o lead só por `do_not_contact OR hard_bounced OR unsubscribed` e **não lê `ob_suppression`**.
  Quem reclamou depois do fim da cadência ainda é matriculado numa campanha nova.
- **`ob_tick`** bloqueia o toque de **e-mail** por `r_lead.unsubscribed OR ob_is_suppressed(email,'email')`, e esse é o
  efeito desejado. Os passos de **LinkedIn** checam só `ob_is_suppressed(v_li_url,'linkedin_url')`. Numa campanha
  multicanal nova, quem reclamou do nosso e-mail ainda recebe convite e mensagem no LinkedIn.
- O `ob_lead_opt_out` (usado pelo `ob_cx_*` e pelo `ob_eng_load_targets`) e o `ob_cx_carga_vetos` leem
  `reason in ('unsubscribe','complaint','manual')`. Aí a supressão nova já protege (OB3).

O impacto real é zero: houve só 2 reclamações na história, as duas pelo caminho ativo. O furo continua, mas menor.
Correção:

1. Na ficha, no runbook e no `CLAUDE.md`, trocar a frase por: "a supressão bloqueia o e-mail no `ob_tick` e as cargas do
   `ob_cx_*`/engajamento, mas não o `ob_load_campaign` nem os toques de LinkedIn".
2. Levar à Karime a K12.2 (abaixo).

**M2 — O `achado=nao` aponta para a causa errada em 100% do histórico.** A ficha, o runbook e o `CLAUDE.md` descrevem o
`achado=nao` como "e-mail com a marca do motor que o motor não registrou (ou registrou mais de 5 s depois)". O runbook
manda "conferir o `email_outbox` desse `email_id` e reenviar o evento pelo painel do Resend depois que o e-mail existir".
Conferi os 56 casos que a ficha usa como exemplo: **nenhum tem a matrícula da tag em `ob_enrollments`**, e os 56 têm o
`email.sent` do mesmo `email_id`. São e-mails que o motor enviou e registrou, de matrículas apagadas depois (19
entregas, 36 aberturas e 1 clique de 19 e-mails, de 03/07 a 15/09). Esse e-mail nunca vai "existir", e o reenvio pelo
painel não resolve nada. É a lição do `CLAUDE.md`: um fallback silencioso que vira diagnóstico errado. Há também um
efeito de custo: apagar uma campanha grande faz cada abertura ou clique tardio desses e-mails esperar 5 s e deixar um
`warn`, por semanas.

Correção (só docs):

- Pôr no runbook o terceiro caso, **matrícula ou e-mail apagado**, como o mais provável, com a consulta que distingue os
  casos sem endereço: `exists (select 1 from ob_enrollments where id::text = payload->'data'->'tags'->>'enrollment_id')`.
- Dizer que um `achado=nao` **com** o (C) aberto é a corrida, porque o (C) só conta e-mails que existem no
  `email_outbox`. Um `achado=nao` **sem** (C) é, quase sempre, matrícula apagada.
- No `CLAUDE.md`, trocar "or a send the engine never recorded" por "or an e-mail whose enrollment was deleted".

**M3 — O rollback da edge não tem para onde voltar.** O runbook diz: "republicar a v30 (o espelho na revisão anterior à
12.0, md5 `b2898c8c…`)". Essa revisão não existe:

- A 11.0 e a 12.0 estão na mesma worktree, sem commit.
- `HEAD:fase2/resend-webhook.index.ts` é a v29 (`5b01b891…`), e o repositório principal também.
- A v30 só existe no scratchpad desta sessão (`resend-webhook.v30.ts`, `edge11/novo/index.ts`), que é apagado.

Se as duas tarefas entrarem num commit só, a v30 nunca existirá no git, e o rollback deixa de ser executável.

Correção (do executor): fazer o commit da 11.0 antes da 12.0, com o espelho na v30, e citar o hash no runbook
(`git show <hash>:v2/implementacoes/fase2/resend-webhook.index.ts`, md5 `b2898c8c…`). Se não der, salvar a v30 em arquivo
ao lado do espelho. O mesmo vale para o "republicar a v29" da 11.0, que hoje está em `origin/main`, então esse está ok.

### 🟢 Problemas Menores

**MI1 — A ligação do OB4 no handler é provada por ordem de texto, e um mutante que desliga o OB4 sobrevive.** A asserção
`handler: dentro do if (isComplaint)…` usa `indexOf` de três trechos e compara a ordem deles. Escrevi um mutante que põe
`if (eSc)` entre o `logErro("ob_stop_on_complaint", …)` e o `await suprimirReclamacao(` (a supressão só rodaria quando o
stop desse erro, o que mata o OB4). Ele dá **39/39, vivo**. Os outros quatro morreram:

- sem `.select("id")`: 38/39;
- `insert` puro no lugar do `upsert`: 38/39;
- marca aceitando qualquer objeto com chaves: 37/39;
- sem `toLowerCase`: 35/39.

Correção: conferir o bloco exato (o trecho do `logErro` do stop até o `await suprimirReclamacao(`, com só o comentário no
meio), como já se faz com a chamada da espera.

**MI2 — Os scripts de prova estão fora do repositório.** O `mutantes12.py` e o `confere_publicado.py` estão no
scratchpad. A saída salva traz o resultado dos 12 mutantes, mas não dá para refazê-los (é o mesmo caso do MI3 da 11.0).
Salvar os dois ao lado do harness, ou marcar a seção como medição avulsa.

**MI3 — O OB5 não está no runbook nem no `CLAUDE.md`, e a revogação desfaz-se sozinha se a função for recriada.** A
seção do `resend_webhook_parado` descreve o `ingest_outbound_event` sem dizer que, desde 12/11 19:08:41, só
`postgres`/`service_role` o executam, nem qual é o rollback. O `pg_default_acl` de `public` concede `EXECUTE` a `anon`
e `authenticated` em toda função nova. Um `create or replace` mantém a ACL, mas um `drop` + `create` reabre o furo sem
aviso. Registrar as duas coisas no runbook, perto do feed, e uma linha no `CLAUDE.md` (*Secrets/ingest*).

Detalhe do cabeçalho da migração: ele lista o `unipile-push` como chamador. Depois de 19:08 as 17 chamadas ao `rpc`
foram as 17 do Resend, e os 3 eventos da Unipile entraram pelo gatilho. Não apurei se o `unipile-push` chama a função.
Não muda nada.

**MI4 — Números e frases que ficaram velhos:**

- Runbook, calibração do (C): "um definitivo, 29/09, com 1 envio depois". Foram **3** envios depois (26/10, 02/11,
  05/11), como a própria K11.2 registra.
- K12.1: "11 deles fora do `ob_suppression`". Hoje são **10**, porque o reparo da K11.2 suprimiu um dos 17.
- `11_task.md`, *Ajustes do review*: "Decisões da Karime — … nenhuma implementada". Isso contradiz o status do topo e a
  seção de pendências.

### 🔵 Observações

**OB1 — Corrida de status entre eventos que esperam juntos.** O `update` do status é de leitura e escrita: o RANK é
calculado sobre o `outbox` lido. Imagine dois eventos do mesmo e-mail adiantados, por exemplo `delivered` e `opened` de
pré-busca. Os dois esperam e acordam perto um do outro, e o `delivered` pode gravar por último e rebaixar `opened` para
`delivered`. Isso é anterior à v31, que só torna o encontro mais provável. Desde 01/10 não houve nenhum adiantado, então
não vale mexer.

**OB2 — O pior caso de ~9,5 s supõe banco normal.** Com o banco lento, mas sem erro, os 4 `select`s podem somar mais. O
57014 encerra a espera (harness), mas uma lentidão sem timeout não. Fora de uma degradação, a folga até ~15 s é grande.
Não medi o prazo do Svix. Em 30 dias, houve 0 `ob_activities` duplicados, ou seja, nenhum reenvio por timeout hoje.

**OB3 — A supressão nova também vale como opt-out do LinkedIn no `ob_cx_*` e no engajamento.** O `ob_lead_opt_out` e o
`ob_cx_carga_vetos` leem `reason='complaint'`. Isso é coerente com o caminho ativo, que também descadastra, e é o
desejado. Nenhuma função lê `origem` de um jeito que essa linha pegue: o `ob_desfazer_supressao_dominio` só apaga
`dominio_morto`, e a higiene só lê `origem` de `type='domain'`. O aviso `spam_complaint:` da higiene é por `event_id` do
`email_events` e não depende de quem gravou a supressão.

**OB4 — O PostgREST real não foi exercitado, mas o esquema confere.** `unique (type, value)` existe
(`ob_suppression_type_value_key`, alvo do `onConflict`). O `reason_check` aceita `complaint`, o `type_check` aceita
`email`, `origem`/`detalhe` existem sem `check`, e não há gatilho. O `service_role` tem `INSERT`/`SELECT` e
`rolbypassrls=true`. `resolution=ignore-duplicates` com `return=representation` é `on conflict do nothing returning`, que
devolve só as inseridas: é o comportamento documentado, e o pior erro possível é uma linha de log a mais. Fora do escopo:
`anon`/`authenticated` têm `INSERT/UPDATE/DELETE` na tabela, barrados só pelo RLS (a única política é de leitura para
`authenticated`).

**OB5 — Fora do escopo: o endereço do bounce transitório de 08/09 (md5 `fca48e80`) deu bounce nos 5 envios seguintes e
não está suprimido.** As matrículas estão `completed`. É regra de higiene ou K4, não desta tarefa.

**OB6 — Publicação e protocolo: ok.** Os horários ficaram fora de :00/:15/:30/:45 ± 2, de minuto terminado em 0 e de
12:00–12:10:

- v31 às 19:03:40;
- migração OB5 às 19:08:41;
- v32 às 19:21:54.

A ficha não escreveu no banco. As escritas de produção (o revoke e o reparo da K11.2) são do orquestrador e estão
registradas.

## K11.2 — a decisão e o reparo

Conferido no banco, sem endereço:

- Há uma linha `ob_suppression` (`type='email'`, `reason='bounce'`, `origem='k11_2_reparo'`, 18:49:21 UTC), com o valor
  em minúsculas e sem espaço. O `detalhe` tem `bounce`, `motivo`, `tarefa`, `evento_em` e `decidido_em`, sem `@` e sem
  nome. O `ob_is_suppressed(endereço,'email')` dá `true`.
- O lead único com esse endereço está com `hard_bounced=true` e `unsubscribed=false`. Com isso, o `ob_load_campaign` o
  pula, e o `ob_tick` bloqueia o e-mail.
- As duas matrículas estão `completed`, em campanhas `active`, e nada vai sair.
- Histórico: 5 `bounced_soft` (03/09 → 23/09), o envio de 29/09 com o Permanent/General que nunca refletiu (`sent`), e
  depois 3 envios (26/10, 02/11, 05/11), que o Resend bloqueou.

**Seguro e bem registrado** (`11_task.md`, *K11.2*, e `tasks.md`). Não reaplicar as 247 entregas é razoável: são
estatística, as matrículas estão encerradas e o reenvio pelo painel geraria `ob_activities` atrasados sem efeito. O
transitório de 08/09 de fato não pede ação desta tarefa (OB5). O reparo não marcou `ob_activities` nem mudou matrícula,
e está certo assim. Não verifiquei o canal da escrita: DML não aparece no `postgres_logs`.

## OB5 — o revoke

- `statements[1]` md5 `26971652…` = arquivo (877 bytes, sem CR).
- ACL `{postgres=X/postgres,service_role=X/postgres}`; `has_function_privilege` dá anon `f`, authenticated `f` e
  service_role `t`.
- Corpo `5db1047a…` intocado.

**Nada legítimo quebrou.** Todas as chamadas a `rpc/ingest_outbound_event` foram 200, do runtime de edge (`Deno/2.1.4
… SupabaseEdgeRuntime`):

- 1.655 de 10/11 21:00 a 11/11 21:00;
- 1.191 de 11/11 21:00 a 19:06 de 12/11;
- 17 depois do revoke, até 19:34.

Não houve nenhum 401/403 depois de 19:08:41. O `outbound_events` continuou entrando: 17 do Resend e 3 da Unipile. O
único outro chamador é o gatilho `li_webhook_raw_ingest` (definer, dono `postgres`), que não depende do grant.

**Não verificado:** chamadores anteriores a 10/11 21:00, porque o `query_logs` cobre só 24 h por janela e consultei
duas.

## ✅ Destaques Positivos

- **A espera é mínima e bem guardada.** Ela só ocorre com a marca, sem erro e sem linha, e o erro encerra sem insistir.
  O `email.sent` sai antes. O `setTimeout` não gasta CPU. O desenho veio da medição: a marca foi checada contra 100% do
  histórico, e o corte de 5 s, contra a distribuição real de ago/set.
- **O harness roda os bytes do espelho.** Ele recorta o trecho de `natureza` a `j` e o importa, com relógio falso, o que
  dá um `espera_ms` exato. Refeito aqui: 39/39.
- **O OB4 não mexe na função viva.** O `ob_stop_on_complaint` continua igual e é chamado antes. A supressão da edge entra
  só no buraco, com `origem` própria, e o log diz quando foi ela que gravou.
- **O OB5 foi medido antes e depois**, com o rollback ensaiado numa transação desfeita.
- **PII**: o `detalhe` leva svix-id e `email_id` (pseudônimos), as linhas de log só levam IDs, e os docs não têm endereço.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do repo (espelho = publicado, snapshots honestos, pt-BR, sem endereço) | ✅ (M3: rollback sem revisão) |
| TypeScript/Deno (`{data, error}` conferido, `deno check` 0) | ✅ |
| REST/HTTP (200 sempre; espera dentro do prazo do Svix) | ✅ (OB2) |
| Logging (`passo=`, natureza, IDs; sem PII) | ✅ |
| Diagnóstico dos logs novos | ⚠️ M2 |
| Regra de negócio (OB4: quem reclamou não é prospectado de novo) | ⚠️ M1 |
| Postgres/segurança (OB5 revoke, grants, RLS) | ✅ (MI3: default privileges) |
| LGPD | ✅ |
| Testes (harness 39/39 refeito; mutantes 12/12 do executor + 4/5 meus) | ⚠️ MI1, MI2 |
| Docs | ⚠️ M1, M2, M3, MI3, MI4 |

## Decisões da Karime (separadas do que o executor corrige sozinho)

- **K12.2 (nova, do M1) — fechar o OB4 por inteiro?** Hoje a reclamação de quem já terminou a cadência bloqueia o e-mail,
  mas não impede uma campanha nova de matricular a pessoa nem de mandar LinkedIn para ela. Há duas saídas:
  - (a) a edge também marca `ob_leads.unsubscribed=true` no lead do e-mail, como o `ob_stop_on_complaint` já faz no caso
    ativo. Mexe só na edge, mas muda o estado do lead.
  - (b) o `ob_load_campaign` passa a ler `ob_lead_opt_out`/`ob_is_suppressed`. É função viva, que só se propõe.

  Recomendo **(a)**: é o mesmo efeito do caminho que já existe, e o volume é quase nulo. Também dá para deixar como
  está, porque nunca houve caso.
- **K12.1** (já na ficha, `email.suppressed` ignorado): continua de pé. Atualizar para 10 endereços fora da supressão
  (MI4).
- Só para informar: a K11.2 foi aplicada e conferida (seção acima).

## O que o executor corrige sozinho

- **M1:** corrigir a frase "a supressão basta…" na ficha, no runbook e no `CLAUDE.md`.
- **M2:** incluir no runbook o caso "matrícula apagada" (o de todo o histórico) e a consulta que o distingue; ajustar o
  `CLAUDE.md` e o contrato.
- **M3:** fazer o commit da 11.0 antes da 12.0 e citar o hash no rollback, ou salvar a v30 em arquivo.
- **MI1:** a asserção do bloco exato no handler.
- **MI2:** salvar o `mutantes12.py` e o `confere_publicado.py` no repo, ou marcá-los como avulsos.
- **MI3:** o OB5 e a regra "ao recriar, reaplicar o revoke" no runbook e no `CLAUDE.md`.
- **MI4:** os três números ou frases velhos.

## Recomendações

1. M3 antes do commit, porque decide se o rollback existe.
2. M1 e M2 nos docs antes de fechar, e K12.2 para a Karime junto da observação até 20/11.
3. MI1–MI4 junto.
4. Na observação até 20/11, para cada `achado=nao`, rodar a consulta da matrícula do M2 antes de suspeitar do motor.

## Veredito

**APROVADO COM OBSERVAÇÕES (aprovar com ajustes).** A v32 publicada é o espelho, byte a byte. A espera só atinge eventos
do motor, todos marcados, e nenhum `not_found` de hoje. Os números da medição batem, o harness passa, o revoke não cortou
ninguém e o reparo da K11.2 é seguro. Não precisa sair do ar. Os ajustes são de documentação e de processo:

- M1: o alcance real do OB4;
- M2: o diagnóstico do `achado=nao`;
- M3: o rollback que precisa de uma revisão no git.

Fica uma decisão nova para a Karime (K12.2).

**Não verifiquei:**

- a v31 por bytes (já não está no ar; me baseei no relato do executor);
- o prazo real de entrega do Svix (~15 s);
- o comportamento do PostgREST de verdade no `upsert … ignoreDuplicates` (OB4; não há reclamação real desde agosto, e o
  review não escreve no banco);
- os 12 mutantes do executor (script fora do repo, MI2), embora tenha rodado 5 meus;
- os chamadores do `ingest_outbound_event` antes de 10/11 21:00;
- o canal da escrita da K11.2 (DML não é registrado);
- os números de 3 dias da marca (4.179/427/17): conferi a marca sobre todo o histórico, o que é mais forte.
