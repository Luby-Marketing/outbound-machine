-- =============================================================================
-- 010_ob_cx_enrich_cron.test.sql - Tarefa 3.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite do cron de espera (010_ob_cx_enrich_cron.sql): ob_cx_enrich_poll_kick e o job
-- ob_cx_enrich_poll. Versiona a "PROVA 010" avulsa da execucao e cobre o ramo que ela nao
-- exercitou, secret_lookup_failed (review m6 da 3.0).
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor, FORA de uma rodada em
-- 'enriquecendo' com trabalho (o caso 01 exige has_work = false no banco vivo). TERMINA EM
-- `raise exception`: o placar sai na mensagem e tudo volta atras - inclusive o net.http_post do
-- caso 05 (a fila do pg_net e transacional: nada sai). Nao toca no Vault: so le.
-- =============================================================================
do $suite$
declare
  c_total constant int := 7;
  v_ok    int := 0;
  v_caso  text;
  v_got   text;
  v_j     jsonb;
  v_tag   text := 't010-ausente-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc   text;
  v_r     uuid;
  v_run   uuid;
  v_n     int;
  v_src   text;
  v_md5   text;
begin
  create function pg_temp._t10_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  v_caso := '01 sem trabalho: o kick NAO chama a edge (nem le o Vault)';
  v_j := public.ob_cx_enrich_poll_kick();
  if public.ob_cx_enrich_has_work() or v_j <> '{"chamado": false, "motivo": "sem_trabalho"}'::jsonb then
    raise exception 'FALHOU %: % (rodar fora de rodada enriquecendo com trabalho)', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '02 o parametro do segredo e travado: so LI_PUSH_SECRET ou um nome de teste (segredo_invalido)';
  foreach v_got in array array['OB_PUSH_SECRET', 'imappw-x@luby.com.br', ''] loop
    v_got := pg_temp._t10_try(format('select public.ob_cx_enrich_poll_kick(%L)', v_got));
    if v_got not like '22023|segredo_invalido:%' then
      raise exception 'FALHOU %: %', v_caso, v_got;
    end if;
  end loop;
  if pg_temp._t10_try('select public.ob_cx_enrich_poll_kick(null)') not like '22023|segredo_invalido:%' then
    raise exception 'FALHOU % (null)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- trabalho de verdade: um run aberto (has_work = true)
  v_acc := v_tag || '-acc';
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 010', 'br', true);
  v_r := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-010', null, false)->>'round_id')::uuid;
  insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd)
  values (v_r, 'profile', 'harvestapi~linkedin-profile-scraper', 1, 0.004) returning id into v_run;

  v_caso := '03 segredo que o Vault NAO tem: secret_ausente (configuracao)';
  v_got := pg_temp._t10_try(format('select public.ob_cx_enrich_poll_kick(%L)', v_tag || '-nao-existe'));
  if not public.ob_cx_enrich_has_work() or v_got not like '22023|secret_ausente:%' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- O Vault nao deixa corromper uma cifra (permission denied em vault.secrets), entao a falha de leitura
  -- e provocada numa COPIA do corpo VIVO do kick (md5 no placar), com so a fonte do Vault trocada por
  -- uma leitura que da erro. O resto do texto - a captura e a classificacao - e o que o cron roda.
  v_caso := '04 a LEITURA do Vault falha: secret_lookup_failed (transitorio), nunca secret_ausente';
  select prosrc, md5(prosrc) into v_src, v_md5 from pg_proc where oid = 'public.ob_cx_enrich_poll_kick(text)'::regprocedure;
  if (length(v_src) - length(replace(v_src, 'from vault.decrypted_secrets where', ''))) / length('from vault.decrypted_secrets where') <> 1 then
    raise exception 'FALHOU % (o corpo vivo nao le o Vault uma vez, desse jeito)', v_caso;
  end if;
  create function pg_temp._t10_vault_fora() returns text language plpgsql volatile as $f$
  begin
    raise exception 'vault fora do ar (simulado)';
  end $f$;
  -- o erro sai do proprio filtro (a coluna name): uma view que so errasse no valor nem seria lida
  create temp view _t10_vault as select pg_temp._t10_vault_fora() as name, null::text as decrypted_secret;
  execute format('create function pg_temp._t10_kick(p_secret_name text) returns jsonb language plpgsql as %L',
                 replace(v_src, 'from vault.decrypted_secrets where', 'from pg_temp._t10_vault where'));
  v_got := pg_temp._t10_try(format('select pg_temp._t10_kick(%L)', v_tag || '-qualquer'));
  if v_got not like '22023|secret_lookup_failed:%' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '05 com trabalho e o segredo do Vault: chama a edge {action: poll} (o pedido volta atras com a suite)';
  select count(*) into v_n from net.http_request_queue;
  v_j := public.ob_cx_enrich_poll_kick();
  if not (v_j->>'chamado')::boolean or (v_j->>'request_id') is null
     or (select count(*) from net.http_request_queue) <> v_n + 1
     or not exists (select 1 from net.http_request_queue q where q.id = (v_j->>'request_id')::bigint
                     and q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-enrich'
                     and convert_from(q.body, 'UTF8')::jsonb = '{"action": "poll"}'::jsonb
                     and q.headers ? 'x-li-secret' and q.timeout_milliseconds = 150000) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '06 o job: ob_cx_enrich_poll ativo em 17,27,47,57 chamando so o kick';
  select count(*) into v_n from cron.job
   where jobname = 'ob_cx_enrich_poll' and schedule = '17,27,47,57 * * * *' and active
     and command = 'select public.ob_cx_enrich_poll_kick()';
  if v_n <> 1 then
    raise exception 'FALHOU % (% jobs)', v_caso, v_n;
  end if;
  v_ok := v_ok + 1;

  v_caso := '07 blindagem: SECURITY DEFINER, search_path fixo, EXECUTE so para service_role';
  select count(*) into v_n from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ob_cx_enrich_poll_kick' and p.prosecdef
     and 'search_path=public, pg_temp' = any (p.proconfig)
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 1 then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 010: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 010 (cron do enriquecimento: kick, segredo, job; kick vivo md5 %): %/% OK. SUITE ENCERRADA COM ROLLBACK.',
    v_md5, v_ok, c_total;
end
$suite$;
