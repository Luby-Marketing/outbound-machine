# Sonda da premissa (RF-25/26) — leitura do site com crawl4ai Cloud + decisão no OpenRouter

> Plano e metas escritos **antes** de rodar (20/10/2026). Os resultados vão abaixo, com a consulta de cada número.
> Ferramenta: edge temporária `ob-cx-probe-site` (fonte em `../../edge-functions/ob-cx-probe-site/index.ts`), `verify_jwt=false`,
> fechada em `x-li-secret`; segredos `CRAWL4AI_API_KEY` e `OPENROUTER_API_KEY` dos Edge Function Secrets. **O texto das páginas
> não volta para a conversa**: a edge devolve métricas, decisões e trechos curtos de evidência. Apagar a edge pelo painel depois.

## Estágios

| Estágio | O que | Custo esperado |
|---|---|---|
| A — fumaça | chave e saldo; `/scrape` da home da Luby (forma da resposta, links, custo); `/site` aberto ou `not_available` | < 5 créditos |
| B — decisão | 20 homes da rede da dona, decididas pelo **`typesafe/jev-router`** e pelo **`anthropic/claude-haiku-5.5`** com os mesmos 11 campos | ~10–40 créditos + < US$ 0,30 de IA |
| C — aprofundamento | 3–4 bons alvos, até 20 páginas cada, resumo por oferta pelo jev-router e por um modelo fixo (`anthropic/claude-sonnet-5.5`) | ~40–160 créditos + < US$ 0,50 |
| D — Luby | páginas de oferta do site da Luby → proposta dos campos estruturados das 3 ofertas (RF-04), para a dona revisar | ~10–20 créditos + < US$ 0,20 |

## A amostra (estágio B) — 20 empresas com site no cadastro

| Grupo | Empresas (`company_slug`) |
|---|---|
| Alvo (setor da oferta) | `sisprimedobrasil`, `azos-seguros`, `kev-seguros`, `sicoob-crediceripa-cooperativa-de-cr%c3%a9dito`, `mercado-bitcoin`, `pagbank`, `equifax` (EN), `lockton-companies` (EN), `volkswagen-do-brasil`, `crownlifttrucks-brasil`, `prefeituradejoinvilleoficial` |
| Concorrente | `brq`, `stefanini-brasil`, `velozient` (EN), `vincit-plc` (EN) |
| Produto de software (não concorrente) | `softplan`, `pipefy`, `metrichealth` (EN) |
| "Site" que não é o site | `supermercados-estrela` (página de vagas), `porto` (link de rastreio do LinkedIn) |

Achado ao montar a amostra: o campo `website` do cadastro traz **links do Linktree, de rastreio do LinkedIn, encurtadores e
páginas de vagas** (ex.: `linktr.ee/…`, `porto.vc/linkedin`, `go.fidelity.com/LIterms`, `5tran.co/…`, `inhire.com.br/carreiras/…`).

## Metas pré-registradas

| # | Meta | Passa se |
|---|---|---|
| S1 | Leitura da home | ≥ 17 de 20 (85%) lidas com conteúdo útil, **contando** os redirecionamentos resolvidos |
| S2 | Custo de leitura | mediana ≤ 2 créditos por home; nenhuma > 10 |
| S3 | Concorrente | os 4 concorrentes marcados `concorrente = sim` e os 3 de produto `não`, **pelos dois modelos** |
| S4 | Alvo | ≥ 8 dos 11 de setor-alvo com `potencial_cliente = sim` |
| S5 | Evidência | 100% dos campos afirmados com trecho que **existe** na página (conferido por busca do trecho no Markdown, dentro da edge) |
| S6 | Modelos | jev-router e Haiku concordam em `concorrente` e `potencial_cliente` em ≥ 90%; o custo e o modelo de fato usado pelo jev-router ficam registrados |
| S7 | "Site errado" | os 2 casos saem como `redireciona_outro_dominio`/`sem_conteudo`, **nunca** como "não é bom alvo" |
| S8 | Aprofundamento | resumo com ≥ 2 ganchos com URL por empresa; custo ≤ 25 créditos por empresa |
| S9 | Luby | proposta das 3 ofertas com evidência por campo e o que o site não diz marcado "a preencher" |

## Resultados (20/10/2026)

Gasto total da sonda: **31,25 créditos** do crawl4ai (sobram 968,75 dos 1.000 grátis) e **~US$ 0,48** de IA no
OpenRouter. Respostas brutas no scratchpad da sessão (`sonda/B_*.json`, `C_*.json`, `D_luby.json`), sem texto de página.

### Estágio A — fumaça

| O que | Medido |
|---|---|
| Chave e conta | ok; plano gratuito (`tier: community`), 1.000 créditos, **`spend_cap_mc = 0` (teto mensal NÃO configurado)**, sem cartão |
| `/scrape` da home da Luby | HTTP 200, **0,5 crédito**, 2,0 s, `engine: fetch`, 18.238 caracteres de Markdown |
| Links | `parse.links` = `{internal: [{href, text, title, base_domain}], external: [...]}` — 55 internos |
| Leitura em profundidade (`/site`) | **HTTP 404 `not_available` "Coming soon"** — os níveis do site ficam com a gente (links da home → leitura em lote) |
| Erro do provedor | página 404 do site volta `origin-error:404` **sem cobrança** |

### Estágio B — decisão das 20 homes (jev-router × Haiku)

⚠️ **Defeito da própria sonda, achado e corrigido:** o filtro de `robots.txt` da v1 cortava o curinga e uma regra como
`Disallow: /*?utm_*` virava `/`, bloqueando o site inteiro — Pipefy, Vincit e VW saíram "bloqueados" sem estar. A v2 trata
curinga, `$`, a regra mais longa e `Allow` (12/12 casos testados sobre o texto do arquivo publicado); as 3 foram lidas de novo.

| Meta | Resultado | Passou? |
|---|---|---|
| S1 leitura | **20/20** lidas; 18 eram o site da empresa e **2 o "site errado"** (vagas da Porto, portal de RH do Supermercado Estrela) | ✅ |
| S2 custo de leitura | **0,5 crédito em todas** (mediana 0,5, máx. 0,5); ~2 s cada | ✅ |
| S3 concorrente | **4/4** concorrentes `sim` e **3/3** empresas de produto `não`, **nos dois modelos** | ✅ |
| S4 alvo | jev **11/11** com potencial cliente; Haiku **9/11** (errou a Crown e a Prefeitura de Joinville) | ✅ |
| S5 evidência | jev **77/77** trechos achados na página; Haiku **107/116** (os 9 que faltam são países/setor deduzidos) | jev ✅ · Haiku ❌ |
| S6 acordo | concorrente 20/20; **potencial cliente 17/20 (85%)**; bom alvo 18/20 | ❌ (meta 90%) |
| S7 "site errado" | jev marcou os 2 como `nao_e_o_site_da_empresa`; Haiku só 1. Mas o jev deu **bom alvo = sim** à Porto pelo cadastro, e o Haiku **não** — a regra "site errado nunca é 'não'" tem de ser **imposta pelo código**, não pelo modelo | parcial |

- **O jev-router mandou as 20 decisões para o mesmo modelo: `google/gemini-3.8-flash`**, cobrando **0,91×** o preço de tabela
  dele (sem margem). Custo mediano **US$ 0,0067 por empresa** (2.038 tokens de entrada, 1.220 de saída), 11 s; o Haiku,
  **US$ 0,0012**, 9 s.
- **Qualidade lida texto a texto:** o jev acerta mais (recall de alvo 11/11, evidência 100%), mas **deduz além da página**
  nos motivos ("demandando sustentação e tecnologia contínua", "ideal para soluções de TI"). O Haiku é mais contido, a
  ponto de errar alvo (governo, indústria) e de "citar" países que a página não diz.

### Estágio C — aprofundamento (3 bons alvos, jev-router × Sonnet 5.5)

| | Kev Seguros | Sicoob Crediceripa | Softplan |
|---|---|---|---|
| Páginas | 7/8 (1 × 404, não cobrado) | 9/9 | 7/7 |
| Créditos | 4,25 | 5,75 | 3,25 |
| Tempo total | 18 s | 61 s | 18 s |
| jev (foi para **`meta/muse-spark-1.2`**) | US$ 0,022 · evid. 10/10 | US$ 0,030 · evid. 12/13 | US$ 0,028 · evid. 14/14 |
| Sonnet 5.5 | US$ 0,035 · evid. 7/8 | US$ 0,035 · evid. 7/8 | US$ 0,042 · evid. 10/10 |

- **S8:** ≤ 25 créditos ✅ (3–6); ≥ 2 ganchos com URL ✅ — mas **3 ganchos do jev vieram sem URL** (Sicoob).
- **O roteador trocou de modelo entre tarefas** (Gemini na home, Muse Spark no resumo): comportamento não estável.
- **Sonnet foi mais fiel:** na Sicoob, "a tecnologia é definida pelo Centro Cooperativo Sicoob, o que limita a autonomia
  local" → staff augmentation **baixa**; o jev deu **alta** nas três ofertas da Sicoob e chamou a Softplan (empresa de
  **produto**) de "software house".
- Custo do aprofundamento com Sonnet: **~US$ 0,04–0,05 por empresa** (IA + créditos) — no limite da meta de US$ 0,05.

### Estágio D — o site da Luby para o catálogo (Sonnet 5.5)

12/12 páginas, 7 créditos, US$ 0,10. Proposta das 3 ofertas com `o_que_resolve`, setores e 4 sinais cada; **cargos,
porte mínimo, mercados e contraindicações vieram em "a preencher"** — o site não os diz (S9 ✅ nessa parte). ⚠️ A
conferência de evidência da sonda **não viu** as evidências desta proposta (ficam dentro de cada oferta; a função só olhava
o nível de cima). Conferido à mão contra o HTML público: **13/18** trechos achados; os 5 restantes são texto em formato
Markdown (links e menus colados), não invenção. Na construção, a conferência roda contra o Markdown e entra em cada nível.

### Achados para a especificação técnica

1. **O "site" do cadastro não é confiável em 5%:** das **452** empresas com site (de **482** na rede), **24** apontam para
   página de vagas (12), rastreio do LinkedIn (4), Linktree (4), encurtador (3) ou rede social (1). Seguir o
   redirecionamento resolve parte (Lockton, Crown, Stefanini); o resto precisa cair na raiz do domínio ou numa busca pelo
   nome da empresa (`/search` do provedor).
2. **`robots.txt` exige um filtro correto** (curinga, `$`, regra mais longa, `Allow`), e falha de rede ao ler o
   `robots.txt` (Sisprime: erro de TLS do nosso lado, a página abriu pelo provedor) precisa de regra própria.
3. **Tempo:** ~15 s por empresa em série. No plano grátis (10 por minuto, 2 simultâneas) ~450 empresas levam ~60 min; no
   Starter (120 por minuto, 10 simultâneas), ~10–15 min — **a meta de ≤ 30 min exige o plano pago**, e o teto mensal tem de
   ser configurado antes.
4. **Recomendação de modelos:** decisão da home pelo **jev-router** (= Gemini 3.8 Flash, US$ 0,007/empresa, evidência 100%),
   com o código impondo o RF-11 (site errado nunca vira "não") e o motivo limitado ao que a página diz; resumo profundo pelo
   **Sonnet 5.5** (mais fiel, ganchos sempre com URL). S6 (85%) fica como ressalva: as 3 divergências foram o jev mais
   permissivo (indústria, governo, site de vagas).
