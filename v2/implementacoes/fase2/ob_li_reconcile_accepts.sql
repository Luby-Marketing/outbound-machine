-- ═══════════════════════════════════════════════════════════════════════════
-- ob_li_reconcile_accepts  (aplicada 2026-07-27 no nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- 2e — REDE DE SEGURANÇA p/ ACEITE de convite no LinkedIn (fallback do webhook new_relation).
--
-- BUG: o aceite do convite depende 100% do webhook `new_relation` da Unipile setar
-- li_outbox.connection_accepted_at. Se o webhook falhar/perder o evento, o step de
-- mensagem fica esperando (gate `connection_sent_at NOT NULL AND connection_accepted_at NULL`)
-- e o lead — que JÁ ACEITOU (lead quente) — nunca recebe a cordial/oferta; expira em 30d.
-- Medido na 1ª rodada real: 5 aceites perdidos (Millena 3, Amanda 1, Marine 1).
--
-- DESENHO GENTIL (evita ToS): a detecção NÃO usa view-de-perfil (GET /users/{id}). O poll
-- lista as PRÓPRIAS conexões da conta (GET /users/relations — ação normal, baixo risco) na
-- edge `unipile-accept-reconcile`, e passa as relações [{m:member_id, t:epoch_ms}] p/ este RPC,
-- que casa member_id == li_outbox.provider_id (validado: 23/23 aceites do Wagner batem).
--
-- Esta função é o NÚCLEO testável: casa contra os PENDENTES da conta, marca o aceite com a
-- data REAL (relation.created_at → timing correto do D+1), acelera o enrollment (= o que o
-- webhook faz) e loga proveniência `li_accept_reconciled`. IDEMPOTENTE com o webhook
-- (guard `connection_accepted_at IS NULL`; quem marcar primeiro vence, o outro no-op).
-- Testado E2E em transação revertida (dry/real/idempotência/não-match): PASS.
CREATE OR REPLACE FUNCTION public.ob_li_reconcile_accepts(
  p_account_id text, p_relations jsonb, p_dry_run boolean DEFAULT true
) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $fn$
DECLARE v_matched int := 0; v_accepted int := 0; r RECORD;
BEGIN
  FOR r IN
    WITH rel AS (
      SELECT (x->>'m') AS member_id, to_timestamp((x->>'t')::bigint/1000.0) AS accepted_at
      FROM jsonb_array_elements(COALESCE(p_relations,'[]'::jsonb)) x
      WHERE (x->>'m') IS NOT NULL
    )
    SELECT o.id AS outbox_id, o.ob_enrollment_id, rel.accepted_at
    FROM public.li_outbox o
    JOIN rel ON rel.member_id = o.provider_id
    WHERE o.unipile_account_id = p_account_id
      AND o.connection_sent_at IS NOT NULL
      AND o.connection_accepted_at IS NULL
      AND o.ob_enrollment_id IS NOT NULL
  LOOP
    v_matched := v_matched + 1;
    IF NOT p_dry_run THEN
      UPDATE public.li_outbox
        SET connection_accepted_at = COALESCE(r.accepted_at, NOW()), status='li_running', updated_at=NOW()
      WHERE id = r.outbox_id AND connection_accepted_at IS NULL;
      IF FOUND THEN
        UPDATE public.ob_enrollments SET next_run_at = NOW()
          WHERE id = r.ob_enrollment_id AND status IN ('active','waiting');
        INSERT INTO public.ob_activities(enrollment_id, lead_id, campaign_id, channel, event_type, payload)
        SELECT e.id, e.lead_id, e.campaign_id, 'linkedin', 'li_accept_reconciled',
               jsonb_build_object('account', p_account_id, 'accepted_at', r.accepted_at, 'source','relations_poll')
        FROM public.ob_enrollments e WHERE e.id = r.ob_enrollment_id;
        v_accepted := v_accepted + 1;
      END IF;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('account', p_account_id, 'matched', v_matched, 'accepted', v_accepted, 'dry_run', p_dry_run);
END;
$fn$;
REVOKE ALL ON FUNCTION public.ob_li_reconcile_accepts(text, jsonb, boolean) FROM anon, authenticated, PUBLIC;
GRANT EXECUTE ON FUNCTION public.ob_li_reconcile_accepts(text, jsonb, boolean) TO service_role;

-- ── CRON (aplicado à parte via cron.schedule) ──────────────────────────────
-- jobname ob_li_accept_reconcile, schedule '0 */6 * * 1-5' (a cada 6h, dias úteis), chama a
-- edge unipile-accept-reconcile (dry_run=false) lendo LI_PUSH_SECRET do Vault.
-- select cron.schedule('ob_li_accept_reconcile', '0 */6 * * 1-5', $cron$
--   select net.http_post(
--     url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-accept-reconcile',
--     headers := jsonb_build_object('Content-Type','application/json','x-li-secret',
--                (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET')),
--     body := jsonb_build_object('dry_run', false), timeout_milliseconds := 120000);
-- $cron$);
