-- =============================================================================
-- Testes de schema/constraint do subsistema ob_eng_*  |  Tarefa 2.0
--
-- Roda no proprio banco (nao ha runner local): cria um cenario sintetico,
-- confere constraints/defaults/RLS e os calculos da view ob_eng_health, e no
-- fim APAGA tudo o que criou - inclusive se abortar no meio (bloco EXCEPTION).
-- Nao altera nenhuma linha real de ob_leads/li_senders (os senders sao apenas
-- referenciados por FK).
--
-- Uso: colar inteiro em execute_sql (projeto pbvjsixlqnuzcnqahbxu).
-- Saida: uma linha por teste, com PASS / FAIL.
--
-- Notas de quem escreve teste aqui:
--  * expect_fail exige o SQLSTATE esperado. Capturar "when others" faz um erro
--    de digitacao passar por "constraint funcionou".
--    23505 unique · 23503 FK · 23514 check · 42501 privilegio
--  * moddatetime grava now() = horario da TRANSACAO. Comparar updated_at antes/
--    depois no mesmo bloco NUNCA acusa diferenca; o teste certo forca uma data
--    antiga e prova que o trigger a sobrescreveu.
--  * intervalos em HORAS, nao dias: '3 days' em timestamptz e calendar-aware e
--    a suite quebraria sozinha na semana de mudanca de horario de verao.
--  * used_today conta o dia inteiro da conta em TODAS as rotinas: a assercao e
--    relativa a um baseline medido antes, nunca a um numero fixo.
--  * post_id TEM de ser urn:li:% desde a 4.0 (CHECK ob_eng_actions_post_id_urn_check,
--    contrato #27). Esta suite gravava 'post_1' e ABORTAVA inteira com 23514 - achado
--    ao reexecutar as suites na 10.0. E o id curto era pior que o aborto: as asercoes
--    47-52 esperam 23514 de OUTRO CHECK (tamanho do resumo, reacted_at, conta, tipo,
--    undone) e passariam pelo motivo errado. Todo post_id aqui e urn:li:activity:.
-- =============================================================================

create temp table if not exists _eng_rep (n int, teste text, resultado text);
truncate _eng_rep;

-- helper: o comando tem de ser rejeitado COM O SQLSTATE ESPERADO e, quando p_constraint
-- vem preenchido, pela CONSTRAINT esperada. 23514 e o mesmo SQLSTATE para todo CHECK: sem o
-- nome, um CHECK disparando no lugar de outro passa por verde (review da 10.0, M2; #109).
-- O drop evita a sobrecarga ambigua se a sessao ainda tiver a versao de 4 argumentos.
drop function if exists pg_temp.expect_fail(int, text, text, text);
create or replace function pg_temp.expect_fail(p_n int, p_name text, p_sql text, p_state text,
                                               p_constraint text default null)
returns void language plpgsql as $f$
declare v_con text;
begin
  begin
    execute p_sql;
    insert into _eng_rep values (p_n, p_name, 'FALHOU - aceitou o que deveria rejeitar');
  exception when others then
    get stacked diagnostics v_con = constraint_name;
    insert into _eng_rep values (p_n, p_name,
      case when sqlstate <> p_state
           then 'FALHOU - esperava SQLSTATE ' || p_state || ', veio ' || sqlstate
                || ' (' || left(sqlerrm, 45) || ')'
           when p_constraint is not null and v_con is distinct from p_constraint
           then 'FALHOU - esperava ' || p_constraint || ', disparou ' || coalesce(v_con, '?')
           else 'OK - rejeitado ' || sqlstate || coalesce(' ' || v_con, '') end);
  end;
end $f$;

-- helper: valor observado tem de bater com o esperado
create or replace function pg_temp.chk(p_n int, p_name text, p_actual text, p_expected text)
returns void language plpgsql as $f$
begin
  insert into _eng_rep values (p_n, p_name,
    case when p_actual is not distinct from p_expected
         then 'OK - ' || coalesce(p_actual, 'null')
         else 'FALHOU - esperado ' || coalesce(p_expected,'null') || ', veio ' || coalesce(p_actual,'null')
    end);
end $f$;

do $t$
declare
  v_acc_a  text;
  v_acc_b  text;
  v_rot    uuid;
  v_l1 uuid; v_l2 uuid; v_l3 uuid; v_l4 uuid; v_l5 uuid;
  v_t1 uuid; v_t2 uuid; v_t3 uuid; v_t4 uuid; v_t5 uuid;
  v_start  timestamptz := now() - interval '48 hours';
  v_starts timestamptz;
  v_ends   timestamptz;
  v_upd    timestamptz;
  v_base   int;
  v_n      int;
  r        record;
begin
  select unipile_account_id into v_acc_a from public.li_senders order by unipile_account_id limit 1;
  select unipile_account_id into v_acc_b from public.li_senders order by unipile_account_id offset 1 limit 1;

  -- baseline do uso de hoje da conta A (o teto e global por conta)
  select count(*) into v_base from public.ob_eng_actions y
   where y.unipile_account_id = v_acc_a and y.status in ('reacted','undone')
     and y.reacted_at is not null
     and (y.reacted_at at time zone 'America/New_York')::date
       = (now()        at time zone 'America/New_York')::date;

  -- ------------------------------------------------------------------ cenario
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng 1','https://linkedin.com/in/_eng_test_1','ACME') returning id into v_l1;
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng 2','https://linkedin.com/in/_eng_test_2','ACME') returning id into v_l2;
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng 3','https://linkedin.com/in/_eng_test_3','ACME') returning id into v_l3;
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng 4','https://linkedin.com/in/_eng_test_4','ACME') returning id into v_l4;
  insert into public.ob_leads (first_name, last_name, linkedin_url, company)
  values ('Teste','Eng 5','https://linkedin.com/in/_eng_test_5','ACME') returning id into v_l5;

  -- rotina criada SO com os campos obrigatorios: prova os defaults
  insert into public.ob_eng_routines (name, duration_days) values ('_eng_test_rotina', 5)
  returning id into v_rot;

  select status, reaction_type, screen_enabled, max_per_lead, max_per_lead_per_day,
         backfill_recent, market, ends_at
    into r from public.ob_eng_routines where id = v_rot;

  perform pg_temp.chk(1,  'default ob_eng_routines.status',               r.status,                     'paused');
  perform pg_temp.chk(2,  'default ob_eng_routines.reaction_type',        r.reaction_type,              'linkedin_like');
  perform pg_temp.chk(3,  'default ob_eng_routines.screen_enabled (ON)',  r.screen_enabled::text,       'true');
  perform pg_temp.chk(4,  'default ob_eng_routines.max_per_lead',         r.max_per_lead::text,         '3');
  perform pg_temp.chk(5,  'default ob_eng_routines.max_per_lead_per_day', r.max_per_lead_per_day::text, '1');
  perform pg_temp.chk(6,  'default ob_eng_routines.backfill_recent',      r.backfill_recent::text,      '1');
  perform pg_temp.chk(7,  'default ob_eng_routines.market',               r.market,                     'us');
  perform pg_temp.chk(8,  'sem starts_at, ends_at fica null',             coalesce(r.ends_at::text,'null'), 'null');

  -- M4: ends_at e DERIVADO de starts_at + duration_days (nao se grava a mao)
  update public.ob_eng_routines set starts_at = v_start, status = 'active' where id = v_rot;
  select starts_at, ends_at into v_starts, v_ends from public.ob_eng_routines where id = v_rot;
  perform pg_temp.chk(9, 'ends_at derivado = starts_at + duration_days',
    (v_ends = v_starts + interval '5 days')::text, 'true');

  update public.ob_eng_routines set ends_at = v_start + interval '1 hour' where id = v_rot;
  select ends_at into v_ends from public.ob_eng_routines where id = v_rot;
  perform pg_temp.chk(10, 'gravar ends_at a mao nao muda nada (trigger reescreve)',
    (v_ends = v_starts + interval '5 days')::text, 'true');

  update public.ob_eng_routines set duration_days = 10 where id = v_rot;
  select ends_at into v_ends from public.ob_eng_routines where id = v_rot;
  perform pg_temp.chk(11, 'RF-12: editar a duracao recalcula ends_at',
    (v_ends = v_starts + interval '10 days')::text, 'true');
  update public.ob_eng_routines set duration_days = 5 where id = v_rot;
  select ends_at into v_ends from public.ob_eng_routines where id = v_rot;

  insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (v_rot, v_acc_a);
  insert into public.ob_eng_accounts (routine_id, unipile_account_id, is_active, removed_at)
  values (v_rot, v_acc_b, false, now());

  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_rot, v_l1, v_acc_a) returning id into v_t1;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, error_reason)
  values (v_rot, v_l2, v_acc_a, 'no_posts') returning id into v_t2;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, status, error_reason)
  values (v_rot, v_l3, v_acc_a, 'no_profile', 'profile_not_found') returning id into v_t3;
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id, status)
  values (v_rot, v_l4, v_acc_a, 'stopped') returning id into v_t4;

  select status, reactions_done, next_poll_at, locked_at
    into r from public.ob_eng_targets where id = v_t1;
  perform pg_temp.chk(12, 'default ob_eng_targets.status',         r.status,               'active');
  perform pg_temp.chk(13, 'default ob_eng_targets.reactions_done', r.reactions_done::text, '0');
  perform pg_temp.chk(14, 'default ob_eng_targets.next_poll_at = agora (entra na fila ja)',
    (r.next_poll_at is not null and r.next_poll_at <= now())::text, 'true');
  perform pg_temp.chk(15, 'ob_eng_targets.locked_at nasce null',
    coalesce(r.locked_at::text,'null'), 'null');

  -- ledger: 1 reagida hoje, 1 triada, 1 falha, 1 desfeita (reagida ontem)
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
                                     post_id, reaction_type, status, reacted_at)
  values (v_rot, v_t1, v_l1, v_acc_a, 'urn:li:activity:eng2_post_1', 'linkedin_like', 'reacted', now());
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
                                     post_id, status, screen_safe, screen_reason)
  values (v_rot, v_t1, v_l1, v_acc_a, 'urn:li:activity:eng2_post_2', 'screened_out', false, 'conteudo sensivel');
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
                                     post_id, reaction_type, status, error_reason)
  values (v_rot, v_t2, v_l2, v_acc_a, 'urn:li:activity:eng2_post_3', 'linkedin_like', 'failed', 'transient_5xx');
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
                                     post_id, reaction_type, status, reacted_at, undone_at)
  values (v_rot, v_t3, v_l3, v_acc_a, 'urn:li:activity:eng2_post_4', 'linkedin_like', 'undone',
          now() - interval '24 hours', now());

  -- ------------------------------------------------------- view ob_eng_health
  select * into r from public.ob_eng_health where routine_id = v_rot;

  perform pg_temp.chk(16, 'health.targets_total',      r.targets_total::text,      '4');
  perform pg_temp.chk(17, 'health.targets_active',     r.targets_active::text,     '2');
  perform pg_temp.chk(18, 'health.targets_no_profile', r.targets_no_profile::text, '1');
  perform pg_temp.chk(19, 'health.targets_stopped',    r.targets_stopped::text,    '1');
  perform pg_temp.chk(20, 'health.leads_no_post (sentinela no_posts)', r.leads_no_post::text, '1');
  perform pg_temp.chk(21, 'health.reactions_done',     r.reactions_done::text,     '1');
  perform pg_temp.chk(22, 'health.reactions_undone',   r.reactions_undone::text,   '1');
  perform pg_temp.chk(23, 'health.reactions_failed',   r.reactions_failed::text,   '1');
  perform pg_temp.chk(24, 'health.posts_screened_out', r.posts_screened_out::text, '1');
  perform pg_temp.chk(25, 'health.leads_reached',      r.leads_reached::text,      '1');
  perform pg_temp.chk(26, 'health.coverage_pct (1 de 4 alvos)',    r.coverage_pct::text, '25.0');
  perform pg_temp.chk(27, 'health.coverage_reachable_pct (1 de 3 alcancaveis)',
                                                       r.coverage_reachable_pct::text, '33.3');
  perform pg_temp.chk(28, 'health.failure_pct (1 de 3 tentativas)', r.failure_pct::text, '33.3');
  perform pg_temp.chk(29, 'health.reactions_today (so a de hoje)',  r.reactions_today::text, '1');
  perform pg_temp.chk(30, 'health.days_left confere com ends_at',   r.days_left::text,
    greatest(0, ceil(extract(epoch from (v_ends - now())) / 86400.0)::int)::text);
  perform pg_temp.chk(31, 'health.elapsed_pct confere com a janela', r.elapsed_pct::text,
    round(100.0 * extract(epoch from (now() - v_starts))
              / extract(epoch from (v_ends - v_starts)), 1)::text);
  perform pg_temp.chk(32, 'health.accounts_total',     r.accounts_total::text,     '2');
  perform pg_temp.chk(33, 'health.accounts_active (1 removida)', r.accounts_active::text, '1');
  perform pg_temp.chk(34, 'health.accounts_usage.used_today da conta A (baseline + 1)',
    (select (e ->> 'used_today') from jsonb_array_elements(r.accounts_usage) e
      where e ->> 'account' = v_acc_a), (v_base + 1)::text);
  perform pg_temp.chk(35, 'health.accounts_usage.left_today da conta A',
    (select (e ->> 'left_today') from jsonb_array_elements(r.accounts_usage) e
      where e ->> 'account' = v_acc_a),
    (select greatest(daily_react_cap - (v_base + 1), 0)::text
       from public.li_senders where unipile_account_id = v_acc_a));

  -- --------------------------------------------------------- testes negativos
  perform pg_temp.expect_fail(36, 'UNIQUE(target_id, post_id) barra reacao repetida',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, unipile_account_id, post_id,
              reaction_type, status, reacted_at)
             values (%L, %L, %L, %L, 'urn:li:activity:eng2_post_1', 'linkedin_like', 'reacted', now())$q$,
           v_rot, v_t1, v_l1, v_acc_a), '23505');

  perform pg_temp.expect_fail(37, 'UNIQUE(routine_id, lead_id) barra lead duplicado',
    format($q$insert into public.ob_eng_targets (routine_id, lead_id) values (%L, %L)$q$,
           v_rot, v_l1), '23505');

  perform pg_temp.expect_fail(38, 'UNIQUE(routine_id, unipile_account_id) barra conta repetida',
    format($q$insert into public.ob_eng_accounts (routine_id, unipile_account_id) values (%L, %L)$q$,
           v_rot, v_acc_a), '23505');

  perform pg_temp.expect_fail(39, 'CHECK status da rotina barra valor livre',
    format($q$update public.ob_eng_routines set status = 'arquivada' where id = %L$q$, v_rot), '23514');

  perform pg_temp.expect_fail(40, 'CHECK status do target barra valor livre',
    format($q$update public.ob_eng_targets set status = 'pausado' where id = %L$q$, v_t1), '23514');

  perform pg_temp.expect_fail(41, 'CHECK status da acao barra valor livre',
    format($q$update public.ob_eng_actions set status = 'ok'
             where target_id = %L and post_id = 'urn:li:activity:eng2_post_1'$q$, v_t1), '23514');

  perform pg_temp.expect_fail(42, 'CHECK reaction_type barra reacao inexistente',
    $q$insert into public.ob_eng_routines (name, duration_days, reaction_type)
       values ('_eng_test_bad', 5, 'linkedin_wow')$q$, '23514');

  perform pg_temp.expect_fail(43, 'CHECK duration_days > 0',
    $q$insert into public.ob_eng_routines (name, duration_days) values ('_eng_test_bad', 0)$q$, '23514');

  perform pg_temp.expect_fail(44, 'CHECK max_per_lead_per_day <= max_per_lead',
    $q$insert into public.ob_eng_routines (name, duration_days, max_per_lead, max_per_lead_per_day)
       values ('_eng_test_bad', 5, 3, 5)$q$, '23514');

  perform pg_temp.expect_fail(45, 'CHECK market tem de ser minusculo',
    $q$insert into public.ob_eng_routines (name, duration_days, market)
       values ('_eng_test_bad', 5, 'US')$q$, '23514');

  perform pg_temp.expect_fail(46, 'FK market barra mercado sem janela configurada',
    $q$insert into public.ob_eng_routines (name, duration_days, market)
       values ('_eng_test_bad', 5, 'xx')$q$, '23503');

  perform pg_temp.expect_fail(47, 'CHECK post_summary <= 280 (LGPD: nao guardar o post)',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, post_id, status, post_summary)
             values (%L, %L, %L, 'urn:li:activity:eng2_post_len', 'screened_out', repeat('x', 300))$q$,
           v_rot, v_t1, v_l1), '23514', 'ob_eng_actions_post_summary_len_check');

  -- C2: ledger incompleto quebra o teto diario e o undo
  perform pg_temp.expect_fail(48, 'CHECK reacted exige reacted_at',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, unipile_account_id, post_id, reaction_type, status)
             values (%L, %L, %L, %L, 'urn:li:activity:eng2_post_sem_data', 'linkedin_like', 'reacted')$q$,
           v_rot, v_t1, v_l1, v_acc_a), '23514', 'ob_eng_actions_reacted_complete_check');

  perform pg_temp.expect_fail(49, 'CHECK reacted exige a conta que reagiu (senao nao da p/ desfazer)',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, post_id, reaction_type, status, reacted_at)
             values (%L, %L, %L, 'urn:li:activity:eng2_post_sem_conta', 'linkedin_like', 'reacted', now())$q$,
           v_rot, v_t1, v_l1), '23514', 'ob_eng_actions_reacted_complete_check');

  perform pg_temp.expect_fail(50, 'CHECK reacted exige reaction_type',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, unipile_account_id, post_id, status, reacted_at)
             values (%L, %L, %L, %L, 'urn:li:activity:eng2_post_sem_tipo', 'reacted', now())$q$,
           v_rot, v_t1, v_l1, v_acc_a), '23514', 'ob_eng_actions_reacted_complete_check');

  perform pg_temp.expect_fail(51, 'CHECK undone exige undone_at',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, unipile_account_id, post_id,
              reaction_type, status, reacted_at)
             values (%L, %L, %L, %L, 'urn:li:activity:eng2_post_undo', 'linkedin_like', 'undone', now())$q$,
           v_rot, v_t1, v_l1, v_acc_a), '23514', 'ob_eng_actions_undone_complete_check');

  -- status 'failed' de proposito: com 'undone' quem dispara e o reacted_complete (falta
  -- reacted_at, conta e tipo), e esta asercao passava sem nunca exercitar o undone_check
  -- (review da 10.0, M2). Com 'failed' as outras duas CHECKs de status saem do caminho.
  perform pg_temp.expect_fail(52, 'CHECK undone_at exige reacted_at',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, post_id, status, undone_at)
             values (%L, %L, %L, 'urn:li:activity:eng2_post_undo2', 'failed', now())$q$,
           v_rot, v_t1, v_l1), '23514', 'ob_eng_actions_undone_check');

  -- M5: sentinelas de error_reason viraram contrato
  perform pg_temp.expect_fail(53, 'CHECK error_reason barra sentinela inventada',
    format($q$update public.ob_eng_targets set error_reason = 'sem posts' where id = %L$q$,
           v_t1), '23514');

  -- M2: ledger tem de ser coerente com o target
  perform pg_temp.expect_fail(54, 'FK composta barra lead_id divergente do target',
    format($q$insert into public.ob_eng_actions
             (routine_id, target_id, lead_id, unipile_account_id, post_id,
              reaction_type, status, reacted_at)
             values (%L, %L, %L, %L, 'urn:li:activity:eng2_post_lead_errado', 'linkedin_like', 'reacted', now())$q$,
           v_rot, v_t1, v_l2, v_acc_a), '23503');

  -- M3: RF-06 - a conta fixa do lead tem de ser conta DAQUELA rotina
  perform pg_temp.expect_fail(55, 'RF-06: FK composta barra conta que nao esta na rotina',
    format($q$insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
             values (%L, %L, (select unipile_account_id from public.li_senders
                              where unipile_account_id not in (%L, %L) limit 1))$q$,
           v_rot, v_l5, v_acc_a, v_acc_b), '23503');

  perform pg_temp.expect_fail(56, 'FK lead_id barra lead inexistente',
    format($q$insert into public.ob_eng_targets (routine_id, lead_id)
             values (%L, '00000000-0000-0000-0000-000000000000')$q$, v_rot), '23503');

  perform pg_temp.expect_fail(57, 'FK sender barra conta inexistente',
    format($q$insert into public.ob_eng_accounts (routine_id, unipile_account_id)
             values (%L, '_conta_que_nao_existe')$q$, v_rot), '23503');

  perform pg_temp.expect_fail(58, 'Ledger protegido: apagar rotina com ledger falha',
    format($q$delete from public.ob_eng_routines where id = %L$q$, v_rot), '23503');

  perform pg_temp.expect_fail(59, 'Ledger protegido: apagar target com ledger falha',
    format($q$delete from public.ob_eng_targets where id = %L$q$, v_t1), '23503');

  -- --------------------------------------------------------- updated_at
  update public.ob_eng_targets set updated_at = timestamptz '2000-01-01' where id = v_t1;
  select updated_at into v_upd from public.ob_eng_targets where id = v_t1;
  perform pg_temp.chk(60, 'trigger moddatetime sobrescreve updated_at gravado a mao',
    (v_upd <> timestamptz '2000-01-01' and v_upd >= now() - interval '1 minute')::text, 'true');

  -- --------------------------------------------------------- privilegios/RLS
  perform pg_temp.chk(61, 'anon NAO tem SELECT no ledger',
    has_table_privilege('anon','public.ob_eng_actions','SELECT')::text, 'false');
  perform pg_temp.chk(62, 'anon NAO tem TRUNCATE no ledger (TRUNCATE nao passa por RLS)',
    has_table_privilege('anon','public.ob_eng_actions','TRUNCATE')::text, 'false');
  perform pg_temp.chk(63, 'authenticated NAO tem DELETE no ledger',
    has_table_privilege('authenticated','public.ob_eng_actions','DELETE')::text, 'false');
  perform pg_temp.chk(64, 'authenticated tem SELECT (a policy team_read depende disso)',
    has_table_privilege('authenticated','public.ob_eng_actions','SELECT')::text, 'true');

  begin
    execute 'set local role authenticated';
    execute 'select count(*) from public.ob_eng_routines' into v_n;
    execute 'reset role';
    perform pg_temp.chk(65, 'RLS: authenticated sem JWT do time nao le nenhuma rotina',
      v_n::text, '0');
  exception when others then
    execute 'reset role';
    insert into _eng_rep values (65, 'RLS: authenticated sem JWT do time nao le nenhuma rotina',
      'FALHOU - ' || left(sqlerrm, 60));
  end;

  -- ------------------------------------------- LGPD: apagar lead leva o rastro
  insert into public.ob_eng_targets (routine_id, lead_id, assigned_account_id)
  values (v_rot, v_l5, v_acc_a) returning id into v_t5;
  insert into public.ob_eng_actions (routine_id, target_id, lead_id, unipile_account_id,
                                     post_id, reaction_type, status, reacted_at)
  values (v_rot, v_t5, v_l5, v_acc_a, 'urn:li:activity:eng2_post_5', 'linkedin_like', 'reacted', now());

  begin
    delete from public.ob_leads where id = v_l5;
    select count(*) into v_n from public.ob_eng_actions where lead_id = v_l5;
    perform pg_temp.chk(66, 'LGPD: apagar o lead apaga target e ledger dele', v_n::text, '0');
  exception when others then
    insert into _eng_rep values (66, 'LGPD: apagar o lead apaga target e ledger dele',
                                 'FALHOU - ' || left(sqlerrm, 70));
  end;

  -- o que a 2.0 garante e o DEFAULT e o NOT NULL da coluna. O valor de cada conta e decisao
  -- operacional (a piloto da 10.0 baixou uma para 5): conferir "80 em todas" amarrava a suite
  -- a um estado de dados (review da 10.0, M3).
  perform pg_temp.chk(67, 'li_senders.daily_react_cap: NOT NULL default 80 (o valor por conta e operacional)',
    (select column_default || '/' || is_nullable from information_schema.columns
      where table_schema = 'public' and table_name = 'li_senders' and column_name = 'daily_react_cap'),
    '80/NO');

  -- ------------------------------------------------------------------ limpeza
  delete from public.ob_eng_actions  where routine_id = v_rot;
  delete from public.ob_eng_targets  where routine_id = v_rot;
  delete from public.ob_eng_accounts where routine_id = v_rot;
  delete from public.ob_eng_routines where id = v_rot;
  delete from public.ob_eng_routines where name = '_eng_test_bad';
  delete from public.ob_leads where id in (v_l1, v_l2, v_l3, v_l4, v_l5);

  insert into _eng_rep values (68, 'Limpeza: nenhum residuo _eng_test_*',
    case when not exists (select 1 from public.ob_eng_routines where name like '_eng_test%')
          and not exists (select 1 from public.ob_leads where linkedin_url like '%_eng_test_%')
         then 'OK - nada sobrou' else 'FALHOU - sobrou residuo' end);

exception when others then
  -- aborto inesperado: limpar mesmo assim, para nao deixar lixo em ob_leads
  begin
    execute 'reset role';
    delete from public.ob_eng_actions  where routine_id = v_rot;
    delete from public.ob_eng_targets  where routine_id = v_rot;
    delete from public.ob_eng_accounts where routine_id = v_rot;
    delete from public.ob_eng_routines where id = v_rot or name like '_eng_test%';
    delete from public.ob_leads where linkedin_url like '%_eng_test_%';
  exception when others then null;
  end;
  insert into _eng_rep values (99, 'SUITE ABORTOU', 'FALHOU - ' || sqlstate || ' ' || left(sqlerrm, 120));
end $t$;

select n, teste, resultado,
       case when resultado like 'OK%' then 'PASS' else 'FAIL' end as status
from _eng_rep
order by n;
