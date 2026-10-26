# Integração da 3.0 — `ob-cx-site` na rede da dona (21/10/2026, 07:03–07:21 UTC)

Registro da **3.3** (a premissa do jev), da **3.5** (a leitura real) e da **releitura do review** (no fim — o que o
review corrigiu nos números abaixo está marcado *[review m10]*). Tudo pela edge publicada (`ob-cx-site` **v2** na 3.5,
md5 `5402d762…` = arquivo), chamada por `net.http_post` com o `LI_PUSH_SECRET` lido do Vault dentro do SQL; as respostas
foram lidas em `net._http_response` **só em forma** (chaves, tipos, contadores) — nenhum texto de página passou pela
conversa. Os números saem de `ob_cx_site_calls`, `ob_cx_sites`, `ob_cx_cost_daily` e dos cabeçalhos `x-c4-balance` que a
edge devolve em `creditos_saldo`.

**Terreno:** rodada de teste **`6457647e-60f3-4bc9-97c5-44c08780db01`**, criada por `ob_cx_round_create` (simulada antes)
na conta `br` da Karime (`WFlzk3F2QFi2V9_nfDJyLA`), oferta **`agentes-de-ia` v1** (formato 2), teto US$ 3, **sem nenhum
item** (as pessoas não entram: só empresas). Fixture, como a sessão principal autorizou: fase `enriquecendo` + um evento
`enriquecimento_autorizado` + os jobs `home` das empresas inseridos à mão (a entrada automática na fila é da 5.0). Antes e
depois: `ob_cx_enrich_has_work()` falso e `ob_cx_enrich_candidates(rodada, 'company')` = 0 — a Apify nunca podia acordar.
Nenhum cron, nenhuma outra edge, nenhuma campanha tocada.

## 3.3 — jev-router com `json_schema strict` **e** `require_parameters` (premissa)

| | Resultado |
|---|---|
| Pedido | o de produção: `model: typesafe/jev-router`, `temperature: 0`, `max_tokens`, `response_format: json_schema` **strict** (o `DECISAO_SCHEMA`, fechado em todos os níveis), `provider: {require_parameters: true}`, **sem** `data_collection` |
| Resposta | **HTTP 200** nas duas chamadas; o roteador mandou para **`google/gemini-3.8-flash`** (o mesmo da sonda) |
| 1ª chamada (edge v1, `max_tokens` 4.000) | **JSON ilegível** — 32,7 s, US$ 0,0182 (pago); a edge fez a 2ª chamada, que valeu (16,4 s, US$ 0,0097) |
| Conclusão | **A combinação funciona** (nenhum 404 "No endpoints… parameters"). A 1ª saída ilegível levou a dois ajustes antes da leitura em lote (edge **v2**): `max_tokens` 4.000 → **8.000** (o raciocínio do modelo que o roteador escolhe conta no limite) e a resposta cortada pelo limite (`finish_reason = length`, mesmo com conteúdo pela metade) passou a ser nomeada **`saida_cortada`**, não `json_invalido`. Com a v2, **16** decisões e **0** ilegíveis (a 2ª chamada da Kev, ainda na v1, já tinha valido) |

## 3.5 — a leitura real

**21 empresas** da rede (as da sonda, as do "site errado", concorrentes e quatro com WAF que barra requisição simples):

| Situação | n | Empresas |
|---|---|---|
| `lido` **com decisão** | **17** | Kev Seguros, Sicoob Crediceripa, Sisprime, Itaú, Porto (`porto.vc/linkedin` → raiz de `www.portoseguro.com.br`), MadeiraMadeira (`/carreiras` → raiz), Lockton (→ `global.lockton.com`), CBRE, T-Mobile (sem esquema no cadastro), Pipefy, Stefanini, NextAge (utm tirado), Fidelity (`go.fidelity.com/LIterms` → **`www.fidelity.com/social-media/linkedin?ccsource=LinkedIn`** — a página de política de rede social, não a home *[review m10/M3: relida na raiz, abaixo]*), ExxonMobil (→ `corporate.exxonmobil.com`), Drogaria Araujo, Faurecia (→ **`www.forvia.com`**, outro domínio, julgado a mesma empresa), Electrolux |
| `sem_site` | 2 | Qualicorp (Linktree — nenhuma chamada), MBRF (`http://mbrf-global-foods-company`, host sem domínio — `url_invalida`, nenhuma chamada) |
| `so_vagas_de_terceiros` | 1 | Supermercados Estrela (`superestrela.rhgestor.com.br` — nenhuma chamada) |
| `bloqueado_robots` | 1 | Dentsu (`www.dentsu.com/robots.txt` proíbe tudo para `*`): **não lida, custo zero** |
| `bloqueado` (anti-robô, 403) | **0** | não aconteceu: as 7 empresas cujo `robots.txt` responde 403 a uma requisição simples (Itaú, T-Mobile, CBRE, Fidelity, ExxonMobil, Araujo, Faurecia) foram lidas pelo provedor. O caminho está provado na `043` (casos 13 e 18) |

**Os casos de borda pedidos:** "site errado" — **3 tipos** resolvidos como decidido (rastreio do próprio domínio que cai
em página de vagas → raiz e lido; Linktree → `sem_site`; vagas de terceiros → `so_vagas_de_terceiros`, sem ler) e **um 4º
que NÃO foi** — o rastreio que cai numa página interna que não é de vagas (Fidelity) foi lido como estava *[review m10/M3:
corrigido na edge v3, a home é a raiz]*; bloqueado — **pelo `robots.txt`** (o
anti-robô não ocorreu na amostra); concorrente — **2 de 2 marcados** (Stefanini e NextAge: `concorrente = sim`,
`potencial_cliente = nao`, `bom_alvo = nao`, **não** aprofundam), e a empresa de **produto** (Pipefy) **não** é concorrente
(`software_produto`, potencial cliente) — mas saiu `bom_alvo = nao` de confiança alta pela contraindicação de **uma** oferta e
pela ausência de sinal, o que não é acerto *[review m10/M4: o prompt contradizia a regra; relida com o prompt v2 →
`sim`]*.

**robots.txt pelo RFC na vida real:** a Sisprime (o caso de TLS da sonda) falhou na 1ª tentativa, do nosso lado, e foi
lida pela **2ª tentativa pelo provedor** (`crawl4ai_robots`, 0,5 crédito, `ok`); depois a home. Nenhuma empresa caiu em
`robots_inalcancavel`.

**A decisão, em forma:** 17/17 passaram no validador do banco (o CHECK `ob_cx_sites_decisao_conteudo_check` e o `apply`);
`decisao` de 1.147 a 1.501 bytes; `descartados` só na CBRE (`paises`: um país citado sem trecho na página foi
descartado, nunca afirmado); `ajustes` vazio (os dois concorrentes já vieram coerentes do modelo); aprofundar = **14** (os
17 menos os 2 concorrentes e a Pipefy) — os 14 `deep` fecharam `falhou/deep_so_na_tarefa_4_0` **sem custo** (a etapa é
da 4.0); o cache guarda `aprofundar` para a rodada que reaproveitar a home.

**Validade:** as 21 leituras valem **90 dias** (nenhuma falha passageira: nenhuma de 7).

### Custo

| Fonte | Chamadas | Créditos / US$ |
|---|---|---|
| `crawl4ai_scrape` | 17 (17 ok) | **8,25 créditos** (16 × 0,5 + T-Mobile 0,25 — página no arquivo do provedor, metade do preço) |
| `crawl4ai_robots` | 1 (ok) | 0,5 crédito |
| `openrouter_site_home` | 18 (17 ok; 1 ilegível, a da 3.3) | **US$ 0,2371** |
| **Total** | 36 | **8,75 créditos + US$ 0,2371 = US$ 0,2459** (= `spent_usd` = `ob_cx_cost_daily`) |

- **Por empresa lida:** crawl4ai ~0,5 crédito (US$ 0,0005); IA **mediana US$ 0,0125** (de 0,0071 a **0,0248** com uma
  chamada — a Pipefy; por empresa até 0,0279, a Kev com as duas da 3.3 *[review m10: o texto dizia 0,0201]*). **Acima da meta do PRD (≤ US$ 0,01 por home)** — a sonda mediu US$ 0,0067 com
  o esquema plano dela; o esquema da 3.0 pede **um trecho por campo** (o que torna a conferência campo a campo possível) e
  a saída cresce. Ressalva registrada nas Dívidas do README; é escolha de custo × evidência para a dona. *[review m2: a
  causa medida é o raciocínio do modelo — 88% dos tokens de saída —, não o esquema; ver a releitura.]*
- **Créditos × `x-c4-balance`:** o saldo foi de **968,75** (antes da 1ª leitura; 968,25 depois dela) a **961,00** = **7,75**
  debitados, contra **8,75** somados de `x-c4-cost`. Por poll: 0,5 = 0,5; A + encadeado 4,75 = 4,75; D 1,5 = 1,5; **C: 2,0
  somados × 1,0 debitado**. O registro fica **acima** do cobrado (o lado seguro: o teto nunca é subestimado); a diferença
  está nas Dívidas (conciliar o `x-c4-cost` com o saldo). *[Conciliado na releitura: somando as duas, 13,75 registrados =
  13,75 debitados — o cabeçalho do saldo chega atrasado.]*
- **Nenhum 402** (o plano gratuito tinha folga: sobram 961 créditos no mês).

### Tempo e ritmo (plano gratuito: 10/min, 2 simultâneas)

| Poll | Empresas | Duração | Encadeamento |
|---|---|---|---|
| 3.3 (`limite` 1) | 1 | 50,7 s (IA 32,7 + 16,4) | `kick` → poll encadeado fechou o `deep` em 0,4 s → `sem_trabalho` |
| **A** (disparado junto com **B**) | 9 | 94,0 s | `kick` **chamou** o próximo |
| **B** (o mesmo instante) | 0 | **0,3 s — `worker_ocupado: true`** | não solta nem encadeia |
| encadeado de A | 4 + 7 `deep` | 37,5 s | `sem_trabalho` |
| C | 4 + 4 `deep` | 55,2 s | `sem_trabalho` |
| D | 3 | 53,2 s | `sem_trabalho` |

- Leitura: mediana ~2 s (máx. 33,8 s, Electrolux pelo navegador); **decisão: mediana ~16 s** (máx. 39 s). Com 2 faixas,
  **~10 s por empresa** no lote A + encadeado (13 empresas em ~131 s).
- **Nenhum poll passou de 94 s** (orçamento: nenhuma empresa começa depois de 60 s, nenhuma chamada passa de 110 s; a
  requisição cai em 150 s).

### Um worker por vez e `SKIP LOCKED` com duas sessões

- **Dois `poll` no mesmo instante** (07:11:28, a mesma transação de `net.http_post`): **A** tomou o lease do worker e leu
  9 empresas; **B** recebeu lote vazio com `worker_ocupado: true` em 322 ms e terminou **sem soltar o lease alheio e sem
  chamar o kick**. O kick de A encadeou o próximo poll só depois de A soltar o lease.
- **Duas sessões no mesmo worker:** dentro de A, as **2 faixas** chamaram `ob_cx_site_claim` em paralelo (duas conexões do
  PostgREST, o mesmo `worker_id`): **nenhuma empresa foi entregue duas vezes** — cada uma das 21 tem um claim e uma
  sequência de chamadas, e nenhum presumido nasceu (0 em `ob_cx_site_presumidos`). O `FOR UPDATE … SKIP LOCKED` com um
  `apply` segurando a linha não tem como ser forçado de fora; a garantia é a do corpo (suíte `040`, caso 36).

### `cancel` pela edge

Um job `deep` pendente foi posto na rodada e cancelado pela edge: `{"action":"cancel"}` **simulou** (`dry_run: true`,
`cancelados: 1`, o job seguiu `pendente`) e `{"action":"cancel","dry_run":false}` **gravou** (`cancelado/rodada_cancelada`,
um evento `site_cancelado` só com contadores, `rodada_ativa: true` — o cancelamento fecha a fila, não para a rodada).

### LGPD, em forma

As 9 respostas da edge em `net._http_response` têm só chaves de contador (`processados`, `lidos`, `sem_site`,
`bloqueados`, `fora_do_ar`, `concorrentes`, `aprofundar`, `custo{creditos,usd}`, `creditos_saldo`, `kick`, `ms`…) — de
~180 a 444 bytes cada (7 polls e 2 cancels). Os eventos `site_*` levam job, empresa, etapa, desfecho, situação, motivo e contadores. A decisão
gravada leva trechos curtos (8–300 caracteres, conferidos na página) e o motivo do modelo (até 300) — o validador do banco
recusa qualquer outra chave. *[Depois do review, o motivo é um código da lista fechada (versão 2 da decisão) — nenhum texto
livre do modelo fica gravado.]*

## O que ficou

- **O cache `ob_cx_sites` (21 linhas) fica** — é o real, válido 90 dias (a sessão principal autorizou).
- ✅ **Encerrada em 21/10, a pedido da dona** (evento `rodada_abortada`, ator `karime (pedido na conversa, 21/10)`). Histórico — **a rodada `6457647e` NÃO tinha sido abortada:** o `UPDATE` da fase (o mesmo padrão da 1.0) voltou **`declined`** duas vezes
  pela camada de permissão do `execute_sql`. O review a **reusou** para a releitura (abaixo) e ela voltou a ficar **inerte**:
  zero item, zero job aberto, `ob_cx_site_has_work()` e `ob_cx_enrich_has_work()` falsos, o lease do worker livre, nenhum
  presumido aberto, nenhum cron do site; gasto da rodada US$ 0,6097 de US$ 3. Para abortar (gesto da dona, no SQL Editor):

```sql
update public.ob_cx_rounds
   set phase = 'abortada',
       aborted_reason = 'rodada de teste da tarefa 3.0 de prd-site-empresa-e-ofertas: integracao da ob-cx-site (21 empresas da rede, jobs do site inseridos a mao; sem itens), abortada ao fim'
 where id = '6457647e-60f3-4bc9-97c5-44c08780db01' and phase = 'enriquecendo';
insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
values ('6457647e-60f3-4bc9-97c5-44c08780db01', 'abortada', 'rodada_abortada', 'karime (SQL Editor)',
        '{"itens": 0, "motivo": "rodada de teste da integracao da 3.0 (leitura do site); o cache ob_cx_sites fica"}');
```

## Releitura do review (21/10/2026, 08:46–09:20 UTC)

O review pediu reler as 17 decididas com o prompt e a edge corrigidos (M3, M4, M5; ~US$ 0,21 autorizados). O cache foi
invalidado por **`ob_cx_site_reler`** (a RPC nova da `042e`: simulada antes, depois gravada — o `UPDATE` direto seria recusado
pelo conector), que reabriu os jobs `home` das 17 na mesma rodada `6457647e`; a edge leu pelo `poll` (`net.http_post` com o
`LI_PUSH_SECRET` do Vault), respostas lidas só em forma. Edge publicada = arquivo em cada passo (`get_edge_function`, md5):
**v3** `e48d9e0d…` (Pipefy e Fidelity), **v4** `82c9e1e6…` (as duas de novo, com `reasoning: low`), **v5** `4c3a2226…`
(as outras 15) e **v6** `24e24814…` (NextAge e Sisprime de novo, depois de dois achados da própria releitura).

### As metas pré-registradas (review M4)

| Meta | Resultado |
|---|---|
| Pipefy `sim` | ✅ **`sim`**, motivo `setor_da_oferta`, confiança alta (`software_produto`, potencial cliente) — era `nao` de confiança alta |
| 2 de 2 concorrentes `nao` | ✅ Stefanini e NextAge: `bom_alvo = nao`, motivo **`concorrente`**, `potencial_cliente = nao`, não aprofundam |
| Nenhum `nao` com motivo de ausência | ✅ os únicos `nao` são os 2 concorrentes; 14 `sim` — 13 `setor_da_oferta`, 1 **`pouca_informacao`** de confiança baixa (MadeiraMadeira, que aprofunda) |

**Fidelity (M3):** lida na **raiz**, `https://www.fidelity.com/` (`redirecionado` falso — `go.fidelity.com` e `www.fidelity.com`
são o mesmo domínio), `servicos_financeiros`, `sim`. O trecho do bom alvo ainda é um aviso regulatório ("Review Fidelity
Brokerage Services with FINRA's BrokerCheck") — o limite do m8, registrado nas Dívidas.

**`redirecionado` (m11):** verdadeiro na Faurecia (→ `forvia.com/fr`), no Porto (`porto.vc` → `portoseguro.com.br`) e na
Stefanini (`stefanini.com.br` → `stefanini.com`); falso nas outras 13.

### Dois achados da releitura, corrigidos na v6

- **NextAge** saiu `bloqueado_robots` na v5: o `robots.txt` dela tem `Disallow: /*?utm_`, e o endereço do cadastro traz o
  `utm`. Com o robots consultado **antes** do GET (m3), o endereço **com** a query foi proibido — mas a página que se lê vai
  **sem** query (M3). A v6 segue o endereço sem a query quando o robots proíbe só ela; relida, **`lido`**, concorrente.
- **Sisprime** saiu `robots_inalcancavel/robots_ilegivel` na v5: o `robots.txt` dela (5 linhas, conferido de fora: `User-agent: *`,
  `Disallow: /wp-admin/`, `Allow: /wp-admin/admin-ajax.php`, `Sitemap`) chegou do provedor com as linhas **coladas** num
  parágrafo — exatamente o X7 do review, que na v2 liberava tudo e na v5 passou a falhar fechado. A v6 separa de novo cada
  diretiva conhecida (o valor delas não tem espaço): `regras_2`, **`lido`**. "User-agent: \* Disallow: /" colado agora
  **proíbe**.

### Lockton — não relida

`http://www.lockton.com` só redireciona para `https://global.lockton.com/`, mas o `robots.txt` **dele** redireciona para
`https://www.lockton.com/robots.txt`, que não responde (conferido de fora: 15 s de silêncio). Com o robots antes do GET (m3),
essa origem não pode receber GET; o provedor também ficou em silêncio (2 tentativas, sem custo) e o job foi fechado pelo
**`cancel`** da edge (simulado, depois gravado: 1 pendente, presumido 0). O cache dela ficou **invalidado** — a única decisão
versão 1 que sobra (motivo livre), vencida. Registrado nas Dívidas do README.

### Custo e tokens (m1, m2)

| | 3.5 (edge v2, prompt v1) | Releitura (v3–v6, prompt v2) |
|---|---|---|
| Modelo escolhido pelo jev | `google/gemini-3.8-flash` (18) | **`meta/muse-spark-1.2`** (19) |
| IA por chamada | mediana US$ 0,0121 (0,0070–0,0248) | mediana **US$ 0,0177** (0,0139–0,0287) |
| IA por empresa | mediana US$ 0,0125 | mediana **US$ 0,0177** (16 empresas; máx. 0,0529, a Drogaria Araujo com 2 chamadas) |
| Tokens (mediana) | não gravados | entrada 3.702 · saída 3.511 · **raciocínio 3.090 (88% da saída)** |
| Duração da IA | mediana 16,7 s (máx. 39,0 s) | mediana 10,5 s (máx. 21,4 s) |

- **`reasoning: {effort: "low", exclude: true}`** (v4): o jev **aceitou** com `require_parameters` (HTTP 200), mas o raciocínio
  **não caiu** — Pipefy 2.288 → 2.883, Fidelity 2.871 → 2.696 tokens. Sem ganho, o parâmetro só restringiria o roteamento:
  saiu na v5. O custo acima da meta de US$ 0,01 é do raciocínio do modelo que o roteador escolhe — decisão de custo ×
  qualidade da dona (Dívidas).
- **`max_tokens` 5.000** (v5): **uma** `saida_cortada` em 19 chamadas (Drogaria Araujo: 4.998 tokens de raciocínio no teto); a
  2ª chamada, com a nota do que deu errado, valeu (4.084). O corte agora cabe no `IA_MS` de 45 s mesmo na geração mais lenta
  medida (~122 tokens/s): vira `saida_cortada` com o custo real, não aborto pago.
- **Total da releitura:** US$ **0,3638** (IA 0,3578 em 19 chamadas; 5 créditos em 22 leituras — 0,25 por leitura, o provedor
  serviu do arquivo).
- **Créditos × saldo:** a 3.5 e a releitura somam **13,75** créditos registrados = **13,75** debitados (`x-c4-balance` de 968,75
  para 955,00). A diferença por poll da 3.5 era o cabeçalho do saldo chegando atrasado.

### Nada vivo mudou

Antes e depois do tratamento (08:49 e de novo no fim): as **480** funções fora do prefixo `ob_cx_site_` com o mesmo md5
(`c1e810f3…`), os **50** crons (`be441771…`) e os **108** prompts antigos (`711930fd…`). O prefixo do site foi de 23 para **26**
funções (`ob_cx_site_reler`, `_motivos_bom_alvo`, `_motivo_legivel`).
