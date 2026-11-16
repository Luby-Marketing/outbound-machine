# Documento de Requisitos do Produto (PRD)
## Catálogo de ofertas estruturado e leitura do site das empresas (`/gerar-campanha-conexoes`)

> **RF próprios, de RF-01 em diante.** Estende o [`prd-campanha-conexoes`](../prd-campanha-conexoes/prd.md). Decisões
> fechadas com a Karime em 2026-10-20, depois do piloto ([`../../PILOTO-conexoes.md`](../../PILOTO-conexoes.md)).
> Absorve o ajuste da nota não aplicado ([`../../038_ob_cx_prompt_score_sinal.sql`](../../038_ob_cx_prompt_score_sinal.sql)).

> **Revisão 2, 26/10/2026: a leitura do site no computador de quem roda a skill.** Aprovada pela dona em 26/10 —
> [`revisao-leitura-local.md`](revisao-leitura-local.md) (a prova, as decisões A–I e a resposta "o time usa Windows e
> Mac"). A leitura do site deixa a nuvem paga (crawl4ai Cloud e OpenRouter) e passa a usar o **crawl4ai de código
> aberto**, instalado na máquina, e o **Claude Code da própria pessoa** como IA. O banco não muda de regra: a fila, o
> cache de 90 dias, os validadores, o RF-14, o corte de concorrente, a nota, a planilha e a mensagem continuam iguais.
> Foram reescritos o RF-07, o RF-08, o RF-17, o RF-22, o RF-23, o RF-24 e o RF-26 (marcados *(revisto em 26/10)*), além
> dos Objetivos, da Experiência do usuário e das Restrições. O RF-25 ganhou uma nota. **A numeração dos RF não mudou.**

## Visão Geral

O piloto da campanha de conexões mostrou que a análise sabe pouco sobre a **empresa** de cada pessoa: só o cargo e o
cadastro da empresa no LinkedIn. A nota não passou de 40 em 461 pessoas — a IA descontava de todos a falta de "evidência
de sistema legado", que perfil de LinkedIn quase nunca mostra —, e com o corte padrão de 70 a planilha teria saído vazia.
A mensagem, pelo mesmo motivo, só podia falar do cargo. Parte do problema está no catálogo: "o que resolve" e "para
quem" são texto livre que mistura setor, porte e cargo, os sinais são todos técnicos e uma contraindicação descreve uma
**ausência** ("sem sinal de legado").

Esta feature resolve as duas pontas, nesta ordem:

1. **Um catálogo de ofertas estruturado** — setores, porte, cargos, sinais com peso e contraindicações que se veem —,
   preenchido a partir do site da Luby para **modernização de legado**, **agentes de IA** e **staff augmentation**.
2. **A leitura do site de cada empresa da rede**: uma decisão rápida sobre a home (setor, potencial cliente,
   concorrente, bom alvo) e, para os bons alvos, um resumo ligado às ofertas, que alimenta a nota, a planilha e a
   mensagem — sempre com a evidência de onde veio.

*(Revisão de 26/10.)* A leitura do site roda no computador de quem faz a análise, com a assinatura do Claude dessa
pessoa. O banco guarda a decisão e o resumo, como antes, e o que uma pessoa lê serve ao time inteiro por 90 dias.

## Objetivos

- **≥ 85%** das empresas com site cadastrado têm o site **lido com sucesso**.
- **100%** das afirmações sobre a empresa — na decisão, no resumo, na nota e na mensagem — têm **evidência** (trecho do
  site e endereço da página).
- **O site não custa dinheiro** *(revisto em 26/10)*. A leitura usa o computador e a assinatura do Claude de quem roda
  a análise. O que se mede é o **consumo da cota do Claude por empresa**, em equivalente de API, na home e no
  aprofundamento. A prova de 26/10 estimou ~US$ 0,05–0,085 por home e ~US$ 0,08 por aprofundamento com o Sonnet; o
  número de verdade sai da validação.
  *Antes: custo do site ≤ US$ 0,01 por empresa na decisão da home e ≤ US$ 0,05 no aprofundamento.*
- **O tempo da leitura dos sites é medido** *(revisto em 26/10)* e dito antes do "sim". A referência continua sendo
  **≤ 30 minutos a mais** numa rede com ~600 empresas. A estimativa da prova é de **~1h30 na 1ª leitura** de ~450
  empresas (4 em paralelo) e quase nada nas seguintes, porque o cache vale 90 dias para o time inteiro. Se a validação
  não fechar a referência, ela fica como ressalva com o número medido, e a dona decide.
  *Antes: ≤ 30 minutos a mais, alcançável só no plano pago do provedor.*
- **0 pessoas** cortadas por "não é bom alvo" sem o dono da rede ver.
- **≥ 50%** de quem passa na nota tem **pelo menos um sinal da empresa** (do site ou do cadastro) na nota.
- **A nota deixa de exigir evidência:** um decisor de tecnologia em empresa do setor e porte da oferta chega à faixa de
  aprovação **sem** sinal técnico no perfil.

**Meta de negócio:** nota em que se pode confiar e mensagem que fala da empresa da pessoa, não só do cargo.

## Histórias de Usuário

**Primária: o dono da rede**, não-técnico, que assina as mensagens. **Secundárias:** o **operador de growth** e a
**mantenedora do catálogo** (hoje a Karime).

- Como **dono da rede**, quero que a nota reflita **quem a pessoa é e onde trabalha**, não o que o perfil deixou de dizer.
- Como **dono da rede**, quero ver na planilha **o que a empresa faz** e se é potencial cliente, antes de decidir.
- Como **dono da rede**, quero que a mensagem cite **algo real da empresa**, que eu possa conferir.
- Como **dono da rede**, quero que **concorrente** saia sozinho, e que qualquer outro "não serve" eu veja antes.
- Como **operador**, quero que o site lido numa análise **sirva para as próximas**, sem pagar de novo. *(Revisto em
  26/10: sem ler de novo — o cache é do banco e vale para o time inteiro.)*
- Como **mantenedora do catálogo**, quero que cada oferta diga com clareza setores, portes, cargos, sinais e
  contraindicações, a partir do que a Luby publica, revisado por mim.
- *(Revisão de 26/10.)* Como **alguém do time que roda a skill**, quero que a leitura dos sites use o meu computador e a
  minha assinatura do Claude **sem eu instalar nada à mão**, e quero poder **fechar a conversa** enquanto ela anda.

**Casos de borda:** empresa sem site; site fora do ar; home vazia ou só com login; redirecionamento para outro domínio
(aquisição); página bloqueada pelo `robots.txt`; site em outro idioma; empresa de produto de software (cliente possível,
não concorrente); várias pessoas na mesma empresa; resumo com mais de 90 dias; oferta cujo site não diz as
contraindicações. *(Revistos em 26/10; antes: "créditos do provedor esgotados no meio".)* A cota do Claude da pessoa
acabando no meio da leitura; o computador desligado ou suspenso no meio; o leitor ainda não instalado ou com o navegador
quebrado; o endereço do site levando à rede interna da empresa; o site segurando o IP de quem lê depois de muitos
pedidos.

## Principais funcionalidades

### 1. Catálogo de ofertas estruturado

**RF-01** — Cada oferta passa a ter, além do nome e de **"o que resolve"** (texto, usado pela mensagem):
**setores** (de uma lista fechada), **porte mínimo** da empresa **por mercado** (o mínimo de um país pode ser diferente do de outro), **cargos que decidem**, **cargos que influenciam**,
**sinais** e **contraindicações**, e os **mercados/países** que a oferta atende.

**RF-02** — Cada **sinal** diz **onde aparece** (no perfil da pessoa, no cadastro da empresa ou no site da empresa) e
tem um **peso** (forte ou médio). Sinal **soma**; a falta de sinal não é dado contra ninguém.

**RF-03** — Cada **contraindicação** é escrita como algo **que se vê** ("a empresa vende desenvolvimento de software sob
demanda"), **nunca como ausência** de algo. O catálogo recusa contraindicação escrita como ausência.

**RF-04** — **Preparação, fora da skill:** antes de qualquer amostra, o site da Luby é lido para **propor** os campos das
três ofertas — `modernizacao-de-legado` (convertida do formato atual), `agentes-de-ia` e `staff-augmentation` —, cada
campo com o trecho do site de onde saiu. O que o site não diz fica marcado como **"a preencher"**, nunca inventado. A
mantenedora revisa campo a campo, e **nada entra no catálogo sem a aprovação dela**.

**RF-05** — Na skill, **cadastrar, editar e desativar oferta segue o processo atual** (pela conversa, com simulação e
"sim"); muda só o conjunto de campos perguntados, que passa a ser o do RF-01.

**RF-06** — Editar uma oferta **não altera** análise aprovada nem campanha no ar: cada uma guarda a versão da oferta de
quando nasceu.

### 2. Leitura do site: a decisão da home

**RF-07** *(revisto em 26/10)* — A leitura do site acontece **junto da leitura dos perfis**, no **mesmo "sim"**. O quadro
mostra o site em **linhas próprias**: o **tempo** estimado da leitura dos sites, que ela usa **a cota do Claude da
pessoa** (com a estimativa) e que o **computador precisa ficar ligado e sem suspender** enquanto ela anda. A leitura do
site **não custa dinheiro** e **não entra no teto de gasto da análise**, que volta a ser só da leitura dos perfis
(decisão E da dona, 26/10).
*Antes: o custo do site numa linha própria, somado ao teto de gasto da análise.*

**RF-08** *(revisto em 26/10)* — A unidade é a **empresa**: cada site é lido uma vez e reaproveitado por **90 dias**,
por **todo o time** (o cache fica no banco, não no computador de quem leu). Depois disso, a leitura é refeita, com o
**tempo e a cota** mostrados antes.
*Antes: a releitura com o custo mostrado antes.*

**RF-09** — A home de cada empresa recebe uma **decisão em campos fixos**, por um **modelo de decisão**:
1. situação da leitura (lido, fora do ar, bloqueado, sem conteúdo, redireciona para outro domínio);
2. setor de atuação, dentro da lista de setores do catálogo;
3. o que vende (produto próprio, serviço ou ambos) e para quem (empresas ou consumidor);
4. potencial cliente da Luby (sim/não);
5. concorrente da Luby (sim/não);
6. setor regulado (sim/não);
7. tem área de TI própria (sim/não/não dá para saber);
8. sinais de legado vistos no site;
9. países em que atua e idioma do site;
10. **bom alvo** (sim/não), com o **motivo** e a **confiança** (alta, média, baixa);
11. a **evidência** de cada campo (trecho curto do site e endereço da página).

**RF-10** — **"Bom alvo" é geral** — "esta empresa é potencial cliente da Luby?" — e não por oferta. A avaliação por
oferta é do aprofundamento (RF-16).

**RF-11** — Site fora do ar, bloqueado, sem conteúdo ou ilegível **não é "não"**: a situação fica registrada e as
pessoas daquela empresa seguem a análise só com os dados do LinkedIn, como hoje. Falha nunca vira "sem dados".

**RF-12** — Página proibida pelo **`robots.txt`** do site **não é lida**.

**RF-13** — **Concorrente** é a empresa que **vende o mesmo que a Luby**: desenvolvimento sob demanda, outsourcing,
staff augmentation, consultoria de TI, fábrica de software. Empresa de **produto** de software não é concorrente.
Concorrente é o **único corte automático** desta feature: as pessoas dessa empresa saem da análise com o motivo
escrito e aparecem na lista de quem ficou de fora.

### 3. O aprofundamento

**RF-14** — É aprofundada a empresa com **"bom alvo = sim"** e também a com **"não" de confiança baixa** — ler mais
páginas pode virar a decisão.

**RF-15** — O aprofundamento lê **até 4 níveis** do site e **no máximo 20 páginas** por empresa, priorizando serviços,
soluções, produtos, sobre, cases, clientes e carreiras.

**RF-16** — O resultado é um **resumo da empresa ligado a todas as ofertas ativas**: por oferta, aderência, motivo e
evidências; e, para a mensagem, **ganchos** — fatos verificáveis, cada um com o endereço da página de origem.

**RF-17** *(revisto em 26/10)* — A decisão e o resumo ficam **guardados junto da empresa, no banco**, consultáveis depois
pelo time inteiro, com o trecho curto e o endereço de cada evidência. O **texto das páginas lidas não é guardado**: ele
existe no computador de quem lê só enquanto aquela empresa está sendo lida, numa pasta fora do repositório e fora de
pasta sincronizada, e é **apagado assim que a decisão (ou o resumo, no aprofundamento) chega ao banco** — ou quando a
leitura daquela empresa falha (decisão F da dona, 26/10). Ler de novo é refazer a leitura.
*Antes: o texto das páginas guardado em local privado (o bucket) enquanto o resumo valesse; a releitura o substituía.*

### 4. Onde o site é usado

**RF-18** — **Na nota.** A nota passa a ter duas partes. A **base** é o encaixe da pessoa com a oferta — cargo que decide
ou influencia, empresa no setor e no porte da oferta — e sozinha alcança a faixa de aprovação. Os **sinais** (do perfil,
do cadastro ou do site) **somam** acima da base; a **ausência de sinal nunca reduz** a nota. Contraindicação **só conta
quando é vista**. Falta de dado sobre o cargo ou a empresa continua sendo nota baixa.

**RF-19** — **Na planilha da revisão 1**, seis colunas novas: setor pelo site, potencial cliente, concorrente, bom alvo
com o motivo, países e ofertas que encaixam.

**RF-20** — **Na mensagem**, só fatos da empresa que tenham evidência no resumo. A regra atual — não afirmar o que os
dados não mostram — passa a valer também para o site.

**RF-21** — "Não é bom alvo" **marca, não corta**: a pessoa fica na planilha com o motivo, e quem decide é o dono da
rede, linha por linha.

### 5. Custo, conta e falhas

**RF-22** *(revisto em 26/10)* — Antes do "sim", o quadro mostra, em linhas separadas:
- o **custo da leitura dos perfis**, em dinheiro e sob o teto da análise;
- o **tempo** estimado da leitura dos sites;
- que a leitura dos sites usa a **cota do Claude** da pessoa, com a estimativa;
- que o **computador precisa ficar ligado** enquanto ela anda.

O teto é **só dos perfis**: se ele estiver perto durante a leitura dos perfis, ela para e pergunta. Se a cota do Claude
acabar durante a leitura dos sites, a leitura para e avisa (RF-24) e continua de onde parou quando a cota voltar.
*Antes: o custo projetado do site somado ao dos perfis; com o teto perto durante a leitura, ela parava e perguntava.*

**RF-23** *(revisto em 26/10)* — A leitura do site roda no **computador de cada pessoa** que usa a skill, com a
**assinatura do Claude dela** — uso pessoal, sem conta compartilhada (decisões A e C da dona, 26/10). A skill **instala o
leitor** na primeira vez, com um "sim" (~1 GB, uma vez por computador, **Windows ou Mac**), e o **confere antes de cada
análise**. Não há conta paga de provedor de leitura. O segredo que liga o leitor ao banco vem da skill na hora e **nunca
é gravado em arquivo**.
*Antes: uma conta da Luby no provedor de leitura, com teto de gasto mensal (US$ 20 no início), e a credencial guardada
como segredo.*

**RF-24** *(revisto em 26/10)* — As falhas são **nomeadas pela natureza**:
- **configuração** — a cota do Claude esgotada, o Claude Code sem login, o leitor sem instalar, parado por erro ou com o
  navegador quebrado: a leitura **para inteira e avisa**, e a análise continua de onde parou quando a causa for
  resolvida;
- **dado daquela empresa** — site que não abriu, site bloqueado, endereço que leva à rede interna: a empresa fica com a
  situação registrada e a análise segue;
- **passageiro** — site lento, limite de pedidos do site (429), rede instável: tenta de novo.

**Computador desligado ou suspenso é pausa, não falha.** Ao voltar, a skill confere o andamento e religa o leitor.
*Antes: créditos ou teto mensal do provedor esgotados (configuração), site que não abriu (dado da empresa), provedor fora
do ar (passageiro).*

### 6. Entrada em produção

**RF-25** — **Antes de construir**, uma **sonda** real lê **20 sites da rede da Karime** (decisores, concorrentes,
sites fora do ar, em inglês) e o **site da Luby**, e mede taxa de leitura, créditos e tempo por site, se a leitura em
profundidade do provedor está aberta para a conta, e a qualidade de cada campo, lida texto a texto.
*(Nota de 26/10.)* A **prova local de 26/10** ([`revisao-leitura-local.md`](revisao-leitura-local.md) §3, scripts em
[`prova-leitura-local/`](prova-leitura-local/README.md)) complementa a sonda: a leitura no computador (crawl4ai v0.9.5) e
a IA pelo Claude Code, medidas em 3 sites (Luby, Pipefy e Softplan) com os mesmos prompts e a mesma conferência da edge.

**RF-26** *(revisto em 26/10)* — A IA da leitura do site é o **Claude Code da pessoa que roda a análise**, chamado em modo
restrito: sem ferramentas, sem MCP, sem sessão salva e com a resposta em formato fixo. O modelo é o **Sonnet**, na decisão
da home e no resumo do aprofundamento (decisões A e B da dona, 26/10). O **Haiku na home** só volta como decisão se a cota
apertar, com o número medido na mão. Os prompts, o esquema da resposta e a conferência de cada trecho continuam os
mesmos.
*Antes: a decisão da home pelo `typesafe/jev-router` e o resumo pelo modelo escolhido na sonda (o Sonnet), os dois pelo
OpenRouter.*

## Experiência do usuário

Mesma skill e mesmo comando, em pt-BR, para usuário não-técnico: **esconder a máquina, nunca esconder uma decisão**.

- A leitura do site **não cria parada nova**: entra no "sim" da leitura dos perfis. *(Revisto em 26/10.)* O quadro mostra,
  em linhas próprias, o **tempo** dos sites, que a leitura usa **a cota do Claude** da pessoa e que o **computador precisa
  ficar ligado**. O dinheiro é só da leitura dos perfis.
- *(Revisão de 26/10.)* Na primeira vez, a skill pede um "sim" para **instalar o leitor** no computador (~1 GB, uma vez) e
  o **confere antes de cada análise**. Problema de instalação vira verificação automática com a correção, não chamado de
  suporte.
- *(Revisão de 26/10.)* Depois do "sim", a pessoa **pode fechar a conversa**: a leitura segue no computador, que precisa
  ficar **ligado e sem suspender** (fechar a tampa do notebook suspende). Ao voltar, a skill conta o andamento e religa a
  leitura se ela parou.
- *(Revisão de 26/10.)* A leitura usa **a mesma cota do Claude** da conversa. Se a cota acabar, a leitura para e continua
  quando ela voltar, e a conversa também fica sem cota nesse intervalo. A skill avisa isso no "sim", com a estimativa.
- Na triagem, **"empresa concorrente"** aparece como motivo de saída, em português.
- Na planilha 1, cabeçalhos legíveis; motivo e confiança em **texto**, nunca cor nem código.
- O que vem do site é **"o site da empresa"** — nunca "crawl", "Markdown", nome de provedor ou de ferramenta.
- Erro sempre com o que fazer a seguir, pela natureza (RF-24). Saída textual e estruturada, estados rotulados por escrito.

## Restrições técnicas de alto nível

*(Revistas em 26/10.)*

- **Integrações obrigatórias:**
  - o **crawl4ai de código aberto** (licença Apache 2.0), na versão fixa **v0.9.5**, instalado no computador de quem roda
    a skill;
  - o **Claude Code CLI** da pessoa (`claude -p`, pela assinatura dela) como IA da leitura do site;
  - o **Supabase (nearsmart)** com o motor `ob_*`: a fila, o cache e os validadores continuam no banco;
  - a skill `campanha-conexoes`.
  A nota e as mensagens continuam pelo OpenRouter (`ob-cx-ai`).
- **Sem cache de terceiro.** As páginas não passam por provedor nenhum. O texto fica só no computador e só enquanto a
  empresa é lida (RF-17).
- **`robots.txt`:** respeitá-lo é responsabilidade nossa, pela **nossa** conferência (RFC 9309, falha fechada). A do
  crawl4ai **libera a leitura quando o `robots.txt` falha** (prova de 26/10) e não é usada.
- **O IP de quem lê.** Os sites passam a ver o IP do computador (a rede da Luby ou a de casa), e um WAF pode bloquear. Ler
  várias páginas do mesmo site ao mesmo tempo leva a 429 e a IP segurado (prova de 26/10): **uma página por vez em cada
  site**, com intervalo e o `Crawl-delay`.
- **Rede interna.** No computador, um endereço que aponta para a rede interna alcançaria a rede da empresa. O leitor
  **não lê** destino de rede privada, `localhost` ou link-local, nem em redirecionamento.
- **Windows e Mac.** O instalador e o leitor cobrem os dois sistemas. A prova de 26/10 foi só no Windows; o Mac é
  testado na validação.
- **Instalação:** ~1 GB por computador, uma vez (o crawl4ai e o navegador Chromium), num **caminho curto** — o Windows sem
  "caminho longo" recusa arquivos da instalação.
- **Cota da assinatura.** A leitura consome a cota do Claude da pessoa, a mesma da conversa. O consumo é medido em
  equivalente de API e é estimativa.
- **Computador ligado.** A leitura só anda com o computador ligado e sem suspender.
- **LGPD:** páginas de equipe trazem nomes de pessoas. O texto lido fica no computador só enquanto a empresa é lida
  (RF-17), e nenhum nome lido no site vira contato.

*Antes (até 26/10):* crawl4ai Cloud e OpenRouter obrigatórios na leitura; a credencial do provedor de leitura que
contratava plano e comprava crédito, com teto mensal; o cache compartilhado do provedor (empresa em Singapura), com
registros por até 13 meses; o plano gratuito com 10 páginas por minuto; o `jev-router` com preço variável por chamada.

*Detalhes de implementação ficam para a Especificação Técnica.*

## Fora do escopo

- **Nomes de pessoas lidos no site** (páginas de equipe) como novos contatos.
- **Blog e notícias** do site como gatilho de mensagem.
- **Monitorar mudança** de site.
- **Outras skills** do plugin e as **campanhas de lista fria**: a leitura do site é só desta skill.
- **Ler o site da Luby dentro da skill** — é preparação do catálogo (RF-04).
- **Idioma por pessoa** dentro de uma análise (os países aparecem na planilha; a análise segue com um idioma).
- **Aplicar o ajuste `038` em separado:** a regra dele vive no RF-18.
- **A nota e as mensagens** (`ob-cx-ai`, OpenRouter) **não mudam nesta revisão** (26/10). A mesma ideia pode chegar a
  elas depois.
- *(Revisão de 26/10.)* **Modelo de IA instalado no computador** (Ollama e afins): descartado na revisão. **Uma máquina
  fixa da Luby lendo para o time inteiro**: a alternativa da decisão C, não escolhida.

*(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)*
