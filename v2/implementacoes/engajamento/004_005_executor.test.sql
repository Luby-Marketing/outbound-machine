-- =============================================================================
-- Testes da tarefa 3.0 - ob_eng_events + ob_eng_record_action (executor)
--
-- Cobre o que o executor react/unreact depende no banco: escrita atomica do
-- ledger, idempotencia por (target_id, post_id), contador por lead, sentinela
-- de erro do target, log append-only, RLS/grants e o caminho LGPD.
-- A parte HTTP (chamada ao Unipile) NAO da para testar daqui - fica no teste
-- real com conta autorizada, registrado no 3_task.md.
--
-- Roda no proprio banco. Cria cenario sintetico e APAGA tudo no fim, inclusive
-- se abortar no meio. Nao altera linha real de ob_leads/li_senders.
-- Uso: colar inteiro em execute_sql (projeto pbvjsixlqnuzcnqahbxu).
--
-- Mesmas armadilhas da suite da 2.0:
--  * expect_fail exige o SQLSTATE (23505 unique · 23503 FK · 23514 check ·
--    22023 parametro invalido). "when others" faz erro de digitacao passar.
--  * has_table_privilege() e a fonte de verdade de grant, nunca
--    information_schema.role_table_grants.
-- =============================================================================

create temp table if not exists _eng3_rep (n int, teste text, resultado text);
truncate _eng3_rep;

create or replace function pg_temp.expect_fail(p_n int, p_name text, p_sql text, p_state text)
returns void language plpgsql as $f$
begin
  begin
    execute p_sql;
    insert into _eng3_rep values (p_n, p_name, 'FALHOU - aceitou o que deveria rejeitar');
  exception when others then
    insert into _eng3_rep values (p_n, p_name,
      case when sqlstate = p_state
           then 'OK - rejeitado ' || sqlstate
           else 'FALHOU - esperava SQLSTATE ' || p_state || ', veio ' || sqlstate
                || ' (' || left(sqlerrm, 45) || ')' end);
  end;
end $f$;

create or replace function pg_temp.chk(p_n int, p_name text, p_actual text, p_expected text)
returns void language plpgsql as $f$
begin
  insert into _eng3_rep values (p_n, p_name,
    case when p_actual is not distinct from p_expected
         then 'OK - ' || coalesce(p_actual, 'null')
         else 'FALHOU - esperado ' || coalesce(p_expected,'null') || ', veio ' || coalesce(p_actual,'null')
    end);
end $f$;

do $t$
declare
  v_acc   text;
  v_tz    text;
  v_rot   uuid;
  v_rot2  uuid;
  v_l1 uuid; v_l2 uuid;
  v_t1 uuid; v_t2 uuid;
  v_a1 uuid; v_a2 uuid;
  v_res   jsonb;
  v_n     int;
  v_ts    timestamptz;
begin
  -- conta BR (fuso diferente do fallback de Nova York, para provar que a RPC
  -- usa o fuso do mercado DA CONTA e nao o default)
  select s.unipile_account_id, coalesce(mc.business_tz,'America/New_York')
    into v_acc, v_tz
    from public.li_senders s
    left join public.li_market_config mc on mc.market = lower(s.market)
   where lower(s.market) = 'br'
   order by s.unipile_account_id limit 1;

  -- ------------------------------------------------------------------ cenario
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng3 1','https://linkedin.com/in/_eng3_test_1','ACME') returning id into v_l1;
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng3 2','https://linkedin.com/in/_eng3_test_2','ACME') returning id into v_l2;

  insert into public.ob_eng_routines (name, duration_days, market, starts_at)
  values ('_eng3_test_rotina', 5, 'br', now() - interval '2 hours') returning id into v_rot;
  insert into public.ob_eng_routines (name, duration_days, market, starts_at)
  values ('_eng3_test_rotina_2', 5, 'br', now() - interval '2 hours') returning id into v_rot2;

  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rot, v_acc);
  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rot2, v_acc);

  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_rot, v_l1, v_acc) returning id into v_t1;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_rot, v_l2, v_acc) returning id into v_t2;

  -- ============================================================ 1) sucesso base
  v_res := public.ob_eng_record_action(
    v_rot, v_t1, v_l1, v_acc, 'urn:li:activity:1001', 'reacted',
    'linkedin_like', 'https://www.linkedin.com/feed/update/1001', null,
    null, null, null, null, jsonb_build_object('api','v1','http',201));
  v_a1 := (v_res->>'action_id')::uuid;

  perform pg_temp.chk(1, 'react grava ledger como reacted',
    (select status from public.ob_eng_actions where id = v_a1), 'reacted');
  perform pg_temp.chk(2, 'reacted_at preenchido',
    (select (reacted_at is not null)::text from public.ob_eng_actions where id = v_a1), 'true');
  perform pg_temp.chk(3, 'conta e tipo gravados (exigencia do CHECK de completude)',
    (select (unipile_account_id = v_acc and reaction_type = 'linkedin_like')::text
       from public.ob_eng_actions where id = v_a1), 'true');
  perform pg_temp.chk(4, 'contou no teto por lead', v_res->>'counted', 'true');
  perform pg_temp.chk(5, 'reactions_done do target = 1',
    (select reactions_done::text from public.ob_eng_targets where id = v_t1), '1');
  perform pg_temp.chk(6, 'last_reacted_on no fuso do mercado da conta',
    (select last_reacted_on::text from public.ob_eng_targets where id = v_t1),
    ((now() at time zone v_tz)::date)::text);
  perform pg_temp.chk(7, 'RPC devolveu o fuso da conta (nao o fallback NY)', v_res->>'business_tz', v_tz);
  perform pg_temp.chk(8, 'evento li_post_reacted gravado',
    (select event_type from public.ob_eng_events where action_id = v_a1), 'li_post_reacted');

  -- ====================================================== 2) IDEMPOTENCIA (RF)
  -- Reagir 2x no MESMO post: mesma linha, sem 2a contagem.
  v_res := public.ob_eng_record_action(
    v_rot, v_t1, v_l1, v_acc, 'urn:li:activity:1001', 'reacted', 'linkedin_like');

  perform pg_temp.chk(9, 'mesmo post nao cria 2a linha no ledger',
    (select count(*)::text from public.ob_eng_actions
      where target_id = v_t1 and post_id = 'urn:li:activity:1001'), '1');
  perform pg_temp.chk(10, 'idempotencia devolve a MESMA action_id', v_res->>'action_id', v_a1::text);
  perform pg_temp.chk(11, '2a vez nao conta de novo no teto', v_res->>'counted', 'false');
  perform pg_temp.chk(12, 'reactions_done continua 1',
    (select reactions_done::text from public.ob_eng_targets where id = v_t1), '1');

  -- o UNIQUE continua sendo o guarda de verdade
  perform pg_temp.expect_fail(13, 'INSERT direto duplicando (target_id, post_id)',
    format($q$insert into public.ob_eng_actions
              (routine_id,target_id,lead_id,unipile_account_id,post_id,reaction_type,status,reacted_at)
              values (%L,%L,%L,%L,'urn:li:activity:1001','linkedin_like','reacted',now())$q$,
           v_rot, v_t1, v_l1, v_acc), '23505');

  -- ============================================== 3) falha -> sucesso (retry)
  v_res := public.ob_eng_record_action(
    v_rot, v_t2, v_l2, v_acc, 'urn:li:activity:2001', 'failed',
    'linkedin_like', null, null, 'react 503 [transient]', 'account_unavailable');
  v_a2 := (v_res->>'action_id')::uuid;

  perform pg_temp.chk(14, 'falha grava status failed',
    (select status from public.ob_eng_actions where id = v_a2), 'failed');
  perform pg_temp.chk(15, 'falha nao conta no teto',
    (select reactions_done::text from public.ob_eng_targets where id = v_t2), '0');
  perform pg_temp.chk(16, 'sentinela de erro no target (RF-15)',
    (select error_reason from public.ob_eng_targets where id = v_t2), 'account_unavailable');
  perform pg_temp.chk(17, 'evento li_react_failed gravado',
    (select event_type from public.ob_eng_events where action_id = v_a2), 'li_react_failed');

  v_res := public.ob_eng_record_action(
    v_rot, v_t2, v_l2, v_acc, 'urn:li:activity:2001', 'reacted', 'linkedin_like');

  perform pg_temp.chk(18, 'retry vira reacted na MESMA linha', v_res->>'action_id', v_a2::text);
  perform pg_temp.chk(19, 'retry conta no teto', v_res->>'counted', 'true');
  perform pg_temp.chk(20, 'sucesso limpa error_reason do ledger',
    (select coalesce(error_reason,'<null>') from public.ob_eng_actions where id = v_a2), '<null>');
  perform pg_temp.chk(21, 'sucesso LIMPA a sentinela do target (contrato #4)',
    (select coalesce(error_reason,'<null>') from public.ob_eng_targets where id = v_t2), '<null>');
  perform pg_temp.chk(22, 'historico da falha SOBREVIVE no log append-only',
    (select count(*)::text from public.ob_eng_events
      where action_id = v_a2 and event_type = 'li_react_failed'), '1');

  -- ================================ 4) NUNCA rebaixar uma reacao viva
  select reacted_at into v_ts from public.ob_eng_actions where id = v_a1;
  v_res := public.ob_eng_record_action(
    v_rot, v_t1, v_l1, v_acc, 'urn:li:activity:1001', 'failed',
    'linkedin_like', null, null, 'react 500 [transient]');

  perform pg_temp.chk(23, 'failed depois de reacted NAO rebaixa o status',
    (select status from public.ob_eng_actions where id = v_a1), 'reacted');
  perform pg_temp.chk(24, 'reacted_at original preservado',
    (select (reacted_at = v_ts)::text from public.ob_eng_actions where id = v_a1), 'true');

  -- ================================================================ 5) undo
  v_res := public.ob_eng_record_action(
    v_rot, v_t1, v_l1, v_acc, 'urn:li:activity:1001', 'undone', 'linkedin_like');

  perform pg_temp.chk(25, 'undo marca undone',
    (select status from public.ob_eng_actions where id = v_a1), 'undone');
  perform pg_temp.chk(26, 'undone_at preenchido',
    (select (undone_at is not null)::text from public.ob_eng_actions where id = v_a1), 'true');
  perform pg_temp.chk(27, 'undo PRESERVA reacted_at (CHECK exige, e o teto conta por ele)',
    (select (reacted_at = v_ts)::text from public.ob_eng_actions where id = v_a1), 'true');
  perform pg_temp.chk(28, 'undo nao devolve cota do teto por lead',
    (select reactions_done::text from public.ob_eng_targets where id = v_t1), '1');
  perform pg_temp.chk(29, 'evento li_reaction_undone gravado',
    (select count(*)::text from public.ob_eng_events
      where action_id = v_a1 and event_type = 'li_reaction_undone'), '1');

  -- undo idempotente
  v_res := public.ob_eng_record_action(
    v_rot, v_t1, v_l1, v_acc, 'urn:li:activity:1001', 'undone', 'linkedin_like');
  perform pg_temp.chk(30, 'undo repetido continua undone e na mesma linha',
    (select status from public.ob_eng_actions where id = (v_res->>'action_id')::uuid), 'undone');

  -- ================================================ 6) posts distintos contam
  perform public.ob_eng_record_action(
    v_rot, v_t2, v_l2, v_acc, 'urn:li:activity:2002', 'reacted', 'linkedin_like');
  perform pg_temp.chk(31, 'post diferente incrementa reactions_done',
    (select reactions_done::text from public.ob_eng_targets where id = v_t2), '2');

  -- =========================================================== 7) screened_out
  v_res := public.ob_eng_record_action(
    v_rot, v_t2, v_l2, v_acc, 'urn:li:activity:2003', 'screened_out',
    'linkedin_like', null, 'post promocional', null, null, false, 'conteudo comercial');
  perform pg_temp.chk(32, 'screened_out grava no ledger',
    (select status from public.ob_eng_actions where id = (v_res->>'action_id')::uuid), 'screened_out');
  perform pg_temp.chk(33, 'screened_out nao conta no teto',
    (select reactions_done::text from public.ob_eng_targets where id = v_t2), '2');
  perform pg_temp.chk(34, 'evento li_post_screened gravado',
    (select event_type from public.ob_eng_events
      where action_id = (v_res->>'action_id')::uuid), 'li_post_screened');
  perform pg_temp.chk(35, 'screen_safe/screen_reason preservados',
    (select (screen_safe = false and screen_reason = 'conteudo comercial')::text
       from public.ob_eng_actions where id = (v_res->>'action_id')::uuid), 'true');

  -- ================================================= 8) validacao de parametro
  perform pg_temp.expect_fail(36, 'p_outcome invalido e rejeitado',
    format($q$select public.ob_eng_record_action(%L,%L,%L,%L,'urn:li:activity:9','curtiu')$q$,
           v_rot, v_t1, v_l1, v_acc), '22023');

  -- ========================================== 9) constraints de ob_eng_events
  perform pg_temp.expect_fail(37, 'event_type fora da lista',
    format($q$insert into public.ob_eng_events (routine_id,target_id,lead_id,event_type)
              values (%L,%L,%L,'li_post_curtido')$q$, v_rot, v_t1, v_l1), '23514');

  perform pg_temp.expect_fail(38, 'payload acima de 2048 chars (LGPD)',
    format($q$insert into public.ob_eng_events (routine_id,target_id,lead_id,event_type,payload)
              values (%L,%L,%L,'li_post_reacted', jsonb_build_object('t', repeat('x', 2100)))$q$,
           v_rot, v_t1, v_l1), '23514');

  perform pg_temp.expect_fail(39, 'evento apontando para target de OUTRA rotina',
    format($q$insert into public.ob_eng_events (routine_id,target_id,lead_id,event_type)
              values (%L,%L,%L,'li_post_reacted')$q$, v_rot2, v_t1, v_l1), '23503');

  perform pg_temp.expect_fail(40, 'evento com lead que nao e o do target',
    format($q$insert into public.ob_eng_events (routine_id,target_id,lead_id,event_type)
              values (%L,%L,%L,'li_post_reacted')$q$, v_rot, v_t1, v_l2), '23503');

  perform pg_temp.expect_fail(41, 'evento com conta inexistente em li_senders',
    format($q$insert into public.ob_eng_events (routine_id,target_id,lead_id,event_type,unipile_account_id)
              values (%L,%L,%L,'li_post_reacted','conta_que_nao_existe')$q$,
           v_rot, v_t1, v_l1), '23503');

  -- ================================================ 10) append-only de verdade
  perform pg_temp.chk(42, 'ob_eng_events NAO tem updated_at (e append-only)',
    (select count(*)::text from information_schema.columns
      where table_schema='public' and table_name='ob_eng_events' and column_name='updated_at'), '0');
  perform pg_temp.chk(43, 'ob_eng_events NAO tem trigger de moddatetime',
    (select count(*)::text from pg_trigger
      where tgrelid = 'public.ob_eng_events'::regclass and not tgisinternal), '0');

  -- ============================================================ 11) RLS/grants
  perform pg_temp.chk(44, 'RLS ligada em ob_eng_events',
    (select relrowsecurity::text from pg_class where oid='public.ob_eng_events'::regclass), 'true');
  perform pg_temp.chk(45, 'anon sem NENHUM privilegio (inclusive TRUNCATE, que ignora RLS)',
    (select bool_or(has_table_privilege('anon','public.ob_eng_events',p))::text
       from unnest(array['SELECT','INSERT','UPDATE','DELETE','TRUNCATE']) p), 'false');
  perform pg_temp.chk(46, 'authenticated so com SELECT',
    (select (has_table_privilege('authenticated','public.ob_eng_events','SELECT')
         and not has_table_privilege('authenticated','public.ob_eng_events','INSERT')
         and not has_table_privilege('authenticated','public.ob_eng_events','UPDATE')
         and not has_table_privilege('authenticated','public.ob_eng_events','DELETE')
         and not has_table_privilege('authenticated','public.ob_eng_events','TRUNCATE'))::text), 'true');
  perform pg_temp.chk(47, 'RPC nao executavel por anon/authenticated',
    (select (has_function_privilege('anon', p.oid, 'EXECUTE')
          or has_function_privilege('authenticated', p.oid, 'EXECUTE'))::text
       from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.proname='ob_eng_record_action'), 'false');
  perform pg_temp.chk(48, 'RPC e SECURITY DEFINER com search_path fixo',
    (select (p.prosecdef and p.proconfig is not null)::text
       from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='public' and p.proname='ob_eng_record_action'), 'true');

  -- ===================================== 12) teto diario conta reacted+undone
  select count(*) into v_n from public.ob_eng_actions y
   where y.unipile_account_id = v_acc and y.status in ('reacted','undone')
     and y.reacted_at is not null
     and (y.reacted_at at time zone v_tz)::date = (now() at time zone v_tz)::date;
  perform pg_temp.chk(49, 'as 3 acoes do teste entram no uso do dia da conta',
    (v_n >= 3)::text, 'true');

  -- ===================================== 13) LGPD: erasure do lead leva tudo
  select count(*) into v_n from public.ob_eng_events where lead_id = v_l1;
  perform pg_temp.chk(50, 'lead 1 tem eventos antes da erasure', (v_n > 0)::text, 'true');

  delete from public.ob_leads where id = v_l1;

  perform pg_temp.chk(51, 'erasure do lead apaga os eventos dele',
    (select count(*)::text from public.ob_eng_events where lead_id = v_l1), '0');
  perform pg_temp.chk(52, 'erasure do lead apaga o ledger dele',
    (select count(*)::text from public.ob_eng_actions where lead_id = v_l1), '0');
  perform pg_temp.chk(53, 'erasure do lead apaga o target dele',
    (select count(*)::text from public.ob_eng_targets where lead_id = v_l1), '0');
  perform pg_temp.chk(54, 'lead 2 (nao apagado) mantem o historico',
    (select (count(*) > 0)::text from public.ob_eng_events where lead_id = v_l2), 'true');

  -- ============================== 14) invariantes acrescentadas pelo review (v2)
  -- M-4: undone sem reacao registrada fabricava reacted_at -> consumia cap e
  -- bloqueava o react daquele post para sempre.
  perform pg_temp.expect_fail(58, 'RPC recusa undone sem reacao registrada (M-4)',
    format($q$select public.ob_eng_record_action(%L,%L,%L,%L,'urn:li:activity:9999','undone','linkedin_like')$q$,
           v_rot, v_t2, v_l2, v_acc), '22023');

  -- M-3: o CHECK de tamanho do payload (log) nao pode derrubar o ledger.
  v_res := public.ob_eng_record_action(
    v_rot, v_t2, v_l2, v_acc, 'urn:li:activity:2004', 'failed',
    'linkedin_like', null, null, 'erro gigante', null, null, null,
    jsonb_build_object('ruido', repeat('x', 3000)));
  perform pg_temp.chk(59, 'payload gigante nao aborta: ledger gravado (M-3)',
    (select status from public.ob_eng_actions where id = (v_res->>'action_id')::uuid), 'failed');
  perform pg_temp.chk(60, 'payload gigante foi truncado no evento (M-3)',
    (select (payload->>'truncated') from public.ob_eng_events
      where action_id = (v_res->>'action_id')::uuid), 'true');

  -- M-1: contador derivado do ledger, nao incrementado.
  perform pg_temp.chk(61, 'reactions_done == count do ledger (M-1)',
    (select reactions_done::text from public.ob_eng_targets where id = v_t2),
    (select count(*)::text from public.ob_eng_actions
      where target_id = v_t2 and status in ('reacted','undone')));

  -- ==================================================================== limpeza
  delete from public.ob_eng_events   where routine_id in (v_rot, v_rot2);
  delete from public.ob_eng_actions  where routine_id in (v_rot, v_rot2);
  delete from public.ob_eng_targets  where routine_id in (v_rot, v_rot2);
  delete from public.ob_eng_accounts where routine_id in (v_rot, v_rot2);
  delete from public.ob_eng_routines where id in (v_rot, v_rot2);
  delete from public.ob_leads where id in (v_l1, v_l2);

  perform pg_temp.chk(55, 'sem residuo: rotinas de teste apagadas',
    (select count(*)::text from public.ob_eng_routines where name like '\_eng3\_test%'), '0');
  perform pg_temp.chk(56, 'sem residuo: leads de teste apagados',
    (select count(*)::text from public.ob_leads where linkedin_url like '%\_eng3\_test%'), '0');
  perform pg_temp.chk(62, 'sem residuo: eventos de teste apagados',
    (select count(*)::text from public.ob_eng_events where post_id like 'urn:li:activity:1%'
        or post_id like 'urn:li:activity:2%'), '0');

exception when others then
  -- limpeza tambem no caminho de erro, para nao deixar lixo em producao
  begin
    delete from public.ob_eng_events   where routine_id in (v_rot, v_rot2);
    delete from public.ob_eng_actions  where routine_id in (v_rot, v_rot2);
    delete from public.ob_eng_targets  where routine_id in (v_rot, v_rot2);
    delete from public.ob_eng_accounts where routine_id in (v_rot, v_rot2);
    delete from public.ob_eng_routines where id in (v_rot, v_rot2);
    delete from public.ob_leads where id in (v_l1, v_l2);
  exception when others then null;
  end;
  insert into _eng3_rep values (999, 'SUITE ABORTOU', sqlstate || ' ' || sqlerrm);
end $t$;

select n, teste, resultado from _eng3_rep order by n;
