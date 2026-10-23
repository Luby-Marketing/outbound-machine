-- ⚠️ SUPERADO em 22/10/2026 por `motor/ob_stop_on_reply_resposta_apos_fim.sql` (v3, aplicada pela Karime
--    no SQL Editor): a v3 tira `'completed'` da lista de status protegidos, para a resposta depois do fim
--    da cadência marcar `replied`. REAPLICAR ESTE ARQUIVO DESFAZ ESSA CORREÇÃO — só como rollback.
--    (Este espelho também diverge da migração f2a_a4 num comentário: "último" aqui, "ultimo" no banco.)
-- ob_stop_on_reply v2 — carimba email_outbox.replied_at + respeita ob_campaigns.stop_on_reply (Fase 2A / A.4)
-- APLICADO no nearsmart (pbvjsixlqnuzcnqahbxu) em 2026-09-04. COMPARTILHADA com LinkedIn: bloco step-aware
-- INALTERADO (a cordial stop_on_reply:false não encerra — regressão verde antes de aplicar).
CREATE OR REPLACE FUNCTION public.ob_stop_on_reply(
  p_enrollment_id uuid, p_reply_snippet text DEFAULT NULL, p_detection_method text DEFAULT 'imap')
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_enr public.ob_enrollments; v_no_stop boolean; v_campaign_stop boolean;
BEGIN
  -- step-aware LinkedIn (INALTERADO): último toque de MENSAGEM enviado com content.stop_on_reply=false
  SELECT (st.content->>'stop_on_reply') = 'false' INTO v_no_stop
  FROM public.li_outbox lo
  JOIN public.li_outbox_steps los ON los.outbox_id=lo.id
   AND los.action IN ('message','inmail') AND los.status='sent'
  JOIN public.ob_enrollments e ON e.id=lo.ob_enrollment_id
  JOIN public.ob_steps st ON st.sequence_id=e.sequence_id AND st.sort_order=los.step_no
  WHERE lo.ob_enrollment_id=p_enrollment_id
  ORDER BY los.step_no DESC LIMIT 1;

  -- NOVO: flag da campanha
  SELECT c.stop_on_reply INTO v_campaign_stop
  FROM public.ob_enrollments e JOIN public.ob_campaigns c ON c.id=e.campaign_id
  WHERE e.id=p_enrollment_id;

  -- NOVO: carimba replied_at no outbox (visibilidade; UPDATE de 0 linhas para enrollment LinkedIn)
  UPDATE public.email_outbox SET replied_at=now()
   WHERE ob_enrollment_id=p_enrollment_id AND replied_at IS NULL;

  IF COALESCE(v_no_stop, FALSE) OR COALESCE(v_campaign_stop, TRUE) = FALSE THEN
    INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
    SELECT p_enrollment_id, e.lead_id, e.campaign_id, e.current_step_id, 'system', 'reply_received_no_stop',
           jsonb_build_object('detection_method', p_detection_method, 'reply_snippet', LEFT(p_reply_snippet,500))
      FROM public.ob_enrollments e WHERE e.id=p_enrollment_id;
    RETURN FALSE;
  END IF;

  UPDATE public.ob_enrollments SET status='replied', replied_at=NOW(), next_run_at=NULL, next_step_id=NULL
  WHERE id=p_enrollment_id
    AND status NOT IN ('replied','bounced','completed','unsubscribed','do_not_contact','error')
  RETURNING * INTO v_enr;
  IF NOT FOUND THEN RETURN FALSE; END IF;

  INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  VALUES (p_enrollment_id, v_enr.lead_id, v_enr.campaign_id, v_enr.current_step_id, 'system',
          'enrollment_stopped_reply',
          jsonb_build_object('detection_method', p_detection_method, 'reply_snippet', LEFT(p_reply_snippet,500)));
  RETURN TRUE;
END;
$function$;
