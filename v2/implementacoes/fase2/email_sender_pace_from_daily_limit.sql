-- RITMO DERIVADO DO LIMITE DIÁRIO — o limite diário vira o ÚNICO botão (27/08/2026)
--
-- ═══ O PROBLEMA ══════════════════════════════════════════════════════════════
-- O backfill do token bucket (24/07, `token_bucket_e_tick_por_canal.sql`) preservou o
-- ritmo de então: refill = 60/min_interval_min. Ninguém nunca amarrou esse refill ao
-- `daily_limit` — e os dois viraram campos independentes que discordam:
--
--   10 caixas com daily_limit = 200 entregam 54/dia (refill 6/h × janela de 9h).
--   Soma dos daily_limit = 3.035/dia · teto REAL do motor = 1.468/dia.
--
-- Mexer no daily_limit não produz efeito nenhum enquanto ele for maior que
-- refill × horas_da_janela. Quem manda é o refill; quem a equipe edita é o daily_limit.
--
-- ⚠️ A JANELA NÃO É DA CAIXA — é da CAMPANHA (`ob_campaigns.start_hour/end_hour`,
-- no fuso da campanha, nos `active_days`; ver `ob_in_window`). Por isso a tradução
-- "limite diário -> e-mails por hora" precisa de um dado que não mora em `email_senders`.
-- Uma mesma caixa pode servir campanhas com janelas diferentes: adotamos a janela MAIS
-- LARGA entre as campanhas não arquivadas da caixa (fallback 9h para caixa sem campanha).
--
-- ═══ O QUE ESTA MIGRATION FAZ ════════════════════════════════════════════════
-- `daily_limit` passa a ser a ÚNICA entrada. Ao gravá-lo, um gatilho BEFORE deriva:
--   · send_refill_per_hour = daily_limit / horas_da_janela   <- o ritmo REAL
--   · send_tokens_max      = folga proporcional (1..5)       <- não perde capacidade
--                                                               num engasgo, sem rajada
--   · min_interval_min     = 60 / refill                     <- para de MENTIR (nota 1)
-- E se alguém mudar o horário da CAMPANHA, as caixas dela se reajustam (gatilho 2) —
-- senão o mesmo descolamento voltaria pela outra ponta.
--
-- (nota 1) `min_interval_min` está MORTO no caminho ao vivo: `ob_tick` -> `ob_email_reserve`
-- usa só o token bucket. Quem ainda lê o campo é `ob_email_sender_available` e
-- `ob_email_try_reserve` — órfãs, nenhuma função as chama. Mantemos o campo sincronizado
-- em vez de removê-lo: custa nada e para de enganar quem lê a tabela.
--
-- ═══ O QUE ESTA MIGRATION *NÃO* FAZ ══════════════════════════════════════════
-- Não muda volume. O backfill de ativação (passo 7, fora desta migration) CONGELA cada
-- caixa no que ela realmente entrega hoje (daily_limit := teto efetivo atual), então o
-- envio segue em ~1.470/dia. Subir para 2.000/dia vira uma decisão consciente: editar
-- daily_limit e o ritmo acompanha sozinho.
-- Também não mexe em cadência, fair queuing, envio em lote nem nos alertas.
--
-- ⚠️ Continua valendo o aviso de 24/07: capacidade técnica ≠ chegar na caixa de entrada.

-- ─── 1) janela efetiva da caixa (vem da CAMPANHA) ────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_email_sender_window_hours(p_sender_id UUID)
RETURNS INTEGER LANGUAGE SQL STABLE AS $fn$
  SELECT COALESCE(
    (SELECT MAX(GREATEST(c.end_hour - c.start_hour, 1))
       FROM public.ob_campaign_senders cs
       JOIN public.ob_campaigns c ON c.id = cs.campaign_id
      WHERE cs.email_sender_id = p_sender_id
        AND COALESCE(cs.is_active, TRUE)
        AND c.status NOT IN ('archived','completed')),
    9);  -- caixa ainda sem campanha: assume a janela padrão da casa (9h-18h)
$fn$;

-- ─── 2) a fórmula, num lugar só ──────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.ob_email_pace_for(p_daily_limit INTEGER, p_hours INTEGER)
RETURNS TABLE(refill_per_hour NUMERIC, tokens_max NUMERIC, min_interval_min INTEGER)
LANGUAGE SQL IMMUTABLE AS $fn$
  SELECT r,
         GREATEST(1, LEAST(5, CEIL(r / 6.0))),      -- folga: proporcional, teto 5
         GREATEST(1, FLOOR(60.0 / r))::INTEGER      -- espelho do refill (campo legado)
    FROM (SELECT ROUND(GREATEST(p_daily_limit,1)::NUMERIC
                       / GREATEST(p_hours,1), 2) AS r) x;
$fn$;

-- ─── 3) gatilho na caixa: gravou daily_limit, o ritmo acompanha ──────────────
CREATE OR REPLACE FUNCTION public.trg_email_sender_pace_sync()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
DECLARE v_hours INT; v_r NUMERIC; v_max NUMERIC; v_int INT;
BEGIN
  v_hours := public.ob_email_sender_window_hours(NEW.id);
  SELECT p.refill_per_hour, p.tokens_max, p.min_interval_min
    INTO v_r, v_max, v_int
    FROM public.ob_email_pace_for(NEW.daily_limit, v_hours) p;

  NEW.send_refill_per_hour := v_r;
  NEW.send_tokens_max      := v_max;
  NEW.min_interval_min     := v_int;
  -- saldo acumulado nunca pode ficar acima do novo teto (senão vira rajada na virada)
  NEW.send_tokens := LEAST(COALESCE(NEW.send_tokens, 0), v_max);
  RETURN NEW;
END $fn$;

DROP TRIGGER IF EXISTS trg_email_senders_pace ON public.email_senders;
CREATE TRIGGER trg_email_senders_pace
  BEFORE INSERT OR UPDATE OF daily_limit ON public.email_senders
  FOR EACH ROW EXECUTE FUNCTION public.trg_email_sender_pace_sync();

-- ─── 4) gatilho na campanha: mudou a janela, as caixas dela se reajustam ─────
CREATE OR REPLACE FUNCTION public.trg_campaign_window_pace_sync()
RETURNS TRIGGER LANGUAGE plpgsql AS $fn$
BEGIN
  -- `SET daily_limit = daily_limit` é de propósito: não muda o valor, mas põe a coluna
  -- no SET e assim dispara o gatilho 3, que recalcula o ritmo com a janela NOVA.
  UPDATE public.email_senders s
     SET daily_limit = s.daily_limit
   WHERE s.id IN (SELECT cs.email_sender_id
                    FROM public.ob_campaign_senders cs
                   WHERE cs.campaign_id = NEW.id
                     AND cs.email_sender_id IS NOT NULL);
  RETURN NULL;
END $fn$;

DROP TRIGGER IF EXISTS trg_ob_campaigns_pace ON public.ob_campaigns;
CREATE TRIGGER trg_ob_campaigns_pace
  AFTER UPDATE OF start_hour, end_hour ON public.ob_campaigns
  FOR EACH ROW
  WHEN (OLD.start_hour IS DISTINCT FROM NEW.start_hour
     OR OLD.end_hour   IS DISTINCT FROM NEW.end_hour)
  EXECUTE FUNCTION public.trg_campaign_window_pace_sync();

-- ─── 5) recálculo em massa, com DRY-RUN por padrão ───────────────────────────
-- Serve para (a) conferir sem tocar em nada, (b) reparar caso alguém edite o refill
-- por fora, (c) reaplicar depois de mexer nas campanhas.
CREATE OR REPLACE FUNCTION public.ob_email_pace_recalc(p_dry_run BOOLEAN DEFAULT TRUE)
RETURNS TABLE(from_email TEXT, janela_h INTEGER, daily_limit INTEGER,
              refill_atual NUMERIC, refill_novo NUMERIC,
              tokens_max_atual NUMERIC, tokens_max_novo NUMERIC,
              min_interval_atual INTEGER, min_interval_novo INTEGER,
              mudou BOOLEAN)
LANGUAGE plpgsql AS $fn$
BEGIN
  RETURN QUERY
  WITH alvo AS (
    SELECT s.id, s.from_email, s.daily_limit, s.send_refill_per_hour,
           s.send_tokens_max, s.min_interval_min,
           public.ob_email_sender_window_hours(s.id) AS h
      FROM public.email_senders s
  ), calc AS (
    SELECT a.*, p.refill_per_hour, p.tokens_max, p.min_interval_min AS mi_novo
      FROM alvo a, LATERAL public.ob_email_pace_for(a.daily_limit, a.h) p
  ), upd AS (
    UPDATE public.email_senders s
       SET send_refill_per_hour = c.refill_per_hour,
           send_tokens_max      = c.tokens_max,
           min_interval_min     = c.mi_novo,
           send_tokens          = LEAST(COALESCE(s.send_tokens,0), c.tokens_max)
      FROM calc c
     WHERE s.id = c.id AND NOT p_dry_run
       AND (s.send_refill_per_hour IS DISTINCT FROM c.refill_per_hour
         OR s.send_tokens_max      IS DISTINCT FROM c.tokens_max
         OR s.min_interval_min     IS DISTINCT FROM c.mi_novo)
     RETURNING s.id
  )
  SELECT c.from_email, c.h, c.daily_limit,
         c.send_refill_per_hour, c.refill_per_hour,
         c.send_tokens_max, c.tokens_max,
         c.min_interval_min, c.mi_novo,
         (c.send_refill_per_hour IS DISTINCT FROM c.refill_per_hour
       OR c.send_tokens_max      IS DISTINCT FROM c.tokens_max
       OR c.min_interval_min     IS DISTINCT FROM c.mi_novo)
    FROM calc c
   ORDER BY c.from_email;
END $fn$;

-- ─── 6) a resposta de "quanto o motor aguenta hoje?" numa consulta ───────────
CREATE OR REPLACE VIEW public.ob_email_capacity AS
SELECT s.from_email,
       s.status,
       s.daily_limit,
       public.ob_email_sender_window_hours(s.id)                       AS janela_h,
       s.send_refill_per_hour                                          AS por_hora,
       LEAST(s.daily_limit,
             FLOOR(s.send_refill_per_hour
                   * public.ob_email_sender_window_hours(s.id)))::INT  AS teto_efetivo_dia,
       (s.daily_limit > FLOOR(s.send_refill_per_hour
              * public.ob_email_sender_window_hours(s.id)))            AS limite_e_ficcao
  FROM public.email_senders s;

COMMENT ON VIEW public.ob_email_capacity IS
  'Teto REAL por caixa (limite diário x ritmo x janela da campanha). limite_e_ficcao=true '
  'significa que o daily_limit cadastrado é maior do que a caixa consegue entregar.';

-- ─── 7) ATIVAÇÃO (rodado uma vez, fora da migration) ─────────────────────────
-- Congela cada caixa no que ela REALMENTE entrega hoje, para o gatilho não transformar
-- daily_limit fictício em envio real:
--
--   UPDATE public.email_senders s
--      SET daily_limit = LEAST(s.daily_limit,
--            FLOOR(s.send_refill_per_hour * public.ob_email_sender_window_hours(s.id))::INT)
--    WHERE s.daily_limit > FLOOR(s.send_refill_per_hour
--                                * public.ob_email_sender_window_hours(s.id));
--
-- (o `send_refill_per_hour` do lado direito é o valor ANTIGO — o gatilho só recalcula
--  depois que a expressão é avaliada.)
