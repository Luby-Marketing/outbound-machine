# Cold Call — Contexto, Decisões e Fatos Validados

> Handoff para quem continuar numa sessão nova. Reúne o que foi **decidido** e o que foi **medido no banco** (somente leitura) durante o design. Projeto Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`). Fonte de verdade da régua: [`../../regra-cold-call-sinais-engajamento.md`](../../regra-cold-call-sinais-engajamento.md). O COMO está em [`techspec.md`](techspec.md). **Atualizado em 14/10/2026** com as decisões D12 a D41, as medições da TechSpec e a execução das tarefas 1.0 a 7.0 (a 7.0 sem commit: migração `021` no ar, plugin 0.6.1 na árvore de trabalho; registro em [`07_task.md`](07_task.md)). **Em 16/11/2026**, a D42 e a tarefa 8.0 (migração `022`: alerta por pedido sem retorno e fecho dos omitidos; registro em [`08_task.md`](08_task.md)).

## 1. Decisões fechadas (log)

| # | Decisão |
|---|---|
| D1 | **Fonte 100% `ob_*`** (régua de engajamento). **Substitui** a fila legada `cold_call_queue` da jornada. |
| D2 | **Mercado é calculado na view** (vem da **campanha**, não da localização da pessoa). |
| D3 | **Bloqueio de empresa** e **reunião/oportunidade no HubSpot** entram como **coluna de nota** (sinalizam; não removem linhas). |
| D4 | **Régua de pontuação** conforme a doc: filtro de robô (≥5 min após envio + user agent ≠ `Mozilla/5.0`); faixas 5+/4/3/0–2; **clique = qualquer link = 3** (não só agenda). |
| D5 | **Enriquecimento people-centric via Apollo** (`people/bulk_match` por e-mail/LinkedIn), **cron diário**, cache por `phone_enrich_attempted_at`, grava em `people.phones`. **Não** reusar `ob-enrich-leads` (alcança ~7% de uma fila baseada em `people`). *Cache revisto por D18. Frequência confirmada em 13/10: diário, em dias úteis.* |
| D6 | **Skill pura-prompt** (`SKILL.md` + SQL), **sem build**. Dois modos: **gerar** (lê a view → lista) e **importar** (desfechos → `cold_call_log`). Pergunta **CSV ou artifact** em runtime. *Revisto por D12: a v1 só gera.* |
| D7 | **Artifact**: aba *Todos* (filtro por mercado) + aba *Top 50 mais quentes* (`last_signal_at` desc); colunas nome/empresa/cargo/telefone/LinkedIn/motivo/país; botões recusa/ tentar de novo/ positiva; exporta para reimport. *Revisto por D12 e D17: sem botões nem exportação na v1.* |
| D8 | **`cold_call_log`**: `id, person_id, market, campaign, caller, called_at, outcome, sub_outcome, notes, next_attempt_at, source_batch, created_at`. Desfecho governa exclusão/adiamento. *Fase 2 (D12).* |
| D9 | **v1: o log fecha o loop** (positiva/recusa saem da fila; tentar de novo → `next_attempt_at` +3 dias). **Escrever no HubSpot no positivo = fase 2.** *O próprio log foi para a fase 2 (D12).* |
| D10 | **Sem trava de semeadura:** ao criar `people` para um lead quente sem pessoa, deixa o cron horário semeá-lo na jornada legada (Descoberta) normalmente. *Reconfirmado em 13/10, já com D13 (cerca de 250 pessoas por mês).* |
| D11 | **Repo separado no GitHub** (o dono inicializa o Git), skill invocada como `/cold-call`; `.claude/` copiado do `fluxo-leads`. |
| D12 | *(13/10, TechSpec)* **A v1 só gera a lista.** `cold_call_log`, modo importar e botões de desfecho vão para a **fase 2**. **Revê D6** (dois modos), **D7** (botões e exportação), **D8** e **D9**. Aceito pelo dono: quem já recebeu ligação reaparece enquanto pontuar na janela. |
| D13 | *(13/10)* **A lista entrega todas as faixas** (≈296 pessoas em 30 dias, 250 delas com 0–2 pontos), ordenadas da mais quente para a mais fria, e **todas têm o telefone buscado** no Apollo. Revê a premissa de "volume acionável pequeno" da §3. Motivo do dono (reconfirmado em 13/10): para as faixas mais frias, o responsável pode decidir outra ação que não a ligação. |
| D14 | *(13/10)* **Janelas de 7, 14 e 30 dias lado a lado** numa única view: entra quem pontua em 30 dias e a faixa vem da janela de 30. A régua não muda. |
| D15 | *(13/10)* **Nota de HubSpot só pelo espelho local** (`hubspot_contacts` → `hubspot_deal_contacts` → `hubspot_leads`, mais `bdr_handoff` e `meeting_requests`). Detalha D3. Consulta ao vivo ao HubSpot fica para a fase 2. |
| D16 | *(13/10)* **Skill instalada pelo plugin `outbound-campaigns`** (repo `Luby-Marketing/outbound-machine`), carregando `motor-outbound-base` primeiro. Este repo segue como workspace de autoria (D11). |
| D17 | *(13/10)* **Painel só de consulta:** abas *Todos* e *Top 50*, sem botões. A skill continua perguntando CSV ou painel. |
| D18 | *(13/10 — proposta da TechSpec, aprovada pelo dono)* **O telefone do Apollo é assíncrono** (chega por webhook). O controle de tentativa vira a tabela `ob_cold_call_phone_enrich`, no lugar da coluna `phone_enrich_attempted_at` prevista em D5. O telefone continua indo para `people.phones`. |
| D19 | *(13/10, proposta do dono)* **Marca novo/antigo por registro de entrega.** Ao final de cada geração, e só depois do "sim" do operador, a skill grava quem saiu na lista (tabela `ob_cold_call_deliveries`, por RPC). `novo` = nunca saiu numa lista; `antigo` = já saiu, com a data da primeira entrega. Substitui os botões como controle mínimo. **Revê a regra "skill somente leitura"**: esta é a única escrita. Descartado: job diário marcando "entrou há N dias" (não sabe se houve lista no meio). |
| D20 | *(13/10)* **Quem não tem telefone aparece na lista**, com o campo em branco e a situação — revê O2 do PRD. O Apollo continua buscando telefone para **todas** as faixas (reconfirmado). |
| D21 | *(13/10)* **Destaque para o antigo que subiu de faixa.** O registro de entrega guarda a faixa com que a pessoa saiu; quem já saiu e hoje está numa faixa mais quente aparece destacado, com a faixa anterior, logo depois dos novos. A comparação é por faixa, não por ponto. |
| D22 | *(13/10, tarefa 2.0)* **A planilha sai com ponto e vírgula e datas em `DD/MM/AAAA`** (horário de Brasília). É o que o Excel em português de quem opera abre direto. Aceito pelo dono: em Excel em inglês o arquivo precisa ser importado. |
| D23 | *(13/10, tarefa 2.0)* **A situação do telefone não tem coluna na planilha.** O contrato fica nas 19 colunas: a planilha mostra só se há número ou não, e o resumo da skill diz quantas pessoas estão com busca em andamento, quantas ainda não foram buscadas e quantas a busca não encontrou. Fecha a lacuna entre o RF-04 do PRD e o contrato do CSV. |
| D24 | *(13/10, tarefa 2.0)* **Sem aviso de horário de ligação** na lista dos EUA. Os avisos fixos da skill continuam sendo dois ("antigo" não é "já ligado"; a nota de HubSpot cobre pouco). |
| D25 | *(13/10, tarefa 3.0)* **O painel mostra o e-mail** de cada pessoa, além das colunas do RF-09. É por ele que se procura a pessoa no HubSpot, e a planilha embutida no painel já o traz. |
| D26 | *(13/10, tarefa 3.0)* **A página publicada é caminho da v1**, ao lado do painel em arquivo. Fica privada na conta do Claude de quem opera; cada geração publicada deixa uma página com a lista até alguém apagar. |
| D27 | *(13/10, tarefa 3.0)* **A pergunta de formato tem três respostas**: planilha, painel como página privada, painel em arquivo. Detalha o RF-08, que falava em "CSV ou painel". Publicar é sempre escolha dita por quem opera; painel pedido sem destino leva a uma pergunta só sobre isso. |
| D28 | *(13/10, tarefa 3.0 — decidido por quem executou, a pedido do dono)* **Os filtros valem para as duas abas**, e a aba Top 50 são os 50 sinais mais recentes **entre quem passa nos filtros**. Motivo: sem isso, só 7 das 50 pessoas da aba tinham telefone; com "só com telefone" ligado, ela mostra as 43 que têm, por ordem de recência. Revê o texto do RF-09 e da TechSpec, que punham os filtros só na aba *Todos*. Para isso a leitura passou a devolver a ordem de recência da lista inteira, não só os 50 primeiros. |
| D29 | *(14/10, depois da tarefa 3.0)* **A skill não publica nada.** O painel continua, mas sai sempre como **arquivo** na pasta da sessão, como a planilha; a pergunta de formato volta a ter duas respostas (planilha ou painel). **Revê D26 e D27.** Motivo do dono: deixar a entrega só em arquivo. O que pesava era a publicação — a lista indo para os servidores do claude.ai, uma página nova na conta a cada geração e a confirmação na tela —, não o painel, que fica por ajudar quem liga (abas, filtros, telefone copiável, sem os problemas do Excel). |
| D30 | *(14/10, tarefa 4.0)* **Enriquecimento ligado.** Com o "sim" do dono, nesta ordem: piloto de 2 pessoas (até 18 créditos), primeiro lote de 50 (até 450) e o **cron diário em dias úteis** (até 50 pessoas e 450 créditos por dia; 238 pessoas ≈ 5 dias úteis, ~2.140 créditos no máximo). O dono também pediu o **aviso no Discord** pelo canal de alertas do motor (`ob-engine-alert`): telefone pendente há mais de 48 h, erro em duas execuções seguidas, ou busca que não rodou. Para isso a feature acrescentou um ramo em `ob_engine_alerts()`, função do motor — única mudança fora dos objetos `ob_cold_call_*`. |
| D31 | *(14/10, depois da tarefa 4.0)* **Desistir das 4 pessoas do lote que o Apollo não devolveu.** Ficam como "busca não encontrou" e, como todo caso assim, voltam a ser buscadas daqui a 90 dias. Não abrem o alerta de 48 h. |
| D32 | *(14/10, depois da tarefa 4.0)* **Mostrar a marca de não-ligar** em vez de descartar o número. Quando o único número que o Apollo traz está numa lista de não-ligar (DNC), ele entra na planilha com o aviso `telefone em lista de não-ligar (DNC): confirmar antes de ligar` na coluna `atencao` e é contado no resumo; ninguém sai da lista por isso — quem liga decide. As 19 colunas da planilha não mudam. Feito pela migração `018` (coluna nova no fim da view) e pela skill. |
| D33 | *(14/10, depois da tarefa 4.0)* **O plano mora no repositório.** A régua, o fluxo legado, os prompts do pipeline e `tasks/prd-cold-call/` saíram do workspace sem git `C:/dev/Tasks/skill-cold-caller/` para `outbound-machine/v2/implementacoes/cold-call/`, ao lado das migrações, como no engajamento. Mudança de pasta, não de conteúdo. **Revê a parte de D11/D16 que mantinha o workspace de autoria.** Commit continua com o dono. |
| D34 | *(14/10, depois da tarefa 5.0)* **Cargo e LinkedIn da pessoa também vêm do cadastro da pessoa** quando o lead da campanha está vazio. O dado da campanha continua valendo primeiro; o cadastro (`people`, que a busca de telefone já preenche com o retrato do Apollo) só preenche vazio. Sem crédito a mais. O país já vinha do cadastro. Tarefa 6.0. |
| D35 | *(14/10)* **A planilha ganha site e LinkedIn da empresa**, no fim: 21 colunas (`site_empresa`, só o domínio; `linkedin_empresa`, a URL). Motivo do dono: "é o que vamos usar". Site: domínio do lead → cadastro da empresa → domínio do e-mail corporativo (nunca de e-mail gratuito). LinkedIn: o do lead → o do cadastro da empresa. O painel aceita e mostra os dois como links. **Revê D23**, que fixava o contrato em 19 colunas. Tarefa 6.0. |
| D36 | *(14/10)* **A régua aparece logo que a skill é chamada**: pontos por sinal, o filtro de abertura automática e o que vale em cada janela (30 dias define a faixa e a ordem; 14 e 7 mostram quem continua quente; em branco ≠ zero). O texto foi aprovado pelo dono, com o pedido de explicar as janelas. A régua passa a ter uma cópia na skill (`COMO-PONTUA`): se ela mudar, são dois lugares a atualizar. Tarefa 6.0. |
| D37 | *(14/10, bugfix do QA, BUG-01)* **O site e o LinkedIn da empresa só vêm do cadastro quando ele é a mesma empresa do lead** (mesmo nome normalizado, ou site do cadastro igual ao domínio do lead ou do e-mail da pessoa), e no site o domínio do e-mail corporativo vem **antes** do cadastro. Quem trocou de emprego fica com o site do e-mail da campanha e sem LinkedIn de empresa. O dono escolheu pôr a trava no banco (migração `020`) em vez de voltar os textos da skill ao que a `019` fazia. **Revê a ordem de D35.** Em 14/10: 3 sites e 3 LinkedIns de empresa mudaram em 288 pessoas; régua intacta (md5 das 31 colunas igual antes e depois). |
| D38 | *(14/10, bugfix do QA, BUG-05)* **O `COMO-PONTUA` tem sentido fixo e forma livre.** O modelo pode partir frase, trocar travessão por dois-pontos ou mudar uma palavra (o QA viu isso em 2 de 3 rodadas, provavelmente por regra de estilo do ambiente de quem opera); nunca os números, os cortes, as regras, nem deixar um item de fora. **Revê a parte de D36** que pedia texto fixo. |
| D39 | *(14/10, depois do merge do PR #12)* **Busca de telefone para toda a fila de uma vez**, a pedido do dono, em vez de ~50 por dia: uma execução real às 01:27 UTC de 15/10 com `limit` 200 e `max_credits`/`teto_diario` 1.500 **só nela** (o cron segue com 450). 177 candidatos, 19 religados sem custo, 166 enviados ao Apollo e 166 casados, parou no teto com 11 restantes (ficam para o cron). Estimativa gravada: 1.318 créditos (157 telefones achados, 7 pendentes, 2 não achados), no máximo ~1.374 com os pendentes. A fila foi de 106 para 263 com telefone e de 117 para 280 com cadastro. Origem da tarefa 7.0. |
| D40 | *(14/10)* **Levar à lista o que o Apollo já trouxe** (cidade, senioridade, área, setor e tamanho da empresa). O dado já é guardado por `ob_enrich_apply` em `people`/`targets`; falta a view, a planilha e o painel. Sem crédito. **Decidido no mesmo dia:** só duas colunas no fim da planilha (23), `setor_empresa` (o setor principal do Apollo; "setor" e "indústria" são o mesmo campo) e `funcionarios_empresa` em **faixa** (`1 a 10` … `mais de 10.000`, nunca com hífen, que o Excel lê como data), as duas com a trava D37. Cidade, senioridade, área e headline ficam de fora. **Revê D35.** Tarefa 7.0. |
| D41 | *(14/10, execução da 7.0, no que o dono deixou à execução)* **Detalhes de setor e funcionários.** Faixas com os limites incluídos no fim (`1 a 10` = 1–10, `11 a 50` = 11–50, … `mais de 10.000` = acima de 10.000); número nulo, zero ou negativo sai **em branco** (hoje não há zero nem negativo). O setor sai **como o Apollo escreve** (em inglês, quase sempre em minúsculas), sem tradução: traduzir é decisão do dono. No painel, os dois aparecem numa linha de texto abaixo dos links da empresa (`Setor: … · 51 a 200 funcionários`), nunca como link. O painel só aceita o cabeçalho de 23 e recusa o de 21 (e o de 19). Plugin **0.6.1** (mudança compatível para quem usa: duas colunas no fim). |
| D42 | *(16/11, tarefa 8.0)* **O alerta de telefone pendente olha o pedido, e quem o Apollo omitiu fecha sozinho.** O Apollo às vezes deixa uma pessoa de fora do webhook e devolve as outras do mesmo pedido: 11 pendentes em 385, em 8 pedidos, nenhum pedido inteiro sem retorno, retorno mais lento 4,7 min. O dono aprovou: (a) o alerta só abre quando **todas** as linhas de um pedido (`apollo_request_id`) seguem pendentes há mais de **2 h** (e menos de 7 dias) — chave nova `cold_call_enrich:pedido_sem_retorno`, texto "o Apollo não devolveu nenhum retorno do pedido; o webhook pode ter parado"; linha sem `apollo_request_id` conta como pedido próprio; (b) a linha pendente há mais de **1 h** num pedido que teve outra linha resolvida vira `not_found` / `error_reason = 'apollo_omitiu'`, sem mexer em `attempted_at`, `attempts` e `credits_est` (volta a ser buscada nos mesmos 90 dias que valiam como pendente), por `ob_cold_call_enrich_fecha_omitidos` e o cron `ob_cold_call_enrich_omitidos` (`41 * * * *`). Generaliza D31. A função nova é o **segundo escritor** de `ob_cold_call_phone_enrich`, só na troca pendente → não encontrado (`ob_cold_call_phone_apply` não serve: a tentativa grava `attempted_at = now()` e soma `attempts`). Risco aceito: um retorno que chegue depois do fecho é ignorado (`ja_resolvido`) e o número se perde. Migração `022`; os 11 pendentes de 16/11 fechados na primeira execução. Registro em [`08_task.md`](08_task.md). |

## 2. A régua, em uma frase

Pontua engajamento **real** com a cadência `ob_*`: 3+ aberturas reais = 2; +1 se abriu em 2+ dias; +1 se abriu 2+ e-mails distintos; clique = 3; aceite de LinkedIn = 2 (só se também houve abertura real). Faixas: **5+ ligar urgente · 4 ligar · 3 aquecer · 0–2 cadência**. A consulta completa está na seção 7 da doc da régua e deve virar uma **view**.

## 3. Fatos validados no banco

**Filtro de robô é o pilar.** 93% das ~13 mil aberturas de 30 dias ocorrem em <5 min do envio (mediana ~16 s) — varreduras de segurança (Microsoft/Gmail) e Apple (`Mozilla/5.0`). Sem o filtro, ~6 mil pessoas entrariam; com ele, sobram ~300 com abertura real.

**Reprodução da régua (rodada em 13/10/2026, janela 30 dias)** — bate com a simulação da doc (09/10) dentro da variação de base viva + janela deslizada:

| Faixa | Doc (09/10) | Reprodução (13/10) |
|---|---|---|
| 5+ (ligar urgente) | 1 | 0 |
| 4 (ligar) | 31 | **28** (1 com clique) |
| 3 (aquecer) | 14 | **16** (10 são clique puro) |
| 0–2 | 25 | 250 |

- **Volume acionável é pequeno** (faixas 4+ ≈ dezenas/mês) → custo de enriquecimento Apollo é trivial; **não** precisa de teto grande nem priorização pesada. ⚠️ *Superado por D13:* com todas as faixas, o enriquecimento cobre ≈296 pessoas e passa a ter teto por execução e ordem de prioridade (ver medições de 13/10 abaixo).
- **`com_li = 0` em todas as faixas:** hoje ninguém que aceitou LinkedIn também teve abertura real → a regra de LinkedIn **não contribui nada** no momento.

**Divergência das fontes de "aceite LinkedIn" (30 dias)** — modelagem a vigiar:
- `li_outbox.connection_accepted_at` = **342** (a doc usa esta — a mais completa)
- `ob_activities.event_type='li_accept_reconciled'` = **138**
- `outbound_events.event_type='linkedin_invite_accepted'` = terceira contagem (usada na `bdr_handoff`)
- `li_outbox.connection_accepted_at` all-time = 858.

**Cobertura de telefone** (`people.phones` é `text`, um telefone; `ob_leads` **não** tem telefone):
- Fila legada (contexto): 901/1.450 com telefone (549 sem).
- Set "quente" amplo `ob_*` (pré-corte de faixa): 1.181/4.831 com telefone. Mas o set **acionável** (4+) é dezenas → enriquecer é barato.
- **Qualidade:** 164 telefones vêm com apóstrofo inicial (`'+55…`, artefato de planilha) → limpar antes de discar.

**Mercado pela campanha:** `people.campaign` (legado) não casa com `ob_campaigns.name`. No `ob_*`, o mercado oficial é `ob_campaign_registry.market` (`br`/`us`), com `ob_campaigns.timezone` de fallback (`America/Sao_Paulo`→br, `America/New_York`→us), **cobrindo 100%**; ~7 leads ficam ambíguos por multi-enrollment em mercados diferentes. A base `ob_*` é majoritariamente **US**.

**Efeito colateral de criar `people` (D10):** `leads_pending_outbound_journey()` seleciona **qualquer** `people` sem jornada, sem filtro → o cron `sync-outbound-journey` (de hora em hora) semeia a pessoa em Descoberta. Decisão: **não travar**.

### Medições de 13/10/2026 (exploração da TechSpec, somente leitura)

- **Tamanho da lista (30 dias):** ≈296 pessoas — 30 em `ligar` (4), 16 em `aquecer` (3), 250 em 0–2, nenhuma em 5+.
- **Pessoa e telefone:** 252 das ≈296 (85%) não têm `people_id`; só 40 já têm telefone. Entre as 46 com 3+ pontos, 19 já existem em `people` pelo e-mail, sem vínculo com o lead.
- **Criar `people` exige empresa:** `people.company_id` é obrigatório. A RPC `ob_enrich_apply` já cria/acha `targets` → `people` e liga `ob_leads.people_id`, mas **não grava telefone**.
- **Apollo:** `people/bulk_match` aceita até 10 pessoas por chamada; o telefone só vem com `reveal_phone_number` + `webhook_url`, de forma **assíncrona**. Custo: 1 crédito por pessoa casada + 8 se vier celular. Saldo: 23.910 créditos (ciclo 10/10 a 10/11). Pior caso: ≈2.300 créditos no primeiro ciclo, ≈2.660 por mês.
- **Desempenho:** a consulta da régua, como escrita, levou **7,8 s**.
- **HubSpot:** o espelho local tem 614 contatos; nenhuma das 46 pessoas com 3+ pontos casa por e-mail, e `ob_leads.hubspot_contact_id` está vazio em todas. Uma tem `meeting_requests`.
- **Bloqueio:** nenhuma das 46 casa hoje. `is_blocked()` não serve para a nota: o ramo por nome compara `name_norm`, nulo para quase todas as empresas.
- **Apóstrofo inicial:** 1.044 telefones em `people` (os 164 acima eram de um recorte).
- **Mercado:** 8 campanhas não têm linha em `ob_campaign_registry` (10.270 matrículas); todas são cobertas pelo fuso. O registry não tem duplicata nem `market` nulo.
- **Resposta em outra matrícula:** zero casos entre as pessoas da lista (a exclusão da régua é por matrícula).
- **Acesso:** como `anon`, `cold_call_queue`, `people` e `ob_leads` devolvem zero linhas.

### Execução da tarefa 1.0 (13/10/2026)

- **No ar:** view `ob_cold_call_queue`, função `ob_clean_phone`, tabelas `ob_cold_call_deliveries` e `ob_cold_call_phone_enrich` (vazias) e RPC `ob_cold_call_register_delivery`. Espelhos, testes e medições em `outbound_machine/v2/implementacoes/cold-call/` (ler o `README.md` de lá). Review em [`01_task_review.md`](01_task_review.md).
- **Fila hoje:** 300 pessoas — 32 em `ligar`, 16 em `aquecer`, 252 em `cadência`, nenhuma em `ligar urgente`. 40 com telefone. Em 7 dias são 79 pessoas com sinal real; em 14 dias, 119.
- **Equivalência com a régua:** zero diferenças nas três janelas.
- **Tempo de leitura:** 0,52 a 0,60 s (meta: 3 s).
- **A lista BR está vazia:** as campanhas BR não enviaram nenhum e-mail nos últimos 30 dias; as 300 pessoas são US. `/cold-call br` devolve lista vazia até haver envio BR.
- **Resposta em outro registro (corrige o "zero casos" acima):** uma pessoa em `aquecer` respondeu à cadência em 04/09 por outro registro de lead com o mesmo e-mail. A régua exclui por matrícula, então ela segue na fila. A medição anterior não cruzava por e-mail.
- **Aceite de LinkedIn:** 349 aceites em 30 dias, nenhum de quem teve abertura real — o sinal continua sem contribuir. O cálculo foi testado com linhas de teste.
- **Nota de HubSpot:** 1 pessoa da fila tem nota hoje (reunião marcada); nenhuma tem nota de bloqueio.

### Execução da tarefa 2.0 (13/10/2026)

- **No plugin** (`outbound_machine/plugins/outbound-campaigns/`): `skills/lista-cold-call/` (`SKILL.md` + três referências) e `commands/cold-call.md`. Nada foi implantado no banco. `README.md` e `plugin.json` ficam para a 5.0.
- **A skill não se chama `cold-call`.** Skill e comando com o mesmo nome se sombreiam: digitando `/cold-call` chegava o `SKILL.md`, mas pedindo em linguagem natural chegava o texto do comando, sem o fluxo nem as travas. A skill `engajamento` do plugin tem a mesma colisão (fora desta feature).
- **Uma consulta devolve tudo**: o resumo já contado, as linhas da planilha já montadas, os identificadores e duas impressões digitais (do arquivo e dos identificadores). A skill confere a planilha gravada e os identificadores do registro contra elas.
- **A resposta da leitura inteira não cabe na conversa** (≈76 mil caracteres com 302 pessoas): o ambiente a salva num arquivo e a skill extrai as linhas com um script. Gerar leva de 2 a 3 minutos; registrar, outros 2 a 3.
- **Separador `;`** e datas `DD/MM/AAAA` na planilha: a máquina de quem opera está em pt-BR. Confirmado pelo dono (D22).
- **Testes:** registro em [`02_task.md`](02_task.md); review e tratamento em [`02_task_review.md`](02_task_review.md). Os dois lotes de teste foram removidos.

### Execução da tarefa 3.0 (13/10/2026)

- **No plugin** (`outbound_machine/plugins/outbound-campaigns/skills/lista-cold-call/`): `references/painel-template.html` (novo), e `SKILL.md`, as três referências e `commands/cold-call.md` alterados. Nada foi implantado no banco. No `outbound_machine`, o `.gitignore` passou a ignorar `cold-call-*.html`.
- **O painel é a planilha, vista de outro jeito.** A página recebe embutida a planilha já conferida e cinco linhas de cabeçalho que a mesma leitura devolve (título, mercado, data, total, ordem do Top 50). A leitura devolve uma terceira impressão digital, a do painel inteiro; o script de montagem só grava se ela bater, e a página se recusa a mostrar lista com total ou colunas diferentes.
- **Um modelo, dois destinos:** inteiro, é o arquivo que abre do disco; a partir de uma marca, é o que vai para a publicação.
- **A página não chama nada de fora** (nem fonte): leva telefone e e-mail.
- **Publicar é sempre escolha dita por quem opera.** A pergunta de formato tem três respostas (planilha, página privada, arquivo) e diz que, na página, a lista sai do computador. Painel pedido sem destino leva a uma pergunta só sobre isso.
- **A fila tem 304 pessoas** (eram 300 na tarefa 1.0), 43 com telefone, todas US. **Um e-mail aparece em duas linhas** (uma em `ligar`, outra em `cadência`): a fila não está exatamente em "uma linha por pessoa". É da view da tarefa 1.0, não do painel; ver item 16.
- **O único ponto de atenção da fila é um contato interno de teste**, não um prospect.
- **Testes:** dados fictícios em [`03_testes/`](03_testes/README.md) (55 conferências de montagem, 248 no navegador); cinco rodadas reais; registro em [`03_task.md`](03_task.md); review e tratamento em [`03_task_review.md`](03_task_review.md).
- **Depois das respostas do dono (D25 a D28):** filtros nas duas abas implementados e testados (324 testes no navegador). Uma geração com a publicação liberada mostrou que **rodando sem ninguém na frente a página não sai**: a ferramenta de publicação pede a confirmação de quem opera na tela, e sem ela a skill cai para o arquivo, como manda o texto. Não contornei a confirmação.
- **14/10/2026 — publicação retirada (D29).** A skill, as receitas, as mensagens, o comando e o modelo do painel perderam o caminho de publicar; o painel sai sempre como arquivo. Testes refeitos (37 conferências de montagem, 182 no navegador) e uma rodada real: pergunta com duas opções, painel em arquivo, nenhuma tentativa de publicar, impressões digitais iguais às do banco — e, pela primeira vez numa rodada real, a montagem pela receita PowerShell. As duas conferências que dependiam de publicação deixaram de existir.

### Execução da tarefa 4.0 (14/10/2026)

- **No ar:** RPCs `ob_cold_call_enrich_candidates` e `ob_cold_call_phone_apply`, edges `ob-cold-call-enrich` e `ob-cold-call-phone-webhook`, cron `ob_cold_call_enrich_daily` (seg–sex 13:17 UTC), registro de execuções e alerta no canal do motor. Espelhos, md5, contratos e rollback na seção "Tarefa 4.0" do `README.md` em `outbound_machine/v2/implementacoes/cold-call/`; registro da tarefa em [`04_task.md`](04_task.md).
- **Fila depois do piloto e do lote:** 107 de 299 pessoas com telefone (eram 43). `ligar` 28 de 32, `aquecer` 14 de 15, `cadência` 65 de 252. 185 ainda não buscadas: o cron cobre cerca de 50 por dia útil.
- **Apollo:** as 52 pessoas enviadas foram encontradas; 45 tinham celular cobrado; o retorno chega por webhook em segundos, um por chamada de 10 pessoas. 4 do lote não voltaram. Créditos: ~412 cobrados (piloto + lote), contra 388 estimados pela tabela de controle — o Apollo cobra o celular revelado mesmo quando o número escolhido é outro.
- **20 telefones de graça:** pessoas da fila que já existiam na base com número, só sem vínculo com o lead. A busca religa antes de pagar.
- **Achados corrigidos na execução:** limite de 8 s da API sobre a leitura da fila (a RPC ganhou tempo limite próprio); regra de "não ligar" do Apollo (`found`) não reconhecida; identificador do pedido errado para a consulta `webhook_result`; o segredo do webhook apareceu numa consulta de log e foi trocado.
- **A leitura da fila varia muito sob carga** (~1 s a ~13 s em 14/10, ~40% das medições lentas). A skill não sente (lê pelo MCP, sem o limite de 8 s), mas a medição da 1.0 (0,5–0,6 s) era otimista.

### Execução da tarefa 5.0 (14/10/2026)

- **O que está no repositório é o que está no ar.** As 13 migrações da feature são **byte a byte** o texto aplicado — cinco delas com uma quebra de linha final a mais no arquivo (antes só se provava o md5 sem espaços); a view viva é a da `018` (o próprio Postgres comparou com uma cópia temporária); as 8 funções têm o corpo da última migração de cada uma; o cron é o da `015`; as duas edges publicadas são as cópias do repo. Registro em [`05_task.md`](05_task.md).
- **A fila em 14/10, 12:53:** 293 pessoas, todas dos EUA — **o Brasil continua sem ninguém** (nenhum envio BR com abertura real em 30 dias). 0 / 32 / 15 / 246 por faixa; 125 com sinal em 14 dias e 77 em 7. **108 com telefone (37%)**; dos 185 sem número, 178 ainda não buscados, 7 que a busca não achou, nenhum pendente. 1 aviso de HubSpot, nenhum de bloqueio, de não-ligar ou de mercado a confirmar.
- **Sete rodadas reais da skill** (mais uma depois do review), carregando o plugin da pasta, cobrem os pares da matriz (geral e EUA × planilha e painel × registro aceito e recusado) e o Brasil vazio. Totais do resumo = planilha = painel = view em todas; a impressão digital de cada arquivo igual à que o banco devolveu; recusar não chamou o banco; aceitar gravou exatamente os identificadores enviados que ainda estavam na fila.
- **O caso "saiu da fila no meio" aconteceu de verdade pela primeira vez:** uma pessoa saiu entre a geração (13:08) e o registro (13:15). As duas sessões que registraram nesse intervalo gravaram 292 de 293 e avisaram com a mensagem prevista. Até aqui o caminho só existia no texto.
- **Pedido em linguagem natural com o formato dito** ("me gera a planilha de ligação dos EUA", "quero o painel…, dos dois mercados") pulou a pergunta de formato e entregou direto, como manda a skill.
- **Custo e tempo de uma geração** na CLI, no modelo padrão: 2 a 3 minutos e cerca de US$ 1,2 a 1,4 no primeiro turno (ler, resumir, preparar a planilha); a entrega leva segundos; o registro, 2 a 3 minutos. Uma geração completa com registro ficou em torno de US$ 2,3.
- **Instalação limpa:** num perfil isolado do Claude Code, o marketplace adicionado pela raiz do repositório instala o plugin na **0.6.0** com `/cold-call` e `lista-cold-call` e a árvore idêntica à de trabalho. Pelo GitHub só dá para provar depois do commit (a CLI não aceita `file://` como fonte), e o perfil limpo precisa de login para gerar — quem faz isso é alguém do time, na máquina dele.
- **Achado de privacidade:** a resposta do banco com a lista inteira é grande demais para a conversa, e o **próprio Claude Code a salva** no histórico da sessão (`~/.claude/projects/…/tool-results/`). A skill apaga as cópias que ela faz, mas essa não é dela e o texto da skill não fala dela — e cada sessão lidou de um jeito: das seis, duas não disseram nada, duas ofereceram apagar, uma só avisou, e uma tentou apagar e foi barrada pela permissão. Decisão do dono (item 18).
- **Painel real no navegador**: contraste mínimo de 6,27 no tema claro e 6,66 no escuro (29 tipos de texto, mínimo exigido 4,5), ordem do Tab coerente, filtro, aba e "Copiar" acionados pelo teclado, sem rolagem horizontal a 375 px.

## 4. Onde estão os dados (motor `ob_*`)

| Dado | Tabela / campo |
|---|---|
| Envio de e-mail | `ob_activities` `event_type='email_sent'`, `created_at` (por `enrollment_id`+`step_id`) |
| Abertura / clique | `ob_activities` `email_opened` / `email_clicked`; usar `payload->'open'/'click'->>'timestamp'` e `userAgent` |
| Aceite LinkedIn | `li_outbox.connection_accepted_at` (ligar por `li_outbox.ob_enrollment_id`; `campaign_id` vem vazio) |
| Pessoa | `ob_enrollments.lead_id` → `ob_leads` (`people_id`, `email`, nome, empresa, cargo) |
| Mercado | `ob_enrollments.campaign_id` → `ob_campaigns` → `ob_campaign_registry.market` (fallback `timezone`) |
| Exclusões | `ob_leads` (`unsubscribed`, `hard_bounced`, `do_not_contact`), `ob_enrollments.replied_at` |

Armadilhas: `ob_activities` só existe a partir de 23/07/2026; usar o `timestamp` do payload (não o `created_at` da linha) para medir o atraso; não usar `ob_campaign_overview` para listar campanhas (esconde a Talent Pool).

## 5. Itens em aberto (para a sessão nova / Tasks)

1. **Git/GitHub** — inicializar o repo e definir o remote (o dono faz).
2. ~~Formalizar na TechSpec~~ — **feito em 13/10/2026**: [`techspec.md`](techspec.md). Tarefas geradas no mesmo dia: [`tasks.md`](tasks.md). Tarefa 1.0 executada em 13/10 (item 14).
3. **`.claude/` só tem `agents/task-reviewer.md`** — não há `rules/` nem `skills/` (os templates referenciam, mas não existem). Além disso, o `task-reviewer` pressupõe projeto **TypeScript/Node + `git diff` + testes**, o que **não casa** com uma skill pura-prompt (D6) — adaptar ou pular o review de código.
4. **Reconciliar as 3 fontes de aceite LinkedIn** (qual é a verdade) — hoje sem impacto (`com_li=0`), mas latente.
5. ~~Limpeza de telefone~~ — resolvida na TechSpec (função `ob_clean_phone`, aplicada na view).
6. **Privacidade/LGPD** da entrega externa (operador contratado) — preferir CSV/painel restrito.
7. ~~Frequência do cron de enriquecimento~~ — confirmada em 13/10/2026: diário, em dias úteis.
8. ~~Ok do dono para D18~~ — dado em 13/10/2026.
9. ~~D10 em escala~~ — reconfirmado em 13/10/2026: não travar, mesmo com cerca de 250 pessoas por mês.
10. **Exclusão por resposta é por matrícula** (régua §7): quem respondeu numa campanha e abriu em outra entraria na lista. **Um caso hoje** (achado no review da 1.0, cruzando por e-mail: uma pessoa em `aquecer`); mudar é alterar a régua — decisão do dono.
14. **Tarefa 1.0 concluída em 13/10/2026.** Próximo passo: `execute_task.md` na tarefa 2.0 (skill no plugin). Pendências que a 1.0 deixa para as próximas: a 2.0 e a 3.0 tratam `pts_7d`/`pts_14d` nulos e geram um rótulo de lote único por entrega; a 4.0 escolhe candidatos pela tabela de controle e repete a medição de tempo com dados nas tabelas de apoio.
15. **Tarefa 2.0 concluída em 13/10/2026**, com a planilha dada como validada pelo dono no mesmo dia. As quatro perguntas que o review deixou foram respondidas pelo dono no mesmo dia (D22 a D24). Próximo passo: `execute_task.md` na tarefa 3.0 (painel) ou na 4.0 (telefone), que são independentes.
16. **Tarefa 3.0 concluída em 13/10/2026.** Próximo passo: `execute_task.md` na tarefa 4.0 (telefone). As cinco perguntas do review foram respondidas pelo dono no mesmo dia (D25 a D28), e em 14/10 a publicação saiu da skill (D29): não sobra pendência da 3.0. **Achado para a tarefa 1.0:** um e-mail em duas linhas da fila (dois registros de lead da mesma pessoa, sem vínculo entre si); corrigir é mexer na view — decisão do dono.
17. **Tarefa 4.0 concluída em 14/10/2026** (aguarda o review). Próximo passo: a primeira execução agendada (15/10) e a tarefa 5.0. Review com mudanças solicitadas, todas tratadas no mesmo dia (migração `017`, edge v3: trava de execução, teto diário, marca "em voo", tentativa antes de criar a pessoa, não-ligar antes do tipo). Pendências para o dono: (a) ~~4 pessoas do lote sem retorno do Apollo~~ — desistir (D31); (b) ~~mostrar ou descartar número na lista de não-ligar~~ — mostrar (D32, migração `018`); (c) pendente bloqueia nova busca por 90 dias; (d) ~~mover o plano para o repositório~~ — feito (D33).
18. **Tarefa 5.0 executada em 14/10/2026**: plugin **0.6.0**, README com os limites, `INDEX.md`, cópias conferidas contra o banco e as edges, oito rodadas reais (uma depois do review) e lotes de teste removidos (`ob_cold_call_deliveries` em 0). Review em [`05_task_review.md`](05_task_review.md), tratado no mesmo dia. Registro em [`05_task.md`](05_task.md). **Para publicar:** o commit é do dono, e a 0.6.0 está escrita **por cima da 0.5.0**, que ainda não foi para a `main` — publicar uma é publicar a outra; o `git status` mistura esta feature com a "copy fixa" e as conexões (inventário no `05_task.md`). **Abertos:** (a) **a conferência de negócio do dono (5.6)** — o resumo bate e o topo da lista serve ao comercial?; (b) depois do merge, alguém do time instalar pelo GitHub e gerar uma lista; (c) a primeira execução agendada da busca de telefone (15/10); (d) a cópia da lista no histórico da sessão — a skill agora avisa e não mexe; oferecer apagar é decisão do dono; (e) a dívida do bloco 3 da suíte da 1.0, ainda não reexecutado do arquivo.
19. **Tarefa 6.0 concluída e QA tratado em 14/10/2026.** O QA reprovou a 0.6.0 por dois bugs Média e três Baixa ([`bugs.md`](bugs.md)); todos corrigidos no mesmo dia: migração `020` (D37), bloco 3 da suíte `005` rodando do arquivo (66/66, também sobre a `020`), `03_testes` regerado (49/49 e 240/240), `SKILL.md` sem a contradição e o `COMO-PONTUA` com sentido fixo (D38). Próximos passos, todos do dono: a conferência da 5.6, o commit (0.5.0 + 0.6.0) e a primeira execução agendada da busca de telefone (15/10).
20. **Tarefa 8.0 executada em 16/11/2026** (D42, sem commit; review aprovado com observações e tratado no mesmo dia pela migração `024` — vigia `cold_call_enrich:fecho_omitidos_parado` e prova de retorno com `error_reason` nulo, suíte `023` 27/27; D1–D3 e D6 do review ficam com o dono): migração `022` no ar, suíte `023` 20/20 do arquivo, os 11 pendentes fechados como `apollo_omitiu` (8 pedidos; 0 pendentes depois), cron `ob_cold_call_enrich_omitidos` (jobid 147, `41 * * * *`). A pendência (c) do item 17 (pendente parado 90 dias) muda de natureza: o omitido agora sai de "busca em andamento" para "a busca não encontrou" em ~1 h, mas o prazo de nova tentativa continua 90 dias — reduzir custa créditos, decisão do dono. Registro em [`08_task.md`](08_task.md).
11. **Fase 2:** `cold_call_log` + modo importar + botões de desfecho; consulta ao vivo ao HubSpot; escrita no HubSpot no positivo.
12. ~~`CLAUDE.md` desatualizado~~ — atualizado em 13/10/2026.
13. **"Antigo" não é "ligado"** (D19): a marca diz só que a pessoa já saiu numa lista. O controle de ligação feita continua sendo fase 2.
