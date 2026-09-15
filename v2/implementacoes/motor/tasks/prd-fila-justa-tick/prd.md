# Documento de Requisitos do Produto (PRD)

**Feature:** Vazão justa do tick e cold-start de campanhas (motor `ob_*`)

## Visão Geral

O motor de outbound (`ob_*`, Supabase nearsmart) dispara e-mail e LinkedIn por um "tick" global que roda periodicamente e reveza matrículas entre as campanhas. Hoje esse tick tem dois defeitos que fazem campanhas **ativas** praticamente não enviarem, enquanto só campanhas antigas (já "aquecidas") continuam saindo:

1. **Desperdício de capacidade (a raiz).** A seleção de cada ciclo inclui matrículas de campanhas pausadas/arquivadas/concluídas, que são descartadas uma a uma já dentro do processamento — queimando a maior parte do lote em trabalho nulo. Como a seleção é compartilhada, isso afeta **os dois canais** (e-mail e LinkedIn).
2. **Cold-start travado (o sintoma).** Dentro de uma campanha nova de LinkedIn, o convite passa por uma etapa preparatória antes do envio; a forma como a fila é ordenada faz as matrículas "prontas para enviar" perderem sempre para as que ainda precisam de preparação — então a campanha pode ficar horas (ou o dia inteiro) sem enviar **nenhum** convite.

Para quem é: o time de marketing que lança campanhas e o time de engenharia que opera o motor. Por que é valioso: campanhas passam a enviar de forma **previsível** logo após ativadas, a capacidade diária deixa de ser desperdiçada e falhas silenciosas passam a ser **detectadas** — sem depender de intervenção manual.

## Objetivos

- **Cold-start:** uma campanha de LinkedIn recém-ativada (ou reaberta) envia o **primeiro convite em ≤15 min** após entrar na janela de envio, respeitando caps/pacing e havendo alvo elegível.
- **Zero desperdício:** **0%** da capacidade de cada ciclo do tick é consumida por campanhas não-enviáveis (pausada/arquivada/concluída), nos dois canais.
- **Não-regressão de ritmo:** **taxa de envio por conta inalterada** (convites/hora e caps diário/semanal idênticos antes/depois) — protege o warm-up e evita bloqueio.
- **Sem parada silenciosa:** nenhuma campanha ativa com fila vencida e caps disponíveis permanece com **0 envios além de um limiar** sem disparar alerta.
- **Zero intervenção manual:** o cold-start deixa de exigir o "empurrão" manual.

Métricas a acompanhar: minutos até o 1º envio por campanha; % de linhas úteis por ciclo do tick; convites/hora por conta (comparativo antes/depois); nº de alertas de estagnação e tempo até a reação.

## Histórias de Usuário

- Como **analista de marketing**, quero que uma campanha que eu ativo comece a enviar em minutos, para não descobrir dias depois que ela ficou parada.
- Como **analista de marketing**, quero que campanhas pausadas não roubem a capacidade das ativas, para que o volume diário planejado realmente saia.
- Como **operador do motor (eng)**, quero um alerta quando uma campanha ativa está com fila vencida e 0 envios, para agir no mesmo dia.
- Como **responsável pela reputação das contas**, quero garantia de que a correção não acelera o ritmo por conta, para não arriscar bloqueio no LinkedIn.

Casos de borda: campanha reaberta depois de dias pausada; campanha com muitos contatos já em 1º grau (o convite é pulado — não é falha); janela de mercado fechada (não enviar não é falha); conta desconectada (já tratada por outro fluxo).

## Principais funcionalidades

1. **Seleção só de campanhas enviáveis.** Cada ciclo do tick considera apenas matrículas de campanhas em estado que permite envio; matrículas de campanhas pausadas/arquivadas/concluídas **não ocupam vaga** do lote. Vale para e-mail e LinkedIn.
2. **Prioridade de quem está pronto para enviar.** Dentro de uma campanha, matrículas cuja próxima ação é o **envio** têm precedência sobre matrículas que ainda dependem de **etapa preparatória**, de modo que o 1º envio não espere toda a fila de preparação drenar.
3. **Ritmo preservado.** O sistema mantém, sem alteração, os limites diário/semanal por conta, o controle de ritmo (pacing), as janelas de mercado e o warm-up; a vazão por conta **não aumenta**.
4. **Detecção de estagnação com alerta.** O sistema identifica "campanha ativa + matrículas vencidas + caps disponíveis + 0 envios por X horas dentro da janela" e emite alerta no canal de saúde existente, nomeando a campanha, a condição e desde quando.
5. **Segurança de envio.** A correção não pode gerar envio duplicado nem contornar os gates de supressão, descadastro, aceite de convite, 1º grau e lista de bloqueio de empresas.
6. **Observabilidade da vazão.** Expor, por ciclo, quantas matrículas foram trabalho útil vs. descartadas por campanha não-enviável, para comprovar o objetivo de 0% de desperdício.
7. **Reabertura previsível.** Reativar (unpause) uma campanha volta a enviar dentro do mesmo SLA de cold-start (≤15 min na janela).

## Experiência do usuário

**Personas:** (a) analista de marketing — não-técnico, opera por linguagem natural e relatórios, não vê o motor; (b) operador de engenharia — consome alertas e métricas de saúde.

**Fluxo do analista:** ativa a campanha → em minutos vê convites/e-mails começando a sair no acompanhamento de status → não precisa pedir "empurrão". A experiência é a **ausência de espera inexplicada**.

**Fluxo do operador:** recebe um alerta claro quando algo estagna → identifica campanha e causa sem ter de investigar do zero.

**UI/UX:** não há tela nova para o analista; o "produto" é o **comportamento** (o envio começa rápido), refletido no relatório de status já existente. Alertas em **pt-BR**, autoexplicativos.

**Acessibilidade:** mensagens de alerta e números de status legíveis em texto puro, sem depender de cor para transmitir estado (ex.: escrever "PARADA há 3h", não só um sinal colorido); linguagem simples para o público não-técnico; contexto suficiente para ação imediata (nome da campanha, condição, horário).

## Restrições técnicas de alto nível

- Roda **inteiramente dentro do Supabase** existente (tick em plpgsql + pg_cron + Edge Functions); sem novo serviço ou infraestrutura.
- **Regra de negócio de proteção (LinkedIn):** o LinkedIn impõe limite **dinâmico** de ~100 convites/semana por conta (até 150–250 em contas maduras via Sales Navigator), ajustado por taxa de aceite, convites pendentes e idade da conta. Portanto é **inegociável** preservar caps, pacing, janelas e warm-up e **não aumentar** a taxa de convites por conta.
- Mudança **ao vivo** em produção (e-mail ~4,8k matrículas; LinkedIn ~1,5k, 8 contas ativas): exige **paridade comprovada** (simulação/validação antes/depois), zero downtime e **idempotência** (sem envio duplicado).
- **Conformidade:** manter intactos supressão, descadastro/one-click e a checagem da lista de bloqueio de empresas.
- O alerta usa o **canal de saúde/Discord** e os **segredos já existentes** no Vault; sem novos segredos nem novos destinos de dados.
- **Sensibilidade de dados:** alertas e métricas não expõem PII de prospect além do necessário (nome da campanha e contagens).
- Não alterar o **contrato dos tipos de step** nem o loader exclusivo da Talent Pool.

Os detalhes de implementação (query de seleção, ordenação, índices, técnica de deploy do tick, limiar exato do alerta) serão tratados na Especificação Técnica.

## Fora do escopo

- Tornar o **"empurrão" manual** um recurso de produto (decisão: fora de escopo — a correção automática o torna desnecessário).
- **Redesenhar** o modelo de duas fases (preparação → envio) além do necessário para a prioridade de cold-start; otimizar a latência da etapa preparatória em si.
- Alterar **caps, pacing, janelas de mercado, warm-up** ou a lógica de aceite/1º grau.
- Implementar tipos de step **não suportados** (visita/reação/comentário).
- Criar **UI nova** para o analista.
- Decidir ou alterar **quais campanhas estão pausadas** (é decisão de negócio; confirmado que as pausas atuais são intencionais).
- Mudanças no **loader da Talent Pool** (`ob_load_from_people`).
- Definir o **valor exato** do limiar de horas do alerta e a **técnica de rollout** (Especificação Técnica).

_(Nota: riscos técnicos de implementação serão detalhados na Especificação Técnica.)_
