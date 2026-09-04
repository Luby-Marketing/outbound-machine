-- ob_register_inbound — RPC transacional de inbound: classifica -> casa -> decide por classe -> grava (Fase 2A / A.3)
-- APLICADO no nearsmart (pbvjsixlqnuzcnqahbxu) em 2026-09-04.
-- 2 correções vs. spec original: (1) escalares no lugar de RECORD v_e/v_lead (RECORD não-atribuído quebrava
-- a RPC em todo inbound NÃO-casado); (2) reason='unsubscribe' (o CHECK ob_suppression_reason_check rejeita
-- 'inbound_unsubscribe'). Só a classe 'human' casada chama ob_stop_on_reply.
CREATE OR REPLACE FUNCTION public.ob_register_inbound(
  p_from text, p_to text, p_subject text, p_headers jsonb,
  p_body_text text, p_body_html text,
  p_in_reply_to text, p_references text, p_resend_msg_id text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE
  v_class text; v_enr uuid; v_stopped boolean := false; v_suppressed boolean := false;
  v_refhay text; v_reply_key text; v_camp_name text;
  v_e_campaign_id uuid; v_e_lead_id uuid;
  v_lead_id uuid; v_lead_pid uuid; v_lead_first text; v_lead_last text;
  v_lead_email text; v_lead_company text; v_lead_li text;
BEGIN
  v_class   := public.ob_classify_inbound(p_subject, p_headers, p_body_text, p_from);
  v_refhay  := trim(coalesce(p_in_reply_to,'') || ' ' || coalesce(p_references,''));
  v_reply_key := 'email:resend:' || coalesce(p_resend_msg_id, md5(coalesce(p_from,'')||coalesce(p_subject,'')||now()::text));

  IF v_refhay <> '' THEN v_enr := public.ob_match_reply_by_message_id(v_refhay); END IF;
  IF v_enr IS NULL AND p_from <> '' THEN v_enr := public.ob_match_reply_enrollment(lower(p_from)); END IF;

  -- descadastro: suprime sempre; encerra o enrollment se casou
  IF v_class = 'unsubscribe_request' THEN
    INSERT INTO public.ob_suppression(type, value, reason)
    VALUES ('email', lower(p_from), 'unsubscribe')          -- CHECK ob_suppression_reason_check
    ON CONFLICT DO NOTHING;
    v_suppressed := true;
    IF v_enr IS NOT NULL THEN
      UPDATE public.ob_enrollments
         SET status='unsubscribed', next_run_at=NULL, next_step_id=NULL
       WHERE id=v_enr AND status NOT IN ('unsubscribed','completed','bounced','error');
    END IF;
  END IF;

  -- resposta HUMANA: encerra a cadência
  IF v_class = 'human' AND v_enr IS NOT NULL THEN
    v_stopped := public.ob_stop_on_reply(v_enr, LEFT(p_subject,200), 'webhook_email');
  END IF;

  -- bounce_report: dedup contra o evento oficial (resend-webhook) — só registra, não para

  -- registra no inbox (reply_type = a CLASSE). auto_reply/bounce_report também entram (mesmo não casados).
  IF v_enr IS NOT NULL THEN
    SELECT e.lead_id, e.campaign_id INTO v_e_lead_id, v_e_campaign_id
      FROM public.ob_enrollments e WHERE e.id=v_enr;
    SELECT name INTO v_camp_name FROM public.ob_campaigns WHERE id=v_e_campaign_id;
    SELECT l.id, l.people_id, l.first_name, l.last_name, l.email, l.company, l.linkedin_url
      INTO v_lead_id, v_lead_pid, v_lead_first, v_lead_last, v_lead_email, v_lead_company, v_lead_li
      FROM public.ob_leads l WHERE l.id=v_e_lead_id;
  END IF;

  INSERT INTO public.messages_received(
    reply_key, channel, ob_enrollment_id, campaign_id, campaign_name,
    lead_id, contact_id, first_name, last_name, email, company, linkedin_url,
    reply_subject, reply_type, reply_at, reply_message_text, reply_message_html, approach_type, updated_at)
  VALUES (
    v_reply_key, 'email', v_enr, v_e_campaign_id, v_camp_name,
    v_lead_id, v_lead_pid, v_lead_first, v_lead_last,
    coalesce(nullif(p_from,''), v_lead_email), v_lead_company, v_lead_li,
    p_subject, v_class, now(),
    left(coalesce(p_body_text, p_body_html),4000), p_body_html, 'email', now())
  ON CONFLICT (reply_key) DO NOTHING;

  RETURN jsonb_build_object('class', v_class, 'matched', v_enr IS NOT NULL,
    'enrollment_id', v_enr, 'stopped', v_stopped, 'suppressed', v_suppressed, 'reply_key', v_reply_key);
END;
$function$;
REVOKE ALL ON FUNCTION public.ob_register_inbound(text,text,text,jsonb,text,text,text,text,text) FROM anon, authenticated, PUBLIC;
GRANT EXECUTE ON FUNCTION public.ob_register_inbound(text,text,text,jsonb,text,text,text,text,text) TO service_role;
