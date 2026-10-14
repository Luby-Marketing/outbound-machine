-- =============================================================================
-- 019_ob_li_engagement_funcoes.test.sql — Tarefa 2.0 (prd-comentarios-linkedin)
-- ob_li_reserve_engagement (cota e ritmo) e ob_li_record_engagement (escritor unico).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO: o `raise` e o placar E a limpeza.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48).
-- >>> Conta, mercado, campanha, lead e matricula sinteticos; nenhuma linha real.
--
-- As asercoes 42 a 44 sao o INVENTARIO DOS LEITORES de ob_activities virado em
-- teste: os cinco eventos novos existem e nenhum leitor os conta como envio nem
-- como resposta. A unica excecao prevista e a ob_campaign_health, que a 5.0 mudou
-- de proposito (028): desde entao a 43 prova que ela conta os tres passos CONCLUIDOS
-- como envio, e nunca o incerto nem a falha.
--
-- As asercoes 45 a 50 vieram do review (C1, M1, M2): a vaga e um indice unico
-- PARCIAL, e o predicado dele usa action/conta/post_id. Enquanto o patch podia
-- trocar esses campos, a linha saia do indice sem ninguem apagar nada.
-- =============================================================================
do $suite$
declare
  c_total constant int := 50;

  c_camp constant uuid := '00000000-0000-4000-8000-0000000c1901';
  c_lead constant uuid := '00000000-0000-4000-8000-00000001d901';
  c_acc_a constant text := '_t19_conta_A';
  c_acc_b constant text := '_t19_conta_B';
  c_mkt   constant text := '_t19';
  c_tz    constant text := 'America/Sao_Paulo';
  c_p1 constant text := 'urn:li:activity:7900000000000000001';
  c_p2 constant text := 'urn:li:ugcPost:7900000000000000002';
  c_p3 constant text := 'urn:li:activity:7900000000000000003';
  c_p4 constant text := 'urn:li:activity:7900000000000000004';
  c_p5 constant text := 'urn:li:activity:7900000000000000005';
  c_p6 constant text := 'urn:li:activity:7900000000000000006';
  c_p7 constant text := 'urn:li:activity:7900000000000000007';
  c_p8 constant text := 'urn:li:activity:7900000000000000008';

  v_seq uuid; v_enr uuid;
  v_s_vis uuid; v_s_like uuid; v_s_com uuid;
  v_base jsonb;
  v_r jsonb; v_r2 jsonb;
  v_id uuid; v_id2 uuid;
  v_n int; v_txt text; v_ts timestamptz; v_ts2 timestamptz; v_b boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t19_res(name text, ok boolean, detail text) on commit drop;
  delete from _t19_res;

  create or replace function pg_temp._t19_erro(p_sql text)
  returns text language plpgsql as $h$
  declare v_c text; v_m text;
  begin
    execute p_sql;
    return 'SEM_ERRO';
  exception when others then
    get stacked diagnostics v_c = constraint_name, v_m = message_text;
    return sqlstate || '/' || coalesce(nullif(v_c, ''), '-') || ' :: ' || v_m;
  end $h$;

  create or replace function pg_temp._t19_zera(p_acc text)
  returns void language plpgsql as $h$
  begin
    delete from public.li_sender_engagement_usage where unipile_account_id = p_acc;
    delete from public.ob_li_engagements where unipile_account_id = p_acc;
  end $h$;

  -- ============================ CENARIO SINTETICO ===========================
  insert into public.li_market_config
    (market, business_tz, hour_start, hour_end, days_mon_fri, active)
  values (c_mkt, c_tz, 9, 18, true, false);

  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (c_acc_a, '_t19 conta A', c_mkt, true),
         (c_acc_b, '_t19 conta B', c_mkt, false);

  insert into public.ob_leads (id, first_name, last_name) values (c_lead, '_t19', 'lead');
  insert into public.ob_campaigns (id, name, status)
  values (c_camp, '_t19 campanha', 'paused');
  insert into public.ob_sequences (campaign_id, name, version, is_active)
  values (c_camp, '_t19 seq', 'A', true) returning id into v_seq;

  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 1, 'linkedin_visit', '{}'::jsonb) returning id into v_s_vis;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 2, 'linkedin_react_post', '{"reaction_type":"linkedin_like"}'::jsonb)
  returning id into v_s_like;
  insert into public.ob_steps (sequence_id, sort_order, type, content)
  values (v_seq, 3, 'linkedin_comment_post', '{"language":"pt-BR"}'::jsonb)
  returning id into v_s_com;

  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status)
  values (c_lead, c_camp, v_seq, 'active') returning id into v_enr;

  v_base := jsonb_build_object('campaign_id', c_camp, 'enrollment_id', v_enr, 'lead_id', c_lead);

  -- ####################### ob_li_reserve_engagement #########################

  v_txt := pg_temp._t19_erro(format('select public.ob_li_reserve_engagement(%L, ''share'')', c_acc_a));
  insert into _t19_res values ('01 acao invalida levanta excecao, nao vira um sexto valor de retorno',
    v_txt like '22023/%', v_txt);

  insert into _t19_res values ('02 conta inexistente devolve not_found',
    public.ob_li_reserve_engagement('_t19_fantasma', 'visit') = 'not_found', null);

  insert into _t19_res values ('03 conta inativa devolve inactive',
    public.ob_li_reserve_engagement(c_acc_b, 'visit') = 'inactive', null);

  perform pg_temp._t19_zera(c_acc_a);
  v_txt := public.ob_li_reserve_engagement(c_acc_a, 'visit');
  select reserved_count into v_n from public.li_sender_engagement_usage
   where unipile_account_id = c_acc_a and action = 'visit';
  insert into _t19_res values ('04 primeira reserva do dia: ok e a linha de uso nasce em 1',
    v_txt = 'ok' and v_n = 1, v_txt || '/' || coalesce(v_n::text, '(sem linha)'));

  insert into _t19_res values ('05 segunda reserva colada devolve spacing (RITMO, nao volume)',
    public.ob_li_reserve_engagement(c_acc_a, 'visit') = 'spacing', null);

  insert into _t19_res values ('06 o espacamento e POR ACAO: curtida passa com a visita recem-reservada',
    public.ob_li_reserve_engagement(c_acc_a, 'like') = 'ok', null);

  -- Visita: 3 min. Recuar 4 min tem de liberar.
  update public.li_sender_engagement_usage set last_reserved_at = now() - interval '4 minutes'
   where unipile_account_id = c_acc_a and action = 'visit';
  v_txt := public.ob_li_reserve_engagement(c_acc_a, 'visit');
  select reserved_count into v_n from public.li_sender_engagement_usage
   where unipile_account_id = c_acc_a and action = 'visit';
  insert into _t19_res values ('07 visita: 4 min depois a reserva passa, e o contador vai a 2 (gap 3 min)',
    v_txt = 'ok' and v_n = 2, v_txt || '/' || v_n);

  -- Comentario: 15 min, o gap mais largo, porque e o ato mais arriscado.
  perform public.ob_li_reserve_engagement(c_acc_a, 'comment');
  update public.li_sender_engagement_usage set last_reserved_at = now() - interval '6 minutes'
   where unipile_account_id = c_acc_a and action = 'comment';
  insert into _t19_res values ('08 comentario: 6 min ainda e spacing (gap de 15 min, contrato #127)',
    public.ob_li_reserve_engagement(c_acc_a, 'comment') = 'spacing', null);

  update public.li_sender_engagement_usage set last_reserved_at = now() - interval '16 minutes'
   where unipile_account_id = c_acc_a and action = 'comment';
  insert into _t19_res values ('09 comentario: 16 min libera',
    public.ob_li_reserve_engagement(c_acc_a, 'comment') = 'ok', null);

  -- Teto cheio, com o espacamento FORA do caminho: tem de sair cap, nao spacing.
  update public.li_senders set daily_comment_cap = 2 where unipile_account_id = c_acc_a;
  update public.li_sender_engagement_usage set last_reserved_at = now() - interval '2 hours'
   where unipile_account_id = c_acc_a and action = 'comment';
  insert into _t19_res values ('10 teto cheio devolve cap mesmo com o espacamento ja cumprido',
    public.ob_li_reserve_engagement(c_acc_a, 'comment') = 'cap', null);

  -- Teto ZERO e a parada de emergencia: tem de sair cap, nunca spacing.
  perform pg_temp._t19_zera(c_acc_a);
  update public.li_senders set daily_comment_cap = 0 where unipile_account_id = c_acc_a;
  insert into _t19_res values ('11 teto ZERO devolve cap (parada de emergencia), com o uso limpo',
    public.ob_li_reserve_engagement(c_acc_a, 'comment') = 'cap', null);

  -- LEDGER ATRASADO (#67): linha escrita por fora da reserva conta contra o teto.
  perform pg_temp._t19_zera(c_acc_a);
  update public.li_senders set daily_comment_cap = 1 where unipile_account_id = c_acc_a;
  -- Fixture pelo CAMINHO REAL (#77/#115): a linha nasce pelo escritor unico, so que
  -- sem passar pela reserva - que e exatamente o que "ledger atrasado" quer dizer.
  v_r := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','comment','step_id',v_s_com,
                                 'unipile_account_id',c_acc_a,'post_id',c_p1,'post_url','https://x/1'));
  v_id := (v_r->>'engagement_id')::uuid;
  insert into _t19_res values ('12 ledger atrasado: linha gravada por fora da reserva ja consome o teto (greatest)',
    public.ob_li_reserve_engagement(c_acc_a, 'comment') = 'cap', null);

  -- VIRADA DO DIA NO FUSO DA CONTA (#54): a mesma linha, ontem, nao conta.
  delete from public.li_sender_engagement_usage where unipile_account_id = c_acc_a;
  perform public.ob_li_record_engagement(v_id, 'done',
    jsonb_build_object('comment_id','1','comment_text','ontem','comment_language','pt-BR'));
  -- Viajar no tempo e a UNICA coisa que nao passa pelo escritor: done_at e campo que
  -- a funcao carimba, de proposito. O resto da linha veio pelo caminho real.
  update public.ob_li_engagements
     set done_at = ((now() at time zone c_tz)::date - 1 + time '12:00') at time zone c_tz
   where id = v_id;
  v_txt := public.ob_li_reserve_engagement(c_acc_a, 'comment');
  insert into _t19_res values ('13 virada do dia no fuso DA CONTA: o de ontem nao conta hoje (#54)',
    v_txt = 'ok', v_txt);

  -- Cotas independentes por acao.
  perform pg_temp._t19_zera(c_acc_a);
  update public.li_senders set daily_comment_cap = 0, daily_visit_cap = 30
   where unipile_account_id = c_acc_a;
  insert into _t19_res values ('14 zerar o comentario nao afeta a visita: cotas independentes (RF-21)',
    public.ob_li_reserve_engagement(c_acc_a, 'comment') = 'cap'
    and public.ob_li_reserve_engagement(c_acc_a, 'visit') = 'ok', null);

  -- O teto da visita e o daily_visit_cap, NAO o daily_react_cap da rotina v1.
  perform pg_temp._t19_zera(c_acc_a);
  update public.li_senders set daily_visit_cap = 0, daily_react_cap = 80
   where unipile_account_id = c_acc_a;
  insert into _t19_res values ('15 o teto da visita e o daily_visit_cap, nao o daily_react_cap do v1',
    public.ob_li_reserve_engagement(c_acc_a, 'visit') = 'cap', null);

  -- O v1 nao e tocado: nenhuma reserva nova mexeu no balde de reacao da rotina.
  select count(*) into v_n from public.li_senders
   where unipile_account_id = c_acc_a
     and (react_reserved_on is not null or react_reserved_count <> 0);
  insert into _t19_res values ('16 o balde de reacao do v1 (react_reserved_*) segue intocado',
    v_n = 0, v_n::text);

  perform pg_temp._t19_zera(c_acc_a);
  update public.li_senders set daily_visit_cap = 30, daily_step_like_cap = 15, daily_comment_cap = 8
   where unipile_account_id = c_acc_a;
  select count(*) into v_n from unnest(array[
      public.ob_li_reserve_engagement(c_acc_a, 'visit'),
      public.ob_li_reserve_engagement(c_acc_a, 'visit'),
      public.ob_li_reserve_engagement(c_acc_b, 'like'),
      public.ob_li_reserve_engagement('_t19_fantasma', 'comment')]) t(r)
   where t.r not in ('ok','cap','spacing','inactive','not_found');
  insert into _t19_res values ('17 o retorno nunca sai do contrato de cinco valores',
    v_n = 0, v_n::text);
  perform pg_temp._t19_zera(c_acc_a);

  -- ####################### ob_li_record_engagement ##########################

  v_r := public.ob_li_record_engagement(null, 'ready',
    v_base || jsonb_build_object('action','comment','step_id',v_s_com,'post_id',c_p1,
                                 'post_url','https://x/1','comment_text','oi','comment_language','pt-BR'));
  v_id := (v_r->>'engagement_id')::uuid;
  insert into _t19_res values ('18 cria a linha em ready (a criacao tambem passa pelo escritor unico)',
    (v_r->>'created')::boolean and v_r->>'status' = 'ready' and (v_r->>'attempts')::int = 0, v_r::text);

  v_r2 := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','visit','step_id',v_s_vis,'unipile_account_id',c_acc_a));
  v_id2 := (v_r2->>'engagement_id')::uuid;
  insert into _t19_res values ('19 nascer ja em queued conta uma tentativa',
    (v_r2->>'attempts')::int = 1 and v_r2->>'status' = 'queued', v_r2::text);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(null, ''done'', %L::jsonb)',
    (v_base || jsonb_build_object('action','visit','step_id',v_s_vis,'unipile_account_id',c_acc_a))::text));
  insert into _t19_res values ('20 linha nova nunca nasce em done',
    v_txt like '22023/%', v_txt);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(null, ''ready'', %L::jsonb)',
    jsonb_build_object('action','visit','campaign_id',c_camp,'enrollment_id',v_enr,'step_id',v_s_vis)::text));
  insert into _t19_res values ('21 linha nova sem lead_id e recusada com mensagem clara',
    v_txt like '22023/%' and position('lead_id' in v_txt) > 0, v_txt);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''discarded'', ''{"comment_txt":"erro de digitacao"}''::jsonb)', v_id));
  insert into _t19_res values ('22 chave desconhecida no patch LEVANTA erro (nao e ignorada em silencio)',
    v_txt like '22023/%' and position('chave desconhecida' in v_txt) > 0, v_txt);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''done'', ''{"lead_replied_at":"2026-09-16T00:00:00Z"}''::jsonb)', v_id));
  -- Desde a 6.0 (029) as colunas de acompanhamento existem, mas nunca entram por patch: so pelas
  -- transicoes proprias (reply_received e as outras), e a mensagem as nomeia.
  insert into _t19_res values ('23 as chaves de resposta tem mensagem propria: so entram pelas transicoes de acompanhamento (029)',
    v_txt like '22023/%' and position('colunas de acompanhamento' in v_txt) > 0 and position('reply_received' in v_txt) > 0, v_txt);

  v_r := public.ob_li_record_engagement(v_id, 'queued',
    jsonb_build_object('unipile_account_id', c_acc_a));
  insert into _t19_res values ('24 ready -> queued e valido e conta a tentativa',
    v_r->>'status' = 'queued' and (v_r->>'attempts')::int = 1 and not (v_r->>'noop')::boolean, v_r::text);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''ready'', ''{}''::jsonb)', v_id));
  insert into _t19_res values ('25 queued -> ready e transicao invalida e levanta erro',
    v_txt like '22023/%' and position('transicao invalida' in v_txt) > 0, v_txt);

  v_r := public.ob_li_record_engagement(v_id, 'queued', '{}'::jsonb);
  insert into _t19_res values ('26 transicao repetida e NO-OP e nao infla attempts',
    (v_r->>'noop')::boolean and v_r->>'motivo' = 'transicao_repetida', v_r::text);
  select attempts into v_n from public.ob_li_engagements where id = v_id;
  insert into _t19_res values ('27 ... e o contador de tentativas continua em 1', v_n = 1, v_n::text);

  v_r := public.ob_li_record_engagement(v_id, 'requeue', '{}'::jsonb);
  select attempts into v_n from public.ob_li_engagements where id = v_id;
  insert into _t19_res values ('28 requeue NAO e no-op: recolocar na fila soma tentativa',
    not (v_r->>'noop')::boolean and v_n = 2, v_r::text || '/' || v_n);

  v_r := public.ob_li_record_engagement(v_id, 'in_flight', '{}'::jsonb);
  select claimed_at into v_ts from public.ob_li_engagements where id = v_id;
  insert into _t19_res values ('29 in_flight carimba claimed_at (a edge reivindicou a linha)',
    v_ts is not null, coalesce(v_ts::text, '(null)'));

  v_r := public.ob_li_record_engagement(v_id, 'done', jsonb_build_object('comment_id','9001'));
  select done_at into v_ts from public.ob_li_engagements where id = v_id;
  insert into _t19_res values ('30 done carimba done_at e devolve o evento',
    v_ts is not null and v_r->>'event_type' = 'li_post_commented', v_r::text);

  v_r := public.ob_li_record_engagement(v_id, 'done', '{}'::jsonb);
  select done_at into v_ts2 from public.ob_li_engagements where id = v_id;
  insert into _t19_res values ('31 done repetido e no-op e NAO recarimba done_at (o teto conta por ele)',
    (v_r->>'noop')::boolean and v_ts2 = v_ts, v_r::text);

  v_r := public.ob_li_record_engagement(v_id, 'failed', jsonb_build_object('reason','timeout tardio'));
  select status into v_txt from public.ob_li_engagements where id = v_id;
  insert into _t19_res values ('32 done NUNCA e rebaixado: failed depois de done e no-op, nao excecao',
    (v_r->>'noop')::boolean and v_r->>'motivo' = 'done_e_terminal' and v_txt = 'done', v_r::text);

  -- uncertain: o estado que so o comentario tem.
  v_r := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','comment','step_id',v_s_com,'unipile_account_id',c_acc_a,
                                 'post_id',c_p2,'post_url','https://x/2'));
  v_id2 := (v_r->>'engagement_id')::uuid;
  v_r := public.ob_li_record_engagement(v_id2, 'uncertain', jsonb_build_object('reason','timeout apos o envio'));
  insert into _t19_res values ('33 queued -> uncertain grava o evento li_comment_uncertain',
    v_r->>'status' = 'uncertain' and v_r->>'event_type' = 'li_comment_uncertain', v_r::text);

  v_r := public.ob_li_record_engagement(v_id2, 'done',
    jsonb_build_object('comment_id','9002','comment_text','achado pelo reconcile','comment_language','pt-BR'));
  insert into _t19_res values ('34 uncertain -> done e valido (e o reconcile achando o comentario)',
    v_r->>'status' = 'done', v_r::text);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''uncertain'', ''{}''::jsonb)', v_id2));
  insert into _t19_res values ('35 done -> uncertain e no-op (nunca rebaixa), sem erro',
    v_txt = 'SEM_ERRO', v_txt);

  -- Truncagem: um CHECK de logging nunca derruba a prova do ato.
  v_r := public.ob_li_record_engagement(null, 'ready',
    v_base || jsonb_build_object('action','like','step_id',v_s_like,'post_id',c_p3,
                                 'payload', jsonb_build_object('corpo', repeat('k', 3000))));
  v_id2 := (v_r->>'engagement_id')::uuid;
  select payload into v_r2 from public.ob_li_engagements where id = v_id2;
  insert into _t19_res values ('36 payload gigante e TRUNCADO, e a linha sobrevive',
    (v_r2->>'truncated')::boolean and char_length(v_r2::text) <= 2048, v_r2::text);

  -- Eventos: um por transicao que virou ato.
  perform public.ob_li_record_engagement(v_id2, 'queued', jsonb_build_object('unipile_account_id', c_acc_a));
  v_r := public.ob_li_record_engagement(v_id2, 'done', jsonb_build_object('post_url','https://x/3'));
  insert into _t19_res values ('37 curtida concluida gera li_post_liked',
    v_r->>'event_type' = 'li_post_liked', v_r::text);

  -- Amarrado ao engajamento, nao ao `limit 1`: a campanha ja tem mais de um
  -- comentario concluido, e a primeira versao desta asercao leu o do fixture da 13.
  select external_id into v_txt from public.ob_activities
   where campaign_id = c_camp and event_type = 'li_post_commented'
     and payload->>'engagement_id' = v_id::text;
  insert into _t19_res values ('38 o evento do comentario leva o comment_id em external_id e o engagement_id no payload',
    v_txt = '9001', coalesce(v_txt, '(null)'));

  -- A visita da asercao 19 ficou em queued e ainda ocupa a vaga (matricula, passo).
  delete from public.ob_li_engagements where action = 'visit' and enrollment_id = v_enr;
  v_r := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','visit','step_id',v_s_vis,'unipile_account_id',c_acc_a));
  v_r := public.ob_li_record_engagement((v_r->>'engagement_id')::uuid, 'done', '{}'::jsonb);
  insert into _t19_res values ('39 visita concluida gera li_profile_visited',
    v_r->>'event_type' = 'li_profile_visited', v_r::text);

  v_r := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','like','step_id',v_s_like,'unipile_account_id',c_acc_a,'post_id',c_p4));
  v_r := public.ob_li_record_engagement((v_r->>'engagement_id')::uuid, 'failed',
    jsonb_build_object('reason','conta indisponivel'));
  insert into _t19_res values ('40 falha gera li_engage_failed',
    v_r->>'event_type' = 'li_engage_failed', v_r::text);

  v_r := public.ob_li_record_engagement(null, 'skipped',
    v_base || jsonb_build_object('action','comment','step_id',v_s_com,'family','opt_out',
                                 'reason','li_engage:opt_out'));
  v_r2 := public.ob_li_record_engagement(null, 'discarded',
    v_base || jsonb_build_object('action','comment','step_id',v_s_com,'post_id',c_p5,
                                 'family','tema_sensivel','reason','luto'));
  insert into _t19_res values ('41 ready/queued/skipped/discarded NAO geram evento em ob_activities',
    v_r->>'event_type' is null and v_r2->>'event_type' is null
    and v_r->>'activity_id' is null, v_r::text);

  -- ================= INVENTARIO DOS LEITORES DE ob_activities ===============
  select count(*) into v_n from public.ob_activities
   where campaign_id = c_camp
     and event_type in ('li_profile_visited','li_post_liked','li_post_commented',
                        'li_comment_uncertain','li_engage_failed');
  insert into _t19_res values ('42 os cinco eventos novos existem mesmo em ob_activities',
    v_n >= 5, v_n::text);

  -- 028 (tarefa 5.0): os passos CONCLUIDOS contam como envio; incerto e falha nao. Os
  -- concluidos vao para 2 dias atras e o resto fica em now(): se incerto ou falha
  -- contassem, last_dispatch_at seria now().
  update public.ob_activities set created_at = now() - interval '2 days'
   where campaign_id = c_camp
     and event_type in ('li_profile_visited','li_post_liked','li_post_commented');
  select (h.last_dispatch_at = now() - interval '2 days' and h.last_activity_at = now()) into v_b
    from public.ob_campaign_health h where h.campaign_id = c_camp;
  insert into _t19_res values ('43 ob_campaign_health conta so os tres passos CONCLUIDOS como envio (028), nunca incerto nem falha',
    coalesce(v_b, false), coalesce(v_b::text, '(sem linha)'));

  select (f.total_emailed = 0 and f.total_replied = 0 and f.total_opened = 0) into v_b
    from public.ob_campaign_funnel f where f.campaign_id = c_camp;
  insert into _t19_res values ('44 nenhum leitor conta os eventos novos como resposta (funil e supressao do v1)',
    coalesce(v_b, false)
    and (select count(*) from public.ob_eng_lead_suppression(array[c_lead])) = 0,
    coalesce(v_b::text, '(sem linha)'));

  -- ===================== PLACAR, com guarda (#48) ===========================
  -- ========== C1/M1/M2: a vaga nao pode ser contornada pelo patch ===========
  -- As quatro vagas sao indices unicos PARCIAIS cujo predicado usa `action`,
  -- `unipile_account_id` e `post_id`. Enquanto o patch podia trocar qualquer um
  -- deles, a linha SAIA do indice sem ninguem apagar nada, e o RF-27 furava.
  perform pg_temp._t19_zera(c_acc_a);
  v_r := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','comment','step_id',v_s_com,'unipile_account_id',c_acc_a,
                                 'post_id',c_p6,'post_url','https://x/6'));
  v_id := (v_r->>'engagement_id')::uuid;

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''in_flight'', ''{"action":"like"}''::jsonb)', v_id));
  insert into _t19_res values ('45 trocar a ACAO e recusado: tiraria o comentario da vaga (C1)',
    v_txt like '22023/%' and position('predicado da vaga' in v_txt) > 0, v_txt);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''in_flight'', %L::jsonb)', v_id,
    jsonb_build_object('unipile_account_id', c_acc_b)::text));
  insert into _t19_res values ('46 trocar a CONTA depois de definida e recusado (C1)',
    v_txt like '22023/%' and position('a conta nao muda' in v_txt) > 0, v_txt);

  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''in_flight'', %L::jsonb)', v_id,
    jsonb_build_object('post_id', c_p7)::text));
  insert into _t19_res values ('47 trocar a PUBLICACAO depois de definida e recusado: post novo e LINHA nova (C1)',
    v_txt like '22023/%' and position('a publicacao nao muda' in v_txt) > 0, v_txt);

  -- Reenviar o MESMO valor tem de passar: a edge pode repetir o corpo inteiro.
  v_r := public.ob_li_record_engagement(v_id, 'in_flight',
    jsonb_build_object('action','comment','unipile_account_id',c_acc_a,'post_id',c_p6));
  insert into _t19_res values ('48 reenviar os MESMOS valores passa (imutavel nao e ilegivel)',
    v_r->>'status' = 'in_flight' and not (v_r->>'noop')::boolean, v_r::text);

  -- M1: depois da reserva, o comentario nao sai da vaga por discarded/skipped -
  -- e justamente o caso em que ninguem sabe se o POST saiu. A curtida pode.
  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''discarded'', %L::jsonb)', v_id,
    jsonb_build_object('family','contexto_post','reason','desisti')::text));
  v_r2 := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','like','step_id',v_s_like,'unipile_account_id',c_acc_a,'post_id',c_p7));
  v_r2 := public.ob_li_record_engagement((v_r2->>'engagement_id')::uuid, 'discarded',
    jsonb_build_object('family','contexto_post','reason','post velho'));
  insert into _t19_res values ('49 comentario ja disparado NAO vira discarded (M1); curtida vira',
    v_txt like '22023/%' and v_r2->>'status' = 'discarded', v_txt);

  -- uncertain so para comentario, e o no-op avisa que descartou o patch (M2).
  v_r := public.ob_li_record_engagement(null, 'queued',
    v_base || jsonb_build_object('action','like','step_id',v_s_like,'unipile_account_id',c_acc_a,'post_id',c_p8));
  v_id2 := (v_r->>'engagement_id')::uuid;
  v_txt := pg_temp._t19_erro(format(
    'select public.ob_li_record_engagement(%L, ''uncertain'', ''{}''::jsonb)', v_id2));
  v_r2 := public.ob_li_record_engagement(v_id2, 'queued', jsonb_build_object('reason','de novo'));
  insert into _t19_res values
    ('50 uncertain so existe para comentario, e o no-op AVISA que ignorou o patch (M2)',
     v_txt like '22023/%' and position('so existe para comentario' in v_txt) > 0
     and (v_r2->>'noop')::boolean and (v_r2->>'patch_ignorado')::boolean,
     v_txt || ' | ' || v_r2::text);

  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _t19_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t19_res where not ok;
  raise exception E'PLACAR 019 (reserva de cota e ritmo, escritor unico do ledger): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
