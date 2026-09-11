-- =============================================================================
-- 016_ob_eng_funcoes_blindagem.test.sql — regressao do BUG-02 (QA de 2026-09-11)
-- Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
--
-- >>> TERMINA SEMPRE COM ERRO DE PROPOSITO (o placar). E o unico jeito de o
-- execute_sql mostrar o resultado, e o `raise` aborta a transacao: as funcoes-canario
-- criadas em pg_temp somem junto.
--
-- >>> RECUSA IMPRIMIR O PLACAR se nao rodarem exatamente c_total asercoes (#48).
--
-- >>> SO LE O CATALOGO. Nao le nem escreve tabela do subsistema, entao NAO tem a
-- guarda do #60: roda com a piloto no ar. Foi por isso que ela nasceu separada da
-- 012 — a correcao do BUG-02 foi aplicada com uma rotina `active`, e um teste de
-- regressao que nao pode rodar agora nao prova nada agora.
--
-- O QUE GUARDA. O BUG-02 era ob_eng_lifecycle_notifiable nascer como o Supabase cria
-- toda funcao: search_path mutavel e EXECUTE para PUBLIC/anon/authenticated. Era a
-- unica das 19 — e nada impedia a 20a de nascer igual. Entao a regra vale para o
-- subsistema inteiro (ob_eng*, ob_engine_alert*, ob_alert_*):
--   (a) search_path fixado  (advisor function_search_path_mutable);
--   (b) sem EXECUTE para anon/authenticated. A API sao as RPCs, chamadas pelo
--       service_role. EXCECAO ROTULADA: funcao de TRIGGER (ob_eng_set_ends_at). O
--       Postgres recusa chamar trigger fora de trigger, entao o grant default e inerte.
-- Os dois detectores sao UMA funcao, usada pelas asercoes e pelos canarios (#100):
-- uma funcao nova em pg_temp nasce exatamente como a notifiable nasceu, e TEM de
-- ser acusada.
-- =============================================================================
do $suite$
declare
  c_total constant int := 10;
  v_escopo oid[];
  v_notif  oid := 'public.ob_eng_lifecycle_notifiable(text)'::regprocedure;
  v_can    oid;
  v_ok     oid;
  v_trg    oid;
  v_n int; v_txt text; v_b1 boolean; v_b2 boolean;
  v_pass int := 0; v_fail int := 0; v_msgs text;
begin
  create temporary table if not exists _eng16_res(name text, ok boolean, detail text) on commit drop;
  delete from _eng16_res;

  -- O detector, em UM lugar. Quem o chama passa os oids.
  create or replace function pg_temp._eng16_furos(p_oids oid[])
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

  select array_agg(p.oid) into v_escopo
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and (p.proname like 'ob\_eng%' or p.proname like 'ob\_engine\_alert%' or p.proname like 'ob\_alert\_%');

  -- ============================ ESCOPO ======================================
  v_n := coalesce(array_length(v_escopo, 1), 0);
  insert into _eng16_res values ('01 o escopo tem as funcoes do subsistema (leitura nao falhou)',
    v_n >= 19 and v_notif = any (v_escopo), v_n::text);

  -- ===================== (a) e (b) no subsistema inteiro =====================
  select string_agg(fn, ', ' order by fn) into v_txt
    from pg_temp._eng16_furos(v_escopo) where sem_search_path;
  insert into _eng16_res values ('02 nenhuma funcao do subsistema com search_path mutavel',
    v_txt is null, v_txt);

  select string_agg(fn, ', ' order by fn) into v_txt
    from pg_temp._eng16_furos(v_escopo) where exec_publico;
  insert into _eng16_res values ('03 nenhuma funcao (fora trigger) executavel por anon/authenticated',
    v_txt is null, v_txt);

  -- ===================== BUG-02, nominal ====================================
  select not f.sem_search_path and not f.exec_publico
         and has_function_privilege('service_role', v_notif, 'EXECUTE')
    into v_b1 from pg_temp._eng16_furos(array[v_notif]) f;
  select coalesce(array_to_string(proconfig, ','), 'NULL') || ' / ' || coalesce(array_to_string(proacl, ' '), 'NULL')
    into v_txt from pg_proc where oid = v_notif;
  insert into _eng16_res values ('04 ob_eng_lifecycle_notifiable: search_path fixo, fechada, service_role executa',
    coalesce(v_b1, false), v_txt);

  -- A precondicao do revoke, virada em invariante: quem chama a whitelist roda como o
  -- DONO dela. Um chamador SECURITY INVOKER exposto a outro papel quebraria em runtime,
  -- no gesto de pausar do usuario — nao no deploy.
  select count(*),
         string_agg(p.oid::regprocedure::text, ', ') filter (where not p.prosecdef or p.proowner <> n2.proowner)
    into v_n, v_txt
    from pg_proc p
    cross join (select proowner from pg_proc where oid = v_notif) n2
   where p.prosrc ilike '%ob_eng_lifecycle_notifiable%' and p.oid <> v_notif;
  insert into _eng16_res values ('05 todo chamador da whitelist e SECURITY DEFINER do mesmo dono',
    v_n >= 2 and v_txt is null, format('%s chamadores; fora do padrao: %s', v_n, coalesce(v_txt, '-')));

  insert into _eng16_res values ('06 a whitelist nao mudou de significado com a blindagem',
    public.ob_eng_lifecycle_notifiable('activated') and public.ob_eng_lifecycle_notifiable('paused')
    and public.ob_eng_lifecycle_notifiable('stopped') and public.ob_eng_lifecycle_notifiable('completed')
    and not public.ob_eng_lifecycle_notifiable('edited')
    and not coalesce(public.ob_eng_lifecycle_notifiable(null), false), null);

  -- ===================== CANARIOS (#100) ====================================
  -- Nasce como a notifiable nasceu: sem SET e sem revoke.
  create function pg_temp._eng16_canario(p text) returns boolean
    language sql immutable as $c$ select p = 'x' $c$;
  v_can := 'pg_temp._eng16_canario(text)'::regprocedure;
  select sem_search_path, exec_publico into v_b1, v_b2 from pg_temp._eng16_furos(array[v_can]);
  insert into _eng16_res values ('07 canario: funcao sem SET e acusada de search_path mutavel',
    coalesce(v_b1, false), v_b1::text);
  insert into _eng16_res values ('08 canario: funcao sem revoke e acusada de EXECUTE publico',
    coalesce(v_b2, false), v_b2::text);

  -- Nasce certa: o detector nao pode acusar (sem falso positivo).
  create function pg_temp._eng16_certa(p text) returns boolean
    language sql immutable set search_path = public as $c$ select p = 'x' $c$;
  v_ok := 'pg_temp._eng16_certa(text)'::regprocedure;
  revoke all on function pg_temp._eng16_certa(text) from public;
  select sem_search_path or exec_publico into v_b1 from pg_temp._eng16_furos(array[v_ok]);
  insert into _eng16_res values ('09 canario: funcao blindada nao e acusada',
    not coalesce(v_b1, true), v_b1::text);

  -- A excecao de trigger e SO para trigger: com o mesmo EXECUTE publico, nao acusa.
  create function pg_temp._eng16_trg() returns trigger
    language plpgsql set search_path = public as $c$ begin return new; end $c$;
  v_trg := 'pg_temp._eng16_trg()'::regprocedure;
  select exec_publico, has_function_privilege('anon', v_trg, 'EXECUTE')
    into v_b1, v_b2 from pg_temp._eng16_furos(array[v_trg]);
  insert into _eng16_res values ('10 canario: a excecao cobre trigger com EXECUTE publico, e so trigger',
    v_b2 and not v_b1, format('anon_exec=%s acusada=%s', v_b2, v_b1));

  -- ===================== PLACAR, com guarda (contrato #48) =================
  select count(*) filter (where ok), count(*) filter (where not ok) into v_pass, v_fail from _eng16_res;
  if v_pass + v_fail <> c_total then
    raise exception 'SUITE INCOMPLETA: rodaram % de % asercoes (% PASS).', v_pass + v_fail, c_total, v_pass;
  end if;

  select string_agg(name || coalesce(' :: ' || detail, ''), E'\n') into v_msgs from _eng16_res where not ok;
  raise exception E'PLACAR BUG-02 (blindagem das funcoes ob_eng_*): %/% PASS\nFALHAS:\n%',
    v_pass, c_total, coalesce(v_msgs, '(nenhuma)');
end $suite$;
