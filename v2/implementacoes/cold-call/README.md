# Cold call — fila por engajamento (`ob_cold_call_*`)

Espelho do que foi aplicado no Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`) pelas **tarefas 1.0, 4.0, 6.0, 7.0 e 8.0** da feature `/cold-call` (a view mudou depois nas migrações `018` a `021`; o alerta e o fecho dos omitidos na `022`; ver as seções de cada uma, no fim). O plano (PRD, TechSpec, tarefas, review) mora em [`tasks/prd-cold-call/`](tasks/prd-cold-call/) desde 14/10 (antes, num workspace sem git). A régua de pontuação é [`regra-cold-call-sinais-engajamento.md`](regra-cold-call-sinais-engajamento.md), nesta pasta, e **não foi alterada**.

Estado em 13/10/2026 (tarefa 1.0): view, duas tabelas, uma função e uma RPC no ar. **Desde 14/10/2026 (tarefa 4.0)**, o enriquecimento de telefone também: duas edges, cinco funções, uma tabela de execuções, um cron diário e um ramo no alerta do motor — ver [Tarefa 4.0](#tarefa-40--enriquecimento-de-telefone-14102026). **Em 14/10/2026 (tarefa 5.0)** tudo isto foi conferido contra o que está no ar — ver [Tarefa 5.0](#tarefa-50--o-repositório-contra-o-que-está-no-ar-14102026), no fim. **Em 16/11/2026 (tarefa 8.0, D42)** o alerta de telefone pendente passou a olhar o pedido inteiro, e quem o Apollo omite de um pedido que voltou passou a fechar sozinho — ver [Tarefa 8.0](#tarefa-80--pedido-sem-retorno-e-omitidos-16112026), no fim.

## O que está no banco

| Objeto | Tipo | Para quê |
|---|---|---|
| `ob_cold_call_queue` | view (`security_invoker`) | A fila: uma linha por pessoa com abertura ou clique real em 30 dias. Única leitura da skill. |
| `ob_clean_phone(text)` | função imutável | Tira apóstrofo inicial e espaços das pontas; vazio vira nulo. |
| `ob_cold_call_deliveries` | tabela | Cada lista entregue. Base de novo/antigo. Só inserção. |
| `ob_cold_call_register_delivery(...)` | RPC (`security invoker`) | Única escrita da skill. `dry_run` verdadeiro por padrão. |
| `ob_cold_call_phone_enrich` | tabela | Controle do enriquecimento de telefone. Vazia até a tarefa 4.0. |

Nada do motor foi tocado: nenhuma tabela `ob_*` existente, a view legada `cold_call_queue` e o `ob_tick` não aparecem em nenhuma das migrações.

## Migrações e espelhos

Cada arquivo é idêntico ao texto aplicado. Conferido por md5 do texto sem espaços, contra `supabase_migrations.schema_migrations`.

| Arquivo | Migração | Versão | md5 (sem espaços) |
|---|---|---|---|
| `001_ob_cold_call_tabelas_apoio.sql` | `ob_cold_call_001_tabelas_apoio` | 20261013175721 | `fa865d4eb23ebfef506dd71b933a0de4` |
| `002_ob_clean_phone.sql` | `ob_cold_call_002_clean_phone` | 20261013175722 | `602c910a223e34604afb1636055d7439` |
| `003_ob_cold_call_queue.sql` | `ob_cold_call_003_queue_view` | 20261013175946 | `b82f3f15d1364244b97ecd052edf3605` |
| `004_ob_cold_call_register_delivery.sql` | `ob_cold_call_004_register_delivery` | 20261013180036 | `9e0a52e36ebb6fa953f1752aeb0fdc2f` |
| `006_ob_cold_call_review_ajustes.sql` | `ob_cold_call_006_review_ajustes` | 20261013182941 | `9b2750414f979788d31023ea421de643` |

**O corpo vigente da RPC de registro é o da `006`** (ajustes do review); **o da view, desde 14/10, é o da `021`** (ver [Migração 021](#migração-021-14102026), no fim; antes, `006` → `018` → `019` → `020`). A `003` e a `004` ficam como registro do que foi aplicado antes; permissões e comentários vêm delas e não mudaram. `005_ob_cold_call_fila.test.sql` é a suíte, não uma migração.

## Contratos que quem usa a view precisa saber

1. **`pts_7d` e `pts_14d` podem ser nulos.** Nulo quer dizer "sem evento real naquela janela": é o caso em que a consulta da régua não devolve a pessoa. Zero quer dizer "teve evento real e não pontuou". Para contar pessoas por faixa numa janela, filtre `is not null`; para ordenar, use `nulls last`. `pts_30d` nunca é nulo.
2. **O `pk` muda.** É `people_id`, ou `ob_leads.id` enquanto a pessoa não existe em `people`. Quando o enriquecimento criar a pessoa, o `pk` troca. A view casa entregas e controle por `pk`, por lead e por `people_id`; a RPC aceita o `pk` antigo e resolve para o atual.
3. **`phone_status` é para o operador, não para escolher quem enriquecer.** `error` e `found` sem telefone aparecem como `nao_tentado`. A RPC de candidatos da tarefa 4.0 deve decidir pela tabela de controle (`status`, `attempted_at`), senão reenvia a mesma pessoa ao Apollo a cada ciclo.
4. **O rótulo do lote (`p_batch`) tem de ser único por entrega.** Repetir o rótulo faz a segunda entrega contar como "já registrada" — é o que torna o registro idempotente.
5. **A RPC grava a faixa do momento do registro**, lida da fila na hora, não a que o operador viu ao gerar a lista.
6. **Mercado:** `ob_campaign_registry.market`; sem registry, o fuso da campanha (fusos brasileiros viram `br`, qualquer outro vira `us`). A asserção 27 da suíte falha se aparecer campanha sem registry com fuso fora da lista conhecida.
7. **`ts::date`** (dias distintos de abertura) depende do fuso da sessão, como na régua. O banco roda em UTC.
8. **A skill precisa de um MCP com escrita** para registrar a entrega: a RPC é `security invoker` e só `postgres` e `service_role` têm `execute`.
9. **Campos completados pelo cadastro (desde a `019`): dado da campanha primeiro, o do cadastro só preenche vazio.** Vazio = nulo ou só espaços; um valor não vazio do lead nunca é trocado por outro. `title` = `ob_leads.title` → `people.role` (o do lead sai byte a byte). `linkedin_url` = `ob_leads.linkedin_url` → `variables->>'person linkedin url'` → `people.linkedin_page`. **`company_domain` é só o domínio** (minúsculo, sem esquema, sem `www.`, sem caminho/consulta: `acme.com`, por `ob_norm_domain`): `variables->>'domain'` → domínio do e-mail do lead, só se não for provedor gratuito → `targets.domain` (via `people.company_id`) → domínio de `targets.url`, **estes dois só se o cadastro for da mesma empresa do lead** (desde a `020`; ver [Migração 020](#migração-020-14102026)) (a mesma lista de 16 domínios de `ob_enrich_candidates` e `ob_cold_call_enrich_candidates`, copiada na view porque vive como constante dentro delas: mudou lá, mude nos três lugares). **`company_linkedin_url` e `linkedin_url` são URL** com esquema: `variables->>'company linkedin url'` → `targets.linkedin_page`, **só se o cadastro for da mesma empresa** (`020`); valor sem esquema ganha `https://`, valor com esquema fica como veio (quase todos `http://www.linkedin.com/...`, como o Apollo exporta). As duas colunas novas ficam **no fim** da view; as 33 anteriores não mudaram de nome, ordem nem tipo. **Desde a `021`:** `company_industry` (`targets.industry`, o setor principal do Apollo, como vem; só espaços vira nulo) e `company_headcount` (`targets.headcount`, inteiro, como vem), as colunas 36 e 37, **só do cadastro e só se for a mesma empresa** (a mesma trava `mesma_empresa` da `020`); o lead não traz nenhum dos dois. A faixa de funcionários da planilha (`1 a 10` … `mais de 10.000`) é montada na consulta da skill, não na view.

## Testes

Suíte: `005_ob_cold_call_fila.test.sql`, quatro blocos, colados um a um em `execute_sql`.

| Bloco | O que prova | Resultado em 13/10/2026 (sobre a `006`) |
|---|---|---|
| 1 | Equivalência com a régua §7, literal, nas três janelas | **0 diferenças** de conjunto e de pontos; 0 de componentes. 79 / 119 / 300 pessoas em 7 / 14 / 30 dias, iguais par a par |
| 2 | 24 asserções de leitura: robô, exclusões, `pk` único, mercado, faixa, janelas aninhadas, telefone, novo/antigo, segurança. **Desde a `021`, 26:** a 111 (as 37 colunas da view, nome, ordem e tipo) e a 112 (setor e funcionários só do cadastro da mesma empresa, e iguais a ele), numeradas depois do 110 do bloco 3 | **24 de 24** com zero violação. **Em 14/10, sobre a `021`: 26 de 26, rodado do arquivo** (md5 do texto executado, calculado pelo Postgres, `a2780c864e161ba3cbb7dd349dc32e50` = linhas 133–245 do arquivo) |
| 3 | 66 asserções que gravam, desfeitas no fim: `phone_status`, notas de bloqueio e de HubSpot, mercado, LinkedIn, novo/antigo, RPC, acesso por papel | 64 OK e 2 falhas do próprio teste, ver abaixo. Rollback conferido: 0 resíduo. **Em 14/10, depois do bugfix do QA (BUG-02): 66 de 66, rodado do arquivo**, ver [Bloco 3 do arquivo](#bloco-3-rodado-do-arquivo-14102026) |
| 4 | Tempo da leitura completa | 570, 522, 522, 525, 522, 524 ms |

**As duas falhas do bloco 3 (56 e 57, LinkedIn)** foram erro no valor esperado, não na view: `concat_ws` escreve booleano como `t`/`f` e o teste esperava `true`/`false`. O obtido foi `2|2|0|t|t` (aceite soma 2 em 30 e em 14 dias, nada em 7, marca o aceite e aparece no motivo) e `0|f` (aceite sem abertura real não soma) — exatamente o comportamento esperado. O arquivo foi corrigido para esses valores. O bloco 3 não foi executado inteiro de novo naquele dia; foi em 14/10, depois de outra correção (abaixo).

Na primeira execução, antes do review, o mesmo aconteceu com a asserção 63 (diferença de datas como `2 days` em vez de `48:00:00`); foi corrigida e reexecutada isolada, com `ligar|false|48`.

### O que o bloco 3 escreve (e desfaz)

- Linhas de teste em `ob_cold_call_phone_enrich`, `ob_cold_call_deliveries`, `block_company`, `hubspot_contacts`, `hubspot_leads`, `hubspot_deal_contacts`, `bdr_handoff`, `meeting_requests`.
- **Duas linhas novas em `li_outbox` e uma em `ob_campaign_registry`** — só inserção, para exercitar o aceite de LinkedIn e o mercado `br`/ambíguo, que hoje têm incidência zero na fila.
- **Um `update` numa linha real de `ob_leads`** (`email = null`), último passo antes do rollback, para exercitar o bloqueio por nome, que só vale para lead sem e-mail.

Tudo dentro de uma subtransação encerrada por exceção proposital. A asserção 110 conta resíduos em todas essas tabelas depois do rollback: as duas tabelas de apoio (e quem está na fila sem e-mail) contra uma **impressão digital tirada antes do bloco** (linhas + md5), as outras pelos marcadores dos casos (`zz-`, `ZZ-TESTE-COLD-CALL`).

### Bloco 3 rodado do arquivo (14/10/2026)

**Por que tinha parado de rodar (BUG-02 do QA).** O bloco foi escrito em 13/10, com `ob_cold_call_phone_enrich` vazia. Desde a tarefa 4.0 ela tem linhas reais (72 em 14/10). O bloco escolhia pessoas reais da fila pela ordem do `pk` e inseria linhas de controle **com o `pk` delas**: quando uma já tinha linha real, o `insert` batia na chave primária (`23505`) e o bloco abortava antes da primeira asserção. E a 110 somava `count(*)` da tabela inteira como resíduo, então acusaria as 72 linhas reais mesmo sem o aborto.

**O que mudou no arquivo** (só o bloco 3 e as notas do cabeçalho; os blocos 1, 2 e 4 não mudaram):

- `_sall` = a fila inteira antes dos casos; `_s0` = só quem **não** tem linha real de controle de telefone **nem entrega registrada**, casando como a view casa (`pk`, qualquer lead da pessoa e, no controle, `people_id`). Os casos saem de `_s0`. A proteção vale também para `ob_cold_call_deliveries`, vazia hoje, que deixa de estar na primeira entrega real.
- As contagens "ninguém mais mudou" (38, 44, 55, 58, 66, 81, 101) comparam com a foto da fila inteira (`_sall`), não com um valor absoluto que supunha a fila sem nota, sem entrega e sem bloqueio.
- O domínio único dos casos de bloqueio é medido na fila inteira, não só em `_s0`.
- A 110 compara as duas tabelas de apoio e "fila sem e-mail" com uma impressão digital tirada antes do bloco (`pg_temp.cc_fp()`, tabela `_cc_fp`). Uma escrita real nessas tabelas durante a rodada (o webhook do Apollo, uma entrega registrada) faz a 110 falhar: rode de novo.

**Como foi rodado.** O trecho do arquivo (da linha `-- ====` do cabeçalho do bloco 3 até `select n, teste, resultado from _cc_rep order by n;`) numa tabela temporária, executado por `execute` dentro de um `do`, com o md5 do texto executado calculado pelo próprio Postgres na mesma resposta. md5 do trecho no disco (LF, sem quebra final) = md5 devolvido pelo banco.

| Quando (UTC) | View no ar | md5 do trecho executado | Resultado |
|---|---|---|---|
| 14/10, 20:16 | `019` | `a504047fb9343eab8cf372475643a66d` (32.292 bytes) | **66 de 66** (65 asserções + o rollback) |
| 14/10, 20:42 | `020` | o mesmo | **66 de 66** |

Depois de cada rodada: 72 linhas de controle (0 com `zz-`), 0 entregas, 0 linhas de teste em `block_company`, `li_outbox` e `ob_campaign_registry`. Antes da correção, o mesmo bloco (md5 `92d46013…`, rodado pelo QA às ~19:05) dava `999 FALHOU - 23505` e `110 FALHOU - 72 linhas ficaram`: é a regressão que estas trocas cobrem.

### O que NÃO tem teste

- **Lead irmão pelo mesmo `people_id`** (a `006` passou a casar entrega e controle por ele): não existe hoje, na fila, pessoa com dois leads no mesmo `people_id`.
- **Fallback de mercado pelo fuso para `br`**: exigiria alterar `ob_campaigns`. O ramo `br` foi exercitado só pelo registry.
- **`ob_clean_phone` com dois números no mesmo campo** (3 casos em `people`, nenhum na fila): o campo sai como está.
- **Leitura como `anon`/`authenticated` pela API REST**: provado por privilégio (`set role` devolve 42501), não por chamada HTTP.

## Desempenho

Meta da TechSpec: leitura completa abaixo de 3 s.

| Medição | Tempo |
|---|---|
| Consulta da régua como escrita (TechSpec) | 7,8 s |
| Leitura completa da view, 6 vezes, antes do review | 523 a 602 ms |
| Leitura completa da view, 6 vezes, depois da `006` | 522 a 570 ms |
| `explain analyze` da mesma leitura (inclui o custo de instrumentar) | 1.226 ms; o review mediu 1.156 ms |
| Primeira execução avulsa da consulta inteira, antes de a view existir | **10,1 s**, uma vez, não reproduzida |

Linha de base: 300 pessoas na fila, 40,6 mil matrículas, 241 mil linhas em `ob_activities`, tabelas de apoio vazias.

Duas ressalvas:

- **O plano não parte dos eventos.** O Postgres parte das 40,5 mil matrículas e sonda, para cada uma, os eventos de 30 dias pelo índice `(enrollment_id, created_at)`; depois busca o envio só para os ~12,9 mil eventos que sobram. O custo cresce com o número de matrículas. Um índice em `ob_activities (event_type, created_at)` mudaria isso, mas é alteração numa tabela do motor — fora desta tarefa.
- **A medida de 10,1 s** aconteceu uma única vez, na primeira execução, com cache frio. Em 14 leituras seguintes o pior tempo foi 1,2 s. Se voltar a aparecer, o plano B da TechSpec é materializar com refresh horário — decisão do dono.

Repetir a medição quando as tabelas de apoio tiverem dados (depois da primeira entrega registrada e do primeiro lote de enriquecimento).

## Avisos de segurança do Supabase

Dos avisos de segurança, os únicos que citam objetos novos são dois informativos "RLS ligada sem policy", nas duas tabelas — é o desenho pedido. A view nova não tem aviso. O aviso de `SECURITY DEFINER` em `cold_call_queue` é da view **legada**, anterior a esta feature.

## Rollback

```sql
drop function public.ob_cold_call_register_delivery(text[], text, text, text, boolean);
drop view     public.ob_cold_call_queue;
drop function public.ob_clean_phone(text);
drop table    public.ob_cold_call_deliveries;
drop table    public.ob_cold_call_phone_enrich;
```

---

## Tarefa 4.0 — enriquecimento de telefone (14/10/2026)

O telefone de quem está na fila chega sozinho: um cron diário chama uma edge, que religa de graça quem já existe na base e pede o resto ao Apollo; o Apollo devolve os números por webhook, que outra edge entrega ao banco. A skill não mudou: os números aparecem na view. Plano e registro em [`tasks/prd-cold-call/04_task.md`](tasks/prd-cold-call/04_task.md).

```
cron ob_cold_call_enrich_daily (seg-sex 13:17 UTC)
  └─ edge ob-cold-call-enrich ── ob_cold_call_enrich_start (trava + creditos do dia)
        ├─ ob_cold_call_enrich_candidates (le a fila)
        ├─ religa sem custo ─────── ob_enrich_apply 'reused'  (sem alteracao)
        ├─ por bloco de 10, em serie, dentro do teto:
        │    marca "em voo" ─── ob_cold_call_phone_apply 'tentativa' error/apollo_em_voo
        │    Apollo bulk_match + reveal_phone_number
        │    ob_cold_call_phone_apply 'tentativa' (pending / no_match / error)  <- antes de criar a pessoa
        │    ob_enrich_apply 'matched' / 'no_match' (so lead sem people)
        └─ ob_cold_call_enrich_log_run (fecha a execucao aberta)
Apollo ──(webhook, segundos depois)──► edge ob-cold-call-phone-webhook/<token>
        └─ ob_cold_call_phone_apply evento 'webhook' ──► people.phones (so se vazio) ou reserva
ob-engine-alert (*/15) ── ob_engine_alerts() ramo 19 ── ob_cold_call_enrich_alerts()
cron ob_cold_call_enrich_omitidos (41 * * * *) ── ob_cold_call_enrich_fecha_omitidos(false)   <- 022: pending -> not_found/apollo_omitiu
```

### Objetos

| Objeto | Tipo | Para quê |
|---|---|---|
| `ob_cold_call_enrich_candidates(p_limit, p_retry_days)` | RPC leitura (`stable`, `security definer`, `statement_timeout = 60s`) | Quem da fila está sem telefone, sem tentativa em aberto e fora do prazo de nova tentativa; `acao` = `religar` (pessoa já existe com telefone, custo zero), `religar_e_apollo`, `apollo`. `p_limit` conta só quem vai ao Apollo. |
| `ob_cold_call_phone_apply(p_rows, p_dry_run)` | RPC escrita (`security definer`) | **Único escritor** de `people.phones` nesta feature e de `ob_cold_call_phone_enrich` — **com uma exceção desde a `022`**: `ob_cold_call_enrich_fecha_omitidos`, só na troca `pending` → `not_found` (ver abaixo). Eventos `tentativa` e `webhook`. Escolhe o melhor número; nunca sobrescreve; sem `people`, guarda na reserva. Nunca devolve telefone. |
| `ob_cold_call_webhook_token()` | função (`security definer`) | Lê o Vault `OB_COLD_CALL_WEBHOOK_TOKEN`. Nulo = não configurado; erro = transitório. |
| `ob_cold_call_enrich_runs` | tabela | Uma linha por execução da edge de disparo (só contagens e motivo). RLS ligada, sem policies. |
| `ob_cold_call_enrich_start(p_dry_run)` | função (`security definer`, 017) | Abre a execução (`em_andamento`), recusa uma segunda execução **real** com outra aberta há menos de 5 min e devolve os créditos de pior caso já usados hoje (dia de Brasília) em execuções reais. |
| `ob_cold_call_enrich_log_run(p)` | função (`security definer`) | Fecha a execução aberta (com `id`) ou grava uma linha avulsa. |
| `ob_cold_call_enrich_alerts()` | função (`stable`, nunca lança) | Quatro condições de alerta: **pedido ao Apollo inteiro sem retorno há mais de 2 h** (`cold_call_enrich:pedido_sem_retorno`, desde a `022`; até ela, `pendente_48h`: qualquer linha pendente de 48 h a 7 dias); **pendente há mais de 3 h num pedido que já voltou**, que o fecho devia ter fechado (`cold_call_enrich:fecho_omitidos_parado`, ramo 1b, desde a `024`); duas execuções reais seguidas com erro; cron rodou 2+ vezes sem execução registrada. |
| `ob_cold_call_enrich_fecha_omitidos(p_dry_run)` | função de escrita (`security definer`, 022; prova de retorno da 024) | Fecha como `not_found` / `error_reason = 'apollo_omitiu'` a linha `pending` há mais de 1 h cujo pedido (`apollo_request_id`) teve outra linha resolvida **pelo retorno** (`found`/`not_found` com `error_reason` nulo, desde a `024`) — o Apollo devolveu o pedido e deixou a pessoa de fora. **Fecho à mão deve gravar um `error_reason`** (ex.: `fechado_a_mao`): assim ele não vira prova de retorno. `attempted_at`, `attempts` e `credits_est` intactos. `dry_run` verdadeiro por padrão; devolve só contagens; só `service_role`. **Segundo escritor** de `ob_cold_call_phone_enrich`. |
| `ob_cold_call_enrich_omitidos` | cron (jobid 147, 022) | `41 * * * *` (todo dia), `select public.ob_cold_call_enrich_fecha_omitidos(false)`. Só SQL: sem `pg_net`, sem crédito. |
| `ob_engine_alerts()` | função **do motor**, emendada | Ganhou o ramo 19 (`union all` com a função acima). O resto do corpo é byte a byte o da `engajamento/033` (prova no teste 11 da `016`). |
| `ob_cold_call_phone_enrich.apollo_request_id` | coluna nova | Identificador do pedido no Apollo, para a consulta `webhook_result` (ver pendências). |
| `ob_cold_call_phone_enrich.phone_dnc` | coluna nova (017; 018 só grava quando o número do Apollo é o que entra na lista) | `true` = o número escolhido está na lista de não-ligar do Apollo (`dnc_status_cd = 'found'`); `false` = não está; nulo = não se sabe (número de outra origem, `people_ja_tinha` ou tentativa anterior à 017). |
| `ob_cold_call_queue.phone_dnc` | coluna nova da view, **no fim** (018) | A marca da tentativa mais recente que a tem. A skill leva o aviso para a coluna `atencao` da planilha (decisão do dono em 14/10: "mostrar"). As outras colunas não mudaram (hash conferido). |
| `ob-cold-call-enrich` | edge (`verify_jwt=false`, `x-ob-secret`) | O disparo. `dry_run` verdadeiro por padrão. |
| `ob-cold-call-phone-webhook` | edge (`verify_jwt=false`, token no caminho) | O recebimento. 202 / 400 / 401 / 503 / 500. |
| `ob_cold_call_enrich_daily` | cron (jobid 74) | `17 13 * * 1-5`, corpo `{"dry_run": false, "limit": 50, "max_credits": 450}`. |

### Migrações e espelhos

Cada arquivo é idêntico ao texto aplicado (md5 do texto sem espaços, conferido contra `supabase_migrations.schema_migrations` em 14/10).

| Arquivo | Migração | Versão | md5 (sem espaços) |
|---|---|---|---|
| `007_ob_cold_call_enrich_rpcs.sql` | `ob_cold_call_007_enrich_rpcs` | 20261014134158 | `907d55f3171bb77a52e0d9e393f81f51` |
| `010_ob_cold_call_enrich_candidates_desempenho.sql` | `ob_cold_call_010_enrich_candidates_desempenho` | 20261014135611 | `a33fa980831d7ea01e58921e46513dd1` |
| `012_ob_cold_call_enrich_candidates_timeout.sql` | `ob_cold_call_012_enrich_candidates_timeout` | 20261014141048 | `fff5e4d5e2d70431817bd75937294862` |
| `013_ob_cold_call_phone_apply_dnc.sql` | `ob_cold_call_013_phone_apply_dnc` | 20261014142021 | `a42e049455d23d9bb547ed159c31b7a6` |
| `014_ob_cold_call_enrich_execucoes_alerta.sql` | `ob_cold_call_014_enrich_execucoes_alerta` | 20261014143017 | `e4f480250786756de321595a1305e721` |
| `015_ob_cold_call_enrich_daily_cron.sql` | `ob_cold_call_015_enrich_daily_cron` | 20261014143544 | `da9f2b38ebc9315070ab6695935357d8` |
| `017_ob_cold_call_enrich_review.sql` | `ob_cold_call_017_enrich_review` | 20261014145831 | `c4a690f5b0e6b65dcafea976bb38c1b8` |
| `018_ob_cold_call_marca_nao_ligar.sql` | `ob_cold_call_018_marca_nao_ligar` | 20261014152110 | `2dccd737d4af32e298fe3d81f70241bc` |
| `019_ob_cold_call_lista_completa_campos.sql` | `ob_cold_call_019_lista_completa_campos` | 20261014181158 | `9ef80d927000e140f56fe1fa9be95080` |
| `020_ob_cold_call_site_mesma_empresa.sql` | `ob_cold_call_020_site_mesma_empresa` | 20261014204006 | `86207ec6384fe9f3beeab2e311c144fa` |
| `021_ob_cold_call_setor_funcionarios.sql` | `ob_cold_call_021_setor_funcionarios` | 20261015014134 | `bb9c4e3ca050cdd68f36e023c471057b` |
| `022_ob_cold_call_pedido_sem_retorno.sql` | `ob_cold_call_022_pedido_sem_retorno` | 20261116132625 | `056f934ef86d7c7f0fd140df4a02d76c` (`md5(statements[1])` = md5 do arquivo = `264d6afad160da831bf748d0b4330589`, 10.684 bytes, LF) |
| `024_ob_cold_call_vigia_fecho_omitidos.sql` | `ob_cold_call_024_vigia_fecho_omitidos` | 20261116140212 | `7a64842e283de67554cac68eeb24659b` (`md5(statements[1])` = md5 do arquivo = `e9b53139c340e18ede4941f346972810`, 12.177 bytes, LF) |

**Corpo vigente (desde a `024`):** `ob_cold_call_queue` = `021` (ver [Migração 021](#migração-021-14102026)); `ob_cold_call_phone_apply` = `018`; `ob_cold_call_enrich_alerts` e `ob_cold_call_enrich_fecha_omitidos` = `024` (md5 do `prosrc` `84da0f99…` e `0bfb6be7…`; na `022`, `d6f3b404…` e `8db3644f…`); `ob_cold_call_enrich_candidates` e `ob_cold_call_enrich_log_run` = `017`; `ob_cold_call_webhook_token` = `007`; `ob_cold_call_enrich_start` = `017`. `ob_engine_alerts()` tem md5 do corpo `e3d4dba64da9901519fe4bf9e8af90ee` (só o comentário mudou na `017`; desde 06/11 o motor o levou a `85efb7fe…`, com o ramo 19 intacto, e a `022` **não** o tocou — provado na `023`); para desfazer o ramo 19: `014_rollback_ob_engine_alerts.sql` (confere os dois md5 antes de mexer; provado por leitura em 14/10).

Não são migração: `008_edges.unit.test.mjs`, `009_ob_cold_call_enrich.test.sql`, `011_ob_cold_call_enrich_acompanhamento.sql` (consultas), `016_ob_cold_call_enrich_alertas.test.sql`, `023_ob_cold_call_pedido_sem_retorno.test.sql`, `022_rollback_ob_cold_call_pedido_sem_retorno.sql` e `024_rollback_ob_cold_call_vigia_fecho_omitidos.sql` (não aplicados; cada um com guarda md5 que aborta se o corpo vivo não for o esperado).

| Edge | Versão no ar | md5 do `index.ts` local |
|---|---|---|
| `ob-cold-call-phone-webhook` | 1 | `c02b07e86de549483bbeb4224df03e4e` |
| `ob-cold-call-enrich` | 3 | `343d0b094f12977f162334725e2519aa` |

### Segredos

| Nome | Onde | Quem lê |
|---|---|---|
| `OB_COLD_CALL_WEBHOOK_TOKEN` | **Vault** (criado em 14/10, gerado no banco; **trocado** no mesmo dia porque o valor apareceu numa sessão de trabalho) | as duas edges, por `ob_cold_call_webhook_token()`. Trocar o valor muda a URL do webhook na hora: pedido pendente ao Apollo com a URL antiga vai ser recusado (401). |
| `OB_PUSH_SECRET` | Vault + Edge secret (já existia) | header `x-ob-secret` do cron para a edge de disparo |
| `APOLLO_API_KEY` | Edge secret (já existia, da `ob-enrich-leads`) | a edge de disparo |

### Contratos que quem mexer precisa saber

1. **O segredo do webhook vai no caminho da URL e aparece nos logs de acesso da plataforma** (`function_edge_logs`, a URL inteira). É consequência do desenho da TechSpec (o Apollo não manda header). Quem lê esses logs já tem acesso ao banco; mesmo assim, ao consultar logs, nunca imprimir a URL inteira. Se vazar, trocar o valor no Vault (`vault.update_secret`) — nada mais precisa mudar.
2. **O PostgREST corta toda RPC em 8 s** (papel `authenticator`). A leitura da fila varia de ~1 s a ~13 s, e por isso `ob_cold_call_enrich_candidates` tem `statement_timeout = 60s` na própria definição, que o PostgREST aplica (db-hoisted-tx-settings). **Depois de mudar configuração de função, rodar `notify pgrst, 'reload schema'`** — sem isso a simulação falhou mais uma vez.
3. **`pending` bloqueia nova tentativa por `p_retry_days` (90 dias; a edge recusa menos de 7).** Uma pessoa cujo webhook não chega fica 90 dias sem nova busca. **Desde a `022` (D42):** se o pedido dela voltou para as outras (o Apollo a omitiu), ela vira `not_found` / `apollo_omitiu` depois de 1 h — e continua bloqueada pelos mesmos 90 dias, contados do mesmo `attempted_at` (`not_found` e `pending` caem no mesmo prazo em `ob_cold_call_enrich_candidates`); se o pedido inteiro não voltou, abre o alerta `pedido_sem_retorno` depois de 2 h (até 7 dias, para o caso antigo não esconder um novo). Erro volta em 7 dias. Quem já tem telefone nunca é candidato.
3a. **Em voo.** Antes de cada chamada ao Apollo o bloco é marcado `error`/`apollo_em_voo`; a resposta troca a marca. Sem resposta (tempo, 5xx, rede, 401, a edge morta), a pessoa espera 7 dias em vez de ser cobrada de novo no dia seguinte — inclusive num 429, em que o Apollo certamente não cobrou. A marca e a tentativa que a fecha contam como uma tentativa só.
3b. **Uma execução real por vez e teto diário.** `ob_cold_call_enrich_start` recusa (409) uma segunda execução real enquanto houver outra aberta há menos de 5 min; o teto da execução é o menor entre `max_credits` e o que sobra de `teto_diario` (450 por padrão, soma de pior caso das execuções reais do dia). Um lote extra autorizado pelo dono precisa de `teto_diario` explícito no corpo.
3c. **Ordem por bloco:** a tentativa é gravada **antes** de criar a pessoa (`ob_enrich_apply`): o webhook chega em segundos e procura pelo id do Apollo. Se chegar antes de a pessoa existir, o número vai para a reserva.
4. **A mesma pessoa em duas linhas da fila vai uma vez ao Apollo** (partição por e-mail/LinkedIn normalizado); a outra linha religa no ciclo seguinte.
5. **`credits_est` é uma estimativa por baixo**: 1 por casamento + 8 só quando o número escolhido é celular. O Apollo cobra o celular revelado mesmo quando o número escolhido é outro ou quando o webhook não chega. O número oficial é o do Apollo (`apollo_usage_stats`).
6. **Escolha do número** (017): válido; **fora da lista de não-ligar** (`dnc_status_cd = 'found'`) antes de dentro, qualquer que seja o tipo; celular > direto > outros > central; confiança alta; posição. Número `invalid` não entra. Se só houver número na lista, ele é gravado e marcado (`phone_dnc = true`); desde a `018` a marca chega à planilha como aviso na coluna `atencao` (`telefone em lista de não-ligar (DNC): confirmar antes de ligar`) e à linha `com_ponto_de_atencao` do resumo (`telefone_nao_ligar`). Ninguém sai da lista por isso: quem liga decide.
7. **Um webhook por chamada ao Apollo** (bloco de 10), segundos depois. No lote de 14/10, 5 webhooks trouxeram 46 das 50 pessoas.

### Testes

| Suíte | O que prova | Resultado em 14/10 |
|---|---|---|
| `008_edges.unit.test.mjs` (`node 008_edges.unit.test.mjs`) | As duas edges com dependências injetadas: 405/401/400/403/409/503/500/202, corpo inválido, reentrega, pessoa desconhecida, teto por execução e diário, em voo, ordem tentativa → `ob_enrich_apply`, transitório × configuração × contrato, tempo, religação, registro de execução, `request_id` de 64 bits, logs e respostas sem telefone/e-mail/token/texto do banco | **49 de 49** (v3) |
| `009_ob_cold_call_enrich.test.sql` (arquivo inteiro numa chamada) | As duas RPCs sobre pessoas reais da fila, tudo desfeito: ordem, limite, prazos, `dry_run`, reserva, `people.phones` sem sobrescrever, reentrega, melhor número, não-ligar (inclusive celular marcado × direto limpo), em voo, `found` por religação (caso montado com pessoa `ZZ-TESTE`), entradas inválidas, permissões | **41 linhas OK** (40 casos + rollback provado por md5 de `people`/`ob_leads`), rodado do arquivo depois da `017` |
| `016_ob_cold_call_enrich_alertas.test.sql` | As três condições, os limites (47 h × 49 h × 8 dias; 30 min; cron desligado), execução morta, `ob_cold_call_enrich_start` (trava, créditos do dia, simulação livre), `log_run` por id, `checagem_falhou` sem derrubar o motor, o ramo 19, o corpo antigo intacto | **20 linhas OK** (19 casos + rollback), rodado do arquivo depois da `017`. **Registro histórico desde a `022`, marcado no próprio arquivo:** os casos 2, 10 e 19 esperam a chave `pendente_48h` e o 11 o corpo do motor de antes de 06/11 (hoje o recorte dá `ce037b36…`); rodada hoje, ela falha nesses quatro por desenho. Não foi reescrita: tem `DELETE`, que o `execute_sql` do MCP recusa. O ramo 1, o 1b e o `checagem_falhou` de hoje são provados pela `023` |
| `023_ob_cold_call_pedido_sem_retorno.test.sql` (um bloco; termina sempre em erro proposital com o placar) | Ramo 1 novo (pedido inteiro, 2 h, 7 dias, linha sem `apollo_request_id`, fecho anterior não vale como retorno), o texto, a chave no `ob_engine_alerts()`; o fecho em simulação (padrão e nulo), real, idempotente, só o omitido de mais de 1 h, `attempted_at`/`attempts`/`credits_est` intactos; webhook atrasado = `ja_resolvido`; corpos (ramos 2 e 3 = `017` por md5 do trecho), atributos, permissões, cron, nenhum outro cron no minuto 41; `ob_engine_alerts`, `ob_alert_motivo`, `ob_cold_call_phone_apply`, `ob_cold_call_enrich_candidates` intocados | **20 de 20** em 16/11 sobre a `022` (md5 `6a3ab1d2…`); **27 de 27** em 16/11 sobre a `024`, com os casos 21–27 (pedido de uma pessoa, vigia do fecho, G com 3 linhas, fecho à mão com motivo, `checagem_falhou`), rodado do arquivo (md5 do texto executado, calculado pelo Postgres, `c2217a79…` = md5 do arquivo) — ver [Tarefa 8.0](#tarefa-80--pedido-sem-retorno-e-omitidos-16112026) |

**Integração (produção), v1 da edge:** simulação pela edge = contagens iguais às da RPC (258 sem telefone, 20 de graça, 30 religados, 50 ao Apollo, teto 450), zero escrita; webhook simulado com linha `zz-teste-4.6` (202 gravado, 202 desconhecido, 400 inválido, 401 token errado/ausente, reentrega sem mudança; linha removida); **piloto** de 2 pessoas (2 casadas, telefone nas duas em ~20 s; o Apollo cobrou 2 celulares, um deles saiu como número escolhido); **primeiro lote** de 50 (50 casadas, 43 celulares cobrados, 46 retornos por webhook, 3 sem número, 4 pendentes).

**Integração (produção), v3 da edge, sem gastar:** simulação 200 com a execução aberta e fechada no registro; pedido real com outra execução aberta → 409 antes de qualquer leitura ou gasto (linha de teste `zz-teste-trava` removida); `retry_days: 0` → 400. **A v3 ainda não fez uma execução real**: a primeira é a do cron de 15/10 (o piloto e o lote rodaram na v1).

**Marca de não-ligar na skill (018), sem gravar nada:** a consulta §1 da skill rodada contra o banco, com 2 linhas de controle marcadas dentro de uma subtransação desfeita: `telefone_nao_ligar` foi de 0 a 2, as 2 linhas ganharam o aviso, e depois do rollback nenhuma linha ficou marcada. Hoje **0 pessoas** têm a marca (ela só existe para números buscados a partir da `017`).

**O que não tem teste:** o caso `duplicado` (exigiria fabricar eventos em `ob_activities`; a regra cobre e-mail e, desde a `017`, LinkedIn); a consulta `webhook_result` com um id válido (ver pendências); a primeira execução agendada (15/10); a corrida em que o webhook chega antes da tentativa (a `017`/v3 reduziu a janela a uma chamada ao banco, mas o caso `desconhecido` continua respondendo 202 e o número se perde).

### Medições

| Medição | Valor |
|---|---|
| `ob_cold_call_enrich_candidates`, versão `007` | 11,5 s (a busca em `people` refeita por linha; isolada, 44 s) |
| idem, versão `010` | ~1,0 s; saída idêntica byte a byte à da `007` |
| Leitura da fila sob carga (view da 1.0) | de ~1 s a ~13 s; ~40% das medições lentas em 14/10 |
| Créditos (Apollo, ciclo 10/10–10/11) | Piloto: 2 casamentos + 2 celulares (16 em "direct dial"). Lote: 394 (50 casamentos + 43 celulares = 344 em "direct dial"). Total ≈ 412, contra 388 estimados em `credits_est`. Saldo de lead depois do lote: 23.062 de 24.010 (os celulares saem do mesmo saldo) |

### Pendências (para o dono ou para a 5.0)

1. ~~**4 pessoas pendentes do lote**~~ — **resolvida em 14/10: o dono decidiu desistir.** **Generalizada em 16/11 (D42, `022`):** todo omitido de um pedido que voltou é fechado assim sozinho, pelo cron `ob_cold_call_enrich_omitidos`; os 11 pendentes de 16/11 (8 pedidos, de 15/10 a 13/11) foram fechados na primeira execução. As 4 foram fechadas como `not_found` (65 found, 7 not_found, 0 pending): o alerta de 48 h não abre por elas e, como todo `not_found`, voltam a ser elegíveis em 90 dias. Registro do problema: o Apollo não as mandou no webhook (cobrou o celular de ~2 delas). *(Antes da decisão, o alerta de 48 h abriria em ~16/10 e fecharia sozinho em ~21/10; fechadas como `not_found`, elas não o abrem.)* O id guardado é o `phone_enrichment.request_id` (24 hex), e a consulta `GET webhook_result/{id}` o recusa como inválido — ela pede o `request_id` de nível superior (inteiro de 64 bits). A edge v2 passou a guardar o de nível superior quando vier e a registrar os **nomes** dos campos da resposta (`apollo_resposta_formato`); a execução de amanhã diz se ele vem. Se vier, falta uma rotina de consulta para os pendentes; se não vier, as 4 ficam pendentes até o alerta de 48 h e voltam em 90 dias.
2. ~~**Número na lista de não-ligar**~~ — **resolvida em 14/10: o dono decidiu mostrar.** Migração `018` (coluna `phone_dnc` na view) e skill `lista-cold-call` (aviso na coluna `atencao` e contagem no resumo). As colunas da planilha não mudaram (19), então os testes do painel não precisam ser refeitos.
3. **Pendente parado 90 dias**: reduzir o prazo de nova tentativa para pendentes custa créditos de novo — decisão do dono. **Desde a `022` (D42):** o omitido de um pedido que voltou sai de `pending` sozinho em ~1 h (vira `not_found` / `apollo_omitiu`; a lista diz "a busca não encontrou" em vez de "busca em andamento"), mas o prazo de nova tentativa continua 90 dias. O pedido inteiro sem retorno continua `pending` (o alerta `pedido_sem_retorno` avisa de 2 h a 7 dias) e também espera 90 dias. Reduzir qualquer dos dois segue com o dono.

### Rollback (tarefa 4.0)

```sql
-- 024 primeiro: rodar 024_rollback_ob_cold_call_vigia_fecho_omitidos.sql (volta os dois corpos a 022)
-- 022 depois: rodar 022_rollback_ob_cold_call_pedido_sem_retorno.sql (tira o cron ob_cold_call_enrich_omitidos,
--      apaga ob_cold_call_enrich_fecha_omitidos e volta ob_cold_call_enrich_alerts ao corpo da 017)
select cron.unschedule('ob_cold_call_enrich_daily');
-- ob_engine_alerts(): rodar 014_rollback_ob_engine_alerts.sql (volta ao corpo 684c0890..., engajamento/033)
drop function public.ob_cold_call_enrich_start(boolean);
drop function public.ob_cold_call_enrich_alerts();
drop function public.ob_cold_call_enrich_log_run(jsonb);
drop table    public.ob_cold_call_enrich_runs;
drop function public.ob_cold_call_phone_apply(jsonb, boolean);
drop function public.ob_cold_call_enrich_candidates(integer, integer);
drop function public.ob_cold_call_webhook_token();
alter table   public.ob_cold_call_phone_enrich drop column apollo_request_id;
-- 019 primeiro (se for desfazer tudo): ver "Migração 019 > Rollback", no fim deste arquivo
-- 018: a view perde a coluna phone_dnc só com drop + create (create or replace não remove coluna):
--      drop view public.ob_cold_call_queue; reaplicar o bloco da view de 006_ob_cold_call_review_ajustes.sql
--      (com security_invoker e as permissões dela); e voltar a skill (receitas/csv/mensagens) ao texto sem o aviso
alter table   public.ob_cold_call_phone_enrich drop column phone_dnc;
-- edges: apagar ob-cold-call-enrich e ob-cold-call-phone-webhook; Vault: OB_COLD_CALL_WEBHOOK_TOKEN
```

Os telefones já gravados em `people.phones` e as pessoas criadas pelo casamento ficam: são dado bom e compartilhado, e `ob_enrich_apply` nunca sobrescreve.

---

## Tarefa 5.0 — o repositório contra o que está no ar (14/10/2026)

Conferência só de leitura, refeita do zero; registro completo em [`tasks/prd-cold-call/05_task.md`](tasks/prd-cold-call/05_task.md).

| O quê | Prova | Resultado |
|---|---|---|
| As 13 migrações desta pasta | md5 do arquivo × md5 do texto em `supabase_migrations.schema_migrations` | **byte a byte**; `001`–`004` e `006` só com uma quebra de linha final a mais no arquivo. Nenhuma migração depois da `018` |
| `ob_cold_call_queue` | trecho da view tirado do texto aplicado da `018`, recriado como view temporária numa chamada desfeita; `pg_get_viewdef` comparado pelo Postgres | igual (`bb07c3bd…`), `security_invoker=true` |
| 8 funções | md5 do `prosrc` vivo × corpo da última migração de cada uma | iguais, com os mesmos atributos |
| `ob_engine_alerts()` | md5 do corpo | `e3d4dba6…` |
| Cron 74 | horário e md5 do comando × `015` | iguais; nenhuma execução até 14/10 |
| Edges | arquivo publicado (baixado pela CLI) × `edge-functions/` | iguais: webhook v1 `c02b07e8…`, disparo v3 `343d0b09…` |

Para refazer: a consulta da view, as das funções e a do cron estão descritas em `05_task.md`; a das migrações é `select md5(statements[1]) from supabase_migrations.schema_migrations where name like 'ob_cold_call%'` contra `md5sum` dos arquivos (os da tarefa 1.0 sem a quebra final).

**Uso real da RPC de registro:** as rodadas da skill (sete, mais uma depois do review) gravaram três lotes de teste (877 linhas, removidas). Cada lote gravou exatamente os identificadores enviados que ainda estavam na fila; em duas delas, uma pessoa saiu da fila entre a geração e o registro e ficou fora, contada em `fora_da_fila`, como a RPC prevê.

---

## Migração 019 (14/10/2026)

Pedido do dono (14/10): a lista de ligação aproveita o que o Apollo e a base já trouxeram, **sem gastar crédito**. Só a view `ob_cold_call_queue` mudou (`create or replace`); nenhuma tabela, nenhum objeto do motor, nem `ob_leads`/`people`/`targets`. **A régua não mudou.** Arquivo: [`019_ob_cold_call_lista_completa_campos.sql`](019_ob_cold_call_lista_completa_campos.sql); contrato para quem lê: item 9 de [Contratos](#contratos-que-quem-usa-a-view-precisa-saber).

| Coluna | Antes | Desde a `019` (primeiro não vazio) |
|---|---|---|
| `title` | `ob_leads.title` | `ob_leads.title` → `people.role` |
| `linkedin_url` | `ob_leads.linkedin_url` | `ob_leads.linkedin_url` → `variables->>'person linkedin url'` → `people.linkedin_page`; sem esquema, ganha `https://` |
| `company_domain` (nova, 34ª) | — | `variables->>'domain'` → `targets.domain` → domínio de `targets.url` → domínio do e-mail do lead, se não for provedor gratuito; sempre por `ob_norm_domain` |
| `company_linkedin_url` (nova, 35ª) | — | `variables->>'company linkedin url'` → `targets.linkedin_page`; sem esquema, ganha `https://` |

`targets` entra por `people.company_id` (chave primária: uma linha por pessoa, no máximo).

### Contagens (291 pessoas na fila, 14/10 às ~18 h UTC)

| | Antes | Depois | De onde veio o que entrou |
|---|---|---|---|
| Sem cargo | 9 | **0** | 9 de `people.role` |
| Sem LinkedIn da pessoa | 202 | **122** | 31 das `variables`, 49 de `people.linkedin_page` (o `people` tinha 53; em 4 as `variables` vieram antes) |
| Com site da empresa | — | **291** | 245 das `variables`, 23 de `targets.domain`, 0 de `targets.url`, 23 do e-mail |
| Com LinkedIn da empresa | — | **142** | 31 das `variables`, 111 de `targets.linkedin_page` |

### Formatos encontrados e decisões

Contados antes de decidir (só contagens, nenhuma pessoa listada):

- **LinkedIn:** todos os valores das cinco fontes já vêm com esquema, quase todos `http://www.linkedin.com/...` (o formato do export do Apollo). Na view: 166 `http://` e 3 `https://` na coluna da pessoa; 142 `http://` na da empresa. Nenhum sem esquema, com espaço nas pontas ou com consulta; 1 com barra final; 2 páginas de empresa em `targets` não são `/company/` (são outro tipo de página do LinkedIn) e saem como vieram. **Decisão:** sem esquema ganha `https://`; com esquema fica como veio. Trocar `http` por `https` mudaria o valor do lead em 87 linhas, o que o pedido proíbe. Se o dono quiser `https` em tudo, é uma troca de expressão na view.
- **Domínio:** `variables->>'domain'` vem como domínio puro ou como URL com `https://` e caminho (121); `targets.url` tem `https://`/`http://`, `www.`, consulta e maiúscula. Todos viram domínio limpo por `ob_norm_domain`: **0 fora do padrão** `nome.tld` na view. Nenhuma validação além de `ob_norm_domain` (a mesma normalização que alimenta o Apollo).
- **Provedor gratuito:** **reusada** a lista que já existe — a constante `c_free` (16 domínios: gmail, googlemail, hotmail, outlook, live, yahoo, yahoo.com.br, icloud, me, aol, proton.me, protonmail, uol, bol, terra, msn) de `ob_enrich_candidates` e `ob_cold_call_enrich_candidates`, com a mesma expressão (`ob_norm_email` + `split_part`). Ela vive como constante dentro dessas funções e não pode ser chamada, então foi copiada na view: **mudou lá, mude nos três lugares**. Hoje nenhum e-mail da fila é de provedor gratuito (nem de provedor fora da lista, conferido por padrão de nome): o filtro protege o futuro.
- **Cargo:** o do lead sai byte a byte (nenhum tem espaço nas pontas); o de `people.role` sai sem espaços nas pontas.

As expressões foram conferidas também com valores fictícios, numa consulta sem tabela: LinkedIn sem esquema ou com espaços → `https://...`; `HTTP://` mantido; só espaços → nulo; `https://www.Acme-Teste.com/sobre?x=1` → `acme-teste.com`; e-mail `@Hotmail.com` sem outra fonte → nulo. **Sem teste com dado real:** LinkedIn sem esquema e e-mail gratuito (0 casos na fila hoje).

### Prova de que a régua não mudou

| Prova | Como | Resultado |
|---|---|---|
| Antes de aplicar | Bloco `do` desfeito por `raise exception`: o corpo novo (md5 `81d88d62…`, igual ao do arquivo) como view temporária, comparado com a view no ar **num só comando** (mesma leitura) | 291 × 291 linhas, 291 casadas por `pk`; md5 das 31 colunas que não deveriam mudar = `b148bc1ef05536e9a886593220f25ffb` nos dois lados; `except all` nos dois sentidos = **0 e 0**. `title`: 0 trocados, 9 preenchidos. `linkedin_url`: 0 trocados, 80 preenchidos |
| O DDL, no mesmo bloco | `create or replace` exato na view real, desfeito | colunas 33 → 35, as 33 primeiras com o mesmo nome e tipo, as novas `text`; `reloptions`, `relacl` e comentário iguais. Depois do bloco: 33 colunas e `viewdef` `bb07c3bd…` (nada ficou) |
| Depois de aplicar | O inverso: a view da `018` recriada como temporária **a partir do texto aplicado** (`statements[1]` da `018`, `viewdef` `bb07c3bd…` conferido) contra a view no ar, num só comando | os mesmos números: md5 `b148bc1e…` dos dois lados, 0 e 0 diferenças, `title` 0 trocados / 9 preenchidos, `linkedin_url` 0 trocados / 80 preenchidos |
| Leitura avulsa | md5 das 31 colunas, por `pk` | `b148bc1e…` antes (18:05 UTC); `3f7760e1…` numa leitura às 18:15 — **a fila mudou sozinha** entre uma e outra (291 linhas nas duas) |
| Depois de aplicar, repetida | A mesma comparação `018` × no ar, num só comando, às 18:16 | md5 `3f7760e184af623b4c2663f18a7d1cd8` **dos dois lados**, 0 e 0 diferenças, `title` 0 trocados / 9 preenchidos, `linkedin_url` 0 trocados / 80 preenchidos: a mudança entre as leituras avulsas veio dos dados, não da `019` |

As 31 colunas: `pk, lead_id, people_id, first_name, last_name, company, email, pts_7d, pts_14d, pts_30d, faixa, aberturas, dias, emails, clicou, aceitou_li, motivo, last_signal_at, market, market_ambiguo, country, phone, phone_status, status_lista, primeira_entrega_em, ultima_entrega_em, faixa_ultima_entrega, subiu_de_faixa, nota_bloqueio, nota_hubspot, phone_dnc`.

**Conferência do aplicado:** `md5(statements[1])` = md5 do arquivo = `9459aabb1e66bff0f77c94c880eb2a2f` (17.557 bytes, LF); `md5(pg_get_viewdef(oid, true))` = `648eb4bcd5e632fd8b73d660ab4136bf` (o mesmo da view temporária do teste); `reloptions` = `{security_invoker=true}`; `relacl` = `{postgres=arwdDxtm/postgres,service_role=r/postgres}`; comentário igual (md5 `a6efae26…`).

**Quem lê a view continua funcionando.** `ob_cold_call_enrich_candidates(50, 90)` devolveu a mesma saída byte a byte antes e depois (md5 `f765667447161bed5e697dc425d8aa9b`): 184 sem telefone, 177 elegíveis, 50 ao Apollo, 127 restantes, 0 religar, 7 tentados no prazo. Ela lê da view só `pk`, `lead_id`, `people_id`, `faixa`, `pts_30d`, `last_signal_at` e `phone`; `ob_cold_call_register_delivery` também lê por nome. Nenhuma view depende desta (`pg_depend`).

### Tempo

Leitura completa, na ordenação da skill (a consulta do bloco 4 da suíte):

| Quando | ms |
|---|---|
| Antes | 1.008, 525, 533, 542, 527 |
| A view nova, dentro do bloco de teste | 546, 527, 531 |
| Depois | 665, 527, 522, 523, 532, 526 |

**Não piorou.** Numa série anterior, a primeira leitura depois de aplicar levou 4.761 ms — rodava ao mesmo tempo que uma chamada da RPC de candidatos (que lê a mesma view) disparada em paralelo; as outras quatro leituras dessa série ficaram em 531–541 ms.

### Rollback (não executado)

As colunas novas ficam no fim e `create or replace` não remove coluna: voltar exige `drop` + `create`. **Antes, voltar a skill** para não ler `company_domain`/`company_linkedin_url`. Depois:

```sql
begin;
drop view public.ob_cold_call_queue;
-- reaplicar o bloco "create or replace view public.ob_cold_call_queue ... ) hs;" da 018
-- (018_ob_cold_call_marca_nao_ligar.sql, linhas 11 a 250; já traz with (security_invoker = true))
comment on view public.ob_cold_call_queue is 'Cold call: fila de ligacao por engajamento real (motor ob_*). Uma linha por pessoa (pk = people_id, ou ob_leads.id se nulo) com abertura ou clique real nos ultimos 30 dias; pts_7d/pts_14d nulos = sem evento real naquela janela. Unica fonte de leitura da skill /cold-call. security_invoker; sem acesso para anon/authenticated (carrega telefone).';
revoke all on table public.ob_cold_call_queue from public, anon, authenticated, service_role;
grant select on table public.ob_cold_call_queue to service_role;
commit;
```

O `revoke` é obrigatório: recriada, a view recebe os privilégios padrão do schema `public` (`pg_default_acl` dá tudo a `anon` e `authenticated`). Conferir depois: `reloptions` = `{security_invoker=true}`; `relacl` = `{postgres=arwdDxtm/postgres,service_role=r/postgres}`; `md5(pg_get_viewdef('public.ob_cold_call_queue'::regclass, true))` = `bb07c3bd9969023e9a3cfd1a205ad1f1`. Nenhuma view depende desta; as duas RPCs que a leem são plpgsql e leem por nome.

## Migração 020 (14/10/2026)

**Por quê.** BUG-01 do QA de 14/10 (achado M1 do review da tarefa 6.0): a `019` preenchia o site e o LinkedIn da empresa com o cadastro (`targets`, via `people.company_id`) **sem conferir se era a mesma empresa** do lead, e com o cadastro **antes** do domínio do e-mail. O cadastro é o emprego **atual** que o Apollo achou; quando a pessoa trocou de empresa, a linha mostrava a empresa e o e-mail da campanha com o site ou o LinkedIn de outra. A skill (`csv-cold-call.md`) e o README do plugin já descreviam a trava. O dono escolheu, em 14/10, **pôr a trava no banco** (caminho (a)) em vez de voltar os textos. Decisão D37 em `tasks/prd-cold-call/contexto-e-decisoes.md`.

**O que mudou.** Só a view `ob_cold_call_queue` (`create or replace`), e só as duas últimas colunas. Mesmas 35 colunas, mesma ordem, mesmos tipos; `security_invoker`, permissões e comentário iguais. Arquivo: [`020_ob_cold_call_site_mesma_empresa.sql`](020_ob_cold_call_site_mesma_empresa.sql).

| Coluna | `019` | `020` (primeiro não vazio) |
|---|---|---|
| `company_domain` | `variables->>'domain'` → `targets.domain` → domínio de `targets.url` → domínio do e-mail, se não for gratuito | `variables->>'domain'` → domínio do e-mail, se não for gratuito → `targets.domain` → domínio de `targets.url`, **estes dois só se `mesma_empresa`** |
| `company_linkedin_url` | `variables->>'company linkedin url'` → `targets.linkedin_page` | `variables->>'company linkedin url'` → `targets.linkedin_page`, **só se `mesma_empresa`** |

`mesma_empresa` = existe `targets` para a pessoa **e** (`norm_name(targets.name) = norm_name(ob_leads.company)` **ou** o domínio do cadastro — `targets.domain`, senão `targets.url` — é o `variables->>'domain'` do lead ou o domínio do e-mail do lead). É a expressão sugerida no M1 do review da 6.0 e a mesma da consulta que o QA usou para medir o bug. `norm_name` ignora maiúscula, pontuação e sufixos (Inc., LLC, Ltda), mas **não** trata acento (`ACMÉ` vira `acm`).

### Prova

| Prova | Como | Resultado |
|---|---|---|
| Antes de aplicar | Corpo novo (o do arquivo) como view temporária, comparado com a view no ar (`019`) **num só comando** | 288 × 288, todas casadas por `pk`. md5 das 31 colunas da régua = `dab09bf58b31325fcf3ffdb3071907fe` **dos dois lados**; md5 das 33 colunas (as 31 + `title` + `linkedin_url`) = `0d3e6a58…` dos dois lados; **0** linhas diferentes nas 33. Site: 3 trocados (passam ao domínio do e-mail corporativo), 0 esvaziados, 0 preenchidos, 288 com site. LinkedIn da empresa: 3 esvaziados, 0 trocados, 138 com LinkedIn. **Regra documentada × view (a consulta do BUG-01 do `qa_report.md`): 3/3 divergências na `019` → 0/0 na `020`** |
| Conferência do aplicado | `supabase_migrations.schema_migrations` | versão `20261014204006`, um statement; `md5(statements[1])` = md5 do arquivo = `d831e61a060effa1af1507e24e83c652` (17.097 bytes, LF); `md5(pg_get_viewdef(oid, true))` = `4847ce0814c189fdd3a449e3b77810e2` (o mesmo da view temporária); `reloptions` = `{security_invoker=true}`; `relacl` = `{postgres=arwdDxtm/postgres,service_role=r/postgres}`; comentário igual (md5 `a6efae26…`); 35 colunas |
| Depois de aplicar | O inverso: a `019` recriada como temporária **a partir do texto aplicado** (`statements[1]` da `019`; `viewdef` `648eb4bc…` conferido) contra a view no ar, num só comando | 289 × 289 (a fila mudou sozinha entre as duas provas). md5 das 31 colunas = `409d5f67db69d35ec82c55ed8f44fac9` dos dois lados; 0 diferenças nas 33; só 3 sites e 3 LinkedIns de empresa diferentes |
| Suíte | Bloco 3 da `005`, do arquivo, sobre a `020` | **66 de 66** (ver [Bloco 3 do arquivo](#bloco-3-rodado-do-arquivo-14102026)) |

Quem lê a view continua funcionando: `ob_cold_call_enrich_candidates` lê só `pk`, `lead_id`, `people_id`, `faixa`, `pts_30d`, `last_signal_at` e `phone`, e `ob_cold_call_register_delivery` lê por nome — nenhuma das duas lê as colunas que mudaram.

### Rollback (não executado)

As colunas são as mesmas, então basta reaplicar a `019` — sem `drop`, sem `revoke`:

```sql
-- reaplicar o bloco "create or replace view public.ob_cold_call_queue ... ) cad;" da 019
-- (019_ob_cold_call_lista_completa_campos.sql, da linha 41 ao fim)
```

Conferir depois: `md5(pg_get_viewdef('public.ob_cold_call_queue'::regclass, true))` = `648eb4bcd5e632fd8b73d660ab4136bf`; `reloptions` e `relacl` como acima. E voltar o `csv-cold-call.md` e o README do plugin ao que a `019` faz, senão o BUG-01 reabre ao contrário.

## Migração 021 (14/10/2026)

**Por quê.** Tarefa 7.0 (pedido do dono em 14/10, D40): levar à lista o **setor** e o **número de funcionários** da empresa, que a busca de telefone já grava em `targets` (por `ob_enrich_apply`) e a view não lia. Não gasta crédito. Cidade, senioridade, área e headline ficaram de fora por decisão do dono.

**O que mudou.** Só a view `ob_cold_call_queue` (`create or replace`): duas colunas novas **no fim**, `company_industry` (36ª, `text`) e `company_headcount` (37ª, `integer`), só do cadastro da empresa e só quando `mesma_empresa` (a trava da `020`, a mesma expressão). As 35 anteriores ficaram iguais em nome, ordem, tipo e valor; `security_invoker`, permissões e comentário iguais. Arquivo: [`021_ob_cold_call_setor_funcionarios.sql`](021_ob_cold_call_setor_funcionarios.sql).

### Contagens (290 pessoas na fila, 15/10 às ~01:40 UTC)

| | Pessoas |
|---|---|
| Com cadastro de empresa (`people.company_id` → `targets`) | 280 |
| … que é a mesma empresa do lead (`mesma_empresa`) | **258** — 237 pelo nome, 21 só pelo domínio |
| … que é **outra** empresa (a trava barra) | 22 (21 delas com setor no cadastro) |
| Com setor (`company_industry`) | **248** (269 sem a trava; 10 da mesma empresa não têm setor no cadastro) |
| Com funcionários (`company_headcount`) | **248** (269 sem a trava); sempre os mesmos 248 que têm setor |
| Faixas de funcionários (como a planilha escreve) | `1 a 10` 7 · `11 a 50` 33 · `51 a 200` 65 · `201 a 500` 36 · `501 a 1.000` 17 · `1.001 a 5.000` 76 · `5.001 a 10.000` 4 · `mais de 10.000` 10 · em branco 42 |

Formatos (só contagens): funcionários entre 1 e 98.000, nenhum zero ou negativo; setor com 54 valores distintos, até 36 caracteres, todos ASCII, nenhum começando por caractere de fórmula, nenhum com quebra de linha ou espaço nas pontas, 1 com maiúscula (os outros vêm em minúsculas, como o Apollo escreve), 2 com vírgula, aspas ou ponto e vírgula (a consulta já põe aspas onde precisa).

### Prova

| Prova | Como | Resultado |
|---|---|---|
| Antes de aplicar | O corpo da `021` **montado no servidor** a partir do texto aplicado da `020` (`statements[1]`), com as duas trocas; o `md5` dele = md5 do arquivo (`157298167275dc01546dc4c18e596c97`, 17.421 bytes). Como view temporária, comparado com a view no ar (`020`) **num só comando**; e o DDL exato na view real, desfeito por `raise exception` | 290 × 290, 290 casadas por `pk`. md5 das 31 colunas da régua = `241c3d2dc26522722fb20dcef2a28306` **dos dois lados**; md5 das 35 colunas = `5afe0f40a26a37b21eda34c0d2e2c447` dos dois lados; `except all` nas 35, nos dois sentidos = **0 e 0**. DDL: 35 → 37 colunas, as 35 primeiras com nome e tipo iguais, as novas `company_industry:text` e `company_headcount:integer`; `reloptions`, `relacl` e comentário iguais; `viewdef` da view real = o da temporária (`a751f4c5…`) |
| Conferência do aplicado | `supabase_migrations.schema_migrations` | versão `20261015014134`, um statement; `md5(statements[1])` = md5 do arquivo = `157298167275dc01546dc4c18e596c97` (17.421 bytes, LF); `md5(pg_get_viewdef(oid, true))` = `a751f4c5108d3d0443516cded721e92c`; `reloptions` = `{security_invoker=true}`; `relacl` = `{postgres=arwdDxtm/postgres,service_role=r/postgres}`; comentário igual (md5 `a6efae26…`); 37 colunas; nenhuma view depende desta |
| Depois de aplicar | O inverso: a `020` recriada como temporária **a partir do texto aplicado** (`viewdef` `4847ce08…` conferido) contra a view no ar, num só comando | 290 × 290; md5 das 31 colunas = `241c3d2d…` e das 35 = `5afe0f40…` dos dois lados; `except all` 0 e 0 |
| Suíte | Bloco 2 da `005`, do arquivo (com as asserções novas 111 e 112) | **26 de 26** (md5 do texto executado `a2780c86…` = linhas 133–245). A 112 recalcula a trava por conta própria: com a coluna sem trava, ela daria pelo menos 21 violações (as 21 pessoas de outra empresa com setor no cadastro) |

Quem lê a view continua funcionando: `ob_cold_call_enrich_candidates(50, 90)` rodou depois de aplicar (estável, só leitura; lê só `pk`, `lead_id`, `people_id`, `faixa`, `pts_30d`, `last_signal_at` e `phone`), e `ob_cold_call_register_delivery` lê por nome — nenhuma das duas lê as colunas novas.

**Os blocos 1, 3 e 4 da suíte não foram rodados de novo**: a régua é a mesma (md5 das 31 colunas, acima), o bloco 3 não lê as colunas novas e a `021` não muda nenhuma das 35 que ele exercita.

### Rollback (não executado)

As colunas novas ficam no fim e `create or replace` não remove coluna: voltar exige `drop` + `create`. **Antes, voltar a skill** (a consulta de 21 colunas e o modelo do painel da 0.6.0), senão a consulta falha por coluna inexistente e todo painel novo é recusado. Depois:

```sql
begin;
drop view public.ob_cold_call_queue;
-- reaplicar o bloco "create or replace view public.ob_cold_call_queue ... ) cad;" da 020
-- (020_ob_cold_call_site_mesma_empresa.sql, da linha 23 ao fim; já traz with (security_invoker = true))
comment on view public.ob_cold_call_queue is 'Cold call: fila de ligacao por engajamento real (motor ob_*). Uma linha por pessoa (pk = people_id, ou ob_leads.id se nulo) com abertura ou clique real nos ultimos 30 dias; pts_7d/pts_14d nulos = sem evento real naquela janela. Unica fonte de leitura da skill /cold-call. security_invoker; sem acesso para anon/authenticated (carrega telefone).';
revoke all on table public.ob_cold_call_queue from public, anon, authenticated, service_role;
grant select on table public.ob_cold_call_queue to service_role;
commit;
```

O `revoke` é obrigatório (recriada, a view recebe o `pg_default_acl` do schema `public`). Conferir depois: `md5(pg_get_viewdef('public.ob_cold_call_queue'::regclass, true))` = `4847ce0814c189fdd3a449e3b77810e2`; `reloptions` e `relacl` como acima; 35 colunas. Nenhuma view depende desta; as duas RPCs que a leem são plpgsql e leem por nome. E voltar a asserção 111 da suíte para as 35 colunas (ou tirá-la).

## Tarefa 8.0 — pedido sem retorno e omitidos (16/11/2026)

**Por quê.** O alerta `cold_call_enrich:pendente_48h` (ramo 1 da `017`) abria sempre que **qualquer** linha de `ob_cold_call_phone_enrich` ficava `pending` de 48 h a 7 dias, e dizia que o webhook "não recebeu o retorno". Mas o webhook estava saudável: o Apollo às vezes **omite** uma pessoa do retorno e devolve as outras do mesmo pedido. Em 16/11: 11 pendentes em 385 pessoas pedidas com `apollo_request_id`, em 8 pedidos, **nenhum** pedido inteiro sem retorno. O alerta aberto em 15/11 vinha de um pedido de 13/11 com 8 linhas e 1 pendente. Decisão do dono em 16/11 (D42); registro completo em [`tasks/prd-cold-call/08_task.md`](tasks/prd-cold-call/08_task.md).

**O que mudou** (migração [`022_ob_cold_call_pedido_sem_retorno.sql`](022_ob_cold_call_pedido_sem_retorno.sql)):

| Objeto | Antes | Desde a `022` |
|---|---|---|
| `ob_cold_call_enrich_alerts()` ramo 1 | `pendente_48h`: qualquer linha `pending` de 48 h a 7 dias | `pedido_sem_retorno`: um pedido (`apollo_request_id`) com **todas** as linhas `pending` há mais de 2 h e menos de 7 dias; linha `pending` sem `apollo_request_id` conta como pedido próprio. Texto: o Apollo não devolveu nenhum retorno do pedido, o webhook pode ter parado. Severidade `warn`, como antes |
| ramos 2 e 3, tratamento de erro | — | byte a byte os da `017` (md5 do trecho `6d312256…` nos dois corpos); o `declare` ganhou `v_p` |
| `ob_cold_call_enrich_fecha_omitidos(p_dry_run)` | — | nova: `pending` há mais de 1 h num pedido em que outra linha está `found`/`not_found` (que não seja um fecho dela mesma) → `not_found`, `resolved_at = now()`, `error_reason = 'apollo_omitiu'` |
| cron `ob_cold_call_enrich_omitidos` | — | jobid 147, `41 * * * *`, chamada real |
| `ob_engine_alerts()` | `85efb7fe…` | **o mesmo** (`85efb7fe…`): chama a função acima pelo ramo 19, mesma assinatura |

**Os limites.** 2 h e 1 h foram escolhidos pelos tempos medidos nas 374 linhas com `apollo_request_id` já resolvidas pelo retorno (das 385 pedidas; 14/10 a 13/11), de `attempted_at` a `resolved_at`: mediana 9 s, p90 89 s, **máximo 4,7 min** (284 s). 1 h é ~12 vezes o pior caso visto; 2 h dá ao alerta folga sobre o fecho e avisa no mesmo dia da execução das 13:17 UTC (entre 15:17 e 15:30 UTC). **Para refazer a medida, exclua `error_reason = 'apollo_omitiu'`** (e qualquer linha com motivo): nessas, `resolved_at` é a hora do fecho, não do retorno — sem o filtro o máximo sobe para 780 h. A consulta pronta é a §5 da `011`.

**Por que a chave mudou** (em vez de manter `pendente_48h`): o significado mudou, e o nome "48h" ficaria errado. Efeito no estado: `pendente_48h` deixou de ser emitida e o cron 38 a fechou às **13:30:03 UTC de 16/11** (`ob_alert_log`: `recover`, classe `resolvido`, postado no Discord). O motivo postado veio de `ob_alert_motivo` (função do motor, **não** alterada): "O retorno do Apollo chegou para os pedidos pendentes." — **impreciso**: os pedidos saíram de `pending` pelo fecho dos omitidos, não por retorno. Para `pedido_sem_retorno`, `ob_alert_motivo` não tem ramo e cai no genérico ⚪ "A condição deixou de aparecer, sem prova de solução." Um ramo próprio no `ob_alert_motivo` é mudança no motor: fica como proposta (ver `08_task.md`). Se o fecho tivesse rodado depois das 13:30, o motivo seria "Encerrado sem prova de solução: ainda há pedido de telefone pendente…" — por isso a `022` foi aplicada às 13:26 e o fecho real rodou às 13:26:35.

**Segundo escritor.** `ob_cold_call_phone_apply` continua o único escritor de `people.phones` e de tudo o mais em `ob_cold_call_phone_enrich`, mas não servia para o fecho: o evento `tentativa` grava `attempted_at = now()`, soma `attempts` (fora do caso "em voo") e regrava `apollo_request_id` com o que a edge manda (nulo fora do `pending`) — mudaria o prazo de nova tentativa e apagaria a prova do pedido. `ob_cold_call_enrich_fecha_omitidos` só faz `pending` → `not_found` e só mexe em `status`, `resolved_at` e `error_reason`.

**Riscos registrados.**

- **Retorno atrasado depois do fecho se perde.** O webhook (`ob_cold_call_phone_apply`, evento `webhook`) ignora linha que não está `pending` (`ja_resolvido`), e a edge responde 202, então o Apollo não reenvia. Margem: 1 h contra 4,7 min. Nenhum dos 11 pendentes de 16/11 tinha retorno (o mais novo, de 13/11, estava havia 3 dias). Se acontecer, a pessoa só ganha telefone na nova busca, em 90 dias.
- **Corrida com o webhook.** O `UPDATE` reconfere `status = 'pending'` na linha que trava (o retorno que chegou antes ganha). Um retorno com várias pessoas e o fecho podem, em tese, travar linhas em ordens diferentes: o Postgres aborta um dos dois (o cron tenta de novo na hora seguinte). Não observado.
- **Pedido inteiro sem retorno continua `pending`** e espera 90 dias (o alerta avisa de 2 h a 7 dias). Passados 7 dias, o alerta fecha sem o telefone ter chegado — como antes.

### Números

| | Antes (16/11, 13:2x UTC) | Depois (13:26:35) |
|---|---|---|
| `pending` | 11 (8 pedidos, de 15/10 01:27 a 13/11 13:17) | **0** |
| `found` | 412 | 412 |
| `not_found` | 15 | 15 + **11 `apollo_omitiu`** |
| Alerta `cold_call_enrich:*` emitido por `ob_cold_call_enrich_alerts()` | `pendente_48h` | **nenhum** |

Simulação (`fecha_omitidos(true)`, 13:26:31): `fechados` 11, `pedidos` 8, `mais_antigo_horas` 779, `pendentes_restantes` 0. Real (13:26:35): os mesmos números. Impressão digital das 11 linhas (`pk`, `attempted_at`, `attempts`, `credits_est`, `apollo_request_id`, `apollo_person_id`): `78ecf3e8…` antes e depois — só `status`, `resolved_at` e `error_reason` mudaram.

### Provas

| Prova | Resultado |
|---|---|
| Corpo vivo antes = `017` | `md5(prosrc)` de `ob_cold_call_enrich_alerts` = `ecc63749bd083bd4ea25751e7dde4cae` = corpo do arquivo `017` |
| Ensaio antes de aplicar | um `do` executou o texto da `022` e o da `023` e terminou em erro proposital: md5 dos dois textos calculado pelo Postgres = md5 dos arquivos (`264d6afa…`, e a `023` na versão do momento); depois do ensaio, nenhuma função nova, nenhum cron novo, nenhuma linha `zz-teste-`. A primeira rodada acusou a asserção 16 (`"char" \|\| text`) e a segunda a 02 (tamanho do trecho esperado): defeitos da suíte, corrigidos |
| Migração aplicada | versão `20261116132625`, um statement, `md5(statements[1])` = md5 do arquivo = `264d6afad160da831bf748d0b4330589` (10.684 bytes, LF) |
| Corpos depois | `ob_cold_call_enrich_alerts` `d6f3b40491e723c92e683c48947790dc`; `ob_cold_call_enrich_fecha_omitidos` `8db3644f60293185e3a8ab8ef55e1373`; `ob_engine_alerts` `85efb7fe788471b59bcbeeb408e77154` (igual a antes); `ob_alert_motivo` `87741e39…`, `ob_cold_call_phone_apply` `69303fa5…`, `ob_cold_call_enrich_candidates` `ae187638…` (iguais) |
| Suíte `023`, do arquivo, depois de aplicar | **20 de 20**; md5 do texto executado (Postgres) = md5 do arquivo = `6a3ab1d2262a87f97ca685e2f37fec7a` |
| Rollback, ensaiado e desfeito | o trecho do `022_rollback_…` entre o `begin` e o `commit` (md5 `5ea32943…` = o do arquivo, sem a quebra final) executado num `do` que termina em erro: `ob_cold_call_enrich_alerts` voltou a `ecc63749…`, função nova e cron sumiram, `ob_engine_alerts` `85efb7fe…`; nada ficou |

### Rollback (não executado)

[`022_rollback_ob_cold_call_pedido_sem_retorno.sql`](022_rollback_ob_cold_call_pedido_sem_retorno.sql): tira o cron, apaga a função de fecho e recria o corpo da `017` (confere antes que o vivo é `d6f3b404…`). As 11 linhas fechadas ficam fechadas; reabri-las faria `pendente_48h` voltar a abrir por elas (o `update` está no arquivo, comentado, para o dono decidir).

### Tratamento do review (migração 024, 16/11/2026)

O review ([`tasks/prd-cold-call/08_task_review.md`](tasks/prd-cold-call/08_task_review.md)) aprovou com observações; o tratamento está em `08_task.md`, seção "Tratamento do review". No banco, só a migração [`024_ob_cold_call_vigia_fecho_omitidos.sql`](024_ob_cold_call_vigia_fecho_omitidos.sql) (versão `20261116140212`):

| Objeto | `022` | `024` |
|---|---|---|
| `ob_cold_call_enrich_alerts()` | ramos 1, 2, 3 (`d6f3b404…`) | **+ ramo 1b** `cold_call_enrich:fecho_omitidos_parado` (`warn`): `pending` há mais de 3 h num pedido em que outra linha já saiu de `pending`. Corpo `84da0f99c5a299ea235a74bb2fe3ea16`; o trecho até o ramo 1b (`f6c6a0d3…`) e o dos ramos 2/3 (`6d312256…`) são os da `022`/`017` |
| `ob_cold_call_enrich_fecha_omitidos()` | prova = irmã `found`/`not_found` que não seja `apollo_omitiu` (`8db3644f…`) | prova = irmã `found`/`not_found` **com `error_reason` nulo** (`0bfb6be72f33d3ebdb336eef286504a9`) |
| cron, permissões, `ob_engine_alerts`, `ob_alert_motivo`, `ob_cold_call_phone_apply` | — | **iguais** (md5 conferidos na `023`) |

- **Por que 3 h no vigia:** o cron roda de hora em hora (minuto 41) e só fecha depois de 1 h, então o omitido sai entre 1 h e 2 h depois do pedido. Com 3 h, ao menos uma rodada falhou ou não fechou. O vigia aceita qualquer irmã resolvida (inclusive um fecho), então também acusa a linha que o fecho, de propósito, não toca.
- **Por que `error_reason` nulo como prova de retorno:** numa linha com `apollo_request_id`, só o webhook resolve deixando `error_reason` nulo (`ob_cold_call_phone_apply` zera o campo); o fecho grava `apollo_omitiu`. Em 16/11, as 381 provas tinham `error_reason` nulo e 0 tinham outro motivo: nada muda hoje. Daqui em diante, **um fecho à mão tem de gravar um `error_reason`** (ex.: `fechado_a_mao`) para não ser tomado como retorno do Apollo.
- **Risco residual (M1, cenário 1):** um erro **nosso** numa linha do webhook (`ob_cold_call_phone_apply` engole a exceção por linha, a edge responde 202 e o Apollo não reenvia) deixa a linha `pending`; uma hora depois o fecho a rotula `apollo_omitiu`. Variante: o deadlock raro entre o fecho e um retorno atrasado que chegue no minuto 41, se a vítima for o webhook (m5). Distinguir exige que a `phone_apply` ou a edge deixem marca na linha — mudança em função que produção chama, decisão do dono (D3 do review). Até lá, a §1 da `011` mostra `apollo_omitiu_24h` e `taxa_omissao_pct` (2,8% em 16/11): uma alta é o sinal.
- **Decisões que ficam (D4, D5):** um pedido de **uma** pessoa só, omitida, é indistinguível de webhook parado e abre `pedido_sem_retorno` (caso 21 da `023`); o limiar de 2 h fica (25× o pior retorno visto, avisa no mesmo dia). Não foram mudados.
- **Não feito, para o dono:** D1 (ramo próprio no `ob_alert_motivo`), D2 (aviso no Discord sobre o 🟢 de 13:30), D3 (rótulo neutro e reabrir no retorno atrasado), D6 (pedido inteiro pendente 90 dias).

**Provas.** Ensaio antes de aplicar: a `024` e a `023` num `do` desfeito, md5 dos dois textos calculado pelo Postgres = arquivos (`e9b53139…`, `c2217a79…`), **27/27** (em `postgres_logs` 14:01:28 UTC); nada ficou. Aplicada: `md5(statements[1])` = `e9b53139c340e18ede4941f346972810` (12.177 bytes, LF). Suíte do arquivo depois de aplicar: **27/27**, md5 `c2217a79…` (`postgres_logs` 14:03:43). Rollback ensaiado e desfeito (`postgres_logs` 14:04:52): com a `024` no ar, o `022_rollback` aborta pela guarda; o `024_rollback` volta os corpos a `d6f3b404…`/`8db3644f…` (permissões iguais); em seguida o `022_rollback` volta a `ecc63749…`, sem função de fecho e sem cron; `ob_engine_alerts` `85efb7fe…` o tempo todo (md5 dos trechos executados = arquivos, `578a6335…` e `6d0806f6…`). Simulação do fecho na produção depois de aplicar: 0 a fechar; `ob_cold_call_enrich_alerts()` sem nenhuma linha.

**Rollback (não executado):** primeiro [`024_rollback_ob_cold_call_vigia_fecho_omitidos.sql`](024_rollback_ob_cold_call_vigia_fecho_omitidos.sql) (guarda: corpos `84da0f99…`/`0bfb6be7…`), depois, se for desfazer tudo, o `022_rollback_…` (guarda: `d6f3b404…`/`8db3644f…`; aborta se a `024` ainda estiver no ar).
