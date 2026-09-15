-- ob_tick — ETAPA 1: FILTRO DE CAMPANHA ENVIÁVEL + contador selected_not_sendable
-- (Tarefa 2.0 / prd-fila-justa-tick · aplicado 2026-09-14 · Supabase nearsmart pbvjsixlqnuzcnqahbxu)
--
-- ESPELHO do que foi publicado via MCP apply_migration('ob_tick_fila_justa_enviaveis').
-- O banco é a fonte da verdade; este arquivo é o snapshot honesto do patch aplicado.
--
-- DEFEITO 1 (a raiz): a subquery da fila do FOR selecionava matrículas SEM olhar o estado da
--   campanha. ~89% do lote era de campanhas pausadas/arquivadas/concluídas, descartadas uma a uma
--   dentro do laço (guard `IF r_camp.status IN (...) THEN CONTINUE`) — capacidade queimada em trabalho
--   nulo, NOS DOIS CANAIS (a seleção é compartilhada).
--
-- MEDIÇÃO AO VIVO (baseline, read-only, 2026-09-14):
--   Composição da fila vencida (R1): não-enviável = 8.746 (email) + 5.486 (linkedin) = 14.232;
--   enviável = 581 + 1.067 + 137 = 1.785  =>  88,9% de desperdício.
--   Dry-run ANTES:  email b200 -> processed=200 would_send=45  advanced=16 waiting=3  (derived_not_sendable=134)
--                   li    b100 -> processed=100 would_send=2   advanced=0  waiting=11 skipped_cap=24 (derived=60)
--   Dry-run DEPOIS: email b200 -> processed=200 would_send=113 advanced=45 waiting=21 selected_not_sendable=0
--                   li    b100 -> processed=100 would_send=4   advanced=7  waiting=22 skipped_cap=57 selected_not_sendable=0
--   => o lote passa a ser 100% enviável; `selected_not_sendable`=0 (prova standing de 0% de desperdício).
--   `processed` fica no tamanho do batch porque o enviável vencido (581/1.067) excede o batch (200/100);
--   quando o enviável for menor que o batch, `processed` cai para o volume enviável.
--
-- NÃO-REGRESSÃO DE RITMO (garantida por construção): o caminho de processamento de QUALQUER matrícula
--   enviável fica byte-a-byte igual (prova: reverter os 4 retoques devolve o corpo aos 45.839 bytes
--   originais). Caps/pacing/janelas/warm-up (ob_li_budget, ob_li_reserve_action, ob_email_reserve) são
--   token buckets baseados em TEMPO — reordenar/filtrar muda QUEM consome o próximo token, nunca QUANTOS.
--
-- OS 4 RETOQUES (aditivos, só no bloco do FOR + declaração + guard + JSON de retorno):
--   A) subquery: JOIN public.ob_campaigns c ... AND c.status NOT IN ('paused','archived','completed')
--      -> espelha o guard interno; tira a matrícula não-enviável ANTES de ocupar vaga do p_batch_size.
--   B) DECLARE: novo contador  v_selected_not_sendable INTEGER := 0;
--   C) guard interno MANTIDO (defesa em profundidade p/ corrida seleção<->processamento) e passa a
--      INCREMENTAR o contador antes do CONTINUE.
--   D) RETURN jsonb: expõe 'selected_not_sendable' (deve ficar 0 pós-correção).
--   A ROW_NUMBER()/ORDER BY next_run_at do fair-queuing fica INTACTA (é alvo da Etapa 2 / Tarefa 3.0).
--
-- MÉTODO (âncora-aborta, mesmo padrão de fase2/ob_tick_fair_queuing.sql — lição do JWT re-digitado):
--   lê o corpo VIVO com pg_get_functiondef, troca APENAS os 4 blocos-âncora, e ABORTA sem mudar nada se
--   qualquer âncora não bater EXATAMENTE 1x, se o contador já existir, ou se o plpgsql não compilar.
--   Reexecutar este arquivo é SEGURO: aborta com "selected_not_sendable ja existe" (idempotência).
DO $mig$
DECLARE
  v_src TEXT;
  v_new TEXT;
  a_old TEXT := $a$LEFT JOIN public.ob_steps st ON st.id = en.next_step_id$a$;
  b_old TEXT := $b$BEGIN
  BEGIN
    SELECT decrypted_secret INTO v_ob_secret$b$;
  c_old TEXT := $c$IF r_camp.status IN ('paused','archived','completed') THEN$c$;
  d_old TEXT := $d$'completed', v_completed, 'errors', v_errors,$d$;
  a_new TEXT := $A$JOIN public.ob_campaigns c ON c.id = en.campaign_id AND c.status NOT IN ('paused','archived','completed')  -- Etapa 1: so campanha enviavel ocupa vaga do batch
      LEFT JOIN public.ob_steps st ON st.id = en.next_step_id$A$;
  b_new TEXT := $B$  v_selected_not_sendable INTEGER := 0;  -- Etapa 1: matriculas nao-enviaveis alcancadas (guard = defesa em profundidade; deve ficar 0)
BEGIN
  BEGIN
    SELECT decrypted_secret INTO v_ob_secret$B$;
  c_new TEXT := $C$IF r_camp.status IN ('paused','archived','completed') THEN
        v_selected_not_sendable := v_selected_not_sendable + 1;  -- Etapa 1: so pega corrida selecao<->processamento (deve ficar 0)$C$;
  d_new TEXT := $D$'completed', v_completed, 'errors', v_errors, 'selected_not_sendable', v_selected_not_sendable,$D$;
BEGIN
  SELECT pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure) INTO v_src;
  IF v_src IS NULL THEN RAISE EXCEPTION 'ob_tick(boolean,integer,boolean,text[]) nao encontrada'; END IF;

  -- âncora-aborta: cada bloco tem de existir EXATAMENTE 1x
  IF (length(v_src)-length(replace(v_src,a_old,'')))/length(a_old) <> 1 THEN RAISE EXCEPTION 'ancora A (LEFT JOIN ob_steps) nao unica/ausente — ABORTADO'; END IF;
  IF (length(v_src)-length(replace(v_src,b_old,'')))/length(b_old) <> 1 THEN RAISE EXCEPTION 'ancora B (DECLARE->BEGIN) nao unica/ausente — ABORTADO'; END IF;
  IF (length(v_src)-length(replace(v_src,c_old,'')))/length(c_old) <> 1 THEN RAISE EXCEPTION 'ancora C (guard r_camp.status) nao unica/ausente — ABORTADO'; END IF;
  IF (length(v_src)-length(replace(v_src,d_old,'')))/length(d_old) <> 1 THEN RAISE EXCEPTION 'ancora D (RETURN json) nao unica/ausente — ABORTADO'; END IF;

  -- aditivo: o contador NAO pode existir ainda (evita dupla aplicacao)
  IF position('selected_not_sendable' IN v_src) <> 0 THEN RAISE EXCEPTION 'selected_not_sendable ja existe — ABORTADO (Etapa 1 ja aplicada?)'; END IF;

  v_new := v_src;
  v_new := replace(v_new, a_old, a_new);
  v_new := replace(v_new, b_old, b_new);
  v_new := replace(v_new, c_old, c_new);
  v_new := replace(v_new, d_old, d_new);

  -- pos-condicoes (presenca dos 4 retoques) antes de aplicar
  IF position('JOIN public.ob_campaigns c ON c.id = en.campaign_id' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond A falhou'; END IF;
  IF position('v_selected_not_sendable INTEGER := 0' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond B (decl) falhou'; END IF;
  IF position('v_selected_not_sendable := v_selected_not_sendable + 1' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond C (incremento) falhou'; END IF;
  IF position($j$'selected_not_sendable', v_selected_not_sendable$j$ IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond D (json) falhou'; END IF;

  EXECUTE v_new;  -- CREATE OR REPLACE valida o corpo plpgsql; se nao compilar, rollback
END
$mig$;

-- Verificação pós-aplicação (read-only):
--   SELECT (pg_get_functiondef(p.oid) LIKE '%JOIN public.ob_campaigns c ON c.id = en.campaign_id%') AS tem_filtro_enviavel,
--          (pg_get_functiondef(p.oid) LIKE '%''selected_not_sendable'', v_selected_not_sendable%')   AS tem_contador_no_json
--     FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--    WHERE n.nspname='public' AND p.proname='ob_tick';   -- esperado: true, true
--   SELECT (public.ob_tick(true,200,false,ARRAY['email']) ->> 'selected_not_sendable')::int;  -- esperado: 0
