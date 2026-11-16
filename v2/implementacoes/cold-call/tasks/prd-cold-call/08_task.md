# Tarefa 8.0: Alerta por pedido sem retorno e fecho de quem o Apollo omitiu (pedido do dono, 16/11/2026)

**Status:** executada em 16/11/2026 — migração `022` no ar e espelhada, suíte `023` **20/20** rodada do arquivo, os 11 pendentes fechados, cron `ob_cold_call_enrich_omitidos` ativo. Review aprovado com observações ([`08_task_review.md`](08_task_review.md)), **tratado no mesmo dia**: migração `024` (vigia do fecho e prova de retorno), suíte `023` **27/27**, `011` e `016` ajustadas — ver "Tratamento do review", no fim. **Sem commit.** Decisão D42 em [`contexto-e-decisoes.md`](contexto-e-decisoes.md). Registro vivo na seção "Tarefa 8.0" do [`README.md`](../../README.md).

## O que foi pedido

O alerta `cold_call_enrich:pendente_48h` (ramo 1 de `ob_cold_call_enrich_alerts()`, corpo da `017`) abria quando **qualquer** linha de `ob_cold_call_phone_enrich` ficava `pending` de 48 h a 7 dias e dizia que o webhook não tinha recebido o retorno. Diagnóstico (conferido de novo nesta tarefa): o webhook está saudável; o Apollo às vezes **omite** uma pessoa do retorno e devolve as outras do mesmo pedido. O alerta aberto em 15/11 vinha do pedido de 13/11 13:17 UTC (8 linhas, 1 pendente). O dono aprovou mudar a regra:

- **(a)** alertar só quando um **pedido inteiro** (`apollo_request_id`) fica sem retorno; linha sem `apollo_request_id` conta como pedido próprio; texto que diga a verdade; ramos 2 e 3 byte a byte iguais; `ob_engine_alerts()` intocado (prova por md5).
- **(b)** fechar sozinho quem o Apollo omitiu: `pending` há mais de 1 h num pedido com outra linha resolvida → `not_found`, `resolved_at = now()`, `error_reason = 'apollo_omitiu'`, sem mexer em `attempted_at`, `attempts`, `credits_est` e sem alterar o CHECK de status. Função plpgsql nova (`p_dry_run` verdadeiro por padrão, só contagens, só `service_role`) num cron horário num minuto livre. Backfill dos pendentes atuais autorizado, depois de simular.

## Fatos medidos antes (16/11, ~13:00–13:25 UTC; só contagens)

| | |
|---|---|
| Linhas em `ob_cold_call_phone_enrich` | 438: 412 `found`, 15 `not_found`, **11 `pending`** |
| Com `apollo_request_id` | 385 (só a tentativa `pending` grava um id; as outras gravam o que a edge manda, nulo) |
| Pendentes | 11, em **8** pedidos, de 15/10 01:27 a 13/11 13:17; **todos** com outra linha do mesmo pedido resolvida (`found`/`not_found`); 0 sem `apollo_request_id` |
| Pedidos inteiros sem retorno | **0** |
| Tempo do retorno (374 linhas com `apollo_request_id` resolvidas, `resolved_at − attempted_at`) | mediana 9,4 s · p90 89 s · **máximo 284 s (4,7 min)** |
| Corpo vivo de `ob_cold_call_enrich_alerts` | `md5(prosrc)` `ecc63749bd083bd4ea25751e7dde4cae` = corpo do arquivo `017` (3.322 bytes) |
| `ob_engine_alerts()` | `85efb7fe788471b59bcbeeb408e77154` (o do motor desde 06/11, com o ramo 19) |
| Estado do alerta | `ob_alert_state`: `cold_call_enrich:pendente_48h` aberto desde 15/11 13:30 (`warn`, nível avisado 1) |

## O que foi feito

### Decisões de execução

1. **Limiares.** Alerta: pedido inteiro `pending` há mais de **2 h** (e menos de 7 dias, como antes). Fecho: omitido `pending` há mais de **1 h**. Com o pior retorno visto em 4,7 min, 1 h dá ~12× de folga; 2 h deixa o alerta acima do fecho e ainda avisa no mesmo dia da execução das 13:17 UTC.
2. **"Pedido sem retorno" = todas as linhas do pedido em `pending`** (`bool_and(status = 'pending')`, agrupando por `apollo_request_id`, ou por `pk` quando ele é nulo). Como só a tentativa `pending` grava o `apollo_request_id`, isso equivale a "nenhuma linha do pedido foi resolvida pelo retorno".
3. **Prova de retorno para o fecho** = outra linha do mesmo pedido em `found` ou `not_found`, **que não seja um fecho desta função** (`error_reason is distinct from 'apollo_omitiu'`). Assim um fecho nunca serve de prova para outro.
4. **Chave nova**, `cold_call_enrich:pedido_sem_retorno`, em vez de manter `pendente_48h`: o significado mudou e o nome "48h" mentiria. Efeito: a `pendente_48h` deixa de ser emitida e o cron 38 a fecha; a nova só abre com pedido inteiro sem retorno. Severidade `warn`, como antes.
5. **Segundo escritor.** `ob_cold_call_phone_apply` não serve para o fecho sem mudar o que ela faz: o evento `tentativa` grava `attempted_at = now()`, soma `attempts` (fora do caso "em voo") e regrava `apollo_request_id` com o que a edge manda (nulo fora do `pending`). A função nova é o segundo escritor de `ob_cold_call_phone_enrich`, restrita à transição `pending` → `not_found` e às colunas `status`, `resolved_at`, `error_reason`.
6. **Prazo de nova tentativa não muda.** Em `ob_cold_call_enrich_candidates` (`017`, md5 `ae187638…`, intocada), `pending` cai em `pendente` e `not_found` em `tentado_no_prazo`, os dois por `attempted_at > now() − p_retry_days` (90 dias). Como `attempted_at` fica intacto, a pessoa volta a ser elegível no mesmo dia em que voltaria.
7. **Cron no minuto 41**, todos os dias (o retorno pode chegar a qualquer hora). Listados os jobs de `cron.job`: o 41 não é usado por nenhum job horário (vizinhos: `ob_eng_tick` no 39, `ob_drain_email` no 43); fora de :00/:15/:30/:45 ± 2. Os ticks do motor (`*/2` e `1-59/2`) ocupam todo minuto de dia útil e não tocam esta tabela; o job é só SQL (sem `pg_net`).

### Banco — migração `022`

`ob_cold_call_022_pedido_sem_retorno`, versão `20261116132625`, aplicada às 13:26 UTC pelo `apply_migration`. Espelho [`022_ob_cold_call_pedido_sem_retorno.sql`](../../022_ob_cold_call_pedido_sem_retorno.sql). O corpo novo do alerta foi **gerado** a partir do texto da `017` (troca só do ramo 1 e uma linha no `declare`), para os ramos 2 e 3 saírem byte a byte.

| Objeto | md5 do `prosrc` |
|---|---|
| `ob_cold_call_enrich_alerts()` (`stable`, `security definer`, mesma assinatura) | `ecc63749…` → **`d6f3b40491e723c92e683c48947790dc`** (4.109 bytes) |
| trecho dos ramos 2, 3 e do tratamento de erro (de `  -- 2) as duas` ao fim) | `6d312256c965b8d2f8df22b3e116d5d3` na `017` **e** na `022` |
| `ob_cold_call_enrich_fecha_omitidos(p_dry_run boolean default true)` (`volatile`, `security definer`, `search_path=public`; `execute` só para `postgres` e `service_role`) | **`8db3644f60293185e3a8ab8ef55e1373`** |
| cron `ob_cold_call_enrich_omitidos` | jobid **147**, `41 * * * *`, `select public.ob_cold_call_enrich_fecha_omitidos(false)`, ativo |
| `ob_engine_alerts()` | `85efb7fe…` antes e depois (**não tocado**) |
| `ob_alert_motivo`, `ob_cold_call_phone_apply`, `ob_cold_call_enrich_candidates` | `87741e39…`, `69303fa5…`, `ae187638…` antes e depois |

A função de fecho devolve só `{dry_run, fechados, pedidos, mais_antigo_horas, pendentes_restantes}`: nenhum identificador de pessoa.

## Provas

| Prova | Como | Resultado |
|---|---|---|
| Corpo vivo = `017` antes de mexer | `md5(prosrc)` × corpo extraído do arquivo | `ecc63749…` nos dois |
| Todos os 11 se encaixam na regra | consulta de leitura com o predicado do fecho | 11 de 11, em 8 pedidos |
| Ensaio antes de aplicar | um `do` com o texto da `022` e o da `023` em literais, `execute` dos dois, erro proposital no fim; md5 dos textos calculado pelo Postgres | md5 da `022` = arquivo (`264d6afa…`). 1ª rodada: falha da suíte na asserção 16 (`"char" \|\| text`); 2ª: 19/20, a 02 com o trecho esperado 1 caractere mais longo — defeitos da suíte, corrigidos no arquivo. Depois do ensaio: 0 funções novas, 0 cron novo, 0 linhas `zz-teste-`, corpo vivo ainda `ecc63749…` |
| Aplicado = arquivo | `supabase_migrations.schema_migrations` | um statement, `md5(statements[1])` = `264d6afad160da831bf748d0b4330589` = `md5sum` do arquivo (10.684 bytes, LF) |
| Suíte do arquivo, depois de aplicar | `023` em literal dentro de um `do` que devolve o `md5` do texto executado | **20 de 20**, md5 `6a3ab1d2262a87f97ca685e2f37fec7a` = `md5sum` do arquivo |
| Rollback | o trecho do `022_rollback_…` entre `begin` e `commit` executado num `do` desfeito | `ob_cold_call_enrich_alerts` voltou a `ecc63749…`; função e cron sumiram; `ob_engine_alerts` `85efb7fe…`; md5 do trecho `5ea32943…` = arquivo (sem a quebra final); nada ficou |

### Suíte `023` (fixture fictícia `zz-teste-`, sem lead, sem `people`; as linhas reais `pending` neutralizadas dentro do bloco desfeito)

| # | Caso | Resultado |
|---|---|---|
| 01–03 | pedido inteiro pendente de 3 h abre `pedido_sem_retorno` (`warn`, notifica); conta A (3 pessoas) + D (sem `apollo_request_id`) = "2 pedido(s) … (4 pessoa(s))"; B (1 omitido), C (30 min), E (1 h), F (8 dias) e G (só um fecho como prova) ficam fora; o texto diz que o pedido não voltou e que o webhook pode ter parado; `pendente_48h` não existe mais | OK |
| 04 | `ob_engine_alerts()` (ramo 19) entrega a chave nova | OK |
| 05–07 | simulação (sem argumento e com nulo): 1 omitido em 1 pedido, só contagens, nada gravado | OK |
| 08–10 | fecho real: só o b3 (90 min, pedido que voltou) vira `not_found`/`apollo_omitiu`, `resolved_at = now()`; `attempted_at`, `attempts` (2), `credits_est` (7) e os ids intactos; ninguém mais muda (pedido inteiro, 30 min, sem request id, prova só de fecho) | OK |
| 11 | segunda execução real: 0 | OK |
| 12 | webhook atrasado para a linha fechada = `ja_resolvido` (o risco, ver abaixo) | OK |
| 13 | o omitido de 30 min é fechado quando passa de 1 h | OK |
| 14–15 | depois do fecho o alerta segue só com A e D; um retorno em A e D resolvido fazem o alerta sumir | OK |
| 16–20 | corpo e trecho dos ramos 2/3 por md5, atributos e assinatura; motor e funções vizinhas intocados; permissões (`anon`/`authenticated` sem `execute`); cron; nenhum outro cron no minuto 41 | OK |

### Números antes e depois (produção)

| | Antes | Depois |
|---|---|---|
| Simulação 13:26:31 | `fechados` 11, `pedidos` 8, `mais_antigo_horas` 779, `pendentes_restantes` 0 | — |
| Real 13:26:35 | — | `fechados` 11, `pedidos` 8, `pendentes_restantes` 0 |
| Por status | 412 `found` · 15 `not_found` · **11 `pending`** | 412 `found` · 15 `not_found` · **11 `not_found`/`apollo_omitiu`** · **0 `pending`** |
| Impressão digital das 11 (`pk`, `attempted_at`, `attempts`, `credits_est`, `apollo_request_id`, `apollo_person_id`) | `78ecf3e8e9a92257f028f6244c2a5ca0` | `78ecf3e8e9a92257f028f6244c2a5ca0` |
| `ob_cold_call_enrich_alerts()` | emitia `pendente_48h` | **nenhuma linha** (ramo 1 vazio; ramos 2 e 3 também vazios) |
| `ob_alert_state` (cold call) | `pendente_48h` aberto | vazio: o cron 38 registrou `recover` às **13:30:03**, classe `resolvido`, postado |

Nada foi postado no Discord por esta tarefa nem a edge de alertas foi chamada: o `recover` das 13:30 é a rodada normal do cron 38.

## Riscos e o que não foi feito

1. **Texto do 🟢 de 13:30 impreciso.** O motivo vem de `ob_alert_motivo` (motor, não alterado): "O retorno do Apollo chegou para os pedidos pendentes." Os pedidos saíram de `pending` pelo fecho dos omitidos, não por retorno. A `022` foi aplicada e o fecho rodado antes das 13:30 de propósito: depois, o motivo seria "Encerrado sem prova de solução: ainda há pedido de telefone pendente; a checagem do cold call pode ter falhado", também falso. **Proposta (motor, decisão do dono):** um ramo em `ob_alert_motivo` para `cold_call_enrich:pedido_sem_retorno` (🟢 se o pedido ganhou uma linha resolvida depois da abertura; ⚪ "passou de 7 dias sem retorno" se não). Sem ele, a chave nova fecha com o genérico ⚪ "A condição deixou de aparecer, sem prova de solução." — nunca mente, mas não explica.
2. **Retorno atrasado se perde.** Se o Apollo mandar o retorno de uma pessoa depois do fecho, `ob_cold_call_phone_apply` o trata como reentrega (`ja_resolvido`), a edge responde 202 e o Apollo não reenvia: o número (já cobrado, se celular) se perde até a nova busca em 90 dias. Margem: 1 h contra 4,7 min. Provado pela asserção 12.
3. **Corrida com o webhook.** O `UPDATE` reconfere `status = 'pending'` na linha que trava (um retorno que chegou antes ganha). Um retorno com várias pessoas e o fecho podem, em tese, travar linhas em ordens diferentes; o Postgres aborta um dos dois e o cron tenta de novo na hora seguinte. Não observado e não testado (exigiria duas sessões).
4. **Pedido inteiro sem retorno continua `pending` 90 dias** (pendência 3 do README): o alerta avisa de 2 h a 7 dias e depois fecha sem o telefone. Reduzir o prazo custa crédito — com o dono.
5. **`016` virou registro histórico** para o ramo 1 (os casos que esperam `pendente_48h`); não foi reescrita. A `023` prova o ramo 1 de hoje e os ramos 2 e 3 por md5.
6. **Primeira execução do cron** conferida em `cron.job_run_details`: 16/11 13:41:00 UTC, `succeeded`, 0,12 s; nada a fechar (412 `found` · 15 `not_found` · 11 `not_found`/`apollo_omitiu` · 0 `pending`, os mesmos de antes); `ob_alert_state` sem chave do cold call.
7. **Review:** o `execute_task.md` pede o agente `task-reviewer`; nesta execução o review fica com quem orquestra (sessão principal), em subagente separado.

## Rollback

[`022_rollback_ob_cold_call_pedido_sem_retorno.sql`](../../022_rollback_ob_cold_call_pedido_sem_retorno.sql) (não aplicado; ensaiado num bloco desfeito): confere que o corpo vivo é `d6f3b404…`, tira o cron, apaga `ob_cold_call_enrich_fecha_omitidos` e recria o corpo da `017` (`ecc63749…`). As 11 linhas fechadas ficam fechadas; reabri-las faria `pendente_48h` voltar a abrir por elas (o `update` que reabre está no arquivo, comentado).

## Arquivos

- Novos: `022_ob_cold_call_pedido_sem_retorno.sql`, `022_rollback_ob_cold_call_pedido_sem_retorno.sql`, `023_ob_cold_call_pedido_sem_retorno.test.sql`, este arquivo; no tratamento do review, `024_ob_cold_call_vigia_fecho_omitidos.sql` e `024_rollback_ob_cold_call_vigia_fecho_omitidos.sql`.
- Alterados no tratamento do review: `023` (casos 21–27, md5 de corpo da `024`), `022_rollback_…` (guarda), `011_ob_cold_call_enrich_acompanhamento.sql`, `016_ob_cold_call_enrich_alertas.test.sql` (marcada como histórica), `README.md`, `CLAUDE.md`, `../INDEX.md`, `../fase2/ALERTAS-MOTOR-RUNBOOK.md`.
- Alterados: `README.md` e `CLAUDE.md` da pasta, `contexto-e-decisoes.md` (D42 e item 20), `tasks.md`, `../INDEX.md` (cron e lista de migrações), `../fase2/ALERTAS-MOTOR-RUNBOOK.md` (linha da chave nova na tabela de motivos).

## Tratamento do review (16/11/2026, ~13:50–14:10 UTC)

Review: [`08_task_review.md`](08_task_review.md), **aprovado com observações** (0 críticos, 2 major, 8 minor, 7 decisões para o dono). Tratado a pedido da sessão principal, com o mesmo rito: ensaio desfeito antes, `md5(statements[1])` × arquivo, suíte do arquivo com o placar no `postgres_logs`. Sem commit.

| Achado | O que foi feito |
|---|---|
| **M1** — o fecho não tem vigia | Migração **`024`**: ramo **1b** em `ob_cold_call_enrich_alerts()`, `cold_call_enrich:fecho_omitidos_parado` (`warn`): linha `pending` há mais de **3 h** num pedido em que outra linha já saiu de `pending`. 3 h porque o cron roda de hora em hora e só fecha depois de 1 h: o omitido sai entre 1 h e 2 h; com 3 h, ao menos uma rodada falhou. Aceita qualquer irmã resolvida, então também acusa o caso G (irmã só `apollo_omitiu`) e o fecho à mão. O ramo 1, os ramos 2 e 3 e o tratamento de erro ficaram byte a byte (md5 dos trechos `f6c6a0d3…` e `6d312256…`). |
| M1, cenário 1 — erro nosso por linha vira `apollo_omitiu` | **Não resolvido: risco residual documentado** (cabeçalho da `024`, README, abaixo). Distinguir exige marca na linha por `ob_cold_call_phone_apply` ou pela edge — mudança em função que produção chama (D3). Sinal disponível: `apollo_omitiu_24h` e `taxa_omissao_pct` na §1 da `011`. |
| **M2** — a `011` conta os omitidos como "Apollo sem telefone" | `011` (consultas, não migração): §1 com `pedidos_sem_retorno` e `omitidos_sem_fecho` (as duas regras dos alertas) no lugar de `pendentes_48h`; `apollo_sem_telefone` sem os omitidos; `apollo_omitiu`, `apollo_omitiu_24h` e `taxa_omissao_pct` à parte; `taxa_sucesso_pct` sem os omitidos; comentário com a regra nova. §2 inclui `apollo_omitiu` (com `ultimo_fecho`), §2b nova (rodadas do cron 147), §5 nova (tempo do retorno, sem `apollo_omitiu`: m7). Rodadas contra o banco às ~14:06: 438 tentadas, 0 pendentes, 0 pedidos sem retorno, 0 omitidos sem fecho, 412 com telefone, **15** Apollo sem telefone (eram 26 na versão antiga), **11** omitidos (11 nas últimas 24 h), taxa de sucesso **96,5%** (era 94,1%), taxa de omissão **2,8%**; §5: 381 linhas, p50 9,5 s, p90 89 s, máximo 284 s. md5 do arquivo `863da15cd8f4d45b638f59a50c6c0eb7`. |
| **m1** — a `016` falha casos do ramo 1 | **Marcada como registro histórico no próprio arquivo** (cabeçalho e um comentário em cada caso), não reescrita. Motivo: rodada hoje ela falha em **quatro** casos por desenho — 2, 10 e 19 (esperam `pendente_48h`) e o **11**, que o review não contou: compara o motor sem o ramo 19 com o md5 da `engajamento/033` (`684c0890…`), e o motor mudou em 06/11 (o recorte hoje dá `ce037b36…`). E ela tem `DELETE`, que o `execute_sql` do MCP recusa: reescrita, ela não poderia ser rodada daqui, e uma suíte "verde" que nunca rodou seria pior que uma marcada. Os casos de hoje estão na `023` (inclusive o `checagem_falhou`, caso 27). md5 `4c840436a5eda61a63479a34b3a855e2`. |
| **m2** — rollback confere só em comentário | Guarda `do $guarda$ … raise exception` logo depois do `begin` nos dois rollbacks: o da `022` aborta se o vivo não for `d6f3b404…`/`8db3644f…` (logo, aborta com a `024` no ar); o novo da `024` aborta se não for `84da0f99…`/`0bfb6be7…`. |
| **m3** — cabeçalhos | `cold-call/CLAUDE.md` (`01_task.md`…`08_task.md`, migrações até a `024`) e `INDEX.md` ("tarefas 1.0 a 8.0", 18 migrações, a `_024`). |
| **m4** — a prova de retorno é o estado | **Decidido: prova = irmã `found`/`not_found` com `error_reason` nulo.** Dá para distinguir por construção: numa linha com `apollo_request_id`, só o webhook resolve deixando `error_reason` nulo (`ob_cold_call_phone_apply` zera o campo); o fecho grava `apollo_omitiu`; a tentativa só grava id no `pending`. Em 16/11: 381 provas, todas com `error_reason` nulo, 0 com outro motivo e 0 com `resolved_at <= attempted_at` — o resultado de hoje não muda (simulação: 0). A regra do tempo (`resolved_at < attempted_at + 1 h`) foi descartada: um retorno real atrasado deixaria de servir de prova, e o vigia acusaria o pedido para sempre. Convenção nova, no README e no comentário da função: **fecho à mão grava um `error_reason`** (ex.: `fechado_a_mao`). |
| m5 — deadlock fecho × retorno atrasado | Registrado como variante do risco residual de M1 (README). |
| **m6** — lacunas da `023` | Casos 21–27: pedido de **uma** pessoa omitida (abre `pedido_sem_retorno`, D4), vigia de 4 h (abre) e de 2 h (não), G com 3 linhas e K (irmã fechada à mão com motivo) no vigia e fora do fecho, fecho real com a prova nova, `checagem_falhou` com as chaves de hoje. A 20 agora diz "minuto 41 literal" e cita o `ob_tick_linkedin` (`1-59/2`). Fixture G passou de 3 h para 150 min (estava exatamente no limite estrito de 3 h do ramo 1b). Os md5 de corpo das asserções 16 e 18 passaram aos da `024`. |
| **m7** — `resolved_at` do fecho contamina medidas | README ("Os limites") e §5 da `011`: excluir `apollo_omitiu`. |
| **m8** — texto | "na manhã" → "no mesmo dia" (15:17–15:30 UTC); "anula `apollo_request_id`" → "regrava com o que a edge manda (nulo fora do `pending`)", no README e aqui. |
| **D4, D5** | **Não mudados; documentados** (README e aqui): pedido de uma pessoa só é indistinguível de webhook parado e abre o alerta (caso 21 fixa isso); o limiar de 2 h fica. |
| D1, D2, D3, D6 | **Não feitos** (instrução da sessão principal): ficam com o dono. D7 (commit) também. |

### Banco — migração `024`

`ob_cold_call_024_vigia_fecho_omitidos`, versão `20261116140212`, aplicada às 14:02 UTC. Espelho [`024_ob_cold_call_vigia_fecho_omitidos.sql`](../../024_ob_cold_call_vigia_fecho_omitidos.sql), gerado a partir do texto da `022` (inserção do ramo 1b antes do ramo 2; troca do predicado da prova nas duas cópias e do comentário da função de fecho). Rollback [`024_rollback_ob_cold_call_vigia_fecho_omitidos.sql`](../../024_rollback_ob_cold_call_vigia_fecho_omitidos.sql) (não aplicado).

| | md5 |
|---|---|
| arquivo = `md5(statements[1])` | `e9b53139c340e18ede4941f346972810` (12.177 bytes, LF) |
| `ob_cold_call_enrich_alerts()` | `d6f3b404…` → **`84da0f99c5a299ea235a74bb2fe3ea16`** (5.786 bytes) |
| trecho até `  -- 1b) ` | `f6c6a0d3297b0183f096e361f509e368` = o corpo da `022` até o ramo 2 |
| trecho de `  -- 2) as duas` ao fim | `6d312256c965b8d2f8df22b3e116d5d3` (= `017` = `022`) |
| `ob_cold_call_enrich_fecha_omitidos(boolean)` | `8db3644f…` → **`0bfb6be72f33d3ebdb336eef286504a9`**; ACL igual (`postgres`, `service_role`) |
| `ob_engine_alerts` · `ob_alert_motivo` · `ob_cold_call_phone_apply` · `ob_cold_call_enrich_candidates` | `85efb7fe…` · `87741e39…` · `69303fa5…` · `ae187638…` (iguais) |
| `023` (arquivo) | `c2217a790771c041084d727fa2b37f8c` |
| `022_rollback_…` (com a guarda) | `3f8d28b5df4352f2e25712008273dc6f`; trecho entre `begin` e `commit` `6d0806f6…` |
| `024_rollback_…` | `65b15cdcad7780b4b04588029b3077ec`; trecho entre `begin` e `commit` `578a6335…` |

### Provas (placar no `postgres_logs`)

| Quando (UTC) | O quê | Resultado |
|---|---|---|
| 14:01:28 | Ensaio: texto da `024` + texto da `023` num `do`, `execute` dos dois, erro proposital | md5 = arquivos (`e9b53139…`, `c2217a79…`); **27 de 27**; depois: corpos vivos ainda os da `022`, 0 linhas `zz-teste-`, tabela de execuções com o nome certo |
| 14:02 | `apply_migration` | `md5(statements[1])` = arquivo; corpos e ACL como acima; simulação do fecho em produção: 0; `ob_cold_call_enrich_alerts()`: nenhuma linha; 412 `found` · 15 `not_found` · 11 `apollo_omitiu` · 0 `pending` |
| 14:03:43 | `023` do arquivo, sobre a `024` | **27 de 27**, md5 do texto executado `c2217a79…` |
| 14:04:52 | Rollback, num `do` desfeito: `022_rollback` com a `024` no ar → `024_rollback` → `022_rollback` | a guarda da `022` abortou ("ob_cold_call_enrich_alerts nao e' o corpo da 022"); depois do `024_rollback`: `d6f3b404…`/`8db3644f…`, ACL igual; depois do `022_rollback`: `ecc63749…`, sem função de fecho, sem cron; `ob_engine_alerts` `85efb7fe…`. md5 dos trechos = arquivos. Estado vivo conferido depois: `84da0f99…`/`0bfb6be7…`/cron 147 presente |

### Risco residual (M1, cenário 1, e m5)

O fecho rotula `apollo_omitiu` toda linha `pending` há mais de 1 h num pedido que voltou. Se a linha ficou `pending` por um erro **nosso** no webhook — `ob_cold_call_phone_apply` engole a exceção por linha, a edge responde 202 e o Apollo não reenvia — ou pelo deadlock raro entre o fecho e um retorno atrasado que chegue no minuto 41 (se a vítima for o webhook), o rótulo afirma uma causa que não aconteceu e o número, já cobrado, se perde por 90 dias. Nenhum dos dois foi observado (todas as entregas no log da edge têm `erros` 0). Corrigir exige marca na linha pela `phone_apply` ou pela edge: D3, do dono. Até lá, uma alta de `apollo_omitiu_24h` / `taxa_omissao_pct` na `011` é o sinal para abrir o log da edge (`webhook_com_erros`).
