-- =============================================================================
-- 035_ob_cx_receitas.test.sql - Tarefa 8.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- O CONTRATO DA SKILL `campanha-conexoes` CONTRA O BANCO, no molde da 034 do engajamento:
--   (1) cada RPC da tabela §0 de `receitas-conexoes.md` existe com a ASSINATURA citada (nomes e tipos);
--       a suite Node `036` prova que a lista `c_rpcs` daqui e a tabela da receita sao o MESMO conjunto;
--   (2) toda RPC que escreve simula por padrao (`p_dry_run boolean DEFAULT true`);
--   (3) cada bloco ```sql da receita EXECUTA COMO ESCRITO - estao aqui como literal `$rec$…$rec$`, e a `036`
--       prova que sao byte a byte os do arquivo (nos dois sentidos). Aqui so os placeholders `<…>` sao trocados
--       pelos valores da fixture. Nenhum bloco pode falhar por funcao, coluna ou parametro inexistente;
--   (4) as duas RPCs novas da 8.0: `ob_cx_activate` e `ob_cx_nao_contatar` (033/034, revistas no 037 - CX-73/74) -
--       recusas, `dry_run` sem escrita, os tres numeros da copy fixa, o texto de cada lead contra o aprovado
--       (inclusive paused_sender), a reconferencia, a gravacao, a RETOMADA depois de uma pausa (com um opt-out
--       sincronizado no meio - o defeito da v1), o link /in/ACoA..., a pessoa fora da rede e as outras campanhas.
--
-- >>> O QUE ESTA SUITE NAO ALCANCA: as quatro edges sao HTTP. Os corpos `{action,...}` da receita sao conferidos
-- >>> pela `036` contra o `index.ts` publicado de cada edge, nao daqui.
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta de teste
-- em li_senders, rodadas pela RPC, prefixo zzt35) e TERMINA SEMPRE EM `raise exception`: o placar sai na mensagem e
-- tudo volta atras. Nao remove linha nenhuma. Nenhuma chamada externa sai daqui. Rodar FORA de minuto par.
--
-- 21/10/2026 (tarefa 1.0 de prd-site-empresa-e-ofertas, 039c): o upsert do catalogo passou ao FORMATO 2. Mudaram a
-- linha dele em c_rpcs, o bloco do upsert em c_rec (o que a receita §2 vai trazer na 8.0) e os placeholders novos
-- (<setor da lista>, <MERCADO>, <funcionarios>, <perfil|empresa|site>, <forte|medio>), trocados por valores validos
-- ANTES da troca generica - um setor 'suite-035' seria recusado (setor_fora_da_lista). No review da 1.0 a receita
-- (§0/§1/§2) foi adiantada para o formato 2 e o bloco 3 (o catalogo) passou a listar as colunas novas: o elo byte a
-- byte da 036 voltou a fechar.
--
-- 26/10/2026 (tarefa 8.0 de prd-site-empresa-e-ofertas, plugin 0.7.1): a receita ganhou a leitura do site - as listas fechadas do
-- catalogo (setores e paises, §1), o kick que acorda a leitura dos sites depois do "sim", a RPC nova que religa a leitura parada
-- (`ob_cx_site_retomar`, 054) e o cancelamento do resto dela (`ob_cx_site_cancel`, 042b), os tres na §4. c_rpcs vai a 20, c_rec a 21
-- (os 4 blocos novos no FIM do array: os indices de antes nao mudam). O kick roda com o lease do worker TOMADO na fixture (volta
-- atras): ele devolve sem trabalho ou worker_em_voo e nunca le o Vault nem chama a rede. E o md5 do ob_tick em c_vivos e o de
-- hoje: mudou em 21/10 18:43 UTC pela frente do motor (`motor/ob_tick_trava_confere_selecao.sql`), nao por esta feature.
-- =============================================================================
do $suite$
declare
  c_total constant int := 20;

  -- >>> A TABELA §0 DA RECEITA (a 036 prova que e o mesmo conjunto, linha a linha)
  c_rpcs constant text[] := array[
    'ob_offers_luby_upsert(p_id text, p_name text, p_resolve text, p_setores text[], p_porte_minimo jsonb, p_cargos_decidem text[], p_cargos_influenciam text[], p_sinais jsonb, p_contraindicacoes text[], p_mercados text[], p_by text, p_dry_run boolean)',
    'ob_offers_luby_disable(p_id text, p_by text, p_dry_run boolean)',
    'ob_cx_round_create(p_account text, p_offer_id text, p_language text, p_budget_usd numeric, p_created_by text, p_cut_score integer, p_dry_run boolean)',
    'ob_cx_enrich_plan(p_round_id uuid)',
    'ob_cx_screen(p_round_id uuid, p_actor text, p_dry_run boolean)',
    'ob_cx_score_recut(p_round_id uuid, p_cut_score integer, p_actor text, p_dry_run boolean)',
    'ob_cx_voice_approve(p_voice_id uuid, p_round_id uuid, p_by text, p_dry_run boolean)',
    'ob_cx_voice_freeze(p_round_id uuid, p_actor text, p_dry_run boolean)',
    'ob_cx_build_campaign(p_round_id uuid, p_cadencia jsonb, p_nome text, p_actor text, p_dry_run boolean)',
    'ob_cx_status(p_round_id uuid)',
    'ob_cx_recheck(p_round_id uuid)',
    'ob_cx_sync_supressao(p_round_id uuid, p_actor text, p_dry_run boolean)',
    'ob_copy_fixa_status(p_campaign_id uuid)',
    'ob_cx_activate(p_round_id uuid, p_actor text, p_dry_run boolean)',
    'ob_cx_nao_contatar(p_round_id uuid, p_linkedin_url text, p_actor text, p_dry_run boolean)',
    'ob_cx_setores()',
    'ob_cx_mercados()',
    'ob_cx_site_kick(p_secret_name text)',
    'ob_cx_site_retomar(p_round_id uuid, p_actor text, p_dry_run boolean)',
    'ob_cx_site_cancel(p_round_id uuid, p_actor text, p_dry_run boolean)'];

  -- >>> OS BLOCOS ```sql DA RECEITA (menos o do Vault), byte a byte - a 036 confere
  c_rec text[] := array[
$rec$select round_id, conta, oferta, oferta_versao, language, phase, idade_da_fase, cut_score, campaign_id,
       itens, listado, sem_dado, suprimido, cortado, pontuado, aprovado, removido, copy_pronto, carregado,
       marcados_em_campanha, marcados_ja_respondeu, budget_usd, spent_usd, saldo_usd, acima_do_teto, runs_abertos
  from ob_cx_round_status
 where round_id = '<ROUND_ID>';$rec$,
$rec$select s.unipile_account_id, s.display_name, s.market, s.active, s.daily_message_cap,
       m.business_tz as fuso, m.hour_start as inicio, m.hour_end as fim, m.days_mon_fri as seg_a_sex,
       (select count(distinct c.id) from ob_campaign_senders cs join ob_campaigns c on c.id = cs.campaign_id
         where cs.linkedin_account_id = s.unipile_account_id and c.status = 'active') as campanhas_no_ar
  from li_senders s left join li_market_config m on m.market = s.market
 where s.active
 order by s.display_name;$rec$,
$rec$select id, name, version, active, resolve, setores, porte_minimo, cargos_decidem, cargos_influenciam,
       sinais_v2 as sinais, contraindicacoes, mercados, updated_by, updated_at
  from ob_offers_luby
 order by active desc, name;$rec$,
$rec$select s.round_id, s.conta, s.oferta, s.language, s.phase, s.idade_da_fase, s.created_by, s.created_at,
       c.status as status_campanha
  from ob_cx_round_status s left join ob_campaigns c on c.id = s.campaign_id
 where s.phase not in ('ativada', 'abortada')
    or (s.phase = 'ativada' and c.status = 'paused')
 order by s.created_at desc;$rec$,
$rec$select ob_offers_luby_upsert(
  p_id => '<id-minusculo-com-hifen>', p_name => '<nome>', p_resolve => '<o que resolve>',
  p_setores => array['<setor da lista>'], p_porte_minimo => '{"<MERCADO>": <funcionarios>}'::jsonb,
  p_cargos_decidem => array['<cargo que decide>'], p_cargos_influenciam => array['<cargo que influencia>'],
  p_sinais => '[{"texto": "<sinal>", "onde": "<perfil|empresa|site>", "peso": "<forte|medio>"}]'::jsonb,
  p_contraindicacoes => array['<contraindicação 1>'], p_mercados => array['<MERCADO>'],
  p_by => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_offers_luby_disable(p_id => '<id>', p_by => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_cx_round_create(
  p_account => '<unipile_account_id>', p_offer_id => '<id da oferta>', p_language => '<pt-BR|en-US>',
  p_budget_usd => null, p_created_by => '<quem pediu>', p_cut_score => null, p_dry_run => true);$rec$,
$rec$select ob_cx_screen(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_cx_score_recut(p_round_id => '<ROUND_ID>', p_cut_score => <0-100>, p_actor => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_cx_voice_approve(p_voice_id => '<VOICE_ID>', p_round_id => '<ROUND_ID>', p_by => '<dono da rede>', p_dry_run => true);$rec$,
$rec$select ob_cx_voice_freeze(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_cx_build_campaign(
  p_round_id => '<ROUND_ID>',
  p_cadencia => '{"toques": <N>, "intervalo_dias_uteis": <D>}'::jsonb,
  p_nome => '<nome da campanha>', p_actor => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_cx_status('<ROUND_ID>');
select ob_copy_fixa_status('<CAMPAIGN_ID>');$rec$,
$rec$select ob_cx_sync_supressao(p_round_id => '<ROUND_ID>', p_actor => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select ob_cx_activate(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true);$rec$,
$rec$UPDATE ob_campaigns SET status = 'paused' WHERE id = '<CAMPAIGN_ID>';$rec$,
$rec$select ob_cx_nao_contatar(p_round_id => '<ROUND_ID>', p_linkedin_url => '<link do perfil>', p_actor => '<quem pediu>', p_dry_run => true);$rec$,
$rec$select s.ordem, s.codigo, public.ob_cx_setor_legivel(s.codigo) as setor
  from unnest(public.ob_cx_setores()) with ordinality as s(codigo, ordem)
 order by s.ordem;
select m.key as codigo, public.ob_cx_pais_legivel(m.key) as pais
  from jsonb_each(public.ob_cx_mercados()) m
 order by 2;$rec$,
$rec$select public.ob_cx_site_kick();$rec$,
$rec$select ob_cx_site_retomar(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true);$rec$,
$rec$select ob_cx_site_cancel(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true);$rec$];

  -- o que cada bloco tem de dar NA FIXTURE (OK = executou; 22023 = recusa nomeada da propria RPC, que prova que
  -- nome e parametros resolveram). Qualquer outro SQLSTATE (42883 funcao/parametro, 42703 coluna, 42P01 tabela,
  -- 42601 sintaxe) reprova.
  c_esperado constant text[] := array['OK','OK','OK','OK','OK','OK','OK','fase_invalida','fase_invalida','cartao_inexistente',
                                      'fase_invalida','OK','OK','OK','OK','OK','OK',
                                      -- 8.0: as listas; o kick (sem trabalho / worker_em_voo); religar a rodada construida (fora de
                                      -- enriquecendo); cancelar o resto do site dela (sem job: zero cancelados)
                                      'OK','OK','fase_invalida','OK'];

  -- os corpos VIVOS que as RPCs da 8.0 leem (md5 de prosrc em 16/10, antes da 033): nenhum pode ter mudado.
  -- (o md5 de TODAS as funcoes fora de ob_cx_* deixou de servir: as 13:11 UTC entrou uma funcao de outra frente.)
  -- 8.0: o ob_tick e o de hoje (066a986c...; era c2445bab... ate 21/10 18:43 UTC, quando a frente do motor aplicou
  -- ob_tick_trava_confere_selecao - nao foi esta feature)
  c_vivos constant text[] := array[
    'ob_tick:066a986c4aecb2dc61daae7a534b951c', 'ob_load_campaign:1e0133f61a3a67a3afb3472302142fd0',
    'ob_copy_fixa_status:6dd89c83f7c7e73a58886f6a344df667', 'ob_is_suppressed:d2df93c8cba67ad8403b2879f73dac96',
    'ob_cx_recheck:5e60691810bcc4c28e2fa900dc92f66a', 'ob_cx_sync_supressao:71ef2d5d1f92bb9da17c4615954ccf6a',
    'ob_cx_build_campaign_exec:6a1262f5a269ed176fd2af9dfc1f90b9', 'ob_cx_status:cb9e2bf9ba67f600d6533b99f7eb6064'];

  v_ok    int := 0;
  v_caso  text;
  v_got   text;
  v_j     jsonb;
  v_s1    text;
  v_s2    text;
  v_n     int;
  v_i     int;
  v_sql   text;
  v_acc   text := 't-cx-suite-035a-' || replace(gen_random_uuid()::text, '-', '');
  v_r     uuid;    -- a rodada construida (2 pessoas)
  v_r2    uuid;    -- rodada parada em criada
  v_r3    uuid;    -- rodada em revisao2, NAO construida (o bloco 12 da receita simula nela de verdade)
  v_voz   uuid;
  v_live  timestamptz;
  v_outra uuid;
  v_seqo  uuid;
  v_lead  uuid;
  v_cid   uuid;
  v_pref  text;
  v_card  jsonb := '{"tom":"direta","tratamento":"você","abertura":"Oi","fechamento":"pergunta","tamanho":"curto","vocabulario":[],"evita":[],"exemplos_de_frase":[]}';
  v_t1    text := 'Oi Zuleica, tudo bem? Vi que você cuida da modernização na Zzt35; faz sentido conversar?';
  v_t2    text := 'Oi Zuleica, voltando aqui: faz sentido?';
begin
  -- ============================ helpers ============================
  create function pg_temp._t35_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  -- executa e DESFAZ sempre: 'OK' ou 'SQLSTATE|mensagem' (sem INTO: ha bloco com UPDATE e bloco com dois comandos)
  create function pg_temp._t35_desfaz(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    begin
      execute p_sql;
      raise exception 'T35_DESFAZ' using errcode = 'P0001';
    exception when others then
      get stacked diagnostics s = returned_sqlstate, m = message_text;
      if m = 'T35_DESFAZ' then return 'OK'; end if;
      return s || '|' || m;
    end;
  end $f$;

  -- muda alguma coisa, ativa simulando e DESFAZ: o que a ativacao respondeu depois da mudanca
  create function pg_temp._t35_ativa_com(p_mudanca text, p_round uuid) returns text
  language plpgsql as $f$
  declare v text; s text; m text;
  begin
    begin
      execute p_mudanca;
      v := public.ob_cx_activate(p_round, 'suite-035', true)::text;
      raise exception 'T35_DESFAZ' using errcode = 'P0001';
    exception when others then
      get stacked diagnostics s = returned_sqlstate, m = message_text;
      if m = 'T35_DESFAZ' then return 'OK|' || coalesce(v, ''); end if;
      return s || '|' || m;
    end;
  end $f$;

  create function pg_temp._t35_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' or p_got like 'OK|%' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  -- o estado que a ativacao e o nao_contatar podem tocar (so as linhas da fixture)
  create function pg_temp._t35_snap(p_round uuid, p_cid uuid) returns text
  language sql as $f$
    select md5(concat_ws('|',
      (select row(c.*)::text from public.ob_campaigns c where c.id = p_cid),
      (select row(r.*)::text from public.ob_cx_rounds r where r.id = p_round),
      (select count(*) from public.ob_cx_events where round_id = p_round),
      (select string_agg(coalesce(g.went_live_at::text, '-'), ',') from public.ob_campaign_registry g where g.campaign_id = p_cid),
      (select count(*) from public.ob_suppression where value like '%zzt35%'),
      (select string_agg(e.status, ',' order by e.id) from public.ob_enrollments e where e.campaign_id = p_cid),
      (select count(*) from public.ob_leads where linkedin_url like '%zzt35%' and do_not_contact)));
  $f$;

  create function pg_temp._t35_item(p_round uuid, p_acc text, p_pid text, p_t1 text, p_t2 text) returns void
  language plpgsql as $f$
  declare v_copy jsonb := jsonb_build_object('t1', p_t1, 't2', p_t2);
  begin
    insert into public.ob_cx_network (unipile_account_id, public_identifier, first_name, last_name, headline, public_profile_url, connected_at)
    values (p_acc, p_pid, 'Zuleica', upper(p_pid), 'CTO na Zzt35', 'https://www.linkedin.com/in/' || p_pid || '/', '2021-10-05T12:00:00Z')
    on conflict do nothing;
    insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug, location, experience, education, skills)
    values (p_pid, 'Chief Technology Officer', 'Zzt35 Sistemas', null, 'Curitiba, BR',
            jsonb_build_array(jsonb_build_object('cargo', 'CTO', 'empresa', 'Zzt35 Sistemas', 'inicio', '2020', 'fim', 'Present')), '[]', '["COBOL"]')
    on conflict (public_identifier) do nothing;
    insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa, copy, copy_md5, copy_aprovado_em)
    values (p_round, p_pid, 'copy_pronto', 80, 'CTO da Zzt35.', v_copy, public.ob_cx_copy_md5(v_copy), now());
  end $f$;

  -- ============================ fixture ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 035', 'br', true);
  v_r  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-035', null, false)->>'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-035', null, false)->>'round_id')::uuid;
  select copy_slug_prefix into v_pref from public.ob_cx_rounds where id = v_r;
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r;
  insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
  values (v_acc, 'aprovado', v_card, now(), 'suite-035');
  update public.ob_cx_rounds set voice_id = (select id from public.ob_cx_voices where unipile_account_id = v_acc and status = 'aprovado'),
                                 voice_snapshot = v_card, phase = 'voz' where id = v_r;
  update public.ob_cx_rounds set copy_toques = 2, copy_char_limit = 600, phase = 'copy' where id = v_r;
  perform pg_temp._t35_item(v_r, v_acc, 'zzt35-a', v_t1, v_t2);
  perform pg_temp._t35_item(v_r, v_acc, 'zzt35-b', v_t1, v_t2 || ' Abraço!');
  update public.ob_cx_rounds set phase = 'revisao2' where id = v_r;
  select id into v_voz from public.ob_cx_voices where unipile_account_id = v_acc and status = 'aprovado';
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-035', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r3;
  update public.ob_cx_rounds set voice_id = v_voz, voice_snapshot = v_card, phase = 'voz' where id = v_r3;
  update public.ob_cx_rounds set copy_toques = 2, copy_char_limit = 600, phase = 'copy' where id = v_r3;
  perform pg_temp._t35_item(v_r3, v_acc, 'zzt35-c', v_t1, v_t2);
  update public.ob_cx_rounds set phase = 'revisao2' where id = v_r3;
  -- 8.0: o lease do worker tomado (volta atras no fim): o kick do bloco da receita devolve sem_trabalho ou worker_em_voo, nunca
  -- le o Vault nem chama a rede
  -- m12 do review da 8.0: com uma leitura do site de verdade andando (lease valido), a suite NAO toma a linha global do worker
  -- (seguraria a claim e o release da edge viva por ~20 s): aborta antes, com o motivo
  if exists (select 1 from public.ob_cx_site_worker w where w.id = 1 and w.lease_ate > now()) then
    raise exception 'ABORTADA SEM RODAR: ha uma leitura do site em andamento (lease do worker valido ate %) - rode a 035 depois dela',
      (select w.lease_ate from public.ob_cx_site_worker w where w.id = 1);
  end if;
  update public.ob_cx_site_worker set worker_id = gen_random_uuid(), lease_ate = now() + interval '10 minutes' where id = 1;
  if not found then raise exception 'FIXTURE: sem a linha do worker da leitura do site'; end if;
  v_j := public.ob_cx_build_campaign(v_r, '{"toques":2,"intervalo_dias_uteis":4}'::jsonb, '[TESTE] zzt35 conexões', 'suite-035', false);
  v_cid := (v_j->>'campaign_id')::uuid;
  if v_cid is null or v_j->>'acao' <> 'construida' then
    raise exception 'FIXTURE: a construcao nao gravou: %', v_j;
  end if;

  -- ============================ 01 assinaturas ============================
  v_caso := '01 cada RPC da tabela §0 da receita existe com a assinatura citada (nomes e tipos)';
  foreach v_got in array c_rpcs loop
    select count(*) into v_n
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' = v_got;
    if v_n <> 1 then raise exception 'FALHOU %: % (achei %)', v_caso, v_got, v_n; end if;
  end loop;
  if cardinality(c_rpcs) <> 20 then raise exception 'FALHOU %: a lista tem % RPCs, esperava 20', v_caso, cardinality(c_rpcs); end if;
  v_ok := v_ok + 1;

  -- ============================ 02 dry_run padrao true ============================
  v_caso := '02 toda RPC da receita que tem p_dry_run simula por padrao (DEFAULT true)';
  v_n := 0;
  foreach v_got in array c_rpcs loop
    continue when v_got not like '%p_dry_run boolean)';
    v_n := v_n + 1;
    if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' = v_got
                      and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true') then
      raise exception 'FALHOU %: % nao simula por padrao', v_caso, v_got;
    end if;
  end loop;
  if v_n <> 13 then raise exception 'FALHOU %: % RPCs com p_dry_run, esperava 13', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 03 blindagem das duas novas ============================
  v_caso := '03 ob_cx_activate e ob_cx_nao_contatar: security definer, search_path fixo, lock_timeout, EXECUTE so service_role';
  for v_got in select unnest(array['ob_cx_activate', 'ob_cx_nao_contatar']) loop
    select count(*) into v_n
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = v_got and p.prosecdef
       and 'search_path=public, pg_temp' = any(p.proconfig) and 'lock_timeout=5s' = any(p.proconfig)
       and has_function_privilege('service_role', p.oid, 'EXECUTE')
       and not has_function_privilege('anon', p.oid, 'EXECUTE')
       and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
       and not exists (select 1 from aclexplode(p.proacl) a where a.grantee = 0);
    if v_n <> 1 then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 04 os blocos da receita executam como escritos ============================
  v_caso := '04 cada bloco sql da receita executa como escrito (so os placeholders trocados) e da o esperado';
  if cardinality(c_rec) <> cardinality(c_esperado) or cardinality(c_rec) <> 21 then
    raise exception 'FALHOU %: % blocos e % esperados', v_caso, cardinality(c_rec), cardinality(c_esperado);
  end if;
  for v_i in 1 .. cardinality(c_rec) loop
    v_sql := c_rec[v_i];
    -- a ordem importa: o <ROUND_ID> do recut e da aprovacao vai para a rodada parada em `criada` (recusa nomeada)
    v_sql := replace(v_sql, '<ROUND_ID>', case when v_i in (8, 9, 10, 11) then v_r2::text when v_i = 12 then v_r3::text else v_r::text end);
    v_sql := replace(v_sql, '<CAMPAIGN_ID>', v_cid::text);
    v_sql := replace(v_sql, '<VOICE_ID>', gen_random_uuid()::text);
    v_sql := replace(v_sql, '<id-minusculo-com-hifen>', 'zzt35-oferta-nova');
    v_sql := replace(v_sql, '<id>', 'modernizacao-de-legado');
    v_sql := replace(v_sql, '<unipile_account_id>', v_acc);
    v_sql := replace(v_sql, '<id da oferta>', 'modernizacao-de-legado');
    v_sql := replace(v_sql, '<pt-BR|en-US>', 'pt-BR');
    v_sql := replace(v_sql, '<0-100>', '70');
    v_sql := replace(v_sql, '<N>', '2');
    v_sql := replace(v_sql, '<D>', '4');
    v_sql := replace(v_sql, '<link do perfil>', 'https://www.linkedin.com/in/zzt35-a/');
    -- formato 2 do catalogo (039c): valores validos, antes da troca generica
    v_sql := replace(v_sql, '<setor da lista>', 'software_produto');
    v_sql := replace(v_sql, '<MERCADO>', 'BR');
    v_sql := replace(v_sql, '<funcionarios>', '200');
    v_sql := replace(v_sql, '<perfil|empresa|site>', 'perfil');
    v_sql := replace(v_sql, '<forte|medio>', 'forte');
    v_sql := regexp_replace(v_sql, '<[^<>]*>', 'suite-035', 'g');   -- os textos livres (<nome>, <quem pediu>, ...)
    v_got := pg_temp._t35_desfaz(v_sql);
    -- 8.0: o kick nao pode ter chamado a edge (o worker esta tomado na fixture)
    if v_sql like '%ob_cx_site_kick()%' and public.ob_cx_site_kick() ->> 'chamado' <> 'false' then
      raise exception 'FALHOU %: o kick chamaria a edge com o worker tomado', v_caso;
    end if;
    if c_esperado[v_i] = 'OK' and v_got not like 'OK%' then
      raise exception 'FALHOU %: bloco % deveria executar e deu %', v_caso, v_i, v_got;
    end if;
    if c_esperado[v_i] <> 'OK' and v_got not like '22023|' || c_esperado[v_i] || ':%' then
      raise exception 'FALHOU %: bloco % deveria dar % e deu %', v_caso, v_i, c_esperado[v_i], v_got;
    end if;
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 05 ativacao: recusas de entrada ============================
  v_caso := '05 ob_cx_activate: dry_run nulo, autor padrao/vazio ao gravar, rodada inexistente, fase errada';
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_activate(%L, %L, null)', v_r, 'x')), 'dry_run_nulo');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_activate(%L, p_dry_run => false)', v_r)), 'autor_obrigatorio');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_activate(%L, %L, false)', v_r, '  ')), 'autor_obrigatorio');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_activate(%L)', gen_random_uuid())), 'rodada_inexistente');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_activate(%L)', v_r2)), 'fase_invalida');
  v_ok := v_ok + 1;

  -- ============================ 06 ativacao simulada ============================
  v_caso := '06 ob_cx_activate em dry_run: os tres numeros certos, a reconferencia zerada, e NADA escrito';
  v_s1 := pg_temp._t35_snap(v_r, v_cid);
  v_j := public.ob_cx_activate(v_r);
  v_s2 := pg_temp._t35_snap(v_r, v_cid);
  if v_s1 <> v_s2 then raise exception 'FALHOU %: o dry_run escreveu', v_caso; end if;
  if v_j->>'acao' <> 'simulada' or (v_j->>'dry_run')::boolean is not true or (v_j->>'retomada')::boolean
     or (v_j->>'pessoas_que_ainda_recebem')::int <> 2
     or (v_j->'copia_fixa'->>'passos_template')::int <> 2
     or (v_j->'copia_fixa'->>'bloqueia')::int <> 0
     or v_j->'copia_fixa'->'tokens' <> jsonb_build_array(v_pref || '_t1', v_pref || '_t2')
     or (v_j->'copia_fixa'->>'leads_em_voo')::int <> 2
     or (v_j->'reconferencia'->>'a_parar')::int <> 0
     or v_j->>'status_campanha' <> 'paused' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07-09 a copy fixa quebrada de tres jeitos ============================
  v_caso := '07 sem content.prompt_id num toque (C2): passos_template cai e a ativacao recusa';
  v_got := pg_temp._t35_ativa_com(format(
    'update public.ob_steps s set content = s.content - ''prompt_id'' from public.ob_sequences q '
    'where q.id = s.sequence_id and q.campaign_id = %L and s.content->>''prompt_id'' = %L', v_cid, v_pref || '_t2'), v_r);
  perform pg_temp._t35_expect(v_caso, v_got, 'copia_fixa_nao_confere');
  if v_got not like '%passos_template=1 (esperado 2)%' then raise exception 'FALHOU %: motivo errado: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  v_caso := '08 hifen no corpo do template (C1): o token some e a ativacao recusa';
  v_got := pg_temp._t35_ativa_com(format(
    'update public.prompt_configs set template_message = %L where prompt_id = %L', '{cx-' || substr(v_pref, 3) || '_t1}', v_pref || '_t1'), v_r);
  perform pg_temp._t35_expect(v_caso, v_got, 'copia_fixa_nao_confere');
  if v_got not like '%copy_fixa=false tokens=[]%' then raise exception 'FALHOU %: motivo errado: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  v_caso := '09 limite abaixo do maior texto: bloqueia > 0 e a ativacao recusa';
  v_got := pg_temp._t35_ativa_com(format(
    'update public.prompt_configs set msg_char_limit = 10 where prompt_id = %L', v_pref || '_t1'), v_r);
  perform pg_temp._t35_expect(v_caso, v_got, 'copia_fixa_nao_confere');
  if v_got not like '%bloqueia=%' then raise exception 'FALHOU %: motivo errado: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 10 as outras recusas ============================
  v_caso := '10 conta inativa, campanha fora de paused, rascunho de envio ja existente, ninguem em andamento';
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'update public.li_senders set active = false where unipile_account_id = %L', v_acc), v_r), 'conta_inativa');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'update public.ob_campaigns set status = ''archived'' where id = %L', v_cid), v_r), 'campanha_nao_pausada');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'insert into public.li_outbox (ob_enrollment_id) select id from public.ob_enrollments where campaign_id = %L limit 1', v_cid), v_r), 'ja_tem_envio');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'update public.ob_enrollments set status = ''completed'' where campaign_id = %L', v_cid), v_r), 'ninguem_para_enviar');
  v_ok := v_ok + 1;

  -- ============================ 11 nao_contatar: recusas e dry_run ============================
  v_caso := '11 ob_cx_nao_contatar: recusas nomeadas e dry_run sem escrita';
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_nao_contatar(%L, %L, %L, null)', v_r, 'https://www.linkedin.com/in/zzt35-a/', 'x')), 'dry_run_nulo');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_nao_contatar(%L, %L, p_dry_run => false)', v_r, 'https://www.linkedin.com/in/zzt35-a/')), 'autor_obrigatorio');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_nao_contatar(%L, %L)', gen_random_uuid(), 'https://www.linkedin.com/in/zzt35-a/')), 'rodada_inexistente');
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_nao_contatar(%L, %L)', v_r, 'https://www.linkedin.com/company/zzt35/')), 'url_invalida');
  v_s1 := pg_temp._t35_snap(v_r, v_cid);
  v_j := public.ob_cx_nao_contatar(v_r, 'http://linkedin.com/in/ZZT35-A?x=1');
  v_s2 := pg_temp._t35_snap(v_r, v_cid);
  if v_s1 <> v_s2 then raise exception 'FALHOU %: o dry_run escreveu', v_caso; end if;
  if v_j->>'acao' <> 'simulado' or not (v_j->>'na_rodada')::boolean or not (v_j->>'conexao_da_conta')::boolean
     or v_j->>'status_item' <> 'carregado' or (v_j->>'matriculas_em_andamento')::int <> 1 or v_j->>'proximo' not like 'sincronizar%' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 12 o pedido que chega depois da montagem trava a ativacao ============================
  v_caso := '12 nao_contatar gravado depois da montagem: a reconferencia acusa e a ativacao recusa (CX-70 + CX-74)';
  v_got := pg_temp._t35_ativa_com(format(
    'select public.ob_cx_nao_contatar(%L, %L, %L, false)', v_r, 'https://linkedin.com/in/zzt35-b', 'suite-035'), v_r);
  perform pg_temp._t35_expect(v_caso, v_got, 'reconferencia_pendente');
  v_ok := v_ok + 1;

  -- ============================ 17 o texto de cada lead contra o aprovado (m5) ============================
  v_caso := '17 texto do lead diferente do aprovado: texto_divergente - inclusive em quem esta paused_sender';
  select l.id into v_lead from public.ob_leads l join public.ob_cx_round_items it on it.lead_id = l.id
   where it.round_id = v_r and it.public_identifier = 'zzt35-a';
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'update public.ob_leads set variables = jsonb_set(variables, %L, to_jsonb(%L::text)) where id = %L',
    '{' || v_pref || '_t1}', v_t1 || ' (mexido)', v_lead), v_r), 'texto_divergente');
  -- paused_sender: o ob_copy_fixa_status nao confere essa pessoa; a ativacao tem de conferir
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'update public.ob_enrollments set status = ''paused_sender'' where lead_id = %L; '
    'update public.ob_leads set variables = jsonb_set(variables, %L, to_jsonb(%L::text)) where id = %L',
    v_lead, '{' || v_pref || '_t2}', 'outro', v_lead), v_r), 'texto_divergente');
  v_ok := v_ok + 1;

  -- ============================ 13 ativar de verdade ============================
  v_caso := '13 ob_cx_activate gravando: campanha active, went_live_at, rodada ativada, evento so com numeros; depois ja_ativada';
  v_j := public.ob_cx_activate(v_r, 'suite-035 (sim no teste)', false);
  if v_j->>'acao' <> 'ativada' or (v_j->>'dry_run')::boolean is not false then raise exception 'FALHOU %: %', v_caso, v_j; end if;
  if (select status from public.ob_campaigns where id = v_cid) <> 'active' then raise exception 'FALHOU %: campanha nao ativa', v_caso; end if;
  if (select went_live_at from public.ob_campaign_registry where campaign_id = v_cid) is null then raise exception 'FALHOU %: sem went_live_at', v_caso; end if;
  if (select phase from public.ob_cx_rounds where id = v_r) <> 'ativada' then raise exception 'FALHOU %: fase nao andou', v_caso; end if;
  select count(*) into v_n from public.ob_cx_events
   where round_id = v_r and event_type = 'campanha_ativada' and phase = 'ativada' and actor = 'suite-035 (sim no teste)'
     and data ?& array['campaign_id', 'retomada', 'pessoas_que_ainda_recebem', 'copia_fixa', 'reconferencia']
     and (select count(*) from jsonb_object_keys(data)) = 5;
  if v_n <> 1 then raise exception 'FALHOU %: evento (achei %)', v_caso, v_n; end if;
  if public.ob_cx_activate(v_r, 'suite-035', false)->>'acao' <> 'ja_ativada'
     or public.ob_cx_activate(v_r)->>'acao' <> 'ja_ativada' then
    raise exception 'FALHOU %: segunda chamada nao deu ja_ativada', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 nao_contatar gravando ============================
  v_caso := '14 ob_cx_nao_contatar gravando: UMA linha com a URL da REDE, evento sem nome nem URL, e ja_registrado na 2a';
  select count(*) into v_n from public.ob_suppression where value like '%zzt35%';
  v_j := public.ob_cx_nao_contatar(v_r, 'http://linkedin.com/in/ZZT35-A?x=1', 'suite-035', false);
  if v_j->>'acao' <> 'registrado' then raise exception 'FALHOU %: %', v_caso, v_j; end if;
  if (select count(*) from public.ob_suppression where value like '%zzt35%') <> v_n + 1
     or not exists (select 1 from public.ob_suppression where type = 'linkedin_url' and reason = 'manual'
                     and value = 'https://www.linkedin.com/in/zzt35-a/') then
    raise exception 'FALHOU %: a linha nao e a da rede', v_caso;
  end if;
  if exists (select 1 from public.ob_cx_events where round_id = v_r and event_type = 'nao_contatar_registrado'
              and (data::text ilike '%zzt35%' or data::text ilike '%zuleica%' or data::text ilike '%linkedin%')) then
    raise exception 'FALHOU %: o evento leva nome ou URL', v_caso;
  end if;
  v_j := public.ob_cx_nao_contatar(v_r, 'https://www.linkedin.com/in/zzt35-a', 'suite-035', false);
  if v_j->>'acao' <> 'ja_registrado' or (select count(*) from public.ob_suppression where value like '%zzt35%') <> v_n + 1 then
    raise exception 'FALHOU %: a 2a chamada gravou de novo: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 a cadeia ate parar a matricula ============================
  v_caso := '15 depois do nao_contatar, a sincronizacao marca o lead proprio (o que a skill roda em seguida)';
  v_j := public.ob_cx_sync_supressao(v_r, 'suite-035', false);
  if not exists (select 1 from public.ob_leads l join public.ob_cx_round_items it on it.lead_id = l.id
                  where it.round_id = v_r and it.public_identifier = 'zzt35-a' and l.do_not_contact) then
    raise exception 'FALHOU %: o lead proprio nao ficou do_not_contact: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 18 a retomada depois de uma pausa (M1) ============================
  v_caso := '18 pausada depois de ir ao ar: volta por ob_cx_activate, reconferindo - mesmo com um opt-out sincronizado no meio';
  select went_live_at into v_live from public.ob_campaign_registry where campaign_id = v_cid;
  update public.ob_campaigns set status = 'paused' where id = v_cid;   -- o gesto de emergencia
  -- zzt35-a esta do_not_contact (15) e a matricula dela segue active (o tick nao processa pausada): a v1 recusava aqui
  v_j := public.ob_cx_activate(v_r);
  if v_j->>'acao' <> 'simulada' or not (v_j->>'retomada')::boolean or (v_j->>'pessoas_que_ainda_recebem')::int <> 1 then
    raise exception 'FALHOU %: simulacao da retomada: %', v_caso, v_j;
  end if;
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_ativa_com(format(
    'update public.prompt_configs set msg_char_limit = 10 where prompt_id = %L', v_pref || '_t1'), v_r), 'copia_fixa_nao_confere');
  v_j := public.ob_cx_activate(v_r, 'suite-035 (sim no teste)', false);
  if v_j->>'acao' <> 'retomada' or (select status from public.ob_campaigns where id = v_cid) <> 'active'
     or (select went_live_at from public.ob_campaign_registry where campaign_id = v_cid) is distinct from v_live
     or (select phase from public.ob_cx_rounds where id = v_r) <> 'ativada'
     or not exists (select 1 from public.ob_cx_events where round_id = v_r and event_type = 'campanha_retomada') then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  if public.ob_cx_activate(v_r)->>'acao' <> 'ja_ativada' then raise exception 'FALHOU %: no ar nao deu ja_ativada', v_caso; end if;
  update public.ob_campaigns set status = 'archived' where id = v_cid;
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_activate(%L)', v_r)), 'campanha_nao_pausada');
  update public.ob_campaigns set status = 'active' where id = v_cid;
  v_ok := v_ok + 1;

  -- ============================ 19 o link /in/ACoA... e quem nao esta na rede (M2) ============================
  v_caso := '19 nao_contatar: link de member_id de uma conexao casa; de quem nao e conexao recusa; fora da rede vem com aviso';
  update public.ob_cx_network set member_id = 'ACoAAZzt35Bmembroxxxxxxxxxxxxxxx' where unipile_account_id = v_acc and public_identifier = 'zzt35-b';
  v_j := public.ob_cx_nao_contatar(v_r, 'https://www.linkedin.com/in/ACoAAZzt35Bmembroxxxxxxxxxxxxxxx');
  if not (v_j->>'conexao_da_conta')::boolean or not (v_j->>'na_rodada')::boolean or v_j->>'aviso' is not null
     or v_j->>'status_item' <> 'carregado' then
    raise exception 'FALHOU %: member_id: %', v_caso, v_j;
  end if;
  perform pg_temp._t35_expect(v_caso, pg_temp._t35_try(format('select public.ob_cx_nao_contatar(%L, %L)', v_r,
    'https://www.linkedin.com/in/ACoAAZzt35Xdesconhecidoxxxxxxxxxx')), 'url_de_membro');
  v_j := public.ob_cx_nao_contatar(v_r, 'https://www.linkedin.com/in/zzt35-fora-da-rede/');
  if (v_j->>'conexao_da_conta')::boolean or (v_j->>'na_rodada')::boolean or v_j->>'acao' <> 'simulado'
     or v_j->>'aviso' <> 'pessoa_nao_encontrada' then
    raise exception 'FALHOU %: fora da rede: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 20 as rodadas a sincronizar e as outras campanhas (M2/m6) ============================
  v_caso := '20 nao_contatar devolve as rodadas da conta com matricula da pessoa e as campanhas do motor que a linha NAO para';
  insert into public.ob_campaigns (name, status) values ('[TESTE] zzt35 outra (e-mail)', 'paused') returning id into v_outra;
  insert into public.ob_sequences (campaign_id) values (v_outra) returning id into v_seqo;
  insert into public.ob_steps (sequence_id, sort_order, type) values (v_seqo, 0, 'end');
  insert into public.ob_leads (first_name, linkedin_url, email) values ('Zzt35 lista', 'http://linkedin.com/in/zzt35-b', 'zzt35-b@zzt35.example')
  returning id into v_lead;
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values (v_lead, v_outra, v_seqo, 'active');
  v_j := public.ob_cx_nao_contatar(v_r, 'https://www.linkedin.com/in/zzt35-b/');
  if v_j->'rodadas_a_sincronizar' <> jsonb_build_array(v_r) or (v_j->>'matriculas_em_andamento')::int <> 1
     or jsonb_array_length(v_j->'outras_campanhas') <> 1 or v_j->'outras_campanhas'->0->>'campaign_id' <> v_outra::text then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 16 nada vivo mudou ============================
  v_caso := '16 nada vivo mudou: os corpos que a 8.0 le seguem com o md5 de antes, e ninguem fora da feature chama as novas';
  foreach v_got in array c_vivos loop
    if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname = split_part(v_got, ':', 1) and md5(p.prosrc) = split_part(v_got, ':', 2)) then
      raise exception 'FALHOU %: % mudou', v_caso, split_part(v_got, ':', 1);
    end if;
  end loop;
  select count(*) into v_n
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname not like 'ob\_cx\_%'
     and (p.prosrc like '%ob_cx_activate%' or p.prosrc like '%ob_cx_nao_contatar%' or p.prosrc like '%ob_cx_site_retomar%');
  v_n := v_n + (select count(*) from cron.job where command like '%ob_cx_activate%' or command like '%ob_cx_nao_contatar%'
                                                 or command like '%ob_cx_site_retomar%');
  if v_n <> 0 then raise exception 'FALHOU %: % chamador(es) fora da feature', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  raise exception 'PLACAR 035 %/% - suite encerrada com rollback (nada fica gravado)', v_ok, c_total;
end $suite$;
