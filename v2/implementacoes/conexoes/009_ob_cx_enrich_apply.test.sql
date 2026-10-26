-- =============================================================================
-- 009_ob_cx_enrich_apply.test.sql - Tarefa 3.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite do enriquecimento: plan, reserve, started, run_fail, harvest (o escritor unico da
-- colheita), cancel, has_work, ai_cost_record, resolve_incerto e a view ob_cx_cost_daily
-- (009_ob_cx_enrich_apply.sql, ja com o review da 3.0 - 012). Casos 25-29 e os ajustes de 05, 19, 21-24
-- vieram do review (03_task_review.md).
-- 5.0 de prd-site-empresa-e-ofertas (045, 21/10/2026): o plano soma a LINHA DO SITE no total (`custo_projetado.site_usd`,
-- a estimativa de ob_cx_site_plan - depende do cache vivo, entao o caso 01 a le do proprio plano do site) e o `completo`
-- passou a esperar os sites (o de antes e `enriquecimento_completo` - caso 18). O review da 5.0 (045d): o total soma
-- tambem a margem da reserva do site (`custo_projetado.site_margem_reserva_usd`, a do plano do site - caso 01).
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture SINTETICA
-- (conta de teste em li_senders, rodadas da oferta viva criadas pela RPC, identificadores
-- 't009-...'), e TERMINA EM `raise exception`: o placar sai na mensagem e tudo volta atras. Nao
-- apaga linha (o execute_sql do MCP recusa bloco com a palavra do apagamento).
-- =============================================================================
do $suite$
declare
  c_total  constant int := 29;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_tag    text := 't009-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_r1     uuid;
  v_r2     uuid;
  v_r3     uuid;
  v_r4     uuid;
  v_r5     uuid;
  v_run    uuid;
  v_run2   uuid;
  v_n      int;
  v_n2     int;
  v_num    numeric;
  v_num2   numeric;
  v_row    record;
  v_ids    text[];
  v_pagina jsonb;
begin
  v_acc := v_tag || '-acc';

  create function pg_temp._t09_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t09_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  -- uma linha de perfil COMO A EDGE MANDA (pickProfile): consulta = originalQuery.publicIdentifier
  create function pg_temp._t09_perfil(p_pid text, p_url text, p_nome text default 'Acme') returns jsonb
  language sql as $f$
    select jsonb_build_object(
      'consulta', p_pid, 'retornado', p_pid, 'location', 'Sao Paulo',
      'atual', jsonb_build_array(jsonb_build_object('position', 'CTO', 'companyName', p_nome, 'companyLinkedinUrl', p_url)),
      'experiencia', (select jsonb_agg(jsonb_build_object('position', 'Cargo ' || g, 'companyName', 'Empresa ' || g,
                                                          'companyLinkedinUrl', 'https://www.linkedin.com/company/e' || g || '/',
                                                          'inicio', 'Jan 2020', 'fim', 'Present'))
                        from generate_series(1, 14) g),
      'formacao', jsonb_build_array(jsonb_build_object('schoolName', 'USP', 'degree', 'BSc', 'fieldOfStudy', 'CS', 'period', '2010 - 2014')),
      'competencias', (select jsonb_agg('skill-' || g) from generate_series(1, 40) g))
  $f$;

  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 009', 'br', true);

  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-009', null, false)->>'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'en-US', 15, 'suite-009', null, false)->>'round_id')::uuid;
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 0.01, 'suite-009', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'listada' where id in (v_r1, v_r2, v_r3);

  -- r1: 5 listados (ana..eva), 1 removido na revisao, 1 fora da rede (CX-33)
  insert into public.ob_cx_round_items (round_id, public_identifier)
  select v_r1, v_tag || '-' || p from unnest(array['ana','bia','caio','davi','eva']) p;
  insert into public.ob_cx_round_items (round_id, public_identifier, status, motivo)
  values (v_r1, v_tag || '-rem', 'removido', 'tirado_na_revisao'),
         (v_r1, v_tag || '-fora', 'sem_dado', 'fora_da_rede');
  -- r2: a MESMA ana (conectada as duas contas, RF-32) + uma so dela
  insert into public.ob_cx_round_items (round_id, public_identifier)
  values (v_r2, v_tag || '-ana'), (v_r2, v_tag || '-zeca');
  -- r3: teto de US$ 0,01 e 5 pessoas (US$ 0,02)
  insert into public.ob_cx_round_items (round_id, public_identifier)
  select v_r3, v_tag || '-t' || g from generate_series(1, 5) g;

  -- ======================================================================= plan
  v_caso := '01 plan e READ-ONLY e conta reuso x a buscar x custo (empresas no pior caso) x saldo';
  select count(*) into v_n from public.ob_cx_events where round_id = v_r1;
  v_j := public.ob_cx_enrich_plan(v_r1);
  select count(*) into v_n2 from public.ob_cx_events where round_id = v_r1;
  if v_n <> v_n2 or (v_j->>'a_buscar')::int <> 5 or (v_j->'perfis'->>'listados')::int <> 5 or (v_j->>'reuso')::int <> 0
     or (v_j->'custo_projetado'->>'perfis_usd')::numeric <> 0.020
     or (v_j->'custo_projetado'->>'site_usd')::numeric <> (public.ob_cx_site_plan(v_r1)->>'custo_pior_caso_usd')::numeric
     or (v_j->'custo_projetado'->>'site_margem_reserva_usd')::numeric
        <> (public.ob_cx_site_plan(v_r1)->'orcamento'->>'margem_reserva_usd')::numeric
     or (v_j->'custo_projetado'->>'total_pior_caso_usd')::numeric
        <> 0.020 + 0.020 + 0.00005 + (v_j->'custo_projetado'->>'site_usd')::numeric
           + (v_j->'custo_projetado'->>'site_margem_reserva_usd')::numeric
     or (v_j->'orcamento'->>'saldo_usd')::numeric <> 15 or not (v_j->>'pode_iniciar')::boolean
     or exists (select 1 from public.ob_cx_enrich_runs where round_id = v_r1) then
    raise exception 'FALHOU %: eventos %->% %', v_caso, v_n, v_n2, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ==================================================================== reserve
  v_caso := '02 reserve em dry_run nao grava nada e calcula o teto do proprio run';
  v_j := public.ob_cx_enrich_reserve(v_r1, 'profile', 500, false, 'suite', true);
  if (v_j->>'itens')::int <> 5 or (v_j->>'teto_do_run_usd')::numeric <> 0.02 or v_j->'chaves' <> 'null'::jsonb
     or exists (select 1 from public.ob_cx_enrich_runs where round_id = v_r1)
     or (select phase from public.ob_cx_rounds where id = v_r1) <> 'listada' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '03 reserve gravando: run iniciado com teto, pedidos, listada -> enriquecendo, eventos autorizado + reservado';
  v_j := public.ob_cx_enrich_reserve(v_r1, 'profile', 3, false, 'suite', false);
  v_run := (v_j->>'run_id')::uuid;
  select * into v_row from public.ob_cx_enrich_runs where id = v_run;
  if v_row.status <> 'iniciado' or v_row.requested_items <> 3 or v_row.max_charge_usd <> 0.012
     or v_row.actor <> 'harvestapi~linkedin-profile-scraper'
     or (select count(*) from public.ob_cx_enrich_requests where run_id = v_run and status = 'pedido') <> 3
     or jsonb_array_length(v_j->'chaves') <> 3
     or (select phase from public.ob_cx_rounds where id = v_r1) <> 'enriquecendo'
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type in ('enriquecimento_autorizado','run_reservado')) <> 2 then
    raise exception 'FALHOU %: % run=%', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '04 pedido aberto nao e pago duas vezes: nem na mesma rodada, nem na OUTRA rodada da mesma pessoa (RF-32)';
  v_j := public.ob_cx_enrich_reserve(v_r1, 'profile', 500, false, 'suite', true);
  select count(*) into v_n from public.ob_cx_enrich_candidates(v_r2, 'profile');
  -- ana, bia, caio estao no run aberto: em r1 sobram davi e eva; em r2 a ana NAO aparece
  if (v_j->>'itens')::int <> 2 or v_n <> 1
     or exists (select 1 from public.ob_cx_enrich_candidates(v_r2, 'profile') where chave = v_tag || '-ana') then
    raise exception 'FALHOU %: r1=% r2_candidatos=%', v_caso, v_j, v_n;
  end if;
  v_ok := v_ok + 1;

  v_caso := '05 teto unico: run que nao cabe no saldo e RECUSADO (teto_insuficiente); na colheita (auto) so devolve o bloqueio';
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_reserve(%L, %L, 500, false, %L, false)', v_r3, 'profile', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'teto_insuficiente');
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r3;
  insert into public.ob_cx_events (round_id, phase, event_type, actor) values (v_r3, 'enriquecendo', 'enriquecimento_autorizado', 'suite');
  v_j := public.ob_cx_enrich_reserve(v_r3, 'profile', 500, true, 'suite', false);
  perform public.ob_cx_enrich_reserve(v_r3, 'profile', 500, true, 'suite', false);
  if v_j->>'bloqueio' <> 'teto_insuficiente' or exists (select 1 from public.ob_cx_enrich_runs where round_id = v_r3)
     or (select count(*) from public.ob_cx_events where round_id = v_r3 and event_type = 'teto_insuficiente_auto') <> 1 then
    raise exception 'FALHOU % (auto, M6: evento uma vez): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '06 queda suspeita na ultima listagem: relistar_antes (nao paga por quem talvez ja saiu); fase errada: fase_invalida';
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r2, 'listada', 'rede_listada', 'suite', '{"queda_suspeita": true}');
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_reserve(%L, %L, 500, false, %L, true)', v_r2, 'profile', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'relistar_antes');
  if (public.ob_cx_enrich_plan(v_r2)->>'bloqueio') <> 'relistar_antes' then
    raise exception 'FALHOU % (plan nao avisa)', v_caso;
  end if;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r2, 'listada', 'rede_listada', 'suite', '{"queda_suspeita": false}');
  update public.ob_cx_rounds set phase = 'triada' where id = v_r2;
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_reserve(%L, %L, 500, false, %L, true)', v_r2, 'profile', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'fase_invalida');
  update public.ob_cx_rounds set phase = 'listada' where id = v_r2;
  v_ok := v_ok + 1;

  -- ==================================================================== started
  v_caso := '07 started registra runId/datasetId (repetir e idempotente); id que nao e da Apify e recusado';
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_started(%L, %L, %L, %L, %L, false)', v_run, 'a/b', 'Ds', 'READY', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'id_apify_invalido');
  perform public.ob_cx_enrich_started(v_run, 'T09run1', 'T09ds1', 'READY', 'suite', false);
  v_j := public.ob_cx_enrich_started(v_run, 'T09run1', 'T09ds1', 'READY', 'suite', false);
  select * into v_row from public.ob_cx_enrich_runs where id = v_run;
  if v_row.status <> 'rodando' or v_row.apify_run_id <> 'T09run1' or not (v_j->>'ja_registrado')::boolean
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type = 'run_iniciado') <> 1 then
    raise exception 'FALHOU %: % %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  -- ==================================================================== harvest
  v_caso := '08 run andando: so o status; colher item ou fechar com run nao terminado e recusado (run_nao_terminou)';
  v_j := public.ob_cx_enrich_harvest(v_run, 'RUNNING', 0, '[]', false, '{}', 'suite', false);
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_harvest(%L, %L, 0, %L, false, %L, %L, false)',
                                   v_run, 'RUNNING', jsonb_build_array(pg_temp._t09_perfil(v_tag || '-ana', null)), '{}', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'run_nao_terminou');
  if v_j->>'status' <> 'rodando' or (select apify_status from public.ob_cx_enrich_runs where id = v_run) <> 'RUNNING' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '09 pagina: casa pela consulta, guarda SO o que decide (com teto), empresa ATUAL pela URL da pagina, URL de busca nao vira slug';
  -- ana: empresa por pagina; bia: URL de BUSCA; uma linha de quem NAO foi pedido; a ana DUAS vezes (vale a ultima)
  v_pagina := jsonb_build_array(
    pg_temp._t09_perfil(v_tag || '-ana', 'https://www.linkedin.com/company/' || v_tag || 'velha/', 'Velha'),
    pg_temp._t09_perfil(v_tag || '-bia', 'https://www.linkedin.com/search/results/all/?keywords=acme', 'Acme Busca'),
    pg_temp._t09_perfil(v_tag || '-intruso', 'https://www.linkedin.com/company/x/'),
    pg_temp._t09_perfil(upper(v_tag) || '-ANA', 'https://br.linkedin.com/company/' || v_tag || 'acme/', 'Acme') || '{"about": "NAO PODE SER GUARDADO"}');
  -- contadores em dry_run (nao grava nada); a colheita gravada recebe so as 2 linhas que o run devolveria
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 0, v_pagina, false, '{}', 'suite', true);
  if (v_j->>'casados')::int <> 2 or (v_j->>'nao_pedidos')::int <> 1 or (v_j->>'repetidos')::int <> 1
     or exists (select 1 from public.ob_cx_profiles where public_identifier like v_tag || '-%')
     or (select harvest_offset from public.ob_cx_enrich_runs where id = v_run) <> 0 then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_pagina := jsonb_build_array(v_pagina->1, v_pagina->3);
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 0, v_pagina, false, '{}', 'suite', false);
  select * into v_row from public.ob_cx_profiles where public_identifier = v_tag || '-ana';
  if (v_j->>'casados')::int <> 2 or (v_j->>'nao_pedidos')::int <> 0
     or v_row.company_slug <> v_tag || 'acme' or v_row.company_name <> 'Acme' or v_row.title <> 'CTO'
     or jsonb_array_length(v_row.experience) <> 10 or jsonb_array_length(v_row.skills) <> 30
     or v_row.experience->0->>'empresa_slug' <> 'e1' or v_row.cost_usd <> 0.004 or v_row.enrich_run_id <> v_run
     or row_to_json(v_row)::text like '%NAO PODE SER GUARDADO%'
     or (select company_slug from public.ob_cx_profiles where public_identifier = v_tag || '-bia') is not null
     or (select company_name from public.ob_cx_profiles where public_identifier = v_tag || '-bia') <> 'Acme Busca'
     or exists (select 1 from public.ob_cx_profiles where public_identifier = v_tag || '-intruso')
     or (v_j->'elo'->>'empresa_pagina')::int <> 1 or (v_j->'elo'->>'empresa_url_busca')::int <> 1
     or (select harvest_offset from public.ob_cx_enrich_runs where id = v_run) <> 2
     or (select count(*) from public.ob_cx_enrich_requests where run_id = v_run and status = 'colhido') <> 2 then
    raise exception 'FALHOU %: % perfil=%', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '10 pagina repetida (offset ja colhido) nao faz nada: nem perfil, nem contador';
  update public.ob_cx_profiles set title = 'MARCA' where public_identifier = v_tag || '-ana';
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 0, v_pagina, false, '{}', 'suite', false);
  if not (v_j->>'pagina_repetida')::boolean or (v_j->>'harvest_offset')::int <> 2
     or (select title from public.ob_cx_profiles where public_identifier = v_tag || '-ana') <> 'MARCA'
     or (select items_received from public.ob_cx_enrich_runs where id = v_run) <> 2 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '11 fechamento: quem faltou vira sem_dado/perfil_nao_encontrado; custo REAL (o maior) no teto unico, uma vez';
  -- caio foi pedido e nao veio. usage 0,001 (cobranca ainda nao assentou) < eventos 0,006 < piso 2 x 0,004 = 0,008
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 2, '[]', true,
           '{"usage_total_usd": 0.001, "eventos_usd": 0.006, "started_at": "2026-10-14T23:00:00Z", "finished_at": "2026-10-14T23:00:30Z"}',
           'suite', false);
  select * into v_row from public.ob_cx_enrich_runs where id = v_run;
  if v_j->>'status' <> 'colhido' or (v_j->>'marcados_sem_dado')::int <> 1 or v_row.cost_usd <> 0.008
     or (select status || '/' || motivo from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-caio')
        <> 'sem_dado/perfil_nao_encontrado'
     or (select spent_usd from public.ob_cx_rounds where id = v_r1) <> 0.008
     or extract(epoch from v_row.finished_at - v_row.started_at) <> 30
     or (select status from public.ob_cx_enrich_requests where run_id = v_run and key = v_tag || '-caio') <> 'nao_encontrado' then
    raise exception 'FALHOU %: % run=%', v_caso, v_j, row_to_json(v_row);
  end if;
  -- colher de novo um run fechado: nada muda, nem o custo
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 2, '[]', true, '{"usage_total_usd": 9}', 'suite', false);
  if not (v_j->>'ja_fechado')::boolean or (select spent_usd from public.ob_cx_rounds where id = v_r1) <> 0.008 then
    raise exception 'FALHOU % (idempotencia): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '12 removido segue removido e fora_da_rede nunca e tocado nem retentado (CX-33)';
  if (select status from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-rem') <> 'removido'
     or (select motivo from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-fora') <> 'fora_da_rede'
     or exists (select 1 from public.ob_cx_enrich_candidates(v_r1, 'profile')
                 where chave in (v_tag || '-rem', v_tag || '-fora', v_tag || '-caio')) then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  v_caso := '13 SUCCEEDED com ZERO linha e FALHA (zero_linhas): ninguem vira "nao tem dados", as chaves voltam a fila';
  v_run2 := (public.ob_cx_enrich_reserve(v_r1, 'profile', 1, false, 'suite', false)->>'run_id')::uuid;   -- davi
  perform public.ob_cx_enrich_started(v_run2, 'T09run2', 'T09ds2', 'READY', 'suite', false);
  v_j := public.ob_cx_enrich_harvest(v_run2, 'SUCCEEDED', 0, '[]', true, '{"usage_total_usd": 0}', 'suite', false);
  if v_j->>'status' <> 'falhou' or v_j->>'motivo' <> 'zero_linhas'
     or (select status from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-davi') <> 'listado'
     or not exists (select 1 from public.ob_cx_enrich_candidates(v_r1, 'profile') where chave = v_tag || '-davi')
     or (select error_code from public.ob_cx_enrich_runs where id = v_run2) <> 'zero_linhas' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '14 run FAILED: quem nao voltou fica sem_dado COM motivo; a 2a tentativa paga esgota (davi), a 1a pode retentar (eva)';
  v_run2 := (public.ob_cx_enrich_reserve(v_r1, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;   -- davi + eva
  perform public.ob_cx_enrich_started(v_run2, 'T09run3', 'T09ds3', 'READY', 'suite', false);
  v_j := public.ob_cx_enrich_harvest(v_run2, 'FAILED', 0, '[]', true, '{}', 'suite', false);
  if v_j->>'motivo' <> 'apify_run_failed' or (v_j->>'esgotados')::int <> 1
     or (select motivo from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-davi') <> 'tentativas_esgotadas'
     or (select motivo from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-eva') <> 'enriquecimento_falhou' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_enrich_reserve(v_r1, 'profile', 500, false, 'suite', false);   -- so a eva (retentar)
  v_run2 := (v_j->>'run_id')::uuid;
  if (v_j->>'retentados')::int <> 1 or (v_j->>'itens')::int <> 1
     or (select status from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-eva') <> 'listado' then
    raise exception 'FALHOU % (retentar): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '15 teto do run acabou com gente faltando: teto_do_run - nunca "nao encontrado"; e, sendo a 2a tentativa paga, esgota';
  perform public.ob_cx_enrich_started(v_run2, 'T09run4', 'T09ds4', 'READY', 'suite', false);
  -- teto 0,004 (1 item): a Apify cobrou uma linha que NAO e da eva, e a eva nao veio
  perform public.ob_cx_enrich_harvest(v_run2, 'SUCCEEDED', 0, jsonb_build_array(pg_temp._t09_perfil(v_tag || '-outra', null)), false, '{}', 'suite', false);
  v_j := public.ob_cx_enrich_harvest(v_run2, 'SUCCEEDED', 1, '[]', true, '{"usage_total_usd": 0.004}', 'suite', false);
  if v_j->>'motivo' <> 'teto_do_run' or v_j->>'status' <> 'colhido' or (v_j->>'marcados_sem_dado')::int <> 0
     or (select motivo from public.ob_cx_round_items where round_id = v_r1 and public_identifier = v_tag || '-eva') <> 'tentativas_esgotadas' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '16 empresas so depois dos perfis (aguardando_perfis); um run so com os slugs da empresa ATUAL (pagina, nunca busca)';
  insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd)
  values (v_r1, 'profile', 'x', 1, 0.004) returning id into v_run2;                     -- um perfil ainda aberto
  v_j := public.ob_cx_enrich_reserve(v_r1, 'company', 500, false, 'suite', true);
  if v_j->>'bloqueio' <> 'aguardando_perfis' then
    raise exception 'FALHOU % (sem esperar): %', v_caso, v_j;
  end if;
  update public.ob_cx_enrich_runs set status = 'falhou', error_code = 'fixture_da_suite', cost_usd = 0 where id = v_run2;
  -- ana tem pagina de empresa; bia so URL de busca; davi e eva sem perfil
  v_j := public.ob_cx_enrich_reserve(v_r1, 'company', 500, false, 'suite', false);
  v_run2 := (v_j->>'run_id')::uuid;
  if (v_j->>'itens')::int <> 1 or v_j->'chaves' <> jsonb_build_array(v_tag || 'acme')
     or (v_j->>'teto_do_run_usd')::numeric <> 0.0041 or v_j->>'actor' <> 'harvestapi~linkedin-company' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '17 colheita de empresa: casa pela URL pedida (originalQuery.search), guarda industria/porte/sede/site';
  perform public.ob_cx_enrich_started(v_run2, 'T09run6', 'T09ds6', 'READY', 'suite', false);
  v_j := public.ob_cx_enrich_harvest(v_run2, 'SUCCEEDED', 0, jsonb_build_array(jsonb_build_object(
           'consulta', 'https://www.linkedin.com/company/' || v_tag || 'acme/', 'retornado', 'https://www.linkedin.com/company/outro-nome',
           'universalName', 'outro-nome', 'name', 'Acme SA', 'industry', 'Software', 'employeeCount', 120,
           'employeeCountRange', jsonb_build_object('start', 51, 'end', 200), 'hq', 'Sao Paulo, SP', 'website', 'https://acme.com')),
         false, '{}', 'suite', false);
  select * into v_row from public.ob_cx_companies where company_slug = v_tag || 'acme';
  if v_row.name <> 'Acme SA' or v_row.industry <> 'Software' or v_row.employee_count <> 120
     or v_row.employee_count_range <> '51-200' or v_row.hq_location <> 'Sao Paulo, SP' or v_row.website <> 'https://acme.com'
     or v_row.linkedin_url <> 'https://www.linkedin.com/company/' || v_tag || 'acme/' then
    raise exception 'FALHOU %: % empresa=%', v_caso, v_j, row_to_json(v_row);
  end if;
  v_j := public.ob_cx_enrich_harvest(v_run2, 'SUCCEEDED', 1, '[]', true, '{"usage_total_usd": 0.00405}', 'suite', false);
  if v_j->>'status' <> 'colhido' or (v_j->>'custo_usd')::numeric <> 0.0041
     or exists (select 1 from public.ob_cx_enrich_candidates(v_r1, 'company')) then
    raise exception 'FALHOU % (fechamento): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '18 rodada completa: evento enriquecimento_concluido; segunda oferta sobre a mesma rede gasta ZERO (reuso)';
  select count(*) into v_n from public.ob_cx_events where round_id = v_r1 and event_type = 'enriquecimento_concluido';
  -- r2: ana ja esta no cache (reuso); zeca e novo
  v_j := public.ob_cx_enrich_plan(v_r2);
  if v_n <> 1 or (public.ob_cx_enrich_plan(v_r1)->>'enriquecimento_completo')::boolean is not true
     or (public.ob_cx_enrich_plan(v_r1)->>'completo')::boolean
        is distinct from (public.ob_cx_enrich_plan(v_r1)->'site'->>'completo')::boolean
     or (v_j->>'reuso')::int <> 1 or (v_j->>'a_buscar')::int <> 1
     or (v_j->'custo_projetado'->>'perfis_usd')::numeric <> 0.004 then
    raise exception 'FALHOU %: concluido=% plan_r2=%', v_caso, v_n, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '19 cancel (M3): run sem runId NAO e dado como cancelado de graca - fica marcado, o started manda abortar, ABORTED fecha como cancelado';
  update public.ob_cx_rounds set phase = 'listada' where id = v_r2;
  v_run := (public.ob_cx_enrich_reserve(v_r2, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;    -- zeca, sem runId
  v_j := public.ob_cx_enrich_cancel(v_r2, 'suite', false);
  if (v_j->>'runs_nao_iniciados')::int <> 1
     or (select status from public.ob_cx_enrich_runs where id = v_run) <> 'iniciado'
     or (select cancel_requested_at from public.ob_cx_enrich_runs where id = v_run) is null
     or (select cost_usd from public.ob_cx_enrich_runs where id = v_run) is not null
     or public.ob_cx_enrich_reservado(v_r2) <> 0.004 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  -- o POST que estava em andamento volta: o run e registrado e a edge recebe a ordem de abortar
  v_j2 := public.ob_cx_enrich_started(v_run, 'T09run7', 'T09ds7', 'RUNNING', 'suite', false);
  if not (v_j2->>'cancelar')::boolean then
    raise exception 'FALHOU % (started sem cancelar): %', v_caso, v_j2;
  end if;
  v_j := public.ob_cx_enrich_cancel(v_r2, 'suite', false);
  v_j2 := public.ob_cx_enrich_harvest(v_run, 'ABORTED', 0, '[]', true, '{}', 'suite', false);
  if v_j->'abortar'->0->>'apify_run_id' <> 'T09run7' or v_j2->>'status' <> 'cancelado'
     or (select motivo from public.ob_cx_round_items where round_id = v_r2 and public_identifier = v_tag || '-zeca') <> 'enriquecimento_cancelado' then
    raise exception 'FALHOU %: % %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '20 depois de cancelar, a colheita NAO encadeia nada (auto = nao_autorizado); has_work so com trabalho de verdade';
  v_j := public.ob_cx_enrich_reserve(v_r2, 'profile', 500, true, 'suite', false);
  if v_j->>'bloqueio' <> 'nao_autorizado' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_run := (public.ob_cx_enrich_reserve(v_r2, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;
  if not public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU % (has_work com run aberto = false)', v_caso;
  end if;
  v_ok := v_ok + 1;

  v_caso := '21 inicio_incerto PRENDE o teto E as chaves (M3); a conciliacao libera sem contar tentativa; recusa da Apify libera na hora';
  v_num := public.ob_cx_enrich_reservado(v_r2);
  perform public.ob_cx_enrich_run_fail(v_run, 'inicio_incerto', '{"http": 0}', 'suite', false);
  v_num2 := public.ob_cx_enrich_reservado(v_r2);
  if v_num <> 0.004 or v_num2 <> 0.004
     or exists (select 1 from public.ob_cx_enrich_candidates(v_r2, 'profile') where chave = v_tag || '-zeca')
     or (public.ob_cx_enrich_reserve(v_r2, 'profile', 500, false, 'suite', true)->>'nada_a_fazer')::boolean is not true
     or (select sum(reservado_usd) from public.ob_cx_cost_daily where round_id = v_r2) <> 0.004 then
    raise exception 'FALHOU % (preso): antes=% depois=%', v_caso, v_num, v_num2;
  end if;
  v_j := public.ob_cx_enrich_resolve_incerto(v_run, null, null, 'suite', false);
  if v_j->>'acao' <> 'liberado' or public.ob_cx_enrich_reservado(v_r2) <> 0
     or public.ob_cx_enrich_tentativas('profile', v_tag || '-zeca') <> 0
     or not exists (select 1 from public.ob_cx_enrich_candidates(v_r2, 'profile') where chave = v_tag || '-zeca') then
    raise exception 'FALHOU % (liberar): %', v_caso, v_j;
  end if;
  v_run2 := (public.ob_cx_enrich_reserve(v_r2, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;
  perform public.ob_cx_enrich_run_fail(v_run2, 'token_recusado', '{"http": 401, "tipo": "x"}', 'suite', false);
  if public.ob_cx_enrich_reservado(v_r2) <> 0
     or (select status from public.ob_cx_round_items where round_id = v_r2 and public_identifier = v_tag || '-zeca') <> 'listado'
     or (select status from public.ob_cx_enrich_requests where run_id = v_run2 and key = v_tag || '-zeca') <> 'falhou' then
    raise exception 'FALHOU % (recusa): final=%', v_caso, public.ob_cx_enrich_reservado(v_r2);
  end if;
  v_ok := v_ok + 1;

  v_caso := '22 custo de IA no MESMO teto: dry_run nao grava; custo desconhecido e recusado; gravando soma em spent_usd';
  select spent_usd into v_num from public.ob_cx_rounds where id = v_r1;
  perform public.ob_cx_ai_cost_record(v_r1, 'score', 'google/gemini-2.0-flash-001', 1000, 200, 0.0123, 'suite', true);
  v_got := pg_temp._t09_try(format('select public.ob_cx_ai_cost_record(%L, %L, %L, 1, 1, null, %L, false)', v_r1, 'score', 'm', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'custo_invalido');
  perform public.ob_cx_ai_cost_record(v_r1, 'score', 'google/gemini-2.0-flash-001', 1000, 200, 0.0123, 'suite', false);
  -- M2: US$ 0,00004 nao pode somar zero - entra 0,0001 no teto, e o exato fica guardado
  v_j := public.ob_cx_ai_cost_record(v_r1, 'score', 'google/gemini-2.0-flash-001', 10, 2, 0.00004, 'suite', false);
  if (select spent_usd from public.ob_cx_rounds where id = v_r1) <> v_num + 0.0123 + 0.0001
     or (v_j->>'cobrado_usd')::numeric <> 0.0001
     or (select cost_usd_exato from public.ob_cx_ai_calls where round_id = v_r1 and tokens_in = 10) <> 0.00004
     or (select count(*) from public.ob_cx_ai_calls where round_id = v_r1) <> 2 then
    raise exception 'FALHOU %: antes=%', v_caso, v_num;
  end if;
  v_ok := v_ok + 1;

  v_caso := '23 ob_cx_cost_daily: custo real por fonte (perfil + empresa + IA = spent_usd) e o teto preso de run aberto';
  select coalesce(sum(custo_usd), 0) into v_num from public.ob_cx_cost_daily where round_id = v_r1;
  select coalesce(sum(reservado_usd), 0) into v_num2 from public.ob_cx_cost_daily where round_id = v_r2;
  if v_num <> (select spent_usd from public.ob_cx_rounds where id = v_r1)
     or (select custo_usd from public.ob_cx_cost_daily where round_id = v_r1 and fonte = 'apify_company') <> 0.0041
     or (select custo_usd from public.ob_cx_cost_daily where round_id = v_r1 and fonte = 'openrouter_score') <> 0.0124
     or v_num2 <> 0
     or not coalesce((select reloptions @> array['security_invoker=true'] from pg_class where oid = 'public.ob_cx_cost_daily'::regclass), false) then
    raise exception 'FALHOU %: soma=% spent=% preso_r2=%', v_caso, v_num, (select spent_usd from public.ob_cx_rounds where id = v_r1), v_num2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '24 dry_run NULL e recusado em todo escritor; lock_timeout de 5s em todos; EXECUTE so para service_role';
  foreach v_got in array array[
    format('select public.ob_cx_enrich_reserve(%L, %L, 1, false, %L, null)', v_r1, 'profile', 's'),
    format('select public.ob_cx_enrich_started(%L, %L, %L, %L, %L, null)', v_run, 'A', 'B', 'READY', 's'),
    format('select public.ob_cx_enrich_run_fail(%L, %L, %L, %L, null)', v_run, 'x', '{}', 's'),
    format('select public.ob_cx_enrich_harvest(%L, %L, 0, %L, false, %L, %L, null)', v_run, 'RUNNING', '[]', '{}', 's'),
    format('select public.ob_cx_enrich_cancel(%L, %L, null)', v_r1, 's'),
    format('select public.ob_cx_ai_cost_record(%L, %L, %L, 1, 1, 0, %L, null)', v_r1, 'score', 'm', 's'),
    format('select public.ob_cx_enrich_resolve_incerto(%L, null, null, %L, null)', v_run, 's')] loop
    perform pg_temp._t09_expect(v_caso, pg_temp._t09_try(v_got), 'dry_run_nulo');
  end loop;
  select count(*) into v_n from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public'
     and p.proname in ('ob_cx_enrich_reserve','ob_cx_enrich_started','ob_cx_enrich_run_fail','ob_cx_enrich_harvest',
                       'ob_cx_enrich_cancel','ob_cx_ai_cost_record','ob_cx_enrich_resolve_incerto')
     and 'lock_timeout=5s' = any (p.proconfig) and p.prosecdef
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 7 then
    raise exception 'FALHOU % (blindados % de 7)', v_caso, v_n;
  end if;
  v_ok := v_ok + 1;

  -- ========================================================= review da 3.0
  v_r4 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-009', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'listada' where id = v_r4;
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r4, v_tag || '-k1');

  v_caso := '25 M1/M7: 2 tentativas PAGAS sem dado (zero_linhas + FAILED) e o perfil sai da fila: tentativas_esgotadas';
  v_run := (public.ob_cx_enrich_reserve(v_r4, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;
  perform public.ob_cx_enrich_started(v_run, 'T09run8a', 'T09ds8a', 'READY', 'suite', false);
  perform public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 0, '[]', true, '{}', 'suite', false);     -- zero_linhas
  if public.ob_cx_enrich_tentativas('profile', v_tag || '-k1') <> 1
     or not exists (select 1 from public.ob_cx_enrich_candidates(v_r4, 'profile') where chave = v_tag || '-k1') then
    raise exception 'FALHOU % (1a tentativa)', v_caso;
  end if;
  v_run := (public.ob_cx_enrich_reserve(v_r4, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;
  perform public.ob_cx_enrich_started(v_run, 'T09run8b', 'T09ds8b', 'READY', 'suite', false);
  v_j := public.ob_cx_enrich_harvest(v_run, 'FAILED', 0, '[]', true, '{}', 'suite', false);
  if (v_j->>'esgotados')::int <> 1
     or (select status || '/' || motivo from public.ob_cx_round_items where round_id = v_r4 and public_identifier = v_tag || '-k1')
        <> 'sem_dado/tentativas_esgotadas'
     or exists (select 1 from public.ob_cx_enrich_candidates(v_r4, 'profile'))
     or (public.ob_cx_enrich_plan(v_r4)->'sem_dado'->>'tentativas_esgotadas')::int <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '26 M1: empresa que falha 2 vezes sai dos candidatos - a colheita nao relanca o mesmo run a cada ciclo';
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r4, v_tag || '-k2');
  insert into public.ob_cx_profiles (public_identifier, company_name, company_linkedin_url, company_slug)
  values (v_tag || '-k2', 'Emp', 'https://www.linkedin.com/company/' || v_tag || 'emp/', v_tag || 'emp');
  for v_n in 1..2 loop
    v_run := (public.ob_cx_enrich_reserve(v_r4, 'company', 500, false, 'suite', false)->>'run_id')::uuid;
    if v_run is null then
      raise exception 'FALHOU % (a % tentativa nem reservou)', v_caso, v_n;
    end if;
    perform public.ob_cx_enrich_started(v_run, 'T09emp' || v_n, 'T09dse' || v_n, 'READY', 'suite', false);
    perform public.ob_cx_enrich_harvest(v_run, case when v_n = 1 then 'SUCCEEDED' else 'FAILED' end, 0, '[]', true, '{}', 'suite', false);
  end loop;
  v_j := public.ob_cx_enrich_reserve(v_r4, 'company', 500, true, 'suite', true);
  if exists (select 1 from public.ob_cx_enrich_candidates(v_r4, 'company'))
     or (v_j->>'nada_a_fazer')::boolean is not true
     or (public.ob_cx_enrich_plan(v_r4)->'empresas'->>'esgotadas')::int <> 1
     or public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '27 M7/m4/M5/M2: casa pela forma canonica (%XX e NFD), linha vazia nao e colhida, contadores somam no run, custo para cima';
  if public.ob_cx_ident_canon(normalize(v_tag || '-joão', NFD)) <> public.ob_cx_ident_canon(v_tag || '-joão')
     or public.ob_cx_ident_canon(v_tag || '-jo%C3%A3o') <> public.ob_cx_ident_canon(v_tag || '-joão')
     or public.ob_cx_url_decode('a%zzb%') <> 'a%zzb%' then
    raise exception 'FALHOU % (canonica)', v_caso;
  end if;
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r4, v_tag || '-joão'), (v_r4, v_tag || '-vazia');
  v_run := (public.ob_cx_enrich_reserve(v_r4, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;
  perform public.ob_cx_enrich_started(v_run, 'T09run9', 'T09ds9', 'READY', 'suite', false);
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 0,
           jsonb_build_array(pg_temp._t09_perfil(v_tag || '-jo%C3%A3o', 'https://www.linkedin.com/company/' || v_tag || 'jj/')),
           false, '{}', 'suite', false);
  v_j2 := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 1,
           jsonb_build_array(jsonb_build_object('consulta', v_tag || '-vazia', 'atual', '[]'::jsonb, 'experiencia', '[]'::jsonb)),
           false, '{}', 'suite', false);
  if (v_j->>'casados')::int <> 1 or (v_j2->>'vazios')::int <> 1 or (v_j2->>'casados')::int <> 0
     or not exists (select 1 from public.ob_cx_profiles where public_identifier = v_tag || '-joão')
     or exists (select 1 from public.ob_cx_profiles where public_identifier = v_tag || '-vazia') then
    raise exception 'FALHOU % (paginas): % %', v_caso, v_j, v_j2;
  end if;
  -- 2 linhas cobradas (0,008 = o teto), a vazia sem dado: teto_do_run, e o custo 0,0080001 sobe para 0,0081
  v_j := public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 2, '[]', true, '{"usage_total_usd": 0.0080001}', 'suite', false);
  select data into v_row from public.ob_cx_events where round_id = v_r4 and event_type = 'run_colhido' order by id desc limit 1;
  if (v_j->>'custo_usd')::numeric <> 0.0081 or v_j->>'motivo' <> 'teto_do_run'
     or (select harvest_stats->>'vazios' from public.ob_cx_enrich_runs where id = v_run) <> '1'
     or (select harvest_stats->>'casados' from public.ob_cx_enrich_runs where id = v_run) <> '1'
     or (select harvest_stats->>'empresa_pagina' from public.ob_cx_enrich_runs where id = v_run) <> '1'
     or (v_row.data->'contadores'->>'vazios')::int <> 1 then
    raise exception 'FALHOU % (fechamento): % evento=%', v_caso, v_j, v_row.data;
  end if;
  v_ok := v_ok + 1;

  v_caso := '28 M3: a conciliacao LIGA o run achado na Apify (a colheita segue) e so aceita run de inicio_incerto preso';
  v_run := (public.ob_cx_enrich_reserve(v_r4, 'profile', 500, false, 'suite', false)->>'run_id')::uuid;    -- vazia (1a tentativa)
  perform public.ob_cx_enrich_run_fail(v_run, 'inicio_incerto', '{}', 'suite', false);
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_resolve_incerto(%L, %L, null, %L, false)', v_run, 'T09x', 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'id_apify_invalido');
  v_j := public.ob_cx_enrich_resolve_incerto(v_run, 'T09run10', 'T09ds10', 'suite', false);
  select * into v_row from public.ob_cx_enrich_runs where id = v_run;
  if v_j->>'acao' <> 'ligado' or v_row.status <> 'rodando' or v_row.error_code is not null or v_row.apify_run_id <> 'T09run10'
     or (select count(*) from public.ob_cx_enrich_requests where run_id = v_run and status = 'pedido') <> 1 then
    raise exception 'FALHOU %: % run=%', v_caso, v_j, row_to_json(v_row);
  end if;
  v_got := pg_temp._t09_try(format('select public.ob_cx_enrich_resolve_incerto(%L, null, null, %L, false)', v_run, 'suite'));
  perform pg_temp._t09_expect(v_caso, v_got, 'estado_invalido');
  v_ok := v_ok + 1;

  v_caso := '29 M6: has_work faz a MESMA conta da reserva - lote de ate 500 que cabe acorda; nada cabe acorda UMA vez e dorme';
  -- isola o has_work (que e global): fecha o run do 28 e cancela r4, que tem a empresa do joao a buscar
  perform public.ob_cx_enrich_harvest(v_run, 'SUCCEEDED', 0, '[]', true, '{}', 'suite', false);
  perform public.ob_cx_enrich_cancel(v_r4, 'suite', false);
  if public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU % (linha de base: has_work ja era true)', v_caso;
  end if;
  v_r5 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-009', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r5;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r5, 'enriquecendo', 'enriquecimento_autorizado', 'suite', '{}');
  -- 501 perfis no cache, cada um com a sua empresa: 501 empresas a buscar, o run leva 500
  insert into public.ob_cx_round_items (round_id, public_identifier)
  select v_r5, v_tag || '-m' || g from generate_series(1, 501) g;
  insert into public.ob_cx_profiles (public_identifier, company_name, company_linkedin_url, company_slug)
  select v_tag || '-m' || g, 'E' || g, 'https://www.linkedin.com/company/' || v_tag || 'm' || g || '/', v_tag || 'm' || g
    from generate_series(1, 501) g;
  -- saldo 2,0001: cabe o lote de 500 (2,00005 -> 2,0001), nao as 501 (2,00405) que o has_work antigo somava
  update public.ob_cx_rounds set spent_usd = 12.9999 where id = v_r5;
  v_j := public.ob_cx_enrich_reserve(v_r5, 'company', 500, true, 'suite', true);
  if not public.ob_cx_enrich_has_work() or (v_j->>'itens')::int is distinct from 500 or (v_j->>'nada_a_fazer')::boolean then
    raise exception 'FALHOU % (lote que cabe e o cron dormia): %', v_caso, v_j;
  end if;
  -- saldo 2,0000: nada cabe. Acorda uma vez (o evento ainda nao existe), a reserva grava, e dorme.
  update public.ob_cx_rounds set spent_usd = 13 where id = v_r5;
  if not public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU % (nada cabe e o evento nunca seria gravado)', v_caso;
  end if;
  v_j := public.ob_cx_enrich_reserve(v_r5, 'company', 500, true, 'suite', false);
  perform public.ob_cx_enrich_reserve(v_r5, 'company', 500, true, 'suite', false);
  if v_j->>'bloqueio' <> 'teto_insuficiente' or public.ob_cx_enrich_has_work()
     or (select count(*) from public.ob_cx_events where round_id = v_r5 and event_type = 'teto_insuficiente_auto') <> 1
     or exists (select 1 from public.ob_cx_enrich_runs where round_id = v_r5) then
    raise exception 'FALHOU % (sem saldo): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 009: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 009 (enriquecimento: reserva, colheita, teto unico, custo): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
