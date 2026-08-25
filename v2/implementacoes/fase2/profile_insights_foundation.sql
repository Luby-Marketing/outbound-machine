-- ═══════════════════════════════════════════════════════════════════════════
-- profile_insights_foundation  (nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- Fundação da feature "análise de perfil do prospect" (v1: LinkedIn) — ver o
-- plano aprovado. Cria:
--   (1) ob_profile_insights  — cache durável do digest por prospect (chave = provider_id).
--   (2) read bucket em li_senders + ob_li_reserve_read() — pacing das leituras de
--       posts na Unipile, SEPARADO do bucket de ENVIO (ob_li_reserve_action), para
--       não canibalizar o ritmo de convites/mensagens.
--   (3) ob_campaign_registry.profile_analysis — flag de GOVERNANÇA (relato). O
--       gatilho operacional é por TOQUE em ob_steps.content.profile_analysis.
--
-- Contexto do spike (Fase 0): with_sections é IGNORADO no nosso /api/v1 (v2 não
-- exposto na DSN) → o coletor usa POSTS (1 chamada Unipile) + o perfil raso já em
-- cache (prompt_inputs.person) + Apollo employment_history (offline). Deep sections
-- = melhoria futura. Por isso o read bucket cobre ~1 leitura por prospect opt-in.
-- ═══════════════════════════════════════════════════════════════════════════

-- (1) cache durável do digest ----------------------------------------------
CREATE TABLE IF NOT EXISTS public.ob_profile_insights (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_id       text NOT NULL,                 -- id canônico/estável da Unipile (ACoAAA...)
  public_identifier text,                          -- vanity (pode mudar; só referência)
  linkedin_url_norm text,                          -- ob_norm_linkedin(linkedin_url) — secundária
  person_id         uuid,                          -- people.id quando houver (Apollo)
  lead_id           uuid,                          -- ob_leads.id quando vier do caminho genérico
  raw_profile       jsonb,                          -- snapshot do perfil raso usado
  raw_posts         jsonb,                          -- os posts recentes coletados (crus)
  digest            jsonb,                          -- o digest compacto {tone, themes, ...}
  source            text,                           -- 'unipile+apollo' | 'apollo' | 'shallow' ...
  fetched_at        timestamptz NOT NULL DEFAULT now(),
  expires_at        timestamptz NOT NULL DEFAULT now() + interval '30 days',
  updated_at        timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS ob_profile_insights_provider_uidx
  ON public.ob_profile_insights (provider_id);
CREATE INDEX IF NOT EXISTS ob_profile_insights_person_idx
  ON public.ob_profile_insights (person_id) WHERE person_id IS NOT NULL;

ALTER TABLE public.ob_profile_insights ENABLE ROW LEVEL SECURITY;
-- só service_role escreve/lê pela edge; sem policy para anon/authenticated.
DROP POLICY IF EXISTS ob_profile_insights_service ON public.ob_profile_insights;
CREATE POLICY ob_profile_insights_service ON public.ob_profile_insights
  FOR ALL TO service_role USING (true) WITH CHECK (true);

-- (2) read bucket (pacing das leituras) — espelho do ob_li_token_bucket -------
ALTER TABLE public.li_senders
  ADD COLUMN IF NOT EXISTS read_tokens numeric,
  ADD COLUMN IF NOT EXISTS read_tokens_max integer,
  ADD COLUMN IF NOT EXISTS read_refill_per_hour numeric,
  ADD COLUMN IF NOT EXISTS read_tokens_refilled_at timestamptz;

-- seed GENEROSO: ler posts de uma conexão é barato. max=20, refill=60/h (1/min).
UPDATE public.li_senders SET
  read_tokens_max         = 20,
  read_refill_per_hour    = 60,
  read_tokens             = 20,
  read_tokens_refilled_at = NOW()
WHERE read_tokens_max IS NULL;

-- reserva atômica (refill por tempo + consumo num único UPDATE), espelho de ob_li_reserve_action.
CREATE OR REPLACE FUNCTION public.ob_li_reserve_read(p_account_id text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $fn$
DECLARE v_ok boolean; v_active boolean;
BEGIN
  UPDATE public.li_senders s SET
    read_tokens = LEAST(COALESCE(s.read_tokens_max, 20),
        COALESCE(s.read_tokens,0) + EXTRACT(EPOCH FROM (NOW()-COALESCE(s.read_tokens_refilled_at,NOW())))
          * COALESCE(s.read_refill_per_hour, 60) / 3600.0) - 1,
    read_tokens_refilled_at = NOW()
  WHERE s.unipile_account_id=p_account_id AND s.active
    AND LEAST(COALESCE(s.read_tokens_max, 20),
        COALESCE(s.read_tokens,0) + EXTRACT(EPOCH FROM (NOW()-COALESCE(s.read_tokens_refilled_at,NOW())))
          * COALESCE(s.read_refill_per_hour, 60) / 3600.0) >= 1
  RETURNING TRUE INTO v_ok;
  IF COALESCE(v_ok,FALSE) THEN RETURN 'ok'; END IF;
  SELECT s.active INTO v_active FROM public.li_senders s WHERE s.unipile_account_id=p_account_id;
  IF v_active IS NULL THEN RETURN 'not_found'; END IF;
  IF NOT v_active THEN RETURN 'inactive'; END IF;
  RETURN 'interval';
END; $fn$;
REVOKE ALL ON FUNCTION public.ob_li_reserve_read(text) FROM anon, authenticated, PUBLIC;
GRANT EXECUTE ON FUNCTION public.ob_li_reserve_read(text) TO service_role;

-- (3) governança (relato, não gatilho) --------------------------------------
ALTER TABLE public.ob_campaign_registry
  ADD COLUMN IF NOT EXISTS profile_analysis boolean DEFAULT false;
