-- ============================================================
-- MIGRATION 003 — Funções Auxiliares do Motor  (CORRIGIDO — Fase 1)
-- Correções: #12 (guard do stop_on_bounce), #10 (ob_stop_on_complaint),
--   suppression sempre em LOWER(email), search_path pinado em tudo.
-- ============================================================

-- ── ob_next_step(current_step_id) ────────────────────────────
-- Suporta autoria PLANA (steps root-level em sort_order) E árvore/branch.
-- (fix ob_fase1_003b: sem o ramo root-level a sequência plana "completa" no step 0)
CREATE OR REPLACE FUNCTION public.ob_next_step(p_step_id UUID)
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_current   public.ob_steps;
  v_next_id   UUID;
BEGIN
  SELECT * INTO v_current FROM public.ob_steps WHERE id = p_step_id;
  IF NOT FOUND THEN RETURN NULL; END IF;

  -- 1. filho direto (autoria encadeada parent→child)
  SELECT id INTO v_next_id
  FROM public.ob_steps
  WHERE sequence_id      = v_current.sequence_id
    AND parent_step_id   = v_current.id
    AND branch_direction IS NULL
    AND is_active        = TRUE
  ORDER BY sort_order ASC
  LIMIT 1;
  IF v_next_id IS NOT NULL THEN RETURN v_next_id; END IF;

  -- 1.5 irmão no nível raiz (autoria PLANA: todos parent NULL, sort 0..n)
  IF v_current.parent_step_id IS NULL THEN
    SELECT id INTO v_next_id
    FROM public.ob_steps
    WHERE sequence_id      = v_current.sequence_id
      AND parent_step_id   IS NULL
      AND branch_direction IS NULL
      AND sort_order       > v_current.sort_order
      AND is_active        = TRUE
    ORDER BY sort_order ASC
    LIMIT 1;
    IF v_next_id IS NOT NULL THEN RETURN v_next_id; END IF;
  END IF;

  -- 2. sobe na árvore procurando irmão (autoria em árvore/branch)
  DECLARE
    v_parent_id  UUID    := v_current.parent_step_id;
    v_cur_order  INTEGER := v_current.sort_order;
    v_cur_branch TEXT    := v_current.branch_direction;
  BEGIN
    WHILE v_parent_id IS NOT NULL LOOP
      SELECT id INTO v_next_id
      FROM public.ob_steps
      WHERE sequence_id      = v_current.sequence_id
        AND parent_step_id   = v_parent_id
        AND branch_direction IS NOT DISTINCT FROM v_cur_branch
        AND sort_order       > v_cur_order
        AND is_active        = TRUE
      ORDER BY sort_order ASC
      LIMIT 1;
      IF v_next_id IS NOT NULL THEN RETURN v_next_id; END IF;

      SELECT parent_step_id, sort_order, branch_direction
        INTO v_parent_id, v_cur_order, v_cur_branch
      FROM public.ob_steps WHERE id = v_parent_id;
    END LOOP;
  END;

  RETURN NULL;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_next_step(UUID) FROM anon, authenticated, public;

-- ── ob_branch_step(condition_step_id, branch) ────────────────
CREATE OR REPLACE FUNCTION public.ob_branch_step(p_step_id UUID, p_branch TEXT)
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE v_id UUID;
BEGIN
  SELECT id INTO v_id
  FROM public.ob_steps
  WHERE parent_step_id   = p_step_id
    AND branch_direction = p_branch
    AND is_active        = TRUE
  ORDER BY sort_order ASC LIMIT 1;
  RETURN v_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_branch_step(UUID, TEXT) FROM anon, authenticated, public;

-- ── ob_next_sending_day(days, active_days, start_hour, tz) ───
CREATE OR REPLACE FUNCTION public.ob_next_sending_day(
  p_days INTEGER, p_active_days INTEGER[], p_start_hour INTEGER, p_timezone TEXT)
RETURNS TIMESTAMPTZ LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_current DATE;
  v_added   INTEGER := 0;
  v_dow     INTEGER;
  v_result  TIMESTAMPTZ;
BEGIN
  v_current := (NOW() AT TIME ZONE p_timezone)::DATE;
  WHILE v_added < p_days LOOP
    v_current := v_current + 1;
    v_dow     := EXTRACT(DOW FROM v_current);
    IF v_dow = ANY(p_active_days) THEN v_added := v_added + 1; END IF;
  END LOOP;

  IF p_days = 0 THEN
    v_dow := EXTRACT(DOW FROM v_current);
    WHILE NOT (v_dow = ANY(p_active_days)) LOOP
      v_current := v_current + 1;
      v_dow     := EXTRACT(DOW FROM v_current);
    END LOOP;
  END IF;

  v_result := (v_current + (p_start_hour || ' hours')::INTERVAL) AT TIME ZONE p_timezone;
  IF v_result <= NOW() THEN
    RETURN public.ob_next_sending_day(1, p_active_days, p_start_hour, p_timezone);
  END IF;
  RETURN v_result;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_next_sending_day(INTEGER, INTEGER[], INTEGER, TEXT) FROM anon, authenticated, public;

-- ── ob_evaluate_condition(content, lead) ─────────────────────
CREATE OR REPLACE FUNCTION public.ob_evaluate_condition(p_content JSONB, p_lead public.ob_leads)
RETURNS TEXT LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_type     TEXT := p_content->>'type';
  v_var_name TEXT := p_content->>'variable_name';
  v_expected TEXT := p_content->>'expected_value';
  v_actual   TEXT;
BEGIN
  CASE v_type
    WHEN 'has_email' THEN
      RETURN CASE WHEN p_lead.email IS NOT NULL AND p_lead.email <> '' THEN 'yes' ELSE 'no' END;
    WHEN 'has_linkedin_url' THEN
      RETURN CASE WHEN p_lead.linkedin_url IS NOT NULL AND p_lead.linkedin_url <> '' THEN 'yes' ELSE 'no' END;
    WHEN 'custom_variable' THEN
      v_actual := p_lead.variables ->> v_var_name;
      IF v_expected IS NULL THEN
        RETURN CASE WHEN v_actual IS NOT NULL AND v_actual <> '' THEN 'yes' ELSE 'no' END;
      ELSE
        RETURN CASE WHEN LOWER(v_actual) = LOWER(v_expected) THEN 'yes' ELSE 'no' END;
      END IF;
    ELSE
      RETURN 'no';
  END CASE;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_evaluate_condition(JSONB, public.ob_leads) FROM anon, authenticated, public;

-- ── ob_is_suppressed(value, type) ────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_is_suppressed(p_value TEXT, p_type TEXT)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public AS $$
DECLARE v_domain TEXT;
BEGIN
  IF p_value IS NULL OR p_value = '' THEN RETURN TRUE; END IF;
  IF EXISTS (SELECT 1 FROM public.ob_suppression WHERE type = p_type AND value = LOWER(p_value)) THEN
    RETURN TRUE;
  END IF;
  IF p_type = 'email' THEN
    v_domain := LOWER(SPLIT_PART(p_value, '@', 2));
    IF EXISTS (SELECT 1 FROM public.ob_suppression WHERE type = 'domain' AND value = v_domain) THEN
      RETURN TRUE;
    END IF;
  END IF;
  RETURN FALSE;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_is_suppressed(TEXT, TEXT) FROM anon, authenticated, public;

-- ── ob_skip_step(enrollment, step, reason) ───────────────────
CREATE OR REPLACE FUNCTION public.ob_skip_step(p_enrollment_id UUID, p_step_id UUID, p_reason TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE
  v_next_step UUID;
  v_enr       public.ob_enrollments;
BEGIN
  SELECT * INTO v_enr FROM public.ob_enrollments WHERE id = p_enrollment_id;
  v_next_step := public.ob_next_step(p_step_id);

  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  VALUES (p_enrollment_id, v_enr.lead_id, v_enr.campaign_id,
          p_step_id, 'system', 'step_skipped', jsonb_build_object('reason', p_reason));

  UPDATE public.ob_enrollments SET
    current_step_id = p_step_id,
    next_step_id    = v_next_step,
    next_run_at     = CASE WHEN v_next_step IS NULL THEN NULL ELSE NOW() END,
    status          = CASE WHEN v_next_step IS NULL THEN 'completed' ELSE status END,
    completed_at    = CASE WHEN v_next_step IS NULL THEN NOW() ELSE completed_at END,
    steps_skipped   = steps_skipped + 1
  WHERE id = p_enrollment_id;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_skip_step(UUID, UUID, TEXT) FROM anon, authenticated, public;

-- ── ob_stop_on_reply(enrollment, snippet, method) — idempotente ─
CREATE OR REPLACE FUNCTION public.ob_stop_on_reply(
  p_enrollment_id UUID, p_reply_snippet TEXT DEFAULT NULL, p_detection_method TEXT DEFAULT 'imap')
RETURNS BOOLEAN LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE v_enr public.ob_enrollments;
BEGIN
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
$$;
REVOKE EXECUTE ON FUNCTION public.ob_stop_on_reply(UUID, TEXT, TEXT) FROM anon, authenticated, public;

-- ── ob_stop_on_bounce(enrollment, type, code) — guard #12 corrigido ─
CREATE OR REPLACE FUNCTION public.ob_stop_on_bounce(
  p_enrollment_id UUID, p_bounce_type TEXT DEFAULT 'hard', p_bounce_code TEXT DEFAULT NULL)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE v_enr public.ob_enrollments;
BEGIN
  UPDATE public.ob_enrollments SET
    status='bounced', next_run_at=NULL, next_step_id=NULL
  WHERE id = p_enrollment_id
    AND status NOT IN ('replied','bounced','completed','unsubscribed','do_not_contact','error')
  RETURNING * INTO v_enr;
  IF NOT FOUND THEN RETURN; END IF;

  IF p_bounce_type = 'hard' THEN
    UPDATE public.ob_leads SET hard_bounced = TRUE WHERE id = v_enr.lead_id;
    INSERT INTO public.ob_suppression(type, value, reason)
      SELECT 'email', LOWER(l.email), 'bounce'
      FROM public.ob_leads l WHERE l.id = v_enr.lead_id AND l.email IS NOT NULL
    ON CONFLICT (type, value) DO NOTHING;
  END IF;

  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, channel, event_type, payload)
  VALUES (p_enrollment_id, v_enr.lead_id, v_enr.campaign_id, 'email',
          'enrollment_stopped_bounce',
          jsonb_build_object('bounce_type', p_bounce_type, 'code', p_bounce_code));
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_stop_on_bounce(UUID, TEXT, TEXT) FROM anon, authenticated, public;

-- ── ob_stop_on_complaint(enrollment, reason) — #10 (compliance) ─
-- Complaint (spam report) SEMPRE suprime: opta o lead p/ fora + supressão global.
CREATE OR REPLACE FUNCTION public.ob_stop_on_complaint(
  p_enrollment_id UUID, p_reason TEXT DEFAULT NULL)
RETURNS BOOLEAN LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public AS $$
DECLARE v_enr public.ob_enrollments;
BEGIN
  UPDATE public.ob_enrollments SET
    status='unsubscribed', next_run_at=NULL, next_step_id=NULL
  WHERE id = p_enrollment_id
    AND status NOT IN ('replied','bounced','completed','unsubscribed','do_not_contact','error')
  RETURNING * INTO v_enr;
  IF NOT FOUND THEN RETURN FALSE; END IF;

  UPDATE public.ob_leads SET unsubscribed = TRUE, unsubscribed_at = NOW()
  WHERE id = v_enr.lead_id;

  INSERT INTO public.ob_suppression(type, value, reason)
    SELECT 'email', LOWER(l.email), 'complaint'
    FROM public.ob_leads l WHERE l.id = v_enr.lead_id AND l.email IS NOT NULL
  ON CONFLICT (type, value) DO NOTHING;

  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, channel, event_type, payload)
  VALUES (p_enrollment_id, v_enr.lead_id, v_enr.campaign_id, 'email',
          'enrollment_stopped_complaint', jsonb_build_object('reason', p_reason));
  RETURN TRUE;
END;
$$;
REVOKE EXECUTE ON FUNCTION public.ob_stop_on_complaint(UUID, TEXT) FROM anon, authenticated, public;
