-- =============================================================================
-- 007_ob_cx_network_apply.test.sql - Tarefa 2.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite dos escritores da listagem: ob_cx_network_apply, ob_cx_list_finish,
-- ob_cx_list_fail e ob_cx_norm_identifier (007_ob_cx_network_apply.sql).
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture
-- SINTETICA (conta de teste em li_senders, rodadas da oferta viva criadas pela RPC),
-- e TERMINA EM `raise exception`: o placar sai na mensagem e tudo volta atras. Nao
-- apaga linha (o execute_sql do MCP recusa bloco com a palavra do apagamento).
--
-- Recusa conferida pelo CODIGO no inicio da mensagem + SQLSTATE 22023 (licao da 3.0:
-- constraint_name vem vazio em raise).
-- =============================================================================
do $suite$
declare
  c_total  constant int := 22;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_acc    text := 't-cx-suite-007-' || replace(gen_random_uuid()::text, '-', '');
  v_r1     uuid;
  v_r2     uuid;
  v_p1     jsonb;
  v_p2     jsonb;
  v_ids    text[];
  v_n      int;
  v_n2     int;
  v_row    record;
  v_ms     bigint := 1700000000000;   -- 2023-11-14T22:13:20Z
begin
  create function pg_temp._t07_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t07_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 007', 'br', true);

  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-007', null, false)->>'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'en-US', null, 'suite-007', null, false)->>'round_id')::uuid;

  -- Pagina 1: 6 itens CRUS como a Unipile devolve. Dentro dela:
  --   'Ana-Silva ' com caixa e espaco (vira ana-silva); headline de 600 (corta em 500);
  --   created_at em ms; chave a mais (profile_picture_url) que nao pode ir a lugar nenhum;
  --   'bruno' DUAS vezes (vale a ultima: headline 'B2'); um sem identificador; um com '/';
  --   'carla' com created_at em TEXTO (data_invalida, connected_at nulo).
  v_p1 := jsonb_build_array(
    jsonb_build_object('object','UserRelation','first_name','Ana','last_name','Silva','headline', repeat('h', 600),
                       'public_identifier','Ana-Silva ','public_profile_url','https://www.linkedin.com/in/Ana-Silva',
                       'created_at', v_ms, 'member_id','ACoA1','member_urn','urn:li:member:1',
                       'connection_urn','urn:li:fsd_connection:1','profile_picture_url','https://x/y.jpg'),
    jsonb_build_object('first_name','Bruno','headline','B1','public_identifier','bruno','created_at', v_ms),
    jsonb_build_object('first_name','Bruno','headline','B2','public_identifier','bruno','created_at', v_ms + 1000),
    jsonb_build_object('first_name','Sem','headline','x'),
    jsonb_build_object('first_name','Barra','public_identifier','a/b'),
    jsonb_build_object('first_name','Carla','public_identifier','carla','created_at','2023-01-01'));
  -- Pagina 2: dois novos e um que ja estava na 1 (cursor que repete gente nao duplica).
  v_p2 := jsonb_build_array(
    jsonb_build_object('first_name','Davi','public_identifier','davi','created_at', v_ms),
    jsonb_build_object('first_name','Eva','public_identifier','eva-x','created_at', v_ms),
    jsonb_build_object('first_name','Ana','public_identifier','ana-silva','created_at', v_ms));
  v_ids := array['ana-silva','bruno','carla','davi','eva-x'];

  -- ============================ recusas ============================
  v_caso := '01 dry_run NULO, pagina que nao e array e rodada inexistente sao recusados com codigo';
  v_got := pg_temp._t07_try(format('select public.ob_cx_network_apply(%L, %L::jsonb, null)', v_r1, v_p1));
  perform pg_temp._t07_expect(v_caso, v_got, 'dry_run_nulo');
  v_got := pg_temp._t07_try(format('select public.ob_cx_network_apply(%L, %L::jsonb, false)', v_r1, '{"items":[]}'));
  perform pg_temp._t07_expect(v_caso, v_got, 'pagina_invalida');
  v_got := pg_temp._t07_try(format('select public.ob_cx_network_apply(%L, %L::jsonb, false)', gen_random_uuid(), v_p1));
  perform pg_temp._t07_expect(v_caso, v_got, 'rodada_inexistente');
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 1, %L::jsonb, %L, null)', v_r1, v_ids, '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'dry_run_nulo');
  v_ok := v_ok + 1;

  v_caso := '02 normalizador: minusculas e sem espaco; / espaco ? # e vazio viram NULL';
  if public.ob_cx_norm_identifier('  Ana-Silva ') <> 'ana-silva'
     or public.ob_cx_norm_identifier('a/b') is not null or public.ob_cx_norm_identifier('a b') is not null
     or public.ob_cx_norm_identifier('a?b') is not null or public.ob_cx_norm_identifier('') is not null
     or public.ob_cx_norm_identifier(null) is not null
     or public.ob_cx_norm_identifier('jos%C3%A9') <> 'jos%c3%a9' then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ dry_run ============================
  v_caso := '03 dry_run da pagina conta o que aconteceria e NAO escreve nada';
  v_j := public.ob_cx_network_apply(v_r1, v_p1);   -- default = simular
  select count(*) into v_n from public.ob_cx_network where unipile_account_id = v_acc;
  select count(*) into v_n2 from public.ob_cx_round_items where round_id = v_r1;
  if (v_j->>'dry_run')::boolean is not true or (v_j->>'recebidos')::int <> 6 or (v_j->>'validos')::int <> 3
     or (v_j->>'sem_identificador')::int <> 2 or (v_j->>'repetidos')::int <> 1 or (v_j->>'data_invalida')::int <> 1
     or (v_j->>'novos_na_rede')::int <> 3 or (v_j->>'novos_na_rodada')::int <> 3 or v_n <> 0 or v_n2 <> 0 then
    raise exception 'FALHOU %: % rede=% itens=%', v_caso, v_j, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ gravar ============================
  v_caso := '04 pagina 1 grava 3 pessoas na rede e 3 itens listado; contadores batem';
  v_j := public.ob_cx_network_apply(v_r1, v_p1, false);
  select count(*) into v_n from public.ob_cx_network where unipile_account_id = v_acc;
  select count(*) into v_n2 from public.ob_cx_round_items where round_id = v_r1 and status = 'listado';
  if (v_j->>'novos_na_rede')::int <> 3 or (v_j->>'atualizados_na_rede')::int <> 0
     or (v_j->>'novos_na_rodada')::int <> 3 or v_n <> 3 or v_n2 <> 3 then
    raise exception 'FALHOU %: % rede=% itens=%', v_caso, v_j, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '05 mapeamento: minusculas, headline cortada em 500, created_at(ms) -> connected_at, urns guardados';
  select * into v_row from public.ob_cx_network where unipile_account_id = v_acc and public_identifier = 'ana-silva';
  if not found or v_row.first_name <> 'Ana' or char_length(v_row.headline) <> 500
     or v_row.connected_at <> to_timestamp(v_ms / 1000.0) or v_row.member_id <> 'ACoA1'
     or v_row.member_urn <> 'urn:li:member:1' or v_row.connection_urn <> 'urn:li:fsd_connection:1'
     or v_row.public_profile_url <> 'https://www.linkedin.com/in/Ana-Silva' then
    raise exception 'FALHOU %: %', v_caso, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '06 repetido na pagina: vale a ULTIMA ocorrencia; data em texto vira NULL (nao data errada)';
  select * into v_row from public.ob_cx_network where unipile_account_id = v_acc and public_identifier = 'bruno';
  if v_row.headline <> 'B2' or v_row.connected_at <> to_timestamp((v_ms + 1000) / 1000.0) then
    raise exception 'FALHOU % (bruno): %', v_caso, row_to_json(v_row);
  end if;
  select * into v_row from public.ob_cx_network where unipile_account_id = v_acc and public_identifier = 'carla';
  if v_row.connected_at is not null then
    raise exception 'FALHOU % (carla): %', v_caso, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '07 o escritor nao grava o que nao e da lista: a foto e o `object` da pagina nao aparecem em linha nenhuma';
  select count(*) into v_n from public.ob_cx_network n
   where n.unipile_account_id = v_acc
     and (row_to_json(n)::text like '%y.jpg%' or row_to_json(n)::text like '%UserRelation%');
  select count(*) into v_n2 from public.ob_cx_round_items it
   where it.round_id = v_r1 and (row_to_json(it)::text like '%y.jpg%' or row_to_json(it)::text like '%Ana%');
  if v_n <> 0 or v_n2 <> 0 then
    raise exception 'FALHOU %: rede=% itens=%', v_caso, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '08 a MESMA pagina de novo: novos 0, so atualiza; nenhuma linha nova na rede nem na rodada';
  v_j := public.ob_cx_network_apply(v_r1, v_p1, false);
  select count(*) into v_n from public.ob_cx_network where unipile_account_id = v_acc;
  select count(*) into v_n2 from public.ob_cx_round_items where round_id = v_r1;
  if (v_j->>'novos_na_rede')::int <> 0 or (v_j->>'atualizados_na_rede')::int <> 3
     or (v_j->>'novos_na_rodada')::int <> 0 or v_n <> 3 or v_n2 <> 3 then
    raise exception 'FALHOU %: % rede=% itens=%', v_caso, v_j, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '09 interrompida na pagina 2: o finish recusa (contagem_divergente) e a fase NAO anda';
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 2, %L::jsonb, %L, false)',
                                   v_r1, v_ids, '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'contagem_divergente');
  -- e em dry_run a mesma conta aparece, sem recusar: faltam os 2 da pagina 2
  v_j := public.ob_cx_list_finish(v_r1, v_ids, 2, '{}'::jsonb, 'suite');
  select phase into v_got from public.ob_cx_rounds where id = v_r1;
  if (v_j->>'faltam_na_rede')::int <> 2 or (v_j->>'faltam_na_rodada')::int <> 2 or v_got <> 'criada' then
    raise exception 'FALHOU %: % fase=%', v_caso, v_j, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '10 retomada = relistar do zero: paginas 1 e 2, finish fecha com 5 itens, sem perdido nem duplicado';
  perform public.ob_cx_network_apply(v_r1, v_p1, false);
  v_j := public.ob_cx_network_apply(v_r1, v_p2, false);
  if (v_j->>'novos_na_rodada')::int <> 2 or (v_j->>'atualizados_na_rede')::int <> 1 then
    raise exception 'FALHOU % (pagina 2): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_list_finish(v_r1, v_ids || array['ANA-SILVA'], 2,
                                  '{"novos_na_rodada":2,"sem_identificador":2,"texto":"nao entra"}'::jsonb, 'suite', false);
  select count(*) into v_n from public.ob_cx_round_items where round_id = v_r1;
  select count(distinct public_identifier) into v_n2 from public.ob_cx_round_items where round_id = v_r1;
  if v_j->>'fase' <> 'listada' or (v_j->>'itens')::int <> 5 or (v_j->>'faltam_na_rede')::int <> 0
     or (v_j->>'relistagem')::boolean or v_n <> 5 or v_n2 <> 5 then
    raise exception 'FALHOU %: % itens=% distintos=%', v_caso, v_j, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '11 criada -> listada com UM evento rede_listada: contadores numericos sim, texto nao';
  select * into v_row from public.ob_cx_rounds where id = v_r1;
  select count(*) into v_n from public.ob_cx_events where round_id = v_r1 and event_type = 'rede_listada';
  select data into v_j from public.ob_cx_events where round_id = v_r1 and event_type = 'rede_listada';
  if v_row.phase <> 'listada' or v_n <> 1
     or (v_j->>'itens')::int <> 5 or (v_j->>'paginas')::int <> 2 or (v_j->>'novos_na_rodada')::int <> 2
     or v_j ? 'texto' or (v_j->>'relistagem')::boolean then
    raise exception 'FALHOU %: fase=% eventos=% %', v_caso, v_row.phase, v_n, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '12 item que a revisao removeu NAO reabre ao relistar; relistagem nao cria linha e segue listada';
  update public.ob_cx_round_items set status = 'removido', motivo = 'suite: tirado na revisao'
   where round_id = v_r1 and public_identifier = 'bruno';
  perform public.ob_cx_network_apply(v_r1, v_p1, false);
  v_j := public.ob_cx_network_apply(v_r1, v_p2, false);
  select status into v_got from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'bruno';
  select count(*) into v_n from public.ob_cx_round_items where round_id = v_r1;
  select count(*) into v_n2 from public.ob_cx_network where unipile_account_id = v_acc;
  if v_got <> 'removido' or v_n <> 5 or v_n2 <> 5 or (v_j->>'novos_na_rodada')::int <> 0 then
    raise exception 'FALHOU %: bruno=% itens=% rede=% %', v_caso, v_got, v_n, v_n2, v_j;
  end if;
  v_j := public.ob_cx_list_finish(v_r1, v_ids, 2, '{}'::jsonb, 'suite', false);
  select count(*) into v_n from public.ob_cx_events where round_id = v_r1 and event_type = 'rede_listada';
  if v_j->>'fase' <> 'listada' or not (v_j->>'relistagem')::boolean or v_n <> 2 then
    raise exception 'FALHOU % (finish): % eventos=%', v_caso, v_j, v_n;
  end if;
  v_ok := v_ok + 1;

  v_caso := '13 valor ausente na relistagem nao apaga o que havia; valor novo vence';
  perform public.ob_cx_network_apply(v_r1, '[{"public_identifier":"davi","headline":"Nova"}]'::jsonb, false);
  perform public.ob_cx_network_apply(v_r1, '[{"public_identifier":"davi"}]'::jsonb, false);
  select * into v_row from public.ob_cx_network where unipile_account_id = v_acc and public_identifier = 'davi';
  if v_row.first_name <> 'Davi' or v_row.headline <> 'Nova' or v_row.connected_at <> to_timestamp(v_ms / 1000.0) then
    raise exception 'FALHOU %: %', v_caso, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '14 outra rodada da MESMA conta reusa o cache: novos na rede 0, novos na rodada 5';
  perform public.ob_cx_network_apply(v_r2, v_p1, false);
  v_j := public.ob_cx_network_apply(v_r2, v_p2, false);
  select count(*) into v_n from public.ob_cx_round_items where round_id = v_r2;
  select count(*) into v_n2 from public.ob_cx_network where unipile_account_id = v_acc;
  if v_n <> 5 or v_n2 <> 5 or (v_j->>'novos_na_rede')::int <> 0 then
    raise exception 'FALHOU %: itens_r2=% rede=% %', v_caso, v_n, v_n2, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '15 finish em dry_run nao anda a fase nem grava evento (r2 segue criada)';
  v_j := public.ob_cx_list_finish(v_r2, v_ids, 2, '{}'::jsonb, 'suite');
  select phase into v_got from public.ob_cx_rounds where id = v_r2;
  select count(*) into v_n from public.ob_cx_events where round_id = v_r2 and event_type = 'rede_listada';
  if v_got <> 'criada' or v_n <> 0 or v_j->>'fase_se_gravar' <> 'listada' or v_j->>'fase' <> 'criada' then
    raise exception 'FALHOU %: fase=% eventos=% %', v_caso, v_got, v_n, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '16 lista vazia e FALHA (rede_vazia), inclusive so com identificadores invalidos; a fase nao anda';
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 1, %L::jsonb, %L, false)',
                                   v_r2, '{}', '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'rede_vazia');
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 1, %L::jsonb, %L, false)',
                                   v_r2, array['a/b', ' '], '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'rede_vazia');
  select phase into v_got from public.ob_cx_rounds where id = v_r2;
  if v_got <> 'criada' then
    raise exception 'FALHOU %: fase=%', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '17 fora de criada/listada a rede nao e listada (fase_invalida) - nem pagina nem finish';
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r2;
  v_got := pg_temp._t07_try(format('select public.ob_cx_network_apply(%L, %L::jsonb, false)', v_r2, v_p2));
  perform pg_temp._t07_expect(v_caso, v_got, 'fase_invalida');
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 2, %L::jsonb, %L, false)',
                                   v_r2, v_ids, '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'fase_invalida');
  v_ok := v_ok + 1;

  v_caso := '18 falha vai para a trilha com motivo nomeado e detalhe so numerico + tipo; dry_run nao grava; motivo livre e recusado';
  v_j := public.ob_cx_list_fail(v_r1, 'conta_desconectada',
           '{"http":401,"tipo":"errors/disconnected_account","pagina":1,"corpo":"texto do provedor"}'::jsonb);
  select count(*) into v_n from public.ob_cx_events where round_id = v_r1 and event_type = 'listagem_falhou';
  if v_n <> 0 then
    raise exception 'FALHOU % (dry_run gravou)', v_caso;
  end if;
  perform public.ob_cx_list_fail(v_r1, 'conta_desconectada',
           '{"http":401,"tipo":"errors/disconnected_account","pagina":1,"corpo":"texto do provedor"}'::jsonb,
           'suite', false);
  select data, phase into v_row from public.ob_cx_events where round_id = v_r1 and event_type = 'listagem_falhou';
  if v_row.data->>'motivo' <> 'conta_desconectada' or (v_row.data->>'http')::int <> 401
     or v_row.data->>'tipo' <> 'errors/disconnected_account' or v_row.data ? 'corpo' or v_row.phase <> 'listada' then
    raise exception 'FALHOU %: %', v_caso, row_to_json(v_row);
  end if;
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_fail(%L, %L, %L::jsonb, %L, false)',
                                   v_r1, 'A conta caiu!', '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'motivo_invalido');
  if has_function_privilege('anon', 'public.ob_cx_network_apply(uuid, jsonb, boolean)', 'execute')
     or has_function_privilege('authenticated', 'public.ob_cx_list_finish(uuid, text[], integer, jsonb, text, boolean)', 'execute')
     or has_function_privilege('authenticated', 'public.ob_cx_list_fail(uuid, text, jsonb, text, boolean)', 'execute')
     or not has_function_privilege('service_role', 'public.ob_cx_network_apply(uuid, jsonb, boolean)', 'execute') then
    raise exception 'FALHOU % (EXECUTE so para service_role)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ review da 2.0 ============================
  v_caso := '19 created_at NUMERICO fora da janela (antes de 2003 e no futuro) vira NULL + data_invalida, nunca data errada';
  v_j := public.ob_cx_network_apply(v_r1,
           '[{"public_identifier":"velho","created_at":1000},{"public_identifier":"futuro","created_at":99999999999999}]'::jsonb);
  if (v_j->>'data_invalida')::int <> 2 or (v_j->>'validos')::int <> 2 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '20 recusas com codigo: pagina com mais de 1000, finish sem autor, finish sem pagina, falha de rodada inexistente';
  v_got := pg_temp._t07_try(format('select public.ob_cx_network_apply(%L, %L::jsonb, true)', v_r1,
             (select jsonb_agg(jsonb_build_object('public_identifier', 'p' || g)) from generate_series(1, 1001) g)));
  perform pg_temp._t07_expect(v_caso, v_got, 'pagina_invalida');
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 2, %L::jsonb, %L, false)', v_r1, v_ids, '{}', '  '));
  perform pg_temp._t07_expect(v_caso, v_got, 'autor_obrigatorio');
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_finish(%L, %L::text[], 0, %L::jsonb, %L, false)', v_r1, v_ids, '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'paginas_invalidas');
  v_got := pg_temp._t07_try(format('select public.ob_cx_list_fail(%L, %L, %L::jsonb, %L, false)', gen_random_uuid(), 'http_429', '{}', 'suite'));
  perform pg_temp._t07_expect(v_caso, v_got, 'rodada_inexistente');
  v_ok := v_ok + 1;

  v_caso := '21 CX-33: quem estava listado e sumiu da lista vira sem_dado/fora_da_rede; removido NAO e tocado; reaparecer devolve a listado';
  -- r1 esta em listada com ana, bruno (removido), carla, davi, eva-x. A lista agora nao traz carla nem bruno.
  v_j := public.ob_cx_list_finish(v_r1, array['ana-silva','davi','eva-x'], 1, '{}'::jsonb, 'suite');   -- dry_run
  select status into v_got from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'carla';
  if (v_j->>'fora_desta_listagem')::int <> 2 or (v_j->>'marcados_fora_da_rede')::int <> 1 or v_got <> 'listado' then
    raise exception 'FALHOU % (dry_run): % carla=%', v_caso, v_j, v_got;
  end if;
  v_j := public.ob_cx_list_finish(v_r1, array['ana-silva','davi','eva-x'], 1, '{}'::jsonb, 'suite', false);
  select status || '/' || coalesce(motivo, '') into v_got from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'carla';
  select status into v_row from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'bruno';
  if v_got <> 'sem_dado/fora_da_rede' or v_row.status <> 'removido' or (v_j->>'marcados_fora_da_rede')::int <> 1 then
    raise exception 'FALHOU % (marcar): carla=% bruno=% %', v_caso, v_got, v_row.status, v_j;
  end if;
  -- carla e bruno reaparecem: carla volta a listado; bruno segue removido
  v_j := public.ob_cx_network_apply(v_r1, v_p1, false);
  select status || '/' || coalesce(motivo, '') into v_got from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'carla';
  select status into v_row from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'bruno';
  if v_got <> 'listado/' or v_row.status <> 'removido' or (v_j->>'voltaram_a_rede')::int <> 1 or (v_j->>'novos_na_rodada')::int <> 0 then
    raise exception 'FALHOU % (voltar): carla=% bruno=% %', v_caso, v_got, v_row.status, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '22 N2: queda suspeita (> 20 e > 10%) fecha a fase mas NAO marca ninguem; m4: lock_timeout nas tres RPCs';
  perform public.ob_cx_network_apply(v_r1,
    (select jsonb_agg(jsonb_build_object('public_identifier', 'q' || g)) from generate_series(1, 30) g), false);
  -- a lista volta so com os 5 de antes: 30 'listado' sumiram de uma vez (lista truncada?)
  v_j := public.ob_cx_list_finish(v_r1, v_ids, 1, '{}'::jsonb, 'suite', false);
  select count(*) into v_n from public.ob_cx_round_items
   where round_id = v_r1 and public_identifier like 'q%' and status = 'listado';
  select data into v_row from public.ob_cx_events where round_id = v_r1 and event_type = 'rede_listada'
   order by id desc limit 1;
  if not (v_j->>'queda_suspeita')::boolean or (v_j->>'marcados_fora_da_rede')::int <> 0 or v_n <> 30
     or not (v_row.data->>'queda_suspeita')::boolean then
    raise exception 'FALHOU %: % listados_q=% evento=%', v_caso, v_j, v_n, v_row.data;
  end if;
  select count(*) into v_n from pg_proc
   where oid in ('public.ob_cx_network_apply(uuid, jsonb, boolean)'::regprocedure,
                 'public.ob_cx_list_finish(uuid, text[], integer, jsonb, text, boolean)'::regprocedure,
                 'public.ob_cx_list_fail(uuid, text, jsonb, text, boolean)'::regprocedure)
     and 'lock_timeout=5s' = any (proconfig);
  if v_n <> 3 then
    raise exception 'FALHOU % (lock_timeout em % de 3)', v_caso, v_n;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 007: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 007 (escritores da listagem da rede): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
