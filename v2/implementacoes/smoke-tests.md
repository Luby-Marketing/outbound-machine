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
