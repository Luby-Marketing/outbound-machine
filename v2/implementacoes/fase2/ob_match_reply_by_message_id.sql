-- ob_match_reply_by_message_id v2 — match exato O(1) por message_id_header + fallback legado (Fase 2A / A.2)
-- APLICADO no nearsmart (pbvjsixlqnuzcnqahbxu) em 2026-09-04. Depende dos índices (email_outbox_indexes_fase2A.sql).
-- Fallback legado por provider_message_id PRESERVADO (a maioria dos inbounds reais casa por ele, @amazonses).
CREATE OR REPLACE FUNCTION public.ob_match_reply_by_message_id(p_message_id text)
RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE v_enr uuid;
BEGIN
  -- 1) match EXATO O(1) pelo message_id_header (equality no índice único)
  SELECT o.ob_enrollment_id INTO v_enr
  FROM public.email_outbox o
  WHERE o.ob_enrollment_id IS NOT NULL
    AND o.message_id_header IN (
      SELECT m[1] FROM regexp_matches(coalesce(p_message_id,''), '<[^>]+>', 'g') AS m)
  ORDER BY o.sent_at DESC NULLS LAST LIMIT 1;
  IF v_enr IS NOT NULL THEN RETURN v_enr; END IF;

  -- 2) fallback legado: parte local do provider_message_id (comportamento antigo)
  SELECT o.ob_enrollment_id INTO v_enr
  FROM public.email_outbox o
  CROSS JOIN LATERAL (SELECT split_part(trim(both '<>' from o.provider_message_id),'@',1) AS lp) x
  WHERE o.provider_message_id IS NOT NULL AND o.ob_enrollment_id IS NOT NULL
    AND length(x.lp) > 12 AND position(x.lp in coalesce(p_message_id,'')) > 0
  ORDER BY o.sent_at DESC NULLS LAST LIMIT 1;
  RETURN v_enr;
END;
$function$;
