-- alertas_14f_reprocessar_4_networking_rollback.sql — desfaz alertas_14f_reprocessar_4_networking.sql (tarefa 13.8)
--
-- Devolve as 4 matrículas a status='error', 'li_max_attempts', error_at original, next_run_at nulo; li_outbox.attempts=6
-- e o motivo antigo. O passo do LinkedIn:
--   - ainda sem copy ('pending'/'failed', sem texto): volta a 'failed' "LLM sem campo util" — o estado de 23/11;
--   - com copy gerada e NÃO enviada ('copy_ready'): volta a 'pending' SEM texto (body_text e char_count nulos, sem
--     error_reason). Sem isso, uma reativação futura iria direto ao envio da copy velha (com body_text preenchido o tick
--     pula a geração) e o 14f não poderia ser rodado de novo (a guarda dele exige passo sem texto; aceita 'pending').
--     li_outbox.first_message/char_count_msg ficam com a copy gerada (a gen-li-copy a espelha ali): sem efeito, porque o
--     tick só envia passo 'copy_ready' ou com body_text, e antes disso gera de novo e sobrescreve o espelho.
--
-- SÓ DESFAZ O QUE AINDA NÃO SAIU. Uma mensagem enviada pelo LinkedIn não volta. Aborta inteiro (nada gravado) e diz qual
-- matrícula quando:
--   - o passo já está 'sent' (ou em qualquer status fora de pending/failed/copy_ready), ou a matrícula já andou;
--   - há chamada EM VOO para ela (review C, M1): uma requisição na fila do pg_net (net.http_request_queue) que cita o
--     li_outbox dela, ou next_run_at nos próximos 6 min. O ob_tick marca next_run_at = +3 min ao mandar gerar a copy e
--     +5 min ao mandar enviar, e o pg_net só drena a fila ~2 min depois; a unipile-push não confere o status da
--     matrícula. Nessa janela, pôr a matrícula em 'error' NÃO segura a mensagem: ela sai assim mesmo.
--     O arquivo trava as 4 matrículas (FOR UPDATE) antes da guarda, para não correr com um tick que esteja despachando.
--     → Se abortar por "em voo": esperar ~10 min e rodar de novo. Ou o passo vira 'sent' (não há o que desfazer), ou
--       volta a ser desfazível. Uma espera longa de janela fechada (+45 min) ou de cota (+2/+3 h) não aborta: ali não há
--       nada em voo.
-- Não apaga as linhas 'enrollment_reprocessed' de ob_activities (o MCP recusa DELETE): grava uma
-- 'enrollment_reprocess_reverted' ao lado. Canal: execute_sql do MCP.

do $desfaz$
declare
  c_antes constant jsonb := jsonb_build_object(
    '9c2ac1f1-7e5a-4f22-a0b9-1e2798cd11b1', '2026-11-23 16:21:00.078157+00',
    '792d7a5c-d1c0-426d-943c-1519bd12ab81', '2026-11-23 18:37:00.184831+00',
    '7d571e64-87c7-45f5-b29d-154cba6f35a8', '2026-11-23 23:11:00.106897+00',
    '5c54b962-6c30-4c11-8481-e05b3898e2df', '2026-11-23 18:25:00.17877+00');
  c_voo   constant interval := interval '6 minutes';
  c_alvo  uuid[];
  r       record;
  v_falha text := '';
  v_n     integer;
begin
  select array_agg(k::uuid) into c_alvo from jsonb_object_keys(c_antes) k;

  -- trava as 4 antes de olhar: se um ob_tick estiver com elas (FOR UPDATE SKIP LOCKED), espera ele terminar e a guarda
  -- abaixo já vê o que ele despachou; enquanto isso, os ticks seguintes pulam as 4.
  perform 1 from public.ob_enrollments where id = any(c_alvo) for update;

  for r in
    select e.id, e.status, e.next_run_at, st.type as st_type, lo.id as loid, los.status as los_status,
           exists (select 1 from net.http_request_queue q
                    where position(lo.id::text in convert_from(q.body, 'UTF8')) > 0) as na_fila
      from public.ob_enrollments e
      left join public.ob_steps st on st.id = e.next_step_id
      left join public.li_outbox lo on lo.ob_enrollment_id = e.id
      left join public.li_outbox_steps los on los.outbox_id = lo.id and los.step_no = st.sort_order
     where e.id = any(c_alvo)
  loop
    if r.status not in ('active','waiting') or coalesce(r.st_type,'') <> 'linkedin_message' then
      v_falha := v_falha || format(' [%s matricula %s, passo %s: ja andou ou mudou]', r.id, r.status, r.st_type); end if;
    if coalesce(r.los_status,'') not in ('pending','failed','copy_ready') then
      v_falha := v_falha || format(' [%s passo_li %s: a mensagem ja saiu ou o passo mudou]', r.id, r.los_status); end if;
    if r.na_fila or (r.next_run_at > now() and r.next_run_at <= now() + c_voo) then
      v_falha := v_falha || format(' [%s chamada em voo (fila do pg_net=%s, next_run_at em %s s): esperar ~10 min e rodar de novo]',
                                   r.id, r.na_fila, greatest(0, round(extract(epoch from (r.next_run_at - now()))))); end if;
  end loop;
  if v_falha <> '' then
    raise exception 'ROLLBACK 14f ABORTADO, nada gravado:%', v_falha;
  end if;

  -- passo: copy gerada e não enviada -> 'pending' sem texto; ainda sem copy -> o 'failed' de 23/11
  update public.li_outbox_steps los
     set status       = case when los.status = 'copy_ready' then 'pending' else 'failed' end,
         error_reason = case when los.status = 'copy_ready' then null else 'LLM sem campo util' end,
         body_text    = null,
         char_count   = null
    from public.li_outbox lo, public.ob_enrollments e, public.ob_steps st
   where lo.id = los.outbox_id and e.id = lo.ob_enrollment_id and st.id = e.next_step_id
     and los.step_no = st.sort_order and e.id = any(c_alvo)
     and los.status in ('pending','failed','copy_ready');
  get diagnostics v_n = row_count;
  if v_n <> 4 then raise exception 'ROLLBACK 14f ABORTADO: li_outbox_steps % linha(s)', v_n; end if;

  update public.li_outbox
     set attempts = 6, error_reason = 'gen_copy: LLM sem saida util', locked_at = null
   where ob_enrollment_id = any(c_alvo);
  get diagnostics v_n = row_count;
  if v_n <> 4 then raise exception 'ROLLBACK 14f ABORTADO: li_outbox % linha(s)', v_n; end if;

  update public.ob_enrollments e
     set status = 'error', error_reason = 'li_max_attempts',
         error_at = (c_antes ->> e.id::text)::timestamptz, next_run_at = null
   where e.id = any(c_alvo) and e.status in ('active','waiting');
  get diagnostics v_n = row_count;
  if v_n <> 4 then raise exception 'ROLLBACK 14f ABORTADO: ob_enrollments % linha(s)', v_n; end if;

  insert into public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  select e.id, e.lead_id, e.campaign_id, e.next_step_id, 'system', 'enrollment_reprocess_reverted',
         jsonb_build_object('tarefa','13.8','desfaz','alertas_14f_reprocessar_4_networking.sql')
    from public.ob_enrollments e where e.id = any(c_alvo);

  raise warning '14f desfeito: 4 matriculas de volta a error/li_max_attempts';
end
$desfaz$;
