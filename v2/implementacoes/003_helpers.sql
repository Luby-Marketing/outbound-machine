-- ============================================================
-- MIGRATION 003 — Funções Auxiliares do Motor
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
-- ============================================================


-- ─────────────────────────────────────────────────────────────
-- ob_next_step(current_step_id)
-- Retorna o ID do próximo step na árvore.
-- Lógica: filho direto (sort_order ASC) → se não tiver, sibling seguinte
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_next_step(p_step_id UUID)
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  v_current   public.ob_steps;
  v_next_id   UUID;
BEGIN
  SELECT * INTO v_current FROM public.ob_steps WHERE id = p_step_id;
  IF NOT FOUND THEN RETURN NULL; END IF;

  -- 1. Procura filho direto (sem branch — filhos de step normal)
  SELECT id INTO v_next_id
  FROM public.ob_steps
  WHERE sequence_id      = v_current.sequence_id
    AND parent_step_id   = v_current.id
    AND branch_direction IS NULL
    AND is_active        = TRUE
  ORDER BY sort_order ASC
  LIMIT 1;

  IF v_next_id IS NOT NULL THEN RETURN v_next_id; END IF;

  -- 2. Sobe na árvore até encontrar um sibling
  DECLARE
    v_parent_id UUID := v_current.parent_step_id;
    v_cur_order INTEGER := v_current.sort_order;
    v_cur_branch TEXT   := v_current.branch_direction;
  BEGIN
    WHILE v_parent_id IS NOT NULL LOOP
      SELECT id INTO v_next_id
      FROM public.ob_steps
      WHERE sequence_id      = v_current.sequence_id
        AND parent_step_id   = v_parent_id
        AND branch_direction  IS NOT DISTINCT FROM v_cur_branch
        AND sort_order        > v_cur_order
        AND is_active         = TRUE
      ORDER BY sort_order ASC
      LIMIT 1;

      IF v_next_id IS NOT NULL THEN RETURN v_next_id; END IF;

      -- Sobe mais um nível
      SELECT parent_step_id, sort_order, branch_direction
        INTO v_parent_id, v_cur_order, v_cur_branch
      FROM public.ob_steps WHERE id = v_parent_id;
    END LOOP;
  END;

  -- 3. Nenhum step seguinte — fim da sequência
  RETURN NULL;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_next_step FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_branch_step(condition_step_id, branch)
-- Retorna o primeiro filho do step de condição no ramo dado ('yes'|'no')
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_branch_step(
  p_step_id UUID,
  p_branch  TEXT   -- 'yes' | 'no'
)
RETURNS UUID LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  v_id UUID;
BEGIN
  SELECT id INTO v_id
  FROM public.ob_steps
  WHERE parent_step_id   = p_step_id
    AND branch_direction = p_branch
    AND is_active        = TRUE
  ORDER BY sort_order ASC
  LIMIT 1;
  RETURN v_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_branch_step FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_next_sending_day(days, active_days, start_hour, timezone)
-- Calcula o próximo timestamp de execução em sending days.
-- NÃO são dias corridos — respeita a agenda da campanha.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_next_sending_day(
  p_days        INTEGER,
  p_active_days INTEGER[],
  p_start_hour  INTEGER,
  p_timezone    TEXT
)
RETURNS TIMESTAMPTZ LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  v_current DATE;
  v_added   INTEGER := 0;
  v_dow     INTEGER;
  v_result  TIMESTAMPTZ;
BEGIN
  v_current := (NOW() AT TIME ZONE p_timezone)::DATE;

  -- Avança p_days sending days a partir de hoje
  WHILE v_added < p_days LOOP
    v_current := v_current + 1;
    v_dow     := EXTRACT(DOW FROM v_current);
    IF v_dow = ANY(p_active_days) THEN
      v_added := v_added + 1;
    END IF;
  END LOOP;

  -- Se p_days = 0, considera o próximo sending day a partir de agora
  IF p_days = 0 THEN
    v_dow := EXTRACT(DOW FROM v_current);
    WHILE NOT (v_dow = ANY(p_active_days)) LOOP
      v_current := v_current + 1;
      v_dow     := EXTRACT(DOW FROM v_current);
    END LOOP;
  END IF;

  -- Monta o timestamp com o horário de início da campanha no fuso correto
  v_result := (v_current + (p_start_hour || ' hours')::INTERVAL) AT TIME ZONE p_timezone;

  -- Se o resultado já passou (ex.: delay=0 mas já passou das start_hour hoje),
  -- empurra para o próximo sending day
  IF v_result <= NOW() THEN
    RETURN public.ob_next_sending_day(1, p_active_days, p_start_hour, p_timezone);
  END IF;

  RETURN v_result;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_next_sending_day FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_evaluate_condition(content, lead)
-- Avalia condição imediata contra dados do lead.
-- MVP: has_email, has_linkedin_url, custom_variable
-- Retorna 'yes' | 'no'
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_evaluate_condition(
  p_content JSONB,
  p_lead    public.ob_leads
)
RETURNS TEXT LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  v_type     TEXT := p_content->>'type';
  v_var_name TEXT := p_content->>'variable_name';
  v_expected TEXT := p_content->>'expected_value';
  v_actual   TEXT;
BEGIN
  CASE v_type
    WHEN 'has_email' THEN
      RETURN CASE WHEN p_lead.email IS NOT NULL AND p_lead.email != '' THEN 'yes' ELSE 'no' END;

    WHEN 'has_linkedin_url' THEN
      RETURN CASE WHEN p_lead.linkedin_url IS NOT NULL AND p_lead.linkedin_url != '' THEN 'yes' ELSE 'no' END;

    WHEN 'custom_variable' THEN
      v_actual := p_lead.variables ->> v_var_name;
      IF v_expected IS NULL THEN
        -- Verifica apenas se a variável existe e não é vazia
        RETURN CASE WHEN v_actual IS NOT NULL AND v_actual != '' THEN 'yes' ELSE 'no' END;
      ELSE
        RETURN CASE WHEN LOWER(v_actual) = LOWER(v_expected) THEN 'yes' ELSE 'no' END;
      END IF;

    ELSE
      -- Tipo desconhecido → 'no' (conservador)
      RETURN 'no';
  END CASE;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_evaluate_condition FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_is_suppressed(value, type)
-- Verifica ob_suppression e, para emails, também o domínio
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_is_suppressed(p_value TEXT, p_type TEXT)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER AS $$
DECLARE
  v_domain TEXT;
BEGIN
  IF p_value IS NULL OR p_value = '' THEN RETURN TRUE; END IF;

  -- Verificação direta (email ou linkedin_url)
  IF EXISTS (SELECT 1 FROM public.ob_suppression WHERE type = p_type AND value = LOWER(p_value)) THEN
    RETURN TRUE;
  END IF;

  -- Para email: também verificar o domínio
  IF p_type = 'email' THEN
    v_domain := LOWER(SPLIT_PART(p_value, '@', 2));
    IF EXISTS (SELECT 1 FROM public.ob_suppression WHERE type = 'domain' AND value = v_domain) THEN
      RETURN TRUE;
    END IF;
  END IF;

  RETURN FALSE;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_is_suppressed FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_skip_step(enrollment, step, reason)
-- Registra skip e avança o enrollment para o próximo step
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_skip_step(
  p_enrollment_id UUID,
  p_step_id       UUID,
  p_reason        TEXT
)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_next_step UUID;
  v_enr       public.ob_enrollments;
  v_camp      public.ob_campaigns;
BEGIN
  SELECT * INTO v_enr  FROM public.ob_enrollments WHERE id = p_enrollment_id;
  SELECT * INTO v_camp FROM public.ob_campaigns    WHERE id = v_enr.campaign_id;

  v_next_step := public.ob_next_step(p_step_id);

  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  VALUES (
    p_enrollment_id, v_enr.lead_id, v_enr.campaign_id,
    p_step_id, 'system', 'step_skipped',
    jsonb_build_object('reason', p_reason)
  );

  UPDATE public.ob_enrollments SET
    current_step_id = p_step_id,
    next_step_id    = v_next_step,
    next_run_at     = CASE
                        WHEN v_next_step IS NULL THEN NULL
                        ELSE NOW()  -- skips não consomem delay
                      END,
    status          = CASE WHEN v_next_step IS NULL THEN 'completed' ELSE status END,
    steps_skipped   = steps_skipped + 1
  WHERE id = p_enrollment_id;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_skip_step FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_stop_on_reply(enrollment_id, reply_snippet, detection_method)
-- Para a sequência de um lead por resposta detectada.
-- IDEMPOTENTE: opera apenas se o enrollment ainda estiver ativo.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_stop_on_reply(
  p_enrollment_id      UUID,
  p_reply_snippet      TEXT DEFAULT NULL,
  p_detection_method   TEXT DEFAULT 'imap'  -- 'imap' | 'webhook'
)
RETURNS BOOLEAN LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_enr       public.ob_enrollments;
  v_updated   BOOLEAN := FALSE;
BEGIN
  -- Idempotência: só age se o enrollment ainda está ativo/em espera
  UPDATE public.ob_enrollments SET
    status       = 'replied',
    replied_at   = NOW(),
    next_run_at  = NULL,
    next_step_id = NULL
  WHERE id = p_enrollment_id
    AND status NOT IN ('replied','bounced','completed','unsubscribed','do_not_contact','error')
  RETURNING * INTO v_enr;

  IF NOT FOUND THEN RETURN FALSE; END IF;

  v_updated := TRUE;

  -- Grava o evento de reply
  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  VALUES (
    p_enrollment_id, v_enr.lead_id, v_enr.campaign_id,
    v_enr.current_step_id, 'system', 'enrollment_stopped_reply',
    jsonb_build_object(
      'detection_method', p_detection_method,
      'reply_snippet',    LEFT(p_reply_snippet, 500)
    )
  );

  RETURN v_updated;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_stop_on_reply FROM anon, authenticated;


-- ─────────────────────────────────────────────────────────────
-- ob_stop_on_bounce(enrollment_id, bounce_type, bounce_code)
-- Para a sequência por bounce hard.
-- ─────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_stop_on_bounce(
  p_enrollment_id UUID,
  p_bounce_type   TEXT DEFAULT 'hard',
  p_bounce_code   TEXT DEFAULT NULL
)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER AS $$
DECLARE
  v_enr public.ob_enrollments;
BEGIN
  UPDATE public.ob_enrollments SET
    status      = 'bounced',
    next_run_at = NULL,
    next_step_id = NULL
  WHERE id = p_enrollment_id
    AND status NOT IN ('replied','bounced','completed','unsubscribed')
  RETURNING * INTO v_enr;

  IF NOT FOUND THEN RETURN; END IF;

  -- Marcar o lead globalmente se bounce hard
  IF p_bounce_type = 'hard' THEN
    UPDATE public.ob_leads SET hard_bounced = TRUE WHERE id = v_enr.lead_id;
    INSERT INTO public.ob_suppression(type, value, reason)
      SELECT 'email', l.email, 'bounce'
      FROM public.ob_leads l WHERE l.id = v_enr.lead_id AND l.email IS NOT NULL
    ON CONFLICT DO NOTHING;
  END IF;

  INSERT INTO public.ob_activities(
    enrollment_id, lead_id, campaign_id, channel, event_type, payload)
  VALUES (
    p_enrollment_id, v_enr.lead_id, v_enr.campaign_id,
    'email', 'enrollment_stopped_bounce',
    jsonb_build_object('bounce_type', p_bounce_type, 'code', p_bounce_code)
  );
END;
$$;

REVOKE EXECUTE ON FUNCTION public.ob_stop_on_bounce FROM anon, authenticated;
