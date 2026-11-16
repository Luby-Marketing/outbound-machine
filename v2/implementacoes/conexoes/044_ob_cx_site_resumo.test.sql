-- =============================================================================
-- 044_ob_cx_site_resumo.test.sql - Tarefa 4.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite do que a 4.0 pos no banco: o prompt ob_cx_site_deep_v1 (044), o validador do resumo, o prefixo e a chave do
-- Storage, a pagina de equipe, os dois CHECKs e a lista da purga (044b), e o apply v5 (044c: o resumo validado, o
-- storage_prefix da leitura, o deep terminado reaberto pela home relida). Com o tratamento do review (044d): o
-- descartados.aderencias (m1), a pagina de equipe mais larga (m2) e o kick que chama a edge so para purgar (M2, caso 12).
--
-- O BLOCO CASOS_RESUMO e lido TAMBEM pela suite Node 043 (o porte do validador que confere o que a edge monta): os
-- mesmos casos, os mesmos codigos. Cada caso: (nome, patch, remover, esperado). O resumo do caso e (R0 || patch) -
-- remover; patch que nao e objeto E o resumo. esperado null = valido. __301__ vira um trecho de 301 caracteres e
-- __241__ um motivo de 241 (nas duas suites).
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta
-- t-cx-suite-044-*, empresas zzt44*, rodadas da oferta modernizacao-de-legado; objetos FALSOS em storage.objects, so
-- linhas - nada sobe ao Storage) e TERMINA SEMPRE EM `raise exception`: o placar sai na mensagem e tudo volta atras.
-- Escopada a fixture (p_rounds); o lease do worker vivo e tomado dentro da transacao (volta atras), como na 040/042.
-- Nao remove linha nenhuma. Nao toca no Vault. now() e o relogio da transacao (constante): a leitura "de antes" e
-- simulada mudando o carimbo.
-- =============================================================================
do $suite$
declare
  c_total constant int := 12;
  -- corpos vivos = arquivos 044b (as funcoes novas), 044c (apply v5) e 044d (o tratamento do review: equipe, validador v2,
  -- kick v3); o has_work NAO mudou na 4.0 (041d). 5.0 (21-22/10): o apply e a v7 (045c = a v6 da 045b, a rede do RF-14, +
  -- o sem_tempo sem custo; o resto do corpo e a v5 da 044c; desde o review da 5.0, a v8 da 045d) e o has_work o da 045
  -- (as homes que faltam); o prompt = arquivo 044
  c_md5 constant text[] := array[
    'ob_cx_site_apply:64311daef783955e251e78bbc5b2a407', 'ob_cx_site_url_de_equipe:8f3a51c0d8f5a249735ee888c79e1e04',
    'ob_cx_site_prefixo:3da204236777934a5a7b6849f33f2313', 'ob_cx_site_chave:e050fed6735369eafe8976dc6c355bfd',
    'ob_cx_site_resumo_erro:772163cd6e83513cbb4e8e03b8eb57fd', 'ob_cx_site_resumo_ok:1b60c74f47f51283c7e6512e7b619237',
    'ob_cx_site_purga_lista:11bd2fb9e6357815efa7fa1010ca990c', 'ob_cx_site_kick:f6c63aa2887b2f017cd7c94faf43fa87',
    'ob_cx_site_has_work:688038f2dfa1d42a029c210873c2507f'];
  c_md5_prompt constant text := '4a3d14263df76124724316a05dcadeef';
  -- R0: um resumo valido (a base dos casos; a 043 le esta linha)
  v_r0 jsonb := '{"versao":1,"ofertas":[{"oferta_id":"modernizacao-de-legado","versao_oferta":3,"aderencia":"alta","motivo":"Opera um core proprio desde 1985.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]},{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[]}],"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"}],"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2}],"descartados":{"evidencias":0,"ganchos":0}}';
  -- D0: a decisao valida da 042 (o resumo so existe com decisao)
  v_d0 jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"publico":null,"potencial_cliente":{"valor":"sim","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  c_custo constant text := '[{"fonte":"crawl4ai_scrape","creditos":0.5,"paginas":1,"ok":true},{"fonte":"crawl4ai_batch","creditos":1.5,"paginas":3,"ok":true},{"fonte":"openrouter_site_deep","cost_usd":0.0312,"modelo":"anthropic/claude-sonnet-5.5","ok":true,"tokens_entrada":11000,"tokens_saida":1200,"tokens_raciocinio":300}]';
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_n      int;
  v_txt    text;
  v_h1     text;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_worker uuid := gen_random_uuid();
  v_r1 uuid; v_r2 uuid;
  v_rounds uuid[];
  v_job    uuid; v_cl uuid; v_jd uuid; v_cld uuid;
  v_lido   text;
  v_c      record;
  v_res    jsonb;
  v_bad    text := '';
  v_pref   text;
  v_lista  text[];
  v_esper  text[];
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t44_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t44_chk(p_sql text) returns text
  language plpgsql as $f$
  declare s text; c text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, c = constraint_name;
    return s || '|' || coalesce(c, '');
  end $f$;

  create temporary table _t44_casos (nome text primary key, patch jsonb not null, remover text, esperado text) on commit drop;
  create temporary table _t44_emp (letra text primary key, slug text not null) on commit drop;
  create function pg_temp._t44_s(p text) returns text language sql as $f$ select slug from pg_temp._t44_emp where letra = p $f$;
  create function pg_temp._t44_apply(p_job uuid, p_cl uuid, p_res jsonb, p_custo text) returns text
  language sql as $f$
    select format('select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, %L::jsonb, ''suite-044'', false)',
                  p_job, p_cl, p_res, p_custo)
  $f$;

  -- ============================ os casos do validador (a 043 le este bloco) ============================
  -- CASOS_RESUMO
  insert into _t44_casos values
    ('01 valido', '{}', null, null),
    ('02 resumo que nao e objeto', '[]', null, 'resumo_nao_e_objeto'),
    ('03 chave desconhecida (texto de pagina nao entra)', '{"markdown":"a pagina inteira"}', null, 'chave_desconhecida:markdown'),
    ('04 chave faltando', '{}', 'ganchos', 'chave_faltando:ganchos'),
    ('05 versao', '{"versao":2}', null, 'versao_invalida'),
    ('06 sem paginas', '{"paginas":[]}', null, 'paginas_invalida'),
    ('07 pagina com chave a mais', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1,"texto":"x"},{"url":"https://www.x.com.br/servicos","nivel":2}]}', null, 'pagina_invalida'),
    ('08 nivel 5', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":5}]}', null, 'pagina_invalida'),
    ('09 nivel em texto', '{"paginas":[{"url":"https://www.x.com.br/","nivel":"1"},{"url":"https://www.x.com.br/servicos","nivel":2}]}', null, 'pagina_invalida'),
    ('10 pagina ftp', '{"paginas":[{"url":"ftp://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2}]}', null, 'url_invalida'),
    ('11 pagina de equipe', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/sobre/nossa-equipe","nivel":3}]}', null, 'pagina_de_equipe'),
    ('12 pagina de lideranca codificada', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/Lideran%C3%A7a/","nivel":2}]}', null, 'pagina_de_equipe'),
    ('13 pagina repetida', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/servicos","nivel":3}]}', null, 'pagina_repetida'),
    ('14 sem ofertas', '{"ofertas":[]}', null, 'ofertas_invalida'),
    ('15 oferta com chave a mais', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[],"nota":70}]}', null, 'oferta_invalida'),
    ('16 oferta_id fora do formato', '{"ofertas":[{"oferta_id":"Agentes de IA","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[]}]}', null, 'oferta_id_invalido'),
    ('17 versao da oferta zero', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":0,"aderencia":null,"motivo":null,"evidencias":[]}]}', null, 'versao_oferta_invalida'),
    ('18 aderencia fora da lista', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"total","motivo":"Atende milhoes de segurados.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]}]}', null, 'aderencia_invalida'),
    ('19 motivo longo', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"__241__","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]}]}', null, 'motivo_invalido'),
    ('20 quatro evidencias', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"Atende milhoes de segurados.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"},{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"},{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"},{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]}]}', null, 'evidencias_invalida'),
    ('21 evidencia com chave a mais', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"Atende milhoes de segurados.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos","pagina":"x"}]}]}', null, 'evidencia_invalida'),
    ('22 sem aderencia com motivo', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":"Atende milhoes de segurados.","evidencias":[]}]}', null, 'lastro_sem_aderencia'),
    ('23 aderencia sem evidencia', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"Atende milhoes de segurados.","evidencias":[]}]}', null, 'aderencia_sem_lastro'),
    ('24 aderencia sem motivo', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"media","motivo":null,"evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]}]}', null, 'aderencia_sem_lastro'),
    ('25 oferta repetida', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[]},{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[]}]}', null, 'oferta_repetida'),
    ('26 seis ganchos', '{"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"},{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"},{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"},{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"},{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"},{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"}]}', null, 'ganchos_invalida'),
    ('27 gancho sem url', '{"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026"}]}', null, 'gancho_invalido'),
    ('28 fato curto', '{"ganchos":[{"fato":"Lancou","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"}]}', null, 'fato_invalido'),
    ('29 trecho curto no gancho', '{"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancou","url":"https://www.x.com.br/servicos"}]}', null, 'trecho_invalido'),
    ('30 trecho longo na evidencia da oferta', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"Atende milhoes de segurados.","evidencias":[{"trecho":"__301__","url":"https://www.x.com.br/servicos"}]}]}', null, 'trecho_invalido'),
    ('31 url do gancho sem esquema', '{"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"www.x.com.br/servicos"}]}', null, 'url_invalida'),
    ('32 gancho de pagina nao lida', '{"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/outra"}]}', null, 'url_fora_das_paginas'),
    ('33 evidencia de pagina nao lida', '{"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"Atende milhoes de segurados.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/blog"}]}]}', null, 'url_fora_das_paginas'),
    ('34 descartados com chave a mais', '{"descartados":{"evidencias":0,"ganchos":0,"paginas":1}}', null, 'descartados_invalido'),
    ('35 descartados negativo', '{"descartados":{"evidencias":-1,"ganchos":0}}', null, 'descartados_invalido'),
    ('36 sem ganchos com oferta conferida', '{"ganchos":[]}', null, null),
    ('37 nivel 4 e aderencia nenhuma', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":4}],"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"nenhuma","motivo":"Vende chatbot proprio.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]}]}', null, null),
    ('38 timeline nao e pagina de equipe', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/timeline","nivel":2}]}', null, null),
    ('39 descartados com aderencias', '{"descartados":{"evidencias":0,"ganchos":0,"aderencias":2}}', null, null),
    ('40 aderencias negativo', '{"descartados":{"evidencias":0,"ganchos":0,"aderencias":-1}}', null, 'descartados_invalido'),
    ('41 descartados vazio', '{"descartados":{}}', null, 'descartados_invalido'),
    ('42 pagina de governanca', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/governanca-corporativa","nivel":2}]}', null, 'pagina_de_equipe'),
    ('43 corpo clinico codificado', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/corpo-cl%C3%ADnico/","nivel":2}]}', null, 'pagina_de_equipe'),
    ('44 quem somos nao e equipe', '{"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2},{"url":"https://www.x.com.br/quem-somos","nivel":2}]}', null, null);
  -- FIM_CASOS_RESUMO

  -- ============================ 01 os casos do validador ============================
  v_caso := '01 validador do resumo: os 44 casos (a mesma lista da 043) - o codigo do primeiro problema, e o _ok coerente';
  for v_c in select * from _t44_casos order by nome loop
    v_c.patch := replace(replace(v_c.patch::text, '__301__', repeat('x', 301)), '__241__', repeat('y', 241))::jsonb;
    v_res := case when jsonb_typeof(v_c.patch) = 'object' then (v_r0 || v_c.patch) - coalesce(v_c.remover, '') else v_c.patch end;
    v_got := public.ob_cx_site_resumo_erro(v_res);
    if v_got is distinct from v_c.esperado or public.ob_cx_site_resumo_ok(v_res) is distinct from (v_c.esperado is null) then
      v_bad := v_bad || format(' [%s: veio %s]', v_c.nome, coalesce(v_got, 'NULL'));
    end if;
  end loop;
  if v_bad <> '' or (select count(*) from _t44_casos) <> 44 or public.ob_cx_site_resumo_erro(null) <> 'resumo_nao_e_objeto'
     or public.ob_cx_site_resumo_erro(jsonb_set(v_r0, '{paginas}', (select jsonb_agg(jsonb_build_object('url', 'https://www.x.com.br/p' || g, 'nivel', 2))
                                                                     from generate_series(1, 21) g))) <> 'paginas_invalida' then
    raise exception 'FALHOU %:%', v_caso, v_bad;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 o prompt ============================
  v_caso := '02 prompt ob_cx_site_deep_v1 = arquivo 044, com os 4 marcadores; Sonnet 5.5 ativo (a temperatura e ignorada pela edge)';
  select md5(p.prompt), p.prompt into v_h1, v_txt from public.prompts p where p.id = 'ob_cx_site_deep_v1';
  if v_h1 is distinct from c_md5_prompt
     or v_txt not like '%{{ofertas}}%' or v_txt not like '%{{cadastro}}%' or v_txt not like '%{{url}}%' or v_txt not like '%{{paginas}}%'
     or not exists (select 1 from public.prompt_configs c where c.prompt_id = 'ob_cx_site_deep_v1' and c.active
                      and c.llm_model = 'anthropic/claude-sonnet-5.5' and c.mode = 'ai') then
    raise exception 'FALHOU %: md5 %', v_caso, v_h1;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 prefixo, chave, pagina de equipe ============================
  v_caso := '03 ob_cx_site_prefixo = o carimbo da edge (UTC, ate o milissegundo, truncado); a chave troca % por !; pagina de equipe';
  if public.ob_cx_site_prefixo('kev-seguros', '2026-10-21 09:01:46.238555+00') <> 'kev-seguros/20261021T090146238Z/'
     or public.ob_cx_site_prefixo('x', '2026-10-21 06:01:46.999999-03') <> 'x/20261021T090146999Z/'
     or public.ob_cx_site_prefixo('x', '2026-10-21 09:01:46+00') <> 'x/20261021T090146000Z/'
     or public.ob_cx_site_chave('sicoob-cr%c3%a9dito/20261021T090146238Z/1.md') <> 'sicoob-cr!c3!a9dito/20261021T090146238Z/1.md'
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/nossa-equipe/')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com/about/leadership')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com/team')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/S%C3%B3cios')
     or public.ob_cx_site_url_de_equipe('https://www.x.com.br/servicos')
     or public.ob_cx_site_url_de_equipe('https://www.x.com.br/timeline')
     or public.ob_cx_site_url_de_equipe('https://www.x.com.br/dashboard')
     or public.ob_cx_site_url_de_equipe('https://www.team.com.br/servicos')
     -- 044d (m2 do review): governanca, conselho, RI/administracao, medicos; "quem somos" e "sobre" sao lidos; o falso
     -- positivo de produto (/time-tracking) e aceito de proposito
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/governanca-corporativa')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/Governan%C3%A7a')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/conselho-de-administracao')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/investidores/administracao')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com.br/nossos-medicos')
     or not public.ob_cx_site_url_de_equipe('https://www.x.com/time-tracking')
     or public.ob_cx_site_url_de_equipe('https://www.x.com.br/quem-somos')
     or public.ob_cx_site_url_de_equipe('https://www.x.com.br/sobre/nossa-historia') then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-044-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 044', 'br', true);
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-044', null, false) ->> 'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-044', null, false) ->> 'round_id')::uuid;
  v_rounds := array[v_r1, v_r2];
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = any (v_rounds);
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  select r, 'enriquecendo', 'enriquecimento_autorizado', 'suite-044', '{}'::jsonb from unnest(v_rounds) r;
  update public.ob_cx_site_worker set worker_id = null, lease_ate = null where round_id = any (v_rounds);
  insert into pg_temp._t44_emp (letra, slug) select l, 'zzt44' || v_tag || '-' || l from unnest(array['a','b','c','d','e','f','g','i','j']) l;
  insert into pg_temp._t44_emp (letra, slug) values ('h', 'zzt44' || v_tag || '-cr%c3%a9dito');
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count, hq_location, website)
  select slug, 'https://www.linkedin.com/company/' || slug, 'Empresa ' || upper(letra), 'Insurance', 500, 'Brazil',
         'https://' || letra || '.example.com/'
    from pg_temp._t44_emp;
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, created_at)
  select v_r1, pg_temp._t44_s(l), 'home', now() - make_interval(secs => 100 - o)
    from unnest(array['a','b','c']) with ordinality u(l, o);

  -- ============================ 04 os CHECKs isolados ============================
  v_caso := '04 CHECKs: resumo fora do contrato (ob_cx_sites_resumo_conteudo_check); storage_prefix sem resumo ou de OUTRA '
         || 'leitura (ob_cx_sites_storage_prefix_leitura_check); a linha certa passa';
  v_txt := 'insert into public.ob_cx_sites (company_slug, url_lida, situacao, decisao, modelo_home, resumo, modelo_resumo, '
        || 'aprofundado_em, storage_prefix) values (%L, ''https://g.example.com/'', ''lido'', %L::jsonb, ''m'', %L::jsonb, %L, %L::timestamptz, %L)';
  v_got := pg_temp._t44_chk(format(v_txt, pg_temp._t44_s('g'), v_d0, '{"versao":1}', 'm', now(), null));
  if v_got <> '23514|ob_cx_sites_resumo_conteudo_check' then raise exception 'FALHOU % (resumo): %', v_caso, v_got; end if;
  v_got := pg_temp._t44_chk(format(v_txt, pg_temp._t44_s('g'), v_d0, null, null, null,
                                   public.ob_cx_site_prefixo(pg_temp._t44_s('g'), now())));
  if v_got <> '23514|ob_cx_sites_storage_prefix_leitura_check' then raise exception 'FALHOU % (sem resumo): %', v_caso, v_got; end if;
  v_got := pg_temp._t44_chk(format(v_txt, pg_temp._t44_s('g'), v_d0, v_r0, 'm', now(),
                                   public.ob_cx_site_prefixo(pg_temp._t44_s('g'), now() - interval '1 hour')));
  if v_got <> '23514|ob_cx_sites_storage_prefix_leitura_check' then raise exception 'FALHOU % (outra leitura): %', v_caso, v_got; end if;
  v_got := pg_temp._t44_chk(format(v_txt, pg_temp._t44_s('g'), v_d0, v_r0, 'm', now(),
                                   public.ob_cx_site_prefixo(pg_temp._t44_s('g'), now())));
  if v_got <> 'OK' then raise exception 'FALHOU % (linha certa): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- a home de a (aprofundar) cria o deep; a claim o entrega com o lido_em da leitura
  v_j := public.ob_cx_site_claim(v_worker, 3, 420, array[v_r1], 'suite-044', false);
  if (v_j ->> 'entregues')::int <> 3 then raise exception 'FALHOU fixture (claim): %', v_j; end if;
  select (x ->> 'job_id')::uuid, (x ->> 'claim_id')::uuid into v_job, v_cl
    from jsonb_array_elements(v_j -> 'itens') x where x ->> 'company_slug' = pg_temp._t44_s('a');
  v_j := public.ob_cx_site_apply(v_job, v_cl, jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido',
           'url_lida', 'https://a.example.com/', 'modelo', 'google/gemini-3.8-flash', 'decisao', v_d0, 'aprofundar', true),
           '[]', 'suite-044', false);
  if not (v_j ->> 'deep_criado')::boolean then raise exception 'FALHOU fixture (deep): %', v_j; end if;
  v_j := public.ob_cx_site_claim(v_worker, 1, 420, array[v_r1], 'suite-044', false);
  select (x ->> 'job_id')::uuid, (x ->> 'claim_id')::uuid, x -> 'site' ->> 'lido_em' into v_jd, v_cld, v_lido
    from jsonb_array_elements(v_j -> 'itens') x where x ->> 'etapa' = 'deep';
  if v_jd is null or v_lido is null then raise exception 'FALHOU fixture (claim do deep): %', v_j; end if;
  v_pref := public.ob_cx_site_prefixo(pg_temp._t44_s('a'), v_lido::timestamptz);

  -- ============================ 05 apply: o resumo fora do contrato ============================
  v_caso := '05 apply do deep: resumo fora do contrato -> resultado_invalido com o CODIGO (nunca o valor); nada grava';
  v_got := pg_temp._t44_try(pg_temp._t44_apply(v_jd, v_cld, jsonb_build_object('desfecho', 'concluido', 'modelo', 'm',
             'lido_em', v_lido, 'resumo', v_r0 || '{"markdown":"TEXTO-SENTINELA-DA-PAGINA"}'), c_custo));
  if v_got not like '22023|resultado_invalido: resumo fora do contrato do RF-16 (chave_desconhecida:markdown)%' or v_got like '%SENTINELA%'
     or exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t44_s('a') and resumo is not null)
     or exists (select 1 from public.ob_cx_site_calls where job_id = v_jd) then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_got := pg_temp._t44_try(pg_temp._t44_apply(v_jd, v_cld, jsonb_build_object('desfecho', 'concluido', 'modelo', 'm',
             'lido_em', v_lido, 'resumo', jsonb_set(v_r0, '{ganchos,0,url}', '"https://www.x.com.br/outra"')), c_custo));
  if v_got not like '22023|resultado_invalido: resumo fora do contrato do RF-16 (url_fora_das_paginas)%' then
    raise exception 'FALHOU % (gancho de pagina nao lida): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 06 apply: o storage_prefix ============================
  v_caso := '06 apply: storage_prefix de OUTRA leitura no deep, na home e em retentar e recusado (resultado_invalido)';
  v_got := pg_temp._t44_try(pg_temp._t44_apply(v_jd, v_cld, jsonb_build_object('desfecho', 'concluido', 'modelo', 'm',
             'lido_em', v_lido, 'resumo', v_r0,
             'storage_prefix', public.ob_cx_site_prefixo(pg_temp._t44_s('a'), v_lido::timestamptz - interval '1 second')), c_custo));
  if v_got not like '22023|resultado_invalido: storage_prefix e o da leitura%' then
    raise exception 'FALHOU % (outra leitura): %', v_caso, v_got;
  end if;
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r1 and j.company_slug = pg_temp._t44_s('b') and j.etapa = 'home';
  v_got := pg_temp._t44_try(pg_temp._t44_apply(v_job, v_cl, jsonb_build_object('desfecho', 'concluido', 'situacao', 'sem_site',
             'storage_prefix', pg_temp._t44_s('b') || '/20261021T090146238Z/'), '[]'));
  if v_got not like '22023|resultado_invalido: storage_prefix so no aprofundamento concluido%' then
    raise exception 'FALHOU % (home): %', v_caso, v_got;
  end if;
  v_got := pg_temp._t44_try(pg_temp._t44_apply(v_job, v_cl, jsonb_build_object('desfecho', 'retentar', 'motivo', 'crawl4ai_429',
             'storage_prefix', pg_temp._t44_s('b') || '/20261021T090146238Z/'), '[]'));
  if v_got not like '22023|resultado_invalido: storage_prefix so no aprofundamento concluido%'
     or exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t44_s('b')) then
    raise exception 'FALHOU % (retentar): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 apply: o deep grava ============================
  v_caso := '07 apply do deep: resumo valido + o prefixo da leitura grava resumo, modelo, prefixo e aprofundado_em; custo do '
         || 'lote (1,5 credito) + home (0,5) + IA (0,0312) = 0,0332 com os tokens; site_aprofundado';
  v_j := public.ob_cx_site_apply(v_jd, v_cld, jsonb_build_object('desfecho', 'concluido', 'modelo', 'anthropic/claude-sonnet-5.5',
           'lido_em', v_lido, 'resumo', v_r0, 'storage_prefix', v_pref), c_custo::jsonb, 'suite-044', false);
  if v_j ->> 'status' <> 'feito' or v_j ->> 'evento' <> 'site_aprofundado' or (v_j ->> 'custo_usd')::numeric <> 0.0332
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t44_s('a') and resumo = v_r0
                      and storage_prefix = v_pref and modelo_resumo = 'anthropic/claude-sonnet-5.5' and aprofundado_em = now())
     or (select count(*) from public.ob_cx_site_calls where job_id = v_jd) <> 3
     or (select count(*) from public.ob_cx_site_calls where job_id = v_jd and fonte = 'openrouter_site_deep' and tokens_entrada = 11000) <> 1
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type = 'site_aprofundado') <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 a home relida reabre o deep terminado ============================
  v_caso := '08 a home relida com aprofundar REABRE o deep feito da rodada (pendente, tentativas 0, sem motivo) e zera '
         || 'resumo e prefixo do cache; o dry-run diz deep_criado; o deep EM VOO de outra empresa nao e mexido';
  -- a leitura "de antes" foi ha uma hora (now() e constante na transacao): carimbo, aprofundado_em e prefixo juntos
  update public.ob_cx_sites set lido_em = now() - interval '1 hour', aprofundado_em = now() - interval '1 hour',
                                storage_prefix = public.ob_cx_site_prefixo(company_slug, now() - interval '1 hour')
   where company_slug = pg_temp._t44_s('a');
  update public.ob_cx_site_jobs set tentativas = 1 where id = v_jd;
  v_j := public.ob_cx_site_reler(array[pg_temp._t44_s('a')], v_r1, 'suite-044', false);
  v_j := public.ob_cx_site_claim(v_worker, 1, 420, array[v_r1], 'suite-044', false);
  select (x ->> 'job_id')::uuid, (x ->> 'claim_id')::uuid into v_job, v_cl
    from jsonb_array_elements(v_j -> 'itens') x where x ->> 'company_slug' = pg_temp._t44_s('a') and x ->> 'etapa' = 'home';
  v_res := jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://a.example.com/',
                              'modelo', 'google/gemini-3.8-flash', 'decisao', v_d0, 'aprofundar', true);
  v_j := public.ob_cx_site_apply(v_job, v_cl, v_res, '[]', 'suite-044', true);
  if v_job is null or not (v_j ->> 'deep_criado')::boolean then raise exception 'FALHOU % (dry-run): %', v_caso, v_j; end if;
  v_j := public.ob_cx_site_apply(v_job, v_cl, v_res, '[]', 'suite-044', false);
  if not (v_j ->> 'deep_criado')::boolean
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_jd and status = 'pendente' and tentativas = 0
                      and liberacoes = 0 and motivo is null and claim_id is null)
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t44_s('a') and resumo is null
                      and storage_prefix is null and aprofundado_em is null and lido_em = now()) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  -- c: a home lida com aprofundar cria o deep, ele entra em voo, a home e relida: o deep em voo fica como esta
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r1 and j.company_slug = pg_temp._t44_s('c') and j.etapa = 'home';
  v_res := jsonb_set(v_res, '{url_lida}', '"https://c.example.com/"');
  v_j := public.ob_cx_site_apply(v_job, v_cl, v_res, '[]', 'suite-044', false);
  v_j := public.ob_cx_site_claim(v_worker, 2, 420, array[v_r1], 'suite-044', false);
  select (x ->> 'job_id')::uuid into v_jd from jsonb_array_elements(v_j -> 'itens') x
   where x ->> 'company_slug' = pg_temp._t44_s('c') and x ->> 'etapa' = 'deep';
  v_j := public.ob_cx_site_reler(array[pg_temp._t44_s('c')], v_r1, 'suite-044', false);
  v_j := public.ob_cx_site_claim(v_worker, 2, 420, array[v_r1], 'suite-044', false);
  select (x ->> 'job_id')::uuid, (x ->> 'claim_id')::uuid into v_job, v_cl
    from jsonb_array_elements(v_j -> 'itens') x where x ->> 'company_slug' = pg_temp._t44_s('c') and x ->> 'etapa' = 'home';
  v_j := public.ob_cx_site_apply(v_job, v_cl, v_res, '[]', 'suite-044', false);
  if v_jd is null or (v_j ->> 'deep_criado')::boolean
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_jd and status = 'em_voo') then
    raise exception 'FALHOU % (em voo): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 o resumo novo leva o SEU prefixo, ou nenhum ============================
  v_caso := '09 um 2o deep da MESMA leitura (outra rodada) sem storage_prefix grava o prefixo NULO - nunca o da gravacao '
         || 'anterior (a v4 fazia coalesce)';
  update public.ob_cx_sites set resumo = v_r0, modelo_resumo = 'm', aprofundado_em = now(),
                                storage_prefix = public.ob_cx_site_prefixo(company_slug, lido_em)
   where company_slug = pg_temp._t44_s('a');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r2, pg_temp._t44_s('a'), 'deep');
  select id into v_jd from public.ob_cx_site_jobs where round_id = v_r2 and company_slug = pg_temp._t44_s('a') and etapa = 'deep';
  update public.ob_cx_site_jobs set status = 'em_voo', claim_id = gen_random_uuid(), lease_ate = now() + interval '5 minutes',
                                    reservado_usd = 0.145
   where id = v_jd returning claim_id into v_cld;
  v_j := public.ob_cx_site_apply(v_jd, v_cld, jsonb_build_object('desfecho', 'concluido', 'modelo', 'm2', 'lido_em', now(),
           'resumo', jsonb_set(v_r0, '{ganchos}', '[]')), '[]', 'suite-044', false);
  if v_j ->> 'status' <> 'feito'
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t44_s('a') and storage_prefix is null
                      and modelo_resumo = 'm2' and resumo -> 'ganchos' = '[]'::jsonb) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 a lista da purga ============================
  v_caso := '10 ob_cx_site_purga_lista (objetos falsos, so linhas): fica SO o Markdown da leitura atual, valida e com '
         || 'resumo; sai o prefixo antigo, a empresa sem cache, a leitura sem resumo e a invalidada; outro bucket nao entra; '
         || 'o slug com % casa pela chave com !; p_limite corta';
  -- d: leitura atual com resumo e prefixo; f: lida sem resumo; h (slug com %): atual com resumo; i: invalidada
  insert into public.ob_cx_sites (company_slug, url_lida, situacao, decisao, modelo_home, resumo, modelo_resumo, aprofundado_em, storage_prefix)
  select pg_temp._t44_s(l), 'https://' || l || '.example.com/', 'lido', v_d0, 'm',
         case when l <> 'f' then v_r0 end, case when l <> 'f' then 'm' end, case when l <> 'f' then now() end,
         case when l <> 'f' then public.ob_cx_site_prefixo(pg_temp._t44_s(l), now()) end
    from unnest(array['d','f','h']) l;
  insert into public.ob_cx_sites (company_slug, url_lida, situacao, decisao, modelo_home, resumo, modelo_resumo, aprofundado_em,
                                  storage_prefix, lido_em, invalidado_em)
  values (pg_temp._t44_s('i'), 'https://i.example.com/', 'lido', v_d0, 'm', v_r0, 'm', now() - interval '1 hour',
          public.ob_cx_site_prefixo(pg_temp._t44_s('i'), now() - interval '1 hour'), now() - interval '1 hour', now() - interval '1 second');
  insert into storage.objects (bucket_id, name)
  values ('cx-sites', public.ob_cx_site_chave(public.ob_cx_site_prefixo(pg_temp._t44_s('d'), now())) || '1.md'),
         ('cx-sites', public.ob_cx_site_chave(public.ob_cx_site_prefixo(pg_temp._t44_s('d'), now())) || '2.md'),
         ('cx-sites', pg_temp._t44_s('d') || '/20200101T000000000Z/1.md'),
         ('cx-sites', pg_temp._t44_s('e') || '/20261021T090146238Z/1.md'),
         ('cx-sites', pg_temp._t44_s('f') || '/20261021T090146238Z/1.md'),
         ('cx-sites', public.ob_cx_site_chave(public.ob_cx_site_prefixo(pg_temp._t44_s('h'), now())) || '1.md'),
         ('cx-sites', public.ob_cx_site_chave(public.ob_cx_site_prefixo(pg_temp._t44_s('i'), now() - interval '1 hour')) || '1.md'),
         ('lead-imports', pg_temp._t44_s('e') || '/x/1.md');
  v_esper := array[pg_temp._t44_s('d') || '/20200101T000000000Z/1.md', pg_temp._t44_s('e') || '/20261021T090146238Z/1.md',
                   pg_temp._t44_s('f') || '/20261021T090146238Z/1.md',
                   public.ob_cx_site_chave(public.ob_cx_site_prefixo(pg_temp._t44_s('i'), now() - interval '1 hour')) || '1.md'];
  select array_agg(n order by n) into v_lista from unnest(public.ob_cx_site_purga_lista()) n where n like 'zzt44' || v_tag || '%';
  select array_agg(n order by n) into v_esper from unnest(v_esper) n;
  if v_lista is distinct from v_esper or cardinality(public.ob_cx_site_purga_lista(1)) <> 1
     or position('!' in public.ob_cx_site_chave(public.ob_cx_site_prefixo(pg_temp._t44_s('h'), now()))) = 0 then
    raise exception 'FALHOU %: % (esperado %)', v_caso, v_lista, v_esper;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 blindagem e corpos ============================
  v_caso := '11 blindagem: os ajudantes novos imutaveis, search_path vazio e fechados para TODOS os papeis; a purga stable, '
         || 'SECURITY DEFINER, search_path fixo, EXECUTE so service_role; os dois CHECKs chamam as funcoes; corpos = arquivos';
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_url_de_equipe(text)'::regprocedure, 'public.ob_cx_site_prefixo(text, timestamptz)'::regprocedure,
                   'public.ob_cx_site_chave(text)'::regprocedure, 'public.ob_cx_site_resumo_erro(jsonb)'::regprocedure,
                   'public.ob_cx_site_resumo_ok(jsonb)'::regprocedure)
     and p.provolatile = 'i' and 'search_path=""' = any (p.proconfig)
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 5 then raise exception 'FALHOU % (ajudantes: %)', v_caso, v_n; end if;
  if not exists (select 1 from pg_proc p where p.oid = 'public.ob_cx_site_purga_lista(integer)'::regprocedure
                   and p.provolatile = 's' and p.prosecdef and 'search_path=public, pg_temp' = any (p.proconfig)
                   and not has_function_privilege('anon', p.oid, 'EXECUTE')
                   and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
                   and has_function_privilege('service_role', p.oid, 'EXECUTE')) then
    raise exception 'FALHOU % (purga)', v_caso;
  end if;
  if (select count(*) from pg_constraint c where c.conrelid = 'public.ob_cx_sites'::regclass
        and ((c.conname = 'ob_cx_sites_resumo_conteudo_check' and pg_get_constraintdef(c.oid) like '%ob_cx_site_resumo_ok(resumo)%')
          or (c.conname = 'ob_cx_sites_storage_prefix_leitura_check'
              and pg_get_constraintdef(c.oid) like '%ob_cx_site_prefixo(company_slug, lido_em)%'))) <> 2 then
    raise exception 'FALHOU % (CHECKs)', v_caso;
  end if;
  select string_agg(p.proname, ', ' order by p.proname) into v_txt
    from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1)
     and md5(p.prosrc) <> split_part(m, ':', 2);
  select count(*) into v_n from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1);
  if v_txt is not null or v_n <> cardinality(c_md5) then raise exception 'FALHOU % (corpos): % (%)', v_caso, v_txt, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 12 o kick so para purgar (M2 do review da 4.0) ============================
  v_caso := '12 kick v3 (M2): SEM trabalho e com Markdown a purgar, chama a edge com {action: poll, purga: true} (a chamada '
         || 'e desfeita com a suite); nada a purgar = sem_trabalho; lease valido = worker_em_voo; 9.0: a claim com p_rounds VAZIO '
         || '(o modo purga da edge da nuvem) e RECUSADA (rodada_obrigatoria: o lease e da rodada) e nao toma lease nenhum - a purga '
         || 'do leitor local e a acao purga da edge fina, sem lease';
  update public.ob_cx_site_worker set worker_id = null, lease_ate = null where round_id = any (v_rounds);
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r1, pg_temp._t44_s('j'), 'home');
  if not public.ob_cx_site_has_work(v_rounds) then raise exception 'FALHOU % (a fixture tem trabalho)', v_caso; end if;
  v_got := pg_temp._t44_try(format('select public.ob_cx_site_claim(%L::uuid, 1, 420, ''{}''::uuid[], ''suite-044'', false)', v_worker));
  if v_got not like '22023|rodada_obrigatoria:%'
     or exists (select 1 from public.ob_cx_site_worker where worker_id = v_worker)
     or not exists (select 1 from public.ob_cx_site_jobs where round_id = v_r1 and company_slug = pg_temp._t44_s('j')
                      and status = 'pendente' and claim_id is null) then
    raise exception 'FALHOU % (claim vazia): %', v_caso, v_got;
  end if;
  perform public.ob_cx_site_worker_release(v_worker, 'suite-044', false);
  -- o kick: COPIAS do corpo vivo com so o has_work trocado por "sem trabalho" (a fila viva nao decide) e, na 2a, a lista
  -- da purga trocada por vazia; o resto (worker, Vault, a chamada) e o vivo
  select prosrc into v_txt from pg_proc where oid = 'public.ob_cx_site_kick(text)'::regprocedure;
  if (length(v_txt) - length(replace(v_txt, 'public.ob_cx_site_has_work()', ''))) / length('public.ob_cx_site_has_work()') <> 1
     or (length(v_txt) - length(replace(v_txt, 'public.ob_cx_site_purga_lista(1)', ''))) / length('public.ob_cx_site_purga_lista(1)') <> 1 then
    raise exception 'FALHOU % (o corpo vivo do kick chama o has_work e a lista da purga uma vez cada)', v_caso;
  end if;
  v_txt := replace(v_txt, 'public.ob_cx_site_has_work()', 'false');
  execute format('create function pg_temp._t44_kick(p_secret_name text default ''LI_PUSH_SECRET'') returns jsonb '
                 || 'language plpgsql as %L', v_txt);
  execute format('create function pg_temp._t44_kick_vazio(p_secret_name text default ''LI_PUSH_SECRET'') returns jsonb '
                 || 'language plpgsql as %L', replace(v_txt, 'public.ob_cx_site_purga_lista(1)', '''{}''::text[]'));
  select count(*) into v_n from net.http_request_queue;
  if coalesce(cardinality(public.ob_cx_site_purga_lista(1)), 0) <> 1
     or pg_temp._t44_kick_vazio() <> '{"chamado": false, "motivo": "sem_trabalho"}'::jsonb
     or (select count(*) from net.http_request_queue) <> v_n then
    raise exception 'FALHOU % (nada a purgar)', v_caso;
  end if;
  insert into public.ob_cx_site_worker (round_id, worker_id, lease_ate) values (v_r1, v_worker, now() + interval '1 minute')
  on conflict (round_id) do update set worker_id = excluded.worker_id, lease_ate = excluded.lease_ate;
  if pg_temp._t44_kick() <> '{"chamado": false, "motivo": "worker_em_voo"}'::jsonb then
    raise exception 'FALHOU % (lease valido)', v_caso;
  end if;
  update public.ob_cx_site_worker set worker_id = null, lease_ate = null where round_id = any (v_rounds);
  v_got := pg_temp._t44_try(format('select pg_temp._t44_kick(%L)', 't040-ausente-' || v_tag || '-nao-existe'));
  if v_got not like '22023|secret_ausente:%' then raise exception 'FALHOU % (ausente): %', v_caso, v_got; end if;
  v_j := pg_temp._t44_kick();
  if not (v_j ->> 'chamado')::boolean or not (v_j ->> 'purga')::boolean or (v_j ->> 'request_id') is null
     or (select count(*) from net.http_request_queue) <> v_n + 1
     or not exists (select 1 from net.http_request_queue q where q.id = (v_j ->> 'request_id')::bigint
                     and q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-site'
                     and convert_from(q.body, 'UTF8')::jsonb = '{"action": "poll", "purga": true}'::jsonb
                     and q.headers ? 'x-li-secret' and q.timeout_milliseconds = 150000) then
    raise exception 'FALHOU % (chamada): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 044: % de %', v_ok, c_total;
  end if;
  raise exception 'PLACAR 044 (resumo do aprofundamento: validador, prefixo, CHECKs, apply v5, purga, kick que purga): %/% PASS', v_ok, c_total;
end
$suite$;
