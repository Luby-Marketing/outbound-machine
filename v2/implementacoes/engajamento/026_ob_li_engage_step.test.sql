-- =============================================================================
-- 026_ob_li_engage_step.test.sql — Tarefa 5.0 (prd-comentarios-linkedin)
-- A maquina de estados do passo (ob_li_engage_step) e os dois calendarios da conta,
-- ramo a ramo, em DRY-RUN e em REAL, chamando a funcao direto (o ramo do ob_tick que a
-- chama e provado na suite 027).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza. Nada
-- >>> fica gravado, e as chamadas do pg_net enfileiradas voltam atras junto (#51).
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta como falha.
-- >>> Mercados, contas, campanhas, leads e matriculas sinteticos; nenhuma linha real e
-- >>> lida como entrada nem alterada.
--
-- FIXTURE ALCANCAVEL PELO PRODUTOR (#77, #115): toda linha do ledger nasce pelo escritor
-- unico, com os patches que a edge ob-li-engage de fato manda (ob-li-engage.ledger-bodies.json:
-- like_prepare_ready, comment_prepare_ready, comment_prepare_tres_descartes_e_pula,
-- visit_done, like_done, like_post_invalido, like_conta_indisponivel,
-- comment_reconferencia_antes_do_post, comment_timeout_uncertain, comment_fora_da_data,
-- visit_4xx_desconhecido_duas_vezes), ou pela propria funcao em teste. As unicas escritas
-- por fora sao de RELOGIO (claimed_at, payload.despachado_em, created_at do evento e
-- last_reserved_at), como no #63: nao ha outro jeito de envelhecer uma linha dentro de uma
-- transacao.
--
-- COLISAO INJETADA (49, 50; review m6): a corrida de vaga precisa de uma SEGUNDA transacao,
-- que nao cabe numa suite so. Um gatilho criado e apagado dentro da suite levanta
-- unique_violation (23505) exatamente no insert/update que o indice de vaga recusaria.
-- Enquanto a suite roda, a DDL segura uma trava em ob_li_engagements (nada mais escreve
-- nela com a chave desligada), e tudo volta atras no raise.
--
-- DRY-RUN SEM ESCRITA: cada chamada dry compara um md5 do estado (ledger, matricula,
-- eventos, reservas e balde de leitura da conta, pedidos do pg_net para a ob-li-engage)
-- antes e depois. So a URL da ob-li-engage entra: o resto da fila e trafego vivo.
-- A 47 fecha a conta: a fila tem exatamente um pedido por `dispatched` real.
-- =============================================================================
do $suite$
declare
  c_total   constant int  := 51;
  c_url     constant text := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage';
  c_mkt     constant text := '_t26_aberto';
  c_mkt_sem constant text := '_t26_semana';
  c_a       constant text := '_t26_a';
  c_b       constant text := '_t26_b';
  c_c       constant text := '_t26_c';
  c_ler0    constant text := '_t26_sem_leitura';
  c_sem     constant text := '_t26_semana';
  c_text    constant text := 'Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.';

  v_camp uuid; v_camp2 uuid; v_camp3 uuid;
  v_seq uuid; v_seq2 uuid; v_seq3 uuid;
  v_s_vis uuid; v_s_lik uuid; v_s_com uuid; v_s_semlang uuid; v_s_end uuid;
  v_s2_lik uuid; v_s3_reply uuid;
  v_e uuid; v_e2 uuid; v_id uuid; v_id2 uuid; v_lead uuid;
  v_b boolean;
  v_st0 text; v_st1 text; v_r1 text; v_r2 text; v_r3 text; v_txt text;
  v_j jsonb;
  v_row public.ob_li_engagements%rowtype;
  v_enr public.ob_enrollments%rowtype;
  v_n int; v_n2 int; v_q0 int; v_disp int := 0; v_i int;
  v_num numeric; v_num2 numeric;
  v_ts timestamptz;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t26_res(name text, ok boolean, detail text) on commit drop;
  delete from _t26_res;

  -- ------------------------------------------------------------------ helpers
  create or replace function pg_temp._t26_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_m = message_text;
    return sqlstate || ' :: ' || v_m;
  end $h$;

  create or replace function pg_temp._t26_call(p_enr uuid, p_dry boolean)
  returns text language plpgsql as $h$
  declare e public.ob_enrollments; s public.ob_steps; l public.ob_leads; lo public.li_outbox;
  begin
    select * into e  from public.ob_enrollments where id = p_enr;
    select * into s  from public.ob_steps       where id = e.next_step_id;
    select * into l  from public.ob_leads       where id = e.lead_id;
    select * into lo from public.li_outbox      where ob_enrollment_id = e.id;
    return public.ob_li_engage_step(e, s, l, lo, p_dry);
  end $h$;

  create or replace function pg_temp._t26_estado(p_enr uuid)
  returns text language sql as $h$
    select md5(concat_ws('|',
      (select string_agg(row(g.*)::text, ',' order by g.id) from public.ob_li_engagements g where g.enrollment_id = p_enr),
      (select row(e.*)::text from public.ob_enrollments e where e.id = p_enr),
      (select string_agg(row(a.*)::text, ',' order by a.id) from public.ob_activities a where a.enrollment_id = p_enr),
      (select string_agg(row(u.*)::text, ',' order by u.action, u.usage_date) from public.li_sender_engagement_usage u
        where u.unipile_account_id = (select x.assigned_linkedin_account from public.ob_enrollments x where x.id = p_enr)),
      (select row(s.read_tokens, s.read_tokens_refilled_at)::text from public.li_senders s
        where s.unipile_account_id = (select x.assigned_linkedin_account from public.ob_enrollments x where x.id = p_enr)),
      -- so a URL da ob-li-engage: o resto da fila e trafego vivo de outras sessoes
      (select count(*)::text from net.http_request_queue q
        where q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage')))
  $h$;

  create or replace function pg_temp._t26_fila()
  returns int language sql as $h$
    select count(*)::int from net.http_request_queue
     where url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage'
  $h$;

  create or replace function pg_temp._t26_corpo()
  returns jsonb language sql as $h$
    select convert_from(q.body, 'UTF8')::jsonb from net.http_request_queue q
     where q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage'
     order by q.id desc limit 1
  $h$;

  -- lead + matricula parada no passo + li_outbox (o que o preludio do tick garante)
  create or replace function pg_temp._t26_nova(p_nome text, p_step uuid, p_conta text,
                                               p_email text default null, p_company text default '_T26 Corp')
  returns uuid language plpgsql as $h$
  declare v_lead uuid; v_enr uuid; v_camp uuid; v_seq uuid;
  begin
    select q.id, q.campaign_id into v_seq, v_camp
      from public.ob_steps s join public.ob_sequences q on q.id = s.sequence_id where s.id = p_step;
    insert into public.ob_leads (first_name, last_name, email, company, linkedin_url)
    values ('_t26', p_nome, p_email, p_company, 'https://www.linkedin.com/in/t26-' || p_nome)
    returning id into v_lead;
    insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status,
                                        assigned_linkedin_account, next_step_id, next_run_at)
    values (v_lead, v_camp, v_seq, 'active', p_conta, p_step, now())
    returning id into v_enr;
    insert into public.li_outbox (linkedin_url, unipile_account_id, language, status, ob_enrollment_id)
    values ('https://www.linkedin.com/in/t26-' || p_nome, p_conta, 'pt-BR', 'li_queued', v_enr);
    return v_enr;
  end $h$;

  -- o "base" que a edge monta no prepare: a conta e a da MATRICULA
  create or replace function pg_temp._t26_base(p_enr uuid)
  returns jsonb language sql as $h$
    select jsonb_build_object(
      'action', case s.type when 'linkedin_visit' then 'visit' when 'linkedin_react_post' then 'like' else 'comment' end,
      'campaign_id', e.campaign_id, 'enrollment_id', e.id, 'step_id', e.next_step_id,
      'lead_id', e.lead_id, 'unipile_account_id', e.assigned_linkedin_account)
      from public.ob_enrollments e join public.ob_steps s on s.id = e.next_step_id where e.id = p_enr
  $h$;

  create or replace function pg_temp._t26_ritmo_livre(p_conta text)
  returns void language sql as $h$
    update public.li_sender_engagement_usage set last_reserved_at = now() - interval '1 hour'
     where unipile_account_id = p_conta
  $h$;

  -- ============================ CENARIO SINTETICO ===========================
  -- _t26_aberto: sempre aberto e sem fim de semana (dia util = dia de calendario, o que
  -- torna a desistencia deterministica). _t26_semana: Sao Paulo, 9-18, seg-sex.
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'UTC', 0, 24, false, true),
         (c_mkt_sem, 'America/Sao_Paulo', 9, 18, true, true);
  insert into public.li_senders (unipile_account_id, display_name, market, active, provider_id,
                                 read_tokens, read_tokens_max, read_refill_per_hour, read_tokens_refilled_at)
  values (c_a,    '_t26 A',          c_mkt,     true, 'ACoT26A', 20, 20, 60, now()),
         (c_b,    '_t26 B',          c_mkt,     true, 'ACoT26B', 20, 20, 60, now()),
         (c_c,    '_t26 C',          c_mkt,     true, 'ACoT26C', 20, 20, 60, now()),
         (c_ler0, '_t26 sem leitura', c_mkt,    true, 'ACoT26L', 0,  20, 0,  now()),
         (c_sem,  '_t26 semana',     c_mkt_sem, true, 'ACoT26S', 20, 20, 60, now());

  insert into public.ob_campaigns (name, status) values ('_t26 campanha', 'paused') returning id into v_camp;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_camp, '_t26 seq', 'A', true)
  returning id into v_seq;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 1, 'linkedin_visit', '{}'::jsonb) returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}'::jsonb) returning id into v_s_lik;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 3, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb) returning id into v_s_com;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 4, 'linkedin_comment_post', '{}'::jsonb) returning id into v_s_semlang;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 5, 'end', '{}'::jsonb) returning id into v_s_end;

  insert into public.ob_campaigns (name, status) values ('_t26 campanha 2', 'paused') returning id into v_camp2;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_camp2, '_t26 seq2', 'A', true)
  returning id into v_seq2;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq2, 1, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}'::jsonb) returning id into v_s2_lik;

  insert into public.ob_campaigns (name, status) values ('_t26 campanha 3', 'paused') returning id into v_camp3;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_camp3, '_t26 seq3', 'A', true)
  returning id into v_seq3;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq3, 1, 'linkedin_reply_comment', '{}'::jsonb) returning id into v_s3_reply;

  -- ################## A) os calendarios da conta ############################
  insert into _t26_res values ('01 abertura seguinte (Sao Paulo, seg-sex): sexta 20h -> segunda 9h; terca 7h -> terca 9h',
    public.ob_li_next_window_open(c_sem, '2026-09-18 23:00:00+00') = '2026-09-21 12:00:00+00'
    and public.ob_li_next_window_open(c_sem, '2026-09-22 10:00:00+00') = '2026-09-22 12:00:00+00',
    format('%s / %s', public.ob_li_next_window_open(c_sem, '2026-09-18 23:00:00+00'),
                      public.ob_li_next_window_open(c_sem, '2026-09-22 10:00:00+00')));

  insert into _t26_res values ('02 abertura seguinte em mercado sem fim de semana: sabado 5h -> domingo 0h',
    public.ob_li_next_window_open(c_a, '2026-09-19 05:00:00+00') = '2026-09-20 00:00:00+00',
    public.ob_li_next_window_open(c_a, '2026-09-19 05:00:00+00')::text);

  insert into _t26_res values ('03 3 dias uteis: sexta 10h -> quarta 10h e segunda 10h -> quinta 10h (seg-sex); sem fim de semana, sexta -> segunda',
    public.ob_li_business_days_after(c_sem, '2026-09-18 13:00:00+00', 3) = '2026-09-23 13:00:00+00'
    and public.ob_li_business_days_after(c_sem, '2026-09-21 13:00:00+00', 3) = '2026-09-24 13:00:00+00'
    and public.ob_li_business_days_after(c_a,   '2026-09-18 13:00:00+00', 3) = '2026-09-21 13:00:00+00',
    format('%s / %s / %s', public.ob_li_business_days_after(c_sem, '2026-09-18 13:00:00+00', 3),
                           public.ob_li_business_days_after(c_sem, '2026-09-21 13:00:00+00', 3),
                           public.ob_li_business_days_after(c_a,   '2026-09-18 13:00:00+00', 3)));

  v_r1 := pg_temp._t26_erro('select public.ob_li_next_window_open(''_t26_fantasma'')');
  v_r2 := pg_temp._t26_erro('select public.ob_li_business_days_after(''_t26_fantasma'', now(), 3)');
  insert into _t26_res values ('04 conta inexistente levanta 22023 nas duas',
    v_r1 like '22023 :: %nao existe%' and v_r2 like '22023 :: %nao existe%', v_r1 || ' / ' || v_r2);

  v_r1 := pg_temp._t26_erro(format('select public.ob_li_business_days_after(%L, now(), -1)', c_a));
  insert into _t26_res values ('05 dias negativos levantam 22023', v_r1 like '22023 :: %obrigatorios%', v_r1);

  -- ################## B) contrato de chamada ###############################
  v_e := pg_temp._t26_nova('reply', v_s3_reply, c_a);
  v_r1 := pg_temp._t26_erro(format('select pg_temp._t26_call(%L, true)', v_e));
  insert into _t26_res values ('06 linkedin_reply_comment nao e passo de engajamento: 22023 (o tick continua pulando)',
    v_r1 like '22023 :: %nao e de engajamento%', v_r1);

  v_e := pg_temp._t26_nova('sem_outbox', v_s_vis, c_a);
  delete from public.li_outbox where ob_enrollment_id = v_e;
  v_r1 := pg_temp._t26_erro(format('select pg_temp._t26_call(%L, false)', v_e));
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r2 := pg_temp._t26_call(v_e, true);
  insert into _t26_res values ('07 sem li_outbox: o real recusa (preludio nao rodou), o dry-run classifica mesmo assim',
    v_r1 like '22023 :: %preludio nao garantiu o li_outbox%' and v_r2 = 'would_send', v_r1 || ' / ' || v_r2);

  v_e := pg_temp._t26_nova('passo_errado', v_s_vis, c_a);
  v_r1 := pg_temp._t26_erro(format(
    'select public.ob_li_engage_step(e, s, l, lo, true) from public.ob_enrollments e, public.ob_steps s, public.ob_leads l, public.li_outbox lo
      where e.id = %L and s.id = %L and l.id = e.lead_id and lo.ob_enrollment_id = e.id', v_e, v_s_lik));
  insert into _t26_res values ('08 passo que nao e o next_step da matricula: 22023',
    v_r1 like '22023 :: %nao conferem%', v_r1);

  -- ################## C) opt-out primeiro, pelo dono unico ###################
  -- O caso real da 3.0: empresa bloqueada E opt-out. A supressao do v1 diz so
  -- "empresa_bloqueada"; o passo tem de ver o opt-out.
  insert into public.block_company (company_name, blocked, origem) values ('_T26 Bloqueada Ltda', true, 'manual');
  v_e := pg_temp._t26_nova('optout_bloq', v_s_vis, c_a, null, '_T26 Bloqueada Ltda');
  select lead_id into v_lead from public.ob_enrollments where id = v_e;
  update public.ob_leads set unsubscribed = true where id = v_lead;
  insert into _t26_res values ('09 lead de empresa bloqueada com opt-out: a supressao do v1 diz empresa_bloqueada, o dono diz opt-out',
    (select motivo from public.ob_eng_lead_suppression(array[v_lead])) = 'empresa_bloqueada'
    and exists (select 1 from public.ob_lead_opt_out(array[v_lead])),
    (select motivo from public.ob_eng_lead_suppression(array[v_lead])));

  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  insert into _t26_res values ('10 opt-out em dry-run: skipped, sem escrita nenhuma',
    v_r1 = 'skipped' and v_st0 = v_st1, v_r1);

  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, false);
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e;
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('11 opt-out real: linha skipped opt_out/li_engage:opt_out, passo pulado com esse motivo, nada disparado',
    v_r1 = 'skipped' and v_row.status = 'skipped' and v_row.family = 'opt_out' and v_row.reason = 'li_engage:opt_out'
    and v_row.unipile_account_id = c_a
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'li_engage:opt_out')
    and v_enr.next_step_id = v_s_lik and pg_temp._t26_fila() = v_q0,
    format('%s %s %s next=%s', v_r1, v_row.status, v_row.reason, v_enr.next_step_id = v_s_lik));

  -- opt-out por outra fonte (ob_suppression do e-mail) com um ready de curtida: o ready vira skipped
  insert into public.ob_suppression (type, value, reason) values ('email', '_t26-optout@t26.invalid', 'unsubscribe');
  v_e := pg_temp._t26_nova('optout_ready', v_s_lik, c_a, '_t26-optout@t26.invalid');
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000001','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000001',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  v_r1 := pg_temp._t26_call(v_e, false);
  select count(*) filter (where status = 'skipped' and family = 'opt_out'), count(*) into v_n, v_n2
    from public.ob_li_engagements where enrollment_id = v_e;
  insert into _t26_res values ('12 opt-out com ready de curtida: o proprio ready vira skipped opt_out (uma linha so)',
    v_r1 = 'skipped' and v_n = 1 and v_n2 = 1, format('%s skipped=%s linhas=%s', v_r1, v_n, v_n2));

  -- comentario ja na fila (reservado) de um lead que pede para parar: nao pode sair da vaga
  v_e := pg_temp._t26_nova('optout_fila', v_s_com, c_a);
  select lead_id into v_lead from public.ob_enrollments where id = v_e;
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000002','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000002',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r2 := pg_temp._t26_call(v_e, false);           -- ready -> queued, disparado
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  update public.ob_leads set unsubscribed = true where id = v_lead;
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, false);
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('13 opt-out com comentario queued: failed com noop (a vaga segue queimada) + skipped opt_out, nada novo disparado',
    v_r2 = 'dispatched' and v_r1 = 'skipped' and v_row.status = 'failed' and v_row.payload->>'noop' = 'opt_out'
    and exists (select 1 from public.ob_li_engagements where enrollment_id = v_e and status = 'skipped' and family = 'opt_out')
    and pg_temp._t26_fila() = v_q0,
    format('%s/%s %s %s', v_r2, v_r1, v_row.status, v_row.payload->>'noop'));

  -- ################## D) done avanca, skipped pula ###########################
  v_e := pg_temp._t26_nova('done_visit', v_s_vis, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'done', '{"payload":{"http":200}}'::jsonb);   -- visit_done
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  insert into _t26_res values ('14 done em dry-run: advanced, sem escrita', v_r1 = 'advanced' and v_st0 = v_st1, v_r1);

  v_r1 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('15 done real: avanca como o convite (current=passo, next=curtida, steps_executed+1, active, agora)',
    v_r1 = 'advanced' and v_enr.current_step_id = v_s_vis and v_enr.next_step_id = v_s_lik
    and v_enr.steps_executed = 1 and v_enr.status = 'active' and v_enr.next_run_at = now(),
    format('%s next=%s exec=%s %s', v_r1, v_enr.next_step_id = v_s_lik, v_enr.steps_executed, v_enr.status));

  v_e := pg_temp._t26_nova('done_ultimo', v_s2_lik, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000003','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000003/',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_insightful'));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'done', '{"reaction_type":"linkedin_insightful","payload":{"http":201}}'::jsonb);  -- like_done
  v_r1 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('16 done no ultimo passo: a matricula termina completed',
    v_r1 = 'advanced' and v_enr.status = 'completed' and v_enr.next_step_id is null and v_enr.completed_at is not null,
    format('%s %s', v_r1, v_enr.status));

  v_e := pg_temp._t26_nova('skipped', v_s_lik, c_a);
  perform public.ob_li_record_engagement(null, 'skipped', pg_temp._t26_base(v_e) || jsonb_build_object(
    'family','contexto_post','reason','li_engage:sem_post_elegivel',
    'payload', jsonb_build_object('posts_listados',4,'tentados',3)));                       -- comment_prepare_tres_descartes_e_pula
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, false);
  insert into _t26_res values ('17 skipped: dry sem escrita; real pula o passo com o motivo gravado no ledger',
    v_r1 = 'skipped' and v_st0 = v_st1 and v_r2 = 'skipped'
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'li_engage:sem_post_elegivel'),
    v_r1 || '/' || v_r2);

  -- ################## E) em voo e incerto ####################################
  v_e := pg_temp._t26_nova('voo_visita_5', v_s_vis, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  update public.ob_li_engagements set claimed_at = now() - interval '5 minutes' where id = v_id;
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_q0 := pg_temp._t26_fila();
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('18 visita em voo ha 5 min: waiting nos dois modos, nada disparado, volta em 5 min',
    v_r1 = 'waiting' and v_st0 = v_st1 and v_r2 = 'waiting' and pg_temp._t26_fila() = v_q0
    and v_enr.next_run_at = now() + interval '5 minutes'
    and (select status from public.ob_li_engagements where id = v_id) = 'in_flight',
    v_r1 || '/' || v_r2);

  v_e := pg_temp._t26_nova('voo_visita_20', v_s_vis, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  update public.ob_li_engagements set claimed_at = now() - interval '20 minutes' where id = v_id;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id;
  v_j := pg_temp._t26_corpo();
  insert into _t26_res values ('19 visita em voo ha 20 min: dry would_send sem escrita; real volta a fila (em_voo_sem_resposta) e redispara a visita',
    v_r1 = 'would_send' and v_st0 = v_st1 and v_r2 = 'dispatched'
    and v_row.status = 'queued' and v_row.reason = 'li_engage:em_voo_sem_resposta' and v_row.attempts = 2
    and (v_row.payload->>'despachado_em')::timestamptz = now()
    and v_j = jsonb_build_object('action','visit','engagement_id',v_id),
    format('%s/%s %s %s %s', v_r1, v_r2, v_row.status, v_row.attempts, v_j));

  v_e := pg_temp._t26_nova('voo_curtida_20', v_s_lik, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000004','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000004/',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like'));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  update public.ob_li_engagements set claimed_at = now() - interval '20 minutes' where id = v_id;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  insert into _t26_res values ('20 curtida em voo ha 20 min: volta a fila e redispara a curtida',
    v_r2 = 'dispatched' and (select status from public.ob_li_engagements where id = v_id) = 'queued'
    and pg_temp._t26_corpo() = jsonb_build_object('action','like','engagement_id',v_id),
    v_r2 || ' ' || pg_temp._t26_corpo()::text);

  v_e := pg_temp._t26_nova('voo_coment_5', v_s_com, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000005','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000005/',
    'posted_at','2026-09-11T15:00:00.000Z','comment_text',c_text,'comment_language','pt-BR'));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  update public.ob_li_engagements set claimed_at = now() - interval '5 minutes' where id = v_id;
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, true);
  v_r2 := pg_temp._t26_call(v_e, false);
  insert into _t26_res values ('21 comentario em voo ha 5 min: waiting nos dois modos',
    v_r1 = 'waiting' and v_r2 = 'waiting' and pg_temp._t26_fila() = v_q0
    and (select status from public.ob_li_engagements where id = v_id) = 'in_flight', v_r1 || '/' || v_r2);

  update public.ob_li_engagements set claimed_at = now() - interval '20 minutes' where id = v_id;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  select read_tokens into v_num from public.li_senders where unipile_account_id = c_a;
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select read_tokens into v_num2 from public.li_senders where unipile_account_id = c_a;
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('22 comentario em voo ha 20 min: dry sem escrita; real vira uncertain e dispara reconcile (leitura reservada)',
    v_r1 = 'would_send' and v_st0 = v_st1 and v_r2 = 'dispatched' and v_row.status = 'uncertain'
    and v_row.reason = 'li_engage:em_voo_sem_resposta'
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'li_comment_uncertain')
    and pg_temp._t26_corpo() = jsonb_build_object('action','reconcile','engagement_id',v_id)
    and v_num2 = v_num - 1,
    format('%s/%s %s tokens %s->%s', v_r1, v_r2, v_row.status, v_num, v_num2));

  perform pg_temp._t26_ritmo_livre(c_a);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select count(*) into v_n from net.http_request_queue q
   where q.url = c_url and convert_from(q.body, 'UTF8')::jsonb->>'engagement_id' = v_id::text
     and convert_from(q.body, 'UTF8')::jsonb->>'action' = 'comment';
  insert into _t26_res values ('23 comentario NUNCA e redisparado depois de uncertain: so reconcile sai para a linha',
    v_r2 = 'dispatched' and v_n = 0 and (select status from public.ob_li_engagements where id = v_id) = 'uncertain'
    and pg_temp._t26_corpo()->>'action' = 'reconcile', format('%s comentarios_disparados=%s', v_r2, v_n));

  v_e := pg_temp._t26_nova('incerto', v_s_com, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000006','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000006/',
    'posted_at','2026-09-11T15:00:00.000Z','comment_text',c_text,'comment_language','pt-BR'));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'uncertain',
    '{"reason":"li_engage:incerto:rede_ou_timeout","payload":{"http":0,"type":null}}'::jsonb);   -- comment_timeout_uncertain
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('24 uncertain (corpo real do timeout): dry sem escrita; real dispara reconcile, linha segue uncertain, volta em 20 min',
    v_r1 = 'would_send' and v_st0 = v_st1 and v_r2 = 'dispatched'
    and (select status from public.ob_li_engagements where id = v_id) = 'uncertain'
    and pg_temp._t26_corpo() = jsonb_build_object('action','reconcile','engagement_id',v_id)
    and v_enr.next_run_at = now() + interval '20 minutes' and v_enr.current_step_id = v_s_com,
    v_r1 || '/' || v_r2);

  v_e := pg_temp._t26_nova('incerto_sem_leitura', v_s_com, c_ler0);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000007','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000007/',
    'posted_at','2026-09-11T15:00:00.000Z','comment_text',c_text,'comment_language','pt-BR'));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'uncertain', '{}'::jsonb);
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, true);
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('25 uncertain sem token de leitura: waiting nos dois modos, volta em 2 min (#61), nada disparado',
    v_r1 = 'waiting' and v_r2 = 'waiting' and pg_temp._t26_fila() = v_q0
    and v_enr.next_run_at = now() + interval '2 minutes', v_r1 || '/' || v_r2);

  -- ################## F) queued: pendente x devolvido, e a desistencia ######
  v_e := pg_temp._t26_nova('pendente', v_s_vis, c_a);
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_q0 := pg_temp._t26_fila();
  v_st0 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_txt := pg_temp._t26_call(v_e, false);
  insert into _t26_res values ('26 queued pendente no pg_net (disparado agora): waiting nos dois modos, sem segundo disparo',
    v_r1 = 'dispatched' and v_r2 = 'waiting' and v_st0 = v_st1 and v_txt = 'waiting' and pg_temp._t26_fila() = v_q0,
    v_r1 || '/' || v_r2 || '/' || v_txt);

  v_e := pg_temp._t26_nova('pendente_20', v_s_com, c_a);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000008','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000008',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));   -- comment_prepare_ready
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  update public.ob_li_engagements
     set payload = jsonb_set(payload, '{despachado_em}', to_jsonb(now() - interval '20 minutes'))
   where id = v_id;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('27 comentario queued pendente ha 20 min (nunca reivindicado = nada saiu): redispara o comentario, nao vira uncertain',
    v_r1 = 'dispatched' and v_r2 = 'dispatched' and v_row.status = 'queued' and v_row.attempts = 2
    and (v_row.payload->>'despachado_em')::timestamptz = now() and v_row.payload->>'juiz' = 'ok'
    and pg_temp._t26_corpo() = jsonb_build_object('action','comment','engagement_id',v_id),
    format('%s/%s %s attempts=%s', v_r1, v_r2, v_row.status, v_row.attempts));

  -- curtida devolvida pela edge por conta indisponivel (corpo real like_conta_indisponivel)
  v_e := pg_temp._t26_nova('devolvida', v_s_lik, c_a);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000009','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000009',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'requeue',
    '{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}'::jsonb);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_q0 := pg_temp._t26_fila();
  v_txt := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  v_ts := public.ob_li_next_window_open(c_a, now());
  insert into _t26_res values ('28 devolvida por conta indisponivel (trava do dia): skipped_cap nos dois modos, adia para a janela seguinte + ate 59 min',
    v_r1 = 'dispatched' and v_r2 = 'skipped_cap' and v_st0 = v_st1 and v_txt = 'skipped_cap'
    and pg_temp._t26_fila() = v_q0 and (select status from public.ob_li_engagements where id = v_id) = 'queued'
    and v_enr.next_run_at between v_ts and v_ts + interval '59 minutes',
    format('%s/%s/%s next=%s abertura=%s', v_r1, v_r2, v_txt, v_enr.next_run_at, v_ts));

  -- a mesma linha, com o primeiro adiamento ha 3 dias uteis e 1 minuto (mercado sem fim de semana)
  update public.ob_activities set created_at = now() - interval '3 days 1 minute'
   where enrollment_id = v_e and event_type = 'li_engage_deferred';
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_q0 := pg_temp._t26_fila();
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_row from public.ob_li_engagements where id = v_id;
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('29 3 dias uteis de conta indisponivel: dry sem escrita; real failed conta_indisponivel com noop, passo pulado, nada disparado',
    v_r1 = 'skipped' and v_st0 = v_st1 and v_r2 = 'skipped'
    and v_row.status = 'failed' and v_row.reason = 'li_engage:conta_indisponivel' and v_row.payload->>'noop' = 'conta_indisponivel'
    and (v_row.payload->>'adiamentos')::int = 1
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'li_engage:conta_indisponivel')
    and v_enr.next_step_id = v_s_com and pg_temp._t26_fila() = v_q0,
    format('%s/%s %s %s', v_r1, v_r2, v_row.status, v_row.reason));
  -- a trava do dia da curtida na conta A expira (o dia virou) para os testes seguintes
  delete from public.li_sender_engagement_usage where unipile_account_id = c_a and action = 'like';

  -- dois dias uteis e meio NAO desistem: a trava do dia expirou e a linha e redisparada
  v_e := pg_temp._t26_nova('dois_e_meio', v_s_lik, c_c);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000010','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000010',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'requeue',
    '{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}'::jsonb);
  update public.ob_activities set created_at = now() - interval '60 hours'
   where enrollment_id = v_e and event_type = 'li_engage_deferred';
  delete from public.li_sender_engagement_usage where unipile_account_id = c_c and action = 'like';   -- o dia virou
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('30 dois dias uteis e meio NAO desistem: a linha devolvida e redisparada',
    v_r1 = 'dispatched' and v_r2 = 'dispatched' and v_row.status = 'queued'
    and pg_temp._t26_corpo() = jsonb_build_object('action','like','engagement_id',v_id),
    format('%s/%s %s', v_r1, v_r2, v_row.status));

  -- devolvida SEM adiamento (reconferencia antes do POST): redispara na hora, sem esperar 15 min
  v_e := pg_temp._t26_nova('reconferencia', v_s_com, c_c);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000011','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000011',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'requeue',
    '{"reason":"li_engage:reconferencia_antes_do_post:campanha_nao_ativa"}'::jsonb);         -- comment_reconferencia_antes_do_post
  perform pg_temp._t26_ritmo_livre(c_c);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  insert into _t26_res values ('31 comentario devolvido pela reconferencia antes do POST: redisparado na hora',
    v_r1 = 'dispatched' and v_r2 = 'dispatched'
    and pg_temp._t26_corpo() = jsonb_build_object('action','comment','engagement_id',v_id),
    v_r1 || '/' || v_r2);

  -- ################## G) comentario sem idioma (RF-38) #######################
  v_e := pg_temp._t26_nova('sem_idioma', v_s_semlang, c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_q0 := pg_temp._t26_fila();
  select read_tokens into v_num from public.li_senders where unipile_account_id = c_a;
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e;
  insert into _t26_res values ('32 comentario sem language: dry sem escrita; real skipped validacao/li_engage:sem_idioma, sem prepare e sem leitura',
    v_r1 = 'skipped' and v_st0 = v_st1 and v_r2 = 'skipped'
    and v_row.status = 'skipped' and v_row.family = 'validacao' and v_row.reason = 'li_engage:sem_idioma'
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'li_engage:sem_idioma')
    and pg_temp._t26_fila() = v_q0
    and (select read_tokens from public.li_senders where unipile_account_id = c_a) = v_num,
    v_r1 || '/' || v_r2);

  v_e := pg_temp._t26_nova('sem_idioma_ready', v_s_semlang, c_a);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000012','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000012',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  v_r1 := pg_temp._t26_call(v_e, false);
  select count(*) into v_n from public.ob_li_engagements where enrollment_id = v_e;
  insert into _t26_res values ('33 idioma removido depois do preparo: o proprio ready vira skipped sem_idioma e nada sai',
    v_r1 = 'skipped' and v_n = 1
    and (select reason from public.ob_li_engagements where id = v_id) = 'li_engage:sem_idioma',
    format('%s linhas=%s', v_r1, v_n));

  -- ################## H) disparos: visita, pronto, preparo, tetos ###########
  v_e := pg_temp._t26_nova('visita_nova', v_s_vis, c_a);
  perform pg_temp._t26_ritmo_livre(c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  insert into _t26_res values ('34 visita sem linha em dry-run: would_send, sem escrita nem reserva',
    v_r1 = 'would_send' and v_st0 = v_st1, v_r1);

  -- a reserva conta greatest(ledger de hoje, reservas de hoje) + 1 (#127)
  select greatest(
           (select count(*)::int from public.ob_li_engagements g
             where g.unipile_account_id = c_a and g.action = 'visit'
               and g.status in ('queued','in_flight','done','uncertain','failed')
               and (coalesce(g.done_at, g.claimed_at, g.created_at) at time zone 'UTC')::date = (now() at time zone 'UTC')::date),
           coalesce((select u.reserved_count from public.li_sender_engagement_usage u
                      where u.unipile_account_id = c_a and u.action = 'visit'
                        and u.usage_date = (now() at time zone 'UTC')::date), 0))
    into v_n2;
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e;
  select * into v_enr from public.ob_enrollments where id = v_e;
  select (q.headers ? 'x-li-secret' and length(q.headers->>'x-li-secret') > 0 and q.timeout_milliseconds = 120000
          and q.method = 'POST')
    into v_b from net.http_request_queue q where q.url = c_url order by q.id desc limit 1;
  insert into _t26_res values ('35 visita real: reserva, linha queued na conta da matricula com despachado_em, POST para ob-li-engage com x-li-secret, volta em 5 min',
    v_r2 = 'dispatched' and v_row.status = 'queued' and v_row.action = 'visit' and v_row.unipile_account_id = c_a
    and v_row.attempts = 1 and (v_row.payload->>'despachado_em')::timestamptz = now()
    and pg_temp._t26_corpo() = jsonb_build_object('action','visit','engagement_id',v_row.id)
    and coalesce(v_b, false)
    and (select reserved_count from public.li_sender_engagement_usage
          where unipile_account_id = c_a and action = 'visit' and usage_date = (now() at time zone 'UTC')::date)
        = v_n2 + 1
    and v_enr.current_step_id = v_s_vis and v_enr.next_run_at = now() + interval '5 minutes',
    format('%s %s %s headers_ok=%s', v_r2, v_row.status, v_row.unipile_account_id, v_b));

  v_e := pg_temp._t26_nova('visita_espaco', v_s_vis, c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_q0 := pg_temp._t26_fila();
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('36 espacamento (visita colada na anterior): waiting nos dois modos, volta entre 3 e 8 min, sem linha',
    v_r1 = 'waiting' and v_st0 = v_st1 and v_r2 = 'waiting' and pg_temp._t26_fila() = v_q0
    and v_enr.next_run_at between now() + interval '3 minutes' and now() + interval '8 minutes'
    and not exists (select 1 from public.ob_li_engagements where enrollment_id = v_e),
    format('%s/%s next=+%s', v_r1, v_r2, v_enr.next_run_at - now()));

  update public.li_senders set daily_visit_cap = 1 where unipile_account_id = c_a;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  v_ts := public.ob_li_next_window_open(c_a, now());
  insert into _t26_res values ('37 teto da visita: skipped_cap nos dois modos, abertura seguinte + ate 59 min, e a conta B (com folga) nao e usada',
    v_r1 = 'skipped_cap' and v_st0 = v_st1 and v_r2 = 'skipped_cap' and pg_temp._t26_fila() = v_q0
    and v_enr.next_run_at between v_ts and v_ts + interval '59 minutes'
    and not exists (select 1 from public.ob_li_engagements where enrollment_id = v_e)
    and not exists (select 1 from public.li_sender_engagement_usage where unipile_account_id = c_b),
    format('%s/%s next=%s abertura=%s', v_r1, v_r2, v_enr.next_run_at, v_ts));
  update public.li_senders set daily_visit_cap = 30 where unipile_account_id = c_a;

  update public.li_senders set daily_comment_cap = 0 where unipile_account_id = c_c;
  v_e := pg_temp._t26_nova('teto_zero', v_s_com, c_c);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000013','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000013',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_c);
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, true);
  v_r2 := pg_temp._t26_call(v_e, false);
  insert into _t26_res values ('38 teto de comentario ZERO (parada de emergencia): skipped_cap, o ready fica ready',
    v_r1 = 'skipped_cap' and v_r2 = 'skipped_cap' and pg_temp._t26_fila() = v_q0
    and (select status from public.ob_li_engagements where id = v_id) = 'ready', v_r1 || '/' || v_r2);
  update public.li_senders set daily_comment_cap = 8 where unipile_account_id = c_c;

  v_e := pg_temp._t26_nova('curtida_pronta', v_s_lik, c_a);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000014','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000014',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));          -- like_prepare_ready
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('39 curtida pronta: dry sem escrita; real ready -> queued (triagem preservada + despachado_em) e dispara like',
    v_r1 = 'would_send' and v_st0 = v_st1 and v_r2 = 'dispatched' and v_row.status = 'queued' and v_row.attempts = 1
    and v_row.payload->>'triagem_curtida' = 'ok' and (v_row.payload->>'despachado_em')::timestamptz = now()
    and pg_temp._t26_corpo() = jsonb_build_object('action','like','engagement_id',v_id),
    format('%s/%s %s', v_r1, v_r2, v_row.status));

  v_e := pg_temp._t26_nova('comentario_pronto', v_s_com, c_a);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000015','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000015',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_a);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('40 comentario pronto: ready -> queued com texto e idioma intactos, dispara comment',
    v_r2 = 'dispatched' and v_row.status = 'queued' and v_row.comment_text = c_text and v_row.comment_language = 'pt-BR'
    and pg_temp._t26_corpo() = jsonb_build_object('action','comment','engagement_id',v_id),
    format('%s %s', v_r2, v_row.status));

  -- vaga ocupada: outro passo da MESMA conta ja queimou o comentario no mesmo post
  v_e2 := pg_temp._t26_nova('vaga_dona', v_s_com, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e2) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000016','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000016/',
    'posted_at','2026-07-17T15:00:00.000Z','comment_text',c_text,'comment_language','pt-BR'));
  v_id2 := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id2, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id2, 'failed',
    '{"family":"contexto_post","reason":"li_engage:post_fora_da_data","payload":{"noop":"post_fora_da_data","http":null,"type":null}}'::jsonb);  -- comment_fora_da_data
  v_e := pg_temp._t26_nova('vaga_ocupada', v_s_com, c_a);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000016','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000016',
    'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
    'payload', jsonb_build_object('triagem_comentario','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_a);
  select reserved_count into v_n2 from public.li_sender_engagement_usage
   where unipile_account_id = c_a and action = 'comment' and usage_date = (now() at time zone 'UTC')::date;
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id;
  insert into _t26_res values ('41 vaga ocupada por outra linha: dry sem escrita; real descarta o ready (vaga_ocupada) e volta a preparar sem gastar cota de comentario',
    v_r1 = 'would_send' and v_st0 = v_st1 and v_r2 = 'dispatched'
    and v_row.status = 'discarded' and v_row.family = 'contexto_post' and v_row.reason = 'li_engage:vaga_ocupada'
    and pg_temp._t26_corpo() = jsonb_build_object('action','prepare','enrollment_id',v_e,'step_id',v_s_com)
    and (select reserved_count from public.li_sender_engagement_usage
          where unipile_account_id = c_a and action = 'comment' and usage_date = (now() at time zone 'UTC')::date)
        is not distinct from v_n2,
    format('%s/%s %s %s', v_r1, v_r2, v_row.status, v_row.reason));

  v_e := pg_temp._t26_nova('preparo', v_s_lik, c_a);
  v_st0 := pg_temp._t26_estado(v_e);
  v_r1 := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  select read_tokens into v_num from public.li_senders where unipile_account_id = c_a;
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('42 curtida sem ready: dry sem escrita; real reserva LEITURA, dispara prepare, volta em 10 min, sem linha no ledger',
    v_r1 = 'would_send' and v_st0 = v_st1 and v_r2 = 'dispatched'
    and pg_temp._t26_corpo() = jsonb_build_object('action','prepare','enrollment_id',v_e,'step_id',v_s_lik)
    and (select read_tokens from public.li_senders where unipile_account_id = c_a) = v_num - 1
    and v_enr.next_run_at = now() + interval '10 minutes'
    and not exists (select 1 from public.ob_li_engagements where enrollment_id = v_e),
    format('%s/%s tokens %s', v_r1, v_r2, v_num));

  v_e := pg_temp._t26_nova('preparo_sem_leitura', v_s_lik, c_ler0);
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, true);
  v_r2 := pg_temp._t26_call(v_e, false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('43 sem token de leitura: waiting nos dois modos e volta em 2 min, nunca para amanha (#61)',
    v_r1 = 'waiting' and v_r2 = 'waiting' and pg_temp._t26_fila() = v_q0
    and v_enr.next_run_at = now() + interval '2 minutes', v_r1 || '/' || v_r2);

  v_e := pg_temp._t26_nova('post_falhou', v_s_lik, c_a);
  v_j := public.ob_li_record_engagement(null, 'queued', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000017','post_url','https://www.linkedin.com/feed/update/urn:li:activity:7926000000000000017/',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like'));
  v_id := (v_j->>'engagement_id')::uuid;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'failed',
    '{"family":"contexto_post","reason":"li_engage:post_indisponivel","payload":{"noop":"invalid_post","http":422,"type":"errors/invalid_post"}}'::jsonb);  -- like_post_invalido
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  insert into _t26_res values ('44 falha do post (corpo real do 422 invalid_post): o passo volta a preparar para tentar o proximo post',
    v_r2 = 'dispatched'
    and pg_temp._t26_corpo() = jsonb_build_object('action','prepare','enrollment_id',v_e,'step_id',v_s_lik), v_r2);

  -- teto nunca ultrapassado: 4 comentarios prontos na conta C com teto 2
  update public.li_senders set daily_comment_cap = 2 where unipile_account_id = c_c;
  delete from public.li_sender_engagement_usage where unipile_account_id = c_c and action = 'comment';
  select count(*) into v_n2 from public.ob_li_engagements
   where unipile_account_id = c_c and action = 'comment' and status in ('queued','in_flight','done','uncertain','failed');
  v_n := 0;
  for v_i in 1..4 loop
    v_e := pg_temp._t26_nova('teto_' || v_i, v_s_com, c_c);
    perform public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
      'post_id','urn:li:activity:79260000000000001' || v_i::text,
      'post_url','https://www.linkedin.com/posts/t26_activity-79260000000000001' || v_i::text,
      'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
      'payload', jsonb_build_object('triagem_comentario','ok')));
    perform pg_temp._t26_ritmo_livre(c_c);
    v_r1 := pg_temp._t26_call(v_e, false);
    if v_r1 = 'dispatched' then v_n := v_n + 1; v_disp := v_disp + 1; end if;
  end loop;
  select count(*) into v_i from public.ob_li_engagements
   where unipile_account_id = c_c and action = 'comment' and status in ('queued','in_flight','done','uncertain','failed');
  insert into _t26_res values ('45 teto nunca ultrapassado: com 1 comentario ja no ledger e teto 2, de 4 prontos so 1 sai',
    v_n2 = 1 and v_n = 1 and v_i = 2
    and (select reserved_count from public.li_sender_engagement_usage
          where unipile_account_id = c_c and action = 'comment' and usage_date = (now() at time zone 'UTC')::date) = 2,
    format('ja_no_ledger=%s disparados=%s no_ledger_depois=%s', v_n2, v_n, v_i));
  update public.li_senders set daily_comment_cap = 8 where unipile_account_id = c_c;

  -- ################## J) review da 5.0: visita failed e corridas de vaga #####
  -- M1: a visita leva 4xx de type desconhecido duas vezes (corpo real
  -- visit_4xx_desconhecido_duas_vezes). A linha termina failed e o passo tem de encerrar.
  v_e := pg_temp._t26_nova('visita_falhou', v_s_vis, c_c);
  perform pg_temp._t26_ritmo_livre(c_c);
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  select id into v_id from public.ob_li_engagements where enrollment_id = v_e;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'requeue',
    '{"reason":"li_engage:422_type_desconhecido","adiamento":{"classe":"422_desconhecido","status":422,"type":"errors/limite_desconhecido","motivo":"422_type_desconhecido","grita":false,"corpo":"{\"type\":\"errors/limite_desconhecido\",\"title\":\"?\"}"}}'::jsonb);
  delete from public.li_sender_engagement_usage where unipile_account_id = c_c and action = 'visit';   -- o dia virou
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'failed',
    '{"reason":"li_engage:422_desconhecido","payload":{"http":422,"type":"errors/limite_desconhecido","ocorrencias":2,"corpo":"{\"type\":\"errors/limite_desconhecido\",\"title\":\"?\"}"}}'::jsonb);
  perform pg_temp._t26_ritmo_livre(c_c);
  v_st0 := pg_temp._t26_estado(v_e);
  v_txt := pg_temp._t26_call(v_e, true);
  v_st1 := pg_temp._t26_estado(v_e);
  v_q0 := pg_temp._t26_fila();
  select md5(coalesce(string_agg(row(u.*)::text, ',' order by u.usage_date), '')) into v_r3
    from public.li_sender_engagement_usage u where u.unipile_account_id = c_c and u.action = 'visit';
  v_r3 := pg_temp._t26_call(v_e, false) || '|' || v_r3;
  select * into v_enr from public.ob_enrollments where id = v_e;
  select count(*) into v_n from public.ob_li_engagements where enrollment_id = v_e;
  insert into _t26_res values ('48 visita failed (4xx desconhecido 2x, corpo real) ENCERRA o passo: dry sem escrita; real pula com o motivo da linha, sem linha nova, sem reserva e sem disparo',
    v_r1 = 'dispatched' and v_r2 = 'dispatched' and v_txt = 'skipped' and v_st0 = v_st1
    and split_part(v_r3, '|', 1) = 'skipped' and v_n = 1
    and (select status from public.ob_li_engagements where id = v_id) = 'failed'
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'li_engage:422_desconhecido')
    and v_enr.next_step_id = v_s_lik and pg_temp._t26_fila() = v_q0
    and (select md5(coalesce(string_agg(row(u.*)::text, ',' order by u.usage_date), ''))
           from public.li_sender_engagement_usage u where u.unipile_account_id = c_c and u.action = 'visit')
        = split_part(v_r3, '|', 2),
    format('%s/%s dry=%s real=%s linhas=%s next_step_lik=%s', v_r1, v_r2, v_txt, split_part(v_r3, '|', 1), v_n,
           v_enr.next_step_id = v_s_lik));

  -- m6: as duas corridas de vaga, com a colisao injetada (ver o cabecalho).
  create function public._t26_injeta_colisao() returns trigger language plpgsql as $h$
  begin
    raise exception using errcode = 'unique_violation', message = '_t26: colisao de vaga injetada';
  end $h$;

  -- visita nova: outra transacao ocupou a vaga (matricula, passo) entre a leitura e o insert
  v_e := pg_temp._t26_nova('corrida_visita', v_s_vis, c_c);
  perform pg_temp._t26_ritmo_livre(c_c);
  select greatest(
           (select count(*)::int from public.ob_li_engagements g
             where g.unipile_account_id = c_c and g.action = 'visit'
               and g.status in ('queued','in_flight','done','uncertain','failed')
               and (coalesce(g.done_at, g.claimed_at, g.created_at) at time zone 'UTC')::date = (now() at time zone 'UTC')::date),
           coalesce((select u.reserved_count from public.li_sender_engagement_usage u
                      where u.unipile_account_id = c_c and u.action = 'visit'
                        and u.usage_date = (now() at time zone 'UTC')::date), 0))
    into v_n2;
  execute format('create trigger _t26_colisao before insert on public.ob_li_engagements for each row '
                 'when (new.enrollment_id = %L::uuid) execute function public._t26_injeta_colisao()', v_e);
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, false);
  drop trigger _t26_colisao on public.ob_li_engagements;
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('49 corrida na vaga da visita (colisao injetada): waiting em 5 min, sem linha e sem disparo; a reserva fica gasta (#67)',
    v_r1 = 'waiting' and pg_temp._t26_fila() = v_q0
    and not exists (select 1 from public.ob_li_engagements where enrollment_id = v_e)
    and v_enr.next_run_at = now() + interval '5 minutes'
    and (select reserved_count from public.li_sender_engagement_usage
          where unipile_account_id = c_c and action = 'visit' and usage_date = (now() at time zone 'UTC')::date) = v_n2 + 1,
    format('%s reservas_antes=%s', v_r1, v_n2));

  -- curtida pronta: outra linha ocupou a vaga (conta, post) entre a checagem e o ready -> queued
  v_e := pg_temp._t26_nova('corrida_pronta', v_s_lik, c_c);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000018','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000018',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));            -- like_prepare_ready
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_c);
  select greatest(
           (select count(*)::int from public.ob_li_engagements g
             where g.unipile_account_id = c_c and g.action = 'like'
               and g.status in ('queued','in_flight','done','uncertain','failed')
               and (coalesce(g.done_at, g.claimed_at, g.created_at) at time zone 'UTC')::date = (now() at time zone 'UTC')::date),
           coalesce((select u.reserved_count from public.li_sender_engagement_usage u
                      where u.unipile_account_id = c_c and u.action = 'like'
                        and u.usage_date = (now() at time zone 'UTC')::date), 0))
    into v_n2;
  execute format('create trigger _t26_colisao before update on public.ob_li_engagements for each row '
                 'when (new.id = %L::uuid and new.status = ''queued'') execute function public._t26_injeta_colisao()', v_id);
  v_q0 := pg_temp._t26_fila();
  v_r1 := pg_temp._t26_call(v_e, false);
  drop trigger _t26_colisao on public.ob_li_engagements;
  drop function public._t26_injeta_colisao();
  select * into v_row from public.ob_li_engagements where id = v_id;
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t26_res values ('50 corrida na vaga da curtida pronta (colisao injetada): o ready vira discarded vaga_ocupada, waiting em 2 min, sem disparo; a reserva fica gasta (#67)',
    v_r1 = 'waiting' and v_row.status = 'discarded' and v_row.family = 'contexto_post'
    and v_row.reason = 'li_engage:vaga_ocupada' and pg_temp._t26_fila() = v_q0
    and v_enr.next_run_at = now() + interval '2 minutes'
    and (select reserved_count from public.li_sender_engagement_usage
          where unipile_account_id = c_c and action = 'like' and usage_date = (now() at time zone 'UTC')::date) = v_n2 + 1,
    format('%s %s %s reservas_antes=%s', v_r1, v_row.status, v_row.reason, v_n2));

  -- A desistencia conta por LINHA: um adiamento de 5 dias num post que ja falhou nao derruba
  -- o post seguinte da mesma matricula, adiado agora.
  v_e := pg_temp._t26_nova('desiste_por_linha', v_s_lik, c_c);
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000019','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000019',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  v_id := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_c);
  v_r1 := pg_temp._t26_call(v_e, false);
  if v_r1 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'requeue',
    '{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}'::jsonb);
  update public.ob_activities set created_at = now() - interval '5 days'
   where enrollment_id = v_e and event_type = 'li_engage_deferred';
  perform public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id, 'failed',
    '{"family":"contexto_post","reason":"li_engage:post_indisponivel","payload":{"noop":"invalid_post","http":422,"type":"errors/invalid_post"}}'::jsonb);  -- like_post_invalido
  delete from public.li_sender_engagement_usage where unipile_account_id = c_c and action = 'like';   -- o dia virou
  v_j := public.ob_li_record_engagement(null, 'ready', pg_temp._t26_base(v_e) || jsonb_build_object(
    'post_id','urn:li:activity:7926000000000000020','post_url','https://www.linkedin.com/posts/t26_activity-7926000000000000020',
    'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
    'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  v_id2 := (v_j->>'engagement_id')::uuid;
  perform pg_temp._t26_ritmo_livre(c_c);
  v_r2 := pg_temp._t26_call(v_e, false);
  if v_r2 = 'dispatched' then v_disp := v_disp + 1; end if;
  perform public.ob_li_record_engagement(v_id2, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement(v_id2, 'requeue',
    '{"reason":"li_engage:account_unavailable","adiamento":{"classe":"indisponivel","status":401,"type":"errors/disconnected_account","motivo":"account_unavailable","grita":false,"corpo":"{\"type\":\"errors/disconnected_account\"}"}}'::jsonb);
  delete from public.li_sender_engagement_usage where unipile_account_id = c_c and action = 'like';   -- o dia virou
  perform pg_temp._t26_ritmo_livre(c_c);
  v_r3 := pg_temp._t26_call(v_e, false);
  if v_r3 = 'dispatched' then v_disp := v_disp + 1; end if;
  select * into v_row from public.ob_li_engagements where id = v_id2;
  insert into _t26_res values ('51 a desistencia conta por LINHA: adiamento de 5 dias num post que ja falhou nao derruba o post seguinte, adiado agora',
    v_r1 = 'dispatched' and v_r2 = 'dispatched' and v_r3 = 'dispatched' and v_row.status = 'queued'
    and (select status from public.ob_li_engagements where id = v_id) = 'failed'
    and pg_temp._t26_corpo() = jsonb_build_object('action','like','engagement_id',v_id2),
    format('%s/%s/%s post_novo=%s', v_r1, v_r2, v_r3, v_row.status));

  -- ################## I) conta nunca troca e o dry-run nunca dispara ########
  select count(*) into v_n
    from public.ob_li_engagements g join public.ob_enrollments e on e.id = g.enrollment_id
   where e.campaign_id in (v_camp, v_camp2, v_camp3)
     and g.unipile_account_id is distinct from e.assigned_linkedin_account;
  select count(*) into v_n2 from net.http_request_queue q
    join public.ob_li_engagements g on g.id::text = convert_from(q.body, 'UTF8')::jsonb->>'engagement_id'
    join public.ob_enrollments e on e.id = g.enrollment_id
   where q.url = c_url and g.unipile_account_id is distinct from e.assigned_linkedin_account;
  insert into _t26_res values ('46 conta nunca troca: toda linha e todo disparo usam a conta da matricula; a conta B nunca e tocada',
    v_n = 0 and v_n2 = 0
    and not exists (select 1 from public.ob_li_engagements where unipile_account_id = c_b)
    and not exists (select 1 from public.li_sender_engagement_usage where unipile_account_id = c_b),
    format('linhas_trocadas=%s disparos_trocados=%s', v_n, v_n2));

  insert into _t26_res values ('47 a fila do pg_net tem exatamente um pedido por dispatched real (nenhum dry-run disparou)',
    pg_temp._t26_fila() = v_disp, format('fila=%s dispatched=%s', pg_temp._t26_fila(), v_disp));

  -- ===================== PLACAR, com guarda (#48) ============================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t26_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t26_res where ok is not true;
  raise exception E'PLACAR 026 (ob_li_engage_step): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
