-- ============================================================================
-- ROLLBACK — Fase 2A (nearsmart / pbvjsixlqnuzcnqahbxu)
-- Pre-images capturados via pg_get_functiondef em 2026-09-04, ANTES da aplicação.
-- Edge: rollback = redeploy da v22 (corpo v22 preservado no histórico de versões da função).
-- ============================================================================

-- A.1 — remove o classificador
DROP FUNCTION IF EXISTS public.ob_classify_inbound(text,jsonb,text,text);

-- A.3 — remove a RPC de inbound
DROP FUNCTION IF EXISTS public.ob_register_inbound(text,text,text,jsonb,text,text,text,text,text);

-- A.2 — restaura o match legado (seq scan por provider_message_id) + dropa os índices
CREATE OR REPLACE FUNCTION public.ob_match_reply_by_message_id(p_message_id text)
 RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
  SELECT o.ob_enrollment_id
  FROM public.email_outbox o
  CROSS JOIN LATERAL (
    SELECT split_part(trim(both '<>' from o.provider_message_id), '@', 1) AS local_part
  ) x
  WHERE o.provider_message_id IS NOT NULL
    AND o.ob_enrollment_id IS NOT NULL
    AND length(x.local_part) > 12
    AND position(x.local_part in coalesce(p_message_id,'')) > 0
  ORDER BY o.sent_at DESC NULLS LAST
  LIMIT 1;
$function$;

-- CONCURRENTLY: rodar soltos, fora de transação
-- DROP INDEX CONCURRENTLY IF EXISTS public.ux_email_outbox_message_id_header;
-- DROP INDEX CONCURRENTLY IF EXISTS public.ix_email_outbox_lead_email_sent;

-- A.4 — restaura o stop_on_reply anterior (sem replied_at no outbox, sem flag da campanha)
CREATE OR REPLACE FUNCTION public.ob_stop_on_reply(p_enrollment_id uuid, p_reply_snippet text DEFAULT NULL::text, p_detection_method text DEFAULT 'imap'::text)
 RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  v_enr     public.ob_enrollments;
  v_no_stop boolean;
BEGIN
  SELECT (st.content->>'stop_on_reply') = 'false'
    INTO v_no_stop
    FROM public.li_outbox lo
    JOIN public.li_outbox_steps los
      ON los.outbox_id = lo.id
     AND los.action IN ('message','inmail')
     AND los.status = 'sent'
    JOIN public.ob_enrollments e ON e.id = lo.ob_enrollment_id
    JOIN public.ob_steps st
      ON st.sequence_id = e.sequence_id
     AND st.sort_order  = los.step_no
   WHERE lo.ob_enrollment_id = p_enrollment_id
   ORDER BY los.step_no DESC
   LIMIT 1;

  IF COALESCE(v_no_stop, FALSE) THEN
    INSERT INTO public.ob_activities(
      enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
    SELECT p_enrollment_id, e.lead_id, e.campaign_id, e.current_step_id, 'system', 'reply_received_no_stop',
           jsonb_build_object('detection_method', p_detection_method, 'reply_snippet', LEFT(p_reply_snippet, 500))
      FROM public.ob_enrollments e WHERE e.id = p_enrollment_id;
    RETURN FALSE;
  END IF;

  UPDATE public.ob_enrollments SET
    status='replied', replied_at=NOW(), next_run_at=NULL, next_step_id=NULL
  WHERE id = p_enrollment_id
    AND status NOT IN ('replied','bounced','completed','unsubscribed','do_not_contact','error')
  RETURNING * INTO v_enr;
  IF NOT FOUND THEN RETURN FALSE; END IF;

  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  VALUES (p_enrollment_id, v_enr.lead_id, v_enr.campaign_id,
          v_enr.current_step_id, 'system', 'enrollment_stopped_reply',
          jsonb_build_object('detection_method', p_detection_method,
                             'reply_snippet', LEFT(p_reply_snippet, 500)));
  RETURN TRUE;
END;
$function$;
