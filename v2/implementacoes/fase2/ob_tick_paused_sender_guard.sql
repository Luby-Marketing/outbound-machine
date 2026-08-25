-- ═══════════════════════════════════════════════════════════════════════════
-- ob_tick_paused_sender_guard  (aplicada 2026-07-27 no nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- Item tier-a do card "Luby multichannel machine": GUARD DE RUNTIME p/ sender órfão.
--
-- BUG (latente; 0 órfãos no momento da correção): quando o sender atribuído a um
-- enrollment é DESATIVADO depois da carga, o enrollment virava ÓRFÃO em loop silencioso:
--   • LinkedIn: ob_li_budget tem `WHERE s.active` ⇒ conta inativa devolve budget NULL
--     ⇒ ramo do invite cai em skipped_cap e adia de 3h em 3h PARA SEMPRE.
--   • E-mail: ob_email_reserve devolve 'inactive'/'not_found', mas o ob_tick jogava isso
--     no MESMO balde do 'cap' ⇒ adiava 1 dia PARA SEMPRE.
-- O loader (ob_load_campaign) já fora blindado na CARGA; faltava o guard em RUNTIME.
--
-- SOLUÇÃO (park + auto-resume + remanejar):
--   (0) status novo 'paused_sender' no CHECK de ob_enrollments.
--   (1) índice parcial p/ o auto-resume ficar barato.
--   (2) view ob_paused_sender_enrollments (visibilidade/alerta; travada em service_role).
--   (3) RPC ob_reassign_paused_senders (remanejar p/ remoção PERMANENTE; travada em service_role).
--   (4) patch do ob_tick (técnica segura pg_get_functiondef+replace c/ trava presença+unicidade):
--         • guard LinkedIn: conta atribuída não-ATIVA ⇒ estaciona (paused_sender), não loop 3h.
--         • guard e-mail:   sender atribuído não-'active' ⇒ estaciona, não adia 1 dia.
--         • prólogo auto-resume: despausa quem teve o sender de volta ATIVO (caso comum:
--           conta suspensa temporariamente e reativada — resolve sozinho).
--         • contador `paused_sender` no retorno JSON.
--
-- POR QUE park+resume (e não auto-remanejar no tick): desativação quase sempre é
-- temporária (warm-up/suspensão) ⇒ o certo é PAUSAR e RETOMAR, não jogar o lead
-- (e, no LinkedIn, o vínculo do convite) em outra conta. Remanejar = operação
-- DELIBERADA (o RPC), e no LinkedIn só se o convite ainda NÃO saiu.
--
-- TESTE: E2E em transação revertida (patch do tick: park e-mail/LinkedIn + auto-resume
-- dos dois; RPC: dry-run não-muta + real reatribui e-mail e LinkedIn-não-enviado e
-- MANTÉM parkeado o LinkedIn-já-enviado). PASS em tudo, zero envio, produção intacta.
-- ═══════════════════════════════════════════════════════════════════════════

-- (0) CHECK aceita o status novo
ALTER TABLE public.ob_enrollments DROP CONSTRAINT ob_enrollments_status_check;
ALTER TABLE public.ob_enrollments ADD CONSTRAINT ob_enrollments_status_check
  CHECK (status = ANY (ARRAY['enrolled','active','waiting','completed','replied','bounced',
                             'unsubscribed','do_not_contact','error','expired','paused_sender']));

-- (1) índice parcial
CREATE INDEX IF NOT EXISTS idx_ob_enrollments_paused_sender
  ON public.ob_enrollments (error_reason)
  WHERE status = 'paused_sender';

-- (2) view de visibilidade/alerta
CREATE OR REPLACE VIEW public.ob_paused_sender_enrollments AS
SELECT
  e.id                          AS enrollment_id,
  e.campaign_id,
  c.name                        AS campaign_name,
  CASE e.error_reason
    WHEN 'email_sender_inactive'    THEN 'email'
    WHEN 'linkedin_sender_inactive' THEN 'linkedin'
    ELSE 'unknown'
  END                           AS channel,
  e.error_at                    AS paused_at,
  e.assigned_email_sender_id,
  es.from_email                 AS email_sender,
  es.status                     AS email_sender_status,
  e.assigned_linkedin_account,
  ls.display_name               AS linkedin_sender,
  ls.active                     AS linkedin_sender_active,
  EXISTS (
    SELECT 1 FROM public.ob_campaign_senders cs
    JOIN public.email_senders es2 ON es2.id = cs.email_sender_id AND es2.status = 'active'
    WHERE cs.campaign_id = e.campaign_id AND cs.is_active AND cs.email_sender_id IS NOT NULL
      AND cs.email_sender_id IS DISTINCT FROM e.assigned_email_sender_id
  )                             AS has_active_email_replacement,
  EXISTS (
    SELECT 1 FROM public.ob_campaign_senders cs
    JOIN public.li_senders s2 ON s2.unipile_account_id = cs.linkedin_account_id AND s2.active
    WHERE cs.campaign_id = e.campaign_id AND cs.is_active AND cs.linkedin_account_id IS NOT NULL
      AND cs.linkedin_account_id IS DISTINCT FROM e.assigned_linkedin_account
  )                             AS has_active_linkedin_replacement
FROM public.ob_enrollments e
LEFT JOIN public.ob_campaigns  c  ON c.id  = e.campaign_id
LEFT JOIN public.email_senders es ON es.id = e.assigned_email_sender_id
LEFT JOIN public.li_senders    ls ON ls.unipile_account_id = e.assigned_linkedin_account
WHERE e.status = 'paused_sender';
REVOKE ALL ON public.ob_paused_sender_enrollments FROM anon, authenticated, PUBLIC;
GRANT SELECT ON public.ob_paused_sender_enrollments TO service_role;

-- (3) RPC de remanejar (remoção PERMANENTE de sender). E-mail sempre; LinkedIn só se o
--     convite ainda NÃO saiu (connection_sent_at IS NULL) — se saiu, o vínculo é da conta
--     morta e mandar msg de outra conta seria estranho ⇒ mantém parkeado. Menor carga primeiro.
CREATE OR REPLACE FUNCTION public.ob_reassign_paused_senders(
  p_campaign_id uuid DEFAULT NULL,
  p_dry_run     boolean DEFAULT true
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  r RECORD; v_new_email uuid; v_new_li text;
  v_reassigned_em int := 0; v_reassigned_li int := 0; v_blocked int := 0; v_li_sent_kept int := 0;
BEGIN
  FOR r IN
    SELECT e.* FROM public.ob_enrollments e
    WHERE e.status = 'paused_sender' AND (p_campaign_id IS NULL OR e.campaign_id = p_campaign_id)
    FOR UPDATE SKIP LOCKED
  LOOP
    IF r.error_reason = 'email_sender_inactive' THEN
      SELECT cs.email_sender_id INTO v_new_email
      FROM public.ob_campaign_senders cs
      JOIN public.email_senders es ON es.id = cs.email_sender_id AND es.status = 'active'
      WHERE cs.campaign_id = r.campaign_id AND cs.is_active AND cs.email_sender_id IS NOT NULL
        AND cs.email_sender_id IS DISTINCT FROM r.assigned_email_sender_id
      ORDER BY (SELECT count(*) FROM public.ob_enrollments e2
                WHERE e2.assigned_email_sender_id = cs.email_sender_id AND e2.status IN ('active','waiting')) ASC, cs.id
      LIMIT 1;
      IF v_new_email IS NOT NULL THEN
        IF NOT p_dry_run THEN
          UPDATE public.ob_enrollments SET assigned_email_sender_id=v_new_email, status='active',
                 next_run_at=NOW(), error_reason=NULL, error_at=NULL WHERE id=r.id;
          INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,payload)
            VALUES(r.id,r.lead_id,r.campaign_id,'system','enrollment_sender_reassigned',
                   jsonb_build_object('channel','email','from',r.assigned_email_sender_id,'to',v_new_email));
        END IF;
        v_reassigned_em := v_reassigned_em + 1;
      ELSE v_blocked := v_blocked + 1; END IF;
    ELSIF r.error_reason = 'linkedin_sender_inactive' THEN
      IF EXISTS (SELECT 1 FROM public.li_outbox o WHERE o.ob_enrollment_id=r.id AND o.connection_sent_at IS NOT NULL) THEN
        v_li_sent_kept := v_li_sent_kept + 1; CONTINUE;
      END IF;
      SELECT cs.linkedin_account_id INTO v_new_li
      FROM public.ob_campaign_senders cs
      JOIN public.li_senders s ON s.unipile_account_id = cs.linkedin_account_id AND s.active
      WHERE cs.campaign_id = r.campaign_id AND cs.is_active AND cs.linkedin_account_id IS NOT NULL
        AND cs.linkedin_account_id IS DISTINCT FROM r.assigned_linkedin_account
      ORDER BY (SELECT count(*) FROM public.ob_enrollments e2
                WHERE e2.assigned_linkedin_account = cs.linkedin_account_id AND e2.status IN ('active','waiting')) ASC, cs.linkedin_account_id
      LIMIT 1;
      IF v_new_li IS NOT NULL THEN
        IF NOT p_dry_run THEN
          UPDATE public.li_outbox SET unipile_account_id=v_new_li, network_distance=NULL, updated_at=NOW()
            WHERE ob_enrollment_id=r.id AND connection_sent_at IS NULL;
          UPDATE public.ob_enrollments SET assigned_linkedin_account=v_new_li, status='active',
                 next_run_at=NOW(), error_reason=NULL, error_at=NULL WHERE id=r.id;
          INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,payload)
            VALUES(r.id,r.lead_id,r.campaign_id,'system','enrollment_sender_reassigned',
                   jsonb_build_object('channel','linkedin','from',r.assigned_linkedin_account,'to',v_new_li));
        END IF;
        v_reassigned_li := v_reassigned_li + 1;
      ELSE v_blocked := v_blocked + 1; END IF;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('reassigned_email',v_reassigned_em,'reassigned_linkedin',v_reassigned_li,
    'still_blocked_no_replacement',v_blocked,'linkedin_invite_already_sent_kept_paused',v_li_sent_kept,
    'dry_run',p_dry_run,'campaign_id',p_campaign_id);
END;
$function$;
-- ⚠️ default privileges do Supabase concedem EXECUTE a anon/authenticated em função nova;
--    REVOKE FROM PUBLIC NÃO basta (foi o buraco do ob_tp_pilot_stop). Revogar dos roles:
REVOKE ALL ON FUNCTION public.ob_reassign_paused_senders(uuid, boolean) FROM anon, authenticated, PUBLIC;
GRANT EXECUTE ON FUNCTION public.ob_reassign_paused_senders(uuid, boolean) TO service_role;

-- (4) PATCH do ob_tick pela técnica segura (pg_get_functiondef + replace com trava)
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.ob_tick(boolean, integer, boolean, text[])'::regprocedure);
  v_new text;
  a_decl text := $blk$  v_out_of_window INTEGER := 0;$blk$;
  a_prol text := $blk$  -- Fair queuing: round-robin ENTRE campanhas, FIFO DENTRO de cada uma.$blk$;
  a_li   text := $blk$          -- janela por mercado do sender (li_market_config); fora → poll$blk$;
  a_em   text := $blk$          v_found_outbox := TRUE;$blk$;
  a_ret  text := $blk$'deferred_interval', v_deferred,$blk$;
  b_prol text := $blk$  IF NOT p_dry_run THEN
    UPDATE public.ob_enrollments e
      SET status='active', next_run_at=NOW(), error_reason=NULL, error_at=NULL
    WHERE e.status='paused_sender'
      AND (
        (e.error_reason='email_sender_inactive'
         AND EXISTS (SELECT 1 FROM public.email_senders es
                     WHERE es.id=e.assigned_email_sender_id AND es.status='active'))
        OR
        (e.error_reason='linkedin_sender_inactive'
         AND EXISTS (SELECT 1 FROM public.li_senders s
                     WHERE s.unipile_account_id=e.assigned_linkedin_account AND s.active))
      );
  END IF;

$blk$;
  b_li text := $blk$          IF NOT EXISTS (SELECT 1 FROM public.li_senders s
                         WHERE s.unipile_account_id=v_li_account AND s.active) THEN
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments
                SET status='paused_sender', error_at=NOW(),
                    error_reason='linkedin_sender_inactive', next_run_at=NULL WHERE id=r_enr.id;
              INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
                VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'linkedin','enrollment_paused_sender_inactive',r_step.id,
                       jsonb_build_object('account',v_li_account));
            END IF;
            v_paused_sender := v_paused_sender + 1; CONTINUE;
          END IF;

$blk$;
  b_em text := $blk$          IF NOT EXISTS (SELECT 1 FROM public.email_senders es
                         WHERE es.id=r_enr.assigned_email_sender_id AND es.status='active') THEN
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments
                SET status='paused_sender', error_at=NOW(),
                    error_reason='email_sender_inactive', next_run_at=NULL WHERE id=r_enr.id;
              INSERT INTO public.ob_activities(enrollment_id,lead_id,campaign_id,channel,event_type,step_id,payload)
                VALUES(r_enr.id,r_enr.lead_id,r_enr.campaign_id,'email','enrollment_paused_sender_inactive',r_step.id,
                       jsonb_build_object('sender_id',r_enr.assigned_email_sender_id));
            END IF;
            v_paused_sender := v_paused_sender + 1; CONTINUE;
          END IF;

$blk$;
BEGIN
  IF (length(v_def)-length(replace(v_def,a_decl,'')))/length(a_decl) <> 1 THEN RAISE EXCEPTION 'ancora A (decl) ausente/nao-unica'; END IF;
  IF (length(v_def)-length(replace(v_def,a_prol,'')))/length(a_prol) <> 1 THEN RAISE EXCEPTION 'ancora B (prologo) ausente/nao-unica'; END IF;
  IF (length(v_def)-length(replace(v_def,a_li,'')))/length(a_li)   <> 1 THEN RAISE EXCEPTION 'ancora C (guard linkedin) ausente/nao-unica'; END IF;
  IF (length(v_def)-length(replace(v_def,a_em,'')))/length(a_em)   <> 1 THEN RAISE EXCEPTION 'ancora D (guard email) ausente/nao-unica'; END IF;
  IF (length(v_def)-length(replace(v_def,a_ret,'')))/length(a_ret) <> 1 THEN RAISE EXCEPTION 'ancora E (return) ausente/nao-unica'; END IF;
  v_new := v_def;
  v_new := replace(v_new, a_decl, a_decl || E'\n  v_paused_sender INTEGER := 0;');
  v_new := replace(v_new, a_prol, b_prol || a_prol);
  v_new := replace(v_new, a_li,   b_li   || a_li);
  v_new := replace(v_new, a_em,   b_em   || a_em);
  v_new := replace(v_new, a_ret,  a_ret  || $blk$ 'paused_sender', v_paused_sender,$blk$);
  IF v_new = v_def THEN RAISE EXCEPTION 'patch nao alterou o texto'; END IF;
  IF position('CREATE OR REPLACE FUNCTION public.ob_tick(p_dry_run boolean' IN v_new) = 0 THEN
    RAISE EXCEPTION 'assinatura da funcao mudou inesperadamente'; END IF;
  EXECUTE v_new;
END
$mig$;
