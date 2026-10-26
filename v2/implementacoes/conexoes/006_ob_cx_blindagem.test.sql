-- =============================================================================
-- 006_ob_cx_blindagem.test.sql - Tarefa 1.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Guarda de CATALOGO das familias ob_cx_* e ob_offers_luby*, no molde da
-- engajamento/020 (que guarda a ob_li_*).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). O `raise` aborta a transacao
-- e as funcoes-canario criadas em pg_temp somem junto.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes.
-- >>> SO LE O CATALOGO: roda a qualquer momento, com qualquer campanha no ar.
--
-- O ESCOPO E O PREFIXO, nao uma lista: a funcao ou a tabela que a 2.0, a 3.0 ... a 7.0
-- criarem ja nasce dentro da guarda, sem ninguem precisar lembrar de inclui-la.
--   funcoes: (a) search_path fixado; (b) sem EXECUTE para anon/authenticated
--            (EXCECAO ROTULADA: funcao de TRIGGER - o Postgres recusa chama-la fora
--            de trigger, entao o grant default nela e inerte).
--   tabelas e views: RLS ligada (tabela), nenhum privilegio para anon/PUBLIC, e
--            authenticated so com SELECT; view com security_invoker.
-- Os detectores sao UMA funcao, usada pelas asercoes E pelos canarios: objeto novo
-- em pg_temp nasce exatamente como o errado nasce, e TEM de ser acusado.
-- =============================================================================
do $suite$
declare
  c_total constant int := 12;
  v_fn     oid[];
  v_rel    oid[];
  -- 21/10/2026 (039c): o upsert do FORMATO 2; a v1 virou ob_offers_luby_upsert_v1_obsoleta (no escopo pelo prefixo)
  v_upsert oid := to_regprocedure('public.ob_offers_luby_upsert(text, text, text, text[], jsonb, text[], text[], jsonb, text[], text[], text, boolean)');
  v_disab  oid := to_regprocedure('public.ob_offers_luby_disable(text, text, boolean)');
  v_create oid := to_regprocedure('public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean)');
  v_guard  oid := to_regprocedure('public.ob_cx_rounds_guard()');
  v_can oid; v_ok oid; v_trg oid;
  v_n int; v_txt text; v_b1 boolean; v_b2 boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table _t06_res(name text, ok boolean, detail text) on commit drop;

  create function pg_temp._t06_furos(p_oids oid[])
  returns table (fn text, sem_search_path boolean, exec_publico boolean)
  language sql stable as $d$
    select p.oid::regprocedure::text,
           not exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%'),
           p.prorettype <> 'trigger'::regtype
             and (has_function_privilege('anon', p.oid, 'EXECUTE')
               or has_function_privilege('authenticated', p.oid, 'EXECUTE'))
      from pg_proc p
     where p.oid = any (p_oids);
  $d$;

  -- Tabela/view com furo: RLS desligada (so tabela), qualquer ACL para anon/PUBLIC,
  -- authenticated com algo alem de SELECT, ou view sem security_invoker.
  create function pg_temp._t06_rel_furos(p_oids oid[])
  returns table (rel text, furo text)
  language sql stable as $d$
    select c.oid::regclass::text, 'rls_desligada'
      from pg_class c where c.oid = any (p_oids) and c.relkind = 'r' and not c.relrowsecurity
    union all
    select c.oid::regclass::text, 'acl:' || coalesce(a.grantee::regrole::text, 'PUBLIC') || ':' || a.privilege_type
      from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
     where c.oid = any (p_oids)
       and (a.grantee = 0 or a.grantee = 'anon'::regrole
            or (a.grantee = 'authenticated'::regrole and a.privilege_type <> 'SELECT'))
    union all
    select c.oid::regclass::text, 'view_sem_security_invoker'
      from pg_class c where c.oid = any (p_oids) and c.relkind = 'v'
       and not coalesce(c.reloptions @> array['security_invoker=true'], false);
  $d$;

  select array_agg(p.oid) into v_fn
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and (p.proname like 'ob\_cx\_%' or p.proname like 'ob\_offers\_luby%');

  select array_agg(c.oid) into v_rel
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relkind in ('r','v','m')
     and (c.relname like 'ob\_cx\_%' or c.relname like 'ob\_offers\_luby%');

  -- ================================ ESCOPO ==================================
  v_n := coalesce(array_length(v_fn, 1), 0);
  insert into _t06_res values ('01 o escopo de funcoes tem as 3 RPCs e a guarda da 1.0',
    v_n >= 4 and coalesce(v_upsert = any (v_fn), false) and coalesce(v_disab = any (v_fn), false)
    and coalesce(v_create = any (v_fn), false) and coalesce(v_guard = any (v_fn), false),
    format('funcoes=%s', v_n));

  v_n := coalesce(array_length(v_rel, 1), 0);
  insert into _t06_res values ('02 o escopo de tabelas/views tem as 9 tabelas e a view da 1.0',
    v_n >= 10 and 'public.ob_cx_round_status'::regclass::oid = any (v_rel)
    and 'public.ob_offers_luby'::regclass::oid = any (v_rel) and 'public.ob_cx_round_items'::regclass::oid = any (v_rel),
    format('relacoes=%s', v_n));

  -- ======================== (a) e (b) nas funcoes ===========================
  select string_agg(fn, ', ' order by fn) into v_txt from pg_temp._t06_furos(v_fn) where sem_search_path;
  insert into _t06_res values ('03 nenhuma funcao do escopo com search_path mutavel', v_txt is null, v_txt);

  select string_agg(fn, ', ' order by fn) into v_txt from pg_temp._t06_furos(v_fn) where exec_publico;
  insert into _t06_res values ('04 nenhuma funcao do escopo (fora trigger) executavel por anon/authenticated', v_txt is null, v_txt);

  -- ======================== As tres RPCs, nominalmente ======================
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t06_furos(array[v_upsert, v_disab, v_create]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE');
  insert into _t06_res values
    ('05 as 3 RPCs: SECURITY DEFINER, search_path fixo, fechadas, e o service_role executa',
     v_n = 3, format('blindadas=%s', v_n));

  -- dry_run DEFAULT TRUE nas tres (regra do motor): o ultimo argumento tem default 'true'.
  select count(*) into v_n
    from pg_proc p
   where p.oid in (v_upsert, v_disab, v_create)
     and (p.proargnames)[p.pronargs] = 'p_dry_run'
     and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true';
  insert into _t06_res values ('06 as 3 RPCs tem p_dry_run DEFAULT true como ultimo argumento', v_n = 3, format('%s de 3', v_n));

  -- ======================== A guarda: a excecao rotulada ====================
  select p.prorettype = 'trigger'::regtype
         and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')
    into v_b1 from pg_proc p where p.oid = v_guard;
  select pg_get_triggerdef(t.oid) into v_txt
    from pg_trigger t
   where t.tgrelid = 'public.ob_cx_rounds'::regclass and t.tgname = 'trg_ob_cx_rounds_guard' and not t.tgisinternal;
  insert into _t06_res values
    ('07 a guarda e funcao de TRIGGER com search_path fixo, BEFORE UPDATE em ob_cx_rounds (e so nela)',
     coalesce(v_b1, false) and v_txt ilike '%BEFORE UPDATE ON public.ob_cx_rounds%' and v_txt ilike '%ob_cx_rounds_guard%'
     and not exists (select 1 from pg_trigger t join pg_proc p on p.oid = t.tgfoid
                      where p.oid = v_guard and t.tgrelid <> 'public.ob_cx_rounds'::regclass),
     coalesce(v_txt, '(sem trigger)'));

  -- ======================== Tabelas e views do escopo =======================
  select string_agg(rel || '=' || furo, ', ' order by rel, furo) into v_txt from pg_temp._t06_rel_furos(v_rel);
  insert into _t06_res values
    ('08 tabelas/views do escopo: RLS ligada, nada para anon/PUBLIC, authenticated so SELECT, view security_invoker',
     v_txt is null, v_txt);

  -- ============================ CANARIOS ====================================
  create function pg_temp._t06_canario(p text) returns boolean
    language sql immutable as $c$ select p = 'x' $c$;
  v_can := 'pg_temp._t06_canario(text)'::regprocedure;
  select sem_search_path, exec_publico into v_b1, v_b2 from pg_temp._t06_furos(array[v_can]);
  insert into _t06_res values ('09 canario: funcao sem SET e sem revoke e acusada nos dois detectores',
    coalesce(v_b1, false) and coalesce(v_b2, false), format('search_path=%s exec=%s', v_b1, v_b2));

  create function pg_temp._t06_certa(p text) returns boolean
    language sql immutable set search_path = public as $c$ select p = 'x' $c$;
  v_ok := 'pg_temp._t06_certa(text)'::regprocedure;
  revoke all on function pg_temp._t06_certa(text) from public;
  select sem_search_path or exec_publico into v_b1 from pg_temp._t06_furos(array[v_ok]);
  insert into _t06_res values ('10 canario: funcao blindada nao e acusada (sem falso positivo)',
    not coalesce(v_b1, true), v_b1::text);

  create function pg_temp._t06_trg() returns trigger
    language plpgsql set search_path = public as $c$ begin return new; end $c$;
  v_trg := 'pg_temp._t06_trg()'::regprocedure;
  select exec_publico, has_function_privilege('anon', v_trg, 'EXECUTE')
    into v_b1, v_b2 from pg_temp._t06_furos(array[v_trg]);
  insert into _t06_res values ('11 canario: a excecao cobre trigger com EXECUTE publico, e so trigger',
    v_b2 and not v_b1, format('anon_exec=%s acusada=%s', v_b2, v_b1));

  -- tabela-canario em pg_temp: nasce sem RLS e com o grant default; view sem security_invoker
  create temporary table _t06_tab_canario (x int) on commit drop;
  grant select, insert on _t06_tab_canario to anon;
  create temporary view _t06_view_canario as select 1 as x;
  select string_agg(furo, ',' order by furo) into v_txt
    from pg_temp._t06_rel_furos(array['_t06_tab_canario'::regclass::oid, '_t06_view_canario'::regclass::oid]);
  insert into _t06_res values ('12 canario: tabela sem RLS e com grant para anon, e view sem security_invoker, sao acusadas',
    v_txt like '%rls_desligada%' and v_txt like '%acl:anon:INSERT%' and v_txt like '%view_sem_security_invoker%',
    v_txt);

  -- ============================ PLACAR ======================================
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t06_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA 006: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;
  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t06_res where ok is not true;
  raise exception E'PLACAR 006 (blindagem de catalogo ob_cx_* + ob_offers_luby*): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
