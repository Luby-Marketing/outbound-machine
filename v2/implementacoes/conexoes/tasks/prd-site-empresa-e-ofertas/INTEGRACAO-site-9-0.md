# Integração da 9.0 — o leitor local da home e a nuvem desligada (26/10/2026)

Registro da tarefa [`09_task.md`](09_task.md). **Sem dado pessoal neste registro**: nenhum nome de pessoa, nenhum trecho de
página; as empresas citadas são as da prova pública da revisão (Luby, Pipefy, Softplan…) e o resto sai do banco em contagens
e códigos.

Estado: **9.1–9.7 e 9.9 feitas; a 9.8 (desligar a nuvem) espera o "sim" da dona na sessão principal; a 9.10 (a rodada de teste
no computador dela) vem depois.** As seções 6 e 7 ficam para esses dois passos.

## 1. Terreno (9.1)

Conferido em 26/10, antes de qualquer migration desta tarefa:

| O que | Antes | Fonte |
|---|---|---|
| `ob_cx_site_claim` | `54c9920a8d67d3942f0b855a80578488` | `md5(prosrc)`; guarda da `056b` |
| `ob_cx_site_worker_release` | `b718e27c0a3641465e5b2c9a1dc49023` | idem |
| `ob_cx_site_apply` (v8) | `2ae5fdf1fdbf3abf65ac3056eb15c391` | guarda da `056c` |
| `ob_cx_site_has_work` · `ob_cx_site_kick` | `688038f2…` · `f6c63aa2…` — **não mudaram** (abaixo) | `040` (caso 36) |
| CHECKs de `ob_cx_site_calls` | `_fonte_campos_check` `cc103a28…`, `_fonte_check` `5efce14a…`, `_tokens_check` `60320462…` (os da `042e`) | `md5(pg_get_constraintdef)`; guarda da `056` |
| `ob_cx_cost_daily` | `1b1bd4d6e89e5d41e047527a96b5753b` | `md5(pg_get_viewdef)`; guarda da `056c` |
| A edge `ob-cx-site` publicada | **v12**, `b6ff37dea3390d6dfd66877e1a20a404` = `edge-functions/ob-cx-site/index.ts` = `v12-nuvem.ts` | `functions download` + md5 |
| A fila do site | **0 job em voo**; `feito` 281, `falhou` 10, `cancelado` 2; nenhuma rodada com `has_work` | `ob_cx_site_jobs`, `ob_cx_site_has_work` |
| Rodadas abertas | 6, todas de teste e paradas: `46d046ef` e `1582a91a` (`copy`), `5ff0afc0` (`triada`), `500406c5` e `c228c39f` (`pontuada`), `70d52cec` (`revisao1`) — nenhuma lendo site | `ob_cx_rounds` |

**O retrato das leituras da nuvem** (antes de qualquer releitura): [`leituras-nuvem-26-10.json`](leituras-nuvem-26-10.json) —
**84 leituras**, 89 linhas, 82.426 bytes, md5 **`053bbeac0a6cec93c7a0fcd9f9408165`**, tirado às 20:30 UTC. Só códigos e contagens
por `company_slug`: situação, a decisão em código (setor, vende, público, potencial cliente, concorrente, setor regulado, idioma,
países, nº de sinais de legado, bom alvo valor/motivo/confiança, descartados e ajustes), aprofundar, o modelo da home e do resumo e,
do resumo, a aderência por oferta e o nº de ganchos. **Nenhum trecho, fato, motivo livre, URL ou texto.** É a base da comparação da
13.0.

**Por que o `has_work` e o `kick` não mudaram** (a 9.7 os listava): o `has_work` é a regra do trabalho pendente e nunca leu o
worker. O `kick` lê `ob_cx_site_worker where lease_ate > now()` — depois da `056b` a mesma frase lê a tabela **por rodada**: com
qualquer leitor local segurando uma análise, o kick devolve `worker_em_voo` e não chama a nuvem. É o certo até a 9.8 (depois dela, a
nuvem responde 410) e a 11.0 reescreve o kick. Mudar o corpo agora seria mexer numa função viva sem ganho.

## 2. O que foi construído

**Onde mora o leitor:** `plugins/outbound-campaigns/skills/campanha-conexoes/leitor/` — um lugar só, ao lado da skill que o vai
ligar (12.0).

| Arquivo | O que é |
|---|---|
| `ob-cx-site.ts` | a edge **v12 com as bordas do modo local** (`OB_CX_SITE_LOCAL=1`). `diff -u v12-nuvem.ts ob-cx-site.ts`: **22 trechos, +99/−22 linhas**, todos de borda — o segredo e o header próprios, a rodada obrigatória, os códigos `leitor_*`/`claude_*` nas listas de configuração e de passageiro, o `error.code` do adaptador lido antes do `classifyOpenRouter`, a recusa da rede do leitor = `fora_do_ar`/`destino_interno` (no endereço e no robots), `localizar()` (as fontes `local_*`/`claude_code_site_*`, US$ 0, sem créditos, com o equivalente), a purga e o kick que viram o laço do leitor |
| `carregar.mjs` | carrega o `ob-cx-site.ts` como o harness da `043`: o import remoto trocado, `Deno` global, o `createClient` do cliente fino |
| `rede.mjs` | o roteador do `fetch`: `api.crawl4ai.com` → o servidor local (só `/scrape` e `/scrape/batch`, sem a chave, com o cabeçalho próprio); `openrouter.ai` → o adaptador; o resto (robots, endereço) pela **conferência do IP** e por `node:http(s)` com o `lookup` **preso no IP conferido** (o rebinding fecha) |
| `destino.mjs` · `destino.py` | a conferência do IP — as **mesmas tabelas** nos dois (IPv4 e IPv6: privado, loopback, link-local, CGNAT, multicast, reservados, NAT64 e 6to4 com o IPv4 embutido; portas 80/443/8080/8443); qualquer IP interno na resposta do DNS recusa |
| `adaptador-claude.mjs` | o `claude -p` no lugar do OpenRouter: `--tools "" --strict-mcp-config --no-session-persistence --setting-sources user --safe-mode`, prompt de sistema curto, `--json-schema` = o esquema da edge, a página pelo **stdin**; o `structured_output` como conteúdo, o modelo real do `modelUsage`, os tokens do `usage`, US$ 0 e o `total_cost_usd` como **equivalente em API**; o ambiente do filho **sem segredos** (`CX_SITE_LOCAL_SECRET`, `OB_CX_*`, `LI_PUSH_SECRET`, `SUPABASE_*`); o prazo mata o processo (`taskkill /T` no Windows) |
| `cliente-fino.mjs` | o `createClient` do leitor: `claim` (UMA rodada, gravando), `apply`, `release` e os insumos (os 2 prompts + as ofertas) pela edge fina; qualquer outra RPC ou tabela é recusada; o Storage **recusa** o upload (nada sobe ao bucket) |
| `servidor_crawl4ai.py` | o servidor local do crawl4ai **0.9.5** (aiohttp, só `127.0.0.1`, Host exato e cabeçalho próprio): `/saude`, `/scrape`, `/scrape/batch` (NDJSON), `/encerrar`; um **proxy por vaga** confere o IP de **cada pedido do navegador** (redirecionamentos, imagens, scripts) e conecta no IP conferido; **uma página por vez em cada site** com 1,5 s de intervalo e o 429 segurando o site (recuo 60 s); paralelismo só entre sites (vagas, padrão 4); `fit_markdown` + os links da página inteira; `check_robots_txt` desligado; versão errada ou navegador quebrado = **configuração**; um servidor por computador (a porta primeiro), sai sozinho ocioso (15 min) ou por `/encerrar`, com trava de saída |
| `leitor.mjs` | a linha de comando: `node leitor.mjs --round <uuid> [--simultaneas 4] [--modelo sonnet]`; o segredo por `CX_SITE_LOCAL_SECRET`; a trava da análise neste computador; a pasta temporária da rodada limpa na partida e no fim; o estado local **só com contadores** (lista fechada de chaves); a conferência do segredo antes de tudo; o servidor reaproveitado ou subido (`python -I -B`, ambiente sem segredos); o laço `poll` até não ter trabalho ou parar por configuração; códigos de saída 0/2/3/4/5/6 |

**A edge fina** [`ob-cx-site-local`](../../edge-functions/ob-cx-site-local/index.ts): **v2**, md5 `1de7596557aeca1ed27ad8872ec27f04`
= o arquivo (conferido pela CLI). `POST` + `x-cx-site-local`; sem o header, 401 **sem tocar no banco**; o banco confere o segredo
(`ob_cx_site_local_confere`, `secret_ausente` × `secret_lookup_failed`); ações `claim` (UMA rodada, gravando, `p_limit 1`, autor fixo
`ob-cx-site-local`), `apply`, `release`, `insumos`, `pendencia` (`ob_cx_site_leitor_estado`) e `purga`; log só com a ação, o status, o
tempo e contadores. A v1 caiu na `pendencia` (`permission denied` — o ajudante `ob_cx_site_pendencia` é fechado): virou a RPC
`ob_cx_site_leitor_estado` (`056d`) e a v2. Chamadas reais: sem header 401; segredo errado 401; o `LI_PUSH_SECRET` 401; `insumos` 200
(2 prompts, 3 ofertas); claim de rodada inexistente → `worker_ocupado`; `kick` 400; `pendencia` 200; `purga` 0.

**O segredo:** `CX_SITE_LOCAL_SECRET`, **gerado dentro do banco** (`vault.create_secret(encode(extensions.gen_random_bytes(32),
'hex'), …)`, 64 caracteres hex) e guardado **só no Vault** — o valor nunca passou pela conversa, por arquivo ou log. A edge fina não
tem cópia: confere o header pela RPC. `CREDENCIAIS.md` é da 12.0.

**As migrations** (md5 de `schema_migrations.statements` = arquivo nas quatro):

| Migration | Arquivo | md5 | O quê |
|---|---|---|---|
| `ob_cx_site_v9a_calls_local` | [`056`](../../056_ob_cx_site_local_calls.sql) | `cc0e3a18…` | a coluna `equivalente_api_usd`; as fontes `local_scrape`/`local_batch`/`local_robots` (sem créditos, modelo e tokens, US$ 0) e `claude_code_site_home`/`_deep` (modelo, US$ 0, tokens, o equivalente) nos 3 CHECKs; 2 CHECKs novos (`local_check`, `equivalente_check`) |
| `ob_cx_site_v9b_um_leitor_por_analise` | [`056b`](../../056b_ob_cx_site_local_leitor.sql) | `fa2db7cb…` | `ob_cx_site_worker` **por rodada** (a de uma linha virou `ob_cx_site_worker_v1_obsoleta`, fechada); a claim gravando exige a rodada (`rodada_obrigatoria`) e toma o lease **de cada rodada pedida**; o release solta as rodadas do worker. claim `54c9920a…` → `deaf7459…`, release `b718e27c…` → `d4335b9d…` |
| `ob_cx_site_v9c_apply_local` | [`056c`](../../056c_ob_cx_site_local_apply.sql) | `28f64a30…` | o `apply` **v9** (as fontes novas e o equivalente; a regra das tentativas não muda) `2ae5fdf1…` → `64311dae…`; `ob_cx_cost_daily` com `equivalente_api_usd` na última coluna; `ob_cx_site_local_confere(text)` (só `service_role`) |
| `ob_cx_site_v9d_estado_do_leitor` | [`056d`](../../056d_ob_cx_site_local_estado.sql) | `d96f6bfb…` | `ob_cx_site_leitor_estado(uuid)` — a pendência, o `has_work`, se há leitor e até quando (só `service_role`) |

**A prova reversa** (no banco, nas três vivas): o corpo de agora com as trocas desfeitas dá **exatamente** o md5 de antes
(`54c9920a…`, `b718e27c…`, `2ae5fdf1…`), e o de antes com as trocas feitas dá o de agora.

**O runtime do leitor (o ponto 9 do relatório da reescrita)** — **Node 24 portátil**, com o motivo:

- é o runtime em que o código já foi testado (a `043` roda nele desde a 3.0); o leitor carrega a edge exatamente como a `043`;
- o `lookup` de `node:http`/`node:https` deixa **conectar no IP que foi conferido** — é o que fecha o rebinding nos pedidos do próprio
  leitor (robots, endereço). No Deno, o `fetch` não tem esse gancho (o `Deno.resolveDns` não é o resolvedor do `fetch`) e o código
  da edge chamaria `Deno.serve` ao ser carregado (abriria uma porta);
- o instalador da 12.0 traz o Node como o **zip/tar oficial** (nodejs.org) desempacotado na pasta do usuário — **sem administrador**, no
  Windows e no Mac. O **Python 3.12** é obrigatório (o crawl4ai é Python): a sugestão para a 12.0 é o **`uv`** (binário único, sem
  administrador, traz o Python e o ambiente). Caminho curto, sempre (o Windows sem "caminho longo" recusou a `litellm` na prova).

## 3. A calibração do JavaScript (9.2)

Onze homes reais (as da revisão + as da rede da dona já lidas pela nuvem), 4 vagas, sem intervalo; **só forma** (tempo, tamanho, nº de
links). Os resultados que decidiram:

| Configuração | Lidas | Observação |
|---|---|---|
| JS ligado, `load` + 1,0 s | 9/11 | `load` esperou até o limite de 30 s e perdeu 2 (`coamo`, `sochtek`: fontes e rastreadores que nunca terminam) |
| JS desligado | 9/11 | a SPA (`coamo`) sem texto nenhum; `franquiatech` bloqueada |
| JS ligado, `domcontentloaded` + 0,1 s | 10/11 e 11/11 em duas rodadas | perdeu `sochtek` numa; menos texto em `luby` e `spoton` que com 1,0 s |
| **JS ligado, `domcontentloaded` + 1,0 s** | **11/11** | mediana **9,8 s** por home com 4 ao mesmo tempo; mais links na `luby` (55 × 35) |

**Escolhido:** JS ligado, `domcontentloaded`, 1,0 s (`ESPERA_ATE`/`ATRASO_HTML_S` no servidor). ⚠️ A `coamo` (SPA) devolve ~330
caracteres mesmo com JS — fica `sem_conteudo` como na nuvem. Os processos de teste das duas primeiras rodadas (com `load`) **não
terminaram** depois de imprimir: daí a trava de saída do servidor (o navegador tem 20 s para fechar; o processo sai à força em 45 s), provada
pela `059/16`.

## 4. A prova mínima da cadeia real (9.4/9.5)

O leitor de verdade (`leitor.rodar`), o servidor de verdade (subido pelo leitor, Chromium), a conferência do IP com o DNS real e o
**`claude -p` de verdade (Sonnet, a assinatura da dona)** em **2 homes públicas** (Luby e Pipefy), `--simultaneas 2`. **Só a edge fina
foi falsa** (nenhuma rodada real tocada): entregou as 2 homes, os **mesmos insumos do banco** — o prompt `ob_cx_site_home_v2` do
arquivo `042d` (md5 `a319bdcd…` = `prompts`) e as 3 ofertas ativas, conferidas campo a campo contra o banco
(`md5(to_jsonb(o)::text)` igual nas 3) — e guardou o `apply`.

| | Pipefy | Luby |
|---|---|---|
| Desfecho | `concluido` / `lido` | `concluido` / `lido` |
| Decisão (códigos) | setor `software_produto`, vende `produto_proprio`, potencial cliente **sim**, concorrente não, bom alvo **sim** (`setor_da_oferta`, alta), aprofundar | setor `servicos_de_ti`, vende `servico`, potencial cliente não, **concorrente sim**, bom alvo **não** (`concorrente`, alta) |
| Igual à nuvem? | sim (a nuvem: Pipefy `sim`) | sim (a nuvem: Luby concorrente) |
| Página (`local_scrape`) | 5,7 s, US$ 0, sem créditos | 8,0 s |
| IA (`claude_code_site_home`) | 15,9 s; US$ 0; **equivalente US$ 0,055114**; 10.560 tokens de entrada, 1.197 de saída (572 de raciocínio); modelo `claude-sonnet-5-5` | 14,7 s; **US$ 0,065858**; 13.116 / 1.224 (557) |
| Descartados pela conferência | 0 | 0 |

**30 s** para as 2 (em paralelo). O leitor saiu 0 (`sem_trabalho`); a pasta temporária da rodada e a trava sumiram; o estado com 27 chaves (só
contadores e códigos); o log do leitor só com `fim`/`parou_por`; o servidor encerrado por `/encerrar` (nenhum processo do Python
sobrou). **Equivalente em API desta prova: US$ 0,121** (+ US$ 0,0063 de uma chamada mínima do adaptador antes).

## 5. As suítes (9.9)

SQL, do arquivo, pelo envelope com o md5 (`query_logs` `%ARQUIVO md5%`/`%PLACAR%`, 26/10):

| Suíte | Placar | md5 do arquivo | Hora (UTC) |
|---|---|---|---|
| `056_ob_cx_site_local.test.sql` (**nova**) — as fontes novas aceitas e as antigas ainda válidas; o lease por rodada (dois leitores em duas rodadas andando juntos, a mesma empresa nunca em voo duas vezes, `rodada_obrigatoria`, o release que só solta as suas); o `apply` v9 com o equivalente; `ob_cx_cost_daily`; `confere`; `leitor_estado` | **16/16** | `1017e310c8faf6351ba36df1986d6ed8` | 21:47 |
| `044` (ajustada: a claim de purga pede a rodada; o lease pela linha da rodada) | **12/12** | `cc125146e9e0a782fcdcf8945f0ed6f7` | 21:51 |
| `042` (os md5 novos) | **19/19** | `0d3933a66846f7fd97104847d147b88c` | 21:51 |
| `006` (sem mudança) | **12/12** | `a01cdab44752ef8f11c5c1f3df0c77f8` | 21:51 |
| `045` (os md5 novos; o lease da rodada) | **17/17** | `7e177835333dc10aac094ad49ce03899` | 21:52 |
| `054` (os md5 novos) | **11/11** | `8c70b3902acb8c931a2b4fae02bbaf94` | 21:52 |
| `035` (o lease na linha da própria rodada, não na global) | **20/20** | `87b05dfe74cb3d24016bf0a3b1417919` | 21:55 |
| `040` (o worker por rodada nos casos 11–13; as 2 RPCs novas; o cron "se existir"; **e o que a 7.0 e a 8.0 deixaram de fora**: `ob_cx_site_celulas`, `ob_cx_site_trechos_celula` e a RPC `ob_cx_site_retomar` — a 1ª rodada desta revisão caiu no 36 por isso) | **36/36** (cron **presente**) | `62cbcd8b04c94fff0138c6a4036c91ac` | 22:10 |

Node e Python (na máquina da dona):

| Suíte | Placar | Mutantes |
|---|---|---|
| `043` **contra o arquivo** (o `ob-cx-site.ts` do plugin) | **90/90** (84 de antes + 85–90 do modo local) | **152/152** |
| `043` **contra o leitor** (`OB_CX_SITE_VIA=leitor`: o carregador e o roteador do leitor) | **90/90** | **152/152** — 151 pegos e o `m6` (o salto para IP interno seguido) **neutralizado pelo roteador** do leitor (conta como neutro) |
| `043` contra `v12-nuvem.ts` | 84/90 — caem só os 6 casos novos (esperado) | — |
| `057_ob_cx_site_local.unit.test.mjs` (**nova**, a edge fina + o stub 410) | **12/12** | **21/21** |
| `058_ob_cx_site_leitor.unit.test.mjs` (**nova**, o leitor: a conferência do IP com a paridade Node × Python, sockets reais com rebinding e a vítima em 127.0.0.2, o roteador, o adaptador com saídas gravadas do `claude -p` de verdade, o cliente fino, o carregador e o leitor de ponta a ponta) | **23/23** | **36/36** |
| `059_ob_cx_site_servidor.test.py` (**nova**, o servidor com o Chromium de verdade: as rotas, os códigos, o 429, a **rede interna pelo navegador**, o rebinding, a RAM em 95%, uma página por vez, a versão errada, o navegador quebrado, a pasta, o processo) | **16/16** | — |

**Fim de linha:** o git do Windows (com `core.autocrlf=true`, o desta máquina) entrega o plugin em CRLF. A `058` e a `043` contra o
leitor passaram **também** contra uma cópia do leitor inteira em CRLF (1.811 quebras no `ob-cx-site.ts`): 23/23 e 90/90.

## 6. Para a 9.8 — desligar a nuvem (com o "sim" da dona)

O roteiro preparado (a executar pela sessão principal, **só com o "sim" explícito da dona no momento**):

1. **Conferir na hora:** zero job em voo e nenhum lease — `select count(*) from ob_cx_site_jobs where claim_id is not null and
   lease_ate > now();` e `select count(*) from ob_cx_site_worker where lease_ate > now();` (às 22:20 UTC de 26/10: 0 e 0; o último
   disparo do cron foi 21:35 UTC; o próximo cai no minuto 35).
2. **Publicar o stub:** `deploy_edge_function` de `ob-cx-site` com o conteúdo de
   [`edge-functions/ob-cx-site/stub-410.ts`](../../edge-functions/ob-cx-site/stub-410.ts) como `index.ts` (`verify_jwt=false`; md5
   `7fe7d3487db85e40117ad22be30760b8`, 1.233 bytes — a sessão principal corrigiu o comentário em 26/10: a `OPENROUTER_API_KEY`
   **fica**, só a `CRAWL4AI_API_KEY` sai depois da 13.0; `057` de novo 12/12 e 21/21). Conferir pelo `get_edge_function` que o publicado = o arquivo; depois copiar o
   `stub-410.ts` sobre o `edge-functions/ob-cx-site/index.ts` (o espelho) — a v12 fica em `v12-nuvem.ts`.
3. **Tirar o cron:** a migration [`056e_ob_cx_site_sem_cron.sql`](../../056e_ob_cx_site_sem_cron.sql) (nome sugerido
   `ob_cx_site_v9e_sem_cron`; a guarda aborta se o cron não for o da 046 ou se houver job em voo) — o mesmo que
   `select cron.unschedule('ob_cx_site_poll');` (jobid 78). Conferir o md5 de `schema_migrations.statements` = arquivo.
4. **Conferir depois:** `select count(*) from cron.job where jobname = 'ob_cx_site_poll'` = 0; o kick sem trabalho devolve
   `sem_trabalho` sem chamar ninguém; a edge responde **410** — por SQL, sem o segredo passar pela conversa:
   `select net.http_post(url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-site', body := '{"action":"poll"}'::jsonb,
   headers := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', (select decrypted_secret from vault.decrypted_secrets
   where name = 'LI_PUSH_SECRET')));` e, segundos depois, `select status_code, content from net._http_response where id = <o id>;` →
   `410`, `{"ok":false,"erro":"desligada",…}`; nenhuma linha nova em `ob_cx_site_calls` nem mudança em `ob_cx_site_jobs`; a `040`
   de novo do arquivo (o placar diz `cron ausente`).
5. **A purga sem o cron** (quando precisar, antes da 10.0): `net.http_post` para a `ob-cx-site-local` `{"action":"purga"}` com o header
   `x-cx-site-local` lido do Vault **dentro do SQL** (`CX_SITE_LOCAL_SECRET`) — ou qualquer volta do leitor.

**Feito pela sessão principal em 27/10, com o "sim" da dona no momento** (pergunta "Posso desligar agora a leitura do site
pela nuvem?" → "Sim, pode desligar"):

| Passo | Resultado (UTC) |
|---|---|
| 1. Na hora | 02:46: 0 job em voo, 0 leitor ativo; último disparo do cron 02:35; `ob_cx_site_calls` 433 linhas (última 26/10 15:35), `ob_cx_site_jobs` 293 |
| 2. Stub publicado | `ob-cx-site` **v15** (versão da plataforma), `verify_jwt=false`; `functions download` = `stub-410.ts` = `7fe7d3487db85e40117ad22be30760b8`; o espelho `edge-functions/ob-cx-site/index.ts` copiado do stub (mesmo md5); a v12 segue em `v12-nuvem.ts` (`b6ff37de…`) |
| 3. Cron fora | migration **`ob_cx_site_v9e_sem_cron`**; `md5(statements)` = arquivo `056e` = `6b572be13e4e643090016e59b3f06d7e` |
| 4. Depois | `cron.job` sem `ob_cx_site_poll` (0); `ob_cx_site_kick()` → `{"motivo":"sem_trabalho","chamado":false}`; `net.http_post` à `ob-cx-site` (pedido 292550) → **410** `{"ok":false,"erro":"desligada",…}`; `ob_cx_site_calls` e `ob_cx_site_jobs` sem linha nova (433 e 293), 0 em voo |

A `040` do arquivo com o cron ausente roda na 9.10.

## 7. A rodada de teste (9.10)

**Em andamento — o leitor ainda não rodou** (ver "Parado em" no fim desta seção).

**A rodada:** a análise de teste **`5ff0afc0-06c9-461d-a123-bfb5e25488e9`** (a da 8.5: conta `br` da dona, oferta `agentes-de-ia` v1,
teto US$ 3, gasto US$ 1,7958, com o "sim" da etapa 5 **já registrado** — evento `enriquecimento_autorizado` da sessão da 8.5). Escolhida
entre as 6 abertas porque o "sim" dela já existe (nenhum "sim" novo), as empresas já estão enriquecidas (nenhum gasto na Apify:
`ob_cx_enrich_candidates` de empresa e de perfil = 0, então o cron `ob_cx_enrich_poll` continua dormindo com ela em `enriquecendo`)
e nenhuma home faltaria (`homes_faltando` = 0: só as empresas relidas entram na fila).

**A fixture (27/10, UTC) — com trilha:**

| Hora | O quê | Resultado |
|---|---|---|
| 02:52:48 | Retrato antes | `ob_cx_site_calls` 433 linhas (última id 705), `ob_cx_site_jobs` 293, último evento 3330, bucket `cx-sites` 817 objetos |
| 02:52:53 | `update ob_cx_rounds set phase = 'enriquecendo' where id = '5ff0afc0…' and phase = 'triada'` — a fila do site só anda em rodada `enriquecendo` (`ob_cx_site_rodada_ativa`); nenhuma guarda impede voltar a fase | `phase_changed_at` 02:52:53; `ob_cx_site_rodada_ativa` = true; `ob_cx_enrich_has_work()` = false |
| ~02:53 | `ob_cx_site_reler` de **7 empresas** da rodada — simulado (7 caches a invalidar, 7 jobs a reabrir) e gravado, autor `executor 9.10 (integracao do leitor local)` (evento `site_releitura_pedida`). Permitido porque o retrato `leituras-nuvem-26-10.json` já guardava as decisões da nuvem delas | 7 caches invalidados, 7 jobs `home` reabertos; `ob_cx_site_leitor_estado`: `pendentes` 7, `has_work` true, `leitor_ativo` false; a purga passou a listar 40 objetos (o Markdown dos 2 deeps da nuvem invalidados) |

As 7, pelo que a nuvem decidiu (o retrato): 3 concorrentes (bom alvo "não", sem aprofundar), 2 lidas **sem decisão** na nuvem (o modelo
não decidiu; validade de 7 dias) e 2 bom alvo "sim" com o deep da oferta feito (essas podem gerar o deep local — o aprofundamento só é
calibrado na 10.0).

**A `040` com o cron ausente:** **36/36**, md5 `62cbcd8b04c94fff0138c6a4036c91ac` (97.653 bytes), o placar diz `cron ausente`
(`query_logs` 03:00:12 UTC).

**Parado em:** ligar o leitor. A dona escolheu "o executor lê o segredo do cofre" (decisão 30), mas o classificador de permissões do Claude
Code **recusou** o comando que passava o `CX_SITE_LOCAL_SECRET` ao processo do leitor pela variável de ambiente (motivo: vazamento de
credencial). O leitor não rodou; nada foi lido nem gravado pelo leitor. A rodada ficou em `enriquecendo` com 7 jobs pendentes — sem o cron
do site, nada os pega sozinho (um `ob_cx_site_kick()` chamaria o stub 410, sem efeito).

_(o resultado da leitura, a preencher quando o leitor rodar)_
