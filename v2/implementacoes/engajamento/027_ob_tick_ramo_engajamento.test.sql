-- =============================================================================
-- 027_ob_tick_ramo_engajamento.test.sql — Tarefa 5.0 (prd-comentarios-linkedin)
-- O ramo de engajamento do ob_tick, pelo ob_tick de verdade: chave desligada, preludio,
-- os tres passos de ponta a ponta e a prioridade da fila.
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48); `ok` NULL conta como falha.
--
-- >>> O ob_tick RODA EM MODO REAL numa transacao que aborta (#51). Por isso:
--   * a asercao 01 prova, ANTES de qualquer tick real, que um net.http_post desfeito nao
--     deixa pedido na fila; se falhar, a suite para ali;
--   * toda matricula sintetica que deve ser processada nasce com next_run_at em 2000, e o
--     tick roda com lote 1 e so LinkedIn: a primeira da fila (round-robin por campanha,
--     depois next_run_at) e sempre a nossa. A 02 confere que o tick pegou a nossa;
--   * o UPDATE de paused_sender do topo do tick toca linhas reais e volta atras no raise.
--   Nao rode junto de outra suite que chame o ob_tick.
--
-- >>> E2E PELO CORPO ENFILEIRADO (#77, #108): o corpo que o tick manda para a ob-li-engage
-- e lido de net.http_request_queue e vira as chamadas ao ob_li_record_engagement com o
-- MESMO mapeamento da edge (loadStepContext, recordReady, claimRow, executeVisit/Like/
-- Comment, saveProfileIdentity). Os patches sao os de ob-li-engage.ledger-bodies.json
-- (visit_done, like_prepare_ready, like_done, comment_prepare_ready, comment_done).
--
-- >>> MD5 FORA DO RAMO (#111): a 03 recorta do corpo vivo o ramo novo (do marcador ate o
-- END CASE), poe no lugar o ramo antigo (4 linhas) e exige o md5 BRUTO do corpo de antes.
-- =============================================================================
do $suite$
declare
  c_total    constant int  := 25;
  c_url      constant text := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage';
  c_old_raw  constant text := 'a81f149a6e6d94e1969e58230a7916b4';
  c_new_norm constant text := 'aab0265b6f5cb74b16c3db090efe0ca5';
  c_marker   constant text := '        -- LinkedIn: visitar, curtir e comentar (prd-comentarios-linkedin, tarefa 5.0';
  c_anchor   constant text := '        -- LinkedIn: visita + engajamento social (react/comment/reply) ' || chr(8594) || $ancora$ fase futura. Skip seguro.
        WHEN 'linkedin_visit','linkedin_react_post','linkedin_comment_post','linkedin_reply_comment' THEN
          IF NOT p_dry_run THEN PERFORM public.ob_skip_step(r_enr.id, r_step.id, 'linkedin_step_deferred'); END IF;
          v_skipped := v_skipped + 1;
$ancora$;
  c_mkt      constant text := '_t27_aberto';
  c_mkt_fech constant text := '_t27_fechado';
  c_a        constant text := '_t27_a';
  c_f        constant text := '_t27_fechada';
  c_off      constant text := '_t27_inativa';
  c_zero     constant text := '_t27_zero';
  c_br       constant text := '_t27_br';
  c_text     constant text := 'Rodar os dois sistemas em paralelo por tres meses e comparar transacao por transacao e o que da seguranca para desligar o legado.';
  c_velho    constant timestamptz := '2000-01-01 00:00:00+00';

  v_src text; v_pos int; v_end int;
  v_c_on uuid; v_c_off uuid; v_c_reply uuid; v_c_pre uuid; v_c_prio uuid;
  v_q uuid;
  v_s_vis uuid; v_s_lik uuid; v_s_com uuid; v_s_msg uuid; v_s_end uuid;
  v_s_off_vis uuid; v_s_reply uuid; v_s_pre uuid; v_s_prio uuid;
  v_c_lang uuid; v_s_lang uuid; v_k text; v_txt text;
  v_e uuid; v_e2 uuid;
  v_tick jsonb; v_body jsonb; v_j jsonb;
  v_row public.ob_li_engagements%rowtype;
  v_enr public.ob_enrollments%rowtype;
  v_lo public.li_outbox%rowtype;
  v_n int; v_n2 int; v_q0 int; v_md5 text; v_md5b text;
  v_ts timestamptz;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t27_res(name text, ok boolean, detail text) on commit drop;
  delete from _t27_res;

  create or replace function pg_temp._t27_fila()
  returns int language sql as $h$
    select count(*)::int from net.http_request_queue
     where url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage'
  $h$;
  create or replace function pg_temp._t27_corpo()
  returns jsonb language sql as $h$
    select convert_from(q.body, 'UTF8')::jsonb from net.http_request_queue q
     where q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage'
     order by q.id desc limit 1
  $h$;
  -- o tick como o cron do LinkedIn chama, com lote 1
  create or replace function pg_temp._t27_tick(p_dry boolean)
  returns jsonb language sql as $h$
    select public.ob_tick(p_dry, 1, false, array['linkedin']) - 'ts'
  $h$;
  -- lead + matricula (sem li_outbox: quem cria e o preludio)
  create or replace function pg_temp._t27_nova(p_nome text, p_step uuid, p_conta text,
                                               p_url text default 'x', p_next timestamptz default '2000-01-01 00:00:00+00')
  returns uuid language plpgsql as $h$
  declare v_lead uuid; v_enr uuid; v_camp uuid; v_seq uuid;
  begin
    select q.id, q.campaign_id into v_seq, v_camp
      from public.ob_steps s join public.ob_sequences q on q.id = s.sequence_id where s.id = p_step;
    insert into public.ob_leads (first_name, last_name, company, linkedin_url)
    values ('_t27', p_nome, '_T27 Corp',
            case when p_url = 'x' then 'https://www.linkedin.com/in/t27-' || p_nome else p_url end)
    returning id into v_lead;
    insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status,
                                        assigned_linkedin_account, next_step_id, next_run_at)
    values (v_lead, v_camp, v_seq, 'active', p_conta, p_step, p_next)
    returning id into v_enr;
    return v_enr;
  end $h$;
  -- o "base" da edge (loadStepContext): tudo lido do banco a partir da matricula e do passo
  create or replace function pg_temp._t27_base(p_enr uuid, p_step uuid)
  returns jsonb language sql as $h$
    select jsonb_build_object(
      'action', case s.type when 'linkedin_visit' then 'visit' when 'linkedin_react_post' then 'like' else 'comment' end,
      'campaign_id', e.campaign_id, 'enrollment_id', e.id, 'step_id', s.id,
      'lead_id', e.lead_id, 'unipile_account_id', e.assigned_linkedin_account)
      from public.ob_enrollments e, public.ob_steps s where e.id = p_enr and s.id = p_step
  $h$;
  -- o que toca a matricula sintetica: para provar dry-run sem escrita
  create or replace function pg_temp._t27_estado()
  returns text language sql as $h$
    select md5(concat_ws('|',
      (select string_agg(row(e.*)::text, ',' order by e.id) from public.ob_enrollments e
        join public.ob_leads l on l.id = e.lead_id where l.first_name = '_t27'),
      (select string_agg(row(g.*)::text, ',' order by g.id) from public.ob_li_engagements g
        join public.ob_leads l on l.id = g.lead_id where l.first_name = '_t27'),
      (select string_agg(row(o.*)::text, ',' order by o.id) from public.li_outbox o
        join public.ob_enrollments e on e.id = o.ob_enrollment_id join public.ob_leads l on l.id = e.lead_id
        where l.first_name = '_t27'),
      (select string_agg(row(a.*)::text, ',' order by a.id) from public.ob_activities a
        join public.ob_leads l on l.id = a.lead_id where l.first_name = '_t27'),
      (select count(*)::text from net.http_request_queue
        where url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage')))
  $h$;

  -- ============================ 01: #51 antes de tudo ========================
  v_q0 := pg_temp._t27_fila();
  begin
    perform net.http_post(url := c_url, body := '{"action":"_t27_canario"}'::jsonb);
    v_n := pg_temp._t27_fila();
    raise exception '_t27_desfaz';
  exception when raise_exception then
    null;
  end;
  insert into _t27_res values ('01 #51: net.http_post dentro de subtransacao desfeita some da fila (o tick real e seguro)',
    v_n = v_q0 + 1 and pg_temp._t27_fila() = v_q0, format('dentro=%s depois=%s', v_n, pg_temp._t27_fila()));
  if not (v_n = v_q0 + 1 and pg_temp._t27_fila() = v_q0) then
    raise exception 'SETUP: net.http_post nao e transacional (#51); a suite nao roda o ob_tick em modo real';
  end if;

  -- ============================ CENARIO SINTETICO ===========================
  insert into public.li_market_config (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, 'UTC', 0, 24, false, true),
         (c_mkt_fech, 'UTC', 0, 24, false, false);
  insert into public.li_senders (unipile_account_id, display_name, market, active, provider_id,
                                 read_tokens, read_tokens_max, read_refill_per_hour, read_tokens_refilled_at,
                                 daily_visit_cap)
  values (c_a,    '_t27 A',       c_mkt,      true,  'ACoT27A', 20, 20, 60, now(), 30),
         (c_f,    '_t27 fechada', c_mkt_fech, true,  'ACoT27F', 20, 20, 60, now(), 30),
         (c_off,  '_t27 inativa', c_mkt,      false, 'ACoT27I', 20, 20, 60, now(), 30),
         (c_zero, '_t27 zero',    c_mkt,      true,  'ACoT27Z', 20, 20, 60, now(), 0);

  -- campanha com a chave LIGADA: nasce pausada, sequencia, chave, e so entao ativa (RF-19)
  insert into public.ob_campaigns (name, status) values ('_t27 ligada', 'paused') returning id into v_c_on;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_c_on, '_t27 seq', 'A', true)
  returning id into v_q;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 1, 'linkedin_visit', '{}') returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}') returning id into v_s_lik;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 3, 'linkedin_comment_post', '{"language":"pt-BR"}') returning id into v_s_com;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 4, 'linkedin_message', '{"language":"pt-BR","prompt_id":"_t27_prompt","days":1}') returning id into v_s_msg;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 5, 'end', '{}') returning id into v_s_end;
  update public.ob_campaigns set li_engagement_steps = true where id = v_c_on;
  update public.ob_campaigns set status = 'active' where id = v_c_on;

  -- campanha com a chave DESLIGADA e um passo de visita (o caso de toda campanha de hoje)
  insert into public.ob_campaigns (name, status) values ('_t27 desligada', 'active') returning id into v_c_off;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_c_off, '_t27 seq off', 'A', true)
  returning id into v_q;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 1, 'linkedin_visit', '{}') returning id into v_s_off_vis;

  -- chave ligada com resposta a comentario (fora do escopo)
  insert into public.ob_campaigns (name, status) values ('_t27 resposta', 'paused') returning id into v_c_reply;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_c_reply, '_t27 seq reply', 'A', true)
  returning id into v_q;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 1, 'linkedin_reply_comment', '{}') returning id into v_s_reply;
  update public.ob_campaigns set li_engagement_steps = true where id = v_c_reply;
  update public.ob_campaigns set status = 'active' where id = v_c_reply;

  -- chave ligada para o preludio
  insert into public.ob_campaigns (name, status) values ('_t27 preludio', 'paused') returning id into v_c_pre;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_c_pre, '_t27 seq pre', 'A', true)
  returning id into v_q;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 1, 'linkedin_visit', '{}') returning id into v_s_pre;
  update public.ob_campaigns set li_engagement_steps = true where id = v_c_pre;
  update public.ob_campaigns set status = 'active' where id = v_c_pre;

  -- ============================ 02-03: o corpo ===============================
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_tick(boolean,integer,boolean,text[])'::regprocedure;
  insert into _t27_res values ('02 o corpo vivo do ob_tick e o do patch (md5 normalizado aab0265b...)',
    md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))) = c_new_norm,
    md5(btrim(regexp_replace(regexp_replace(v_src, '--[^\n]*', '', 'g'), '\s+', ' ', 'g'))));

  v_pos := position(c_marker in v_src);
  v_end := v_pos + position(E'\n      END CASE;' in substr(v_src, v_pos)) - 1;
  v_md5 := md5(overlay(v_src placing c_anchor from v_pos for v_end - v_pos));
  insert into _t27_res values ('03 fora do ramo, byte a byte: recortar o ramo novo e devolver o antigo da o md5 BRUTO de antes (a81f149a...)',
    v_pos > 0 and v_md5 = c_old_raw
    and (length(v_src) - length(replace(v_src, 'linkedin_step_deferred', ''))) / length('linkedin_step_deferred') = 1,
    format('pos=%s md5=%s', v_pos, v_md5));

  -- ============================ 04-06: chave desligada ======================
  v_e := pg_temp._t27_nova('off', v_s_off_vis, c_a);
  v_md5 := pg_temp._t27_estado();
  v_tick := pg_temp._t27_tick(true);
  insert into _t27_res values ('04 chave desligada, dry-run: skipped=1 (o pulo de sempre), sem escrita',
    (v_tick->>'processed')::int = 1 and (v_tick->>'skipped')::int = 1 and (v_tick->>'would_send')::int = 0
    and pg_temp._t27_estado() = v_md5, v_tick::text);

  v_q0 := pg_temp._t27_fila();
  v_tick := pg_temp._t27_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t27_res values ('05 chave desligada, real: step_skipped linkedin_step_deferred na NOSSA matricula, nenhum ledger, nenhum li_outbox, nada enfileirado',
    (v_tick->>'processed')::int = 1 and (v_tick->>'skipped')::int = 1
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'linkedin_step_deferred')
    and not exists (select 1 from public.ob_li_engagements where enrollment_id = v_e)
    and not exists (select 1 from public.li_outbox where ob_enrollment_id = v_e)
    and pg_temp._t27_fila() = v_q0 and v_enr.status = 'completed',
    v_tick::text);

  v_e := pg_temp._t27_nova('reply', v_s_reply, c_a);
  v_tick := pg_temp._t27_tick(false);
  insert into _t27_res values ('06 chave LIGADA com linkedin_reply_comment: continua o pulo linkedin_step_deferred, sem preludio',
    (v_tick->>'skipped')::int = 1
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'step_skipped'
                   and a.payload->>'reason' = 'linkedin_step_deferred')
    and not exists (select 1 from public.li_outbox where ob_enrollment_id = v_e),
    v_tick::text);

  -- ============================ 07-10: o preludio ============================
  v_e := pg_temp._t27_nova('janela', v_s_pre, c_f);
  v_tick := pg_temp._t27_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t27_res values ('07 preludio: conta fora da janela -> out_of_window, volta em 45 min, sem li_outbox nem ledger',
    (v_tick->>'out_of_window')::int = 1 and v_enr.next_run_at = now() + interval '45 minutes'
    and not exists (select 1 from public.li_outbox where ob_enrollment_id = v_e)
    and not exists (select 1 from public.ob_li_engagements where enrollment_id = v_e), v_tick::text);

  v_e := pg_temp._t27_nova('inativa', v_s_pre, c_off);
  v_tick := pg_temp._t27_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  insert into _t27_res values ('08 preludio: sender inativo -> paused_sender (linkedin_sender_inactive)',
    (v_tick->>'paused_sender')::int = 1 and v_enr.status = 'paused_sender'
    and v_enr.error_reason = 'linkedin_sender_inactive', v_tick::text);

  v_e := pg_temp._t27_nova('sem_url', v_s_pre, c_a, '  ');
  v_tick := pg_temp._t27_tick(false);
  v_e2 := pg_temp._t27_nova('suprimida', v_s_pre, c_a, 'https://www.linkedin.com/in/t27-suprimida');
  insert into public.ob_suppression (type, value, reason) values ('linkedin_url', 'https://www.linkedin.com/in/t27-suprimida', 'manual');
  v_j := pg_temp._t27_tick(false);
  insert into _t27_res values ('09 preludio: sem URL -> no_linkedin_url; URL suprimida -> linkedin_suppressed',
    (v_tick->>'skipped')::int = 1 and (v_j->>'skipped')::int = 1
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.payload->>'reason' = 'no_linkedin_url')
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e2 and a.payload->>'reason' = 'linkedin_suppressed'),
    v_tick::text || ' / ' || v_j::text);

  v_e := pg_temp._t27_nova('teto_zero', v_s_pre, c_zero);
  v_tick := pg_temp._t27_tick(false);
  insert into _t27_res values ('10 o contador devolvido pela funcao vira o contador do tick (visita com teto zero -> skipped_cap)',
    (v_tick->>'skipped_cap')::int = 1 and (v_tick->>'processed')::int = 1
    and exists (select 1 from public.li_outbox where ob_enrollment_id = v_e), v_tick::text);

  -- ============================ 11-19: E2E pela fila =========================
  v_e := pg_temp._t27_nova('e2e', v_s_vis, c_a);
  v_md5 := pg_temp._t27_estado();
  v_tick := pg_temp._t27_tick(true);
  insert into _t27_res values ('11 visita em dry-run: would_send=1 sem escrita (nem li_outbox, nem ledger, nem fila)',
    (v_tick->>'would_send')::int = 1 and (v_tick->>'processed')::int = 1 and pg_temp._t27_estado() = v_md5,
    v_tick::text);

  v_tick := pg_temp._t27_tick(false);
  v_body := pg_temp._t27_corpo();
  select * into v_lo from public.li_outbox where ob_enrollment_id = v_e;
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e and step_id = v_s_vis;
  insert into _t27_res values ('12 visita real: o preludio cria o li_outbox, a funcao reserva e enfileira {action:visit, engagement_id} da linha queued',
    (v_tick->>'dispatched')::int = 1 and v_lo.id is not null and v_row.status = 'queued'
    and v_row.unipile_account_id = c_a
    and v_body = jsonb_build_object('action','visit','engagement_id',v_row.id),
    v_tick::text || ' ' || coalesce(v_body::text, '(sem corpo)'));

  insert into _t27_res values ('13 o li_outbox criado por passo de engajamento leva o idioma da MENSAGEM da sequencia (pt-BR), nao o do mercado',
    v_lo.language = 'pt-BR' and v_lo.status = 'li_queued' and v_lo.unipile_account_id = c_a,
    coalesce(v_lo.language, '(null)'));

  -- a edge: reivindica, visita, grava a identidade no li_outbox e fecha done (visit_done)
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
  update public.li_outbox set provider_id = 'ACoT27Lead', network_distance = 'DISTANCE_2', updated_at = now()
   where id = v_lo.id;
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'done', '{"payload":{"http":200}}'::jsonb);
  update public.ob_enrollments set next_run_at = c_velho where id = v_e;     -- relogio
  v_tick := pg_temp._t27_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  select * into v_row from public.ob_li_engagements where enrollment_id = v_e and step_id = v_s_vis;
  insert into _t27_res values ('14 visita done pela edge: o tick seguinte AVANCA para a curtida; ledger done com conta e done_at; evento li_profile_visited',
    (v_tick->>'advanced')::int = 1 and v_enr.next_step_id = v_s_lik and v_row.status = 'done'
    and v_row.done_at is not null and v_row.unipile_account_id = c_a
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'li_profile_visited'),
    v_tick::text);

  update public.ob_enrollments set next_run_at = c_velho where id = v_e;
  v_tick := pg_temp._t27_tick(false);
  v_body := pg_temp._t27_corpo();
  insert into _t27_res values ('15 curtida sem ready: o tick enfileira {action:prepare, enrollment_id, step_id}',
    (v_tick->>'dispatched')::int = 1
    and v_body = jsonb_build_object('action','prepare','enrollment_id',v_e,'step_id',v_s_lik),
    v_tick::text || ' ' || coalesce(v_body::text, '(sem corpo)'));

  -- a edge: prepare le matricula e passo do corpo e grava o ready (like_prepare_ready)
  v_j := public.ob_li_record_engagement(null, 'ready',
    pg_temp._t27_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id','urn:li:activity:7927000000000000001',
      'post_url','https://www.linkedin.com/posts/t27_activity-7927000000000000001',
      'posted_at','2026-09-11T15:00:00.000Z','reaction_type','linkedin_like',
      'payload', jsonb_build_object('triagem_curtida','ok','triagem_comentario','ok')));
  update public.ob_enrollments set next_run_at = c_velho where id = v_e;
  v_tick := pg_temp._t27_tick(false);
  v_body := pg_temp._t27_corpo();
  insert into _t27_res values ('16 curtida pronta: o tick reserva e enfileira {action:like, engagement_id} do ready',
    (v_tick->>'dispatched')::int = 1
    and v_body = jsonb_build_object('action','like','engagement_id',(v_j->>'engagement_id')::uuid),
    v_tick::text || ' ' || coalesce(v_body::text, '(sem corpo)'));

  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'done',
    '{"reaction_type":"linkedin_like","payload":{"http":201}}'::jsonb);                        -- like_done
  update public.ob_enrollments set next_run_at = c_velho where id = v_e;
  v_tick := pg_temp._t27_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  select * into v_row from public.ob_li_engagements where id = (v_body->>'engagement_id')::uuid;
  insert into _t27_res values ('17 curtida done: avanca para o comentario; ledger done com post_id e post_url',
    (v_tick->>'advanced')::int = 1 and v_enr.next_step_id = v_s_com and v_row.status = 'done'
    and v_row.post_id is not null and v_row.post_url is not null, v_tick::text);

  update public.ob_enrollments set next_run_at = c_velho where id = v_e;
  v_tick := pg_temp._t27_tick(false);
  v_body := pg_temp._t27_corpo();
  v_j := public.ob_li_record_engagement(null, 'ready',
    pg_temp._t27_base((v_body->>'enrollment_id')::uuid, (v_body->>'step_id')::uuid) || jsonb_build_object(
      'post_id','urn:li:activity:7927000000000000002',
      'post_url','https://www.linkedin.com/posts/t27_activity-7927000000000000002',
      'posted_at','2026-09-11T15:00:00.000Z','post_language','en','comment_language','pt-BR','comment_text', c_text,
      'payload', jsonb_build_object('triagem_comentario','ok','confianca',0.95,'validador','ok','juiz','ok')));  -- comment_prepare_ready
  update public.ob_enrollments set next_run_at = c_velho where id = v_e;
  v_tick := pg_temp._t27_tick(false);
  v_body := pg_temp._t27_corpo();
  insert into _t27_res values ('18 comentario: prepare e depois {action:comment, engagement_id} do ready',
    (v_tick->>'dispatched')::int = 1
    and v_body = jsonb_build_object('action','comment','engagement_id',(v_j->>'engagement_id')::uuid),
    v_tick::text || ' ' || coalesce(v_body::text, '(sem corpo)'));

  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'in_flight', '{}'::jsonb);
  perform public.ob_li_record_engagement((v_body->>'engagement_id')::uuid, 'done',
    '{"comment_id":"7505999999999999999","payload":{"http":201}}'::jsonb);                     -- comment_done
  update public.ob_enrollments set next_run_at = c_velho where id = v_e;
  v_tick := pg_temp._t27_tick(false);
  select * into v_enr from public.ob_enrollments where id = v_e;
  select * into v_row from public.ob_li_engagements where id = (v_body->>'engagement_id')::uuid;
  insert into _t27_res values ('19 comentario done: avanca para a mensagem; ledger done com comment_id, texto, idioma, post_url e done_at',
    (v_tick->>'advanced')::int = 1 and v_enr.next_step_id = v_s_msg and v_row.status = 'done'
    and v_row.comment_id = '7505999999999999999' and v_row.comment_text = c_text
    and v_row.comment_language = 'pt-BR' and v_row.post_url is not null and v_row.done_at is not null
    and v_enr.steps_executed = 3
    and exists (select 1 from public.ob_activities a where a.enrollment_id = v_e and a.event_type = 'li_post_commented'),
    v_tick::text);

  -- ============================ 20-21: prioridade da fila ====================
  -- tira da frente toda matricula sintetica ainda devida
  update public.ob_enrollments e set next_run_at = now() + interval '1 day'
    from public.ob_leads l where l.id = e.lead_id and l.first_name = '_t27' and e.status in ('active','waiting');
  insert into public.ob_campaigns (name, status) values ('_t27 prioridade', 'paused') returning id into v_c_prio;
  insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_c_prio, '_t27 seq prio', 'A', true)
  returning id into v_q;
  insert into public.ob_steps (sequence_id, sort_order, type, content) values (v_q, 1, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}') returning id into v_s_prio;
  update public.ob_campaigns set li_engagement_steps = true where id = v_c_prio;
  update public.ob_campaigns set status = 'active' where id = v_c_prio;
  -- A: ja preparada (li_outbox com network_distance), MAIS NOVA na fila
  v_e := pg_temp._t27_nova('prio_pronta', v_s_prio, c_a, 'x', '2000-01-02 00:00:00+00');
  insert into public.li_outbox (linkedin_url, unipile_account_id, language, status, ob_enrollment_id, provider_id, network_distance)
  values ('https://www.linkedin.com/in/t27-prio_pronta', c_a, 'en-US', 'li_queued', v_e, 'ACoT27P', 'DISTANCE_2');
  -- B: sem li_outbox (preparo), MAIS VELHA na fila
  v_e2 := pg_temp._t27_nova('prio_preparo', v_s_prio, c_a, 'x', '2000-01-01 00:00:00+00');
  v_tick := pg_temp._t27_tick(false);
  select next_run_at into v_ts from public.ob_enrollments where id = v_e2;
  insert into _t27_res values ('20 passo de engajamento preparado entra como PRONTO: com lote 1, a matricula com network_distance passa na frente da mais velha sem li_outbox',
    (v_tick->>'processed')::int = 1
    and (select next_run_at from public.ob_enrollments where id = v_e) <> '2000-01-02 00:00:00+00'
    and v_ts = '2000-01-01 00:00:00+00', v_tick::text);

  v_tick := pg_temp._t27_tick(false);
  insert into _t27_res values ('21 ... e a de preparo e a seguinte (a prioridade reordena, nao descarta)',
    (v_tick->>'processed')::int = 1
    and (select next_run_at from public.ob_enrollments where id = v_e2) <> '2000-01-01 00:00:00+00', v_tick::text);

  -- ============================ 22-24: cadencia so de engajamento no dry-run ==
  update public.ob_enrollments e set next_run_at = now() + interval '1 day'
    from public.ob_leads l where l.id = e.lead_id and l.first_name = '_t27' and e.status in ('active','waiting');
  v_e := pg_temp._t27_nova('dry_visita', v_s_pre, c_a);
  -- a visita da 12 reservou "agora": solta o espacamento para o dry-run ter o que classificar
  update public.li_sender_engagement_usage set last_reserved_at = now() - interval '1 hour'
   where unipile_account_id = c_a;
  v_md5 := pg_temp._t27_estado();
  select md5(coalesce(string_agg(row(u.*)::text, ',' order by u.action, u.usage_date), '')) into v_md5b
    from public.li_sender_engagement_usage u where u.unipile_account_id = c_a;
  v_tick := public.ob_tick(true, 1, true, array['linkedin']) - 'ts';
  insert into _t27_res values ('22 dry-run com p_skip_window: a mesma classificacao, sem escrita e sem reserva',
    (v_tick->>'would_send')::int = 1 and pg_temp._t27_estado() = v_md5
    and (select md5(coalesce(string_agg(row(u.*)::text, ',' order by u.action, u.usage_date), ''))
           from public.li_sender_engagement_usage u where u.unipile_account_id = c_a) = v_md5b,
    v_tick::text);

  select count(*) into v_n from net.http_request_queue q
   where q.url = c_url and convert_from(q.body, 'UTF8')::jsonb->>'action' = 'comment';
  select count(*) into v_n2 from public.ob_li_engagements g join public.ob_leads l on l.id = g.lead_id
   where l.first_name = '_t27' and g.status in ('queued','in_flight','done','uncertain','failed')
     and g.unipile_account_id is distinct from c_a;
  insert into _t27_res values ('23 toda linha reservada pelo tick esta na conta da matricula (nunca troca), e so um comentario foi enfileirado',
    v_n = 1 and v_n2 = 0, format('comentarios=%s trocadas=%s', v_n, v_n2));

  -- ⚠️ O horario do `ob_tick_linkedin` era `5,15,25,35,45,55` (10 min) ate 2026-09-18 20:32 UTC,
  -- quando passou para `*/2`. Esta assercao PEGOU a mudanca, em 22/09, e o novo valor foi ACEITO
  -- pela Karime no mesmo dia. O que ele muda para os passos de engajamento esta no CLAUDE.md da
  -- raiz: o teto de ritmo e `max(espacamento por (conta, acao), periodo do cron)`, entao visita e
  -- curtida aceleram (3,3x e 2x) e o comentario praticamente nao. O volume diario nao muda - quem
  -- o limita sao os tetos 30/15/8. Se alguem mexer de novo no horario ou no lote, esta assercao
  -- reprova de novo, e e isso que ela existe para fazer.
  select count(*) into v_n from cron.job where jobname in ('ob_tick_linkedin','ob_tick_email')
     and ((jobname = 'ob_tick_linkedin' and schedule = '*/2 * * * 1-5'
           and command = 'SELECT public.ob_tick(false, 100, false, ARRAY[''linkedin''])')
       or (jobname = 'ob_tick_email' and schedule = '*/2 * * * 1-5'
           and command = 'SELECT public.ob_tick(false, 200, false, ARRAY[''email''])'));
  -- Desde a 6.0 existe UM cron que chega a ob-li-engage, e de proposito: o ob_li_comment_watch
  -- (030), que so le threads de comentario ja publicado (acao watch). Ele e nomeado aqui para
  -- que um segundo cron, ou um que chame a maquina de estados, continue reprovando.
  insert into _t27_res values ('24 ritmo intocado: crons do ob_tick com os mesmos horarios e lotes; nenhum cron chama a ob-li-engage alem do ob_li_comment_watch da 6.0 (so leitura)',
    v_n = 2 and not exists (select 1 from cron.job where command ilike '%ob-li-engage%' or command ilike '%ob_li_engage%')
    and not exists (select 1 from cron.job where command ilike '%ob_li_comment_watch%'
                     and (jobname <> 'ob_li_comment_watch' or command <> 'select public.ob_li_comment_watch(50, false)')),
    v_n::text);

  -- ============================ 25: precedencia do idioma ====================
  -- review m6: mensagem/InMail da sequencia > idioma do proprio passo > mercado da conta.
  -- Os niveis tem valores distintos em cada caso (a 13 tinha mensagem e comentario iguais).
  -- O tick ignora a janela aqui: a conta de mercado br segue a janela real de la.
  insert into public.li_senders (unipile_account_id, display_name, market, active, provider_id,
                                 read_tokens, read_tokens_max, read_refill_per_hour, read_tokens_refilled_at,
                                 daily_visit_cap)
  values (c_br, '_t27 br', 'br', true, 'ACoT27BR', 20, 20, 60, now(), 30);
  v_txt := '';
  foreach v_k in array array['mensagem', 'passo', 'mercado'] loop
    update public.ob_enrollments e set next_run_at = now() + interval '1 day'
      from public.ob_leads l where l.id = e.lead_id and l.first_name = '_t27' and e.status in ('active','waiting');
    insert into public.ob_campaigns (name, status) values ('_t27 idioma ' || v_k, 'paused') returning id into v_c_lang;
    insert into public.ob_sequences (campaign_id, name, version, is_active) values (v_c_lang, '_t27 seq idioma ' || v_k, 'A', true)
    returning id into v_q;
    insert into public.ob_steps (sequence_id, sort_order, type, content)
    values (v_q, 1, 'linkedin_visit', (case when v_k = 'mercado' then '{}' else '{"language":"es-ES"}' end)::jsonb)
    returning id into v_s_lang;
    if v_k = 'mensagem' then
      insert into public.ob_steps (sequence_id, sort_order, type, content)
      values (v_q, 2, 'linkedin_message', '{"language":"pt-BR","prompt_id":"_t27_prompt","days":1}');
    end if;
    update public.ob_campaigns set li_engagement_steps = true where id = v_c_lang;
    update public.ob_campaigns set status = 'active' where id = v_c_lang;
    v_e := pg_temp._t27_nova('idioma_' || v_k, v_s_lang, case when v_k = 'mercado' then c_br else c_a end);
    v_tick := public.ob_tick(false, 1, true, array['linkedin']) - 'ts';
    select * into v_lo from public.li_outbox where ob_enrollment_id = v_e;
    v_txt := v_txt || format('%s=%s ', v_k, coalesce(v_lo.language, '(sem li_outbox)'));
  end loop;
  insert into _t27_res values ('25 precedencia do idioma do li_outbox: mensagem da sequencia (pt-BR) > idioma do proprio passo (es-ES) > mercado da conta (br = pt-BR)',
    v_txt = 'mensagem=pt-BR passo=es-ES mercado=pt-BR ', v_txt);

  -- ===================== PLACAR, com guarda (#48) ============================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t27_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t27_res where ok is not true;
  raise exception E'PLACAR 027 (ramo de engajamento do ob_tick): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
