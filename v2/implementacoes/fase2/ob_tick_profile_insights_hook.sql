-- ═══════════════════════════════════════════════════════════════════════════
-- ob_tick_profile_insights_hook  (nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- Enxerta no ob_tick (AO VIVO, gigante) o hook "ensure profile insights" da
-- feature de análise de perfil (v1 LinkedIn), pela técnica segura:
-- lê o pg_get_functiondef deployado, faz replace() só nos 2 blocos-alvo e
-- ABORTA se a âncora não bater (nunca re-digita a função).
--
-- (1) DECLARE: adiciona a constante c_analyze_url (URL da edge ob-profile-insights),
--     logo após a de c_gen_li_url.
-- (2) RAMO MESSAGE/INMAIL: insere o hook IMEDIATAMENTE antes do bloco
--     "copy não pronta → gera via gen-li-copy". Se o toque optou
--     (content.profile_analysis=true) e ainda não há digest no cache
--     (r_lo.prompt_inputs.insights IS NULL), dispara a edge (fire-and-confirm) e
--     adia 3 min. No tick seguinte, com insights preenchido, cai no gen-li-copy
--     (que injeta {profile_insights}). PACING fica DENTRO da edge
--     (ob_li_reserve_read) — aqui o tick só dispara. Dry-run-safe.
--
-- Retrocompatível: sem a flag no toque, NADA muda (a Talent Pool não tem a flag).
-- ═══════════════════════════════════════════════════════════════════════════
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.ob_tick(boolean, integer, boolean, text[])'::regprocedure);
  v_new text;

  a_const text := $blk$  c_gen_li_url  CONSTANT TEXT := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/gen-li-copy';$blk$;
  b_const text := $blk$  c_gen_li_url  CONSTANT TEXT := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/gen-li-copy';
  c_analyze_url CONSTANT TEXT := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-profile-insights';$blk$;

  a_hook text := $blk$            -- copy não pronta → gera via gen-li-copy (fire-and-confirm)$blk$;
  b_hook text := $blk$            -- (v28) análise de perfil: garante o digest ANTES da copy de IA, se o toque optou.
            -- Gatilho por TOQUE (content.profile_analysis=true) + cache-miss (prompt_inputs.insights ausente).
            -- Pacing fica DENTRO da edge (ob_li_reserve_read); aqui só dispara (fire-and-confirm) e adia 3 min.
            IF COALESCE(r_step.content->>'profile_analysis','') = 'true'
               AND (r_lo.prompt_inputs->'insights') IS NULL
               AND COALESCE(v_li_step_status,'') <> 'copy_ready' AND COALESCE(v_li_body,'') = '' THEN
              IF p_dry_run THEN v_would_send := v_would_send + 1; CONTINUE; END IF;
              PERFORM net.http_post(url:=c_analyze_url, headers:=v_li_hdr_send,
                body:=jsonb_build_object('outbox_id',r_lo.id,'step_no',v_li_step_no), timeout_milliseconds:=25000);
              UPDATE public.ob_enrollments SET current_step_id=r_step.id, next_run_at=NOW()+INTERVAL '3 minutes' WHERE id=r_enr.id;
              v_dispatched := v_dispatched + 1; CONTINUE;
            END IF;

            -- copy não pronta → gera via gen-li-copy (fire-and-confirm)$blk$;
BEGIN
  -- asserções de âncora (abortam se o texto ao vivo divergir)
  IF (length(v_def)-length(replace(v_def,a_const,'')))/length(a_const) <> 1 THEN
    RAISE EXCEPTION 'ancora c_const esperava 1, achou %', (length(v_def)-length(replace(v_def,a_const,'')))/length(a_const); END IF;
  IF (length(v_def)-length(replace(v_def,a_hook,'')))/length(a_hook) <> 1 THEN
    RAISE EXCEPTION 'ancora hook esperava 1, achou %', (length(v_def)-length(replace(v_def,a_hook,'')))/length(a_hook); END IF;

  v_new := replace(v_def, a_const, b_const);
  v_new := replace(v_new, a_hook,  b_hook);

  IF v_new = v_def THEN RAISE EXCEPTION 'patch nao alterou o texto'; END IF;
  IF position('CREATE OR REPLACE FUNCTION public.ob_tick(p_dry_run boolean' IN v_new) = 0 THEN
    RAISE EXCEPTION 'assinatura mudou'; END IF;

  EXECUTE v_new;
END $mig$;
