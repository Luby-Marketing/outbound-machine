-- =============================================================================
-- 004_ob_cx_schema.test.sql - Tarefa 1.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite do ESQUEMA ob_cx_* + ob_offers_luby (004_ob_cx_schema.sql).
--
-- Como rodar: no envelope de md5 (README.md, "Como rodar as suites") pelo execute_sql,
-- ou colado inteiro no SQL Editor. Cria fixture SINTETICA (conta, campanha, lead,
-- oferta), afirma, e TERMINA EM `raise exception` de proposito: e assim que o placar
-- aparece E que tudo volta atras. Ao fim, zero rodada existe.
--
-- Este arquivo NAO apaga linha nenhuma (o execute_sql do MCP recusa o bloco que
-- contenha o comando). A cascata da rodada e o SET NULL do lead sao provados aqui
-- pelo CATALOGO (asercoes 27-29) e, por comportamento, na suite irma
-- 004_ob_cx_schema.apagamento.test.sql, que roda pelo SQL Editor.
--
-- Cada recusa e conferida pelo NOME da constraint (ou do indice, no unico parcial)
-- e pelo SQLSTATE - nunca so pelo SQLSTATE (licao: CHECK vizinho faz a asercao
-- passar pelo motivo errado). Cada INSERT de recusa preenche os campos vizinhos
-- para sobrar so o CHECK em teste.
-- =============================================================================
do $suite$
declare
  c_total  constant int := 38;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_acc    text := 't-cx-suite-004-' || replace(gen_random_uuid()::text, '-', '');
  v_acc_b  text := 't-cx-suite-004b-' || replace(gen_random_uuid()::text, '-', '');
  v_offer  text := 't-cx-004-' || left(replace(gen_random_uuid()::text, '-', ''), 12);
  v_snap   jsonb;
  v_r1     uuid := gen_random_uuid();
  v_r2     uuid := gen_random_uuid();
  v_r3     uuid;
  v_r      uuid;
  v_camp   uuid;
  v_lead   uuid;
  v_voice  uuid;
  v_run    uuid;
  v_txt    text;
  v_n      int;
  v_ts     timestamptz;
  v_row    record;
  -- colunas minimas validas de uma rodada (para isolar um CHECK por vez)
  c_cols   constant text := '(id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by';
begin
  -- -------------------- helpers (pg_temp: somem no rollback) --------------------
  -- Executa um comando; devolve 'OK' ou 'SQLSTATE|constraint|coluna|mensagem'.
  create function pg_temp._t04_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; c text; col text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, c = constraint_name, col = column_name, m = message_text;
    return s || '|' || coalesce(c, '') || '|' || coalesce(col, '') || '|' || m;
  end $f$;

  -- Confere SQLSTATE + nome (constraint/indice) ou, se p_nome comeca com 'col:', a coluna.
  create function pg_temp._t04_expect(p_caso text, p_got text, p_state text, p_nome text) returns void
  language plpgsql as $f$
  declare a text[] := string_to_array(p_got, '|');
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava % % e o comando PASSOU', p_caso, p_state, p_nome;
    end if;
    if a[1] <> p_state then
      raise exception 'FALHOU %: esperava SQLSTATE % (%), veio %', p_caso, p_state, p_nome, p_got;
    end if;
    if p_nome like 'col:%' then
      if a[3] <> substr(p_nome, 5) then
        raise exception 'FALHOU %: esperava coluna %, veio %', p_caso, substr(p_nome, 5), p_got;
      end if;
    elsif p_nome like 'msg:%' then
      if position(substr(p_nome, 5) in a[4]) <> 1 then
        raise exception 'FALHOU %: esperava mensagem comecando por %, veio %', p_caso, substr(p_nome, 5), p_got;
      end if;
    elsif a[2] <> p_nome then
      raise exception 'FALHOU %: esperava constraint %, veio %', p_caso, p_nome, p_got;
    end if;
  end $f$;

  -- -------------------- fixture sintetica --------------------
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc,   '[TESTE] cx 004', 'br', true),
         (v_acc_b, '[TESTE] cx 004 b', 'us', true);

  insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes, created_by)
  values (v_offer, 'Oferta de teste', 'resolve algo', 'para alguem', array['sinal a'], array['contra a'], 'suite-004');

  v_snap := jsonb_build_object('id', v_offer, 'name', 'Oferta de teste', 'resolve', 'resolve algo',
                               'para_quem', 'para alguem', 'sinais', jsonb_build_array('sinal a'),
                               'contraindicacoes', jsonb_build_array('contra a'), 'version', 1);

  insert into public.ob_campaigns (name, status, created_by)
  values ('[TESTE] cx 004', 'paused', 'suite-004') returning id into v_camp;

  insert into public.ob_leads (first_name, linkedin_url)
  values ('Teste', 'https://www.linkedin.com/in/t-cx-004-' || left(v_acc, 30)) returning id into v_lead;

  -- ============================ ob_cx_rounds ============================
  v_caso := '01 language NULO nao nasce (NOT NULL)';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, null, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'lote-t04-01', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23502', 'col:language');
  v_ok := v_ok + 1;

  v_caso := '02 language fora do CHECK (pt) nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt', 'lote-t04-02', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_language_check');
  v_ok := v_ok + 1;

  v_caso := '03 phase fora da lista nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, phase) values (%L, %L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-03', 'suite', 'enriquecida'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_phase_check');
  v_ok := v_ok + 1;

  v_caso := '04 a lista de fases tem triada (decisao 12) e as 12 fases exatas';
  select pg_get_constraintdef(oid) into v_txt from pg_constraint
   where conrelid = 'public.ob_cx_rounds'::regclass and conname = 'ob_cx_rounds_phase_check';
  select count(*) into v_n
    from unnest(array['criada','listada','enriquecendo','triada','pontuada','revisao1','voz','copy',
                      'revisao2','campanha_pausada','ativada','abortada']) f
   where v_txt like '%''' || f || '''%';
  if v_n <> 12 or (length(v_txt) - length(replace(v_txt, '::text', ''))) / 6 <> 12 then
    raise exception 'FALHOU %: CHECK de fase nao e a lista exata: %', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  v_caso := '05 cut_score fora de 0..100 nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, cut_score) values (%L, %L, %L, %L, %L, %L, %L, 101)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-05', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_cut_score_check');
  v_ok := v_ok + 1;

  v_caso := '06 budget_usd zero nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, budget_usd) values (%L, %L, %L, %L, %L, %L, %L, 0)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-06', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_budget_check');
  v_ok := v_ok + 1;

  v_caso := '07 offer_snapshot sem contraindicacoes / de outra oferta nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap - 'contraindicacoes', 'pt-BR', 'lote-t04-07a', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_offer_snapshot_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap || '{"id":"outra-oferta"}', 'pt-BR', 'lote-t04-07b', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_offer_snapshot_check');
  v_ok := v_ok + 1;

  -- rodada valida 1 (a base dos casos seguintes)
  insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by)
  values (v_r1, v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-r1', 'suite-004');

  v_caso := '08 copy_slug_prefix derivado do round_id, sem hifen, e o token casa com o regex do gen-li-copy';
  select copy_slug_prefix, cut_score::text, budget_usd::text into v_row
    from public.ob_cx_rounds where id = v_r1;
  if v_row.copy_slug_prefix <> 'cx' || left(v_r1::text, 8)
     or v_row.copy_slug_prefix !~ '^cx[0-9a-f]{8}$'
     or ('{' || v_row.copy_slug_prefix || '_t1}') !~ '^\{\w+\}$'
     or position('-' in v_row.copy_slug_prefix) > 0 then
    raise exception 'FALHOU %: prefixo % (round %)', v_caso, v_row.copy_slug_prefix, v_r1;
  end if;
  v_ok := v_ok + 1;

  v_caso := '09 defaults fixados com a dona: corte 70 e teto 15';
  if v_row.cut_score <> '70' or v_row.budget_usd::numeric <> 15 then
    raise exception 'FALHOU %: corte=% teto=%', v_caso, v_row.cut_score, v_row.budget_usd;
  end if;
  v_ok := v_ok + 1;

  v_caso := '10 copy_slug_prefix nao aceita valor gravado a mao (coluna gerada)';
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set copy_slug_prefix = %L where id = %L', 'cx-3f2a9b1c', v_r1));
  perform pg_temp._t04_expect(v_caso, v_got, '428C9', 'msg:column "copy_slug_prefix" can only be updated to DEFAULT');
  v_ok := v_ok + 1;

  v_caso := '11 dois round_id com os mesmos 8 hex = prefixo repetido, recusado pela unique';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, (left(v_r1::text, 8) || '-0000-4000-8000-000000000000')::uuid,
    v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-11', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23505', 'ob_cx_rounds_copy_slug_prefix_key');
  v_ok := v_ok + 1;

  v_caso := '12 batch_label repetido nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-r1', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23505', 'ob_cx_rounds_batch_label_key');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'Lote Com Espaco', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_batch_label_check');
  v_ok := v_ok + 1;

  -- 9.0: com os parametros de copy (CHECK da 6.0), para isolar a voz - as CHECK sao avaliadas em ordem de
  -- nome, e copy_params_required viria antes de voice_required.
  v_caso := '13 fase copy sem voz congelada nao existe';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, phase, copy_toques, copy_char_limit) values (%L, %L, %L, %L, %L, %L, %L, %L, %s, %s)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-13', 'suite', 'copy', 2, 600));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_voice_required_check');
  v_ok := v_ok + 1;

  v_caso := '14 campanha_pausada sem campaign_id nao existe (com voz, para isolar)';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, phase, voice_snapshot, copy_toques, copy_char_limit) values (%L, %L, %L, %L, %L, %L, %L, %L, %L, %s, %s)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-14', 'suite',
    'campanha_pausada', '{"tom":"direto"}', 2, 600));   -- 9.0 (review m2): so a campanha falta, nada mais
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_campaign_required_check');
  -- e com a campanha, a mesma linha passa (a recusa era so pela campanha)
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, phase, voice_snapshot, campaign_id, copy_toques, copy_char_limit) values (%L, %L, %L, %L, %L, %L, %L, %L, %L, %L, %s, %s)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-14', 'suite',
    'campanha_pausada', '{"tom":"direto"}', v_camp, 2, 600));
  if v_got <> 'OK' then
    raise exception 'FALHOU %: com campaign_id deveria passar: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '15 abortada sem motivo nao existe';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s, phase, aborted_reason) values (%L, %L, %L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-15', 'suite', 'abortada', '   '));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_rounds_aborted_check');
  v_ok := v_ok + 1;

  v_caso := '16 FK da conta: rodada em conta que nao esta em li_senders nao nasce';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_rounds %s) values (%L, %L, %L, %L, %L, %L, %L)',
    c_cols, gen_random_uuid(), v_acc || '-x', v_offer, v_snap, 'pt-BR', 'lote-t04-16', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23503', 'ob_cx_rounds_unipile_account_id_fkey');
  v_ok := v_ok + 1;

  -- ---------------- a guarda da rodada (trigger) ----------------
  v_caso := '17 o que foi congelado na criacao nao muda (offer_snapshot, idioma)';
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set offer_snapshot = offer_snapshot || %L where id = %L', '{"resolve":"outro"}', v_r1));
  perform pg_temp._t04_expect(v_caso, v_got, '22023', 'msg:rodada_congelada');
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set language = %L where id = %L', 'en-US', v_r1));
  perform pg_temp._t04_expect(v_caso, v_got, '22023', 'msg:rodada_congelada');
  v_ok := v_ok + 1;

  v_caso := '18 phase_changed_at acompanha a troca de fase';
  update public.ob_cx_rounds set phase_changed_at = '2000-01-01' where id = v_r1;
  update public.ob_cx_rounds set phase = 'listada' where id = v_r1;
  select phase_changed_at into v_ts from public.ob_cx_rounds where id = v_r1;
  if v_ts <> now() then
    raise exception 'FALHOU %: phase_changed_at=% (esperava now())', v_caso, v_ts;
  end if;
  update public.ob_cx_rounds set phase_changed_at = '2000-01-01' where id = v_r1;
  update public.ob_cx_rounds set cut_score = 65 where id = v_r1;
  select phase_changed_at into v_ts from public.ob_cx_rounds where id = v_r1;
  if v_ts <> '2000-01-01'::timestamptz then
    raise exception 'FALHOU %: mudar so o corte nao pode mexer na idade da fase (veio %)', v_caso, v_ts;
  end if;
  v_ok := v_ok + 1;

  v_caso := '19 a voz so e congelada ao entrar em voz (e nao depois)';
  insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
  values (v_acc, 'aprovado', '{"tom":"direto"}', now(), 'suite') returning id into v_voice;
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set voice_id = %L, voice_snapshot = %L where id = %L', v_voice, '{"tom":"direto"}', v_r1));
  perform pg_temp._t04_expect(v_caso, v_got, '22023', 'msg:voz_congelada');
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r1;
  update public.ob_cx_rounds set phase = 'voz', voice_id = v_voice, voice_snapshot = '{"tom":"direto"}' where id = v_r1;
  update public.ob_cx_rounds set phase = 'copy', copy_toques = 2, copy_char_limit = 600 where id = v_r1;  -- 9.0: CHECK da 6.0
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set voice_snapshot = %L where id = %L', '{"tom":"outro"}', v_r1));
  perform pg_temp._t04_expect(v_caso, v_got, '22023', 'msg:voz_congelada');
  v_ok := v_ok + 1;

  v_caso := '20 fase terminal nao reabre';
  insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label,
                                   created_by, phase, aborted_reason)
  values (v_r2, v_acc, v_offer, v_snap, 'en-US', 'lote-t04-r2', 'suite-004', 'abortada', 'teste');
  v_got := pg_temp._t04_try(format('update public.ob_cx_rounds set phase = %L where id = %L', 'criada', v_r2));
  perform pg_temp._t04_expect(v_caso, v_got, '22023', 'msg:fase_terminal');
  v_ok := v_ok + 1;

  -- ============================ ob_cx_round_items ============================
  v_caso := '21 a mesma pessoa em DUAS rodadas passa; DUAS vezes na mesma rodada nao';
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r1, 'pessoa-t04');
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r2, 'pessoa-t04');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier) values (%L, %L)', v_r1, 'pessoa-t04'));
  perform pg_temp._t04_expect(v_caso, v_got, '23505', 'ob_cx_round_items_round_person_key');
  -- o lead so entra na carga; a FK aceita um lead real
  update public.ob_cx_round_items set lead_id = v_lead where round_id = v_r1 and public_identifier = 'pessoa-t04';
  v_ok := v_ok + 1;

  v_caso := '22 CHECKs do item, um por vez';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, status) values (%L, %L, %L)',
    v_r1, 'p-22a', 'enriquecido'));
  perform pg_temp._t04_expect(v_caso || ' status', v_got, '23514', 'ob_cx_round_items_status_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, status) values (%L, %L, %L)',
    v_r1, 'p-22b', 'sem_dado'));
  perform pg_temp._t04_expect(v_caso || ' motivo', v_got, '23514', 'ob_cx_round_items_motivo_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, score) values (%L, %L, 80)',
    v_r1, 'p-22c'));
  perform pg_temp._t04_expect(v_caso || ' nota sem justificativa', v_got, '23514', 'ob_cx_round_items_score_justificativa_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, score, justificativa) values (%L, %L, 101, %L)',
    v_r1, 'p-22d', 'frase'));
  perform pg_temp._t04_expect(v_caso || ' nota 101', v_got, '23514', 'ob_cx_round_items_score_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, status) values (%L, %L, %L)',
    v_r1, 'p-22e', 'pontuado'));
  perform pg_temp._t04_expect(v_caso || ' pontuado sem nota', v_got, '23514', 'ob_cx_round_items_scored_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa) values (%L, %L, %L, 80, %L)',
    v_r1, 'p-22f', 'copy_pronto', 'frase'));
  perform pg_temp._t04_expect(v_caso || ' copy_pronto sem copy', v_got, '23514', 'ob_cx_round_items_copy_required_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier, em_campanha) values (%L, %L, %L)',
    v_r1, 'p-22g', '{"campanha":"x"}'));
  perform pg_temp._t04_expect(v_caso || ' em_campanha objeto', v_got, '23514', 'ob_cx_round_items_em_campanha_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier) values (%L, %L)',
    v_r1, 'https://www.linkedin.com/in/x'));
  perform pg_temp._t04_expect(v_caso || ' identificador com barra', v_got, '23514', 'ob_cx_round_items_public_identifier_check');
  v_ok := v_ok + 1;

  -- ============================ ob_cx_voices ============================
  v_caso := '23 no maximo UM cartao aprovado por conta (indice unico parcial)';
  -- v_acc ja tem o aprovado do caso 19
  insert into public.ob_cx_voices (unipile_account_id, status, card) values (v_acc, 'rascunho', '{"tom":"b"}');
  insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
  values (v_acc_b, 'aprovado', '{"tom":"outra conta"}', now(), 'suite');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by) values (%L, %L, %L, now(), %L)',
    v_acc, 'aprovado', '{"tom":"c"}', 'suite'));
  perform pg_temp._t04_expect(v_caso, v_got, '23505', 'uidx_ob_cx_voices_one_approved');
  v_ok := v_ok + 1;

  v_caso := '24 cartao aprovado sem quem/quando, e cartao vazio, nao existem';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_voices (unipile_account_id, status, card) values (%L, %L, %L)', v_acc_b, 'aprovado', '{"tom":"d"}'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_voices_approved_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_voices (unipile_account_id, card) values (%L, %L)', v_acc_b, '{}'));
  perform pg_temp._t04_expect(v_caso, v_got, '23514', 'ob_cx_voices_card_check');
  v_ok := v_ok + 1;

  -- ============================ ob_offers_luby ============================
  v_caso := '25 CHECKs do catalogo (ultima linha; a RPC e a primeira)';
  v_got := pg_temp._t04_try(
    'insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes) '
    || 'values (''t-cx-25a'', ''n'', ''r'', ''p'', ''{}'', ''{c}'')');
  perform pg_temp._t04_expect(v_caso || ' sinais vazio', v_got, '23514', 'ob_offers_luby_sinais_check');
  v_got := pg_temp._t04_try(
    'insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes) '
    || 'values (''t-cx-25b'', ''n'', ''r'', ''p'', ''{s}'', array[''c'', null])');
  perform pg_temp._t04_expect(v_caso || ' contraindicacao nula', v_got, '23514', 'ob_offers_luby_contraindicacoes_check');
  v_got := pg_temp._t04_try(
    'insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes) '
    || 'values (''t-cx-25c'', ''n'', ''  '', ''p'', ''{s}'', ''{c}'')');
  perform pg_temp._t04_expect(v_caso || ' resolve em branco', v_got, '23514', 'ob_offers_luby_resolve_check');
  v_got := pg_temp._t04_try(
    'insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes) '
    || 'values (''T Cx 25d'', ''n'', ''r'', ''p'', ''{s}'', ''{c}'')');
  perform pg_temp._t04_expect(v_caso || ' id fora do slug', v_got, '23514', 'ob_offers_luby_id_slug_check');
  v_got := pg_temp._t04_try(
    'insert into public.ob_offers_luby (id, name, resolve, para_quem, sinais, contraindicacoes, active) '
    || 'values (''t-cx-25e'', ''n'', ''r'', ''p'', ''{s}'', ''{c}'', false)');
  perform pg_temp._t04_expect(v_caso || ' inativa sem data', v_got, '23514', 'ob_offers_luby_disabled_check');
  v_ok := v_ok + 1;

  -- ======================= caches, runs e trilha =======================
  v_caso := '26 LGPD por construcao e erro nomeado nos caches, runs e eventos';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_profiles (public_identifier, experience) values (%L, %L)', 'p-26a', '{"cru":true}'));
  perform pg_temp._t04_expect(v_caso || ' experience objeto', v_got, '23514', 'ob_cx_profiles_jsonb_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_profiles (public_identifier, experience) values (%L, %L)',
    'p-26b', jsonb_build_array(repeat('x', 9000))));
  perform pg_temp._t04_expect(v_caso || ' payload cru grande', v_got, '23514', 'ob_cx_profiles_destilado_len_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_profiles (public_identifier, company_linkedin_url) values (%L, %L)',
    'p-26c', 'https://www.linkedin.com/search/results/companies/?keywords=acme'));
  perform pg_temp._t04_expect(v_caso || ' URL de busca no lugar da empresa', v_got, '23514', 'ob_cx_profiles_company_url_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd, status) '
    || 'values (%L, %L, %L, 5, 1, %L)', v_r1, 'profile', 'harvestapi~linkedin-profile-scraper', 'falhou'));
  perform pg_temp._t04_expect(v_caso || ' run falhou sem erro nomeado', v_got, '23514', 'ob_cx_enrich_runs_failed_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_events (round_id, phase, event_type, actor, data) values (%L, %L, %L, %L, %L)',
    v_r1, 'criada', 'teste', 'suite', jsonb_build_object('x', repeat('y', 5000))));
  perform pg_temp._t04_expect(v_caso || ' evento grande', v_got, '23514', 'ob_cx_events_data_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_network (unipile_account_id, public_identifier) values (%L, %L)', v_acc, 'tem espaco'));
  perform pg_temp._t04_expect(v_caso || ' rede com identificador invalido', v_got, '23514', 'ob_cx_network_public_identifier_check');
  v_ok := v_ok + 1;

  -- ================= FKs e apagamento (pelo CATALOGO) =================
  v_caso := '27 acoes de FK: filhos da rodada CASCADE, lead SET NULL, campanha e conta NO ACTION';
  select string_agg(format('%s.%s=%s', conrelid::regclass, conname, confdeltype), ', ' order by conname)
    into v_txt
    from pg_constraint
   where contype = 'f'
     and conrelid::regclass::text in ('ob_cx_round_items','ob_cx_events','ob_cx_enrich_runs','ob_cx_rounds',
                                      'ob_cx_profiles','ob_cx_companies','ob_cx_voices','ob_cx_network');
  if v_txt not like '%ob_cx_round_items_round_id_fkey=c%'
     or v_txt not like '%ob_cx_events_round_id_fkey=c%'
     or v_txt not like '%ob_cx_enrich_runs_round_id_fkey=c%'
     or v_txt not like '%ob_cx_round_items_lead_id_fkey=n%'
     or v_txt not like '%ob_cx_rounds_campaign_id_fkey=a%'
     or v_txt not like '%ob_cx_rounds_unipile_account_id_fkey=a%'
     or v_txt not like '%ob_cx_profiles_enrich_run_id_fkey=n%'
     or v_txt not like '%ob_cx_companies_enrich_run_id_fkey=n%' then
    raise exception 'FALHOU %: %', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  v_caso := '28 apagar a rodada nao esbarra em FK: toda FK que aponta para o fecho da cascata e CASCADE ou SET NULL';
  with recursive fecho(rel) as (
    select 'public.ob_cx_rounds'::regclass
    union
    select c.conrelid::regclass from pg_constraint c join fecho f on c.confrelid = f.rel
     where c.contype = 'f' and c.confdeltype = 'c'
  )
  select string_agg(format('%s.%s=%s', c.conrelid::regclass, c.conname, c.confdeltype), ', ')
    into v_txt
    from pg_constraint c
   where c.contype = 'f' and c.confrelid in (select rel from fecho) and c.confdeltype not in ('c','n');
  if v_txt is not null then
    raise exception 'FALHOU %: estas FKs dariam 23503: %', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  v_caso := '29 nenhum CHECK do item exige lead_id (o SET NULL do lead nao pode virar 23514)';
  select string_agg(conname, ', ') into v_txt
    from pg_constraint
   where conrelid = 'public.ob_cx_round_items'::regclass and contype = 'c'
     and pg_get_constraintdef(oid) like '%lead_id%';
  if v_txt is not null then
    raise exception 'FALHOU %: %', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  -- ========================= RLS e privilegios =========================
  v_caso := '30 RLS ligada e politica team_read nas 9 tabelas';
  select count(*) into v_n
    from pg_class c
   where c.oid in ('public.ob_offers_luby'::regclass, 'public.ob_cx_voices'::regclass, 'public.ob_cx_rounds'::regclass,
                   'public.ob_cx_network'::regclass, 'public.ob_cx_enrich_runs'::regclass,
                   'public.ob_cx_profiles'::regclass, 'public.ob_cx_companies'::regclass,
                   'public.ob_cx_round_items'::regclass, 'public.ob_cx_events'::regclass)
     and c.relrowsecurity
     and exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname
                    and p.policyname = 'team_read' and p.cmd = 'SELECT' and p.roles = '{authenticated}');
  if v_n <> 9 then
    raise exception 'FALHOU %: so % de 9', v_caso, v_n;
  end if;
  v_ok := v_ok + 1;

  v_caso := '31 anon sem privilegio nenhum; authenticated so le; service_role escreve';
  -- pela ACL: cobre TODOS os privilegios, inclusive os que nao listamos por nome
  select string_agg(c.relname || ':' || coalesce(a.grantee::regrole::text, 'PUBLIC') || ':' || a.privilege_type, ', ')
    into v_txt
    from pg_class c, aclexplode(c.relacl) a
   where c.oid in ('public.ob_offers_luby'::regclass, 'public.ob_cx_voices'::regclass, 'public.ob_cx_rounds'::regclass,
                   'public.ob_cx_network'::regclass, 'public.ob_cx_enrich_runs'::regclass,
                   'public.ob_cx_profiles'::regclass, 'public.ob_cx_companies'::regclass,
                   'public.ob_cx_round_items'::regclass, 'public.ob_cx_events'::regclass,
                   'public.ob_cx_round_status'::regclass)
     and (a.grantee = 0 or a.grantee = 'anon'::regrole
          or (a.grantee = 'authenticated'::regrole and a.privilege_type <> 'SELECT'));
  if v_txt is not null then
    raise exception 'FALHOU %: ACL aberta: %', v_caso, v_txt;
  end if;
  -- e pelo efeito (heranca de papel incluida)
  select string_agg(r || ':' || t || ':' || p, ', ') into v_txt
    from unnest(array['ob_offers_luby','ob_cx_voices','ob_cx_rounds','ob_cx_network','ob_cx_enrich_runs',
                      'ob_cx_profiles','ob_cx_companies','ob_cx_round_items','ob_cx_events','ob_cx_round_status']) t,
         unnest(array['anon','authenticated']) r,
         unnest(array['SELECT','INSERT','UPDATE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) p
   where has_table_privilege(r, 'public.' || t, p)
     and not (r = 'authenticated' and p = 'SELECT');
  if v_txt is not null then
    raise exception 'FALHOU %: privilegios abertos: %', v_caso, v_txt;
  end if;
  if not has_table_privilege('service_role', 'public.ob_cx_rounds', 'INSERT')
     or not has_table_privilege('authenticated', 'public.ob_cx_round_status', 'SELECT') then
    raise exception 'FALHOU %: service_role tem de escrever e authenticated ler', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ========================= a view de acompanhamento =========================
  v_caso := '32 view: rodada sem item = UMA linha, zeros, sem fantasma; security_invoker';
  -- rodada com 1 item (caso 21): uma linha so, nao uma por item
  select count(*) into v_n from public.ob_cx_round_status where round_id = v_r2;
  select * into v_row from public.ob_cx_round_status where round_id = v_r2;
  if v_n <> 1 or v_row.itens <> 1 or v_row.listado <> 1 or v_row.phase <> 'abortada'
     or v_row.conta <> '[TESTE] cx 004' then
    raise exception 'FALHOU %: rodada com 1 item: n=% %', v_caso, v_n, row_to_json(v_row);
  end if;
  -- rodada recem-criada, sem item nenhum
  v_r3 := gen_random_uuid();
  insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by)
  values (v_r3, v_acc_b, v_offer, v_snap, 'en-US', 'lote-t04-r3', 'suite-004');
  select count(*) into v_n from public.ob_cx_round_status where round_id = v_r3;
  select * into v_row from public.ob_cx_round_status where round_id = v_r3;
  if v_n <> 1 or v_row.itens <> 0 or v_row.listado <> 0 or v_row.marcados_em_campanha <> 0
     or v_row.spent_usd <> 0 or v_row.saldo_usd <> 15 or v_row.gasto_pct <> 0 or v_row.phase <> 'criada'
     or v_row.idade_da_fase <> interval '0' or v_row.oferta <> 'Oferta de teste' then
    raise exception 'FALHOU %: rodada vazia: n=% %', v_caso, v_n, row_to_json(v_row);
  end if;
  select coalesce(array_to_string(reloptions, ','), '') into v_txt from pg_class
   where oid = 'public.ob_cx_round_status'::regclass;
  if v_txt not like '%security_invoker=true%' then
    raise exception 'FALHOU %: view sem security_invoker (%)', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  v_caso := '33 view: contadores por status, marcas, runs abertos e gasto acima do teto';
  insert into public.ob_cx_round_items (round_id, public_identifier, status, motivo) values
    (v_r3, 'p-33a', 'sem_dado', 'zero_linhas'),
    (v_r3, 'p-33b', 'suprimido', 'empresa_bloqueada');
  insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa, em_campanha, ja_respondeu)
  values (v_r3, 'p-33c', 'aprovado', 88, 'Lidera TI numa seguradora com sistema antigo.',
          '[{"campanha":"x","estado":"active"}]', true),
         (v_r3, 'p-33d', 'pontuado', 40, 'Cargo sem relacao com a oferta.', '[]', false);
  insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd, status)
  values (v_r3, 'profile', 'harvestapi~linkedin-profile-scraper', 4, 1, 'rodando'),
         (v_r3, 'company', 'harvestapi~linkedin-company', 2, 1, 'colhido');
  update public.ob_cx_rounds set spent_usd = 15.5 where id = v_r3;
  select * into v_row from public.ob_cx_round_status where round_id = v_r3;
  if v_row.itens <> 4 or v_row.sem_dado <> 1 or v_row.suprimido <> 1 or v_row.aprovado <> 1 or v_row.pontuado <> 1
     or v_row.marcados_em_campanha <> 1 or v_row.marcados_ja_respondeu <> 1 or v_row.runs_abertos <> 1
     or not v_row.acima_do_teto or v_row.gasto_pct <> 103.3 then
    raise exception 'FALHOU %: %', v_caso, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  v_caso := '35 voz invalida: sem cartao, rascunho, de outra conta ou copiada diferente';
  v_r := gen_random_uuid();
  insert into public.ob_cx_rounds (id, unipile_account_id, offer_id, offer_snapshot, language, batch_label, created_by, phase)
  values (v_r, v_acc, v_offer, v_snap, 'pt-BR', 'lote-t04-35', 'suite-004', 'revisao1');
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set phase = %L, voice_snapshot = %L where id = %L', 'voz', '{"tom":"direto"}', v_r));
  perform pg_temp._t04_expect(v_caso || ' sem voice_id', v_got, '22023', 'msg:voz_invalida');
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set phase = %L, voice_id = v.id, voice_snapshot = v.card from public.ob_cx_voices v '
    || 'where v.unipile_account_id = %L and v.status = %L and public.ob_cx_rounds.id = %L', 'voz', v_acc, 'rascunho', v_r));
  perform pg_temp._t04_expect(v_caso || ' rascunho', v_got, '22023', 'msg:voz_invalida');
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set phase = %L, voice_id = v.id, voice_snapshot = v.card from public.ob_cx_voices v '
    || 'where v.unipile_account_id = %L and v.status = %L and public.ob_cx_rounds.id = %L', 'voz', v_acc_b, 'aprovado', v_r));
  perform pg_temp._t04_expect(v_caso || ' outra conta', v_got, '22023', 'msg:voz_invalida');
  v_got := pg_temp._t04_try(format(
    'update public.ob_cx_rounds set phase = %L, voice_id = %L, voice_snapshot = %L where id = %L', 'voz', v_voice, '{"tom":"editado"}', v_r));
  perform pg_temp._t04_expect(v_caso || ' copia diferente do cartao', v_got, '22023', 'msg:voz_invalida');
  v_ok := v_ok + 1;

  v_caso := '36 o id (de onde sai a chave-copy) e a campanha ligada nao trocam';
  v_got := pg_temp._t04_try(format('update public.ob_cx_rounds set id = %L where id = %L', gen_random_uuid(), v_r));
  perform pg_temp._t04_expect(v_caso || ' id', v_got, '22023', 'msg:rodada_congelada');
  update public.ob_cx_rounds set campaign_id = v_camp where id = v_r;
  v_got := pg_temp._t04_try(format('update public.ob_cx_rounds set campaign_id = null where id = %L', v_r));
  perform pg_temp._t04_expect(v_caso || ' campanha', v_got, '22023', 'msg:campanha_congelada');
  v_ok := v_ok + 1;

  v_caso := '37 identificador em minusculas (como ob_norm_linkedin) e teto nos textos do enriquecimento';
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_round_items (round_id, public_identifier) values (%L, %L)', v_r, 'Pessoa-T04'));
  perform pg_temp._t04_expect(v_caso || ' item', v_got, '23514', 'ob_cx_round_items_public_identifier_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_network (unipile_account_id, public_identifier) values (%L, %L)', v_acc, 'Pessoa-T04'));
  perform pg_temp._t04_expect(v_caso || ' rede', v_got, '23514', 'ob_cx_network_public_identifier_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_profiles (public_identifier, title) values (%L, %L)', 'p-37', repeat('t', 301)));
  perform pg_temp._t04_expect(v_caso || ' cargo longo', v_got, '23514', 'ob_cx_profiles_text_len_check');
  v_got := pg_temp._t04_try(format(
    'insert into public.ob_cx_companies (company_slug, linkedin_url, hq_location) values (%L, %L, %L)',
    't-37-acme', 'https://www.linkedin.com/company/t-37-acme', repeat('s', 301)));
  perform pg_temp._t04_expect(v_caso || ' sede longa', v_got, '23514', 'ob_cx_companies_text_len_check');
  v_ok := v_ok + 1;

  v_caso := '38 a lista de fases da trilha e a mesma da rodada';
  if (select pg_get_constraintdef(oid) from pg_constraint where conname = 'ob_cx_events_phase_check'
        and conrelid = 'public.ob_cx_events'::regclass)
     is distinct from
     (select pg_get_constraintdef(oid) from pg_constraint where conname = 'ob_cx_rounds_phase_check'
        and conrelid = 'public.ob_cx_rounds'::regclass) then
    raise exception 'FALHOU %: ob_cx_events_phase_check divergiu de ob_cx_rounds_phase_check', v_caso;
  end if;
  v_ok := v_ok + 1;

  v_caso := '34 a fixture nao vazou: so as 5 rodadas desta suite existem dentro da transacao';
  select count(*) into v_n from public.ob_cx_rounds where unipile_account_id in (v_acc, v_acc_b);
  if v_n <> 5 then
    raise exception 'FALHOU %: % rodadas da fixture', v_caso, v_n;
  end if;
  v_ok := v_ok + 1;

  -- ------------- placar (sai pela excecao, que tambem desfaz tudo) -------------
  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 004: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 004 (esquema ob_cx_*): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
