-- P3 do Resend Batch — PATCH do ob_tick (aplicada 16/08/2026, migration ob_tick_batch_send_handoff)
--
-- METODO (o reusavel do repo): NAO se re-digita uma funcao de 44KB em producao. A migration LE o
-- pg_get_functiondef DEPLOYADO, faz replace() so nos blocos-alvo e ABORTA se a ancora nao casar
-- exatamente 1 vez.
--
-- ⚠️ O ob_tick tem DOIS caminhos de e-mail e a campanha ao vivo em volume ("Teste Wagner Signals")
--    roda no de TEMPLATE. Patchar so o de IA nao teria efeito nenhum na producao:
--      A) modo IA  (step.content.prompt_id): outbox nasce 'awaiting_copy' -> gen-email-copy ->
--         'queued' -> reserva token -> 'sending' + push
--      B) modo TEMPLATE: reserva token -> INSERT ja 'queued' + push imediato (sem branch separado)
--
-- DESENHO: a reserva do token FICA NO TICK nos dois modos => pacing, cap diario e fair queuing
-- ficam IDENTICOS ao modo normal. O lote so colapsa o HTTP. A linha vai p/ 'batching' e o drainer
-- (edge email-push-batch, cron ob_drain_email) manda ate 100 numa unica request.
--
-- 'batching' NUNCA vira retry/erro no tick (de proposito): a unica saida e o drainer. Se o drainer
-- morrer, o alerta 'batch_stuck' abre no Discord (>45min) — ver ob_drain_email_cron_and_batch_stuck_alert.sql.
-- Retry automatico aqui reintroduziria risco de envio DUPLICADO correndo com o drainer.
--
-- RECUPERACAO MANUAL (drainer fora do ar e preciso escoar pelo caminho antigo):
--   update ob_campaigns set batch_send=false where id='<campanha>';
--   update email_outbox set status='queued' where status='batching' and ob_enrollment_id in
--     (select id from ob_enrollments where campaign_id='<campanha>');
--   -- atencao: o token JA foi consumido; ao voltar p/ 'queued' o tick reserva OUTRO (conta 2x no cap do dia)

DO $mig$
DECLARE
  v_src TEXT; v_n INTEGER;
  v_old_a TEXT; v_new_a TEXT;
  v_old_b TEXT; v_new_b TEXT;
  v_old_c TEXT; v_new_c TEXT;
BEGIN
  SELECT pg_get_functiondef(p.oid) INTO v_src
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE p.proname = 'ob_tick' AND n.nspname = 'public';

  IF v_src IS NULL THEN RAISE EXCEPTION 'ob_tick nao encontrada'; END IF;
  IF position('batch_send' IN v_src) > 0 THEN RAISE EXCEPTION 'ob_tick ja contem batch_send (patch ja aplicado?)'; END IF;

  -- ══ A) modo IA: branch 'queued' (token ja reservado) ══
  v_old_a := $a$              UPDATE public.email_outbox SET status='sending', updated_at=NOW()
                WHERE id=v_outbox.id AND status='queued';
              PERFORM net.http_post(
                url := c_push_url,
                headers := jsonb_build_object('Content-Type','application/json','x-ob-secret', v_ob_secret),
                body := jsonb_build_object('enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id),
                timeout_milliseconds := 15000);
              UPDATE public.ob_enrollments
                SET current_step_id=r_step.id, next_run_at=NOW()+INTERVAL '5 minutes' WHERE id=r_enr.id;
              v_dispatched := v_dispatched + 1;

            ELSIF v_outbox.status = 'sending' AND v_outbox.updated_at > NOW()-INTERVAL '10 minutes' THEN
              v_waiting := v_waiting + 1; CONTINUE;$a$;

  v_new_a := $a$              IF COALESCE(r_camp.batch_send, FALSE) THEN
                -- BATCH: sem push per-send. O token JA foi reservado acima (pacing e cap por sender
                -- identicos ao modo normal); a linha fica 'batching' e o drainer (edge email-push-batch,
                -- cron ob_drain_email) colapsa ate 100 numa unica request /emails/batch.
                UPDATE public.email_outbox SET status='batching', updated_at=NOW()
                  WHERE id=v_outbox.id AND status='queued';
              ELSE
                UPDATE public.email_outbox SET status='sending', updated_at=NOW()
                  WHERE id=v_outbox.id AND status='queued';
                PERFORM net.http_post(
                  url := c_push_url,
                  headers := jsonb_build_object('Content-Type','application/json','x-ob-secret', v_ob_secret),
                  body := jsonb_build_object('enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id),
                  timeout_milliseconds := 15000);
              END IF;
              UPDATE public.ob_enrollments
                SET current_step_id=r_step.id, next_run_at=NOW()+INTERVAL '5 minutes' WHERE id=r_enr.id;
              v_dispatched := v_dispatched + 1;

            ELSIF v_outbox.status = 'batching' THEN
              -- aguardando o drainer. NUNCA vira erro/retry aqui de proposito: a unica saida e' o
              -- drainer (ou desligar a flag e requeue manual) => zero risco de envio duplicado.
              IF NOT p_dry_run THEN
                UPDATE public.ob_enrollments SET next_run_at=NOW()+INTERVAL '5 minutes' WHERE id=r_enr.id;
              END IF;
              v_waiting := v_waiting + 1; CONTINUE;

            ELSIF v_outbox.status = 'sending' AND v_outbox.updated_at > NOW()-INTERVAL '10 minutes' THEN
              v_waiting := v_waiting + 1; CONTINUE;$a$;

  -- ══ B) modo TEMPLATE: insert + push imediato (caminho da campanha ao vivo) ══
  v_old_b := $b$              '<'||r_enr.id||'-'||r_step.id||'@'||COALESCE(v_sender_domain,'mail.luby.com.br')||'>',
              'queued');

            PERFORM net.http_post(
              url := c_push_url,
              headers := jsonb_build_object('Content-Type','application/json','x-ob-secret', v_ob_secret),
              body := jsonb_build_object('enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id),
              timeout_milliseconds := 15000);$b$;

  v_new_b := $b$              '<'||r_enr.id||'-'||r_step.id||'@'||COALESCE(v_sender_domain,'mail.luby.com.br')||'>',
              CASE WHEN COALESCE(r_camp.batch_send, FALSE) THEN 'batching' ELSE 'queued' END);

            -- BATCH: sem push per-send; o drainer (email-push-batch) leva as linhas 'batching'.
            IF NOT COALESCE(r_camp.batch_send, FALSE) THEN
              PERFORM net.http_post(
                url := c_push_url,
                headers := jsonb_build_object('Content-Type','application/json','x-ob-secret', v_ob_secret),
                body := jsonb_build_object('enrollment_id',r_enr.id,'step_id',r_step.id,'lead_id',r_lead.id),
                timeout_milliseconds := 15000);
            END IF;$b$;

  -- ══ C) modo TEMPLATE: 'batching' e' espera, nunca retry ══
  v_old_c := $c$          ELSIF v_outbox.status IN ('queued','sending')
                AND v_outbox.created_at > NOW()-INTERVAL '10 minutes' THEN
            v_waiting := v_waiting + 1;
            CONTINUE;$c$;

  v_new_c := $c$          ELSIF v_outbox.status = 'batching' THEN
            -- aguardando o drainer (cron ob_drain_email). Sem retry/erro aqui de proposito.
            IF NOT p_dry_run THEN
              UPDATE public.ob_enrollments SET next_run_at=NOW()+INTERVAL '5 minutes' WHERE id=r_enr.id;
            END IF;
            v_waiting := v_waiting + 1;
            CONTINUE;

          ELSIF v_outbox.status IN ('queued','sending')
                AND v_outbox.created_at > NOW()-INTERVAL '10 minutes' THEN
            v_waiting := v_waiting + 1;
            CONTINUE;$c$;

  v_n := (length(v_src) - length(replace(v_src, v_old_a, ''))) / length(v_old_a);
  IF v_n <> 1 THEN RAISE EXCEPTION 'ancora A casou % vezes (esperado 1)', v_n; END IF;
  v_src := replace(v_src, v_old_a, v_new_a);

  v_n := (length(v_src) - length(replace(v_src, v_old_b, ''))) / length(v_old_b);
  IF v_n <> 1 THEN RAISE EXCEPTION 'ancora B casou % vezes (esperado 1)', v_n; END IF;
  v_src := replace(v_src, v_old_b, v_new_b);

  v_n := (length(v_src) - length(replace(v_src, v_old_c, ''))) / length(v_old_c);
  IF v_n <> 1 THEN RAISE EXCEPTION 'ancora C casou % vezes (esperado 1)', v_n; END IF;
  v_src := replace(v_src, v_old_c, v_new_c);

  v_n := (length(v_src) - length(replace(v_src, 'batch_send', ''))) / length('batch_send');
  IF v_n <> 3 THEN RAISE EXCEPTION 'esperado 3 referencias a batch_send, achei %', v_n; END IF;

  EXECUTE v_src;
END
$mig$;
