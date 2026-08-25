-- P3 do Resend Batch — CANARIO DESCARTAVEL (rodado e aprovado 16/08/2026; teardown feito)
--
-- Prova o caminho INTEIRO sem tocar em prospect real: campanha propria, 3 leads apontando p/ a
-- caixa da Karime, 3 senders DISTINTOS (cada sender so tem send_tokens_max=1, entao 3 senders =
-- 3 linhas liberadas no MESMO tick = prova o colapso de 3 envios em 1 request).
--
-- RESULTADO DA RODADA DE 16/08:
--   tick .................. dispatched:3 · as 3 linhas em 'batching', resend_email_id NULL, sent_at NULL
--                           (=> o tick NAO enviou) e today_sent_count 0->1 nos 3 senders (=> pacing intacto)
--   drainer dry ........... selected:3 valid:3 — so da campanha flagada; from/to/subject/Message-ID/
--                           List-Unsubscribe/tags/replyTo corretos
--   drainer real .......... {"mode":"batch","sent":3,"orphan":0,"lost":0} — 1 unica request
--   webhook ............... os 3 correlacionaram por resend_email_id -> 'delivered' em ~3s
--   ob_activities ......... email_sent(via=batch, tries=1) + email_delivered p/ os 3
--   2a chamada do drainer . "nada elegivel" (idempotente, sem reenvio)
--   tick seguinte ......... steps_executed=1 nos 3 (a cadencia avanca normal depois do lote)
--   corpo do cron ......... net.http_post + segredo do Vault -> status_code 200
--
-- COMO REPETIR: rodar o bloco SETUP, depois:
--   select public.ob_tick(false, 50, false, array['email']);
--   -- conferir: select status, resend_email_id from email_outbox where ... => 'batching' / NULL
--   -- drenar (dry e depois real) via extensions.http POST em /functions/v1/email-push-batch
--   -- por fim rodar o TEARDOWN no fim deste arquivo
--
-- ⚠️ active_days precisa de {0,...} tambem: a checagem de janela do ob_tick usa dow (domingo=0),
--    entao '{1,2,3,4,5,6,7}' derruba o teste no domingo com out_of_window.

-- ══════════════════════════ SETUP ══════════════════════════
DO $$
DECLARE
  v_camp UUID; v_seq UUID; v_step UUID;
  v_l1 UUID; v_l2 UUID; v_l3 UUID;
  v_s1 UUID := 'bef8b002-cfe0-4893-b4e6-a74a6d183a7f';  -- m.mandel@nearsmarter.com
  v_s2 UUID := 'b3a33e83-5624-4d74-a208-df643a82b3f5';  -- maise.m@nearsmarter.com
  v_s3 UUID := '223c7aab-c1ab-4ee9-94ec-041f406b991f';  -- maise.mandel@nearsmarter.com
BEGIN
  INSERT INTO public.ob_email_templates(id, name, subject, body_html)
  VALUES('em-p3-canary-tpl-v1','P3 canary (descartavel)',
         'P3 canary {{firstName}} - envio em lote',
         'Teste interno do drainer de lote (P3). Lead: {{firstName}} {{lastName}} / {{company}}. Se voce recebeu isto, o caminho ob_tick -> batching -> email-push-batch funcionou.')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.ob_campaigns(name, description, status, active_days, start_hour, end_hour, timezone, batch_send, created_by)
  VALUES('P3 Batch Canary (descartavel)','Canario do envio em lote Resend - APAGAR depois','active',
         '{0,1,2,3,4,5,6,7}', 0, 23, 'America/New_York', TRUE, 'claude-p3')
  RETURNING id INTO v_camp;

  INSERT INTO public.ob_sequences(campaign_id, name) VALUES(v_camp,'Canary A') RETURNING id INTO v_seq;

  INSERT INTO public.ob_steps(sequence_id, sort_order, type, content, is_active)
  VALUES(v_seq, 0, 'email', jsonb_build_object('template_id','em-p3-canary-tpl-v1'), TRUE)
  RETURNING id INTO v_step;
  INSERT INTO public.ob_steps(sequence_id, sort_order, type, content, is_active)
  VALUES(v_seq, 1, 'end', '{}'::jsonb, TRUE);

  INSERT INTO public.ob_leads(first_name,last_name,email,company,title)
  VALUES('Canary','Um','karime.kumagai@luby.com.br','Luby','QA') RETURNING id INTO v_l1;
  INSERT INTO public.ob_leads(first_name,last_name,email,company,title)
  VALUES('Canary','Dois','karime.kumagai@luby.com.br','Luby','QA') RETURNING id INTO v_l2;
  INSERT INTO public.ob_leads(first_name,last_name,email,company,title)
  VALUES('Canary','Tres','karime.kumagai@luby.com.br','Luby','QA') RETURNING id INTO v_l3;

  -- enrollment DIRETO: o ob_load_campaign deduplica por e-mail e os 3 leads tem o mesmo endereco
  INSERT INTO public.ob_enrollments(lead_id,campaign_id,sequence_id,assigned_email_sender_id,status,next_step_id,next_run_at,launched_at)
  VALUES (v_l1,v_camp,v_seq,v_s1,'active',v_step,NOW(),NOW()),
         (v_l2,v_camp,v_seq,v_s2,'active',v_step,NOW(),NOW()),
         (v_l3,v_camp,v_seq,v_s3,'active',v_step,NOW(),NOW());

  RAISE NOTICE 'canario criado: campanha=%', v_camp;
END $$;

-- ══════════════════════════ TEARDOWN ══════════════════════════
-- trocar o UUID pelo da campanha criada acima
DO $$
DECLARE v_camp UUID := '<campaign_id>'; v_leads UUID[];
BEGIN
  SELECT array_agg(lead_id) INTO v_leads FROM public.ob_enrollments WHERE campaign_id=v_camp;
  DELETE FROM public.ob_activities WHERE campaign_id=v_camp;
  DELETE FROM public.email_outbox WHERE ob_enrollment_id IN (SELECT id FROM public.ob_enrollments WHERE campaign_id=v_camp);
  DELETE FROM public.ob_enrollments WHERE campaign_id=v_camp;
  DELETE FROM public.ob_steps WHERE sequence_id IN (SELECT id FROM public.ob_sequences WHERE campaign_id=v_camp);
  DELETE FROM public.ob_sequences WHERE campaign_id=v_camp;
  DELETE FROM public.ob_campaigns WHERE id=v_camp;
  DELETE FROM public.ob_leads WHERE id = ANY(v_leads);
  DELETE FROM public.ob_email_templates WHERE id='em-p3-canary-tpl-v1';
END $$;
