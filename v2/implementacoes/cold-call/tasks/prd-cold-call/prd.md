# Documento de Requisitos do Produto (PRD)

**Feature:** Skill `/cold-call` — fila de ligação por engajamento (motor `ob_*`) · **Rascunho:** 13/10/2026 · **Status:** escopo da v1 revisto em 13/10/2026 nos esclarecimentos da TechSpec; [TechSpec](techspec.md) escrita, aguardando Tasks.

> Escopo de produto (o QUÊ e o PORQUÊ). Fatos técnicos, números validados e o log de decisões estão em [`contexto-e-decisoes.md`](contexto-e-decisoes.md). A régua de domínio é [`../../regra-cold-call-sinais-engajamento.md`](../../regra-cold-call-sinais-engajamento.md). O COMO está em [`techspec.md`](techspec.md).

> **Revisão de 13/10/2026 (decisões D12 a D21).** A v1 passou a ser **só a geração da lista**: o registro do desfecho das ligações (histórico `cold_call_log`, modo importar e botões no painel) foi para a **fase 2**. A lista passou a entregar **todas as faixas**, não só as acionáveis, com a pontuação nas **três janelas** (7, 14 e 30 dias); quem ainda não tem telefone **aparece mesmo assim**; e cada pessoa sai marcada como **nova ou antiga**, conforme já tenha saído numa lista anterior, com destaque para quem **subiu de faixa** desde então. A numeração dos objetivos e requisitos foi mantida; o que saiu da v1 está marcado como *fase 2*.

## Visão Geral

A skill `/cold-call` entrega ao **time comercial** uma **fila priorizada de leads para ligar**, montada a partir dos **sinais reais de engajamento** com a cadência de outbound (motor `ob_*`): quem abriu e-mails de verdade (com filtro de robô), clicou em links ou aceitou conexão no LinkedIn. Cada lead vem **pontuado** nas janelas de 7, 14 e 30 dias, **classificado por faixa** (ligar urgente / ligar / aquecer / cadência), **segmentado por mercado (BR/US)** e com **telefone já preenchido** (enriquecido pelo Apollo em processo à parte).

**Problema que resolve:** hoje não há uma fila de cold call confiável — a antiga `cold_call_queue` (jornada legada) era dominada por aceites de LinkedIn sem leitura real e inflada por aberturas-robô. A skill substitui isso por uma lista de engajamento real, ordenada da pessoa mais quente para a mais fria. Na v1 a skill **não registra** o desfecho das ligações: o histórico e a fila que se limpa sozinha ficam para a fase 2. Ela registra apenas **quais listas entregou**, para marcar quem é **novo** e quem **já saiu** numa lista anterior.

**Para quem:** o **comercial/BDR** (quem liga) e **Marketing** (quem opera a skill e entrega a lista). O lead não interage com nada disto — é mecânica interna.

**Valor:** foco do esforço de ligação em quem realmente demonstrou interesse; nada de "arrastar cartão". *(Fase 2: histórico de ligações auditável.)*

## Objetivos

- **O1 — Priorização confiável:** entregar só leads com engajamento **real** (filtro de robô aplicado), ordenados por intenção (faixa + recência do sinal).
- **O2 — Pronto para discar:** telefone preenchido para todos que o enriquecimento encontrar. Quem ainda não tem aparece na lista com o campo em branco e a situação (aguardando / não encontrado), porque as faixas mais frias podem receber outra ação que não a ligação.
- **O3 — Ciclo fechado** *(fase 2)*: todo desfecho de ligação volta ao banco; a fila exclui ou adia o lead conforme o desfecho.
- **O4 — Segmentação por mercado:** a lista separa **BR** e **US** para o operador de cada mercado.
- **O5 — Baixo atrito:** o operador escolhe o formato (planilha ou painel) no momento da chamada.

Métricas a acompanhar: nº de leads por faixa, por janela e por mercado; nº de leads novos por lista; % da lista entregue com telefone; nº de leads aguardando telefone. *(Fase 2: nº de ligações registradas por desfecho; taxa de resposta positiva.)*

## Histórias de Usuário

**Comercial/BDR (primária).**
- Como BDR, quero uma lista de quem demonstrou interesse **de verdade**, da pessoa mais quente para a mais fria, já com telefone e com o motivo do contato, para ligar sem perder tempo com quem só teve abertura-robô.
- Como BDR, quero ver **só o meu mercado** (BR ou US).
- Como BDR, quero saber quem é **novo na lista** e quem eu já recebi antes, para começar pelos novos e por quem esquentou desde a última lista.
- *(Fase 2)* Como BDR, quero **registrar o resultado** de cada ligação (recusou / tentar depois / positivo) para não ligar duas vezes e manter histórico.

**Marketing (primária — operador).**
- Como Marketing, quero **gerar a fila** sob demanda e escolher entregar como **planilha (CSV)** ou **painel (artifact)**. *(D29: o painel é um arquivo, não uma página publicada.)*
- *(Fase 2)* Como Marketing, quero **reimportar** os desfechos que o comercial registrou para atualizar o banco.

**Casos de borda.**
- Quem **respondeu** à cadência sai da regra (vai para tratamento humano), não entra na fila.
- Quem está em **empresa bloqueada** ou tem **reunião/oportunidade no HubSpot** aparece **sinalizado** (nota), para o operador decidir — não é removido silenciosamente.
- Lead sem telefone aparece na lista com o campo em branco; o enriquecimento busca o número em paralelo.
- Na v1, quem **já recebeu ligação** continua aparecendo enquanto pontuar na janela — não há controle de "já liguei". Há a marca **novo/antigo**, que diz só se a pessoa já saiu numa lista.
- Uma lista gerada só para conferir (prévia) **não** conta como entregue: a marca só muda quando o operador confirma o registro.

## Principais funcionalidades

Requisitos funcionais (numerados):

- **RF-01 — Fila por engajamento:** montar a lista a partir da régua de pontuação validada (aberturas reais, dias distintos, e-mails distintos, clique, aceite de LinkedIn combinado com abertura), com o filtro de robô obrigatório. Fonte: motor `ob_*`.
- **RF-02 — Faixas e janelas:** classificar cada lead em **ligar urgente (5+)**, **ligar (4)**, **aquecer (3)** ou **cadência (0–2)** e mostrar a pontuação nas janelas de **7, 14 e 30 dias** lado a lado. A fila entrega **todas as faixas**, ordenadas da mais quente para a mais fria.
- **RF-03 — Segmentação por mercado:** marcar **BR/US** (derivado da campanha, calculado na própria fila) e permitir filtrar por mercado.
- **RF-04 — Telefone pronto:** preencher o telefone de quem o enriquecimento Apollo (processo à parte) já encontrou; quem ainda não tem aparece com o campo em branco e a situação (aguardando / não encontrado); limpar formatação herdada de planilha.
- **RF-05 — Exclusões do motor:** não listar quem está `unsubscribed`, `hard_bounced`, `do_not_contact` ou que já respondeu à cadência.
- **RF-06 — Sinais de atenção (nota, não filtro):** anexar coluna de nota quando a empresa estiver na lista de bloqueio ou houver reunião/oportunidade registrada no **espelho local** do HubSpot.
- **RF-07 — Modos:** na v1, só **gerar** (lê a fila e entrega a lista). O modo **importar** (recebe os desfechos e grava no histórico) é *fase 2*.
- **RF-08 — Escolha de formato:** ao gerar, a skill pergunta **CSV ou painel (artifact)**. *(D29, que revê a D27: o painel sai sempre como arquivo na pasta da sessão; a pergunta é "planilha ou painel".)*
- **RF-09 — Painel de ligação (artifact), só de consulta:** aba *Todos* (com filtro por mercado) e aba *Top 50 mais quentes* (por recência do sinal); colunas: nome, empresa, cargo, telefone, LinkedIn, motivo, país, além da faixa, dos pontos por janela e da marca novo/antigo. Os botões de desfecho e a exportação são *fase 2*. *(D25: mostra também o e-mail. D28: os filtros valem para as duas abas, e a Top 50 são os 50 sinais mais recentes entre quem passa neles.)*
- **RF-10 — Registro de desfecho** *(fase 2)*: gravar cada ligação no histórico (`cold_call_log`); **resposta positiva** e **recusa** retiram o lead da fila; **tentar de novo** reagenda (ex.: +3 dias).
- **RF-11 — Novo ou antigo:** marcar cada lead como **novo** (nunca saiu numa lista) ou **antigo** (já saiu), com a data da primeira entrega. Para isso, ao final de cada geração a skill pergunta se registra a lista como entregue. Quem já saiu e **subiu de faixa** desde a última entrega aparece destacado, com a faixa anterior.

## Experiência do usuário

- **Fluxo principal:** Marketing roda `/cold-call [mercado]` → vê o resumo (pessoas por faixa e janela, quantas novas, quantas subiram de faixa, quantas com telefone, quantas aguardando) → escolhe CSV ou painel → confirma o registro da lista como entregue → entrega ao comercial → comercial liga.
- **Painel (arquivo HTML, D29):** duas abas (Todos / Top 50), filtros por mercado, novos ou que subiram de faixa e só com telefone, telefone copiável, sem botões de desfecho. A lista completa tem algumas centenas de pessoas (≈296 hoje); a aba Top 50 e a ordenação por faixa são o recorte de quem ligar primeiro.
- **Acessibilidade:** contraste adequado (claro/escuro), navegação por teclado, rótulos descritivos, telefone exibido limpo e copiável.
- **Privacidade:** a lista contém dados pessoais (telefone, LinkedIn); a entrega externa deve ser controlada (preferir CSV ou painel restrito, sem link público).

## Restrições técnicas de alto nível

- **Dados:** Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`); na v1 a skill lê a fila e escreve **apenas o registro de cada lista entregue** (base da marca novo/antigo), depois da confirmação do operador.
- **Fonte única:** o motor `ob_*` (substitui a fila legada da jornada). A régua de pontuação é a fonte de verdade.
- **Enriquecimento de telefone** (Apollo) e **criação da view** são **processos à parte** (cron/infra), **não** fazem parte da skill — a skill assume a fila já enriquecida.
- **Instalação:** a skill é distribuída pelo plugin `outbound-campaigns`, que o time já usa.
- **Integrações externas:** Apollo (enriquecimento, fora da skill), espelho local do HubSpot (fonte das notas de reunião/oportunidade), lista de **bloqueio de empresas** (fonte da nota de bloqueio).
- **Privacidade/LGPD:** tratamento de dados pessoais de leads; operador contratado deve estar sob contrato; evitar exposição pública.

Detalhes de implementação (SQL, schema da view, cron, chamada Apollo) estão na [TechSpec](techspec.md).

## Fora do escopo

- A **fila legada `cold_call_queue`** (substituída).
- **Registro de desfecho das ligações** — histórico `cold_call_log`, modo importar e botões no painel — **fase 2**.
- **Consulta ao vivo ao HubSpot** para a nota (a v1 usa só o espelho local) — **fase 2**.
- **Escrita automática no HubSpot** no desfecho positivo (criar deal/tarefa) — **fase 2**.
- O **cron de enriquecimento** e a **criação da view** como entregáveis da skill (são automações à parte, tratadas na TechSpec/infra).
- **Mover fase na jornada** a partir da ligação (a jornada legada saiu do escopo).
- Discagem automática / integração com telefonia.
