# Especificação técnica

> Feature: **Vazão justa do tick e cold-start de campanhas** (motor `ob_*`, Supabase `nearsmart`
> `pbvjsixlqnuzcnqahbxu`). O banco é a fonte da verdade; onde este documento divergir do corpo vivo do
> `ob_tick`, **o banco vence** — reverifique com `pg_get_functiondef` antes de aplicar.

## Resumo executivo

Os dois defeitos do PRD vivem **na mesma frase SQL**: o `SELECT` do `FOR` que abre o laço do `ob_tick`. Hoje
ele seleciona matrículas `active/waiting` com `next_run_at <= now()` sem olhar o **estado da campanha** (defeito
1: campanhas pausadas/arquivadas ocupam vaga do lote e são descartadas uma a uma dentro do laço) e ordena por
`ROW_NUMBER() OVER (PARTITION BY campaign_id ORDER BY next_run_at)` — FIFO puro por tempo dentro da campanha
(defeito 2: a matrícula fresca que ainda precisa de **preparação** tem `next_run_at` mais antigo que a que já
foi preparada e está **pronta para enviar**, então o envio nunca alcança o lote). Medição ao vivo: **~14.232 de
~15.981 matrículas vencidas (~89%)** pertencem a campanhas não-enviáveis — quase todo ciclo é queimado em
trabalho nulo, nos dois canais.

A solução é **cirúrgica e aditiva**: dois retoques no bloco do `FOR` (filtro de campanha enviável + chave de
prioridade "pronto-para-enviar") e **uma condição nova** no detector de alertas `ob_engine_alerts()`. Nenhum
serviço, cron, edge ou segredo novo; assinatura do `ob_tick` inalterada. A **não-regressão de ritmo** é
garantida por construção: caps e pacing por conta (`ob_li_budget`, `ob_li_reserve_action`, `ob_email_reserve`)
são **token buckets baseados em TEMPO**, independentes de quantas matrículas o lote alcança ou de sua ordem —
reordenar muda **quem** consome o próximo token, nunca **quantos** tokens existem. A publicação segue o método
já provado no `fair queuing`: ler o corpo publicado, trocar só o bloco-âncora, abortar se a âncora não bater.

## Arquitetura do sistema

### Visão dos componentes

**Modificados (2):**

- **`ob_tick(p_dry_run, p_batch_size, p_skip_window, p_channels)`** — plpgsql, ao vivo nos dois canais. Só o
  **bloco do `SELECT ... FOR UPDATE OF e SKIP LOCKED`** muda:
  1. **Filtro de enviável** (Etapa 1, os dois canais): `JOIN ob_campaigns c ... AND c.status NOT IN
     ('paused','archived','completed')` na subquery — espelha exatamente o guard que já existe dentro do laço,
     tirando as matrículas não-enviáveis **antes** de ocuparem vaga do `p_batch_size`.
  2. **Prioridade pronto-para-enviar** (Etapa 2, LinkedIn + e-mail IA): a chave da janela vira
     `ORDER BY prio, next_run_at`, com `prio=0` para quem pode tentar o **envio** agora e `prio=1` para quem
     ainda depende de **etapa preparatória** (lookup do grau no LinkedIn; geração de copy no e-mail IA).
  3. **Contador de observabilidade** `selected_not_sendable` no JSON de retorno (Feature 6) — deve ficar **0**
     pós-correção; é a prova standing de 0% de desperdício.
- **`ob_engine_alerts()`** — detector SQL (um único `union all`; estendê-lo é **reescrevê-lo por inteiro** —
  lição do engajamento). Ganha o ramo **`campaign_starved:<campaign_id>`** (Feature 4).

**Reutilizados sem alteração (a espinha da não-regressão e do alerta):**
`ob_li_budget` / `ob_li_reserve_action` / `ob_email_reserve` (caps + pacing por conta) · views
`ob_campaign_health` (traz `due_now`, `overdue_15m`, `last_dispatch_at`, `flow_flag`), `ob_sender_health`
(`left_today`, `weekly_left`, `flag='cap_reached'`), `ob_email_capacity` · pipeline de alerta
`ob_alert_reconcile` + `ob_alert_state`/`ob_alert_log` + edge `ob-engine-alert` + **cron jobid 38** (`*/15`).

**Fluxo de dados (inalterado no envio):** `pg_cron (ob_tick_email */2 · ob_tick_linkedin :05..:55)` →
`ob_tick` (agora seleciona **só** campanha enviável, prioriza envio) → `pg_net` → `email-push` / `unipile-push`.
Em paralelo: `cron jobid 38` → `ob_engine_alerts()` (agora detecta campanha parada) → `ob_alert_reconcile` →
`ob-engine-alert` → Discord.

## Design de implementação

### Principais interfaces

O contrato do bloco-âncora (a única coisa que muda no `ob_tick`; `≤20` linhas, esqueleto — não a migração):

```sql
FOR r_enr IN
  SELECT e.* FROM public.ob_enrollments e
  JOIN (
    SELECT en.id, en.campaign_id, en.next_run_at,
           ROW_NUMBER() OVER (PARTITION BY en.campaign_id
                              ORDER BY <prio_pronto_para_enviar>, en.next_run_at) AS rn   -- Etapa 2
      FROM public.ob_enrollments en
      JOIN public.ob_campaigns  c  ON c.id = en.campaign_id
                                  AND c.status NOT IN ('paused','archived','completed')  -- Etapa 1
      LEFT JOIN public.ob_steps  st ON st.id = en.next_step_id
      LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id                       -- proxy LinkedIn
      LEFT JOIN public.email_outbox eo ON eo.ob_enrollment_id = en.id
                                      AND eo.ob_step_id = en.next_step_id                 -- proxy e-mail IA
     WHERE en.status IN ('active','waiting') AND en.next_run_at <= NOW()
       AND (<filtro de canal p_channels — inalterado>)
  ) q ON q.id = e.id
  ORDER BY q.rn, q.next_run_at
  LIMIT p_batch_size
  FOR UPDATE OF e SKIP LOCKED
LOOP
```

**Restrição do Postgres que fixa a forma** (confirmada na doc oficial): *cláusulas de trava (`FOR UPDATE`) não
podem coexistir com `WINDOW`* — por isso a `ROW_NUMBER()` fica na **subquery** e o `FOR UPDATE OF e` trava só a
**tabela base**. Os dois retoques vivem **dentro** da subquery `q`; a trava não é tocada.

**Semântica de `<prio_pronto_para_enviar>`** (0 = envio, 1 = preparação), por tipo do próximo passo:

- **LinkedIn** (`st.type LIKE 'linkedin%'`): `prio=1` se `lo.id IS NULL` **ou** `lo.network_distance IS NULL`
  (ainda precisa do lookup do grau — a etapa preparatória do PRD); senão `prio=0`.
- **E-mail IA** (`st.type='email'` e `content ? 'prompt_id'`): `prio=1` se `eo.id IS NULL` **ou**
  `eo.status='awaiting_copy'` (copy ainda não gerada); senão `prio=0`.
- **E-mail template, `wait`/`condition`/`end`, demais**: `prio=0` (fase única ou passo barato — não competem
  por budget de envio e não devem ser penalizados).

Isso preserva o round-robin **entre** campanhas (a ordenação externa continua `q.rn, q.next_run_at`) e o FIFO
**dentro de cada fase** (o desempate final continua `next_run_at`). A assinatura pública do `ob_tick` **não
muda**.

### Modelos de dados

- **Sem mudança de schema** para o tick — Etapas 1 e 2 são reordenação/filtro puros.
- **Sem tabela nova** para o alerta — reusa `ob_alert_state`/`ob_alert_log`; a chave `campaign_starved:<id>`
  entra no dedup "caiu→voltou" do `ob_alert_reconcile`. ⚠️ `ob_alert_log` é compartilhado com outros
  subsistemas → qualquer varredura filtra **por `alert_key`**, nunca por `transition`.
- **Retorno JSON** do `ob_tick` ganha `selected_not_sendable` (int). O guard interno
  `IF r_camp.status IN (...) THEN CONTINUE` **permanece** como defesa em profundidade (corrida entre seleção e
  processamento) e passa a **incrementar** esse contador.
- **Índices**: os `LEFT JOIN` novos casam por `li_outbox.ob_enrollment_id` (já **unique**, 1:1 com enrollment)
  e `email_outbox (ob_enrollment_id, ob_step_id)` (já indexado, `ob_ingest_leads_perf`). Sem índice novo;
  confirmar o plano no dry-run da Etapa 2.

### Endpoints da API

Nenhum endpoint novo. As chamadas internas `net.http_post` para `email-push`/`unipile-push`/`gen-*` e a edge
`ob-engine-alert` (gate `x-li-secret`) permanecem byte-a-byte como estão — a mudança é 100% no lado SQL.

## Pontos de integração

- **Discord (saúde):** o alerta novo sai pelo **mesmo** pipeline (`ob-engine-alert`, webhooks por mercado em
  `li_market_config` / env `DISCORD_WEBHOOK_URL[_US]`). Sem segredo, destino ou edge novos. Mensagem em
  **pt-BR**, autoexplicativa, **sem PII** além de nome da campanha + contagens (ex.: *"Campanha '<nome>' PARADA
  há 3h: 42 matrículas vencidas, limite disponível, 0 envios na janela"*).
- **LinkedIn/Unipile e Resend:** inalterados. O tick continua despachando pelo mesmo caminho; só a **ordem** e o
  **conjunto** de matrículas alcançadas mudam.
- **Tratamento de erro:** o ramo novo do detector é defensivo (não pode derrubar o `union all`); reusa as
  guardas dos ramos existentes (`isodow between 1 and 5`, janela por hora) para não soar fora da janela.

## Abordagem de testes

### Testes unitários

- **Seleção (SQL, em branch ou dry-run):** (a) matrícula de campanha `paused/archived/completed` **não aparece**
  no lote; (b) dentro da campanha, linha **pronta-para-enviar** (lookup feito / copy pronta) vem **antes** da
  que precisa de preparação; (c) FIFO preservado **dentro de cada fase**; (d) com **uma** campanha só e mesma
  fase, a ordem é **idêntica** à de hoje (0 divergências); (e) round-robin entre campanhas intacto. Fixtures
  sintéticos, sem mock de Postgres.
- **Alerta:** dispara **só** com `active` + em janela + fila vencida + caps disponíveis + **0 envio real ≥3h**;
  **não** dispara fora de janela, com sender no teto (`cap_reached`), nem em audiência toda 1º grau; `reconcile`
  emite "voltou" quando a campanha volta a enviar.

### Testes de integração

- **Paridade dry-run antes/depois** em snapshot congelado: `ob_tick(true, 200/100, false, ...)` deve bater nos
  contadores de trabalho útil (`would_send`, `advanced`, `waiting`) para as campanhas ativas; `processed` cai
  para o volume enviável e `selected_not_sendable` some.
- **Ritmo por conta (o gate de aceite do PRD):** comparar invites/hora e caps diário/semanal por conta
  (`ob_sender_health`) numa janela antes × depois — devem ser **idênticos**. É a prova de não-regressão.
- **Cold-start real:** campanha `paused → active` com alvo elegível; medir **minutos até o 1º convite** (≤15).

### Testes E2E

Não há frontend — **Playwright não se aplica** (registrar honestamente). O "E2E" é comportamental, pelos dois
fluxos do PRD: (1) analista ativa a campanha no `status-campanha-outbound` e vê envios em minutos; (2) operador
recebe o alerta de estagnação e o vê **limpar** quando a campanha volta a enviar.

## Sequenciamento do desenvolvimento

### Ordem de construção

1. **Etapa 1 — filtro de enviável (os dois canais) + contador.** Primeiro porque é o maior ganho, o mais
   fácil de **provar** (composição da fila antes/depois) e destrava e-mail e LinkedIn de uma vez. Baixíssimo
   risco: espelha um guard que já existe.
2. **Etapa 2 — prioridade pronto-para-enviar (LinkedIn + e-mail IA).** Depende da âncora **já** alterada pela
   Etapa 1 (o patch cirúrgico da 2 lê o corpo pós-Etapa-1). Valida cold-start e paridade de ordem same-phase.
3. **Alerta — condição `campaign_starved`.** Sobe junto com a Etapa 2 ou por último; pega carona no cron jobid
   38, sem cron/edge novos. Limiar **3h** (decisão do usuário).

**Técnica de publicação (decisão delegada → a mais segura que garante o resto intacto):** patch **cirúrgico
in-place** em cada etapa — `pg_get_functiondef` lê o corpo vivo, `replace()` troca **apenas** o bloco-âncora do
`FOR`, e `RAISE EXCEPTION` **aborta sem alterar nada** se a âncora não bater exatamente (o corpo mudou desde a
leitura). Isso **garante** que todo o resto do `ob_tick` fica byte-a-byte igual — nada fora do bloco pode
quebrar. Cada etapa é precedida da captura de paridade dry-run e seguida das queries de verificação
(a função contém o predicado novo; o padrão antigo sumiu). **Pré-flight opcional de reforço:** ensaiar o
`replace` numa **branch Supabase** antes do merge. Espelhar cada função publicada em
`v2/implementacoes/motor/*.sql` para o snapshot não mentir.

### Dependências técnicas

Nada a provisionar: Supabase MCP (`execute_sql`/`apply_migration`), segredos já no Vault, cron jobid 38 já
rodando, views de saúde já existentes. A Etapa 2 depende da Etapa 1 (mesma âncora).

## Monitoramento e observabilidade

O motor **não usa Prometheus/Grafana** — a observabilidade é **Discord + views SQL** (registrar honestamente e
mapear a intenção do template para a infra existente):

- **Métricas:** `selected_not_sendable` no retorno do tick (fica **0** = prova de 0% de desperdício);
  **minutos até o 1º envio** por campanha (1º `li_invite_sent`/`email_sent` em `ob_activities` − ativação);
  invites/hora por conta (`ob_sender_health`); composição da fila vencida (query de monitoramento: vencidos por
  `bucket enviável/não-enviável`).
- **Logs:** `RAISE WARNING` por-enrollment no tick (inalterado); histórico de alerta em `ob_alert_log`
  (filtrar por `alert_key`).
- **Painéis existentes:** views `ob_campaign_health` (flag `backlog`/`stale_gt_26h`) e `ob_sender_health`
  (`cap_reached`/`inactive_with_queue`) — o alerta novo é o complemento **rápido e em-janela** do
  `campaign_stale` (>26h) que já existe.

## Considerações técnicas

### Principais decisões

- **Reordenar, não acelerar.** A vazão sobe porque o lote deixa de ser desperdiçado, não porque envia mais por
  conta. `p_batch_size` e os crons ficam **inalterados** (subir o cron global multiplicaria o convite do
  LinkedIn ao vivo — proibido).
- **Prioridade como chave de `ORDER BY`** (`prio, next_run_at`) dentro do `PARTITION BY campaign_id`, e não uma
  tabela de fases nova — mínima superfície numa função ao vivo.
- **Patch cirúrgico com âncora-aborta** (vs `CREATE OR REPLACE` completo): preserva o resto byte-a-byte e
  falha fechado se o corpo divergiu (lição do JWT corrompido por re-digitação).
- **Alerta como ramo do detector existente** (sem cron/edge/segredo novos), limiar **3h**.
- **Guard interno mantido** como defesa em profundidade + fonte do contador.

### Riscos conhecidos

- **`FOR UPDATE` × `WINDOW` não coexistem** (Postgres) → manter a forma JOIN-para-subquery; mitigação: deploy
  com âncora-aborta.
- **"Parece burst":** alcançar mais matrículas por tick **não** aumenta envio — o token bucket
  (`ob_li_reserve_action`/`ob_email_reserve`) segura a taxa real; o excedente cai em `waiting (+2min)`. O
  **lookup** do LinkedIn (não-pausado por token) tem uma rajada **única** de cold-start, limitada pelo
  `p_batch_size` (não aumentar) e **mitigada** pela própria Etapa 2 (envio ganha vaga do preparo).
- **Falso-positivo do alerta** (audiência toda 1º grau, ou toda esperando aceite) — aceito e ajustável; o
  combo caps + janela + fila-vencida + 3h filtra a maioria. Nomear a campanha deixa o operador descartar.
- **Detector é um `union all` único** → estender = reescrever a função inteira; espelhar o snapshot e
  reconferir a contagem de condições.
- **Limite semanal DINÂMICO do LinkedIn** (~100/sem, ajustado por taxa de aceite/pendências/idade; estouro =
  restrição de 1–3 semanas): **nunca** subir cap ou ritmo para "ajudar" o cold-start.

### Conformidade com rules

Não existe pasta `@.claude/rules` neste repo (só `.claude/settings*.json` e `.claude/agents/`). As regras que
governam esta spec, verificadas e aplicáveis:

- **`CLAUDE.md` (raiz):** tudo via Supabase MCP no `pbvjsixlqnuzcnqahbxu`; **sempre dry-run antes de mutar
  produção**; **`ob_tick` é GLOBAL** e o filtro por canal separa os ritmos; **nunca acelerar o tick global**
  (multiplica convite do LinkedIn); segredos só no Vault; não alterar o contrato dos tipos de step nem o loader
  da Talent Pool.
- **`engajamento/CLAUDE.md`:** arquitetura **Supabase-nativa** (lógica de negócio em plpgsql, edges finas);
  **staggering de cron não escalona tráfego** (pg_net drena em rajada); `ob_alert_log` é multi-subsistema
  (filtrar por `alert_key`); **verificar o doc contra o banco** antes de construir.
- **`contrato-motor.md`:** `dispatched` conta LOOKUP, não envio (a verdade de envio LinkedIn é
  `li_outbox.connection_sent_at`) — daí o alerta medir envio real, não o contador do tick.

### Conformidade com skills

Não há `@.claude/skills` no repo (as skills moram no plugin e no `~/.claude`). Aplicáveis:

- **`outbound-campaigns:motor-outbound-base`** — `contrato-motor.md`, `sql-receitas.md`,
  `como-falar-com-usuario.md` (base de qualquer trabalho no motor).
- **`outbound-campaigns:status-campanha-outbound`** — onde o analista **vê** o efeito (envios começando em
  minutos); a UX não muda, o comportamento sim.
- **`.claude/agents/task-reviewer.md`** — agente de review ao fim de cada tarefa desta feature.

### Arquivos relevantes e dependentes

- `v2/implementacoes/motor/tasks/prd-fila-justa-tick/prd.md` — o PRD desta feature.
- **Função viva `public.ob_tick`** (Supabase) — alvo das Etapas 1 e 2 (fonte da verdade).
- `v2/implementacoes/fase2/ob_tick_fair_queuing.sql` — o **padrão de deploy** a espelhar (read-modify-replace
  com âncora-aborta) e o bloco-âncora atual.
- `v2/implementacoes/fase2/ob_engine_alerts.sql` + `engajamento/012_ob_eng_alerts.sql` — definição viva do
  detector (um `union all`); alvo da Feature 4.
- `fase2/ob-engine-alert.index.ts` + `ALERTAS-MOTOR-RUNBOOK.md` — pipeline/edge de alerta e runbook.
- Views/RPCs reutilizadas: `ob_campaign_health`, `ob_sender_health`, `ob_email_capacity`, `ob_li_budget`,
  `ob_li_reserve_action`, `ob_email_reserve` (a base da não-regressão).
- **Novos snapshots** (a criar): `v2/implementacoes/motor/ob_tick_fila_justa_enviaveis.sql`,
  `.../ob_tick_cold_start_prioridade_envio.sql`, `.../ob_engine_alerts_campanha_parada.sql`.
- `v2/implementacoes/smoke-tests.md` — roteiros de dry-run/validação.
