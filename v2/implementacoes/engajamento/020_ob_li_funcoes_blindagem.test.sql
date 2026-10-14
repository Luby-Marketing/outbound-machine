-- =============================================================================
-- 020_ob_li_funcoes_blindagem.test.sql — Tarefa 2.0 (prd-comentarios-linkedin)
-- Guarda de CATALOGO da familia ob_li_*, no molde da 016 (que guarda a ob_eng_*).
-- Ampliada na 3.0 com a ob_lead_opt_out (asercao 11), na 4.0 com a
-- ob_li_lock_engagement_day, a trava do dia (asercao 12), na 5.0 com a maquina de
-- estados do passo e os dois calendarios da conta (asercao 13), na 6.0 com o cron das
-- respostas (asercao 14) e na 7.0 com o status (asercao 15).
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). O `raise` aborta a transacao
-- e as funcoes-canario criadas em pg_temp somem junto.
-- >>> RECUSA IMPRIMIR O PLACAR fora de c_total asercoes (#48).
--
-- >>> SO LE O CATALOGO. Nao le nem escreve tabela nenhuma, entao roda a qualquer
-- momento, com qualquer campanha ou rotina no ar.
--
-- O QUE GUARDA (#117). Toda funcao do Supabase nasce como o BUG-02 do v1 nasceu:
-- search_path mutavel e EXECUTE para PUBLIC/anon/authenticated. A regra vale para a
-- familia inteira, e nao so para as funcoes que a 2.0 criou:
--   (a) search_path fixado (advisor function_search_path_mutable);
--   (b) sem EXECUTE para anon/authenticated. A API sao as RPCs, chamadas pelo
--       service_role. EXCECAO ROTULADA: funcao de TRIGGER - o Postgres recusa
--       chamar trigger fora de trigger, entao o grant default nela e inerte.
-- O escopo e o prefixo, e nao uma lista: assim a funcao que a 4.0, a 5.0 ou a 6.0
-- criarem ja nasce dentro da guarda, sem ninguem precisar lembrar de inclui-la.
--
-- A UNICA EXCECAO AO PREFIXO e a ob_lead_opt_out (3.0): o dono de "pediu para
-- parar" nao e do subsistema ob_li_* nem do ob_eng_*, porque os dois o chamam. Ela
-- entra no escopo pelo NOME, com toda sobrecarga que vier a ter (review da 3.0,
-- m4), e a asercao 11 confere a assinatura de hoje - se alguem a renomear, a 11
-- reprova em vez de a funcao sair da guarda em silencio.
--
-- Os dois detectores sao UMA funcao, usada pelas asercoes E pelos canarios (#100):
-- uma funcao nova em pg_temp nasce exatamente como a errada nasce, e TEM de ser
-- acusada - senao o detector passaria a dizer "esta tudo bem" por estar quebrado.
-- =============================================================================
do $suite$
declare
  c_total constant int := 15;
  v_escopo oid[];
  v_reserve oid := 'public.ob_li_reserve_engagement(text,text)'::regprocedure;
  v_record  oid := 'public.ob_li_record_engagement(uuid,text,jsonb)'::regprocedure;
  v_guard   oid := 'public.ob_li_campaign_key_guard()'::regprocedure;
  v_optout  oid := to_regprocedure('public.ob_lead_opt_out(uuid[])');
  v_lock    oid := to_regprocedure('public.ob_li_lock_engagement_day(text, text)');
  v_step    oid := to_regprocedure('public.ob_li_engage_step(public.ob_enrollments, public.ob_steps, public.ob_leads, public.li_outbox, boolean)');
  v_window  oid := to_regprocedure('public.ob_li_next_window_open(text, timestamptz)');
  v_bdays   oid := to_regprocedure('public.ob_li_business_days_after(text, timestamptz, integer)');
  v_watch   oid := to_regprocedure('public.ob_li_comment_watch(integer, boolean)');
  v_status  oid := to_regprocedure('public.ob_li_engagement_status(uuid, uuid)');
  v_can oid; v_ok oid; v_trg oid;
  v_n int; v_txt text; v_b1 boolean; v_b2 boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _t20_res(name text, ok boolean, detail text) on commit drop;
  delete from _t20_res;

  create or replace function pg_temp._t20_furos(p_oids oid[])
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

  -- o prefixo, mais a excecao nominal (3.0) por NOME: uma sobrecarga futura do dono
  -- nasce dentro da guarda. Se o dono sumir, v_optout e NULL e a 01 e a 11 acusam.
  select array_agg(p.oid) into v_escopo
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and (p.proname like 'ob\_li\_%' or p.proname = 'ob_lead_opt_out');

  -- ================================ ESCOPO ==================================
  v_n := coalesce(array_length(v_escopo, 1), 0);
  insert into _t20_res values ('01 o escopo tem a familia ob_li_*, as tres funcoes da 2.0 e o dono do opt-out',
    v_n >= 9 and v_reserve = any (v_escopo) and v_record = any (v_escopo) and v_guard = any (v_escopo)
    and coalesce(v_optout = any (v_escopo), false),
    v_n::text);

  -- ===================== (a) e (b) na familia inteira ========================
  select string_agg(fn, ', ' order by fn) into v_txt
    from pg_temp._t20_furos(v_escopo) where sem_search_path;
  insert into _t20_res values ('02 nenhuma funcao do escopo (ob_li_* + ob_lead_opt_out) com search_path mutavel',
    v_txt is null, v_txt);

  select string_agg(fn, ', ' order by fn) into v_txt
    from pg_temp._t20_furos(v_escopo) where exec_publico;
  insert into _t20_res values ('03 nenhuma funcao do escopo (fora trigger) executavel por anon/authenticated',
    v_txt is null, v_txt);

  -- ===================== As duas RPCs da 2.0, nominalmente ===================
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t20_furos(array[v_reserve, v_record]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef
     and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE');
  select string_agg(p.oid::regprocedure::text || '=' ||
                    coalesce(array_to_string(p.proacl, ' '), 'NULL'), ' | ')
    into v_txt from pg_proc p where p.oid in (v_reserve, v_record);
  insert into _t20_res values
    ('04 as duas RPCs: SECURITY DEFINER, search_path fixo, fechadas, e o service_role executa',
     v_n = 2, v_txt);

  -- ===================== O guard: a excecao rotulada =========================
  select p.prorettype = 'trigger'::regtype
         and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')
    into v_b1 from pg_proc p where p.oid = v_guard;
  select exec_publico into v_b2 from pg_temp._t20_furos(array[v_guard]);
  insert into _t20_res values
    ('05 o guard e funcao de TRIGGER com search_path fixo, e a excecao nao o acusa',
     coalesce(v_b1, false) and not coalesce(v_b2, true),
     format('trigger_com_search_path=%s acusada=%s', v_b1, v_b2));

  -- O trigger existe, e o que ele escuta e uma decisao registrada: SO a coluna da
  -- chave. Incluir `status` poria esta funcao no caminho de escrita de toda
  -- mudanca de status de toda campanha - inclusive da parada de emergencia.
  select pg_get_triggerdef(t.oid) into v_txt
    from pg_trigger t
   where t.tgrelid = 'public.ob_campaigns'::regclass
     and t.tgname = 'trg_ob_campaigns_li_engagement_key' and not t.tgisinternal;
  insert into _t20_res values
    ('06 o trigger existe, e BEFORE, escuta SO li_engagement_steps e chama o guard',
     v_txt is not null
     and v_txt ilike '%BEFORE INSERT OR UPDATE OF li_engagement_steps%'
     and v_txt ilike '%ob_li_campaign_key_guard%'
     and v_txt not ilike '%status%',
     coalesce(v_txt, '(sem trigger)'));

  -- ============================ CANARIOS (#100) ==============================
  create function pg_temp._t20_canario(p text) returns boolean
    language sql immutable as $c$ select p = 'x' $c$;
  v_can := 'pg_temp._t20_canario(text)'::regprocedure;
  select sem_search_path, exec_publico into v_b1, v_b2 from pg_temp._t20_furos(array[v_can]);
  insert into _t20_res values ('07 canario: funcao sem SET e acusada de search_path mutavel',
    coalesce(v_b1, false), v_b1::text);
  insert into _t20_res values ('08 canario: funcao sem revoke e acusada de EXECUTE publico',
    coalesce(v_b2, false), v_b2::text);

  create function pg_temp._t20_certa(p text) returns boolean
    language sql immutable set search_path = public as $c$ select p = 'x' $c$;
  v_ok := 'pg_temp._t20_certa(text)'::regprocedure;
  revoke all on function pg_temp._t20_certa(text) from public;
  select sem_search_path or exec_publico into v_b1 from pg_temp._t20_furos(array[v_ok]);
  insert into _t20_res values ('09 canario: funcao blindada nao e acusada (sem falso positivo)',
    not coalesce(v_b1, true), v_b1::text);

  create function pg_temp._t20_trg() returns trigger
    language plpgsql set search_path = public as $c$ begin return new; end $c$;
  v_trg := 'pg_temp._t20_trg()'::regprocedure;
  select exec_publico, has_function_privilege('anon', v_trg, 'EXECUTE')
    into v_b1, v_b2 from pg_temp._t20_furos(array[v_trg]);
  insert into _t20_res values ('10 canario: a excecao cobre trigger com EXECUTE publico, e so trigger',
    v_b2 and not v_b1, format('anon_exec=%s acusada=%s', v_b2, v_b1));

  -- ===================== O dono do opt-out (3.0), nominalmente ===============
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t20_furos(array[v_optout]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef
     and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE');
  select coalesce(v_optout::regprocedure::text || '=' || coalesce(array_to_string(p.proacl, ' '), 'NULL'),
                  '(ob_lead_opt_out(uuid[]) nao existe)')
    into v_txt from (select 1) z left join pg_proc p on p.oid = v_optout;
  insert into _t20_res values
    ('11 ob_lead_opt_out: SECURITY DEFINER, search_path fixo, fechada, e o service_role executa',
     v_n = 1, v_txt);

  -- ===================== A trava do dia (4.0), nominalmente ==================
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t20_furos(array[v_lock]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef
     and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and v_lock = any (v_escopo);
  insert into _t20_res values
    ('12 ob_li_lock_engagement_day: no escopo, SECURITY DEFINER, search_path fixo, fechada, e o service_role executa',
     v_n = 1, coalesce(v_lock::regprocedure::text, '(ob_li_lock_engagement_day(text,text) nao existe)'));

  -- ============ A maquina de estados e os calendarios da conta (5.0) =========
  -- ob_li_engage_step dispara pg_net com o segredo do Vault: EXECUTE para anon seria um
  -- disparo de ato publico por qualquer um com a chave anonima.
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t20_furos(array[v_step, v_window, v_bdays]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef
     and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and p.oid = any (v_escopo);
  insert into _t20_res values
    ('13 ob_li_engage_step, ob_li_next_window_open e ob_li_business_days_after: no escopo, SECURITY DEFINER, search_path fixo, fechadas, e o service_role executa',
     v_n = 3, format('blindadas=%s step=%s janela=%s dias=%s', v_n, v_step is not null, v_window is not null, v_bdays is not null));

  -- ============ O cron das respostas aos comentarios (6.0) ====================
  -- ob_li_comment_watch reserva leitura das contas e dispara pg_net com o segredo do Vault.
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t20_furos(array[v_watch]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef
     and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and p.oid = any (v_escopo);
  insert into _t20_res values
    ('14 ob_li_comment_watch: no escopo, SECURITY DEFINER, search_path fixo, fechada, e o service_role executa',
     v_n = 1, coalesce(v_watch::regprocedure::text, '(ob_li_comment_watch(integer,boolean) nao existe)'));

  -- ============ O status (7.0) ===============================================
  -- ob_li_engagement_status devolve nome, empresa e perfil do lead, texto dos comentarios e a conta
  -- que comentou: EXECUTE para anon seria a lista de remocao inteira para quem tem a chave anonima.
  select count(*) into v_n
    from pg_proc p
    join pg_temp._t20_furos(array[v_status]) f on f.fn = p.oid::regprocedure::text
   where p.prosecdef
     and not f.sem_search_path and not f.exec_publico
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and p.oid = any (v_escopo);
  insert into _t20_res values
    ('15 ob_li_engagement_status: no escopo, SECURITY DEFINER, search_path fixo, fechada, e o service_role executa',
     v_n = 1, coalesce(v_status::regprocedure::text, '(ob_li_engagement_status(uuid,uuid) nao existe)'));

  -- ===================== PLACAR, com guarda (#48) ============================
  -- `ok` NULL e FALHA (achado da 4.0): asercao que nao decide nao some do placar.
  select count(*) filter (where ok), count(*) filter (where ok is not true) into v_pass, v_fail from _t20_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n' order by name)
    into v_msgs from _t20_res where ok is not true;
  raise exception E'PLACAR 020 (blindagem de catalogo das funcoes ob_li_*): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
