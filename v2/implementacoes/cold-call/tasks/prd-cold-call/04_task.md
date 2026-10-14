# Tarefa 4.0: Enriquecimento de telefone — recebimento, disparo, piloto e cron

## Visão geral

Fazer o telefone chegar sozinho para quem está na fila: uma edge function pede ao Apollo, outra recebe os números pelo webhook, duas RPCs fazem a leitura dos candidatos e a gravação, e um cron dispara tudo em dias úteis. A skill não muda: os telefones passam a aparecer na view.

Esta tarefa gasta créditos do Apollo. Três subtarefas só andam com o "sim" explícito do dono.

Atende O2 e o requisito RF-04 do [PRD](prd.md).

<skills>
### Conformidade com skills

A pasta `.claude/skills` não existe neste repositório. Skills do ambiente que se aplicam:

- `supabase` e `supabase-postgres-best-practices` — RPCs, edge functions, `pg_cron` e `pg_net`.
- `outbound-campaigns:motor-outbound-base` — referência `enriquecimento-people.md` (vocabulário e regras da `ob-enrich-leads`).
</skills>

<requirements>
- Depende da tarefa 1.0 concluída (a view e a tabela de controle já existem).
- Só consome a view; não lê nem altera a régua.
- Reusa a RPC `ob_enrich_apply` **sem alteração**; não reusa a edge `ob-enrich-leads`.
- O telefone vai para `people.phones` só quando o campo está vazio; nunca sobrescreve.
- `dry_run` verdadeiro por padrão nas RPCs de escrita e na edge de disparo.
- Teto de créditos por execução, com a faixa mais quente primeiro.
- Edges com `verify_jwt=false` e falha fechada: `x-ob-secret` no disparo, token no caminho no webhook.
- Segredos no Vault ou nos secrets da função, nunca em arquivo; `CREDENCIAIS.md` recebe só o nome.
- Erro transitório e erro de configuração são tratados e registrados de forma diferente; nenhum `catch` vazio.
- Logs sem telefone, e-mail ou payload bruto.
- 🚦 Piloto real, primeiro lote e ativação do cron só com o "sim" do dono.
</requirements>

## Subtarefas

- [x] 4.1 RPC `ob_cold_call_phone_apply`.
- [x] 4.2 Edge function `ob-cold-call-phone-webhook` e seu segredo.
- [x] 4.3 RPC `ob_cold_call_enrich_candidates`.
- [x] 4.4 Edge function `ob-cold-call-enrich`.
- [x] 4.5 Simulação em produção (`dry_run`): zero créditos; conferir as contagens com a RPC de candidatos e apresentar ao dono quantas pessoas e o custo máximo.
- [x] 4.6 Webhook simulado contra a função implantada, com uma linha de controle de teste, removida ao final.
- [x] 4.7 🚦 Piloto real com 2 pessoas (até 18 créditos), após o "sim". Confirmar que o plano revela celular, capturar o formato real do webhook e ajustar o leitor; verificar se a rota de consulta `webhook_result` existe.
- [x] 4.8 🚦 Primeiro lote com teto (50 pessoas, até 450 créditos), após o "sim".
- [x] 4.9 🚦 Cron `ob_cold_call_enrich_daily` em dias úteis, após o "sim". Escolher um minuto afastado dos outros jobs.
- [x] 4.10 Consultas de acompanhamento e, se o dono quiser, alerta pelo canal do `ob-engine-alert`.
- [x] 4.11 Rodar os testes desta tarefa.
- [x] 4.12 Espelhar SQL e edges implantados em `outbound_machine/v2/implementacoes/cold-call/`.

## Detalhes de implementação

Ver na [TechSpec](techspec.md):

- "Principais interfaces" — assinaturas das RPCs.
- "Modelos de dados" — tabela `ob_cold_call_phone_enrich` e os estados da tentativa.
- "Endpoints da API" — contrato das duas edge functions.
- "Pontos de integração" — Apollo (limites, custo, erro) e os seis passos do disparo.
- "Monitoramento e observabilidade" — métricas, execução, logs e alerta.
- "Principais decisões" 3, 4 e 5 — tabela de controle, reuso da RPC e teto diário.
- "Riscos conhecidos" — cobertura e formato do Apollo; efeito colateral da criação de `people`.

Padrões a seguir: a edge `apollo-visitor-webhook` (handler com dependências injetadas) e o `CLAUDE.md` do `outbound_machine` (segredos, falha fechada, lição do `pg_net`).

## Critérios de sucesso

- A simulação não gasta crédito e suas contagens batem com a RPC de candidatos.
- No piloto, as 2 pessoas passam de aguardando a telefone preenchido na view, sem intervenção manual.
- Reentrega do mesmo webhook não muda nada; token errado é recusado.
- Nenhuma execução passa do teto de créditos informado.
- A primeira execução agendada do cron aparece nos registros de execução com resposta de sucesso.
- Há uma consulta que mostra pendentes há mais de 48 horas, taxa de sucesso e créditos estimados no ciclo.
- Nenhum telefone já existente foi sobrescrito.

## Testes da tarefa

- [x] Testes unitários:
  - `ob_cold_call_phone_apply` com JSON de exemplo: `dry_run` não grava; não sobrescreve telefone existente; segunda aplicação não muda nada; pessoa sem `people` usa a reserva; escolha do melhor número;
  - `ob_cold_call_enrich_candidates` com linhas de teste (transação com `rollback`): ordem por faixa e recência; fora quem já tem telefone, quem está pendente e quem foi tentado dentro do prazo de nova tentativa;
  - handlers das duas edges com dependências injetadas: 401, 400, 202, reentrega, pessoa desconhecida;
  - teto de créditos e classificação de erro (transitório × configuração).
- [x] Testes de integração *(menos a primeira execução agendada, 15/10)*:
  - disparo em `dry_run` em produção (subtarefa 4.5);
  - webhook simulado (4.6);
  - piloto real (4.7): do pedido ao telefone na view;
  - primeira execução agendada (4.9).
- [x] Testes E2E *(não rodado pela skill nesta tarefa: conferido na view que ela lê — ver o registro abaixo. **Fechado na 5.0**, em 14/10: as 2 pessoas do piloto saíram com telefone nas listas geradas pela skill — ver [`05_task.md`](05_task.md))* — depois do piloto, gerar a lista pela skill e conferir que as 2 pessoas saem com telefone. A matriz completa fica na tarefa 5.0.

## Arquivos relevantes

- [techspec.md](techspec.md), [contexto-e-decisoes.md](contexto-e-decisoes.md) (medições de 13/10: créditos, cobertura, `ob_enrich_apply`)
- `outbound_machine/CLAUDE.md` e `outbound_machine/CREDENCIAIS.md`
- `outbound_machine/plugins/outbound-campaigns/skills/motor-outbound-base/references/enriquecimento-people.md`
- `outbound_machine/v2/implementacoes/enriquecimento/` — como a `ob-enrich-leads` foi registrada
- `outbound_machine/v2/implementacoes/cold-call/` — a criar: SQL, as duas edges e o agendamento
- Banco: RPC `ob_enrich_apply`; edges `ob-enrich-leads` e `apollo-visitor-webhook` (referência)

## Registro da execução (14/10/2026)

Tudo o que foi implantado está espelhado em `outbound_machine/v2/implementacoes/cold-call/` (migrações `007`, `010`, `012`–`015`, as duas edges, três suítes e as consultas de acompanhamento). O registro técnico completo — objetos, md5 de cada migração contra o banco, contratos, testes, medições, pendências e rollback — é a seção "Tarefa 4.0" do `README.md` de lá. Aqui fica o que importa para o plano.

### O que entrou no ar

- **4.1 / 4.3** — `ob_cold_call_phone_apply` e `ob_cold_call_enrich_candidates` (migração `007`). A RPC de candidatos levava 11,5 s; a `010` trocou a busca de "pessoa já existe" por junções e ela passou a ~1 s, com saída idêntica byte a byte.
- **4.2 / 4.4** — as edges `ob-cold-call-phone-webhook` (v1) e `ob-cold-call-enrich` (v2), no padrão da `apollo-visitor-webhook` (handler com dependências injetadas). O segredo do webhook é o Vault `OB_COLD_CALL_WEBHOOK_TOKEN`, gerado no próprio banco; `CREDENCIAIS.md` recebeu só o nome.
- **4.9** — cron `ob_cold_call_enrich_daily` (jobid 74), seg–sex às 13:17 UTC (10:17 em Brasília), até 50 pessoas e 450 créditos por execução. **A primeira execução agendada é amanhã, 15/10** — o critério "aparece nos registros de execução com resposta de sucesso" ainda não pôde ser conferido.
- **4.10** — consultas de acompanhamento (`011`) e, a pedido do dono, **alerta no canal do motor**: tabela de execuções (`ob_cold_call_enrich_runs`) e três condições (pendente há mais de 48 h; duas execuções reais seguidas com erro; o cron rodou 2+ vezes sem execução registrada), ligadas por um ramo `union all` em `ob_engine_alerts()` (`014`).

### Os "sim" do dono (14/10, nesta sessão)

Piloto de 2 pessoas; lote de 50 se o piloto passasse; cron diário depois do lote; alerta no Discord. Pergunta feita com as contagens da simulação (2 pessoas / 18 créditos; 50 / 450; 238 pessoas ≈ 5 dias úteis, ~2.140 créditos no máximo).

### Resultados

| Etapa | Resultado |
|---|---|
| 4.5 Simulação em produção | 258 sem telefone; 20 ganham o número de graça (já existiam na base com telefone); 30 religados; 50 iriam ao Apollo (25 `ligar`, 12 `aquecer`, 13 `cadência`); teto 450; 188 para os dias seguintes. Contagens iguais às da RPC; nenhuma escrita. |
| 4.6 Webhook simulado | 202 gravado (reserva), 202 pessoa desconhecida, 400 payload inválido, 401 token errado e sem token, reentrega 202 sem mudar a linha. Linha de teste removida. |
| 4.7 Piloto (2 pessoas, até 18 créditos) | 2 casadas; webhook em ~20 s; as 2 com telefone na fila, gravado em `people` (pessoas criadas pelo casamento); nada sobrescrito. O plano revela celular. |
| 4.8 Lote (50 pessoas, até 450 créditos) | 50 casadas, nenhuma sem correspondência; 46 retornos por webhook (43 com número, 3 sem), **4 pendentes**; 394 créditos cobrados pelo Apollo (dentro do teto). |
| Fila depois | `ligar` 28 de 32 com telefone; `aquecer` 14 de 15; `cadência` 65 de 252 (185 ainda não buscados). Eram 43 com telefone na fila inteira; agora 107. |

### Testes

- **Unitários (depois do tratamento do review):** `008_edges.unit.test.mjs` 49/49 (o próprio `index.ts` de produção rodando no Node 24); `009_ob_cold_call_enrich.test.sql` 41 linhas OK (40 casos + rollback) e `016_ob_cold_call_enrich_alertas.test.sql` 20 linhas OK (19 casos + rollback), os dois com rollback provado. Cada suíte foi rodada **do arquivo salvo**, inteira, depois da última correção. *(Antes do review o registro dizia 36/36 para a `009`; eram 35 linhas — achado m1.)*
- **Integração:** 4.5, 4.6, 4.7 e 4.8 acima, todas na v1 da edge. A **v3** (depois do review) foi provada em produção sem gastar — simulação, 409 com execução aberta, 400 para `retry_days: 0` — mas **ainda não fez execução real**: a primeira é o cron de 15/10. **A 4.9 (primeira execução agendada) fica por conferir.**
- **E2E:** não rodei a skill (`/cold-call`) nesta tarefa. Conferi na view `ob_cold_call_queue`, que é a única fonte da skill, que as 2 pessoas do piloto saem com telefone e `phone_status = ok`. A matriz completa é da 5.0.

### Achados durante a execução (corrigidos)

1. **Limite de 8 s da API.** A simulação pela edge falhou 5 vezes com "statement timeout": o PostgREST roda com o limite do papel `authenticator`, e a leitura da fila varia de ~1 s a ~13 s. A RPC de candidatos ganhou `statement_timeout = 60s` na própria definição (`012`), que o PostgREST respeita — **depois de recarregar o cache de esquema**.
2. **Regra de "não ligar".** O Apollo marca o número com `dnc_status_cd = 'found'`; a primeira versão procurava o texto "dnc" e não rebaixava esse número. Corrigido na `013`, com um teste em que só essa marca decide.
3. **Identificador do pedido.** A consulta `webhook_result` recusou o id que guardamos (o de `phone_enrichment`, 24 hex); ela pede o `request_id` de nível superior, um inteiro de 64 bits que o `JSON.parse` arredondaria. A edge v2 lê o valor exato do texto da resposta e registra só os nomes dos campos da resposta para fechar a dúvida na execução de amanhã.
4. **Segredo do webhook exposto numa consulta de log** feita por mim nesta sessão (a URL inteira aparece nos logs de acesso). O segredo foi trocado no Vault e o webhook conferido com o novo (202).

### Desvios em relação à TechSpec

- `ob_cold_call_phone_apply` também abre e fecha a tentativa (evento `tentativa`), além de gravar o telefone: assim continua sendo o único escritor da tabela de controle. A TechSpec só citava "grava o telefone e fecha a tentativa".
- Três funções e uma tabela além das previstas: `ob_cold_call_webhook_token()` (as edges leem o segredo do Vault; não há como criar secret de edge pelo MCP), `ob_cold_call_enrich_log_run` + `ob_cold_call_enrich_runs` e `ob_cold_call_enrich_alerts()` (base do alerta pedido pelo dono).
- O alerta altera uma função do motor (`ob_engine_alerts()`), como o engajamento fez nas `032`/`033`. O CLAUDE.md deste repo proíbe mexer em tabelas `ob_*`, `ob_tick` e na view legada — não em `ob_engine_alerts()` —, mas é a única mudança fora dos objetos da feature e está registrada como exceção no `CLAUDE.md` do espelho.
- Erro volta a ser tentado em 7 dias (não em 90): se o Apollo cobrou o casamento e a gravação falhou, repetir todo dia gastaria todo dia; esperar 90 dias perderia a pessoa.

### Pendências para o dono

1. ~~**4 pessoas pendentes** do lote~~ — **14/10: o dono decidiu desistir.** Fechadas como `not_found` (65 found, 7 not_found, 0 pending); voltam a ser elegíveis em 90 dias, como todo `not_found`, e não abrem o alerta de 48 h.
2. ~~**Número na lista de não-ligar**~~ — **14/10: o dono decidiu mostrar.** Migração `018` (`phone_dnc` no fim da view `ob_cold_call_queue`; `phone_apply` só marca o número que entra na lista) e skill `lista-cold-call` (aviso `telefone em lista de não-ligar (DNC): confirmar antes de ligar` na coluna `atencao` e `telefone_nao_ligar` no resumo). Testado contra o banco com 2 marcas falsas numa subtransação desfeita: o resumo foi de 0 a 2, as 2 linhas ganharam o aviso e nada ficou gravado. Hoje 0 pessoas têm a marca. As 19 colunas da planilha não mudaram (`03_testes` não precisa rodar de novo).
3. ~~**Mover o plano para o repositório**~~ — **14/10: feito, a pedido do dono (D33).** (`outbound_machine/v2/implementacoes/cold-call/CLAUDE.md` pede para mover `tasks/prd-cold-call/` e a régua para `cold-call/tasks/` antes da 4.0). Não movi: o `CLAUDE.md` deste workspace diz que a especificação mora aqui e que o Git é decisão do dono.
4. **Dívida da 1.0**: o bloco 3 da suíte `005` não foi rodado de novo depois da correção (anotado no `CLAUDE.md` do espelho). Não depende desta tarefa e não rodei.

### Review e tratamento

Review em [`04_task_review.md`](04_task_review.md): **mudanças solicitadas** (4 major, 11 minor, nenhum crítico). Todos tratados na mesma sessão — migração `017`, edge v3, suítes ampliadas — com a tabela de tratamento no fim do próprio review. O que ficou para o dono: os 4 pendentes e a marca de não-ligar (as duas decididas em 14/10, ver acima) e o prazo do pendente.
