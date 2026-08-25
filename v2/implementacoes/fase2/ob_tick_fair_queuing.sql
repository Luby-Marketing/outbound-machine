-- ob_tick — FAIR QUEUING (aplicado 23/07/2026)
--
-- SINTOMA MEDIDO: 1 e-mail de uma campanha nova levou ~44 min / 3 ciclos de tick.
--
-- CAUSA: head-of-line blocking. A selecao era UMA fila FIFO global com teto global:
--     WHERE status IN ('active','waiting') AND next_run_at <= NOW()
--     ORDER BY next_run_at ASC LIMIT p_batch_size
--   => a campanha com centenas de vencidos (Talent Pool) monopoliza o batch inteiro
--   e mata campanha nova de fome.
--
-- PROVA (sintetica, sem tocar no banco: 200 vencidos antigos + 2 campanhas com 1 vencido cada):
--     ANTES  -> a campanha grande levava 100/100 do batch; as outras duas ficavam com ZERO.
--     DEPOIS -> grande 98; as outras entram nas posicoes 2 e 3 do MESMO tick.
--
-- GARANTIAS VERIFICADAS ANTES DE APLICAR:
--     - com UMA campanha so, a ordem e' IDENTICA a de hoje  (0 divergencias em 50 linhas)
--     - FIFO preservado DENTRO de cada campanha             (0 pares fora de ordem em 230 linhas)
--     - dry-run do ob_tick ANTES == DEPOIS                  (49 processed / 47 out_of_window / 0 errors)
--
-- NAO subir o batch de 100: e' band-aid, o problema volta quando a fila crescer.
--
-- DUAS ARMADILHAS QUE MUDARAM A FORMA DO SQL (o rascunho original nao teria compilado):
--   1. Window function + FOR UPDATE so convivem se o lock apontar a TABELA BASE
--      (FOR UPDATE OF e) => JOIN com a subquery, em vez de SELECT * FROM (...) q.
--   2. O SELECT tem que devolver `e.*`: r_enr e' ob_enrollments%ROWTYPE e uma coluna
--      extra (`rn`) quebraria a atribuicao.
--
-- METODO (reusar em qualquer funcao AO VIVO): esta migration NAO re-digita o ob_tick.
-- Ela LE o texto deployado com pg_get_functiondef, faz replace() APENAS no bloco do FOR
-- e re-executa; se o bloco nao bater exatamente, ABORTA sem alterar nada.
-- (licao do JWT corrompido por re-digitacao — ver memoria v3-outbound-machine)
DO $mig$
DECLARE
  v_src TEXT;
  v_old TEXT;
  v_new TEXT;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'ob_tick';

  IF v_src IS NULL THEN
    RAISE EXCEPTION 'ob_tick nao encontrada';
  END IF;

  v_old := $q$  FOR r_enr IN
    SELECT * FROM public.ob_enrollments
    WHERE status IN ('active','waiting') AND next_run_at <= NOW()
    ORDER BY next_run_at ASC
    LIMIT p_batch_size
    FOR UPDATE SKIP LOCKED
  LOOP$q$;

  v_new := $r$  -- Fair queuing: round-robin ENTRE campanhas, FIFO DENTRO de cada uma.
  -- Antes era FIFO global => a campanha com mais vencidos comia o batch inteiro.
  FOR r_enr IN
    SELECT e.* FROM public.ob_enrollments e
    JOIN (
      SELECT id, campaign_id, next_run_at,
             ROW_NUMBER() OVER (PARTITION BY campaign_id ORDER BY next_run_at) AS rn
      FROM public.ob_enrollments
      WHERE status IN ('active','waiting') AND next_run_at <= NOW()
    ) q ON q.id = e.id
    ORDER BY q.rn, q.next_run_at
    LIMIT p_batch_size
    FOR UPDATE OF e SKIP LOCKED
  LOOP$r$;

  IF position(v_old IN v_src) = 0 THEN
    RAISE EXCEPTION 'ob_tick: bloco alvo do FOR nao encontrado no texto deployado — ABORTADO (a funcao mudou desde a leitura; reler antes de aplicar)';
  END IF;

  EXECUTE replace(v_src, v_old, v_new);
END
$mig$;

-- Verificacao pos-aplicacao:
--   SELECT (pg_get_functiondef(p.oid) LIKE '%ROW_NUMBER() OVER (PARTITION BY campaign_id%') AS tem_fair_queuing,
--          (pg_get_functiondef(p.oid) LIKE '%ORDER BY next_run_at ASC%')                     AS sobrou_ordem_antiga
--     FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--    WHERE n.nspname='public' AND p.proname='ob_tick';
--   -> esperado: true, false
