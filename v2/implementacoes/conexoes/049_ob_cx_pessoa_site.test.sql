-- =============================================================================
-- 049_ob_cx_pessoa_site.test.sql - Tarefa 6.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite do que o modelo ve da empresa (049), do deep da oferta (049b, decisao 16 da dona) e do ponteiro dos prompts
-- (048/050): o objeto do site so com campos de evidencia (nunca paises, setor_regulado, sinais de legado, motivo do bom alvo
-- nem motivo da aderencia); a aderencia da OFERTA DA RODADA so com a versao do snapshot; nada de site sem leitura valida
-- com decisao; o mercado que escolhe o porte (sede -> paises do site -> nulo); o bom alvo final (com "baixa"); as duas
-- claims passando a oferta; a v1 de ob_cx_pessoa fechada; o deep criado de novo quando o resumo e de outra versao da oferta
-- (e so quando um deep novo a cobriria); o ponteiro e os prompts; os corpos = arquivo.
-- Review da 6.0 (051/052/052b): o porte calculado no banco (ob_cx_porte_alcanca - M1, caso 13), as chaves do site projetadas e
-- o fato do gancho fora (m3/M2, caso 14), o prompt usado no evento do lote (m2a, caso 15), e no caso 11 os md5 dos prompts
-- VIGENTES, o prefixo de cada uso e o ponteiro STABLE (m2b/m2c/m2d).
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta
-- t-cx-suite-049-*, empresas e pessoas zzt49*, uma oferta de teste zzt49-oferta criada pela RPC) e TERMINA SEMPRE EM
-- `raise exception`: o placar sai na mensagem e tudo volta atras. Escopada a fixture (deeps_faltando e has_work recebem as
-- rodadas da fixture). Nao remove linha nenhuma, nao toca no Vault, nao chama a rede.
-- =============================================================================
do $suite$
declare
  c_total constant int := 15;
  -- corpos vivos = arquivos 049 (ajudantes, claims), 049b (deep da oferta, destino, deeps_faltando), 051 (pessoa, site da
  -- pessoa, porte), 052b (prompts do lote) e 052 (o ponteiro: nota v6 + juiz v2, copy v3 + juiz v3). Os dois applies sao o
  -- PATCH ancora-aborta da 052b sobre 018/023a e 025d: o md5 de depois, calculado e conferido na propria migration.
  c_md5 constant text[] := array[
    'ob_cx_pais_da_sede:0fd9883e4d1e46ff4e12f0ba436ef402', 'ob_cx_mercado_da_empresa:ec81e0d71caacf8f7255207326e36de4',
    'ob_cx_site_bom_alvo_final:2ba7dd9ef4af865c0c66e962a960cec4', 'ob_cx_site_da_pessoa:4c41b0ddc0a53473888fba3ab0c7a382',
    'ob_cx_pessoa:7cd007b86d8718f6fc6242719ade0908', 'ob_cx_score_claim:29d03d5ed24c7c7f78610eb207d70081', 'ob_cx_copy_claim:78e0783b530bc79623efd5edf5a33d14',
    'ob_cx_site_resumo_cobre:61579803e4d65327acb3d92d40208476', 'ob_cx_site_deep_da_oferta:1ac37a3130a997105444e4af6f47120a',
    'ob_cx_site_destino:53f8165e6b969a74ccab8af1bd43a401', 'ob_cx_site_deeps_faltando:53e8cb1caa9e0563e8f4297e10e321e0',
    'ob_cx_prompts_vigentes:89b3c08f8078f1d517aa4de728d6facc',
    'ob_cx_porte_minimo:fa8619cab00b6b294522fe7a0d00bbfd', 'ob_cx_porte_alcanca:4686a2df6f78d9f7f87413403f8721ed',
    'ob_cx_provas:8f32423f5bd54fd077bc614a7ef46cef', 'ob_cx_prompts_do_lote:5c30bdc45d392e3f18c5c7b720e04bab',
    'ob_cx_score_apply:04e12f66ce812d2d758bcff8a986e8fd', 'ob_cx_copy_apply:8235c4c6e2d21f21afa102a7ad21f958'];
  c_ponteiro constant jsonb := '{"score": "ob_cx_score_v6", "score_juiz": "ob_cx_score_juiz_v2", "voz": "ob_cx_voice_v1", "copy": "ob_cx_copy_v3", "copy_juiz": "ob_cx_copy_juiz_v3"}';
  -- m2c: o TEXTO de cada prompt vigente (o md5 do ponteiro prova o id, nao o texto - um UPDATE pelo SQL Editor mudaria o que "v6" quer dizer)
  c_textos constant text := 'ob_cx_copy_juiz_v3:16ea5ae8b3d0ae3b860f0c38fa3b6802,ob_cx_copy_v3:5c7bd1fd2506847350868372e35d46e5,'
                         || 'ob_cx_score_juiz_v2:c255bcc5d927737b4c4845d61d7a9864,ob_cx_score_v6:a94bb341d1de6ba739baec445f4847e3,'
                         || 'ob_cx_voice_v1:e843cf36fe4148f1e18b29d733439788';
  -- uma decisao VALIDA (versao 2), com um marcador em cada trecho para ver o que vaza
  v_dec    jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"TRECHO-SETOR somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"TRECHO-VENDE seguro auto","url":"https://www.x.com.br/"},"publico":{"valor":"empresas","trecho":"TRECHO-PUBLICO para empresas","url":"https://www.x.com.br/"},"potencial_cliente":{"valor":"sim","trecho":"TRECHO-POTENCIAL somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"TRECHO-CONCORRENTE seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"TRECHO-REGULADO autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"TRECHO-LEGADO desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"TRECHO-PAISES em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"TRECHO-BOMALVO somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  -- o "nao" da home (potencial cliente, fora dos setores - a rede de protecao do RF-14 aprofunda)
  v_dnao   jsonb;
  -- resumos: a oferta de legado na versao 3 (a do catalogo) ou 2 (outra versao), e a oferta de teste
  v_res3   jsonb := '{"versao":1,"ofertas":[{"oferta_id":"modernizacao-de-legado","versao_oferta":3,"aderencia":"alta","motivo":"MOTIVO-ADERENCIA o volume sugere legado","evidencias":[{"trecho":"TRECHO-EVID nosso core proprio de 1985","url":"https://www.x.com.br/ti"}]},{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[]}],"ganchos":[{"fato":"FATO-GANCHO lancou o app Exemplo","trecho":"TRECHO-GANCHO lancamos o app Exemplo","url":"https://www.x.com.br/ti"}],"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/ti","nivel":2}],"descartados":{"evidencias":0,"ganchos":0}}';
  v_res2   jsonb;
  v_resb   jsonb;
  v_resn   jsonb;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_txt    text;
  v_j      jsonb;
  v_n      int;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_r1 uuid; v_r2 uuid; v_r3 uuid;
  v_snap   jsonb;
begin
  v_res2 := jsonb_set(v_res3, '{ofertas,0,versao_oferta}', '2');
  v_resb := jsonb_set(jsonb_set(v_res3, '{ofertas,0,aderencia}', '"baixa"'), '{ofertas,0,oferta_id}', '"agentes-de-ia"')
            #- '{ofertas,1}';
  v_resn := jsonb_set(v_res3, '{ofertas,0,aderencia}', '"nenhuma"') #- '{ofertas,1}';
  v_dnao := jsonb_set(jsonb_set(jsonb_set(v_dec, '{bom_alvo,valor}', '"nao"'), '{bom_alvo,motivo}', '"fora_dos_setores"'),
                      '{bom_alvo,confianca}', '"baixa"');

  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create temporary table _t49_ctx (tag text not null) on commit drop;
  insert into _t49_ctx values (v_tag);
  create function pg_temp._t49_s(p text) returns text
  language sql as $f$ select 'zzt49' || (select tag from pg_temp._t49_ctx) || '-' || p $f$;
  create function pg_temp._t49_emp(p_l text, p_sede text) returns void
  language sql as $f$
    insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count_range, hq_location, website)
    values (pg_temp._t49_s(p_l), 'https://www.linkedin.com/company/' || pg_temp._t49_s(p_l), 'Empresa ' || upper(p_l), 'Insurance',
            '1001-5000', p_sede, 'https://CADASTRO-' || p_l || '.example.com/')
  $f$;
  create function pg_temp._t49_pes(p_round uuid, p_pid text, p_emp text) returns void
  language sql as $f$
    insert into public.ob_cx_network (unipile_account_id, public_identifier, first_name, last_name, headline)
    select r.unipile_account_id, pg_temp._t49_s(p_pid), 'Nome', 'Sobrenome', 'Diretor de Tecnologia'
      from public.ob_cx_rounds r where r.id = p_round
    on conflict do nothing;
    insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug)
    values (pg_temp._t49_s(p_pid), 'Diretor de Tecnologia', 'Empresa ' || upper(p_emp), pg_temp._t49_s(p_emp))
    on conflict (public_identifier) do nothing;
    insert into public.ob_cx_round_items (round_id, public_identifier, status) values (p_round, pg_temp._t49_s(p_pid), 'listado');
  $f$;
  create function pg_temp._t49_site(p_l text, p_dec jsonb, p_res jsonb, p_situacao text default 'lido',
                                    p_lido timestamptz default now(), p_inval timestamptz default null) returns void
  language sql as $f$
    insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, resumo, modelo_home, modelo_resumo,
                                    lido_em, aprofundado_em, aprofundar, invalidado_em)
    values (pg_temp._t49_s(p_l), 'https://x/', 'https://www.x.com.br/', p_situacao, p_dec, p_res, case when p_dec is not null then 'm' end,
            case when p_res is not null then 'm' end, p_lido, case when p_res is not null then p_lido end, p_dec is not null and p_res is not null,
            p_inval)
  $f$;
  create function pg_temp._t49_ev(p_round uuid, p_tipo text) returns void
  language sql as $f$
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round, (select phase from public.ob_cx_rounds where id = p_round), p_tipo, 'suite-049', '{}')
  $f$;
  create function pg_temp._t49_porte(p_acc text, p_pid text, p_snap jsonb) returns text
  language sql as $f$
    select coalesce(j #>> '{empresa,porte_minimo}', '-') || ':' || coalesce(j #>> '{empresa,porte_alcanca}', '-')
      from (select public.ob_cx_pessoa(p_acc, pg_temp._t49_s(p_pid), p_snap) j) x
  $f$;
  create function pg_temp._t49_deeps(p_round uuid) returns text
  language sql as $f$
    select coalesce(string_agg(split_part(f.company_slug, '-', 2), ',' order by f.company_slug), '-')
      from public.ob_cx_site_deeps_faltando(array[p_round]) f
  $f$;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-049-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 049', 'br', true);
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-049', null, false) ->> 'round_id')::uuid;
  select offer_snapshot into v_snap from public.ob_cx_rounds where id = v_r1;
  -- empresas: a (site valido, resumo da v3), b (resumo da v2), c (lido sem decisao), d (nao_e_o_site), e (vencida),
  -- f (invalidada), g (sem site no cache, sede no Canada), h (sem sede, site com paises BR+US), k (aprofundar sem resumo)
  perform pg_temp._t49_emp('a', 'Curitiba, Brazil');
  perform pg_temp._t49_emp('b', 'São Paulo, Brazil');
  perform pg_temp._t49_emp('c', 'Berlin, Germany');
  perform pg_temp._t49_emp('d', 'Miami, FL, United States');
  perform pg_temp._t49_emp('e', null);
  perform pg_temp._t49_emp('f', 'Lisbon, Portugal');
  perform pg_temp._t49_emp('g', 'Toronto, Canada');
  perform pg_temp._t49_emp('h', null);
  perform pg_temp._t49_emp('k', 'Curitiba, Brazil');
  perform pg_temp._t49_site('a', v_dec, v_res3);
  perform pg_temp._t49_site('b', v_dec, v_res2);
  perform pg_temp._t49_site('c', null, null);
  perform pg_temp._t49_site('d', null, null, 'nao_e_o_site');
  perform pg_temp._t49_site('e', v_dec, v_res3, 'lido', now() - interval '91 days');
  perform pg_temp._t49_site('f', v_dec, v_res3, 'lido', now() - interval '1 hour', now() - interval '1 second');
  perform pg_temp._t49_site('h', jsonb_set(v_dec, '{paises}', '[{"valor":"BR","trecho":"TRECHO-PAISES em todo o Brasil","url":"https://www.x.com.br/"},{"valor":"US","trecho":"TRECHO-PAISES and in the US","url":"https://www.x.com.br/"}]'), null);
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, modelo_home, lido_em, aprofundar)
  values (pg_temp._t49_s('k'), 'https://x/', 'https://www.x.com.br/', 'lido', v_dec, 'm', now(), true);
  foreach v_txt in array array['a','b','c','d','e','f','g','h','k'] loop
    perform pg_temp._t49_pes(v_r1, 'p' || v_txt, v_txt);
  end loop;

  -- ============================ 01 o objeto do site: so evidencia ============================
  v_caso := '01 ob_cx_pessoa com o site: setor/vende/publico com trecho, bom_alvo final, a aderencia da OFERTA DA RODADA com as '
         || 'evidencias, os ganchos; NUNCA paises, setor_regulado, sinais de legado, potencial cliente, concorrente, motivo '
         || 'do bom alvo, motivo da aderencia, nem o endereco do cadastro; 051: os ganchos so com trecho e url (o FATO nao sai)';
  v_j := public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa'), v_snap);
  v_got := (v_j -> 'empresa' -> 'site')::text;
  if (select array_agg(k order by k) from jsonb_object_keys(v_j -> 'empresa' -> 'site') k)
       is distinct from array['bom_alvo','ganchos','oferta','publico','setor','vende']
     or v_j #>> '{empresa,site,bom_alvo}' <> 'sim'
     or v_j #> '{empresa,site,setor}' <> v_dec -> 'setor'
     or v_j #> '{empresa,site,oferta}' <> jsonb_build_object('aderencia', 'alta', 'evidencias', v_res3 #> '{ofertas,0,evidencias}')
     or v_j #> '{empresa,site,ganchos}' <> '[{"trecho": "TRECHO-GANCHO lancamos o app Exemplo", "url": "https://www.x.com.br/ti"}]'::jsonb
     or v_j::text ~ '(TRECHO-PAISES|TRECHO-REGULADO|TRECHO-LEGADO|TRECHO-POTENCIAL|TRECHO-CONCORRENTE|TRECHO-BOMALVO|MOTIVO-ADERENCIA|FATO-GANCHO|setor_da_oferta|CADASTRO-|agentes-de-ia|"paises"|"motivo"|"fato")'
     or v_j #>> '{empresa,mercado}' <> 'BR' then
    raise exception 'FALHOU %: %', v_caso, v_j -> 'empresa';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 outra versao da oferta ============================
  v_caso := '02 resumo de OUTRA versao da oferta (2 x snapshot 3): sem a aderencia ("nao da para saber", nunca "nenhuma"); os '
         || 'ganchos e a decisao seguem; oferta ausente do resumo idem; sem p_oferta, sem aderencia e sem mercado';
  v_j := public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pb'), v_snap);
  if v_j -> 'empresa' -> 'site' ? 'oferta' or not (v_j -> 'empresa' -> 'site' ? 'ganchos') or v_j #>> '{empresa,site,bom_alvo}' <> 'sim' then
    raise exception 'FALHOU % (v2): %', v_caso, v_j -> 'empresa';
  end if;
  v_j := public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa'), jsonb_set(v_snap, '{id}', '"staff-augmentation"'));
  if v_j -> 'empresa' -> 'site' ? 'oferta' then raise exception 'FALHOU % (ausente): %', v_caso, v_j -> 'empresa'; end if;
  v_j := public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa'), null);
  if v_j -> 'empresa' -> 'site' ? 'oferta' or v_j -> 'empresa' ? 'mercado' or not (v_j -> 'empresa' -> 'site' ? 'ganchos') then
    raise exception 'FALHOU % (sem oferta): %', v_caso, v_j -> 'empresa';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 sem leitura valida com decisao = sem site ============================
  v_caso := '03 lido sem decisao, nao_e_o_site, vencido, invalidado e sem cache = SEM "site" (nunca "nao"); o resto da empresa fica';
  select string_agg(x.l || ':' || coalesce((public.ob_cx_pessoa(v_acc, pg_temp._t49_s('p' || x.l), v_snap) -> 'empresa' ? 'site')::text, 'null')
                    || ':' || coalesce(public.ob_cx_pessoa(v_acc, pg_temp._t49_s('p' || x.l), v_snap) #>> '{empresa,nome}', '-'), ',' order by x.l)
    into v_got from unnest(array['c','d','e','f','g']) x(l);
  if v_got <> 'c:false:Empresa C,d:false:Empresa D,e:false:Empresa E,f:false:Empresa F,g:false:Empresa G' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 o mercado ============================
  v_caso := '04 mercado: sede de mercado da oferta; sede fora (Alemanha, Canada) cai nos paises do site, e entre eles o de MENOR '
         || 'porte minimo (US 10 < BR 200); nada = ausente; paises de site invalido nao contam; oferta sem mercados = ausente';
  v_got := format('a=%s b=%s c=%s d=%s e=%s g=%s h=%s',
    public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa'), v_snap) #>> '{empresa,mercado}',
    public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pb'), v_snap) #>> '{empresa,mercado}',
    coalesce(public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pc'), v_snap) #>> '{empresa,mercado}', '-'),
    public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pd'), v_snap) #>> '{empresa,mercado}',
    coalesce(public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pe'), v_snap) #>> '{empresa,mercado}', '-'),
    coalesce(public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pg'), v_snap) #>> '{empresa,mercado}', '-'),
    public.ob_cx_pessoa(v_acc, pg_temp._t49_s('ph'), v_snap) #>> '{empresa,mercado}');
  if v_got <> 'a=BR b=BR c=- d=US e=- g=- h=US'
     or public.ob_cx_mercado_da_empresa('Berlin, Germany', v_dec, v_snap) <> 'BR'
     or public.ob_cx_mercado_da_empresa('Curitiba, BR', null, v_snap) <> 'BR'
     or public.ob_cx_mercado_da_empresa('Toronto, Canada', null, v_snap) is not null
     or public.ob_cx_mercado_da_empresa('Curitiba, Brazil', null, v_snap - 'mercados') is not null
     or public.ob_cx_mercado_da_empresa('Austin, TX, United States', v_dec, v_snap) <> 'US'
     or public.ob_cx_pais_da_sede('Austin, TX, Estados Unidos') <> 'US' or public.ob_cx_pais_da_sede('qualquer coisa') is not null then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 o bom alvo final ============================
  v_caso := '05 bom alvo final (decisao 14): home sim = sim; "nao" + deep com aderencia baixa = sim; "nao" + so nenhuma/null = nao; '
         || 'sem bom alvo na home: aderente = sim, senao ausente; sem decisao = ausente';
  v_got := format('%s|%s|%s|%s|%s|%s|%s',
    public.ob_cx_site_bom_alvo_final(v_dec, null), public.ob_cx_site_bom_alvo_final(v_dnao, v_resb),
    public.ob_cx_site_bom_alvo_final(v_dnao, v_resn), public.ob_cx_site_bom_alvo_final(v_dnao, v_res3 #- '{ofertas,0}'),
    public.ob_cx_site_bom_alvo_final(jsonb_set(v_dec, '{bom_alvo}', 'null'), v_res3),
    coalesce(public.ob_cx_site_bom_alvo_final(jsonb_set(v_dec, '{bom_alvo}', 'null'), null), '-'),
    coalesce(public.ob_cx_site_bom_alvo_final(null, v_res3), '-'));
  if v_got <> 'sim|sim|nao|nao|sim|-|-' then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 06 as claims passam a oferta ============================
  v_caso := '06 ob_cx_score_claim entrega a pessoa com o site e a aderencia da oferta da rodada; o copy claim chama a mesma pessoa '
         || 'com o offer_snapshot (corpo)';
  update public.ob_cx_rounds set phase = 'triada' where id = v_r1;
  v_j := public.ob_cx_score_claim(v_r1, 20, 'suite-049', false);
  select x into v_j from jsonb_array_elements(v_j -> 'itens') x where x ->> 'item_id' = (
    select it.id::text from public.ob_cx_round_items it where it.round_id = v_r1 and it.public_identifier = pg_temp._t49_s('pa'));
  if v_j #>> '{pessoa,empresa,site,oferta,aderencia}' is distinct from 'alta' or v_j #>> '{pessoa,empresa,mercado}' is distinct from 'BR'
     or (select prosrc from pg_proc where oid = 'public.ob_cx_copy_claim(uuid,integer,text,boolean)'::regprocedure)
        not like '%public.ob_cx_pessoa(v_round.unipile_account_id, m.public_identifier, v_round.offer_snapshot)%' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  update public.ob_cx_round_items set ai_claim_id = null, ai_claimed_at = null where round_id = v_r1;
  v_ok := v_ok + 1;

  -- ============================ 07 a v1 e a chamada de dois argumentos ============================
  v_caso := '07 dois argumentos = p_oferta nulo (as chamadas antigas seguem); a v1 virou ob_cx_pessoa_v1_obsoleta, fechada para '
         || 'todos os papeis; a nova so para o service_role';
  if public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa')) <> public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa'), null)
     or to_regprocedure('public.ob_cx_pessoa(text,text)') is not null
     or to_regprocedure('public.ob_cx_pessoa_v1_obsoleta(text,text)') is null
     or has_function_privilege('service_role', 'public.ob_cx_pessoa_v1_obsoleta(text,text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.ob_cx_pessoa(text,text,jsonb)', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.ob_cx_pessoa(text,text,jsonb)', 'EXECUTE')
     or has_function_privilege('service_role', 'public.ob_cx_site_da_pessoa(text,jsonb)', 'EXECUTE') then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 o deep da oferta (decisao 16) ============================
  v_caso := '08 deeps_faltando: rodada ativa com a home feita - cria o deep de quem nao tem resumo (k) E de quem tem resumo de '
         || 'OUTRA versao da oferta (b); quem cobre a versao (a) nao; o destino de um deep: b entregar, a reaproveitar';
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-049', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r2;
  perform pg_temp._t49_ev(v_r2, 'enriquecimento_autorizado');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, motivo)
  select v_r2, pg_temp._t49_s(l), 'home', 'feito', 'reaproveitado' from unnest(array['a','b','k']) l;
  v_got := pg_temp._t49_deeps(v_r2) || ' ' || public.ob_cx_site_deep_da_oferta(v_r2, pg_temp._t49_s('a'))::text
        || ' ' || public.ob_cx_site_deep_da_oferta(v_r2, pg_temp._t49_s('b'))::text;
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) select v_r2, pg_temp._t49_s(l), 'deep' from unnest(array['a','b']) l;
  select v_got || ' ' || string_agg(split_part(j.company_slug, '-', 2) || ':' || public.ob_cx_site_destino(j), ',' order by j.company_slug)
    into v_got from public.ob_cx_site_jobs j where j.round_id = v_r2 and j.etapa = 'deep';
  if v_got <> 'b,k false true b:entregar,a:reaproveitar' and v_got <> 'b,k false true a:reaproveitar,b:entregar' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 so quando o deep novo cobriria ============================
  v_caso := '09 com o catalogo em OUTRA versao que o snapshot, um deep novo nao cobriria a da rodada: nada a criar e o deep e '
         || 'reaproveitado (nao paga para jogar fora); com a versao igual, cria';
  v_j := public.ob_offers_luby_upsert('zzt49-oferta', 'Oferta 049', 'Resolve um problema de teste', array['seguros'],
                                      '{"BR": 200}'::jsonb, array['CTO'], null,
                                      '[{"texto": "x", "onde": "perfil", "peso": "forte"}]'::jsonb,
                                      array['A empresa vende X'], array['BR'], 'suite-049', false);
  perform pg_temp._t49_ev(v_r2, 'enriquecimento_cancelado');   -- os deeps pendentes da R2 deixam de "andar"
  v_r3 := (public.ob_cx_round_create(v_acc, 'zzt49-oferta', 'pt-BR', 15, 'suite-049', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r3;
  perform pg_temp._t49_ev(v_r3, 'enriquecimento_autorizado');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, motivo)
  values (v_r3, pg_temp._t49_s('a'), 'home', 'feito', 'reaproveitado');
  v_got := pg_temp._t49_deeps(v_r3);
  v_j := public.ob_offers_luby_upsert('zzt49-oferta', 'Oferta 049', 'Resolve um problema de teste, editado', array['seguros'],
                                      '{"BR": 200}'::jsonb, array['CTO'], null,
                                      '[{"texto": "x", "onde": "perfil", "peso": "forte"}]'::jsonb,
                                      array['A empresa vende X'], array['BR'], 'suite-049', false);
  v_got := v_got || ' v' || (v_j ->> 'version') || ' ' || pg_temp._t49_deeps(v_r3);
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r3, pg_temp._t49_s('a'), 'deep');
  v_got := v_got || ' ' || (select public.ob_cx_site_destino(j) from public.ob_cx_site_jobs j where j.round_id = v_r3 and j.etapa = 'deep');
  if v_got <> 'a v2 - reaproveitar' then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 10 resumo_cobre ============================
  v_caso := '10 resumo_cobre: casa oferta_id E versao_oferta (numero); resumo sem ofertas ou nulo nao cobre';
  if not public.ob_cx_site_resumo_cobre(v_res3, v_snap) or public.ob_cx_site_resumo_cobre(v_res2, v_snap)
     or public.ob_cx_site_resumo_cobre(null, v_snap) or public.ob_cx_site_resumo_cobre('{"ofertas":"x"}', v_snap)
     or public.ob_cx_site_resumo_cobre(v_res3, jsonb_set(v_snap, '{version}', '"3"')) then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 o ponteiro e os prompts ============================
  v_caso := '11 ponteiro = o do arquivo; cada uso aponta para prompt com config ATIVA e os marcadores que a edge exige; os textos '
         || 'medidos ficam (score v1 = o do piloto, copy v1 e juiz v1 = os da 6.0 de conexoes); m2: o md5 do TEXTO de cada vigente, '
         || 'o prefixo do uso em cada id e o ponteiro STABLE';
  select string_agg(u.k || ':' || coalesce(p.id, '?') || ':' || coalesce(c.active::text, '?'), ',' order by u.k)
    into v_got
    from jsonb_each_text(public.ob_cx_prompts_vigentes()) u(k, v)
    left join public.prompts p on p.id = u.v
    left join public.prompt_configs c on c.prompt_id = u.v;
  if public.ob_cx_prompts_vigentes() <> c_ponteiro or v_got ~ '[?]' or v_got ~ ':false'
     or exists (select 1 from jsonb_each_text(public.ob_cx_prompts_vigentes()) u(k, v) join public.prompts p on p.id = u.v
                 where (u.k = 'score' and not (p.prompt like '%{{oferta}}%' and p.prompt like '%{{pessoa}}%'))
                    or (u.k = 'score_juiz' and not (p.prompt like '%{{pessoa}}%' and p.prompt like '%{{justificativa}}%'))
                    or (u.k = 'copy' and not (p.prompt like '%{{voz}}%' and p.prompt like '%{{oferta}}%' and p.prompt like '%{{pessoa}}%'
                                              and p.prompt like '%{{idioma}}%' and p.prompt like '%{{toques}}%' and p.prompt like '%{{limite}}%'
                                              and p.prompt like '%{{tem_nome}}%'))
                    or (u.k = 'copy_juiz' and not (p.prompt like '%{{pessoa}}%' and p.prompt like '%{{oferta}}%' and p.prompt like '%{{idioma}}%'
                                                   and p.prompt like '%{{mensagens}}%')))
     or (select md5(prompt) from public.prompts where id = 'ob_cx_score_v1') <> 'ba3cb9389dabe193277e1ee2736e5843'
     or (select md5(prompt) from public.prompts where id = 'ob_cx_copy_v1') <> '6073f80208279158d29629f656d2a593'
     or (select md5(prompt) from public.prompts where id = 'ob_cx_copy_juiz_v1') <> 'e9831c7eea7569a1b08004ed426f2167'
     or (select string_agg(p.id || ':' || md5(p.prompt), ',' order by p.id collate "C") from public.prompts p
          where p.id in (select u.v from jsonb_each_text(public.ob_cx_prompts_vigentes()) u(k, v))) is distinct from c_textos
     or exists (select 1 from jsonb_each_text(public.ob_cx_prompts_vigentes()) u(k, v)
                 where u.v !~ ('^ob_cx_' || case u.k when 'voz' then 'voice' else u.k end || '_v[0-9]{1,3}$'))
     or (select provolatile from pg_proc where oid = 'public.ob_cx_prompts_vigentes()'::regprocedure) <> 's'
     or has_function_privilege('authenticated', 'public.ob_cx_prompts_vigentes()', 'EXECUTE')
     or not has_function_privilege('service_role', 'public.ob_cx_prompts_vigentes()', 'EXECUTE') then
    raise exception 'FALHOU %: % %', v_caso, public.ob_cx_prompts_vigentes(), v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 12 os corpos = arquivo ============================
  v_caso := '12 os corpos vivos = os dos arquivos 049/049b/051/052/052b (md5 de prosrc; os applies = o md5 do patch) e os ajudantes '
         || 'com search_path fixo';
  select string_agg(split_part(m, ':', 1), ',') into v_txt
    from unnest(c_md5) m
   where not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1)
                        and md5(p.prosrc) = split_part(m, ':', 2));
  select count(*) into v_n from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and p.proname in ('ob_cx_pais_da_sede','ob_cx_mercado_da_empresa','ob_cx_site_bom_alvo_final','ob_cx_site_da_pessoa',
                       'ob_cx_site_resumo_cobre','ob_cx_site_deep_da_oferta','ob_cx_prompts_vigentes','ob_cx_porte_minimo',
                       'ob_cx_porte_alcanca','ob_cx_provas','ob_cx_prompts_do_lote')
     and not exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%');
  if v_txt is not null or v_n <> 0 then raise exception 'FALHOU %: % (sem search_path: %)', v_caso, v_txt, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 13 o porte calculado (M1 do review da 6.0) ============================
  v_caso := '13 ob_cx_porte_alcanca (a regra isolada): a contagem decide; so com a faixa, piso >= minimo sim, topo < minimo nao, a '
         || 'faixa que encosta (2-10 x 10, 51-200 x 200) nao_da_para_saber; sem dado nao_da_para_saber; sem minimo sim. Na pessoa: '
         || 'o minimo do mercado (BR 200), sem mercado o menor (10); sem oferta ou sem cadastro da empresa, nada de porte';
  select string_agg(public.ob_cx_porte_alcanca(v.r, v.c, v.m), ',' order by v.i) into v_got
    from (values (1, '2-10', 6, 10), (2, '2-10', 1, 10), (3, '51-200', 177, 200), (4, '51-200', 64, 200), (5, '11-50', 10, 10),
                 (6, '1001-5000', 2366, 10), (7, '2-10', null, 10), (8, '51-200', null, 200), (9, '11-50', null, 10),
                 (10, '0-1', null, 10), (11, '10001+', null, 200), (12, null, null, 10), (13, 'abc', null, 10),
                 (14, '2-10', 3, null)) as v(i, r, c, m);
  if v_got <> 'nao,nao,nao,nao,sim,sim,nao_da_para_saber,nao_da_para_saber,sim,nao,sim,nao_da_para_saber,nao_da_para_saber,sim' then
    raise exception 'FALHOU % (regra): %', v_caso, v_got;
  end if;
  -- faixa e contagem de aprovados da v3 que o review achou abaixo do minimo (tabela do M1), em fixture
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count_range, employee_count, hq_location)
  values (pg_temp._t49_s('m'), 'https://www.linkedin.com/company/' || pg_temp._t49_s('m'), 'Empresa M', 'Financial Services', '51-200', 177, 'Curitiba, Brazil'),
         (pg_temp._t49_s('n'), 'https://www.linkedin.com/company/' || pg_temp._t49_s('n'), 'Empresa N', 'Software Development', '2-10', null, 'Toronto, Canada'),
         (pg_temp._t49_s('q'), 'https://www.linkedin.com/company/' || pg_temp._t49_s('q'), 'Empresa Q', 'Software Development', '2-10', 4, 'Toronto, Canada');
  foreach v_txt in array array['m','n','q','x'] loop
    perform pg_temp._t49_pes(v_r1, 'p' || v_txt, v_txt);   -- a 'x' nao tem cadastro de empresa
  end loop;
  v_got := concat_ws('|', pg_temp._t49_porte(v_acc, 'pa', v_snap), pg_temp._t49_porte(v_acc, 'pg', v_snap),
                     pg_temp._t49_porte(v_acc, 'pm', v_snap), pg_temp._t49_porte(v_acc, 'pn', v_snap),
                     pg_temp._t49_porte(v_acc, 'pq', v_snap), pg_temp._t49_porte(v_acc, 'pa', null),
                     pg_temp._t49_porte(v_acc, 'px', v_snap), pg_temp._t49_porte(v_acc, 'pa', v_snap - 'porte_minimo'));
  if v_got <> '200:sim|10:sim|200:nao|10:nao_da_para_saber|10:nao|-:-|-:-|-:sim'
     or public.ob_cx_porte_minimo('MX', v_snap) is not null or public.ob_cx_porte_minimo(null, '{}') is not null
     or public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pm'), v_snap) #>> '{empresa,porte}' <> '51-200 funcionários' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 as chaves do site projetadas (m3 e M2 do review da 6.0) ============================
  v_caso := '14 o objeto do site so com as chaves da lista (setor/vende/publico: valor, trecho, url; evidencias e ganchos: trecho, url): '
         || 'o fato do gancho nao sai do banco e chave nova (confianca, motivo) nao vaza - hoje o CHECK da decisao e do resumo ja '
         || 'recusa chave estranha; a projecao segura quando o esquema crescer';
  v_j := public.ob_cx_pessoa(v_acc, pg_temp._t49_s('pa'), v_snap) #> '{empresa,site}';
  if exists (select 1 from unnest(array['setor','vende','publico']) c, jsonb_object_keys(v_j -> c) k where k not in ('valor','trecho','url'))
     or exists (select 1 from jsonb_array_elements(v_j -> 'ganchos') g(e), jsonb_object_keys(g.e) k where k not in ('trecho','url'))
     or exists (select 1 from jsonb_array_elements(v_j #> '{oferta,evidencias}') g(e), jsonb_object_keys(g.e) k where k not in ('trecho','url'))
     or v_j::text ~ 'FATO-GANCHO'
     or public.ob_cx_provas('[{"trecho":"T","url":"U","fato":"F","motivo":"M","confianca":"alta"},"solto",{"trecho":"T2"}]')
        <> '[{"trecho":"T","url":"U"},{"trecho":"T2","url":null}]'::jsonb
     or public.ob_cx_provas(null) <> '[]'::jsonb
     or public.ob_cx_site_decisao_ok(jsonb_set(v_dec, '{setor,confianca}', '"X"'))
     or public.ob_cx_site_resumo_ok(jsonb_set(v_res3, '{ganchos,0,motivo}', '"X"')) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 o prompt usado no evento do lote (m2a do review da 6.0) ============================
  v_caso := '15 o apply da nota grava no evento pontuacao_lote os prompts que a edge manda em cada resultado (distintos; so chave '
         || '[a-z_] e id ob_cx_*); o apply da copy tem a mesma linha';
  v_j := public.ob_cx_score_claim(v_r1, 1, 'suite-049', false);
  perform public.ob_cx_score_apply(v_r1, (v_j ->> 'claim_id')::uuid,
            jsonb_build_array(jsonb_build_object('item_id', v_j #>> '{itens,0,item_id}', 'resultado', 'liberado',
                                                 'prompts', jsonb_build_object('score', 'ob_cx_score_v6', 'score_juiz', 'ob_cx_score_juiz_v2'))),
            'suite-049', false);
  select e.data -> 'prompts' into v_j from public.ob_cx_events e
   where e.round_id = v_r1 and e.event_type = 'pontuacao_lote' order by e.id desc limit 1;
  if v_j is distinct from '[{"score": "ob_cx_score_v6", "score_juiz": "ob_cx_score_juiz_v2"}]'::jsonb
     or public.ob_cx_prompts_do_lote('[{"prompts":{"copy":"ob_cx_copy_v3"}},{"prompts":{"copy":"ob_cx_copy_v3"}},{"prompts":{"x; drop":"y","copy":"nao_e_id"}},{"r":1},"x"]')
        <> '[{"copy": "ob_cx_copy_v3"}]'::jsonb
     or public.ob_cx_prompts_do_lote(null) <> '[]'::jsonb
     or (select prosrc from pg_proc where oid = 'public.ob_cx_copy_apply(uuid,uuid,jsonb,text,boolean)'::regprocedure)
        not like '%''prompts'', public.ob_cx_prompts_do_lote(p_results)));%' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  raise exception 'PLACAR 049: % de % OK', v_ok, c_total;
end
$suite$;
