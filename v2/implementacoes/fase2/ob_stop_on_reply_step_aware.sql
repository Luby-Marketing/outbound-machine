-- Migration: ob_stop_on_reply_step_aware
-- Aplicada no nearsmart (pbvjsixlqnuzcnqahbxu) em 13/07/2026.
--
-- PROBLEMA (achado no piloto da Talent Pool):
--   O `ob_stop_on_reply` interrompia a cadência em QUALQUER resposta.
--   Na cadência de 3 toques (convite seco -> cordial fixa D+1 -> oferta IA D+2),
--   quem respondia algo simpático à CORDIAL (ex.: "Likewise") era parado e
--   NUNCA recebia a oferta -- ou seja, perdíamos o lead justamente por engajar.
--
-- SOLUÇÃO (flag por STEP, sem redeploy de Edge Function):
--   (1) O step da cordial ganha `content.stop_on_reply = false`.
--   (2) O `ob_stop_on_reply` passa a olhar o ÚLTIMO toque de MENSAGEM ENVIADO do
--       enrollment (li_outbox_steps: action IN message/inmail + status='sent', maior
--       step_no, mapeado a ob_steps.sort_order via ob_enrollments.sequence_id).
--       Se esse step tiver stop_on_reply=false -> loga `reply_received_no_stop` e
--       NÃO interrompe (a oferta ainda sai). Sem a flag (oferta, e-mail, qualquer
--       outro) -> comportamento ORIGINAL (para na resposta).
--
-- POR QUE SÓ SQL (nada de Edge):
--   - O `unipile-webhook` chama SOMENTE a RPC `ob_stop_on_reply` p/ parar o enrollment
--     (não escreve status direto) -> é o único ponto de parada.
--   - O `ob_tick` NÃO tem nenhuma referência a `li_replied` (0 ocorrências) -> o
--     `li_outbox.status='li_replied'` que o webhook grava NÃO bloqueia o envio.
--   - A idempotência de mensagem do `unipile-push` v18 é POR STEP
--     (`if (step?.status === 'sent')` no li_outbox_steps), não olha li_outbox.status.
--   => Logo, destravar o enrollment é suficiente p/ a oferta sair.

-- 1) Toque cordial (sort_order 1) vira "não-interrompe".
--    (id do step na campanha Talent Pool US; ajuste p/ outras campanhas)
UPDATE public.ob_steps
   SET content = content || '{"stop_on_reply": false}'::jsonb, updated_at = NOW()
 WHERE id = '6e083e33-cfef-43d7-8e7e-5864ed983e30';

-- 2) ob_stop_on_reply passa a respeitar a flag do último toque de mensagem ENVIADO.
CREATE OR REPLACE FUNCTION public.ob_stop_on_reply(
  p_enrollment_id uuid, p_reply_snippet text DEFAULT NULL::text, p_detection_method text DEFAULT 'imap'::text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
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

-- VALIDAÇÃO (rodada após aplicar):
--   enrollment que respondeu na CORDIAL  (último msg step = 1) -> gate = true  (NÃO para) OK
--   enrollments que completaram a oferta (último msg step = 2) -> gate = false (PARA)     OK
