-- ob_classify_inbound — classificador puro de inbound de e-mail (Fase 2A / A.1)
-- APLICADO no nearsmart (pbvjsixlqnuzcnqahbxu) em 2026-09-04. IMMUTABLE, política de dúvida = 'human'.
-- Nota: `SET search_path TO 'public'` acrescentado na aplicação (molde do motor; zera advisor de segurança).
CREATE OR REPLACE FUNCTION public.ob_classify_inbound(
  p_subject text, p_headers jsonb, p_body text, p_from text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public' AS $function$
  WITH h AS (
    SELECT lower(coalesce(p_headers->>'auto-submitted',''))     AS auto_submitted,
           lower(coalesce(p_headers->>'x-autoreply',''))        AS x_autoreply,
           lower(coalesce(p_headers->>'x-autorespond',''))      AS x_autorespond,
           lower(coalesce(p_headers->>'precedence',''))         AS precedence,
           lower(coalesce(p_headers->>'return-path',''))        AS return_path,
           lower(coalesce(p_headers->>'content-type',''))       AS content_type,
           lower(coalesce(p_headers->>'x-failed-recipients','')) AS x_failed,
           lower(coalesce(p_subject,'')) AS subj,
           lower(coalesce(p_body,''))    AS body,
           lower(coalesce(p_from,''))    AS frm)
  SELECT CASE
    WHEN h.content_type LIKE '%multipart/report%'
      OR h.frm LIKE 'mailer-daemon@%' OR h.frm LIKE 'postmaster@%'
      OR h.x_failed <> '' OR h.return_path = '<>'
      THEN 'bounce_report'
    WHEN h.auto_submitted LIKE 'auto-%'
      OR h.x_autoreply <> '' OR h.x_autorespond <> ''
      OR h.precedence IN ('bulk','auto_reply','junk','list')
      THEN 'auto_reply'
    WHEN h.subj ~ '(automatic reply|auto[- ]?reply|autoreply|out of (the )?office|on vacation|away from|o\.o\.o|ooo|resposta autom|ausência|ausencia|de férias|de ferias|estou fora|fora do escrit|abwesen|réponse automatique|absence du bureau|respuesta autom|fuera de la oficina)'
      THEN 'auto_reply'
    WHEN h.subj ~ '(unsubscribe|opt[- ]?out|remove me|descadastr|remover|cancelar inscri)'
      OR h.body ~ '(unsubscribe me|please remove me|opt me out|remova meu|não quero receber|nao quero receber|descadastr)'
      THEN 'unsubscribe_request'
    ELSE 'human'
  END FROM h;
$function$;
REVOKE ALL ON FUNCTION public.ob_classify_inbound(text,jsonb,text,text) FROM anon, authenticated, PUBLIC;
GRANT EXECUTE ON FUNCTION public.ob_classify_inbound(text,jsonb,text,text) TO service_role;
