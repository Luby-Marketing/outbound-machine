-- Migration: ob_load_campaign_active_and_weighted_pool
-- Aplicada no nearsmart (pbvjsixlqnuzcnqahbxu) em 14/07/2026.
--
-- PROBLEMA 1 (risco de lead ÓRFÃO, silencioso):
--   O pool de senders LinkedIn era montado lendo SÓ `ob_campaign_senders.is_active`,
--   sem checar `li_senders.active`. Se um sender do pool estiver inativo no li_senders,
--   o `ob_li_budget` (que tem `WHERE s.active`) NÃO retorna linha -> budget vira NULL ->
--   o `ob_tick` cai em `skipped_cap` e adia de 3h em 3h PARA SEMPRE. Os leads atribuídos
--   a ele nunca são contatados, e nada grita.
--
-- PROBLEMA 2 (capacidade desperdiçada):
--   O round-robin era CEGO à capacidade: distribuía igualmente entre os N senders.
--   Na Talent Pool o Wagner tem 3x o cap das specialists (30/dia, 100/semana vs 10/50),
--   mas recebia 1/5 dos leads -> esvaziava a fila dele em ~2 dias e ficava OCIOSO,
--   enquanto as specialists seguravam ~264 leads cada (gargalo real).
--
-- SOLUÇÃO:
--   (a) O pool LinkedIn agora exige `li_senders.active` (JOIN + AND s.active).
--       Sem sender ativo -> v_li_pool NULL -> enrollment nasce com sender NULL e o
--       ob_tick dá skip TERMINAL (`no_linkedin_account_assigned`), que é VISÍVEL --
--       muito melhor que o loop silencioso de skipped_cap.
--   (b) Round-robin PONDERADO por `weekly_invite_cap`: o account é repetido no array
--       na proporção `weekly_invite_cap / min(weekly_invite_cap)`.
--       Com Wagner=100 e specialists=50 -> pesos 2 e 1 -> pool de 6 slots
--       -> o Wagner passa a receber 1/3 de todo load novo.
--
--   O pool de E-MAIL não mudou (já exigia `email_senders.status='active'`).
--   O retorno ganhou `li_pool_slots` p/ observabilidade.
--
-- VALIDAÇÃO: `SELECT ob_load_campaign('<camp>', ARRAY[]::uuid[], true)` -> li_pool_slots = 6.

CREATE OR REPLACE FUNCTION public.ob_load_campaign(p_campaign_id uuid, p_lead_ids uuid[], p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  v_min_wk      INTEGER;
BEGIN
  SELECT id INTO v_seq_id FROM public.ob_sequences
   WHERE campaign_id=p_campaign_id AND is_active=TRUE ORDER BY version LIMIT 1;
  IF v_seq_id IS NULL THEN RAISE EXCEPTION 'Campanha % sem sequência ativa', p_campaign_id; END IF;

  SELECT id INTO v_first_step FROM public.ob_steps
   WHERE sequence_id=v_seq_id AND parent_step_id IS NULL AND is_active=TRUE
   ORDER BY sort_order ASC LIMIT 1;
  IF v_first_step IS NULL THEN RAISE EXCEPTION 'Sequência % sem steps', v_seq_id; END IF;

  SELECT array_agg(cs.email_sender_id ORDER BY cs.id) INTO v_email_pool
  FROM public.ob_campaign_senders cs
  JOIN public.email_senders es ON es.id=cs.email_sender_id AND es.status='active'
  WHERE cs.campaign_id=p_campaign_id AND cs.is_active=TRUE AND cs.email_sender_id IS NOT NULL;

  -- HARDENING (a): pool LinkedIn SÓ com sender ATIVO no li_senders.
  -- HARDENING (b): round-robin PONDERADO pela capacidade semanal.
  SELECT MIN(s.weekly_invite_cap) INTO v_min_wk
  FROM public.ob_campaign_senders cs
  JOIN public.li_senders s ON s.unipile_account_id = cs.linkedin_account_id AND s.active
  WHERE cs.campaign_id=p_campaign_id AND cs.is_active=TRUE AND cs.linkedin_account_id IS NOT NULL;

  SELECT array_agg(x.acct ORDER BY x.slot, x.acct) INTO v_li_pool
  FROM (
    SELECT cs.linkedin_account_id AS acct, g.i AS slot
    FROM public.ob_campaign_senders cs
    JOIN public.li_senders s ON s.unipile_account_id = cs.linkedin_account_id AND s.active
    CROSS JOIN LATERAL generate_series(
      1,
      GREATEST(1, COALESCE(ROUND(s.weekly_invite_cap::numeric / NULLIF(v_min_wk,0))::int, 1))
    ) AS g(i)
    WHERE cs.campaign_id=p_campaign_id AND cs.is_active=TRUE AND cs.linkedin_account_id IS NOT NULL
  ) x;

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
    'email_senders', COALESCE(array_length(v_email_pool,1),0),
    'li_pool_slots', COALESCE(array_length(v_li_pool,1),0));
END;
$function$;
