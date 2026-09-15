-- ob_tick — ETAPA 2: prioridade "pronto-para-enviar" (cold-start) na subquery da fila
-- (Tarefa 3.0 / prd-fila-justa-tick · aplicado 2026-09-14 · Supabase nearsmart pbvjsixlqnuzcnqahbxu)
--
-- ESPELHO do que foi publicado via MCP apply_migration('ob_tick_cold_start_prioridade_envio').
-- O banco e a fonte da verdade; este arquivo e o snapshot honesto do patch aplicado.
--
-- DEFEITO 2 (o sintoma do PRD): dentro de UMA campanha de LinkedIn (ou de e-mail IA) o envio passa por uma
--   ETAPA PREPARATORIA antes do envio (lookup do grau no LinkedIn; geracao de copy no e-mail IA). O fair-queuing
--   ordenava a fila por `ROW_NUMBER() OVER (PARTITION BY campaign_id ORDER BY next_run_at)` — FIFO puro por tempo:
--   a matricula fresca que ainda precisa de PREPARO tem `next_run_at` mais antigo que a que ja foi preparada e
--   esta PRONTA PARA ENVIAR, entao o envio nunca alcanca o lote e a campanha pode ficar horas sem enviar nada.
--
-- CORRECAO (Etapa 2, aditiva e cirurgica): a chave da janela vira `ORDER BY <prio>, next_run_at`, com
--   prio=0 (pode tentar ENVIO agora) e prio=1 (ainda depende de PREPARO). A ordenacao externa continua
--   `q.rn, q.next_run_at` (round-robin ENTRE campanhas) e o desempate final continua `next_run_at`
--   (FIFO DENTRO de cada fase). A assinatura publica do ob_tick NAO muda.
--
-- SEMANTICA DE prio (0 = envio, 1 = preparo), por tipo do proximo passo (verificada no corpo VIVO do ob_tick):
--   * LinkedIn (st.type LIKE 'linkedin%'): prio=1 se `lo.id IS NULL OR lo.network_distance IS NULL`
--       (falta o lookup do grau — a 1a fase); senao prio=0. Verdade: o tick so envia o convite depois do lookup.
--   * E-mail IA (st.type='email' AND st.content ? 'prompt_id'): prio=1 se `eo.id IS NULL OR eo.status='awaiting_copy'`
--       (copy ainda nao gerada); senao prio=0. Confirmado no corpo vivo: o modo AI INSERE em email_outbox com
--       status='awaiting_copy' e so envia quando a copy fica pronta (gate `v_found_outbox`).
--   * E-mail template / wait / condition / end / demais: prio=0 (fase unica ou passo barato — nao penaliza).
--
-- OS 2 RETOQUES (aditivos, so na subquery `q` do FOR; a trava `FOR UPDATE OF e` NAO e tocada):
--   A) chave do ROW_NUMBER(): `ORDER BY en.next_run_at` -> `ORDER BY (CASE ... prio ...), en.next_run_at`.
--   B) dois LEFT JOIN proxy entre `LEFT JOIN ob_steps st` e o WHERE:
--        - `LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id`
--            uq_li_outbox_ob_enrollment (UNIQUE em ob_enrollment_id) garante 1:1 => SEM fan-out.
--        - `LEFT JOIN LATERAL (SELECT eo_in.id, eo_in.status FROM email_outbox ... LIMIT 1) eo`
--            !! DESVIO CONSCIENTE da techspec (que previa LEFT JOIN direto): o indice idx_email_outbox_enrollment
--            (ob_enrollment_id, ob_step_id) NAO e unique. Um LEFT JOIN direto poderia emitir 2+ linhas para a
--            mesma matricula (ha 0 duplicatas HOJE, mas o schema PERMITE), e o `JOIN q ON q.id=e.id` externo
--            processaria a matricula 2x no mesmo tick => ENVIO DUPLICADO (viola a Feature 5 do PRD). O LATERAL
--            +LIMIT 1 colapsa para <=1 linha, mantendo o predicado exato `eo.id IS NULL OR eo.status='awaiting_copy'`
--            e blindando a idempotencia por construcao. Usa o MESMO indice (Index Cond nos 2 campos, custo ~2.5/linha).
--   A restricao do Postgres (FOR UPDATE x WINDOW nao coexistem no mesmo nivel) e respeitada: window fica na
--   subquery `q`, FOR UPDATE OF e trava so a tabela base no nivel externo; o LATERAL vive DENTRO de `q`.
--
-- NAO-REGRESSAO DE RITMO (garantida por construcao): reverter os 2 retoques devolve o corpo a EXATAMENTE
--   46.323 bytes (o corpo pos-Etapa-1), sem um unico vestigio das adicoes (back_to_post_etapa1=true;
--   li_residue=0; lateral_residue=0; prio_residue=0; old_rownum_restored=true). Reordenar muda QUEM consome o
--   proximo token de pacing, nunca QUANTOS — caps/pacing/janelas/warm-up (ob_li_reserve_action, ob_email_reserve)
--   sao token buckets baseados em TEMPO. deflen 46.323 -> 47.699 (+1.376, so os 2 retoques).
--
-- MEDICAO AO VIVO (2026-09-14, read-only):
--   Standalone (espelho da nova subquery): 909 linhas == 909 matriculas distintas => no_fanout=TRUE.
--     prio0(pronto)=404, prio1(preparo)=505. Por tipo: email->prio0; linkedin_invite 355 pronto / 505 preparo;
--     linkedin_message->prio0.
--   Propriedade cold-start (rn com a nova chave): 0 campanhas violando (3 tinham as duas fases simultaneas;
--     em todas, TODA linha pronta veio antes de TODA linha de preparo).
--   Dry-run DEPOIS: email b200 -> processed=56 would_send=41 selected_not_sendable=0 dispatched=0
--                   li    b100 -> processed=100 would_send=4 skipped_cap=52 selected_not_sendable=0 dispatched=0
--                   all   b300 -> processed=300 would_send=107 selected_not_sendable=0 dispatched=0
--     (would_send/processed driftam com o pool vivo; as invariantes estaveis sao selected_not_sendable=0 e a
--      reversao byte-a-byte). Etapa 1 intacta (selected_not_sendable ainda presente).
--   EXPLAIN: idx_ob_enrollments_ready dirige (Index Cond next_run_at<=now()); ob_campaigns/ob_steps Seq Scan
--     triviais (13/192 linhas); li_outbox por Hash Join de 1 passada (custo ~1019); email_outbox pelo LATERAL
--     usando idx_email_outbox_enrollment (Index Cond nos 2 campos, custo ~2.51/linha). SEM indice novo.
--
-- METODO (ancora-aborta, mesmo padrao de fase2/ob_tick_fair_queuing.sql e da Etapa 1):
--   le o corpo VIVO com pg_get_functiondef, troca APENAS os 2 blocos-ancora, e ABORTA sem mudar nada se:
--   Etapa 1 estiver ausente, se a Etapa 2 ja estiver aplicada (idempotencia), se qualquer ancora nao bater
--   EXATAMENTE 1x, se as pos-condicoes falharem, ou se o plpgsql nao compilar (CREATE OR REPLACE valida).
DO $mig$
DECLARE
  v_src TEXT;
  v_new TEXT;
  a_old TEXT := $a$ROW_NUMBER() OVER (PARTITION BY en.campaign_id ORDER BY en.next_run_at) AS rn$a$;
  b_old TEXT := $b$LEFT JOIN public.ob_steps st ON st.id = en.next_step_id$b$;
  a_new TEXT := $A$ROW_NUMBER() OVER (PARTITION BY en.campaign_id
                              ORDER BY
                                -- Etapa 2 (cold-start): 0 = pode tentar ENVIO agora; 1 = ainda depende de ETAPA PREPARATORIA (lookup do grau no LinkedIn / copy do e-mail IA).
                                (CASE
                                   WHEN st.type LIKE 'linkedin%'
                                     THEN (CASE WHEN lo.id IS NULL OR lo.network_distance IS NULL THEN 1 ELSE 0 END)
                                   WHEN st.type = 'email' AND st.content ? 'prompt_id'
                                     THEN (CASE WHEN eo.id IS NULL OR eo.status = 'awaiting_copy' THEN 1 ELSE 0 END)
                                   ELSE 0
                                 END),
                                en.next_run_at) AS rn$A$;
  b_new TEXT := $B$LEFT JOIN public.ob_steps st ON st.id = en.next_step_id
      LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id                          -- Etapa 2: proxy do lookup LinkedIn; uq_li_outbox_ob_enrollment => 1:1 (sem fan-out)
      LEFT JOIN LATERAL (                                                                    -- Etapa 2: proxy da copy do e-mail IA. idx (enr,step) NAO e unique => LATERAL+LIMIT 1 blinda o fan-out (envio duplicado)
        SELECT eo_in.id, eo_in.status
          FROM public.email_outbox eo_in
         WHERE eo_in.ob_enrollment_id = en.id AND eo_in.ob_step_id = en.next_step_id
         ORDER BY eo_in.created_at DESC
         LIMIT 1
      ) eo ON true$B$;
BEGIN
  SELECT pg_get_functiondef('public.ob_tick(boolean,integer,boolean,text[])'::regprocedure) INTO v_src;
  IF v_src IS NULL THEN RAISE EXCEPTION 'ob_tick(boolean,integer,boolean,text[]) nao encontrada — ABORTADO'; END IF;

  -- pre-requisito: o corpo tem de estar POS-Etapa-1 (esta Etapa 2 le esse corpo)
  IF position('selected_not_sendable' IN v_src) = 0 THEN
    RAISE EXCEPTION 'Etapa 1 (selected_not_sendable) ausente no corpo vivo — aplique a Tarefa 2.0 antes — ABORTADO';
  END IF;

  -- idempotencia: Etapa 2 NAO pode ja estar aplicada
  IF position('LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id' IN v_src) <> 0 THEN
    RAISE EXCEPTION 'Etapa 2 (proxy li_outbox/prio) ja aplicada — ABORTADO';
  END IF;

  -- ancora-aborta: cada bloco-alvo tem de existir EXATAMENTE 1x
  IF (length(v_src)-length(replace(v_src,a_old,'')))/length(a_old) <> 1 THEN
    RAISE EXCEPTION 'ancora A (ROW_NUMBER ORDER BY next_run_at) nao unica/ausente — ABORTADO';
  END IF;
  IF (length(v_src)-length(replace(v_src,b_old,'')))/length(b_old) <> 1 THEN
    RAISE EXCEPTION 'ancora B (LEFT JOIN ob_steps) nao unica/ausente — ABORTADO';
  END IF;

  v_new := v_src;
  v_new := replace(v_new, a_old, a_new);
  v_new := replace(v_new, b_old, b_new);

  -- pos-condicoes: os retoques entraram e o esqueleto critico continua intacto
  IF position('LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond proxy li_outbox falhou'; END IF;
  IF position('LEFT JOIN LATERAL (' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond proxy email LATERAL falhou'; END IF;
  IF position($j$CASE WHEN lo.id IS NULL OR lo.network_distance IS NULL THEN 1 ELSE 0 END$j$ IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond prio LinkedIn falhou'; END IF;
  IF position($j$CASE WHEN eo.id IS NULL OR eo.status = 'awaiting_copy' THEN 1 ELSE 0 END$j$ IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond prio e-mail IA falhou'; END IF;
  IF position('ORDER BY q.rn, q.next_run_at' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond round-robin externo (ORDER BY q.rn) sumiu — ABORTADO'; END IF;
  IF position('FOR UPDATE OF e SKIP LOCKED' IN v_new) = 0 THEN RAISE EXCEPTION 'pos-cond FOR UPDATE OF e sumiu — ABORTADO'; END IF;
  IF position(a_old IN v_new) <> 0 THEN RAISE EXCEPTION 'pos-cond: padrao antigo do ROW_NUMBER ainda presente — ABORTADO'; END IF;

  EXECUTE v_new;  -- CREATE OR REPLACE valida o plpgsql; se nao compilar, rollback total
END
$mig$;

-- Verificacao pos-aplicacao (read-only):
--   SELECT (pg_get_functiondef(p.oid) LIKE '%LEFT JOIN public.li_outbox lo ON lo.ob_enrollment_id = en.id%') AS tem_proxy_li,
--          (pg_get_functiondef(p.oid) LIKE '%LEFT JOIN LATERAL%')                                            AS tem_proxy_email_lateral,
--          (pg_get_functiondef(p.oid) LIKE '%ROW_NUMBER() OVER (PARTITION BY en.campaign_id ORDER BY en.next_run_at) AS rn%') AS sobrou_chave_antiga
--     FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--    WHERE n.nspname='public' AND p.proname='ob_tick';   -- esperado: true, true, false
--   SELECT (public.ob_tick(true,300,false) ->> 'selected_not_sendable')::int AS snn,   -- 0 (Etapa 1 intacta)
--          (public.ob_tick(true,300,false) ->> 'dispatched')::int            AS disp;  -- 0 (dry-run read-only)
