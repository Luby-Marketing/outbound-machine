# Catálogo de ofertas — proposta v2 (RF-04), aprovada e gravada

> ✅ **Aprovada pela dona em 20/10/2026**, com o ajuste "EUA a partir de 10 funcionários" (já no apêndice), e **gravada na
> tarefa 1.0** pelo `ob_offers_luby_upsert` v2 (contrato CX-86 em `../../README.md`): `modernizacao-de-legado` **v3**
> (convertida do formato 1; "o que resolve" mantido da v2), `agentes-de-ia` **v1** e `staff-augmentation` **v1**. No review
> da 1.0, os setores e os mercados passaram a ser guardados em ordem fixa (setores na ordem da lista, mercados em ordem
> alfabética) — mesmo conteúdo, sem versão nova.
>
> ⚠️ **De onde veio cada campo.** "O que resolve" e os setores de cada oferta saíram das páginas do site da Luby (v1). O
> resto — **porte, cargos que decidem e que influenciam, sinais (com onde e peso) e contraindicações** — saiu da pesquisa
> de ICP e do retrato da rede abaixo, **não** de um trecho do site, e foi aprovado pela dona como tal. Esses campos
> ainda **serão validados com o comercial**: cada ajuste vira uma **versão nova** da oferta (as rodadas já criadas
> guardam a versão de quando nasceram).
>
> **v2, 20/10/2026 (o texto original).** A v1 (sonda, estágio D) tirou do site da Luby o "o que resolve", os setores e
> 4 sinais por oferta, e deixou em "a preencher" o que o site não diz. Esta versão **preenche tudo**, com três bases: o
> site da Luby (sobre, cases e as páginas de cada oferta), uma pesquisa de ICP para serviços de tecnologia (fontes no fim)
> e o retrato das **482 empresas da rede da Karime**.

## Para que serve esta tabela

A skill lê a rede de um vendedor e procura **quem pode virar cliente da Luby**. A oferta é a régua: a nota de cada
pessoa sai do encaixe com ela.

| Camada | Campo | Como a nota usa |
|---|---|---|
| A empresa | setores, porte mínimo **por mercado**, mercados | parte da **base** da nota |
| A pessoa | cargos que decidem, cargos que influenciam | parte da **base** da nota |
| O momento | sinais (onde aparece + peso) | **somam** pontos; a falta de sinal não tira nada |
| O que afasta | contraindicações | só pesam quando **vistas**; nunca escritas como ausência |

- A base sozinha já alcança a faixa de aprovação (RF-18): decisor, numa empresa do setor e do porte, no mercado.
- Fora do setor ou abaixo do porte, a nota fica **menor**, mas ninguém é cortado. O único corte automático é o
  **concorrente** (RF-13).
- **O porte mínimo vale pelo mercado da empresa** (decisão da dona, 20/10: empresa dos EUA conta a partir de **10
  funcionários**). O mercado da empresa é o país da sede no cadastro. Sem sede, valem os países que a leitura do site
  encontrou. Sem nenhum dos dois, vale o **menor** mínimo da oferta, porque a falta de dado não pesa contra ninguém.

## O retrato da rede da Karime

São as 482 empresas onde trabalham as conexões dela, classificadas pela indústria do LinkedIn. É uma estimativa: quem
decide se a empresa é concorrente é a leitura do site.

| Tipo de empresa | Total | BR + EUA | ≥ 50 pessoas | ≥ 200 pessoas |
|---|---:|---:|---:|---:|
| Serviço de TI, consultoria, recrutamento (**provável concorrente**) | 138 | 104 | 68 | 48 |
| Software de produto (SaaS, fintech, plataformas) | 109 | 78 | 51 | 33 |
| Serviços financeiros e seguros | 54 | 40 | 34 | 30 |
| Indústria e automotivo | 27 | 16 | 13 | 12 |
| Varejo e consumo | 24 | 20 | 15 | 13 |
| Telecom, educação, logística, saúde, agro, energia, governo | 42 | 36 | 29 | 25 |
| Outros (marketing, mídia, serviços diversos) | 88 | 59 | 33 | 22 |

**O que isso decide:**

1. **29% da rede é provável concorrente.** É gente do mercado de TI, conectada a quem trabalha numa empresa de TI. O
   corte por concorrente vai tirar muita gente, e é o certo.
2. **Software de produto é o 2º maior grupo** e não concorre com a Luby. É o comprador clássico de staff augmentation
   e costuma ter produto antigo para modernizar. A Luby tem dois cases assim: o ERP de prefeituras refeito como SaaS e o
   ERP white-label modernizado. Por isso **`software_produto` entra nas três ofertas**.
3. **O tamanho da peneira com os portes abaixo, fora as prováveis concorrentes:** em legado e agentes (200+ no Brasil,
   10+ nos EUA), **~163 empresas** (93 no Brasil + 70 nos EUA). Em staff augmentation (50+ no Brasil, 10+ nos EUA),
   **~190** (120 + 70). O mínimo de 10 nos EUA traz 28 empresas americanas a mais do que o de 200.
4. **Sede:** 247 no Brasil, 106 nos EUA, 13 no Canadá, 15 na Índia.

## Como cheguei aos campos

- **O cliente que a Luby já tem é o molde.** Ela tem 540+ clientes, e o site cita Toyota, Siemens, Bridgestone, PwC,
  LexisNexis, Prevent Senior, SafraPay, Inter&Co e Sunwest Bank, com "profundidade especial em serviços financeiros".
  Dos 41 cases do site, 12 são do setor financeiro, e há cases nos EUA (rede de 200 bancos comunitários, adquirente de
  banco). Logo: empresa estabelecida, setor regulado ou de operação pesada, Brasil e EUA.
- **Quem decide e quem influencia são papéis separados.** Num comitê de compra B2B típico entram cerca de 6 cargos. O
  executivo de negócio (CFO, COO) assina, mas quem conduz a avaliação é o técnico (CIO, VP de engenharia). Por isso
  financeiro e operações aparecem como **influenciadores** em legado.
- **Agentes de IA é compra do dono do resultado, não só da TI.** O COO responde pelos indicadores de produtividade, e o
  líder de IA leva o projeto à produção. Pela Forrester, o CIO é chamado quando o projeto da área de negócio trava. Só
  17% das empresas já têm agente em produção e mais de 60% esperam ter em dois anos (Gartner). Mais de 40% dos projetos
  de agente correm risco de cancelamento até 2027, e no máximo 10% das empresas escalam agentes em qualquer área
  (McKinsey). Essa é a dor que a página da Luby ataca: "a maior parte das iniciativas de agente para na demonstração".
- **Sinais de momento.** As vagas abertas são o sinal mais citado. Liderança nova revisa a tecnologia e os
  fornecedores, mas as fontes divergem sobre o peso, então ficou como **médio**. Rodada de investimento e expansão
  criam pico de demanda.
- **Prazo regulatório brasileiro é sinal forte de momento.** A reforma tributária cobra a CBS em 2027 e o IBS a partir
  de 2029, datas que estão na Constituição, e obriga a mexer no faturamento e no ERP. Open Finance, Pix Automático e as
  normas da ANS e da SUSEP também têm prazo. A página de financeiro da Luby já usa esse argumento.
- **"Onde" o sinal aparece.** Tecnologia interna (COBOL, Delphi, RPA) quase nunca está no site da empresa: está no
  **perfil** das pessoas (competências e experiência). Vaga aberta, iniciativa de IA, rodada e prazo regulatório estão
  no **site**. O **cadastro** da empresa só traz setor, porte e sede.

---

## 1. Modernização de legado (`modernizacao-de-legado`)

**O lead ideal, numa frase:** diretor(a) de TI de banco médio, seguradora, operadora de saúde, indústria ou software
house com 200+ pessoas no Brasil (10+ nos EUA), que roda o negócio num sistema com mais de 15 anos.

| Campo | Proposta |
|---|---|
| O que resolve | *Mantido do catálogo atual (versão 2, a do piloto).* Empresa que depende de um sistema antigo e crítico que não pode sair do ar: a regra de negócio está no código e quem a escreveu já saiu, cada funcionalidade nova custa mais que a anterior e o custo de manutenção sobe todo ano com licença de tecnologia antiga, infraestrutura própria e dependência de poucas pessoas. A Luby moderniza com o sistema no ar e sem reescrita total: discovery de até 8 semanas com specs do legado geradas por IA a partir do próprio código, estratégia escolhida por componente (rehost, replatform, refatorar ou reconstruir), migração por etapas com o novo convivendo com o antigo, e o legado só é desligado depois de cada função validada em produção. |
| Setores | servicos_financeiros, seguros, saude, automotivo, agronegocio, energia_utilities, logistica, telecomunicacoes, varejo, industria, software_produto |
| Porte mínimo | **Brasil 200 · EUA 10** funcionários |
| Mercados | BR, US |

**Cargos que decidem**

- CIO
- CTO
- CDO ou Diretor(a) de Transformação Digital
- VP, Diretor(a) ou Superintendente de Tecnologia, TI, Sistemas ou Engenharia
- Head de Tecnologia, TI, Sistemas ou Engenharia
- Gerente de TI ou de Sistemas, quando é o cargo mais alto de tecnologia da empresa

**Cargos que influenciam**

- Arquiteto(a) de software, de soluções ou corporativo (enterprise architect)
- Gerente ou coordenador(a) de sistemas, aplicações, desenvolvimento ou engenharia
- Gerente de infraestrutura, cloud ou datacenter
- Tech lead ou especialista do sistema legado (core, ERP, mainframe)
- CFO ou Diretor(a) Financeiro(a) (paga a manutenção e as licenças)
- COO ou Diretor(a) de Operações (dono do processo que roda no sistema)

**Sinais**

| Sinal | Onde | Peso |
|---|---|---|
| COBOL, mainframe, AS/400 (IBM i), RPG ou Natural/Adabas na experiência atual, nas competências ou no time que a pessoa lidera | perfil | forte |
| Delphi, Visual Basic 6, PowerBuilder, Oracle Forms, Clipper ou Progress em uso no cargo atual | perfil | forte |
| Cargo ou headline com legado, modernização, migração, sustentação de sistemas ou core (ex.: core banking) | perfil | forte |
| Vagas abertas para tecnologia antiga (COBOL, mainframe, Delphi, VB, Oracle Forms, PL/SQL) na página de carreiras | site | forte |
| Framework descontinuado ou regra de negócio em procedures e triggers como parte central do trabalho (ex.: .NET Framework antigo, PL/SQL) | perfil | medio |
| Migração para nuvem (AWS, Azure, Google Cloud) ou saída de datacenter próprio em andamento | perfil | medio |
| A pessoa assumiu o cargo de decisão em tecnologia há menos de 12 meses | perfil | medio |
| A empresa mostra que opera sistema próprio há muitos anos (ex.: "desde 1995", core, ERP ou plataforma própria) | site | medio |
| Obrigação regulatória com prazo que exige mexer no sistema (reforma tributária CBS/IBS, Open Finance, Pix Automático, normas da ANS ou da SUSEP) | site | medio |
| Fusão, aquisição ou incorporação recente, com sistemas a integrar | site | medio |

**Contraindicações** (as três primeiras valem para as três ofertas)

- A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)
- A pessoa sinaliza que procura emprego (Open to Work, "em transição", "buscando nova oportunidade")
- Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)
- Startup em estágio inicial, fundada nos últimos 5 anos, com produto nascido na nuvem

---

## 2. Agentes de IA (`agentes-de-ia`)

**O lead ideal, numa frase:** COO, diretor(a) de operações ou de atendimento, ou líder de dados e IA, numa empresa de
200+ pessoas no Brasil (10+ nos EUA) com fila, documento ou atendimento em volume, ou com um piloto de IA que não
chegou à produção.

| Campo | Proposta |
|---|---|
| O que resolve | Empresa com operação que depende de gente tratando fila, documento ou atendimento repetitivo, ou com piloto de IA que parou na demonstração. A Luby constrói agentes de IA integrados aos sistemas que a empresa já usa, cada um dono de um resultado: discovery de até 4 semanas com os casos priorizados, métrica de negócio e ponto de cancelamento definidos antes da primeira linha de código, e produção com governança, registro imutável de cada decisão e botão de desligar. |
| Setores | servicos_financeiros, seguros, saude, varejo, logistica, telecomunicacoes, educacao, energia_utilities, automotivo, agronegocio, industria, software_produto |
| Porte mínimo | **Brasil 200 · EUA 10** funcionários |
| Mercados | BR, US |

**Cargos que decidem**

- CEO ou fundador(a), em empresa de até 1.000 funcionários
- COO ou Diretor(a) de Operações
- CIO ou CTO
- CDO, Chief AI Officer, Head ou Diretor(a) de Dados e IA
- Diretor(a) de Inovação ou de Transformação Digital
- Diretor(a) de Atendimento, Customer Experience ou Customer Success

**Cargos que influenciam**

- Gerente de operações, backoffice ou processos
- Gerente de atendimento ou de CX
- Líder de automação, RPA ou excelência operacional
- Gerente ou arquiteto(a) de dados; engenheiro(a) de IA ou de machine learning
- Product manager de IA ou de plataforma
- Gerente de riscos, compliance ou segurança da informação (aprova a governança)
- CFO ou Diretor(a) Financeiro(a), quando o caso é backoffice financeiro

**Sinais**

| Sinal | Onde | Peso |
|---|---|---|
| Cargo ou headline com IA, IA generativa, agentes, LLM, automação inteligente ou dados e IA | perfil | forte |
| A empresa anuncia iniciativa, piloto ou laboratório de IA, ou assistente virtual próprio | site | forte |
| Vagas abertas de engenharia de IA, machine learning, dados ou automação na página de carreiras | site | forte |
| Experiência com RPA ou centro de automação (UiPath, Automation Anywhere, Blue Prism, Power Automate) | perfil | medio |
| Central de atendimento, SAC ou backoffice de alto volume (ex.: "milhões de clientes", "central de relacionamento") | site | medio |
| Processo intensivo em documento: propostas, sinistros, guias, laudos, notas fiscais, contratos, cadastro de clientes (KYC) | site | medio |
| A pessoa assumiu cargo de decisão em operações, tecnologia ou IA há menos de 12 meses | perfil | medio |
| Setor regulado que exige decisão auditável (financeiro, seguros, saúde, energia, telecom) | empresa | medio |

**Contraindicações**

- A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)
- A pessoa sinaliza que procura emprego (Open to Work, "em transição", "buscando nova oportunidade")
- Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)
- A empresa vende plataforma ou produto de agentes de IA, chatbot ou RPA (fornece a mesma solução)

---

## 3. Staff augmentation (`staff-augmentation`)

**O lead ideal, numa frase:** CTO, VP ou head de engenharia de uma empresa de software ou com produto digital próprio,
de 50+ pessoas no Brasil (10+ nos EUA), com vagas de engenharia abertas ou um projeto com prazo.

| Campo | Proposta |
|---|---|
| O que resolve | Empresa cujo roadmap espera por vaga de engenharia que não fecha, ou que precisa de capacidade extra por alguns meses sem contratar fixo. A Luby aloca engenheiros sêniores pré-avaliados (front-end, back-end, mobile, dados, DevOps, QA e IA), que entram no time e no processo do cliente em até 7 dias, contra 30 a 90 de uma contratação interna, com renovação mensal, capacidade ajustável e cobrança por hora trabalhada, sem encargos nem estrutura na conta do cliente. |
| Setores | servicos_financeiros, seguros, saude, automotivo, agronegocio, energia_utilities, logistica, telecomunicacoes, varejo, industria, educacao, software_produto, outro |
| Porte mínimo | **Brasil 50 · EUA 10** funcionários |
| Mercados | BR, US |

**Cargos que decidem**

- CTO
- VP, Diretor(a) ou Head de Engenharia, Tecnologia ou Desenvolvimento
- CIO ou Diretor(a) de TI, em empresa cujo negócio principal não é software
- Gerente de engenharia ou de desenvolvimento, em empresa de até 500 funcionários
- CEO ou fundador(a) técnico(a), em empresa de até 200 funcionários

**Cargos que influenciam**

- Engineering manager, tech lead ou líder técnico(a)
- CPO, Head ou Gerente de Produto (o roadmap espera a vaga)
- Arquiteto(a) de software
- Gerente de projetos ou PMO de tecnologia
- Tech recruiter ou líder de aquisição de talentos de tecnologia
- Compras ou procurement de TI, em empresa acima de 1.000 funcionários

**Sinais**

| Sinal | Onde | Peso |
|---|---|---|
| Várias vagas abertas de engenharia de software na página de carreiras (desenvolvimento, mobile, dados, DevOps, QA) | site | forte |
| A pessoa diz que está contratando para o time de tecnologia ("We're hiring", "contratando", "#hiring" na headline ou no Sobre) | perfil | forte |
| Rodada de investimento, lançamento de produto ou expansão para novo país anunciados recentemente | site | medio |
| Projeto com prazo regulatório (Open Finance, Pix Automático, Drex, reforma tributária CBS/IBS, padrão TISS) | site | medio |
| O time que a pessoa lidera usa stack que a Luby aloca (React, Node.js, Java, .NET, Python, Go, iOS/Android, AWS/Azure/GCP, dados) | perfil | medio |
| A pessoa assumiu a liderança de engenharia há menos de 12 meses | perfil | medio |

**Contraindicações**

- A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)
- A pessoa sinaliza que procura emprego (Open to Work, "em transição", "buscando nova oportunidade")
- Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)
- A empresa é agência de recrutamento, staffing ou headhunting
- A empresa anunciou demissões ou congelamento de contratações na área de tecnologia

---

## As 4 perguntas da v1, respondidas

1. **"Onde" dos sinais técnicos:** COBOL, Delphi, monolito, RPA e stack passaram para **perfil**. No **site** ficaram
   só o que uma empresa publica: vagas, iniciativa de IA, rodada, prazo regulatório, "desde 19xx", fusão.
2. **Setores de staff augmentation:** a oferta serve **qualquer empresa com time de tecnologia**. Entram todos os
   setores, menos governo e os dois que são do próprio mercado da Luby (`servicos_de_ti`, `consultoria`).
3. **Contraindicações:** quatro ou cinco por oferta, todas **algo que se vê**. Nenhuma está escrita como ausência, que
   o cadastro recusa.
4. **"Outro" em agentes de IA:** saiu, porque a oferta pede operação com volume, e "outro" não diz isso à nota. Só
   staff augmentation mantém "outro" (mídia, entretenimento e serviços com produto digital também contratam
   engenheiros).

## Para o comercial validar

| # | Ponto | O que propus | Por quê | Decisão (20/10) |
|---|---|---|---|---|
| 1 | Porte mínimo no Brasil | 200 em legado e agentes; 50 em staff augmentation (nos EUA, 10 nas três — **já decidido pela dona**) | projeto de legado e de agente pede orçamento e operação de empresa média; alocar 1 ou 2 engenheiros cabe numa empresa de 50 | aprovado pela dona como proposto, com "EUA a partir de 10"; a validar com o comercial |
| 2 | Governo | fora dos setores e como contraindicação | contato pelo LinkedIn não vira contrato com órgão público, que contrata por licitação. Se a Luby vende por licitação, tirar | aprovado como proposto; a validar com o comercial |
| 3 | Mercados | BR e US nas três | os dois escritórios da Luby. O Canadá (13 empresas na rede, mesmo fuso dos EUA) pode entrar em staff augmentation | aprovado como proposto (BR e US; Canadá **não** entrou); a validar com o comercial |
| 4 | Gerente de TI decide? | sim, quando é o cargo mais alto de tecnologia | em empresa de 200 a 1.000 pessoas costuma ser quem assina | aprovado como proposto; a validar com o comercial |
| 5 | CEO decide agentes? | sim, até 1.000 funcionários | agente é compra de resultado; em empresa média o CEO patrocina | aprovado como proposto; a validar com o comercial |
| 6 | Software de produto | nas três ofertas | 2º maior grupo da rede; cases de software house modernizada; comprador típico de alocação | aprovado como proposto; a validar com o comercial |
| 7 | Fuso horário no texto | **fora** do "o que resolve" de staff augmentation | o site da Luby não fala de fuso. Para a campanha nos EUA, "engenheiros no fuso das Américas" ajuda — o comercial decide se pode ser dito | aprovado como proposto (sem fuso no texto); o comercial decide se pode entrar |

## Apêndice — os campos no formato do cadastro (formato 2)

Pronto para a tarefa 1.0, depois do "sim". Mercados em código ISO do país; o porte mínimo é um objeto por mercado
(mercado sem chave = sem mínimo). "O que resolve" é o da tabela de cada oferta.

```json
[
  {
    "id": "modernizacao-de-legado",
    "name": "Modernização de legado",
    "setores": ["servicos_financeiros", "seguros", "saude", "automotivo", "agronegocio", "energia_utilities",
                "logistica", "telecomunicacoes", "varejo", "industria", "software_produto"],
    "porte_minimo": {"BR": 200, "US": 10},
    "cargos_decidem": ["CIO", "CTO", "CDO ou Diretor(a) de Transformação Digital",
      "VP, Diretor(a) ou Superintendente de Tecnologia, TI, Sistemas ou Engenharia",
      "Head de Tecnologia, TI, Sistemas ou Engenharia",
      "Gerente de TI ou de Sistemas, quando é o cargo mais alto de tecnologia da empresa"],
    "cargos_influenciam": ["Arquiteto(a) de software, de soluções ou corporativo (enterprise architect)",
      "Gerente ou coordenador(a) de sistemas, aplicações, desenvolvimento ou engenharia",
      "Gerente de infraestrutura, cloud ou datacenter",
      "Tech lead ou especialista do sistema legado (core, ERP, mainframe)",
      "CFO ou Diretor(a) Financeiro(a) (paga a manutenção e as licenças)",
      "COO ou Diretor(a) de Operações (dono do processo que roda no sistema)"],
    "sinais": [
      {"texto": "COBOL, mainframe, AS/400 (IBM i), RPG ou Natural/Adabas na experiência atual, nas competências ou no time que a pessoa lidera", "onde": "perfil", "peso": "forte"},
      {"texto": "Delphi, Visual Basic 6, PowerBuilder, Oracle Forms, Clipper ou Progress em uso no cargo atual", "onde": "perfil", "peso": "forte"},
      {"texto": "Cargo ou headline com legado, modernização, migração, sustentação de sistemas ou core (ex.: core banking)", "onde": "perfil", "peso": "forte"},
      {"texto": "Vagas abertas para tecnologia antiga (COBOL, mainframe, Delphi, VB, Oracle Forms, PL/SQL) na página de carreiras", "onde": "site", "peso": "forte"},
      {"texto": "Framework descontinuado ou regra de negócio em procedures e triggers como parte central do trabalho (ex.: .NET Framework antigo, PL/SQL)", "onde": "perfil", "peso": "medio"},
      {"texto": "Migração para nuvem (AWS, Azure, Google Cloud) ou saída de datacenter próprio em andamento", "onde": "perfil", "peso": "medio"},
      {"texto": "A pessoa assumiu o cargo de decisão em tecnologia há menos de 12 meses", "onde": "perfil", "peso": "medio"},
      {"texto": "A empresa mostra que opera sistema próprio há muitos anos (ex.: \"desde 1995\", core, ERP ou plataforma própria)", "onde": "site", "peso": "medio"},
      {"texto": "Obrigação regulatória com prazo que exige mexer no sistema (reforma tributária CBS/IBS, Open Finance, Pix Automático, normas da ANS ou da SUSEP)", "onde": "site", "peso": "medio"},
      {"texto": "Fusão, aquisição ou incorporação recente, com sistemas a integrar", "onde": "site", "peso": "medio"}
    ],
    "contraindicacoes": [
      "A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)",
      "A pessoa sinaliza que procura emprego (Open to Work, \"em transição\", \"buscando nova oportunidade\")",
      "Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)",
      "Startup em estágio inicial, fundada nos últimos 5 anos, com produto nascido na nuvem"
    ],
    "mercados": ["BR", "US"]
  },
  {
    "id": "agentes-de-ia",
    "name": "Agentes de IA",
    "setores": ["servicos_financeiros", "seguros", "saude", "varejo", "logistica", "telecomunicacoes", "educacao",
                "energia_utilities", "automotivo", "agronegocio", "industria", "software_produto"],
    "porte_minimo": {"BR": 200, "US": 10},
    "cargos_decidem": ["CEO ou fundador(a), em empresa de até 1.000 funcionários", "COO ou Diretor(a) de Operações",
      "CIO ou CTO", "CDO, Chief AI Officer, Head ou Diretor(a) de Dados e IA",
      "Diretor(a) de Inovação ou de Transformação Digital",
      "Diretor(a) de Atendimento, Customer Experience ou Customer Success"],
    "cargos_influenciam": ["Gerente de operações, backoffice ou processos", "Gerente de atendimento ou de CX",
      "Líder de automação, RPA ou excelência operacional",
      "Gerente ou arquiteto(a) de dados; engenheiro(a) de IA ou de machine learning",
      "Product manager de IA ou de plataforma",
      "Gerente de riscos, compliance ou segurança da informação (aprova a governança)",
      "CFO ou Diretor(a) Financeiro(a), quando o caso é backoffice financeiro"],
    "sinais": [
      {"texto": "Cargo ou headline com IA, IA generativa, agentes, LLM, automação inteligente ou dados e IA", "onde": "perfil", "peso": "forte"},
      {"texto": "A empresa anuncia iniciativa, piloto ou laboratório de IA, ou assistente virtual próprio", "onde": "site", "peso": "forte"},
      {"texto": "Vagas abertas de engenharia de IA, machine learning, dados ou automação na página de carreiras", "onde": "site", "peso": "forte"},
      {"texto": "Experiência com RPA ou centro de automação (UiPath, Automation Anywhere, Blue Prism, Power Automate)", "onde": "perfil", "peso": "medio"},
      {"texto": "Central de atendimento, SAC ou backoffice de alto volume (ex.: \"milhões de clientes\", \"central de relacionamento\")", "onde": "site", "peso": "medio"},
      {"texto": "Processo intensivo em documento: propostas, sinistros, guias, laudos, notas fiscais, contratos, cadastro de clientes (KYC)", "onde": "site", "peso": "medio"},
      {"texto": "A pessoa assumiu cargo de decisão em operações, tecnologia ou IA há menos de 12 meses", "onde": "perfil", "peso": "medio"},
      {"texto": "Setor regulado que exige decisão auditável (financeiro, seguros, saúde, energia, telecom)", "onde": "empresa", "peso": "medio"}
    ],
    "contraindicacoes": [
      "A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)",
      "A pessoa sinaliza que procura emprego (Open to Work, \"em transição\", \"buscando nova oportunidade\")",
      "Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)",
      "A empresa vende plataforma ou produto de agentes de IA, chatbot ou RPA (fornece a mesma solução)"
    ],
    "mercados": ["BR", "US"]
  },
  {
    "id": "staff-augmentation",
    "name": "Staff augmentation",
    "setores": ["servicos_financeiros", "seguros", "saude", "automotivo", "agronegocio", "energia_utilities",
                "logistica", "telecomunicacoes", "varejo", "industria", "educacao", "software_produto", "outro"],
    "porte_minimo": {"BR": 50, "US": 10},
    "cargos_decidem": ["CTO", "VP, Diretor(a) ou Head de Engenharia, Tecnologia ou Desenvolvimento",
      "CIO ou Diretor(a) de TI, em empresa cujo negócio principal não é software",
      "Gerente de engenharia ou de desenvolvimento, em empresa de até 500 funcionários",
      "CEO ou fundador(a) técnico(a), em empresa de até 200 funcionários"],
    "cargos_influenciam": ["Engineering manager, tech lead ou líder técnico(a)",
      "CPO, Head ou Gerente de Produto (o roadmap espera a vaga)", "Arquiteto(a) de software",
      "Gerente de projetos ou PMO de tecnologia",
      "Tech recruiter ou líder de aquisição de talentos de tecnologia",
      "Compras ou procurement de TI, em empresa acima de 1.000 funcionários"],
    "sinais": [
      {"texto": "Várias vagas abertas de engenharia de software na página de carreiras (desenvolvimento, mobile, dados, DevOps, QA)", "onde": "site", "peso": "forte"},
      {"texto": "A pessoa diz que está contratando para o time de tecnologia (\"We're hiring\", \"contratando\", \"#hiring\" na headline ou no Sobre)", "onde": "perfil", "peso": "forte"},
      {"texto": "Rodada de investimento, lançamento de produto ou expansão para novo país anunciados recentemente", "onde": "site", "peso": "medio"},
      {"texto": "Projeto com prazo regulatório (Open Finance, Pix Automático, Drex, reforma tributária CBS/IBS, padrão TISS)", "onde": "site", "peso": "medio"},
      {"texto": "O time que a pessoa lidera usa stack que a Luby aloca (React, Node.js, Java, .NET, Python, Go, iOS/Android, AWS/Azure/GCP, dados)", "onde": "perfil", "peso": "medio"},
      {"texto": "A pessoa assumiu a liderança de engenharia há menos de 12 meses", "onde": "perfil", "peso": "medio"}
    ],
    "contraindicacoes": [
      "A empresa vende desenvolvimento de software sob demanda, outsourcing, staff augmentation, consultoria de TI ou fábrica de software (concorrente)",
      "A pessoa sinaliza que procura emprego (Open to Work, \"em transição\", \"buscando nova oportunidade\")",
      "Órgão público da administração direta, que contrata por licitação (prefeitura, secretaria, autarquia)",
      "A empresa é agência de recrutamento, staffing ou headhunting",
      "A empresa anunciou demissões ou congelamento de contratações na área de tecnologia"
    ],
    "mercados": ["BR", "US"]
  }
]
```

## Fontes

**Site da Luby** (lido em 20/10): [sobre](https://luby.com.br/about/) · [cases](https://luby.com.br/cases/) ·
[modernização de legado](https://luby.com.br/legacy-modernization/) ·
[agentes](https://luby.com.br/desenvolvimento-de-agentes/) ·
[staff augmentation](https://luby.com.br/staff-augmentation/) · [financeiro](https://luby.com.br/industrias/financeiro/) ·
[seguros](https://luby.com.br/industrias/seguros/).

**Pesquisa de ICP** (a maior parte do que existe aberto é conteúdo de fornecedor; usei como direção, não como número
exato):

- Agentes: [Gartner — Hype Cycle for Agentic AI 2026](https://www.gartner.com/en/articles/hype-cycle-for-agentic-ai) ·
  [McKinsey — The State of AI](https://www.mckinsey.com/capabilities/quantumblack/our-insights/the-state-of-ai) ·
  [Forrester — previsões 2026 (iTWire)](https://itwire.com/it-industry-news/strategy/forrester-unveils-2026-predictions-for-ai-and-tech-leadership.html) ·
  [Por que projetos de agente são cancelados](https://www.digitalapplied.com/blog/agentic-ai-project-cancellations-gartner-40-percent-2026) ·
  [Zapier — pesquisa de adoção de agentes](https://zapier.com/blog/ai-agents-survey/)
- Legado: [Gartner — Consult the Board: Legacy Application Modernization](https://www.gartner.com/en/documents/6402275) ·
  [Revista Apólice — core e nuvem em bancos e seguradoras](https://revistaapolice.com.br/2026/02/entre-o-core-e-a-nuvem-como-bancos-e-seguradoras-estao-redesenhando-seu-futuro-digital/) ·
  [Segs — core e nuvem](https://www.segs.com.br/seguros/440292-futuro-digital-de-bancos-e-seguradoras-passa-pela-integracao-entre-core-e-nuvem) ·
  [Xenoss — guia de modernização de COBOL para CIO](https://xenoss.io/blog/cobol-modernization-cio-guide) ·
  [CIO Dive — IA na modernização de mainframe](https://www.ciodive.com/news/ai-shifts-mainframe-modernization-strategy/825677/)
- Reforma tributária: [IT Forum — impactos na TI e nos ERPs até 2027](https://itforum.com.br/?p=9614428) ·
  [Baguete — "se você ainda não começou, já está atrasado"](https://www.baguete.com.br/noticias/reforma-tributaria-se-voce-ainda-nao-comecou-ja-esta-atrasado)
- Staff augmentation: [Deloitte — nearshoring](https://www.deloitte.com/us/en/services/consulting/articles/nearshoring-as-offshore-alternative.html) ·
  [Near — nearshore staff augmentation](https://www.hirewithnear.com/services/nearshore-staff-augmentation) ·
  [BEON — staff augmentation na América Latina](https://beon.tech/blog/it-staff-augmentation-companies-latam/)
- Comitê de compra e sinais: [Belkins — estudo de comitê de compra 2026](https://belkins.io/blog/b2b-buying-committee-study) ·
  [Autobound — sinais de contratação](https://autobound.ai/blog/hiring-signals-b2b-sales-guide) ·
  [Landbase — sinais de compra](https://landbase.com/blog/what-buying-signals-mean-in-b2b-sales)
