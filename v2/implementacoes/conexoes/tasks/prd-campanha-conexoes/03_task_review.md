# Review: Task 3.0 - `ob-cx-enrich`, `ob_cx_enrich_runs` e o cron de espera

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14
**Arquivo da task**: 03_task.md
**Status**: MUDANÇAS SOLICITADAS → **tratadas em 15/10** (seção "Tratamento", no fim)

## Resumo

A 3.0 entrega a peça mais delicada da feature, e o caminho feliz está certo e provado ao vivo:

- o run é sempre assíncrono, com `maxTotalChargeUsd` e `maxItems` no próprio run;
- `profileScraperMode` vai fixado no corpo;
- o token vai no header;
- o dataset é pedido com `fields` e reduzido antes de chegar ao banco;
- a reserva arredonda o teto **para cima** e só cria o run se ele couber no saldo, com `FOR UPDATE` na rodada;
- a colheita anda por `harvest_offset` e fecha uma vez só;
- `zero_linhas` é falha;
- `fora_da_rede` nunca é tocado;
- `plan` só lê, e `start`/`cancel` simulam por padrão;
- o cron só chama a edge quando há trabalho.

O piloto de 5 custou exatamente o teto (US$ 0,0200 + 0,0201). A colheita foi feita **pelo cron**, sem colidir com o
`ob_tick`, e nada de texto de perfil saiu em resposta, log ou evento.

Os achados estão onde a tarefa pediu foco: **dinheiro em caminho de falha**. Nenhum faz o gasto passar do
`budget_usd`, porque o teto único segura tudo. Mas três invariantes que a tarefa e o README afirmam **não valem** no
código:

1. Uma falha de run de **empresa** volta para a fila, e o cron relança sozinho a cada ciclo, sem limite, até o teto
   (M1).
2. O custo é gravado com `round(…, 4)`, que pode ficar **abaixo** do real. No custo de IA, que a 5.0 vai usar, fica
   abaixo quase sempre (M2).
3. `inicio_incerto` **não** impede pagar duas vezes pelas mesmas pessoas, ao contrário do que dizem o CX-36 e a
   dívida. E o `cancel` libera o teto de um run cujo POST pode estar em voo (M3).

Há mais quatro pontos: o orçamento de tempo da edge tem conta errada (M4); os contadores do elo pessoa → empresa e de
linhas não casadas são calculados e jogados fora (M5); empresa sem saldo trava a rodada em silêncio (M6); e 53 das 811
chaves (6,5%) nunca passaram pela Apify (M7).

Nada disso está em risco **agora**. Não há run aberto, `ob_cx_enrich_has_work()` = `false` e o cron roda sem chamar
ninguém. Mas M1–M3 têm de estar corrigidos **antes do próximo run pago** (o de 811, na 9.0), e M2 antes de a 5.0
gravar custo de IA.

**Reconferido no banco (só leitura, 14/10 BRT, depois da execução):**

- `md5(prosrc)` das **15 funções da `009` + `ob_cx_enrich_poll_kick`** é igual ao corpo extraído dos arquivos
  `009`/`010` (LF, sem CR). Exemplos: `ob_cx_enrich_harvest` `3441b804…`, `ob_cx_enrich_reserve` `cf44720c…`,
  `ob_cx_enrich_poll_kick` `07a38aac…`. Todas têm `search_path=public, pg_temp`, `EXECUTE` só para
  `postgres`/`service_role`, e as escritoras têm `lock_timeout=5s` e `SECURITY DEFINER`.
- Suíte `009`: o md5 em disco é `61da99c68c75ae006945a0cff7f8afd4` (30.147 bytes). O `query_logs` mostra
  `[ARQUIVO md5=61da99c6… bytes=30147] PLACAR 009 … 24/24 OK. SUITE ENCERRADA COM ROLLBACK.` às 00:07:23 UTC. A `006`
  passou 12/12 (`35bbc9cf…`) às 00:08:04 UTC. A prova do cron (`PROVA 010`, 00:12:57) cobre `sem_trabalho`,
  `segredo_invalido`, `secret_ausente` e o job ativo, mas **não** `secret_lookup_failed` (m6).
- Rodei aqui `node 011_ob_cx_enrich.unit.test.mjs`: **28/28**. `node 011_ob_cx_enrich.mutantes.mjs`: **21 de 21**.
  Rodei também **14 mutantes meus** contra a mesma suíte, e **9 escaparam** (m6).
- Edge publicada `ob-cx-enrich` v1 (`verify_jwt=false`): o `get_edge_function` foi lido inteiro contra o arquivo
  (md5 em disco `fe175e83…`), sem diferença à leitura. O MCP devolve JSON, então isto **não** é md5. A conferência
  por byte é a que o executor fez pela CLI.
- **A sonda `ob-cx-probe-apify` continua publicada** (v1, `ACTIVE`, `verify_jwt=false`), como a tarefa já avisa.
- Estado vivo:
  - rodada `e57624d3` em `enriquecendo`, `spent_usd` 0,0401 de 15;
  - 2 runs `colhido`: o de perfil com `cost_detail` `usage = eventos = piso = 0,02`; o de empresa, `auto=true`, com
    0,02005 gravado como 0,0201;
  - 10 pedidos `colhido`;
  - 5 perfis e 5 empresas;
  - 811 itens `listado`;
  - zero `ob_cx_ai_calls`;
  - `ob_cx_cost_daily` soma 0,0401 = `spent_usd`.
- A trilha `ob_cx_events` 74–80 (`enriquecimento_autorizado`, 2× `run_reservado`/`run_iniciado`/`run_colhido`) só
  tem chaves numéricas e códigos.
- `net._http_response`, auditado **por forma**:
  - 238562 `plan`: 200, 1.262 bytes;
  - 238563 `start` simulado: 200, 2 runs;
  - 238564: 401 `nao_autorizado`;
  - 238565 `start` gravando: 200;
  - 238568 (poll do cron, 00:17) e 238571 (00:27): 200, 2 runs e 1 run.

  Nenhuma chave de texto livre além de `o_que_fazer`.
- `function_logs` da edge na janela: 4 linhas, só contadores e motivos.
- `cron.job_run_details`: `ob_cx_enrich_poll` `succeeded` às 00:17:00 e 00:27:00. `ob_tick_*` rodaram às :16 e
  :18 e às :26 e :28. A edge terminou às 00:17:01,6. **Sem colisão no mesmo segundo.**
- Chaves da rodada: **53 de 811 não são ASCII** (`joão-…` decodificado). As 5 do piloto eram todas ASCII (M7).

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/009_ob_cx_enrich_apply.sql` | ⚠️ Problemas | 6 major (M1, M2, M3, M5, M6, M7) + 4 minor |
| `v2/implementacoes/conexoes/009_ob_cx_enrich_apply.test.sql` | ⚠️ Problemas | 1 minor (lacunas que esconderam M1/M2) |
| `v2/implementacoes/conexoes/010_ob_cx_enrich_cron.sql` | ✅ OK | 0 (a prova do `secret_lookup_failed` está na m6) |
| `v2/implementacoes/conexoes/edge-functions/ob-cx-enrich/index.ts` | ⚠️ Problemas | 2 major (M4, M5) + 3 minor |
| `v2/implementacoes/conexoes/011_ob_cx_enrich.unit.test.mjs` / `.mutantes.mjs` | ⚠️ Problemas | 1 minor (9 mutantes escapam) |
| `v2/implementacoes/conexoes/edge-functions/ob-cx-probe-apify/index.ts` | ⚠️ Problemas | 1 minor (publicada; corre sem teto) |
| `v2/implementacoes/conexoes/README.md` (CX-34…CX-41, integração, dívidas) | ⚠️ Problemas | M3 (contrato falso) + 1 minor |
| `v2/implementacoes/conexoes/CLAUDE.md` | ⚠️ Problemas | 1 minor |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 1 minor |
| `CREDENCIAIS.md` | ✅ OK | 0 |
| `tasks/prd-campanha-conexoes/03_task.md` · `tasks.md` | ⚠️ Problemas | 1 minor |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. Nenhum caminho faz o gasto passar do `budget_usd` da rodada, e não há texto cru
do ator persistido ou logado por nós.

### 🟡 Problemas Major

**M1. Run de EMPRESA que falha volta à fila, e o cron relança sozinho a cada ciclo, sem limite, até esgotar o teto**
— `009_ob_cx_enrich_apply.sql:993-1011`, `:236-241`, `:1140-1158`; `edge-functions/ob-cx-enrich/index.ts:473-491`.
**CONFIRMADO por leitura de código.**

No fechamento, um run de empresa que termina em `zero_linhas`, `FAILED`, `TIMED-OUT` ou `ABORTED` (sem cancelamento)
segue este caminho:

1. Recebe `v_motivo := null` (só perfil vira `sem_dado`) e os pedidos ficam `falhou`.
2. `ob_cx_enrich_candidates(…,'company')` só exclui pedido `pedido` em run aberto e `nao_encontrado`. Então os
   mesmos slugs **voltam a ser candidatos**.
3. `ob_cx_enrich_has_work()` vê candidato com saldo e devolve `true`.
4. O cron do próximo ciclo (`17,27,47,57`) chama `poll`, que chama `ob_cx_enrich_reserve(…,'company', p_auto=>true)`,
   e um **run novo** é lançado.

Não existe contador de tentativas nem evento que pare o laço. O caso que a tarefa manda tratar como falha
("campo de entrada errado ⇒ `zero_linhas`") é exatamente o que repete para sempre: cada ciclo paga o
`apify-actor-start` mais o que o ator cobrar antes de falhar, 4 vezes por hora, sem ninguém olhando. O CX-37 diz
"sem laço pagando o mesmo erro", mas isso só vale para o **lançamento** (`lancado.status !== "rodando"`), não para o
**run** que falha. O mesmo vale para um slug "veneno" que derruba o ator: o lote é refeito até sobrar só ele, e depois
ele sozinho, indefinidamente.

**Correção sugerida:** limitar por chave e por rodada, e deixar rastro.

```sql
-- em ob_cx_enrich_candidates (company): nao re-pedir quem ja falhou N vezes
and (select count(*) from public.ob_cx_enrich_requests q
      where q.kind = 'company' and q.key = p.company_slug and q.status = 'falhou') < 2
-- e no fechamento de run auto que falhou por zero_linhas/apify_run_failed: evento que trava o p_auto
insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
values (v_run.round_id, v_round.phase, 'enriquecimento_pausado', v_actor,
        jsonb_build_object('kind', v_run.kind, 'motivo', v_final_err));
-- e em reserve(p_auto): o ultimo evento entre autorizado/cancelado/PAUSADO decide
```

Acrescentar à `009` o caso "run de empresa `zero_linhas` ⇒ `has_work()` = `false` e `reserve(auto)` =
`nada_a_fazer`". Para perfil, o mesmo `zero_linhas` de um único perfil inexistente deixa o item `listado` para
sempre, e cada `start` manual paga de novo. Vale o mesmo contador, que depois de N tentativas marca `sem_dado` com um
motivo próprio (`perfil_sem_retorno`).

**M2. O custo é gravado com `round(…, 4)`, não arredondado para cima: pode ficar ABAIXO do real e, no custo de IA, quase
sempre fica** — `009_ob_cx_enrich_apply.sql:986`, `:1207`, `:1242`; `README.md:91,97,109`. **CONFIRMADO** (colunas:
`spent_usd numeric(12,4)`, `ob_cx_enrich_runs.cost_usd numeric(10,4)`, `ob_cx_ai_calls.cost_usd numeric(10,6)`).

- Colheita: `v_custo := round(greatest(usage, eventos, piso), 4)`. Um `usageTotalUsd` de 0,020049 vira 0,0200. Hoje
  o piso (n × 0,004 + 0,00005) termina em 5 e arredonda para cima por coincidência: é isso que o README chama de
  "arredondado para cima em 4 casas" (`README.md:109`), e o código não faz isso.
- **IA (CX-41, para a 5.0):** `spent_usd = spent_usd + round(p_cost_usd, 4)`. Uma chamada de triagem típica no
  `gemini-2.0-flash` (~1.500 tokens de entrada e 200 de saída ≈ US$ 0,00023) soma **0,0002**. Uma de 0,00004 soma
  **zero**. Com 811 chamadas, `spent_usd` fica sistematicamente abaixo do real. A view, que soma o `numeric(10,6)`
  de `ob_cx_ai_calls`, **diverge** de `spent_usd`, ao contrário do CX-41 ("a soma por rodada **é** `spent_usd`"). A
  asserção 22/23 da `009` usa 0,0123, que tem 4 casas, e não vê isso.

**Correção sugerida:** arredondar **para cima** nos dois lugares, ou guardar com 6 casas.

```sql
v_custo := ceil(greatest(coalesce(v_usage,0), coalesce(v_eventos,0), v_piso) * 10000) / 10000;
-- ob_cx_ai_cost_record: preferivel subir spent_usd para numeric(12,6) (tabela da feature) e somar o valor exato;
-- no minimo: spent_usd = spent_usd + ceil(p_cost_usd * 10000) / 10000
```

E uma asserção com `p_cost_usd = 0.00004` que exige `spent_usd` ≥ o real e a soma da view = `spent_usd`.

**M3. `inicio_incerto` NÃO impede pagar duas vezes pelas mesmas pessoas, e o `cancel` libera o teto de um run cujo
POST pode estar em voo** — `009_ob_cx_enrich_apply.sql:693-695`, `:223-226`, `:1119-1124`;
`edge-functions/ob-cx-enrich/index.ts:291-297`, `:313-318`; `README.md:92` (CX-36), `:137` (dívida). **CONFIRMADO**:
a própria asserção 21 da `009` re-reserva a pessoa do run incerto.

**(a) O contrato diz o contrário do código.** O CX-36 diz "liberar faria um segundo run pagar pelas mesmas pessoas".
A dívida diz "o teto do run fica preso (**não paga duas vezes pelo mesmo grupo**); a pessoa volta à fila". As duas
frases não podem valer juntas. `ob_cx_enrich_run_fail` põe os pedidos em `falhou`, e `ob_cx_enrich_candidates` só
exclui `pedido` em run aberto. Então o **próximo start re-pede as mesmas pessoas**. Se o run incerto existir na Apify,
paga-se duas vezes, e o resultado do primeiro nunca é colhido (não há `runId`). O que o teto preso garante é **outra
coisa**: o gasto somado continua dentro de `budget_usd`, porque o possível gasto do órfão está contado. Isso é bom,
mas não é o que está escrito. E o teto fica preso **para sempre**: não há RPC para conciliar um `inicio_incerto`.

**(b) O `cancel` contradiz a mesma filosofia.** Para run `iniciado`, ele grava `status='cancelado'`, `cost_usd = 0`
e `finished_at = now()`, e com isso **libera** o teto. Mas `iniciado` também é o estado de um `start` cujo POST está
em voo (até 30 s). Se a Apify aceitar, `ob_cx_enrich_started` recusa (`estado_invalido`) e a edge aborta o run. O
que a Apify cobrou até o abort (início, itens dos primeiros segundos) **nunca é registrado**: custo abaixo do real, e
o resultado do abort nem é gravado.

**Correção sugerida:**

1. Reescrever o CX-36 e a dívida com a garantia real: "o teto fica preso, então o gasto somado nunca passa do
   orçamento. A pessoa volta à fila e **pode ser paga duas vezes** se o run órfão existiu."
2. Ou mudar o comportamento. Um status de pedido `incerto` que **segura** as chaves fora dos candidatos até uma
   conciliação explícita (RPC `ob_cx_enrich_settle_uncertain(run_id, apify_run_id|null, custo)` + rotina que lista
   `GET /v2/acts/{ator}/runs?desc=1` na janela do `created_at`).
3. No `cancel`, tratar `iniciado` com menos de `INICIO_ORFAO_MS` como **em voo**: marcar `cancel_requested_at` e
   deixar o `started`/`run_fail` decidirem, em vez de zerar o custo.
4. Quando o `started` falhar e a edge abortar, chamar `run_fail` com o `apify_run_id`, para o run poder ser colhido
   e cobrado.

**M4. O orçamento de tempo da edge tem conta errada, e dois caminhos passam da parede de 150 s** —
`edge-functions/ob-cx-enrich/index.ts:52-55`, `:356-377`, `:475-495`. **PLAUSÍVEL** (exige respostas lentas).

O comentário diz "uma chamada (30 s) + RPC (15 s) + fechamento (30 + 15 s) = 90 s -> 80 + 60 cabe". A soma dá 90,
e 80 + 90 = 170 s. Nos caminhos que lançam run, o pior caso depois da última checagem é: reserva (15 s), POST (30 s),
`started` (15 s) e abort do órfão (30 s). São 90 s. No `poll` ainda vem o `plano` final (15 s, sem checagem):

- `start`: 80 + 90 = **170 s**;
- `poll` com encadeamento de empresa: 80 + 90 + 15 = **185 s**.

A parede derruba a edge justamente **entre o POST aceito e o `started`**. O run fica `iniciado`, vira `inicio_incerto`
5 min depois e cai no M3: órfão pagando e pessoas na fila de novo. Dois mutantes meus **escapam** da `011`: tirar a
checagem antes do GET de custo (`:442`) e encadear empresas sem checar o tempo (`:475`).

**Correção sugerida:** checar com folga para o pior caso de cada passo (por exemplo `if (c.now() - c.t0 > 150_000 -
95_000)` antes de reservar/lançar), não fazer o `plano` final se `semTempo`, corrigir o comentário com a conta certa,
e cobrir os dois mutantes na `011`.

**M5. Os contadores do elo pessoa → empresa (3.1/b) e de linhas não casadas são calculados e jogados fora** —
`009_ob_cx_enrich_apply.sql:865-881`, `:1036-1044`; `edge-functions/ob-cx-enrich/index.ts:426-433`, `:451-453`,
`:497`. **CONFIRMADO.**

A subtarefa 3.1(b) pede "medir quantas vezes vem URL de busca", e o CX-34 responde: "a colheita conta isso em todo
run (`elo` no retorno…)". O `elo` (e `nao_pedidos`, `repetidos`) só existe no retorno de **cada página** do
`ob_cx_enrich_harvest`. Ninguém o guarda:

- a edge ignora `h.data.elo`;
- o retorno de `colher` não o leva;
- o log do `poll` não o leva;
- o evento `run_colhido` não o tem;
- `ob_cx_profiles` não guarda a URL de busca (só o nome).

Depois do run de 811, a taxa de URL de busca **não é recuperável**. Os "5/5 com página `/company/`" do README saíram
de contagem no cache, não do contador. O mesmo vale para `nao_pedidos`: é ele que denunciaria o M7, e não fica em
lugar nenhum.

**Correção sugerida:** acumular `elo`, `nao_pedidos` e `repetidos` no run (coluna `harvest_stats jsonb` ou dentro de
`cost_detail`, só números) a cada página, e levar o total para o evento `run_colhido` e para a resposta do `poll`.

**M6. Empresa sem saldo trava a rodada em silêncio, e o `start` não confere `cabe_no_teto`** —
`009_ob_cx_enrich_apply.sql:517-521`, `:1154-1157`; `edge-functions/ob-cx-enrich/index.ts:339-385`. **CONFIRMADO
por leitura.**

O `plan` calcula `cabe_no_teto` (perfis + empresas no pior caso), e a tarefa pede que a folga "seja calculada no
`plan`, não assumida". Mas o `start` reserva **só perfis** e não olha esse número. Depois, o run automático de
empresas que não cabe acontece assim:

- devolve `nada_a_fazer`/`teto_insuficiente` **sem evento**;
- não reduz o lote ao que cabe;
- `has_work()` passa a dar `false`.

A rodada fica em `enriquecendo` para sempre, sem nenhuma empresa enriquecida, e sem rastro em `ob_cx_events`. Pelo
pior caso do `plan`, isso acontece a partir de ~1.875 conexões com US$ 15, dentro do escopo do PRD (redes de até ~5
mil). Há ainda um efeito de borda: `has_work` compara o valor **sem** o `ceil` da reserva. No limite, o cron chama a
edge a cada ciclo e a reserva recusa.

**Correção sugerida:**

- o `start` gravando recusa (`teto_insuficiente_para_empresas`) quando o `plan` diz `cabe_no_teto = false`, a menos
  que um parâmetro explícito aceite "só perfis";
- a reserva automática lança o maior lote que **cabe** (`floor((saldo − run_usd) / item_usd)`);
- quando nem 1 cabe, grava o evento `enriquecimento_sem_saldo` uma vez;
- `has_work` usa a mesma conta da reserva.

**M7. 53 das 811 chaves (6,5%) não são ASCII e nunca passaram pela Apify; um descasamento ali paga e descarta, em
laço** — `009_ob_cx_enrich_apply.sql:844-860`, `:991`, `:996-997`. **PLAUSÍVEL.**

A linha casa com o pedido por `ob_cx_norm_identifier(originalQuery.publicIdentifier)`, que é o `lower()` do que a
Apify ecoar. As 5 chaves do piloto eram ASCII. Se para `joão-silva-…` o ator ecoar outra forma (percent-encoded,
NFD, a do perfil canônico), a linha vira `nao_pedidos` e o dado pago é **descartado**. Num run de 500 em que todos
foram cobrados, `v_custo + 0,004 > teto` ⇒ `teto_do_run`, quem faltou segue `listado`, e cada `start` seguinte
**paga de novo** pelas mesmas pessoas. Sem o M5, ninguém vê `nao_pedidos`.

**Correção sugerida:**

- incluir 2 ou 3 chaves não-ASCII no primeiro lote pago da 9.0 (ou numa chamada de 1 item da sonda, antes de
  apagá-la) e registrar o eco como contrato;
- casar também pela forma decodificada/NFC;
- `teto_do_run` só quando **nenhuma** linha ficou sem casar (`nao_pedidos = 0`); com linhas sem casar, fechar com um
  motivo próprio que não reabre a fila.

### 🟢 Problemas Minor

**m1. Ordem de lock invertida entre `cancel` e a colheita (deadlock possível)** — `009:796`+`:1014` × `:1107`+`:1119-1126`.
A colheita trava o **run** e depois a **rodada**. O `cancel` trava a **rodada** e depois os **runs**. Um `cancel` da
dona no exato minuto do `poll` do cron dá `40P01`. A edge classifica como `db_indisponivel` (transitório, correto),
mas a dona vê "cancelar falhou". Sugestão: no fechamento, travar a rodada **antes** do run (ler `round_id` sem lock,
`select … from ob_cx_rounds for update`, depois o run), ou no `cancel` travar os runs primeiro (`order by id for
update`).

**m2. A guarda "pedido aberto de qualquer rodada" (RF-32) não é serializada entre rodadas** — `009:468`, `:505-508`,
`:223`. O `FOR UPDATE` é na rodada **própria**. Dois `start` de rodadas diferentes no mesmo segundo, com gente em
comum (duas contas da mesma rede), não veem os pedidos um do outro e pagam a mesma pessoa duas vezes. O mesmo vale
para a reserva automática de empresa de uma rodada concorrendo com o `start` de outra. Sugestão:
`perform pg_advisory_xact_lock(hashtext('ob_cx_enrich_reserve:' || p_kind));` no começo da reserva, ou um índice
único parcial `(kind, key) where status = 'pedido'`.

**m3. Paginação depende de "página curta = fim", com `clean=true`** — `index.ts:418-435`. **PLAUSÍVEL.** A
documentação da Apify avisa que `clean`/`skipEmpty` pode devolver **menos** itens que o `limit`, com o `offset`
contando os itens crus. Uma página curta no meio fecha o run como `SUCCEEDED`, e o resto vira
`perfil_nao_encontrado`, que **não** é retentável. O `harvest_offset` avança pelo número devolvido, não pelo cru.
Sugestão: ler o total (`X-Apify-Pagination-Total`, ou `stats`/`itemCount` do run) e só fechar com
`harvest_offset >= total`. O `Resp` já guarda `headers` e não os usa.

**m4. Linha casada e vazia vira perfil "colhido" vazio** — `009:883-932`; `index.ts:118-140`. **PLAUSÍVEL.** Um
perfil inexistente pode voltar só com `originalQuery`, e o `fields` esconde qualquer campo de erro. Essa linha casa,
grava um `ob_cx_profiles` todo nulo, marca o pedido `colhido` e mantém a pessoa `listado`, em vez de
`perfil_nao_encontrado` (RF-10). A 3.1 só provou perfis que existem. Sugestão: só gravar e marcar `colhido` quando
houver `retornado` **ou** algum campo substantivo (`atual`/`experiencia`/`location`). Senão o pedido fica `pedido` e o
fechamento decide.

**m5. Perfil "não encontrado" não tem memória entre rodadas** — `009:212-226` × `:236-237`. A empresa tem
(`status='nao_encontrado'` a tira dos candidatos de **qualquer** rodada). O perfil não tem: outra rodada (outra conta,
ou outra oferta sobre a mesma rede, RF-32) paga de novo por quem a Apify já disse que não existe.

**m6. Lacunas de teste.**
- 9 mutantes meus **escapam** da `011`:
  - `SETTLE_MS = 1` (a #15 usa `finishedAt` igual a `now`, então qualquer espera > 0 passa);
  - `INICIO_ORFAO_MS = 10 s` (a #20 não ancora o limiar acima da parede de 150 s, e com 10 s um `poll` declararia
    incerto um `start` em voo);
  - as duas checagens de tempo do M4;
  - "2xx sem id libera o teto" (`resposta_inesperada` em vez de `inicio_incerto`);
  - o timeout de 15 s do cliente do banco removido;
  - `abortado` sempre `true`;
  - custo lido do 1º GET (benigno);
  - página curta sem `break` (benigno).
- Na `009`, faltam:
  - custo com mais de 4 casas (M2);
  - laço de empresa (M1);
  - linha não casada com o teto cheio (M7).
- O `secret_lookup_failed` do `010` nunca foi exercitado. A `PROVA 010` cobre os outros três ramos, mas é um bloco
  avulso, **não versionado** como suíte no repo.

**m7. LGPD — o cru continua no armazenamento da Apify, e o `auto_explain` agora vê a colheita** — `index.ts:446-449`;
`README.md:132`. O techspec (linha 308) manda "purgar o cru". Nada é persistido **por nós**, mas o dataset padrão de
cada run guarda o perfil **inteiro** (o `fields` só filtra a leitura) até a retenção da Apify vencer. Sugestão: depois
do fechamento, `DELETE /v2/datasets/{datasetId}` na API da Apify (é chamada HTTP; não tem nada a ver com a regra do
`execute_sql`), com o resultado no evento. A dívida do `auto_explain` (m4 da 2.0) cita só as RPCs da listagem. A
`ob_cx_enrich_harvest` recebe 100 perfis com experiências por chamada e deve entrar no texto, já que tem o mesmo
`lock_timeout`.

**m8. A sonda `ob-cx-probe-apify` segue publicada e lança run sem teto** —
`edge-functions/ob-cx-probe-apify/index.ts:166-171`. Ela aceita `start` **sem** `maxTotalChargeUsd` (até 5 ids, com
pior caso ~US$ 0,05) e devolve `erro_msg` da Apify com até 200 caracteres, filtrando só `linkedin.com/in/`. Como o
apagamento é gesto da dona pelo painel, fica o registro: enquanto existir, qualquer um com o `LI_PUSH_SECRET` gasta
fora de rodada e fora do teto.

**m9. Docs desalinhados.**
- `INDEX.md:82` ainda diz "perfil usa `queries`" (a 3.0 usa `publicIdentifiers`) e "Sonda em
  `ob-probe-conexoes` ⚠️ apagar pelo painel" (já apagada).
- `conexoes/CLAUDE.md` § (b) diz "O de perfil quer `queries`" e "~US$ 2,40 de empresa". Contra o CX-36 (3,24 no pior
  caso), isso merece uma nota de "superado pela 3.1".
- `tasks.md:138` diz "~US$ 5,64 **medidos**", e nada disso foi medido (o `plan` diz 6,49 no pior caso).
- `README.md:96` (CX-40) diz "14/10 00:1x UTC", mas a `PROVA 010` é de **15/10** 00:12 UTC.
- `README.md:109` diz "arredondado para cima" (ver M2).

**m10. `start` com o 1º lançamento falho responde HTTP 200 com `ok:false`** — `index.ts:380-384`. Todas as outras
falhas saem por `falhar()`, com o HTTP da natureza. Quem lê só o status (`net._http_response.status_code`, a skill)
vê sucesso. Sugestão: quando `!lancou && parouPor && parouPor !== "tempo"`, responder com o HTTP de
`FALHAS[parouPor]`.

## ✅ Destaques Positivos

- **O teto duro está onde tem de estar.** Ele é calculado no banco, com `ceil` em 4 casas
  (`itens × preço + início`), preso antes do POST e enviado no próprio run. Os 2 runs reais custaram exatamente o
  teto. A Apify recusa teto abaixo de 1 item na largada (CX-35), e isso foi medido, não suposto.
- **"A cobrança assenta depois do fim" foi descoberto na 3.1 e virou código.** A espera de 60 s e o `greatest(usage,
  eventos, piso)` existem por causa disso. Foi a medição certa a fazer antes de escrever o adaptador.
- **Escritor único de verdade.** A edge não decide nada: o que pedir, quanto, como casar, o que guardar e quem sai
  da rodada estão no plpgsql. A edge reduz a linha (`pickProfile`/`pickCompany`) **antes** de ela sair, e o banco
  corta de novo com `ob_cx_jsonb_fit`.
- **Idempotência por construção:**
  - `harvest_offset` diferente é no-op;
  - o fechamento acontece por estado + lock;
  - `ja_fechado` não soma custo;
  - o upsert do cache é por chave.

  As asserções 10/11 da `009` falhariam se isso quebrasse.
- **CX-33 respeitado:**
  - `fora_da_rede` nunca é gravado nem retentado;
  - removido segue removido (`009` #12);
  - `queda_suspeita` bloqueia a reserva (`relistar_antes`, #06).
- **`zero_linhas` é falha**, no banco (#13) e na edge (#16, com mutante).
- **Cron que não acorda à toa.** `has_work()` antes do `net.http_post`; segredo do Vault lido **dentro** do SQL, com
  `secret_lookup_failed` separado de `secret_ausente`; parâmetro de segredo travado (`segredo_invalido`); e a
  colheita real feita pelo cron, em minuto ímpar, sem colidir com o `ob_tick`.
- **Integração auditada do jeito certo:**
  - forma em `net._http_response`;
  - `li_senders` com o mesmo md5;
  - `cost_detail` com as três fontes do custo;
  - `ob_cx_cost_daily` = `spent_usd`;
  - `dry_run` provado sem run criado;
  - placar da `009` saindo do byte do disco.
- **O `limite` do `start`** foi a forma certa de conter o piloto: 5 pessoas num run só, sem abrir a rede.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (nomes em pt-BR por decisão do techspec; plpgsql como camada de regra) | ✅ |
| TypeScript/Deno (edge) | ⚠️ (M4 conta de tempo; m3; m10) |
| SQL / Postgres (`supabase-postgres-best-practices`) | ⚠️ (M2 arredondamento; m1 ordem de lock; m2 serialização) |
| Dinheiro: teto único, custo real, uma vez só | ⚠️ (teto único ✅; "nunca abaixo do real" ❌ M2/M3b; "não paga duas vezes" ❌ M1/M3a/M7) |
| Classificação de erro (natureza) | ✅ (edge e cron; `secret_lookup_failed` não exercitado, m6) |
| `dry_run` padrão `true` / segredo do Vault no SQL | ✅ (`poll` sem `dry_run`: desvio consciente e documentado) |
| Logging / trilha (`ob_cx_events`, `function_logs`) | ⚠️ (só números ✅; contadores de diagnóstico descartados, M5) |
| LGPD | ⚠️ (nada nosso vaza ✅; cru na Apify e `auto_explain`, m7) |
| Blindagem (`search_path`, `EXECUTE`, `verify_jwt=false` + header) | ✅ |
| React | — (não se aplica) |
| Testes | ⚠️ (m6) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério da `03_task.md` | Situação |
|---|---|
| **O tempo de 811 perfis é medição** | ❌ **Não medido.** Só os runs de 5 (~10 s, quase só partida). O `plan.tempo_medido` extrapola linearmente por item a partir de runs de 5 e **superestima**, o oposto do critério. A tarefa admite isso. A medição fica para o 1º run da rede inteira (9.0). |
| 3.1(b) "medir quantas vezes vem URL de busca" | ⚠️ Medido em **1 + 5** perfis (0 URL de busca). A taxa real na rede inteira **não vai ficar registrada** (M5). |
| "Segunda oferta sobre a mesma rede gasta ~zero" | ⚠️ Só em fixture (`009` #18). Nenhuma 2ª rodada real. |
| "`poll` duas vezes no mesmo run não duplica; rodada interrompida continua" | ⚠️ Só em fixture (`009` #10/#11, `011` #18/#19). Ao vivo o cron colheu cada run uma vez, e `ja_fechado` e `aguardando_cobranca` não aconteceram. |
| "Run `FAILED`/`ABORTED` deixa `sem_dado` com motivo, e a rodada segue" | ⚠️ Só em fixture (`009` #14, #19). Para **empresa**, "a rodada segue" vira laço (M1). |
| "Custo real nunca passa do teto; perfil + empresa cabem no `budget_usd`" | ✅ nos 2 runs reais; ⚠️ "cabem" não é conferido no `start` (M6). |
| "`plan` bate com o que o `start` cobra" | ✅ no piloto (5 × 0,004 = 0,02; empresas 0,02005). |
| Teste de classificação `secret_lookup_failed` | ⚠️ Não exercitado (m6). |
| Sonda da 3.1 apagada | ⏳ Gesto da dona, pendente (ainda `ACTIVE`). |

## Recomendações

1. **Antes de qualquer run pago novo:** limite de tentativas e evento que trava o encadeamento automático (M1); custo
   arredondado para cima e `spent_usd` com 6 casas, ou `ceil`, no custo de IA (M2); corrigir o contrato do
   `inicio_incerto` e o `cancel` de run em voo (M3).
2. Corrigir o orçamento de tempo da edge e cobrir as duas checagens com teste (M4).
3. Persistir `elo`, `nao_pedidos` e `repetidos` no run e no evento `run_colhido` (M5). Sem isso, a 3.1(b) e o M7 não
   são observáveis no run de 811.
4. `start` conferindo `cabe_no_teto`; reserva automática com o lote que cabe; evento quando nada cabe (M6).
5. Provar o eco da Apify para chaves não-ASCII antes do run de 811, e não reabrir a fila quando houver linha sem casar
   (M7).
6. Serializar a reserva entre rodadas (m2) e alinhar a ordem de lock do `cancel` (m1).
7. Paginação pelo total do dataset (m3); linha vazia não vira "colhido" (m4); memória de perfil não encontrado (m5).
8. Fechar as lacunas de teste da m6 (os 9 mutantes, custo de 6 casas, laço de empresa) e versionar a prova do `010`.
9. Purgar o dataset na Apify depois do fechamento, e estender o texto da dívida do `auto_explain` (m7).
10. Docs da m9; `start` com falha respondendo o HTTP da natureza (m10); a dona apagar a sonda (m8).

## Veredito

**MUDANÇAS SOLICITADAS.** A arquitetura está certa, e o caminho feliz foi provado ao vivo com auditoria exemplar:

- run assíncrono com teto no próprio run;
- `profileScraperMode` fixado;
- escritor único idempotente;
- teto único reservado antes de gastar;
- `zero_linhas` como falha;
- CX-33 respeitado;
- colheita pelo cron sem colidir com o `ob_tick`;
- zero texto de perfil fora do cache.

Corpos, suíte e edge batem com os arquivos.

Mas esta é **a única etapa que gasta dinheiro**, e três das garantias que a tarefa e o README escrevem não valem nos
caminhos de falha:

- um run de empresa que falha é relançado pelo cron sem limite (M1);
- o custo pode ser gravado abaixo do real, e no custo de IA quase sempre é (M2);
- o `inicio_incerto` não impede pagar duas vezes, ao contrário do contrato, e o `cancel` libera o teto de um POST em
  voo (M3).

O teto da rodada limita o estrago em todos os casos, e nada está em risco agora (nenhum run aberto, `has_work` =
`false`). Por isso não há crítico. Mas M1–M3 têm de ser corrigidos, com asserção, **antes do run da rede inteira
(9.0)**, e o M2 antes de a 5.0 chamar `ob_cx_ai_cost_record`. M4–M7 também devem entrar antes do run de 811. Sem M5 e
M7, aquele run não mede o que a 3.1(b) pediu e pode pagar e descartar 6,5% da rede.

A 4.0 pode começar em paralelo: ela só lê `ob_cx_profiles`/`ob_cx_companies`. Deve tratar empresa vazia e
`company_name` sem slug, como a tarefa já manda.

**Ficou de fora desta tarefa, por desenho ou por depender de gente:**

- a medição do tempo de 811 (9.0);
- o gesto de apagar `ob-cx-probe-apify` pelo painel;
- a prova real de `inicio_incerto`, run `FAILED`/`ABORTED` e `cancel` contra a Apify, só em fixture;
- o `secret_lookup_failed` do cron;
- o destino dos 806 itens ainda `listado` da rodada de teste `e57624d3`.

---

## Tratamento (15/10/2026, executor)

Todos os major foram corrigidos com asserção. Os minor foram corrigidos ou viraram dívida escrita, com o motivo. No
banco entraram `ob_cx_enrich_apply_v3_review_a/_b/_c` e `ob_cx_enrich_apply_v4_has_work` (delta em
`012_ob_cx_enrich_review.sql`, já refletido na `009`), e a edge `ob-cx-enrich` foi republicada (**v2**). Nada disso
gastou na Apify: a única chamada real foi um `plan` e um `start` **simulado** (`dry_run` padrão) na rodada
`e57624d3`.

### Provas

| O quê | Resultado |
|---|---|
| Suíte `009` (banco), no envelope de md5 | **29/29**, md5 `aa3b7304e0a8cab15883067331d09fca` (41.702 bytes) = disco |
| Prova reversa do caso 29 | com 501 empresas e saldo para 500, o `has_work` **novo** dá `true` e o **antigo** dá `false` (bloco abortado) |
| Suíte `010` (cron), **nova e versionada** | **7/7**, md5 `7dbdcf9f4181760e99f9957ce699968e`; kick vivo md5 `07a38aac…` (o mesmo deste review) |
| Suíte `006` (blindagem) | **12/12**, md5 `35bbc9cf…`: as funções novas entram pelo prefixo e passam |
| Suíte `011` (edge, Node) | **37/37** (`9391ea15…`) e **35 de 35** mutantes (`d83f975e…`) |
| `has_work` vivo × arquivos | md5 de `prosrc` `4c7b8593…` = corpo na `009` e na `012` |
| Edge `ob-cx-enrich` v2 | `functions download` pela CLI: md5 `d9a0d35c…` = `edge-functions/ob-cx-enrich/index.ts` |
| Smoke da v2 (`net._http_response` 238582–238583) | `plan` 200; `start` sem `dry_run` = simulação, `pior_caso_usd` 0,04005 com `limite: 5`, `cabe_no_teto` true; **zero** run e **zero** pedido criados |
| Sonda `ob-cx-probe-apify` v2 | md5 `2044f0f6…` = arquivo; um `start` respondeu **410** (238584) |
| Estado depois | `has_work` = `false`; 0 run aberto; fila do pg_net vazia; nenhuma conta de teste sobrando; `function_edge_logs` da `ob-cx-enrich` só com as 2 chamadas do smoke (o poll enfileirado pela `010` voltou atrás com a suíte) |

### Achado por achado

| # | Tratamento | Prova |
|---|---|---|
| **M1** | ✅ No máximo **2 tentativas pagas por chave** (`ob_cx_enrich_tentativas`: pedido `falhou` em run que chegou a ter runId, de qualquer rodada). O perfil que esgota vira `sem_dado`/`tentativas_esgotadas`; a empresa sai dos candidatos (`ob_cx_enrich_chave_presa`). Não criei o evento `enriquecimento_pausado` sugerido: o limite por chave já corta o laço, e um evento por rodada pararia também as empresas boas. | `009` 14, 15, 25, 26 |
| **M2** | ✅ `ceil` em 4 casas na colheita e no custo de IA. O valor exato da IA fica em `ob_cx_ai_calls.cost_usd_exato`, e a view soma o cobrado (= `spent_usd`). O README não diz mais "arredondado para cima" do `round`. | `009` 22 (0,00004 ⇒ 0,0001), 23, 27 (0,0080001 ⇒ 0,0081) |
| **M3** | ✅ (a) `inicio_incerto` prende **teto e chaves** (os pedidos seguem `pedido`), e a conciliação manual é `ob_cx_enrich_resolve_incerto`: **liga** o run achado no console ou **libera** sem contar tentativa. (b) O `cancel` não zera mais o run sem runId: marca `cancel_requested_at`, o `started` devolve `cancelar` e a edge aborta na hora (`cancelado_no_inicio`); a colheita fecha com o custo real. O CX-36 e a dívida foram reescritos com a garantia real. O item 4 (o run órfão por **outra** recusa do `started` ser colhido) não foi feito: com o (b), a causa realista do órfão (o cancel no meio do POST) virou o caminho `cancelar`. | `009` 19, 21, 28; `011` 10, 12, 30, 33, 34 |
| **M4** | ✅ Orçamento de **40 s**. O pior caso depois da última checagem (reserva 15 + POST 30 + started 15 + abort 30 + plano 15) fecha em 145 s, abaixo de 150 s. Há checagem antes de cada rodada do encadeamento e antes do GET de custo. Os dois mutantes do revisor agora são pegos. | `011` 19, 32, 35, 37 |
| **M5** | ✅ `elo`, `casados`, `nao_pedidos`, `repetidos` e `vazios` **somam** em `ob_cx_enrich_runs.harvest_stats` a cada página e vão para o evento `run_colhido` (`contadores`). | `009` 09, 27 |
| **M6** | ✅ O `start` gravando **recusa** `teto_insuficiente` (409) quando o pior caso não cabe no saldo; com `limite`, o pior caso é o do limite. O dry run mostra `pior_caso_usd`/`cabe_no_teto`. A colheita automática grava `teto_insuficiente_auto` **uma vez**. **Achado meu, além do review:** o `has_work` somava **todas** as empresas, não o lote de um run (500). Com vários `start` com `limite` (cada um cabendo), o cron podia dormir com um lote que cabia, e o evento nunca era gravado, porque ninguém chamava a reserva. Agora ele faz a conta da reserva e acorda **uma vez** quando nada cabe (v4). O efeito de borda do `ceil` apontado no review **não existe**: todo valor de dinheiro tem no máximo 4 casas (`budget` 2, `spent`/`max_charge` 4), então o saldo é múltiplo de 0,0001, e `x ≤ saldo` ⇔ `ceil4(x) ≤ saldo`. O lote reduzido ao que cabe **não** foi feito (dívida no README: lote parcial deixaria empresas sem dado sem ninguém decidir). | `011` 29; `009` 05, 29 + reversa |
| **M7** | ✅ O casamento usa a **forma canônica** (decodifica `%XX`, NFC, minúsculas), o laço fica limitado pelas 2 tentativas, e `nao_pedidos` fica visível (M5). O "fechar sem reabrir a fila quando há linha sem casar" não foi feito à parte: as 2 tentativas já fecham. ⏳ **O eco real para chave não-ASCII é prova paga**: fica para o 1º lote da 9.0, com 2–3 chaves não-ASCII e conferência de `nao_pedidos = 0` (dívida no README). | `009` 27 |
| **m1** | ✅ A colheita trava **rodada → run**, a ordem do `cancel`. | leitura + `009` 19 |
| **m2** | ✅ `pg_advisory_xact_lock(hashtext('ob_cx_enrich_reserve'))` no começo da reserva. | leitura da `009` |
| **m3** | ✅ Sem `clean`; o fim é a página **vazia**; o `harvest_offset` anda pelo cru. | `011` 14, 18 + mutantes `clean` e "página curta = fim" |
| **m4** | ✅ Linha casada e vazia conta como `vazio` e não grava perfil; no fechamento, a pessoa cai na regra de quem faltou. | `009` 27 |
| **m5** | ⏳ **Dívida** (README): consertar exige marcar o item fora da reserva, o que mexe na regra de conclusão da rodada. O custo é US$ 0,004 por pessoa, uma vez por rodada nova. | — |
| **m6** | ✅ A `011` pega 8 dos 9 mutantes do revisor: `SETTLE_MS`, `INICIO_ORFAO_MS`, as duas checagens de tempo, 2xx sem id, timeout do cliente do banco, `abortado` sempre true, página curta. O 9º, custo lido do 1º GET, é benigno: a edge relê o run antes de fechar. Na `009`: custo com mais de 4 casas, laço de empresa, linha sem casar com teto. A prova do cron virou a **suíte `010` versionada**, com `secret_lookup_failed`. O Vault recusa corromper uma cifra (`permission denied for table secrets`), então o ramo é exercitado numa cópia do **corpo vivo** do kick (md5 no placar), com só a fonte do Vault trocada por uma leitura que falha. | `010` 04; `011` 15, 20, 33–37 |
| **m7** | ✅ `DELETE /v2/datasets/{id}` depois do fechamento (melhor esforço; `dataset_apagado` na resposta). A dívida do `auto_explain` passou a citar a `ob_cx_enrich_harvest`. | `011` 31 |
| **m8** | ✅ Sonda **desativada** (v2: 410 sem ler segredo, banco ou Apify; a v1 guardada em `sonda-v1.ts`). ⏳ Apagar pelo painel é gesto da dona. | 238584 |
| **m9** | ✅ `INDEX.md` (contrato por ator, sonda antiga já apagada, edge v2, migrações do review, sonda nova desativada), `conexoes/CLAUDE.md` (notas "superado pela 3.1" em `queries` e no custo de empresa), `tasks.md` (o 811 **não medido**, pior caso US$ 6,49), CX-40 com a suíte `010` de 15/10, README sem o "arredondado para cima" falso. | leitura |
| **m10** | ✅ O `start` que não lançou nada por um erro nomeado responde o HTTP desse erro. | `011` 09 |

### O que continua de fora

- O tempo de 811 perfis (9.0).
- O eco não-ASCII (9.0).
- A memória de perfil não encontrado entre rodadas (m5).
- O lote reduzido ao que cabe (M6).
- Apagar a sonda pelo painel (dona).
- A prova real de `inicio_incerto`, `FAILED`/`ABORTED` e `cancel` contra a Apify, que fica só em fixture.
- O destino dos 806 itens `listado` da rodada de teste.
