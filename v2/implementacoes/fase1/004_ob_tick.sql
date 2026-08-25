-- ============================================================
-- MIGRATION 004 — Motor: ob_tick() + ob_load_campaign()  (CORRIGIDO — Fase 1)
-- Correções: #4 janela POR CAMPANHA (nada de ET hardcoded),
--   #8 reserva atômica de cap (fire-and-confirm mantido),
--   #3 secret via Vault (x-ob-secret) + safe-by-default sem secret,
--   ramos LinkedIn e ob_accept_fallback_poll ADIADOS p/ Fase 2 (006).
-- Só e-mail dispara pg_net nesta fase.
-- ============================================================

-- ── ob_in_window: janela comercial por (tz, dias, horas) ─────
CREATE OR REPLACE FUNCTION public.ob_in_window(
  p_timezone TEXT, p_active_days INTEGER[], p_start_hour INTEGER, p_end_hour INTEGER)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE v_local TIMESTAMP; v_dow INT; v_hour INT;
BEGIN
  v_local := NOW() AT TIME ZONE p_timezone;
  v_dow   := EXTRACT(DOW  FROM v_local);
  v_hour  := EXTRACT(HOUR FROM v_local);
  RETURN (v_dow = ANY(p_active_days)) AND v_hour >= p_start_hour AND v_hour < p_end_hour;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_in_window(TEXT, INTEGER[], INTEGER, INTEGER) FROM anon, authenticated, public;


-- ── ob_tick() ────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_tick(
  p_dry_run     BOOLEAN DEFAULT TRUE,
  p_batch_size  INTEGER DEFAULT 50,
  p_skip_window BOOLEAN DEFAULT FALSE
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  c_push_url CONSTANT TEXT := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-push';

  r_enr   public.ob_enrollments%ROWTYPE;
  r_step  public.ob_steps%ROWTYPE;
  r_lead  public.ob_leads%ROWTYPE;
  r_camp  public.ob_campaigns%ROWTYPE;

  v_outbox        public.email_outbox%ROWTYPE;
  v_found_outbox  BOOLEAN;
  v_next_step     UUID;
  v_cond_result   TEXT;
  v_next_run      TIMESTAMPTZ;
  v_sender_domain TEXT;
  v_ob_secret     TEXT;

  v_processed     INTEGER := 0;
  v_would_send    INTEGER := 0;
  v_dispatched    INTEGER := 0;
  v_advanced      INTEGER := 0;
  v_waiting       INTEGER := 0;
  v_skipped       INTEGER := 0;
  v_skipped_cap   INTEGER := 0;
  v_no_secret     INTEGER := 0;
  v_out_of_window INTEGER := 0;
  v_completed     INTEGER := 0;
  v_errors        INTEGER := 0;
BEGIN
  -- Secret p/ chamar o email-push (Vault). Ausente = safe-by-default (não envia).
  BEGIN
    SELECT decrypted_secret INTO v_ob_secret
    FROM vault.decrypted_secrets WHERE name = 'OB_PUSH_SECRET' LIMIT 1;
  EXCEPTION WHEN OTHERS THEN v_ob_secret := NULL;
  END;

  FOR r_enr IN
    SELECT * FROM public.ob_enrollments
    WHERE status IN ('active','waiting') AND next_run_at <= NOW()
    ORDER BY next_run_at ASC
    LIMIT p_batch_size
    FOR UPDATE SKIP LOCKED
  LOOP
    BEGIN
      v_processed := v_processed + 1;

      SELECT * INTO r_step FROM public.ob_steps     WHERE id = r_enr.next_step_id;
      SELECT * INTO r_lead FROM public.ob_leads     WHERE id = r_enr.lead_id;
      SELECT * INTO r_camp FROM public.ob_campaigns WHERE id = r_enr.campaign_id;

      -- ── Campanha pausada/arquivada → não processa ──
      IF r_camp.status IN ('paused','archived','completed') THEN
        CONTINUE;
      END IF;

      -- ── Sem próximo step → completed ──
      IF r_step.id IS NULL THEN
        IF NOT p_dry_run THEN
          UPDATE public.ob_enrollments
            SET status='completed', completed_at=NOW(), next_run_at=NULL WHERE id=r_enr.id;
          INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type)
            VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','enrollment_completed');
        END IF;
        v_completed := v_completed + 1;
        CONTINUE;
      END IF;

      -- ── Lead suprimido globalmente ──
      IF r_lead.do_not_contact OR r_lead.hard_bounced THEN
        IF NOT p_dry_run THEN
          UPDATE public.ob_enrollments
            SET status='do_not_contact', next_run_at=NULL WHERE id=r_enr.id;
          INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type)
            VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','enrollment_stopped_unsubscribe');
        END IF;
        v_skipped := v_skipped + 1;
        CONTINUE;
      END IF;

      -- ── Dispatch por tipo ──
      CASE r_step.type

        WHEN 'end' THEN
          IF NOT p_dry_run THEN
            UPDATE public.ob_enrollments
              SET status='completed', completed_at=NOW(), next_run_at=NULL WHERE id=r_enr.id;
            INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id)
              VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','enrollment_completed',r_step.id);
          END IF;
          v_completed := v_completed + 1;

        WHEN 'wait' THEN
          v_next_step := public.ob_next_step(r_step.id);
          v_next_run  := public.ob_next_sending_day(
                           COALESCE((r_step.content->>'days')::INTEGER,1),
                           r_camp.active_days, r_camp.start_hour, r_camp.timezone);
          IF NOT p_dry_run THEN
            UPDATE public.ob_enrollments SET
              status='waiting', current_step_id=r_step.id,
              next_step_id=v_next_step, next_run_at=v_next_run
            WHERE id=r_enr.id;
            INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
              VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','wait_started',r_step.id,
                     jsonb_build_object('days',r_step.content->>'days','resumes_at',v_next_run));
          END IF;
          v_waiting := v_waiting + 1;

        WHEN 'condition' THEN
          v_cond_result := public.ob_evaluate_condition(r_step.content, r_lead);
          v_next_step   := public.ob_branch_step(r_step.id, v_cond_result);
          IF NOT p_dry_run THEN
            UPDATE public.ob_enrollments SET
              current_step_id=r_step.id, next_step_id=v_next_step, next_run_at=NOW()
            WHERE id=r_enr.id;
            INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
              VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'system','condition_evaluated',r_step.id,
                     jsonb_build_object('result',v_cond_result,'condition_type',r_step.content->>'type'));
          END IF;

        WHEN 'email' THEN
          -- 0) Janela POR CAMPANHA (#4)
          IF NOT p_skip_window AND NOT public.ob_in_window(
               r_camp.timezone, r_camp.active_days, r_camp.start_hour, r_camp.end_hour) THEN
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments
                SET next_run_at = public.ob_next_sending_day(0, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
              WHERE id=r_enr.id;
            END IF;
            v_out_of_window := v_out_of_window + 1;
            CONTINUE;
          END IF;

          -- 1) Supressão
          IF r_lead.email IS NULL OR r_lead.unsubscribed
             OR public.ob_is_suppressed(r_lead.email,'email') THEN
            IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_email_or_suppressed'); END IF;
            v_skipped := v_skipped + 1;
            CONTINUE;
          END IF;

          -- 1b) Sem sender atribuído → skip terminal (evita loop)
          IF r_enr.assigned_email_sender_id IS NULL THEN
            IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'no_email_sender_assigned'); END IF;
            v_skipped := v_skipped + 1;
            CONTINUE;
          END IF;

          -- 2) fire-and-confirm: outbox deste enrollment+step
          v_found_outbox := TRUE;
          SELECT * INTO v_outbox FROM public.email_outbox
            WHERE ob_enrollment_id=r_enr.id AND ob_step_id=r_step.id
            ORDER BY created_at DESC LIMIT 1;
          IF NOT FOUND THEN v_found_outbox := FALSE; END IF;

          IF NOT v_found_outbox THEN
            -- Primeira tentativa
            IF p_dry_run THEN v_would_send := v_would_send + 1; CONTINUE; END IF;
            IF v_ob_secret IS NULL THEN
              UPDATE public.ob_enrollments SET next_run_at=NOW()+INTERVAL '15 minutes' WHERE id=r_enr.id;
              v_no_secret := v_no_secret + 1; CONTINUE;
            END IF;
            -- Reserva atômica de cap (#8)
            IF NOT public.ob_email_try_reserve(r_enr.assigned_email_sender_id, r_camp.timezone) THEN
              UPDATE public.ob_enrollments
                SET next_run_at = public.ob_next_sending_day(1, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
              WHERE id=r_enr.id;
              v_skipped_cap := v_skipped_cap + 1; CONTINUE;
            END IF;

            SELECT split_part(from_email,'@',2) INTO v_sender_domain
              FROM public.email_senders WHERE id=r_enr.assigned_email_sender_id;

            INSERT INTO public.email_outbox(
              ob_enrollment_id, ob_step_id, lead_id, template_id,
              sender_id, lead_email, message_id_header, status)
            VALUES(
              r_enr.id, r_step.id, r_lead.id, r_step.content->>'template_id',
              r_enr.assigned_email_sender_id, r_lead.email,
              '<'||r_enr.id||'-'||r_step.id||'@'||COALESCE(v_sender_domain,'mail.luby.com.br')||'>',
              'queued');

            PERFORM net.http_post(
              url := c_push_url,
              headers := jsonb_build_object('Content-Type','application/json','x-ob-secret', v_ob_secret),
              body := jsonb_build_object('enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id),
              timeout_milliseconds := 15000);

            UPDATE public.ob_enrollments
              SET current_step_id=r_step.id, next_run_at=NOW()+INTERVAL '5 minutes' WHERE id=r_enr.id;
            v_dispatched := v_dispatched + 1;

          ELSIF v_outbox.status IN ('sent','delivered','opened','clicked','bounced_soft') THEN
            -- Confirmado (ou soft-bounce = tentado) → avança
            v_next_step := public.ob_next_step(r_step.id);
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments SET
                current_step_id=r_step.id, next_step_id=v_next_step,
                next_run_at = CASE WHEN v_next_step IS NULL THEN NULL ELSE NOW() END,
                status      = CASE WHEN v_next_step IS NULL THEN 'completed' ELSE status END,
                completed_at= CASE WHEN v_next_step IS NULL THEN NOW() ELSE completed_at END,
                steps_executed = steps_executed + 1
              WHERE id=r_enr.id;
            END IF;
            v_advanced := v_advanced + 1;

          ELSIF v_outbox.status IN ('queued','sending')
                AND v_outbox.created_at > NOW()-INTERVAL '10 minutes' THEN
            v_waiting := v_waiting + 1;
            CONTINUE;

          ELSIF v_outbox.status IN ('queued','sending','failed') THEN
            -- Perda (>10min) ou falha → retry até 3x
            IF v_outbox.attempts >= 3 THEN
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments SET status='error', error_at=NOW(),
                  error_reason='email_push_max_retries', next_run_at=NULL WHERE id=r_enr.id;
                INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id)
                  VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'email','enrollment_error',r_step.id);
              END IF;
              v_errors := v_errors + 1;
            ELSE
              IF NOT p_dry_run THEN
                UPDATE public.email_outbox SET status='queued', attempts=attempts+1, created_at=NOW()
                  WHERE id=v_outbox.id;
                IF v_ob_secret IS NOT NULL THEN
                  PERFORM net.http_post(
                    url := c_push_url,
                    headers := jsonb_build_object('Content-Type','application/json','x-ob-secret', v_ob_secret),
                    body := jsonb_build_object('enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id),
                    timeout_milliseconds := 15000);
                END IF;
                UPDATE public.ob_enrollments SET next_run_at=NOW()+INTERVAL '5 minutes' WHERE id=r_enr.id;
                INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
                  VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'email','enrollment_retry',r_step.id,
                         jsonb_build_object('attempt',v_outbox.attempts+1));
              END IF;
              v_waiting := v_waiting + 1;
            END IF;

          ELSE
            -- terminal no outbox (bounced_hard/complained/replied): webhook já tratou.
            -- Estaciona p/ não reprocessar (defensivo).
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments SET next_run_at=NULL WHERE id=r_enr.id
                AND status IN ('active','waiting');
            END IF;
          END IF;

        -- LinkedIn (todos os tipos) → Fase 2. Skip seguro em Fase 1.
        WHEN 'linkedin_visit','linkedin_invite','linkedin_message','linkedin_inmail',
             'linkedin_react_post','linkedin_comment_post','linkedin_reply_comment' THEN
          IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_fase2_not_implemented'); END IF;
          v_skipped := v_skipped + 1;

      END CASE;

    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'ob_tick: erro em enrollment % — % %', r_enr.id, SQLERRM, SQLSTATE;
      IF NOT p_dry_run THEN
        UPDATE public.ob_enrollments
          SET status='error', error_at=NOW(), error_reason=SQLERRM, next_run_at=NULL WHERE id=r_enr.id;
      END IF;
      v_errors := v_errors + 1;
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'processed', v_processed, 'would_send', v_would_send, 'dispatched', v_dispatched,
    'advanced', v_advanced, 'waiting', v_waiting, 'skipped', v_skipped,
    'skipped_cap', v_skipped_cap, 'no_secret', v_no_secret, 'out_of_window', v_out_of_window,
    'completed', v_completed, 'errors', v_errors,
    'secret_present', (v_ob_secret IS NOT NULL), 'dry_run', p_dry_run, 'ts', NOW()
  );
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_tick(BOOLEAN, INTEGER, BOOLEAN) FROM anon, authenticated, public;


-- ── ob_load_campaign() — round-robin sobre os email senders ativos ──
CREATE OR REPLACE FUNCTION public.ob_load_campaign(
  p_campaign_id UUID,
  p_lead_ids    UUID[],
  p_dry_run     BOOLEAN DEFAULT TRUE
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_lead_id     UUID;
  v_seq_id      UUID;
  v_first_step  UUID;
  v_email_pool  UUID[];
  v_li_pool     TEXT[];
  v_sender_email UUID;
  v_sender_li   TEXT;
  v_idx         INTEGER := 0;
  v_enrolled    INTEGER := 0;
  v_skipped     INTEGER := 0;
  v_errors      INTEGER := 0;
BEGIN
  SELECT id INTO v_seq_id FROM public.ob_sequences
   WHERE campaign_id=p_campaign_id AND is_active=TRUE ORDER BY version LIMIT 1;
  IF v_seq_id IS NULL THEN RAISE EXCEPTION 'Campanha % sem sequência ativa', p_campaign_id; END IF;

  SELECT id INTO v_first_step FROM public.ob_steps
   WHERE sequence_id=v_seq_id AND parent_step_id IS NULL AND is_active=TRUE
   ORDER BY sort_order ASC LIMIT 1;
  IF v_first_step IS NULL THEN RAISE EXCEPTION 'Sequência % sem steps', v_seq_id; END IF;

  -- Pools de senders ativos (round-robin)
  SELECT array_agg(cs.email_sender_id ORDER BY cs.id)
    INTO v_email_pool
  FROM public.ob_campaign_senders cs
  JOIN public.email_senders es ON es.id=cs.email_sender_id AND es.status='active'
  WHERE cs.campaign_id=p_campaign_id AND cs.is_active=TRUE AND cs.email_sender_id IS NOT NULL;

  SELECT array_agg(cs.linkedin_account_id ORDER BY cs.id)
    INTO v_li_pool
  FROM public.ob_campaign_senders cs
  WHERE cs.campaign_id=p_campaign_id AND cs.is_active=TRUE AND cs.linkedin_account_id IS NOT NULL;

  FOREACH v_lead_id IN ARRAY p_lead_ids LOOP
    BEGIN
      IF EXISTS (SELECT 1 FROM public.ob_enrollments
                 WHERE lead_id=v_lead_id AND campaign_id=p_campaign_id) THEN
        v_skipped := v_skipped + 1; CONTINUE;
      END IF;
      IF EXISTS (SELECT 1 FROM public.ob_leads
                 WHERE id=v_lead_id AND (do_not_contact OR hard_bounced OR unsubscribed)) THEN
        v_skipped := v_skipped + 1; CONTINUE;
      END IF;

      v_sender_email := CASE WHEN v_email_pool IS NULL THEN NULL
                        ELSE v_email_pool[(v_idx % array_length(v_email_pool,1)) + 1] END;
      v_sender_li    := CASE WHEN v_li_pool IS NULL THEN NULL
                        ELSE v_li_pool[(v_idx % array_length(v_li_pool,1)) + 1] END;

      IF NOT p_dry_run THEN
        WITH ins AS (
          INSERT INTO public.ob_enrollments(
            lead_id, campaign_id, sequence_id,
            assigned_email_sender_id, assigned_linkedin_account,
            status, next_step_id, next_run_at, launched_at)
          VALUES(v_lead_id, p_campaign_id, v_seq_id,
                 v_sender_email, v_sender_li,
                 'active', v_first_step, NOW(), NOW())
          RETURNING id, lead_id, campaign_id)
        INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, channel, event_type)
          SELECT id, lead_id, campaign_id, 'system', 'enrollment_started' FROM ins;
      END IF;

      v_enrolled := v_enrolled + 1;
      v_idx := v_idx + 1;
    EXCEPTION WHEN OTHERS THEN
      RAISE WARNING 'ob_load_campaign: erro no lead % — %', v_lead_id, SQLERRM;
      v_errors := v_errors + 1;
    END;
  END LOOP;

  RETURN jsonb_build_object(
    'enrolled', v_enrolled, 'skipped', v_skipped, 'errors', v_errors,
    'dry_run', p_dry_run, 'campaign_id', p_campaign_id, 'sequence_id', v_seq_id,
    'email_senders', COALESCE(array_length(v_email_pool,1),0));
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_load_campaign(UUID, UUID[], BOOLEAN) FROM anon, authenticated, public;
