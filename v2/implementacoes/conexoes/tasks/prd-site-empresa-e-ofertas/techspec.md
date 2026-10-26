# Especificação técnica

## Resumo executivo

A feature é **um módulo novo ao lado da etapa de leitura dos perfis**, não uma mudança nas edges que já servem a
análise. O catálogo `ob_offers_luby` ganha campos estruturados e trilha de mudanças, e o `offer_snapshot` passa a ter um
**formato 2** que a nota e a copy leem. A leitura do site vive numa **edge nova, `ob-cx-site`**, com fila própria por
empresa (`ob_cx_site_jobs`), cache por empresa válido por 90 dias (`ob_cx_sites`), Markdown num **bucket privado novo**
(`cx-sites`) e custo no mesmo teto da análise. Ela é autorizada pelo **mesmo evento** `enriquecimento_autorizado` da
etapa 5, e a triagem só roda quando os sites terminaram.

As três decisões que mais pesam: (1) **`ob-cx-enrich` e `ob-cx-ai` quase não mudam** — a primeira é toda Apify, e a
segunda tem ~97 KB, perto do teto de ~120 KB do deploy pelo MCP; o que é dado da empresa entra pelo SQL
(`ob_cx_pessoa`); (2) **decisão da home pelo `typesafe/jev-router` sem `data_collection:"deny"`** (decisão da dona,
20/10 — só esta chamada, que lê página pública de empresa), e **aprofundamento pelo `anthropic/claude-sonnet-5.5` com
`deny`**, como o resto da feature; (3) **`robots.txt` pelo RFC 9309**, inclusive "5xx ou falha de rede = não ler" depois
de uma segunda tentativa pela rede do provedor.

## Arquitetura do sistema

### Visão dos componentes

| Componente | Novo/modificado | Responsabilidade |
|---|---|---|
| `ob_offers_luby` + `ob_offers_luby_events` | **mod** + novo | campos estruturados (RF-01…03) e trilha de cada gravação |
| `ob_offers_luby_upsert` | **mod** (v2, assinatura nova) | valida o formato 2; recusa contraindicação escrita como ausência |
| `ob_cx_round_create` + CHECK do `offer_snapshot` | **mod** | congela o snapshot no formato 2; o CHECK aceita formato 1 (rodadas antigas) ou 2 |
| `ob_cx_sites` · `ob_cx_site_jobs` · `ob_cx_site_calls` | novo | cache da empresa · fila retomável · custo por chamada |
| `ob_cx_site_plan` · `_claim` · `_apply` · `_has_work` · `_kick` | novo | projeção, lease de lote, escritor único, despertar |
| `ob_cx_enrich_plan` · `ob_cx_enrich_has_work` | **mod** | o plano inclui a linha do site e o total; o "mesmo sim" (RF-07). *(5.0, `045`:)* também `ob_cx_enrich_reserve` (o saldo sem o preso do site; o "sim" com tudo reaproveitado grava a autorização) e duas funções novas — `ob_cx_site_homes_faltando` (a claim cria as homes) e `ob_cx_site_pendencia` (a espera da triagem e o `completo`); CX-127–CX-131 |
| `ob_cx_screen` / `ob_cx_screen_verdicts` | **mod** | motivo `empresa_concorrente`; `enriquecimento_incompleto` também espera os sites *(5.0, `047`; e a rede de proteção do RF-14 — `045b` + edge v10 — CX-132/CX-133)* |
| `ob_cx_pessoa` | **mod** | `empresa.site` vira o objeto da leitura (só campos com evidência) *(6.0, `049`: assinatura `(p_account, p_public_identifier, p_oferta jsonb default null)` — a oferta da rodada casa a versão no resumo; também `empresa.mercado`, que escolhe o porte; a v1 virou `ob_cx_pessoa_v1_obsoleta`; as duas claims passam a oferta; CX-146–CX-149. A decisão 16 — o `deep` de novo para a versão da oferta — em `049b`, CX-150)* |
| `ob_cx_review_row_values` | **mod** | 6 valores novos para a planilha 1 *(7.0, `053`–`053d`: chaves `setor_site`, `potencial_cliente`, `concorrente`, `bom_alvo`, `paises_site`, `ofertas_site` pelas funções puras `ob_cx_site_celulas` e `ob_cx_porte_planilha` — o Porte passa a levar o `porte_alcanca` do banco —, calculadas uma vez por empresa; vale nas duas revisões; CX-161–CX-166)* |
| `ob_cx_cost_daily` | **mod** | ramo `crawl4ai_*` e `openrouter_site_*` |
| prompts `ob_cx_site_home_v1`, `ob_cx_site_deep_v1`; `ob_cx_score_v1` reescrito; `ob_cx_copy_v1` ajustado | novo/mod | absorve a `038` (RF-18) *(6.0: nenhum `UPDATE` no texto medido — versões novas inseridas, `ob_cx_score_v2`…`v5`, `ob_cx_score_juiz_v2`, `ob_cx_copy_v2`, `ob_cx_copy_juiz_v2`, escolhidas pelo **ponteiro `ob_cx_prompts_vigentes()`**; vigente: nota v3 + juiz v2, copy v2 + juiz v2; CX-143–CX-145, CX-153)* |
| edge **`ob-cx-site`** | novo | lê o site e decide; ações `poll`, `cancel` |
| `ob-cx-ai` | **mod** (pequena) | `site` vira campo de evidência e entra no corpus da barreira *(6.0, v8: o lastro do site é o trecho — `paraLastro`, também no que a nota e os juízes veem —, o ponteiro dos prompts e o M2 da 1.0: da oferta, só `name` + `resolve` são lastro da copy; 101.712 bytes; CX-151/CX-152)* |
| `ob-cx-sheet` | **mod** | 6 títulos em `COLUNAS_REVISAO` (vão também para a revisão 2) *(7.0, v5: `COLUNAS_SITE` depois de Porte; na volta as seis são reconhecidas e **não vão ao banco**, e a resposta traz `colunas_so_leitura` — CX-163; v6, review: o Porte também — CX-167)* |
| bucket **`cx-sites`** | novo | Markdown por empresa, privado, sem policy (só `service_role`) |
| cron **`ob_cx_site_poll`** | novo | `35 * * * *` — *(5.0, `046`:)* chama `ob_cx_site_kick()` sem condição própria (o relógio da purga); desde 21/10 o `ob_tick_linkedin` ocupa os minutos ímpares e não há minuto livre — o 35 fica por não dividir API nem tabela com os ticks (CX-12 atualizado) |
| skill `campanha-conexoes` (plugin **0.7.1**) | **mod** | campos da oferta, linha do site, motivo novo, colunas novas |

**Fluxo.** `ob-cx-enrich start` grava `enriquecimento_autorizado` (como hoje). A cada empresa colhida com site e sem
leitura válida, `ob_cx_site_plan`/`_claim` a enxergam como trabalho; `ob-cx-site poll` pega um lote, resolve o endereço,
confere o `robots.txt`, lê a home (crawl4ai `/scrape`), decide (jev), e — se `bom_alvo = sim` ou `não` com confiança
baixa — aprofunda até 20 páginas (`/scrape/batch`) e resume (Sonnet). `ob_cx_site_apply` grava cache, custo e evento. A
triagem libera quando não há perfil, empresa **nem site** pendente.

## Design de implementação

### Principais interfaces

```sql
-- catálogo (p_dry_run continua o último parâmetro: suíte 035, casos 01/02)
ob_offers_luby_upsert(p_id text, p_name text, p_resolve text, p_setores text[], p_porte_minimo jsonb,
  p_cargos_decidem text[], p_cargos_influenciam text[], p_sinais jsonb, p_contraindicacoes text[],
  p_mercados text[], p_by text, p_dry_run boolean default true) returns jsonb  -- {acao, version, campos_mudados}
  -- implementado (039c): + version_anterior, formato_anterior (1 = convertida) e a oferta normalizada; p_by obrigatorio
  -- (entra em oferta_incompleta como "autor"); recusas setor_fora_da_lista, mercado_invalido, porte_invalido,
  -- sinal_invalido, contraindicacao_como_ausencia. ob_offers_luby_disable passou a exigir o autor (autor_obrigatorio);
  -- ob_cx_round_create recusa oferta no formato 1 (oferta_formato_antigo).
-- site
ob_cx_site_plan(p_round_id uuid)  returns jsonb   -- {a_ler, reuso, aprofundar_estimado, custo_pior_caso_usd, tempo_estimado_s}
ob_cx_site_claim(p_limit int, p_lease_s int) returns jsonb -- [{job_id, round_id, company_slug, etapa, url_cadastro, cadastro}]
ob_cx_site_apply(p_job_id uuid, p_resultado jsonb, p_custo jsonb) returns jsonb  -- escritor único, idempotente por job
ob_cx_site_has_work() returns boolean;   ob_cx_site_kick() returns jsonb  -- molde do ob_cx_enrich_poll_kick
  -- implementado (041 + o review, 041b/041c/041d; CX-87..CX-99 em ../../README.md):
  --   ob_cx_site_claim(p_worker_id uuid, p_limit int default 4, p_lease_s int default 420, p_rounds uuid[] default null,
  --     p_actor text default 'ob-cx-site', p_dry_run boolean default true)
  --     -- so entrega a quem tem o lease do worker (ob_cx_site_worker, um por vez); p_rounds null = todas as rodadas
  --     -> {dry_run, worker_ocupado, worker_livre, lease_ate, itens:[{job_id, claim_id, round_id, company_slug, etapa,
  --         tentativas, reserva_usd, url_cadastro, cadastro, site (so no deep: situacao, url_lida, lido_em, decisao,
  --         modelo_home)}], entregues, reaproveitados, sem_home, esgotados, mesma_empresa_em_voo, presumidos,
  --         aprofundamentos_criados, rodadas_sem_saldo}
  --   ob_cx_site_apply(p_job_id uuid, p_claim_id uuid, p_resultado jsonb, p_custo jsonb default '[]', p_actor text,
  --     p_dry_run boolean default true)  -- p_claim_id: separa a repeticao (replay) do lease perdido que pagou;
  --     p_resultado = {desfecho: concluido|retentar|configuracao|falhou, situacao, url_lida, decisao, modelo, resumo,
  --     storage_prefix, aprofundar, motivo, lido_em, redirecionado}; o deep concluido LEVA lido_em = o site.lido_em que a
  --     claim entregou (leitura trocada no voo = cancelado/leitura_trocada); p_custo = [{fonte, creditos | cost_usd + modelo,
  --     paginas, ok, motivo, status_http, duracao_ms, tokens_entrada, tokens_saida, tokens_raciocinio (so IA)}]
  --     (review da 3.0, 042e: so a decisao VERSAO 2 se grava - motivo do bom alvo em codigo)
  --   ob_cx_site_reler(p_company_slugs text[], p_round_id uuid default null, p_actor text, p_dry_run boolean default true)
  --     -- invalida a leitura (invalidado_em) e reabre o job home numa rodada ativa (review da 3.0)
  --   ob_cx_site_has_work(p_rounds uuid[] default null) -- a MESMA regra da claim (empresa ocupada so com lease valido)
  --   ob_cx_site_worker_release(p_worker_id uuid, p_actor text, p_dry_run boolean default true) -- fim do poll, antes
  --     do kick encadeado
  --   ob_cx_site_kick(p_secret_name text default 'LI_PUSH_SECRET'); precos/tetos/ritmo/lease em ob_cx_site_parametros();
  --   situacoes em ob_cx_site_situacoes()
```

```ts
// ob-cx-site — POST + x-li-secret (falha fechada), export handler(req, now) para o harness Node
{ action: "poll", limite?: number }   -> { processados, lidos, aprofundados, sem_site, bloqueados, reinvocar, custo }
{ action: "cancel", round_id }         -> { cancelados }
```

### Modelos de dados

**`ob_offers_luby`** — colunas novas: `setores text[]` (lista fechada em `ob_cx_setores()`, a mesma do esquema da
decisão), `porte_minimo jsonb` (funcionários **por mercado**, ex. `{"BR":200,"US":10}`; chave só de mercado da oferta, valor inteiro ≥ 0; mercado sem chave = sem mínimo — decisão da dona, 20/10), `cargos_decidem text[]`, `cargos_influenciam text[]`,
`sinais_v2 jsonb` (`[{texto, onde: perfil|empresa|site, peso: forte|medio}]`), `mercados text[]`. `para_quem` e
`sinais text[]` deixam de ser obrigatórios e ficam como histórico do formato 1. **`ob_offers_luby_events`**: `offer_id`,
`version`, `acao`, `campos_mudados`, `actor`, `created_at` — gravado pelo upsert e pelo disable. *(Implementado na 1.0 como `actor`/
`created_at`, não `by`/`at`: são palavras-chave do SQL, e é o mesmo par de nomes de `ob_cx_events`.)* A regra do RF-03 (contraindicação
escrita como ausência) é uma função imutável, `ob_offers_luby_ausencia(text[])`, usada pelo upsert **e** por um CHECK da tabela (só no
formato 2) — os validadores de porte e de sinais seguem o mesmo molde (`ob_offers_luby_porte_ok`, `ob_offers_luby_sinais_ok`). Contratos
`CX-81`–`CX-86` em `../../README.md`. *(Review da 1.0, `039d`:)* `mercados` vêm da lista fechada **`ob_cx_mercados()`** —
`{código ISO: [nomes do país]}`, com os nomes como aparecem em `ob_cx_companies.hq_location` e em português; **é por ela que a 6.0
traduz a sede em mercado** —; setores e mercados são gravados em ordem fixa (setores na ordem da lista, mercados alfabética), e o evento
ganhou `antes`/`depois` (jsonb) dos campos mudados, com a escrita na trilha só pelas RPCs.

**`offer_snapshot` formato 2** — `{formato:2, id, name, resolve, setores, porte_minimo, cargos_decidem,
cargos_influenciam, sinais[{texto,onde,peso}], contraindicacoes, mercados, version, congelada_em}`. O **mercado da empresa**, que escolhe o porte mínimo, é o país da
sede (`ob_cx_companies.hq_location`); sem sede, os `paises` da decisão do site; sem nenhum dos dois, vale o menor mínimo da
oferta (falta de dado não pesa contra). Quem aplica é a nota (6.0), pelo `ob_cx_pessoa`.

**`ob_cx_sites`** (cache global, por empresa) — `company_slug` PK→`ob_cx_companies` · `url_cadastro`, `url_lida`,
`situacao` (`lido|sem_site|so_vagas_de_terceiros|fora_do_ar|bloqueado|bloqueado_robots|robots_inalcancavel|sem_conteudo|so_login|nao_e_o_site`)
· `decisao jsonb` (os 11 campos do RF-09, com evidências conferidas) · `resumo jsonb` (por oferta + ganchos) ·
`storage_prefix` · `modelo_home`, `modelo_resumo` · `lido_em`, `aprofundado_em`, **`valido_ate`** (+90 dias).
*(Implementado na 2.0 com o review — CX-87, CX-96 e CX-99 em `../../README.md`:)* a lista fechada mora em
`ob_cx_site_situacoes()` e ganhou **`bloqueado`** (anti-robô/WAF, `403 blocked`; `bloqueado_robots` fica para o
`robots.txt`); `valido_ate` é **leitura + 7 dias** para falha passageira (`fora_do_ar`, `robots_inalcancavel`, `bloqueado`
e `lido` sem decisão = `decisao_indisponivel`) e **+ 90 dias** para o resto — decisão da sessão principal, 21/10; e
`aprofundar boolean` guarda o RF-14 decidido na home, para a rodada que reaproveitar a home ganhar o seu `deep`.
*(Review da 3.0, `042e` — CX-110…CX-115:)* `redireciona_outro_dominio` (o item 1 do RF-09: o endereço do cadastro levou a
outro domínio) e `invalidado_em` (`ob_cx_site_reler`: a validade gerada passa a ser esse instante, nada é apagado); a
`decisao` é a **versão 2** — o motivo do bom alvo é um código de `ob_cx_site_motivos_bom_alvo()`, com a tradução em
`ob_cx_site_motivo_legivel()` para a planilha.

**`ob_cx_site_jobs`** — `round_id`, `company_slug`, `etapa` (`home|deep`), `status`
(`pendente|em_voo|feito|falhou|cancelado`), `tentativas` (≤ 2 pagas), `lease_ate`, `motivo`. Unique
`(round_id, company_slug, etapa)`. *(Do review da 2.0:)* **`ob_cx_site_presumidos`** — a reserva de um claim cujo lease
venceu fica presa (presume-se que a edge gastou) até o `apply` atrasado daquele claim liquidar o custo real (CX-97);
**`ob_cx_site_worker`** — uma linha com o lease do worker: só quem o tem recebe lote (CX-98).

**`ob_cx_site_calls`** — `round_id`, `company_slug`, `fonte` (`crawl4ai_scrape|crawl4ai_batch|crawl4ai_robots|openrouter_site_home|openrouter_site_deep`),
`creditos`, `cost_usd` (crédito × US$ 0,001; IA pelo `usage.cost`), `modelo_usado`, `ok`, `motivo`. Soma em
`ob_cx_rounds.spent_usd` no `apply`. *(Review da 3.0:)* `tokens_entrada`, `tokens_saida`, `tokens_raciocinio` nas chamadas de IA.

### Endpoints da API

Só a edge nova, `https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-site`, `POST`, `verify_jwt=false`, header
`x-li-secret` (`LI_PUSH_SECRET`). Quem chama: o cron `ob_cx_site_poll` e o próprio fim de um `poll` com trabalho
sobrando (`ob_cx_site_kick` por `pg_net`), o que encadeia lotes sem esperar o cron.

## Pontos de integração

| Serviço | Uso | Erro |
|---|---|---|
| **crawl4ai Cloud** `POST /scrape` (`format:md`, `parse:{links:true}`) e `POST /scrape/batch` (≤ 20) | home e aprofundamento; custo pelo header `x-c4-cost`, saldo do mês por `x-c4-allowance-left`; ritmo e simultaneidade pela configuração do plano (gratuito: 10/min, 2) | `403 blocked/login-wall` → `bloqueado`/`so_login`; `502 no-answer` → `fora_do_ar`; `502 origin-error` → página ignorada (não cobrado); `503 busy`/`429` → transitório, devolve à fila; **`402 no_credit|plan_cap|spend_cap` → configuração, para tudo** (RF-24). *(Review da 3.0, M1: só **com o código do provedor** vira situação da empresa; `403` sem código → configuração — a conta ou um WAF na frente do provedor; `502` sem código → transitório)* |
| **`robots.txt`** do site | grupo `*`, RFC 9309 (curinga, `$`, regra mais longa, empate para `Allow`, ≤ 500 KiB, `Crawl-delay` respeitado no lote) | **4xx = pode ler** (o 403 de WAF inclusive — decisão mantida no review da 3.0, m5); **5xx/erro de rede → 2ª tentativa por `/scrape` do provedor**; falhou de novo → `robots_inalcancavel` (não lê). *(Review da 3.0:)* consultado **antes de qualquer GET** na origem (m3), redirecionamentos seguidos à mão com o host validado (m6), e o texto do provedor **falha fechado** quando vem sem diretiva legível — `robots_ilegivel` (m4) |
| **Resolução do endereço** | segue até 5 redirecionamentos; destino em domínio de plataforma (Linktree, rhgestor, inhire, gupy, lever, LinkedIn, Instagram, encurtadores) → `sem_site`; destino em página de vagas do **próprio** domínio → lê a raiz do domínio. *(Review da 3.0:)* **a home é a raiz** — redirecionamento que cai numa página interna lê a raiz do destino (salvo raiz de idioma, `/pt-br/`), sem query string (M3); empresa que **é** a plataforma (Gupy com `gupy.io`) tem o site lido (m9); nunca IP, `localhost` ou nome interno em salto nenhum (m6) | lista de plataformas versionada no código, com teste |
| **OpenRouter** — `typesafe/jev-router` | decisão da home, `json_schema strict`, **sem `data_collection:"deny"`** | registrar `modelo_usado` e os tokens; falha de **uma empresa** (JSON inválido, saída cortada, sem lastro) → uma nova tentativa **com a nota do que deu errado**, depois `decisao_indisponivel` (pessoa segue com o LinkedIn); falha de **configuração** — o roteador ou a conta, igual para todas as empresas: 401/402, 404/400 de parâmetros, política de dados ou modelo, 503 de roteamento — **para o `poll`** (disjuntor: nada mais é pago, o que não foi pago volta à fila, evento `site_configuracao`, a rodada para até o `site_retomado`) *(review da 3.0, M2 — 21/10; a decisão da dona sobre a falha de uma empresa não mudou)* |
| **OpenRouter** — `anthropic/claude-sonnet-5.5` | resumo profundo, `deny` + `require_parameters`, `reasoning:{effort:"low"}` | as armadilhas do Haiku/Sonnet 5.5 (sem `temperature`) |
| **Storage** `cx-sites` | `<company_slug>/<lido_em>/<n>.md`, substituído a cada releitura | purga no próprio `poll` (expirados) |
| *(4.0, implementado — CX-116…CX-122 em `../../README.md`)* | **o lote não tem `x-c4-cost`**: o custo vem em cada linha do NDJSON e na linha final `{"summary":{"cost"}}` (a doc do provedor; usado o resumo, ou a soma das linhas quando o lote é cortado no prazo); o `/scrape/batch` aceita `parse:{links:true}` (os níveis 2–3 pedem os links, o 4 não); **a chave do Storage troca `%` por `!`** (`ob_cx_site_chave`; o Storage não aceita `%`, e 21 das 482 empresas têm slug com `%`) — o `storage_prefix` gravado fica com o slug como é; **a purga** é `ob_cx_site_purga_lista()` (o banco lista, por pasta de empresa, o que não é da leitura atual e válida) + `remove` pela API, no fim do `poll`, com o lease do worker; **sem trabalho, o kick chama a edge só para purgar** (`{"action":"poll","purga":true}` — review da 4.0, M2, CX-125: o cron da 5.0 é o relógio da purga); `Crawl-delay` acima de 20 s = o `deep` não roda, sem custo (CX-123) | a home é lida **de novo** no `deep` (com os links: o job da home não os guarda — 0,25–0,5 crédito); `TEXTO_DEEP_MAX` 24 mil caracteres (a entrada é ~80% do custo do resumo, medido) |

Credencial: `CRAWL4AI_API_KEY` (Edge Function Secret, já criada) — registrar em `CREDENCIAIS.md` §3. **A chave
contrata plano e compra crédito**: hoje a conta é gratuita e sem cartão; quando ela passar ao plano pago, o teto mensal
(`spend_cap_mc`, hoje 0) é configurado antes.

## Abordagem de testes

### Testes unitários

- **SQL** (`0NN_*.test.sql`, padrão das suítes da feature: `raise exception` com o placar, `raise warning` com o
  `[ARQUIVO md5]`, conferido em `query_logs`): upsert v2 (campos obrigatórios, lista fechada de setores, porte por mercado com chave só de `mercados`, recusa de
  "sem/não tem/ausência de…" nas contraindicações, versão e evento); CHECK do snapshot nos dois formatos; claim/apply
  (lease, idempotência, ≤ 2 tentativas pagas, reserva × saldo); `has_work`; triagem (`empresa_concorrente` na
  prioridade, espera dos sites); `ob_cx_pessoa` só com campos de evidência conferida; colunas da planilha.
- **Node** (harness das 008/011/020: `globalThis.Deno`, `handler(req, now)`, `fetch` falso que **afirma o host** —
  `api.crawl4ai.com`, `openrouter.ai` e o host do site): `permitido` do `robots.txt` (os 12 casos da sonda + 5xx/rede),
  resolução de endereço, conferência de evidência **em todos os níveis** (o defeito da sonda no estágio D), RF-11 imposto
  pelo código (site ≠ `lido` nunca gera "não é bom alvo"), 402 para tudo, orçamento de tempo. **Mutantes** no padrão
  `OB_CX_SITE_SRC`.
- Ajustes nas suítes existentes: `035` (assinatura nova do upsert, o bloco §2 e o placeholder de setor), `036`
  (versão 0.7.1, novo bloco de linha de site sem número fixo, motivo novo na tabela §5), `020`/`027` (campo `site`),
  `021`/`028` (cabeçalho de 19 colunas).

### Testes de integração

Na conta da dona, rodada de teste nova sobre a rede já lida (perfis e empresas reaproveitados, custo zero), com
`limite`: leitura real de ~30 sites, `net._http_response` auditado só em **forma**, custo por fonte em
`ob_cx_cost_daily` × `x-c4-cost`, `cron.job_run_details` provando o minuto 35 e o encadeamento.

### Testes E2E

**Playwright não se aplica** (sem frontend). O E2E é uma rodada pela skill até a planilha 1, que mede as metas do PRD
e as metas pré-registradas da `038`: decisores no setor e porte da oferta com nota ≥ 70 em ≥ 70%; cargos sem decisão
abaixo de 50 em ≥ 90%; `nota_sem_lastro` ≤ 30%; comparação pessoa a pessoa com as notas da rodada `e57624d3`.

## Sequenciamento do desenvolvimento

### Ordem de construção

1. **Catálogo estruturado** (esquema, upsert v2, eventos, snapshot formato 2) e **as 3 ofertas** a partir da
   `proposta-catalogo-ofertas.md` revisada pela dona — o prompt da decisão e a nota dependem dos campos.
2. **Esquema do site, inerte** (tabelas, bucket, custo na view, plan/claim/apply/has_work/kick sem cron).
3. **`ob-cx-site` — decisão da home** (endereço, robots, `/scrape`, jev, evidência), com suítes e mutantes.
4. **Aprofundamento + Storage** (`/scrape/batch`, Sonnet, purga).
5. **Ligação à etapa 5 e à triagem** (plano somado, mesmo "sim", cron `:35`, encadeamento, `empresa_concorrente`).
6. **Nota e copy** (prompt da nota reescrito sobre o formato 2 + site; `ob_cx_pessoa`; `site` na barreira; ganchos na copy).
7. **Planilha** (6 colunas, nas duas revisões).
8. **Skill e plugin 0.7.1**, docs (`INDEX`, `README`, `CLAUDE.md`, `CREDENCIAIS.md`) e suítes `035`/`036`.
9. **Rodada de validação** (o E2E acima), **no plano gratuito**.

### Dependências técnicas

- **Plano gratuito do crawl4ai até a skill estar validada** (decisão da dona, 20/10): 1.000 créditos por mês, 10
  leituras por minuto, 2 simultâneas. O plano pago (e o teto mensal da conta, hoje 0) só entra depois da validação —
  **não é pré-requisito de nenhuma tarefa**. Ritmo e simultaneidade são configuração da edge
  (`CRAWL4AI_POR_MINUTO`, `CRAWL4AI_SIMULTANEAS`), não código.
- Orçamento de créditos da validação: ~225 nas homes de ~450 empresas (0,5 cada) + o aprofundamento dos bons alvos
  (3–6 cada) — cabe no mês, mas o `402` de crédito esgotado é tratado como configuração que **para e avisa** (RF-24).
- A revisão da dona sobre a proposta do catálogo antes de fechar a etapa 1.

## Monitoramento e observabilidade

Não há Prometheus nem Grafana neste projeto. Usa-se o que existe: `ob_cx_cost_daily` (ramos novos por fonte),
`ob_cx_round_status` (contadores do site: a ler, lidos, aprofundados, sem site, bloqueados), eventos em `ob_cx_events`
(`site_lido`, `site_sem_site`, `site_bloqueado`, `site_aprofundado`, `site_credito_esgotado`), e logs da edge **só com
contadores**, nunca texto de página (LGPD). Transitório (`429`, `503`, rede) e configuração (`402`, `secret_ausente`)
nomeados separadamente — a lição do poller IMAP. Alerta no Discord fica fora, como na feature original (recortar
`ob_engine_alerts`).

## Considerações técnicas

### Principais decisões

1. **Edge nova em vez de estender a `ob-cx-enrich`.** A Apify é run assíncrono com dataset; o crawl4ai é síncrono por
   página. Juntar os dois mudaria a função que já colheu 1.293 itens pagos. O que se reaproveita é o **padrão**
   (reserva, autorização, kick só com trabalho, barreira da triagem).
2. **Fila por empresa com lease**, não "um run" — a mesma empresa serve várias rodadas e o cache vale 90 dias.
3. **Dado do site entra pelo SQL** (`ob_cx_pessoa`), não por código novo na `ob-cx-ai` (97 KB). Mudança na edge
   restrita à barreira (`site` em `CAMPOS` e no corpus).
4. **jev sem `deny` só na home** (decisão da dona); **sem fallback**: se o jev falhar, a empresa fica sem decisão e a
   pessoa segue com o LinkedIn.
5. **Concorrente é só pela IA** (decisão da dona). A tabela `public.competitors` (564 domínios) **não** é usada.
6. **Encadeamento por `pg_net`** (o fim do `poll` chama o kick) em vez de `EdgeRuntime.waitUntil`: o projeto é **Pro**
   (parede de 400 s), mas a requisição continua caindo em **150 s** sem resposta, e não há precedente de `waitUntil` no
   repositório. Cada `poll` tem orçamento de ~100 s.
7. **A `038` não é aplicada**: o prompt da nota é escrito uma vez, sobre o formato 2.

### Riscos conhecidos

- **O jev troca de modelo** entre tarefas (Gemini na home, Muse Spark no resumo, medido) — registrar `modelo_usado`
  e reavaliar se a evidência cair.
- **Tempo:** ~15 s por empresa em série. No plano gratuito (2 simultâneas), ~450 empresas levam ~60 min; a meta de
  ≤ 30 min do PRD só é alcançável no plano pago. **Na validação, o tempo é medido e registrado como ressalva**, não como
  reprovação.
- **Cobertura menor pelo RFC:** `robots_inalcancavel` e `bloqueado_robots` tiram empresas da leitura — medido na
  validação.
- **LGPD:** dado público continua sob a LGPD (a primeira multa da ANPD foi raspagem para telemarketing). Markdown em
  bucket privado, só enquanto o resumo vale; nome de página de equipe nunca vira contato. Recomendado registrar o teste
  de legítimo interesse da prospecção pela rede.
- **Ritmo por site:** o lote do aprofundamento pode bater 20 páginas de um site pequeno ao mesmo tempo — `Crawl-delay`
  respeitado e lote menor quando existir.
- **O crawl4ai está em lançamento:** preço e créditos podem mudar; `/site` e `/scan` fechados.

### Conformidade com rules

`.claude/rules` não existe. Valem o `CLAUDE.md` da raiz (MCP só em `pbvjsixlqnuzcnqahbxu`, `dry_run` antes de mutar,
segredo fora de arquivo, nunca CSV inline) e o `conexoes/CLAUDE.md` (a fronteira: **ler o site nunca usa a sessão de
ninguém**). Desvio: o jev sem `deny`, decidido pela dona e restrito à home.

### Conformidade com skills

`motor-outbound-base` (contrato, como falar com o usuário), `campanha-conexoes` (a skill alterada), `supabase` e
`supabase-postgres-best-practices` (esquema, RLS, cron), `verification-before-completion`.

### Arquivos relevantes e dependentes

- `tasks/prd-site-empresa-e-ofertas/{prd.md, sonda.md, proposta-catalogo-ofertas.md}`
- `edge-functions/ob-cx-probe-site/index.ts` (funções reaproveitáveis: `robots`/`permitido`, `destino`, `llm`, `conferir`)
- `edge-functions/{ob-cx-enrich, ob-cx-ai, ob-cx-sheet}/index.ts`
- `004_ob_cx_schema.sql` (CHECK do snapshot), `005_ob_offers_luby_rounds.sql`, `010_ob_cx_enrich_cron.sql`,
  `012_ob_cx_enrich_review.sql`, `013/016_ob_cx_screen*.sql`, `018_ob_cx_score_review.sql` (`ob_cx_pessoa`),
  `023b_ob_cx_score_review_v4.sql` (planilha), `026_ob_cx_prompts_voz_copy.sql`, `038_ob_cx_prompt_score_sinal.sql`
- Suítes `020`, `021`, `027`, `028`, `035`, `036`
- `plugins/outbound-campaigns/skills/campanha-conexoes/{SKILL.md, references/*}`, `.claude-plugin/plugin.json`
- `CREDENCIAIS.md`, `v2/implementacoes/INDEX.md`, `conexoes/README.md`, `conexoes/CLAUDE.md`
