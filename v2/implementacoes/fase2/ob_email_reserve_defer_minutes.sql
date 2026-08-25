-- CAPACIDADE DE ENVIO EM MASSA — reserva com motivo + adiamento em MINUTOS
-- (aplicado 24/07/2026; objetivo declarado do motor: suportar envio em massa)
--
-- ═══ O PROBLEMA (medido, não estimado) ═══════════════════════════════════════
--
-- Teto real do canal e-mail antes desta correção: ~585/dia — e o limitador NÃO era
-- o número de caixas, era o motor.
--
-- 1) Cada sender só conseguia enviar 1 e-mail POR TICK.
--    `NOW()` no Postgres é o horário de início da TRANSAÇÃO, e o loop inteiro do
--    ob_tick roda numa transação só. A 1ª reserva grava last_sent_at = NOW(); a 2ª
--    compara NOW() - NOW() = 0 contra min_interval_min (10) e falha.
--    PROVA (3 chamadas na mesma transação):  true, false, false
--
-- 2) E a falha custava 24 HORAS.
--    `ob_email_try_reserve` devolvia só TRUE/FALSE, então o ob_tick não distinguia
--      'cap'      → o sender esgotou o limite do DIA         ⇒ adiar 1 dia faz sentido
--      'interval' → falta esperar min_interval_min MINUTOS    ⇒ adiar 1 dia é absurdo
--    Os dois caíam no mesmo ramo → `ob_next_sending_day(1,…)` = próximo dia útil às 9h.
--    Resultado: uma disputa de 10 minutos jogava o enrollment para o dia seguinte, e a
--    fila do sender nunca drenava. Explica o `skipped_cap` de 116 em 203 já observado.
--
-- ═══ O QUE MUDOU ═════════════════════════════════════════════════════════════
--
-- `ob_email_reserve()` (função NOVA) faz a MESMA reserva atômica, mas devolve o motivo:
--     ok | cap | interval | inactive | not_found
-- (a antiga `ob_email_try_reserve` continua existindo e intacta)
--
-- No ob_tick, os dois caminhos de e-mail (IA e template) passaram a tratar:
--     'interval'                    → adia MINUTOS, escalonando por sender no tick
--     'cap'/'inactive'/'not_found'  → próximo dia útil (comportamento antigo, correto)
--
-- O escalonamento (1º adiado do sender → +1 intervalo, 2º → +2, 3º → +3 …) evita
-- *thundering herd*: sem ele todos voltariam no mesmo tick seguinte, 90% falhariam de
-- novo e queimariam o batch. Com ele, a fila de cada sender se espalha sozinha ao longo
-- do dia, respeitando o min_interval.
--
-- ═══ PROVA E2E (transação revertida, nenhum e-mail enviado) ══════════════════
--   Cenário: 3 e-mails do MESMO sender, no MESMO tick, com o sender já dentro do intervalo.
--   Retorno do tick: deferred_interval = 3, skipped_cap = 0
--   Reagendamento:  Defer 1 → +10 min · Defer 2 → +20 min · Defer 3 → +30 min
--                   foi_jogado_para_outro_dia = false nos três
--   ANTES: os três iriam para amanhã às 9h.
--   (o teste pausou as demais campanhas dentro da transação p/ não tocar na Talent, e
--    forçou last_sent_at = NOW() p/ que TODAS as reservas falhassem ⇒ zero envio real)
--
-- ═══ ATENÇÃO AO SUBIR A FREQUÊNCIA DO TICK ═══════════════════════════════════
-- Para o min_interval ser o limitador REAL, o tick precisa rodar mais frequentemente
-- que ele (hoje os dois são 10 min ⇒ dessincroniza e o sender rende ~metade).
-- MAS: `v_li_burst` é variável LOCAL do ob_tick, resetada a cada execução, e o cap
-- `li_senders.burst_per_tick` (=3) é POR TICK. Dobrar a frequência do cron DOBRA o
-- ritmo de convites do LinkedIn da Talent AO VIVO — os caps diários seguram o total,
-- mas o RITMO é justamente o que protege o warm-up das contas.
-- ⇒ Não subir a frequência antes de desacoplar (crons separados por canal, ou burst
--   medido por unidade de TEMPO em vez de por tick).
DO $mig$
DECLARE
  v_src TEXT; v_before TEXT;
  v_decl_old TEXT; v_decl_new TEXT;
  v_ai_old TEXT; v_ai_new TEXT;
  v_tpl_old TEXT; v_tpl_new TEXT;
  v_ret_old TEXT; v_ret_new TEXT;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'ob_tick';
  IF v_src IS NULL THEN RAISE EXCEPTION 'ob_tick nao encontrada'; END IF;
  v_before := v_src;

  v_decl_old := '  v_processed     INTEGER := 0;';
  v_decl_new := '  -- reserva de e-mail com motivo (cap x interval)'||chr(10)||
                '  v_reserve       TEXT;'||chr(10)||
                '  v_em_defer      JSONB := ''{}''::jsonb;  -- adiamentos por sender NESTE tick'||chr(10)||
                '  v_defer_n       INTEGER;'||chr(10)||
                '  v_retry_at      TIMESTAMPTZ;'||chr(10)||
                '  v_deferred      INTEGER := 0;'||chr(10)||
                '  v_processed     INTEGER := 0;';
  IF position(v_decl_old IN v_src) = 0 THEN RAISE EXCEPTION 'bloco DECLARE nao bateu — ABORTADO'; END IF;
  v_src := replace(v_src, v_decl_old, v_decl_new);

  v_ai_old :=
'              IF NOT public.ob_email_try_reserve(r_enr.assigned_email_sender_id, r_camp.timezone) THEN
                UPDATE public.ob_enrollments
                  SET next_run_at = public.ob_next_sending_day(1, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
                WHERE id=r_enr.id;
                v_skipped_cap := v_skipped_cap + 1; CONTINUE;
              END IF;';
  v_ai_new :=
'              v_reserve := public.ob_email_reserve(r_enr.assigned_email_sender_id, r_camp.timezone);
              IF v_reserve <> ''ok'' THEN
                IF v_reserve = ''interval'' THEN
                  -- falta esperar MINUTOS, nao um dia. Escalona por sender dentro do tick.
                  v_defer_n := COALESCE((v_em_defer->>r_enr.assigned_email_sender_id::text)::int, 0) + 1;
                  v_em_defer := jsonb_set(v_em_defer, ARRAY[r_enr.assigned_email_sender_id::text], to_jsonb(v_defer_n));
                  SELECT NOW() + ((GREATEST(COALESCE(min_interval_min,5),1) * v_defer_n) || '' minutes'')::interval
                    INTO v_retry_at FROM public.email_senders WHERE id = r_enr.assigned_email_sender_id;
                  IF NOT p_dry_run THEN
                    UPDATE public.ob_enrollments
                      SET next_run_at = COALESCE(v_retry_at, NOW() + INTERVAL ''10 minutes'') WHERE id=r_enr.id;
                  END IF;
                  v_deferred := v_deferred + 1;
                ELSE
                  IF NOT p_dry_run THEN
                    UPDATE public.ob_enrollments
                      SET next_run_at = public.ob_next_sending_day(1, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
                    WHERE id=r_enr.id;
                  END IF;
                  v_skipped_cap := v_skipped_cap + 1;
                END IF;
                CONTINUE;
              END IF;';
  IF position(v_ai_old IN v_src) = 0 THEN RAISE EXCEPTION 'reserva do caminho IA nao bateu — ABORTADO'; END IF;
  v_src := replace(v_src, v_ai_old, v_ai_new);

  v_tpl_old :=
'            IF NOT public.ob_email_try_reserve(r_enr.assigned_email_sender_id, r_camp.timezone) THEN
              UPDATE public.ob_enrollments
                SET next_run_at = public.ob_next_sending_day(1, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
              WHERE id=r_enr.id;
              v_skipped_cap := v_skipped_cap + 1; CONTINUE;
            END IF;';
  v_tpl_new :=
'            v_reserve := public.ob_email_reserve(r_enr.assigned_email_sender_id, r_camp.timezone);
            IF v_reserve <> ''ok'' THEN
              IF v_reserve = ''interval'' THEN
                v_defer_n := COALESCE((v_em_defer->>r_enr.assigned_email_sender_id::text)::int, 0) + 1;
                v_em_defer := jsonb_set(v_em_defer, ARRAY[r_enr.assigned_email_sender_id::text], to_jsonb(v_defer_n));
                SELECT NOW() + ((GREATEST(COALESCE(min_interval_min,5),1) * v_defer_n) || '' minutes'')::interval
                  INTO v_retry_at FROM public.email_senders WHERE id = r_enr.assigned_email_sender_id;
                UPDATE public.ob_enrollments
                  SET next_run_at = COALESCE(v_retry_at, NOW() + INTERVAL ''10 minutes'') WHERE id=r_enr.id;
                v_deferred := v_deferred + 1;
              ELSE
                UPDATE public.ob_enrollments
                  SET next_run_at = public.ob_next_sending_day(1, r_camp.active_days, r_camp.start_hour, r_camp.timezone)
                WHERE id=r_enr.id;
                v_skipped_cap := v_skipped_cap + 1;
              END IF;
              CONTINUE;
            END IF;';
  IF position(v_tpl_old IN v_src) = 0 THEN RAISE EXCEPTION 'reserva do caminho TEMPLATE nao bateu — ABORTADO'; END IF;
  v_src := replace(v_src, v_tpl_old, v_tpl_new);

  v_ret_old := '''skipped_cap'', v_skipped_cap,';
  v_ret_new := '''skipped_cap'', v_skipped_cap, ''deferred_interval'', v_deferred,';
  IF position(v_ret_old IN v_src) = 0 THEN RAISE EXCEPTION 'bloco de RETURN nao bateu — ABORTADO'; END IF;
  v_src := replace(v_src, v_ret_old, v_ret_new);

  IF v_src = v_before THEN RAISE EXCEPTION 'nada mudou — ABORTADO'; END IF;
  EXECUTE v_src;
END
$mig$;

-- A função nova (criada em migration própria: ob_email_reserve_with_reason)
--   public.ob_email_reserve(uuid, text) RETURNS text  -- ok|cap|interval|inactive|not_found
--
-- Verificação pós-aplicação:
--   SELECT (pg_get_functiondef(p.oid) LIKE '%ob_email_reserve(r_enr%')  AS usa_reserva_com_motivo,
--          (pg_get_functiondef(p.oid) LIKE '%ob_email_try_reserve%')    AS sobrou_a_antiga,
--          (pg_get_functiondef(p.oid) LIKE '%deferred_interval%')       AS expoe_contador
--     FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
--    WHERE n.nspname='public' AND p.proname='ob_tick';
--   -> esperado: true, false, true
