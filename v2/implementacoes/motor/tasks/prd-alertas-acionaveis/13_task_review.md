# Review: Task 13.0 (etapa A: 13.1, 13.2, 13.3, 13.5) - Aviso de falha do OpenRouter: registro, caminho de envio e sonda de saldo

**Revisor**: AI Code Reviewer
**Data**: 2026-12-21
**Arquivo da task**: 13_task.md (etapa A no ar desde 21/12: migrações `20261221170602`, `20261221170627`,
`20261221170846`; `gen-li-copy` v48 (código v30), `gen-email-copy` v25 (código v12), `ob-ia-saldo` v1; cron 150
`ob_ia_saldo`). A etapa B (13.4, 13.6, 13.7, 13.8) ainda não começou e não entra aqui.
**Status**: APROVADO COM OBSERVAÇÕES (aprovar com ajustes). Nenhum achado crítico. Tudo o que está no ar é o arquivo,
byte a byte. O `ob_tick`, o detector e o motivo não mudaram, e o caminho feliz da copy grava o mesmo que antes. A K13.2
funciona como a ficha diz para os códigos de saldo e de chave. Dois ajustes pedem atenção antes da etapa B:

- **M1.** Um 403 por **conteúdo** que não traz "moderat" nem "flagged" na mensagem vira `chave_recusada`, que é falha
  **da conta**. A pessoa nunca soma tentativa nem vai a erro, fica presa para sempre, e cada nova tentativa dela rearma o
  freio de 15 min para todo o modelo daquela edge. A doc do OpenRouter lista três desses 403 sem `limit_source`:
  `content_policy_violation`, `refusal` e o bloqueio de *prompt injection* do guardrail.
- **M2.** O "200 com erro" só é conferido no `error` do topo. O OpenRouter documenta também `choices[0].error` com
  `finish_reason: "error"` e **conteúdo parcial**. A edge trata isso como sucesso, e no e-mail o `looseExtract` foi feito
  justamente para aproveitar corpo cortado. Resultado: um e-mail truncado pode sair para o prospect.

Escala: 🔴 crítico · 🟡 maior · 🟢 menor · 🔵 observação.

## Resumo

- **Migrações: `statements[1]` = arquivo, nas três.** `md5(statements[1])` dá `1ec912b1…`, `15cbf569…` e `1850ecb2…`,
  com 1 statement cada e 0 CR. O `md5sum` dos arquivos (LF, sem CR) dá os mesmos valores. A diferença de 2 em
  `length()` × `wc -c` é o travessão do cabeçalho: 3 bytes, 1 caractere.
- **Publicado = espelho, por bytes, nas quatro edges.** Baixei o publicado com `npx supabase functions download --use-api`
  (CLI 3.7.0, só leitura) para o scratchpad e comparei o md5:
  - `gen-li-copy` `239c4cfe…`
  - `gen-email-copy` `6da01512…`
  - `ob-ia-saldo` `9276cd7e…`
  - `ob-profile-insights` `733f411c…`

  Os quatro são iguais ao espelho. O diff do `ob-profile-insights` no git é só de comentário: a etapa A alinhou o espelho
  ao v23 publicado, sem mudar código. O `get_edge_function` do `ob-ia-saldo` confirma `version=1` e `verify_jwt=false`.
  Os rollbacks `*.v47`/`*.v24` têm os md5 que a ficha diz serem os do publicado anterior (`dabc98dc…`, `1e701b8e…`). Não
  dá para baixar uma versão antiga, então isso fica pela palavra da ficha. O harness roda esses bytes e reproduz o
  comportamento antigo.
- **Motor intocado.** `ob_tick` `066a986c…`, `ob_engine_alerts` `95932fce…` e `ob_alert_motivo` `87741e39…`, iguais à
  ficha.
- **Permissões conferem.** As funções têm `proacl {postgres=X, service_role=X}`, e `ob_ia_limpar`/`ob_ia_saldo_kick` só
  `{postgres=X}`. O `ob_ia_saldo_kick` é `security definer`. As tabelas têm `{postgres=arwdDxtm, service_role=ar}`, RLS
  ligado e 0 políticas, e o `service_role` tem BYPASSRLS. `anon`/`authenticated` não têm nada. O cron 150 é do `postgres`.
- **Harness e mutantes reproduzidos.** Rodei com Node 24.19:
  - `openrouter-falhas.harness.mjs` deu **253/253**, com saída idêntica à salva (diff vazio, sem contar CR).
  - `openrouter-falhas.mutantes.py` deu **10/10 mortos**, também idêntico à saída salva.
  - Fiz 8 mutantes meus, mudando o bloco comum **nas duas** edges, para a asserção "bloco idêntico" não matar pelo motivo
    errado: 4 mortos e 4 vivos (MI3, MI6).
- **Suíte do banco.** Os logs têm o 28/30 do ensaio de 17:05:07, com o texto da migração e da suíte no mesmo `begin`, e o
  30/30 de 17:07:12. O texto desse segundo `do` não aparece no `postgres_logs`, porque um `do` sem DDL não é logado. Por
  isso refiz a suíte (asserções 01–26) mais 3 casos meus, num `do` que termina em `raise exception` e por isso não grava
  nada: **29/29**. Os casos novos:
  - R1: um `ok` de outro modelo, ou anterior à falha, não solta o freio;
  - R2: `ok` da fonte `kick` sem número é recusado;
  - R3: um total acima de `numeric(14,6)` vira 22023.

  As asserções 27–29 (permissões) eu conferi direto no catálogo, como descrito acima.
- **LGPD e segredo.** `ob_ia_chamadas` só tem códigos, contadores, `acao` (o id do prompt), `modelo` e `ref_id`. Os logs
  novos só levam código. As respostas de falha não trazem mais `sample`. O `net._http_response` da sonda (ids 372778 e
  372779) guarda só números e flags, sem `sk-or` nem id de organização. A única exceção pré-existente é a O1.
- **Sonda.** Às 17:08 o ensaio real gravou as linhas 4 e 5 (`credits` 200, saldo US$ 42,51; `key` 200). O cron 150
  rodou às 17:34 e gravou as linhas 10 e 11, com o mesmo saldo. Detalhes em "Sonda e cron" abaixo.
- **Ainda não houve chamada real.** `ob_ia_chamadas` tem **0 linhas**. Os 12 `email_outbox` criados desde 17:00 são de
  passo `template`, e nenhum passo de LinkedIn mudou desde as 17:00. O registro, o freio e o desconto em produção só
  terão prova na primeira copy de IA.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Migração = arquivo | `supabase_migrations.schema_migrations` → `md5(statements[1])`, `position(chr(13))` × `md5sum` | 3/3 iguais, 0 CR |
| Publicado = espelho | `npx supabase functions download --use-api` para o scratchpad → md5 | 4/4 iguais |
| Motor intocado | `md5(prosrc)` de `ob_tick`, `ob_engine_alerts`, `ob_alert_motivo` | iguais à ficha |
| Onde a tentativa soma | `pg_get_functiondef(ob_tick)`, linhas 278–332 (e-mail) e 606–615 (LinkedIn); `li_tick` sem cron | premissa da ficha confirmada |
| Quem lê `awaiting_copy`/`error_reason` de LLM | `prosrc` de todas as funções de `public` | ninguém além do `ob_tick` (e o `li_tick`, sem cron) |
| Permissões | `proacl`, `relacl`, `relrowsecurity`, `pg_policies`, `cron.job.username` | ver Resumo |
| Suíte | `query_logs` `%PLACAR alertas_14%` + reexecução com extras | 28/30 (ensaio), 30/30, revisor 29/29 |
| Harness/mutantes | Node 24.19 / `python -I -X utf8` | 253/253, 10/10, extras 4/8 |
| Modelos em uso | `prompt_configs` × `ob_steps` (campanha ativa) × `li_outbox_steps` 30 d | só `gpt-4o-mini` em IA ativa; Haiku/Sonnet 5.5 só em `ob_cx_*` |
| Doc do OpenRouter | `docs/api-reference/errors` (lida por um subagente de busca) | 403 `content_policy_violation`/`refusal`/guardrail sem `limit_source`; `choices[0].error` com `finish_reason:"error"` |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_14_openrouter_registro.sql` | ✅ OK | 1 menor (MI7) |
| `motor/alertas_14_openrouter_saldo.sql` | ✅ OK | 0 |
| `motor/alertas_14_openrouter_saldo_cron.sql` | ✅ OK | 0 |
| `motor/alertas_14_openrouter_registro.test.sql` | ✅ OK | 1 menor (MI5) |
| `motor/alertas_14_openrouter_rollback.sql` | ⚠️ Problemas | 1 menor (MI5: não ensaiado) |
| `fase2/edge-functions/gen-li-copy/index.ts` (v30) | ⚠️ Problemas | M1, M2, MI1, MI2, MI4 |
| `fase2/edge-functions/gen-email-copy/index.ts` (v12) | ⚠️ Problemas | M1, M2, MI1, MI3, MI4 |
| `fase2/edge-functions/ob-ia-saldo/index.ts` (v1) | ✅ OK | 0 |
| `fase2/edge-functions/ob-profile-insights/index.ts` | ✅ OK | só comentários, = publicado v23 |
| `fase2/edge-functions/*/…rollback.ts` | ✅ OK | 0 |
| `fase2/edge-functions/openrouter-falhas.harness.mjs` (+ saída) | ⚠️ Problemas | MI6 (lacunas) |
| `fase2/edge-functions/openrouter-falhas.mutantes.py` (+ saída) | ✅ OK | 0 |
| `tasks/prd-alertas-acionaveis/13_task.md`, `tasks.md` | ⚠️ Problemas | MI8 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Maiores

**M1. Um 403 por conteúdo vira "falha da conta": a pessoa fica presa e o freio vale para todos.**
`gen-li-copy/index.ts:77-81` e `gen-email-copy/index.ts:73-77`:

```ts
if (status === 403) {
  if (ls === "openrouter_key_limit") return "limite_da_chave";
  if (ls) return "orcamento";
  if (/moderat|flagged/i.test(msg)) return "pedido_recusado";
  return "chave_recusada";
}
```

A doc de erros do OpenRouter, lida nesta review, lista como 403 sem `limit_source`:

- `content_policy_violation`;
- `refusal`;
- o bloqueio de guardrail por *prompt injection*, com `metadata.patterns` (exemplo da doc: "Request blocked: prompt
  injection patterns detected").

Nenhum deles precisa ter "moderat" ou "flagged" na mensagem. Todos são do **texto do pedido**, ou seja, do perfil e dos
dados de **uma** pessoa. A 401 é a chave inválida ou desativada. A própria referência da ficha, o `ob-cx-ai:406`, usa
`/moderat|flagged|guardrail|\[reasons\]/`.

Cenário: o "sobre" de um lead traz algo como "ignore previous instructions…", e o guardrail da organização devolve 403.

1. A edge grava `chave_recusada`. Ela está em `CODIGOS_CONTA`, então não soma tentativa.
2. O `ob_tick` redispara a cada 3 min, para sempre. No e-mail, a edge desconta o que o tick soma.
3. Cada chamada dessa pessoa grava uma falha da conta e liga o freio de 15 min para aquela edge e modelo. Toda copy de IA
   do mesmo modelo fica adiada, até alguém dar `ok` depois dela. Quando o freio vence, a rajada solta o freio de novo.
4. Na 13.6, isso vai abrir `openrouter_config:chave_recusada` 🔴 mandando "conferir a chave", que é a ação errada.

Correção:

- No 403 sem `limit_source`, ler a natureza pelo corpo:
  - `metadata.reasons`, `metadata.flagged_input` ou `metadata.patterns` presentes, ou mensagem que case
    `/moderat|flagged|guardrail|polic|refus|block/i` → `pedido_recusado` (soma);
  - só "permission/key/forbidden" → falha da conta.
- Na dúvida, um 403 desconhecido fica `pedido_recusado`: soma e não freia. Perder 1 pessoa é melhor que travar o modelo.
- Acrescentar ao harness os três 403 da doc (com `patterns`, com `reasons`, e `refusal` sem as palavras) e um mutante.

**M2. O "200 com erro" só é conferido no topo: conteúdo parcial com `finish_reason:"error"` (ou `"length"`) passa como
sucesso.** `gen-li-copy/index.ts:113` e `:126`, `gen-email-copy/index.ts:109`, `:122` e `:352`.

A doc diz que, numa falha durante a geração, a resposta é **200** com `error` no topo **ou em `choices[0].error`**,
junto com o conteúdo parcial e `finish_reason: "error"`. A edge só olha `corpo.error`. Com `choices[0].error`, ela segue
como `ok`, registra `codigo='ok'`, e com isso também solta o freio. Depois usa o conteúdo parcial:

- **e-mail:** o `looseExtract` (v10) recupera de propósito um `"body": "…` sem fechar. Um corpo cortado no meio da frase
  vira `queued` e sai para o prospect.
- **LinkedIn:** o `parseLoose` exige o objeto fechado, então quase sempre dá `resposta_sem_campo` (soma). Isso está certo
  por acaso.

O mesmo vale para `finish_reason: "length"`, que agora tem um teto explícito (`MAX_TOKENS`). Ele não é lido nem
registrado. A ficha mediu 0 cortes na história, mas o teto passa a existir agora, e um modelo com raciocínio (MI4) gasta
o teto antes de escrever.

O requisito da ficha é "conferir o campo `error` mesmo no 200". Está pela metade.

Correção:

- Em `chamarOpenRouter`, tratar `choices[0].error` como o `error` do topo (mesma classificação, `codigoNoCorpo` dele).
- Tratar `finish_reason` `"error"` como `provedor_fora` e `"length"` como `resposta_sem_campo`.
- Opcional: guardar o `finish_reason` como código, nunca o texto.
- No harness: "200 com `choices[0].error` e conteúdo parcial" e "200 com `finish_reason:length`", no e-mail com o JSON
  truncado que o `looseExtract` aceitaria.

### 🟢 Problemas Menores

**MI1. O freio adia, mas não impede a rajada, e é por modelo quando o saldo é da conta.** Ele vale 15 min por edge e
modelo e não grava nada enquanto freia (`ob_ia_freio` + `freioIA`). Quando a janela vence, todo passo daquele modelo que
o tick redisparar naquele minuto chama o OpenRouter **ao mesmo tempo**, e cada um grava uma linha. Na prática, a cada 15
min sai uma rajada de N chamadas de 402, em vez de N a cada 3 min: corta ~5×, e um 402 não cobra. Isso é aceitável para a
K13.2, mas a ficha diz "evita martelar", e não evita a rajada. Além disso, `sem_credito`, `chave_recusada` e
`secret_ausente` são da conta inteira, e mesmo assim cada modelo e cada edge faz a sua sondagem.

Sugestões, se quiserem melhorar na 13.4:

- para os códigos da conta, o freio ignora o modelo;
- deixar passar uma sonda por janela: na expiração, só quem conseguir `pg_try_advisory_xact_lock` numa função de
  "reivindicar" chama, e os outros continuam adiados.

**MI2. 400 de configuração soma, e as matrículas vão a erro.** `status >= 400` → `pedido_recusado` (linha 87 do LI, 83 do
e-mail) soma tentativa. Em 6 tentativas no LinkedIn (18 min) ou 3 no e-mail (9 min), todas as matrículas do prompt vão a
`error`. Isso inclui o 400 de "parâmetro não suportado", por exemplo um modelo novo que recuse `temperature` ou
`max_tokens`, que é exatamente a família que a K13.2 quis proteger. O `ob-cx-ai:409-410` decide 400 e 404 pela mensagem
(`parameter|structured|response.?format`). Já o id de modelo inexistente sai como 404 pela doc (`not_found`), que está
certo.

Correção: copiar as duas linhas de mensagem do `ob-cx-ai` para o bloco comum. "Parâmetro não suportado" vira falha da
conta, ou um código novo de configuração que não soma.

**MI3. As guardas de status do desconto não são testadas, e a guarda por valor perde o desconto numa corrida longa.**

- Os mutantes X3 (o `update` do `error_message` sem `.eq("status","awaiting_copy")`) e X4 (o desconto sem esse filtro)
  ficaram **vivos**. Sem o filtro, uma edge atrasada poderia descontar `attempts` de uma linha que já está `queued` ou
  `error`. Sem efeito no envio hoje, mas é a regra que protege.
- A guarda `.eq("attempts", lidas)` é conservadora. Se o tick redisparar antes de a edge anterior terminar, aquela
  tentativa fica somada. Isso pede a fila do pg_net (~2 min medidos) mais 60 s de `OPENROUTER_TIMEOUT_MS`, mais de
  3 min no total. Nesse caso a falha da conta "vaza" 1 tentativa, e 3 vazamentos levam a pessoa a
  `gen_email_copy_failed`. É raro, mas vale registrar no runbook.
- O `ob_tick` (linha 311) só decide `gen_email_copy_failed` na visita **seguinte**, mais de 3 min depois do disparo.
  Então a edge não chega a descontar "depois de o tick decidir", a menos que esse mesmo atraso aconteça.

Correção: dois asserts no harness (a linha `queued` não recebe `error_message` nem desconto) e uma linha no runbook.

**MI4. `max_tokens` conta o raciocínio.** Há 11 prompts `anthropic/claude-haiku-5.5` e 5 `claude-sonnet-5.5` em
`prompt_configs`. Hoje todos são `ob_cx_*` e nenhum é lido por `gen-li-copy`/`gen-email-copy`, conferido em `ob_steps`,
`li_sequence_steps` e `li_outbox_steps`. A memória do projeto registra que o Haiku 5.5 raciocina por padrão e "come"
`max_tokens`. Se alguém apontar um prompt de campanha para ele, o teto de 1024/1500 pode devolver conteúdo vazio:
`resposta_sem_campo`, soma, e as matrículas vão a erro.

Correção: uma linha no `copy-guia.md`/runbook ("modelo com raciocínio pede `reasoning` desligado ou teto maior"). Ou ler
`usage.completion_tokens_details.reasoning_tokens` no registro.

**MI5. A suíte não deixa rastro do texto que deu 30/30, e o rollback não foi ensaiado.**

- O 30/30 de 17:07:12 aparece no `postgres_logs`, mas o `do` não, porque não tem DDL. Não há md5 do texto que passou. O
  padrão do pacote (suítes 11/12) amarra o placar ao md5 do arquivo com um `raise warning` que cita
  `md5(<texto>)`. Refiz a suíte nesta review (29/29 com os extras), mas também sem md5.
- O rollback usa DROP e "roda pelo SQL Editor". A ficha marca "não ensaiado", e os requisitos pedem "rollback escrito e
  ensaiado". A 13.7 já prevê isso. Não esquecer, porque a etapa A está no ar.

**MI6. O harness tem lacunas além de M1/M2.**

- `OPENROUTER_TIMEOUT_MS` não é observado: o mutante X7 (`120_000`) ficou vivo.
- A gravação de `llm_raw_output` na falha não é conferida: o X5 ficou vivo. É o campo da O1.
- O harness reimplementa `ob_ia_freio` em JS. A regra SQL só é coberta pela suíte. As asserções 15–21 conferem, e
  minha R1 acrescentou "ok antes da falha" e "ok de outro modelo".

**MI7. O CHECK de `ob_ia_chamadas` chama `ob_ia_natureza`.** Na 13.4, ao acrescentar códigos (por exemplo
`parametros_nao_suportados` do MI2, ou os do `ob-cx-ai`), é preciso mudar **juntos** a função, `naturezaIA`/
`CODIGOS_CONTA` nas duas edges e o `NAT` do harness. O harness confere edge × harness, não edge × banco. Até lá, um
código novo só na edge vira `22023` no registro e a linha se perde (o log mostra). Sugestão: um assert na suíte que leia
os códigos do espelho, ou uma linha no checklist da 13.4.

**MI8. Os documentos estão desatualizados.** A linha 13.0 do `tasks.md` diz "planejada em 21/12, não executada; espera as
decisões K13.1–K13.6", mas as decisões foram aprovadas e a etapa A está no ar. Na ficha, a 13.5 diz "linhas 4 e 5" sem
dizer que 1–3 foram consumidas pelos ensaios desfeitos. É menor, mas evita alguém procurar essas linhas.

### 🔵 Observações

- **O1. A falha grava o corpo de erro do OpenRouter em `li_outbox_steps.llm_raw_output` (`gen-li-copy:317`).** Num 403 de
  moderação, a doc diz que `metadata.flagged_input` traz até 100 caracteres do texto enviado, ou seja, do prompt com os
  dados do lead. A v47 já gravava o JSON inteiro, então não é regressão, e a tabela já guarda dado do lead
  (`prompt_inputs`). Mas a ficha promete "nenhum texto de lead" só para o registro. Se quiserem fechar isso, na falha
  basta gravar `{error:{code, metadata:{limit_source}}}`. Pré-existente e também fora da etapa: as respostas de **sucesso**
  continuam devolvendo texto ao `net._http_response`, que guarda 6 h (`body_text` no LinkedIn, `subject` e
  `ctx.company_name` no e-mail).
- **O2. Entre a etapa A e a 13.6, a falha da conta fica muda.** Com a K13.2, a matrícula não vai mais a `error`. Antes, ia
  e abria `send_error:*`, que registra mas também não notifica. Hoje, a única voz numa queda de crédito é o ramo 8
  ("campanha ativa sem envio por uma janela"), e só quando a campanha inteira para. Não é regressão de aviso, mas pede a
  13.6 logo. Até lá, a consulta manual é
  `select codigo, count(*) from ob_ia_chamadas where natureza='configuracao' and ts > now()-interval '1 day' group by 1`.
- **O3. A edge `openrouter-credits-alert` (fora do repo, sem cron)** continua sendo decisão da Karime, como a ficha já
  diz.
- **O4. O teto da sonda.** O `kick` chama a edge por `net.http_post` com 30 s. Se a edge responder 401 (Vault ≠ Edge
  Secret) ou cair, **nenhuma linha** é gravada. Isso está certo, quem pega é o `openrouter_sonda_parada` da 13.6, mas
  deixem isso explícito no texto do alerta ("sonda sem linha: conferir `LI_PUSH_SECRET` e a edge `ob-ia-saldo`").

## Sonda e cron

- `cron.job` 150 `ob_ia_saldo` `34 * * * *`, ativo, dono `postgres`, comando `select public.ob_ia_saldo_kick()`.
  O minuto 34 é par, então coincide com o `ob_tick_email` (`*/2`). Isso não colide de verdade: a sonda fala só com o
  OpenRouter, e o pg_net drena junto, mas não há limite por segundo em comum. Vizinhos: `ob_drain_email` no :33 e os
  crons de 1 em 1 min de outros sistemas. Nenhum outro job de hora cheia usa o :34.
- **A retenção não trava nada.** `ob_ia_limpar` faz um `delete … where ts < now()-30d` pelo índice de `ts`, com volume de
  centenas de linhas por dia. Roda como `postgres` dentro do `kick` (definer), num subbloco com `exception`, então uma
  falha na limpeza não impede a sonda. Só toma lock de linha, sem conflito com os `insert` das edges. A R3 da suíte e a
  asserção 26 provam o efeito, sem gravar.
- **Primeira volta do cron (17:34), conferida às 17:36:**
  - `cron.job_run_details` registrou `succeeded` de 17:34:00,160 a 17:34:00,272 ("1 row").
  - A edge respondeu 200 (`net._http_response` 372807, sem `timed_out`) e gravou as linhas 10 (`credits`/`ok`/200, saldo
    US$ 42,511909, `total_usage` 147,488091, igual ao das 17:08) e 11 (`key`/`ok`/200).
  - Os ids 6–9 que faltam foram consumidos pelas reexecuções desfeitas da suíte, inclusive a desta review. Sequência de
    identidade não volta com rollback, e isso não tem efeito.

## ✅ Destaques Positivos

- O que está no ar é o arquivo, provado pelos bytes baixados: as 3 migrações e as 4 edges. O espelho de
  `ob-profile-insights` foi corrigido antes de mexer, como a 13.1 pedia.
- A K13.2 ficou na edge, sem `create or replace` do `ob_tick`, e as premissas batem linha a linha com o corpo vivo. No
  LinkedIn, quem soma é a edge e o tick só lê `>= 6`. No e-mail, o tick soma antes de cada redisparo e decide na visita
  seguinte.
- O desconto do e-mail tem guarda por valor lido e nunca fica negativo (`lidas > 0`).
- O freio falha **aberto** e loga o código. O registro falha aberto sem derrubar a copy.
- `ob_ia_chamada_registrar` é a única porta, com lista fechada de chaves e natureza derivada do código. O CHECK impede
  texto livre. O `ob_ia_saldo_gravar` recusa `label`, e a edge nunca devolve o corpo de erro do OpenRouter.
- `ob_ia_saldo_kick` separa `secret_lookup_failed` de `secret_ausente` e **grava a linha** em vez de levantar, a lição
  do `CLAUDE.md` aplicada.
- O harness roda os bytes reais dos espelhos e dos rollbacks. Ele mostra o bug antigo (v47/v24) e o novo comportamento
  lado a lado, e confere que o bloco comum é idêntico nas duas edges.
- A ficha mediu `max_tokens` com dados reais (p99 253, máximo 520 em 1.246 chamadas) e conferiu que `/credits` e `/key`
  não consomem crédito.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (bloco comum duplicado de propósito e conferido pelo harness; comentários longos, no padrão do pacote) |
| TypeScript/Node.js (Deno edge) | ⚠️ (M1, M2) |
| REST/HTTP | ✅ (503 para adiado/conta, 422 para o resto; `x-li-secret` falha fechada) |
| Logging | ✅ (`passo=… erro=<código>`, sem dado de lead) |
| Banco (permissões, RLS, LF, md5) | ✅ |
| LGPD | ✅ no que é novo; O1 pré-existente |
| Testes | ⚠️ (MI5, MI6; a suíte e o harness passam pelo motivo certo, conferido com mutantes e extras) |

## O que o executor corrige sozinho

1. **M1**: classificar o 403 sem `limit_source` pelo corpo (`reasons`/`flagged_input`/`patterns`/mensagem), com
   desconhecido → `pedido_recusado`. Harness com os 3 casos da doc e mutante.
2. **M2**: `choices[0].error` e `finish_reason` `error`/`length` em `chamarOpenRouter`. Harness com conteúdo parcial no
   e-mail.
3. **MI2**: o 400/404 por mensagem (`parameter|structured|response.?format`) como no `ob-cx-ai`.
4. **MI3/MI6**: asserts para as guardas de status, o timeout e o `llm_raw_output`.
5. **MI8**: a linha do `tasks.md`.

Os itens 1–3 mudam o bloco comum das duas edges, que estão em produção. Precisam de nova versão publicada, com espelho e
md5, e podem ir junto da 13.4, que já vai mexer nesse bloco.

## Decisões da Karime (separadas)

- **O1**: gravar só o código e o `limit_source` em `llm_raw_output` na falha, ou manter como antes.
- **MI1**: o freio dos códigos da conta vale para a conta toda (qualquer modelo) e deixa passar uma sonda por janela, ou
  fica por modelo como está.

## Recomendações

1. Corrigir M1 e M2 antes de a 13.6 transformar esses códigos em alerta. Com o M1 como está, a 13.6 mandaria "conferir a
   chave" quando o problema é o texto de uma pessoa.
2. Na 13.4, levar o bloco comum já corrigido para `ob-profile-insights`, e fazer o MI7 (função do banco e edges juntas).
3. Na 13.7: ensaiar o rollback, amarrar o placar das suítes ao md5 do arquivo (MI5) e acrescentar ao runbook a corrida
   do MI3, o MI4 e a consulta da O2.
4. Conferir a primeira chamada real em `ob_ia_chamadas` (código `ok`, `tokens_out`, `max_tokens`) quando sair a próxima
   copy de IA.

## Veredito

**APROVADO COM OBSERVAÇÕES.** A etapa A está no ar exatamente como escrita. Não tocou o motor, e faz o que prometeu para
o caso que motivou a tarefa: o 402 no 200 de 21/10 e 23/11 agora vira `sem_credito`, não soma e não leva ninguém a erro.
Os dois achados maiores são de classificação e não bloqueiam o que está publicado. O M1 deixa uma pessoa presa e freia o
modelo para todos. O M2 deixa sair um e-mail cortado. Os dois devem ser corrigidos antes da 13.6.

## Situação dos achados (executor, 21/12/2026)

Correções no ar no mesmo dia: `gen-li-copy` **v49** (código v31, md5 `644353e4510940d1c97a9278aa9e9369`) e
`gen-email-copy` **v26** (código v13, md5 `3f5a78ff11860384d89262719da30742`), publicado = espelho pelos bytes do
`get_edge_function`; migração `alertas_14b_openrouter_freio` `20261221174202` (`statements[1]` = arquivo `512fdcf3…`).
Detalhe e provas em `13_task.md`, seção "Ajustes da review da etapa A". Motor intacto (`ob_tick` `066a986c…`,
`ob_engine_alerts` `95932fce…`, `ob_alert_motivo` `87741e39…`).

| Achado | Situação |
|---|---|
| M1 | ✅ **corrigido** — 403 de conteúdo (reasons/flagged_input/patterns ou mensagem) e 403 sem sinal → `pedido_recusado`; só sinal de chave → `chave_recusada` |
| M2 | ✅ **corrigido** — `choices[0].error`, `finish_reason` `error`/`length`; conteúdo parcial nunca vira copy nem `ok` |
| MI1 | ✅ **corrigido** — freio da conta por edge (qualquer modelo), `modelo_indisponivel` por modelo, uma chamada de prova por janela (`alertas_14b`) |
| MI2 | ✅ **corrigido** — 400/404 de parâmetro/política e 503 de roteamento → `modelo_indisponivel` (não soma) |
| MI3 | ✅ **corrigido** (testes das guardas de status, X3/X4 mortos) · 📝 **documentado** (a corrida da guarda por valor com disparo > 3 min) |
| MI4 | ✅ **corrigido** (`finish_reason:length` com motivo próprio) · 📝 **documentado** (modelo com raciocínio exige rever `MAX_TOKENS`) |
| MI5 | ✅ **corrigido** (suíte 36/36 amarrada ao md5 `08cc6978…` por `query_logs`; rollback do 14b ensaiado) · 📝 **documentado** (rollback da etapa A com DROP: escrito, não ensaiável pelo MCP) |
| MI6 | ✅ **corrigido** — timeout e `llm_raw_output` conferidos; X5 e X7 mortos |
| MI7 | 📝 **documentado** (checklist da 13.4) |
| MI8 | ✅ **corrigido** — `tasks.md` e a ficha |
| O1 | ✅ **corrigido** — na falha, `llm_raw_output` só com códigos (`rawDeFalha`) |
| O2, O3, O4 | 📝 **documentados** na ficha (consulta manual até a 13.6; decisão da Karime; texto do alerta da 13.6) |

Placar: harness 482/482; mutantes de código 24/24 mortos (os 10 antigos, X3/X4/X5/X7 e 10 novos, os do bloco comum
aplicados nas duas edges); suíte do banco 36/36. Os mutantes X1, X2, X6 e X8 da review não estão descritos no artefato,
então não foram reproduzidos um a um. As regras que eles cobriam pelo bloco comum estão nos 24 acima.
A R1 da review ("ok de outro modelo não solta o freio") mudou de propósito com o MI1: para os códigos da conta, um `ok`
de outro modelo da mesma edge agora solta; para `modelo_indisponivel`, não (asserções 18 e 21c).

---

# Review da etapa B1 (13.6): avisos do OpenRouter no detector

**Revisor**: AI Code Reviewer
**Data**: 2026-12-21 (conferido entre 18:40 e 19:00 UTC)
**Escopo**: `motor/alertas_14c_openrouter_alertas.sql` (migração `20261221182055`), a suíte `.test.sql`, os `.mutantes.py`,
a `.reproducao.sql`, o `_rollback.sql`, a proposta `alertas_14c_resumo_diario_PROPOSTA.sql` (não aplicada), o espelho
`motor/ob_engine_alerts_campanha_parada.sql` e a alteração em `cold-call/023_*.test.sql`. Banco só lido; os testes
meus rodaram em blocos que terminam em `raise exception` (nada ficou: `ob_ia_chamadas` 0 linhas, nenhuma chave
`openrouter%` em `ob_alert_log`).
**Status**: APROVADO COM OBSERVAÇÕES. Nenhum achado crítico. Os ramos antigos estão intactos (provado de forma
independente), o que está no ar é o arquivo, e as regras fazem o que a ficha diz nos casos pedidos. Dois achados maiores,
nenhum deles com efeito hoje (`ob_ia_chamadas` está vazia), mas os dois aparecem no primeiro incidente de verdade:

- **M1.** A seção de configuração e o motivo crescem com **falhas × chamadas `ok` da mesma edge**, sem índice que ajude.
  Medi 0,9 s com 95 falhas e 2,6 s com 395, sobre 46 mil `ok` em 30 dias. O teto real é 30 s e já é dividido com um
  reconcile que em produção tem **média de 10 s e máximo de 28,1 s**. Um `query_canceled` não é pego pelo
  `exception when others`, então derruba a fonte `engine` inteira, justamente durante o incidente.
- **M2.** A janela de 24 h fecha ⚪ um problema que continua **em todo fim de semana**. Os ticks só rodam de segunda a
  sexta (`1-5`), então sábado não há chamada de prova. Uma falha de sexta à tarde fecha no sábado ("Encerrado sem prova de
  solução") e reabre 🔴 na segunda.

## Resumo da conferência

| O quê | Como | Resultado |
|---|---|---|
| Migração = arquivo | `md5(statements[1])`, `position(chr(13))` × `md5sum` | `a2fe82db…` nos dois, 1 statement, 0 CR |
| Corpos vivos | `md5(prosrc)` | detector `b6a79aac…`, motivo `9bb1507c…`, `ob_openrouter_alerts` `f87f5fee…`, `ob_tick` `066a986c…`, `ob_ia_freio` `c0f14c61…`: iguais à ficha |
| Ramos antigos intactos | split do `prosrc` vivo por `\n  union all\n` × split do corpo de `git show origin/main:…/ob_engine_alerts_campanha_parada.sql` (Python, LF) | corpo de `origin/main` = `95932fce` (40.197 car.); peças 1–16 com o mesmo md5 nos dois; peça 18 viva = peça 17 antiga (`fd262020…`, ramo 19); peça 17 viva = "20) OPENROUTER" |
| Espelho novo | corpo entre `as $function$` e `$function$;` | `b6a79aac…`, 40.612 car. = vivo |
| Prova reversa do motivo | tirar do vivo o trecho de `-- tarefa 13.0 (OpenRouter` até o `else` final | `87741e39…` |
| Atributos e ACL | `pg_proc` | detector `language sql`, `volatile`, `security definer`, `search_path=public`, `{postgres=X,service_role=X}`; motivo `stable`, definer, igual; as 6 funções novas só `postgres`/`service_role` |
| Rodadas reais depois de aplicar | `ob_alert_fonte_rodada`, `function_edge_logs`, `cron.job_run_details` | cron 38 `succeeded` às 18:00, 18:15 e 18:30. `engine` gravou rodada boa às 18:30:02 e às 18:45:02, sem transição; edge 200 (7,6 s às 18:30). Os dois `statement timeout` do período (18:15:09 e 18:20:10) são de `apply_outreach_rules`/`apply_form_rules`, outro sistema, que dão timeout de hora em hora o dia todo |
| Suíte, mutantes, reprodução | `query_logs` (`PLACAR`, `MUTANTE`, `ARQUIVO`) | 62/62 com o arquivo `f330a824…` (= `md5sum`) às 18:39:18; 25 mutantes mortos (A1–A13 e A15–A18 contra a suíte `61e5f23b…`, que só difere na 32; A14, B1–B6, C1 e D1 contra a final); 023 27/27 com o arquivo `57c33683…` (= `md5sum`) às 18:31:38; reprodução com o arquivo `b16bb199…` às 18:24:57 |
| Cenários extras (meus) | blocos com fixture em 2033–2035 terminando em `raise exception` | ver abaixo |

Os mutantes e a suíte eu conferi pelas saídas registradas no `query_logs`, amarradas ao md5 do arquivo; não os rodei de
novo. Rodei cenários meus que a suíte não cobre:

| Cenário | Resultado |
|---|---|
| T1: `sem_credito` com a sonda do freio a cada 15 min por 30 h | aberto em +30 h (a janela se renova); um `ok` de **outro modelo** da mesma edge fecha; motivo 🟢 "O OpenRouter voltou a responder" |
| T3: falha depois do `ok` | reabre; 24 h sem nova chamada → fecha; motivo ⚪ "Encerrado sem prova de solução…" |
| T4: `pedido_recusado` de uma pessoa, 6 tentativas | 🟡; o texto diz "6 chamada(s)", sem dizer quantas pessoas |
| T5: saldo para 4 dias e depois só a `key` por 4 h (`/credits` 403) | `openrouter_saldo` 🟡 sobre a última leitura boa + `openrouter_sonda_parada` 🟡 (não lê o saldo) |
| T8/T9: US$ 30 gastos num dia por outra chave, saldo US$ 50 | com só 24 h de histórico → 🔴 "1,7 dia"; com 7 dias de histórico → 🟡 (US$ 4,29/dia) |
| Volume: 46 mil `ok` em 30 dias + 95 falhas de configuração em 24 h | `ob_openrouter_alerts` 933 ms, motivo 559 ms; com mais 300 `pedido_recusado` (300 pessoas): 2.558 ms e 1.740 ms |

## Respostas às perguntas da revisão

**1. Ramos antigos.** Intactos, provado sem depender da migração: o corpo de `origin/main` dá `95932fce`, e as peças batem
uma a uma com o vivo. Prova reversa do motivo fecha. Atributos e ACL iguais, conferidos no catálogo.

**2. `openrouter_saldo`.**
- **Recarga:** `total_usage` não muda com recarga, então não vira gasto negativo. Uma descida conta 0.
- **Leituras faltando:** o `lag` liga a leitura seguinte à anterior, e a subida atravessa o buraco. O gasto fica certo e o
  intervalo é o real.
- **Só leituras `key`:** não há `v_s_ts`, então o saldo não abre. Quem avisa é a `openrouter_sonda_parada`
  (`v_sem_saldo`). Conferido em T5.
- **Leitura isolada:** `v_span = 0`, então só o piso vale.
- **🟢 falso:** não achei. O motivo exige `total_credits` maior que o da última leitura antes da abertura.
- **🔴 forte demais:** com 24 h a 7 dias de histórico, um dia de rajada de outra chave da organização vira 🔴 (T8). Ver
  MI3. Não há histerese entre abrir e fechar.
- **K13.1:** a régua usa o gasto da **conta**, ou seja, `total_usage` do `/credits`, que soma as chaves da organização
  (US$ 147 contra US$ 21 da chave do motor). Correto.

**3. `openrouter_config:<código>`.**
- Abre na 1ª falha: sim.
- Fecha 🟢 só com `ok` posterior do mesmo alvo: sim (suíte 15–23, T1).
- O "N de M" está certo. M conta os alvos pendentes na abertura mais os que falharam com o aviso aberto. N conta os que
  tiveram `ok` depois da abertura **e** da última falha deles. A suíte 46 e os mutantes B2–B5 cobrem isso.
- Reabre depois de um `ok`: sim (T3).
- **A janela de 24 h e o freio (3e):** o freio **não** zera as linhas. Vencidos os 15 min, ele deixa passar uma chamada
  de prova por vez (`ob_ia_freio_sonda`, vaga de 2 min). A prova chama o OpenRouter e registra (`gen-li-copy` 357–376,
  `gen-email-copy` 361–371). Enquanto houver mensagem esperando e o tick redisparar, entra uma linha a cada ~15 min e o
  aviso fica aberto (T1). Os redisparos são: LinkedIn a cada 3 min com o passo `failed`; e-mail com `awaiting_copy` há
  mais de 3 min, com o desconto da tentativa.
- O furo real é outro: **sem tick não há prova** (M2).

**4. `pedido_recusado` 🟡.** Não é ruído. É a **única** voz para um 4xx **sistêmico**, porque hoje esse código pega todo
400/403 sem sinal de chave. Exemplos: um parâmetro novo que o MI2 não reconhece, ou uma política de dados. Nesses casos
todas as pessoas de um prompt vão a erro em 18 min (LinkedIn) ou 9 min (e-mail), e o `send_error:*` registra sem avisar.
Para **uma** pessoa, porém, o aviso abre, a pessoa vai a erro na 6ª tentativa, e o 🟢 fica inalcançável: ninguém escreve
de novo o pedido de uma matrícula em erro. Ele sempre fecha ⚪ 24 h depois, com duas mensagens no Discord para uma pessoa
só. O texto ainda atribui tudo à "política de conteúdo" e sugere tirar a pessoa da campanha, coisa que já aconteceu
sozinha. Ver MI4.

**5. `openrouter_sonda_parada`.**
- **Bordas:** `v_ok <= agora − 3 h` abre em 3 h exatas (suíte 32/33, A14). As "3 últimas leituras" são linhas, não
  rodadas: 2 linhas por rodada (`credits`+`key`) ou 1 (`kick` sem segredo). Com as duas fontes falhando, o aviso abre na
  2ª rodada; com só `/credits` falhando, abre pelo `v_sem_saldo` em 3 h. Coerente.
- **Sem linha nenhuma** (edge fora, `LI_PUSH_SECRET` divergente): abre em 3 h, e o "O que fazer" cita o agendamento, o
  `LI_PUSH_SECRET` e a `ob-ia-saldo`, como a O4 da etapa A pedia.
- **`openrouter_checagem_falhou`:** cada seção tem o seu bloco `exception`, e a asserção 40 prova isso. Limitação: um
  `query_canceled` (timeout) não é pego por `others`. Isso está certo, mas é o que torna o M1 sério.

**6. Desempenho e a "1ª chamada lenta".**
- **A causa provável é leitura fria do disco, não cache de plano.**
  - O `pg_stat_statements` mostra a chamada de 15,5 s (`pg_temp.medir`, 18:21) com **86.296 blocos lidos do disco**
    (~670 MB) e a suíte de 16,7 s com 79.744.
  - A chamada de **17:57:52, com o corpo antigo `95932fce`**, levou 10,1 s (`auto_explain`, `mgmt-api`). Então isso não
    vem da troca de corpo.
  - `jit=off`. O detector é `language sql`, replanejado a cada chamada, mas o plano custa ~44 ms.
- **Não é "uma vez só":** o reconcile da edge (`ob_alert_reconcile_engine_v2`, pela PostgREST) tem **4.373 chamadas,
  média 10,0 s, máximo 28,1 s**, com ~15,6 mil blocos lidos do disco por chamada. O `auto_explain` registrou 10–19 s em
  quase toda rodada de hoje até 17:45. Às 18:00, 18:15 e 18:30 ficou abaixo dos 10 s do limiar de log: a edge levou 3,7,
  5,2 e 7,6 s no total.
- **O teto não é 8 s:** `ob_alert_reconcile_engine_v2` tem `statement_timeout=30s` na própria função, e as chamadas de
  10–18 s como `authenticator` terminam sem cancelamento. O "aquecimento" das 18:21 não fez mal, mas a premissa da ficha
  ("passou de 8 s… quem aplicar patch deve chamar uma vez") está errada. O risco real é a margem entre o máximo de 28,1 s
  e os 30 s, que já existia antes da B1. Ver M1 e MI1.
- **Rodadas depois das 18:20:** nenhuma falhou nem estourou (tabela acima).

**7. Provas.** Conferem (tabela acima). A suíte prova o que diz: cada mutante cai numa asserção de comportamento, não só
nos pins de md5. Os B1–B6 caem em 42/45/51/46/48/53 além da 55, e o D1 cai na 58. A mudança na `023` é legítima: ela
fixava `85efb7fe` e falhava por construção desde 17/11. Ver O1.

**8. Texto do Discord.** Está em pt-BR, diz o que fazer, e cada código tem uma ação concreta (openrouter.ai → Credits/Keys;
o **nome** do secret no Supabase). Não traz valor de segredo nem dado de lead: só edge, modelo, HTTP, contagens e
instantes. "HTTP 402" e "código sem_credito" são técnicos, mas o canal é do motor. Problemas no texto do
`pedido_recusado` (MI4).

## Arquivos revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `motor/alertas_14c_openrouter_alertas.sql` | ⚠️ | M1, M2, MI3, MI4 |
| `motor/alertas_14c_openrouter_alertas.test.sql` | ✅ | O2 |
| `motor/alertas_14c_openrouter_alertas.mutantes.py` (saídas no `query_logs`) | ✅ | 0 |
| `motor/alertas_14c_openrouter_alertas.reproducao.sql` | ✅ | 0 (só instante e modelo saem do registro real) |
| `motor/alertas_14c_openrouter_alertas_rollback.sql` | ✅ | O3 |
| `motor/alertas_14c_resumo_diario_PROPOSTA.sql` | ⚠️ | MI5 |
| `motor/ob_engine_alerts_campanha_parada.sql` | ⚠️ | MI2 |
| `cold-call/023_ob_cold_call_pedido_sem_retorno.test.sql` | ✅ | O1 |
| `13_task.md` (seção B1) | ⚠️ | MI1 |

## Problemas encontrados (B1)

### 🔴 Críticos

Nenhum problema crítico encontrado.

### 🟡 Maiores

**M1. Custo quadrático na seção de configuração e no motivo, dentro de um teto que já está quase cheio.**
`alertas_14c_openrouter_alertas.sql:227-258` (detector) e `:550-569` (motivo).

Para cada falha das 24 h, o `not exists` procura um `ok` da mesma edge depois dela e chama `ob_openrouter_alvo(...)` em
cada linha candidata. Nenhum índice serve a esse filtro: `edge_modelo_ts` tem o modelo no meio, e não há
`(edge, ts) where codigo='ok'`. Isso varre todos os `ok` da edge na retenção de 30 dias. O motivo faz o mesmo duas vezes,
e roda no fechamento, que é a mesma transação do reconcile.

- **Medido (bloco desfeito):** com 46 mil `ok` em 30 dias (~1.600 por dia), 95 falhas custam 0,93 s no detector e 0,56 s
  no motivo. Com 395 falhas, custam 2,56 s e 1,74 s. O custo cresce linearmente com as falhas, para um mesmo volume de
  `ok`.
- **Cenário:** a 13.4 passa a registrar `ob-cx-ai`, `ob-li-engage` e `ob-eng-scan-posts`. Uma rodada de conexões faz
  milhares de chamadas num dia. O `pedido_recusado` não freia: um 400 sistêmico num lote de e-mail gera 3 falhas por
  pessoa, e 500 pessoas dão 1.500 falhas.
- **Efeito:** a seção sozinha passa de 10 s. O reconcile já tem média de 10 s e máximo de 28,1 s. Passados os 30 s, o
  `query_canceled` não é pego pelo `exception when others` e a rodada `engine` inteira cai. Todos os avisos do motor ficam
  mudos durante o incidente, e só o resumo diário (cron 80, dias úteis) acusa a fonte atrasada.

Correção:

- Calcular uma vez o último `ok` por alvo e comparar com a falha, em vez de um `not exists` por linha:

  ```sql
  with ok as (
    select c.edge, c.modelo, c.ref_id, max(c.ts) as ultimo
      from ob_ia_chamadas c
     where c.codigo = 'ok' and c.ts > p_agora - interval '24 hours' and c.ts <= p_agora
     group by 1, 2, 3)
  -- falha f resolvida se existe ok.ultimo > f.ts no mesmo alvo
  -- (edge; edge+modelo; edge+ref_id)
  ```

  Basta olhar os `ok` desde a falha mais antiga da janela, não 30 dias.
- Criar o índice parcial `create index … on ob_ia_chamadas (edge, ts) where codigo = 'ok'`.
- Aplicar o mesmo no motivo.
- Pôr na suíte uma asserção de tempo com volume, como o meu bloco acima.
- Fazer isso **antes** da 13.4.

**M2. A janela de 24 h fecha ⚪, em todo fim de semana, um problema que continua.** `:233` e `:249-256`.

A janela só se renova com uma chamada de prova, e a prova só existe quando o tick chama a edge. Os dois ticks rodam
`* * * * 1-5` (cron 33 e 34). O cron 38 e a sonda rodam todos os dias. Cenário: a chave bate o limite
(`limite_da_chave`) numa sexta às 16:00 e ninguém mexe.

1. A última prova é por volta das 23:59 de sexta (o tick para no sábado UTC).
2. No sábado, às ~00:00 + 24 h, o detector deixa de ver a falha.
3. O reconcile fecha ⚪ "Encerrado sem prova de solução… a falha só saiu da janela de 24 h" e **posta no Discord**.
4. Na segunda, a 1ª prova falha e o aviso reabre 🔴, com outra mensagem.

O mesmo vale para qualquer pausa de campanha ou noite longa de campanha sem envio. Para `sem_credito` e `chave_recusada`
há rede de segurança (`openrouter_saldo` 🔴 abaixo de US$ 5; a sonda pega o 401). Para `limite_da_chave`, `orcamento`,
`modelo_indisponivel` e `secret_ausente` não há. O ⚪ não mente ("sem prova"), mas lido num sábado parece resolvido.

Correção (escolher uma):

- Manter a chave aberta enquanto houver **mensagem esperando** com o código. A contagem `v_esp_li`/`v_esp_em` já existe:
  basta abrir também quando `v_li + v_em > 0`, com a 1ª falha mais recente como referência.
- Para os códigos da conta, não expirar por tempo e fechar só com `ok` ou com zero mensagens esperando.

Acrescentar a asserção "falha na sexta, nenhuma chamada até segunda, mensagem esperando → segue aberto".

### 🟢 Menores

**MI1. O diagnóstico de desempenho da ficha está errado, e a margem real não foi registrada.** `13_task.md`, parágrafo
"Tempo do detector".

- **Causa:** leitura fria (blocos do disco), não troca de corpo. A chamada com o corpo antigo às 17:57 também levou
  10,1 s.
- **Frequência:** não é uma vez só. O reconcile tem média de 10,0 s.
- **Teto:** é 30 s (`statement_timeout` da própria `ob_alert_reconcile_engine_v2`), não 8 s. O máximo histórico é 28,1 s.

Corrigir o texto e trocar a recomendação de "aquecer depois do patch" pelo registro da margem. Abrir uma tarefa própria
para o custo do detector, que é anterior à B1. Na B1, o que entra no incidente é a varredura sem índice de `email_outbox`:
12 mil blocos, 0,44 s frio no meu `explain`. Um índice parcial `(status) where status = 'awaiting_copy'` a reduz a
quase nada.

**MI2. O espelho deixou de ser SQL executável.** `motor/ob_engine_alerts_campanha_parada.sql:32-33`. As duas linhas
novas do histórico (`      -> b6a79aac (alertas_14c, …` e `         alertas_14c_openrouter_alertas_rollback.sql
devolve …`) não começam com `--`. Colar o arquivo no SQL Editor para restaurar o detector dá erro de sintaxe em `->`. O
corpo entre os marcadores está certo. Correção: prefixar as duas linhas com `--` (não muda o md5 do corpo).

**MI3. Régua de saldo sem histerese e sensível a rajada no começo do histórico.** `:185-192`. T8: com 24 h de leituras,
US$ 30 gastos num dia por outra chave da organização dão 🔴 "1,7 dia"; com 7 dias, a mesma rajada dá 🟡. Perto dos
limites, cada leitura de hora em hora pode abrir e fechar (abre e fecha notificam; só a troca de nível tem histerese).
Hoje o gasto medido é ~0, então o risco é baixo. Sugestões, em ordem: exigir 3 dias de histórico para o 🔴 **por ritmo**,
mantendo o piso de US$ 5 sempre; e fechar só com folga (ex.: 8 dias para quem abriu em 7).

**MI4. `pedido_recusado`: o texto e a contagem não servem para o caso de uma pessoa.** `:292`, `:300-301`, `:310` e
`:314`.

1. O código cobre todo 4xx sem sinal (M1 e MI2 da etapa A), mas o texto diz "barrou … pela política de conteúdo".
2. "Ela pode sair da campanha": ela já saiu, na 6ª tentativa.
3. O detalhe conta chamadas, não pessoas (T4: "6 chamada(s)").
4. O 🟢 "quando a mesma mensagem for escrita" é inalcançável para quem foi a erro.

Correção: contar `count(distinct ref_id)` e dizer "N pessoa(s)". Texto: "o OpenRouter recusou o pedido (conteúdo, formato
ou parâmetro); com 1 pessoa, ela já saiu com erro e não há o que fazer; com várias do mesmo prompt, rever o prompt ou o
modelo". **Decisão da Karime** (já na ficha), com o dado novo: manter 🟡 para todos, ou notificar só a partir de 2 pessoas
na janela, deixando 1 pessoa só registrada.

**MI5. Proposta do resumo diário: a janela de 24 h não cobre o fim de semana.** `alertas_14c_resumo_diario_PROPOSTA.sql`,
`ch.ts > now() - interval '24 hours'`. O cron 80 é `5 12 * * 1-5`, e na segunda a contagem perderia sábado e quase todo
o domingo. Usar a janela desde a rodada anterior do resumo, ou 72 h na segunda. Não aplicada: corrigir antes do "sim".

### 🔵 Observações

- **O1. `cold-call/023`, caso 17.** A troca é legítima e está documentada no próprio caso. Só que o caso fixa o md5
  **inteiro** do detector e do motivo, e vai quebrar de novo no próximo patch de qualquer ramo, como quebrou no PR #24.
  Se quiserem que ela pare de falhar por construção, comparar só a peça do ramo 19 (split por `union all`) e o ramo do
  cold call no motivo.
- **O2. A asserção 40 renomeia `ob_ia_saldo`, uma tabela viva, durante a suíte** (`ACCESS EXCLUSIVE`). Isso está
  documentado (não rodar perto do :34 nem dos múltiplos de 15) e é desfeito. Não é defeito, mas quem rodar a suíte fora
  dessas regras trava a sonda e o cron 38 por alguns segundos.
- **O3. Rollback.**
  - Ensaiado e correto, mas sem a guarda "corpo aparece 1 vez em `pg_get_functiondef`" nem a conferência de
    atributos/ACL que a migração tem.
  - Se for aplicado com um aviso `openrouter_*` aberto, a rodada seguinte o fecha pelo `else` genérico do motivo ("A
    condição deixou de aparecer") e **posta** ⚪ no Discord. Vale uma linha no cabeçalho.
- **O4. Corte por `max_tokens` (`resposta_sem_campo`, "cortada no max_tokens") é `transitorio`.** Um prompt apontado para
  modelo com raciocínio (MI4 da etapa A) corta **toda** chamada: as pessoas vão a erro uma a uma, sem aviso. Isso segue a
  K13.5, mas é uma falha **sistêmica** que a regra trata como passageira. Fica para a 13.4/13.7 (por exemplo,
  `resposta_sem_campo` com "cortada" em X% das chamadas de um prompt em 1 h).
- **O5. Sem crédito avisa duas vezes.** `openrouter_saldo` 🔴 (saldo < US$ 5) e `openrouter_config:sem_credito` 🔴 abrem
  juntos. São fatos diferentes e as ações coincidem: aceitável.

## ✅ Destaques positivos (B1)

- A prova de "ramos intactos" é forte e reproduzível: guarda de md5, âncora contada, prova reversa, comparação peça a
  peça na própria migração, conferência de atributos/ACL antes e depois, e checagem pós-migração de cinco corpos que não
  podiam mudar. Reproduzi a comparação por outro caminho (o espelho do `origin/main`) e bate.
- `ob_openrouter_alerts` nunca derruba o detector por erro de dado: seção por seção, e o erro vira um aviso próprio
  (`openrouter_checagem_falhou`). A lição do `CLAUDE.md` foi aplicada à própria checagem.
- O motivo distingue 🟢 (prova depois da abertura **e** da última falha de cada alvo), ⚪ parcial ("N de M") e ⚪ sem
  prova, e o "alvo" é a mesma regra do freio. Cada distinção tem um mutante que a mata.
- A reprodução sai do registro real sem levar dado de pessoa, e diz com honestidade o que não dá para reproduzir (as
  tentativas anteriores não gravadas, os `ok` da época).
- K13.5 respeitada e provada: passageira não abre (asserção 24, mutante A12). A parte que mudaria função viva fora do
  escopo ficou como proposta ensaiada, não aplicada.
- Fixtures em 2032–2040 e um registro final de "nada ficou" (0 linhas, nenhuma chave no log). Conferi de novo às 18:49.

## Conformidade com padrões (B1)

| Padrão | Status |
|---|---|
| Patch âncora-aborta, md5, LF | ✅ (MI2 só no cabeçalho do espelho) |
| Banco (permissões, atributos, sem índice novo) | ✅ / ⚠️ (M1: falta um índice que a regra precisa) |
| Desempenho | ⚠️ (M1, MI1) |
| Regras de alerta (abrir, 🟢 só com prova) | ✅ / ⚠️ (M2) |
| Texto (pt-BR, ação, sem PII nem segredo) | ✅ / ⚠️ (MI4) |
| Testes | ✅ (62/62, 25/25, reprodução, rollback ensaiado; O2) |

## O que o executor corrige sozinho

1. **M1:** reescrever o "resolvido depois" como último `ok` por alvo, mais o índice parcial `(edge, ts) where
   codigo='ok'`, no detector e no motivo. Asserção de tempo com volume. Antes da 13.4.
2. **M2:** manter `openrouter_config:*` aberto enquanto houver mensagem esperando com o código, mais a asserção de
   fim de semana.
3. **MI2:** os dois `--` no espelho.
4. **MI1:** corrigir o parágrafo de tempo na ficha (causa, frequência, teto de 30 s, máximo de 28,1 s).
5. **MI5:** a janela da proposta do resumo.

M1 e M2 mudam o detector e o motivo de novo. É outra migração âncora-aborta sobre `b6a79aac`/`9bb1507c`, e a `023`
caso 17 precisa ser atualizada junto (ou passar a comparar só o ramo 19, O1).

## Decisões da Karime (B1)

- **MI4:** `pedido_recusado` notifica a partir de 1 pessoa (como está) ou a partir de 2 pessoas na janela.
- **MI3:** exigir 3 dias de histórico para o 🔴 por ritmo e dar folga no fechamento, ou manter a régua da K13.1 crua.

## Veredito (B1)

**APROVADO COM OBSERVAÇÕES.** O que está no ar é o arquivo, os 17 ramos de antes estão byte a byte, e as três chaves
fazem o que a ficha promete nos cenários pedidos, incluindo o realista: com crédito zerado e mensagens esperando, o freio
deixa passar uma prova a cada ~15 min e o aviso **não** some por falta de linha. Nenhum dos dois maiores tem efeito hoje,
mas os dois aparecem no primeiro incidente de verdade:

- **M1:** o custo cresce com falhas × `ok`, dentro de um teto de 30 s de que o reconcile já usa até 28 s.
- **M2:** o fim de semana fecha ⚪ o que continua quebrado.

Corrigir M1 antes de a 13.4 aumentar o volume do registro, e M2 junto.

## Situação dos achados da B1 (executor, 21/12/2026)

Migração `alertas_14d_openrouter_ajustes.sql` (`20261221190749`, `statements[1]` = arquivo `114abf55…`); detalhes, números e
provas em `13_task.md`, "Ajustes da review da B1 (14d)".

| Achado | Situação | Onde |
|---|---|---|
| M1 custo quadrático | **corrigido** — último `ok` por alvo + índice parcial `(edge, ts) where codigo='ok'`, no detector e no motivo; motivo de ~150 ms para 1–3 ms com 95/395 falhas sobre 46 mil `ok` | 14d; bench `alertas_14d_openrouter_ajustes.bench.sql` |
| M2 fim de semana fecha ⚪ | **corrigido** — aberto enquanto houver mensagem esperando com o código (7 dias de falha pendente), também `sem_credito`; 🟢 com `ok`; ⚪ só sem ninguém esperando e sem falha recente; fixture sexta → segunda na suíte (35–39) | 14d |
| MI1 diagnóstico de desempenho | **corrigido na ficha** — cache frio, teto 30 s, média 10 s, máximo 28,1 s; pior caso frio da peça 20 depois do M1 ≈ 1,2–1,3 s com falha pendente (`email_outbox` sem índice). O índice de `email_outbox` ficou para decisão (DDL em tabela viva) | `13_task.md` |
| MI2 espelho | **corrigido** — `--` nas linhas 32–33; cabeçalho + definição + rodapé executados no Postgres sem erro (transação desfeita) | `motor/ob_engine_alerts_campanha_parada.sql` |
| MI3 régua de saldo | **corrigido** — 🔴 pelo ritmo só com 3+ dias de leitura (`dias_minimos_vermelho`); histerese no fechamento **não** entrou (documentado) | 14d |
| MI4 `pedido_recusado` | **corrigido** — conta pessoas, abre com 2+ (`pessoas_minimas_recusa`), texto de recusa de conteúdo e do prompt, sem sugerir tirar a pessoa; 🟢 alcançável com `ok` do mesmo prompt | 14d |
| MI5 proposta do resumo | **corrigido (segue só proposta)** — conta desde o resumo anterior (na segunda, desde sexta 12:05); ensaiado, não aplicado | `alertas_14c_resumo_diario_PROPOSTA.sql` |
| O1 `023` caso 17 | **documentado** — fixa o md5 inteiro; já falha de novo depois da 14d (motivo `e502bb7d`) | `13_task.md` |
| O2 rename na suíte | **documentado** (como antes) | suítes 14c/14d |
| O3 rollback | **corrigido** — guarda de definição e conferência de atributos/ACL; cabeçalho avisa que posta ⚪; ensaiado em cadeia com o da 14d | `alertas_14c_openrouter_alertas_rollback.sql`, `alertas_14d_openrouter_ajustes_rollback.sql` |
| O4 corte por `max_tokens` | **documentado** — fica para a 13.4/13.7 | `13_task.md` |
| O5 aviso duplo sem crédito | **documentado** — aceito | `13_task.md` |

---

# Review da etapa B2 (13.4): as outras quatro edges passam a registrar

**Revisor**: AI Code Reviewer
**Data**: 2026-12-21
**Escopo**: `ob-profile-insights` v24 e `ob-eng-scan-posts` v20 (publicadas), `ob-li-engage` v22 e `ob-cx-ai` v19 (espelhos
prontos para a CLI), harness e mutantes da B2, e o efeito do registro novo nos avisos `openrouter_*` da B1/14d.
**Status**: **APROVADO COM OBSERVAÇÕES**

## Resumo da conferência

As quatro edges fazem o que a ficha diz, e o comportamento das três que só registram ficou igual ao publicado antes. O
problema está fora delas. Registrar é o que liga essas edges ao aviso `openrouter_config`, e o aviso continua escrito e
fechando como se só existissem `gen-li-copy` e `gen-email-copy`. Isso não tem efeito hoje (`ob_ia_chamadas` = 0 linhas às
20:07 UTC). Na primeira falha de `ob-cx-ai`, `ob-profile-insights` ou de uma triagem, o Discord vai dizer coisas que não
são verdade para essas edges (M1).

Como conferi (só leitura; nada publicado, nada gravado, nenhuma chamada ao OpenRouter):

- **Publicado = espelho.** Baixei as quatro pela CLI (`functions download --use-api`) numa pasta nova do scratchpad.
  - `ob-profile-insights`: `0822aea876c653bd1b5dd3528e8e8508`, igual ao espelho.
  - `ob-eng-scan-posts`: `67974ba485fe56a5e52c989f359bab98`, igual ao espelho.
  - `ob-li-engage`: `d5e40b7c…`, ainda a v21, igual ao rollback.
  - `ob-cx-ai`: `508e0069…`, ainda a v18, igual ao rollback.
  - `list_edge_functions`: v24, v20, v21 e v18.
- **Árvores da CLI.** `b2deploy/supabase/functions/{ob-li-engage,ob-cx-ai}/index.ts` = `a1256946…` / `257b92b0…` = espelhos.
  `b2deploy-rollback` = `d5e40b7c…` / `508e0069…` = publicados de hoje. Só o `index.ts` em cada pasta. Os 4 espelhos têm
  0 CR.
- **Banco intocado.** Corpos vivos: `ob_tick` `066a986c…`, detector `b6a79aac…`, motivo `e502bb7d…`, `ob_openrouter_alerts`
  `5a6ce627…`, `ob_alert_digest` `d4773d05…`.
  - Os CHECKs de `ob_ia_chamadas` (acao, modelo, edge, limit_source) batem com as regex do bloco de registro.
  - `service_role` executa `ob_ia_chamada_registrar`; `anon` não executa.
  - As quatro chaves que viram `ref_id` são `uuid`: `li_outbox.id`, `ob_eng_targets.id`, `ob_enrollments.id` e
    `ob_cx_round_items`/`item_id`.
- **Testes rodados por mim.**
  - Harness B2: **1194/1194**, saída idêntica à salva.
  - Mutantes B2: **40/40** (python do venv do crawl4ai, `-I`).
  - Suítes antigas rodadas de novo contra os espelhos: scan 67/67, engage 191/191, cx 020 45/45, cx 027 43/43.
  - Três mutantes meus, todos mortos:
    - X1: o registro sem `then`.
    - X2: `MAX_TOKENS` 64 na `ob-profile-insights`.
    - X3: o builder do supabase-js só com `catch`, que no real nunca enviaria.
- **`EdgeRuntime.waitUntil`.** A documentação do Supabase (`search_docs`, "Background Tasks") confirma a API:
  - o worker segue vivo até a promessa terminar;
  - pode ser chamada de dentro do handler sem bloquear a resposta;
  - o teto são os limites de wall-clock/CPU/memória.

## Respostas às perguntas

**1. O comportamento das três que só registram ficou idêntico?** Sim. Li o diff contra o rollback linha a linha:

- **`ob-eng-scan-posts`.**
  - O pedido é o mesmo: `max_tokens` 300 virou a constante `SCREEN_MAX_TOKENS` = 300.
  - Os erros lançados são os mesmos: `OpenRouter <status>`; a exceção do `fetch` e a do `r.json()` são relançadas.
  - Há um `await` novo, só no caminho de erro HTTP: ler o corpo do erro, sob o mesmo `AbortSignal.timeout`. Acrescenta no
    máximo o que sobrar do timeout original.
- **`ob-li-engage`.**
  - `r.json()` virou `r.text()` + `JSON.parse`, e a falha é a mesma.
  - Há um `await r.text()` novo, só no erro HTTP e fora do `preview`.
  - `iaRef` é posto em `handlePrepare`, e todas as chamadas ao LLM vêm do prepare ou do preview (`screenFor*`,
    `writeAndJudge`).
- **`ob-cx-ai`.** Nenhum `await` novo: o corpo já era lido como texto. O retorno de `chamar` é o mesmo.
- **As três.** O registro sai por `Promise.resolve(sb.rpc(...)).then(ok, erro)` entregue ao `waitUntil`. Com o
  supabase-js real, o builder só envia no `then`, e o `Promise.resolve` o consome. Isso nunca lança nem rejeita: o harness
  prova com RPC `erro`/`lanca`/`rejeita`/`pendura`, e o X3 mostra que a asserção do log de erro obriga a consumir o
  builder.
- **Não provado no ar.** Ainda não há a 1ª linha real. Se o worker bater o wall-clock, a linha some sem log; isso é
  aceitável.

**2. O mapeamento `ob-cx-ai` → códigos está certo?** Sim, e as divergências não abrem nem deixam de abrir o aviso por erro:

- **402 em voo com `Retry-After`** → `orcamento_em_voo` (passageiro). A documentação do OpenRouter diz que isso é para
  esperar, então não abrir é o certo. O que está errado é anterior: o próprio `ob-cx-ai` diz a quem roda a skill
  "recarregar".
- **403 sem sinal** → `pedido_recusado`. A rodada do `ob-cx-ai` para na 1ª pessoa, então nunca chega às 2 pessoas e não
  abre. Um problema real de chave chega como 401, ou como 403 com `forbidden`/`key`, e vira `chave_recusada`.
- **200 com `error` 402** → `sem_credito`. O registro é mais certo que o `resposta_inesperada` do cx.
- **`saida_cortada`** → `resposta_sem_campo` (passageiro). É a O4, e ela pesa mais agora: o `ob-cx-ai` é a edge que roda
  em modelo com raciocínio (Haiku/Sonnet 5.5 em todos os `ob_cx_*`). Ver a recomendação 4.

**3. `ob-profile-insights`.**

- **Parcial não vira digest: seguro.** No v23, parcial só existia com `finish_reason` `error`, porque sem `max_tokens` o
  `length` era em 16k. Agora ele cai no mesmo caminho de qualquer falha: `insights = {}` no espelho e a copy sem a análise.
- **A pessoa não vai a erro: confirmado no `ob_tick` vivo.**
  - O hook v28 dispara a edge e adia 3 min.
  - Com `prompt_inputs->'insights'` não nulo, o tick segue para a `gen-li-copy`.
  - A edge espelha `digest ?? {}` em toda falha do destilador.
  - Os retornos antes do espelho (404, 400, throttle) são anteriores e fazem o tick redisparar.
  - O único chamador é o tick.
- **`max_tokens` 1024: suficiente, mas a folga é ~2×, não 3×.**
  - Conferi: 178 digests, máximo 1.291 caracteres, todos com `gpt-4o-mini` (a config do prompt é de 12/08, a mesma de hoje).
  - A medida subestima o bruto. Mede o `jsonb` gravado, que perde espaços, indentação e cerca de código. Nos 30 digests
    sem post, `hooks`/`recent_activity_summary` já tinham sido cortados.
  - O bruto deve ter ~1.500–1.700 caracteres, ~450–500 tokens.
  - A confirmação vem com o `tokens_out` das primeiras linhas.

**4. LGPD.**

- **Registro e logs novos: limpos.** Só códigos e contadores; `tokenOuNulo` no código de erro do log; `ref_id` é sempre
  um uuid interno. O harness varre nomes, URL, texto do post e resposta no registro e no log.
- **Melhoras:** `distill_error` e `posts_error` da `ob-profile-insights` saem só com código/nome, e vão para
  `net._http_response`. O 400 deixou de devolver o identificador.
- **O que sobra é anterior:** o `String(e)` do `ob-eng-scan-posts` (MI1).

**5. Os valores casam com os avisos?** Os nomes casam: `edge` = `ob-profile-insights`, `ob-eng-scan-posts`,
`ob-li-engage`, `ob-cx-ai`, exatamente os quatro rótulos do `case` em `ob_openrouter_alerts`. `acao` é o id do prompt. O
que não casa são os textos e a regra de fechamento (M1).

**6. Provas.** Conferi publicado = espelho, as árvores da CLI e os placares (acima). O harness prova o que diz:

- compara cada cenário com os bytes do publicado anterior (retorno e pedido);
- testa pelo ponto de uso (`screenPost`, `callLlm`, `pontuarUm`, o handler da `ob-profile-insights`);
- cobre RPC pendurada.

O que nenhum teste cobre é o aviso com as edges novas. As suítes 14c/14d usam `gen-li-copy` e edges fictícias
(`zzt14c-*`), e nenhuma asserção olha o texto com os rótulos novos.

**7. Itens abertos.**

| Item | Veredito |
|---|---|
| `String(e)` do `JSON.parse` no `ob-eng-scan-posts` | **Corrigir agora** (MI1): uma linha; o padrão já existe no `ob-li-engage` |
| `registrarIA` da etapa A esperando a RPC | **Pode ficar.** O postgrest-js converte até falha de rede em `{error}`, então o custo é latência (1 RPC). O risco que sobra é uma RPC pendurada atrasar a resposta. Na `ob-profile-insights` isso atrasaria o `mirrorInsights` (o tick redispara). Alinhar ao `waitUntil` quando mexer nelas de novo |
| `unipile-admin` fora | **Pode ficar**, mas o inventário de "todas" está incompleto (MI2) |
| Três edges sem freio | **Pode ficar.** O comportamento já era esse, e um 402 não cobra. Ver as notas abaixo |

Duas notas sobre as edges sem freio:

- Durante uma falta de crédito, `ob-eng-scan-posts` e `ob-li-engage` continuam **lendo posts no Unipile antes** de chamar
  o LLM, e repetem a leitura a cada nova tentativa (cota de leitura da conta que também convida). Isso é anterior.
- Se um dia entrar um freio, `ob_ia_freio` tem efeito colateral (reserva a vaga de prova): cada edge deve consultar o
  próprio par edge+modelo.

## Problemas encontrados (B2)

### 🔴 Críticos

Nenhum.

### 🟡 Maiores

**M1. O aviso `openrouter_config` passou a ouvir mais quatro edges, mas o texto e o fechamento continuam os da copy.**
Fonte: `ob_openrouter_alerts` vivo (`5a6ce627…`) e `ob_openrouter_alvo_prova` (`ab951da5…`). A ficha diz "nada no banco
mudou", e é verdade. Só que o que o aviso diz e quando ele fecha mudou, e isso não foi conferido.

Três frases do aviso valem para `gen-*` e não para as edges novas:

- Para todo código da conta: "Enquanto isso a IA não escreve essas mensagens: elas ficam esperando e voltam sozinhas…;
  ninguém perde a mensagem".
- No `pedido_recusado`: "Cada recusa conta como tentativa da pessoa: passado o limite (6 no LinkedIn, 3 no e-mail), ela
  sai da cadência com erro".
- No `pedido_recusado`: "o mais provável é o próprio prompt da campanha… trocar o modelo".

O fechamento é por edge (`alvo = edge`): a asserção 18 da 14d diz "ok de outra edge não fecha".

Cenários:

1. **`ob-cx-ai` sem crédito num sábado.**
   1. A Karime roda a pontuação com o saldo no fim.
   2. A rodada para (`falhar` 502 `sem_credito`), e o `ob-cx-ai` grava `sem_credito`.
   3. Às :15 abre 🔴 "OpenRouter sem crédito — campanha de conexões (ob-cx-ai)… voltam sozinhas; ninguém perde a
      mensagem". É falso: a rodada só volta se alguém rodar a skill de novo.
   4. Ela recarrega e não roda a skill. Na segunda, os `ok` da `gen-li-copy` **não fecham** a chave (o alvo é `ob-cx-ai`).
   5. O aviso segue 🔴 dizendo "sem crédito" até 24 h depois da última falha do cx e fecha ⚪ "Encerrado sem prova".
   6. Se a `gen-li-copy` também tiver falhado, o motivo sai "1 de 2". O mesmo vale para a `ob-profile-insights`, que só
      roda com `profile_analysis` (hoje nenhum passo ativo).
2. **`ob-profile-insights`.** Numa falha, a mensagem **sai sem a análise de perfil**, e a análise não é refeita (o
   `li_outbox` fica com `insights = {}`). "Ninguém perde" vale para a mensagem, não para a análise.
3. **Triagens (`ob-eng-scan-posts`, triagens do `ob-li-engage`).**
   1. Um 403 de moderação ali é sobre o **texto do post de um terceiro**, justamente o que a triagem existe para barrar.
   2. O scan trata como passageiro e repete a cada varredura.
   3. Dois alvos diferentes recusados em 24 h, sem `ok` do mesmo prompt depois, abrem 🟡 com as três frases acima.
   4. Nenhuma delas vale: o prompt não é o problema, e ninguém soma tentativa.
   5. No cartão de voz do `ob-cx-ai` (`ref_id` nulo), cada chamada conta como uma "pessoa"
      (`coalesce(ref_id::text, id::text)`): duas recusas da voz viram "2 pessoas".

Correção (em `ob_openrouter_alerts` e no motivo, funções desta tarefa, por troca guardada por md5; o detector não muda):

- **O que acontece enquanto isso, por edge:**

  | Edge | Texto |
  |---|---|
  | `gen-*` | como hoje |
  | `ob-li-engage` | "os comentários e curtidas da campanha ficam parados nesse passo e voltam sozinhos" |
  | `ob-eng-scan-posts` | "a rotina de curtidas não tria posts novos; volta sozinha" |
  | `ob-profile-insights` | "as mensagens que usam a análise de perfil saem sem ela" |
  | `ob-cx-ai` | "a rodada de conexões parou: rode a skill de novo depois de resolver" |

- **`pedido_recusado`:** fora da contagem, ou com texto próprio, quando a edge é de triagem de post de terceiro. Contar
  `ref_id` nulo como uma pessoa só.
- **Fechamento das edges sob demanda** (`ob-cx-ai`, `ob-profile-insights`), uma de duas:
  - dizer no texto "só fecha como resolvido quando a skill rodar de novo; sem isso, fecha em 24 h sem prova";
  - para os códigos da conta, aceitar `ok` de outra edge como prova. A troca: um `ok` barato (scan, 300 tokens) pode
    passar enquanto o pedido caro ainda falha por "custo máximo excede o saldo", e o aviso piscaria. Por isso a escolha é
    da Karime.

Acrescentar asserções com as quatro edges reais na suíte.

### 🟢 Menores

**MI1. `ob-eng-scan-posts` ainda põe um trecho da resposta do modelo no log.** `index.ts:914-915` monta
`triagem ilegivel [...]: ${String(e)}`, e `:710-711` faz `console.warn` disso com `target_id`. O comentário logo acima diz
"Diagnostico SEM o conteudo (LGPD)". O `parseScreening` recorta do primeiro `{`, mas um erro no meio do objeto cita o
contexto. Medido no V8 (Node 24):

```text
SyntaxError: Unexpected token 'M', ..."summary": Maria Silv"... is not valid JSON
```

O resumo do post é de um terceiro, e o critério de sucesso da ficha é "nenhum texto de lead… nos logs". A edge já foi
publicada nesta etapa e a correção é uma linha, a mesma do `callLlmJson` do `ob-li-engage`:

```ts
const why = e instanceof SyntaxError ? "json_invalido" : String((e as Error)?.message ?? e);
throw new Error(`triagem ilegivel [finish=${choice?.finish_reason ?? "?"} chars=${content.length} `
  + `choices=${data?.choices?.length ?? 0} provider=${data?.provider ?? "?"}]: ${why}`);
```

Publicar como v21 pelo MCP (58 KB cabe), com um mutante novo e uma linha no harness.

**MI2. O inventário de "todas" (K13.3) não está completo.** A ficha cita só a `unipile-admin` como fora do escopo. Há mais
duas que chamam o OpenRouter e não registram:

- **`gen-li-copy-preview`** (publicada, v14). O cabeçalho dela diz que é cópia "verbatim" do caminho do `gen-li-copy` e
  que "tem de ser atualizada junto". Desde a etapa A ela diverge: sem `max_tokens`, sem conferir `error` no corpo, sem
  registro. É uma bancada que não grava, então não perde mensagem. Mas é a ferramenta usada para testar prompt em
  modelo novo, e lá um 402 ou um corte vira "LLM sem campo útil" de novo.
- **O leitor local da skill de conexões** (`plugins/.../leitor/ob-cx-site.ts`, constante `OPENROUTER`).

Decidir e escrever na ficha e no `CREDENCIAIS.md` (a linha do OpenRouter não cita a preview): ficam fora, com o motivo, ou
a preview ganha o bloco comum.

### 🔵 Observações

- **O1. Primeira linha real.** Às 20:07 UTC, `ob_ia_chamadas` tinha 0 linhas. `ob-eng-scan-posts` v20 e
  `ob-profile-insights` v24 só rodaram com ids inexistentes (19:55:46). Na primeira rodada real, conferir:
  - uma linha por edge, com `acao`/`modelo`/`ref_id`;
  - nenhum `passo=registro_ia` nos logs;
  - o `tokens_out` da `ob-profile-insights`, que fecha a conta do `max_tokens`.
- **O2. O preview do `ob-li-engage` não registra** (RF-42, só leitura). Uma falha vista só no preview não abre aviso; a
  skill mostra na hora. Coerente.
- **O3. A `ob-profile-insights` ganhou timeout de 60 s** (o v23 não tinha) e espera a RPC do registro (`registrarSemQuebrar`
  pega exceção, mas não pendura). As duas coisas são melhoras ou neutras; registro aqui para quem ler o diff.
- **O4 (da B1), agora mais concreta.** O `ob-cx-ai` está em Haiku/Sonnet 5.5 com raciocínio, e o `saida_cortada` dele
  (configuração para ele) vai ao registro como `resposta_sem_campo` passageiro. Se o raciocínio comer o `MAX_TOKENS`,
  toda pessoa da rodada sai "sem saída útil" e nenhum aviso abre. Hoje a skill mostra isso a quem roda. Fica para a 13.7,
  como estava.

## ✅ Destaques positivos (B2)

- "Só registra" foi levado a sério. O harness roda os bytes do publicado anterior lado a lado com o espelho, em 18
  cenários × 3 edges, e compara retorno **e** pedido ao OpenRouter. Reproduzi os números.
- O bloco de registro é um só nas três edges, e `classificarOpenRouter`/`RE_*` são byte a byte os do bloco comum (o
  harness recorta e compara). Assim, uma única regra alimenta o aviso.
- A ficha explica e trata o detalhe do mutante antigo da `020` (bloco no fim do arquivo, chave ausente registrada antes das
  linhas originais), em vez de mudar o teste.
- `ref_id`, `acao` e `modelo` fora do formato ficam de fora sem derrubar a linha. O R6, que tinha sobrevivido, levou a
  endurecer a asserção.
- Na `ob-profile-insights`, o identificador saiu do 400 e a URL saiu do `posts_error`: dado de pessoa que ia para o
  `net._http_response` e foi encontrado sem ninguém pedir.
- O ensaio das cinco linhas no formato exato contra a RPC real, num bloco desfeito, prova o contrato edge × banco (MI7)
  sem gravar.

## Conformidade com padrões (B2)

| Padrão | Status |
|---|---|
| Publicado = espelho, LF, rollback = publicado anterior | ✅ |
| Comportamento das edges (sem caminho novo de erro, mesmo pedido) | ✅ |
| supabase-js `{error}`, nunca lança, sem `catch {}` mudo | ✅ |
| LGPD (registro, logs novos, `ref_id`) | ✅ / ⚠️ (MI1, anterior, no log do scan) |
| Avisos (texto em pt-BR com a ação certa, 🟢 só com prova) | ⚠️ (M1) |
| Testes (harness, mutantes, suítes antigas) | ✅ / ⚠️ (o aviso com as edges novas sem asserção) |

## O que o executor corrige sozinho

1. **MI1:** a linha do `String(e)` no `ob-eng-scan-posts`, a v21 pelo MCP, um mutante e o espelho.
2. **M1, a parte de texto:** a frase por edge no `ob_openrouter_alerts`; o texto do `pedido_recusado` para triagem; o
   `ref_id` nulo contado uma vez. Asserções com as quatro edges reais. Troca guardada por md5, rollback ensaiado.
3. **MI2:** o inventário na ficha e no `CREDENCIAIS.md`.

## Decisões da Karime (B2)

- **M1, fechamento:** para os códigos da conta, um `ok` de qualquer edge prova que voltou (mais simples, pode piscar com
  `ok` barato) ou manter por edge com o texto "só fecha quando a skill rodar de novo".
- **`pedido_recusado` vindo de triagem:** tirar da contagem ou avisar com texto próprio.
- **`gen-li-copy-preview`:** fica fora, com o motivo escrito, ou ganha o bloco comum.

## Veredito (B2)

**APROVADO COM OBSERVAÇÕES.** As duas edges no ar são o arquivo, e as duas prontas também são. As quatro fazem o que a
ficha promete, e as três que só registram respondem e pedem exatamente como antes. `ob-li-engage` v22 e `ob-cx-ai` v19
podem ser publicadas pela CLI como está na ficha.

O M1 não muda nada hoje (0 linhas, nenhuma falha), mas é o que a Karime vai ler no primeiro incidente fora da copy.
Corrigir antes de fechar a 13.4, junto com a MI1.

## Situação dos achados da B2 (executor, 21/12/2026)

Detalhes e provas na ficha, seção "Ajustes da review da B2 (14e)". As três decisões que esta review deixou para a Karime
foram **decididas por Claude em 21/12, revisáveis pela Karime**.

| Achado | Situação | Onde |
|---|---|---|
| M1 texto e fechamento do aviso | ✅ **corrigido** — migração `20261221202419` (`alertas_14e_openrouter_edges.sql`, `01a6ea4f…` = `statements[1]`): efeito por edge (`ob_openrouter_efeito`), "esperando" só com copy, limite 6/3 só na copy, "quando fecha" novo; detector `b6a79aac` e `ob_tick` `066a986c` iguais; suíte 32/32, mutantes 13/13, rollback ensaiado | ficha, 14e |
| M1 fechamento (decisão) | ✅ **decidido (D1):** falha da conta fecha com `ok` de qualquer edge depois da última falha; reabre se a edge falhar de novo; `modelo_indisponivel` por edge + modelo | ficha, 14e |
| M1 `pedido_recusado` de triagem (decisão) | ✅ **decidido (D2):** fora da contagem e do motivo; segue no registro | ficha, 14e |
| M1 `ref_id` nulo (cartão de voz) | ✅ **corrigido (D3):** não conta como pessoa | ficha, 14e |
| MI1 `String(e)` no `ob-eng-scan-posts` | ✅ **corrigido** — v21 publicada = espelho (`2a342f42…`), harness 1197/1197, mutantes S7/S8 mortos (42/42) | ficha, 14e |
| MI2 inventário | ✅ **documentado** — `gen-li-copy-preview` fica fora (prévia sem envio; diverge desde a etapa A, só afeta a mensagem da prévia), `unipile-admin` e o leitor local fora; `CREDENCIAIS.md` atualizado | ficha, 14e |
| O1 primeira linha real | 📝 aberto (sem chamada real até 20:40 UTC) | ficha |
| O2 preview sem registro | 📝 mantido (coerente) | — |
| O3 timeout de 60 s e espera do registro na `ob-profile-insights` | 📝 registrado | — |
| O4 corte por `max_tokens` no `ob-cx-ai` | 📝 **documentado**, tarefa seguinte | ficha, 14e |
| Asserções com as quatro edges reais | ✅ suíte 14e (fixtures de `ob-cx-ai`, `ob-profile-insights`, `ob-eng-scan-posts`, `ob-li-engage`) | `alertas_14e_openrouter_edges.test.sql` |

---

# Review da etapa C (13.7 e 13.8): documentos, suítes históricas e o reprocessamento das 4

**Revisor**: AI Code Reviewer
**Data**: 2026-12-21
**Escopo**: os documentos da 13.7 (`fase2/ALERTAS-MOTOR-RUNBOOK.md`, seção OpenRouter; `CREDENCIAIS.md`; `INDEX.md`; `CLAUDE.md`
da raiz; `tasks.md`), as quedas registradas das suítes 14c/14d, e a 13.8 (`motor/alertas_14f_reprocessar_4_networking.sql` e o
rollback, **não aplicados**), com os fatos de negócio levantados para a decisão.
**Status**: **APROVADO COM OBSERVAÇÕES**. O arquivo de ida da 13.8 está correto e pode ser aplicado com o "sim" da Karime.
O rollback precisa do ajuste M1 **antes**: hoje ele pode "desfazer" uma mensagem que já está a caminho da Unipile.

## Resumo da conferência

Os documentos batem com o banco e com as edges publicadas: md5, versões, jobid, agenda, limites, 18 peças, nomes de funções e
tabelas. As consultas prontas do runbook rodam e não trazem dado de lead. A exceção é a checagem de desempenho que o runbook
manda fazer depois de um patch (M2): ela não mede o que diz medir.

As 15 quedas das suítes históricas são todas explicadas por construção. Reproduzi seis delas contra o corpo vivo, com o
resultado que a D1, a MI3 e a MI4 preveem, e nenhuma esconde regressão.

O arquivo de ida da 13.8 cobre o que o `ob_tick` e a `gen-li-copy` exigem. Refiz o ensaio e ele deu o mesmo resultado: as 4
chegam ao "gerar a copy" e o rollback devolve tudo, salvo `updated_at`. O furo está no rollback (M1). Ele aceita o passo em
`copy_ready`, e entre o `ob_tick` mandar o envio e a `unipile-push` gravar `sent` há uma janela de até 5 min. Nessa janela o
rollback passa: põe a matrícula em `error`, e a mensagem sai mesmo assim. Provei a passagem num bloco desfeito.

Os dois fatos de negócio conferem. Falta contexto que muda a leitura deles (MI3): a 1ª mensagem foi só um "obrigado" de
18–21 caracteres, e a que falta é a que entra no assunto. O prompt dela diz que é "enviada logo após a conexão ser aceita".
E 331 das ~395 pessoas de cada campanha estão nas duas: ter recebido toques da outra campanha é o normal dessas campanhas, não
uma exceção destas 4.

## Como conferi (só leitura; nada gravado, nada postado, nenhuma chamada externa)

- **Corpos vivos** (`md5(prosrc)`, 21/12 ~21:50 UTC): `ob_engine_alerts` `b6a79aac…`, 18 peças pelo split `\n  union all\n`;
  `ob_alert_motivo` `732c54d2…`; `ob_openrouter_alerts` `af7f7d47…`; `ob_openrouter_alvo_prova` `f1fae8ef…`;
  `ob_openrouter_esperando` `34666f64…`; `ob_openrouter_config_limites` `3919bc94…`; `ob_tick` `066a986c…`;
  `ob_alert_digest` `d4773d05…`; `ob_alert_reconcile_v2` `10357d91…`; `ob_ia_freio` `c0f14c61…` (volatile). Todos como nos
  documentos.
- **Limites** (chamando as funções): saldo 7 / 2 / US$ 5 / 24 h / 7 dias / `dias_minimos_vermelho` 3; config 24 h / 7 dias
  / 2 pessoas; sonda 3 h / 3 leituras. Iguais ao runbook.
- **Crons**: 150 `ob_ia_saldo` `34 * * * *` → `ob_ia_saldo_kick()`; 38 `*/15`; 80 `5 12 * * 1-5`; 33 `ob_tick_linkedin`
  `1-59/2 * * * 1-5`; 34 `ob_tick_email` `*/2 * * * 1-5`. As últimas 5 rodadas do 150 `succeeded`, e o `ob_ia_saldo` tem
  duas linhas por hora (US$ 42,511749).
- **Edges** (`list_edge_functions`): `gen-li-copy` 49, `gen-email-copy` 26, `ob-profile-insights` 24, `ob-eng-scan-posts` 21,
  `ob-li-engage` 22, `ob-cx-ai` 19, `ob-ia-saldo` 1, `unipile-push` 45. Batem com o `INDEX.md`. Não refiz o md5 dos bytes das
  edges; as reviews A e B2 já o fizeram.
- **Consultas prontas do runbook**: rodei as oito. Todas rodam; as colunas citadas existem (`ob_ia_saldo`, `ob_ia_chamadas`,
  `ob_alert_fonte_rodada`). Saem só contagens, códigos, saldo e status do cron; `ob_openrouter_esperando()` devolve
  `(codigo, linkedin, email)`.
- **Desempenho**: `pg_stat_statements` de `ob_alert_reconcile_engine_v2`: 4.385 chamadas, média 10.039 ms, máximo 28.131 ms,
  ~15,6 mil blocos lidos do disco por chamada. Confirma a MI1 da B1 (cache frio em quase toda rodada, teto de 30 s).
- **Suítes históricas**: li as 15 asserções caídas. Num bloco desfeito, com fixtures em 2045 só em `ob_ia_chamadas` e
  `ob_ia_saldo`, reproduzi 14d-18, 14d-29, 14d-56/14c-46, 14c-03, 14c-21 e a 34 (`placar` abaixo).
- **13.8**: li o ramo LinkedIn do `ob_tick` vivo, a `gen-li-copy` (espelho v49), a `unipile-push` v45 (espelho de
  `origin/main`, PR #26), a `unipile-webhook` v42 publicada e `ob_stop_on_reply`. Refiz o ensaio num bloco que termina em
  `raise exception`, com o texto dos dois arquivos dentro e `md5` conferido.

## Respostas às perguntas

### 1. Documentação (13.7)

| Fato | Documento | Banco / edge | |
|---|---|---|---|
| detector `b6a79aac…`, 18 peças, peça 20 antes da 19 | runbook, `CLAUDE.md`, `INDEX.md` | `b6a79aac…`, 18 peças, ordem `…18, 20, 19` | ✅ |
| motivo `732c54d2…`, alerts `af7f7d47…` | `tasks.md`, `INDEX.md` | idem | ✅ |
| cron 150 `ob_ia_saldo` `34 * * * *` | runbook, `INDEX.md`, `CLAUDE.md` | idem, `ob_ia_saldo_kick()` | ✅ |
| limites (três funções) | runbook "Limites" | idem, coluna a coluna | ✅ |
| versões das edges | `INDEX.md`, `tasks.md` | `list_edge_functions` | ✅ |
| nomes: `ob_ia_chamadas`, `ob_ia_saldo`, `ob_ia_freio_sonda`, `ob_openrouter_*`, chaves `openrouter_saldo`/`openrouter_config:<código>`/`openrouter_sonda_parada`/`openrouter_checagem_falhou` | runbook | existem, com estes nomes | ✅ |
| saldo US$ 42,51 com `/credits` 200 | runbook, `CREDENCIAIS.md` | `ob_ia_saldo` id 3535 | ✅ |
| "detector vivo: 17 condições desde 06/11" | `INDEX.md` linha 92, coluna Peças | 18 desde 21/12 | ⚠️ MI4 |
| checagem de desempenho depois de um patch | runbook "Desempenho" | não mede a duração | ⚠️ M2 |

**Ordem dos rollbacks.** A ordem do runbook (14e → 14d → 14c → edges → 14b → 14) não é a cronológica inversa: a 14c–e
entraram entre as edges. Mas ela respeita as dependências:
- as 14c–e só mexem nos avisos, que nenhuma edge lê;
- as edges dependem de `ob_ia_chamada_registrar` e `ob_ia_freio`, da 14 e da 14b;
- a 14b e a 14 vêm depois das edges, como o runbook diz.

Uma nota: o rollback da 14 apaga as tabelas, mas as funções `ob_openrouter_*` da 14c–e ficam, só sem `EXECUTE`. Ficam
penduradas e inofensivas, porque o detector já não as chama depois do rollback da 14c. O runbook diz "e as funções": são as
`ob_ia_*`, não as `ob_openrouter_*`.

**O que acontece com a pessoa em cada falha (K13.2).** O runbook e o `CREDENCIAIS.md` batem com o código:
- LinkedIn: a falha da conta não soma `attempts` (`falharIA`: `conta ? {} : { attempts: +1 }`), e o freio grava `failed`
  "adiado" sem somar;
- e-mail: a edge desconta a tentativa;
- `pedido_recusado` soma: 6 tentativas no LinkedIn, 3 no e-mail;
- `ob-profile-insights`: a mensagem segue sem a análise.

O `CREDENCIAIS.md` diz que os e-mails de IA "não gastam tentativa". Não cita a corrida conhecida (MI3 da etapa A: 1
tentativa pode vazar); o runbook cita. Fica como observação, não como erro.

**Seguível por quem não escreveu o código?** Na maior parte, sim. A tabela "As chaves e o que fazer" diz por código o que
fazer, em linguagem direta. O que não se segue é o passo de desempenho (M2).

**"Aquecer não ajuda (cache frio)" bate com a MI1 da B1?** Sim. A MI1 mostrou que a lentidão é leitura fria em quase toda
rodada, também com o corpo antigo, e pediu para trocar "aquecer" pelo registro da margem. O runbook faz isso, com os números
de hoje: média 10 s, máximo 28,1 s, teto de 30 s. O que ficou errado foi a forma de conferir essa margem (M2).

### 2. Suítes históricas 14c/14d

Todas as 15 quedas são por construção. Nenhuma esconde regressão.

| Suíte | Asserção | O que esperava | Causa | Conferido no corpo vivo |
|---|---|---|---|---|
| 14d | 18 | `ok` de outra edge não fecha | D1 | ✅ `sem_credito` na `zzr-c` + `ok` na `zzr-c2` → nenhuma chave `openrouter_config` |
| 14d | 29 | duas edges sem crédito, uma volta, o aviso segue com a outra | D1: um `ok` depois da última falha resolve a conta inteira | ✅ nenhuma chave |
| 14d | 34 | `alvo_prova('sem_credito',…) = 'e'` | 14e devolve `'conta'` | ✅ `conta` |
| 14d | 56 · 14c 46 | ⚪ "1 de 2" | D1 | ✅ `resolvido \| O OpenRouter voltou a responder…` |
| 14d | 66 · 14c 55 | md5 do motivo `e502bb7d` / do detector com motivo antigo | md5 mudou | ✅ motivo `732c54d2` |
| 14c | 03, 11 | 🔴 com 2 dias de leitura | MI3: 🔴 pelo ritmo só com ≥ 3 dias | ✅ 03 reproduzida: 🟡 "No ritmo dos últimos 2,0 dia(s)…" |
| 14c | 16, 25 | `ok` de outra edge não fecha | D1 | (= 14d-18/29) |
| 14c | 18 | falha de 24 h exatas fora da contagem | M2 da 14d: pendente olha 7 dias, e a 14c espaça cenários de 2 em 2 dias | leitura: a 14d conta a falha de 24 h e as dos cenários vizinhos |
| 14c | 21, 22 | `pedido_recusado` 🟡 com 1 pessoa | MI4: a partir de 2 | ✅ 1 pessoa → nenhuma chave; 2 → `pedido_recusado=warn` |
| 14c | 50 | 🟢 com o mesmo pedido (`ref_id`) e texto "A mensagem recusada" | MI4: alvo = prompt, texto novo | leitura |

Placar do meu bloco (desfeito, 2045):

```
A(14d-18)=[openrouter_sonda_parada=warn] B(14d-29)=[openrouter_sonda_parada=warn]
C(14d-56)=[resolvido | O OpenRouter voltou a responder…] D(14c-03)=[warn: … No ritmo dos últimos 2,0 dia(s) …]
E(14c-21)=[openrouter_saldo=warn,openrouter_sonda_parada=warn] E2(2 pessoas)=[openrouter_config:pedido_recusado=warn,…]
alvo_prova=conta
```

O `sonda_parada`/`saldo` que aparece é do `p_agora` em 2045 sem leitura real da sonda, e não tem relação com os casos.

### 3. 13.8: ida, guarda, corrida, rollback

**O que o caminho de volta exige** (ramo LinkedIn do `ob_tick` `066a986c`, lido inteiro):
1. matrícula `active`/`waiting` com `next_run_at <= now()`, campanha fora de `paused`/`archived`/`completed`;
2. lead sem `do_not_contact`/`hard_bounced`;
3. conta atribuída e `li_senders.active`; janela `ob_li_in_window`;
4. `linkedin_url` não suprimida;
5. `li_outbox.attempts < 6`, `network_distance` preenchido e passo vencido (`days` 0 a partir de `connection_accepted_at`);
6. passo diferente de `sent`; diferente de `copy_ready` com `body_text` vazio → dispara a `gen-li-copy`; senão,
   `ob_li_budget` + `ob_li_reserve_action` → `unipile-push`.

A `gen-li-copy` v49 não confere status de nada. A `unipile-push` `message` só confere `step.status === 'sent'` e usa
`body.text ?? step.body_text ?? row.first_message`.

**Os campos bastam?** Sim. Estado atual das 4 (conferido):
- `li_outbox`: `li_running`, `current_step 2`, `network_distance` preenchido, `provider_id` e `unipile_chat_id`
  presentes, `locked_at` nulo;
- passo 2 `failed`, sem texto;
- `current_step_id = next_step_id`.

Com `attempts = 0`, o passo `pending` e a matrícula `active`/`next_run_at = now()`, o tick chega ao "gerar a copy". Fora
isso:
- **`copy_ready`**: não precisa; é o que a edge grava;
- **`next_attempt_at`**: não existe;
- **`error_reason` do outbox**: o 14f limpa, e nada o lê para decidir;
- **`enrollment_error`/`li_max_attempts`** em `ob_activities`: histórico; nada no tick nem nos avisos o relê para decidir.

**A guarda cobre tudo?** Cobre mais do que o tick exige: `unsubscribed`, resposta e campanha certa. Item a item:
- **Resposta.** `ob_stop_on_reply` **ignora matrícula em `error`**: não carimba `ob_enrollments.replied_at` nem grava
  atividade. Então o `e.replied_at` da guarda é cego para quem respondeu enquanto estava em erro. Quem cobre é o
  `lo.replied_at`, porque a `unipile-webhook` v42 grava `li_outbox.replied_at`/`li_replied` antes de chamar
  `ob_stop_on_reply`, qualquer que seja o status da matrícula. Conferi também por fora:
  - 0 eventos `linkedin_replied` em `outbound_events` pelo chat, pela URL ou pelo `provider_id`;
  - 0 linhas em `messages_received` das matrículas da mesma pessoa;
  - 0 `message_received` de entrada no `li_webhook_raw` desses chats;
  - 0 `li_outbox` com resposta para esses `provider_id`.
- **`block_company`.** Não está na guarda, e o `ob_tick` também não o lê. Mas `ob_block_scan_enrollments`/
  `ob_block_stop_enrollments` incluem `status = 'error'`: um bloqueio aplicado tiraria a matrícula de `error`, e a guarda
  abortaria. Hoje `is_blocked(…)` = falso para as 4.
- **Supressão.** `linkedin_url` está na guarda (a única que o tick lê no LinkedIn); 0 linhas de `ob_suppression` para elas.
  `do_not_contact`, `hard_bounced` e `unsubscribed` estão falsos.
- **A mesma pessoa em outra campanha.** Não está na guarda. Conferido à mão: cada uma tem 1 matrícula na outra Networking,
  `completed` (3) ou `expired` (1); nenhuma `active`/`waiting`; nenhuma resposta.

**Corrida com o tick entre a guarda e o update?** Não há. O tick só seleciona `active`/`waiting`, e as 4 estão em `error`
até o commit. Depois do commit o tick as pega normalmente. `FOR UPDATE` não é preciso contra o tick. A única escrita
concorrente possível é a `unipile-webhook` gravando uma resposta no `li_outbox` entre a leitura da guarda e o `UPDATE`
(milissegundos). Os `UPDATE` não reconferem `replied_at`; ver MI1, ajuste de uma linha.

**O rollback desfaz o que fez?** Antes da geração, sim. No meu ensaio, o estado voltou igual em tudo, **menos
`updated_at`**: o snapshot completo diferiu e o snapshot sem `updated_at` bateu (MI2). Depois da geração, ele não desfaz a
copy (documentado), e deixa `body_text` preenchido com o passo `failed`. **Pode rodar com a mensagem a caminho:** M1.

**Ensaio reproduzido** (21:53 UTC, 21/12, dentro da janela da conta; um bloco que termina em `raise exception`; executei o
`do $reproc$`/`do $desfaz$` de cada arquivo; `md5` = o trecho executável do arquivo, `4fd8fd1b…` e `5b86ba67…`, calculado
com Python sobre os bytes do disco):

```
t0 (antes) processed=3 would_send=1
depois do 14f: 4 × active / error_reason nulo / error_at nulo / vencida / attempts=0 / passo=pending
t1 (depois) processed=7 would_send=5          → +4, como na ficha (agora há 3 matrículas vencidas de outras pessoas)
rollback: snapshot completo igual? f · sem updated_at? t
fila do pg_net 0 → 0
B: rollback PASSOU com copy_ready em voo; depois: 4 × error passo=failed body_len=18
```

### 4. Fatos de negócio (só contagens e ids internos)

Conferidos:
- **Cadência e atraso.** Convite → mensagem 1 → mensagem 2 → fim, as duas com `days 0`. A mensagem 1 saiu em 23/11 (15:49,
  18:05, 18:05 e 22:39 UTC). Hoje faz **28 dias**.
- **As 4 na outra Networking.** `44f1bc04…`, `0b5f7bcb…` e `2c5244f7…` estão `completed`, com convite e as duas mensagens
  enviados (18/09, 01/10 e 21/09). `c614fb8f…` está `expired` (`invite_not_accepted_30d`, convite de 23/09). Nenhuma
  respondeu em nenhuma das duas.

O que mais a Karime precisa saber antes de decidir (MI3):
1. **A mensagem que falta é a principal.** A mensagem 1 é o template "obrigado" (`…-thanks-tpl-v1`, 18–21 caracteres). A 2 é
   a de IA (`…-msg-ai-v1`): "Esta é a que entra no assunto". Ou seja, hoje as 4 só receberam um "obrigado" e nunca a
   abordagem. O prompt começa com "Você escreve a segunda mensagem … **enviada logo após a conexão ser aceita**". Gerada
   agora, ela pode soar como se a conexão fosse de agora, quando já tem 4 semanas (aceite de 21/11 a 23/11).
2. **Ter recebido toques da outra campanha é o normal destas campanhas.** **331** das 392 (Rodrigo) e das 398 (Tiago)
   matrículas são de pessoas que estão nas duas. As 4 não são exceção. Para 3 delas, a mensagem que falta é a mesma
   abordagem de IA que o outro CTO já mandou em set/out (o mesmo prompt-base, outro remetente).
3. **Datas.** Aplicado fora da janela, sai às 9:00 ET do próximo dia útil. O motor não tem feriado: 24 e 25/12 contam. A
   decisão de mandar uma abordagem de networking na semana do Natal é de negócio.
4. **Os outros 2 erros dessas campanhas** (`a60190ac…`, `7b3e677e…`) são `lookup 422 [unknown]`, perfil inalcançável. Estão
   fora do 14f, e está certo que fiquem.

## Arquivos revisados (C)

| Arquivo | Status | Problemas |
|---|---|---|
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` (seção OpenRouter e nota) | ⚠️ | M2, MI5 |
| `CREDENCIAIS.md` | ✅ | — (observação O2) |
| `v2/implementacoes/INDEX.md` | ⚠️ | MI4 |
| `CLAUDE.md` (Health alerts) | ✅ | — |
| `motor/tasks/prd-alertas-acionaveis/tasks.md` | ✅ | — |
| `13_task.md` (Etapa C) | ⚠️ | MI2, MI3 |
| `motor/alertas_14f_reprocessar_4_networking.sql` | ✅ | MI1 |
| `motor/alertas_14f_reprocessar_4_networking_rollback.sql` | ❌ antes de aplicar o 14f | M1 |
| `alertas_14c/14d_*.test.sql` (cabeçalhos "histórica") | ✅ | — |

## Problemas encontrados (C)

### 🔴 Críticos

Nenhum problema crítico encontrado. Nada desta etapa está aplicado no banco.

### 🟡 Maiores

**M1. O rollback do 14f "desfaz" uma mensagem que já está a caminho da Unipile.**
`alertas_14f_reprocessar_4_networking_rollback.sql`, guarda (`los_status not in ('pending','failed','copy_ready')`).

O passo fica `copy_ready` entre o tick que manda o envio e a `unipile-push` que grava `sent`. Nesse tick o `ob_tick` faz
`net.http_post(... 'message' ...)` e `next_run_at = now() + 5 min`. O pg_net drena a fila em rajadas, ~2 min depois (lição
do `CLAUDE.md`), e a `unipile-push` não confere o status da matrícula nem o do passo (só `sent`).

Cenário: a Karime aplica o 14f, vê a primeira copy e decide voltar atrás. O rollback passa a guarda com `copy_ready`. A
matrícula vai a `error` e o passo a `failed`, mas o texto continua no passo e em `li_outbox.first_message`. A requisição
na fila sai e a mensagem chega à pessoa. A `unipile-push` então grava `sent` num passo de uma matrícula em `error`.

Provado num bloco desfeito: com o passo `copy_ready` e `next_run_at` + 5 min, o rollback **passou** e deixou
`body_len = 18` nas 4. Limpar só o `body_text` não basta: a `unipile-push` cai em `row.first_message`, que a `gen-li-copy`
sobrescreve com a mesma copy (e que, antes da geração, é o "obrigado").

Correção sugerida: recusar enquanto houver envio possível em voo, e mandar esperar e conferir.

```sql
-- na guarda do rollback, por matrícula:
if r.los_status = 'copy_ready' and (r.next_run_at > now()
     or exists (select 1 from net.http_request_queue q
                 where convert_from(q.body, 'UTF8')::jsonb ->> 'outbox_id' = r.loid::text)) then
  v_falha := v_falha || format(' [%s envio em voo: esperar 10 min e conferir se saiu]', r.id);
end if;
```

A guarda precisa selecionar `e.next_run_at` e `lo.id`. O cabeçalho deve dizer que, se abortar por envio em voo, a regra é
esperar ~10 min e rodar de novo: ou vira `sent` (não há o que desfazer), ou volta a ser desfazível. Vale também, depois do
rollback, levar o passo `copy_ready` a `pending` **com o texto apagado**. Sem isso, uma reativação futura faria o tick
mandar a copy velha sem gerar de novo: com `body_text` preenchido, o tick vai direto ao envio. E sem isso o 14f também não
pode ser rodado de novo, porque a guarda dele exige `body_text` vazio.

**M2. O passo de desempenho do runbook não mede a duração.** `ALERTAS-MOTOR-RUNBOOK.md`, "Desempenho e o 'aquecer depois do
patch'": "conferir a próxima rodada do cron 38 (`ob_alert_fonte_rodada` e `cron.job_run_details` do jobid 38) e, se passar de
~25 s, tratar…".
- `ob_alert_fonte_rodada` tem `source, ultima_rodada_em, abertos, transicoes`, sem duração.
- O cron 38 só enfileira `net.http_post` para a edge, então o `job_run_details` dele mede milissegundos de enfileiramento.

Quem seguir o runbook vai sempre concluir que está tudo bem, justamente no risco que o próprio texto descreve (máximo de
28,1 s para um teto de 30 s). Correção: apontar para onde a duração aparece.

```sql
select calls, round(mean_exec_time) media_ms, round(max_exec_time) max_ms
  from pg_stat_statements where query ilike '%ob_alert_reconcile_engine_v2%' and query not ilike '%pg_stat_statements%';
```

Ou ver o `execution_time_ms` da `ob-engine-alert` em `function_edge_logs`. E dizer que um `statement_timeout` aparece como
erro da edge, não do cron.

### 🟢 Menores

**MI1. Os `UPDATE` do 14f não reconferem a resposta.** A guarda lê `replied_at` sem trava e os `UPDATE` não o repetem. Se a
`unipile-webhook` gravar uma resposta no `li_outbox` nesses milissegundos, a matrícula volta a `active`. O
`ob_stop_on_reply` daquela resposta já foi ignorado, porque a matrícula estava em `error`, e o tick manda a mensagem 2 para
quem acabou de responder. A chance é ínfima, e a correção custa uma linha: `and replied_at is null` no `UPDATE public.li_outbox`
e no de `ob_enrollments`. A conferência de 4 linhas já existe e aborta tudo. `FOR UPDATE` não é preciso, porque o tick não
toca matrícula em `error`.

**MI2. "Estado idêntico ao de antes" vale só sem `updated_at`.** `13_task.md`, "Ensaio": o rollback devolve tudo, mas
`li_outbox.updated_at`/`li_outbox_steps.updated_at` mudam pelo gatilho. Meu snapshot completo deu `f` e o sem `updated_at`
deu `t`. Escrever "idêntico, salvo `updated_at`".

**MI3. Os dois fatos para a decisão estão certos, mas incompletos** (ver a resposta 4):
- a mensagem que falta é a abordagem, não um segundo toque;
- o prompt dela supõe "logo após a conexão ser aceita";
- 331 de ~395 pessoas estão nas duas campanhas, por desenho;
- 24 e 25/12 contam como dia útil.

Acrescentar na ficha, junto da pergunta à Karime.

**MI4. `INDEX.md` linha 92, coluna "Peças":** ainda diz "**detector vivo: 17 condições desde 06/11/2026 21:08 UTC**". A
mesma linha diz, mais adiante, "18 peças" desde 21/12. Trocar por "18 desde 21/12/2026 (a 20, OpenRouter); 17 de 06/11 a
21/12".

**MI5. A consulta "gasto/dia pela sonda" do runbook** faz `max(total_usage) − min(total_usage)` dentro de cada dia UTC.
Perde o intervalo entre a última leitura de um dia e a primeira do seguinte, e no 1º dia (21/12) cobre só 17:08–21:34. Não
é o método do aviso (soma das subidas ÷ intervalo coberto). Ou usar o `lag()` das subidas, ou escrever que é aproximado.

**MI6. A branch está atrás da `main`.** `origin/main` tem o PR #26 (`unipile-push` v28/v45), que também muda o `INDEX.md`.
O `git diff origin/main` desta etapa mostra o PR #26 como se fosse desfeito. Fazer rebase antes do PR e conferir a linha da
`unipile-push` no `INDEX.md`.

### 🔵 Observações

- **O1.** `ob_stop_on_reply`, `ob_stop_on_bounce`, `ob_stop_on_complaint` e `ob_unsubscribe_by_enrollment` ignoram matrícula
  em `error`. Para qualquer reprocessamento futuro (as 8 das Partner Network), a prova de "sem resposta" tem de vir do
  `li_outbox.replied_at`/`messages_received`, nunca do `ob_enrollments.replied_at`. Vale uma linha no cabeçalho do 14f.
- **O2.** `CREDENCIAIS.md` "não gastam tentativa" (e-mail): a corrida conhecida (1 tentativa pode vazar) está só no runbook.
- **O3.** Para o arquivo das 8: os prompts delas são Sonnet 4.6 e o `max_tokens` é 1024. Os 402 de 21/10 eram de reserva
  de 65.536 tokens; com o teto, o risco é outro, e a sonda mostra o saldo.

## ✅ Destaques positivos (C)

- A guarda do 14f é mais estrita que o tick (`unsubscribed`, resposta, campanha certa) e aborta tudo sem gravar.
  `get diagnostics` confere 4 linhas em cada `UPDATE`, e a atividade `enrollment_reprocessed` não leva dado de lead.
- O caminho de volta foi lido do corpo vivo, inclusive o backstop `attempts >= 6` que exige zerar o contador, e o ensaio
  com `ob_tick(true…)` antes e depois mostra o efeito pelo número (+4).
- O runbook diz o efeito de cada falha por edge e o que fazer por código, sem jargão. Corrige o "aquecer" da B1 e põe os
  limites com o nome da função onde mudam.
- As suítes 14c/14d foram rodadas do arquivo e marcadas históricas, com a lista das quedas no cabeçalho. A ficha corrige a
  própria previsão (a 29 e a 56 também eram da D1).

## Conformidade com padrões (C)

| Padrão | Status |
|---|---|
| Documentos conferidos contra o banco | ⚠️ (M2, MI4, MI5) |
| Prova de "nada gravado" (13.8) | ✅ |
| Rollback seguro | ❌ (M1) |
| LGPD (artefatos, consultas prontas) | ✅ |
| Testes (suítes históricas explicadas) | ✅ |
| LF / sem CR | ✅ (14f e rollback: 0 CR, 0 tab, sem espaço no fim) |

## O que o executor corrige sozinho

1. **M1:** a guarda de envio em voo no rollback, o passo de volta a `pending` sem texto (e `first_message` restaurado, ou
   documentado), um ensaio desfeito com `copy_ready` + `next_run_at` futuro → aborta, e um com `pending` → desfaz.
2. **MI1:** `and replied_at is null` nos dois `UPDATE` do 14f, e de novo o ensaio (o md5 dos arquivos muda).
3. **M2, MI4, MI5:** os textos do runbook e do `INDEX.md`.
4. **MI2, MI3:** a ficha, com os fatos novos na pergunta à Karime.
5. **MI6:** rebase antes do PR.

## Decisões da Karime (C)

- **13.8:** reprocessar as 4 sabendo que:
  - a mensagem que sai é a abordagem, escrita como "logo após o aceite", 4 semanas depois;
  - 3 delas já receberam essa mesma abordagem do outro CTO em set/out (o que é o padrão dessas campanhas);
  - pode sair na semana do Natal.

  Alternativa: deixar as 4 em `error`, e a cadência delas termina no "obrigado".
- Se sim: aplicar **depois** do M1, dentro da janela (9–19 ET, seg–sex), e conferir em ~10 min.

## Veredito (C)

**APROVADO COM OBSERVAÇÕES.** Os documentos estão certos no que dizem do banco e das edges, salvo o passo de desempenho
(M2) e uma linha velha do `INDEX.md`. As suítes históricas caem só pelo que mudou de propósito. O 14f de ida está correto e
foi reproduzido. O rollback precisa da guarda de envio em voo (M1) antes de o 14f ser aplicado, porque é justamente nos 10
minutos depois de aplicar que alguém pensaria em voltar atrás.

## Situação dos achados da C (executor, 21/12/2026)

Nada aplicado, nenhuma gravação no banco: os dois arquivos do 14f foram ensaiados de novo num bloco que termina em `raise
exception` (22:03:26 UTC, montado por Python sobre os bytes do disco). md5 novos: ida **`60fb6b57a1b1b278c40c1ce49b555181`**
(9.849 bytes), rollback **`79a1d94e8ce42a73c6bb028eee726e7d`** (6.543 bytes), LF, 0 CR. Detalhes em `13_task.md`, 13.8.

| Achado | Situação | Onde |
|---|---|---|
| M1 rollback com envio em voo | ✅ **corrigido** — o rollback trava as 4 (`for update`) e aborta se houver requisição na fila do pg_net citando o `li_outbox` ou `next_run_at` nos próximos 6 min ("esperar ~10 min e rodar de novo"); `copy_ready` desfazível volta a `pending` **sem texto**; o 14f aceita passo `pending` sem texto (pode rodar de novo). Ensaio: A (o cenário da review: `copy_ready` + texto + `next_run_at` +5 min) **abortou** nas 4; A2 (requisição na fila, desfeita) abortou só a dela; B (copy, nada em voo) **limpou** e o 14f rodou de novo; C igual ao de antes sem `updated_at`. `first_message` fica com a copy gerada — **documentado** no cabeçalho (sem efeito: o tick gera de novo antes de enviar) | `alertas_14f_reprocessar_4_networking_rollback.sql` |
| M2 desempenho que não mede | ✅ **corrigido** — o runbook usa `pg_stat_statements` de `ob_alert_reconcile_engine_v2` (rodada às 22:05: 4.386 chamadas, média 10.041 ms, máx. 28.131 ms) e o `execution_time_ms` da `ob-engine-alert` em `function_edge_logs` (rodada: 20:15–22:00, 200, 5,1–19,9 s); diz que `ob_alert_fonte_rodada`/`job_run_details` não medem duração e que o `statement_timeout` aparece como 500 da edge | runbook, "Desempenho" |
| MI1 `replied_at` nos UPDATE | ✅ **corrigido** — `and replied_at is null` nos UPDATE de `li_outbox` e `ob_enrollments`; guarda nova por `li_outbox.replied_at` da pessoa (matrículas dela ou mesmo `provider_id`) e `messages_received` (O1) | 14f |
| MI2 "idêntico" | ✅ **corrigido** — "idêntico ao de antes, exceto `updated_at`" (e o ensaio 2 mostra os dois: sem `updated_at` t, com f) | `13_task.md` |
| MI3 contexto da decisão | ✅ **corrigido** — mensagem 1 = "obrigado", a que falta é a abordagem; "logo após a conexão ser aceita"; 331 de ~395 nas duas; 24 e 25/12 dia útil; alternativa de deixar em `error` | `13_task.md`, 13.8 |
| MI4 `INDEX.md` 17 condições | ✅ **corrigido** — "18 condições desde 21/12/2026 18:20 UTC (a 20, OpenRouter); 17 de 06/11 a 21/12" | `INDEX.md` linha 92 |
| MI5 gasto/dia | ✅ **corrigido** — a consulta usa o método do aviso (soma das subidas de `total_usage` por `lag()`), com a nota do 1º dia; rodada: 21/12 US$ 0,0002 em 5 leituras | runbook, consultas prontas |
| MI6 branch atrás da `main` | 📝 **fica com o orquestrador** (rebase antes do PR, conferindo a linha da `unipile-push` no `INDEX.md`) | — |
| O1 resposta de quem está em `error` | ✅ **documentado** no cabeçalho do 14f e coberto pela guarda nova | 14f |
| O2 corrida do e-mail no `CREDENCIAIS.md` | 📝 mantida só no runbook | — |
| O3 as 8 da Partner Network | 📝 registrada (Sonnet 4.6, `max_tokens` 1024) para o arquivo delas | `13_task.md` |
