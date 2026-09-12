# Especificação técnica
## Rotina de Engajamento no LinkedIn (v1 — curtir/reagir)

> **Alteração de escopo em 2026-09-09 — o desfazer (RF-11) saiu do v1.** O teste real da tarefa 3.0
> contra a API do provedor provou que a instância Unipile do motor **não expõe rota de remoção de
> reação** (detalhe em *Pontos de integração*). Saíram desta spec: a ação `unreact` do executor, a RPC
> `ob_eng_undo`, o evento de ciclo de vida "desfazer" e o passo de desfazer no E2E. **O ledger não
> muda** — continua obrigatório gravar `post_id` atomicamente, porque é ele que produz a lista de
> remoção manual do RF-14. Onde este documento ainda divergir do banco, **o banco vence**.

## Resumo executivo

A rotina de engajamento é implementada como um **subsistema dedicado** (`ob_eng_*`) no Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`), e **não** como um passo da cadência linear das campanhas `ob_*`. A razão: o comportamento é *recorrente* (reagir aos posts novos do lead ao longo de N dias, com teto por lead e idempotência por post), o que não encaixa no modelo de `ob_steps`/`ob_enrollments`, que percorre passos uma vez e encerra. O subsistema **reutiliza** os primitivos já provados do motor: contas e caps (`li_senders`), janela comercial por mercado (`ob_li_in_window`/`li_market_config`), supressão (`block_company`, opt-out em `ob_leads`), o executor Unipile (`unipile-push`) e a triagem de posts por IA (`li-screen-post`).

A estratégia de implementação é aditiva e de baixo risco: uma migration cria 4 tabelas + 1 coluna de pacing; o executor `unipile-push` ganha a ação `react`; a edge de posts evolui para varrer+triar candidatos; um `ob_eng_tick` próprio (pg_cron escalonado) orquestra o laço poll→triagem→reação; e uma skill pt-BR nova (`/engajamento`) opera tudo sem SQL. O ledger `ob_eng_actions` (1 linha por reação, com `post_id`) é o coração de status, idempotência e rastreabilidade — e, sem o desfazer automático, é também a **única** lista do que foi curtido para remoção manual.

## Arquitetura do sistema

### Visão dos componentes

**Novos:**
- **`ob_eng_routines`** (tabela) — a rotina: reação, duração/janela, triagem on/off, tetos, mercado, status (`paused`→`active`→`completed`).
- **`ob_eng_accounts`** (tabela) — contas Unipile atribuídas à rotina (N), ponte para `li_senders`.
- **`ob_eng_targets`** (tabela) — leads da rotina (análogo ao enrollment): conta fixa por lead, `provider_id` em cache, contadores de reação, `next_poll_at`, status.
- **`ob_eng_actions`** (tabela/ledger) — 1 linha por reação executada (`post_id`, tipo, conta, `reacted_at`, resultado da triagem). Base de status/dedup/rastreabilidade. *(A coluna `undone_at` e o status `undone` existem no banco e ficam **reservados**: sem rota de remoção, nada os escreve no v1.)*
- **`ob_eng_tick(p_dry_run, p_batch_size, p_skip_window)`** (função plpgsql) — motor recorrente; varre rotinas ativas na janela, respeita tetos, dispara scan/reação, encerra ao fim da duração.
- **`ob-eng-scan-posts`** (edge function) — evolução da `li-screen-post`: lista posts recentes do lead, descarta os já reagidos (via ledger), aplica triagem IA (se ligada) e registra candidatos seguros.
- **RPCs de operação:** `ob_eng_load_targets`, `ob_eng_stop`, `ob_eng_edit_*`, `ob_eng_status`. *(`ob_eng_undo` foi removida do v1 junto com o RF-11.)*
- **Skill `/engajamento`** (plugin `outbound-campaigns`, pt-BR).

**Modificados:**
- **`unipile-push`** (edge) — nova ação `react` (POST `/posts/reaction`), gravando em `ob_eng_actions`. *(A ação `unreact` foi especificada e implementada, mas não tem rota no provedor — ver *Pontos de integração*; permanece no código apenas como recusa explícita, sem chamar o provedor.)*
- **`li_senders`** — nova coluna `daily_react_cap` (default 80), cota de reações **separada** de convites/mensagens.
- **`ob_engine_alerts()`** (detector) + **`ob-engine-alert`** (edge) — novas condições de saúde/erro da rotina no **mesmo pipeline de alertas do motor** (cron `ob_engine_alert` jobid 38, `ob_alert_state`/`ob_alert_log`, reúso de `ob_sender_health`); a edge ganha um **modo de evento de ciclo de vida** (one-shot: iniciar/pausar/parar/encerrar).

**Fluxo de dados:** `pg_cron → ob_eng_tick` (decide: janela + tetos + leads devidos) `→ pg_net → ob-eng-scan-posts` (lista+tria, grava candidatos) e `→ unipile-push:react` (reage, grava no ledger) `→ Unipile → LinkedIn`. **Não há fluxo inverso no v1** — a reversão é manual, a partir da lista do RF-14.

## Design de implementação

### Principais interfaces

Executor (edge `unipile-push`, contrato de entrada):
```ts
// action:'react' → POST {DSN}/api/v1/posts/reaction {account_id, post_id, reaction_type}
// NÃO existe contraparte de remoção nesta instância — ver "Pontos de integração".
type ReactBody = {
  action: "react";
  routine_id: string; target_id: string; lead_id: string;
  account_id: string;                 // conta fixa do lead
  post_id: string;                    // social_id do post (urn:li:activity:…) — dedup e rastreio
  reaction_type: "linkedin_like"|"linkedin_celebrate"|"linkedin_support"
               |"linkedin_love"|"linkedin_insightful"|"linkedin_funny";
  // o vocabulário linkedin_* é do BANCO; a edge traduz para o valor nu da v1 ("like", …)
};
// write actions travadas por header x-li-secret == LI_PUSH_SECRET (igual a invite/message)
```

Orquestração e operação (RPCs SQL):
```sql
ob_eng_load_targets(p_routine_id uuid, p_lead_ids uuid[], p_dry_run bool) returns jsonb
ob_eng_tick(p_dry_run bool, p_batch_size int, p_skip_window bool)          returns jsonb
ob_eng_status(p_routine_id uuid)                                           returns jsonb
-- ob_eng_undo(...) — REMOVIDA do v1 com o RF-11 (sem rota de remoção no provedor)
```

### Modelos de dados

```sql
ob_eng_routines(
  id uuid pk, name text not null, status text default 'paused',      -- paused|active|completed
  reaction_type text default 'linkedin_like', duration_days int not null,
  starts_at timestamptz, ends_at timestamptz,                         -- ends_at = starts_at + duration_days
  screen_enabled bool default true,                                   -- Q2: triagem IA (default ON)
  max_per_lead int default 3, max_per_lead_per_day int default 1,     -- Q3
  backfill_recent int default 1,                                      -- Q3: 1 post recente no início
  market text default 'us', source_campaign_id uuid null,
  created_by text, created_at timestamptz default now())

ob_eng_accounts(routine_id uuid fk, unipile_account_id text, is_active bool default true,
  unique(routine_id, unipile_account_id))

ob_eng_targets(
  id uuid pk, routine_id uuid fk, lead_id uuid fk→ob_leads,
  assigned_account_id text,                                           -- RF-06: conta fixa por lead
  provider_id text null, status text default 'active',               -- active|stopped|exhausted|no_profile|skipped
  reactions_done int default 0, last_reacted_on date null,
  next_poll_at timestamptz default now(), locked_at timestamptz null,
  error_reason text, unique(routine_id, lead_id))

ob_eng_actions(                                                       -- ledger (coração de status/dedup/rastreio)
  id uuid pk, routine_id uuid fk, target_id uuid fk, lead_id uuid,
  unipile_account_id text, post_id text, post_url text, post_summary text null,
  reaction_type text, status text,                                   -- reacted|undone|failed|screened_out
                                                                     -- 'undone' e undone_at: RESERVADOS, ninguém escreve no v1
  screen_safe bool null, screen_reason text null,
  reacted_at timestamptz, undone_at timestamptz null, error_reason text,
  unique(target_id, post_id))                                        -- idempotência: 1 reação por post/lead
```

### Endpoints da API

- Edge `POST /functions/v1/unipile-push` — `action:'react'` (ver interface acima).
- Edge `POST /functions/v1/ob-eng-scan-posts` — body `{routine_id, target_id, lead_id, account_id, linkedin_url}`; lista posts (`GET /users/{provider_id}/posts?account_id=…&limit=N`), filtra já-reagidos, tria (se `screen_enabled`) e grava candidatos.
- RPCs internas via `execute_sql`/`pg_net` (não expostas ao usuário; a skill as chama por baixo).

## Pontos de integração

- **Unipile** (LinkedIn): `X-API-KEY` + DSN **como Edge Secrets** (não no Vault — ver `CREDENCIAIS.md` §3); ações de escrita exigem `LI_PUSH_SECRET`. Reagir a post público **não exige conexão de 1º grau**. Reação: `POST /api/v1/posts/reaction`; listar posts: `GET /api/v1/users/{user_id}/posts` (paginação por `cursor`).
  - **Não existe remoção de reação nesta instância** *(verificado em 2026-09-09, tarefa 3.0, contra uma curtida real)*. O `DELETE /api/v1/posts/{post_id}/reactions` que a versão anterior desta spec prescrevia **não existe**: ele e mais dez variantes (id curto e `urn:`, `/posts/reaction`, prefixos `/api/v2/` e `/v2/`) respondem **`404 "Cannot DELETE …"`** — erro de **rota inexistente**, não de reação ausente. O host compartilhado `api.unipile.com/v2/{acct}/posts/{post}/reactions`, que **tem** a rota, responde **`401 Invalid API Key`** à chave da instância dedicada. E o `POST` de reação **não é *toggle***: sem `reaction_type` devolve `201 ReactionAdded` (a curtida continua) e com `none`/`""`/`null` devolve `400`. **Foi o que tirou o RF-11 do v1.**
  - **Vocabulário de reação:** a **v1 fala o valor nu** (`like`, `celebrate`, `support`, `love`, `insightful`, `funny`). O prefixo `linkedin_*` é da **v2**, onde o valor real é o typo `linkedin_insighful` (sem o "t") — **não "consertar"**. A tradução é feita na borda, pela edge.
  - **`post_id` é o `social_id`** (`urn:li:activity:…`), nunca o id curto: o LinkedIn expõe vários ids para o mesmo post e só esse é confiável em interação. Contrato direto para a **4.0** — gravar o id curto quebraria o `UNIQUE(target_id, post_id)`.
- **OpenRouter** (Gemini Flash) — triagem de conteúdo na `ob-eng-scan-posts` (chave já existente).
- **Tratamento de erro:** reusar `classifyLiError` (transiente×permanente + backoff) do `unipile-push`. Situações "sem post"/"perfil não encontrado"/"conta indisponível" são **no-op registrado** no ledger/status, sem interromper a rotina (RF-15).
- **Discord (observabilidade):** webhook via env `OB_ENGINE_ALERT_DISCORD_WEBHOOK` (fallback `DISCORD_WEBHOOK_URL`; por mercado via `li_market_config`), reusando a edge `ob-engine-alert` (gate `x-li-secret`). Emite saúde/erro + ciclo de vida da rotina (ver *Monitoramento*). **Fora do escopo:** notificação Discord *por reação* ("reagi a um post") — o PRD mantém isso só para respostas do outbound.

## Abordagem de testes

### Testes unitários
- **RPCs (SQL):** `ob_eng_load_targets` (round-robin de conta, dedup, supressão `block_company` + opt-out/respondeu), `ob_eng_tick` (respeito a janela, tetos por lead/dia e por conta, `next_poll_at`, encerramento por `ends_at`). Fixtures em schema de teste; sem mock de Postgres (roda no próprio banco/branch).
- **Executor (`unipile-push`):** mock **só do fetch Unipile**; validar mapeamento de `react` (inclusive a tradução `linkedin_like`→`like`), gravação no ledger, `UNIQUE(target_id, post_id)` como guarda de idempotência, classes de erro. Testar também que `unreact` **recusa sem chamar o provedor**.
- **Triagem (`ob-eng-scan-posts`):** mock do fetch de posts e do LLM; cenários safe/unsafe/sem-post/sem-texto.

### Testes de integração
- `ob_eng_tick` end-to-end em **dry-run** com conta Unipile de sandbox: rotina sintética → scan → triagem → reação simulada → ledger. Validar tetos e janela com relógio fixo. Dados de teste: 2 contas, ~5 leads (um sem posts, um de empresa bloqueada, um que já respondeu).
- **Alertas Discord:** simular conta caída e taxa de falha > limiar → `ob_engine_alerts()` **abre** e depois **recupera** (diff em `ob_alert_state`); disparar iniciar/parar/encerrar → embed de ciclo de vida (mock do webhook, sem postar de verdade).

### Testes E2E
- Fluxo conversacional pela skill `/engajamento` (criar→resumo→ativar→status→editar→parar) validando os textos pt-BR e as confirmações (RF-16). Incluir o caso "usuário pede para desfazer": a skill tem de **negar com clareza** e entregar a lista de posts curtidos, sem prometer reversão. Como a superfície é o plugin (terminal, não web), **Playwright não se aplica**; o E2E é o roteiro do plugin em dry-run + verificação do ledger. Reservar Playwright para um eventual painel web futuro.

## Sequenciamento do desenvolvimento

### Ordem de construção
1. **Migration `ob_eng_*`** + coluna `li_senders.daily_react_cap` + índices (`targets(routine_id,status,next_poll_at)`, `actions(routine_id,status)`) + view `ob_eng_health`. *(base de tudo)*
2. **Executor** `unipile-push` `react` — isolável e testável antes do motor.
3. **`ob-eng-scan-posts`** (evolui `li-screen-post`): listar+filtrar-já-reagidos+triar.
4. **RPCs** `ob_eng_load_targets` → `ob_eng_tick` → `ob_eng_stop`/`edit_*`/`status` (dependem de 1–3).
5. **pg_cron** `ob_eng_tick` **escalonado** (ex.: minutos 3,13,23… para não colidir com `li_tick`/`ob_tick` — evita multiplicar burst).
6. **Alertas Discord** — estender `ob_engine_alerts()` (condições `eng_*`) + modo de ciclo de vida na edge `ob-engine-alert`; validar canal com `{"test":true}`.
7. **Skill `/engajamento`** pt-BR (depende de 1–6 prontos).
8. **Testes** unit/integração/E2E e go-live.

### Dependências técnicas
- Supabase `nearsmart` com `pg_cron`, `pg_net`, `supabase_vault` (já instalados).
- Segredos no Vault: `UNIPILE_API_KEY`/`UNIPILE_DSN`, `LI_PUSH_SECRET` (copiar p/ Edge Secret), `OPENROUTER_API_KEY`.
- Contas Unipile ativas em `li_senders` (hoje só `market='us'`).

## Monitoramento e observabilidade

A stack real é **Supabase (views + alertas Discord), não Prometheus/Grafana**. Portanto:
- **Métricas (view `ob_eng_health`):** por rotina — % de leads com ≥1 reação, reações/dia, % de falha, uso do teto por conta, leads sem post, tempo restante. Alimenta o `ob_eng_status` (RF-14).
- **Logs/eventos:** log append-only próprio **`ob_eng_events`** (`event_type`: `li_post_reacted`, `li_post_screened`, `li_react_failed`; `li_reaction_undone` fica **reservado**) + `console.*` das edges. Níveis: `info`, `warn` (no-op esperado), `error`. **Não** é `ob_activities`: `enrollment_id`/`campaign_id` são NOT NULL lá e a rotina pode ser standalone (RF-02).
- **Discord — reúso total do pipeline `ob_engine_alert`** (cron jobid 38 `*/15`, edge `ob-engine-alert`, RPC `ob_engine_alert_reconcile()`, estado `ob_alert_state`/`ob_alert_log`, modelo **"caiu→voltou"** sem repetir por ciclo). Duas faixas:
  - **Saúde/erro (reconcile):** novas condições no detector `ob_engine_alerts()` — `eng_account_down:<conta>` (🔴, via `ob_sender_health`), `eng_error:<rotina>` (🔴, **taxa** de falha de reação > limiar em 2h — agregado, nunca por ação, p/ não lotar), `eng_stale:<rotina>` (🔴, rotina ativa na janela sem reação há >Xh). Abrem e recuperam como as demais.
  - **Ciclo de vida (one-shot):** **iniciar / pausar / parar / encerrar-por-duração** emitem um embed único (azul/info) no ato, pelas RPCs `ob_eng_*` via **modo de evento** da edge `ob-engine-alert`, com registro em `ob_alert_log` (auditoria). Não usa reconcile — não é condição aberta/fechada.
- **Escopo:** o Discord aqui é **observabilidade operacional**; a *notificação por reação* segue fora de escopo (PRD). Falhas individuais de reação **não** postam (só o agregado por limiar), preservando o anti-spam já adotado no motor.

## Considerações técnicas

### Principais decisões
- **Subsistema dedicado (não passo de cadência).** O laço recorrente + teto por lead + idempotência por post pedem um ledger próprio; forçar em `ob_steps` exigiria re-agendamentos artificiais. Reúso total dos primitivos evita duplicação.
- **Pacing separado de reações** (`daily_react_cap=80`, Q4) — cota do Unipile de reações é independente da de convites/mensagens; a leitura (listar posts) é limitada naturalmente por `next_poll_at` (≤1 poll/lead/dia).
- **Triagem configurável default ON** (Q2) — reúso do `li-screen-post`, com cache por `post_id` para conter custo/latência.
- **Escopo por lead** (Q3): backfill de 1 post recente no início + posts novos, teto 3/lead e 1/dia/lead. **Trava de ano vigente (2026-09-11):** "recente" é publicado a partir de 1º de janeiro do ano corrente, no fuso da conta — post de ano anterior ou sem data nunca é candidato. Um dono só, `ob_eng_post_min_posted_at(conta)`, chamado pela `ob-eng-scan-posts` (antes de listar) e pelo lote de reação do `ob_eng_tick` (cobre a virada do ano).
- **Discord = observabilidade, não engajamento.** Reúso do pipeline `ob_engine_alert` em duas faixas (saúde/erro em *reconcile*; ciclo de vida em *one-shot*), sem edge/cron novos. Isso respeita o PRD: a notificação *por reação* fica fora; ops/erro/estado da rotina entram, como já ocorre com as campanhas do motor.
- **Alternativa descartada:** novo tipo de step `linkedin_react_post` no `ob_tick` — encaixe ruim na semântica recorrente (justificativa acima).

### Riscos conhecidos
- **Sem webhook de post novo** → detecção por polling; latência aceitável (poll ≤1/lead/dia na janela).
- **Só posts autorados** do lead são listáveis (não o feed) — coerente com o PRD.
- **Só contas `market='us'` hoje** → rotina BR reage em horário US; avisar o usuário (Fase 0 da skill).
- **Teto 80/dia é próximo do limite de mercado** → monitorar saúde da conta; cron escalonado para não somar burst com convites.
- **Reação irreversível pela API (RF-11 fora do v1).** Sem rota de remoção, **toda reação executada é definitiva** até alguém desfazê-la à mão. Consequências que valem para todas as tarefas seguintes: a triagem da 4.0 vira a **única** barreira antes de um ato público e irreversível (nada de "curte e depois a gente tira"); os tetos conservadores deixam de ser só proteção da conta e passam a limitar dano; e a fidelidade do ledger fica ainda mais crítica — **gravar `post_id` atomicamente ao sucesso** é o que produz a lista de remoção manual.
- **LGPD:** guardar o mínimo (`post_id`, url, tipo, conta, timestamps; `post_summary` curto e opcional); não persistir texto do post; reter o ledger enquanto a rotina existir. **Atenção com o desfazer fora do escopo:** apagar o lead a pedido remove o dado do banco mas **não** remove a curtida do perfil da pessoa — a remoção manual tem de vir **antes** da exclusão, porque depois dela o `post_id` se perde.
- **Idempotência/concorrência:** `UNIQUE(target_id, post_id)` + `locked_at` por target no tick.

### Conformidade com rules
- **Não há pasta `.claude/rules`** neste ambiente (verificado em `C:\dev\Tasks\profile_engagement` e em `~/.claude`). Sem rules formais a mapear. As "regras" de fato vivem no `motor-outbound-base` (gotchas do motor) e são tratadas em *Conformidade com skills*.

### Conformidade com skills
- **`outbound-campaigns:motor-outbound-base`** — contrato do motor, `references/como-falar-com-usuario.md` (UX pt-BR, esconder a máquina), supressão/`bloqueio-empresas`. **Base obrigatória.**
- **`outbound-campaigns:criar-campanha-outbound` / `adicionar-leads-campanha` / `status-campanha-outbound`** — padrões de picker de campanha, CSV, load dry-run→real, report pt-BR (reaproveitados pela skill `/engajamento`).
- **`context7`** — consulta da API Unipile (usada nesta spec).
- **`supabase` / `supabase-postgres-best-practices`** — migrations, RLS, índices, funções.
- **`vitest` / `testing-boss`** — testes das edges (Deno/TS) e RPCs.

### Arquivos relevantes e dependentes
- `…/skills/motor-outbound-base/references/contrato-motor.md` — tipos `linkedin_react_post` (hoje skip) e caps `li_senders`.
- `…/skills/motor-outbound-base/references/sql-receitas.md` — padrões de load/janela/registro a espelhar.
- `…/v2/implementacoes/fase2/unipile-push.index.ts` — **modificar** (ação `react`, `classifyLiError`).
- `…/v2/implementacoes/mnt/user-data/outputs/outbound-machine/edge-functions/li-screen-post/index.ts` — **evoluir** para `ob-eng-scan-posts`.
- `…/v2/ARQUITETURA-v2-unipile-canal-linkedin.md` — decisões de orquestração (pg_cron/pg_net/Vault, ADR-003/005).
- `…/v2/implementacoes/fase2/ob_engine_alerts.sql` — **estender** (`ob_alert_state`/`ob_alert_log`, RPCs `ob_engine_alerts()`/`ob_engine_alert_reconcile()`) com as condições `eng_*`.
- `…/v2/implementacoes/fase2/ob-engine-alert.index.ts` — **modificar** (adicionar o modo de evento de ciclo de vida).
- `…/v2/implementacoes/fase2/ALERTAS-MOTOR-RUNBOOK.md` — padrão "caiu→voltou", canais e comandos de operação a seguir.
- `…/plugins/outbound-campaigns/skills/` — **nova** skill `/engajamento`; `commands/` — **novo** comando.
- Supabase `nearsmart`: `li_senders`, `li_market_config`, `block_company`, `ob_leads`, `ob_activities`, `messages_received`, `ob_sender_health`, `ob_engine_alerts`/`ob_alert_state`/`ob_alert_log` (reúso).
