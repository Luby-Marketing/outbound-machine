# Revisão: a leitura do site no computador (crawl4ai local + Claude Code)

> **Status: APROVADA pela dona em 26/10/2026** — as recomendações A–I da §5 viraram decisão ("sim" dela, na conversa).
> Foram revistas no mesmo dia pensando no **uso pelo time** (a skill vai para todos): mudaram D, F e G e entraram H e I.
> **O time usa Windows e Mac** (resposta dela): o instalador e o leitor cobrem os dois; a prova de 26/10 foi só no Windows.
> Próximo passo: PRD, techspec e `tasks.md` reescritos com estas decisões; a execução começa pela nova 9.0.
> Origem: a orientação do Rodrigo, trazida pela dona em 26/10 — *"baixa o repositório, pede para o Claude baixar um
> repositório do GitHub, ele vai usar o seu LLM local. Se você rodar local, ele pega o motor"* — e o pedido dela:
> clonar o crawl4ai, rodar local e aplicar ao resto do processo (decisão da home, aprofundamento, salvar local).
> Repositório: <https://github.com/unclecode/crawl4ai> (Apache 2.0).

## 1. O que muda, numa frase

A leitura do site sai da nuvem paga e passa para o computador de quem roda a skill. Hoje ela usa o crawl4ai Cloud, pago
em créditos, e a IA do OpenRouter, paga por chamada, numa edge disparada pelo cron. Com a mudança, ela usa:

- o **crawl4ai de código aberto**, instalado na máquina;
- o **Claude Code da própria pessoa** como IA, pela assinatura dela;
- uma **pasta local** para guardar o texto das páginas.

O banco não muda de regra: a fila, o cache de 90 dias, o validador da decisão e do resumo, o RF-14, o corte de
concorrente, a nota, a planilha e a mensagem continuam iguais.

## 2. Onde o processo atual está escrito com API e créditos

| Onde | O que diz hoje |
|---|---|
| `prd.md` | RF-07 (custo do site somado ao teto); RF-08 (releitura com custo); RF-17 (texto em "local privado" = bucket); RF-22 (custo projetado antes do "sim"); **RF-23** (conta do provedor com teto mensal); **RF-24** (crédito esgotado para tudo); RF-25 (sonda mede créditos); **RF-26** (`jev-router` na home, Sonnet no resumo); Objetivos (US$ 0,01 e US$ 0,05 por empresa); Restrições (**crawl4ai Cloud** e OpenRouter obrigatórios, a chave que compra crédito, o cache do provedor em Singapura, 10 leituras/min no plano gratuito) |
| `techspec.md` | a edge `ob-cx-site` chamando `api.crawl4ai.com` (`/scrape`, `/scrape/batch`) e `openrouter.ai`; o bucket `cx-sites`; o cron `ob_cx_site_poll`; `ob_cx_site_calls` com as fontes `crawl4ai_*`/`openrouter_site_*`; o plano gratuito como dependência; tempo de ~60 min "só alcançável no plano pago" |
| `tasks.md`, `03`–`05_task.md` | entregues assim (edge v12, cron no minuto 35, disjuntor do 402, `ob_cx_site_retomar` para o crédito) |
| `09_task.md` | "Rodada de validação **no plano gratuito**"; 9.5 = decidir o plano pago |
| skill 0.7.1 (`SKILL.md`, `receitas`, `mensagens`) | a linha de **custo** do site no quadro da etapa 5, o teto que cobre os sites, `SITE-PAROU` por crédito, `SITE-TETO`, o kick a cada volta do usuário |
| `CREDENCIAIS.md` | `CRAWL4AI_API_KEY` (a chave que compra crédito) e o OpenRouter da leitura |
| `conexoes/README.md` | CX-103…CX-126 (a edge), CX-171 (religar por crédito) e as Dívidas do provedor |

**O que o gasto real mostrou** (`ob_cx_site_calls`, tudo até 26/10): **US$ 4,93** em sites. Desse valor, **US$ 4,42 (90%)
foram da IA** (OpenRouter: home 2,44 e aprofundamento 1,98) e **US$ 0,51 (10%) do crawl4ai**. Levar só a leitura
para o computador economiza pouco dinheiro. O que ela tira são os **limites do plano gratuito**: 1.000 créditos por mês,
10 leituras por minuto e 2 ao mesmo tempo, o que segurava o volume e o tempo. **O dinheiro sai quando a IA também sai da
nuvem.**

## 3. A prova feita em 26/10 (nesta máquina)

| O que | Resultado |
|---|---|
| Máquina | Windows 11, Python 3.12, 15,7 GB de RAM, vídeo integrado (Iris Xe), **sem Ollama e sem Docker** |
| Instalação | clone da tag **v0.9.5** (14/10) em `C:\dev\crawl4ai\repo` + ambiente Python em `C:\dev\crawl4ai\venv` (**708 MB**) + o Chromium do Playwright (~300 MB, a máquina já tinha). ⚠️ **Na pasta temporária da sessão a instalação falhou:** o Windows sem "caminho longo" recusa um arquivo da biblioteca `litellm` (> 260 caracteres) — **instalar sempre num caminho curto**. ⚠️ O `crawl4ai-setup` **rebaixa o navegador à força** (`--force --with-deps`) e levou > 10 min; interrompido no meio, o navegador ficou corrompido. O instalador da skill deve usar `playwright install chromium`, sem `--force`, e conferir o navegador antes de começar |
| Leitura da home | Luby, Pipefy e Softplan lidas em **~1 min no total**, em série, contando a abertura do navegador. Markdown de 15,6 a 31,9 mil caracteres. **Nenhum crédito** |
| Aprofundamento — **paralelismo** | A leitura automática em profundidade do crawl4ai (`BFSDeepCrawlStrategy`) e o lote (`arun_many`) **travaram**: 5 páginas chegaram e depois nada, até o limite de 5 min. **Causa:** o controle padrão (`MemoryAdaptiveDispatcher`) **pausa com a RAM acima de 90%** e só volta abaixo de 85%. A máquina estava em **91,7%** (VS Code, navegador). Com o controle simples (`SemaphoreDispatcher`), a home e mais 19 páginas da Luby saíram em **1,6 s + 6,2 s**. **O leitor controla o próprio paralelismo** e não usa o padrão |
| Aprofundamento — **ritmo por site** | 4 páginas ao mesmo tempo **no mesmo site**: a Pipefy devolveu **429 em 11 de 19** e depois **segurou o nosso IP** por um tempo, inclusive na home (a nuvem não via isso: a rede era a do provedor). **Uma página por vez, com 1,5 s de intervalo:** Softplan **19 de 19 em 46 s**. Regra: **um site de cada vez por faixa, paralelismo entre empresas diferentes**, e o `Crawl-delay` como hoje |
| Aprofundamento — **o texto** | O Markdown "bruto" local traz o **menu do site** no começo de cada página (~80 linhas só de link). A edge corta cada página em **1.200 caracteres** para caber 20 (24 mil no total), então o Sonnet viu só menus e respondeu "não dá para saber" nas 3 ofertas, com zero gancho. Com o **filtro de conteúdo principal** (`PruningContentFilter` → `fit_markdown`), o texto ficou limpo (43 linhas de link em 827). ⚠️ Tirar o menu do HTML (`excluded_tags`) **some com os links** que escolhem as páginas: os links vêm da página inteira e o texto do filtro. JavaScript ligado ou desligado muda os links (47 × 16 na Softplan): calibrar na 9.0 |
| Aprofundamento — **o resumo** | Softplan, 15 páginas filtradas, **Sonnet pelo Claude Code**: **~20 s**, ~US$ 0,08 equivalente. O mesmo prompt `ob_cx_site_deep_v1` (md5 `4a3d1426…` conferido) e a mesma conferência da edge (`montarResumo`): **resumo válido**, 5 ganchos propostos e **3 conferidos** (os 2 outros caíram na regra do número do fato). Ficou "média" para staff augmentation e "nenhuma" para agentes de IA; legado caiu na conferência. É **diferente do resumo da nuvem** de 21/10 (legado e agentes "média", 4 ganchos): a comparação é da validação |
| **robots.txt do crawl4ai** | **libera na falha.** `RobotsParser.can_fetch` (`crawl4ai/utils.py`) dá "pode ler" quando o robots.txt **demora mais de 2 s, responde 5xx ou a conexão cai**. No Python < 3.14, o curinga é um remendo sobre o `urllib.robotparser`, e a regra mais longa não é garantida. A nossa regra (RF-12, CX-105) é **RFC 9309 e falha fechada**. **O leitor local usa a nossa conferência (a da edge, testada) e não o `check_robots_txt` do crawl4ai** |
| A IA pelo Claude Code | `claude -p` (v2.1.296) em modo restrito: **sem ferramentas** (`--tools ""`), **sem MCP** (`--strict-mcp-config`), **sem sessão salva**, prompt de sistema curto, resposta no **formato fixo** (`--json-schema` = o `DECISAO_SCHEMA` da edge). Pelo login da assinatura, sem chave de API (o `--bare` exigiria a chave e não serve). Entrada = o **mesmo prompt do banco** (`ob_cx_site_home_v2`, md5 `a319bdcd…` conferido), as 3 ofertas ativas, o cadastro e a página. A saída passou pela **mesma conferência da edge** (`montarDecisao` + `decisaoErro`) |
| Decisão — **Sonnet** | 3/3 com decisão; **nenhum trecho descartado**; validador do banco ok; **igual à nuvem nas 3** (Pipefy e Softplan "bom alvo = sim"; Luby concorrente). **5–17 s** por empresa |
| Decisão — **Haiku** | 6/6 com decisão e trechos conferidos; 17–19 s por empresa; **mudou de ideia na Softplan** entre duas chamadas iguais ("sim, confiança média" → "não, fora dos setores, setor governo", que não seria aprofundado) |
| Cota da assinatura | O `claude -p` informa o **equivalente em API** de cada chamada. Não é cobrado na assinatura, mas consome a cota. Por home: **Haiku ~US$ 0,003–0,005**, **Sonnet ~US$ 0,05–0,085** (a 1ª chamada grava o cache do prompt e das ofertas; as seguintes leem). Por aprofundamento: Sonnet ~US$ 0,08. O `claude -p` também chama o Haiku por dentro, com consumo pequeno |
| **Conta de uma rede inteira** (estimativa, a medir na validação) | Rede da dona: ~450 empresas com site, ~1/3 aprofundadas. **Tempo:** ~15–20 s por home e ~70 s por aprofundamento; com 4 empresas em paralelo, **~1h30 na 1ª leitura** e quase nada nas seguintes (o cache vale 90 dias para o time inteiro). **Cota com Sonnet nas duas:** ~US$ 35–50 equivalentes. Com o Haiku na home: ~US$ 15. **Na nuvem, a mesma rede custaria ~US$ 16 em dinheiro** (0,0177 × 450 + 0,049 × 150 + o crawl4ai) |

Os scripts da prova estão em [`prova-leitura-local/`](prova-leitura-local/README.md), como registro. O Markdown que eles
gravaram foi apagado no fim da prova. Nenhum texto de página foi para log, banco ou esta nota (LGPD).

## 4. O desenho proposto

```
skill (conversa)  ──"sim"──►  leitor local (Node, no computador)  ◄──►  edge fina ob-cx-site-local  ◄──►  banco (fila, cache, validadores)
                                 │  o código da edge ob-cx-site, com as 3 pontas trocadas:
                                 ├─ crawl4ai Cloud   → crawl4ai local (Python, 127.0.0.1)
                                 ├─ OpenRouter       → claude -p (Claude Code da pessoa)
                                 └─ bucket cx-sites  → pasta local (%LOCALAPPDATA%\outbound-machine\cx-sites)
```

- **Reaproveitar o código testado, não reescrever.** A edge `ob-cx-site` tem 112 KB de regra com 84 casos e 131
  mutantes: o endereço, o robots RFC 9309, o host validado, a escolha das 20 páginas, a conferência de cada trecho e o
  resumo com ganchos. Ela já roda no Node do computador (é assim que a suíte `043` a testa). As chamadas para fora estão
  em quatro pontos: `C4` (crawl4ai), `OPENROUTER`, `sb.rpc` e `sb.storage`. O leitor local é **a mesma edge** com essas
  pontas trocadas, e a `043` passa a rodar também contra ele.
- **O banco fala com o leitor por uma edge fina nova** (`ob-cx-site-local`). Ela só repassa `claim`, `apply` e
  `release`, com o `x-li-secret`. O leitor recebe o segredo da skill numa variável de ambiente (o mesmo caminho das
  receitas de hoje) e **nunca grava em arquivo**. Um worker por vez, como hoje.
- **A IA pelo Claude Code**, chamado como na prova. A IA guarda as mesmas coisas que hoje: o `modelo_usado` (o nome
  real, ex. `claude-sonnet-5-5`), os tokens e o equivalente em API. O preço registrado é US$ 0.
- **Cota esgotada ou leitor parado é configuração:** a leitura para inteira e avisa, como o disjuntor de hoje. A fila
  guarda onde parou e a próxima conversa retoma dali.
- **O leitor roda como processo próprio** no computador, não dentro da conversa. A pessoa pode fechar a conversa; só o
  computador precisa ficar ligado e sem suspender. Computador desligado é **pausa**, não falha: ao voltar, a skill
  confere o andamento e religa o leitor.
- **O texto das páginas não fica guardado** (revisto para o uso pelo time, decisão F). Ele existe no computador só
  enquanto a empresa é lida, numa pasta fora do repositório e fora de pasta sincronizada (`%LOCALAPPDATA%`, que o
  OneDrive não sincroniza). É apagado assim que o resumo está no banco. Como ler de novo é grátis, guardar não serve a
  ninguém. **No banco fica o que já fica hoje**: a decisão e o resumo com os trechos curtos e o endereço. É isso que a
  nota, a planilha e a mensagem usam, e o time inteiro enxerga.
- **Um leitor por análise** (revisto para o uso pelo time, H). Hoje a fila aceita **um leitor por vez no sistema
  inteiro** (`ob_cx_site_worker`), por causa do limite do plano da nuvem. Com o time, cada análise tem o seu leitor. A
  mesma empresa nunca é lida por dois ao mesmo tempo, porque a trava por empresa já existe. O que um lê, os outros
  reaproveitam por 90 dias.
- **Rede interna (risco novo de rodar dentro da Luby).** Na nuvem, um site que aponta para `192.168.x.x` não alcança
  nada. No computador, alcançaria a rede da empresa, e o texto iria para o banco. O leitor local **confere o IP de
  destino** de cada endereço e de cada redirecionamento, inclusive os que o navegador segue. Rede interna, `localhost`
  ou link-local = não lê.
- **Como o crawl4ai é usado, pelo que a prova mostrou:**
  - o robots.txt é o nosso (o dele libera na falha);
  - o paralelismo é nosso, porque o controle padrão dele pausa com a RAM acima de 90%;
  - **uma página por vez em cada site**, com intervalo, e o paralelismo entre empresas diferentes;
  - o texto vem do filtro de conteúdo principal (`fit_markdown`) e os links da página inteira;
  - o aviso de propaganda da nuvem dele desligado (`CRAWL4AI_NO_CLOUD_NOTICE=1`);
  - a versão fica fixa (v0.9.5).

**O que sai com a nuvem.** A edge `ob-cx-site` passa a responder "desligada" (410), como as sondas antes de serem
apagadas. Isso para de uma vez o cron e o kick, sem mexer em função viva. Saem também:

- o cron `ob_cx_site_poll`;
- o bucket `cx-sites`, esvaziado antes;
- os segredos `CRAWL4AI_API_KEY` e o uso do OpenRouter na leitura do site.

A **nota e as mensagens** (`ob-cx-ai`, OpenRouter) **ficam fora desta revisão**. A mesma ideia pode chegar a elas depois.

**Dívidas que somem:**

- o 402 de crédito e o plano pago (9.5);
- as metas de US$ 0,01 e US$ 0,05 por empresa;
- a releitura que vinha do arquivo do provedor;
- o redirecionamento das páginas internas que só o provedor via;
- o presumido nunca liquidado;
- a `saida_cortada` do jev (38% na 8.0);
- o cache do provedor em Singapura (LGPD).

**Riscos novos:**

- a **cota da assinatura** (ela acabou uma vez na 8.0);
- o **computador ligado e sem suspender** durante a leitura (a conversa pode fechar);
- **~1 GB de instalação por pessoa**, uma vez, feita pela skill;
- os sites passam a ver o **IP de quem lê**, e um WAF pode bloquear;
- uma atualização do Claude Code mudar a saída do `claude -p`. O adaptador tem teste e a versão do crawl4ai fica fixa.

## 5. Decisões para a dona (com a recomendação)

**A. Quem faz o papel da IA na leitura do site.**

- **Recomendado: o Claude Code da pessoa (`claude -p`).** Custo zero em dinheiro, usa a cota da assinatura e concordou
  com a nuvem nas 3 da prova.
- *Alternativa:* OpenRouter como hoje, só com a leitura local. Mantém ~90% do custo.
- *Descartado:* modelo local (Ollama). Não testado, mas esta máquina não tem placa de vídeo dedicada: um modelo pequeno
  no processador seria lento e mais fraco que o Claude para citar trechos exatos.

**B. O modelo do Claude.**

- **Recomendado: Sonnet na home e no aprofundamento**, medido na validação.
- A 1ª leitura de uma rede inteira consome ~US$ 35–50 equivalentes da cota. As seguintes reaproveitam o cache.
- O Haiku na home gasta ~15× menos (a rede sai por ~US$ 15 equivalentes), mas mudou de ideia em 1 de 3. Um "não" errado
  de confiança alta não é aprofundado e tira a empresa.
- Se a cota apertar na validação, a troca da home para o Haiku volta como decisão, com o número na mão.
- **Para o time:** a leitura usa **a mesma cota da conversa** de quem roda. Se ela acabar no meio, a leitura para e
  continua quando a cota voltar (a fila guarda). Nesse intervalo a conversa também fica sem cota. A skill avisa isso
  no "sim", com a estimativa.
- O Sonnet continua sendo a recomendação porque a home decide o **único corte automático** (concorrente) e quem é
  aprofundado. Um erro ali tira gente sem ninguém ver.

**C. Onde roda.**

- **Recomendado: no computador de cada pessoa**, com a própria assinatura do Claude (uso pessoal, sem conta
  compartilhada). É o que o Rodrigo descreveu.
- **Para o time:** a pessoa não instala nada à mão. A **própria skill instala** na primeira vez, com um "sim" (~1 GB,
  num caminho curto). Antes de cada análise, ela confere o leitor: navegador, versão e caminho. Os problemas da prova
  (caminho longo, navegador corrompido, RAM alta) viram verificação automática, não suporte.
- *Alternativa:* uma máquina fixa da Luby, ligada o tempo todo. Seria uma instalação só, mas exigiria **uma assinatura do
  Claude servindo o time inteiro**, o que eu não recomendo sem confirmar os termos do plano. Também precisaria de
  alguém cuidando da máquina.

**D. Quando desligar a nuvem.**

- **Recomendado: na 1ª tarefa**, com um "sim":
  - a edge responde "desligada" e o cron sai, para não existirem dois leitores pegando a mesma fila;
  - apagar a edge, o bucket e a chave **depois da validação** (gestos da dona, pelo painel).
- **Para o time (muda):** **não anunciar a 0.7.1 ao time.** Ela lê o site pela nuvem: se alguém instalar agora e a nuvem
  for desligada, a análise fica parada esperando os sites. O time vai direto para a 0.8.0. O
  `/plugin marketplace update` da dona não faz mal, mas o aviso ao time espera.

**E. O "sim" e o teto.**

- **Recomendado:**
  - o "sim" do site continua pedido;
  - o quadro diz, em linhas próprias: o custo dos perfis (dinheiro, sob o teto), o **tempo** dos sites, que a leitura
    usa **a cota do Claude da pessoa** e que o **computador precisa ficar ligado**;
  - o teto volta a ser só dos perfis (Apify).

**F. O texto das páginas.**

- **Recomendado (muda): não guardar.** O texto fica no computador só enquanto a empresa é lida e é apagado assim que o
  resumo está no banco. O texto nunca sai do computador, que era o objetivo do "salvar local", e não sobra cópia.
- **Por que muda com o time:**
  - seriam cópias espalhadas em vários notebooks, inclusive páginas de equipe com nomes de pessoas;
  - a limpeza de 90 dias só roda quando aquela pessoa usa a skill de novo, então quem parar de usar ficaria com as
    cópias para sempre;
  - como ler de novo é grátis, guardar não serve a ninguém.
- Muda o RF-17 ("guardado enquanto o resumo valer").

**G. Conversa aberta.**

- **Recomendado (muda para melhor):** o leitor roda como **processo próprio**. A pessoa pode **fechar a conversa**; o
  computador só precisa ficar **ligado e sem suspender** (fechar a tampa do notebook suspende). Ao voltar, a skill
  confere o andamento e religa o leitor se ele parou.
- A pergunta "o motor deve acordar a fila sozinho?" da `09_task.md` deixa de existir: quem acorda é o leitor local.

**H. Duas pessoas ao mesmo tempo (novo, por causa do time).**

- **Recomendado: um leitor por análise.** Hoje a fila aceita um leitor por vez no sistema inteiro, feito para o limite
  da nuvem: duas pessoas do time esperariam uma pela outra.
- A trava por empresa já existe: a mesma empresa nunca é lida por dois ao mesmo tempo. O que um lê, os outros
  reaproveitam por 90 dias.

**I. A validação com alguém do time (novo).**

- **Recomendado:** além da rede da dona, **instalar e rodar no computador de uma pessoa não técnica do time**, com a
  conta dela.
- É a prova de que o time consegue usar, e não só a máquina de quem construiu. Mede também a cota no plano que o time
  tem.

As outras perguntas da `09_task.md` seguem abertas, porque não dependem desta revisão:

- a IA da nota e das mensagens sob o teto;
- o piso do concorrente;
- o `copy_sem_lastro`;
- o autor do "sim".

## 6. Como fica o plano

As tarefas 1.0–8.0 continuam valendo. A 9.0 ainda não rodou e o texto dela é do plano gratuito, então ela vira a
última. Proposta (o tamanho de cada uma a confirmar no `tasks.md`).

> **Como ficou no `tasks.md` (26/10):** o que a 9.0 precisa para funcionar foi para a 9.0 — as fontes de custo novas, um
> leitor por análise e o desligamento da nuvem (decisão D: "na 1ª tarefa"). A 11.0 ficou com o plano da etapa 5, o teto,
> o retomar e o kick. O plano em vigor são os arquivos `09_task.md`–`13_task.md`; a tabela abaixo é a proposta original.

| Nova | O quê |
|---|---|
| **9.0** | **O leitor local da home.** O servidor local do crawl4ai (Python em 127.0.0.1, as rotas que a edge usa, versão fixa, paralelismo próprio, texto pelo filtro de conteúdo e links da página inteira). O adaptador da IA (`claude -p`). A edge `ob-cx-site` rodando no Node com as pontas trocadas. A edge fina `ob-cx-site-local`. A conferência de IP (rede interna). A suíte `043` contra o leitor local, mais os casos novos: adaptadores, cota esgotada, navegador quebrado, rede interna, RAM alta. **Um leitor por análise** (a trava de um leitor só no sistema inteiro muda) e o leitor como processo próprio, que segue com a conversa fechada |
| **10.0** | **O aprofundamento local** (até 20 páginas, uma por vez em cada site, Sonnet) e o texto apagado assim que o resumo está no banco. O bucket `cx-sites` esvaziado |
| **11.0** | **O banco** (migrations pequenas): as fontes de custo novas (`local_*`, `claude_code_*`, US$ 0, com tokens); o plano da etapa 5 com o site em tempo e não em dinheiro; o teto só dos perfis; o `ob_cx_site_retomar` com a causa "cota do Claude ou leitor parado"; o cron do site desligado e a edge da nuvem respondendo 410 (com o "sim") |
| **12.0** | **Skill e plugin 0.8.0.** Instalar o leitor pela skill (uma vez por computador, com o "sim") e conferi-lo antes de cada análise. Ligar o leitor como processo próprio e religá-lo na volta do usuário. O quadro com tempo e cota. As falas novas (computador ligado, cota do Claude, retomar). Sem kick nem cron. Os docs: PRD (RF-07, 08, 17, 22–26, Objetivos, Restrições), techspec, README, INDEX, `CREDENCIAIS.md` |
| **13.0** | **A validação na rede da dona** (a antiga 9.0, reescrita). Comparar as decisões com as **76 leituras da nuvem** que estão no cache (concordância de bom alvo, concorrente e setor). Medir tempo, cota por empresa e as metas do PRD. **Instalar e rodar no computador de uma pessoa não técnica do time**, com a conta dela. Depois, apagar a nuvem (gestos da dona) e só então avisar o time |

Com as decisões, eu reescrevo o PRD, a techspec e o `tasks.md` e monto os arquivos das tarefas, no padrão de sempre:
executar, revisar, ajustar e marcar.
