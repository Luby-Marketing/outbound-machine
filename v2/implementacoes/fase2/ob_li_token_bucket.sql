-- ═══════════════════════════════════════════════════════════════════════════
-- ob_li_token_bucket  (aplicada 2026-07-27 no nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- 3º item tier-a: TOKEN BUCKET no LinkedIn (espelho do que já existia no e-mail).
--
-- PROBLEMA: o ritmo de convites/mensagens era governado por `li_senders.burst_per_tick`
-- (POR EXECUÇÃO do cron) + `v_li_burst` (variável LOCAL do ob_tick, resetada a cada tick).
-- Logo a TAXA (ações/hora) = burst_per_tick × ticks/hora — acoplada à frequência do cron.
-- Mexer na frequência do cron de LinkedIn mudava o ritmo de convites da Talent AO VIVO
-- EM SILÊNCIO (a decisão de NEGÓCIO — ritmo, que protege o warm-up — dependia de um detalhe
-- de INFRA — a linha do cron). Mesma classe de bug que o e-mail já tinha resolvido.
--
-- SOLUÇÃO: token bucket por conta em `li_senders` (action_tokens/max/refill_per_hour/refilled_at).
-- O saldo recarrega pelo RELÓGIO; cada ação (invite OU message) consome 1. A frequência do
-- cron vira ajuste de LATÊNCIA, não de VOLUME. Cap diário/semanal segue via ob_li_budget.
--
-- BACKFILL preserva o ritmo de HOJE: max = burst_per_tick (3), refill = burst_per_tick × 6
-- (6 ticks/h do cron de 10 min) = 18/h. Ritmo da Talent INALTERADO no go-live.
-- Para suavizar/espalhar convites ao longo do dia (melhor warm-up) depois: basta BAIXAR
-- action_refill_per_hour — sem tocar em código.
--
-- TESTADO E2E em tx revertida: reserva (3 ok + interval; refill por tempo; cap; inactive/
-- not_found) + integração no tick (dry would_send=3 intacto; real com 2 tokens/3 vencidos =>
-- dispatched 2, waiting 1, tokens->0), com as outras campanhas pausadas + providers fake. PASS.

-- (1) colunas
ALTER TABLE public.li_senders
  ADD COLUMN IF NOT EXISTS action_tokens numeric,
  ADD COLUMN IF NOT EXISTS action_tokens_max integer,
  ADD COLUMN IF NOT EXISTS action_refill_per_hour numeric,
  ADD COLUMN IF NOT EXISTS action_tokens_refilled_at timestamptz;

-- (2) backfill preservando o ritmo atual (cron LinkedIn a cada 10 min = 6 ticks/h)
UPDATE public.li_senders SET
  action_tokens_max      = COALESCE(burst_per_tick, 3),
  action_refill_per_hour = COALESCE(burst_per_tick, 3) * 6,
  action_tokens          = COALESCE(burst_per_tick, 3),
  action_tokens_refilled_at = NOW()
WHERE action_tokens_max IS NULL;

-- (3) reserva atômica (refill por tempo + consumo num único UPDATE), espelho do ob_email_reserve
CREATE OR REPLACE FUNCTION public.ob_li_reserve_action(p_account_id text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $fn$
DECLARE v_ok boolean; v_active boolean;
BEGIN
  UPDATE public.li_senders s SET
    action_tokens = LEAST(COALESCE(s.action_tokens_max, COALESCE(s.burst_per_tick,3)),
        COALESCE(s.action_tokens,0) + EXTRACT(EPOCH FROM (NOW()-COALESCE(s.action_tokens_refilled_at,NOW())))
          * COALESCE(s.action_refill_per_hour, COALESCE(s.burst_per_tick,3)*6) / 3600.0) - 1,
    action_tokens_refilled_at = NOW()
  WHERE s.unipile_account_id=p_account_id AND s.active
    AND LEAST(COALESCE(s.action_tokens_max, COALESCE(s.burst_per_tick,3)),
        COALESCE(s.action_tokens,0) + EXTRACT(EPOCH FROM (NOW()-COALESCE(s.action_tokens_refilled_at,NOW())))
          * COALESCE(s.action_refill_per_hour, COALESCE(s.burst_per_tick,3)*6) / 3600.0) >= 1
  RETURNING TRUE INTO v_ok;
  IF COALESCE(v_ok,FALSE) THEN RETURN 'ok'; END IF;
  SELECT s.active INTO v_active FROM public.li_senders s WHERE s.unipile_account_id=p_account_id;
  IF v_active IS NULL THEN RETURN 'not_found'; END IF;
  IF NOT v_active THEN RETURN 'inactive'; END IF;
  RETURN 'interval';
END; $fn$;
REVOKE ALL ON FUNCTION public.ob_li_reserve_action(text) FROM anon, authenticated, PUBLIC;
GRANT EXECUTE ON FUNCTION public.ob_li_reserve_action(text) TO service_role;

-- (4) patch do ob_tick pela técnica segura: troca o burst por-execução pela reserva time-based
--     nos 2 ramos (invite + message). 2 replace_all, cada um count=2; aborta se não bater.
--     A chamada é dry-run-safe: `IF NOT p_dry_run AND ob_li_reserve_action(...) <> 'ok'` só
--     consome token em envio REAL (dry-run cai no would_send logo abaixo, inalterado).
--     Os `v_li_burst := jsonb_set(...)` viraram comentário (aposentados).
DO $mig$
DECLARE
  v_def text := pg_get_functiondef('public.ob_tick(boolean, integer, boolean, text[])'::regprocedure);
  v_new text;
  a_burst text := $blk$            IF COALESCE((v_li_burst->>v_li_account)::int,0) >= COALESCE(v_burst,3) THEN
              IF NOT p_dry_run THEN UPDATE public.ob_enrollments SET next_run_at=NOW()+INTERVAL '2 minutes' WHERE id=r_enr.id; END IF;
              v_waiting := v_waiting + 1; CONTINUE;
            END IF;$blk$;
  a_incr text := $blk$            v_li_burst := jsonb_set(v_li_burst, ARRAY[v_li_account], to_jsonb(COALESCE((v_li_burst->>v_li_account)::int,0)+1));$blk$;
  b_reserve text := $blk$            -- ritmo TIME-BASED (token bucket): substitui o burst_per_tick por-execucao.
            -- so consome em envio REAL (dry-run cai no would_send abaixo, inalterado).
            IF NOT p_dry_run AND public.ob_li_reserve_action(v_li_account) <> 'ok' THEN
              UPDATE public.ob_enrollments SET next_run_at=NOW()+INTERVAL '2 minutes' WHERE id=r_enr.id;
              v_waiting := v_waiting + 1; CONTINUE;
            END IF;$blk$;
  b_incr text := $blk$            -- (v_li_burst aposentado: ritmo agora e time-based via ob_li_reserve_action)$blk$;
BEGIN
  IF (length(v_def)-length(replace(v_def,a_burst,'')))/length(a_burst) <> 2 THEN
    RAISE EXCEPTION 'ancora burst esperava 2, achou %', (length(v_def)-length(replace(v_def,a_burst,'')))/length(a_burst); END IF;
  IF (length(v_def)-length(replace(v_def,a_incr,'')))/length(a_incr) <> 2 THEN
    RAISE EXCEPTION 'ancora incr esperava 2, achou %', (length(v_def)-length(replace(v_def,a_incr,'')))/length(a_incr); END IF;
  v_new := replace(v_def, a_burst, b_reserve);
  v_new := replace(v_new, a_incr,  b_incr);
  IF v_new = v_def THEN RAISE EXCEPTION 'patch nao alterou o texto'; END IF;
  IF position('CREATE OR REPLACE FUNCTION public.ob_tick(p_dry_run boolean' IN v_new) = 0 THEN
    RAISE EXCEPTION 'assinatura mudou'; END IF;
  EXECUTE v_new;
END $mig$;
