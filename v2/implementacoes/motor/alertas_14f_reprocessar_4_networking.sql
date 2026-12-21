-- alertas_14f_reprocessar_4_networking.sql — tarefa 13.8 (decisão K13.6 da Karime, 21/12/2026)
--
-- O QUE FAZ: devolve ao passo de mensagem as 4 matrículas das campanhas ATIVAS "Networking BR nos EUA" (Tiago 3,
-- Rodrigo 1) que foram a status='error' ('li_max_attempts') em 23/11/2026 porque o OpenRouter respondeu 402 (sem
-- crédito) e a gen-li-copy da época gravou "LLM sem campo util" 6 vezes. As 8 das Partner Network (pausadas) ficam.
--
-- NÃO APLICADO. Reativar matrícula de gente real é decisão da Karime: só rodar depois do "sim" dela.
-- Canal: execute_sql do MCP (é mudança de dado, não de esquema; sem DELETE). Rollback: alertas_14f_..._rollback.sql.
--
-- Caminho de volta (lido do ob_tick vivo 066a986c… e da gen-li-copy v49 em 21/12):
--   1. ob_enrollments: o tick só pega status 'active'/'waiting' com next_run_at <= now(); o next_step_id destas 4 já é
--      o passo de mensagem que falhou (sort_order 2, linkedin_message, days 0) e fica como está.
--   2. li_outbox.attempts: o tick tem o backstop "attempts >= 6 -> error 'li_max_attempts'" ANTES de gerar a copy; sem
--      zerar, a matrícula voltaria a erro no 1º tick. Vai a 0 (a gen-li-copy v49 não soma falha da conta, K13.2).
--   3. li_outbox_steps (step_no 2): o tick gera a copy quando o passo não está 'copy_ready' e o body_text está vazio
--      (qualquer status); 'failed' já serviria. Volta a 'pending' sem error_reason — o estado que o próprio tick cria
--      antes de chamar a gen-li-copy — para o passo não parecer falha. llm_raw_output (o 402 guardado) não é tocado:
--      a gen-li-copy sobrescreve no sucesso, e a reprodução da 14c lê dele até lá.
--   4. Depois, sozinho: tick (ímpar, 1-59/2, seg–sex) dentro da janela da conta (mercado us, 9–19 America/New_York)
--      -> gen-li-copy (1 chamada gpt-4o-mini) -> próximo tick: cota diária de mensagens + token bucket da conta
--      (ob_li_reserve_action) -> unipile-push 'message'. Fora da janela o tick só adia 45 min.
--
-- Guarda (aborta tudo, sem gravar nada, se qualquer uma falhar): exatamente as 4 matrículas; cada uma em
-- status='error' com 'li_max_attempts'; campanha 'active' e entre as duas Networking; passo seguinte linkedin_message;
-- li_outbox com attempts >= 6 e sem resposta; passo do LinkedIn sem texto, 'failed' com motivo LLM (o estado de 23/11)
-- ou 'pending' sem motivo (o estado que o rollback deixa quando desfaz uma copy gerada); lead sem
-- do_not_contact/hard_bounced/unsubscribed e sem supressão do LinkedIn; matrícula sem resposta; conta ativa; e nenhuma
-- resposta da pessoa em lugar nenhum: nenhum li_outbox dela (por matrícula da mesma pessoa ou pelo provider_id) com
-- replied_at, e nenhuma linha em messages_received das matrículas dela.
-- Cada UPDATE confere que mudou exatamente 4 linhas; os de li_outbox e ob_enrollments repetem "replied_at is null" (uma
-- resposta gravada pela unipile-webhook entre a guarda e o UPDATE derruba a contagem e aborta tudo).
--
-- ⚠️ Resposta de quem está em 'error' (review C, O1): ob_stop_on_reply, ob_stop_on_bounce, ob_stop_on_complaint e
-- ob_unsubscribe_by_enrollment IGNORAM matrícula em 'error' — não carimbam ob_enrollments.replied_at. A prova de "não
-- respondeu" vem de li_outbox.replied_at (a unipile-webhook grava antes de chamar ob_stop_on_reply, qualquer que seja o
-- status) e de messages_received; o e.replied_at da guarda é só redundância. Vale para o arquivo das 8 da Partner Network.
--
-- LGPD: só ids internos e status; nenhum nome, URL, e-mail ou texto de mensagem é lido para fora nem gravado.

do $reproc$
declare
  c_alvo  constant uuid[] := array[
    '9c2ac1f1-7e5a-4f22-a0b9-1e2798cd11b1',   -- Networking BR nos EUA - Tiago
    '792d7a5c-d1c0-426d-943c-1519bd12ab81',   -- Networking BR nos EUA - Tiago
    '7d571e64-87c7-45f5-b29d-154cba6f35a8',   -- Networking BR nos EUA - Tiago
    '5c54b962-6c30-4c11-8481-e05b3898e2df'    -- Networking BR nos EUA - Rodrigo
  ]::uuid[];
  c_camps constant uuid[] := array[
    '322ddead-f742-4c18-9208-fc73944f36f3',   -- Tiago
    '395da82e-cfd7-479c-8498-239783cfb0b2'    -- Rodrigo
  ]::uuid[];
  r       record;
  v_falha text := '';
  v_n     integer;
  v_depois text := '';
begin
  if (select count(*) from public.ob_enrollments where id = any(c_alvo)) <> 4 then
    raise exception 'ABORTADO 14f: nao achei as 4 matriculas';
  end if;

  for r in
    select e.id, e.status, e.error_reason, e.replied_at as e_rep, c.id as cid, c.status as cst,
           st.type as st_type, st.sort_order,
           lo.id as loid, lo.attempts, lo.replied_at as lo_rep,
           los.status as los_status, coalesce(los.error_reason,'') as los_err, coalesce(los.body_text,'') as los_body,
           l.do_not_contact, l.hard_bounced, coalesce(l.unsubscribed,false) as unsub,
           public.ob_is_suppressed(l.linkedin_url,'linkedin_url') as supr,
           exists (select 1 from public.li_senders s where s.unipile_account_id = e.assigned_linkedin_account and s.active) as conta_ativa,
           exists (select 1 from public.li_outbox lo2
                    where lo2.replied_at is not null
                      and (lo2.ob_enrollment_id in (select e2.id from public.ob_enrollments e2 where e2.lead_id = e.lead_id)
                           or (lo.provider_id is not null and lo2.provider_id = lo.provider_id))) as resp_li,
           exists (select 1 from public.messages_received m
                    where m.ob_enrollment_id in (select e2.id from public.ob_enrollments e2 where e2.lead_id = e.lead_id)) as resp_msg
      from public.ob_enrollments e
      join public.ob_campaigns c on c.id = e.campaign_id
      left join public.ob_steps st on st.id = e.next_step_id
      left join public.li_outbox lo on lo.ob_enrollment_id = e.id
      left join public.li_outbox_steps los on los.outbox_id = lo.id and los.step_no = st.sort_order
      join public.ob_leads l on l.id = e.lead_id
     where e.id = any(c_alvo)
  loop
    if r.status <> 'error' or coalesce(r.error_reason,'') <> 'li_max_attempts' then
      v_falha := v_falha || format(' [%s matricula %s/%s]', r.id, r.status, r.error_reason); end if;
    if r.cst <> 'active' or not (r.cid = any(c_camps)) then
      v_falha := v_falha || format(' [%s campanha %s]', r.id, r.cst); end if;
    if coalesce(r.st_type,'') <> 'linkedin_message' then
      v_falha := v_falha || format(' [%s passo %s]', r.id, r.st_type); end if;
    if r.loid is null or coalesce(r.attempts,0) < 6 then
      v_falha := v_falha || format(' [%s attempts %s]', r.id, r.attempts); end if;
    if r.los_body <> ''
       or not ((r.los_status = 'failed' and r.los_err ilike '%llm%') or (r.los_status = 'pending' and r.los_err = '')) then
      v_falha := v_falha || format(' [%s passo_li %s]', r.id, r.los_status); end if;
    if r.do_not_contact or r.hard_bounced or r.unsub or r.supr then
      v_falha := v_falha || format(' [%s lead bloqueado]', r.id); end if;
    if r.e_rep is not null or r.lo_rep is not null or r.resp_li or r.resp_msg then
      v_falha := v_falha || format(' [%s respondeu]', r.id); end if;
    if not r.conta_ativa then
      v_falha := v_falha || format(' [%s conta inativa]', r.id); end if;
  end loop;
  if v_falha <> '' then
    raise exception 'ABORTADO 14f, nada gravado:%', v_falha;
  end if;

  -- 3. o passo do LinkedIn volta a esperar a copy
  update public.li_outbox_steps los
     set status = 'pending', error_reason = null
    from public.li_outbox lo, public.ob_enrollments e, public.ob_steps st
   where lo.id = los.outbox_id and e.id = lo.ob_enrollment_id and st.id = e.next_step_id
     and los.step_no = st.sort_order and e.id = any(c_alvo) and los.status in ('failed','pending')
     and coalesce(los.body_text,'') = '';
  get diagnostics v_n = row_count;
  if v_n <> 4 then raise exception 'ABORTADO 14f: li_outbox_steps mudou % linha(s), esperado 4', v_n; end if;

  -- 2. zera o contador que dispara o backstop do ob_tick
  update public.li_outbox
     set attempts = 0, error_reason = null
   where ob_enrollment_id = any(c_alvo) and attempts >= 6 and replied_at is null;
  get diagnostics v_n = row_count;
  if v_n <> 4 then raise exception 'ABORTADO 14f: li_outbox mudou % linha(s), esperado 4', v_n; end if;

  -- 1. a matrícula volta para a fila do tick
  update public.ob_enrollments
     set status = 'active', error_reason = null, error_at = null, next_run_at = now()
   where id = any(c_alvo) and status = 'error' and error_reason = 'li_max_attempts' and replied_at is null;
  get diagnostics v_n = row_count;
  if v_n <> 4 then raise exception 'ABORTADO 14f: ob_enrollments mudou % linha(s), esperado 4', v_n; end if;

  insert into public.ob_activities(enrollment_id, lead_id, campaign_id, step_id, channel, event_type, payload)
  select e.id, e.lead_id, e.campaign_id, e.next_step_id, 'system', 'enrollment_reprocessed',
         jsonb_build_object('tarefa','13.8','decisao','K13.6','motivo','openrouter_402_sem_credito_23_11',
                            'antes', jsonb_build_object('status','error','error_reason','li_max_attempts','li_attempts',6))
    from public.ob_enrollments e where e.id = any(c_alvo);

  for r in
    select e.id, e.status, e.next_run_at, lo.attempts, los.status as los_status
      from public.ob_enrollments e
      join public.ob_steps st on st.id = e.next_step_id
      join public.li_outbox lo on lo.ob_enrollment_id = e.id
      join public.li_outbox_steps los on los.outbox_id = lo.id and los.step_no = st.sort_order
     where e.id = any(c_alvo) order by e.id
  loop
    v_depois := v_depois || format(' [%s %s next_run_at=%s attempts=%s passo=%s]',
                                   r.id, r.status, to_char(r.next_run_at,'YYYY-MM-DD HH24:MI:SS'), r.attempts, r.los_status);
  end loop;
  raise warning '14f reprocessadas 4:%', v_depois;
end
$reproc$;
