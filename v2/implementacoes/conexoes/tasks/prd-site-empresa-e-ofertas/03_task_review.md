# Review: Task 3.0 - `ob-cx-site`: leitura e decisão da página inicial

**Revisor**: AI Code Reviewer
**Data**: 2026-10-21 (UTC)
**Arquivo da task**: 03_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A 3.0 entrega o que a tarefa pede. Banco, edge e suítes conferem: as três migrations são o arquivo, a edge publicada é o
arquivo byte a byte, e as suítes passam (do byte salvo nas SQL, e rodadas de novo por mim nas Node). O acabamento é bom:

- o RF-11 vale em três camadas (edge, `apply` e CHECK);
- a conferência de evidência desce até os itens das listas;
- o validador da decisão tem espelho na edge, com paridade TS × SQL por construção;
- um worker por vez foi provado com dois `poll` no mesmo instante;
- os logs e as respostas só têm contadores.

**Por que MUDANÇAS SOLICITADAS.** A 3.0 é a primeira tarefa da feature que decide sobre empresa real, e a 4.0, a 5.0 e
a 6.0 vão ler essa decisão sem reabri-la. Achei cinco problemas Major: dois reproduzidos no código publicado, um
reproduzido e também visto na rodada, dois vistos nas decisões gravadas da 3.5:

1. **Falha do provedor vira diagnóstico da empresa** (M1, reproduzido). Qualquer `502` do crawl4ai que não seja
   `origin-error` vira `fora_do_ar`, inclusive um `502 Bad Gateway` em HTML da própria infraestrutura dele. Qualquer
   `403` que não diga "login" vira `bloqueado`, inclusive um `403` sobre a **conta**. A empresa fica 7 dias com o
   diagnóstico errado. O RF-24 manda tratar "provedor fora do ar" como passageiro.
2. **Falha de configuração da IA é tratada empresa por empresa** (M2, reproduzido). Um `404` "No endpoints … parameters",
   um `404` de política de dados ou de modelo, ou um `503` de roteamento é igual para **todas** as empresas. Mesmo
   assim, o `poll` segue: paga a leitura de cada empresa, grava "lido sem decisão" por 7 dias, responde `ok: true` e não
   para nem avisa.
3. **"Site" de rastreio que cai numa página interna não vai à raiz** (M3, reproduzido e visto na rodada). A Fidelity
   foi decidida sobre a página de **termos de rede social**
   (`/social-media/linkedin?ccsource=LinkedIn`), não sobre a home. O `INTEGRACAO-site-3-0.md` registra `→ www.fidelity.com`,
   o que não é verdade. A decisão 5 do `tasks.md` (rastreio → raiz) não foi cumprida.
4. **"Não é bom alvo" por ausência e pela contraindicação de uma oferta só** (M4, visto na rodada). A Pipefy saiu com
   `bom_alvo = nao` de confiança **alta**. O motivo gravado foi "contraindicação direta para a oferta de agentes de IA, sem
   demonstrar outras demandas". Isso contraria o RF-10 (bom alvo é geral) e a regra "ausência não é motivo de não", e a
   empresa não ganha o aprofundamento. É o mesmo defeito que motivou o PRD. A causa é uma contradição no próprio prompt.
5. **O motivo do bom alvo é texto livre que ninguém confere** (M5, visto na rodada e reproduzido). Três dos 17 motivos
   gravados fazem dedução ou juízo de venda que o prompt proíbe. A edge grava qualquer afirmação, como um "sistema
   legado em COBOL" inventado. Isso fere a meta do PRD de "100% das afirmações com evidência".

Nenhum desses problemas mexe em dinheiro relevante nem em produção viva: a rodada de teste está inerte, não há cron e a
fila está vazia. Por isso nenhum é crítico. Mas M1 e M2 são a lição do poller IMAP de novo (falha passageira ou de
configuração vira diagnóstico permanente da empresa), e M3, M4 e M5 são a qualidade da decisão que a nota, a planilha e
a mensagem vão usar. Corrigir agora custa uma edge v3, um ajuste de prompt e casos novos na `043`.

### Reconferido no banco e na edge (só leitura; 21/10, ~07:30–07:50 UTC)

- **Migrations = arquivos.** Conferi o `md5(array_to_string(statements, E'\n'))` de cada migration em
  `schema_migrations` contra o `md5sum` do disco:

  | Migration | md5 | Bytes | Arquivo |
  |---|---|---|---|
  | `ob_cx_site_v3a_prompt_home` | `a6879f66…` | 6.333 | `042` |
  | `ob_cx_site_v3b_decisao` | `28d3dc6a…` | 38.373 | `042b` |
  | `ob_cx_site_v3c_causa_cancelado` | `f2c9750e…` | 860 | `042c` |

  Os três batem.
- **Corpos = arquivo.** Extraí os corpos `$$…$$` da `042b` por regex (Python, sem CR) e comparei com `md5(prosrc)` no
  banco. Os quatro batem: `apply` `689a27f1…`, `cancel` `eefdfe42…`, `decisao_erro` `3369957b…`, `decisao_ok` `b3ebf385…`.
- **O prompt é o do arquivo.** O texto entre `$prompt$` da `042` dá `26fd0897…` (3.178 bytes), igual a
  `md5(prompts.prompt)`. A `prompt_configs` tem `typesafe/jev-router`, `temperature` 0 e `active`. Todo leitor de
  `prompt_configs` (edges e funções) seleciona por `prompt_id`, nunca por `channel`/`mode`, então o `linkedin/ai` da linha
  nova não é pego por ninguém.
- **Nada vivo mudou (prova estrutural).** As três migrations só criam ou trocam funções `ob_cx_site_*` e alteram
  `ob_cx_sites` e `ob_cx_site_presumidos`. Fora disso, só inserem duas linhas novas em `prompts`/`prompt_configs`. O
  banco tem 109 prompts (108 + 1) e 50 crons, nenhum `cx_site`. O md5 agregado "antes" não pode ser refeito por mim.
- **Edge publicada = arquivo.** A saída do `get_edge_function` foi para arquivo e um script comparou os bytes:
  `index.ts` publicado = local, **63.616 bytes, `5402d762…`**. A edge está na versão 2, com `verify_jwt=false`. A v1
  (07:01 UTC) serviu à 3.3 e a v2 (07:10) à 3.5.
- **Suítes do byte salvo**, conferidas em `query_logs` (`%PLACAR%`/`%ARQUIVO md5%`) contra o md5 do disco:

  | Suíte | md5 | Placar | Hora (UTC) |
  |---|---|---|---|
  | `042` | `7a83eb14…` (28.396 bytes) | **16/16** | 06:57 |
  | `040` | `1adb2a68…` (88.921 bytes) | **36/36** | 06:53 |
  | `006` | `a01cdab4…` | **12/12** | 06:54 |

  A `042` também passou antes, às 06:47, numa versão anterior do arquivo (`4b537104…`).
- **A `040` mudou na 3.0.** Ela tinha 87.100 bytes no tratamento da 2.0 e agora tem 88.921: as fixtures passaram a gravar
  uma decisão válida (`v_dv`), porque o CHECK novo recusaria as livres. O arquivo não está versionado, então não há diff
  contra a versão da 2.0. O cabeçalho explica a mudança e o número de casos é o mesmo.
- **Suítes Node, rodadas por mim:** `043` **46/46** e mutantes **45/45** (Node 24.19).
- **A rodada `6457647e` está inerte.** Ela tem zero item; os jobs são 21 home `feito`, 14 deep
  `falhou/deep_so_na_tarefa_4_0` e 1 deep `cancelado`. O total de jobs abertos no banco é zero. `ob_cx_site_has_work()` e
  `ob_cx_enrich_has_work()` dão falso, o lease do worker está livre e não há presumidos. Ela continua `enriquecendo` e
  `ob_cx_site_rodada_ativa = true`: abortar é gesto da dona, e o SQL está pronto no `INTEGRACAO-site-3-0.md`.
- **Custo.** `spent_usd` = soma de `ob_cx_site_calls` = `ob_cx_cost_daily` = **US$ 0,2459**. São 36 chamadas: 17
  `scrape`, 1 `robots` e 18 de IA, com uma ilegível (a da 3.3). Recalculei a mediana de IA por empresa: **US$ 0,0125**. O
  maior valor de uma chamada só é **US$ 0,0248** (Pipefy, 39,0 s), não os 0,0201 do relatório.
- **`net._http_response`, só a forma.** As 9 respostas da edge (7 `poll` e 2 `cancel`, de 172 a 449 bytes) só têm chaves
  de contador, `kick`, `parou_por` e `creditos_saldo`:
  - A e B nasceram no mesmo instante (07:11:28): B devolveu `worker_ocupado: true` com `kick: null`.
  - As somas batem com o cache: 17 lidos, 3 sem site, 1 bloqueado, 2 concorrentes, 14 aprofundar e 14 deep.
  - Nenhum `poll` passou de 94 s.
- **Logs da edge** (`function_logs` do `function_id` dela): só `booted`, `shutdown` e a linha `ob-cx-site: poll {…}` de
  contadores. Nenhum `warn` ou `error`.
- **Eventos `site_*`:** as chaves são job, empresa, etapa, desfecho, situação, motivo, status e contadores; o maior tem
  347 bytes.
- **Decisões gravadas:** li os trechos e motivos das 17, que são texto curto de site público de empresa (as 123
  evidências; as que importam aparecem em M3, M4, M5 e m8). Todo `url` de evidência é a `url_lida` da empresa.
- **Experimentos** sem rede, no harness da `043` copiado para o scratchpad, rodando o `index.ts` publicado: X1–X11,
  citados em cada achado. Nenhuma chamada paga. Fiz uma única consulta pública, sem chave e sem custo, ao preço do modelo
  no OpenRouter (`/api/v1/models/google/gemini-3.8-flash/endpoints`), para o m2.

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `v2/implementacoes/conexoes/edge-functions/ob-cx-site/index.ts` (v2, `5402d762…`) | ⚠️ Problemas | 13 (M1, M2, M3, M5, m1, m3, m4, m6, m7, m9, m11, m12, m15) |
| `v2/implementacoes/conexoes/042_ob_cx_site_prompts.sql` (prompt `ob_cx_site_home_v1`) | ⚠️ Problemas | 2 (M4, M5) |
| `v2/implementacoes/conexoes/042b_ob_cx_site_decisao.sql` (validador, CHECK, `apply` v3, `cancel`) | ✅ OK | 0 (ver M5: o validador aceita o motivo livre por desenho) |
| `v2/implementacoes/conexoes/042c_ob_cx_site_presumido_cancelado.sql` | ✅ OK | 0 |
| `v2/implementacoes/conexoes/042_ob_cx_site_decisao.test.sql` (16/16) | ✅ OK | 0 |
| `v2/implementacoes/conexoes/043_ob_cx_site.unit.test.mjs` (46/46) | ⚠️ Problemas | 2 (o caso 19 fixa o M2; nenhum caso para o `else` de 403/502 do M1) |
| `v2/implementacoes/conexoes/043_ob_cx_site.mutantes.mjs` (45/45) | ✅ OK | 0 (ver "Destaques") |
| `v2/implementacoes/conexoes/040_ob_cx_site.test.sql` (36/36, alterada) | ✅ OK | 0 (observação: sem diff contra a 2.0) |
| `tasks/prd-site-empresa-e-ofertas/INTEGRACAO-site-3-0.md` | ⚠️ Problemas | 4 (m10) |
| `v2/implementacoes/conexoes/README.md` (CX-100–CX-109, Dívidas), `CLAUDE.md`, `v2/implementacoes/INDEX.md` | ⚠️ Problemas | 3 (m2, m10, m13) |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum problema crítico encontrado. A rodada de teste está inerte, não há cron, e nenhum dos achados perde dinheiro
relevante nem toca campanha viva.

### 🟡 Problemas Major

**M1. O `else` do classificador do crawl4ai transforma falha do provedor em situação da empresa (7 dias com o
diagnóstico errado)** — `index.ts:570-571` (403) e `:574-579` (502).

```ts
if (status === 403) return /login/.test(m) ? { …so_login… } : { desfecho: "concluido", situacao: "bloqueado", motivo: "blocked" };
…
if (status === 502) {
  if (/origin/.test(m)) { … }
  return { desfecho: "concluido", situacao: "fora_do_ar", motivo: /empty/.test(m) ? "no_answer_empty" : "no_answer" };
}
```

A techspec diz `403 blocked` → `bloqueado` e `502 no-answer` → `fora_do_ar`. O código exige "login" para o `so_login`,
mas não exige `blocked` nem `no-answer`: **qualquer** 403 e **qualquer** 502 caem no `else`. Reproduzi com o código
publicado:

| Experimento | Resposta do crawl4ai | O que a edge grava |
|---|---|---|
| X1 | `502` com corpo HTML "502 Bad Gateway" (gateway na frente do provedor; `JSON.parse` falha, corpo `{}`) | `concluido / fora_do_ar / no_answer` |
| X1b | `502 {"error":"upstream_timeout"}` | `fora_do_ar / no_answer` |
| X2 | `403 {"error":"forbidden","message":"API key does not have access…"}` (a conta) | `bloqueado / blocked` |
| X2b | `403` HTML de WAF na frente do provedor (o IP do Supabase barrado) | `bloqueado / blocked` |

O mesmo `else` vale para o `robots.txt` pela 2ª tentativa (`robotsDe`, `:824`): um 502 de gateway ali vira
`robots_inalcancavel`.

Por que é Major:

- O RF-24 nomeia três naturezas, e "provedor fora do ar (passageiro — tenta de novo)" é uma delas. Aqui, um incidente de
  10 minutos no crawl4ai, ou um bloqueio da conta, marca **cada empresa lida no período** como `fora_do_ar`/`bloqueado`,
  com validade de 7 dias.
- A pessoa segue sem o site e ninguém é avisado. Uma conta suspensa (403) nunca para o `poll`: cada empresa vira
  "bloqueada".
- É o padrão do review da 2.0 de conexões ("o `else` de classificador vira diagnóstico") e a lição do poller IMAP.

A suíte não pega: o caso 13 da `043` só manda 403 com `blocked`/`login-wall` e 502 com `no-answer`/`origin-error`.

**Correção sugerida:**

```ts
if (status === 403) {
  if (/login/.test(m)) return { desfecho: "concluido", situacao: "so_login", motivo: "login_wall" };
  if (/\bblocked\b/.test(m)) return { desfecho: "concluido", situacao: "bloqueado", motivo: "blocked" };
  return { desfecho: "retentar", motivo: "crawl4ai_403_desconhecido" };   // or "configuracao": the account, not the site
}
if (status === 502) {
  if (/origin/.test(m)) { … }                                              // unchanged
  if (/no-answer/.test(m)) return { desfecho: "concluido", situacao: "fora_do_ar", motivo: /empty/.test(m) ? "no_answer_empty" : "no_answer" };
  return { desfecho: "retentar", motivo: "crawl4ai_502" };
}
```

- Na `043`, quatro casos novos (os X1–X2b): `retentar` (devolução sem custo), nunca situação.
- Um mutante que volta o `else` antigo.
- Se o 403 desconhecido for tratado como `configuracao`, ele para o `poll` e grava `site_configuracao`, que é o certo
  para a conta.

**M2. Falha de configuração do OpenRouter é tratada empresa por empresa: o `poll` paga a leitura de todas, grava "lido
sem decisão" por 7 dias e não para** — `index.ts:602-603` (`IA_CONFIG` só tem `chave_recusada` e `sem_credito`),
`:587-600` e `:896-897` (o resto vira `continue` e depois `decisao_indisponivel`).

`parametros_nao_suportados`, `politica_de_dados` e `modelo_indisponivel` (404/400) e o `503` de roteamento **não**
dependem da página. São o estado do roteador ou da conta, iguais para todas as empresas. Reproduzi (X3) com um lote de
3 empresas e o OpenRouter respondendo
`404 "No endpoints found that can handle the requested parameters."` em todas:

```
X3 -> {"ok":true,"parou_por":null,"sem_decisao":3,"configuracao":0,"leituras_pagas":3,"chamadas_ia":6,
       "resultados":[["lido","decisao_indisponivel"] ×3]}
```

E também (X3b): `503 "No available model provider that meets your routing requirements"`, `404 "Model … does not
exist"` e `404 "… data policy"` dão todos `lido / decisao_indisponivel`.

As consequências:

- **Créditos pagos à toa.** No plano gratuito (1.000 por mês), uma rodada de ~450 empresas queima ~225 créditos lendo
  homes que não podem ser decididas.
- **Diagnóstico errado no cache.** Grava `lido` sem decisão em **todas** as empresas, por 7 dias.
- **Nada avisa.** `ok: true` e nenhum evento de configuração; a dona só descobre pela planilha sem nenhuma coluna do
  site.
- **A premissa da 3.3 é frágil.** O jev aceitar `json_schema strict + require_parameters` é exatamente o tipo de
  premissa que o roteador pode deixar de cumprir quando muda de modelo (techspec, "Riscos": "o jev troca de modelo").

A techspec diz "JSON inválido ou 404 → uma nova tentativa, depois `decisao_indisponivel`", e o caso 19 da `043` fixa
isso. Mas a mesma techspec e o RF-24 mandam nomear configuração separadamente e "parar tudo e avisar". O 404 de
**parâmetros/política/modelo** é configuração, não dado da empresa.

**Correção sugerida** (depende de um "sim" da dona, porque muda uma linha da techspec):

```ts
const IA_CONFIG = new Set(["chave_recusada", "sem_credito", "parametros_nao_suportados", "politica_de_dados", "modelo_indisponivel"]);
```

- O desfecho vira `configuracao` com o motivo `openrouter_<x>` (cabe no `^[a-z0-9_]{1,60}$`), e o `apply` grava
  `site_configuracao` e para a rodada (CX-106).
- O `pedido_recusado` (400 genérico) e o JSON ilegível continuam por empresa.
- Mínimo aceitável, sem mudar a techspec: um disjuntor no `poll`. Duas empresas seguidas com o **mesmo** motivo de
  configuração da IA → `parouPor`, sem pegar outra empresa.
- O caso 19 passa a afirmar `configuracao` e um mutante tira o disjuntor.

**M3. "Site" de rastreio que cai numa página interna é lido como se fosse a home. A Fidelity foi decidida sobre os
termos de rede social, e o relatório diz outra coisa** — `index.ts:433-438` (`resolverEndereco`: só vai à raiz
quando `raizSeVagas` reconhece página/subdomínio de **vagas**), `:347` (`RASTREIO` não tira `ccsource`).

No banco: `fidelity-investments` tem `url_cadastro = http://go.fidelity.com/LIterms` e **`url_lida =
https://www.fidelity.com/social-media/linkedin?ccsource=LinkedIn`**. As evidências gravadas confirmam que a página lida
era a de política de rede social:

- público `consumidor`, pelo trecho "Whether it’s about you, your finances, or specific issues related to Fidelity,
  it’s best to keep that to yourself.";
- país `US`, por "United States Gift (and Generation-Skipping Transfer) Tax Return";
- bom alvo **`sim`, confiança alta**, pelo aviso legal "Fidelity Brokerage Services is not authorized to solicit…".

Reproduzido (X4): `go.empresa.com/LIterms` → 301 → `/social-media/linkedin?ccsource=LinkedIn` é lido como está.

- **A decisão 5 do `tasks.md`, que não se reabre, não foi cumprida.** Ela diz: "Site do cadastro que é
  vagas/Linktree/**rastreio**: raiz do domínio da própria empresa". O código segue o rastreio, mas só vai à raiz se o
  destino for de vagas. A sonda contou 4 rastreios do LinkedIn entre os 24 "sites errados" da rede, e o padrão
  `go.<empresa>/…`, `<empresa>/linkedin` é comum.
- **O relatório diz o contrário.** O `INTEGRACAO-site-3-0.md:31` registra "Fidelity (`go.fidelity.com/LIterms` →
  `www.fidelity.com`)" e, na linha 37, "3 tipos resolvidos como decidido". Há um 4º tipo, e ele não foi resolvido.
- A decisão vale 90 dias, e a 4.0 vai aprofundar a partir dela.

**Correção sugerida:**

- A home **é a raiz**. Depois de seguir, leia a raiz do destino, `new URL(u1.origin + "/")`, seguida de novo, quando
  qualquer uma destas valer:
  - houve salto para **outro host**;
  - o caminho não é uma raiz de idioma, `/^(\/[a-z]{2}([-_][a-z]{2})?){0,2}\/?$/i` (assim `/br/en`, `/us/en`, `/fr` e
    `/en/` ficam como estão);
  - há query string.
- Tirar a query inteira na leitura da home. O `?d=home` da NextAge é inofensivo de perder.
- A volta pela raiz em `origin-error` 404/410 (`:867`) continua.
- **Teste:** o X4 na `043` (rastreio → página interna → raiz) e um mutante.
- **Corrigir a Fidelity**: com a edge corrigida, relê-la numa rodada de teste. O cache dela hoje é uma decisão sobre a
  página errada, válida até janeiro.

**M4. "Não é bom alvo" de confiança alta por contraindicação de uma oferta só e por ausência de sinal (Pipefy). A causa
é uma contradição no prompt** — `042_ob_cx_site_prompts.sql:39` × `:41`; `index.ts:282` (RF-14).

A decisão gravada da Pipefy:

- `potencial_cliente = sim`, `concorrente = nao`, setor `software_produto`;
- **`bom_alvo = nao`, confiança `alta`**;
- motivo: *"A empresa vende sua própria plataforma de agentes de IA, contraindicação direta para a oferta de agentes de
  IA, sem demonstrar outras demandas."*

A contraindicação existe, mas é **só** de `agentes-de-ia` ("A empresa vende plataforma ou produto de agentes de IA…").
`staff-augmentation` e `modernizacao-de-legado` têm `software_produto` nos setores e nenhuma contraindicação vista na
página. Três regras foram violadas:

- **RF-10:** "bom alvo é geral, não por oferta". O modelo aplicou a contraindicação de uma oferta ao veredito geral.
- **Prompt `:41` e CX-100:** "A ausência de um sinal não é motivo de 'nao'". Mas "sem demonstrar outras demandas" é
  exatamente isso.
- **RF-14:** `nao` de confiança alta **não aprofunda** (`aprofundar = false`), então o Sonnet da 4.0, que avalia por
  oferta e poderia virar a decisão, nunca a vê.

A causa está no texto do prompt. A linha 39 define *"bom_alvo: potencial cliente **com sinais claros de encaixe**"*:
sem sinal claro, o modelo conclui "não". A linha 41 diz que a ausência de sinal não é motivo de "não". As duas regras
se contradizem, e o modelo escolheu a primeira. É o defeito que motivou o PRD inteiro: no piloto, a nota descontava a
falta de evidência de todos.

O `INTEGRACAO-site-3-0.md:37` apresenta o caso como acerto ("`bom_alvo = nao` de confiança alta — marca, não corta").
Marca, sim: a dona verá "não é bom alvo" na planilha (RF-21) para uma empresa que duas ofertas atendem.

**Correção sugerida:**

- **Prompt** (`ob_cx_site_home_v1` por `UPDATE`, ou `_v2`):
  - **"sim"** quando é potencial cliente e ao menos uma oferta ativa não tem contraindicação vista na página. A
    confiança mede o quanto a página diz.
  - **"nao"** só para concorrente, contraindicação vista em **todas** as ofertas ativas, ou setor fora de todas.
  - **Uma contraindicação tira só a oferta dela.**
  - Tirar "com sinais claros de encaixe" da definição; os sinais vão para a confiança.
- **Rede de proteção no código** (decisão da dona, porque toca o RF-14): tratar `potencial_cliente = sim` +
  `bom_alvo = nao` + não concorrente como "não de confiança baixa" para aprofundar. O aprofundamento é por oferta e é
  onde isso se resolve.
- **Prova:** reler as 17 da 3.5 com o prompt novo (~US$ 0,21). Metas pré-registradas:
  - Pipefy, `sim`;
  - os 2 concorrentes continuam `nao`;
  - nenhum `nao` com motivo de ausência.

**M5. O motivo do bom alvo é texto livre que ninguém confere. Três dos 17 deduzem ou fazem juízo de venda, e a edge
grava qualquer afirmação** — `index.ts:233-236` (só tamanho), `042b:101-105` (só tamanho), `042_ob_cx_site_prompts.sql:51`.

A meta do PRD é "100% das afirmações sobre a empresa — **na decisão**, no resumo, na nota e na mensagem — têm
evidência". O critério da tarefa ("100% dos campos com evidência achada") é cumprido pelos **campos**, mas o `motivo` é
uma afirmação sem trecho. A sonda (achado 4) já tinha visto o jev "deduzir além da página nos motivos" e recomendou "o
motivo limitado ao que a página diz", mas isso ficou só no prompt. Nas decisões gravadas:

- **MadeiraMadeira:** "… com operação que **demanda tecnologia**" (dedução; o prompt proíbe "deduzir dor…");
- **Fidelity:** "… com **forte aderência às soluções da Luby**" (juízo de venda, não fato da empresa);
- **Electrolux:** "… **compatível com o perfil atendido**" (juízo);
- **Sicoob** ("mais de 70 mil cooperados") e **Lockton** ("mais de 150 escritórios"): números que não estão no trecho
  gravado. Não dá para saber se estão na página: o Markdown não é guardado na 3.0. **Hoje nenhuma afirmação do motivo é
  auditável depois.**

Reproduzido (X11): um motivo com "900 mil clientes, sistema legado em COBOL e forte aderência às soluções da Luby" é
gravado inteiro, sem descarte.

O motivo vai para a planilha da revisão 1 (RF-19, "bom alvo com o motivo") e, se a 6.0 o levar ao `ob_cx_pessoa`, para a
nota e a mensagem.

**Correção sugerida (uma das duas):**

1. **Motivo fechado** (a mais limpa, e fecha o m7 da 2.0 de vez): `motivo` vira um código de uma lista, como
   `setor_da_oferta`, `porte`, `contraindicacao_vista`, `concorrente`, `pouca_informacao` e `fora_dos_setores`. O texto
   em português é da planilha (7.0), e a evidência é o `trecho`.
2. **Barreira no motivo** (o mínimo): todo número (`\d+([.,]\d+)?`) e toda sigla ou nome próprio do motivo têm de estar
   na página normalizada, como a barreira de lastro da `ob-cx-ai`. Junto, uma lista curta de juízos proibidos
   ("aderência", "demanda", "compatível com", "ideal para"). Se o motivo falhar, o bom alvo é descartado e a decisão vai
   para `sem_lastro`. Teste com o X11.

Em qualquer das duas, registrar na `06_task.md` que o `motivo` não entra no `ob_cx_pessoa` como fato.

### 🟢 Problemas Minor

**m1. O custo e o tempo da IA estão calibrados abaixo do que a 3.5 mediu** — `index.ts:68,74,84,87`;
`ob_cx_site_parametros().home.ia_max_usd`.

- **`IA_CUSTO_ESTIMADO_USD = 0,015` não é "estimado para cima".** O comentário em `:85-86` diz que é, mas 5 das 18
  chamadas reais passaram desse valor (0,0166, 0,0170, 0,0182, 0,0201, 0,0248). E a estimativa só é usada na chamada
  **abortada**, que é justamente a longa: o custo cresce com a duração (10 s ≈ 0,007; 39 s ≈ 0,025).
- **`IA_MIN_MS = 20 s` está abaixo da duração de 7 das 18 chamadas** (20,9 a 39,0 s). Uma IA começada com 20 s pela
  frente tem chance alta de ser abortada: o pedido é pago e é gravado com a estimativa baixa.
- **`max_tokens` 8.000 não cabe em `IA_MS` 45 s.** A chamada cortada da 3.3 gerou 4.000 tokens em 32,7 s; a Pipefy, ~6
  mil em 39 s. Com isso, `saida_cortada` a 8.000 é praticamente inalcançável: uma saída longa vira **aborto pago**
  (`openrouter_sem_resposta`, transitório, tentativa paga), não "cortada".
- **A reserva da home (`ia_max` 0,03) cobre mal duas chamadas longas.** A Kev já gastou 0,0279 com duas chamadas.

**Correção:**

- `IA_CUSTO_ESTIMADO_USD` ≥ o custo de uma chamada que dura `IA_MS` (~0,03).
- `IA_MIN_MS` ≥ 40 s (o máximo medido).
- Coerência entre `max_tokens` e `IA_MS`: ou 45 s com ~6.000, ou `IA_MS` maior com o `INICIO_MS` recalculado.
- `home.ia_max_usd` revisto, junto com o CX-93.

**m2. O README atribui o custo acima da meta ao "trecho por campo", sem medir; a conta indica que o raciocínio domina**
— `README.md:539` (Dívidas, "O custo da decisão da home passa da meta…").

As decisões gravadas têm 1.147–2.104 bytes, ~400–700 tokens de JSON. O preço público do `gemini-3.8-flash` é US$ 3,75
por milhão de tokens de saída, e a sonda mediu o jev cobrando 0,91×. Por essa conta, a chamada da Pipefy (US$ 0,0248)
gerou ~6 mil tokens de saída, e a média fica em ~2–4 mil: a maior parte é **raciocínio**, não o esquema. "Enxugar o
esquema", a saída que a Dívida oferece à dona, mexeria pouco no custo. A edge não guarda as contagens de tokens.

**Correção:**

- Gravar `usage.prompt_tokens`, `completion_tokens` e `completion_tokens_details.reasoning_tokens` no custo da chamada
  (chave nova em `p_custo`, que é lista fechada no `apply`).
- Reescrever a Dívida com o número medido.
- Como premissa para a 9.0 (paga, com o "sim" da dona): testar `reasoning: {effort: "low", exclude: true}` no jev com
  `require_parameters`.

**m3. A home é pedida antes de olhar o `robots.txt`** — `index.ts:433` (`seguir` faz `GET` na URL do cadastro) antes de
`:838` (`robotsDe`).

O experimento X6, com `Disallow: /`, mostra a ordem das requisições: `["GET /", "GET /robots.txt"]`. A Dentsu
(`robots.txt` proíbe tudo para `*`) recebeu um `GET` da página inicial com o nosso `User-Agent` antes de a edge
concluir `bloqueado_robots`. O corpo é descartado e a página não foi lida pelo provedor, então "não lida, custo zero" vale
para o conteúdo. Para o acesso, não: o RFC 9309 manda consultar as regras **antes** de acessar o recurso.

**Correção:** buscar o `robots.txt` da origem do cadastro antes de seguir. Seguir só se o caminho for permitido; a cada
salto para outra origem, conferir de novo antes do `GET`. Os encurtadores e rastreadores conhecidos (`bit.ly`,
`lnkd.in`, `go.<empresa>`) podem ser seguidos sem isso, porque não são a página.

**m4. O `robots.txt` lido pelo provedor falha aberto** — `index.ts:809` (`parseRobots(robotsDoMarkdown(…))`).

Se o Markdown do provedor vier sem quebras de linha, como "User-agent: \* Disallow: /" numa linha só, o parser vê um
`user-agent` com valor "\* disallow: /", não acha o grupo `*` e devolve **zero regras: pode ler**. O X7 dá `lido`. Só
um formato (com cerca de código) foi provado. A edge não registra quantas regras leu: o caso real da Sisprime não dá
para auditar.

**Correção:** se o texto do provedor não estiver vazio e nenhuma linha começar com uma diretiva reconhecida, tratar como
`robots_inalcancavel`. Registrar o número de regras no `motivo` do custo `crawl4ai_robots` (por exemplo `regras_12`).

**m5. Um `robots.txt` que responde 403/401 ao nosso cliente vale "pode ler", sem 2ª tentativa: 7 das 17 lidas estavam
nesse caso** — `index.ts:799`.

O RFC 9309 permite: 4xx é "indisponível". Mas aqui o 403 é o WAF barrando o **nosso** cliente (UA `LubyOutbound`, IP do
Supabase), não o arquivo ausente. Em 41% da amostra, as regras reais nunca foram vistas, e a Dentsu mostra que site
grande proíbe. O X8 confirma: `lido`, zero chamadas ao provedor. A Dívida do README (`README.md:542`) registra o fato,
mas como "anti-robô não apareceu".

**Correção (decisão da dona):** para 401/403/429 do lado de cá, usar a 2ª tentativa pelo provedor (0,5 crédito, ~40%
das empresas, ~90 créditos numa rede de 450) e obedecer o que ele ler. Se a dona preferir o RFC literal, registrar a
escolha como contrato no README.

**m6. SSRF cego: o host é validado no cadastro, mas não nos saltos** — `index.ts:364` (regex de host só em
`normalizarUrl`), `:413-418` (`seguir` aceita qualquer `Location` http(s)), `:792` (`robotsDe` busca `origem/robots.txt`
com `redirect: "follow"`).

O X5 mostra: um cadastro cujo site redireciona para `http://169.254.169.254/latest/meta-data/` leva a edge a fazer `GET`
nesse endereço e em `/robots.txt` dele, e grava `url_lida` com o endereço interno. O ataque é cego (o corpo não sai) e
exige ser dono de uma página de empresa na rede de 1º grau da dona. Por isso é minor, mas é falha de segurança.

**Correção:** aplicar a mesma validação de host (`normalizarUrl`) a cada `Location`; recusar IP literal, `localhost`,
`*.local` e `*.internal`. Usar `redirect: "manual"` no `robotsDe`, com a mesma validação a cada salto.

**m7. Exceção inesperada no meio de um `poll` deixa o lease do worker preso por 420 s** — `index.ts:995` (o
`Promise.all` das faixas sem `try/finally`).

O X9 sabota o `apply` para lançar uma exceção: a resposta não sai, `release = 0`, e o job fica `em_voo` (presumido pago
quando o lease vencer). O `supabase-js` não lança, e o resto está em `try`, então é improvável. Mas uma exceção nova vira
7 minutos sem leitura e um `500` sem contadores.

**Correção:** `try { await Promise.all(…) } finally { release + kick }`. No `catch`, logar só o nome do erro, nunca a
mensagem (a regra do `JSON.parse`).

**m8. "Achado na página" não é "sustenta o valor"** — `index.ts:148-154` (8 caracteres bastam).

O critério "100% com evidência achada" foi cumprido ao pé da letra, mas há evidência que não mostra o valor:

- **MadeiraMadeira:** setor, concorrente e `setor_regulado = nao`, os três pelo mesmo "Confira as nossas ofertas"; o
  bom alvo por "Baixe o AppBaixe o AppLojasLojas Físicas" (menu colado);
- **NextAge:** país `BR` por "Seguradora consolidada com ampla rede credenciada em todo o Brasil." (depoimento de um
  **cliente** dela);
- **Fidelity:** país `US` pelo título de um formulário de imposto;
- **Kev:** `concorrente = nao` pelo CNPJ;
- **Sicoob:** `setor_regulado = sim` por "Open Finance" (12 caracteres).

**Correção:**

- Mínimo maior para os campos de juízo, por exemplo ≥ 25 caracteres em potencial cliente, concorrente e bom alvo.
- No prompt, pedir que o trecho **mostre** o valor, não só esteja na página.
- Registrar na `06_task.md` que a nota e a mensagem usam só setor, vende e público, nunca país ou "regulado" com trecho
  fraco.
- Sem leitor humano, isso não se fecha 100%: deixar como métrica da 9.0 (amostra lida texto a texto).

**m9. Uma empresa que **é** a plataforma vira "sem site"** — `index.ts:336-352` (`casa` por sufixo de domínio).

Gupy (`gupy.io`), Catho, Sólides, InHire, Hotmart, Indeed ou Glassdoor, com o próprio site no cadastro, saem
`so_vagas_de_terceiros`/`sem_site` por 90 dias. São justamente empresas de produto de software, cliente possível das
ofertas. Na rede de hoje há zero casos (conferido em `ob_cx_companies`), então o risco é latente.

**Correção:** se o rótulo do domínio casar com o nome ou o slug da empresa do cadastro (`gupy` ~ "Gupy"), é o site dela:
ler.

**m10. O relatório e o README têm números que não batem com o banco.** No `INTEGRACAO-site-3-0.md`:

- `:31`: Fidelity "→ `www.fidelity.com`" (M3);
- `:37`: "3 tipos resolvidos" (há um 4º não resolvido) e a Pipefy como acerto (M4);
- `:64` e CX-109: "de 0,0071 a 0,0201 com uma chamada", mas a Pipefy custou **0,0248** com uma chamada; por empresa, a
  faixa vai até 0,0279 (Kev).

No CX-103: "pior caso … apply 8 s + release 8 s + kick 8 s = 134 s", mas o `aplicar` repete o `apply` em
`db_indisponivel` (`:929`), o que dá 110 + 16 + 8 + 8 = **142 s**. Continua abaixo de 150 s, mas a conta escrita está
errada.

**Correção:** corrigir os quatro trechos.

**m11. `redirecionado` é calculado e descartado** — `index.ts:425,438,443`.

O item 1 do RF-09 lista "redireciona para outro domínio" como situação da leitura (o caso de borda da aquisição:
Faurecia → `forvia.com`). O dado sai de `url_cadastro × url_lida`, mas ninguém o grava como tal, e a 7.0 vai precisar.
Mesmo padrão do "elo calculado e descartado" da 3.0 de conexões.

**Correção:** gravar `redirecionado_outro_dominio` (ou o host de origem) na decisão, ou registrar na `07_task.md` que a
coluna é derivada das duas URLs.

**m12. `sem_lastro` repete a mesma chamada a temperatura 0** — `index.ts:906`. A 2ª chamada recebe o mesmo prompt; o
provável é o mesmo resultado, pago duas vezes.

**Correção:** na 2ª chamada, acrescentar ao pedido o motivo ("o trecho do bom_alvo não está na página; copie da página"),
ou não repetir em `sem_lastro`.

**m13. A sonda `ob-cx-probe-site` continua publicada e ativa.** Ela tem `verify_jwt=false`, fica atrás do `x-li-secret`
e chama crawl4ai e OpenRouter pagos. Não aparece no `INDEX.md` nem nas Dívidas do README; só no item 9.5 da `09_task.md` (hoje `13_task.md`).
É o mesmo caso da `ob-cx-probe-apify`, que está nas Dívidas.

**Correção:** entrar nas Dívidas e no `INDEX.md` como "a apagar pelo painel (gesto da dona)", ou desativá-la (v3
respondendo 410, como foi feito com a da Apify).

**m14. A `040` mudou sem registro do diff.** Ela foi de 87.100 para 88.921 bytes (fixtures com `v_dv`). O cabeçalho
explica, e os 36 casos continuam, mas o arquivo não está versionado: o md5 da 2.0 (`22fa735c…`) deixou de ser o arquivo,
e não há como provar que nenhuma asserção afrouxou.

**Correção:** commitar entre tarefas (ou guardar o anterior como `.v2.sql`) quando uma suíte já revisada for alterada.

**m15. O ritmo reserva a vez e dorme antes de saber se ainda há tempo** — `index.ts:525-527` (`c4Scrape`), `:721-728`.

- A `vez()` avança `proximo` e dorme. Só **depois** o `c4Scrape` confere `t < CHAMADA_MIN_MS` e volta `sem_tempo`: a
  vaga e o sono foram gastos à toa.
- O limite por minuto vale **por execução**. Um `poll` encadeado começa com `proximo = 0`, e com o `pg_net` drenando em
  rajada (`CLAUDE.md`), dois `poll` seguidos podem passar de 10 por minuto, o que dá `429` (devolução, não perda).

**Correção:** conferir o tempo antes de reservar. Para o limite entre execuções, pode bastar registrar; o `429` já é
transitório.

## ✅ Destaques Positivos

- **O RF-11 vale em três camadas e é provado em cada uma:**
  - o código só monta decisão com `lido`, e o mutante pega;
  - o `apply` recusa `decisao_sem_leitura` (`042`, caso 07);
  - o CHECK estrutural da 2.0.

  "Site errado" de Linktree, vagas de terceiros e URL inválida nem chega a ser lido (zero chamadas, caso 25). A Porto,
  que na sonda tinha saído "bom alvo" pelo cadastro, agora vai à raiz do domínio e é lida.
- **A conferência de evidência em todos os níveis.** `trechosNaoAchados` percorre a árvore inteira, roda de novo sobre o
  objeto final e é testada com um trecho a três níveis de profundidade. É o defeito do estágio D da sonda, fechado.
- **A paridade TS × SQL por construção.** A `043` lê o bloco `CASOS_DECISAO` do arquivo da `042` e roda os mesmos 26
  casos no espelho `decisaoErro`. Um mutante prova que a paridade pega a regra do concorrente. É o elo 51/52 bem copiado.
- **O validador `ob_cx_site_decisao_erro`.** Ele é imutável, tem `search_path` vazio e está fechado para todos os papéis.
  Devolve o **código** da regra, nunca o valor: o caso 04 prova que a sentinela não aparece no erro. Está no `apply`
  **e** no CHECK, adicionado por `add constraint` sem DROP.
- **Um worker por vez, provado com duas sessões de verdade** (`net._http_response` 270647/270648, o mesmo instante): B
  sai em 322 ms com `worker_ocupado`, sem soltar o lease alheio e sem chamar o kick. O release vem antes do kick, e um
  mutante o inverte.
- **As falhas de configuração que já existem estão certas e testadas:** o 402 do crawl4ai (três motivos literais),
  a chave recusada nos dois provedores e o OpenRouter sem crédito param o `poll` antes de qualquer nova claim. O prompt
  ausente ou incompleto é configuração **antes** de pegar empresa (caso 05).
- **O custo nunca fica abaixo do real** nos caminhos previstos:
  - `x-c4-cost` ausente numa leitura boa vale 2 créditos;
  - o silêncio da IA é cobrado;
  - a decisão recusada pelo banco é regravada sem ela, para o custo não se perder (caso 41).

  `spent_usd` = `calls` = `cost_daily`, conferido.
- **LGPD em forma, conferida em três lugares**: logs, `net._http_response` e eventos. O caso 43 usa uma sentinela no
  texto da página; o cadastro mandado ao modelo é só da empresa.
- **Os mutantes têm qualidade.** 45, cada um sabotando uma garantia nomeada, e o M0 roda antes. Dois se destacam: "a
  resposta cortada vira `json_invalido`", que é o diagnóstico errado da própria 3.3 transformado em teste, e "a raiz de
  um sufixo público".
- **A integração seguiu as regras da casa.** A rodada de teste passou por `ob_cx_round_create` (simulada antes), não teve
  item nem Apify, e o segredo veio do Vault dentro do SQL. A Sisprime provou a 2ª tentativa do `robots.txt` pelo
  provedor na vida real.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (`CLAUDE.md`: só `pbvjsixlqnuzcnqahbxu`, segredo em Edge Secret/Vault, `dry_run` padrão `true` no `cancel` e nas RPCs, sem DROP fora da `042c` isolada) | ✅ |
| TypeScript/Deno (edge de arquivo único, `handler(req, now, dormir)` exportado, `supabase-js` com `error` conferido, timeout no cliente do banco) | ⚠️ (m7) |
| REST/HTTP (falha fechada antes do corpo, códigos por natureza, `x-li-secret`) | ✅ |
| Falhas pela natureza (RF-24, lição do poller IMAP) | ❌ (M1, M2) |
| Robots RFC 9309 (RF-12) | ⚠️ (m3, m4, m5) |
| Qualidade e evidência da decisão (RF-09/10/13/14, meta de 100% de evidência) | ❌ (M3, M4, M5; m8) |
| Logging/LGPD (só contadores; trecho ≤ 300; nada de texto de página) | ✅ (exceção: o motivo livre, M5) |
| Segurança | ⚠️ (m6) |
| Testes (46/46, 45/45 mutantes, `042` 16/16, `040` 36/36, `006` 12/12) | ⚠️ (o caso 19 fixa o M2; nenhum caso para o `else` do M1, nem para rastreio → página interna) |

## O que dos critérios de sucesso NÃO foi cumprido

| Critério (`03_task.md`) | Situação |
|---|---|
| Os 12 casos de `robots.txt` da sonda + 5xx/rede passam | ✅ (casos 07, 08, 30–32). Ressalvas: m3 (acesso antes do robots), m4 (provedor falha aberto) |
| Os 3 tipos de "site errado" resolvidos como decidido | ⚠️ Os 3 da amostra sim. O **rastreio que cai em página interna** (Fidelity) não segue a decisão 5 (M3) |
| 100% dos campos gravados com evidência achada na página | ✅ Ao pé da letra (por construção, e os mutantes pegam). Mas o `motivo` não tem evidência (M5) e há evidência que não sustenta o valor (m8) |
| Nenhuma empresa com situação ≠ `lido` sai como "não é bom alvo" | ✅ (três camadas). Mas uma `lido` saiu "não" por ausência (M4) |
| Na integração: concorrentes marcados; custo por empresa registrado; nenhum `402` não tratado | ✅ 2/2 concorrentes, custo por chamada e por empresa, nenhum 402 |
| Requisitos: "falhas pela natureza: 429/503/rede devolvem; 403/502 viram situação" | ⚠️ Viram situação até quando o 403/502 é **do provedor** (M1) |
| Herdado da 2.0 (worker, lease 420, `reinvocar` pelo kick/`has_work`, `bloqueado`, validade, `aprofundar`, m7, dois `poll`) | ✅ todos. O m7 está fechado nas chaves e nos trechos, mas não no `motivo` (M5) |

## Recomendações

1. **M1 e M2 primeiro.** É uma edge v3 com o classificador do crawl4ai exigindo `blocked`/`no-answer` (o resto vira
   `retentar` ou configuração) e o `IA_CONFIG` ampliado, ou o disjuntor. A mudança do M2 precisa do "sim" da dona, porque
   altera uma linha da techspec. Os casos X1–X3 entram na `043`, o caso 19 é ajustado e dois mutantes novos são criados.
2. **M3:** a home é a raiz (salvo raiz de idioma), e a query sai. O caso X4 e um mutante entram na `043`. Reler a
   Fidelity numa rodada de teste e corrigir o `INTEGRACAO-site-3-0.md`.
3. **M4 e M5 juntos, no prompt:**
   - bom alvo "sim" quando alguma oferta encaixa, e a contraindicação tira só a oferta dela;
   - motivo **fechado em códigos** (recomendado) ou com barreira de números e juízos.

   Depois, reler as 17 da 3.5 (~US$ 0,21) com as metas pré-registradas: Pipefy `sim`, 2/2 concorrentes `nao` e nenhum
   motivo com dedução. Decidir com a dona a rede de proteção do RF-14 (potencial cliente + "não" ⇒ aprofunda).
4. **m1 e m2:**
   - `IA_CUSTO_ESTIMADO_USD` ~0,03, `IA_MIN_MS` ≥ 40 s e `max_tokens` coerente com o `IA_MS`;
   - gravar os tokens (incluindo `reasoning_tokens`) e reescrever a Dívida do custo com o número medido;
   - o teste de `reasoning: low` fica para a 9.0.
5. **m3–m6 e m9 antes da 5.0 ligar o cron.** Ligado o cron, a edge passa a rodar sozinha sobre ~450 empresas:
   - robots antes do `GET`;
   - provedor que falha fechado;
   - a escolha da dona sobre o robots 403;
   - validação de host em todo salto;
   - plataforma × a própria empresa.
6. **m7, m11, m12, m15:** `try/finally` no `poll`; `redirecionado` gravado ou registrado na `07_task.md`; o `sem_lastro`
   com o porquê; o tempo conferido antes de reservar a vez.
7. **m10, m13, m14:** corrigir os números do relatório e do CX-103/CX-109; a sonda `ob-cx-probe-site` nas Dívidas e no
   `INDEX.md` (ou desativada); commitar entre tarefas.
8. Depois do tratamento: `043` e mutantes de novo, `042`/`040`/`006` pelo envelope, a edge v3 conferida por bytes
   (`get_edge_function`), e só então marcar a 3.0 no `tasks.md`. Abortar a rodada `6457647e` continua gesto da dona.

## Veredito

**MUDANÇAS SOLICITADAS.** A engenharia de base está sólida e conferida:

- migrations, corpos, prompt e edge iguais ao arquivo;
- 16/16, 36/36, 12/12, 46/46 e 45/45;
- RF-11 em três camadas;
- worker único provado com duas sessões;
- LGPD em forma.

O que impede a aprovação são os dois eixos que a 3.0 existe para entregar:

- **Falhas pela natureza (RF-24).** Falha do provedor vira diagnóstico da empresa (M1), e falha de configuração da IA
  vira "lido sem decisão" empresa por empresa, sem parar (M2). As duas foram reproduzidas no código publicado.
- **Uma decisão em que se pode confiar.** A Fidelity foi decidida sobre a página errada (M3). A Pipefy saiu "não" por
  ausência e pela contraindicação de uma oferta (M4), o defeito que o PRD veio corrigir. E o motivo, que vai para a
  planilha, afirma sem evidência (M5). Os três foram vistos nas decisões gravadas da 3.5.

As correções cabem numa edge v3, num ajuste de prompt e em casos novos na `043`, com uma releitura de ~US$ 0,21 das 17
empresas. Nada em produção depende disso hoje (sem cron, rodada inerte). Próximo passo: tratar M1–M5, levar à dona as
duas decisões (o M2 na techspec; o M4 e o RF-14) e rodar as suítes de novo antes da 4.0.

## Tratamento (21/10/2026, executor — decisões da sessão principal)

**Banco — duas migrations novas, só aditivas** (nenhum DROP, nenhum TRUNCATE):

- **`ob_cx_site_v3d_prompt_home_v2`** ([`042d`](../../042d_ob_cx_site_prompt_v2.sql), 08:01 UTC, `1ab44c93…`) — o prompt
  `ob_cx_site_home_v2` (texto `a319bdcd…`) + `prompt_configs` (jev-router, temperatura 0, ativo). Linha **nova**: o conector
  recusa `UPDATE` de prompt; a v1 fica como registro e a edge v3+ lê a v2;
- **`ob_cx_site_v3e_review`** ([`042e`](../../042e_ob_cx_site_review_3_0.sql), 08:03 UTC, `95f39ff3…`, 46.650 bytes) — colunas,
  lista de motivos, validador v2, `apply` v4 e `ob_cx_site_reler`. **O estado atual é `042b` + `042e`.**

md5 de `schema_migrations` = arquivo nas duas. Os 5 corpos da `042e` conferem por md5 de `prosrc`:

| Função | md5 |
|---|---|
| `ob_cx_site_decisao_erro` (v2) | `dd14ec87…` |
| `ob_cx_site_apply` (v4) | `85756ed8…` |
| `ob_cx_site_reler` (nova) | `86e68754…` |
| `ob_cx_site_motivos_bom_alvo` (nova) | `99ec563c…` |
| `ob_cx_site_motivo_legivel` (nova) | `bbc320b6…` |

**Edge `ob-cx-site`** — publicado = arquivo por bytes (`get_edge_function` salvo em arquivo e comparado, md5 e tamanho) em
cada versão: **v3** `e48d9e0d…` (o tratamento), **v4** `82c9e1e6…` (o teste do `reasoning: low`), **v5** `4c3a2226…`
(`reasoning` fora, `max_tokens` 5.000) e **v6** `24e24814…`, 85.024 bytes — a final, com dois achados da própria releitura
(NextAge e Sisprime, abaixo). `verify_jwt=false`.

**Suítes** (do arquivo; o placar conferido em `query_logs` com o md5 do arquivo enviado):

| Suíte | Placar | md5 do arquivo |
|---|---|---|
| `043_ob_cx_site.unit.test.mjs` (Node, contra a v6) | **59/59** | `f110902e…` |
| `043_ob_cx_site.mutantes.mjs` (com o M0 antes) | **68 de 68** pegos | `62d1e72e…` |
| `042_ob_cx_site_decisao.test.sql` (08:32:47 UTC) | **19/19** | `0302484e…` |
| `040_ob_cx_site.test.sql` (08:38:12) | **36/36** | `1e12d174…` |
| `006_ob_cx_blindagem.test.sql` (08:38:51) | **12/12** | `a01cdab4…` |

**Nada vivo mudou** (08:49 e 09:20 UTC, as mesmas fotos da 3.0): as **480** funções fora do prefixo `ob_cx_site_`
`c1e810f3…`, os **50** crons `be441771…` (nenhum `cx_site`), os **108** prompts antigos `711930fd…`. O prefixo do site foi de
23 para **26** funções.

| Achado | O que foi feito | Prova |
|---|---|---|
| **M1** (403/502 do provedor viram situação da empresa) | `classificarC4`: 403 só vira `so_login` com `login-wall` e `bloqueado` com `blocked`; **403 sem o código = configuração** (`crawl4ai_403`: a conta ou um WAF na frente do provedor — para o poll e diz o que fazer). 502 só vira `fora_do_ar` com `no-answer` (e `origin-error` como antes); **502 sem o código = `retentar`** (`crawl4ai_502`, devolução sem custo). O `robotsDe` herda (o 502 de gateway na 2ª tentativa do robots vira `retentar`, não `robots_inalcancavel`). CX-106 | `043` **47** (X1 502 HTML, X1b `upstream_timeout` → `retentar` sem custo; X2 403 da conta, X2b 403 HTML de WAF → `configuracao`, uma claim só, `o_que_fazer` = a conta) e 13; mutantes "o else antigo" do 403 e do 502 **pegos** |
| **M2** (configuração da IA tratada empresa a empresa) | `IA_CONFIG` = chave, crédito, **parâmetros, política de dados, modelo** (404/400) e o **503 de roteamento** (o `classifyOpenRouter` já o nomeava). **O disjuntor:** `c.parado` cai na 1ª empresa que vê configuração (do crawl4ai ou da IA); nenhuma claim nova; o `c4Scrape` e a IA o conferem **antes** de cada chamada paga — e o `c4Scrape` de novo **depois** de esperar a vez do ritmo —, então a outra faixa devolve a empresa dela **sem pagar** (`configuracao`, job `pendente`, sem contar tentativa); o `apply` grava `site_configuracao` e a rodada para até o `site_retomado`; a resposta traz `parou_por` e **`o_que_fazer`**. A falha de **uma** empresa (JSON ilegível, saída cortada, sem lastro, moderação) continua `decisao_indisponivel` (decisão da dona). **A techspec** (§ Pontos de integração, linha do jev-router) foi atualizada com a decisão técnica. CX-110 | `043` **19** reescrito (4 respostas de configuração: uma chamada, `configuracao`, `parou_por`, `o_que_fazer`; o 400 genérico continua por empresa) e **48** (X3: 3 empresas, 2 faixas — nenhuma 3ª claim, tudo devolvido como configuração, nenhuma "lido sem decisão"; e a faixa que **esperava a vez** quando o disjuntor caiu **não paga** a leitura); mutantes do `IA_CONFIG` antigo e da checagem depois da vez **pegos** |
| **M3** (rastreio que cai em página interna lido como home; Fidelity) | `resolverEndereco`: **a home é a raiz** — depois de seguir, se houve redirecionamento e o caminho não é **raiz de idioma** (`/`, `/pt-br/`, `/en`, `/br/en`), lê-se a raiz do destino, seguida de novo (a raiz de vagas da própria empresa continua); **a query sai inteira** do endereço lido e gravado (`semQuery`). O caminho do cadastro **sem** redirecionamento fica (é da empresa: `unitau.br/aerotau/`, `arauco.com/brasil` — 30 dos 452 sites da rede têm caminho; os de rastreio redirecionam). A volta pela raiz no `origin-error` 404/410 continua. CX-104/CX-113 | `043` **49** (o X4 da Fidelity: `go.fidelity.com/LIterms` → `/social-media/linkedin?ccsource=…` → lê `https://www.fidelity.com/`; Crown `/pt-br/?origem=x` fica `/pt-br/`; `/aerotau/` sem redirecionamento fica), 26 (query fora), 29; mutantes **pegos**. **Releitura:** a Fidelity foi relida na raiz |
| **M4** (o "não" da Pipefy; a contradição do prompt) | Prompt **`ob_cx_site_home_v2`** (`042d`): bom alvo **geral**; **sim** quando ao menos uma oferta encaixa e a página não mostra contraindicação **daquela** oferta (uma contraindicação tira só a oferta dela); **não** só por motivo **visto** (concorrente, contraindicação em **todas**, setor fora de **todas**, não é potencial cliente); falta de informação = **sim de confiança baixa** (`pouca_informacao`), nunca "não". E a regra no banco e na edge (M5): **"não" de quem é potencial cliente é incoerente**. A **rede de proteção do RF-14** sugerida pelo review (potencial cliente + "não" ⇒ aprofundar) **não** foi feita: era decisão da dona e não veio na lista da sessão principal — a incoerência agora descarta o bom alvo (sem lastro → 2ª chamada → sem decisão), em vez de gravar o "não" | `042` casos **39** (o "não" da Pipefy = `motivo_incoerente`), 31–41; `043` **57**. **Releitura (as metas pré-registradas):** Pipefy **`sim`** (`setor_da_oferta`, alta); concorrentes **2 de 2 `nao`** (Stefanini e NextAge, motivo `concorrente`); **nenhum "não" fora deles** (14 `sim`, 1 deles `pouca_informacao` — MadeiraMadeira) |
| **M5** (o motivo é texto livre) | O motivo vira **código de lista fechada**: `ob_cx_site_motivos_bom_alvo()` (7 códigos, os 3 de "sim" primeiro) e **`ob_cx_site_motivo_legivel()`** (a frase da planilha, no padrão de `ob_cx_motivo_legivel`). A decisão passa à **versão 2**; o validador v2 recusa motivo fora da lista (`motivo_invalido`) e **incoerente** com as evidências gravadas (`motivo_incoerente`: sim ⇔ código de sim; `pouca_informacao` só com confiança baixa; `concorrente` ⇔ concorrente = sim; `nao_e_potencial_cliente` só com potencial cliente = não; `setor_da_oferta`/`fora_dos_setores` só com setor conferido; "não" nunca de potencial cliente). O CHECK é o mesmo (`decisao_ok` chama o validador v2); a **versão 1** passa no CHECK **só** para as linhas de antes (o `UPDATE` do `ob_cx_site_reler` teria de revalidar o CHECK delas) e o **`apply` v4 não a grava** (`versao_1_so_registro`). Na edge: o esquema do jev tem o `enum` dos códigos; `montarDecisao` descarta o bom alvo fora da lista ou incoerente com os campos que **ficaram** (um campo descartado tira o chão do motivo) → sem lastro. Registrado na `06_task.md` que o motivo **não** entra no `ob_cx_pessoa` como fato. CX-101/CX-111 | `042` **01** (41 casos, 15 novos: X11, v1 aceita, v2 recusa motivo livre, cada regra de coerência, os válidos), **04** (a v1 recusada no `apply`), **19** (a lista, a tradução, o CHECK com motivo livre na v2); `043` **44** (paridade dos 41), **57**, **58** (a lista da edge = a da `042e`); mutantes "motivo livre aceito", "incoerente aceito", "espelho sem a coerência" **pegos** |
| **m1** (custo estimado, `IA_MIN_MS`, `max_tokens` × `IA_MS`) | `IA_MIN_MS` = `IA_MS` = **45 s** (a IA só começa com o timeout inteiro — o máximo medido na 3.5 foi 39 s); **`max_tokens` 5.000** (na geração mais lenta medida, ~122 tokens/s, cabe em ~41 s: a saída longa vira `saida_cortada` com o custo real, não aborto pago); **`IA_CUSTO_ESTIMADO_USD` 0,03** (o teto de uma chamada de 45 s; a maior chamada da releitura, cortada no teto, custou 0,0287); **`INICIO_MS` 45 s** (com a IA de 45 s, empresa começada depois disso não cabe). **`home.ia_max_usd` revisto e mantido em 0,03**: cobre uma chamada no teto; a 2ª chamada da mesma empresa passa da reserva e o evento marca `acima_da_reserva` (a Drogaria Araujo, na releitura: 0,0287 + 0,0242). CX-103/CX-107 | `043` **09** (`max_tokens` 5.000 e a coerência com o `IA_MS`), **36** (45 s), **37**, **58** (`IA_MIN_MS` = `IA_MS`, estimativa ≥ 0,03); mutantes "4.000" e "8.000 com 45 s" **pegos**. Releitura: 1 `saida_cortada` em 19 chamadas, recuperada pela 2ª |
| **m2** (o custo atribuído ao esquema sem medir) | `usage.prompt_tokens`, `completion_tokens` e `completion_tokens_details.reasoning_tokens` vão no custo de cada chamada (`p_custo.tokens_*` → **`ob_cx_site_calls.tokens_entrada/_saida/_raciocinio`**, CHECK só em chamada de IA). **Medido:** o raciocínio é **88% da saída** (mediana 3.090 de 3.511 tokens; o JSON da decisão tem ~400–700). **`reasoning: {effort: "low", exclude: true}`** foi testado em 2 chamadas (v4, Pipefy e Fidelity): o jev **aceitou** com `require_parameters` (o `reasoning` está nos `supported_parameters` dele) **mas não reduziu** (2.883 e 2.696 contra 2.288 e 2.871) — o roteador escolhe o esforço. Sem ganho, saiu (v5): só restringiria o roteamento. **Mediana nova: US$ 0,0177 por empresa** (16 empresas; o jev passou a rotear para `meta/muse-spark-1.2`), **acima da meta de US$ 0,01** — a Dívida do README foi reescrita com o número medido e a saída de verdade (um modelo fixo em `prompt_configs`, decisão de custo da dona). CX-112/CX-115 | `042` **05** (tokens gravados; leitura do crawl4ai sem tokens) e **17** (tokens no crawl4ai e negativos recusados; o CHECK isolado); `043` **09**; mutante "tokens fora do custo" **pego**; releitura: 19 chamadas com tokens |
| **m3** (a home pedida antes do robots) | O `robots.txt` de **cada origem** é conferido **antes de qualquer GET nela** (no `seguir`, salto a salto; um robots por origem, cacheado na empresa); o encurtador conhecido é seguido sem ele (não é a página); o salto que cai numa plataforma para ali, sem robots nem GET; o endereço final (sem query) passa de novo pelo robots já lido. **Achado da releitura (NextAge):** o robots dela proíbe `/*?utm_` e o cadastro traz o `utm` — com o robots antes do GET, o endereço **com** a query era proibido, mas a página que se lê vai **sem** ela; a v6 segue o endereço sem a query quando o robots proíbe só ela | `043` **30** (o X6: a página proibida não recebe GET — só `/robots.txt`), **50** (o robots de **outra** origem antes do GET nela), 27 (porto.vc e portoseguro, um robots cada), **59** (NextAge); mutantes "robots só no fim" e "a query proibida bloqueia a empresa" **pegos**. Releitura: NextAge `lido` na v6 |
| **m4** (o robots do provedor falha aberto) | **Achado da releitura (Sisprime):** o provedor devolveu o `robots.txt` dela (5 linhas) com as linhas **coladas** num parágrafo — o X7 do review era real. `robotsDoMarkdown` separa de novo cada diretiva conhecida precedida de espaço (o valor delas não tem espaço): "User-agent: \* Disallow: /" **proíbe**; e o texto **sem nenhuma diretiva legível** (página de erro) = **`robots_inalcancavel/robots_ilegivel`** (falha fechado). O número de regras vai no motivo do custo (`regras_<n>`), auditável depois | `043` **51** (o X7 proíbe; a Sisprime colada é lida com `regras_2`; texto sem diretiva = ilegível; vazio libera), 31 (`regras_1`); mutantes "ilegível libera" e "sem separar as coladas" **pegos**. Releitura: Sisprime `lido` (`regras_2`) na v6 |
| **m6** (SSRF cego nos saltos) | `hostValido` (TLD de letras ou IDN, nunca IP literal, `localhost`, `*.local`, `*.internal`, `intranet`, `lan`, `corp`, `home`, `arpa`, `test`, `invalid`) no cadastro **e em todo salto** — da página (`seguir`) e do `robots.txt` (`buscarRobots`, agora com redirecionamento **à mão**, até 5, como o RFC manda). Salto da página para endereço interno = `fora_do_ar/destino_interno` (sem chamada ao provedor); `robots.txt` redirecionado para endereço interno = `robots_inalcancavel/robots_destino_interno`. **DNS que resolve para IP interno** (rebinding) não é conferido: Dívida | `043` **52** (o X5: nenhuma requisição a `169.254.169.254` nem a `localhost`, nem ao provedor); mutantes dos dois saltos **pegos** |
| **m7** (exceção trava o worker) | Cada faixa tem `try/catch` (a exceção para só ela, `parou_por: erro_inesperado`, o log leva só o **nome** do erro) e o `poll` tem `try/finally`: o release e depois o kick **sempre** | `043` **53** (o X9: o `apply` lança — 200, release e kick uma vez cada, a sentinela da página fora do log); mutante "a exceção derruba o poll" **pego** |
| **m8** (evidência achada que não mostra o valor) | O barato foi feito: **trecho de juízo com 20+ caracteres** (potencial cliente, concorrente, regulado, bom alvo — no validador v2, `trecho_curto:<campo>`, e na edge) e o prompt v2 pede o trecho que **mostra** o valor (sem menu, rodapé, CNPJ, aviso legal, título de formulário, depoimento; países só onde a própria empresa atua). **O resto é limite conhecido:** a releitura ainda teve aviso regulatório como trecho do bom alvo (Fidelity) — Dívida no README, `06_task.md` (a nota e a mensagem usam só setor, vende e público) e `09_task.md`, hoje `13_task.md` (a taxa, lida texto a texto) | `042` **30** (`trecho_curto`); `043` **57**; mutante "8 caracteres bastam" **pego** |
| **m9** (a empresa que é a plataforma) | `ehAPropriaPlataforma`: o domínio da plataforma (ou `www.`) e a marca de 4+ caracteres no nome/slug da empresa = o site **dela**, lido; o cliente na plataforma (`jobs.solides.com/spacecom`, `empresa.gupy.io`) continua `so_vagas_de_terceiros` | `043` **54**; mutante **pego** |
| **m10** (números do relatório e do README) | Corrigidos: a Fidelity da 3.5 era a página de política de rede social (não `www.fidelity.com`); há um **4º** tipo de "site errado" (rastreio → página interna), corrigido pelo M3; a Pipefy não era acerto; uma chamada foi de 0,0071 a **0,0248** (Pipefy), por empresa até 0,0279 (Kev); o pior caso de tempo é **142 s** (o `apply` repetido em `db_indisponivel`) — `INTEGRACAO-site-3-0.md` (marcados *[review m10]*), CX-103, CX-109 | — |
| **m11** (`redirecionado` descartado) | Gravado: `p_resultado.redirecionado` → **`ob_cx_sites.redireciona_outro_dominio`** (domínio-base do cadastro ≠ o lido; o encurtador não conta como origem); registrado na `07_task.md` como a fonte da coluna | `042` **05**, **17**; `043` **55**, 27; mutante **pego**. Releitura: Faurecia, Porto e Stefanini verdadeiros; Fidelity falso |
| **m12** (`sem_lastro` repete a chamada idêntica) | A 2ª chamada leva a **nota** do que deu errado (só nomes de campo): "resposta cortada ou fora do esquema" ou "estes campos foram descartados … : bom_alvo" | `043` **11**, **12**; mutante **pego**. Releitura: a 2ª chamada da Drogaria Araujo (depois de `saida_cortada`) valeu |
| **m15** (o ritmo reserva a vez e dorme sem tempo) | A vez do provedor só é reservada se, **na hora dela**, couberem `CHAMADA_MIN_MS` e o que vem depois (a IA inteira, na home); senão `sem_tempo` **sem dormir e sem pagar**. O limite **entre execuções** ficou registrado (Dívida; `05_task.md`) | `043` **56** (4 faixas a 2/min: as vezes de 0, 30 e 60 s cabem, a de 90 s volta sem dormir nem pagar); mutante **pego** |
| **m14** (a `040` mudou sem registro) | Os dois diffs abaixo (2.0 → 3.0 e 3.0 → review). **Nenhuma asserção afrouxou:** a 3.0 trocou as decisões de fixture (que o CHECK novo recusaria) por `v_dv`, válida, e acrescentou o `cancel` às listas de RPC (6 → 7, 3 → 4); o review trocou `v_dv` para a versão 2 (motivo em código), as variantes por códigos válidos e acrescentou o `ob_cx_site_reler` (7 → 8, 4 → 5) e os 3 corpos novos | `040` 36/36 nas três revisões (`22fa735c…` → `1adb2a68…` → `1e12d174…`) |
| **m5** — não mudar (decisão) | `robots.txt` com 4xx (o 403 de WAF inclusive) = **pode ler**, pelo RFC 9309 e pela techspec aprovada. Registrado como decisão nas Dívidas do README, na CX-105 e na techspec | — |
| **m13** — não mudar (registro) | A sonda `ob-cx-probe-site` segue publicada e ativa: está nas **Dívidas** do README e no **`INDEX.md`** (linha própria na tabela de edges) como "a apagar pelo painel — gesto da dona" | — |

**A releitura (M3/M4, autorizada; rodada `6457647e`, 08:46–09:20 UTC):** o cache das 17 foi invalidado por
**`ob_cx_site_reler`** (simulado, depois gravado; o `UPDATE` direto não foi tentado) e os jobs `home` reabertos na mesma
rodada. **16 relidas com decisão versão 2**: Pipefy `sim`; Stefanini e NextAge `nao`/`concorrente`; 14 `sim`; Fidelity na
raiz. **A Lockton não foi relida:** o `robots.txt` da origem do cadastro (`http://www.lockton.com` → `https://www.lockton.com/robots.txt`)
não responde, nem do nosso lado nem pelo provedor — com o m3, a origem não recebe GET; o job foi fechado pelo `cancel` da
edge e o cache dela ficou **invalidado** (a única decisão versão 1 que sobra; Dívida). Custo da releitura **US$ 0,3638**
(acima dos ~US$ 0,21 previstos: o jev roteou para um modelo mais caro, e houve as chamadas extras de v4 e v6). A rodada
voltou a ficar inerte (zero job aberto, `has_work` falso, worker livre, nenhum presumido); **não foi abortada** (não tentei de
novo). Detalhes em [`INTEGRACAO-site-3-0.md`](INTEGRACAO-site-3-0.md) § "Releitura do review".

**O que ficou para a dona:** abortar a rodada `6457647e` (SQL pronto no `INTEGRACAO`); apagar a sonda `ob-cx-probe-site`
pelo painel; decidir custo × qualidade da IA (um modelo fixo no lugar do roteador) — e, se quiser, a rede de proteção do
RF-14 que o review sugeriu.

<details><summary>m14 — diff da <code>040</code>, 2.0 (<code>22fa735c…</code>, 87.100 bytes) → 3.0 (<code>1adb2a68…</code>, 88.921 bytes)</summary>

```diff
@@ -3 +3,2 @@
--- Suite da estrutura da leitura do site: 040 + 041 + o tratamento do review (041b/041c/041d) - o cache (validade
+-- Suite da estrutura da leitura do site: 040 + 041 + o tratamento do review (041b/041c/041d) + a 3.0 (042b/042c: o
+-- apply v3 com o validador da decisao e o RF-14, ob_cx_site_cancel, os validadores) - o cache (validade
@@ -19,0 +21,3 @@
+-- 3.0 (21/10): toda decisao gravada pela suite e v_dv - uma decisao VALIDA pelo validador da 042b (o CHECK
+-- ob_cx_sites_decisao_conteudo_check recusa as antigas {"bom_alvo": ...}); as variantes mudam so o motivo ou o valor do bom alvo.
+-- Os casos do validador, do RF-14 no apply e do cancel estao na suite 042.
@@ -24 +28,2 @@
-  -- corpos vivos = arquivos 041 (os que nao mudaram), 041b (situacoes) e 041d (o tratamento), e as v1 renomeadas
+  -- corpos vivos = arquivos 041 (os que nao mudaram), 041b (situacoes), 041d (o tratamento), 042b (apply v3, cancel e os
+  -- validadores da decisao) e as v1 renomeadas
@@ -26 +31,3 @@
-    'ob_cx_site_apply:863744df2612f93ce73663888823b53d', 'ob_cx_site_claim:312cbd676976c62c212113efc28a73c6',
+    'ob_cx_site_apply:689a27f100e2a5a11a2cb207858bfe30', 'ob_cx_site_cancel:eefdfe4267f99e3478cb97a6cd56ded0',
+    'ob_cx_site_claim:312cbd676976c62c212113efc28a73c6',
+    'ob_cx_site_decisao_erro:3369957b691f7710401e2bfae944c383', 'ob_cx_site_decisao_ok:b3ebf385be5d8dc4dcfb1053344c3357',
@@ -38,0 +46,2 @@
+  -- uma decisao VALIDA (a D0 da suite 042)
+  v_dv     jsonb := '{"versao":1,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico" …(linha longa: o literal v_dv inteiro)
@@ -238 +247 @@
-          '{"bom_alvo": "sim"}', '{"ofertas": []}', 'google/gemini-3.8-flash', 'anthropic/claude-sonnet-5.5',
+          v_dv, '{"ofertas": []}', 'google/gemini-3.8-flash', 'anthropic/claude-sonnet-5.5',
@@ -241 +250 @@
-          '{"bom_alvo": "sim"}', null, 'google/gemini-3.8-flash', null, now() - interval '91 days', null);
+          v_dv, null, 'google/gemini-3.8-flash', null, now() - interval '91 days', null);
@@ -340 +349 @@
-  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'fora_do_ar', '{"bom_alvo":"nao"}', null, null, 'm', null, null, null, false));
+  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'fora_do_ar', v_dv::text, null, null, 'm', null, null, null, false));
@@ -344 +353 @@
-  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), 'https://d/', 'lido', '{"a":1}', null, null, 'm', null, null, now(), false));
+  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), 'https://d/', 'lido', v_dv::text, null, null, 'm', null, null, now(), false));
@@ -416 +425 @@
-         case when x.l = 'v' then '{"a": 1}'::jsonb end, case when x.l = 'v' then 'm' end, now()
+         case when x.l = 'v' then v_dv end, case when x.l = 'v' then 'm' end, now()
@@ -616 +625 @@
-             'decisao', '{"setor": "seguros", "bom_alvo": {"valor": "sim", "confianca": "alta"}}'::jsonb,
+             'decisao', v_dv,
@@ -906 +915 @@
-                              'decisao', '{"bom_alvo": "sim"}'::jsonb, 'modelo', 'google/gemini-3.8-flash', 'aprofundar', true),
+                              'decisao', v_dv, 'modelo', 'google/gemini-3.8-flash', 'aprofundar', true),
@@ -949 +958,2 @@
-  values (pg_temp._t40_s('az'), 'lido', 'https://az.example.com/', '{"leitura": 1}', 'm', true, now() - interval '89 days');
+  values (pg_temp._t40_s('az'), 'lido', 'https://az.example.com/', jsonb_set(v_dv, '{bom_alvo,motivo}', '"leitura 1"'), 'm', true,
+          now() - interval '89 days');
@@ -963 +973 @@
-                              'decisao', '{"leitura": 2}'::jsonb, 'modelo', 'm'), '[]', false);
+                              'decisao', jsonb_set(v_dv, '{bom_alvo,motivo}', '"leitura 2"'), 'modelo', 'm'), '[]', false);
@@ -968 +978,2 @@
-     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('az') and decisao = '{"leitura": 2}'
+     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('az')
+                      and decisao = jsonb_set(v_dv, '{bom_alvo,motivo}', '"leitura 2"')
@@ -1028 +1039 @@
-                              'decisao', '{"bom_alvo": "nao"}'::jsonb, 'modelo', 'google/gemini-3.8-flash'),
+                              'decisao', jsonb_set(v_dv, '{bom_alvo,valor}', '"nao"'), 'modelo', 'google/gemini-3.8-flash'),
@@ -1124 +1135,2 @@
-                   'public.ob_cx_site_worker_release(uuid, text, boolean)'::regprocedure)
+                   'public.ob_cx_site_worker_release(uuid, text, boolean)'::regprocedure,
+                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure)
@@ -1128 +1140 @@
-  if v_n <> 6 then raise exception 'FALHOU % (RPCs: %)', v_caso, v_n; end if;
+  if v_n <> 7 then raise exception 'FALHOU % (RPCs: %)', v_caso, v_n; end if;
@@ -1134 +1146 @@
-                                'ob_cx_site_kick','ob_cx_site_worker_release')
+                                'ob_cx_site_kick','ob_cx_site_worker_release','ob_cx_site_cancel')
@@ -1140 +1152,2 @@
-                   'public.ob_cx_site_worker_release(uuid, text, boolean)'::regprocedure)
+                   'public.ob_cx_site_worker_release(uuid, text, boolean)'::regprocedure,
+                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure)
@@ -1142 +1155 @@
-  if v_n <> 3 then raise exception 'FALHOU % (dry_run: %)', v_caso, v_n; end if;
+  if v_n <> 4 then raise exception 'FALHOU % (dry_run: %)', v_caso, v_n; end if;
```

</details>

<details><summary>m14 — diff da <code>040</code>, 3.0 (<code>1adb2a68…</code>) → review (<code>1e12d174…</code>, 90.063 bytes). No literal <code>v_dv</code>, só mudam <code>versao</code> (1 → 2) e o motivo (o texto livre → <code>setor_da_oferta</code>)</summary>

```diff
@@ -4,3 +4,4 @@
--- apply v3 com o validador da decisao e o RF-14, ob_cx_site_cancel, os validadores) - o cache (validade
--- por situacao, aprofundar), a fila (lease, worker, presumidos), o custo, o bucket, ob_cx_site_plan / _claim /
--- _apply / _has_work / _kick / _worker_release e o ramo novo de ob_cx_cost_daily.
+-- apply v3 com o validador da decisao e o RF-14, ob_cx_site_cancel, os validadores) + o review da 3.0 (042e: o apply v4,
+-- o validador v2, ob_cx_site_reler e as funcoes do motivo) - o cache (validade por situacao, aprofundar), a fila (lease,
+-- worker, presumidos), o custo, o bucket, ob_cx_site_plan / _claim / _apply / _has_work / _kick / _worker_release /
+-- _reler e o ramo novo de ob_cx_cost_daily.
@@ -23 +24,5 @@
--- Os casos do validador, do RF-14 no apply e do cancel estao na suite 042.
+-- Review da 3.0 (21/10, 042e): v_dv e a VERSAO 2 (o motivo do bom alvo e um codigo da lista, coerente com os campos - o
+-- apply v4 so grava a 2); as variantes trocam um codigo por outro (leitura 1 = sinal_da_oferta) e o "nao" vem com o
+-- motivo e o potencial cliente que o sustentam; o caso 36 conta ob_cx_site_reler entre as RPCs. Diff desta revisao contra
+-- a da 3.0 no Tratamento do 03_task_review.md (m14).
+-- Os casos do validador, do RF-14 no apply, do cancel e do reler estao na suite 042.
@@ -28,2 +33,2 @@
-  -- corpos vivos = arquivos 041 (os que nao mudaram), 041b (situacoes), 041d (o tratamento), 042b (apply v3, cancel e os
-  -- validadores da decisao) e as v1 renomeadas
+  -- corpos vivos = arquivos 041 (os que nao mudaram), 041b (situacoes), 041d (o tratamento), 042b (cancel, decisao_ok),
+  -- 042e (apply v4, decisao_erro v2, reler, motivos) e as v1 renomeadas
@@ -31 +36 @@
-    'ob_cx_site_apply:689a27f100e2a5a11a2cb207858bfe30', 'ob_cx_site_cancel:eefdfe4267f99e3478cb97a6cd56ded0',
+    'ob_cx_site_apply:85756ed8f03b68e8d3d3eac98f100d39', 'ob_cx_site_cancel:eefdfe4267f99e3478cb97a6cd56ded0',
@@ -33 +38,3 @@
-    'ob_cx_site_decisao_erro:3369957b691f7710401e2bfae944c383', 'ob_cx_site_decisao_ok:b3ebf385be5d8dc4dcfb1053344c3357',
+    'ob_cx_site_decisao_erro:dd14ec872fc54d46e26c79b6c3eaea8b', 'ob_cx_site_decisao_ok:b3ebf385be5d8dc4dcfb1053344c3357',
+    'ob_cx_site_reler:86e68754481b4e21c2a0e4b2396e26d2', 'ob_cx_site_motivos_bom_alvo:99ec563c606459081d314cd26bd9b084',
+    'ob_cx_site_motivo_legivel:bbc320b655bc372bcb2fd8c35cc5ad14',
@@ -46,2 +53,2 @@
-  -- uma decisao VALIDA (a D0 da suite 042)
-  v_dv     jsonb := '{"versao":1,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico" …(linha longa: o literal v_dv inteiro)
+  -- uma decisao VALIDA (a D0 da suite 042): versao 2, motivo em codigo
+  v_dv     jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico" …(linha longa: o literal v_dv inteiro)
@@ -958 +965 @@
-  values (pg_temp._t40_s('az'), 'lido', 'https://az.example.com/', jsonb_set(v_dv, '{bom_alvo,motivo}', '"leitura 1"'), 'm', true,
+  values (pg_temp._t40_s('az'), 'lido', 'https://az.example.com/', jsonb_set(v_dv, '{bom_alvo,motivo}', '"sinal_da_oferta"'), 'm', true,
@@ -973 +980 @@
-                              'decisao', jsonb_set(v_dv, '{bom_alvo,motivo}', '"leitura 2"'), 'modelo', 'm'), '[]', false);
+                              'decisao', jsonb_set(v_dv, '{bom_alvo,motivo}', '"setor_da_oferta"'), 'modelo', 'm'), '[]', false);
@@ -979 +986 @@
-                      and decisao = jsonb_set(v_dv, '{bom_alvo,motivo}', '"leitura 2"')
+                      and decisao = jsonb_set(v_dv, '{bom_alvo,motivo}', '"setor_da_oferta"')
@@ -1039 +1046,3 @@
-                              'decisao', jsonb_set(v_dv, '{bom_alvo,valor}', '"nao"'), 'modelo', 'google/gemini-3.8-flash'),
+                              'decisao', jsonb_set(jsonb_set(jsonb_set(v_dv, '{bom_alvo,valor}', '"nao"'), '{bom_alvo,motivo}',
+                                                   '"fora_dos_setores"'), '{potencial_cliente,valor}', '"nao"'),
+                              'modelo', 'google/gemini-3.8-flash'),
@@ -1136 +1145,2 @@
-                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure)
+                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure,
+                   'public.ob_cx_site_reler(text[], uuid, text, boolean)'::regprocedure)
@@ -1140 +1150 @@
-  if v_n <> 7 then raise exception 'FALHOU % (RPCs: %)', v_caso, v_n; end if;
+  if v_n <> 8 then raise exception 'FALHOU % (RPCs: %)', v_caso, v_n; end if;
@@ -1146 +1156 @@
-                                'ob_cx_site_kick','ob_cx_site_worker_release','ob_cx_site_cancel')
+                                'ob_cx_site_kick','ob_cx_site_worker_release','ob_cx_site_cancel','ob_cx_site_reler')
@@ -1153 +1163,2 @@
-                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure)
+                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure,
+                   'public.ob_cx_site_reler(text[], uuid, text, boolean)'::regprocedure)
@@ -1155 +1166 @@
-  if v_n <> 4 then raise exception 'FALHOU % (dry_run: %)', v_caso, v_n; end if;
+  if v_n <> 5 then raise exception 'FALHOU % (dry_run: %)', v_caso, v_n; end if;
```

</details>
