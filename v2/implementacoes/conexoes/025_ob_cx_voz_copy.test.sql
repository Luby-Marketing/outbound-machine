-- =============================================================================
-- 025_ob_cx_voz_copy.test.sql - Tarefa 6.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite da voz e do copy no banco (025a/025b/025c): o cartao (rascunho, aprovacao com um aprovado por conta, congelado
-- na rodada - aprovar um novo NAO muda a rodada), as fases revisao1 -> voz -> copy -> revisao2 com evento por fase, a
-- fila do copy (forma, regra de formato reaplicada no banco, 3 tentativas pagas, 5 liberacoes, copy_concluido), as
-- travas dos parametros, e a revisao 2: dry_run read-only, o texto gravado BYTE A BYTE com o md5 por texto, carimbo,
-- removida, a regra de formato no texto do dono (pendente), coluna faltando, perda do windows-1252, #id desconhecido,
-- idempotencia - e a regra de formato com OS MESMOS 27 casos da suite Node 027.
-- Do review (025d/025e): windows-1252 recusado na revisao 2 (20), copy_em_voo (31), teto do juiz_indisponivel com a
-- reserva recuada (32), o mesmo lote reenviado nao paga nem conta de novo (33), volume de 1.000 linhas no dry_run abaixo
-- de 2 s (34) e a trava da aprovacao antes de ler o status (35).
-- 7.0 de prd-site-empresa-e-ofertas (053-053d): o volume (34) passa a ter empresa e SITE lido com deep para cada pessoa (1.000
-- pessoas em 600 empresas - as seis colunas do site e o Porte com o porte_alcanca calculados de verdade), mede tambem a IDA
-- (ob_cx_copy_review_rows); a volta vai como a edge v6 manda, sem as colunas do site e sem o Porte. Review da 7.0 (m3): o limite deixou
-- de ser o total (que tinha ido de 2 s para 4 s quando a volta com site passou de 2 s) e virou POR LINHA (a linha de base, sem empresa:
-- < 2 ms - a guarda do M2 da 6.0 da feature original, 2 s em 1.000) e POR EMPRESA (o custo a mais com o site: < 3 ms).
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture SINTETICA (conta de teste em
-- li_senders, rodada criada pela RPC, rede/perfis/empresa com prefixo zzt25) e TERMINA EM `raise exception`: o placar
-- sai na mensagem e tudo volta atras. Nao remove linha nenhuma (o execute_sql do MCP recusa esse comando).
-- =============================================================================
do $suite$
declare
  c_total  constant int := 35;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_acc    text := 't-cx-suite-025-' || replace(gen_random_uuid()::text, '-', '');
  v_acc2   text := 't-cx-suite-025b-' || replace(gen_random_uuid()::text, '-', '');
  v_r      uuid;
  v_r2     uuid;
  v_it     uuid[];
  v_rem    uuid;
  v_v1 uuid; v_v2 uuid; v_v3 uuid; v_vx uuid;
  v_card1  jsonb := '{"tom":"direta","tratamento":"você","abertura":"Oi, tudo bem?","fechamento":"pergunta","tamanho":"curto","vocabulario":["bora"],"evita":["jargão"],"exemplos_de_frase":["bora conversar?"]}';
  v_card2  jsonb := '{"tom":"formal","tratamento":"você","abertura":"Olá","fechamento":"convite","tamanho":"médio","vocabulario":[],"evita":[],"exemplos_de_frase":[]}';
  v_claim  uuid;
  v_t1     text := E'Oi Zuleica, tudo bem? Como "Chief Technology Officer" da Zzt25; Ltda, fiquei pensando:\nvocês ainda convivem com sistema antigo → crítico — “de verdade”? ';
  v_t2     text := 'Oi Zuleica, voltando aqui rapidinho: faz sentido conversar?';
  v_novo   text := E'Oi Zu, é a dona: lembrei de você por causa da "modernização"; topa um café?\nAbraço → até';
  v_md5a   text;
  v_md5b   text;
  v_n      int;
  v_rows   jsonb;
  v_rec    record;
  v_acc3   text := 't-cx-suite-025c-' || replace(gen_random_uuid()::text, '-', '');
  v_acc4   text := 't-cx-suite-025d-' || replace(gen_random_uuid()::text, '-', '');
  v_r3     uuid;
  v_r4     uuid;
  v_it3    uuid[];
  v_c      uuid;
  v_t0     timestamptz;
  v_ms     numeric;
  v_ms0    numeric;
  v_msb0   numeric;
  v_msb    numeric;
  v_snap4  jsonb;
  v_gasto  numeric;
begin
  create function pg_temp._t25_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t25_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' and p_got not like p_codigo || '|%' then
      raise exception 'FALHOU %: esperava %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  create function pg_temp._t25_item(p_round uuid, p_acc text, p_pid text, p_status text default 'aprovado')
  returns uuid language plpgsql as $f$
  declare v uuid;
  begin
    insert into public.ob_cx_network (unipile_account_id, public_identifier, first_name, last_name, headline, public_profile_url, connected_at)
    values (p_acc, p_pid, 'Zuleica Maria', upper(p_pid), 'CTO na Zzt25 Sistemas', 'https://www.linkedin.com/in/' || p_pid, '2021-10-05T12:00:00Z')
    on conflict do nothing;
    insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count_range, hq_location, website)
    values ('zzt25-sistemas', 'https://www.linkedin.com/company/zzt25-sistemas', 'Zzt25 Sistemas', 'Banking', '501-1000', 'Curitiba, BR', 'https://zzt25.example')
    on conflict (company_slug) do nothing;
    insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug, location, experience, education, skills)
    values (p_pid, 'Chief Technology Officer', 'Zzt25 Sistemas', 'zzt25-sistemas', 'Curitiba, Paraná, Brasil',
            '[{"cargo":"Chief Technology Officer","empresa":"Zzt25 Sistemas","empresa_slug":"zzt25-sistemas","inicio":"2020","fim":"Present"}]',
            '[]', '["COBOL"]')
    on conflict (public_identifier) do nothing;
    insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa, motivo)
    values (p_round, p_pid, p_status, 80, 'CTO da Zzt25 Sistemas.', case when p_status = 'removido' then 'removido_na_revisao1' end)
    returning id into v;
    return v;
  end $f$;

  -- o estado inteiro da rodada (itens + carimbos + fase + gasto + eventos + chamadas + cartoes da conta)
  create function pg_temp._t25_md5(p_round uuid) returns text
  language sql as $f$
    select md5(coalesce((select string_agg(row(it.*)::text, ',' order by it.id) from public.ob_cx_round_items it where it.round_id = p_round), '')
               || coalesce((select string_agg(row(m.*)::text, ',' order by m.item_id, m.fase) from public.ob_cx_review_marks m where m.round_id = p_round), '')
               || (select row(r.*)::text from public.ob_cx_rounds r where r.id = p_round)
               || (select count(*)::text from public.ob_cx_events where round_id = p_round)
               || (select count(*)::text from public.ob_cx_ai_calls where round_id = p_round)
               || coalesce((select string_agg(row(v.*)::text, ',' order by v.id) from public.ob_cx_voices v
                             where v.unipile_account_id = (select unipile_account_id from public.ob_cx_rounds where id = p_round)), ''));
  $f$;

  -- resultado de uma chamada paga do copy
  create function pg_temp._t25_res(p_item uuid, p_res text, p_copy jsonb default null, p_motivo text default null) returns jsonb
  language sql as $f$
    select jsonb_strip_nulls(jsonb_build_object('item_id', p_item, 'resultado', p_res, 'copy', p_copy, 'motivo', p_motivo,
             'model', case when p_res <> 'liberado' then 'anthropic/claude-sonnet-5.5' end,
             'tokens_in', 3000, 'tokens_out', 300,
             'cost_usd', case when p_res <> 'liberado' then 0.0123456 end, 'custo_estimado', false));
  $f$;

  -- a linha da planilha da revisao 2 como ela sai (valores do export), para montar a volta
  create function pg_temp._t25_linha(p_round uuid, p_item uuid, p_n int, p_trocas jsonb default '{}') returns jsonb
  language sql as $f$
    select jsonb_build_object('linha', p_n::text, 'id', l->>'id', 'campos', (l - 'id') || p_trocas)
      from jsonb_array_elements((public.ob_cx_copy_review_rows(p_round))->'linhas') l
     where l->>'id' = p_item::text;
  $f$;

  -- ============================ fixture ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 025', 'br', true);
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc2, '[TESTE] cx 025 outra', 'br', true);
  v_r  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-025', null, false)->>'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc2, 'modernizacao-de-legado', 'pt-BR', null, 'suite-025', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'pontuada' where id in (v_r, v_r2);
  for v_n in 1..4 loop
    perform pg_temp._t25_item(v_r, v_acc, 'zzt25-p' || v_n);
  end loop;
  select array_agg(id order by id) into v_it from public.ob_cx_round_items where round_id = v_r;
  v_rem := pg_temp._t25_item(v_r, v_acc, 'zzt25-rem', 'removido');

  -- ============================ 01 a regra de formato = a da edge (os 27 casos da 027) ============================
  v_caso := '01 ob_cx_copy_formato: os MESMOS 27 casos da suite Node dao os MESMOS motivos';
  select string_agg(format('%s=>%s (esperado %s)', c.n, coalesce(public.ob_cx_copy_formato(c.txt, c.lim), 'null'), coalesce(c.esp, 'null')), '; ')
    into v_got
    from (values
      (1, E'Oi Ana, tudo bem?\nVi que você está na Zzt; faz sentido "conversar", rápido?', 600, null::text),
      (2, E' \n\t ', 600, 'mensagem_vazia'), (3, 'a' || chr(7) || 'b', 600, 'caractere_invalido'), (4, 'oi ' || chr(128512), 600, 'emoji'),
      (5, 'oi ' || chr(9989), 600, 'emoji'), (6, 'a' || chr(8205) || 'b', 600, 'emoji'), (7, repeat('a', 601), 600, 'mensagem_longa'),
      (8, repeat('a', 600), 600, null), (9, 'oi {first_name}', 600, 'placeholder'), (10, 'oi [Nome], tudo', 600, 'placeholder'),
      (11, 'oi [' || repeat('x', 41) || ']', 600, null), (12, 'veja #legado', 600, 'hashtag'), (13, '#legado', 600, 'hashtag'),
      (14, 'item #, ok', 600, null), (15, 'C#9 e F#', 600, null), (16, '=SOMA(A1)', 600, 'comeca_com_simbolo'),
      (17, '- oi', 600, 'comeca_com_simbolo'), (18, '@ana oi', 600, 'comeca_com_simbolo'), (19, chr(9) || 'oi', 600, 'comeca_com_simbolo'),
      (20, 'a → b – c — d “e” ‘f’ … ©', 600, null),
      -- review m1 (025d/025e): emoji de apresentacao padrao do plano basico e invisiveis
      (21, 'Oi, tudo bem? ' || chr(9200) || ' bora', 600, 'emoji'), (22, 'oi ' || chr(8986), 600, 'emoji'),
      (23, 'oi ' || chr(9725), 600, 'emoji'), (24, 'oi ' || chr(9193), 600, 'emoji'),
      (25, 'a' || chr(8203) || 'b', 600, 'caractere_invalido'), (26, 'a' || chr(8238) || 'b', 600, 'caractere_invalido'),
      (27, 'a' || chr(65279) || 'b', 600, 'caractere_invalido')) c(n, txt, lim, esp)
   where public.ob_cx_copy_formato(c.txt, c.lim) is distinct from c.esp;
  if v_got is not null then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 02 cartao: recusas e dry_run ============================
  v_caso := '02 voice_save: chave faltando/sobrando, origem invalida, dry_run nulo; dry_run nao grava';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_save(%L, %L, %L, %L, true)', v_r, v_card1 - 'tom', '{}', 'x')), 'cartao_invalido');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_save(%L, %L, %L, %L, true)', v_r, v_card1 || '{"extra":1}', '{}', 'x')), 'cartao_invalido');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_save(%L, %L, %L, %L, true)', v_r, v_card1, '[]', 'x')), 'origem_invalida');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_save(%L, %L, %L, %L, null)', v_r, v_card1, '{}', 'x')), 'dry_run_nulo');
  v_md5a := pg_temp._t25_md5(v_r);
  v_j := public.ob_cx_voice_save(v_r, v_card1, '{"posts_usados":2}', 'suite', true);
  if pg_temp._t25_md5(v_r) <> v_md5a or v_j->>'voice_id' is not null then raise exception 'FALHOU %: dry_run escreveu (%)', v_caso, v_j; end if;
  v_ok := v_ok + 1;

  -- ============================ 03 rascunho: um vivo por conta ============================
  v_caso := '03 voice_save grava rascunho; o segundo arquiva o primeiro (um rascunho vivo por conta), evento voz_rascunho';
  v_v1 := (public.ob_cx_voice_save(v_r, v_card1, '{"posts_usados":2}', 'suite', false)->>'voice_id')::uuid;
  v_j := public.ob_cx_voice_save(v_r, v_card2, '{"exemplos_colados":1}', 'suite', false);
  v_v2 := (v_j->>'voice_id')::uuid;
  if (select status from public.ob_cx_voices where id = v_v1) <> 'arquivado'
     or (select status from public.ob_cx_voices where id = v_v2) <> 'rascunho'
     or (v_j->>'rascunhos_arquivados')::int <> 1
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'voz_rascunho') <> 2 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 aprovacao: gesto humano ============================
  v_caso := '04 voice_approve: aprovador obrigatorio, so rascunho, so da propria conta; dry_run nao grava; aprova';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_approve(%L, %L, %L, false)', v_v2, v_r, ' ')), 'aprovador_obrigatorio');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_approve(%L, %L, %L, false)', v_v1, v_r, 'dona')), 'cartao_nao_e_rascunho');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_approve(%L, %L, %L, false)', v_v2, v_r2, 'dona')), 'cartao_de_outra_conta');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_approve(%L, %L, %L, false)', gen_random_uuid(), v_r, 'dona')), 'cartao_inexistente');
  v_md5a := pg_temp._t25_md5(v_r);
  perform public.ob_cx_voice_approve(v_v2, v_r, 'dona', true);
  if pg_temp._t25_md5(v_r) <> v_md5a then raise exception 'FALHOU %: dry_run da aprovacao escreveu', v_caso; end if;
  v_j := public.ob_cx_voice_approve(v_v2, v_r, 'Karime (sim no chat)', false);
  if (select (status, approved_by) from public.ob_cx_voices where id = v_v2) is distinct from ('aprovado'::text, 'Karime (sim no chat)'::text)
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'voz_aprovada') <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 congelar: pre-condicoes ============================
  v_caso := '05 voice_freeze: fase errada, conta sem cartao aprovado, ninguem aprovado; dry_run nao grava';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_freeze(%L, %L, false)', v_r, 'x')), 'fase_invalida');
  update public.ob_cx_rounds set phase = 'revisao1' where id in (v_r, v_r2);
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_freeze(%L, %L, false)', v_r2, 'x')), 'ninguem_aprovado');
  perform pg_temp._t25_item(v_r2, v_acc2, 'zzt25-q1');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_freeze(%L, %L, false)', v_r2, 'x')), 'voz_nao_aprovada');
  v_md5a := pg_temp._t25_md5(v_r);
  v_j := public.ob_cx_voice_freeze(v_r, 'suite', true);
  if pg_temp._t25_md5(v_r) <> v_md5a or v_j->>'fase' <> 'revisao1' then raise exception 'FALHOU %: dry_run escreveu (%)', v_caso, v_j; end if;
  v_ok := v_ok + 1;

  -- ============================ 06 congelar ============================
  v_caso := '06 voice_freeze: revisao1 -> voz, voice_snapshot = card aprovado, evento voz_congelada; de novo = nada muda';
  v_j := public.ob_cx_voice_freeze(v_r, 'suite', false);
  v_j2 := public.ob_cx_voice_freeze(v_r, 'suite', false);
  if (select (phase, voice_id, voice_snapshot) from public.ob_cx_rounds where id = v_r) is distinct from ('voz'::text, v_v2, v_card2)
     or (v_j2->>'mudou')::boolean
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'voz_congelada' and phase = 'voz') <> 1 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 aprovar outro nao muda a rodada ============================
  v_caso := '07 um aprovado por conta; aprovar cartao NOVO arquiva o antigo e NAO muda o voice_snapshot da rodada';
  v_v3 := (public.ob_cx_voice_save(v_r, v_card1, '{"refeito":true}', 'suite', false)->>'voice_id')::uuid;
  v_j := public.ob_cx_voice_approve(v_v3, v_r, 'dona', false);
  if (select count(*) from public.ob_cx_voices where unipile_account_id = v_acc and status = 'aprovado') <> 1
     or (select status from public.ob_cx_voices where id = v_v2) <> 'arquivado'
     or (v_j->>'aprovado_anterior_arquivado')::uuid <> v_v2
     or (select voice_snapshot from public.ob_cx_rounds where id = v_r) <> v_card2 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  -- e o indice unico segura um segundo aprovado escrito por fora
  v_got := pg_temp._t25_try(format('update public.ob_cx_voices set status = %L, approved_at = now(), approved_by = %L where id = %L', 'aprovado', 'x', v_v1));
  if v_got not like '23505|%' then raise exception 'FALHOU %: dois aprovados na mesma conta (%)', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 08 o gatilho da 004 ============================
  v_caso := '08 voice_snapshot de cartao NAO aprovado e recusado pelo gatilho (voz_invalida); re-congelar pega o aprovado novo';
  v_got := pg_temp._t25_try(format('update public.ob_cx_rounds set voice_id = %L, voice_snapshot = %L where id = %L', v_v1, v_card1, v_r));
  perform pg_temp._t25_expect(v_caso, v_got, 'voz_invalida');
  v_j := public.ob_cx_voice_freeze(v_r, 'suite', false);
  if not (v_j->>'mudou')::boolean or (select voice_id from public.ob_cx_rounds where id = v_r) <> v_v3 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 copy_start ============================
  v_caso := '09 copy_start: toques/limite invalidos, dry_run nao grava, voz -> copy com evento copy_iniciado, idempotente';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_start(%L, 4, 600, %L, true)', v_r, 'x')), 'toques_invalidos');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_start(%L, 2, 99, %L, true)', v_r, 'x')), 'limite_de_caracteres_invalido');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_start(%L, 2, 600, %L, true)', v_r2, 'x')), 'fase_invalida');
  v_md5a := pg_temp._t25_md5(v_r);
  perform public.ob_cx_copy_start(v_r, 2, 600, 'suite', true);
  if pg_temp._t25_md5(v_r) <> v_md5a then raise exception 'FALHOU %: dry_run escreveu', v_caso; end if;
  v_j := public.ob_cx_copy_start(v_r, 3, 500, 'suite', false);
  v_j2 := public.ob_cx_copy_start(v_r, 2, 600, 'suite', false);
  if v_j->>'acao' <> 'iniciado' or v_j2->>'acao' <> 'parametros_trocados'
     or (public.ob_cx_copy_start(v_r, 2, 600, 'suite', false))->>'acao' <> 'nada_mudou'
     or (select (phase, copy_toques, copy_char_limit) from public.ob_cx_rounds where id = v_r) is distinct from ('copy'::text, 2::smallint, 600::smallint)
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'copy_iniciado' and phase = 'copy') <> 1 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  -- e a voz congela de vez: ja em copy, o cartao nao muda mais
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_freeze(%L, %L, false)', v_r, 'x')), 'fase_invalida');
  v_ok := v_ok + 1;

  -- ============================ 10 claim ============================
  v_caso := '10 copy_claim: dry_run sem reserva; o lote traz o enriquecimento SEM nome, o primeiro nome a parte, desde quando, voz e oferta congeladas';
  v_j := public.ob_cx_copy_claim(v_r, 5, 'suite', true);
  if v_j->>'claim_id' is not null or (v_j->>'a_escrever')::int <> 4
     or exists (select 1 from public.ob_cx_round_items where round_id = v_r and ai_claim_id is not null) then
    raise exception 'FALHOU %: dry_run reservou (%)', v_caso, v_j;
  end if;
  v_j := public.ob_cx_copy_claim(v_r, 2, 'suite', false);
  v_claim := (v_j->>'claim_id')::uuid;
  if jsonb_array_length(v_j->'itens') <> 2
     or (v_j->'itens'->0->>'primeiro_nome') <> 'Zuleica'
     or (v_j->'itens'->0->>'conectados_desde') <> '2021-10'
     or (v_j->'itens'->0->'pessoa')::text like '%Zuleica%'
     or (v_j->'itens'->0->'pessoa'->>'cargo') <> 'Chief Technology Officer'
     or v_j->'voz' <> v_card1 or (v_j->'oferta'->>'id') <> 'modernizacao-de-legado'
     or (v_j->>'toques')::int <> 2 or (v_j->>'limite_caracteres')::int <> 600 or (v_j->>'em_voo')::int <> 0 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 apply ok + o banco reaplica a regra ============================
  v_caso := '11 copy_apply: ok -> copy_pronto com {t1,t2}; o banco recusa formato/forma que a edge deixou passar (reprovado, pago, motivo proprio)';
  v_j := public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(
           pg_temp._t25_res(v_it[1], 'ok', jsonb_build_object('t1', v_t1, 't2', v_t2)),
           pg_temp._t25_res(v_it[2], 'ok', jsonb_build_object('t1', 'oi ' || chr(128512), 't2', v_t2))), 'suite', false);
  if (select (status, copy) from public.ob_cx_round_items where id = v_it[1]) is distinct from ('copy_pronto'::text, jsonb_build_object('t1', v_t1, 't2', v_t2))
     or (select (status, copy) from public.ob_cx_round_items where id = v_it[2]) is distinct from ('aprovado'::text, null::jsonb)
     or (v_j->>'recusados_no_banco')::int <> 1 or v_j->'recusados_no_banco_detalhe' <> '["t1:emoji"]'
     or (select count(*) from public.ob_cx_ai_calls where round_id = v_r and purpose = 'copy') <> 2
     or (select motivo from public.ob_cx_ai_calls where item_id = v_it[2] and purpose = 'copy') <> 'formato_recusado_no_banco' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  -- toques errados (1 texto numa rodada de 2) e chave fora da forma
  v_claim := (public.ob_cx_copy_claim(v_r, 1, 'suite', false)->>'claim_id')::uuid;
  v_j := public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(pg_temp._t25_res(v_it[2], 'ok', jsonb_build_object('t1', v_t2))), 'suite', false);
  if v_j->'recusados_no_banco_detalhe' <> '["toques"]' then raise exception 'FALHOU %: toques %', v_caso, v_j; end if;
  v_ok := v_ok + 1;

  -- ============================ 12 3 tentativas pagas ============================
  v_caso := '12 3a tentativa paga sem texto: sem_dado/copy_sem_lastro (saida_cortada nao conta)';
  v_claim := (public.ob_cx_copy_claim(v_r, 1, 'suite', false)->>'claim_id')::uuid;   -- pega v_it[2] de novo
  perform public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(pg_temp._t25_res(v_it[2], 'sem_saida_util', null, 'saida_cortada')), 'suite', false);
  if (select status from public.ob_cx_round_items where id = v_it[2]) <> 'aprovado' then raise exception 'FALHOU %: cortada contou', v_caso; end if;
  v_claim := (public.ob_cx_copy_claim(v_r, 1, 'suite', false)->>'claim_id')::uuid;
  v_j := public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(pg_temp._t25_res(v_it[2], 'reprovado', null, 'juiz_sem_lastro')), 'suite', false);
  if (select (status, motivo) from public.ob_cx_round_items where id = v_it[2]) is distinct from ('sem_dado'::text, 'copy_sem_lastro'::text)
     or (v_j->>'esgotados')::int <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 5 liberacoes ============================
  v_caso := '13 erro passageiro sem custo: a reserva recua (o item nao volta no mesmo minuto) e na 5a vez sai ia_indisponivel/etapa copy';
  v_claim := (public.ob_cx_copy_claim(v_r, 1, 'suite', false)->>'claim_id')::uuid;   -- v_it[3]
  for v_n in 1..4 loop
    perform public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(pg_temp._t25_res(v_it[3], 'liberado')), 'suite', false);
  end loop;
  if (select (status, copy_liberacoes) from public.ob_cx_round_items where id = v_it[3]) is distinct from ('aprovado'::text, 4::smallint)
     or jsonb_array_length((public.ob_cx_copy_claim(v_r, 5, 'suite', false))->'itens') <> 1 then   -- so v_it[4]; v_it[3] recuou
    raise exception 'FALHOU %: liberacoes', v_caso;
  end if;
  perform public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(pg_temp._t25_res(v_it[3], 'liberado')), 'suite', false);
  if (select (status, motivo, motivo_detalhe->>'etapa') from public.ob_cx_round_items where id = v_it[3])
     is distinct from ('sem_dado'::text, 'ia_indisponivel'::text, 'copy'::text) then
    raise exception 'FALHOU %: 5a liberacao', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 copy_concluido ============================
  v_caso := '14 com gente sem texto a planilha e a volta recusam (copy_incompleto); o ultimo da fila fecha o copy: copy_concluido UMA vez';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_review_rows(%L)', v_r)), 'copy_incompleto');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_apply_copy_review(%L, %L, %L, %L, true)', v_r, '[]', '{}', 'x')), 'copy_incompleto');
  v_claim := (select ai_claim_id from public.ob_cx_round_items where id = v_it[4]);
  v_j := public.ob_cx_copy_apply(v_r, v_claim, jsonb_build_array(
           pg_temp._t25_res(v_it[4], 'ok', jsonb_build_object('t1', 'Oi Zuleica, tudo bem?', 't2', v_t2))), 'suite', false);
  if not (v_j->>'concluiu')::boolean or (v_j->>'restantes')::int <> 0
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'copy_concluido') <> 1
     or (select data->'fora_por_motivo' from public.ob_cx_events where round_id = v_r and event_type = 'copy_concluido')
        <> '{"copy_sem_lastro": 1, "ia_indisponivel": 1}' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 as travas dos parametros ============================
  v_caso := '15 com texto escrito: copy_start com outro parametro e copy_ja_comecou; update direto e copy_congelado';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_start(%L, 3, 600, %L, false)', v_r, 'x')), 'copy_ja_comecou');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('update public.ob_cx_rounds set copy_char_limit = 700 where id = %L', v_r)), 'copy_congelado');
  v_ok := v_ok + 1;

  -- ============================ 16 CHECKs do item ============================
  v_caso := '16 CHECKs: copy fora da forma (t1,t3), md5 que descola do texto, md5 em quem nao tem copy_pronto';
  v_got := pg_temp._t25_try(format('update public.ob_cx_round_items set copy = %L where id = %L', '{"t1":"a","t3":"b"}', v_it[1]));
  if v_got not like '23514|%' then raise exception 'FALHOU %: forma (%)', v_caso, v_got; end if;
  v_got := pg_temp._t25_try(format('update public.ob_cx_round_items set copy_md5 = %L, copy_aprovado_em = now() where id = %L', '{"t1":"x","t2":"y"}', v_it[1]));
  if v_got not like '23514|%ob_cx_round_items_copy_md5_check%' then raise exception 'FALHOU %: md5 (%)', v_caso, v_got; end if;
  v_got := pg_temp._t25_try(format('update public.ob_cx_round_items set copy = %L, copy_md5 = public.ob_cx_copy_md5(%L), copy_aprovado_em = now() where id = %L',
                                   '{"t1":"a"}', '{"t1":"a"}', v_it[3]));
  if v_got not like '23514|%ob_cx_round_items_copy_md5_status_check%' then raise exception 'FALHOU %: status (%)', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 17 a planilha da revisao 2 ============================
  v_caso := '17 copy_review_rows: so quem tem copy, com Mensagem 1/2 exatas; a 4.0/5.0 continua sem revisao2';
  v_j := public.ob_cx_copy_review_rows(v_r);
  if (v_j->>'total')::int <> 2 or (v_j->>'toques')::int <> 2
     or not exists (select 1 from jsonb_array_elements(v_j->'linhas') l where l->>'id' = v_it[1]::text and l->>'mensagem_1' = v_t1 and l->>'mensagem_2' = v_t2)
     or exists (select 1 from jsonb_array_elements(v_j->'linhas') l where l ? 'motivo') then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_review_rows(%L, %L, %L)', v_r, 'revisao2', 'revisao')), 'fase_nao_suportada');
  v_ok := v_ok + 1;

  -- ============================ 18 revisao 2: dry_run read-only ============================
  v_caso := '18 apply_copy_review dry_run: zero escrita (md5 da rodada), contadores certos; Nota mexida = nao aplicada';
  v_rows := jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2, jsonb_build_object('mensagem_1', v_novo)),
                              pg_temp._t25_linha(v_r, v_it[4], 3, '{"nota":"99"}'));
  v_md5a := pg_temp._t25_md5(v_r);
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', true);
  if pg_temp._t25_md5(v_r) <> v_md5a
     or (v_j->>'aprovadas')::int <> 2 or (v_j->>'editadas')::int <> 2 or (v_j->>'pendentes')::int <> 0
     or v_j->'nao_aplicadas' <> '{"nota": 1}' or v_j->>'fase_depois' <> 'revisao2' or v_j->>'fase_rodada' <> 'copy' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 19 a regra de formato no texto do dono ============================
  v_caso := '19 texto do dono fora da regra (emoji, teto, chave, comeca com simbolo, vazio) = linha PENDENTE com motivo e toque; nada muda, a fase nao anda';
  for v_rec in select * from (values ('Oi ' || chr(128578), 'emoji'), (repeat('a', 601), 'mensagem_longa'),
                                     ('Oi {first_name}', 'placeholder'), ('- oi', 'comeca_com_simbolo'), (E' \n ', 'mensagem_vazia')) x(txt, mot)
  loop
    v_rows := jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2, jsonb_build_object('mensagem_2', v_rec.txt)),
                                pg_temp._t25_linha(v_r, v_it[4], 3));
    v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', false);
    if (v_j->>'pendentes')::int <> 1 or v_j->'rejeitadas'->0->>'motivo' <> v_rec.mot or (v_j->'rejeitadas'->0->>'toque')::int <> 2
       or (select copy->>'t2' from public.ob_cx_round_items where id = v_it[1]) <> v_t2
       or (select phase from public.ob_cx_rounds where id = v_r) <> 'copy' then
      raise exception 'FALHOU % (%): %', v_caso, v_rec.mot, v_j;
    end if;
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 20 coluna faltando e perda do windows-1252 ============================
  v_caso := '20 sem a coluna da mensagem = mensagem_faltando; arquivo em windows-1252 = codificacao_nao_suportada (review m2), mesmo sem perda visivel';
  v_rows := jsonb_build_array(jsonb_set(pg_temp._t25_linha(v_r, v_it[1], 2), '{campos}', ((pg_temp._t25_linha(v_r, v_it[1], 2))->'campos') - 'mensagem_2'),
                              pg_temp._t25_linha(v_r, v_it[4], 3));
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', true);
  if v_j->'rejeitadas'->0->>'motivo' <> 'mensagem_faltando' then raise exception 'FALHOU %: %', v_caso, v_j; end if;
  -- o "Abraco ?" do Excel: o que o dono digitou fora do codigo de pagina nao se distingue do texto - nada passa em cp1252
  v_rows := jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2, jsonb_build_object('mensagem_2', 'Abraço ?')),
                              pg_temp._t25_linha(v_r, v_it[4], 3));
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_apply_copy_review(%L, %L, %L, %L, true)',
            v_r, v_rows, '{"codificacao":"windows-1252"}', 'x')), 'codificacao_nao_suportada');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_apply_copy_review(%L, %L, %L, %L, false)',
            v_r, jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2), pg_temp._t25_linha(v_r, v_it[4], 3)),
            '{"codificacao":"windows-1252"}', 'x')), 'codificacao_nao_suportada');
  -- e em UTF-8 o mesmo "Abraço ?" e texto do dono, aprovado como veio
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{"codificacao":"utf-8"}', 'suite', true);
  if (v_j->>'pendentes')::int <> 0 or (v_j->>'editadas')::int <> 1 then raise exception 'FALHOU %: utf-8 %', v_caso, v_j; end if;
  v_ok := v_ok + 1;

  -- ============================ 21 #id desconhecido trava a remocao ============================
  v_caso := '21 #id desconhecido + pessoa ausente: ninguem e removido (o ausente fica pendente), a linha estranha e rejeitada com motivo';
  v_rows := jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2),
                              jsonb_build_object('linha', '3', 'id', gen_random_uuid()::text, 'campos', '{}'::jsonb));
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', false);
  if (v_j->>'removidas')::int <> 0 or (v_j->>'ausentes_com_rejeitadas')::int <> 1 or (v_j->>'pendentes')::int <> 1
     or v_j->'rejeitadas'->0->>'motivo' <> 'id_desconhecido'
     or (select status from public.ob_cx_round_items where id = v_it[4]) <> 'copy_pronto'
     or (select phase from public.ob_cx_rounds where id = v_r) <> 'copy' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 22 BYTE A BYTE + md5 por texto ============================
  v_caso := '22 aplicando: o texto reescrito pelo dono e gravado EXATO (acento, aspas, ;, quebra, seta), com copy_md5 = md5 de cada texto; fase revisao2';
  v_rows := jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2, jsonb_build_object('mensagem_1', v_novo)),
                              pg_temp._t25_linha(v_r, v_it[4], 3));
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', false);
  if (select copy->>'t1' from public.ob_cx_round_items where id = v_it[1]) is distinct from v_novo
     or (select convert_to(copy->>'t1', 'UTF8') from public.ob_cx_round_items where id = v_it[1]) <> convert_to(v_novo, 'UTF8')
     or (select copy->>'t2' from public.ob_cx_round_items where id = v_it[1]) is distinct from v_t2
     or (select copy_md5 from public.ob_cx_round_items where id = v_it[1]) <> jsonb_build_object('t1', md5(v_novo), 't2', md5(v_t2))
     or (select copy_md5->>'t1' from public.ob_cx_round_items where id = v_it[4]) <> md5('Oi Zuleica, tudo bem?')
     or exists (select 1 from public.ob_cx_round_items where round_id = v_r and status = 'copy_pronto' and copy_aprovado_em is null)
     or (select phase from public.ob_cx_rounds where id = v_r) <> 'revisao2'
     or (select count(*) from public.ob_cx_events where round_id = v_r and event_type = 'revisao2_aplicada' and phase = 'revisao2') <> 1
     or (v_j->>'maior_texto')::int <> greatest(char_length(v_novo), char_length(v_t2))
     or (v_j->>'msg_char_limit_sugerido')::int <> ceil(greatest(char_length(v_novo), char_length(v_t2)) * 1.1)::int then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 23 o carimbo ============================
  v_caso := '23 carimbo: reescrita = editada (aplicados mensagem_1), intacta = igual; antes/depois guardam md5, nao texto; meta da rodada';
  if (select (carimbo, aplicados) from public.ob_cx_review_marks where item_id = v_it[1] and fase = 'revisao2')
       is distinct from ('editada'::text, array['mensagem_1'])
     or (select antes from public.ob_cx_review_marks where item_id = v_it[1] and fase = 'revisao2') <> jsonb_build_object('t1', md5(v_t1), 't2', md5(v_t2))
     or (select depois from public.ob_cx_review_marks where item_id = v_it[1] and fase = 'revisao2') <> jsonb_build_object('t1', md5(v_novo), 't2', md5(v_t2))
     or (select carimbo from public.ob_cx_review_marks where item_id = v_it[4] and fase = 'revisao2') <> 'igual'
     or (v_j->>'aprovadas_sem_ajuste_pct')::numeric <> 50.0
     or exists (select 1 from public.ob_cx_review_marks where round_id = v_r and fase = 'revisao2'
                 and (antes::text like '%Zuleica%' or depois::text like '%Zuleica%')) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 24 idempotencia ============================
  v_caso := '24 o mesmo arquivo de novo: nada_mudou, zero alteracao, md5 da rodada igual (o carimbo editada nao regride)';
  v_md5a := pg_temp._t25_md5(v_r);
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', false);
  if not (v_j->>'nada_mudou')::boolean or (v_j->>'alteracoes')::int <> 0 or pg_temp._t25_md5(v_r) <> v_md5a then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 25 nova reescrita ja em revisao2 ============================
  v_caso := '25 reescrever de novo em revisao2: texto e md5 andam JUNTOS; o carimbo continua editada e acumula';
  v_rows := jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2, jsonb_build_object('mensagem_2', 'Oi Zu, e aí?')),
                              pg_temp._t25_linha(v_r, v_it[4], 3));
  v_j := public.ob_cx_apply_copy_review(v_r, v_rows, '{}', 'suite', false);
  if (select copy_md5 from public.ob_cx_round_items where id = v_it[1]) <> jsonb_build_object('t1', md5(v_novo), 't2', md5('Oi Zu, e aí?'))
     or (select aplicados from public.ob_cx_review_marks where item_id = v_it[1] and fase = 'revisao2') <> array['mensagem_1','mensagem_2'] then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 26 remocao ============================
  v_caso := '26 linha tirada = pessoa tirada (removido_na_revisao2, sem md5, carimbo removida); removida nao reabre';
  v_j := public.ob_cx_apply_copy_review(v_r, jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2)), '{}', 'suite', false);
  if (select (status, motivo, copy_md5) from public.ob_cx_round_items where id = v_it[4])
       is distinct from ('removido'::text, 'removido_na_revisao2'::text, null::jsonb)
     or (select carimbo from public.ob_cx_review_marks where item_id = v_it[4] and fase = 'revisao2') <> 'removida'
     or (v_j->>'removidas')::int <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_apply_copy_review(v_r, jsonb_build_array(pg_temp._t25_linha(v_r, v_it[1], 2),
           jsonb_build_object('linha', '3', 'id', v_it[4]::text, 'campos', jsonb_build_object('mensagem_1', 'x', 'mensagem_2', 'y'))), '{}', 'suite', true);
  if v_j->'rejeitadas'->0->>'motivo' <> 'ja_removida' then raise exception 'FALHOU %: reabriu (%)', v_caso, v_j; end if;
  v_ok := v_ok + 1;

  -- ============================ 27 planilha errada ============================
  v_caso := '27 arquivo sem ninguem da revisao 2 (so quem ja tinha saido): planilha_sem_ninguem';
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_apply_copy_review(%L, %L, %L, %L, true)', v_r,
            jsonb_build_array(jsonb_build_object('linha', '2', 'id', v_rem::text, 'campos', '{}'::jsonb)), '{}', 'x')), 'planilha_sem_ninguem');
  v_ok := v_ok + 1;

  -- ============================ 28 a trilha por fase ============================
  v_caso := '28 trilha: voz_congelada (voz), copy_iniciado/copy_concluido (copy), revisao2_aplicada (revisao2) - e nenhum texto nos eventos';
  if (select count(distinct (event_type, phase)) from public.ob_cx_events where round_id = v_r
       and (event_type, phase) in (('voz_congelada','voz'), ('copy_iniciado','copy'), ('copy_concluido','copy'), ('revisao2_aplicada','revisao2'))) <> 4
     or exists (select 1 from public.ob_cx_events where round_id = v_r and (data::text like '%Zuleica%' or data::text like '%tudo bem%')) then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 29 motivos legiveis ============================
  v_caso := '29 os motivos novos em portugues (a lista de quem saiu)';
  if public.ob_cx_motivo_legivel('copy_sem_lastro', null) not like 'A IA não conseguiu escrever%'
     or public.ob_cx_motivo_legivel('removido_na_revisao2', null) <> 'Tirado por você na revisão 2'
     or public.ob_cx_motivo_legivel('removido_na_revisao1', null) <> 'Tirado por você na revisão 1' then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 30 privilegios ============================
  v_caso := '30 as RPCs novas: security definer com search_path, so service_role executa, dry_run DEFAULT true; helpers sem EXECUTE para anon/authenticated';
  select string_agg(p.oid::regprocedure::text, ', ') into v_got
    from pg_proc p
   where p.oid in ('public.ob_cx_voice_save(uuid, jsonb, jsonb, text, boolean)'::regprocedure,
                   'public.ob_cx_voice_approve(uuid, uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_voice_freeze(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_copy_start(uuid, integer, integer, text, boolean)'::regprocedure,
                   'public.ob_cx_copy_claim(uuid, integer, text, boolean)'::regprocedure,
                   'public.ob_cx_copy_apply(uuid, uuid, jsonb, text, boolean)'::regprocedure,
                   'public.ob_cx_apply_copy_review(uuid, jsonb, jsonb, text, boolean)'::regprocedure)
     and not (p.prosecdef
              and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')
              and not has_function_privilege('anon', p.oid, 'EXECUTE')
              and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
              and has_function_privilege('service_role', p.oid, 'EXECUTE')
              and (p.proargnames)[p.pronargs] = 'p_dry_run'
              and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true');
  if v_got is not null
     or has_function_privilege('anon', 'public.ob_cx_copy_review_rows(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.ob_cx_copy_formato(text, integer)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.ob_cx_copy_review_rows(uuid)', 'EXECUTE') then
    raise exception 'FALHOU %: %', v_caso, coalesce(v_got, 'helpers');
  end if;
  v_ok := v_ok + 1;

  -- ============================ fixture do review: uma rodada em copy, pelas RPCs ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc3, '[TESTE] cx 025 review', 'br', true);
  v_r3 := (public.ob_cx_round_create(v_acc3, 'modernizacao-de-legado', 'pt-BR', null, 'suite-025', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r3;
  for v_n in 1..4 loop
    perform pg_temp._t25_item(v_r3, v_acc3, 'zzt25-c' || v_n);
  end loop;
  select array_agg(id order by id) into v_it3 from public.ob_cx_round_items where round_id = v_r3;
  v_vx := (public.ob_cx_voice_save(v_r3, v_card1, '{"posts_usados":1}', 'suite', false)->>'voice_id')::uuid;
  perform public.ob_cx_voice_approve(v_vx, v_r3, 'dona', false);
  perform public.ob_cx_voice_freeze(v_r3, 'suite', false);
  perform public.ob_cx_copy_start(v_r3, 2, 600, 'suite', false);

  -- ============================ 31 copy_em_voo (review m6) ============================
  v_caso := '31 com lote em voo, trocar toques/teto = copy_em_voo (o lote voltaria escrito para os parametros antigos); os mesmos = nada_mudou';
  v_j := public.ob_cx_copy_claim(v_r3, 1, 'suite', false);
  if jsonb_array_length(v_j->'itens') <> 1 then raise exception 'FALHOU %: claim %', v_caso, v_j; end if;
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_start(%L, 3, 600, %L, false)', v_r3, 'x')), 'copy_em_voo');
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_copy_start(%L, 2, 500, %L, true)', v_r3, 'x')), 'copy_em_voo');
  if (public.ob_cx_copy_start(v_r3, 2, 600, 'suite', false))->>'acao' <> 'nada_mudou'
     or (select (copy_toques, copy_char_limit) from public.ob_cx_rounds where id = v_r3) is distinct from (2::smallint, 600::smallint) then
    raise exception 'FALHOU %: parametros mudaram', v_caso;
  end if;
  update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where round_id = v_r3;   -- o lote "voltou"
  v_ok := v_ok + 1;

  -- ============================ 32 teto do juiz_indisponivel (review M1) ============================
  v_caso := '32 juiz_indisponivel nao conta tentativa, mas tem teto: a reserva RECUA (a mesma invocacao nao paga a pessoa de novo) e na 3a sai ia_indisponivel/copy_juiz';
  v_j := public.ob_cx_copy_claim(v_r3, 1, 'suite', false);
  v_claim := (v_j->>'claim_id')::uuid;
  if (v_j->'itens'->0->>'item_id')::uuid <> v_it3[1] then raise exception 'FALHOU %: claim veio %', v_caso, v_j; end if;
  v_j := public.ob_cx_copy_apply(v_r3, v_claim, jsonb_build_array(pg_temp._t25_res(v_it3[1], 'sem_saida_util', null, 'juiz_indisponivel')), 'suite', false);
  if (select (status, ai_claim_id) from public.ob_cx_round_items where id = v_it3[1]) is distinct from ('aprovado'::text, v_claim)
     or (v_j->>'sem_saida_util')::int <> 1 or (v_j->>'esgotados')::int <> 0 then
    raise exception 'FALHOU %: 1a volta %', v_caso, v_j;
  end if;
  -- recuou: o lote seguinte da mesma invocacao pega os OUTROS tres, nao ele
  v_j := public.ob_cx_copy_claim(v_r3, 5, 'suite', false);
  if jsonb_array_length(v_j->'itens') <> 3
     or exists (select 1 from jsonb_array_elements(v_j->'itens') i where (i->>'item_id')::uuid = v_it3[1]) then
    raise exception 'FALHOU %: re-reservou (%)', v_caso, v_j;
  end if;
  update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where round_id = v_r3 and id <> v_it3[1];
  -- a 2a e a 3a volta (cada uma num claim novo, como depois de 5 min)
  for v_n in 2..3 loop
    v_c := gen_random_uuid();
    update public.ob_cx_round_items set ai_claim_id = v_c, ai_claimed_at = now() where id = v_it3[1];
    v_j := public.ob_cx_copy_apply(v_r3, v_c, jsonb_build_array(pg_temp._t25_res(v_it3[1], 'sem_saida_util', null, 'juiz_indisponivel')), 'suite', false);
    if v_n = 2 and (select status from public.ob_cx_round_items where id = v_it3[1]) <> 'aprovado' then
      raise exception 'FALHOU %: saiu na 2a (%)', v_caso, v_j;
    end if;
  end loop;
  if (select (status, motivo, motivo_detalhe) from public.ob_cx_round_items where id = v_it3[1])
       is distinct from ('sem_dado'::text, 'ia_indisponivel'::text, '{"etapa":"copy_juiz","vezes":3}'::jsonb)
     or (v_j->>'esgotados')::int <> 1
     or (select count(*) from public.ob_cx_ai_calls where item_id = v_it3[1] and motivo = 'juiz_indisponivel') <> 3 then
    raise exception 'FALHOU %: 3a volta %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 33 o mesmo lote reenviado (review m3) ============================
  v_caso := '33 reenviar o MESMO lote (apply gravou, a resposta se perdeu): ja_registrados, nenhuma chamada nova, gasto e tentativas iguais (dry_run tambem)';
  v_c := gen_random_uuid();
  update public.ob_cx_round_items set ai_claim_id = v_c, ai_claimed_at = now() where id in (v_it3[2], v_it3[3]);
  v_rows := jsonb_build_array(pg_temp._t25_res(v_it3[2], 'reprovado', null, 'juiz_sem_lastro'),
                              pg_temp._t25_res(v_it3[3], 'ok', jsonb_build_object('t1', v_t2, 't2', v_t2)));
  v_j := public.ob_cx_copy_apply(v_r3, v_c, v_rows, 'suite', false);
  v_gasto := (select spent_usd from public.ob_cx_rounds where id = v_r3);
  v_j2 := public.ob_cx_copy_apply(v_r3, v_c, v_rows, 'suite', false);
  if (v_j->>'chamadas_pagas')::int <> 2 or (v_j2->>'ja_registrados')::int <> 2 or (v_j2->>'chamadas_pagas')::int <> 0
     or (v_j2->>'custo_usd')::numeric <> 0 or (select spent_usd from public.ob_cx_rounds where id = v_r3) <> v_gasto
     or (select count(*) from public.ob_cx_ai_calls where item_id in (v_it3[2], v_it3[3])) <> 2
     or (select count(*) from public.ob_cx_ai_calls where item_id = v_it3[2] and claim_id = v_c) <> 1
     or (select (status, copy) from public.ob_cx_round_items where id = v_it3[3]) is distinct from ('copy_pronto'::text, jsonb_build_object('t1', v_t2, 't2', v_t2))
     or ((public.ob_cx_copy_apply(v_r3, v_c, v_rows, 'suite', true))->>'ja_registrados')::int <> 2 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  -- e o indice segura uma 2a linha paga do mesmo item no mesmo lote escrita por fora
  v_got := pg_temp._t25_try(format('insert into public.ob_cx_ai_calls (round_id, purpose, model, cost_usd, cost_usd_exato, actor, item_id, resultado, motivo, claim_id) values (%L, %L, %L, 0.01, 0.01, %L, %L, %L, %L, %L)',
                                   v_r3, 'copy', 'm', 'x', v_it3[2], 'reprovado', 'juiz_sem_lastro', v_c));
  if v_got not like '23505|%' then raise exception 'FALHOU %: indice (%)', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 34 volume (review M2) ============================
  v_caso := '34 revisao 2 com 1.000 pessoas: sem empresa, a ida e a volta em dry_run abaixo de 2 ms por linha (a guarda do M2 da 6.0 '
         || 'da feature original); em 600 empresas com site lido e deep, o custo a mais abaixo de 3 ms por empresa (m3 do review da 7.0)';
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc4, '[TESTE] cx 025 volume', 'br', true);
  v_r4 := (public.ob_cx_round_create(v_acc4, 'modernizacao-de-legado', 'pt-BR', null, 'suite-025', null, false)->>'round_id')::uuid;
  -- a rodada chega a copy pelas RPCs (o gatilho copy_congelado so deixa fixar toques/teto em voz/copy); o item que
  -- abre o congelamento sai da revisao depois, para nao deixar ninguem "sem texto"
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r4;
  v_c := pg_temp._t25_item(v_r4, v_acc4, 'zzt25-v0');
  v_vx := (public.ob_cx_voice_save(v_r4, v_card1, '{"posts_usados":1}', 'suite', false)->>'voice_id')::uuid;
  perform public.ob_cx_voice_approve(v_vx, v_r4, 'dona', false);
  perform public.ob_cx_voice_freeze(v_r4, 'suite', false);
  perform public.ob_cx_copy_start(v_r4, 2, 600, 'suite', false);
  update public.ob_cx_round_items set status = 'removido', motivo = 'removido_na_revisao1' where id = v_c;
  insert into public.ob_cx_network (unipile_account_id, public_identifier, first_name, last_name, headline, public_profile_url, connected_at)
  select v_acc4, 'zzt25-v' || g, 'Fulano', 'V' || g, 'CTO na Zzt25 Sistemas', 'https://www.linkedin.com/in/zzt25-v' || g, '2021-10-05T12:00:00Z'
    from generate_series(1, 1000) g;
  insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa, copy)
  select v_r4, 'zzt25-v' || g, 'copy_pronto', 80, 'CTO da Zzt25 Sistemas.',
         jsonb_build_object('t1', 'Oi Fulano, tudo bem? Pensei em você ' || g, 't2', 'Oi Fulano, voltando aqui ' || g)
    from generate_series(1, 1000) g;
  -- a linha de base (m3 do review da 7.0): as 1.000 sem perfil nem empresa
  v_t0 := clock_timestamp();
  v_j := public.ob_cx_copy_review_rows(v_r4);
  v_msb0 := extract(epoch from clock_timestamp() - v_t0) * 1000;
  select jsonb_agg(jsonb_build_object('linha', (x.n + 1)::text, 'id', x.l->>'id',
                     'campos', x.l - 'id' - 'setor_site' - 'potencial_cliente' - 'concorrente' - 'bom_alvo' - 'paises_site' - 'ofertas_site' - 'porte' - 'trechos_site')
                   order by x.n) into v_rows
    from jsonb_array_elements(v_j->'linhas') with ordinality x(l, n);
  v_t0 := clock_timestamp();
  v_j := public.ob_cx_apply_copy_review(v_r4, v_rows, '{"codificacao":"utf-8"}', 'suite', true);
  v_msb := extract(epoch from clock_timestamp() - v_t0) * 1000;
  if (v_j->>'iguais')::int <> 1000 then
    raise exception 'FALHOU % (linha de base): %', v_caso, v_j - 'rejeitadas';
  end if;
  -- 7.0 de prd-site-empresa-e-ofertas: cada pessoa numa de 600 empresas, cada empresa com o site lido (home sim) e o deep
  select offer_snapshot into v_snap4 from public.ob_cx_rounds where id = v_r4;
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count_range, employee_count, hq_location, website)
  select 'zzt25v-c' || g, 'https://www.linkedin.com/company/zzt25v-c' || g, 'Empresa V' || g, 'Insurance', '201-500', 250 + g,
         case when g % 2 = 0 then 'Curitiba, Brazil' end, 'https://zzt25v-c' || g || '.example'
    from generate_series(1, 600) g;
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, resumo, modelo_home, modelo_resumo,
                                  lido_em, aprofundado_em, aprofundar)
  select 'zzt25v-c' || g, 'https://zzt25v-c' || g || '.example/', 'https://www.zzt25s.example/', 'lido',
         '{"versao":2,"setor":{"valor":"seguros","trecho":"somos uma seguradora desde 1985","url":"https://www.zzt25s.example/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.zzt25s.example/"},"publico":{"valor":"empresas","trecho":"seguros para empresas","url":"https://www.zzt25s.example/"},"potencial_cliente":{"valor":"sim","trecho":"somos uma seguradora desde 1985","url":"https://www.zzt25s.example/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial para empresas","url":"https://www.zzt25s.example/"},"setor_regulado":null,"ti_propria":null,"sinais_legado":[],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.zzt25s.example/"},{"valor":"US","trecho":"and in the US","url":"https://www.zzt25s.example/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"somos uma seguradora desde 1985","url":"https://www.zzt25s.example/"},"descartados":[],"ajustes":[]}'::jsonb,
         jsonb_build_object('versao', 1,
           'paginas', '[{"url":"https://www.zzt25s.example/","nivel":1},{"url":"https://www.zzt25s.example/ti","nivel":2}]'::jsonb,
           'ofertas', jsonb_build_array(
              jsonb_build_object('oferta_id', v_snap4 ->> 'id', 'versao_oferta', v_snap4 -> 'version', 'aderencia', 'alta', 'motivo', 'core antigo',
                                 'evidencias', '[{"trecho":"nosso core de 1985 roda em COBOL","url":"https://www.zzt25s.example/ti"}]'::jsonb)),
           'ganchos', '[]'::jsonb, 'descartados', '{"evidencias":0,"ganchos":0}'::jsonb),
         'm', 'm', now(), now(), true
    from generate_series(1, 600) g;
  insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug)
  select 'zzt25-v' || g, 'CTO', 'Empresa V' || (g % 600 + 1), 'zzt25v-c' || (g % 600 + 1) from generate_series(1, 1000) g;
  v_t0 := clock_timestamp();
  v_j := public.ob_cx_copy_review_rows(v_r4);
  v_ms0 := extract(epoch from clock_timestamp() - v_t0) * 1000;
  if (select count(*) from jsonb_array_elements(v_j->'linhas') l
       where l->>'bom_alvo' not like 'Sim - %' or l->>'ofertas_site' is null or l->>'porte' not like '%alcança o mínimo%') > 0 then
    raise exception 'FALHOU % (as colunas do site na ida): %', v_caso, v_j->'linhas'->0;
  end if;
  -- a volta como a edge v7 manda: sem as seis colunas do site, sem o Porte e sem os trechos (8.0, 055 - a ida os calcula: a rodada
  -- esta em copy, e o custo por empresa abaixo inclui os trechos)
  select jsonb_agg(jsonb_build_object('linha', (x.n + 1)::text, 'id', x.l->>'id',
                     'campos', x.l - 'id' - 'setor_site' - 'potencial_cliente' - 'concorrente' - 'bom_alvo' - 'paises_site' - 'ofertas_site' - 'porte' - 'trechos_site')
                   order by x.n) into v_rows
    from jsonb_array_elements(v_j->'linhas') with ordinality x(l, n);
  v_t0 := clock_timestamp();
  v_j := public.ob_cx_apply_copy_review(v_r4, v_rows, '{"codificacao":"utf-8"}', 'suite', true);
  v_ms := extract(epoch from clock_timestamp() - v_t0) * 1000;
  raise warning '[025/34] revisao 2, 1000 linhas: sem empresa ida % ms / volta % ms; em 600 empresas com site ida % ms / volta % ms; por linha % / % ms, por empresa a mais % / % ms',
    round(v_msb0), round(v_msb), round(v_ms0), round(v_ms), round(v_msb0 / 1000, 2), round(v_msb / 1000, 2),
    round((v_ms0 - v_msb0) / 600, 2), round((v_ms - v_msb) / 600, 2);
  if jsonb_array_length(v_rows) <> 1000 or (v_j->>'aprovadas')::int <> 1000 or (v_j->>'iguais')::int <> 1000
     or (v_j->>'pendentes')::int <> 0
     or v_msb0 / 1000 >= 2 or v_msb / 1000 >= 2 or (v_ms0 - v_msb0) / 600 >= 3 or (v_ms - v_msb) / 600 >= 3 then
    raise exception 'FALHOU %: sem empresa ida % / volta % ms, com site ida % / volta % ms, %', v_caso, round(v_msb0), round(v_msb),
      round(v_ms0), round(v_ms), v_j - 'rejeitadas';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 35 a trava da aprovacao (review m4b) ============================
  v_caso := '35 voice_approve trava a conta e rele o cartao com for update ANTES de olhar o status; o update so pega rascunho';
  select prosrc into v_got from pg_proc where oid = 'public.ob_cx_voice_approve(uuid, uuid, text, boolean)'::regprocedure;
  if position('pg_advisory_xact_lock' in v_got) = 0
     or position('pg_advisory_xact_lock' in v_got) > position('if v_voz.status <> ''rascunho''' in v_got)
     or v_got !~ 'where id = p_voice_id for update'
     or v_got !~ 'where id = p_voice_id and status = ''rascunho'''
     or v_got !~ 'if v_n <> 1 then' then
    raise exception 'FALHOU %: a ordem da trava mudou', v_caso;
  end if;
  -- e o comportamento: cartao arquivado nao e aprovado (nem ressuscita)
  perform pg_temp._t25_expect(v_caso, pg_temp._t25_try(format('select public.ob_cx_voice_approve(%L, %L, %L, false)', v_v1, v_r, 'dona')), 'cartao_nao_e_rascunho');
  if (select status from public.ob_cx_voices where id = v_v1) <> 'arquivado' then raise exception 'FALHOU %: ressuscitou', v_caso; end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 025: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 025 (voz, copy e revisao 2): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
