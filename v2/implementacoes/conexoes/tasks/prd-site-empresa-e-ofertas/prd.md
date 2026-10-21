# Documento de Requisitos do Produto (PRD)
## Catálogo de ofertas estruturado e leitura do site das empresas (`/gerar-campanha-conexoes`)

> **RF próprios, de RF-01 em diante.** Estende o [`prd-campanha-conexoes`](../prd-campanha-conexoes/prd.md). Decisões
> fechadas com a Karime em 2026-10-20, depois do piloto ([`../../PILOTO-conexoes.md`](../../PILOTO-conexoes.md)).
> Absorve o ajuste da nota não aplicado ([`../../038_ob_cx_prompt_score_sinal.sql`](../../038_ob_cx_prompt_score_sinal.sql)).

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

## Objetivos

- **≥ 85%** das empresas com site cadastrado têm o site **lido com sucesso**.
- **100%** das afirmações sobre a empresa — na decisão, no resumo, na nota e na mensagem — têm **evidência** (trecho do
  site e endereço da página).
- Custo do site **≤ US$ 0,01 por empresa** na decisão da home e **≤ US$ 0,05** no aprofundamento.
- **≤ 30 minutos** a mais na análise de uma rede com ~600 empresas.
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
- Como **operador**, quero que o site lido numa análise **sirva para as próximas**, sem pagar de novo.
- Como **mantenedora do catálogo**, quero que cada oferta diga com clareza setores, portes, cargos, sinais e
  contraindicações, a partir do que a Luby publica, revisado por mim.

**Casos de borda:** empresa sem site; site fora do ar; home vazia ou só com login; redirecionamento para outro domínio
(aquisição); página bloqueada pelo `robots.txt`; site em outro idioma; empresa de produto de software (cliente possível,
não concorrente); várias pessoas na mesma empresa; resumo com mais de 90 dias; créditos do provedor esgotados no meio;
oferta cujo site não diz as contraindicações.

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

**RF-07** — A leitura do site acontece **junto da leitura dos perfis**, no **mesmo "sim"**: o quadro de custo e tempo
mostra o site numa **linha própria**, e o custo é **somado ao teto de gasto da análise**.

**RF-08** — A unidade é a **empresa**: cada site é lido uma vez e reaproveitado por **90 dias**; depois, a leitura é
refeita, com o custo mostrado antes.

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

**RF-17** — A decisão e o resumo ficam **guardados junto da empresa**, consultáveis depois. O texto das páginas lidas
também é guardado, em local privado, **enquanto o resumo valer**; refazer a leitura o substitui.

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

**RF-22** — Antes do "sim", o custo projetado do site aparece **somado** ao dos perfis; se o teto da análise estiver
perto durante a leitura, ela **para e pergunta**.

**RF-23** — O provedor de leitura é usado por uma **conta da Luby com teto de gasto mensal** configurado (US$ 20 no
início), e a credencial fica guardada como segredo, nunca em arquivo.

**RF-24** — As falhas são **nomeadas pela natureza**: créditos ou teto mensal do provedor esgotados (configuração —
para tudo e avisa), site que não abriu (dado daquela empresa — segue), provedor fora do ar (passageiro — tenta de novo).

### 6. Entrada em produção

**RF-25** — **Antes de construir**, uma **sonda** real lê **20 sites da rede da Karime** (decisores, concorrentes,
sites fora do ar, em inglês) e o **site da Luby**, e mede taxa de leitura, créditos e tempo por site, se a leitura em
profundidade do provedor está aberta para a conta, e a qualidade de cada campo, lida texto a texto.

**RF-26** — O **modelo de decisão da home é o `typesafe/jev-router`**, confirmado na sonda contra um modelo fixo; o
**modelo do resumo profundo é escolhido pela sonda**, pela qualidade e pelo custo medidos.

## Experiência do usuário

Mesma skill e mesmo comando, em pt-BR, para usuário não-técnico: **esconder a máquina, nunca esconder uma decisão**.

- A leitura do site **não cria parada nova**: entra no "sim" da leitura dos perfis, com o custo numa linha própria.
- Na triagem, **"empresa concorrente"** aparece como motivo de saída, em português.
- Na planilha 1, cabeçalhos legíveis; motivo e confiança em **texto**, nunca cor nem código.
- O que vem do site é **"o site da empresa"** — nunca "crawl", "Markdown" ou nome de provedor.
- Erro sempre com o que fazer a seguir, pela natureza (RF-24). Saída textual e estruturada, estados rotulados por escrito.

## Restrições técnicas de alto nível

- **Integrações obrigatórias:** **crawl4ai Cloud** (leitura do site, API hospedada), **OpenRouter** (decisão e resumo),
  **Supabase (nearsmart)** com o motor `ob_*`, e a skill `campanha-conexoes`.
- **A credencial do provedor de leitura consegue contratar plano e comprar crédito** no cartão da conta: teto mensal
  obrigatório e credencial só como segredo do servidor.
- **O provedor guarda páginas num cache compartilhado** e registros de uso por até 13 meses (empresa em Singapura):
  aceitável para site público de empresa, registrado como dependência.
- **`robots.txt`:** respeitá-lo é responsabilidade nossa, pelos termos do provedor.
- **LGPD:** páginas de equipe trazem nomes de pessoas — o texto lido fica em local privado só enquanto o resumo valer, e
  nenhum nome lido no site vira contato.
- **Limites do provedor:** o plano gratuito lê 10 páginas por minuto; a meta de tempo (≤ 30 min) depende do plano pago.
- **Modelo de decisão com preço variável:** o `jev-router` escolhe o modelo a cada chamada; a projeção é estimativa e o
  teto da análise usa o custo real de cada chamada.

*Detalhes de implementação ficam para a Especificação Técnica.*

## Fora do escopo

- **Nomes de pessoas lidos no site** (páginas de equipe) como novos contatos.
- **Blog e notícias** do site como gatilho de mensagem.
- **Monitorar mudança** de site.
- **Outras skills** do plugin e as **campanhas de lista fria**: a leitura do site é só desta skill.
- **Ler o site da Luby dentro da skill** — é preparação do catálogo (RF-04).
- **Idioma por pessoa** dentro de uma análise (os países aparecem na planilha; a análise segue com um idioma).
- **Aplicar o ajuste `038` em separado:** a regra dele vive no RF-18.

*(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)*
