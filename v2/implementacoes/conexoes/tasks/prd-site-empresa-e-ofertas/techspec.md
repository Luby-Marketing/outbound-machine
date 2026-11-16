# Especificação técnica

> **Revisão 2 (26/10/2026): a leitura do site no computador.** Aprovada pela dona em 26/10 —
> [`revisao-leitura-local.md`](revisao-leitura-local.md). As partes marcadas *(revisão 26/10)* valem para as tarefas
> 9.0–13.0 e substituem o desenho da nuvem. O que foi entregue em 1.0–8.0 continua descrito como registro, e cada lugar
> diz o que fica aposentado. A nota e as mensagens (`ob-cx-ai`, OpenRouter) não mudam nesta revisão.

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

*(Revisão 26/10.)* **A leitura do site sai da nuvem paga e vai para o computador de quem roda a skill.** O **leitor
local** é a própria edge `ob-cx-site` v12 (112 KB de regra, 84 casos e 131 mutantes na `043`) rodando no **Node** da
máquina, carregada como o harness da `043` já a carrega, com **as três pontas trocadas**:

- `C4` (crawl4ai Cloud) → um **servidor local do crawl4ai**, em Python, só em `127.0.0.1`, na versão fixa **v0.9.5**;
- `OPENROUTER` → um **adaptador do `claude -p`**: o Claude Code da pessoa, com o Sonnet, pela assinatura dela;
- `sb.rpc` / `sb.from` / `sb.storage` → uma **edge fina nova, `ob-cx-site-local`** (claim, apply e release com o
  `x-li-secret`, mais a leitura dos prompts e das ofertas) e uma **pasta local temporária** no lugar do bucket.

O banco não muda de regra: fila, cache de 90 dias, validadores, RF-14, corte de concorrente, nota, planilha e mensagem.
Mudam peças pequenas: **um leitor por análise** (hoje é um no sistema inteiro), as **fontes de custo novas** (US$ 0, com
tokens e o equivalente em API), o **site fora do teto** (o plano da etapa 5 mostra tempo e cota) e a **causa nova** do
retomar. A nuvem é aposentada: a edge `ob-cx-site` passa a responder **410** e o cron `ob_cx_site_poll` sai **na 9.0**,
com o "sim" da dona; a edge, o bucket `cx-sites` e a `CRAWL4AI_API_KEY` são apagados por ela **depois da validação**
(13.0).

As três decisões acima, revistas: **(1) vale** — `ob-cx-enrich` e `ob-cx-ai` não mudam. **(2) aposentada** — a decisão da
home e o resumo saem do OpenRouter e vão para o `claude -p` com o Sonnet (decisões A e B da dona). **(3) vale, com mais
razão** — a prova mostrou que o robots do próprio crawl4ai libera na falha, e o leitor usa o nosso. O que muda nela é a
2ª tentativa: ela deixa de vir da rede do provedor e passa a vir do navegador local, **na mesma rede** de quem lê.

## Arquitetura do sistema

### Visão dos componentes

O que foi construído em 1.0–8.0 (registro; as marcas dizem o que a revisão muda ou aposenta):

| Componente | Novo/modificado | Responsabilidade |
|---|---|---|
| `ob_offers_luby` + `ob_offers_luby_events` | **mod** + novo | campos estruturados (RF-01…03) e trilha de cada gravação |
| `ob_offers_luby_upsert` | **mod** (v2, assinatura nova) | valida o formato 2; recusa contraindicação escrita como ausência |
| `ob_cx_round_create` + CHECK do `offer_snapshot` | **mod** | congela o snapshot no formato 2; o CHECK aceita formato 1 (rodadas antigas) ou 2 |
| `ob_cx_sites` · `ob_cx_site_jobs` · `ob_cx_site_calls` | novo | cache da empresa · fila retomável · custo por chamada |
| `ob_cx_site_plan` · `_claim` · `_apply` · `_has_work` · `_kick` | novo | projeção, lease de lote, escritor único, despertar *(revisão 26/10: claim, has_work, release e kick com um leitor por análise e o apply com as fontes novas — 9.0; o plano e a reserva sem dinheiro do site e o kick sem a edge aposentada — 11.0)* |
| `ob_cx_enrich_plan` · `ob_cx_enrich_has_work` | **mod** | o plano inclui a linha do site e o total; o "mesmo sim" (RF-07). *(5.0, `045`:)* também `ob_cx_enrich_reserve` (o saldo sem o preso do site; o "sim" com tudo reaproveitado grava a autorização) e duas funções novas — `ob_cx_site_homes_faltando` (a claim cria as homes) e `ob_cx_site_pendencia` (a espera da triagem e o `completo`); CX-127–CX-131 *(revisão 26/10: o site sai do total e do teto — 11.0)* |
| `ob_cx_screen` / `ob_cx_screen_verdicts` | **mod** | motivo `empresa_concorrente`; `enriquecimento_incompleto` também espera os sites *(5.0, `047`; e a rede de proteção do RF-14 — `045b` + edge v10 — CX-132/CX-133)* |
| `ob_cx_pessoa` | **mod** | `empresa.site` vira o objeto da leitura (só campos com evidência) *(6.0, `049`: assinatura `(p_account, p_public_identifier, p_oferta jsonb default null)` — a oferta da rodada casa a versão no resumo; também `empresa.mercado`, que escolhe o porte; a v1 virou `ob_cx_pessoa_v1_obsoleta`; as duas claims passam a oferta; CX-146–CX-149. A decisão 16 — o `deep` de novo para a versão da oferta — em `049b`, CX-150)* |
| `ob_cx_review_row_values` | **mod** | 6 valores novos para a planilha 1 *(7.0, `053`–`053d`: chaves `setor_site`, `potencial_cliente`, `concorrente`, `bom_alvo`, `paises_site`, `ofertas_site` pelas funções puras `ob_cx_site_celulas` e `ob_cx_porte_planilha` — o Porte passa a levar o `porte_alcanca` do banco —, calculadas uma vez por empresa; vale nas duas revisões; CX-161–CX-166)* |
| `ob_cx_cost_daily` | **mod** | ramo `crawl4ai_*` e `openrouter_site_*` *(revisão 26/10: + o ramo das fontes locais, US$ 0, com o equivalente em API à parte — 9.0)* |
| prompts `ob_cx_site_home_v1`, `ob_cx_site_deep_v1`; `ob_cx_score_v1` reescrito; `ob_cx_copy_v1` ajustado | novo/mod | absorve a `038` (RF-18) *(6.0: nenhum `UPDATE` no texto medido — versões novas inseridas, `ob_cx_score_v2`…`v5`, `ob_cx_score_juiz_v2`, `ob_cx_copy_v2`, `ob_cx_copy_juiz_v2`, escolhidas pelo **ponteiro `ob_cx_prompts_vigentes()`**; vigente: nota v3 + juiz v2, copy v2 + juiz v2; CX-143–CX-145, CX-153)* *(revisão 26/10: os prompts do site, `ob_cx_site_home_v2` e `ob_cx_site_deep_v1`, continuam os mesmos — o leitor local os lê do banco)* |
| edge **`ob-cx-site`** | novo | lê o site e decide; ações `poll`, `cancel` *(revisão 26/10: **aposentada na 9.0** — responde 410 `desligada`; o código v12 vira o leitor local; apagada pela dona depois da 13.0)* |
| `ob-cx-ai` | **mod** (pequena) | `site` vira campo de evidência e entra no corpus da barreira *(6.0, v8: o lastro do site é o trecho — `paraLastro`, também no que a nota e os juízes veem —, o ponteiro dos prompts e o M2 da 1.0: da oferta, só `name` + `resolve` são lastro da copy; 101.712 bytes; CX-151/CX-152)* |
| `ob-cx-sheet` | **mod** | 6 títulos em `COLUNAS_REVISAO` (vão também para a revisão 2) *(7.0, v5: `COLUNAS_SITE` depois de Porte; na volta as seis são reconhecidas e **não vão ao banco**, e a resposta traz `colunas_so_leitura` — CX-163; v6, review: o Porte também — CX-167)* |
| bucket **`cx-sites`** | novo | Markdown por empresa, privado, sem policy (só `service_role`) *(revisão 26/10: **aposentado** — nada novo sobe desde a 9.0; esvaziado na 10.0; apagado pela dona depois da 13.0)* |
| cron **`ob_cx_site_poll`** | novo | `35 * * * *` — *(5.0, `046`:)* chama `ob_cx_site_kick()` sem condição própria (o relógio da purga); desde 21/10 o `ob_tick_linkedin` ocupa os minutos ímpares e não há minuto livre — o 35 fica por não dividir API nem tabela com os ticks (CX-12 atualizado) *(revisão 26/10: **sai na 9.0**, com o "sim" da dona)* |
| skill `campanha-conexoes` (plugin **0.7.1**) | **mod** | campos da oferta, linha do site, motivo novo, colunas novas *(revisão 26/10: plugin **0.8.0** na 12.0; a 0.7.1 não é anunciada ao time — decisão D)* |

*(Revisão 26/10.)* **Os componentes da revisão 2:**

| Componente | Situação | Responsabilidade |
|---|---|---|
| **leitor local** (Node, no computador; o código vai no plugin, ao lado da skill — o caminho exato fecha na 9.0) | novo (9.0) | carrega o código da edge `ob-cx-site` v12 como o harness da `043` carrega — o mesmo arquivo, sem reescrever — e troca as três pontas; um processo **por análise** (`--round`), que segue com a conversa fechada (decisão G); encadeia `poll` até a rodada não ter trabalho; **nunca** tem a service role; o segredo só por variável de ambiente, nunca em arquivo; estado local só com contadores |
| **servidor local do crawl4ai** (Python, só em `127.0.0.1`) | novo (9.0) | as rotas que a edge usa (`/scrape`, `/scrape/batch`) com a resposta no formato do provedor e custo 0; `AsyncWebCrawler` com o paralelismo do leitor (nunca o `MemoryAdaptiveDispatcher`); **uma página por vez em cada site**, com intervalo; o texto do filtro de conteúdo principal (`PruningContentFilter` → `fit_markdown`) e os links da página inteira; `CacheMode.BYPASS`; `CRAWL4AI_NO_CLOUD_NOTICE=1`; o `check_robots_txt` dele **desligado**; a conferência de IP em cada pedido do navegador; v0.9.5 fixa |
| **adaptador do `claude -p`** | novo (9.0) | responde no lugar do OpenRouter, na home e no deep: o mesmo prompt do banco, `--json-schema` = o esquema da edge, o `structured_output` como conteúdo da resposta, o modelo real, os tokens, US$ 0 e o equivalente em API; cota esgotada, sem login ou CLI ausente = configuração |
| **conferência do destino** (IP) | novo (9.0) | antes de cada pedido do leitor e em cada pedido que o navegador faz, inclusive os redirecionamentos: destino em rede privada, loopback ou link-local (IPv4 e IPv6) não é lido. Usa a situação de hoje para destino interno (`fora_do_ar`, motivo `destino_interno`). Fecha o limite registrado no README: o `hostValido` não confere o IP que o DNS devolve |
| **edge fina `ob-cx-site-local`** | nova (9.0) | `POST` + `x-li-secret` (falha fechada), `verify_jwt=false`. Só repassa ao banco, sem regra nova: `claim`, `apply`, `release`, `insumos` (os prompts e as ofertas ativas, que a edge lia por `sb.from`) e, enquanto o bucket existir, `purga` (a purga de hoje) |
| **pasta local temporária** | nova (9.0; regra na 10.0) | a pasta de trabalho do crawl4ai e do navegador, fora do repositório e fora de pasta sincronizada (Windows: `%LOCALAPPDATA%`, que o OneDrive não sincroniza; Mac: a confirmar na 12.0). O texto da empresa só existe ali e na memória do leitor enquanto ela é lida, e é apagado ao gravar (decisão F) |
| `ob_cx_site_worker` + `ob_cx_site_claim` / `_has_work` / `_worker_release` / `_kick` | mudados (9.0) | **um leitor por análise** (decisão H): o lease deixa de ser uma linha só (`ob_cx_site_worker_um_check`, `id = 1`) e passa a valer por rodada; a trava por empresa (`mesma_empresa_em_voo`) não muda |
| `ob_cx_site_calls` (CHECKs `ob_cx_site_calls_fonte_check`, `_fonte_campos_check`, `_tokens_check`) + `ob_cx_site_apply` (a lista de fontes no corpo) + `ob_cx_cost_daily` | mudados (9.0) | fontes novas — nomes a fechar na 9.0 (ex.: `local_leitura`, `claude_code_site_home`, `claude_code_site_deep`): US$ 0, tokens e uma coluna nova com o equivalente em API (mede a cota; não é cobrado). Hoje os três CHECKs e o `apply` só aceitam `crawl4ai_*` e `openrouter_site_*` |
| `ob_cx_sites.storage_prefix` + `ob_cx_site_purga_lista` + o contador `markdown_falhou` da edge | mudados (10.0) | o texto não fica guardado: `storage_prefix` nulo passa a ser "sem texto guardado". Os CHECKs `ob_cx_sites_storage_prefix_check` e `ob_cx_sites_storage_prefix_leitura_check` já aceitam nulo (conferir no banco); os prefixos das leituras da nuvem são zerados e o bucket, esvaziado |
| `ob_cx_enrich_plan` · `ob_cx_site_plan` · `ob_cx_enrich_reserve` · a reserva da claim · `ob_cx_site_pendencia` | mudados (11.0) | o site em **tempo e cota**, não em dinheiro; sem reserva do site; o teto só dos perfis (decisão E); o "leitor parado" visível para a skill |
| `ob_cx_site_retomar` | mudado (11.0) | a causa nova: a cota do Claude e o leitor quebrado (os motivos de configuração que a 9.0 nomear) |
| `ob_cx_site_kick` | mudado (11.0) | não chama mais a edge aposentada (nem para purgar) |
| `ob_cx_site_parametros` | mudado (11.0) | recalibrado pelo medido na 9.0 e na 10.0 |
| skill `campanha-conexoes` (plugin **0.8.0**) | mudada (12.0) | instala e confere o leitor (Windows e Mac), o liga como processo próprio e o religa na volta; o quadro com tempo e cota; sem kick nem cron |
| edge `ob-cx-site` (nuvem) | aposentada | na 9.0 vira um stub que responde 410 `desligada` (como as sondas antes de apagadas); a dona a apaga depois da 13.0 |
| cron `ob_cx_site_poll` | aposentado | sai na 9.0, com o "sim" da dona |
| bucket `cx-sites` | aposentado | nada novo sobe desde a 9.0; esvaziado na 10.0; apagado pela dona depois da 13.0 |
| `CRAWL4AI_API_KEY` | aposentada | apagada pela dona depois da 13.0. A `OPENROUTER_API_KEY` **fica**: a `ob-cx-ai` (nota e mensagens) a usa |

**Fluxo (registro, a nuvem até a 8.0).** `ob-cx-enrich start` grava `enriquecimento_autorizado` (como hoje). A cada empresa
colhida com site e sem leitura válida, `ob_cx_site_plan`/`_claim` a enxergam como trabalho; `ob-cx-site poll` pega um
lote, resolve o endereço, confere o `robots.txt`, lê a home (crawl4ai `/scrape`), decide (jev), e — se `bom_alvo = sim`
ou `não` com confiança baixa — aprofunda até 20 páginas (`/scrape/batch`) e resume (Sonnet). `ob_cx_site_apply` grava
cache, custo e evento. A triagem libera quando não há perfil, empresa **nem site** pendente.

**Fluxo *(revisão 26/10)*.**

1. `ob-cx-enrich start` grava `enriquecimento_autorizado`, como hoje: é o "sim" dos perfis e dos sites.
2. A skill confere o leitor (navegador, versão, caminho, Claude Code com login) e o liga como **processo próprio** para
   aquela análise, passando o segredo por variável de ambiente.
3. O leitor pede trabalho pela edge fina (`claim` só da rodada dele, com o lease **daquela análise**).
4. Para cada empresa, o código da v12 roda como hoje: resolve o endereço (agora com a conferência de IP), confere o
   `robots.txt` pela nossa regra, lê a home no crawl4ai local, decide pelo `claude -p` (Sonnet), confere cada trecho e —
   pelo RF-14 — aprofunda até 20 páginas (uma por vez no mesmo site) e resume (Sonnet).
5. O leitor grava pela edge fina (`apply`), apaga o texto local daquela empresa e pede a próxima. Sem trabalho da rodada,
   ele solta o lease e sai.
6. A triagem libera quando não há perfil, empresa nem site pendente, como hoje.

Computador desligado ou suspenso = o lease vence, o job volta à fila e nada se perde. Na volta do usuário, a skill confere
o andamento e religa o leitor.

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
  -- (revisao 26/10) o lease do worker passa a ser POR RODADA (9.0, decisao H) - a assinatura exata (p_rounds obrigatorio
  --   para o leitor local? uma linha por rodada em ob_cx_site_worker?) fecha na 9.0, com guarda de md5 e prova reversa;
  --   p_custo aceita as fontes novas (9.0); o plano e a reserva sem dinheiro do site (11.0).
```

```ts
// ob-cx-site — POST + x-li-secret (falha fechada), export handler(req, now) para o harness Node
{ action: "poll", limite?: number }   -> { processados, lidos, aprofundados, sem_site, bloqueados, reinvocar, custo }
{ action: "cancel", round_id }         -> { cancelados }
// (revisao 26/10) desde a 9.0 a edge publicada responde 410 {erro: "desligada"} a qualquer pedido; o codigo acima roda
// no leitor local, chamado pelo proprio leitor: handler(new Request(..., {action: "poll", round_id}), Date.now)
```

*(Revisão 26/10.)* As interfaces novas:

```ts
// ob-cx-site-local — POST + x-li-secret (falha fechada), verify_jwt=false; so repassa ao banco (nenhuma regra nova)
{ action: "claim",   worker_id, round_id, lease_s? }      -> ob_cx_site_claim(p_worker_id, 1, lease, [round_id], ..., false)
{ action: "apply",   job_id, claim_id, resultado, custo }  -> ob_cx_site_apply(..., p_dry_run => false)
{ action: "release", worker_id, round_id }                -> ob_cx_site_worker_release(...)
{ action: "insumos" }                                      -> os prompts ob_cx_site_home_v2 / ob_cx_site_deep_v1 (prompts +
                                                              prompt_configs) e as ofertas ativas - so leitura
{ action: "purga" }                                        -> ob_cx_site_purga_lista + remove no cx-sites (ate a 10.0 esvazia-lo)
// a assinatura final (o lease por rodada) fecha na 9.0 junto da migration do um-leitor-por-analise

// o leitor local (Node; Windows e Mac) - a linha de comando que a skill liga (12.0) e que a 9.0 liga a mao
leitor --round <uuid>
  // env: o segredo do x-li-secret (nunca em arquivo), a porta do servidor local, o executavel do claude
  // carrega a edge v12 como o harness da 043 (import remoto trocado; Deno global; createClient -> o cliente da edge fina;
  // fetch de api.crawl4ai.com -> o servidor local; fetch de openrouter.ai -> o adaptador); poll {round_id} em laco ate a
  // rodada nao ter trabalho ou parar por configuracao; o rpc ob_cx_site_kick vira o proprio laco; solta o lease ao sair;
  // CRAWL4AI_SIMULTANEAS = empresas em paralelo (4 na prova); estado local so com contadores

// o adaptador (no lugar de fetch(OPENROUTER)) - as flags da prova de 26/10 (claude v2.1.296)
claude -p --model sonnet --output-format json --json-schema <DECISAO_SCHEMA | resumoSchema(ids)> --tools "" \
  --strict-mcp-config --no-session-persistence --setting-sources user --system-prompt <curto>   // entrada pelo stdin
  // -> structured_output = choices[0].message.content; modelUsage = o modelo real (modelo_usado); usage = os tokens;
  //    total_cost_usd = o equivalente em API (coluna nova); cost_usd = 0. Sem --bare: ele exige chave de API.
  //    O modelo vem da configuracao do leitor (Sonnet nas duas, decisao B), nao do prompt_configs (que guarda o id do
  //    OpenRouter).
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
`ob_cx_site_motivo_legivel()` para a planilha. *(Revisão 26/10, 10.0:)* `storage_prefix` fica **nulo** — o texto das
páginas não é guardado (decisão F). As linhas que hoje apontam para o bucket (leituras da nuvem) têm o prefixo zerado
quando o bucket é esvaziado. `modelo_home`/`modelo_resumo` passam a guardar o nome real do modelo do Claude.

**`ob_cx_site_jobs`** — `round_id`, `company_slug`, `etapa` (`home|deep`), `status`
(`pendente|em_voo|feito|falhou|cancelado`), `tentativas` (≤ 2 pagas), `lease_ate`, `motivo`. Unique
`(round_id, company_slug, etapa)`. *(Do review da 2.0:)* **`ob_cx_site_presumidos`** — a reserva de um claim cujo lease
venceu fica presa (presume-se que a edge gastou) até o `apply` atrasado daquele claim liquidar o custo real (CX-97);
**`ob_cx_site_worker`** — uma linha com o lease do worker: só quem o tem recebe lote (CX-98).
*(Revisão 26/10:)* o **`ob_cx_site_worker`** passa a ter o lease **por rodada** (9.0, decisão H): dois leitores, cada um
na sua análise, andam juntos; a mesma empresa continua nunca em voo duas vezes. As **tentativas pagas** deixam de custar
dinheiro, mas o limite de 2 continua (cada tentativa gasta tempo e cota). Os **presumidos** perdem a razão de existir
quando a reserva do site sai (11.0): sem dinheiro reservado, não há o que presumir.

**`ob_cx_site_calls`** — `round_id`, `company_slug`, `fonte` (`crawl4ai_scrape|crawl4ai_batch|crawl4ai_robots|openrouter_site_home|openrouter_site_deep`),
`creditos`, `cost_usd` (crédito × US$ 0,001; IA pelo `usage.cost`), `modelo_usado`, `ok`, `motivo`. Soma em
`ob_cx_rounds.spent_usd` no `apply`. *(Review da 3.0:)* `tokens_entrada`, `tokens_saida`, `tokens_raciocinio` nas chamadas de IA.
*(Revisão 26/10, 9.0:)* **fontes novas** — os nomes fecham na 9.0 (ex.: `local_leitura` para as leituras do crawl4ai
local; `claude_code_site_home` e `claude_code_site_deep` para a IA). Elas exigem mudar os três CHECKs:
- `ob_cx_site_calls_fonte_check`: as novas entram; as antigas ficam, para o histórico;
- `ob_cx_site_calls_fonte_campos_check`: `local_*` sem créditos e sem modelo; `claude_code_*` com modelo e sem créditos;
- `ob_cx_site_calls_tokens_check`: aceita `claude_code_*`.

E mudar a lista de fontes no corpo do `ob_cx_site_apply`, que é função viva (guarda de md5 e prova reversa). `cost_usd` =
0 nas novas. Coluna nova, `equivalente_api_usd` (nome a fechar): o `total_cost_usd` que o `claude -p` informa — **não é
cobrado**; serve para medir a cota — só nas fontes `claude_code_*`. `duracao_ms` e `paginas` medem o tempo. O
`ob_cx_cost_daily` mostra as fontes locais com US$ 0 e o equivalente em coluna própria, nunca somado ao dinheiro.

### Endpoints da API

Só a edge nova, `https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-site`, `POST`, `verify_jwt=false`, header
`x-li-secret` (`LI_PUSH_SECRET`). Quem chama: o cron `ob_cx_site_poll` e o próprio fim de um `poll` com trabalho
sobrando (`ob_cx_site_kick` por `pg_net`), o que encadeia lotes sem esperar o cron.

*(Revisão 26/10.)* Desde a 9.0, a `ob-cx-site` responde **410 `desligada`** a qualquer pedido. A edge nova é
`.../functions/v1/ob-cx-site-local`, `POST`, `verify_jwt=false`, header `x-li-secret`, e quem a chama é **só o leitor
local**. O cron sai, e o kick deixa de chamar edge (11.0).

## Pontos de integração

*(Registro, a nuvem até a 8.0. Revisão 26/10: as linhas do crawl4ai Cloud, das duas chamadas do OpenRouter e do Storage
estão **aposentadas**. As do `robots.txt` e da resolução do endereço continuam, no leitor local — com as mudanças da
tabela seguinte.)*

| Serviço | Uso | Erro |
|---|---|---|
| **crawl4ai Cloud** `POST /scrape` (`format:md`, `parse:{links:true}`) e `POST /scrape/batch` (≤ 20) *(aposentado)* | home e aprofundamento; custo pelo header `x-c4-cost`, saldo do mês por `x-c4-allowance-left`; ritmo e simultaneidade pela configuração do plano (gratuito: 10/min, 2) | `403 blocked/login-wall` → `bloqueado`/`so_login`; `502 no-answer` → `fora_do_ar`; `502 origin-error` → página ignorada (não cobrado); `503 busy`/`429` → transitório, devolve à fila; **`402 no_credit|plan_cap|spend_cap` → configuração, para tudo** (RF-24). *(Review da 3.0, M1: só **com o código do provedor** vira situação da empresa; `403` sem código → configuração — a conta ou um WAF na frente do provedor; `502` sem código → transitório)* |
| **`robots.txt`** do site | grupo `*`, RFC 9309 (curinga, `$`, regra mais longa, empate para `Allow`, ≤ 500 KiB, `Crawl-delay` respeitado no lote) | **4xx = pode ler** (o 403 de WAF inclusive — decisão mantida no review da 3.0, m5); **5xx/erro de rede → 2ª tentativa por `/scrape` do provedor**; falhou de novo → `robots_inalcancavel` (não lê). *(Review da 3.0:)* consultado **antes de qualquer GET** na origem (m3), redirecionamentos seguidos à mão com o host validado (m6), e o texto do provedor **falha fechado** quando vem sem diretiva legível — `robots_ilegivel` (m4) |
| **Resolução do endereço** | segue até 5 redirecionamentos; destino em domínio de plataforma (Linktree, rhgestor, inhire, gupy, lever, LinkedIn, Instagram, encurtadores) → `sem_site`; destino em página de vagas do **próprio** domínio → lê a raiz do domínio. *(Review da 3.0:)* **a home é a raiz** — redirecionamento que cai numa página interna lê a raiz do destino (salvo raiz de idioma, `/pt-br/`), sem query string (M3); empresa que **é** a plataforma (Gupy com `gupy.io`) tem o site lido (m9); nunca IP, `localhost` ou nome interno em salto nenhum (m6) | lista de plataformas versionada no código, com teste |
| **OpenRouter** — `typesafe/jev-router` *(aposentado)* | decisão da home, `json_schema strict`, **sem `data_collection:"deny"`** | registrar `modelo_usado` e os tokens; falha de **uma empresa** (JSON inválido, saída cortada, sem lastro) → uma nova tentativa **com a nota do que deu errado**, depois `decisao_indisponivel` (pessoa segue com o LinkedIn); falha de **configuração** — o roteador ou a conta, igual para todas as empresas: 401/402, 404/400 de parâmetros, política de dados ou modelo, 503 de roteamento — **para o `poll`** (disjuntor: nada mais é pago, o que não foi pago volta à fila, evento `site_configuracao`, a rodada para até o `site_retomado`) *(review da 3.0, M2 — 21/10; a decisão da dona sobre a falha de uma empresa não mudou)* |
| **OpenRouter** — `anthropic/claude-sonnet-5.5` *(aposentado na leitura do site)* | resumo profundo, `deny` + `require_parameters`, `reasoning:{effort:"low"}` | as armadilhas do Haiku/Sonnet 5.5 (sem `temperature`) |
| **Storage** `cx-sites` *(aposentado)* | `<company_slug>/<lido_em>/<n>.md`, substituído a cada releitura | purga no próprio `poll` (expirados) |
| *(4.0, implementado — CX-116…CX-122 em `../../README.md`)* | **o lote não tem `x-c4-cost`**: o custo vem em cada linha do NDJSON e na linha final `{"summary":{"cost"}}` (a doc do provedor; usado o resumo, ou a soma das linhas quando o lote é cortado no prazo); o `/scrape/batch` aceita `parse:{links:true}` (os níveis 2–3 pedem os links, o 4 não); **a chave do Storage troca `%` por `!`** (`ob_cx_site_chave`; o Storage não aceita `%`, e 21 das 482 empresas têm slug com `%`) — o `storage_prefix` gravado fica com o slug como é; **a purga** é `ob_cx_site_purga_lista()` (o banco lista, por pasta de empresa, o que não é da leitura atual e válida) + `remove` pela API, no fim do `poll`, com o lease do worker; **sem trabalho, o kick chama a edge só para purgar** (`{"action":"poll","purga":true}` — review da 4.0, M2, CX-125: o cron da 5.0 é o relógio da purga); `Crawl-delay` acima de 20 s = o `deep` não roda, sem custo (CX-123) | a home é lida **de novo** no `deep` (com os links: o job da home não os guarda — 0,25–0,5 crédito); `TEXTO_DEEP_MAX` 24 mil caracteres (a entrada é ~80% do custo do resumo, medido) |

Credencial: `CRAWL4AI_API_KEY` (Edge Function Secret, já criada) — registrar em `CREDENCIAIS.md` §3. **A chave
contrata plano e compra crédito**: hoje a conta é gratuita e sem cartão; quando ela passar ao plano pago, o teto mensal
(`spend_cap_mc`, hoje 0) é configurado antes. *(Revisão 26/10: a chave deixa de ser usada na 9.0 e é apagada pela dona
depois da 13.0; o plano pago deixa de ser decisão a tomar.)*

*(Revisão 26/10.)* **Os pontos de integração do leitor local**, com os achados da prova de 26/10
([`revisao-leitura-local.md`](revisao-leitura-local.md) §3; scripts em [`prova-leitura-local/`](prova-leitura-local/README.md)):

| Serviço | Uso | Erro |
|---|---|---|
| **crawl4ai local** (v0.9.5, Apache 2.0; Python; só `127.0.0.1`) | home e aprofundamento, pelas rotas que a edge já chama (o leitor troca o host de `C4`). `AsyncWebCrawler` com o paralelismo do leitor: o controle padrão (`MemoryAdaptiveDispatcher`) **pausa com a RAM acima de 90%** e só volta abaixo de 85% — na prova, a `BFSDeepCrawlStrategy` e o `arun_many` travaram com a máquina em 91,7%. **Uma página por vez em cada site**, com intervalo (1,5 s na prova) e o `Crawl-delay` quando maior; o paralelismo é **entre empresas diferentes**. O texto vem do filtro de conteúdo principal (`PruningContentFilter` → `fit_markdown`); os **links vêm da página inteira** (`excluded_tags` some com os links que escolhem as páginas). JavaScript ligado ou desligado muda os links (47 × 16 na Softplan): **calibrar na 9.0**. `CacheMode.BYPASS` (nenhuma cópia em cache). `CRAWL4AI_NO_CLOUD_NOTICE=1`. **O `check_robots_txt` dele não é usado**: o `RobotsParser.can_fetch` libera quando o `robots.txt` demora mais de 2 s, responde 5xx ou a conexão cai | responde **nos códigos do provedor** que `classificarC4` já entende: dado da empresa (`blocked`, `login-wall`, `no-answer`, `origin-error`); passageiro (429, 503); configuração (o leitor quebrado: navegador, versão — para tudo). O 429 de um site é passageiro, com recuo: na prova, 4 páginas ao mesmo tempo na Pipefy deram **429 em 11 de 19** e depois o site **segurou o IP**, inclusive na home |
| **Claude Code CLI** (`claude -p`, assinatura da pessoa) | decisão da home e resumo do deep, **Sonnet** (decisão B); modo restrito: sem ferramentas (`--tools ""`), sem MCP (`--strict-mcp-config`), sem sessão salva, prompt de sistema curto, `--json-schema` com o esquema da edge, `structured_output`; a entrada é o **mesmo prompt do banco** (`ob_cx_site_home_v2`, md5 `a319bdcd…`; `ob_cx_site_deep_v1`, md5 `4a3d1426…`), as ofertas ativas, o cadastro e a página; a saída passa pela **mesma conferência** (`montarDecisao` + `decisaoErro`; `montarResumo`). Medido na prova: Sonnet igual à nuvem nas 3 homes, 5–17 s por empresa; o deep da Softplan em ~20 s | **cota esgotada, sem login ou CLI ausente = configuração** (o disjuntor: a leitura para inteira, a fila guarda, `parou_por` com o motivo novo); saída fora do esquema ou sem lastro = a falha **daquela empresa** (a mesma nova tentativa com nota de hoje); demora acima do prazo = passageiro. Uma versão nova do Claude Code que mude a saída do `-p` é pega pelo teste do adaptador. O `-p` também chama o Haiku por dentro, com consumo pequeno |
| **Edge fina `ob-cx-site-local`** | `claim`, `apply`, `release`, `insumos` e (até a 10.0) `purga` | `secret_ausente` × `secret_lookup_failed` separados; o `{data: null, error}` do supabase-js sempre conferido; banco fora = passageiro |
| **O IP de destino** | resolvido e conferido antes de cada pedido do leitor (robots, endereço, páginas) e em cada pedido que o navegador faz, inclusive redirecionamentos | rede privada (10/8, 172.16/12, 192.168/16), loopback, link-local (169.254/16) e os equivalentes em IPv6 → não lê; a empresa fica `fora_do_ar` com o motivo `destino_interno` (como hoje para o host interno). O DNS que muda entre a conferência e o pedido (rebinding) é testado na 9.0 |
| **`robots.txt`** | a nossa regra de hoje (RFC 9309, falha fechada, a da edge, testada) | igual a hoje, com uma diferença: a 2ª tentativa por 5xx ou rede passa pelo crawl4ai local, **na mesma rede** de quem lê (antes vinha da rede do provedor) |
| **Resolução do endereço** | igual a hoje (o código da edge) | + a conferência de IP acima |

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
- *(Revisão 26/10.)* **A `043` roda também contra o leitor local**: os 84 casos e os 131 mutantes passam pelas pontas
  trocadas (o mesmo arquivo da edge, carregado pelo leitor). **Casos novos:**
  - o **adaptador do `claude -p`** — saída válida, fora do esquema, cota esgotada (configuração), sem login, CLI ausente,
    demora; o modelo real e o equivalente em API no custo;
  - o **servidor local** — os códigos do provedor; o navegador quebrado (configuração, não "site fora do ar"); a **RAM
    alta não trava** a leitura; o **429 de um site** é passageiro, com recuo; uma página por vez em cada site; o
    `fit_markdown` com os links da página inteira;
  - a **rede interna** — IP privado, loopback, link-local, IPv6, redirecionamento seguido pelo navegador, DNS que muda
    entre a conferência e o pedido;
  - a **edge fina** — falha fechada, só repassa, `secret_ausente` × `secret_lookup_failed`;
  - o **texto que não fica** — a pasta temporária vazia depois de cada empresa, em sucesso, falha e queda do leitor;
    nada no bucket; nada de página em log ou no estado local.
  O servidor local é testado contra um site de teste servido na própria máquina, sem abrir na produção uma porta para a
  rede interna (o desenho do teste fecha na 9.0). **SQL:** as suítes das migrations novas (fontes, um leitor por análise,
  sem texto guardado, plano em tempo e cota, retomar com a causa nova, kick sem a edge), cada função viva com guarda de
  md5 e prova reversa; as suítes de banco da feature rodadas de novo do arquivo (`040`, `042`, `044`, `045`, `054`,
  `006`, e as que cada tarefa tocar). **`035`/`036`** na 12.0.

### Testes de integração

Na conta da dona, rodada de teste nova sobre a rede já lida (perfis e empresas reaproveitados, custo zero), com
`limite`: leitura real de ~30 sites, `net._http_response` auditado só em **forma**, custo por fonte em
`ob_cx_cost_daily` × `x-c4-cost`, `cron.job_run_details` provando o minuto 35 e o encadeamento.

*(Revisão 26/10.)* Cada tarefa da revisão roda uma rodada de teste com **poucas empresas da rede da dona**, no
computador dela (Windows), e a encerra no fim (o encerramento por `UPDATE` é gesto que a sessão principal roda com o
"sim" dela). A prova não passa mais por `net._http_response` (o leitor não usa o `pg_net`): ela é feita pelas linhas de
`ob_cx_site_calls` (fontes novas, US$ 0, tokens, equivalente em API, `duracao_ms`), pelo estado da rodada, pelo estado
local do leitor (só contadores) e pela pasta temporária vazia no fim. 9.0: a home (o deep roda sem calibração). 10.0: o
deep e o texto que não fica. 11.0: o plano, o teto só dos perfis e o retomar. 12.0: a sessão real da skill, com a
instalação de verdade e a conversa fechada no meio.

### Testes E2E

**Playwright não se aplica** (sem frontend). O E2E é uma rodada pela skill até a planilha 1, que mede as metas do PRD
e as metas pré-registradas da `038`: decisores no setor e porte da oferta com nota ≥ 70 em ≥ 70%; cargos sem decisão
abaixo de 50 em ≥ 90%; `nota_sem_lastro` ≤ 30%; comparação pessoa a pessoa com as notas da rodada `e57624d3`.

*(Revisão 26/10, 13.0.)* O E2E roda pela skill **0.8.0** no computador da dona e, depois, **no computador de uma pessoa
não técnica do time, com a conta dela, no Windows e no Mac** (decisão I). Além das metas acima: a comparação das decisões
locais com as **76 leituras da nuvem** que estão no cache (bom alvo, concorrente, setor — os campos guardados antes de
reler, só os códigos), o tempo e a cota por empresa, e a instalação feita pela própria skill.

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
9. ~~**Rodada de validação** (o E2E acima), **no plano gratuito**.~~ *(Substituída pela revisão de 26/10: a validação
   virou a 13.0.)*

*(Revisão 26/10.)* A partir daqui:

9. **O leitor local da home e a nuvem desligada** — o servidor local do crawl4ai, o adaptador do `claude -p`, o leitor
   Node com a edge v12, a conferência de IP, o ritmo por site, a edge fina `ob-cx-site-local`, as migrations para
   funcionar (fontes novas; um leitor por análise) e a nuvem desligada (410 + cron fora), **antes** da integração, para
   não haver dois leitores na mesma fila.
10. **O aprofundamento local e o texto que não fica** — o deep pelo leitor local, o texto apagado ao gravar, a purga
    final e o bucket esvaziado.
11. **O banco da etapa 5 e do "sim"** — o plano em tempo e cota, o teto só dos perfis, o retomar com a causa nova, o kick
    sem a edge aposentada, os parâmetros recalibrados e os contadores do status.
12. **Skill e plugin 0.8.0** — o instalador (Windows e Mac), a conferência, o leitor como processo próprio, o quadro com
    tempo e cota, as falas novas e os docs.
13. **Validação** — a rede da dona, a comparação com as 76 leituras da nuvem, o tempo e a cota, alguém do time no
    Windows e no Mac; depois, os gestos da dona para apagar a nuvem e o aviso ao time.

### Dependências técnicas

- ~~**Plano gratuito do crawl4ai até a skill estar validada** (decisão da dona, 20/10): 1.000 créditos por mês, 10
  leituras por minuto, 2 simultâneas. O plano pago (e o teto mensal da conta, hoje 0) só entra depois da validação —
  **não é pré-requisito de nenhuma tarefa**. Ritmo e simultaneidade são configuração da edge
  (`CRAWL4AI_POR_MINUTO`, `CRAWL4AI_SIMULTANEAS`), não código.~~ *(Revisão 26/10: o plano do provedor deixa de valer.
  `CRAWL4AI_SIMULTANEAS` continua como configuração, agora do leitor local: o número de empresas em paralelo.)*
- ~~Orçamento de créditos da validação: ~225 nas homes de ~450 empresas (0,5 cada) + o aprofundamento dos bons alvos
  (3–6 cada) — cabe no mês, mas o `402` de crédito esgotado é tratado como configuração que **para e avisa** (RF-24).~~
  *(Revisão 26/10: sem créditos; o que para e avisa é a cota do Claude.)*
- A revisão da dona sobre a proposta do catálogo antes de fechar a etapa 1.
- *(Revisão 26/10.)* No computador de quem lê:
  - o **Claude Code CLI** com login numa assinatura;
  - **Python** (a prova usou o 3.12) e **Node** com o type-stripping que a `043` usa (Node 24) — as versões fecham na
    9.0, e o instalador da 12.0 traz o que faltar;
  - o **crawl4ai v0.9.5** e o **Chromium do Playwright** (`playwright install chromium`, **sem** `--force` — o
    `crawl4ai-setup` força a reinstalação do navegador, levou mais de 10 min e, interrompido, corrompeu o navegador);
  - um **caminho curto** para a instalação (o Windows sem "caminho longo" recusou um arquivo da `litellm` com mais de 260
    caracteres).
- *(Revisão 26/10.)* O **"sim" explícito da dona**, no momento, para desligar a nuvem (9.0). O computador da dona para as
  integrações da 9.0 à 12.0. Um **Mac de alguém do time** para a 13.0 (a prova foi só no Windows).

## Monitoramento e observabilidade

Não há Prometheus nem Grafana neste projeto. Usa-se o que existe: `ob_cx_cost_daily` (ramos novos por fonte),
`ob_cx_round_status` (contadores do site: a ler, lidos, aprofundados, sem site, bloqueados), eventos em `ob_cx_events`
(`site_lido`, `site_sem_site`, `site_bloqueado`, `site_aprofundado`, `site_credito_esgotado`), e logs da edge **só com
contadores**, nunca texto de página (LGPD). Transitório (`429`, `503`, rede) e configuração (`402`, `secret_ausente`)
nomeados separadamente — a lição do poller IMAP. Alerta no Discord fica fora, como na feature original (recortar
`ob_engine_alerts`).

*(Revisão 26/10.)* Muda o que se olha:
- `ob_cx_cost_daily` com as fontes locais: US$ 0 e o equivalente em API **à parte** (a cota, não o dinheiro);
- `ob_cx_site_calls.duracao_ms` e `paginas` para o tempo;
- os eventos `site_configuracao` com os motivos novos (cota do Claude, sem login, leitor quebrado);
  `site_credito_esgotado` deixa de aparecer;
- o "leitor parado" visível na pendência e no status (11.0);
- no computador, o **estado local do leitor**, só com contadores.

A edge `ob-cx-site` não tem mais log (responde 410). A edge fina loga só contadores. Transitório × configuração continuam
separados: `secret_lookup_failed` × `secret_ausente`, "o Claude demorou" × "a cota acabou", "o site deu 429" × "o
navegador quebrou".

## Considerações técnicas

### Principais decisões

1. **Edge nova em vez de estender a `ob-cx-enrich`.** A Apify é run assíncrono com dataset; o crawl4ai é síncrono por
   página. Juntar os dois mudaria a função que já colheu 1.293 itens pagos. O que se reaproveita é o **padrão**
   (reserva, autorização, kick só com trabalho, barreira da triagem).
2. **Fila por empresa com lease**, não "um run" — a mesma empresa serve várias rodadas e o cache vale 90 dias.
3. **Dado do site entra pelo SQL** (`ob_cx_pessoa`), não por código novo na `ob-cx-ai` (97 KB). Mudança na edge
   restrita à barreira (`site` em `CAMPOS` e no corpus).
4. **jev sem `deny` só na home** (decisão da dona); **sem fallback**: se o jev falhar, a empresa fica sem decisão e a
   pessoa segue com o LinkedIn. *(Revisão 26/10: aposentada — a IA da leitura é o `claude -p` com o Sonnet. O "sem
   fallback" continua: se o Claude falhar numa empresa, ela fica sem decisão e a pessoa segue com o LinkedIn.)*
5. **Concorrente é só pela IA** (decisão da dona). A tabela `public.competitors` (564 domínios) **não** é usada.
6. **Encadeamento por `pg_net`** (o fim do `poll` chama o kick) em vez de `EdgeRuntime.waitUntil`: o projeto é **Pro**
   (parede de 400 s), mas a requisição continua caindo em **150 s** sem resposta, e não há precedente de `waitUntil` no
   repositório. Cada `poll` tem orçamento de ~100 s. *(Revisão 26/10: aposentada — o leitor local encadeia os `poll` no
   próprio laço. As constantes de tempo da v12 foram feitas para essa parede de 150 s e são recalibradas na 10.0 se o
   deep local não couber nelas.)*
7. **A `038` não é aplicada**: o prompt da nota é escrito uma vez, sobre o formato 2.
8. *(Revisão 26/10.)* **Reaproveitar o código testado, não reescrever.** O leitor local é a edge v12 com as três pontas
   trocadas pelo mesmo mecanismo do harness da `043` (o `fetch` e o `createClient` substituídos). Mudança no código da
   edge fica nas bordas (motivos novos de configuração, constantes de tempo configuráveis) e é provada por diff e pela
   `043`. O código passa a morar num lugar só, no plugin, e a `043` e os mutantes apontam para lá; o
   `edge-functions/ob-cx-site/index.ts` passa a espelhar o stub 410 publicado, e a v12 fica guardada como registro (o
   arranjo exato fecha na 9.0). *(Fechado na 9.0: o código mora em `plugins/outbound-campaigns/skills/campanha-conexoes/leitor/`
   — `ob-cx-site.ts` é a v12 com 22 trechos de borda, todos atrás de `OB_CX_SITE_LOCAL=1` ou de códigos novos; a v12 publicada
   fica em `edge-functions/ob-cx-site/v12-nuvem.ts` e o stub em `stub-410.ts`, que vira o `index.ts` na 9.8. A `043` lê o
   arquivo do plugin e roda também **contra o leitor** (`OB_CX_SITE_VIA=leitor`). O runtime do leitor é o **Node 24
   portátil** — o mesmo da `043`; o `lookup` de `node:http(s)` deixa conectar no IP conferido (o rebinding fecha); no Deno
   o `fetch` não tem esse gancho e a edge chamaria `Deno.serve` ao carregar. O Python vem pelo instalador da 12.0 (o `uv`,
   binário único e sem administrador, é a sugestão). Registro: `INTEGRACAO-site-9-0.md`.)*
9. *(Revisão 26/10.)* **A IA é o `claude -p` em modo restrito, pela assinatura**, sem `--bare` (que exige chave de API).
   O preço registrado é US$ 0; o equivalente em API é guardado para medir a cota.
10. *(Revisão 26/10.)* **O leitor fala com o banco só pela edge fina**, com o `x-li-secret`. Ele nunca tem a service role,
    e o segredo chega por variável de ambiente, nunca em arquivo. *(Mudado na 9.0, decisão da sessão principal: um segredo
    **próprio**, `CX_SITE_LOCAL_SECRET`, no header `x-cx-site-local` — o `LI_PUSH_SECRET` também abre as edges que enviam
    no LinkedIn. Gerado dentro do banco e guardado só no Vault — o valor não passou pela conversa; a edge fina confere o
    header pela RPC `ob_cx_site_local_confere`, sem cópia nos Edge Function Secrets.)*
11. *(Revisão 26/10.)* **Um leitor por análise** (decisão H). A trava por empresa já existe; o que um lê, os outros
    reaproveitam por 90 dias.
12. *(Revisão 26/10.)* **O texto não é guardado** (decisão F). Ler de novo é grátis, então guardar não serve a ninguém e
    espalharia cópias por vários notebooks.
13. *(Revisão 26/10.)* **A nuvem é desligada na 9.0, antes da integração** (decisão D), com o "sim" da dona no momento:
    a edge responde 410 e o cron sai, o que para de uma vez o cron e o kick sem mexer em função viva. Apagar a edge, o
    bucket e a chave é gesto da dona, depois da 13.0.
14. *(Revisão 26/10.)* **O robots é o nosso, não o do crawl4ai**, e **o paralelismo é nosso**, não o padrão dele: as duas
    coisas que a prova mostrou que falham no comportamento padrão.

### Riscos conhecidos

- **O jev troca de modelo** entre tarefas (Gemini na home, Muse Spark no resumo, medido) — registrar `modelo_usado`
  e reavaliar se a evidência cair. *(Revisão 26/10: some com o jev.)*
- **Tempo:** ~15 s por empresa em série. No plano gratuito (2 simultâneas), ~450 empresas levam ~60 min; a meta de
  ≤ 30 min do PRD só é alcançável no plano pago. **Na validação, o tempo é medido e registrado como ressalva**, não como
  reprovação. *(Revisão 26/10: a estimativa local é ~15–20 s por home e ~70 s por aprofundamento; com 4 empresas em
  paralelo, ~1h30 na 1ª leitura de uma rede como a da dona e quase nada nas seguintes. Medido na 13.0; a referência de
  30 min continua sendo ressalva, não reprovação.)*
- **Cobertura menor pelo RFC:** `robots_inalcancavel` e `bloqueado_robots` tiram empresas da leitura — medido na
  validação.
- **LGPD:** dado público continua sob a LGPD (a primeira multa da ANPD foi raspagem para telemarketing). Markdown em
  bucket privado, só enquanto o resumo vale; nome de página de equipe nunca vira contato. Recomendado registrar o teste
  de legítimo interesse da prospecção pela rede. *(Revisão 26/10: o texto não é guardado em lugar nenhum; ele vai ao
  Claude da pessoa, pela assinatura dela.)*
- **Ritmo por site:** o lote do aprofundamento pode bater 20 páginas de um site pequeno ao mesmo tempo — `Crawl-delay`
  respeitado e lote menor quando existir. *(Revisão 26/10: resolvido por regra — uma página por vez em cada site.)*
- **O crawl4ai está em lançamento:** preço e créditos podem mudar; `/site` e `/scan` fechados. *(Revisão 26/10: não se
  aplica ao código aberto; a versão fica fixa em v0.9.5.)*

*(Revisão 26/10.)* **Os riscos novos:**

- **A cota da assinatura é a mesma da conversa.** Ela acabou uma vez na 8.0. Se acabar no meio, a leitura para (a fila
  guarda) e a conversa também fica sem cota até ela voltar. A 1ª leitura de uma rede como a da dona consome ~US$ 35–50
  equivalentes com o Sonnet (estimativa da prova), e o Haiku na home volta como decisão se a cota apertar. O plano de
  assinatura do time e a cota dele são medidos na 13.0.
- **O computador ligado e sem suspender** durante a leitura. Fechar a tampa do notebook suspende. Computador desligado é
  pausa, não falha, mas a análise anda mais devagar. Pedir ao sistema que não suspenda enquanto o leitor trabalha fica
  para medir na 12.0.
- **O IP de quem lê e o WAF.** Os sites veem o IP da Luby ou o de casa: um 429 ou um IP segurado (visto na Pipefy) pode
  bloquear aquele site por um tempo, inclusive para o navegador da pessoa. A regra de uma página por vez por site e o
  recuo no 429 reduzem o risco; a taxa de `bloqueado` é medida na 13.0.
- **A rede interna.** No computador, um endereço que aponta para a rede da empresa seria lido e o texto iria ao banco.
  A conferência de IP é obrigatória, inclusive nos redirecionamentos que o navegador segue.
- **Uma atualização do Claude Code mudar a saída do `claude -p`.** O adaptador tem teste; a versão do crawl4ai fica fixa.
  A do Claude Code não é nossa: a conferência antes de cada análise (12.0) roda um teste curto do adaptador.
- **Mac não testado.** A prova foi só no Windows. O código é portável desde a 9.0, mas a prova no Mac é da 13.0.
- **A instalação.** ~1 GB por pessoa, uma vez. Os problemas da prova (caminho longo no Windows, navegador corrompido
  pelo `crawl4ai-setup`, RAM alta) viram conferência automática. Quem não é técnico talvez não tenha Python nem Node: o
  instalador os traz.
- **O segredo no computador.** O `LI_PUSH_SECRET` (que também abre as edges do LinkedIn) passa a viver na memória de um
  processo de longa duração em vários notebooks. Ele já passava pela conversa nas receitas de hoje; aqui ele nunca vai a
  arquivo, e a edge fina só repassa as RPCs da leitura.
- **O que vai ao Claude da pessoa.** O texto das páginas vai ao Claude pela assinatura pessoal. Na nuvem, o
  aprofundamento usava `data_collection: deny` (a home não, por decisão da dona). Nos planos pessoais, o uso das conversas
  para treinar modelos depende de uma opção da conta de cada pessoa — a conferir na 12.0 e a levar à dona.
- **Dois leitores e a mesma empresa.** Com um leitor por análise, duas análises podem querer a mesma empresa; a trava por
  empresa já segura (`mesma_empresa_em_voo`) e uma espera a outra. Provado nas suítes da 9.0.

### Conformidade com rules

`.claude/rules` não existe. Valem o `CLAUDE.md` da raiz (MCP só em `pbvjsixlqnuzcnqahbxu`, `dry_run` antes de mutar,
segredo fora de arquivo, nunca CSV inline) e o `conexoes/CLAUDE.md` (a fronteira: **ler o site nunca usa a sessão de
ninguém**). Desvio: o jev sem `deny`, decidido pela dona e restrito à home. *(Revisão 26/10: o desvio some com o jev. A
fronteira continua — o leitor local não usa sessão de LinkedIn nenhuma. "Segredo fora de arquivo" vale também no
computador: o leitor recebe o segredo por variável de ambiente. O `dry_run` antes de mutar vale para as migrations e para
as RPCs; a leitura em si é autorizada pelo "sim" da etapa 5, como na nuvem.)*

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
- *(Revisão 26/10.)* [`revisao-leitura-local.md`](revisao-leitura-local.md) e [`prova-leitura-local/`](prova-leitura-local/README.md)
  (`probe_crawl.py`, `probe_lote.py`, `probe_llm.mjs`, `probe_deep_llm.mjs`); `edge-functions/ob-cx-site/index.ts` (v12,
  md5 `b6ff37de…` — o código do leitor); `043_ob_cx_site.unit.test.mjs` e `043_ob_cx_site.mutantes.mjs`; os CHECKs e o
  worker em `040_ob_cx_site_schema.sql`, `041b_ob_cx_site_review_schema.sql`, `042e_ob_cx_site_review_3_0.sql` e
  `044b_ob_cx_site_resumo.sql`; o estado atual do `apply` em `045d_ob_cx_site_review_5_0.sql`; o kick em
  `044d_ob_cx_site_review_4_0.sql`; o retomar em `054_ob_cx_site_retomar.sql`.
- *(Revisão 26/10.)* A criar: o leitor local no plugin (o leitor Node, o servidor Python, o adaptador — caminho exato na
  9.0), `edge-functions/ob-cx-site-local/index.ts`, as migrations a partir da `056`, as suítes novas e os registros
  `INTEGRACAO-site-9-0.md` … `INTEGRACAO-site-12-0.md` e `VALIDACAO-site.md`.
