-- =============================================================================
-- 054_ob_cx_site_retomar.test.sql - Tarefa 8.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite da RPC que religa a leitura do site parada pelo disjuntor (054, ob_cx_site_retomar): as recusas de entrada, a fase
-- e a autorizacao, o "nada a retomar" da leitura andando, a parada pelo credito do crawl4ai simulada (nada escrito) e
-- gravada (UM site_retomado, so codigos e contadores; a pendencia deixa de dizer "parada"; a 2a chamada nao grava de
-- novo), o servico e a causa de cada motivo de configuracao, a parada que volta DEPOIS de uma retomada, a parada pelo
-- TETO recusada (religar apagaria o aviso de teto e nada andaria), a blindagem e "nada vivo mudou".
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta
-- t-cx-suite-054-*, empresa zzt54*, rodadas da oferta agentes-de-ia) e TERMINA SEMPRE EM `raise exception`: o placar sai
-- na mensagem e tudo volta atras. Nao remove linha nenhuma, nao toca no Vault, nao chama a rede (a suite NAO chama o
-- kick), nao toma o lease do worker.
-- =============================================================================
do $suite$
declare
  c_total constant int := 11;
  -- o corpo da funcao nova = o do arquivo 054 (md5 do prosrc) e os corpos vivos que ela le ou ao lado dos quais roda
  c_md5_retomar constant text := '1a1882500d07e937fc5a1bd9c469eb01';
  c_vivos constant text[] := array[
    'ob_cx_site_pendencia:67f498b7fe56b1d5b4d664f4956bc084', 'ob_cx_site_rodada_ativa:e60439eb4e3baf997f2b1f566a103f65',
    'ob_cx_site_teto_avisado:3ede49e7926d46f0f1b218f8b18365ff', 'ob_cx_site_kick:f6c63aa2887b2f017cd7c94faf43fa87',
    'ob_cx_site_claim:54c9920a8d67d3942f0b855a80578488', 'ob_cx_site_apply:2ae5fdf1fdbf3abf65ac3056eb15c391',
    'ob_cx_site_has_work:688038f2dfa1d42a029c210873c2507f', 'ob_cx_site_cancel:eefdfe4267f99e3478cb97a6cd56ded0',
    'ob_cx_screen:a407552cc6536e01edfc45f14edb0a73'];
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_n      int;
  v_ev     bigint;
  v_s1     text;
  v_s2     text;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_emp    text;
  v_rl uuid; v_rs uuid; v_rc uuid; v_ra uuid; v_rp uuid; v_rm uuid; v_rt uuid;
  v_mot    text;
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t54_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t54_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  create function pg_temp._t54_ev(p_round uuid, p_tipo text, p_data jsonb default '{}') returns bigint
  language sql as $f$
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round, (select phase from public.ob_cx_rounds where id = p_round), p_tipo, 'suite-054', p_data)
    returning id
  $f$;

  -- o que a retomada pode tocar (so as linhas da fixture)
  create function pg_temp._t54_snap(p_round uuid) returns text
  language sql as $f$
    select md5(concat_ws('|',
      (select row(r.*)::text from public.ob_cx_rounds r where r.id = p_round),
      (select string_agg(row(e.*)::text, ',' order by e.id) from public.ob_cx_events e where e.round_id = p_round),
      (select string_agg(row(j.*)::text, ',' order by j.id) from public.ob_cx_site_jobs j where j.round_id = p_round)));
  $f$;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-054-' || v_tag;
  v_emp := 'zzt54' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 054', 'br', true);
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website)
  values (v_emp, 'https://www.linkedin.com/company/' || v_emp, 'Empresa zzt54', 'https://' || v_emp || '.example.com/');
  -- RL listada; RS enriquecendo sem "sim"; RC o "sim" cancelado; RA andando; RP parada pelo credito; RM os motivos; RT o teto
  v_rl := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 3, 'suite-054', null, false) ->> 'round_id')::uuid;
  v_rs := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 3, 'suite-054', null, false) ->> 'round_id')::uuid;
  v_rc := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 3, 'suite-054', null, false) ->> 'round_id')::uuid;
  v_ra := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 3, 'suite-054', null, false) ->> 'round_id')::uuid;
  v_rp := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 3, 'suite-054', null, false) ->> 'round_id')::uuid;
  v_rm := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 3, 'suite-054', null, false) ->> 'round_id')::uuid;
  v_rt := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', 0.01, 'suite-054', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'listada' where id = v_rl;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id in (v_rs, v_rc, v_ra, v_rp, v_rm, v_rt);
  perform pg_temp._t54_ev(r, 'enriquecimento_autorizado') from unnest(array[v_rc, v_ra, v_rp, v_rm, v_rt]) r;
  perform pg_temp._t54_ev(v_rc, 'enriquecimento_cancelado');
  -- um job pendente em cada rodada em leitura (a pendencia conta 1)
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status)
  select r, v_emp, 'home', 'pendente' from unnest(array[v_ra, v_rp, v_rm, v_rt]) r;
  -- RP: a parada do 402 do crawl4ai, como o apply grava (o motivo no data)
  perform pg_temp._t54_ev(v_rp, 'site_credito_esgotado', jsonb_build_object('company_slug', v_emp, 'etapa', 'home',
                                                                            'desfecho', 'configuracao', 'motivo', 'no_credit'));
  -- RT: o aviso da claim de que o teto acabou (a reserva da home, 0,032, nao cabe no saldo de 0,01)
  perform pg_temp._t54_ev(v_rt, 'site_teto_insuficiente', '{"rodadas_sem_saldo": 1}');

  -- ============================ 01 assinatura e blindagem ============================
  v_caso := '01 assinatura, dry_run DEFAULT true, security definer, search_path e lock_timeout fixos, EXECUTE so service_role, corpo = arquivo';
  select count(*) into v_n
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname = 'ob_cx_site_retomar'
     and pg_get_function_identity_arguments(p.oid) = 'p_round_id uuid, p_actor text, p_dry_run boolean'
     and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true'
     and p.prosecdef
     and 'search_path=public, pg_temp' = any(p.proconfig) and 'lock_timeout=5s' = any(p.proconfig)
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and not has_function_privilege('anon', p.oid, 'EXECUTE')
     and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0)
     and md5(p.prosrc) = c_md5_retomar;
  if v_n <> 1 then raise exception 'FALHOU %: (achei %)', v_caso, v_n; end if;
  if (select count(*) from pg_proc where proname = 'ob_cx_site_retomar') <> 1 then
    raise exception 'FALHOU %: mais de uma ob_cx_site_retomar', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 recusas de entrada ============================
  v_caso := '02 dry_run nulo, autor padrao/vazio/longo ao gravar, rodada inexistente (simulando e gravando)';
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, null)', v_rp, 'x')), 'dry_run_nulo');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, p_dry_run => false)', v_rp)), 'autor_obrigatorio');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, false)', v_rp, '   ')), 'autor_obrigatorio');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, false)', v_rp, repeat('a', 121))), 'autor_obrigatorio');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L)', gen_random_uuid())), 'rodada_inexistente');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, false)', gen_random_uuid(), 'suite-054')), 'rodada_inexistente');
  -- nenhuma recusa escreveu
  if exists (select 1 from public.ob_cx_events where round_id = v_rp and event_type = 'site_retomado') then
    raise exception 'FALHOU %: uma recusa gravou site_retomado', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 fase e autorizacao ============================
  v_caso := '03 fora de enriquecendo = fase_invalida; sem o "sim" ou com o "sim" cancelado = leitura_nao_autorizada';
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L)', v_rl)), 'fase_invalida');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, false)', v_rl, 'suite-054')), 'fase_invalida');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L)', v_rs)), 'leitura_nao_autorizada');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, false)', v_rc, 'suite-054')), 'leitura_nao_autorizada');
  v_ok := v_ok + 1;

  -- ============================ 04 leitura andando ============================
  v_caso := '04 a leitura andando: nada_a_retomar (simulando e gravando), ativa, sem escrever nada';
  v_s1 := pg_temp._t54_snap(v_ra);
  v_j := public.ob_cx_site_retomar(v_ra);
  if v_j ->> 'acao' <> 'nada_a_retomar' or not (v_j ->> 'ativa')::boolean or (v_j ->> 'pendentes')::int <> 1
     or (v_j ->> 'dry_run')::boolean is not true then
    raise exception 'FALHOU %: simulando: %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_retomar(v_ra, 'suite-054 (sim no teste)', false);
  if v_j ->> 'acao' <> 'nada_a_retomar' or (v_j ->> 'dry_run')::boolean is not false then
    raise exception 'FALHOU %: gravando: %', v_caso, v_j;
  end if;
  v_s2 := pg_temp._t54_snap(v_ra);
  if v_s1 <> v_s2 then raise exception 'FALHOU %: escreveu numa leitura que andava', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 05 parada pelo credito, simulada ============================
  v_caso := '05 parada pelo credito do crawl4ai: a simulacao diz servico, causa, motivo e pendentes - e nada e escrito';
  v_j := public.ob_cx_site_pendencia(v_rp);
  if not (v_j ->> 'parada')::boolean or v_j ->> 'parou_por' <> 'site_credito_esgotado' or public.ob_cx_site_rodada_ativa(v_rp) then
    raise exception 'FALHOU %: a fixture nao esta parada: %', v_caso, v_j;
  end if;
  v_s1 := pg_temp._t54_snap(v_rp);
  v_j := public.ob_cx_site_retomar(v_rp);
  v_s2 := pg_temp._t54_snap(v_rp);
  if v_s1 <> v_s2 then raise exception 'FALHOU %: o dry_run escreveu', v_caso; end if;
  if v_j ->> 'acao' <> 'simulada' or (v_j ->> 'dry_run')::boolean is not true or v_j ->> 'parou_por' <> 'site_credito_esgotado'
     or v_j ->> 'motivo' <> 'no_credit' or v_j ->> 'servico' <> 'leitura_do_site' or v_j ->> 'causa' <> 'credito'
     or (v_j ->> 'pendentes')::int <> 1 or (v_j ->> 'ativa')::boolean or v_j ->> 'parada_em' is null
     or v_j ->> 'proximo' not like 'gravar%' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  if public.ob_cx_site_rodada_ativa(v_rp) then raise exception 'FALHOU %: a simulacao religou', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 06 gravando ============================
  v_caso := '06 gravando: UM site_retomado com o autor e so codigos/contadores, a rodada volta a ativa, a pendencia deixa de dizer parada; a 2a chamada nao grava';
  select max(id) into v_ev from public.ob_cx_events where round_id = v_rp and event_type = 'site_credito_esgotado';
  v_j := public.ob_cx_site_retomar(v_rp, 'suite-054 (sim no teste)', false);
  if v_j ->> 'acao' <> 'retomada' or (v_j ->> 'dry_run')::boolean is not false or not (v_j ->> 'ativa')::boolean
     or v_j ->> 'proximo' not like '%ob_cx_site_kick()%' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  select count(*) into v_n from public.ob_cx_events
   where round_id = v_rp and event_type = 'site_retomado' and actor = 'suite-054 (sim no teste)' and phase = 'enriquecendo'
     and data = jsonb_build_object('parou_por', 'site_credito_esgotado', 'motivo', 'no_credit', 'evento_da_parada', v_ev, 'pendentes', 1);
  if v_n <> 1 then raise exception 'FALHOU %: evento (achei %)', v_caso, v_n; end if;
  if not public.ob_cx_site_rodada_ativa(v_rp) then raise exception 'FALHOU %: a rodada nao voltou a ativa', v_caso; end if;
  v_j := public.ob_cx_site_pendencia(v_rp);
  if (v_j ->> 'parada')::boolean or v_j ->> 'parou_por' is not null or (v_j ->> 'pendentes')::int <> 1 then
    raise exception 'FALHOU %: pendencia depois: %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_retomar(v_rp, 'suite-054 (sim no teste)', false);
  if v_j ->> 'acao' <> 'nada_a_retomar'
     or (select count(*) from public.ob_cx_events where round_id = v_rp and event_type = 'site_retomado') <> 1 then
    raise exception 'FALHOU %: a 2a chamada: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 o servico e a causa de cada motivo ============================
  v_caso := '07 cada motivo de configuracao vira servico e causa (o ultimo evento de parada e o que vale)';
  for v_mot, v_got in select * from (values
        ('plan_cap', 'leitura_do_site/credito'), ('spend_cap', 'leitura_do_site/credito'),
        ('crawl4ai_chave_recusada', 'leitura_do_site/conta'), ('crawl4ai_403', 'leitura_do_site/conta'),
        ('openrouter_sem_credito', 'ia/credito'), ('openrouter_chave_recusada', 'ia/conta'),
        ('openrouter_modelo_indisponivel', 'ia/configuracao_da_ia'), ('openrouter_parametros_nao_suportados', 'ia/configuracao_da_ia'),
        ('openrouter_politica_de_dados', 'ia/configuracao_da_ia'), ('configuracao', '-/-')) m(mot, esp) loop
    perform pg_temp._t54_ev(v_rm, case when v_mot ~ '_cap$' then 'site_credito_esgotado' else 'site_configuracao' end,
                            jsonb_build_object('desfecho', 'configuracao', 'motivo', v_mot));
    v_j := public.ob_cx_site_retomar(v_rm);
    if v_j ->> 'acao' <> 'simulada' or v_j ->> 'motivo' <> v_mot
       or coalesce(v_j ->> 'servico', '-') || '/' || coalesce(v_j ->> 'causa', '-') <> v_got then
      raise exception 'FALHOU %: % deu %', v_caso, v_mot, v_j;
    end if;
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 08 a parada que volta depois de uma retomada ============================
  v_caso := '08 parou de novo depois da retomada: a simulacao e a gravacao apontam a parada NOVA';
  v_ev := pg_temp._t54_ev(v_rp, 'site_configuracao', '{"desfecho": "configuracao", "motivo": "openrouter_sem_credito"}');
  if public.ob_cx_site_rodada_ativa(v_rp) then raise exception 'FALHOU %: a parada nova nao parou a rodada', v_caso; end if;
  v_j := public.ob_cx_site_retomar(v_rp);
  if v_j ->> 'acao' <> 'simulada' or v_j ->> 'parou_por' <> 'site_configuracao' or v_j ->> 'servico' <> 'ia' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_retomar(v_rp, 'suite-054 (sim no teste)', false);
  if v_j ->> 'acao' <> 'retomada'
     or not exists (select 1 from public.ob_cx_events where round_id = v_rp and event_type = 'site_retomado'
                                                         and (data ->> 'evento_da_parada')::bigint = v_ev)
     or (select count(*) from public.ob_cx_events where round_id = v_rp and event_type = 'site_retomado') <> 2
     or not public.ob_cx_site_rodada_ativa(v_rp) then
    raise exception 'FALHOU %: gravando: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 a parada pelo teto nao se religa aqui ============================
  v_caso := '09 parada pelo teto: parada_pelo_teto (simulando e gravando), nada escrito, o aviso de teto continua de pe';
  v_j := public.ob_cx_site_pendencia(v_rt);
  if not (v_j ->> 'parada')::boolean or v_j ->> 'parou_por' <> 'site_teto_insuficiente' or (v_j ->> 'sem_saldo')::int <> 1 then
    raise exception 'FALHOU %: a fixture nao esta parada pelo teto: %', v_caso, v_j;
  end if;
  v_s1 := pg_temp._t54_snap(v_rt);
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L)', v_rt)), 'parada_pelo_teto');
  perform pg_temp._t54_expect(v_caso, pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L, %L, false)', v_rt, 'suite-054')), 'parada_pelo_teto');
  v_s2 := pg_temp._t54_snap(v_rt);
  if v_s1 <> v_s2 or not public.ob_cx_site_teto_avisado(v_rt) then raise exception 'FALHOU %: escreveu ou apagou o aviso', v_caso; end if;
  -- a recusa traz as duas saidas
  v_got := pg_temp._t54_try(format('select public.ob_cx_site_retomar(%L)', v_rt));
  if v_got not like '%ob_cx_site_cancel%' or v_got not like '%rodada nova com teto maior%' then
    raise exception 'FALHOU %: a recusa nao diz as duas saidas: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 o evento nao leva nome ============================
  v_caso := '10 os site_retomado da fixture nao levam nome de empresa nem de pessoa (so codigos e contadores)';
  if exists (select 1 from public.ob_cx_events e where e.round_id in (v_rp, v_rm) and e.event_type = 'site_retomado'
              and (e.data::text ilike '%zzt54%' or e.data::text ilike '%empresa%'
                   or exists (select 1 from jsonb_object_keys(e.data) k where k not in ('parou_por', 'motivo', 'evento_da_parada', 'pendentes')))) then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 nada vivo mudou ============================
  v_caso := '11 nada vivo mudou: os corpos que a retomada le ou ao lado dos quais roda seguem com o md5 de antes; ninguem fora dela a chama';
  foreach v_got in array c_vivos loop
    if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname = split_part(v_got, ':', 1) and md5(p.prosrc) = split_part(v_got, ':', 2)) then
      raise exception 'FALHOU %: % mudou', v_caso, split_part(v_got, ':', 1);
    end if;
  end loop;
  select count(*) into v_n
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname <> 'ob_cx_site_retomar' and p.prosrc like '%ob_cx_site_retomar%';
  v_n := v_n + (select count(*) from cron.job where command like '%ob_cx_site_retomar%');
  if v_n <> 0 then raise exception 'FALHOU %: % chamador(es)', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  raise exception 'PLACAR 054 %/% - suite encerrada com rollback (nada fica gravado)', v_ok, c_total;
end $suite$;
