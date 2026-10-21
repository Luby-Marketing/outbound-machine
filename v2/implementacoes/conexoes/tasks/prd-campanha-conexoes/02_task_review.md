# Review: Task 2.0 - `ob-cx-list` — a rede de 1º grau em `ob_cx_network`

**Revisor**: AI Code Reviewer
**Data**: 2026-10-14
**Arquivo da task**: 02_task.md
**Status**: APROVADO COM OBSERVAÇÕES

## Resumo

A 2.0 entrega o que foi pedido. A edge `ob-cx-list` (v1, `verify_jwt=false`) pagina `GET /users/relations` pelo
`cursor` até `null` e grava cada página por `ob_cx_network_apply`. O `ob_cx_list_finish` só anda `criada → listada`
depois de conferir no banco **o conjunto inteiro** de identificadores vistos, e o `ob_cx_list_fail` deixa na trilha um
motivo nomeado com detalhe só numérico. As invariantes centrais se sustentam no código e no banco vivo:

- relistar não duplica;
- o item existente nunca é tocado (`ON CONFLICT DO NOTHING`);
- a fase não anda sem o cursor esgotar e sem o conjunto conferido;
- lista vazia é falha;
- `dry_run` não grava nada;
- não há rota de perfil.

A decisão do CX-28 foi fechada (relistar do zero, CX-29) e tem uma justificativa boa.

Os achados estão nos **caminhos de falha**, justamente onde a tarefa pedia rigor: dois deles fazem uma falha
**transitória** sair como diagnóstico de **conta** ou de **provedor** (M1, M2). Há também um **desvio de contrato**
consciente (`dry_run` padrão `true`) que não chegou ao techspec nem à 8.0 (M3). Nada disso quebra o caminho feliz,
que foi provado ao vivo, nem bloqueia a 3.0. Mas M1 e M2 têm de estar corrigidos antes de a skill (8.0) expor a
edge a quem não lê código.

**Reconferido no banco (só leitura, 14/10, depois da execução):**

- `md5(prosrc)` das 4 funções é **igual** ao corpo do snapshot `007`: `ob_cx_norm_identifier` `92df4367…`,
  `ob_cx_network_apply` `d3dc353b…`, `ob_cx_list_finish` `1d7447e9…`, `ob_cx_list_fail` `ee63e258…`. Todas têm
  `search_path=public, pg_temp`, `EXECUTE` só para `postgres`/`service_role` e `SECURITY DEFINER` (menos o
  normalizador, que é `immutable`).
- `schema_migrations` de `ob_cx_network_apply_v1` (20261014205720): 1 statement, com md5 `d7275d9e…`, **idêntico
  ao md5 do arquivo em disco**. A migração é só funções novas e não toca nenhum objeto vivo.
- Suíte `007`: o md5 em disco é `c0b190d5d0cb376cae915f9ce4c3c36d` (LF, 18.489 bytes). O `query_logs` mostra
  `PLACAR 007 … 18/18 OK` às 20:58:32, saindo **desse** byte, na 1ª tentativa e 72 s depois da migração. A `006`
  rodou de novo às 21:07:40 (12/12, `35bbc9cf…`).
- A suíte `008` rodou aqui com `node 008_ob_cx_list.unit.test.mjs` (Node 24.19): **24/24**.
- Edge publicada (`get_edge_function`, v1): conferida linha a linha contra o snapshot, sem diferença. O MCP devolve
  o conteúdo como JSON, então essa conferência **não** é um md5.
- Estado vivo:
  - 1 rodada (`e57624d3`, `listada`, pt-BR);
  - `ob_cx_network` com **811** linhas, 1 conta, identificador minúsculo em 811/811, `connected_at` em 811/811
    (2022-01-21 → 2026-10-09), `headline` em 809/811 com 1–220 caracteres, `last_seen_at ≠ first_seen_at` em 811
    (a relistagem tocou todos);
  - 811 itens, todos `listado`, zero item sem linha na rede;
  - eventos `rodada_criada`, `rede_listada` (811 novos) e `rede_listada` (`relistagem:true`, 0 novos, 811
    atualizados);
  - zero perfil e zero run.

  Tudo isso confere com o CX-32.
- `net._http_response` 234227–234231 e 234315 foram auditados **por forma**. As chaves e os tipos são só
  contadores, e os valores batem com a tabela do README (401/401/404/200 `dry_run`/200 gravando/200 relistando).
  Nenhum campo de texto livre além de `o_que_fazer` e `round_id`.
- Os `function_logs` da edge na janela são **6 invocações**, e as linhas logadas são só contadores e motivos. Nenhum
  texto de perfil.
- `li_senders` da conta: md5 `ea4eb2556639…`, o mesmo do README. `li_outbox` da conta: 8, último em 24/09 (nada da
  tarefa).

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/edge-functions/ob-cx-list/index.ts` | ⚠️ Problemas | 6 (0 crítico, 2 major, 4 minor) |
| `v2/implementacoes/conexoes/007_ob_cx_network_apply.sql` | ⚠️ Problemas | 3 minor |
| `v2/implementacoes/conexoes/007_ob_cx_network_apply.test.sql` | ⚠️ Problemas | 1 minor |
| `v2/implementacoes/conexoes/008_ob_cx_list.unit.test.mjs` | ⚠️ Problemas | 1 minor (lacunas que esconderam M1/M2) |
| `v2/implementacoes/conexoes/README.md` (CX-29…CX-32) | ⚠️ Problemas | 1 major (M3) + 2 minor |
| `v2/implementacoes/conexoes/tasks/prd-campanha-conexoes/techspec.md` | ⚠️ Problemas | desatualizado (M3, m8) |
| `v2/implementacoes/conexoes/CLAUDE.md` | ⚠️ Problemas | 1 minor |
| `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 1 minor |
| `v2/README.md` | ✅ OK | 0 |
| `v2/implementacoes/conexoes/tasks/prd-campanha-conexoes/02_task.md` | ⚠️ Problemas | 1 minor |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado.

### 🟡 Problemas Major

**M1. CX-31: uma falha transitória de `/accounts/{id}` vira `conta_recusada` (natureza `conta`)** —
`edge-functions/ob-cx-list/index.ts:137-152`; `README.md:56`.

`classifyAuthFailure` trata três casos: `rede`, `silencio` e 401/403/404 do `/accounts`. **Qualquer outro status**
cai na leitura de `sources`: 429, 500, 502, 503, ou um 200 cujo corpo não é JSON (`probeAccount` devolve
`{status, body:null}` na linha 303). Sem `sources`, `estados = []`. Se o `type` do 401 da lista não falar em
`disconnect`, o resultado é **`conta_recusada`**, com o texto "a chave e a conta respondem, mas a Unipile recusou a
listagem desta conta (permissão/plano)". É um diagnóstico de conta, com cara de permanente, para uma Unipile que
só estava sobrecarregada. É a lição do poller IMAP de novo, e o CX-31 diz que só existem três saídas (chave /
desconectada / recusada).

Reproduzido contra o `index.ts` de produção, com o mesmo carregamento da `008`:

```
401 lista + /accounts 503            -> 409 conta_recusada conta {"http_accounts":503,"estado":null}
401 lista + /accounts 429            -> 409 conta_recusada conta {"http_accounts":429,...}
401 lista + /accounts 200 nao-JSON   -> 409 conta_recusada conta {"http_accounts":200,...}
```

Há um segundo ponto no mesmo bloco, nas linhas 140-142. O `/accounts` 404 vira `conta_desconectada`, e o
`o_que_fazer` diz "RECONECTAR a mesma conta … Nunca criar outra". Só que uma conta que **a Unipile não conhece**
não se reconecta. O remédio escrito é impossível justamente nesse caso.

**Correção sugerida:**

```ts
if (probe.status === 429) return { motivo: "http_429", detalhe: { http: status, tipo, http_accounts: 429, diagnostico: "accounts_429" } };
if (probe.status >= 500) return { motivo: "http_5xx", detalhe: { http: status, tipo, http_accounts: probe.status, diagnostico: "accounts_5xx" } };
if (probe.status === 200 && !Array.isArray((probe.body as any)?.sources)) {
  return { motivo: "resposta_inesperada", detalhe: { http: status, tipo, http_accounts: 200, diagnostico: "accounts_sem_sources" } };
}
// e um motivo proprio para 404: conta_inexistente_na_unipile (configuracao: o id em li_senders nao existe mais;
// reconectar NAO se aplica - decidir com a dona o que fazer com a linha de li_senders)
```

Acrescentar à `008` os três casos acima e o 404, com a natureza esperada.

**M2. `getJson` engole a falha na leitura do corpo: uma página interrompida vira "o contrato da Unipile mudou?"** —
`edge-functions/ob-cx-list/index.ts:191`.

`const txt = await r.text().catch(() => "")`. O `AbortSignal.timeout(30 s)` vale também para a leitura do corpo, e
uma conexão pode cair no meio do stream. Nos dois casos `text()` rejeita, o `catch` devolve `""`, `body` fica
`null` e, com `r.ok`, a função devolve `{kind:"ok", body:null}`. O laço então responde **`resposta_inesperada`**
(natureza `provedor`, "o contrato da Unipile mudou? Nada foi dado como lido"). O certo seria
`unipile_sem_resposta`/`falha_de_rede` (transitório). No `/accounts` o mesmo corpo perdido alimenta o M1. É o
`catch {}` vazio com fallback silencioso que o `CLAUDE.md` da raiz e o desta pasta mandam não repetir.

Reproduzido: um 200 cujo stream erra com `TimeoutError` dá `502 resposta_inesperada provedor {"pagina":1}`.

**Correção sugerida:**

```ts
let txt: string;
try {
  txt = await r.text();
} catch (e) {
  const name = (e as { name?: string })?.name ?? "";
  return name === "TimeoutError" || name === "AbortError" ? { kind: "silencio" } : { kind: "rede" };
}
```

**M3. Desvio do contrato pedido (`dry_run` padrão `true`) registrado só no CX-30, não no techspec nem na 8.0** —
`edge-functions/ob-cx-list/index.ts:268`; `techspec.md:85`; `02_task.md:23-24`; `README.md:55`.

A tarefa e o techspec definem `{action:"list", round_id}` → `{paginas, itens, novos, cursor_esgotado}`, e essa
chamada **grava e anda a fase** ("avançando a rodada de `criada` para `listada`"). A edge publicada responde a
**exatamente esse corpo** com uma simulação: `ok:true`, `cursor_esgotado:true`, `novos:811`, `fase:"criada"`, e
nada gravado (é o que mostra o `net` 234230).

A escolha é defensável (CX-23 e a regra "sempre dry-run"), e o erro cai para o lado seguro: a 3.0 recusaria com
`fase_invalida`. Mas quem escrever a 8.0 a partir do techspec recebe um `ok:true` com 811 "novos" e uma rodada que
não andou. Há também dois detalhes de resposta:

- na falha, a resposta traz `itens_lidos` em vez de `itens` e não traz `novos`, então o contrato
  `{paginas, itens, novos, cursor_esgotado}` só vale no sucesso;
- `atualizados_na_rede`, `sem_identificador` e `data_invalida` em `dry_run` são somas por página. Só `novos` e
  `novos_na_rede` foram corrigidos pelo finish (linhas 383-384), então quem aparece em duas páginas conta duas vezes
  como "atualizado".

**Correção:** atualizar o techspec § "Principais interfaces" para
`{action:"list", round_id, dry_run?=true}` → `{ok, dry_run, fase, paginas, itens, novos, cursor_esgotado, …}`. Pôr na
`08_task.md` o passo obrigatório "`dry_run` → relatar → sim → `dry_run:false`" e a regra "conferir `dry_run:false` e
`fase:"listada"` na resposta antes de seguir". Na falha, devolver `itens: 0` e `novos: 0`, ou documentar as chaves.

### 🟢 Problemas Minor

**m1. `MAX_PAGES = 60` não comporta o teto do LinkedIn, e o CX-29 afirma o contrário** —
`index.ts:43-45`, `:312`; `README.md:54`.

60 × 480 = **28.800**, abaixo das 30 mil conexões que o LinkedIn permite. O comentário ("acima do teto de 30 mil …
só com página vazia") erra a conta, e o CX-29 diz que "cabe ~40 mil". Reproduzido: com uma rede de 30.000 a 480 por
página, a edge **grava 60 páginas** (28.800 itens) e devolve `paginacao_sem_fim` (`provedor`, "investigar"). E isso
acontece **toda vez**: a rodada nunca sai de `criada`. É raro na base atual (811), mas a falha é permanente e o
contrato escrito a nega.

**Sugestão:** derivar o teto do teto real: `MAX_PAGES = Math.ceil(30_000 / 400) + 5` (80), mantendo
`TIME_BUDGET_MS` como a trava de tempo. Corrigir o comentário e o CX-29.

**m2. Classificação de erro do banco: códigos PostgREST viram "transitório"; recusas 22023 que a edge não conhece
viram "erro de SQL"** — `index.ts:161-175`.

O regex `^[0-9A-Z]{5}$` deixa de fora os `PGRST*`, que caem em `db_indisponivel` com o texto "chamar de novo em
alguns minutos". O `PGRST202` (função ausente ou cache de esquema velho depois de um `drop`/renomeação) e o
`PGRST301` (JWT) são **configuração**. Reproduzido: `PGRST202`, `PGRST301` e `PGRST116` dão
`503 db_indisponivel transitorio`. Na outra direção, as recusas 22023 da própria `007` que não estão em `FALHAS`
(`pagina_invalida`, `lista_grande_demais`, `paginas_invalidas`, `autor_obrigatorio`, `dry_run_nulo`,
`motivo_invalido`) saem como `db_erro` com o texto "o banco recusou a escrita com **erro de SQL**". A natureza
(`configuracao`) está certa, mas o texto engana.

**Sugestão:** `PGRST000`–`PGRST003` → `db_indisponivel`, demais `PGRST*` → `db_erro`, e um `motivo: "recusa_rpc"`
(natureza `configuracao`, "a RPC recusou o pedido: ver `codigo`") para os 22023 desconhecidos.

**m3. O orçamento de tempo não conta a chamada em voo** — `index.ts:47-48`, `:313`, `:322`.

O teste do orçamento acontece **antes** de cada página. Uma página pode começar em 109 s e levar até 30 s
(`FETCH_TIMEOUT_MS`). Num 401/403, o `/accounts` soma outros 30 s, e as RPCs do supabase-js não têm timeout. O pior
caso (~170 s + RPC) passa da parede de ~150 s: a edge morre sem resposta e **sem trilha**, e quem chamou vê só o
timeout do `net`.

**Sugestão:** testar `Date.now() - t0 > TIME_BUDGET_MS - FETCH_TIMEOUT_MS` antes do fetch (e antes do probe), ou
passar `AbortSignal.timeout(min(FETCH_TIMEOUT_MS, restante))`.

**m4. Vazamento LGPD latente pelo `auto_explain`** — `007_ob_cx_network_apply.sql:98`, `:268`; ambiente do projeto.

No banco: `auto_explain.log_min_duration = 10000` e `auto_explain.log_parameter_max_length = -1` (parâmetro
**inteiro** no log). O PostgREST manda o corpo da RPC como parâmetro ligado. Então uma chamada a
`ob_cx_network_apply` que passe de 10 s escreveria em `postgres_logs` uma linha `Query Parameters:` com a **página
inteira**: nomes, headlines e URLs de até 480 pessoas. Uma chamada lenta de `ob_cx_list_finish` escreveria os 811
identificadores. A causa mais provável seria uma espera no `FOR UPDATE` da rodada, atrás de outra transação da
mesma rodada. **Não aconteceu:** `query_logs` de 20:50–23:59 não tem nenhuma linha com essas funções além da
migração e do envelope.

**Sugestão:** `set lock_timeout = '5s'` e `set statement_timeout = '8s'` como atributos das duas funções (cabem no
`proconfig`, como o `search_path`), para que a chamada falhe antes do limiar do `auto_explain`. E registrar a
configuração como dívida do projeto no README: ela vale para toda RPC que recebe dado pessoal.

**m5. `_cx_page` sem qualificação de schema numa função `SECURITY DEFINER`** — `007_ob_cx_network_apply.sql:109-113`,
`:141`, `:160`, `:175`, `:195`.

Com `search_path = public, pg_temp`, os nomes **não qualificados** resolvem em `public` **antes** de `pg_temp`. O
`create temp table` cria em `pg_temp`, mas `truncate _cx_page`, `insert into _cx_page` e `from _cx_page` atingiriam
um `public._cx_page` se ele existisse. Hoje não existe, e `anon`/`authenticated` não têm `CREATE` em `public`
(conferido), então o risco é baixo. Mesmo assim, é o padrão que a skill `supabase-postgres-best-practices` manda
evitar.

**Sugestão:** qualificar `pg_temp._cx_page` nas cinco referências.

**m6. Quem saiu da rede continua `listado` e só é contado** — `007_ob_cx_network_apply.sql:299-304`.

O `fora_desta_listagem` vai para o evento como número, mas o item segue `listado`, e a 3.0 vai **pagar** o
enriquecimento de quem já não é conexão. Isso não está errado (a decisão é da revisão, e o CX-14 confere o 1º grau
no envio), e a informação é recuperável: o `last_seen_at` de `ob_cx_network` fica para trás do `created_at` do
último `rede_listada`.

**Sugestão:** registrar como contrato para a 3.0/4.0 ("item cuja rede tem `last_seen_at` anterior à última
listagem não é enriquecido / sai como `cortado` com motivo `fora_da_rede`").

**m7. Suítes: asserções que passam por construção e lacunas que esconderam M1/M2** — `007_ob_cx_network_apply.test.sql`,
`008_ob_cx_list.unit.test.mjs`.

- `007` #07 ("nada além dos campos da lista entra no banco", linhas 148-155) consulta `information_schema.columns`.
  Isso prova o **esquema da 1.0**, não o escritor: sem coluna, nada poderia ser gravado, e a asserção não tem como
  falhar por mudança na `007`. A prova comportamental real é a #05, porque `profile_picture_url` vai na página e a
  linha não muda. Renomear a #07 ou trocá-la por uma asserção sobre `row_to_json(network)`.
- `007` #10, "nem duplicado" (`count = count distinct`), é garantido pela unique `(round_id, public_identifier)`.
  É a unique que segura a duplicata; a asserção só repete o catálogo.
- Faltam na `007`:
  - `created_at` **numérico fora da janela** (segundos em vez de ms, como `1700000000`), o caso que a regra de 2003
    existe para pegar;
  - `pagina_invalida` com mais de 1000 itens, `lista_grande_demais`, `paginas_invalidas` e `autor_obrigatorio`;
  - os 8 pares papel × função no `EXECUTE` (a #18 confere 4).
- Faltam na `008`:
  - `/accounts` com 429, 5xx e corpo não JSON (M1);
  - corpo que falha na leitura (M2);
  - `MAX_PAGES` (m1);
  - códigos `PGRST*` (m2).
- O banco falso da `008` devolve `data_invalida: 0` sempre, então a soma desse contador na edge não é exercitada.
- Os "5 mutantes mortos" **não estão no repositório**. O README cita `m1` e `m3`, mas não há como refazer a prova.
  Guardar os mutantes (ou o `sed` que os gera) ao lado da suíte, como na `../engajamento/`.

**m8. Docs que o código/banco não sustentam** —

- `007_ob_cx_network_apply.sql:21` diz "o finish, que **exige** o cursor esgotado". A RPC não tem como saber disso:
  é convenção da edge, e qualquer `service_role` anda a fase com um conjunto parcial que já esteja gravado. Escrever
  "a edge só chama o finish depois de `cursor = null`; a RPC confere o conjunto que recebe".
- `techspec.md:141` ainda diz "`401/403` ⇒ `chave_recusada`", e o CX-31 já o substituiu.
- `02_task.md:82-83` diz que os três bloqueios ao vivo foram "**segredo ausente**, segredo errado, rodada
  inexistente". Os que rodaram (`net` 234227–234229) foram **sem header**, segredo errado e rodada inexistente.
  `LI_PUSH_SECRET` ausente só foi provado em fixture (`008` #03).
- **A sonda `ob-probe-conexoes` não aparece em `list_edge_functions` (14/10, depois da execução).** Ou a dona já fez
  o gesto 2.7, ou ela nunca esteve publicada com esse slug. Mesmo assim, `INDEX.md:345` ("v3 ⚠️"), `INDEX.md:356`
  ("Sonda VIVA"), `conexoes/CLAUDE.md:21`, `:28` e `:36`, `02_task.md:60` (2.7 desmarcada) e o
  `APIFY_API_TOKEN` "lido só pela sonda" (`INDEX.md:354`) ainda a dão como viva. Confirmar com a dona, marcar a 2.7
  e corrigir os três arquivos.
- `conexoes/CLAUDE.md:22-28` ("Estado em 2026-10-14 … No banco, a trava … e a sonda, que ninguém chama") não cita
  as tabelas, as funções e a rodada que existem agora. A frase ficou da véspera.

**Observações (não são problemas):**

- `ob_cx_list_fail` não trava a rodada nem confere a fase. É aceitável, porque só acrescenta evento.
- A comparação `x-li-secret !== secret` não é de tempo constante, igual às outras edges do motor.
- Nomes e códigos em português seguem o techspec e o padrão do motor (a skill lê o código). É um desvio consciente
  da regra "código em inglês", como na 1.0.

## ✅ Destaques Positivos

- **A fase só anda com o conjunto inteiro conferido no banco.** O `ob_cx_list_finish` recebe todo identificador
  visto e recusa com `contagem_divergente` se algum faltar na rede **ou** na rodada. A `007` #09 prova a recusa no
  meio da varredura, com a fase parada em `criada`, e a #10 prova a retomada fechando com 5. A retomada ficou
  simples e correta: relistar do zero, gravar cada página e conferir no fim.
- **Não reabrir o removido** está na construção (`ON CONFLICT DO NOTHING`) e numa asserção que falharia se alguém
  trocasse por `DO UPDATE` (`007` #12). A barreira de fase (`criada`/`listada`) fecha o caso real de antemão.
- **A regra num lugar só:** o normalizador (`ob_cx_norm_identifier`) é o mesmo nas três funções. Os tetos de texto
  batem com os CHECKs da 1.0. `created_at` em ms vira `connected_at` só dentro de uma janela plausível, e fora dela é
  `NULL` + `data_invalida`, nunca data errada. A edge é adaptador fino de verdade.
- **A trilha nunca leva texto:** `p_contadores` e `p_detalhe` passam por lista branca de chaves numéricas (mais o
  `type` do erro com teto), e a `007` #11 e #18 provam que `"texto"`/`"corpo"` não entram.
- **Falha fechada provada ao vivo:** `net` 234227/234228 mostram `paginas: 0` e `trilha: sem_rodada`. A `008` #01–#07
  provam "nem cliente do banco criado, nem fetch" para todo erro de pedido.
- **Chave × conta (CX-31)** foi a decisão certa de desenho: separar "rotacionar a chave" de "reconectar a conta" pelo
  `/accounts` evita que um remédio estrague o outro. O M1 é um furo no fallback, não na ideia.
- **Integração auditada do jeito certo:** forma em `net._http_response`, md5 da linha de `li_senders` antes e depois,
  contagem de `li_outbox` e `dry_run` provado sem escrita (`ob_cx_network` seguiu em 0). Os números do CX-32 batem
  com o banco um a um.
- **Harness Node rodando o `index.ts` de produção**, com fronteira de rotas verificada em todos os cenários e LGPD
  verificado também nos **logs** capturados (`008` #24).
- **Placar com md5 e na 1ª tentativa:** a `007` passou 18/18 do byte `c0b190d5…` 72 s depois da migração, e o corpo
  da migração é o arquivo, byte a byte.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código | ✅ (nomes em pt-BR por decisão do techspec) |
| TypeScript/Node.js (edge Deno) | ⚠️ (M2 — `catch` que engole; m3) |
| SQL / Postgres (`supabase-postgres-best-practices`) | ⚠️ (m4, m5) |
| REST/HTTP (contrato da edge) | ⚠️ (M3 — desvio não propagado; resposta de falha sem `itens`/`novos`) |
| Classificação de erro (transitório × configuração × conta) | ⚠️ (M1, M2, m2) |
| Logging / trilha (`ob_cx_events`, `function_logs`) | ✅ (só contadores, conferido ao vivo) |
| Blindagem (`search_path`, `EXECUTE`, `verify_jwt=false` + header) | ✅ |
| LGPD | ⚠️ (m4 latente; nada vazou na execução) |
| React | — (não se aplica) |
| Testes | ⚠️ (m7) |

## Recomendações

1. Corrigir o fallback do `classifyAuthFailure` (429/5xx/sem `sources` do `/accounts` ⇒ transitório ou provedor,
   nunca `conta_recusada`) e dar um motivo e um remédio próprios ao 404, com os 4 casos na `008` (M1).
2. Tirar o `.catch(() => "")` da leitura do corpo em `getJson`, com um teste de stream interrompido na `008` (M2).
3. Propagar o contrato real (`dry_run?=true`, chaves da resposta) para o `techspec.md` e para a `08_task.md`. A
   skill precisa conferir `dry_run:false` e `fase:"listada"` antes de seguir (M3).
4. Subir `MAX_PAGES` acima de 30.000/400 e corrigir o comentário e o CX-29 (m1). Ajustar o orçamento de tempo para
   descontar a chamada em voo (m3).
5. Fixar a classificação `PGRST*` e a das recusas 22023 desconhecidas (m2).
6. `lock_timeout`/`statement_timeout` nas duas RPCs que recebem dado pessoal, e a configuração do `auto_explain`
   registrada como dívida (m4). Qualificar `pg_temp._cx_page` (m5).
7. Registrar para a 3.0/4.0 o tratamento de quem saiu da rede (`last_seen_at`) (m6).
8. Completar as suítes (casos de m7) e guardar os mutantes ao lado da `008`.
9. Docs: confirmar com a dona o estado da sonda e marcar a 2.7, e corrigir `INDEX.md`, `CLAUDE.md`, `techspec.md:141`,
   `02_task.md:82-83` e o cabeçalho da `007` (m8).

## Veredito

**APROVADO COM OBSERVAÇÕES.** O caminho feliz e as invariantes que a tarefa pedia estão corretos e provados ao vivo:

- a rede inteira entrou (811, cursor esgotado);
- relistar deu `novos: 0` sem linha nova;
- o item existente nunca é tocado;
- a fase só anda com o conjunto conferido;
- zero visita, zero cota e zero texto de perfil em resposta ou log.

Corpos publicados, migração e placar batem com os arquivos pelo md5.

Os três majors estão no relato da falha (M1, M2) e no contrato escrito (M3). Nenhum corrompe dado nem anda fase
indevidamente, por isso não bloqueiam a 3.0. Mas M1 e M2 são exatamente a classe de erro (transitório lido como
conta ou provedor) que o projeto já pagou caro, e têm de ser corrigidos, com teste, **antes** da 8.0 pôr a edge na
mão da usuária. O M3 é só de documentação e deve entrar antes de alguém escrever a skill.

**Ficou de fora desta tarefa, por desenho ou por depender de gente:**

- o gesto 2.7: apagar a sonda pelo painel, manual da dona. Ver a m8: ela já não aparece na lista de edges;
- a prova **real** de 401/403 (CX-31), só em fixture. Nenhuma conta desconectada nem chave errada foi usada contra a
  Unipile;
- a interrupção no meio da 2ª página, provada só em suíte (`007` #09/#10, `008` #18), não ao vivo;
- `LI_PUSH_SECRET` ausente, provado só em fixture;
- o destino da rodada de teste `e57624d3` (servir à 3.0 ou ser abortada), decisão da dona.

## Re-verificação (14/10/2026, depois das correções)

Conferido de novo, com as mesmas regras de antes: só leitura no `pbvjsixlqnuzcnqahbxu`, nenhuma chamada com
`dry_run:false`, nenhuma chamada à Unipile. Só o Node rodou localmente.

### O que foi provado

**Banco**

- A migração nova `ob_cx_network_apply_v2_review` (20261014212302) tem 1 statement, com md5 `bfa361cf…`. É
  **idêntico** ao md5 do `007_ob_cx_network_apply.sql` em disco (o mesmo valor antes e depois do último Edit
  anunciado).
- O `md5(prosrc)` das 4 funções é igual ao corpo do snapshot:
  - `ob_cx_network_apply` `1c33cf76…`;
  - `ob_cx_list_finish` `b731eb7c…`;
  - `ob_cx_norm_identifier` e `ob_cx_list_fail` não mudaram.
- `search_path` e `EXECUTE` estão iguais aos de antes.

**Suítes**

- A `007` em disco tem md5 `9873024eb58e4b62c29e08f918cd137d` (22.182 bytes). O `query_logs` mostra
  `PLACAR 007 … 21/21 OK` às 21:24:39, saindo **desse** byte, 97 s depois da migração v2.
- No mesmo período não há nenhuma linha `Query Parameters` em `postgres_logs`.
- A `008` rodou aqui: **30/30**.
- `node 008_ob_cx_list.mutantes.mjs`: **13 de 13** mutantes pegos. Os mutantes agora estão versionados e cada um
  aponta o texto-alvo.

**Edge e estado vivo**

- A edge publicada é a **v2** (`verify_jwt=false`). Conferi o conteúdo linha a linha contra o snapshot, sem
  diferença.
- `net` 234853 (v2, gravando): 200, 811 itens, `novos:0`, `marcados_fora_da_rede:0`, `voltaram_a_rede:0`, 4.792 ms.
  O evento 24 `rede_listada` traz as chaves novas.
- O estado vivo ficou igual:
  - 811 itens `listado` (nenhum `sem_dado`);
  - 811 linhas na rede;
  - rodada em `listada`;
  - `li_senders` da conta com o mesmo md5 `ea4eb255…`;
  - `li_outbox` em 8.

**Furos reproduzidos de novo contra a v2** (o mesmo harness de antes, no scratchpad):

- `/accounts` 503, 429 e 500 → `http_5xx`/`http_429`, `transitorio`.
- Corpo cortado no meio → `unipile_sem_resposta`, `transitorio`.
- `PGRST202`, `PGRST301` e `PGRST116` → `db_erro`, `configuracao`.
- 22023 desconhecido → `recusa_do_banco`.
- Rede de 30 mil (63 páginas) → fecha com 200.

### Veredito por achado

| Achado | Veredito | Observação |
|---|---|---|
| **M1** `/accounts` passageiro vira diagnóstico de conta | ✅ Resolvido | 429/5xx ⇒ transitório; 404 ⇒ `conta_inexistente_na_unipile` ("reconectar NÃO resolve"); `008` #25 + mutante. Resíduo consciente, documentado no CX-31: `/accounts` 200 com JSON **sem `sources`** (`{}`) ainda dá `conta_recusada` (reproduzido). Detalhe de doc: o CX-31 diz que o corpo não JSON do `/accounts` é "transitório", mas o código devolve `json_invalido`, natureza `provedor`. Nenhum dos dois é diagnóstico de conta, então serve; só alinhar o texto. |
| **M2** corpo engolido em `getJson` | ✅ Resolvido | `r.text()` dentro do `try` com o mesmo timeout; `008` #26 + mutante. |
| **M3** desvio do contrato não propagado | ✅ Resolvido | `techspec.md:85` e `08_task.md:35-39` falam do `dry_run` padrão `true`. A falha devolve `itens:null` e `novos:null` (`008` #30). |
| **m1** `MAX_PAGES` abaixo de 30 mil | ✅ Resolvido | 80 páginas; `008` #27 (63 páginas) + mutante. O teto real passou a ser o **tempo** (ver m3). |
| **m2** classificação `PGRST*` / 22023 desconhecido | ✅ Resolvido | `PGRST000–003` transitório, demais `PGRST` ⇒ `db_erro`, `recusa_do_banco`; `008` #28 + mutante. |
| **m3** orçamento sem a chamada em voo | 🟡 Parcial | Orçamento de 90 s, timeouts de 20/10/15 s e o cliente do banco com timeout, tudo certo. Ficam três buracos. (a) `ctx.t0` começa **depois** da leitura da rodada, que pode levar até 15 s. (b) O pior caminho depois do último teste de orçamento é página 20 + apply 15 + finish 15 + trilha da falha do finish 15 = 65 s, não os 60 s do comentário. Somando (a) e (b), passa da parede de 150 s. (c) Uma rede de 30 mil fica **no fio**. O CX-29 conta ~1,4 s por página (~88 s), mas a própria v2 mediu 4.792 ms em 3 páginas (~1,6 s), o que daria ~100 s, acima dos 90. Como a retomada relista do zero, passar do orçamento uma vez é passar **sempre**: a rodada nunca fecha. Sugestão: `t0` no início do handler; descontar 75 s em vez de 60; e escrever no CX-29 que o teto prático é ~55–60 páginas (~27 mil), ou guardar o cursor só para redes acima disso. |
| **m4** `auto_explain` loga o parâmetro | 🟡 Parcial | Registrado como dívida no README, o que está certo: `auto_explain.*` é `superuser`. Mas a mitigação escrita não segura. (a) O "timeout de 15 s do cliente" aborta o HTTP, não o statement; e 15 s já é mais que o limiar de 10 s. (b) `lock_timeout` **pode** ser atributo da função (é `USERSET`) e cortaria a causa provável, a espera no `FOR UPDATE` da rodada. Essa parte da sugestão não foi adotada nem refutada. Corrigir o texto da dívida e decidir sobre `set lock_timeout = '5s'` nas duas RPCs. |
| **m5** `_cx_page` sem schema | ✅ Resolvido | `pg_temp._cx_page` nas cinco referências (conferido no `prosrc`). |
| **m6** quem sai da rede segue `listado` | ✅ Resolvido, com nota | Foi além da sugestão: o CX-33 marca `sem_dado`/`fora_da_rede` no finish, por anti-join, e desfaz no apply só esse caso. Correto: `removido` não é tocado e o `RETURNING (xmax = 0)` conta bem `voltaram`. `007` #21 prova as três pontas. Dois pontos novos (abaixo, N1 e N2). |
| **m7** suítes | ✅ Resolvido | #07 agora olha o que o escritor gravou; #19 (fora da janela), #20 (recusas) e #21 (CX-33) são novas; os mutantes estão versionados. Fica de fora, sem impacto: a #18 confere 4 dos 8 pares papel × função (a `006` cobre por prefixo). |
| **m8** docs | ✅ Resolvido, com resíduo | O cabeçalho da `007`, o `techspec:141`, a nota do "segredo ausente" no `02_task`, a sonda (2.7 marcada, `INDEX.md:345/356`, `CLAUDE.md`, `CREDENCIAIS.md`) e o "sem header" na integração foram corrigidos. Resíduo em N3. |

### Pontos novos que as correções trouxeram (todos menores)

**N1. O CX-33 não chegou a quem consome** — `03_task.md` (0 menções a `fora_da_rede`/CX-33).

A 3.0 também grava `sem_dado` (run `FAILED`/`ABORTED`, RF-10). Se ela tiver um "tentar de novo os `sem_dado`", vai
reenriquecer e **pagar** justamente quem o CX-33 tirou. E se ela usar o motivo `fora_da_rede` para outra coisa, o
apply passa a "devolver" esse item a `listado` numa relistagem. Pôr na `03_task` duas regras: `sem_dado` com motivo
`fora_da_rede` nunca entra em retentativa nem em `plan`; e o motivo `fora_da_rede` é reservado da 2.0.

**N2. Uma lista truncada pelo provedor agora muda estado.**

Antes do CX-33, uma Unipile que devolvesse `cursor:null` cedo demais (lista parcial, mas não vazia) só fechava a
listagem com menos itens. Agora o finish marca `fora_da_rede` em todos os que faltaram, sem limite. Isso se desfaz
na relistagem seguinte, e o `marcados_fora_da_rede` aparece no evento e na resposta. Mas, se a 3.0 rodar antes, o
efeito é silencioso: gente legítima fica sem enriquecer.

Sugestão: uma trava proporcional no finish gravando. Por exemplo, recusar com `queda_suspeita` (transitório,
"relistar") se `v_marcar` passar de 10% dos itens `listado` da rodada **e** de um mínimo absoluto (20, por exemplo).
Ou, no mínimo, fazer a 8.0 mostrar o número antes de seguir.

**N3. Docs com resíduo.**

- O CX-30 (`README.md:55`) ainda diz "Item existente **nunca** é tocado (`ON CONFLICT DO NOTHING` …)". Isso contradiz
  o CX-33 (agora é `DO UPDATE … WHERE status='sem_dado' AND motivo='fora_da_rede'`).
- A lista de chaves da resposta no CX-30 não traz `marcados_fora_da_rede`/`voltaram_a_rede`, e a coluna de prova do
  CX-30 ainda cita "`007` 18/18 + `008` 24/24".
- `tasks.md:15` segue `[ ] 2.0`, embora as subtarefas 2.1–2.7 do `02_task.md` estejam todas marcadas.

**N4. Um timeout do cliente no finish pode relatar falha de uma listagem que fechou.**

O `AbortSignal` de 15 s corta o HTTP, mas o PostgREST/Postgres termina o `ob_cx_list_finish` mesmo assim. A edge
devolve `db_indisponivel` ("chamar de novo") e grava `listagem_falhou`, quando a fase pode ter andado e o
`fora_da_rede` pode ter sido marcado. Reproduzido na classificação: o `AbortError` do finish dá
`503 db_indisponivel`. Não estraga nada, porque relistar é idempotente. Mas a 8.0 deve reler a fase em
`ob_cx_round_status` depois de qualquer `db_indisponivel` antes de dizer que a rodada não andou.

### Status final

**APROVADO COM OBSERVAÇÕES.** Os três majors (M1, M2, M3) estão **resolvidos** e provados por teste, por mutante e
pelo md5 do que está no banco e na edge. Dos menores:

- m1, m2, m5, m6, m7 e m8 estão resolvidos;
- m3 e m4 estão parciais (tempo da rede de 30 mil no fio; texto da dívida do `auto_explain` e o `lock_timeout`);
- surgiram 4 menores novos (N1–N4).

Nenhum deles bloqueia a 3.0, mas o **N1 tem de entrar na `03_task.md` antes de a 3.0 começar**. O N2 e a releitura do
N4 devem estar na 8.0. Fora da tarefa, como antes: a prova real de 401/403 (só fixture) e o destino da rodada
`e57624d3`.

## Tratamento da re-verificação (executor, 14/10)

| Ponto | O que foi feito | Prova |
|---|---|---|
| m3 | Relógio começa na entrada do handler; `TIME_BUDGET_MS` 80 s (pior caso depois da última checagem: 20 + 15 + 15 + 15 = 65 s ⇒ 145 s); limite honesto de ~24 mil conexões registrado como dívida (retomar pelo cursor) | `008` 29 e 31; mutante "relógio depois da leitura da rodada" pego |
| m4 | `lock_timeout = 5s` nas três RPCs (atributo da função); `55P03` classificado como transitório na edge; README deixa de contar o timeout do cliente como mitigação | `007` 22 (`proconfig`); `008` 32; mutante do `55P03` pego |
| N1 | `03_task.md`: `fora_da_rede` é reservado à listagem; a 3.0 nunca o grava nem reenriquece; com `queda_suspeita` relistar antes de enriquecer | doc |
| N2 | Finish com `queda_suspeita`: acima de 20 **e** de 10% dos itens, fecha a fase sem marcar ninguém (migração `ob_cx_network_apply_v3_queda`) | `007` 22/22 (md5 `a55223fc…`) |
| N3 | CX-30 reescrito (exceção do CX-33, chaves novas da resposta, placares), CX-31 com a natureza certa do corpo não-JSON e o resíduo `{}` assumido, `tasks.md` marcada | doc |
| N4 | `08_task.md`: reler a fase em `ob_cx_round_status` antes de dizer que a rodada não andou; `queda_suspeita` vira pergunta à dona | doc |
| M1 (resíduo) | Assumido e escrito no CX-31 | — |

Edge `ob-cx-list` **v3** publicada; relistagem ao vivo (`net` 235350): 811 itens, `novos: 0`, `queda_suspeita: false`, `li_senders`
com o mesmo md5, `li_outbox` da conta em 8. `008` 32/32, **15 de 15 mutantes**.
