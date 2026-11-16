# Tarefa 9.0: O leitor local da home e a nuvem desligada

> **Revisão de 26/10.** Esta tarefa substitui a antiga 9.0 ("Rodada de validação no plano gratuito"), que virou a
> [`13_task.md`](13_task.md). É a primeira tarefa da revisão aprovada pela dona ([`revisao-leitura-local.md`](revisao-leitura-local.md)):
> a leitura do site sai da nuvem e vai para o computador de quem roda a skill.

## Visão geral

A decisão da home passa a ser feita **no computador** de quem roda a análise. O leitor local é a própria edge
`ob-cx-site` v12, rodando no Node da máquina, com as três pontas trocadas: o crawl4ai Cloud vira um **servidor local do
crawl4ai** (Python, só em `127.0.0.1`), o OpenRouter vira um **adaptador do `claude -p`** (o Claude Code da pessoa, com o
Sonnet) e o banco passa a ser falado por uma **edge fina nova, `ob-cx-site-local`**.

A tarefa também traz as migrations sem as quais o leitor não grava (as fontes de custo novas e **um leitor por análise**)
e **desliga a nuvem** — a edge `ob-cx-site` passa a responder 410 e o cron `ob_cx_site_poll` sai —, com o "sim" explícito
da dona no momento e **antes da integração**, para não haver dois leitores na mesma fila.

O aprofundamento roda pelo mesmo código desde já, mas só é calibrado e provado na 10.0. A skill que liga o leitor é da
12.0: aqui ele é ligado à mão. O código é portável para Windows e Mac; o teste no Mac é da 13.0.

<skills>
### Conformidade com skills

- `supabase`, `supabase-postgres-best-practices` — as migrations (CHECKs, o lease por rodada), a edge fina, o cron que sai.
- `verification-before-completion`.
</skills>

<requirements>
- **Reaproveitar o código testado, não reescrever.** O leitor carrega o arquivo da edge v12 (md5 `b6ff37de…`) como o
  harness da `043` carrega (import remoto trocado, `Deno` global, `createClient` e `fetch` substituídos). Mudança no
  código da edge fica nas bordas e é provada por diff e pela `043`.
- O leitor **nunca** tem a service role. Ele fala com o banco **só pela edge fina**, com um **segredo próprio dela**
  (ex. `CX_SITE_LOCAL_SECRET`, header próprio): **não** o `LI_PUSH_SECRET`, que também abre as edges que enviam no
  LinkedIn e ficaria num processo de longa duração em notebooks do time (decisão da sessão principal, 26/10 — ponto 6 do
  relatório da reescrita). O segredo mora no Vault (a skill o lê dali) e no ambiente da edge; o leitor o recebe por
  variável de ambiente — **nunca em arquivo nem em log**. Registrar em `CREDENCIAIS.md` na 12.0.
- `robots.txt` pela **nossa** regra (RFC 9309, falha fechada, o código da edge). O `check_robots_txt` do crawl4ai fica
  **desligado**: ele libera a leitura quando o robots falha.
- **Nenhum pedido a IP de rede interna**, loopback ou link-local (IPv4 e IPv6), nem nos redirecionamentos que o navegador
  segue. A empresa fica `fora_do_ar` com o motivo `destino_interno`, como hoje para o host interno.
- **Uma página por vez em cada site**, com intervalo e o `Crawl-delay`; o paralelismo só entre empresas diferentes. O
  paralelismo é do leitor, nunca o `MemoryAdaptiveDispatcher` do crawl4ai.
- O texto da página **nunca** vai para log, resposta, estado local, banco ou bucket. No banco vai só o que já vai hoje:
  a decisão com os trechos curtos conferidos e o endereço.
- A IA pelo `claude -p` em **modo restrito**, com o **Sonnet** (decisões A e B da dona), o **mesmo prompt do banco** e a
  **mesma conferência** (`montarDecisao` + `decisaoErro`; no deep, `montarResumo`).
- **Configuração para tudo e avisa:** cota do Claude esgotada, Claude Code sem login ou ausente, navegador quebrado,
  versão errada do crawl4ai. A fila guarda onde parou.
- **Um leitor por análise** (decisão H): o lease deixa de ser um só no sistema inteiro; a trava por empresa não muda.
- **Desligar a nuvem só com o "sim" explícito da dona no momento**, e antes da integração (decisão D). Apagar a edge, o
  bucket e a chave **não** é desta tarefa: é gesto dela, depois da 13.0.
- **Não anunciar a 0.7.1 ao time** (decisão D): depois desta tarefa, a skill 0.7.1 não tem quem leia os sites.
- Portável no código: Windows e Mac (caminhos, executáveis, processo, fim de linha).
- Toda função viva mudada com **guarda de md5 e prova reversa**; migration espelhada em `0NN_*.sql` (a numeração segue da
  `056`); RPC nova com `p_dry_run boolean default true` no fim.
</requirements>

### Herdado da prova de 26/10 ([`revisao-leitura-local.md`](revisao-leitura-local.md) §3; scripts em [`prova-leitura-local/`](prova-leitura-local/README.md))

- **A máquina da prova:** Windows 11, Python 3.12, 15,7 GB de RAM, vídeo integrado, sem Ollama e sem Docker. Instalação:
  a tag **v0.9.5** em `C:\dev\crawl4ai\repo` e o ambiente Python em `C:\dev\crawl4ai\venv` (**708 MB**), mais o Chromium
  do Playwright (~300 MB).
- **Caminho longo:** na pasta temporária da sessão, a instalação falhou — o Windows sem "caminho longo" recusou um
  arquivo da `litellm` com mais de 260 caracteres. **Instalar sempre num caminho curto.**
- **O navegador:** o `crawl4ai-setup` reinstala o navegador à força (`--force --with-deps`), levou mais de 10 min e,
  interrompido, deixou o navegador corrompido. **Usar `playwright install chromium`, sem `--force`**, e conferir o
  navegador antes de começar (o instalador é da 12.0; a conferência do leitor é desta tarefa).
- **A home:** Luby, Pipefy e Softplan em **~1 min no total**, em série, contando a abertura do navegador; Markdown de 15,6
  a 31,9 mil caracteres; **nenhum crédito**.
- **O paralelismo:** a `BFSDeepCrawlStrategy` e o `arun_many` **travaram** (5 páginas e depois nada, até o limite de 5 min)
  porque o `MemoryAdaptiveDispatcher` pausa com a RAM acima de 90% e só volta abaixo de 85% — a máquina estava em 91,7%.
  Com o `SemaphoreDispatcher`, a home e mais 19 páginas da Luby saíram em **1,6 s + 6,2 s**.
- **O ritmo por site:** 4 páginas ao mesmo tempo no mesmo site — a Pipefy devolveu **429 em 11 de 19** e depois **segurou o
  IP**, inclusive na home (a nuvem não via isso: a rede era a do provedor). **Uma página por vez, com 1,5 s de intervalo:**
  Softplan **19 de 19 em 46 s**.
- **O texto:** o Markdown "bruto" traz o **menu do site** no começo de cada página (~80 linhas só de link). Com o
  `PruningContentFilter` → `fit_markdown`, o texto ficou limpo (43 linhas de link em 827). Tirar o menu do HTML
  (`excluded_tags`) **some com os links** que escolhem as páginas: **os links vêm da página inteira e o texto do filtro**.
  JavaScript ligado ou desligado muda os links (47 × 16 na Softplan): **calibrar nesta tarefa**.
- **O robots do crawl4ai libera na falha:** o `RobotsParser.can_fetch` (`crawl4ai/utils.py`) diz "pode ler" quando o
  robots demora mais de 2 s, responde 5xx ou a conexão cai; no Python < 3.14, o curinga é um remendo sobre o
  `urllib.robotparser` e a regra mais longa não é garantida.
- **O `claude -p` (v2.1.296):** sem ferramentas (`--tools ""`), sem MCP (`--strict-mcp-config`), sem sessão salva
  (`--no-session-persistence`), `--setting-sources user`, prompt de sistema curto, `--json-schema` = o `DECISAO_SCHEMA` da
  edge, a resposta no `structured_output`. Pelo login da assinatura: o `--bare` exige chave de API e não serve. A entrada
  é o **mesmo prompt do banco** (`ob_cx_site_home_v2`, md5 `a319bdcd…` conferido), as 3 ofertas ativas, o cadastro e a
  página; a saída passou pela mesma conferência da edge.
- **Sonnet:** 3/3 com decisão, nenhum trecho descartado, validador do banco ok, **igual à nuvem nas 3** (Pipefy e Softplan
  "bom alvo = sim"; Luby concorrente), **5–17 s** por empresa. **Haiku:** 6/6 com decisão, 17–19 s, mas **mudou de ideia
  na Softplan** entre duas chamadas iguais.
- **A cota:** o `claude -p` informa o **equivalente em API** de cada chamada — não é cobrado, mas consome a cota. Por home,
  Sonnet ~US$ 0,05–0,085 (a 1ª chamada grava o cache do prompt e das ofertas; as seguintes leem). O `claude -p` também
  chama o Haiku por dentro, com consumo pequeno.
- **A rede interna é risco novo:** na nuvem, um site que aponta para `192.168.x.x` não alcançava nada; no computador,
  alcançaria a rede da empresa, e o texto iria para o banco.

### Herdado da 8.0 e das decisões da dona

- **A skill 0.7.1 chama o `ob_cx_site_kick()`** depois do `start` e a cada volta do usuário (CX-182). Com a edge em 410, o
  kick chama uma edge que não faz nada — inofensivo, mas é a 11.0 que o muda. Até a 0.8.0 (12.0), ninguém roda a 0.7.1 em
  rede real.
- **O cron era o relógio da purga** (CX-125, M2 do review da 4.0). Sem ele, o que vencer no bucket `cx-sites` fica até
  alguém purgar — inclusive os 2 arquivos da `46d046ef` previstos para a purga de **28/10 07:45 UTC**
  ([`INTEGRACAO-site-8-0.md`](INTEGRACAO-site-8-0.md)). Por isso a edge fina tem a ação `purga` (a mesma de hoje) e o
  leitor a chama no fim de cada `poll`, até a 10.0 esvaziar o bucket.
- **A reserva em dinheiro do site continua até a 11.0:** a claim ainda reserva `home_reserva`/`deep_reserva` do teto da
  rodada e o `apply` a devolve com custo 0. A rodada de teste usa um teto que cubra a reserva.
- **Encerrar rodada de teste é gesto da sessão principal**, com o "sim" da dona (o encerramento é por `UPDATE`).

## Subtarefas

> **Estado (26/10):** 9.1–9.7 e 9.9 feitas — registro em [`INTEGRACAO-site-9-0.md`](INTEGRACAO-site-9-0.md), contratos
> `CX-185`–`CX-195` no README. **9.8 feita em 27/10 às ~02:50 UTC** pela sessão principal, com o "sim" da dona no
> momento (registro no INTEGRACAO §6). Falta a 9.10.

- [x] 9.1 **Terreno e guarda:** md5 dos corpos vivos que esta tarefa muda (`ob_cx_site_claim`, `_has_work`,
  `_worker_release`, `_kick`, `_apply`) e dos CHECKs de `ob_cx_site_calls`; o md5 da edge publicada contra o arquivo v12
  (`b6ff37de…`); a fila do site (quantos jobs em voo — tem de ser zero na hora de desligar a nuvem); as rodadas abertas.
  **E o retrato das leituras da nuvem, antes de qualquer releitura:** os **códigos** de cada linha de `ob_cx_sites` lida
  pela nuvem (situação, bom alvo valor/confiança/motivo, concorrente, potencial cliente, setor, aprofundar, modelo; do
  resumo, a aderência por oferta e o número de ganchos) — **nunca trecho, fato nem texto** — em
  `leituras-nuvem-26-10.json`, com o md5 do arquivo. É a base da comparação da 13.0: depois de um `ob_cx_site_reler`, a
  decisão da nuvem some do cache. A integração (9.10) usa empresas **sem** leitura válida, ou relê só depois do retrato.
- [x] 9.2 **O servidor local do crawl4ai** (Python, só em `127.0.0.1`, v0.9.5 fixa): as rotas que a edge usa (`/scrape` e
  `/scrape/batch`), com a resposta no formato que `c4Scrape`, `c4Lote` e `classificarC4` já entendem (custo 0); o
  `AsyncWebCrawler` com o paralelismo do leitor; **uma página por vez em cada site**, com intervalo e o `Crawl-delay` quando
  maior; o texto do `fit_markdown` e os links da página inteira; o JavaScript calibrado; `CacheMode.BYPASS` e a pasta de
  trabalho do crawl4ai e do navegador na pasta temporária do leitor; `CRAWL4AI_NO_CLOUD_NOTICE=1`; o `check_robots_txt`
  desligado; navegador quebrado ou versão errada = configuração (para tudo), nunca "site fora do ar".
- [x] 9.3 **A conferência do IP de destino:** o endereço resolvido e conferido antes de cada pedido do leitor (robots,
  endereço, páginas) e em cada pedido que o navegador faz, inclusive os redirecionamentos. Rede privada, loopback e
  link-local (IPv4 e IPv6) não são lidos (`fora_do_ar`, `destino_interno`). O DNS que muda entre a conferência e o pedido
  (rebinding) é testado; se não der para fechar, vira limite escrito no README.
- [x] 9.4 **O adaptador do `claude -p`** (no lugar de `fetch(OPENROUTER)`): as flags da prova; o mesmo prompt pela
  entrada; o `structured_output` como conteúdo; o modelo real (`modelUsage`) como `modelo_usado`; os tokens de `usage`; US$
  0 e o equivalente em API (`total_cost_usd`); o modelo vindo da configuração do leitor (Sonnet), não do `prompt_configs`.
  Cota esgotada, sem login ou CLI ausente → configuração (o disjuntor, com motivos novos — lista fechada nesta tarefa);
  fora do esquema ou sem lastro → a falha daquela empresa (a mesma nova tentativa com nota de hoje); demora → passageiro.
  O executável achado no Windows e no Mac.
- [x] 9.5 **O leitor Node:** carrega a edge v12 como o harness da `043` e troca as três pontas (`fetch` de
  `api.crawl4ai.com` → o servidor local; de `openrouter.ai` → o adaptador; `createClient` → o cliente da edge fina;
  `storage` → recusa o upload: nada sobe ao bucket, e a regra da pasta temporária fecha na 10.0). Linha de comando
  `--round <id>`; `poll {round_id}` em laço até a rodada não ter trabalho ou parar por configuração; o RPC
  `ob_cx_site_kick` vira o próprio laço; `CRAWL4AI_SIMULTANEAS` = empresas em paralelo; estado local só com contadores;
  sai soltando o lease; a pasta temporária limpa na partida (sobra de um leitor que morreu). Um servidor local por
  computador e um leitor por análise (o arranjo fecha aqui). Onde o código mora (no plugin, ao lado da skill) e como a
  `043` passa a apontar para ele fecham aqui (techspec, decisão 8). **O runtime do leitor** (ponto 9 do relatório da
  reescrita): a pessoa não técnica provavelmente não tem Node nem Python. Escolher, e registrar com o motivo, o que o
  instalador da 12.0 consegue trazer **sem administrador no Windows e no Mac**. O **Deno** (binário único, o runtime da
  própria edge, sem o shim) é candidato natural; o Node portátil é o outro. A `043` segue no Node da máquina de
  desenvolvimento.
- [x] 9.6 **A edge fina `ob-cx-site-local`:** `claim`, `apply`, `release`, `insumos` (os prompts e as ofertas ativas, que
  a edge lia por `sb.from`) e `purga` (a de hoje, enquanto o bucket existir). `POST` + `x-li-secret` (falha fechada,
  `secret_ausente` × `secret_lookup_failed`) *(feito com o segredo **próprio** `CX_SITE_LOCAL_SECRET` no header
  `x-cx-site-local`, como mandam os requisitos — CX-188)*, `verify_jwt=false`, só repassa, logs só com contadores. Publicada pelo MCP e
  espelhada em `edge-functions/ob-cx-site-local/index.ts`.
- [x] 9.7 **As migrations** (a partir da `056`): as fontes novas em `ob_cx_site_calls` (os CHECKs `_fonte_check`,
  `_fonte_campos_check` e `_tokens_check`; a coluna do equivalente em API), na lista de fontes do `ob_cx_site_apply` e no
  `ob_cx_cost_daily`; **um leitor por análise** (`ob_cx_site_worker` por rodada; `ob_cx_site_claim`, `_has_work`,
  `_worker_release` e `_kick` com o lease da rodada). Cada função viva com guarda de md5 e prova reversa; `dry_run`
  primeiro.
- [x] 9.8 **Desligar a nuvem** (decisão D) — **com o "sim" explícito da dona no momento**, depois da 9.7 e antes da 9.10:
  a edge `ob-cx-site` publicada como stub que responde **410 `desligada`** (o espelho no repo; a v12 guardada como
  registro, no arranjo da 9.5) e o cron `ob_cx_site_poll` fora. Conferir: zero job em voo no momento; o kick seguinte cai
  no 410 sem efeito; o cron fora de `cron.job`.
- [x] 9.9 **Suítes:**
  - a Node `043` verde **contra o arquivo** e **contra o leitor**, com os 131 mutantes;
  - **casos novos:** os adaptadores; a cota esgotada (configuração); o navegador quebrado; a rede interna (privado,
    loopback, link-local, IPv6, redirecionamento do navegador, rebinding); a RAM alta que não trava; o 429 por site
    (passageiro, com recuo, uma página por vez); nada subindo ao bucket;
  - a suíte da edge fina (falha fechada, só repassa);
  - as suítes SQL das migrations (fontes novas aceitas e as antigas ainda válidas; dois leitores em duas rodadas andando
    juntos; a mesma empresa nunca em voo duas vezes);
  - de novo, do arquivo: `040`, `042`, `044`, `045`, `054` e `006`.
- [ ] 9.10 **Integração:** uma rodada de teste com **poucas empresas da rede da dona**, no computador dela (Windows), com o
  leitor ligado à mão. Conferir: as decisões passando no validador do banco; as linhas de `ob_cx_site_calls` com as fontes
  novas, US$ 0, tokens e o equivalente em API; o tempo por empresa (`duracao_ms`); a pasta temporária vazia no fim; nada de
  página em log. **Encerrar a rodada no fim** — o encerramento por `UPDATE` é gesto que a sessão principal roda com o
  "sim" da dona. Registro em `INTEGRACAO-site-9-0.md`.

## Detalhes de implementação

`techspec.md`, nas partes marcadas *(revisão 26/10)*: § "Visão dos componentes" (os componentes da revisão 2), § "Fluxo",
§ "Principais interfaces" (a edge fina, o leitor e o adaptador), § "Modelos de dados" (`ob_cx_site_calls` e
`ob_cx_site_worker`), § "Pontos de integração" (o leitor local, com os achados da prova), § "Abordagem de testes" e as
decisões 8–14.

## Critérios de sucesso

- A `043` verde contra o arquivo e contra o leitor, com os mutantes; os casos novos verdes.
- Na integração, as empresas da rodada de teste decididas no computador da dona: **US$ 0** em `ob_cx_site_calls`, com
  tokens e o equivalente em API; as decisões aceitas pelo validador do banco; nenhum texto de página fora do computador;
  a pasta temporária vazia no fim.
- A nuvem desligada (410 + cron fora) com o "sim" da dona registrado, e nenhum segundo leitor na fila.
- Dois leitores em duas rodadas andando juntos, sem a mesma empresa em voo duas vezes (provado nas suítes).
- O código roda nos caminhos e executáveis do Windows e do Mac (provado no Windows; o Mac na 13.0).

## Testes da tarefa

- [x] Testes unitários — Node `043` (arquivo e leitor) com os mutantes e os casos novos; a suíte da edge fina; as suítes
  SQL das migrations novas e as da feature, do arquivo, com o md5 em `query_logs`.
- [ ] Testes de integração — a rodada de teste no computador da dona, auditada por `ob_cx_site_calls` e pelo estado da
  rodada.
- [ ] Testes E2E — não se aplica (13.0).

## Arquivos relevantes

- [`revisao-leitura-local.md`](revisao-leitura-local.md), [`prova-leitura-local/`](prova-leitura-local/README.md)
  (`probe_crawl.py`, `probe_lote.py`, `probe_llm.mjs`), `techspec.md`
- `edge-functions/ob-cx-site/index.ts` (v12), `043_ob_cx_site.unit.test.mjs`, `043_ob_cx_site.mutantes.mjs`
- `040_ob_cx_site_schema.sql` e `042e_ob_cx_site_review_3_0.sql` (os CHECKs de `ob_cx_site_calls`),
  `041b_ob_cx_site_review_schema.sql` (`ob_cx_site_worker`), `045d_ob_cx_site_review_5_0.sql` (o `apply` atual),
  `044d_ob_cx_site_review_4_0.sql` (o kick), `046_ob_cx_site_cron.sql` (o cron que sai)
- **Criados:** o leitor local (o leitor Node, o servidor Python, o adaptador — no plugin, caminho a fechar),
  `edge-functions/ob-cx-site-local/index.ts`, as migrations `056`+ e as suítes delas, os casos novos da `043`,
  `INTEGRACAO-site-9-0.md`
- **Alterados:** `edge-functions/ob-cx-site/index.ts` (o espelho do stub 410), `../../README.md` (contratos `CX-NN` novos e
  Dívidas)
