# Smoke Tests — Luby Outbound Machine

Cada fase tem um roteiro de validação que deve ser executado antes de avançar.
Todos os testes usam `p_dry_run = true` até a última etapa de cada fase.

---

## Fase 0 — Go-live do LinkedIn Engine V2

```sql
-- 1. Confirmar secret no lugar certo
-- No Supabase Dashboard → Edge Functions → Secrets
-- Verificar que LI_PUSH_SECRET existe como Edge Secret (não só no Vault)

-- 2. Dry-run do tick V2 (não muta nada)
SELECT public.li_tick(true);
-- Esperado: JSON com { status: 'ok', ... } ou { status: 'off_hours' } fora do horário

-- 3. Verificar loader
SELECT public.li_load_campaign('<campaign_id>', ARRAY['<lead_uuid>']::UUID[], TRUE);
-- Esperado: { enrolled: 1, skipped: 0, dry_run: true }

-- 4. Go-live real (apenas quando tudo acima OK)
SELECT public.li_load_campaign('<campaign_id>', ARRAY['<lead_uuid>']::UUID[], FALSE);
SELECT cron.schedule('li_tick','*/10 * * * 1-5', $$ SELECT public.li_tick(false) $$);

-- 5. Verificar que o cron está ativo
SELECT jobname, schedule, active FROM cron.job WHERE jobname = 'li_tick';

-- 6. Monitor nas primeiras 2h:
SELECT status, COUNT(*) FROM public.li_outbox GROUP BY status;
SELECT * FROM public.li_admin_log ORDER BY created_at DESC LIMIT 20;
```

---

## Fase 1 — Email standalone

### 1.1 Schema e funções

```sql
-- Confirmar tabelas criadas
SELECT table_name FROM information_schema.tables
WHERE table_schema = 'public'
  AND table_name IN (
    'ob_email_templates','email_senders','email_outbox',
    'ob_campaigns','ob_sequences','ob_steps','ob_leads',
    'ob_enrollments','ob_activities','ob_suppression'
  )
ORDER BY table_name;
-- Esperado: 10 linhas

-- Confirmar funções criadas
SELECT routine_name FROM information_schema.routines
WHERE routine_schema = 'public'
  AND routine_name LIKE 'ob_%'
ORDER BY routine_name;
-- Esperado: ob_email_sender_available, ob_evaluate_condition, ob_increment_email_count,
--           ob_is_suppressed, ob_load_campaign, ob_next_sending_day, ob_next_step,
--           ob_skip_step, ob_stop_on_bounce, ob_stop_on_reply, ob_tick, ob_branch_step

-- Testar ob_next_sending_day (delay = 2 dias, seg-sex, 9h ET)
SELECT public.ob_next_sending_day(2, '{1,2,3,4,5}'::INTEGER[], 9, 'America/New_York');
-- Esperado: timestamp ~2 sending days no futuro, 9h ET
```

### 1.2 Criar campanha e leads de teste

```sql
-- Sender (usar domínio já verificado no Resend)
INSERT INTO public.email_senders(display_name, from_email, resend_domain, daily_limit)
VALUES ('Marine Pimenta', 'marine@nearsmarter.com', 'nearsmarter.com', 80)
RETURNING id;  -- anotar o UUID como <sender_id>

-- Template
-- (já existe 'em-offer-tpl-v1' do seed da migration 001)

-- Campanha
INSERT INTO public.ob_campaigns(name, status, timezone, invite_note_mode)
VALUES ('SMOKE TEST — Email', 'active', 'America/New_York', 'none')
RETURNING id;  -- anotar como <campaign_id>

INSERT INTO public.ob_sequences(campaign_id, name)
VALUES ('<campaign_id>', 'Test Sequence')
RETURNING id;  -- anotar como <seq_id>

-- Sequence: Email → Wait 1d → Email → End
INSERT INTO public.ob_steps(sequence_id, type, sort_order, content)
VALUES
  ('<seq_id>', 'email', 0, '{"template_id":"em-offer-tpl-v1"}'),
  ('<seq_id>', 'wait',  1, '{"days":1}'),
  ('<seq_id>', 'email', 2, '{"template_id":"em-offer-tpl-v1"}'),
  ('<seq_id>', 'end',   3, '{}');

INSERT INTO public.ob_campaign_senders(campaign_id, email_sender_id)
VALUES ('<campaign_id>', '<sender_id>');

-- 5 leads de teste (e-mails do próprio time Luby/nearsmarter)
INSERT INTO public.ob_leads(first_name, last_name, email, company, title, variables)
VALUES
  ('Test', 'Alpha',   '<email_teste_1>', 'Acme Corp',    'CTO',       '{"city":"New York"}'),
  ('Test', 'Bravo',   '<email_teste_2>', 'Beta Inc',     'VP Eng',    '{"city":"Austin"}'),
  ('Test', 'Charlie', '<email_teste_3>', 'Gamma LLC',    'Director',  '{"city":"Miami"}'),
  ('Test', 'Delta',   '<email_teste_4>', 'Delta Co',     'Head of Eng','{"city":"Chicago"}'),
  ('Test', 'Echo',    '<email_teste_5>', 'Echo Systems', 'CTO',       '{"city":"Seattle"}')
RETURNING id;  -- anotar os 5 UUIDs como <lead_ids>
```

### 1.3 Dry-run do loader e tick

```sql
-- Dry-run do loader
SELECT public.ob_load_campaign(
  '<campaign_id>',
  ARRAY['<lead_id_1>','<lead_id_2>','<lead_id_3>','<lead_id_4>','<lead_id_5>']::UUID[],
  TRUE
);
-- Esperado: { enrolled: 5, skipped: 0, dry_run: true }

-- Dry-run do tick (não envia nada)
SELECT public.ob_tick(TRUE, 50, TRUE);
-- Esperado: { processed: 0, dry_run: true } (nenhum enrollment ativo ainda)

-- Load real (cria enrollments)
SELECT public.ob_load_campaign(
  '<campaign_id>',
  ARRAY['<lead_id_1>','<lead_id_2>','<lead_id_3>','<lead_id_4>','<lead_id_5>']::UUID[],
  FALSE
);

-- Confirmar enrollments criados
SELECT id, status, next_step_id, next_run_at FROM public.ob_enrollments
WHERE campaign_id = '<campaign_id>';
-- Esperado: 5 linhas com status='active', next_run_at ~ NOW()
```

### 1.4 Executar tick real (com p_skip_window=true para testar fora do horário)

```sql
-- Tick real com janela ignorada
SELECT public.ob_tick(FALSE, 50, TRUE);
-- Esperado: { processed: 5, skipped: 0, errors: 0, dry_run: false }
-- O email-push é chamado via pg_net — verificar logs da Edge Function
```

### 1.5 Verificar envio

```sql
-- Status dos outboxes (deve mudar de 'queued' → 'sent' em ~30s)
SELECT ob_enrollment_id, status, resend_email_id, sent_at, error_message
FROM public.email_outbox
ORDER BY created_at DESC LIMIT 10;

-- Activities geradas
SELECT event_type, payload->>'subject', created_at
FROM public.ob_activities
WHERE campaign_id = '<campaign_id>'
ORDER BY created_at DESC LIMIT 20;
-- Esperado: email_sent para cada lead

-- Verificar no Resend Dashboard:
--   https://resend.com/emails → filtrar por tag enrollment_id
```

### 1.6 Testar stop-on-reply

```sql
-- Responder manualmente a um dos emails enviados
-- Aguardar até 5 minutos (próximo ciclo do email-reply-check)
-- Verificar:

SELECT status, replied_at FROM public.ob_enrollments WHERE id = '<enrollment_id>';
-- Esperado: status='replied', replied_at preenchido

SELECT event_type, payload FROM public.ob_activities
WHERE enrollment_id = '<enrollment_id>'
ORDER BY created_at DESC LIMIT 5;
-- Esperado: enrollment_stopped_reply com detection_method='imap'
```

### 1.7 Testar bounced

```sql
-- Adicionar um email inválido e verificar que o webhook trata
-- (testar via Resend Dashboard com um email de teste de bounce)
INSERT INTO public.ob_leads(first_name, email, company)
VALUES ('Bounce', 'bounce@test-resend.dev', 'Test');
-- Recarregar na campanha e disparar — o resend-webhook deve marcar hard_bounce
```

### 1.8 Deactivate (cleanup após smoke test)

```sql
UPDATE public.ob_campaigns SET status='paused' WHERE id='<campaign_id>';
-- Ou deletar os leads de teste
DELETE FROM public.ob_enrollments WHERE campaign_id='<campaign_id>';
DELETE FROM public.ob_leads WHERE email LIKE '%teste%';
```

---

## Fase 2 — Integração LinkedIn V3

### 2.1 Schema change em li_outbox

```sql
ALTER TABLE public.li_outbox
  ADD COLUMN IF NOT EXISTS ob_enrollment_id UUID;

CREATE INDEX IF NOT EXISTS idx_li_outbox_enrollment
  ON public.li_outbox(ob_enrollment_id)
  WHERE ob_enrollment_id IS NOT NULL;

-- Confirmar que li_tick ainda funciona (não deve processar linhas V3)
SELECT public.li_tick(TRUE);  -- dry-run
-- Esperado: deve processar apenas linhas onde ob_enrollment_id IS NULL
```

### 2.2 Campanha multicanal de teste

> 🕰️ **Histórico, e hoje incompleto.** Este smoke é do desenho original: o `linkedin_visit` dele **não
> executava** (o motor pulava o tipo em silêncio). Desde 17/09 o passo existe de verdade, mas **só em campanha
> com `ob_campaigns.li_engagement_steps = true`** — e a chave só liga com a campanha `paused` e **sem nenhuma
> matrícula**, o que muda a ordem deste roteiro. Para montar uma campanha com visitar/curtir/comentar, siga
> `plugins/outbound-campaigns/skills/motor-outbound-base/references/sql-receitas.md §3b`; rodado como está
> abaixo, o `linkedin_visit` continua sendo pulado (`linkedin_step_deferred`) — o que é o esperado, não um bug.

```sql
-- Sequência: Email D1 → Wait 2d → LI Visit → Wait 1d → LI Invite → End
INSERT INTO public.ob_steps(sequence_id, type, sort_order, content)
VALUES
  ('<seq_id>', 'email',          0, '{"template_id":"em-offer-tpl-v1"}'),
  ('<seq_id>', 'wait',           1, '{"days":2}'),
  ('<seq_id>', 'linkedin_visit', 2, '{}'),
  ('<seq_id>', 'wait',           3, '{"days":1}'),
  ('<seq_id>', 'linkedin_invite',4, '{"prompt_id":"li-offer-ai-v1"}'),
  ('<seq_id>', 'end',            5, '{}');
```

### 2.3 Testar li_screen_post

```sql
-- Chamar manualmente a Edge Function li-screen-post com um LinkedIn URL real
-- Via Supabase Dashboard → Edge Functions → Test:
-- {
--   "enrollment_id": "<enrollment_id>",
--   "step_id":       "<react_step_id>",
--   "lead_id":       "<lead_id>",
--   "account_id":    "<unipile_account_id>",
--   "linkedin_url":  "https://www.linkedin.com/in/algum-perfil"
-- }

-- Verificar resultado em ob_activities:
SELECT event_type, payload FROM public.ob_activities
WHERE event_type = 'li_post_screened'
ORDER BY created_at DESC LIMIT 5;
-- Esperado: { safe: true|false, screen_reason, post_summary, post_text }
```

### 2.4 Testar ob_accept_fallback_poll

```sql
-- Inserir uma linha fictícia de teste em li_outbox presa há 9h
INSERT INTO public.li_outbox(
  status, connection_sent_at, ob_enrollment_id,
  unipile_account_id, provider_id, email
)
VALUES(
  'li_invite_sent',
  NOW() - INTERVAL '9 hours',
  '<enrollment_id>',
  '<account_id>',
  '<provider_id>',
  '<email>'
);

-- Executar poll
SELECT public.ob_accept_fallback_poll();
-- Esperado: { checked: 1 }
-- Verificar logs do unipile-push para o case 'check_relation'
```

---

## Checklist de go-live por fase

### Fase 0 ✅
- [ ] LI_PUSH_SECRET copiado Vault → Edge Secret
- [ ] Carol + time onboardados
- [ ] li_load_campaign executado em produção
- [ ] li_tick agendado no pg_cron

### Fase 1 ✅
- [ ] Migrations 001–005 executadas em produção
- [ ] app.email_push_url e app.service_role_key configurados
- [ ] RESEND_API_KEY e RESEND_WEBHOOK_SECRET adicionados aos Edge Secrets
- [ ] IMAP_REPLY_HOST, IMAP_REPLY_USER, IMAP_REPLY_PASS adicionados
- [ ] URL do resend-webhook registrada no Resend Dashboard
- [ ] Smoke test 1.1 → 1.7 executados com emails internos
- [ ] ob_tick e email_reply_check agendados no pg_cron

### Fase 2 ✅
- [ ] ALTER TABLE li_outbox (ob_enrollment_id)
- [ ] Patch do unipile-push v5 aplicado
- [ ] li-screen-post deployada
- [ ] app.li_screen_post_url configurado
- [ ] ob_accept_fallback_poll agendado (2x/dia)
- [ ] li_cancel_stale_invites agendado (semanal)
- [ ] Smoke test 2.1 → 2.4 executados

---

## Fase Motor — Vazão justa do tick e cold-start (`prd-fila-justa-tick`)

> Origem: `motor/tasks/prd-fila-justa-tick/{prd,techspec,tasks}.md`.
> **Tudo aqui é 100% read-only** (Tarefa 1.0 — instrumentação e baseline). É a **prova standing**:
> os mesmos roteiros rodam **idênticos antes e depois** das Etapas 1 (Tarefa 2.0) e 2 (Tarefa 3.0).
> Projeto: `pbvjsixlqnuzcnqahbxu`. **Baseline capturado: 2026-09-14 ~16:22 UTC (~12h ET, EDT/UTC-4), seg-feira, dentro da janela.**

### ⚠️ Como ler a prova depois da correção (não se confunda)
A correção **não apaga** as matrículas vencidas de campanhas pausadas — elas continuam no pool.
O que muda é que o **tick deixa de SELECIONÁ-las**. Portanto, pós-Etapa-1:
- **R1 (composição do pool)** continua mostrando ~14 mil não-enviáveis — **isso é esperado** (o desperdício ainda *existe* no pool, o tick é que não o *consome* mais).
- **R2 (dry-run do tick)** é onde a vitória aparece: `selected_not_sendable`→**0**, `processed` cai para o volume **enviável**, e `would_send`/`advanced`/`waiting` ficam estáveis.
- **R3 (ritmo por conta)** tem de ficar **idêntico** (é a trava de não-regressão).

### R1 — Composição da fila vencida por bucket enviável × não-enviável, por canal (mede os ~89%)
```sql
WITH due AS (
  SELECT e.id,
         CASE WHEN st.type='email' THEN 'email'
              WHEN st.type LIKE 'linkedin%' THEN 'linkedin'
              WHEN st.type IN ('wait','condition','end') THEN 'control'
              WHEN st.id IS NULL THEN 'null_step' ELSE 'other' END AS channel_bucket,
         (c.status NOT IN ('paused','archived','completed')) AS sendable
  FROM ob_enrollments e
  JOIN ob_campaigns c ON c.id = e.campaign_id
  LEFT JOIN ob_steps st ON st.id = e.next_step_id
  WHERE e.status IN ('active','waiting') AND e.next_run_at <= now()
)
SELECT COALESCE(channel_bucket,'TOTAL') AS channel_bucket,
       count(*) FILTER (WHERE sendable)     AS sendable,
       count(*) FILTER (WHERE NOT sendable) AS not_sendable,
       count(*)                             AS total,
       round(100.0*count(*) FILTER (WHERE NOT sendable)/NULLIF(count(*),0),1) AS pct_not_sendable
FROM due GROUP BY ROLLUP(channel_bucket) ORDER BY (channel_bucket IS NULL), channel_bucket;
```
**Baseline capturado:**

| canal | enviável | não-enviável | total | % não-enviável |
|---|---:|---:|---:|---:|
| control | 180 | 0 | 180 | 0.0 |
| email | 736 | 8.746 | 9.482 | **92.2** |
| linkedin | 613 | 5.486 | 6.099 | **89.9** |
| **TOTAL** | **1.529** | **14.232** | **15.761** | **90.3** |

Reproduz a techspec (~14.232/15.981 ≈ 89% não-enviável). Detalhe por status da campanha (mesma janela):
`paused` = 14.006 (8 campanhas) · `archived` = 226 (1) · `active` = 1.529 (6). Não-enviável = 14.006+226 = **14.232**.

### R2 — Comparador de paridade dry-run (espelha os crons: e-mail batch 200, LinkedIn batch 100)
`ob_tick(true,…)` é comprovadamente read-only (todo `net.http_post`/`UPDATE`/`INSERT` está sob `IF NOT p_dry_run`; `ob_email_reserve`/`ob_li_reserve_action` são inalcançáveis em dry-run). Roda em paralelo aos crons vivos com segurança (`FOR UPDATE … SKIP LOCKED`).
```sql
-- troque ARRAY['email'],200  por  ARRAY['linkedin'],100 para o outro canal
WITH r AS (SELECT public.ob_tick(true, 200, false, ARRAY['email']) AS j)
SELECT now() AS captured_at,
       (j->>'processed')::int AS processed, (j->>'would_send')::int AS would_send,
       (j->>'advanced')::int AS advanced, (j->>'waiting')::int AS waiting,
       (j->>'completed')::int AS completed, (j->>'skipped')::int AS skipped,
       (j->>'skipped_cap')::int AS skipped_cap, (j->>'deferred_interval')::int AS deferred_interval,
       (j->>'paused_sender')::int AS paused_sender, (j->>'no_secret')::int AS no_secret,
       (j->>'out_of_window')::int AS out_of_window, (j->>'errors')::int AS errors,
       -- pré-Etapa-2 NÃO existe 'selected_not_sendable' no JSON; este derivado é o stand-in (correto p/ qualquer modo; em dry-run 'dispatched'≡0):
       -- processed − Σ(demais contadores) = linhas que caíram no guard "campanha não-enviável".
       (j->>'processed')::int - ((j->>'would_send')::int+(j->>'dispatched')::int+(j->>'advanced')::int+(j->>'waiting')::int
         +(j->>'completed')::int+(j->>'skipped')::int+(j->>'skipped_cap')::int+(j->>'deferred_interval')::int
         +(j->>'paused_sender')::int+(j->>'no_secret')::int+(j->>'out_of_window')::int+(j->>'errors')::int)
         AS derived_not_sendable,
       j AS raw_json
FROM r;
```
**Baseline capturado (2026-09-14 16:22 UTC):**

| canal | batch | processed | would_send | advanced | waiting | skipped_cap | **derived_not_sendable** |
|---|---:|---:|---:|---:|---:|---:|---:|
| email | 200 | 200 | 52 | 0 | 13 | 0 | **134** (67%) |
| linkedin | 100 | 100 | 11 | 2 | 9 | 20 | **58** (58%) |

> Nota: o desperdício **por batch** (67%/58%) é menor que o do **pool** (92%/90%) porque a ordenação
> `ROW_NUMBER() PARTITION BY campaign_id` puxa 1-por-campanha primeiro (round-robin), elevando a fração
> enviável das primeiras rodadas. Ainda assim, 2/3 do batch de e-mail é queimado.
>
> **Meta pós-correção:** `derived_not_sendable`/`selected_not_sendable` → **0**; `processed` cai para o
> volume enviável; `would_send`/`advanced`/`waiting` estáveis.
>
> **Congelar o snapshot (paridade byte-a-byte):** o pool vivo drifta (crons `ob_tick_email */2`,
> `ob_tick_linkedin :05..:55` mutam `next_run_at`). Para paridade exata antes/depois de aplicar o patch,
> ensaiar numa **branch Supabase** (reforço opcional da techspec) ou capturar o par antes/depois em segundos.

### R3 — Baseline de ritmo por conta (trava de não-regressão)
```sql
-- Snapshot de saldos/caps
SELECT channel, sender, account, active, daily_cap, used_today, left_today,
       weekly_cap, weekly_left, token_balance, assigned_live, flag
FROM ob_sender_health ORDER BY channel, sender;

-- Convites/hora por conta (verdade de envio = li_outbox.connection_sent_at), 7 dias
WITH inv AS (
  SELECT unipile_account_id AS acct, date_trunc('hour', connection_sent_at) AS hr, count(*) AS c
  FROM li_outbox WHERE connection_sent_at >= now() - interval '7 days' GROUP BY 1,2
)
SELECT s.display_name, inv.acct, sum(c) AS invites_7d,
       round(sum(c)::numeric/7,2) AS per_day_avg, max(c) AS peak_invites_in_one_hour
FROM inv JOIN li_senders s ON s.unipile_account_id=inv.acct GROUP BY 1,2 ORDER BY invites_7d DESC;
```
**Baseline capturado (LinkedIn, verdade = `connection_sent_at`, 7d):**

| conta | invites_7d | média/dia | **pico convites/hora** |
|---|---:|---:|---:|
| Daniel Schnaider | 80 | 11.43 | **16** |
| Alon Lubieniecki | 69 | 9.86 | **16** |
| Rodrigo Gardin | 20 | 2.86 | 14 |
| Tiago Lopes | 16 | 2.29 | 12 |

**Regra de não-regressão (inegociável):** pós-correção, por conta, `peak_invites_in_one_hour` e `per_day_avg`
**≤ baseline**, e `daily_cap`/`weekly_cap` **idênticos**. ⚠️ Prefira o `peak_invites_in_one_hour` (robusto): a query de convites/7d usa janela **deslizante** `now() − 7 days`; para o antes/depois, fixe timestamps absolutos (ambos os lados cobrindo os mesmos dias) ou compare só o pico horário — numa reexecução ~11 min depois, Tiago foi 16→18. Contexto do snapshot: 13 contas LinkedIn (9 ativas);
`Alon` e `Rodrigo` em `cap_reached` (left_today=0). ⚠️ Observação (fora do escopo desta tarefa): `Daniel Schnaider`
LinkedIn está `inactive_with_queue` com ~1.335 matrículas atribuídas — fila órfã a tratar por outro fluxo.

### R4 — Minutos até o 1º envio por campanha
```sql
SELECT c.status, c.name, fa.first_dispatch_at,
       round(extract(epoch from (fa.first_dispatch_at - en.first_launched_at))/60,1) AS min_launch_to_send,
       round(extract(epoch from (en.first_launched_at - en.first_enrolled_at))/60,1)  AS launch_minus_enroll_min
FROM ob_campaigns c
JOIN LATERAL (SELECT min(created_at) AS first_dispatch_at FROM ob_activities a
              WHERE a.campaign_id=c.id AND a.event_type IN ('li_invite_sent','li_message_sent','email_sent')) fa ON true
JOIN LATERAL (SELECT min(launched_at) AS first_launched_at, min(enrolled_at) AS first_enrolled_at
              FROM ob_enrollments e WHERE e.campaign_id=c.id) en ON true
WHERE fa.first_dispatch_at IS NOT NULL
ORDER BY (c.status='active') DESC, fa.first_dispatch_at DESC;
```
**⚠️ Caveat honesto (achado do baseline):** não existe timestamp de **ativação** da campanha —
`launched_at == enrolled_at == momento do load` para **todas** as 31 campanhas (`launch_minus_enroll_min = 0.0`
em todas). Logo esta métrica mistura "tempo pausada antes de ativar" com "latência de cold-start" (ex.: "CTOs em
Transição" = 72.386 min = ~50 dias é load→envio, não cold-start). **O SLA de cold-start (≤15 min) só é medível
de forma limpa pela Tarefa 5.0** (experimento controlado `paused→active` com instante de ativação conhecido).

**Diagnóstico suplementar do Defeito 2 (não depende de "ativação")** — latência lookup→convite no LinkedIn
(`connection_sent_at − li_outbox.created_at`), por campanha, 30d:
```sql
SELECT c.name, c.status, count(*) AS invites_measured,
       round(percentile_cont(0.5) within group (order by extract(epoch from (lo.connection_sent_at-lo.created_at))/60.0)::numeric,1) AS median_min,
       round(percentile_cont(0.9) within group (order by extract(epoch from (lo.connection_sent_at-lo.created_at))/60.0)::numeric,1) AS p90_min
FROM li_outbox lo JOIN ob_enrollments e ON e.id=lo.ob_enrollment_id JOIN ob_campaigns c ON c.id=e.campaign_id
WHERE lo.connection_sent_at >= now() - interval '30 days' AND lo.created_at IS NOT NULL
GROUP BY c.name, c.status ORDER BY (c.status='active') DESC, invites_measured DESC;
```
Baseline (campanhas ativas): mediana de **40 a 4.210 min** entre o 1º lookup e o convite; até as duas campanhas
recém-ativadas ("Networking BR … Set/26") ficam em **~120–125 min** — muito acima dos 15 min-alvo. (O gap inclui
throttle/cap/janela além do Defeito 2, então é um **teto**, não a latência pura.)

### Testes da Tarefa 1.0 (todos **PASS** — read-only, fixtures sintéticos in-SELECT)
```sql
-- UNITÁRIO A — classificação canal × enviável (buckets conhecidos)
WITH fixture(enr_id, campaign_status, step_type, next_step_null) AS (
  VALUES (1,'active','email',false),(2,'draft','email',false),
         (3,'paused','email',false),(4,'archived','email',false),(5,'completed','email',false),
         (6,'active','linkedin_invite',false),(7,'paused','linkedin_message',false),
         (8,'active','wait',false),(9,'paused','end',false),(10,'active',NULL,true)),
classified AS (
  SELECT CASE WHEN step_type='email' THEN 'email' WHEN step_type LIKE 'linkedin%' THEN 'linkedin'
              WHEN step_type IN ('wait','condition','end') THEN 'control'
              WHEN next_step_null THEN 'null_step' ELSE 'other' END AS channel_bucket,
         (campaign_status NOT IN ('paused','archived','completed')) AS sendable FROM fixture),
agg AS (SELECT channel_bucket, count(*) FILTER (WHERE sendable) s, count(*) FILTER (WHERE NOT sendable) ns
        FROM classified GROUP BY channel_bucket),
expected(channel_bucket,s,ns) AS (VALUES ('email',2,3),('linkedin',1,1),('control',1,1),('null_step',1,0))
SELECT e.channel_bucket, (a.s=e.s AND a.ns=e.ns) AS ok FROM expected e JOIN agg a USING(channel_bucket);
-- Resultado: control✓ email✓ linkedin✓ null_step✓

-- UNITÁRIO B — aritmética "minutos até 1º envio"
WITH fx(nm,d,l) AS (VALUES ('15min',timestamptz '2026-01-01 10:15+00',timestamptz '2026-01-01 10:00+00'),
                           ('2h',timestamptz '2026-01-01 12:00+00',timestamptz '2026-01-01 10:00+00'),
                           ('same',timestamptz '2026-01-01 10:00+00',timestamptz '2026-01-01 10:00+00')),
     exp(nm,e) AS (VALUES ('15min',15.0),('2h',120.0),('same',0.0))
SELECT fx.nm, round(extract(epoch from (d-l))/60,1)=exp.e AS ok FROM fx JOIN exp USING(nm);
-- Resultado: 15min✓ 2h✓ same✓

-- INTEGRAÇÃO — consistência cruzada no snapshot vivo (composição × status × ob_campaign_health × ob_sender_health)
-- chk_not_sendable_matches=true (14232=14232) · chk_sendable_eq_health_activedue=true · chk_cap_flag_consistent=true
```
**Reprodutibilidade:** dentro de um mesmo snapshot MVCC (uma frase SQL) os números são internamente
consistentes; ao longo do tempo o pool vivo drifta (ex.: `sendable_due` 1.529→2.067 em ~11 min). Para
paridade exata, congelar via branch Supabase. **E2E:** não se aplica (sem frontend; validação comportamental na Tarefa 5.0).

### Etapa 1 (Tarefa 2.0) — APLICADA 2026-09-14 (`ob_tick_fila_justa_enviaveis`)
Filtro de campanha enviável na subquery da fila + contador nativo `selected_not_sendable` no JSON.
Publicado por **patch cirúrgico âncora-aborta** (espelho: `motor/ob_tick_fila_justa_enviaveis.sql`).
Assinatura do `ob_tick` inalterada; a `ROW_NUMBER()/ORDER BY next_run_at` do fair-queuing ficou intacta (alvo da Etapa 2).

**Comparador dry-run ANTES × DEPOIS** (ANTES ~16:56:51 UTC · DEPOIS ~17:00:06 UTC — mesmo batch, ~3 min de intervalo, o par antes/depois mais limpo possível ao vivo). ⚠️ **Snapshot volátil:** `would_send`/`advanced` driftam com o pool (numa remedição minutos depois deram email 91/30 — drift, não regressão; ver R3/reprodutibilidade). A prova **estável** é `selected_not_sendable`→0 + a reversão byte-a-byte.

| canal | batch | processed | would_send | advanced | waiting | skipped_cap | **selected_not_sendable** |
|---|---:|---:|---:|---:|---:|---:|---:|
| email — ANTES | 200 | 200 | 45 | 16 | 3 | 0 | (n/d: derivado **134**) |
| email — DEPOIS | 200 | 200 | **113** | **45** | **21** | 0 | **0** |
| linkedin — ANTES | 100 | 100 | 2 | 0 | 11 | 24 | (n/d: derivado **60**) |
| linkedin — DEPOIS | 100 | 100 | **4** | **7** | **22** | **57** | **0** |

- **`selected_not_sendable` → 0** nos dois canais: prova standing de 0% de desperdício (o contador nativo **substitui** o `derived_not_sendable` do R2, que só valia em dry-run).
- **`processed` fica em 200/100** porque o enviável vencido (581 email / 1.067 li) **excede** o batch — o lote apenas deixa de ser diluído por não-enviáveis; o trabalho útil sobe (would_send 45→113, advanced 16→45). Quando o enviável for < batch, `processed` cai para o volume enviável.
- **li `skipped_cap` 24→57** é comportamento **correto**, não regressão: são matrículas enviáveis batendo no gate de cap das contas em `cap_reached` (Tiago/Alon/Rodrigo) — o pacing/cap segue intacto.

**Prova "nada mais mudou" (byte-a-byte):** revertendo os 4 retoques no corpo VIVO, ele volta a **45.839 bytes**
(o original), sem nenhum vestígio das adições (`counter_gone_after_reverse=true`, `join_gone_after_reverse=true`);
`v_selected_not_sendable` aparece **4×** — 1 na declaração, 2 na **única** linha de incremento (`x := x + 1`, os dois
lados da mesma atribuição) e 1 como valor no json. Logo o caminho de processamento de toda matrícula **enviável** é
idêntico ⇒ **ritmo por conta preservado por construção** (R3 inalterado).

```sql
-- verificação rápida pós-Etapa-1 (read-only)
SELECT (public.ob_tick(true,200,false,ARRAY['email'])    ->> 'selected_not_sendable')::int AS email_snn,   -- 0
       (public.ob_tick(true,100,false,ARRAY['linkedin']) ->> 'selected_not_sendable')::int AS li_snn;       -- 0
```
> **R1/R3 inalterados de propósito:** o pool ainda mostra ~14.232 não-enviáveis (o tick só parou de SELECIONÁ-los)
> e o ritmo por conta (`ob_sender_health`) é o mesmo — as duas coisas que a Etapa 1 promete não mexer.

### Etapa 2 (Tarefa 3.0) — APLICADA 2026-09-14 (`ob_tick_cold_start_prioridade_envio`)
Prioridade **pronto-para-enviar** na subquery da fila: a chave do `ROW_NUMBER()` vira `ORDER BY <prio>, next_run_at`
(prio=0 = pode tentar **envio** agora; prio=1 = ainda depende de **preparo** — lookup do grau no LinkedIn / copy do
e-mail IA). Publicado por **patch cirúrgico âncora-aborta** (espelho: `motor/ob_tick_cold_start_prioridade_envio.sql`).
Assinatura do `ob_tick` inalterada; a ordenação externa `ORDER BY q.rn, q.next_run_at` (round-robin **entre**
campanhas) e o `FOR UPDATE OF e SKIP LOCKED` ficaram intactos; o FIFO **dentro de cada fase** é o desempate final.

**Semântica de `prio`** (verificada no corpo vivo do `ob_tick`):
- LinkedIn (`st.type LIKE 'linkedin%'`): prio=1 se `lo.id IS NULL OR lo.network_distance IS NULL` (falta lookup); senão 0.
- E-mail IA (`st.type='email' AND st.content ? 'prompt_id'`): prio=1 se `eo.id IS NULL OR eo.status='awaiting_copy'`
  (copy não gerada); senão 0. Confirmado: o modo AI do tick **insere** em `email_outbox` com `status='awaiting_copy'`.
- E-mail template / `wait` / `condition` / `end` / demais: prio=0 (fase única ou passo barato).

**Proxies e blindagem de idempotência:** `LEFT JOIN li_outbox lo` (por `ob_enrollment_id`, **unique** →
1:1, sem fan-out) e — **desvio consciente da techspec** — `email_outbox` por **`LEFT JOIN LATERAL (… ORDER BY
created_at DESC LIMIT 1)`** em vez de `LEFT JOIN` direto: o índice `idx_email_outbox_enrollment (ob_enrollment_id,
ob_step_id)` **não é unique**, então um join direto poderia emitir 2+ linhas por matrícula e o `JOIN q ON q.id=e.id`
externo processaria a matrícula **2×** no mesmo tick → **envio duplicado** (viola a Feature 5). O `LATERAL`+`LIMIT 1`
colapsa para ≤1 linha e mantém o predicado exato — idempotência por construção. **Natureza da defesa: prospectiva**
(medição 2026-09-14: **0 duplicatas hoje** — 33.263 pares `(ob_enrollment_id, ob_step_id)`, `max=1` — e **nenhuma
constraint unique** sobre esse par no schema; só `message_id_header`/`resend_email_id` são unique). Não corrige bug
ativo; blinda contra fan-out futuro. `ORDER BY created_at DESC` casa com o lifecycle real (`INSERT … 'awaiting_copy'`
→ `ELSIF v_outbox.status='awaiting_copy'`).

**Provas (read-only, 2026-09-14 ~17:36–17:44 UTC):** ⚠️ os números de **contagem** e de **`would_send`/`processed`**
abaixo são **snapshot volátil** (o pool vivo drifta minuto a minuto — ex.: fan-out remedido deu `913=913`). As
invariantes **estáveis de aceite** são: `linhas = matrículas distintas` (sem fan-out), **0 campanhas violando** a
precedência pronto→preparo, `selected_not_sendable=0`/`dispatched=0`, e a **reversão byte-a-byte a 46.323**.
| Prova | Resultado |
|---|---|
| Fan-out (espelho standalone da nova subquery) | **909 linhas = 909 matrículas distintas** → `no_fanout=true`; prio0=404, prio1=505 |
| Propriedade cold-start (rn com a nova chave, ao vivo) | **0 campanhas violando** (3 com as duas fases; em todas, TODA pronta antes de TODA preparo) |
| **Unitário sintético** (fixtures determinísticos) | `b_ready_beats_prep`✓ `b_all_prep_after_ready`✓ `d_single_phase_identical`✓ `c_fifo_within_phase`✓ `c_ready_block_before_prep`✓ |
| **Integração** (mesmo snapshot MVCC): same-phase = ordem idêntica | `divergences_single_phase=0` (2 single-phase, 3 multi-phase, 1001 ranqueadas) |
| **Prova byte-a-byte** (nada mais mudou) | reverter os 2 retoques → **46.323 bytes** (o corpo pós-Etapa-1), 0 vestígio; `deflen` 46.323→**47.699** (+1.376) |
| Dry-run DEPOIS (`selected_not_sendable`/`dispatched`) | email b200 `56/41` · li b100 `100/4 skip_cap=52` · all b300 `300/107` — **`selected_not_sendable=0`, `dispatched=0`** nos três |
| `EXPLAIN` (plano) | `idx_ob_enrollments_ready` dirige; `li_outbox` Hash Join 1-passada (~1019); `email_outbox` LATERAL usa `idx_email_outbox_enrollment` (~2.51/linha). **Sem índice novo** |

```sql
-- verificação rápida pós-Etapa-2 (read-only)
SELECT (pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure)
          LIKE '%LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id%') AS tem_prio_cold_start,   -- true
       (public.ob_tick(true,300,false) ->> 'selected_not_sendable')::int         AS snn,                    -- 0 (Etapa 1 intacta)
       (public.ob_tick(true,300,false) ->> 'dispatched')::int                    AS disp;                   -- 0 (dry-run read-only)
```
> **Não-regressão de ritmo = teorema, não medição:** como reverter os 2 retoques devolve o corpo **ao byte** aos
> 46.323, o caminho de processamento de **toda** matrícula enviável é bit-a-bit idêntico ⇒ os token-buckets de
> pacing (`ob_li_reserve_action`, `ob_email_reserve`) consomem tokens na **mesma taxa**. A Etapa 2 só muda a
> **ordem** em que as matrículas alcançam o lote, nunca **quantas** enviam. **SLA de cold-start (≤15 min):**
> validação comportamental `paused→active` consolidada na Tarefa 5.0.

### Tarefa 5.0 — Validação comportamental consolidada + prova de 0% de desperdício (2026-09-14 ~21:00 UTC)
> **100% read-only.** Reusa integralmente o harness da Tarefa 1.0 (R1–R4) e cita a suíte sintética da 4.0
> (`ob_engine_alerts_campanha_parada.test.sql`, 14/14, transação que aborta) — **sem reexecutar** os unitários
> das Tarefas 2–4. Ambiente: cron jobid 38 (`ob_engine_alert`, `*/15`) com `last_run` **21:00 succeeded**.

**5.5 — Os 3 snapshots `motor/*.sql` batem com as funções vivas** (migrations `ob_tick_fila_justa_enviaveis`,
`ob_tick_cold_start_prioridade_envio`, `ob_engine_alerts_campaign_starved_v1` + `..._v2_caps_ok` todas aplicadas):

| função viva | verificação | resultado |
|---|---|---|
| `ob_tick` | `deflen` | **47.699** (== valor documentado pós-Etapa-2, byte-idêntico ao deploy revisado) |
| `ob_tick` | 4 retoques Etapa 1 (filtro enviável, decl+incremento contador, contador no JSON) | **presentes** |
| `ob_tick` | 2 retoques Etapa 2 (proxy `li_outbox`, `LEFT JOIN LATERAL` e-mail, prio LinkedIn, prio e-mail IA) | **presentes** |
| `ob_tick` | padrão antigo `ROW_NUMBER … ORDER BY en.next_run_at` | **ausente**; `ORDER BY q.rn` + `FOR UPDATE OF e SKIP LOCKED` **intactos** |
| `ob_engine_alerts` | ramos (`union all`) | **13 `union all` = 14 ramos**; `deflen` 15.757 |
| `ob_engine_alerts` | condição 14 | `campaign_starved:` **presente**, com `shl.flag='ok'` (hardening v2), janela por campanha (`ob_in_window`), âncoras de 3h (`last_dispatch_at` + `next_run_soonest`) |

> **Natureza dos snapshots (honestidade do "batem"):** os dois de `ob_tick`
> (`ob_tick_fila_justa_enviaveis.sql`, `ob_tick_cold_start_prioridade_envio.sql`) são **patches
> âncora-aborta** (migrations DO-block), não corpos inteiros — então "snapshot == vivo" se valida pelas
> **pós-condições no corpo vivo** (deflen + predicados presentes/ausentes acima). Só
> `ob_engine_alerts_campanha_parada.sql` é a **definição de corpo inteiro** (byte-a-byte o `prosrc`, por seu
> cabeçalho) — validada pela contagem de ramos + predicados.

**5.3 — Prova de 0% de desperdício (dry-run espelhando os crons; drift do pool é esperado, a invariante é `selected_not_sendable`):**

| canal | batch | processed | would_send | skipped_cap | dispatched | **selected_not_sendable** |
|---|---:|---:|---:|---:|---:|---:|
| email | 200 | 2 | 0 | 0 | 0 | **0** |
| linkedin | 100 | 100 | 22 | 69 | 0 | **0** |
| all | 300 | 193 | 108 | 74 | 0 | **0** |

`selected_not_sendable=0` e `dispatched=0` nos três ⇒ **0% da capacidade do lote é gasta em campanha não-enviável**
(prova standing), sem envio em dry-run.

**5.3 — Ritmo por conta idêntico antes×depois (R3, verdade = `connection_sent_at`, 7d):**

| conta | invites_7d | pico/hora AGORA | pico/hora baseline (1.0) | regra `pico ≤ baseline` |
|---|---:|---:|---:|:--:|
| Daniel Schnaider | 80 | 16 | 16 | ✅ |
| Alon Lubieniecki | 69 | 16 | 16 | ✅ |
| Rodrigo Gardin | 20 | 14 | 14 | ✅ |
| Tiago Lopes | 20 | 12 | 12 | ✅ (total 16→20 = operação normal; **pico/hora inalterado**, como o baseline previu) |

Caps `ob_sender_health` intactos e **pacing ativo** (Alon/Rodrigo/Tiago em `cap_reached`; `skipped_cap` no dry-run).
Não-regressão de ritmo = **teorema** (corpo byte-idêntico fora dos 6 retoques ⇒ token-buckets consomem na mesma taxa),
**confirmado empiricamente** pelo pico/hora ≤ baseline em todas as contas.

**5.4 — Idempotência (sem envio duplicado) e gates de conformidade intactos:**

| verificação | resultado |
|---|---|
| `email_outbox`: pares `(enrollment, step)` com >1 linha | **0** (blindagem `LATERAL+LIMIT 1` da Etapa 2 presente) |
| `li_outbox`: enrollment com >1 linha | **0**; unique `uq_li_outbox_ob_enrollment` **presente** |
| `ob_activities`: envios `(enrollment, step, event)` duplicados (`li_invite_sent`/`li_message_sent`/`email_sent`) | **0** |
| gates no corpo vivo do `ob_tick` | supressão (`ob_is_suppressed`), descadastro (`unsub`), 1º grau, aceite de convite — **presentes**; pacing `ob_li_reserve_action`/`ob_email_reserve` — **presentes** |

> Bloqueio de empresas: aplicado na **entrada de leads** (não no tick) — o patch não tocou a ingestão, logo o gate
> segue intacto. `stop_on_reply` vive **fora** do tick (webhook/reply-check) — por isso não aparece no corpo do tick.

**5.2 — Alerta de estagnação dispara e limpa (ciclo completo pelo pipeline):**
- **Fire→clear (detector + reconcile + `ob_alert_state`/`ob_alert_log`):** provado pela suíte sintética da 4.0
  (`ob_engine_alerts_campanha_parada.test.sql`, **14/14**, transação que aborta → zero efeito em produção):
  asserções 01 (ABRE), 12 (`reconcile` abre + grava em `ob_alert_state`), 13 (sem spam por ciclo), 14 (campanha
  volta a enviar → `reconcile` **RECUPERA "voltou"** e limpa o estado). Este leg **não toca o Discord**.
- **Pipeline vivo AGORA:** cron jobid 38 (`*/15`, `last_run` 21:00 **succeeded**) → `ob_alert_reconcile` produziu
  transições **`open`/`recover` reais nas últimas 48h** para a condição-irmã `campaign_stale` (mesmo pipeline
  detector→reconcile→edge `ob-engine-alert`→Discord). Ex.: "Teste Wagner Signals" open 09-12 23:45 → recover
  09-14 13:15; "CTOs em Transição" open 09-13 01:00 → recover 09-14 12:15.
- **Estado atual de `campaign_starved`:** **0 aberto** (detector saudável) — nenhuma campanha ativa está presa na
  janela com fila vencida + caps livres + 0 envio há 3h.
- ⚠️ **Não executado (exige ação outbound ao vivo, sem valor de correção adicional):** forçar um `campaign_starved`
  **real** em produção (injetar campanha sintética estagnada e deixar o cron postar no **canal Discord ao vivo**).
  O leg edge→Discord já está comprovadamente vivo pela condição-irmã hoje; a lógica de fire/clear já está provada
  pela suíte 4.0. Disponível sob autorização explícita.

**5.1 — Cold-start ≤15 min (fluxo do analista):**
- **Por construção + propriedade verificada ao vivo:** (a) cadência do `ob_tick_linkedin` ≤10 min; (b) Etapa 2 dá
  **prio=0** a quem já está pronto para enviar (lookup feito), à frente de quem depende de preparo; (c) Etapa 1 tira
  o não-enviável do lote, então o "pronto" cabe no `p_batch_size` — logo uma matrícula pronta e vencida é alcançada
  no **próximo tick (≤10 min)**, dentro do SLA. A **chave de ordenação** (`rn` com `ORDER BY (prio, next_run_at)`)
  está **aplicada e viva** no corpo do `ob_tick` (verificado em §5.5) — as "0 campanhas violando pronto→preparo"
  **confirmam que a chave está em vigor** (é consequência direta do `ORDER BY`, não uma propriedade emergente
  independente). O que pode adiar além de 15 min é **cap/janela** — explicitamente fora do SLA de cold-start no PRD.
- **Observacional (2026-09-14 ~21:00 UTC / ~17:00 ET):** `invites_pos_fix = 0` — **nenhum** convite LinkedIn saiu
  após o deploy da Etapa 2 (17:42 UTC). São **cofatores** (pacing correto, **não** falha de cold-start): (i) as
  campanhas de LinkedIn com **fila vencida** (Networking BR Rodrigo/Tiago, Partner ICP3) estão fixadas em contas
  em **`cap_reached`** (Rodrigo/Tiago/Alon com `used_today==daily_cap`); (ii) **fim do dia** — a janela ET está
  fechando; (iii) as demais contas LinkedIn com flag `ok` e folga (Carol/Leticia/Maise/Marine/Millena/Wagner)
  **não têm backlog vencido** atribuído para disparar. Sem envio pós-fix, a latência lookup→convite não é medível
  hoje — o que reforça a necessidade do experimento controlado (abaixo) para uma medição de relógio limpa.
- ⚠️ **Não executado (exige ação outbound ao vivo):** o **experimento controlado `paused→active` com relógio** que
  mediria os minutos-até-1º-convite de forma limpa. O schema **não registra instante de ativação** (achado da
  Tarefa 1.0: `launched_at==enrolled_at==load`), e o PRD coloca **"decidir quais campanhas estão pausadas" fora de
  escopo** ("as pausas atuais são intencionais") — então reativar campanha existente **não** é opção. Uma medição
  de relógio limpa exigiria uma campanha de teste dedicada com envio real. Disponível sob autorização explícita.

**Testes E2E:** **Playwright não se aplica** (não há frontend) — registrado honestamente. O "E2E" é comportamental:
fluxo do analista (envios previsíveis, refletidos em `ob_campaign_health`/`status-campanha-outbound`) e fluxo do
operador (alerta que dispara e limpa) — cobertos acima pelos dois blocos, com os dois experimentos ao vivo
sinalizados como pendentes de "pode ir".

---

## Fase Conexões — campanha a partir das conexões de 1º grau (`conexoes/`, plugin 0.7.0)

Tudo aqui é **só leitura** ou **simulação** (`dry_run` padrão `true`): não grava, não paga e não envia. O roteiro de
cada etapa, com as chamadas às edges, está em `plugins/outbound-campaigns/skills/campanha-conexoes/references/
receitas-conexoes.md`. As suítes que provam as peças: `conexoes/README.md` › "Como rodar as suítes".

### C.1 — As peças existem com a assinatura que a skill chama
Rodar `conexoes/035_ob_cx_receitas.test.sql` (envelope do README; termina com o placar no `raise`). Esperado:
`PLACAR 035 … N/N`.

### C.2 — Estado de uma rodada (o retrato que a skill usa para retomar)
```sql
select round_id, conta, oferta, phase, idade_da_fase, itens, aprovado, copy_pronto, carregado,
       spent_usd, budget_usd, acima_do_teto, runs_abertos, campaign_id
  from ob_cx_round_status order by created_at desc limit 5;
select ob_cx_status('<ROUND_ID>');           -- o resumo do RF-30 (sem nome, sem texto)
select ob_cx_enrich_plan('<ROUND_ID>');      -- custo e tempo de ler os perfis (só lê)
select ob_cx_recheck('<ROUND_ID>');          -- a_parar tem de ser 0 antes de ativar
```

### C.3 — A ativação, simulada
```sql
select ob_cx_activate('<ROUND_ID>');         -- dry_run: confere tudo, não escreve, não trava
```
Esperado numa rodada em `campanha_pausada`: `acao = simulada`, `copia_fixa.passos_template` = toques,
`copia_fixa.bloqueia = 0`, `copia_fixa.tokens` com um por toque, `reconferencia.a_parar = 0`. Em qualquer outra fase:
`fase_invalida` (22023). **Ativar de verdade é o "sim" do dono, pela skill.**

### C.4 — A copy fixa de uma campanha de conexões
```sql
select ob_copy_fixa_status('<CAMPAIGN_ID>');
```
Três números, não um: `passos_template` = toques, `bloqueia = 0` e `passos[].tokens` = `[passos[].prompt_id]` em todos.

### C.5 — Parada de emergência
```sql
UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';
```
Pausar segura só o que ainda não saiu. **Mensagem enviada no LinkedIn não volta.**

