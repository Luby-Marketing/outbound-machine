-- ============================================================
-- MIGRATION 004 — Motor Principal: ob_tick() + ob_load_campaign()
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- ============================================================

-- ─────────────────────────────────────────────────────────────
-- ob_tick()
--
-- Orquestrador principal. Chamado via pg_cron a cada 10 minutos.
-- Processa enrollments com next_run_at <= NOW().
--
-- Padrão de email (fire-and-confirm):
--   1. ob_tick cria email_outbox com status='queued'
--   2. Chama email-push via pg_net (async)
--   3. Mantém next_run_at = NOW() + 5min para checar confirmação
--   4. No próximo ciclo: se email_outbox.status='sent' → avança
--   5. Se 'failed' → retry até 3x, depois marca enrollment como 'error'
--   6. Se 'queued' > 10min → assume perda; re-chama email-push
--
-- Padrão LinkedIn (Fase 2):
--   Engagement (react/comment) → li_screen_post automático antes
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_tick(
  p_dry_run      BOOLEAN DEFAULT TRUE,   -- seguro por default
  p_batch_size   INTEGER DEFAULT 50,
  p_skip_window  BOOLEAN DEFAULT FALSE   -- ignora janela comercial (para testes)
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  r_enr       public.ob_enrollments%ROWTYPE;
  r_step      public.ob_steps%ROWTYPE;
  r_lead      public.ob_leads%ROWTYPE;
  r_camp      public.ob_campaigns%ROWTYPE;

  v_now_local TIMESTAMPTZ;
  v_day       INTEGER;
  v_hour      INTEGER;

  v_outbox    public.email_outbox%ROWTYPE;
  v_screen    public.ob_activities%ROWTYPE;
  v_sender_ok BOOLEAN;
  v_sender_reason TEXT;
  v_next_step UUID;
  v_cond_result TEXT;
  v_next_run  TIMESTAMPTZ;
  v_li_count  INTEGER := 0;   -- anti-rajada: ações LinkedIn neste ciclo

  v_processed INTEGER := 0;
  v_skipped   INTEGER := 0;
  v_errors    INTEGER := 0;
BEGIN

  -- ── 1. Verificar janela comercial ──────────────────────────
  IF NOT p_skip_window THEN
    v_now_local := NOW() AT TIME ZONE 'America/New_York';
    v_day  := EXTRACT(DOW FROM v_now_local);
    v_hour := EXTRACT(HOUR FROM v_now_local);
    IF v_day NOT IN (1,2,3,4,5) OR v_hour < 9 OR v_hour >= 18 THEN
      RETURN jsonb_build_object('status','off_hours','day',v_day,'hour',v_hour,'ts',NOW());
    END IF;
  END IF;

  -- ── 2. Selecionar enrollments prontos ──────────────────────
  FOR r_enr IN
    SELECT * FROM public.ob_enrollments
    WHERE status    IN ('active','waiting')
      AND next_run_at <= NOW()
    ORDER BY next_run_at ASC
    LIMIT p_batch_size
    FOR UPDATE SKIP LOCKED
  LOOP

    BEGIN  -- bloco de exceção por enrollment

      SELECT * INTO r_step FROM public.ob_steps    WHERE id = r_enr.next_step_id;
      SELECT * INTO r_lead FROM public.ob_leads    WHERE id = r_enr.lead_id;
      SELECT * INTO r_camp FROM public.ob_campaigns WHERE id = r_enr.campaign_id;

      -- ── Sem step → completed ─────────────────────────────────
      IF r_step IS NULL THEN
        IF NOT p_dry_run THEN
          UPDATE public.ob_enrollments
          SET status='completed', completed_at=NOW(), next_run_at=NULL
          WHERE id = r_enr.id;
          INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type)
          VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','enrollment_completed');
        END IF;
        v_processed := v_processed + 1;
        CONTINUE;
      END IF;

      -- ── Lead suprimido globalmente? ───────────────────────────
      IF r_lead.do_not_contact OR r_lead.hard_bounced THEN
        IF NOT p_dry_run THEN
          UPDATE public.ob_enrollments
          SET status='do_not_contact', next_run_at=NULL WHERE id = r_enr.id;
          INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type)
          VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','enrollment_stopped_unsubscribe');
        END IF;
        v_skipped := v_skipped + 1;
        CONTINUE;
      END IF;

      -- ── Dispatch por tipo ─────────────────────────────────────
      CASE r_step.type

        -- ─────────────────────────────────────────────────────
        WHEN 'end' THEN
          IF NOT p_dry_run THEN
            UPDATE public.ob_enrollments
            SET status='completed', completed_at=NOW(), next_run_at=NULL
            WHERE id = r_enr.id;
            INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id)
            VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','enrollment_completed',r_step.id);
          END IF;

        -- ─────────────────────────────────────────────────────
        WHEN 'wait' THEN
          v_next_step := public.ob_next_step(r_step.id);
          v_next_run  := public.ob_next_sending_day(
                           (r_step.content->>'days')::INTEGER,
                           r_camp.active_days, r_camp.start_hour, r_camp.timezone);
          IF NOT p_dry_run THEN
            UPDATE public.ob_enrollments SET
              status          = 'waiting',
              current_step_id = r_step.id,
              next_step_id    = v_next_step,
              next_run_at     = v_next_run
            WHERE id = r_enr.id;
            INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
            VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','wait_started',r_step.id,
                   jsonb_build_object('days',r_step.content->>'days','resumes_at',v_next_run));
          END IF;

        -- ─────────────────────────────────────────────────────
        WHEN 'condition' THEN
          v_cond_result := public.ob_evaluate_condition(r_step.content, r_lead);
          v_next_step   := public.ob_branch_step(r_step.id, v_cond_result);
          IF NOT p_dry_run THEN
            UPDATE public.ob_enrollments SET
              current_step_id = r_step.id,
              next_step_id    = v_next_step,
              next_run_at     = NOW()   -- processa imediatamente no próximo ciclo
            WHERE id = r_enr.id;
            INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
            VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','condition_evaluated',r_step.id,
                   jsonb_build_object('result',v_cond_result,'condition_type',r_step.content->>'type'));
          END IF;

        -- ─────────────────────────────────────────────────────
        WHEN 'email' THEN

          -- Verificar supressão
          IF r_lead.email IS NULL OR r_lead.unsubscribed
             OR public.ob_is_suppressed(r_lead.email, 'email') THEN
            IF NOT p_dry_run THEN
              PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_email_or_suppressed');
            END IF;
            v_skipped := v_skipped + 1;
            CONTINUE;
          END IF;

          -- Verificar email_outbox para este enrollment+step (padrão fire-and-confirm)
          SELECT * INTO v_outbox
          FROM public.email_outbox
          WHERE ob_enrollment_id = r_enr.id AND ob_step_id = r_step.id
          ORDER BY created_at DESC LIMIT 1;

          IF NOT FOUND THEN
            -- ── Primeira tentativa ──
            SELECT ok, reason INTO v_sender_ok, v_sender_reason
            FROM public.ob_email_sender_available(r_enr.assigned_email_sender_id);

            IF NOT v_sender_ok THEN
              -- Rate limit → requeue para amanhã
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments SET
                  next_run_at = public.ob_next_sending_day(
                                  1, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
                WHERE id = r_enr.id;
              END IF;
              CONTINUE;
            END IF;

            IF NOT p_dry_run THEN
              -- Cria o email_outbox em 'queued' (bloqueio de re-envio)
              INSERT INTO public.email_outbox(
                ob_enrollment_id, ob_step_id, template_id,
                sender_id, lead_email,
                subject_rendered, body_rendered,
                message_id_header, status)
              VALUES(
                r_enr.id, r_step.id,
                r_step.content->>'template_id',
                r_enr.assigned_email_sender_id, r_lead.email,
                '', '',   -- preenchido pelo email-push após render
                '<' || r_enr.id || '-' || r_step.id || '@outboundmachine.luby.com.br>',
                'queued'
              );

              -- Chama email-push via pg_net (async)
              PERFORM net.http_post(
                url     := current_setting('app.email_push_url', TRUE),
                headers := jsonb_build_object(
                  'Authorization','Bearer ' || current_setting('app.service_role_key', TRUE),
                  'Content-Type','application/json'
                ),
                body := jsonb_build_object(
                  'enrollment_id', r_enr.id,
                  'step_id',       r_step.id,
                  'lead_id',       r_lead.id
                )::TEXT
              );

              -- Checar de volta em 5 min
              UPDATE public.ob_enrollments SET
                current_step_id = r_step.id,
                next_run_at     = NOW() + INTERVAL '5 minutes'
              WHERE id = r_enr.id;
            END IF;

          ELSIF v_outbox.status = 'sent' OR v_outbox.status = 'delivered' THEN
            -- ── Email confirmado → avança ──
            v_next_step := public.ob_next_step(r_step.id);
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments SET
                current_step_id = r_step.id,
                next_step_id    = v_next_step,
                next_run_at     = CASE
                  WHEN v_next_step IS NULL THEN NULL
                  ELSE NOW()
                END,
                steps_executed  = steps_executed + 1
              WHERE id = r_enr.id;
            END IF;

          ELSIF v_outbox.status IN ('queued','sending')
                AND v_outbox.created_at > NOW() - INTERVAL '10 minutes' THEN
            -- ── Em progresso — aguarda ──
            CONTINUE;

          ELSIF v_outbox.status IN ('queued','sending')
                AND v_outbox.created_at <= NOW() - INTERVAL '10 minutes' THEN
            -- ── Perda de mensagem — retry ──
            IF v_outbox.attempts >= 3 THEN
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments SET
                  status='error', error_at=NOW(),
                  error_reason='email_push_max_retries', next_run_at=NULL
                WHERE id = r_enr.id;
                INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id)
                VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'email','enrollment_error',r_step.id);
              END IF;
              v_errors := v_errors + 1;
            ELSE
              IF NOT p_dry_run THEN
                UPDATE public.email_outbox
                SET status='queued', attempts=attempts+1, created_at=NOW()
                WHERE id = v_outbox.id;

                PERFORM net.http_post(
                  url     := current_setting('app.email_push_url', TRUE),
                  headers := jsonb_build_object(
                    'Authorization','Bearer ' || current_setting('app.service_role_key', TRUE),
                    'Content-Type','application/json'),
                  body    := jsonb_build_object(
                    'enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id)::TEXT
                );

                INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
                VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'email','enrollment_retry',r_step.id,
                       jsonb_build_object('attempt', v_outbox.attempts + 1));
              END IF;
            END IF;

          ELSIF v_outbox.status = 'failed' THEN
            -- ── Falha com resposta do Resend ──
            IF v_outbox.attempts >= 3 THEN
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments SET
                  status='error', error_at=NOW(), error_reason='email_failed_max_retries', next_run_at=NULL
                WHERE id = r_enr.id;
              END IF;
              v_errors := v_errors + 1;
            ELSE
              IF NOT p_dry_run THEN
                UPDATE public.email_outbox
                SET status='queued', attempts=attempts+1
                WHERE id = v_outbox.id;
                UPDATE public.ob_enrollments
                SET next_run_at = NOW() + INTERVAL '30 minutes'
                WHERE id = r_enr.id;
              END IF;
            END IF;

          ELSE
            -- status = bounced_hard / bounced_soft / replied / complained
            -- O resend-webhook já tratou — aqui só garantimos coerência
            CONTINUE;
          END IF;

        -- ─────────────────────────────────────────────────────
        -- LINKEDIN — Fase 2
        -- Steps básicos: visit, invite, message, inmail
        -- ─────────────────────────────────────────────────────
        WHEN 'linkedin_visit', 'linkedin_invite', 'linkedin_message', 'linkedin_inmail' THEN
          IF r_lead.linkedin_url IS NULL
             OR public.ob_is_suppressed(r_lead.linkedin_url, 'linkedin_url') THEN
            IF NOT p_dry_run THEN
              PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_linkedin_or_suppressed');
            END IF;
            v_skipped := v_skipped + 1;
            CONTINUE;
          END IF;

          -- Anti-rajada: máx 3 ações LinkedIn por conta por tick (igual ao li_tick v2)
          IF v_li_count >= 3 THEN
            -- Requeue para o próximo tick (10min)
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments
              SET next_run_at = NOW() + INTERVAL '10 minutes'
              WHERE id = r_enr.id;
            END IF;
            CONTINUE;
          END IF;

          -- TODO Fase 2: verificar li_senders caps (daily_invite_cap, daily_message_cap)
          -- TODO Fase 2: criar li_outbox entry com ob_enrollment_id + chamar unipile-push
          -- TODO Fase 2: lógica D+1 para linkedin_message pós-aceite

          -- Fase 1: skip seguro (não trava o enrollment)
          IF NOT p_dry_run THEN
            PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_fase2_not_implemented');
          END IF;
          v_skipped := v_skipped + 1;

        -- ─────────────────────────────────────────────────────
        -- LINKEDIN — Engajamento com post
        -- react_post: injeta li_screen_post automaticamente
        -- ─────────────────────────────────────────────────────
        WHEN 'linkedin_react_post', 'linkedin_comment_post', 'linkedin_reply_comment' THEN
          IF r_lead.linkedin_url IS NULL THEN
            IF NOT p_dry_run THEN
              PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_linkedin_url');
            END IF;
            v_skipped := v_skipped + 1;
            CONTINUE;
          END IF;

          -- Verificar se li_screen_post já foi executado para este step
          SELECT * INTO v_screen
          FROM public.ob_activities
          WHERE enrollment_id = r_enr.id
            AND step_id       = r_step.id
            AND event_type    = 'li_post_screened'
          ORDER BY created_at DESC LIMIT 1;

          IF NOT FOUND THEN
            -- ── Triagem ainda não executada → chamar li-screen-post ──
            IF NOT p_dry_run THEN
              PERFORM net.http_post(
                url     := current_setting('app.li_screen_post_url', TRUE),
                headers := jsonb_build_object(
                  'Authorization','Bearer ' || current_setting('app.service_role_key', TRUE),
                  'Content-Type','application/json'
                ),
                body := jsonb_build_object(
                  'enrollment_id',    r_enr.id,
                  'step_id',          r_step.id,
                  'lead_id',          r_lead.id,
                  'account_id',       r_enr.assigned_linkedin_account,
                  'linkedin_url',     r_lead.linkedin_url
                )::TEXT
              );
              -- li-screen-post irá gravar ob_activities + set next_run_at=NOW()
              -- Aqui apenas garantimos que o tick não avança antes da triagem
              UPDATE public.ob_enrollments
              SET next_run_at = NOW() + INTERVAL '2 minutes'
              WHERE id = r_enr.id;
            END IF;
            v_processed := v_processed + 1;
            CONTINUE;
          END IF;

          -- ── Triagem concluída — verificar resultado ──
          IF NOT (v_screen.payload->>'safe')::BOOLEAN THEN
            IF NOT p_dry_run THEN
              PERFORM public.ob_skip_step(r_enr.id, r_step.id,
                'post_screened_out:' || (v_screen.payload->>'screen_reason'));
            END IF;
            v_skipped := v_skipped + 1;
            CONTINUE;
          END IF;

          -- ── Post aprovado → anti-rajada ──
          IF v_li_count >= 3 THEN
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments
              SET next_run_at = NOW() + INTERVAL '10 minutes'
              WHERE id = r_enr.id;
            END IF;
            CONTINUE;
          END IF;

          -- ── Executar ação de engajamento ──
          -- TODO Fase 2: chamar unipile-push com action='react'|'comment'|'reply_comment'
          --              passando post_id e post_text de v_screen.payload
          IF NOT p_dry_run THEN
            PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_engagement_fase2');
          END IF;
          v_li_count := v_li_count + 1;
          v_skipped  := v_skipped + 1;

      END CASE;

      v_processed := v_processed + 1;

    EXCEPTION WHEN OTHERS THEN
      -- Isola a falha num único enrollment; não para o batch
      RAISE WARNING 'ob_tick: erro em enrollment % — % %', r_enr.id, SQLERRM, SQLSTATE;
      IF NOT p_dry_run THEN
        UPDATE public.ob_enrollments
        SET status='error', error_at=NOW(), error_reason=SQLERRM, next_run_at=NULL
        WHERE id = r_enr.id;
      END IF;
      v_errors := v_errors + 1;
    END;

  END LOOP;

  RETURN jsonb_build_object(
    'processed', v_processed,
    'skipped',   v_skipped,
    'errors',    v_errors,
    'li_actions',v_li_count,
    'dry_run',   p_dry_run,
    'ts',        NOW()
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_tick FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_load_campaign()
-- Enfileira leads em ob_enrollments.
-- Mesma semântica do li_load_campaign() do LinkedIn Engine.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_load_campaign(
  p_campaign_id UUID,
  p_lead_ids    UUID[],
  p_dry_run     BOOLEAN DEFAULT TRUE
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  v_lead_id      UUID;
  v_seq_id       UUID;
  v_first_step   UUID;
  v_sender_email UUID;
  v_sender_li    TEXT;
  v_enrolled     INTEGER := 0;
  v_skipped      INTEGER := 0;
  v_errors       INTEGER := 0;
BEGIN
  -- Sequência ativa
  SELECT id INTO v_seq_id
  FROM public.ob_sequences
  WHERE campaign_id = p_campaign_id AND is_active = TRUE
  LIMIT 1;

  IF v_seq_id IS NULL THEN
    RAISE EXCEPTION 'Campanha % não tem sequência ativa', p_campaign_id;
  END IF;

  -- Primeiro step (raiz)
  SELECT id INTO v_first_step
  FROM public.ob_steps
  WHERE sequence_id = v_seq_id AND parent_step_id IS NULL AND is_active = TRUE
  ORDER BY sort_order ASC LIMIT 1;

  IF v_first_step IS NULL THEN
    RAISE EXCEPTION 'Sequência % não tem steps configurados', v_seq_id;
  END IF;

  -- Sender (round-robin simplificado: primeiro ativo)
  SELECT email_sender_id, linkedin_account_id
  INTO v_sender_email, v_sender_li
  FROM public.ob_campaign_senders
  WHERE campaign_id = p_campaign_id AND is_active = TRUE
  LIMIT 1;

  FOREACH v_lead_id IN ARRAY p_lead_ids LOOP
    BEGIN
      -- Dedup global
      IF EXISTS (SELECT 1 FROM public.ob_enrollments
                 WHERE lead_id = v_lead_id AND campaign_id = p_campaign_id) THEN
        v_skipped := v_skipped + 1;
        CONTINUE;
      END IF;

      -- Supressão global
      IF EXISTS (SELECT 1 FROM public.ob_leads
                 WHERE id = v_lead_id
                   AND (do_not_contact OR hard_bounced OR unsubscribed)) THEN
        v_skipped := v_skipped + 1;
        CONTINUE;
      END IF;

      IF NOT p_dry_run THEN
        WITH ins AS (
          INSERT INTO public.ob_enrollments(
            lead_id, campaign_id, sequence_id,
            assigned_email_sender_id, assigned_linkedin_account,
            status, next_step_id, next_run_at, launched_at)
          VALUES(
            v_lead_id, p_campaign_id, v_seq_id,
            v_sender_email, v_sender_li,
            'active', v_first_step, NOW(), NOW())
          RETURNING id, lead_id, campaign_id
        )
        INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, channel, event_type)
        SELECT id, lead_id, campaign_id, 'system', 'enrollment_started' FROM ins;
      END IF;

      v_enrolled := v_enrolled + 1;

    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'ob_load_campaign: erro no lead % — %', v_lead_id, SQLERRM;
      v_errors := v_errors + 1;
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'enrolled',    v_enrolled,
    'skipped',     v_skipped,
    'errors',      v_errors,
    'dry_run',     p_dry_run,
    'campaign_id', p_campaign_id,
    'sequence_id', v_seq_id
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_load_campaign FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_accept_fallback_poll()
-- Varre enrollments LinkedIn presos em li_invite_sent > 8h
-- e chama unipile-push para verificar se houve aceite.
-- Resolve o gap do webhook new_relation do Unipile.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_accept_fallback_poll()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
  r       RECORD;
  v_count INTEGER := 0;
BEGIN
  -- Fase 2: filtra li_outbox entries V3 presas em li_invite_sent > 8h
  FOR r IN
    SELECT lo.id         AS li_outbox_id,
           lo.unipile_account_id,
           lo.provider_id,
           lo.ob_enrollment_id
    FROM public.li_outbox lo
    WHERE lo.status              = 'li_invite_sent'
      AND lo.connection_sent_at  < NOW() - INTERVAL '8 hours'
      AND lo.ob_enrollment_id   IS NOT NULL
    LIMIT 50
  LOOP
    PERFORM net.http_post(
      url     := current_setting('app.unipile_push_url', TRUE),
      headers := jsonb_build_object(
        'Authorization','Bearer ' || current_setting('app.service_role_key', TRUE),
        'X-Luby-Secret', current_setting('app.li_push_secret', TRUE),
        'Content-Type','application/json'
      ),
      body := jsonb_build_object(
        'action',         'check_relation',
        'li_outbox_id',   r.li_outbox_id,
        'account_id',     r.unipile_account_id,
        'provider_id',    r.provider_id,
        'enrollment_id',  r.ob_enrollment_id
      )::TEXT
    );
    v_count := v_count + 1;
  END LOOP;

  RETURN jsonb_build_object('checked', v_count, 'ts', NOW());
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_accept_fallback_poll FROM anon, authenticated;
