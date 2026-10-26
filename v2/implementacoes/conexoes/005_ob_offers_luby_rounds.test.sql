-- =============================================================================
-- 005_ob_offers_luby_rounds.test.sql - Tarefa 1.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite das RPCs ob_offers_luby_upsert, ob_offers_luby_disable e ob_cx_round_create
-- (005_ob_offers_luby_rounds.sql).
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture
-- SINTETICA (contas de teste em li_senders, ofertas com id t-cx-005-*), e TERMINA EM
-- `raise exception`: o placar sai na mensagem e tudo volta atras. Nao apaga linha.
--
-- Recusa de RPC vem de `raise ... using errcode = '22023'` - constraint_name vem vazio
-- (licao da 3.0). Por isso a recusa e conferida pelo CODIGO no inicio da mensagem
-- (idioma_obrigatorio, conta_inativa, ...), nunca so pelo SQLSTATE.
--
-- 21/10/2026 (tarefa 1.0 de prd-site-empresa-e-ofertas, 039c): o upsert passou ao FORMATO 2
-- (setores, porte por mercado, cargos, sinais {texto, onde, peso}, mercados; p_by obrigatorio).
-- Os casos 01-06, 14, 19 e 21 chamam a assinatura nova; o resto (rodada, desativar, view)
-- e o mesmo. A regra fina do formato 2 (RF-03, porte, eventos) mora na suite 039.
-- =============================================================================
do $suite$
declare
  c_total  constant int := 22;
  c_sin1   constant jsonb := '[{"texto": "sinal 1", "onde": "perfil", "peso": "forte"}]';
  c_sin2   constant jsonb := '[{"texto": "sinal 1", "onde": "perfil", "peso": "forte"}, {"texto": "sinal 2", "onde": "site", "peso": "medio"}]';
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_acc    text := 't-cx-suite-005-' || replace(gen_random_uuid()::text, '-', '');
  v_off    text := 't-cx-005-' || left(replace(gen_random_uuid()::text, '-', ''), 12);
  v_inat   text := 't-cx-suite-005i-' || replace(gen_random_uuid()::text, '-', '');
  v_r1     uuid;
  v_r2     uuid;
  v_n      int;
  v_n2     int;
  v_snap1  jsonb;
  v_row    record;
begin
  create function pg_temp._t05_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  -- Confere SQLSTATE 22023 e a mensagem comecando pelo codigo.
  create function pg_temp._t05_expect(p_caso text, p_got text, p_codigo text) returns void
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
  values (v_acc, '[TESTE] cx 005', 'br', true),
         (v_inat, '[TESTE] cx 005 inativa', 'us', false);

  -- ============================ catalogo ============================
  v_caso := '01 oferta sem os campos obrigatorios nao entra, e a RPC diz TODOS os que faltam';
  v_got := pg_temp._t05_try(format(
    'select public.ob_offers_luby_upsert(%L, %L, %L, %L::text[], %L::jsonb, %L::text[], %L::text[], %L::jsonb, %L::text[], %L::text[], %L, false)',
    v_off, 'Nome', '  ', null, null, null, null, null, null, null, 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_incompleta');
  if v_got not like '%faltam resolve, setores, cargos_decidem, sinais, contraindicacoes, mercados' then
    raise exception 'FALHOU %: a mensagem tem de listar os seis: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '02 falta UM so (contraindicacoes), e e ele que a RPC nomeia';
  v_got := pg_temp._t05_try(format(
    'select public.ob_offers_luby_upsert(%L, %L, %L, %L::text[], %L::jsonb, %L::text[], %L::text[], %L::jsonb, %L::text[], %L::text[], %L, false)',
    v_off, 'Nome', 'resolve', '{seguros}', '{}', '{CTO}', null, c_sin1, '{}', '{BR}', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_incompleta');
  if v_got not like '%faltam contraindicacoes' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '03 item em branco e id fora do padrao sao recusados (sem conserto silencioso)';
  v_got := pg_temp._t05_try(format(
    'select public.ob_offers_luby_upsert(%L, %L, %L, %L::text[], %L::jsonb, %L::text[], %L::text[], %L::jsonb, %L::text[], %L::text[], %L, false)',
    v_off, 'Nome', 'resolve', '{seguros,"  "}', '{}', '{CTO}', null, c_sin1, '{contra}', '{BR}', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_invalida');
  v_got := pg_temp._t05_try(format(
    'select public.ob_offers_luby_upsert(%L, %L, %L, %L::text[], %L::jsonb, %L::text[], %L::text[], %L::jsonb, %L::text[], %L::text[], %L, false)',
    'Modernização Legado', 'Nome', 'resolve', '{seguros}', '{}', '{CTO}', null, c_sin1, '{contra}', '{BR}', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_invalida');
  v_ok := v_ok + 1;

  v_caso := '04 dry_run e o DEFAULT e nao escreve nada';
  v_j := public.ob_offers_luby_upsert(v_off, 'Oferta 005', 'resolve v1', array['seguros'], '{"BR": 200}'::jsonb,
                                      array['CTO'], null, c_sin1, array['contra 1'], array['BR'], 'suite');
  select count(*) into v_n from public.ob_offers_luby where id = v_off;
  if v_n <> 0 or (v_j->>'dry_run')::boolean is not true or v_j->>'acao' <> 'criada' then
    raise exception 'FALHOU %: linhas=% retorno=%', v_caso, v_n, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '05 cadastrar de verdade: version 1, ativa, campos aparados';
  v_j := public.ob_offers_luby_upsert(v_off, ' Oferta 005 ', 'resolve v1', array[' seguros '], '{"BR": 200}'::jsonb,
                                      array['CTO'], null, c_sin1, array['contra 1'], array['BR'], 'suite', false);
  select * into v_row from public.ob_offers_luby where id = v_off;
  if v_j->>'acao' <> 'criada' or v_row.version <> 1 or not v_row.active
     or v_row.name <> 'Oferta 005' or v_row.setores <> array['seguros'] then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '06 regravar o mesmo conteudo: sem_mudanca, version continua 1';
  v_j := public.ob_offers_luby_upsert(v_off, 'Oferta 005', 'resolve v1', array['seguros'], '{"BR": 200}'::jsonb,
                                      array['CTO'], null, c_sin1, array['contra 1'], array['BR'], 'suite', false);
  select version into v_n from public.ob_offers_luby where id = v_off;
  if v_j->>'acao' <> 'sem_mudanca' or v_n <> 1 or jsonb_array_length(v_j->'campos_mudados') <> 0 then
    raise exception 'FALHOU %: % version=%', v_caso, v_j, v_n;
  end if;
  v_ok := v_ok + 1;

  -- ============================ rodada ============================
  v_caso := '07 rodada sem idioma NAO nasce (nulo, vazio e fora da lista)';
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, null, null, %L, null, false)', v_acc, v_off, 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'idioma_obrigatorio');
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_acc, v_off, ' ', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'idioma_obrigatorio');
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_acc, v_off, 'pt', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'idioma_invalido');
  v_ok := v_ok + 1;

  v_caso := '08 rodada sem conta ativa NAO nasce (inexistente e desativada)';
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_acc || 'x', v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'conta_inexistente');
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_inat, v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'conta_inativa');
  v_ok := v_ok + 1;

  v_caso := '09 rodada sem oferta NAO nasce';
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_acc, v_off || 'x', 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_inexistente');
  v_ok := v_ok + 1;

  v_caso := '10 teto <= 0, corte fora de 0..100 e autor vazio sao recusados';
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, 0, %L, null, false)', v_acc, v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'teto_invalido');
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, 101, false)', v_acc, v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'corte_invalido');
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_acc, v_off, 'pt-BR', '  '));
  perform pg_temp._t05_expect(v_caso, v_got, 'autor_obrigatorio');
  v_ok := v_ok + 1;

  v_caso := '11 dry_run da rodada e o DEFAULT, mostra os defaults da coluna e nao escreve (nem evento)';
  select count(*) into v_n from public.ob_cx_rounds;
  select count(*) into v_n2 from public.ob_cx_events;
  v_j := public.ob_cx_round_create(v_acc, v_off, 'pt-BR', null, 'suite');
  if (v_j->>'dry_run')::boolean is not true or v_j->>'round_id' is not null
     or (v_j->>'teto_usd')::numeric <> 15 or (v_j->>'corte')::int <> 70
     or (select count(*) from public.ob_cx_rounds) <> v_n
     or (select count(*) from public.ob_cx_events) <> v_n2 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '12 criar de verdade: fase criada, oferta congelada, chave sem hifen, lote unico, evento';
  v_j := public.ob_cx_round_create(v_acc, v_off, 'pt-BR', null, 'suite', null, false);
  v_r1 := (v_j->>'round_id')::uuid;
  select * into v_row from public.ob_cx_rounds where id = v_r1;
  if v_row.phase <> 'criada' or v_row.language <> 'pt-BR' or v_row.budget_usd <> 15 or v_row.cut_score <> 70
     or v_row.copy_slug_prefix <> 'cx' || left(v_r1::text, 8) or v_row.copy_slug_prefix <> v_j->>'copy_slug_prefix'
     or v_row.batch_label <> v_j->>'batch_label'
     or v_row.batch_label !~ ('^conexoes-' || v_off || '-[0-9]{8}-' || left(v_r1::text, 8) || '$')
     or v_row.offer_snapshot->>'resolve' <> 'resolve v1' or (v_row.offer_snapshot->>'version')::int <> 1
     or v_row.offer_snapshot->'contraindicacoes' <> '["contra 1"]'::jsonb
     or v_row.created_by <> 'suite' then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  select count(*) into v_n from public.ob_cx_events
   where round_id = v_r1 and phase = 'criada' and event_type = 'rodada_criada'
     and data->>'oferta' = v_off and (data->>'oferta_versao')::int = 1 and data->>'idioma' = 'pt-BR';
  if v_n <> 1 then
    raise exception 'FALHOU %: evento rodada_criada = %', v_caso, v_n;
  end if;
  v_snap1 := v_row.offer_snapshot;
  v_ok := v_ok + 1;

  v_caso := '13 teto e corte explicitos valem';
  v_j := public.ob_cx_round_create(v_acc, v_off, 'en-US', 9.5, 'suite', 80, false);
  v_r2 := (v_j->>'round_id')::uuid;
  select * into v_row from public.ob_cx_rounds where id = v_r2;
  if v_row.budget_usd <> 9.5 or v_row.cut_score <> 80 or v_row.language <> 'en-US'
     or (v_j->>'rodadas_abertas_da_conta')::int <> 1 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '14 editar a oferta: editada, version 2, so os campos mudados';
  v_j := public.ob_offers_luby_upsert(v_off, 'Oferta 005', 'resolve v2', array['seguros'], '{"BR": 200}'::jsonb,
                                      array['CTO'], null, c_sin2, array['contra 1'], array['BR'], 'suite', false);
  if v_j->>'acao' <> 'editada' or (v_j->>'version')::int <> 2 or (v_j->>'version_anterior')::int <> 1
     or v_j->'campos_mudados' <> '["resolve","sinais"]'::jsonb then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '15 RF-14: editar a oferta NAO muda a rodada ja criada (offer_snapshot congelado)';
  if (select offer_snapshot from public.ob_cx_rounds where id = v_r1) <> v_snap1 then
    raise exception 'FALHOU %: snapshot mudou: %', v_caso, (select offer_snapshot from public.ob_cx_rounds where id = v_r1);
  end if;
  v_j := public.ob_cx_round_create(v_acc, v_off, 'pt-BR', null, 'suite', null, false);
  if (select offer_snapshot->>'resolve' from public.ob_cx_rounds where id = (v_j->>'round_id')::uuid) <> 'resolve v2'
     or (v_j->>'oferta_versao')::int <> 2 then
    raise exception 'FALHOU %: rodada nova deveria nascer com a version 2: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '16 cartao de voz: aprovar voz nova NAO muda a voz congelada na rodada';
  insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
  values (v_acc, 'aprovado', '{"tom":"v1"}', now(), 'suite');
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r1;
  update public.ob_cx_rounds
     set phase = 'voz',
         voice_id = (select id from public.ob_cx_voices where unipile_account_id = v_acc and status = 'aprovado'),
         voice_snapshot = (select card from public.ob_cx_voices where unipile_account_id = v_acc and status = 'aprovado')
   where id = v_r1;
  update public.ob_cx_rounds set phase = 'copy', copy_toques = 2, copy_char_limit = 600 where id = v_r1;  -- 9.0: CHECK da 6.0
  update public.ob_cx_voices set status = 'arquivado' where unipile_account_id = v_acc and status = 'aprovado';
  insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
  values (v_acc, 'aprovado', '{"tom":"v2"}', now(), 'suite');
  if (select voice_snapshot from public.ob_cx_rounds where id = v_r1) <> '{"tom":"v1"}'::jsonb then
    raise exception 'FALHOU %: voz da rodada mudou', v_caso;
  end if;
  v_ok := v_ok + 1;

  v_caso := '17 desativar: dry_run nao muda; de verdade some da escolha; repetir e ja_desativada';
  v_j := public.ob_offers_luby_disable(v_off, 'suite');
  if (select active from public.ob_offers_luby where id = v_off) is not true or v_j->>'acao' <> 'desativada'
     or (v_j->>'rodadas_em_andamento')::int <> 3 then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_offers_luby_disable(v_off, 'suite', false);
  select * into v_row from public.ob_offers_luby where id = v_off;
  if v_row.active or v_row.disabled_at is null or v_j->>'acao' <> 'desativada' then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_j := public.ob_offers_luby_disable(v_off, 'suite', false);
  if v_j->>'acao' <> 'ja_desativada' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_got := pg_temp._t05_try(format('select public.ob_offers_luby_disable(%L, %L, false)', v_off || 'x', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_inexistente');
  v_ok := v_ok + 1;

  v_caso := '18 rodada em oferta desativada NAO nasce, e as ja criadas seguem intactas';
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, false)', v_acc, v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'oferta_desativada');
  if (select offer_snapshot from public.ob_cx_rounds where id = v_r1) <> v_snap1
     or (select phase from public.ob_cx_rounds where id = v_r1) <> 'copy' then
    raise exception 'FALHOU %: a rodada ja criada mudou', v_caso;
  end if;
  v_ok := v_ok + 1;

  v_caso := '19 editar oferta desativada a reativa (reativada), sem subir version se o conteudo e o mesmo';
  v_j := public.ob_offers_luby_upsert(v_off, 'Oferta 005', 'resolve v2', array['seguros'], '{"BR": 200}'::jsonb,
                                      array['CTO'], null, c_sin2, array['contra 1'], array['BR'], 'suite', false);
  select * into v_row from public.ob_offers_luby where id = v_off;
  if v_j->>'acao' <> 'reativada' or not v_row.active or v_row.disabled_at is not null or v_row.version <> 2 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '20 view da rodada recem-criada: uma linha, fase criada, zero item, gasto 0 de 15';
  select * into v_row from public.ob_cx_round_status where round_id = v_r2;
  select count(*) into v_n from public.ob_cx_round_status where round_id = v_r2;
  if v_n <> 1 or v_row.phase <> 'criada' or v_row.itens <> 0 or v_row.spent_usd <> 0 or v_row.budget_usd <> 9.5
     or v_row.oferta <> 'Oferta 005' or v_row.oferta_versao <> 1 or v_row.conta <> '[TESTE] cx 005' then
    raise exception 'FALHOU %: n=% %', v_caso, v_n, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '21 dry_run NULO e recusado nas tres (nao e simular, e nao responde como se tivesse gravado)';
  v_got := pg_temp._t05_try(format(
    'select public.ob_offers_luby_upsert(%L, %L, %L, %L::text[], %L::jsonb, %L::text[], %L::text[], %L::jsonb, %L::text[], %L::text[], %L, null)',
    v_off, 'Oferta 005', 'r', '{seguros}', '{}', '{CTO}', null, c_sin1, '{c}', '{BR}', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'dry_run_nulo');
  v_got := pg_temp._t05_try(format('select public.ob_offers_luby_disable(%L, %L, null)', v_off, 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'dry_run_nulo');
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, null, %L, null, null)', v_acc, v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'dry_run_nulo');
  v_ok := v_ok + 1;

  v_caso := '22 teto que arredonda para zero e recusado com codigo; id da oferta com caixa e espaco e achado';
  v_got := pg_temp._t05_try(format('select public.ob_cx_round_create(%L, %L, %L, 0.001, %L, null, false)', v_acc, v_off, 'pt-BR', 'suite'));
  perform pg_temp._t05_expect(v_caso, v_got, 'teto_invalido');
  v_j := public.ob_cx_round_create(v_acc, '  ' || upper(v_off) || ' ', 'pt-BR', null, 'suite');
  if v_j->>'oferta' <> v_off then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 005: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 005 (RPCs do catalogo e da rodada): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
