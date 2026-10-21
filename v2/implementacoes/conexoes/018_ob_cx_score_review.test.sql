-- =============================================================================
-- 018_ob_cx_score_review.test.sql - Tarefa 5.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite da revisao 1 no banco (018_ob_cx_score_review.sql): a fila da pontuacao (claim/apply),
-- as 3 tentativas pagas, o corte por nota na borda, as linhas da planilha (revisao e fora),
-- ob_cx_apply_review (dry_run read-only, carimbo, removida, rejeitadas, reincluida, pendente,
-- idempotencia, removida que nao reabre), o registro de arquivos e o catalogo.
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture SINTETICA
-- (conta de teste em li_senders, rodadas criadas pela RPC, perfis/empresas/rede com prefixo zzt18)
-- e TERMINA EM `raise exception`: o placar sai na mensagem e tudo volta atras. Nao apaga linha
-- (o execute_sql do MCP recusa bloco com a palavra do apagamento).
-- =============================================================================
do $suite$
declare
  c_total  constant int := 28;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_rows   jsonb;
  v_acc    text := 't-cx-suite-018-' || replace(gen_random_uuid()::text, '-', '');
  v_r1 uuid; v_r2 uuid; v_r3 uuid; v_rl uuid;
  v_it uuid[];          -- os 7 itens listado da R1, na ordem do id (a ordem da claim)
  v_s1 uuid; v_d1 uuid; -- suprimido e sem_dado da R1 (ja sairam na triagem)
  v_a uuid; v_b uuid;   -- itens da R2
  v_c3 uuid;            -- o cortado por nota da R3
  v_r4 uuid; v_i4 uuid; -- rodada da saida cortada (asercao 20)
  v_r5 uuid; v_r6 uuid; v_r7 uuid; v_r8 uuid; v_x uuid[]; v_bc uuid;
  v_claim uuid;
  v_spent0 numeric; v_spent1 numeric;
  v_calls0 int; v_calls1 int;
  v_ev0 int; v_ev1 int;
  v_md5a text; v_md5b text;
  v_n int;
  v_snap jsonb;
  v_rec record;
  v_pid4 text;
begin
  create function pg_temp._t18_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t18_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  -- item 'listado' com rede + perfil + empresa (cache global, chave zzt18 - nao colide com a rede real)
  create function pg_temp._t18_item(p_round uuid, p_acc text, p_pid text, p_status text default 'listado',
                                    p_motivo text default null, p_detalhe jsonb default null)
  returns uuid language plpgsql as $f$
  declare v uuid;
  begin
    insert into public.ob_cx_network (unipile_account_id, public_identifier, first_name, last_name, headline, public_profile_url)
    values (p_acc, p_pid, 'Pessoa', upper(p_pid), 'CTO na Zzt18 Sistemas', 'https://www.linkedin.com/in/' || p_pid)
    on conflict do nothing;
    insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count_range, hq_location, website)
    values ('zzt18-sistemas', 'https://www.linkedin.com/company/zzt18-sistemas', 'Zzt18 Sistemas', 'IT Services and IT Consulting',
            '11-50', 'Curitiba, BR', 'https://zzt18.example')
    on conflict (company_slug) do nothing;
    insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug, location, experience, education, skills)
    values (p_pid, 'Chief Technology Officer', 'Zzt18 Sistemas', 'zzt18-sistemas', 'Curitiba, Paraná, Brasil',
            '[{"cargo":"Chief Technology Officer","empresa":"Zzt18 Sistemas","empresa_slug":"zzt18-sistemas","inicio":"2020","fim":"Present"},
              {"cargo":"Arquiteto de Software","empresa":"Zzt18 Antiga","empresa_slug":"zzt18-antiga","inicio":"2015","fim":"2020"}]',
            '[{"instituicao":"UFPR","grau":"Bacharelado","area":"Ciência da Computação","periodo":"2008 - 2012"}]',
            '["Java","COBOL","Arquitetura de Software"]')
    on conflict (public_identifier) do nothing;
    insert into public.ob_cx_round_items (round_id, public_identifier, status, motivo, motivo_detalhe)
    values (p_round, p_pid, p_status, p_motivo, p_detalhe) returning id into v;
    return v;
  end $f$;

  create function pg_temp._t18_md5(p_round uuid) returns text
  language sql as $f$
    select md5(coalesce((select string_agg(row(it.*)::text, ',' order by it.id)
                           from public.ob_cx_round_items it where it.round_id = p_round), '')
               || coalesce((select string_agg(row(m.*)::text, ',' order by m.item_id)
                              from public.ob_cx_review_marks m where m.round_id = p_round), '')
               || (select phase || spent_usd::text from public.ob_cx_rounds where id = p_round)
               || (select count(*)::text from public.ob_cx_events where round_id = p_round)
               || (select count(*)::text from public.ob_cx_ai_calls where round_id = p_round));
  $f$;

  -- resultado de uma chamada paga
  create function pg_temp._t18_res(p_item uuid, p_res text, p_nota int default null, p_just text default null,
                                   p_motivo text default null) returns jsonb
  language sql as $f$
    select jsonb_strip_nulls(jsonb_build_object('item_id', p_item, 'resultado', p_res, 'nota', p_nota,
             'justificativa', p_just, 'motivo', p_motivo,
             'model', case when p_res <> 'liberado' then 'anthropic/claude-haiku-5.5' end,
             'tokens_in', 900, 'tokens_out', 80,
             'cost_usd', case when p_res <> 'liberado' then 0.00012345 end, 'custo_estimado', false));
  $f$;

  -- a linha da planilha como ela sai (valores do export), para montar a volta
  create function pg_temp._t18_linha(p_round uuid, p_item uuid, p_n int) returns jsonb
  language sql as $f$
    select jsonb_build_object('linha', p_n::text, 'id', v.valores->>'id', 'campos', (v.valores - 'id' - 'motivo'))
      from public.ob_cx_review_row_values(p_round) v where v.item_id = p_item;
  $f$;

  -- ============================ fixture ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 018', 'br', true);
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  v_rl := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'triada' where id = v_r1;
  update public.ob_cx_rounds set phase = 'pontuada' where id in (v_r2, v_r3);
  update public.ob_cx_rounds set phase = 'listada' where id = v_rl;

  for v_n in 1..7 loop
    perform pg_temp._t18_item(v_r1, v_acc, 'zzt18-p' || v_n);
  end loop;
  select array_agg(id order by id) into v_it from public.ob_cx_round_items where round_id = v_r1 and status = 'listado';
  insert into public.block_company (company_name, motivo, market, blocked, origem, atualizado_por)
  values ('Zzt18 Bloqueada', 'cliente', 'br', true, 'manual', 'suite-018') returning id into v_bc;
  v_s1 := pg_temp._t18_item(v_r1, v_acc, 'zzt18-sup', 'suprimido', 'empresa_bloqueada',
            jsonb_build_object('fonte', 'perfil', 'nivel', 'nome', 'block_company_id', v_bc));
  v_d1 := pg_temp._t18_item(v_r1, v_acc, 'zzt18-semdado', 'sem_dado', 'sem_empresa', null);
  update public.ob_cx_round_items
     set em_campanha = '[{"campaign_id":"00000000-0000-0000-0000-000000000000","campanha":"Zzt18 Camp","status_campanha":"active","status_matricula":"active"}]'
   where id = v_it[1];
  update public.ob_cx_round_items set ja_respondeu = true where id = v_it[2];

  v_a := pg_temp._t18_item(v_r2, v_acc, 'zzt18-r2a');
  v_b := pg_temp._t18_item(v_r2, v_acc, 'zzt18-r2b');
  update public.ob_cx_round_items set status = 'pontuado', score = 80, justificativa = 'R2 a.' where id = v_a;
  update public.ob_cx_round_items set status = 'pontuado', score = 75, justificativa = 'R2 b.' where id = v_b;
  perform pg_temp._t18_item(v_r3, v_acc, 'zzt18-r3a');
  update public.ob_cx_round_items set status = 'pontuado', score = 80, justificativa = 'R3 a.' where round_id = v_r3;
  v_c3 := pg_temp._t18_item(v_r3, v_acc, 'zzt18-r3c', 'cortado', 'nota_abaixo_do_corte', '{"nota":50,"corte":70}');
  update public.ob_cx_round_items set score = 50, justificativa = 'R3 c.' where id = v_c3;

  -- ============================ 01 recusas ============================
  v_caso := '01 recusas nomeadas (claim, apply, finish, rows, apply_review)';
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_claim(%L, 10, %L, null)', v_r1, 'x')), 'dry_run_nulo');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_claim(%L, 10, %L, true)', v_r1, ' ')), 'autor_obrigatorio');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_claim(%L, 0, %L, true)', v_r1, 'x')), 'limite_invalido');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_claim(%L, 101, %L, true)', v_r1, 'x')), 'limite_invalido');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_claim(%L, 10, %L, true)', gen_random_uuid(), 'x')), 'rodada_inexistente');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_claim(%L, 10, %L, true)', v_rl, 'x')), 'fase_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, null, %L, %L, true)', v_r1, '[]', 'x')), 'claim_obrigatorio');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r1, gen_random_uuid(),
      jsonb_build_array(jsonb_build_object('item_id', v_it[1], 'resultado', 'talvez')), 'x')), 'resultados_invalidos');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r1, gen_random_uuid(),
      jsonb_build_array(pg_temp._t18_res(v_it[1], 'ok', 101, 'x.')), 'x')), 'resultados_invalidos');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r1, gen_random_uuid(),
      jsonb_build_array(pg_temp._t18_res(v_it[1], 'ok', 80, E'duas\nlinhas')), 'x')), 'resultados_invalidos');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r1, gen_random_uuid(),
      jsonb_build_array(pg_temp._t18_res(v_it[1], 'reprovado')), 'x')), 'resultados_invalidos');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r1, gen_random_uuid(),
      jsonb_build_array(pg_temp._t18_res(v_it[1], 'ok', 80, 'x.') - 'cost_usd'), 'x')), 'custo_invalido');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r1, gen_random_uuid(),
      jsonb_build_array(pg_temp._t18_res(v_a, 'ok', 80, 'x.')), 'x')), 'item_desconhecido');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_apply(%L, %L, %L, %L, true)', v_r2, gen_random_uuid(), '[]', 'x')), 'fase_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_finish(%L, %L, true)', v_rl, 'x')), 'fase_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_review_rows(%L, %L, %L)', v_r1, 'revisao1', 'revisao')), 'fase_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_review_rows(%L, %L, %L)', v_r2, 'revisao2', 'revisao')), 'fase_nao_suportada');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_review_rows(%L, %L, %L)', v_r2, 'revisao1', 'tudo')), 'lista_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, ''{}'', %L, true)', v_r2, 'revisao2', '[]', 'x')), 'fase_nao_suportada');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, ''{}'', %L, null)', v_r2, 'revisao1', '[]', 'x')), 'dry_run_nulo');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, ''{}'', %L, true)', v_r2, 'revisao1', '{}', 'x')), 'planilha_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, ''{}'', %L, true)', v_r1, 'revisao1', '[]', 'x')), 'fase_invalida');
  v_ok := v_ok + 1;

  -- ============================ 02 claim em dry_run ============================
  v_caso := '02 claim em dry_run: so conta (7 a pontuar), nao reserva nada';
  v_md5a := pg_temp._t18_md5(v_r1);
  v_j := public.ob_cx_score_claim(v_r1, 10, 'suite-018', true);
  v_md5b := pg_temp._t18_md5(v_r1);
  if v_md5a <> v_md5b or (v_j->>'a_pontuar')::int <> 7 or v_j->>'claim_id' is not null
     or jsonb_array_length(v_j->'itens') <> 0 or (v_j->>'em_voo')::int <> 0 then
    raise exception 'FALHOU %: md5 % -> %, retorno %', v_caso, v_md5a, v_md5b, v_j - 'oferta';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 claim gravando + offer_snapshot ============================
  v_caso := '03 claim reserva o lote, o 2o lote nao repete item, e a oferta e o SNAPSHOT da rodada (nao o catalogo)';
  select offer_snapshot into v_snap from public.ob_cx_rounds where id = v_r1;
  -- edita o catalogo depois da rodada criada: a rodada nao pode mudar (RF-14)
  -- 21/10/2026 (039c): o upsert do FORMATO 2
  perform public.ob_offers_luby_upsert('modernizacao-de-legado', 'Oferta EDITADA pela suite 018', 'resolve outra coisa',
                                       array['seguros'], '{"BR": 1}'::jsonb, array['outro publico'], null,
                                       '[{"texto": "outro sinal", "onde": "perfil", "peso": "forte"}]'::jsonb,
                                       array['outra contra'], array['BR'], 'suite-018', false);
  v_j := public.ob_cx_score_claim(v_r1, 3, 'suite-018', false);
  v_j2 := public.ob_cx_score_claim(v_r1, 10, 'suite-018', false);
  if jsonb_array_length(v_j->'itens') <> 3 or jsonb_array_length(v_j2->'itens') <> 4
     or (select count(*) from (select e->>'item_id' from jsonb_array_elements(v_j->'itens' || v_j2->'itens') e
                               group by 1 having count(*) > 1) d) > 0
     or v_j->'oferta' <> v_snap or v_j->'oferta'->>'name' = 'Oferta EDITADA pela suite 018'
     or (v_j2->>'em_voo')::int <> 3 or (v_j2->>'disponiveis')::int <> 4 then
    raise exception 'FALHOU %: lote1=% lote2=% em_voo=% oferta=%', v_caso, jsonb_array_length(v_j->'itens'),
      jsonb_array_length(v_j2->'itens'), v_j2->>'em_voo', v_j->'oferta'->>'name';
  end if;
  -- devolve as duas reservas (como faria um lote que caiu) para o resto da suite usar uma so
  update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where round_id = v_r1;
  v_ok := v_ok + 1;

  -- ============================ 04 o que o modelo ve ============================
  v_caso := '04 ob_cx_pessoa: so o enriquecimento - sem nome, sem slug, porte com "funcionarios"';
  v_j := public.ob_cx_pessoa(v_acc, 'zzt18-p1');
  if exists (select 1 from jsonb_object_keys(v_j) k
              where k not in ('headline','cargo','empresa_atual','localidade','experiencia','formacao','competencias','empresa'))
     or v_j::text ~* '(first_name|last_name|"Pessoa"|empresa_slug|ZZT18-P1|e-?mail)'
     or v_j->'empresa'->>'porte' <> '11-50 funcionários'
     or jsonb_array_length(v_j->'experiencia') <> 2 or v_j->>'cargo' <> 'Chief Technology Officer' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 apply: dry_run read-only ============================
  v_caso := '05 apply em dry_run nao escreve (itens, custo, trilha) e devolve os mesmos contadores';
  v_j := public.ob_cx_score_claim(v_r1, 10, 'suite-018', false);
  v_claim := (v_j->>'claim_id')::uuid;
  if jsonb_array_length(v_j->'itens') <> 7
     or array(select (e->>'item_id')::uuid from jsonb_array_elements(v_j->'itens') e) <> v_it then
    raise exception 'FALHOU %: a claim nao devolveu os 7 na ordem do id', v_caso;
  end if;
  v_rows := jsonb_build_array(
    pg_temp._t18_res(v_it[1], 'ok', 85, 'Chief Technology Officer na Zzt18 Sistemas.'),
    pg_temp._t18_res(v_it[2], 'ok', 70, 'Borda do corte.'),
    pg_temp._t18_res(v_it[3], 'ok', 69, 'Abaixo da borda.'),
    pg_temp._t18_res(v_it[4], 'ok', 90, 'Nota alta.'),
    pg_temp._t18_res(v_it[5], 'reprovado', null, null, 'termo_sem_lastro'),
    pg_temp._t18_res(v_it[6], 'liberado'),
    pg_temp._t18_res(v_it[7], 'ok', 80, 'Vai ser removida na revisao.'));
  v_md5a := pg_temp._t18_md5(v_r1);
  v_j2 := public.ob_cx_score_apply(v_r1, v_claim, v_rows, 'suite-018', true);
  v_md5b := pg_temp._t18_md5(v_r1);
  if v_md5a <> v_md5b or (v_j2->>'pontuados')::int <> 5 or (v_j2->>'reprovados')::int <> 1
     or (v_j2->>'liberados')::int <> 1 or (v_j2->>'chamadas_pagas')::int <> 6 or (v_j2->>'custo_usd')::numeric <> 0.0012 then
    raise exception 'FALHOU %: md5 % -> %, retorno %', v_caso, v_md5a, v_md5b, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 06 claim perdido ============================
  v_caso := '06 resultado de um lote cuja reserva nao vale (claim_perdido): nao aplica, mas a chamada paga fica registrada';
  select spent_usd into v_spent0 from public.ob_cx_rounds where id = v_r1;
  v_j2 := public.ob_cx_score_apply(v_r1, gen_random_uuid(), jsonb_build_array(pg_temp._t18_res(v_it[1], 'ok', 10, 'Nao pode valer.')),
                                   'suite-018', false);
  select spent_usd into v_spent1 from public.ob_cx_rounds where id = v_r1;
  if (v_j2->>'claim_perdido')::int <> 1 or (v_j2->>'pontuados')::int <> 0 or v_spent1 - v_spent0 <> 0.0002
     or (select status from public.ob_cx_round_items where id = v_it[1]) <> 'listado'
     or (select count(*) from public.ob_cx_ai_calls where item_id = v_it[1] and resultado = 'ok') <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 apply gravando ============================
  v_caso := '07 apply grava: ok -> pontuado; reprovado e liberado voltam a fila; custo para cima em spent_usd; evento do lote';
  select spent_usd into v_spent0 from public.ob_cx_rounds where id = v_r1;
  select count(*) into v_ev0 from public.ob_cx_events where round_id = v_r1 and event_type = 'pontuacao_lote';
  v_j2 := public.ob_cx_score_apply(v_r1, v_claim, v_rows, 'suite-018', false);
  select spent_usd into v_spent1 from public.ob_cx_rounds where id = v_r1;
  select count(*) into v_ev1 from public.ob_cx_events where round_id = v_r1 and event_type = 'pontuacao_lote';
  -- o liberado (erro passageiro sem custo) RECUA a reserva 5 min: segue em voo, com ai_liberacoes = 1 (023)
  if (v_j2->>'pontuados')::int <> 5 or (v_j2->>'restantes')::int <> 2 or (v_j2->>'em_voo')::int <> 1
     or v_spent1 - v_spent0 <> 0.0012 or v_ev1 <> v_ev0 + 1
     or (select status || score from public.ob_cx_round_items where id = v_it[2]) <> 'pontuado70'
     or (select status || coalesce(ai_claim_id::text, '-') from public.ob_cx_round_items where id = v_it[5]) <> 'listado-'
     or (select status || (ai_claim_id is not null)::text || ai_liberacoes from public.ob_cx_round_items where id = v_it[6]) <> 'listadotrue1'
     or (select count(*) from public.ob_cx_ai_calls where item_id = v_it[6]) <> 0
     or (select resultado || ':' || motivo || ':' || cost_usd || ':' || cost_usd_exato
           from public.ob_cx_ai_calls where item_id = v_it[5]) <> 'reprovado:termo_sem_lastro:0.000200:0.00012345'
     or (select data->'motivos'->>'termo_sem_lastro' from public.ob_cx_events
          where round_id = v_r1 and event_type = 'pontuacao_lote' order by id desc limit 1) <> '1' then
    raise exception 'FALHOU %: % spent+%', v_caso, v_j2, v_spent1 - v_spent0;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 tres tentativas pagas ============================
  v_caso := '08 a 3a tentativa paga sem nota tira a pessoa: sem_dado/nota_sem_lastro (erro passageiro nao conta)';
  -- os 5 minutos do recuo do it6 passam
  update public.ob_cx_round_items set ai_claimed_at = now() - interval '6 minutes' where id = v_it[6];
  -- tentativa 2 do item 5; o item 6 (que tinha sido liberado, sem custo) agora pontua
  v_j := public.ob_cx_score_claim(v_r1, 10, 'suite-018', false);
  if jsonb_array_length(v_j->'itens') <> 2 or (v_j->'itens'->0->>'tentativas')::int + (v_j->'itens'->1->>'tentativas')::int <> 1 then
    raise exception 'FALHOU %: a claim devia trazer os 2 restantes, com 1 tentativa paga no total: %', v_caso, v_j->'itens';
  end if;
  v_j2 := public.ob_cx_score_apply(v_r1, (v_j->>'claim_id')::uuid, jsonb_build_array(
            pg_temp._t18_res(v_it[5], 'reprovado', null, null, 'evidencia_sem_lastro'),
            pg_temp._t18_res(v_it[6], 'ok', 75, 'Nota media.')), 'suite-018', false);
  if (select status from public.ob_cx_round_items where id = v_it[5]) <> 'listado' then
    raise exception 'FALHOU %: saiu na 2a tentativa', v_caso;
  end if;
  v_j := public.ob_cx_score_claim(v_r1, 10, 'suite-018', false);
  v_j2 := public.ob_cx_score_apply(v_r1, (v_j->>'claim_id')::uuid, jsonb_build_array(
            pg_temp._t18_res(v_it[5], 'sem_saida_util', null, null, 'json_invalido')), 'suite-018', false);
  if (v_j2->>'esgotados')::int <> 1 or (v_j2->>'restantes')::int <> 0
     or (select status || '/' || motivo || '/' || (motivo_detalhe->>'tentativas') || '/' || (motivo_detalhe->>'ultimo')
           from public.ob_cx_round_items where id = v_it[5]) <> 'sem_dado/nota_sem_lastro/3/json_invalido'
     or (select score from public.ob_cx_round_items where id = v_it[5]) is not null then
    raise exception 'FALHOU %: %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 o corte por nota ============================
  v_caso := '09 finish: dry_run conta o corte sem gravar; gravando, 70 (a borda) PASSA e 69 sai com nota e corte; fase pontuada; idempotente';
  v_md5a := pg_temp._t18_md5(v_r1);
  v_j := public.ob_cx_score_finish(v_r1, 'suite-018', true);
  v_md5b := pg_temp._t18_md5(v_r1);
  if v_md5a <> v_md5b or (v_j->>'passaram')::int <> 5 or (v_j->>'cortados_por_nota')::int <> 1 or v_j->>'fase' <> 'triada' then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_score_finish(v_r1, 'suite-018', false);
  if (v_j->>'passaram')::int <> 5 or (v_j->>'cortados_por_nota')::int <> 1 or (v_j->>'nota_sem_lastro')::int <> 1
     or v_j->>'fase' <> 'pontuada' or (v_j->>'corte')::int <> 70
     or (select phase from public.ob_cx_rounds where id = v_r1) <> 'pontuada'
     or (select status from public.ob_cx_round_items where id = v_it[2]) <> 'pontuado'
     or (select status || '/' || motivo || '/' || (motivo_detalhe->>'nota') || '/' || (motivo_detalhe->>'corte')
           from public.ob_cx_round_items where id = v_it[3]) <> 'cortado/nota_abaixo_do_corte/69/70'
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type = 'pontuacao_concluida') <> 1
     or (v_j->'fora_por_motivo'->>'nota_abaixo_do_corte')::int <> 1 or (v_j->'fora_por_motivo'->>'empresa_bloqueada')::int <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_md5a := pg_temp._t18_md5(v_r1);
  v_j2 := public.ob_cx_score_finish(v_r1, 'suite-018', false);
  if v_md5a <> pg_temp._t18_md5(v_r1) or (v_j2 - 'dry_run') <> (v_j - 'dry_run') then
    raise exception 'FALHOU % (2a vez mudou algo): % x %', v_caso, v_j, v_j2;
  end if;
  -- a pontuacao fechada: claim nao reserva mais nada
  v_j := public.ob_cx_score_claim(v_r1, 10, 'suite-018', false);
  if v_j->>'claim_id' is not null or (v_j->>'a_pontuar')::int <> 0 then
    raise exception 'FALHOU % (claim depois de fechar): %', v_caso, v_j - 'oferta';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 as linhas da planilha ============================
  v_caso := '10 review_rows: revisao = so quem passou, por nota, sem motivo; marcas legiveis; fora = nominal com motivo legivel';
  -- os itens estao na ordem do uuid (aleatorio): a pessoa de cada um sai do proprio item
  select public_identifier into v_pid4 from public.ob_cx_round_items where id = v_it[4];
  v_j := public.ob_cx_review_rows(v_r1, 'revisao1', 'revisao');
  select string_agg(e->>'nota', ',' order by o) into v_got from jsonb_array_elements(v_j->'linhas') with ordinality x(e, o);
  if v_got <> '90,85,80,75,70' or (v_j->>'total')::int <> 5
     or exists (select 1 from jsonb_array_elements(v_j->'linhas') e where e ? 'motivo')
     or (select e->>'em_campanha' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_it[1]::text) <> 'Zzt18 Camp (em andamento)'
     or (select e->>'ja_respondeu' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_it[2]::text) <> 'sim'
     or (select e->>'ja_respondeu' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_it[4]::text) is not null
     or (select (e->>'porte') || '|' || (e->>'idioma') || '|' || (e->>'oferta') || '|' || (e->>'perfil') || '|' || (e->>'nome')
           from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_it[4]::text)
        <> '11-50 funcionários|pt-BR|' || (v_snap->>'name') || '|https://www.linkedin.com/in/' || v_pid4 || '|Pessoa ' || upper(v_pid4) then
    raise exception 'FALHOU % (revisao): notas=% %', v_caso, v_got, v_j->'linhas'->0;
  end if;
  v_j := public.ob_cx_review_rows(v_r1, 'revisao1', 'fora');
  if (v_j->>'total')::int <> 4
     or (select e->>'motivo' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_it[3]::text) <> 'Nota 69, abaixo do corte de 70'
     or (select e->>'motivo' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_s1::text)
        <> 'Empresa na lista de bloqueio (nome parecido - pode ser homônimo) - motivo: cliente'
     or (select e->>'motivo' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_it[5]::text)
        <> 'A IA não conseguiu justificar uma nota só com o que o perfil mostra'
     or (select e->>'motivo' from jsonb_array_elements(v_j->'linhas') e where e->>'id' = v_d1::text) <> 'Perfil sem empresa atual' then
    raise exception 'FALHOU % (fora): %', v_caso, v_j->'linhas';
  end if;
  if v_j->'por_motivo' <> '{"sem_empresa": 1, "nota_sem_lastro": 1, "empresa_bloqueada": 1, "nota_abaixo_do_corte": 1}'::jsonb
     or (v_j->'faixas'->>'0_49')::int <> 0 or (v_j->'faixas'->>'50_79')::int <> 3 or (v_j->'faixas'->>'80_100')::int <> 3
     or (v_j->>'corte')::int <> 70 then
    raise exception 'FALHOU % (contagem por motivo e faixas - review m5): % %', v_caso, v_j->'por_motivo', v_j->'faixas';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 apply_review dry_run ============================
  -- A volta: it4 igual; it1 nota editada; it6 justificativa editada; it2 com o CARGO mexido (coluna de leitura);
  -- it7 sumiu (removida); it3 (cortado por nota) trazido de volta; o suprimido e a linha do it4 repetida sao
  -- rejeitados. (#id desconhecido ou sem #id BLOQUEIA a remocao - caso 21.)
  v_caso := '11 apply_review em dry_run: zero escrita (itens, marcas, fase, trilha) e os contadores certos';
  v_rows := jsonb_build_array(
    pg_temp._t18_linha(v_r1, v_it[4], 2),
    jsonb_set(pg_temp._t18_linha(v_r1, v_it[1], 3), '{campos,nota}', '"60"'),
    jsonb_set(pg_temp._t18_linha(v_r1, v_it[6], 4), '{campos,justificativa}', '" Reescrita pela dona. "'),
    jsonb_set(pg_temp._t18_linha(v_r1, v_it[2], 5), '{campos,cargo}', '"CEO"'),
    pg_temp._t18_linha(v_r1, v_it[3], 6),
    pg_temp._t18_linha(v_r1, v_s1, 7),
    pg_temp._t18_linha(v_r1, v_it[4], 10));
  v_md5a := pg_temp._t18_md5(v_r1);
  v_j := public.ob_cx_apply_review(v_r1, 'revisao1', v_rows, '{}'::jsonb, 'suite-018', true);
  v_md5b := pg_temp._t18_md5(v_r1);
  if v_md5a <> v_md5b
     or (v_j->>'aprovadas')::int <> 5 or (v_j->>'iguais')::int <> 1 or (v_j->>'editadas')::int <> 3
     or (v_j->>'reincluidas')::int <> 1 or (v_j->>'removidas')::int <> 1 or (v_j->>'rejeitadas_total')::int <> 2
     or (v_j->>'pendentes')::int <> 0 or v_j->>'fase_rodada' <> 'pontuada' or v_j->>'fase_depois' <> 'revisao1'
     or (v_j->>'aprovadas_sem_ajuste_pct')::numeric <> 20.0
     or v_j->'nao_aplicadas' <> '{"cargo": 1}'::jsonb or v_j->'editadas_por_coluna' <> '{"nota": 1, "justificativa": 1}'::jsonb
     or (select string_agg(e->>'linha' || ':' || (e->>'motivo'), ',' order by (e->>'linha')::int) from jsonb_array_elements(v_j->'rejeitadas') e)
        <> '7:fora_da_rodada,10:linha_repetida' then
    raise exception 'FALHOU %: md5 % -> %, %', v_caso, v_md5a, v_md5b, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 12 apply_review gravando ============================
  v_caso := '12 apply_review grava: aprovado/removido, o carimbo por item, so Nota e Justificativa valem, fase revisao1, evento';
  v_j2 := public.ob_cx_apply_review(v_r1, 'revisao1', v_rows, '{}'::jsonb, 'suite-018', false);
  if (v_j2 - 'dry_run' - 'alteracoes' - 'nada_mudou' - 'fase_rodada') <> (v_j - 'dry_run' - 'alteracoes' - 'nada_mudou' - 'fase_rodada')
     or v_j2->>'fase_rodada' <> 'revisao1' or (select phase from public.ob_cx_rounds where id = v_r1) <> 'revisao1'
     or (select string_agg(m.carimbo || '[' || array_to_string(m.campos, '+') || '/' || array_to_string(m.aplicados, '+') || ']', ','
                           order by array_position(v_it, m.item_id))
           from public.ob_cx_review_marks m where m.round_id = v_r1)
        <> 'editada[nota/nota],editada[cargo/],reincluida[/],igual[/],editada[justificativa/justificativa],removida[/]'
     or (select status || score from public.ob_cx_round_items where id = v_it[1]) <> 'aprovado60'
     or (select (antes->>'nota') || '>' || (depois->>'nota') from public.ob_cx_review_marks where item_id = v_it[1]) <> '85>60'
     or (select justificativa from public.ob_cx_round_items where id = v_it[6]) <> 'Reescrita pela dona.'
     or (select status from public.ob_cx_round_items where id = v_it[2]) <> 'aprovado'
     or (select p.title from public.ob_cx_profiles p join public.ob_cx_round_items it on it.public_identifier = p.public_identifier
          where it.id = v_it[2]) <> 'Chief Technology Officer'
     or (select status || coalesce(motivo, '-') || score from public.ob_cx_round_items where id = v_it[3]) <> 'aprovado-69'
     or (select status || '/' || motivo from public.ob_cx_round_items where id = v_it[7]) <> 'removido/removido_na_revisao1'
     or (select status from public.ob_cx_round_items where id = v_s1) <> 'suprimido'
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type = 'revisao1_aplicada') <> 1
     or exists (select 1 from public.ob_cx_events where round_id = v_r1 and event_type = 'revisao1_aplicada' and data ? 'rejeitadas') then
    raise exception 'FALHOU %: %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 idempotencia ============================
  v_caso := '13 reimportar a MESMA planilha nao muda nada (itens, marcas, fase, trilha) e diz nada_mudou';
  v_md5a := pg_temp._t18_md5(v_r1);
  v_j2 := public.ob_cx_apply_review(v_r1, 'revisao1', v_rows, '{}'::jsonb, 'suite-018', false);
  v_md5b := pg_temp._t18_md5(v_r1);
  if v_md5a <> v_md5b or (v_j2->>'alteracoes')::int <> 0 or not (v_j2->>'nada_mudou')::boolean
     or (v_j2->>'editadas')::int <> 3 or (v_j2->>'removidas')::int <> 0 or (v_j2->>'reincluidas')::int <> 1
     or (v_j2->>'aprovadas_sem_ajuste_pct')::numeric <> 20.0
     or (select carimbo from public.ob_cx_review_marks where item_id = v_it[3]) <> 'reincluida' then
    raise exception 'FALHOU %: md5 % -> %, %', v_caso, v_md5a, v_md5b, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 removida nao reabre ============================
  v_caso := '14 a linha da pessoa removida volta na planilha: rejeitada (ja_removida), ela continua removida';
  v_j2 := public.ob_cx_apply_review(v_r1, 'revisao1',
            v_rows || jsonb_build_array(jsonb_build_object('linha', '12', 'id', v_it[7]::text, 'campos', '{"nota":"80"}'::jsonb)),
            '{}'::jsonb, 'suite-018', false);
  if (select status from public.ob_cx_round_items where id = v_it[7]) <> 'removido'
     or not exists (select 1 from jsonb_array_elements(v_j2->'rejeitadas') e where e->>'linha' = '12' and e->>'motivo' = 'ja_removida')
     or (v_j2->>'alteracoes')::int <> 0 then
    raise exception 'FALHOU %: %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 linha com valor invalido = pendente ============================
  v_caso := '15 nota invalida numa linha: a pessoa NAO e removida, fica pendente, a fase nao anda; corrigida, anda';
  v_rows := jsonb_build_array(
    jsonb_set(pg_temp._t18_linha(v_r2, v_a, 2), '{campos,nota}', '"oitenta"'),
    pg_temp._t18_linha(v_r2, v_b, 3));
  v_j := public.ob_cx_apply_review(v_r2, 'revisao1', v_rows, '{}'::jsonb, 'suite-018', false);
  if (v_j->>'pendentes')::int <> 1 or (v_j->>'removidas')::int <> 0 or v_j->>'fase_rodada' <> 'pontuada'
     or (select phase from public.ob_cx_rounds where id = v_r2) <> 'pontuada'
     or (select status from public.ob_cx_round_items where id = v_a) <> 'pontuado'
     or (select status from public.ob_cx_round_items where id = v_b) <> 'aprovado'
     or (v_j->'rejeitadas'->0->>'motivo') <> 'nota_invalida' then
    raise exception 'FALHOU % (1a volta): %', v_caso, v_j;
  end if;
  v_rows := jsonb_build_array(jsonb_set(pg_temp._t18_linha(v_r2, v_a, 2), '{campos,nota}', '"81"'), pg_temp._t18_linha(v_r2, v_b, 3));
  v_j := public.ob_cx_apply_review(v_r2, 'revisao1', v_rows, '{}'::jsonb, 'suite-018', false);
  if (v_j->>'pendentes')::int <> 0 or (select phase from public.ob_cx_rounds where id = v_r2) <> 'revisao1'
     or (select status || score from public.ob_cx_round_items where id = v_a) <> 'aprovado81' then
    raise exception 'FALHOU % (corrigida): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 16 planilha sem ninguem ============================
  v_caso := '16 planilha vazia ou de outra rodada: recusada inteira (planilha_sem_ninguem), nada removido';
  v_md5a := pg_temp._t18_md5(v_r3);
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, ''{}'', %L, false)',
            v_r3, 'revisao1', '[]', 'x')), 'planilha_sem_ninguem');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, ''{}'', %L, false)',
            v_r3, 'revisao1', jsonb_build_array(pg_temp._t18_linha(v_r2, v_a, 2)), 'x')), 'planilha_sem_ninguem');
  if v_md5a <> pg_temp._t18_md5(v_r3)
     or (select string_agg(status, ',' order by public_identifier) from public.ob_cx_round_items where round_id = v_r3) <> 'pontuado,cortado' then
    raise exception 'FALHOU %: a rodada mudou', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 19 volta so com reincluidos ============================
  v_caso := '19 uma volta so com quem foi CORTADO, numa rodada com gente na revisao, e a lista errada: recusada pelo conteudo (planilha_errada), ninguem removido (review M5)';
  v_md5a := pg_temp._t18_md5(v_r3);
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, %L, %L, false)',
            v_r3, 'revisao1', jsonb_build_array(pg_temp._t18_linha(v_r3, v_c3, 2)), '{}', 'x')), 'planilha_errada');
  if v_md5a <> pg_temp._t18_md5(v_r3) then
    raise exception 'FALHOU %: a rodada mudou', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 20 saida cortada nao conta tentativa ============================
  v_caso := '20 resposta paga com motivo saida_cortada (configuracao): registrada e paga, mas NAO conta tentativa - 3 seguidas nao tiram a pessoa';
  v_r4 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'triada' where id = v_r4;
  v_i4 := pg_temp._t18_item(v_r4, v_acc, 'zzt18-r4a');
  for v_n in 1..3 loop
    v_j := public.ob_cx_score_claim(v_r4, 10, 'suite-018', false);
    perform public.ob_cx_score_apply(v_r4, (v_j->>'claim_id')::uuid,
              jsonb_build_array(pg_temp._t18_res(v_i4, 'sem_saida_util', null, null, 'saida_cortada')), 'suite-018', false);
  end loop;
  v_j := public.ob_cx_score_claim(v_r4, 10, 'suite-018', false);
  if (select status from public.ob_cx_round_items where id = v_i4) <> 'listado'
     or (select count(*) from public.ob_cx_ai_calls where item_id = v_i4 and motivo = 'saida_cortada') <> 3
     or (select spent_usd from public.ob_cx_rounds where id = v_r4) <> 0.0006
     or (v_j->'itens'->0->>'tentativas')::int <> 0 then
    raise exception 'FALHOU %: status=% tentativas=%', v_caso,
      (select status from public.ob_cx_round_items where id = v_i4), v_j->'itens'->0->>'tentativas';
  end if;
  -- e uma reprovacao de verdade continua contando
  perform public.ob_cx_score_apply(v_r4, (v_j->>'claim_id')::uuid,
            jsonb_build_array(pg_temp._t18_res(v_i4, 'reprovado', null, null, 'termo_sem_lastro')), 'suite-018', false);
  v_j := public.ob_cx_score_claim(v_r4, 10, 'suite-018', false);
  if (v_j->'itens'->0->>'tentativas')::int <> 1 then
    raise exception 'FALHOU % (reprovacao deixou de contar): %', v_caso, v_j->'itens'->0->>'tentativas';
  end if;
  v_ok := v_ok + 1;


  -- ============================ 21 #id desconhecido bloqueia a remocao ============================
  v_caso := '21 linha com #id desconhecido ou sem #id: NINGUEM e removido - o ausente fica pendente, a fase nao anda (review M5)';
  v_r5 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'pontuada' where id = v_r5;
  v_x := array[pg_temp._t18_item(v_r5, v_acc, 'zzt18-r5a'), pg_temp._t18_item(v_r5, v_acc, 'zzt18-r5b'), pg_temp._t18_item(v_r5, v_acc, 'zzt18-r5c')];
  update public.ob_cx_round_items set status = 'pontuado', score = 80, justificativa = 'R5.' where round_id = v_r5;
  v_j := public.ob_cx_apply_review(v_r5, 'revisao1', jsonb_build_array(
           pg_temp._t18_linha(v_r5, v_x[1], 2), pg_temp._t18_linha(v_r5, v_x[2], 3),
           jsonb_build_object('linha', '4', 'id', left(v_x[3]::text, 35) || case when right(v_x[3]::text, 1) = '0' then '1' else '0' end, 'campos', '{}'::jsonb)), '{}'::jsonb, 'suite-018', false);
  if (v_j->>'removidas')::int <> 0 or (v_j->>'ausentes_com_rejeitadas')::int <> 1 or (v_j->>'pendentes')::int <> 1
     or v_j->>'fase_rodada' <> 'pontuada' or (select status from public.ob_cx_round_items where id = v_x[3]) <> 'pontuado'
     or (v_j->'rejeitadas'->0->>'id') <> left(v_x[3]::text, 8) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 22 remocao em massa ============================
  v_caso := '22 tirar mais da metade da revisao (3+): o dry_run pergunta, gravar sem confirmar e recusado, confirmando grava';
  v_r6 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'pontuada' where id = v_r6;
  v_x := array[pg_temp._t18_item(v_r6, v_acc, 'zzt18-r6a'), pg_temp._t18_item(v_r6, v_acc, 'zzt18-r6b'),
               pg_temp._t18_item(v_r6, v_acc, 'zzt18-r6c'), pg_temp._t18_item(v_r6, v_acc, 'zzt18-r6d')];
  update public.ob_cx_round_items set status = 'pontuado', score = 80, justificativa = 'R6.' where round_id = v_r6;
  v_rows := jsonb_build_array(pg_temp._t18_linha(v_r6, v_x[1], 2));
  v_j := public.ob_cx_apply_review(v_r6, 'revisao1', v_rows, '{}'::jsonb, 'suite-018', true);
  if v_j->>'exige_confirmacao' is distinct from 'remocao_em_massa' or (v_j->>'removidas')::int <> 3 then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_apply_review(%L, %L, %L, %L, %L, false)',
            v_r6, 'revisao1', v_rows, '{}', 'x')), 'remocao_em_massa');
  v_j := public.ob_cx_apply_review(v_r6, 'revisao1', v_rows, '{"confirmo_remocao_em_massa": true}'::jsonb, 'suite-018', false);
  if (v_j->>'removidas')::int <> 3 or v_j->>'exige_confirmacao' is not null
     or (select count(*) from public.ob_cx_round_items where round_id = v_r6 and status = 'removido') <> 3 then
    raise exception 'FALHOU % (confirmado): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 23 carimbo monotonico ============================
  v_caso := '23 o carimbo nao regride: a planilha re-exportada (cargo de volta ao original) mantem "editada" e a meta da rodada nao muda (review M3)';
  v_j := public.ob_cx_apply_review(v_r1, 'revisao1', jsonb_build_array(
           pg_temp._t18_linha(v_r1, v_it[1], 2), pg_temp._t18_linha(v_r1, v_it[2], 3), pg_temp._t18_linha(v_r1, v_it[3], 4),
           pg_temp._t18_linha(v_r1, v_it[4], 5), pg_temp._t18_linha(v_r1, v_it[6], 6)), '{}'::jsonb, 'suite-018', false);
  if (select carimbo || '[' || array_to_string(campos, '+') || ']' from public.ob_cx_review_marks where item_id = v_it[2]) <> 'editada[cargo]'
     or (v_j->>'aprovadas_sem_ajuste_pct')::numeric <> 20.0 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 24 o corte refeito ============================
  v_caso := '24 ob_cx_score_recut: o corte e sugestao - refaz cortado<->pontuado sem pagar de novo, so na fase pontuada (review M4)';
  v_r7 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'pontuada' where id = v_r7;
  v_x := array[pg_temp._t18_item(v_r7, v_acc, 'zzt18-r7a'), pg_temp._t18_item(v_r7, v_acc, 'zzt18-r7b'), pg_temp._t18_item(v_r7, v_acc, 'zzt18-r7c')];
  update public.ob_cx_round_items set status = 'pontuado', score = 80, justificativa = 'R7a.' where id = v_x[1];
  update public.ob_cx_round_items set status = 'cortado', motivo = 'nota_abaixo_do_corte', score = 60, justificativa = 'R7b.',
         motivo_detalhe = '{"nota":60,"corte":70}' where id = v_x[2];
  update public.ob_cx_round_items set status = 'cortado', motivo = 'nota_abaixo_do_corte', score = 40, justificativa = 'R7c.',
         motivo_detalhe = '{"nota":40,"corte":70}' where id = v_x[3];
  v_md5a := pg_temp._t18_md5(v_r7);
  v_j := public.ob_cx_score_recut(v_r7, 50, 'suite-018', true);
  if v_md5a <> pg_temp._t18_md5(v_r7) or (v_j->>'entram')::int <> 1 or (v_j->>'saem')::int <> 0 or (v_j->>'passam')::int <> 2 then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_score_recut(v_r7, 50, 'suite-018', false);
  v_j2 := public.ob_cx_score_recut(v_r7, 85, 'suite-018', false);
  if (select cut_score from public.ob_cx_rounds where id = v_r7) <> 85
     or (select string_agg(status || coalesce('/' || (motivo_detalhe->>'corte'), ''), ',' order by public_identifier)
           from public.ob_cx_round_items where round_id = v_r7) <> 'cortado/85,cortado/85,cortado/85'
     or (select count(*) from public.ob_cx_events where round_id = v_r7 and event_type = 'corte_refeito') <> 2 then
    raise exception 'FALHOU % (gravando): % %', v_caso, v_j, v_j2;
  end if;
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r7;
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_recut(%L, 50, %L, true)', v_r7, 'x')), 'fase_invalida');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_score_recut(%L, 101, %L, true)', v_r7, 'x')), 'corte_invalido');
  v_ok := v_ok + 1;

  -- ============================ 25 liberado recua e tem teto ============================
  v_caso := '25 erro passageiro sem custo (liberado): a reserva RECUA 5 min (a mesma chamada nao repete a pessoa) e na 5a vez ela sai como ia_indisponivel (review M2)';
  v_r8 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-018', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'triada' where id = v_r8;
  v_x := array[pg_temp._t18_item(v_r8, v_acc, 'zzt18-r8a')];
  v_j := public.ob_cx_score_claim(v_r8, 10, 'suite-018', false);
  perform public.ob_cx_score_apply(v_r8, (v_j->>'claim_id')::uuid, jsonb_build_array(pg_temp._t18_res(v_x[1], 'liberado')), 'suite-018', false);
  v_j := public.ob_cx_score_claim(v_r8, 10, 'suite-018', false);
  if jsonb_array_length(v_j->'itens') <> 0 or (v_j->>'em_voo')::int <> 1
     or (select ai_liberacoes from public.ob_cx_round_items where id = v_x[1]) <> 1 then
    raise exception 'FALHOU % (recuo): %', v_caso, v_j - 'oferta';
  end if;
  update public.ob_cx_round_items set ai_liberacoes = 4, ai_claimed_at = now() - interval '6 minutes' where id = v_x[1];
  v_j := public.ob_cx_score_claim(v_r8, 10, 'suite-018', false);
  v_j2 := public.ob_cx_score_apply(v_r8, (v_j->>'claim_id')::uuid, jsonb_build_array(pg_temp._t18_res(v_x[1], 'liberado')), 'suite-018', false);
  if (select status || '/' || motivo from public.ob_cx_round_items where id = v_x[1]) <> 'sem_dado/ia_indisponivel'
     or (v_j2->>'esgotados')::int <> 1 or (select count(*) from public.ob_cx_ai_calls where item_id = v_x[1]) <> 0 then
    raise exception 'FALHOU % (teto): %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 26 juiz indisponivel nao conta ============================
  v_caso := '26 juiz_indisponivel (o juiz nao respondeu) e pago e registrado, mas nao conta tentativa - como saida_cortada';
  update public.ob_cx_rounds set phase = 'triada' where id = v_r4;
  update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where id = v_i4;   -- a reserva deixada pelo caso 20
  for v_n in 1..3 loop
    v_j := public.ob_cx_score_claim(v_r4, 10, 'suite-018', false);
    perform public.ob_cx_score_apply(v_r4, (v_j->>'claim_id')::uuid,
              jsonb_build_array(pg_temp._t18_res(v_i4, 'sem_saida_util', null, null, 'juiz_indisponivel')), 'suite-018', false);
  end loop;
  v_j := public.ob_cx_score_claim(v_r4, 10, 'suite-018', false);
  if (select status from public.ob_cx_round_items where id = v_i4) <> 'listado' or (v_j->'itens'->0->>'tentativas')::int <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j->'itens'->0->>'tentativas';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 27 windows-1252 ============================
  v_caso := '27 arquivo em windows-1252: o que nao cabe no cp1252 volta como "?" e NAO conta como ajuste; a justificativa nao e regravada (review m4)';
  update public.ob_cx_network set first_name = 'Ana 🚀' where public_identifier = 'zzt18-r5a';
  v_j := public.ob_cx_apply_review(v_r5, 'revisao1', jsonb_build_array(
           jsonb_set(pg_temp._t18_linha(v_r5, (select id from public.ob_cx_round_items where round_id = v_r5 and public_identifier = 'zzt18-r5a'), 2),
                     '{campos,nome}', to_jsonb(public.ob_cx_cp1252_lossy('Ana 🚀 ZZT18-R5A'))),
           pg_temp._t18_linha(v_r5, (select id from public.ob_cx_round_items where round_id = v_r5 and public_identifier = 'zzt18-r5b'), 3),
           pg_temp._t18_linha(v_r5, (select id from public.ob_cx_round_items where round_id = v_r5 and public_identifier = 'zzt18-r5c'), 4)),
           '{"codificacao": "windows-1252"}'::jsonb, 'suite-018', true);
  if (v_j->>'iguais')::int <> 3 or public.ob_cx_cp1252_lossy('Ação ç € 🚀') <> 'Ação ç € ?' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 28 a lista de purga de todas as rodadas ============================
  v_caso := '28 to_purge_all (o cron): arquivo registrado com mais de 24 h entra, o recente nao; o kick nao chama ninguem sem nada a apagar';
  perform public.ob_cx_sheet_file_register(v_r5, 'revisao1', 'export', 'revisao', 'conexoes/' || v_r5 || '/revisao1-revisao-velho.csv', 1, 'suite-018');
  perform public.ob_cx_sheet_file_register(v_r5, 'revisao1', 'export', 'revisao', 'conexoes/' || v_r5 || '/revisao1-revisao-novo.csv', 1, 'suite-018');
  update public.ob_cx_sheet_files set created_at = now() - interval '25 hours' where storage_path like '%revisao1-revisao-velho.csv';
  if not ('conexoes/' || v_r5 || '/revisao1-revisao-velho.csv') = any (public.ob_cx_sheet_files_to_purge_all())
     or ('conexoes/' || v_r5 || '/revisao1-revisao-novo.csv') = any (public.ob_cx_sheet_files_to_purge_all()) then
    raise exception 'FALHOU %', v_caso;
  end if;
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try('select public.ob_cx_sheet_purge_kick(''OUTRO_SEGREDO'')'), 'segredo_invalido');
  v_ok := v_ok + 1;

  -- ============================ 17 o registro de arquivos ============================
  v_caso := '17 arquivos: caminho preso a rodada; depois do import, a lista de purga tem o upload e as exportacoes da fase; purgado sai da lista';
  perform public.ob_cx_sheet_file_register(v_r1, 'revisao1', 'export', 'revisao', 'conexoes/' || v_r1 || '/revisao1-revisao-a.csv', 5, 'suite-018');
  perform public.ob_cx_sheet_file_register(v_r1, 'revisao1', 'export', 'fora', 'conexoes/' || v_r1 || '/revisao1-fora-b.csv', 4, 'suite-018');
  v_j := public.ob_cx_sheet_file_register(v_r1, 'revisao1', 'upload', null, 'conexoes/' || v_r1 || '/volta-revisao1-c.csv', null, 'suite-018');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_sheet_file_register(%L, %L, %L, %L, %L, 1, %L)',
            v_r1, 'revisao1', 'export', 'revisao', 'conexoes/' || v_r2 || '/outra-rodada.csv', 'x')), 'arquivo_invalido');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_sheet_file_register(%L, %L, %L, %L, %L, 1, %L)',
            v_r1, 'revisao1', 'export', 'revisao', 'conexoes/' || v_r1 || '/../fuga.csv', 'x')), 'arquivo_invalido');
  perform pg_temp._t18_expect(v_caso, pg_temp._t18_try(format('select public.ob_cx_sheet_file_register(%L, %L, %L, %L, %L, 1, %L)',
            v_r1, 'revisao1', 'upload', 'revisao', 'conexoes/' || v_r1 || '/x.csv', 'x')), 'arquivo_invalido');
  if public.ob_cx_sheet_file_get(v_r2, (v_j->>'id')::uuid) is not null
     or public.ob_cx_sheet_file_get(v_r1, (v_j->>'id')::uuid)->>'kind' <> 'upload'
     or cardinality(public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', false)) <> 0
     or cardinality(public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', true)) <> 2 then
    raise exception 'FALHOU % (antes do import): %', v_caso, public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', true);
  end if;
  perform public.ob_cx_sheet_file_done(array['conexoes/' || v_r1 || '/volta-revisao1-c.csv'], '{"aprovadas":5}', false);
  if cardinality(public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', true)) <> 3 then
    raise exception 'FALHOU % (depois do import): %', v_caso, public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', true);
  end if;
  perform public.ob_cx_sheet_file_done(public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', true), null, true);
  if cardinality(public.ob_cx_sheet_files_to_purge(v_r1, 'revisao1', true)) <> 0
     or (select count(*) from public.ob_cx_sheet_files where round_id = v_r1 and purged_at is not null) <> 3
     or (select import_result->>'aprovadas' from public.ob_cx_sheet_files where storage_path like '%volta-revisao1-c.csv') <> '5' then
    raise exception 'FALHOU % (depois da purga)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 18 catalogo ============================
  v_caso := '18 catalogo: RPCs SECURITY DEFINER, search_path fixo, fechadas a anon/authenticated, service_role executa, dry_run DEFAULT true por ultimo; tabelas novas com RLS';
  select string_agg(p.oid::regprocedure::text, ', ') into v_got
    from pg_proc p
   where p.oid in ('public.ob_cx_score_claim(uuid, integer, text, boolean)'::regprocedure,
                   'public.ob_cx_score_apply(uuid, uuid, jsonb, text, boolean)'::regprocedure,
                   'public.ob_cx_score_finish(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_apply_review(uuid, text, jsonb, jsonb, text, boolean)'::regprocedure,
                   'public.ob_cx_score_recut(uuid, integer, text, boolean)'::regprocedure)
     and not (p.prosecdef
              and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')
              and not has_function_privilege('anon', p.oid, 'EXECUTE')
              and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
              and has_function_privilege('service_role', p.oid, 'EXECUTE')
              and (p.proargnames)[p.pronargs] = 'p_dry_run'
              and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true');
  if v_got is not null
     or not (select relrowsecurity from pg_class where oid = 'public.ob_cx_review_marks'::regclass)
     or not (select relrowsecurity from pg_class where oid = 'public.ob_cx_sheet_files'::regclass)
     or has_table_privilege('authenticated', 'public.ob_cx_review_marks', 'INSERT')
     or has_table_privilege('anon', 'public.ob_cx_sheet_files', 'SELECT')
     or has_function_privilege('service_role', 'public.ob_cx_apply_review_v1_obsoleta(uuid, text, jsonb, text, boolean)', 'EXECUTE')
     or (select count(*) from cron.job where jobname = 'ob_cx_sheet_purge' and schedule = '45 7 * * *') <> 1 then
    raise exception 'FALHOU %: %', v_caso, coalesce(v_got, 'tabelas');
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 018: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 018 (revisao 1: pontuacao, corte, planilha, apply_review): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
