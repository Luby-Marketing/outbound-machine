-- =============================================================================
-- 030_ob_cx_build_campaign.test.sql - Tarefa 7.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite de ob_cx_build_campaign e ob_cx_status (029/030, estado atual em 031) e do tratamento do review (031:
-- ob_cx_leads_da_pessoa, ob_cx_carga_vetos, ob_cx_recheck, ob_cx_sync_supressao): a trava do token (C1), as recusas de
-- entrada (inclusive gravar sem dizer quem disse "sim"), o dry_run read-only, a campanha construida (paused, janela do
-- mercado, UM remetente, sequencia plana com wait, idioma em todo toque), as TRES linhas por toque (C2), o lead proprio
-- (people_id nulo, texto byte a byte), a supressao herdada (C3 - explicita grava ob_suppression, inferida nao, e o
-- hard_bounced da coluna NAO e herdado), a empresa bloqueada depois da triagem (M2), o CX-26, a carga, o registro, a
-- trilha, a idempotencia, RF-31, o resumo do RF-30 com e sem itens, os tres numeros nas 4 fixtures quebradas (7.7), 8
-- mutantes do executor, a blindagem, "nada vivo mudou", o ob_tick que sustenta CX-62/63, o atalho da chave sem perda
-- sobre o pool inteiro, o opt-out e o bloqueio que chegam DEPOIS da construcao (M1: reconferencia e sincronizacao) e o
-- volume de 600 pessoas.
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture SINTETICA (contas de teste em
-- li_senders, rodadas criadas pela RPC, prefixo zzt30) e TERMINA EM `raise exception`: o placar sai na mensagem e
-- tudo volta atras. Nao remove linha nenhuma (o execute_sql do MCP recusa esse comando).
-- Rodar FORA de minuto par (ob_tick_* em */2): a suite le o corpo do ob_tick e cria campanha ativa de fixture.
-- =============================================================================
do $suite$
declare
  c_total  constant int := 30;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_s      jsonb;
  v_acc    text := 't-cx-suite-030a-' || replace(gen_random_uuid()::text, '-', '');
  v_acc2   text := 't-cx-suite-030b-' || replace(gen_random_uuid()::text, '-', '');
  v_acc3   text := 't-cx-suite-030c-' || replace(gen_random_uuid()::text, '-', '');
  v_acc4   text := 't-cx-suite-030d-' || replace(gen_random_uuid()::text, '-', '');
  v_acc5   text := 't-cx-suite-030e-' || replace(gen_random_uuid()::text, '-', '');
  v_acc6   text := 't-cx-suite-030f-' || replace(gen_random_uuid()::text, '-', '');
  v_acc7   text := 't-cx-suite-030g-' || replace(gen_random_uuid()::text, '-', '');
  v_r      uuid;   -- a rodada principal (10 pessoas com mensagem, 2 fora)
  v_r2     uuid;   -- outra rodada da MESMA oferta, com zzt30-conf ja carregado (CX-26)
  v_r3     uuid;   -- rodada ABORTADA da mesma oferta, com zzt30-abort carregado (nao conta)
  v_rbad   uuid;   -- recusas de conteudo
  v_rmut   uuid;   -- alvo dos mutantes
  v_r5     uuid;   -- rodada sem item (status)
  v_rvol   uuid;   -- volume
  v_pref   text;
  v_k1     text;
  v_k2     text;
  v_cid    uuid;
  v_seq    uuid;
  v_ativa  uuid;
  v_seqa   uuid;
  v_lead   uuid;
  v_snap   text;
  v_max1   int;
  v_max2   int;
  v_n      int;
  v_n2     int;
  v_txt    text;
  v_body   text;
  v_t1     text := E'Oi Zuleica, tudo bem? Vi que você cuida da "modernização" na Zzt30;\nfaz sentido conversar → rápido?';
  v_t2     text := 'Oi Zuleica, voltando aqui: faz sentido?';
  v_long   text := 'Oi Zuleica, tudo bem? Vi que você cuida da modernização na Zzt30 e lembrei de um caso parecido que tocamos no ano passado, com um sistema crítico em COBOL que precisava conversar com serviços novos; faz sentido trocarmos uma ideia?';
  v_card   jsonb := '{"tom":"direta","tratamento":"você","abertura":"Oi","fechamento":"pergunta","tamanho":"curto","vocabulario":[],"evita":[],"exemplos_de_frase":[]}';
  v_t0     timestamptz;
  v_ms     numeric;
  v_ms_vol numeric;
begin
  -- ============================ helpers ============================
  create function pg_temp._t30_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  -- executa e DESFAZ sempre: devolve 'OK|<resultado>' ou 'SQLSTATE|mensagem'
  create function pg_temp._t30_desfaz(p_sql text) returns text
  language plpgsql as $f$
  declare v text; s text; m text;
  begin
    begin
      execute p_sql into v;
      raise exception 'T30_DESFAZ' using errcode = 'P0001';
    exception when others then
      get stacked diagnostics s = returned_sqlstate, m = message_text;
      if m = 'T30_DESFAZ' then return 'OK|' || coalesce(v, ''); end if;
      return s || '|' || m;
    end;
  end $f$;

  create function pg_temp._t30_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' or p_got like 'OK|%' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  -- ob_copy_fixa_status depois de quebrar a campanha de proposito (e desfeito na hora)
  create function pg_temp._t30_cf_com(p_sql text, p_cid uuid) returns jsonb
  language plpgsql as $f$
  declare v jsonb;
  begin
    begin
      execute p_sql;
      v := public.ob_copy_fixa_status(p_cid);
      raise exception 'T30_DESFAZ' using errcode = 'P0001';
    exception when sqlstate 'P0001' then
      if sqlerrm <> 'T30_DESFAZ' then raise; end if;
    end;
    return v;
  end $f$;

  -- cria a copia (mutante) do corpo do executor e constroi com ela, gravando (o chamador desfaz)
  create function pg_temp._t30_mut(p_body text, p_round uuid, p_nome text) returns text
  language plpgsql as $f$
  declare v text;
  begin
    execute format('create or replace function pg_temp._t30_exec_m(p_round_id uuid, p_cadencia jsonb, p_nome text, p_actor text, p_simulacao boolean) '
                   'returns jsonb language plpgsql as %L', p_body);
    execute 'select (pg_temp._t30_exec_m($1, $2, $3, $4, false))::text' into v
      using p_round, '{"toques":2,"intervalo_dias_uteis":4}'::jsonb, '[TESTE] zzt30 mutante ' || p_nome, 'suite-030';
    return v;
  end $f$;

  -- os TRES numeros (CX-08): a = passos_template > 0, b = bloqueia = 0, c = todo passo template tem token
  create function pg_temp._t30_tres(p_cf jsonb) returns text
  language sql as $f$
    -- ::text, nao o booleano cru: format('%s', bool) da t/f
    select format('a=%s b=%s c=%s', ((p_cf->>'passos_template')::int > 0)::text, ((p_cf->>'bloqueia')::int = 0)::text,
                  (not exists (select 1 from jsonb_array_elements(p_cf->'passos') p where jsonb_array_length(p->'tokens') = 0))::text);
  $f$;

  -- o estado que a RPC pode tocar (dry_run tem de deixar igual) - SO as linhas da fixture: contar as tabelas inteiras
  -- da falso positivo, porque os ticks reais (*/2) escrevem em ob_activities/ob_leads/li_outbox entre as duas leituras
  create function pg_temp._t30_snap(p_round uuid) returns text
  language sql as $f$
    with c as materialized (select id from public.ob_campaigns where name like '[TESTE] zzt30%'),
         pf as materialized (select copy_slug_prefix || '\_t%' as pat from public.ob_cx_rounds where created_by = 'suite-030')
    select md5(concat_ws('|',
      (select count(*) from c),
      (select count(*) from public.ob_campaign_senders s where s.campaign_id in (select id from c)),
      (select count(*) from public.ob_sequences q where q.campaign_id in (select id from c)),
      (select count(*) from public.ob_steps st join public.ob_sequences q on q.id = st.sequence_id where q.campaign_id in (select id from c)),
      (select count(*) from public.prompts p join pf on p.id like pf.pat),
      (select count(*) from public.prompt_configs p join pf on p.prompt_id like pf.pat),
      (select count(*) from public.ob_leads where linkedin_url like '%zzt30%' or first_name like 'Zzt30%'),
      (select count(*) from public.ob_leads where (linkedin_url like '%zzt30%' or first_name like 'Zzt30%') and do_not_contact),
      (select count(*) from public.ob_enrollments e where e.campaign_id in (select id from c)),
      (select count(*) from public.ob_activities a where a.campaign_id in (select id from c)),
      (select count(*) from public.ob_suppression where value like '%zzt30%'),
      (select count(*) from public.ob_campaign_registry g where g.campaign_id in (select id from c)),
      (select count(*) from public.ob_cx_events where round_id = p_round),
      (select count(*) from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id where e.campaign_id in (select id from c)),
      (select string_agg(row(it.*)::text, ',' order by it.id) from public.ob_cx_round_items it where it.round_id = p_round),
      (select row(r.*)::text from public.ob_cx_rounds r where r.id = p_round)));
  $f$;

  -- rodada sintetica ate revisao1 -> voz -> copy (2 toques, teto 600); revisao2 e com o chamador
  create function pg_temp._t30_ate_copy(p_round uuid, p_acc text, p_card jsonb) returns void
  language plpgsql as $f$
  declare v_voz uuid;
  begin
    update public.ob_cx_rounds set phase = 'revisao1' where id = p_round;
    select id into v_voz from public.ob_cx_voices where unipile_account_id = p_acc and status = 'aprovado';
    if v_voz is null then
      insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
      values (p_acc, 'aprovado', p_card, now(), 'suite-030') returning id into v_voz;
    end if;
    update public.ob_cx_rounds set voice_id = v_voz, voice_snapshot = p_card, phase = 'voz' where id = p_round;
    update public.ob_cx_rounds set copy_toques = 2, copy_char_limit = 600, phase = 'copy' where id = p_round;
  end $f$;

  create function pg_temp._t30_item(p_round uuid, p_acc text, p_pid text, p_t1 text, p_t2 text,
                                    p_status text default 'copy_pronto', p_em jsonb default null, p_motivo text default null,
                                    p_empresa text default 'Zzt30 Sistemas')
  returns uuid language plpgsql as $f$
  declare v uuid; v_copy jsonb;
  begin
    insert into public.ob_cx_network (unipile_account_id, public_identifier, first_name, last_name, headline, public_profile_url, connected_at)
    values (p_acc, p_pid, 'Zuleica', upper(p_pid), 'CTO na Zzt30', 'https://www.linkedin.com/in/' || p_pid || '/', '2021-10-05T12:00:00Z')
    on conflict do nothing;
    insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug, location, experience, education, skills)
    values (p_pid, 'Chief Technology Officer', p_empresa, null, 'Curitiba, BR',
            jsonb_build_array(jsonb_build_object('cargo', 'CTO', 'empresa', p_empresa, 'inicio', '2020', 'fim', 'Present')), '[]', '["COBOL"]')
    on conflict (public_identifier) do nothing;
    v_copy := case when p_t1 is null then null else jsonb_build_object('t1', p_t1, 't2', p_t2) end;
    insert into public.ob_cx_round_items (round_id, public_identifier, status, motivo, score, justificativa, copy, copy_md5, copy_aprovado_em, em_campanha)
    values (p_round, p_pid, p_status, p_motivo,
            case when p_status in ('copy_pronto', 'carregado', 'cortado') then 80 end,
            case when p_status in ('copy_pronto', 'carregado', 'cortado') then 'CTO da Zzt30.' end,
            v_copy, case when p_status = 'copy_pronto' then public.ob_cx_copy_md5(v_copy) end,
            case when p_status = 'copy_pronto' then now() end, p_em)
    returning id into v;
    return v;
  end $f$;

  -- ============================ fixture ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  select a, '[TESTE] cx 030', 'br', true from unnest(array[v_acc, v_acc2, v_acc3, v_acc4, v_acc5, v_acc6, v_acc7]) a;
  v_r    := (public.ob_cx_round_create(v_acc,  'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  v_r2   := (public.ob_cx_round_create(v_acc2, 'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  v_r3   := (public.ob_cx_round_create(v_acc3, 'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  v_rbad := (public.ob_cx_round_create(v_acc4, 'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  v_rmut := (public.ob_cx_round_create(v_acc5, 'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  v_r5   := (public.ob_cx_round_create(v_acc6, 'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  v_rvol := (public.ob_cx_round_create(v_acc7, 'modernizacao-de-legado', 'pt-BR', null, 'suite-030', null, false)->>'round_id')::uuid;
  select copy_slug_prefix into v_pref from public.ob_cx_rounds where id = v_r;
  v_k1 := v_pref || '_t1'; v_k2 := v_pref || '_t2';

  -- uma campanha ATIVA de outra pessoa com matricula em andamento na mesma conta (o teto se divide)
  insert into public.ob_campaigns (name, status) values ('[TESTE] zzt30 no ar', 'active') returning id into v_ativa;
  insert into public.ob_sequences (campaign_id) values (v_ativa) returning id into v_seqa;
  insert into public.ob_steps (sequence_id, sort_order, type) values (v_seqa, 0, 'end');
  insert into public.ob_leads (first_name) values ('Zzt30 outra') returning id into v_lead;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, assigned_linkedin_account, status, next_run_at)
  values (v_lead, v_ativa, v_seqa, v_acc, 'active', null);
  insert into public.ob_campaigns (name, status) values ('[TESTE] zzt30 existente', 'paused');

  perform pg_temp._t30_ate_copy(v_r, v_acc, v_card);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-a', v_t1, v_t2, 'copy_pronto',
                            '[{"campanha":"Talent Pool","status_campanha":"active","status_matricula":"active"}]');
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-b', v_long, v_t2 || ' Abraço!');
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-opt', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-uns', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-bnc', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-inf', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-sup', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-conf', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-abort', v_t1, v_t2);
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-blk', v_t1, v_t2, 'copy_pronto', null, null, 'Zzt30 Bloqueada Ltda');
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-x1', null, null, 'sem_dado', null, 'nota_sem_lastro');
  perform pg_temp._t30_item(v_r, v_acc, 'zzt30-x2', null, null, 'cortado', null, 'nota_abaixo_do_corte');
  select max(char_length(copy->>'t1')), max(char_length(copy->>'t2')) into v_max1, v_max2
    from public.ob_cx_round_items where round_id = v_r and status = 'copy_pronto';

  -- o pool: leads antigos da mesma pessoa, em OUTRA forma de URL (sem www, sem barra, http)
  insert into public.ob_leads (first_name, linkedin_url, do_not_contact) values ('Zzt30 antigo', 'http://linkedin.com/in/zzt30-opt', true);
  insert into public.ob_leads (first_name, linkedin_url, unsubscribed) values ('Zzt30 antigo', 'https://linkedin.com/in/zzt30-uns?x=1', true);
  insert into public.ob_leads (first_name, linkedin_url, hard_bounced, email) values ('Zzt30 antigo', 'https://www.linkedin.com/in/ZZT30-BNC', true, 'zzt30-bnc@zzt30.example');
  -- m1: bounce que o ob_tick gravou como do_not_contact na matricula (o dono do opt-out le isso como opt-out, inferido)
  insert into public.ob_leads (first_name, linkedin_url, hard_bounced, email) values ('Zzt30 antigo', 'http://www.linkedin.com/in/zzt30-inf', true, 'zzt30-inf@zzt30.example')
  returning id into v_lead;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values (v_lead, v_ativa, v_seqa, 'do_not_contact');
  insert into public.ob_suppression (type, value, reason) values ('linkedin_url', 'https://br.linkedin.com/in/zzt30-sup/pt', 'manual');
  -- M2: a empresa de zzt30-blk entra no bloqueio DEPOIS da triagem (a rodada ja esta em copy)
  insert into public.block_company (company_name, market, motivo, origem, blocked, atualizado_por)
  values ('Zzt30 Bloqueada Ltda', 'br', 'cliente', 'manual', true, 'suite-030');

  -- CX-26: zzt30-conf ja carregado por outra rodada da mesma oferta; zzt30-abort carregado so numa ABORTADA
  perform pg_temp._t30_item(v_r2, v_acc2, 'zzt30-conf', v_t1, v_t2, 'carregado');
  perform pg_temp._t30_item(v_r3, v_acc3, 'zzt30-abort', v_t1, v_t2, 'carregado');
  update public.ob_cx_rounds set phase = 'abortada', aborted_reason = 'suite-030' where id = v_r3;

  -- ============================ 01 a trava do token (C1) ============================
  v_caso := '01 template_ok: so {[A-Za-z0-9_]+} igual a chave; hifen, texto em volta, acento e chave trocada recusam; o regex do gerador nao ve o hifen';
  if public.ob_cx_copy_template_ok('{cx3f2a9b1c_t1}', 'cx3f2a9b1c_t1') is not null
     or public.ob_cx_copy_template_ok('{cx-3f2a9b1c_t1}', 'cx-3f2a9b1c_t1') is distinct from 'token_invalido'
     or public.ob_cx_copy_template_ok('Oi {cx3f2a9b1c_t1}', 'cx3f2a9b1c_t1') is distinct from 'token_invalido'
     or public.ob_cx_copy_template_ok('{cxá3f2a9b_t1}', 'cxá3f2a9b_t1') is distinct from 'token_invalido'
     or public.ob_cx_copy_template_ok('{cx3f2a9b1c_t1}', 'cx3f2a9b1c_t2') is distinct from 'token_nao_casa_com_a_chave'
     or public.ob_cx_copy_template_ok(null, 'x') is distinct from 'token_invalido'
     or ('{cx-3f2a9b1c_t1}' ~ '\{(\w+)\}') or not ('{cx3f2a9b1c_t1}' ~ '\{(\w+)\}')
     or v_pref !~ '^cx[0-9a-f]{8}$' then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 recusas de entrada ============================
  v_caso := '02 recusas: dry_run nulo, autor (em branco; e o DEFAULT ao gravar - m4), rodada inexistente, fase, nome (vazio, longo, em uso sem diferenciar caixa)';
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, null)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'x', 's')), 'dry_run_nulo');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'x', ' ')), 'autor_obrigatorio');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, p_dry_run => false)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'x')), 'autor_obrigatorio');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', gen_random_uuid(), '{"toques":2,"intervalo_dias_uteis":4}', 'x', 's')), 'rodada_inexistente');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'x', 's')), 'fase_invalida');
  update public.ob_cx_rounds set phase = 'revisao2' where id = v_r;
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', '  ', 's')), 'nome_obrigatorio');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', repeat('x', 121), 's')), 'nome_longo');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', ' [teste] ZZT30 existente ', 's')), 'nome_em_uso');
  v_ok := v_ok + 1;

  -- ============================ 03 a cadencia ============================
  v_caso := '03 cadencia: 11 formas erradas recusadas; intervalos [4] aceito e igual a intervalo_dias_uteis 4';
  select string_agg(c.cad || ' => ' || pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, c.cad, 'zzt30 x', 's')), E'\n')
    into v_got
    from (values ('null'), ('[]'), ('{"toques":2,"intervalo_dias_uteis":4,"x":1}'), ('{"toques":3,"intervalo_dias_uteis":4}'),
                 ('{"toques":2}'), ('{"toques":2,"intervalo_dias_uteis":0}'), ('{"toques":2,"intervalo_dias_uteis":31}'),
                 ('{"toques":2,"intervalos":[4],"intervalo_dias_uteis":4}'), ('{"toques":2,"intervalos":[4,5]}'),
                 ('{"toques":2,"intervalo_dias_uteis":"4"}'), ('{"toques":2,"intervalo_dias_uteis":4,"msg_char_limit":50}')) c(cad)
   where pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, c.cad, 'zzt30 x', 's'))
         not like '22023|cadencia_invalida:%';
  if v_got is not null then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  v_j := public.ob_cx_build_campaign(v_r, '{"toques":2,"intervalos":[4]}', 'zzt30 x', 's', true);
  if v_j->'cadencia'->'intervalos_dias_uteis' <> '[4]'::jsonb or v_j->>'acao' <> 'simulada' then
    raise exception 'FALHOU %: %', v_caso, v_j->'cadencia';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 limite e conta ============================
  v_caso := '04 limite pedido abaixo do maior texto recusa; conta inativa e mercado sem janela recusam';
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4,"msg_char_limit":100}', 'zzt30 x', 's')), 'limite_abaixo_do_texto');
  update public.li_senders set active = false where unipile_account_id = v_acc;
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'zzt30 x', 's')), 'conta_inativa');
  update public.li_senders set active = true, market = 'zz' where unipile_account_id = v_acc;
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'zzt30 x', 's')), 'janela_indefinida');
  update public.li_senders set market = 'br' where unipile_account_id = v_acc;
  v_ok := v_ok + 1;

  -- ============================ 05 conteudo da rodada ============================
  v_caso := '05 ninguem com mensagem; slug ja usado; texto fora da regra de formato (hashtag)';
  perform pg_temp._t30_ate_copy(v_rbad, v_acc4, v_card);
  update public.ob_cx_rounds set phase = 'revisao2' where id = v_rbad;
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_rbad, '{"toques":2,"intervalo_dias_uteis":4}', 'zzt30 bad', 's')), 'ninguem_para_carregar');
  perform pg_temp._t30_item(v_rbad, v_acc4, 'zzt30-bad1', v_t1, v_t2);
  insert into public.prompts (id, prompt) select copy_slug_prefix || '_t1', 'ocupado' from public.ob_cx_rounds where id = v_rbad;
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_rbad, '{"toques":2,"intervalo_dias_uteis":4}', 'zzt30 bad', 's')), 'slug_em_uso');
  perform pg_temp._t30_item(v_rbad, v_acc4, 'zzt30-bad2', 'Oi, tudo bem? veja #legado', v_t2);
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_build_campaign(%L, %L, %L, %L, true)', v_rbad, '{"toques":2,"intervalo_dias_uteis":4}', 'zzt30 bad', 's')), 'texto_fora_da_regra');
  v_ok := v_ok + 1;

  -- ============================ 06 status: rodada sem item ============================
  v_caso := '06 ob_cx_status sem item: zeros, sem campanha, sem reconferencia, cadencia da rodada, janela do mercado; rodada inexistente recusa';
  v_s := public.ob_cx_status(v_r5);
  if (v_s->'pessoas') <> '{"na_rodada":0,"na_lista":0,"carregadas":0}'::jsonb or v_s->'campanha' <> 'null'::jsonb
     or v_s->'reconferencia' <> 'null'::jsonb
     or v_s->'cadencia'->>'fonte' <> 'rodada' or (v_s->'esgota_em'->>'mensagens_restantes')::int <> 0
     or v_s->'esgota_em'->'dias_uteis_sozinha' <> 'null'::jsonb
     or v_s->'janela'->>'fonte' <> 'mercado_da_conta' or v_s->'janela'->>'fuso' <> 'America/Sao_Paulo'
     or (v_s->'suprimidos'->>'pessoas')::int <> 0 or (v_s->'em_outra_campanha'->>'pessoas')::int <> 0
     or v_s->'conta'->>'nome' <> '[TESTE] cx 030' or v_s->>'idioma' <> 'pt-BR' or v_s->'oferta'->>'id' <> 'modernizacao-de-legado' then
    raise exception 'FALHOU %: %', v_caso, v_s;
  end if;
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_status(%L)', gen_random_uuid())), 'rodada_inexistente');
  v_ok := v_ok + 1;

  -- ============================ 07 status: com itens, antes de construir ============================
  v_caso := '07 ob_cx_status antes de construir: 12 na rodada, 10 na lista, fora por motivo legivel, em outra campanha (triagem e agora), teto dividido, intervalo a definir, reconferencia acusando 4 opt-out e 1 empresa';
  v_s := public.ob_cx_status(v_r);
  if (v_s->'pessoas') <> '{"na_rodada":12,"na_lista":10,"carregadas":0}'::jsonb
     or (v_s->'cadencia'->>'toques')::int <> 2 or v_s->'cadencia'->'intervalos_dias_uteis' <> 'null'::jsonb
     or not (v_s->'esgota_em'->>'intervalo_a_definir')::boolean or (v_s->'esgota_em'->>'mensagens_total')::int <> 20
     or (v_s->'fora_da_lista'->>'pessoas')::int <> 2
     or not (v_s->'fora_da_lista'->'por_motivo' @> '[{"motivo":"nota_abaixo_do_corte","por_que":"Nota abaixo do corte de 70","pessoas":1}]')
     or not (v_s->'fora_da_lista'->'por_motivo' @> '[{"motivo":"nota_sem_lastro","pessoas":1}]')
     or (v_s->'em_outra_campanha'->>'pessoas')::int <> 1
     or v_s->'em_outra_campanha'->'campanhas' <> '[{"campanha":"Talent Pool","pessoas":1}]'::jsonb
     or (v_s->'em_outra_campanha'->'agora'->>'pessoas')::int <> 0
     or (v_s->'teto_diario'->>'mensagens_por_dia')::int <> 40
     or v_s->'teto_diario'->'outras_campanhas_no_ar' <> '[{"campanha":"[TESTE] zzt30 no ar","matriculas_em_andamento":1}]'::jsonb
     or (v_s->'esgota_em'->>'campanhas_dividindo')::int <> 2
     or (v_s->'reconferencia'->>'a_parar')::int <> 5
     or v_s->'reconferencia'->'por_motivo' <> '{"opt_out":4,"empresa_bloqueada":1}'::jsonb then
    raise exception 'FALHOU %: %', v_caso, v_s;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 dry_run read-only ============================
  v_caso := '08 dry_run: devolve a simulacao inteira (carga, tres numeros, resumo) e NAO escreve nada; nenhum id de linha desfeita';
  v_snap := pg_temp._t30_snap(v_r);
  v_j := public.ob_cx_build_campaign(v_r, '{"toques":2,"intervalo_dias_uteis":4}', '[TESTE] zzt30 conexoes', 'suite-030');
  if pg_temp._t30_snap(v_r) <> v_snap then raise exception 'FALHOU %: o dry_run escreveu', v_caso; end if;
  if v_j->>'acao' <> 'simulada' or not (v_j->>'dry_run')::boolean or v_j->'campaign_id' <> 'null'::jsonb
     or v_j->'carga'->'real' ? 'campaign_id' or v_j->'resumo'->'campanha'->'campaign_id' <> 'null'::jsonb
     or (v_j->'pessoas') <> '{"aprovadas":10,"matriculadas":4,"fora_na_carga":{"empresa_bloqueada":1,"opt_out":4,"ja_abordado_nesta_oferta":1}}'::jsonb
     or (v_j->'copia_fixa'->>'passos_template')::int <> 2 or (v_j->'copia_fixa'->>'bloqueia')::int <> 0
     or v_j->'copia_fixa'->'tokens' <> jsonb_build_array(v_k1, v_k2) then
    raise exception 'FALHOU %: %', v_caso, v_j - 'resumo';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 a construcao de verdade ============================
  v_caso := '09 gravando: campanha PAUSED, janela do mercado (Sao Paulo 9-18 seg-sex), parar ao responder, UM remetente = a conta';
  v_t0 := clock_timestamp();
  v_j := public.ob_cx_build_campaign(v_r, '{"toques":2,"intervalo_dias_uteis":4}', '[TESTE] zzt30 conexoes', 'suite-030', false);
  v_ms := extract(epoch from clock_timestamp() - v_t0) * 1000;
  raise warning '[030/09] construcao gravando: % ms', round(v_ms);
  v_cid := (v_j->>'campaign_id')::uuid;
  if v_j->>'acao' <> 'construida' or v_cid is null
     or not exists (select 1 from public.ob_campaigns c where c.id = v_cid and c.status = 'paused' and c.timezone = 'America/Sao_Paulo'
                     and c.start_hour = 9 and c.end_hour = 18 and c.active_days = '{1,2,3,4,5}' and c.stop_on_reply
                     and c.invite_note_mode = 'none' and not c.li_engagement_steps and c.name = '[TESTE] zzt30 conexoes')
     or (select count(*) from public.ob_campaign_senders where campaign_id = v_cid) <> 1
     or not exists (select 1 from public.ob_campaign_senders where campaign_id = v_cid and linkedin_account_id = v_acc
                     and email_sender_id is null and is_active) then
    raise exception 'FALHOU %: %', v_caso, v_j - 'resumo';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 a sequencia ============================
  v_caso := '10 sequencia plana: mensagem t1, wait 4, mensagem t2, end - prompt_id, idioma e days 0 em todo toque';
  select id into v_seq from public.ob_sequences where campaign_id = v_cid and is_active;
  select string_agg(s.type || '=' || s.content::text, ' ; ' order by s.sort_order) into v_got
    from public.ob_steps s where s.sequence_id = v_seq and s.is_active;
  if v_got is distinct from
       'linkedin_message=' || jsonb_build_object('prompt_id', v_k1, 'language', 'pt-BR', 'days', 0)::text
       || ' ; wait={"days": 4} ; linkedin_message=' || jsonb_build_object('prompt_id', v_k2, 'language', 'pt-BR', 'days', 0)::text
       || ' ; end={}'
     or (select count(*) from public.ob_sequences where campaign_id = v_cid) <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 as tres linhas por toque (C2) ============================
  v_caso := '11 tres linhas por toque: prompts + prompt_configs(template, corpo = {chave} casando ^\{\w+\}$, limite EXPLICITO = ceil(maior x 1,1)) + content.prompt_id';
  select string_agg(format('%s:%s', pc.prompt_id, pc.msg_char_limit), ',' order by pc.prompt_id) into v_got
    from public.prompt_configs pc join public.prompts p on p.id = pc.prompt_id
   where pc.prompt_id in (v_k1, v_k2) and pc.channel = 'linkedin' and pc.mode = 'template' and pc.active
     and pc.template_message = '{' || pc.prompt_id || '}' and pc.template_message ~ '^\{\w+\}$'
     and pc.template_message ~ '^\{[A-Za-z0-9_]+\}$';
  if v_got is distinct from format('%s:%s,%s:%s', v_k1, ceil(v_max1 * 1.1)::int, v_k2, ceil(v_max2 * 1.1)::int)
     or ceil(v_max1 * 1.1)::int = 500 or ceil(v_max1 * 1.1)::int < v_max1 then
    raise exception 'FALHOU %: % (maiores %/%)', v_caso, v_got, v_max1, v_max2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 12 os leads proprios ============================
  v_caso := '12 lead proprio por pessoa: people_id e e-mail nulos, URL da rede, empresa/cargo do perfil, variables = {_src, t1, t2} com o texto BYTE A BYTE';
  select count(*),
         count(*) filter (where l.people_id is null and l.email is null
                            and l.linkedin_url = 'https://www.linkedin.com/in/' || it.public_identifier || '/'
                            and l.company = 'Zzt30 Sistemas' and l.title = 'Chief Technology Officer'
                            and l.variables ?& array['_src', v_k1, v_k2] and (select count(*) from jsonb_object_keys(l.variables)) = 3
                            and l.variables->>'_src' = (select batch_label from public.ob_cx_rounds where id = v_r)
                            and md5(l.variables->>v_k1) = md5(it.copy->>'t1') and md5(l.variables->>v_k2) = md5(it.copy->>'t2')
                            and l.variables->>v_k1 = it.copy->>'t1' and l.variables->>v_k2 = it.copy->>'t2')
    into v_n, v_n2
    from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
   where it.round_id = v_r;
  if v_n <> 8 or v_n2 <> 8
     or exists (select 1 from public.ob_cx_round_items where round_id = v_r and status = 'carregado' and copy_md5 is distinct from public.ob_cx_copy_md5(copy)) then
    raise exception 'FALHOU %: leads=% conformes=%', v_caso, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 a supressao herdada (C3) e o alcance dela ============================
  v_caso := '13 supressao herdada EXPLICITA (do_not_contact, unsubscribed, URL ja suprimida em outra forma): lead novo do_not_contact, ob_suppression da URL exata, ob_is_suppressed true, sem matricula; INFERIDA (bounce gravado como do_not_contact na matricula - m1): lead do_not_contact SEM linha permanente; e o alcance (m2): a linha nao pega outra forma da URL';
  select string_agg(it.public_identifier, ',' order by it.public_identifier) into v_got
    from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
   where it.round_id = v_r and it.status = 'suprimido' and it.motivo = 'opt_out' and it.motivo_detalhe->>'fonte' = 'carga'
     and it.motivo_detalhe->>'marca' = 'explicita'
     and it.copy is not null and it.copy_md5 is null and l.do_not_contact
     and public.ob_is_suppressed(l.linkedin_url, 'linkedin_url')
     and exists (select 1 from public.ob_suppression s where s.type = 'linkedin_url' and s.value = lower(btrim(l.linkedin_url)))
     and not exists (select 1 from public.ob_enrollments e where e.lead_id = l.id);
  if v_got is distinct from 'zzt30-opt,zzt30-sup,zzt30-uns'
     or not exists (select 1 from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
                     where it.round_id = v_r and it.public_identifier = 'zzt30-uns' and l.unsubscribed)
     or (select reason from public.ob_suppression where type = 'linkedin_url' and value = 'https://www.linkedin.com/in/zzt30-uns/') <> 'unsubscribe'
     or (select reason from public.ob_suppression where type = 'linkedin_url' and value = 'https://www.linkedin.com/in/zzt30-opt/') <> 'manual'
     or not exists (select 1 from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
                     where it.round_id = v_r and it.public_identifier = 'zzt30-inf' and it.status = 'suprimido' and it.motivo = 'opt_out'
                       and it.motivo_detalhe->>'marca' = 'inferida' and l.do_not_contact and not l.hard_bounced
                       and not exists (select 1 from public.ob_enrollments e where e.lead_id = l.id))
     or exists (select 1 from public.ob_suppression where type = 'linkedin_url' and value like '%zzt30-inf%')
     or public.ob_is_suppressed('https://linkedin.com/in/zzt30-opt', 'linkedin_url') then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 bounce NAO herdado; empresa bloqueada depois da triagem; CX-26 ============================
  v_caso := '14 hard_bounced do lead antigo nao passa e a pessoa entra; empresa bloqueada DEPOIS da triagem sai empresa_bloqueada sem lead (M2); item carregado por outra rodada da oferta sai ja_abordado sem lead; o da rodada ABORTADA entra';
  if not exists (select 1 from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
                  where it.round_id = v_r and it.public_identifier = 'zzt30-bnc' and it.status = 'carregado' and not l.hard_bounced and not l.do_not_contact)
     or not exists (select 1 from public.ob_cx_round_items it
                     where it.round_id = v_r and it.public_identifier = 'zzt30-blk' and it.status = 'suprimido'
                       and it.motivo = 'empresa_bloqueada' and it.lead_id is null and it.copy is not null and it.copy_md5 is null
                       and it.motivo_detalhe->>'fonte' = 'perfil' and it.motivo_detalhe->>'nivel' = 'nome'
                       and (it.motivo_detalhe->>'carga')::boolean
                       and it.motivo_detalhe->>'block_company_id' = (select id::text from public.block_company where company_name = 'Zzt30 Bloqueada Ltda'))
     or not exists (select 1 from public.ob_cx_round_items it
                     where it.round_id = v_r and it.public_identifier = 'zzt30-conf' and it.status = 'suprimido'
                       and it.motivo = 'ja_abordado_nesta_oferta' and it.lead_id is null
                       and it.motivo_detalhe->>'round_id' = v_r2::text and it.motivo_detalhe->>'fonte' = 'carga' and it.copy_md5 is null)
     or not exists (select 1 from public.ob_cx_round_items where round_id = v_r and public_identifier = 'zzt30-abort' and status = 'carregado') then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 a carga ============================
  v_caso := '15 carga: o par dry -> real deu 4 matriculas e 4 puladas (os opt-out), 0 erro; matriculas active na conta e na sequencia; itens carregado com lead_id';
  if (v_j->'carga'->'simulada'->>'enrolled')::int <> 4 or (v_j->'carga'->'real'->>'enrolled')::int <> 4
     or (v_j->'carga'->'real'->>'skipped')::int <> 4 or (v_j->'carga'->'real'->>'errors')::int <> 0
     or (v_j->'carga'->'simulada'->>'dry_run')::boolean is not true
     or (select count(*) from public.ob_enrollments e where e.campaign_id = v_cid and e.status = 'active'
            and e.assigned_linkedin_account = v_acc and e.sequence_id = v_seq) <> 4
     or (select count(*) from public.ob_enrollments where campaign_id = v_cid) <> 4
     or (select string_agg(public_identifier, ',' order by public_identifier) from public.ob_cx_round_items
          where round_id = v_r and status = 'carregado' and lead_id is not null) <> 'zzt30-a,zzt30-abort,zzt30-b,zzt30-bnc' then
    raise exception 'FALHOU %: %', v_caso, v_j->'carga';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 16 os tres numeros + nada sai ============================
  v_caso := '16 ob_copy_fixa_status da campanha: passos_template 2, bloqueia 0, tokens = as duas chaves; li_outbox vazio, campanha pausada';
  v_j2 := public.ob_copy_fixa_status(v_cid);
  if (v_j2->>'passos_template')::int <> 2 or (v_j2->>'bloqueia')::int <> 0 or (v_j2->>'leads_em_voo')::int <> 4
     or (select jsonb_agg(t) from jsonb_array_elements(v_j2->'passos') p, jsonb_array_elements(p->'tokens') t) <> jsonb_build_array(v_k1, v_k2)
     or pg_temp._t30_tres(v_j2) <> 'a=true b=true c=true'
     or exists (select 1 from public.li_outbox o join public.ob_enrollments e on e.id = o.ob_enrollment_id where e.campaign_id = v_cid) then
    raise exception 'FALHOU %: %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 17 as 4 fixtures quebradas (7.7) ============================
  v_caso := '17 fixtures quebradas: sem prompt_id derruba SO passos_template; hifen derruba SO tokens; limite baixo e people_id derrubam SO bloqueia';
  select string_agg(f.nome || ' ' || pg_temp._t30_tres(pg_temp._t30_cf_com(f.sql, v_cid)), ' | ' order by f.n) into v_got
    from (values
      (1, 'sem_prompt_id', format('update public.ob_steps set content = content - ''prompt_id'' where sequence_id = %L and type = ''linkedin_message''', v_seq)),
      (2, 'hifen', format('update public.prompt_configs set template_message = %L where prompt_id = %L', '{cx-' || substr(v_k1, 3) || '}', v_k1)),
      (3, 'limite_baixo', format('update public.prompt_configs set msg_char_limit = 50 where prompt_id = %L', v_k1)),
      (4, 'people_id', format('update public.ob_leads set people_id = (select id from public.people limit 1) where id in (select lead_id from public.ob_enrollments where campaign_id = %L)', v_cid))
    ) f(n, nome, sql);
  if v_got is distinct from 'sem_prompt_id a=false b=true c=true | hifen a=true b=true c=false | limite_baixo a=true b=false c=true | people_id a=true b=false c=true' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  -- e as fixtures foram desfeitas
  if pg_temp._t30_tres(public.ob_copy_fixa_status(v_cid)) <> 'a=true b=true c=true' then
    raise exception 'FALHOU %: a campanha nao voltou ao estado bom', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 18 registro, rodada, trilha ============================
  v_caso := '18 ob_campaign_registry (canal, mercado, lote, 4 leads, cadencia, 1 remetente), rodada campanha_pausada com campaign_id, evento sem texto';
  if not exists (select 1 from public.ob_campaign_registry g where g.campaign_id = v_cid and g.channels = array['linkedin'] and g.market = 'br'
                  and g.lead_batch_label = (select batch_label from public.ob_cx_rounds where id = v_r) and g.lead_count = 4
                  and jsonb_array_length(g.sequence_summary) = 4 and jsonb_array_length(g.senders_snapshot) = 1
                  and not g.enrichment and g.created_by = 'suite-030')
     or not exists (select 1 from public.ob_cx_rounds where id = v_r and phase = 'campanha_pausada' and campaign_id = v_cid)
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'campanha_construida') <> 1
     or exists (select 1 from public.ob_cx_events where round_id = v_r and event_type = 'campanha_construida'
                 and (data::text like '%Zuleica%' or (data->>'matriculados')::int <> 4
                      or data->'fora_na_carga' <> '{"empresa_bloqueada":1,"opt_out":4,"ja_abordado_nesta_oferta":1}'::jsonb)) then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 19 idempotencia ============================
  v_caso := '19 de novo (simulando e gravando): ja_construida, mesma campanha, nada novo';
  v_snap := pg_temp._t30_snap(v_r);
  v_j2 := public.ob_cx_build_campaign(v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'outro nome', 'suite-030', false);
  if v_j2->>'acao' <> 'ja_construida' or (v_j2->>'campaign_id')::uuid <> v_cid
     or (public.ob_cx_build_campaign(v_r, '{"toques":2,"intervalo_dias_uteis":4}', 'outro nome', 'suite-030', true))->>'acao' <> 'ja_construida'
     or pg_temp._t30_snap(v_r) <> v_snap then
    raise exception 'FALHOU %: %', v_caso, v_j2 - 'resumo';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 20 status depois de construir ============================
  v_caso := '20 ob_cx_status depois: os nove itens do RF-30 + campanha (paused, 4 active, li_outbox 0, tres numeros) + reconferencia zerada; esgota em 5 dias uteis com o que FALTA';
  v_s := public.ob_cx_status(v_r);
  if v_s->'conta'->>'unipile_account_id' <> v_acc or (v_s->'conta'->>'remetentes_na_campanha')::int <> 1
     or v_s->'oferta'->>'nome' is null or v_s->>'idioma' <> 'pt-BR'
     or (v_s->'pessoas') <> '{"na_rodada":12,"na_lista":4,"carregadas":4}'::jsonb
     or v_s->'cadencia'->>'fonte' <> 'campanha' or v_s->'cadencia'->'intervalos_dias_uteis' <> '[4]'::jsonb or (v_s->'cadencia'->>'toques')::int <> 2
     or v_s->'janela' <> '{"fuso":"America/Sao_Paulo","inicio":9,"fim":18,"dias":[1,2,3,4,5],"fonte":"campanha"}'::jsonb
     or (v_s->'teto_diario'->>'mensagens_por_dia')::int <> 40
     or (v_s->'esgota_em') <> '{"mensagens_total":8,"mensagens_restantes":8,"pessoas_sem_nenhuma":4,"dias_uteis_sozinha":5,"dias_uteis_dividindo":5,"campanhas_dividindo":2,"intervalo_a_definir":false}'::jsonb
     or (v_s->'suprimidos'->>'pessoas')::int <> 6
     or not (v_s->'suprimidos'->'por_motivo' @> '[{"motivo":"opt_out","pessoas":4,"por_que":"Pediu para não ser contatado"},{"motivo":"ja_abordado_nesta_oferta","pessoas":1},{"motivo":"empresa_bloqueada","pessoas":1}]')
     or (v_s->'fora_da_lista'->>'pessoas')::int <> 8
     or (v_s->'em_outra_campanha'->>'pessoas')::int <> 1
     or (v_s->'reconferencia'->>'a_parar')::int <> 0 or (v_s->'reconferencia'->>'conferidos')::int <> 4
     or v_s->'campanha'->>'status' <> 'paused' or v_s->'campanha'->'matriculas' <> '{"active":4}'::jsonb
     or (v_s->'campanha'->>'li_outbox')::int <> 0
     or v_s->'campanha'->'copia_fixa'->'tokens' <> jsonb_build_array(v_k1, v_k2)
     or (v_s->'campanha'->'copia_fixa'->>'bloqueia')::int <> 0 then
    raise exception 'FALHOU %: %', v_caso, v_s;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 21 RF-31 ============================
  v_caso := '21 RF-31: a campanha aparece em ob_campaign_funnel e ob_campaign_metrics como qualquer outra (paused, 4 ativas)';
  if not exists (select 1 from public.ob_campaign_funnel where campaign_id = v_cid and campaign_status = 'paused' and total_launched = 4)
     or not exists (select 1 from public.ob_campaign_metrics where campaign_id = v_cid and campaign_status = 'paused' and active = 4) then
    raise exception 'FALHOU %: funil=% metricas=%', v_caso,
      (select row_to_json(f)::text from public.ob_campaign_funnel f where campaign_id = v_cid),
      (select row_to_json(m)::text from public.ob_campaign_metrics m where campaign_id = v_cid);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 22 mutantes do executor ============================
  -- a copia do corpo VIVO do executor com UMA troca roda contra uma rodada pronta e e desfeita; M0 (sem troca) constroi
  v_caso := '22 mutantes: M0 constroi; sem prompt_id, hifen, limite/4 na config, people_id, texto alterado, 2 remetentes, sem idioma, supressao nao herdada - todos RECUSADOS pela propria RPC';
  perform pg_temp._t30_ate_copy(v_rmut, v_acc5, v_card);
  perform pg_temp._t30_item(v_rmut, v_acc5, 'zzt30-m1', v_t1, v_t2);
  perform pg_temp._t30_item(v_rmut, v_acc5, 'zzt30-opt', v_t1, v_t2);
  update public.ob_cx_rounds set phase = 'revisao2' where id = v_rmut;
  select prosrc into v_body from pg_proc where oid = 'public.ob_cx_build_campaign_exec(uuid, jsonb, text, text, boolean)'::regprocedure;
  select string_agg(format('%s => %s', m.nome, left(r.res, 160)), E'\n' order by m.n) into v_got
    from (values
      (0, 'M0', '-- a chave, o token, o limite', '-- a chave, o token, o limite', 'OK|'),
      (1, 'sem_prompt_id', 'jsonb_build_object(''prompt_id'', v_chave, ''language'', v_round.language, ''days'', 0)',
                           'jsonb_build_object(''language'', v_round.language, ''days'', 0)', '22023|copia_fixa_nao_confere:'),
      (2, 'hifen', 'v_prefix := v_round.copy_slug_prefix;', 'v_prefix := ''cx-'' || substr(v_round.copy_slug_prefix, 3);', '22023|token_invalido:'),
      (3, 'limite_na_config', '''{'' || v_chave || ''}'', v_limite[v_n], true,', '''{'' || v_chave || ''}'', v_limite[v_n] / 4, true,', '22023|copia_fixa_nao_confere:'),
      (4, 'people_id', 'values (null, v_p->>''first_name''', 'values ((select id from public.people limit 1), v_p->>''first_name''', '22023|texto_divergente:'),
      (5, 'texto_alterado', 'v_p->''copy''->>(''t'' || v_n));', 'v_p->''copy''->>(''t'' || v_n) || '' '');', '22023|texto_divergente:'),
      (6, 'dois_remetentes', 'values (v_cid, v_round.unipile_account_id);', format('values (v_cid, v_round.unipile_account_id), (v_cid, %L);', v_acc6), '22023|remetente_unico:'),
      (7, 'sem_idioma', 'jsonb_build_object(''prompt_id'', v_chave, ''language'', v_round.language, ''days'', 0)',
                        'jsonb_build_object(''prompt_id'', v_chave, ''days'', 0)', '22023|idioma_ou_cadencia_invalidos:'),
      (8, 'supressao_nao_herdada', '(v_p->>''opt_out_lead'')::boolean, (v_p->>''unsub'')::boolean, false)', 'false, false, false)', '22023|carga_divergente:')
    ) m(n, nome, de, para, esperado)
    cross join lateral (
      select case when position(m.de in v_body) = 0 then 'MUTANTE_NAO_APLICOU'
                  else pg_temp._t30_desfaz(format(
                         'select pg_temp._t30_mut(%L, %L, %L)', replace(v_body, m.de, m.para), v_rmut, m.nome)) end as res
    ) r
   where r.res not like m.esperado || '%';
  if v_got is not null then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 23 blindagem ============================
  v_caso := '23 blindagem: RPCs SECURITY DEFINER com search_path, service_role executa as publicas, NINGUEM de fora executa o exec; dry_run DEFAULT true por ultimo (build e sync)';
  if not (select bool_and(p.prosecdef and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%'))
            from pg_proc p where p.oid in ('public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean)'::regprocedure,
                                            'public.ob_cx_build_campaign_exec(uuid, jsonb, text, text, boolean)'::regprocedure,
                                            'public.ob_cx_status(uuid)'::regprocedure,
                                            'public.ob_cx_leads_da_pessoa(text[])'::regprocedure,
                                            'public.ob_cx_carga_vetos(uuid)'::regprocedure,
                                            'public.ob_cx_recheck(uuid)'::regprocedure,
                                            'public.ob_cx_sync_supressao(uuid, text, boolean)'::regprocedure))
     or not exists (select 1 from pg_proc p where p.oid = 'public.ob_cx_copy_template_ok(text, text)'::regprocedure
                     and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%'))
     or exists (select 1 from unnest(array['public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean)', 'public.ob_cx_status(uuid)',
                                           'public.ob_cx_recheck(uuid)', 'public.ob_cx_sync_supressao(uuid, text, boolean)',
                                           'public.ob_cx_carga_vetos(uuid)', 'public.ob_cx_leads_da_pessoa(text[])']) f
                 where not has_function_privilege('service_role', f, 'EXECUTE'))
     or has_function_privilege('service_role', 'public.ob_cx_build_campaign_exec(uuid, jsonb, text, text, boolean)', 'EXECUTE')
     or exists (select 1 from unnest(array['anon', 'authenticated']) r, unnest(array[
                  'public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean)', 'public.ob_cx_build_campaign_exec(uuid, jsonb, text, text, boolean)',
                  'public.ob_cx_status(uuid)', 'public.ob_cx_copy_template_ok(text, text)', 'public.ob_cx_recheck(uuid)',
                  'public.ob_cx_sync_supressao(uuid, text, boolean)', 'public.ob_cx_carga_vetos(uuid)', 'public.ob_cx_leads_da_pessoa(text[])']) f
                 where has_function_privilege(r, f, 'EXECUTE'))
     or pg_get_function_arguments('public.ob_cx_build_campaign(uuid, jsonb, text, text, boolean)'::regprocedure) not like '%p_dry_run boolean DEFAULT true'
     or pg_get_function_arguments('public.ob_cx_sync_supressao(uuid, text, boolean)'::regprocedure) not like '%p_dry_run boolean DEFAULT true' then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 24 nada vivo mudou ============================
  v_caso := '24 nada vivo mudou: md5 dos corpos de ob_tick, ob_load_campaign, ob_copy_fixa_status e mais 7 = os de antes da 029; as 385 funcoes fora de ob_cx_* iguais; ninguem fora de ob_cx_* chama as novas';
  select string_agg(proname || '=' || md5(prosrc), ' ' order by proname) into v_got
    from pg_proc where pronamespace = 'public'::regnamespace
     and proname in ('ob_tick', 'ob_load_campaign', 'ob_copy_fixa_status', 'ob_is_suppressed', 'ob_lead_opt_out', 'ob_eng_lead_suppression',
                     'ob_next_sending_day', 'ob_li_in_window', 'ob_norm_linkedin', 'ob_li_budget');
  if v_got is distinct from 'ob_copy_fixa_status=6dd89c83f7c7e73a58886f6a344df667 ob_eng_lead_suppression=584b6d6756e4c3d97e78a7517699fc6d ob_is_suppressed=d2df93c8cba67ad8403b2879f73dac96 ob_lead_opt_out=7f3a24e86d26f33b09019fbe7eea9d51 ob_li_budget=4b00fd5c7465103564cf554817300e41 ob_li_in_window=6a1d97d3de2e38d0674def2a2d074807 ob_load_campaign=1e0133f61a3a67a3afb3472302142fd0 ob_next_sending_day=8e4ea83f6cf7617143a71af48e822ece ob_norm_linkedin=36841d9786dd96067f5c12c5e409bf2d ob_tick=c2445bab260ced0b2e0de57fb0df615c' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  select md5(string_agg(p.oid::regprocedure::text || ':' || md5(p.prosrc), ',' order by p.oid::regprocedure::text)), count(*)
    into v_txt, v_n
    from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname not like 'ob\_cx\_%' and p.prokind = 'f';
  if v_txt <> '8d7f72d5db88a6903e3a7c96e1d1bed6' or v_n <> 385
     or exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname not like 'ob\_cx\_%'
                 and (p.prosrc like '%ob_cx_build_campaign%' or p.prosrc like '%ob_cx_status%' or p.prosrc like '%ob_cx_copy_template_ok%'
                      or p.prosrc like '%ob_cx_recheck%' or p.prosrc like '%ob_cx_sync_supressao%' or p.prosrc like '%ob_cx_carga_vetos%'
                      or p.prosrc like '%ob_cx_leads_da_pessoa%')) then
    raise exception 'FALHOU %: fora de ob_cx_* % funcoes md5 %', v_caso, v_n, v_txt;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 25 o mecanismo do intervalo (o porque do contrato) ============================
  v_caso := '25 o contrato do intervalo se apoia no ob_tick vivo: v_is_first e 1o grau por network_distance, content.days nao vale para ele, e a janela da campanha so e lida no ramo de e-mail';
  select prosrc into v_body from pg_proc where oid = 'public.ob_tick(boolean, integer, boolean, text[])'::regprocedure;
  if position('IF NOT COALESCE(v_due, TRUE) AND NOT v_is_first THEN' in v_body) = 0
     or position('v_is_first   := upper(COALESCE(r_lo.network_distance,'''')) LIKE ''FIRST%''' in v_body) = 0
     or (select count(*) from regexp_matches(v_body, 'v_is_first\s*:=', 'g')) <> 1
     or (select count(*) from regexp_matches(v_body, 'ob_in_window\(', 'g')) <> 1
     or position('WHEN ''email'' THEN' in v_body) = 0
     or position('WHEN ''email'' THEN' in v_body) > position('public.ob_in_window(' in v_body)
     or position('r_camp.active_days, r_camp.start_hour, r_camp.timezone);' in v_body) = 0 then
    raise exception 'FALHOU %: o ob_tick mudou - rever CX-62/CX-63', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 26 desempenho (rodada pequena) ============================
  v_caso := '26 a construcao gravando (10 pessoas, com o casamento contra o pool real de leads) cabe folgada';
  if v_ms > 8000 then raise exception 'FALHOU %: % ms', v_caso, round(v_ms); end if;
  v_ok := v_ok + 1;

  -- ============================ 27 o atalho da chave nao perde ninguem ============================
  v_caso := '27 ob_cx_leads_da_pessoa = a chave canonica do pool inteiro: nenhum lead com chave fica fora dos candidatos, e o resultado e o mesmo para as chaves lentas e uma amostra';
  select count(*) into v_n
    from public.ob_leads l
   where l.linkedin_url is not null and public.ob_cx_linkedin_ident(l.linkedin_url) is not null
     and not (l.linkedin_url ilike '%/in/%'
              and (lower(substring(l.linkedin_url from '/in/([^/?#]+)')) = public.ob_cx_linkedin_ident(l.linkedin_url)
                   or lower(substring(l.linkedin_url from '/in/([^/?#]+)')) ~ '[^a-z0-9_.-]'));
  if v_n <> 0 then raise exception 'FALHOU %: % lead(s) escapariam do atalho', v_caso, v_n; end if;
  with ks as (
    select distinct public.ob_cx_linkedin_ident(l.linkedin_url) as k
      from public.ob_leads l
     where l.linkedin_url is not null
       and (lower(substring(l.linkedin_url from '/in/([^/?#]+)')) ~ '[^a-z0-9_.-]' or l.id::text like 'a%')
  ),
  arr as (select array_agg(k) as a from ks where k is not null),
  cheio as (
    select public.ob_cx_linkedin_ident(l.linkedin_url) as k, l.id
      from public.ob_leads l, arr where public.ob_cx_linkedin_ident(l.linkedin_url) = any (arr.a)
  ),
  rapido as (select p.k, p.lead_id as id from arr, public.ob_cx_leads_da_pessoa(arr.a) p)
  select (select count(*) from (select * from cheio except select * from rapido) x)
       + (select count(*) from (select * from rapido except select * from cheio) y),
         (select count(*) from cheio)
    into v_n, v_n2;
  if v_n <> 0 or v_n2 < 100 then raise exception 'FALHOU %: % diferenca(s) em % pares', v_caso, v_n, v_n2; end if;
  v_ok := v_ok + 1;

  -- ============================ 28 opt-out DEPOIS da construcao (M1) ============================
  v_caso := '28 opt-out gravado depois num lead antigo: recheck acusa (a_parar 1), status mostra, sync simulando nao escreve, sync gravando marca o lead PROPRIO (do_not_contact, ob_suppression, item suprimido {sincronizacao}) e a copia fixa passa a ver 3; recheck volta a 0';
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_sync_supressao(%L, %L, null)', v_r, 's')), 'dry_run_nulo');
  perform pg_temp._t30_expect(v_caso, pg_temp._t30_try(format('select public.ob_cx_sync_supressao(%L, %L, true)', v_r5, 's')), 'sem_campanha');
  insert into public.ob_leads (first_name, linkedin_url, do_not_contact) values ('Zzt30 antigo', 'http://www.linkedin.com/in/zzt30-a', true);
  v_j := public.ob_cx_recheck(v_r);
  if (v_j->>'a_parar')::int <> 1 or (v_j->>'sincronizaveis')::int <> 1 or v_j->'por_motivo' <> '{"opt_out":1}'::jsonb
     or (public.ob_cx_status(v_r)->'reconferencia'->>'a_parar')::int <> 1 then
    raise exception 'FALHOU % (recheck): %', v_caso, v_j;
  end if;
  v_snap := pg_temp._t30_snap(v_r);
  v_j := public.ob_cx_sync_supressao(v_r, 'suite-030');
  if pg_temp._t30_snap(v_r) <> v_snap or (v_j->>'a_marcar')::int <> 1 or (v_j->>'marcados')::int <> 0 then
    raise exception 'FALHOU % (sync simulando): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_sync_supressao(v_r, 'suite-030', false);
  if (v_j->>'marcados')::int <> 1
     or not exists (select 1 from public.ob_cx_round_items it join public.ob_leads l on l.id = it.lead_id
                     where it.round_id = v_r and it.public_identifier = 'zzt30-a' and l.do_not_contact
                       and it.status = 'suprimido' and it.motivo = 'opt_out' and it.motivo_detalhe->>'fonte' = 'sincronizacao'
                       and it.copy_md5 is null and it.copy is not null)
     or (select reason from public.ob_suppression where type = 'linkedin_url' and value = 'https://www.linkedin.com/in/zzt30-a/') <> 'manual'
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'supressao_sincronizada') <> 1
     or (public.ob_copy_fixa_status(v_cid)->>'leads_em_voo')::int <> 3
     or (public.ob_cx_recheck(v_r)->>'a_parar')::int <> 0 then
    raise exception 'FALHOU % (sync gravando): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 29 empresa bloqueada DEPOIS da construcao ============================
  v_caso := '29 empresa bloqueada depois de construir: recheck acusa os 3 em voo como empresa_bloqueada; o sync NAO escreve nada (parar e o /bloqueio) e avisa';
  insert into public.block_company (company_name, market, motivo, origem, blocked, atualizado_por)
  values ('Zzt30 Sistemas', 'br', 'cliente', 'manual', true, 'suite-030');
  v_j := public.ob_cx_recheck(v_r);
  if (v_j->>'a_parar')::int <> 3 or (v_j->>'pendentes_de_bloqueio')::int <> 3 or (v_j->>'sincronizaveis')::int <> 0 then
    raise exception 'FALHOU % (recheck): %', v_caso, v_j;
  end if;
  v_snap := pg_temp._t30_snap(v_r);
  v_j := public.ob_cx_sync_supressao(v_r, 'suite-030', false);
  if (v_j->>'marcados')::int <> 0 or (v_j->>'pendentes_de_bloqueio')::int <> 3 or v_j->>'aviso' is null
     or pg_temp._t30_snap(v_r) <> v_snap then
    raise exception 'FALHOU % (sync): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 30 volume ============================
  v_caso := '30 volume: 600 pessoas construidas gravando (vetos, leads, par de carga, conferencia e resumo) abaixo de 8 s - o statement_timeout de quem chama por PostgREST';
  perform pg_temp._t30_ate_copy(v_rvol, v_acc7, v_card);
  for v_n in 1..600 loop
    -- outra empresa: a do caso 29 ("Zzt30 Sistemas") esta bloqueada nesta transacao
    perform pg_temp._t30_item(v_rvol, v_acc7, 'zzt30v-' || v_n, v_t1, v_t2, 'copy_pronto', null, null, 'Zzt30 Volume');
  end loop;
  update public.ob_cx_rounds set phase = 'revisao2' where id = v_rvol;
  v_t0 := clock_timestamp();
  v_j := public.ob_cx_build_campaign(v_rvol, '{"toques":2,"intervalo_dias_uteis":4}', '[TESTE] zzt30 volume', 'suite-030', false);
  v_ms_vol := extract(epoch from clock_timestamp() - v_t0) * 1000;
  raise warning '[030/30] construcao de 600 pessoas: % ms', round(v_ms_vol);
  if (v_j->'pessoas'->>'matriculadas')::int <> 600 or (v_j->'copia_fixa'->>'bloqueia')::int <> 0 or v_ms_vol > 8000 then
    raise exception 'FALHOU %: % ms, %', v_caso, round(v_ms_vol), v_j->'pessoas';
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 030: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 030 (build_campaign, status e reconferencia): %/% OK (construcao %ms, 600 pessoas %ms). SUITE ENCERRADA COM ROLLBACK.',
    v_ok, c_total, round(v_ms), round(v_ms_vol);
end
$suite$;
