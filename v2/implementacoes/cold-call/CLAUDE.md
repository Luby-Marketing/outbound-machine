# CLAUDE.md — `cold-call/` (Lista de ligação por engajamento, `ob_cold_call_*`)

Guia para o Claude Code **nesta pasta**. As regras do repo inteiro estão no
[`CLAUDE.md`](../../../CLAUDE.md) da raiz; aqui só o que é específico desta feature.

## O que esta pasta é

O **plano** da feature `/cold-call` e o **espelho do que foi aplicado no banco** pelas tarefas 1.0, 4.0, 6.0, 7.0 e 8.0: a fila de ligação do
comercial, montada a partir do **engajamento real** com as campanhas (abertura e clique de verdade nos
últimos 30 dias), da pessoa mais quente para a mais fria.

⚠️ **O registro vivo é [`README.md`](README.md), não este arquivo.** Ele tem os md5 de cada migração contra
`supabase_migrations`, os contratos de quem lê a view, o placar da suíte, as medidas de desempenho, o que
**não** tem teste e o rollback. Leia-o antes de mexer em qualquer coisa aqui; não duplique nada dele aqui.

| Caminho | O que é |
|---|---|
| [`README.md`](README.md) | **O registro vivo** — objetos no banco, md5 por migração, contratos, suíte, desempenho, rollback |
| `001`…`004`, `006`, `007`…`024` `.sql` | As migrações aplicadas, idênticas ao texto aplicado (os `.test.sql`, o `008`, o `011` e os `*_rollback_*` não são migração). **O corpo vigente da view é o da `021`** e o da RPC de registro, o da `006`; as anteriores ficam como registro histórico. O mapa exato de "qual migração vale para cada objeto" está no [`README.md`](README.md) |
| `005_ob_cold_call_fila.test.sql` | A suíte — 4 blocos, colados um a um em `execute_sql`. **Não é migração** |

## Estado no banco (conferido em 2026-10-13; repo × banco reconferido por inteiro em 2026-10-14, tarefa 5.0)

| Objeto | Tipo |
|---|---|
| `ob_cold_call_queue` | **view** (`security_invoker`) — a fila; única leitura da skill |
| `ob_cold_call_deliveries` | tabela — cada lista entregue; base do "novo/antigo"; só inserção |
| `ob_cold_call_phone_enrich` | tabela — controle do enriquecimento de telefone (tarefa 4.0); escrita por `ob_cold_call_phone_apply` e, desde a `022`, por `ob_cold_call_enrich_fecha_omitidos` (só `pending` → `not_found` / `apollo_omitiu`) |
| `ob_clean_phone(p_phone text)` | função imutável |
| `ob_cold_call_register_delivery(p_pks text[], p_batch text, p_formato text, p_por text, p_dry_run boolean)` | RPC (`security invoker`) — **única escrita** da skill, `dry_run` verdadeiro por padrão |

Cinco migrações da tarefa 1.0 (`ob_cold_call_001_tabelas_apoio` · `_002_clean_phone` · `_003_queue_view` ·
`_004_register_delivery` · `_006_review_ajustes`).

**Desde 14/10/2026, a tarefa 4.0 (enriquecimento de telefone)**: sete migrações (`_007` · `_010` · `_012` ·
`_013` · `_014` · `_015` · `_017`, esta do tratamento do review), as edges `ob-cold-call-enrich` e `ob-cold-call-phone-webhook`, o cron
`ob_cold_call_enrich_daily` (**gasta créditos do Apollo sozinho**, seg–sex, até 450 por dia) e um ramo
`union all` em `ob_engine_alerts()` (função do motor; o resto do corpo ficou byte a byte igual). Objetos,
md5, contratos, testes e pendências na seção "Tarefa 4.0" do [`README.md`](README.md). Para parar o gasto:
`select cron.unschedule('ob_cold_call_enrich_daily');`. Depois, a `_018` (14/10, decisão do dono) pôs a marca de
não-ligar (`phone_dnc`) **no fim** da view `ob_cold_call_queue`; a skill a mostra na coluna `atencao`.
E a `_019` (14/10, tarefa 6.0, D34/D35) fez a view preencher cargo e LinkedIn da pessoa com o cadastro
(`people`) quando o lead está vazio, e acrescentou **no fim** `company_domain` e `company_linkedin_url`, que
viram as colunas 20 e 21 da planilha (`site_empresa`, `linkedin_empresa`). A régua não mudou (provado por md5
das colunas de pontuação antes e depois). Por fim, a `_020` (14/10, bugfix do QA, D37) pôs a trava "mesma
empresa": site e LinkedIn da empresa só vêm do cadastro (`targets`) quando ele é a mesma empresa do lead, e o
domínio do e-mail corporativo vem antes do cadastro. Só essas duas colunas mudaram (régua provada de novo). E a `_021` (14/10, tarefa 7.0, D40/D41) acrescentou **no fim** `company_industry` e `company_headcount` (setor e funcionários da empresa), com a mesma trava, que viram as colunas 22 e 23 da planilha (`setor_empresa`, `funcionarios_empresa` em faixa); as 35 anteriores provadas iguais.

**Desde 16/11/2026, a tarefa 8.0 (D42, migração `_022`):** o ramo 1 de `ob_cold_call_enrich_alerts()` virou `cold_call_enrich:pedido_sem_retorno` (pedido ao Apollo **inteiro** sem retorno há mais de 2 h; a chave `pendente_48h` saiu), e a função `ob_cold_call_enrich_fecha_omitidos(p_dry_run)` com o cron `ob_cold_call_enrich_omitidos` (jobid 147, `41 * * * *`, só SQL, sem crédito) fecha como `not_found` / `apollo_omitiu` quem o Apollo deixou de fora de um pedido que voltou. A `_024` (tratamento do review) acrescentou o vigia do próprio fecho (`cold_call_enrich:fecho_omitidos_parado`, pendente há mais de 3 h num pedido que voltou) e exige que a prova de retorno tenha `error_reason` nulo (fecho à mão grava motivo). `ob_engine_alerts()` não mudou. Parar o fecho: `select cron.unschedule('ob_cold_call_enrich_omitidos');`. Detalhe na seção "Tarefa 8.0" do [`README.md`](README.md).

⚠️ **Não confunda com a view legada `cold_call_queue`** (sem o prefixo `ob_`), de 2026-07-08
(`create_cold_call_queue_view`, `cold_call_queue_opens_criterion_and_country`). É outra coisa, anterior a
esta feature, e o aviso de `SECURITY DEFINER` do advisor é **dela** — não dos objetos novos.

## O plano mora aqui (desde 14/10/2026)

Até 14/10 o PRD, a TechSpec, as tarefas e a régua viveram em `C:/dev/Tasks/skill-cold-caller/`, sem git — o
arranjo que a regra going-forward do [`../../README.md`](../../README.md) proíbe. O dono pediu a mudança em
14/10 (D33); foi mudança de pasta, não de conteúdo (md5 de cada arquivo conferido na cópia).

| Caminho | O que é |
|---|---|
| [`regra-cold-call-sinais-engajamento.md`](regra-cold-call-sinais-engajamento.md) | **A régua** — quem entra na fila, pontuação, exclusões e a consulta de referência. Fonte de verdade do domínio |
| [`fluxo-cold-call-queue.md`](fluxo-cold-call-queue.md) | Contexto da fila legada `cold_call_queue`, que esta feature substitui |
| [`tasks/prd-cold-call/`](tasks/prd-cold-call/) | `prd.md`, `techspec.md`, `contexto-e-decisoes.md` (decisões D1–D42 + fatos medidos), `tasks.md`, `01_task.md`…`08_task.md` e os reviews. **Comece por `contexto-e-decisoes.md`** |
| `tasks/prd-cold-call/03_testes/` | Testes do painel, **só com dados fictícios** (ler o `README.md` de lá) |
| `create_*.md`, `execute_*.md` | Os prompts do pipeline (PRD → TechSpec → Tasks → execução → review/QA → bugfix) |
| [`../../../.claude/agents/task-reviewer.md`](../../../.claude/agents/task-reviewer.md) | Agente de review, na raiz do repo (o Claude Code só acha agentes ali). Pressupõe TypeScript + `git diff` + testes: para esta feature, revise SQL, edges e `SKILL.md` |

**Estado do pipeline:** tarefas 1.0, 2.0 e 3.0 concluídas em 13/10; 4.0, 5.0 e 6.0 em 14/10 (a 5.0 com a
conferência de negócio do dono pendente; a 6.0 — régua no início, planilha com 21 colunas, cargo e LinkedIn
pelo cadastro — veio de um pedido do dono depois da 5.0). O QA de 14/10 reprovou a 0.6.0 por cinco bugs, todos
corrigidos no mesmo dia ([`bugs.md`](tasks/prd-cold-call/bugs.md); migração `020`, D37 e D38). A 5.6 foi aprovada
pelo dono em 14/10. A 7.0 (setor e funcionários da empresa na lista, D40/D41: migração `021`, plugin 0.6.1 com 23 colunas) foi executada em 14/10, **sem commit**. A 8.0 (alerta por pedido sem retorno e fecho dos omitidos, D42: migração `022`) foi executada em 16/11, sem commit, sem mudança no plugin. Próximos passos: publicar a 0.6.1 quando o dono pedir; alguém do time instalar pelo GitHub (a 0.6.0 está na `main` desde 14/10, PR #12) e
gerar uma lista; conferir a primeira execução agendada da busca de telefone (15/10); e, se quiser, mudar o
tratamento da cópia da lista que o Claude Code guarda no histórico da sessão (hoje a skill avisa e não
mexe). Depois disso, o que sobra é a fase 2 do PRD.

**Como testar:** a skill é pura-prompt (D6), sem build: teste = rodar a consulta das receitas contra o banco
e conferir a lista e o resumo. Infraestrutura: as suítes SQL e `dry_run` (ver [`README.md`](README.md)). Os
comandos `bun`/`npm`/Playwright dos prompts `execute_*` não se aplicam.

**Regras de trabalho no plano:**

- **Não altere a régua** (pontuação, filtro de robô de 5 min + user agent `Mozilla/5.0`, faixas, exclusões)
  sem decisão do dono; se mudar, revalide no banco antes.
- **Dúvida de negócio volta para a régua, para `tasks/prd-cold-call/` ou para o dono** — não se inventa no
  código. Não repita implementação entre PRD, TechSpec e tarefas: referencie.
- **Documentos em português.**
- **Dado real não entra no plano.** Os testes do painel usam o conjunto fictício de `03_testes/`.
- **O painel não é escrito a cada geração**: a skill encaixa a planilha conferida em
  `references/painel-template.html`. Mudou o modelo ou as colunas da planilha, rode `03_testes/` de novo.
- **Commit é do dono**: não commite nem faça push por conta própria.
- `is_blocked()` e `block_company.name_norm` **não servem** para conferir bloqueio por nome; use a regra de
  `bloqueio-empresas.md` do plugin.

## Não negociáveis desta feature

- **A skill lê, resume e entrega — nunca recalcula.** Pontuação, faixas, mercado e descarte de abertura
  automática saem prontos da view. Recalcular no modelo é como a fila e a régua se separam em silêncio.
- **A consulta não se escreve de memória.** Está em
  [`../../../plugins/outbound-campaigns/skills/lista-cold-call/references/receitas-cold-call.md`](../../../plugins/outbound-campaigns/skills/lista-cold-call/references/receitas-cold-call.md).
  Sem conseguir abrir as receitas, a skill **para** e diz que a lista não pôde ser gerada.
- **`dry_run` é verdadeiro por padrão na RPC**, e o registro da entrega só acontece depois de um **"sim"
  explícito** e do nome de quem opera. Sem isso, a lista vale como prévia e nada é gravado.
- **A lista tem dado pessoal**: nunca por link público. **A skill não publica nada** (D29): planilha e painel
  são arquivos na pasta da sessão. Voltar a publicar é decisão do dono.
- **Rótulo de lote (`p_batch`) único por entrega** — é o que torna o registro idempotente. Repetir o rótulo
  faz a segunda entrega contar como "já registrada".
- **A feature não toca o motor.** Nenhuma tabela `ob_*` existente foi alterada; `ob_tick` e a view legada não
  aparecem em nenhuma migração. Mantenha assim: um índice em `ob_activities` resolveria o plano da consulta,
  mas é alteração em tabela do motor e está **fora** desta feature.
  **Exceção única, da tarefa 4.0 (alerta pedido pelo dono em 14/10):** o ramo 19 de `ob_engine_alerts()`,
  emendado com trava de md5. Para desfazer, reaplicar o corpo de md5 `684c0890…` (engajamento/033).
- **Esta skill não busca telefone e não registra o resultado das ligações.**

## A dívida de teste do bloco 3 (paga em 14/10/2026)

O **bloco 3 da suíte** (66 asserções que gravam e desfazem) ficou de 13/10 a 14/10 sem rodar do arquivo, e o QA
de 14/10 provou que ele **nem rodava mais**: desde a tarefa 4.0 o controle de telefone tem linhas reais, e o
bloco abortava no primeiro `insert` (chave duplicada). Corrigido no bugfix do QA (BUG-02): os casos saem só de
quem não tem controle nem entrega real, as contagens comparam com a foto da fila e a 110 compara as tabelas de
apoio com uma impressão digital tirada antes. **66/66 rodado do arquivo**, com o md5 do texto executado
calculado pelo próprio Postgres na resposta, sobre a `019` e de novo sobre a `020` — placar e md5 na seção
"Bloco 3 rodado do arquivo" do [`README.md`](README.md).

A lição continua valendo: **placar verde não prova que o arquivo salvo roda**. Mudou a suíte ou uma tabela que
ela toca ganhou dado real, **rode o bloco 3 do arquivo** antes de confiar nele — e lembre que ele escreve em
`ob_cold_call_phone_enrich`, `ob_cold_call_deliveries`, `li_outbox`, `ob_campaign_registry`, `block_company`,
`hubspot_*`, `bdr_handoff`, `meeting_requests` e dá um `update` numa linha real de `ob_leads`, tudo dentro de
subtransação encerrada por exceção proposital. Uma escrita real concorrente nas tabelas de apoio (o webhook do
Apollo, uma entrega registrada) faz a 110 falhar; rode de novo.

## Publicação (PR #12, 14/10/2026)

`/cold-call` e a skill `lista-cold-call` existem em
[`../../../plugins/outbound-campaigns/`](../../../plugins/outbound-campaigns/) e estão na `main` desde 14/10/2026
(PR #12, junto com a 0.5.0). Cada máquina recebe pelo `/plugin marketplace update`.

`plugin.json` na **0.6.0** na `main` (é a mudança de versão que faz o time receber os arquivos; a **0.6.1** da tarefa 7.0 está na árvore de trabalho, sem commit), README do plugin
com os limites, catálogo do marketplace e `INDEX.md` atualizados. A 0.6.0 foi escrita **por cima da 0.5.0**
e as duas saíram juntas. O caminho do GitHub ainda não foi testado de ponta a ponta: alguém do time roda
`/plugin marketplace update` e um `/cold-call us`.

Publicar é o gesto que entrega a feature ao time — e, como a skill lê dado pessoal e grava entrega, é também
o gesto que precisa de decisão, não de inércia.

## Desempenho — a ressalva que importa

Leitura completa da view: **522 a 570 ms** (6 medições, sobre a `006`), contra a meta de 3 s da TechSpec. Mas
**o plano não parte dos eventos**: o Postgres parte das ~40,5 mil matrículas e sonda os eventos de 30 dias de
cada uma. **O custo cresce com o número de matrículas**, não com o tamanho da fila. A base dessa medida é
300 pessoas na fila, 40,6 mil matrículas e 241 mil linhas em `ob_activities`.

Houve **uma** medida de 10,1 s, na primeiríssima execução com cache frio, não reproduzida em 14 leituras
seguintes. Se voltar, o plano B da TechSpec é materializar com refresh horário — **decisão do dono, não do
Claude**. Repita a medição quando as tabelas de apoio tiverem dados.

**Atualização de 14/10 (tarefa 4.0):** com as tabelas de apoio cheias e sob carga, a leitura variou de **~1 s a
~13 s** (~40% das medições lentas). A skill não sente — lê pelo MCP, sem o corte de 8 s do PostgREST —, mas a
medida de ~0,5 s acima era otimista. Quem ler pela API precisa de tempo limite próprio (como a RPC de
candidatos, `statement_timeout = 60s`).

## Por onde começar

| Preciso de | Leia |
|---|---|
| **O que está no banco, os contratos e a suíte** | [`README.md`](README.md) — começa por aqui, sempre |
| A régua de pontuação (quem é quente) | [`regra-cold-call-sinais-engajamento.md`](regra-cold-call-sinais-engajamento.md) |
| PRD, TechSpec, tarefas, decisões, review | [`tasks/prd-cold-call/`](tasks/prd-cold-call/) |
| A consulta exata, coluna por coluna, e os textos prontos | `../../../plugins/outbound-campaigns/skills/lista-cold-call/references/` |
| Contrato do motor: tabelas, colunas, tipos de toque, armadilhas | `../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` |
| **Como falar com o usuário** (a regra de UX em pt-BR) | `.../motor-outbound-base/references/como-falar-com-usuario.md` |
| Estado do motor: migrations, edges, crons, secrets | [`../INDEX.md`](../INDEX.md) |
| O modelo de feature a copiar (plano e código na mesma pasta) | [`../engajamento/CLAUDE.md`](../engajamento/CLAUDE.md) |
