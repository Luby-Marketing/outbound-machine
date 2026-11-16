-- =============================================================================
-- 042_ob_cx_site_decisao.test.sql - Tarefa 3.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite do que a 3.0 pos no banco: o prompt ob_cx_site_home_v1 (042), o validador da decisao e o CHECK, o apply v3
-- (validador + RF-14) e ob_cx_site_cancel (042b), a causa 'cancelado' dos presumidos (042c) - e o tratamento do review
-- (042d/042e): o prompt v2, o validador v2 (motivo do bom alvo em CODIGO coerente, trecho de juizo >= 20, a versao 1 so
-- para as linhas de antes), o apply v4 (so versao 2, redirecionado, tokens, invalidado_em), ob_cx_site_reler, a lista
-- de motivos e a traducao legivel.
-- 5.0 (21/10, 045b - a rede de protecao do RF-14, decisao 13 da dona): o caso 39 (o "nao" de potencial cliente, a Pipefy)
-- passou a VALIDO e entraram o 42 (nao_e_potencial_cliente de cliente continua incoerente) e o 43 (fora dos setores de
-- cliente vale); o caso 06 ganhou o aprofundamento da rede (aceito) ao lado das recusas de antes.
--
-- O BLOCO CASOS_DECISAO e lido TAMBEM pela suite Node 043 (o espelho decisaoErro da edge): os mesmos casos, os mesmos
-- codigos - paridade TS x SQL por construcao. Cada caso: (nome, patch, remover, esperado). A decisao do caso e
-- (D0 || patch) - remover; patch que nao e objeto E a decisao. esperado null = valida. O marcador __301__ no patch
-- vira um trecho de 301 caracteres (nas duas suites).
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta
-- t-cx-suite-042-*, empresas zzt42*, rodadas da oferta modernizacao-de-legado) e TERMINA SEMPRE EM `raise exception`: o
-- placar sai na mensagem e tudo volta atras. Escopada a fixture (p_rounds); o lease do worker vivo e tomado dentro da
-- transacao (volta atras), como na 040. Nao remove linha nenhuma. Nao toca no Vault.
-- =============================================================================
do $suite$
declare
  c_total constant int := 19;
  -- corpos vivos = arquivos 042b (cancel, decisao_ok), 042e (reler, motivos), 045b (decisao_erro v3 - a 5.0: a rede de
  -- protecao do RF-14, o "nao" de quem e potencial cliente vale e aprofunda) e 045c (apply v7 = a v6 da 045b + o
  -- sem_tempo sem custo que nao conta nem recua; desde o review da 5.0, a v8 da 045d: o sem_tempo que nunca cabe
  -- conta e fecha nao_cabe_no_poll); os prompts =
  -- arquivos 042 (v1, registro) e 042d (v2, o que a edge v3 le)
  c_md5 constant text[] := array[
    'ob_cx_site_apply:64311daef783955e251e78bbc5b2a407', 'ob_cx_site_cancel:eefdfe4267f99e3478cb97a6cd56ded0',
    'ob_cx_site_decisao_erro:1657a34ec9230d6064f29e8d90180e0d', 'ob_cx_site_decisao_ok:b3ebf385be5d8dc4dcfb1053344c3357',
    'ob_cx_site_reler:86e68754481b4e21c2a0e4b2396e26d2', 'ob_cx_site_motivos_bom_alvo:99ec563c606459081d314cd26bd9b084',
    'ob_cx_site_motivo_legivel:bbc320b655bc372bcb2fd8c35cc5ad14'];
  c_md5_prompt constant text := '26fd0897ab2f129723f880edaa48064b';
  c_md5_prompt_v2 constant text := 'a319bdcd76c696a3a81740c76770d0e6';
  -- D0: uma decisao valida (a base dos casos; a 043 le esta linha)
  v_d0 jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"publico":null,"potencial_cliente":{"valor":"sim","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_n      int;
  v_txt    text;
  v_h1     text;
  v_h2     text;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_worker uuid := gen_random_uuid();
  v_r1 uuid; v_r2 uuid; v_r3 uuid; v_r4 uuid;
  v_rounds uuid[];
  v_job    uuid; v_cl uuid;
  v_c      record;
  v_dec    jsonb;
  v_bad    text := '';
  v_slug   text;
  v_h3     text;
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t42_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t42_chk(p_sql text) returns text
  language plpgsql as $f$
  declare s text; c text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, c = constraint_name;
    return s || '|' || coalesce(c, '');
  end $f$;

  create temporary table _t42_casos (nome text primary key, patch jsonb not null, remover text, esperado text) on commit drop;
  create temporary table _t42_emp (letra text primary key, slug text not null) on commit drop;
  create function pg_temp._t42_s(p text) returns text language sql as $f$ select slug from pg_temp._t42_emp where letra = p $f$;
  -- uma decisao valida com o bom alvo e a concorrencia pedidos (url da empresa da fixture); o motivo (042e) e o codigo
  -- coerente: sim -> setor_da_oferta; nao de concorrente -> concorrente; nao -> fora_dos_setores
  create function pg_temp._t42_dec(p_d0 jsonb, p_bom text, p_conf text, p_conc text, p_pot text) returns jsonb
  language sql as $f$
    select jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(p_d0, '{bom_alvo,valor}', to_jsonb(p_bom)), '{bom_alvo,confianca}',
                     to_jsonb(p_conf)), '{concorrente,valor}', to_jsonb(p_conc)), '{potencial_cliente,valor}', to_jsonb(p_pot)),
                     '{bom_alvo,motivo}', to_jsonb(case when p_bom = 'sim' then 'setor_da_oferta' when p_conc = 'sim' then 'concorrente'
                                                        else 'fora_dos_setores' end))
  $f$;

  -- ============================ os casos do validador (a 043 le este bloco) ============================
  -- CASOS_DECISAO
  insert into _t42_casos values
    ('01 valida', '{}', null, null),
    ('02 chave desconhecida (texto de pagina nao entra)', '{"markdown":"a pagina inteira"}', null, 'chave_desconhecida:markdown'),
    ('03 chave faltando', '{}', 'ajustes', 'chave_faltando:ajustes'),
    ('04 versao', '{"versao":3}', null, 'versao_invalida'),
    ('05 setor fora da lista', '{"setor":{"valor":"bancos","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'valor_invalido:setor'),
    ('06 campo com chave a mais', '{"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/","texto":"x"}}', null, 'chaves_do_campo:vende'),
    ('07 trecho curto', '{"setor":{"valor":"seguros","trecho":"seguros","url":"https://www.x.com.br/"}}', null, 'trecho_invalido'),
    ('08 trecho longo DENTRO da lista', '{"sinais_legado":[{"valor":"desde 1985","trecho":"__301__","url":"https://www.x.com.br/"}]}', null, 'trecho_invalido'),
    ('09 url nao http DENTRO da lista', '{"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"ftp://www.x.com.br/"}]}', null, 'url_invalida'),
    ('10 bom alvo sem motivo', '{"bom_alvo":{"valor":"sim","motivo":"","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_invalido'),
    ('11 confianca fora da lista', '{"bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"total","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'confianca_invalida'),
    ('12 potencial cliente talvez', '{"potencial_cliente":{"valor":"talvez","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'valor_invalido:potencial_cliente'),
    ('13 pais por extenso', '{"paises":[{"valor":"Brasil","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}]}', null, 'valor_invalido:paises'),
    ('14 pais repetido', '{"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"},{"valor":"BR","trecho":"no Brasil inteiro","url":"https://www.x.com.br/"}]}', null, 'pais_repetido'),
    ('15 lista longa', '{"sinais_legado":[{"valor":"a","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"b","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"c","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"d","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"e","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"f","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"g","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"h","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"i","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"j","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"},{"valor":"k","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}]}', null, 'lista_longa:sinais_legado'),
    ('16 idioma com regiao', '{"idioma_site":"pt-BR"}', null, 'idioma_invalido'),
    ('17 descartado desconhecido', '{"descartados":["markdown"]}', null, 'descartados_invalido'),
    ('18 ajuste desconhecido', '{"ajustes":["outro"]}', null, 'ajustes_invalido'),
    ('19 concorrente como potencial cliente', '{"concorrente":{"valor":"sim","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"}}', null, 'concorrente_como_cliente'),
    ('20 concorrente coerente', '{"concorrente":{"valor":"sim","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"potencial_cliente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"bom_alvo":{"valor":"nao","motivo":"concorrente","confianca":"alta","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"ajustes":["concorrente_nao_e_cliente"]}', null, null),
    ('21 decisao que nao e objeto', '[]', null, 'decisao_nao_e_objeto'),
    ('22 item com chave a mais', '{"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/","pagina":"x"}]}', null, 'item_invalido:sinais_legado'),
    ('23 lista que nao e lista', '{"sinais_legado":{"valor":"desde 1985"}}', null, 'lista_invalida:sinais_legado'),
    ('24 tudo nao da para saber', '{"setor":null,"vende":null,"potencial_cliente":null,"concorrente":null,"setor_regulado":null,"bom_alvo":null,"sinais_legado":[],"paises":[],"idioma_site":null,"descartados":["setor","bom_alvo"]}', null, null),
    ('25 campo que nao e objeto', '{"publico":"empresas"}', null, 'campo_invalido:publico'),
    ('26 descartado repetido', '{"descartados":["setor","setor"]}', null, 'descartados_invalido'),
    ('27 v2 motivo livre (X11)', '{"bom_alvo":{"valor":"sim","motivo":"900 mil clientes e forte aderencia as solucoes da Luby","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_invalido'),
    ('28 v1 motivo livre (as linhas de antes da 042e)', '{"versao":1,"bom_alvo":{"valor":"sim","motivo":"Seguradora regulada com operacao nacional.","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null),
    ('29 v1 trecho de juizo curto (so a v2 exige 20)', '{"versao":1,"setor_regulado":{"valor":"sim","trecho":"Open Finance","url":"https://www.x.com.br/"}}', null, null),
    ('30 v2 trecho de juizo curto (m8)', '{"setor_regulado":{"valor":"sim","trecho":"Open Finance","url":"https://www.x.com.br/"}}', null, 'trecho_curto:setor_regulado'),
    ('31 sim com motivo de nao', '{"bom_alvo":{"valor":"sim","motivo":"fora_dos_setores","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_incoerente'),
    ('32 pouca informacao de confianca alta', '{"bom_alvo":{"valor":"sim","motivo":"pouca_informacao","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_incoerente'),
    ('33 pouca informacao de confianca baixa', '{"bom_alvo":{"valor":"sim","motivo":"pouca_informacao","confianca":"baixa","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null),
    ('34 nao por concorrente sem concorrente', '{"potencial_cliente":null,"bom_alvo":{"valor":"nao","motivo":"concorrente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_incoerente'),
    ('35 concorrente com outro motivo', '{"concorrente":{"valor":"sim","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"potencial_cliente":{"valor":"nao","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"bom_alvo":{"valor":"nao","motivo":"fora_dos_setores","confianca":"alta","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"ajustes":["concorrente_nao_e_cliente"]}', null, 'motivo_incoerente'),
    ('36 nao e potencial cliente sem o campo', '{"potencial_cliente":null,"bom_alvo":{"valor":"nao","motivo":"nao_e_potencial_cliente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_incoerente'),
    ('37 nao e potencial cliente coerente', '{"potencial_cliente":{"valor":"nao","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"bom_alvo":{"valor":"nao","motivo":"nao_e_potencial_cliente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null),
    ('38 setor da oferta sem setor', '{"setor":null}', null, 'motivo_incoerente'),
    ('39 nao de quem e potencial cliente (Pipefy) - vale desde a 5.0, a rede do RF-14', '{"bom_alvo":{"valor":"nao","motivo":"contraindicacao_em_todas","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null),
    ('40 fora dos setores coerente', '{"potencial_cliente":{"valor":"nao","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"bom_alvo":{"valor":"nao","motivo":"fora_dos_setores","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null),
    ('41 sinal da oferta', '{"bom_alvo":{"valor":"sim","motivo":"sinal_da_oferta","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null),
    ('42 nao_e_potencial_cliente de quem e potencial cliente (a rede nao o solta)', '{"bom_alvo":{"valor":"nao","motivo":"nao_e_potencial_cliente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, 'motivo_incoerente'),
    ('43 fora dos setores de quem e potencial cliente (rede do RF-14)', '{"bom_alvo":{"valor":"nao","motivo":"fora_dos_setores","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}', null, null);
  -- FIM_CASOS_DECISAO

  -- ============================ 01 os casos do validador ============================
  v_caso := '01 validador: os 43 casos (a mesma lista da 043) - o codigo do primeiro problema, e o _ok coerente';
  for v_c in select * from _t42_casos order by nome loop
    -- __301__ vira um trecho de 301 caracteres (a 043 faz a mesma troca): nada de literal longo repetido no arquivo
    v_c.patch := replace(v_c.patch::text, '__301__', repeat('x', 301))::jsonb;
    v_dec := case when jsonb_typeof(v_c.patch) = 'object' then (v_d0 || v_c.patch) - coalesce(v_c.remover, '') else v_c.patch end;
    v_got := public.ob_cx_site_decisao_erro(v_dec);
    if v_got is distinct from v_c.esperado or public.ob_cx_site_decisao_ok(v_dec) is distinct from (v_c.esperado is null) then
      v_bad := v_bad || format(' [%s: veio %s]', v_c.nome, coalesce(v_got, 'NULL'));
    end if;
  end loop;
  if v_bad <> '' or (select count(*) from _t42_casos) <> 43 then
    raise exception 'FALHOU %:%', v_caso, v_bad;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 o prompt ============================
  v_caso := '02 prompts: ob_cx_site_home_v2 (o que a edge v3 le) = arquivo 042d, com os 4 marcadores e os 7 codigos do '
         || 'motivo, jev-router ativo, temperatura 0; a v1 = arquivo 042 (registro)';
  select p.prompt, md5(p.prompt) into v_txt, v_h1 from public.prompts p where p.id = 'ob_cx_site_home_v2';
  select md5(p.prompt) into v_h2 from public.prompts p where p.id = 'ob_cx_site_home_v1';
  if v_h1 is distinct from c_md5_prompt_v2 or v_h2 is distinct from c_md5_prompt
     or v_txt not like '%{{ofertas}}%' or v_txt not like '%{{cadastro}}%' or v_txt not like '%{{url}}%' or v_txt not like '%{{pagina}}%'
     or exists (select 1 from unnest(public.ob_cx_site_motivos_bom_alvo()) m where v_txt not like '%"' || m || '"%')
     or not exists (select 1 from public.prompt_configs c where c.prompt_id = 'ob_cx_site_home_v2' and c.active
                      and c.llm_model = 'typesafe/jev-router' and c.temperature = 0 and c.mode = 'ai') then
    raise exception 'FALHOU %: md5 % / %', v_caso, v_h1, v_h2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-042-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 042', 'br', true);
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-042', null, false) ->> 'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-042', null, false) ->> 'round_id')::uuid;
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-042', null, false) ->> 'round_id')::uuid;
  v_rounds := array[v_r1, v_r2, v_r3];
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = any (v_rounds);
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  select r, 'enriquecendo', 'enriquecimento_autorizado', 'suite-042', '{}'::jsonb from unnest(v_rounds) r;
  update public.ob_cx_site_worker set worker_id = null, lease_ate = null where round_id = any (v_rounds);
  insert into pg_temp._t42_emp (letra, slug) select l, 'zzt42' || v_tag || '-' || l from unnest(array['a','b','c','d','e','f','g']) l;
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count, hq_location, website)
  select slug, 'https://www.linkedin.com/company/' || slug, 'Empresa ' || upper(letra), 'Insurance', 500, 'Brazil',
         'https://' || slug || '.example.com/'
    from pg_temp._t42_emp;
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, created_at)
  select v_r1, pg_temp._t42_s(l), 'home', now() - make_interval(secs => 100 - o)
    from unnest(array['a','b','c','d']) with ordinality u(l, o);

  -- ============================ 03 o CHECK isolado ============================
  v_caso := '03 CHECK ob_cx_sites_decisao_conteudo_check: decisao fora do contrato recusada; D0 aceita (insert isolado)';
  v_txt := 'insert into public.ob_cx_sites (company_slug, url_lida, situacao, decisao, modelo_home) values (%L, %L, ''lido'', %L::jsonb, ''m'')';
  v_got := pg_temp._t42_chk(format(v_txt, pg_temp._t42_s('g'), 'https://g.example.com/', (v_d0 || '{"markdown":"x"}')::text));
  if v_got <> '23514|ob_cx_sites_decisao_conteudo_check' then raise exception 'FALHOU % (recusa): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_chk(format(v_txt, pg_temp._t42_s('g'), 'https://g.example.com/',
                                   jsonb_set(v_d0, '{bom_alvo,trecho}', to_jsonb(repeat('y', 301)))::text));
  if v_got <> '23514|ob_cx_sites_decisao_conteudo_check' then raise exception 'FALHOU % (trecho longo): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_chk(format(v_txt, pg_temp._t42_s('g'), 'https://g.example.com/', v_d0::text));
  if v_got <> 'OK' then raise exception 'FALHOU % (D0): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 04 apply: o validador ============================
  v_caso := '04 apply: decisao fora do contrato -> resultado_invalido com o CODIGO da regra (nunca o valor); a versao 1 '
         || 'nao se grava mais (versao_1_so_registro); nada grava';
  v_j := public.ob_cx_site_claim(v_worker, 4, 420, array[v_r1], 'suite-042', false);
  if (v_j ->> 'entregues')::int <> 4 then raise exception 'FALHOU % (claim): %', v_caso, v_j; end if;
  select (x ->> 'job_id')::uuid, (x ->> 'claim_id')::uuid into v_job, v_cl
    from jsonb_array_elements(v_j -> 'itens') x where x ->> 'company_slug' = pg_temp._t42_s('a');
  v_got := pg_temp._t42_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, ''[]''::jsonb, ''suite-042'', false)', v_job, v_cl,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://a.example.com/', 'modelo', 'm',
                       'decisao', v_d0 || '{"markdown":"TEXTO-SENTINELA-DA-PAGINA"}')));
  if v_got not like '22023|resultado_invalido: decisao fora do contrato do RF-09 (chave_desconhecida:markdown)%'
     or v_got like '%SENTINELA%'
     or exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('a')) then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  -- 042e: a versao 1 (motivo livre) passa no CHECK, mas o apply v4 nao a grava mais
  v_got := pg_temp._t42_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, ''[]''::jsonb, ''suite-042'', false)', v_job, v_cl,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://a.example.com/', 'modelo', 'm',
                       'decisao', jsonb_set(jsonb_set(v_d0, '{versao}', '1'), '{bom_alvo,motivo}', '"Seguradora regulada."'))));
  if v_got not like '22023|resultado_invalido: decisao fora do contrato do RF-09 (versao_1_so_registro)%'
     or exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('a')) then
    raise exception 'FALHOU % (versao 1): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 apply: grava a decisao valida ============================
  v_caso := '05 apply: D0 com aprofundar (bom alvo = sim) grava a decisao byte a byte, aprofundar, o deep da rodada, '
         || 'redireciona_outro_dominio (m11) e os tokens da IA (m2) - a leitura do crawl4ai sem tokens';
  v_j := public.ob_cx_site_apply(v_job, v_cl,
           jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://a.example.com/',
                              'modelo', 'google/gemini-3.8-flash', 'decisao', v_d0, 'aprofundar', true, 'redirecionado', true),
           '[{"fonte":"crawl4ai_scrape","creditos":0.5,"paginas":1,"ok":true},{"fonte":"openrouter_site_home","cost_usd":0.0067,"modelo":"google/gemini-3.8-flash","ok":true,"tokens_entrada":3100,"tokens_saida":900,"tokens_raciocinio":620}]',
           'suite-042', false);
  if v_j ->> 'status' <> 'feito' or not (v_j ->> 'deep_criado')::boolean
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('a') and decisao = v_d0
                      and aprofundar and modelo_home = 'google/gemini-3.8-flash' and situacao = 'lido'
                      and redireciona_outro_dominio and invalidado_em is null and valido_ate = lido_em + interval '90 days')
     or (select count(*) from public.ob_cx_site_calls where job_id = v_job and fonte = 'openrouter_site_home'
           and tokens_entrada = 3100 and tokens_saida = 900 and tokens_raciocinio = 620) <> 1
     or (select count(*) from public.ob_cx_site_calls where job_id = v_job and fonte = 'crawl4ai_scrape'
           and num_nulls(tokens_entrada, tokens_saida, tokens_raciocinio) = 3) <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 06 apply: RF-14 no banco ============================
  v_caso := '06 apply: aprofundar com bom alvo = nao de confianca alta (de quem NAO e potencial cliente), ou com concorrente, e '
         || 'recusado (RF-14); sem aprofundar grava; a rede da 5.0 (nao de potencial cliente) aprofunda';
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r1 and j.company_slug = pg_temp._t42_s('b') and j.etapa = 'home';
  v_got := pg_temp._t42_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, ''[]''::jsonb, ''suite-042'', false)', v_job, v_cl,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://b.example.com/', 'modelo', 'm',
                       'aprofundar', true, 'decisao', pg_temp._t42_dec(v_d0, 'nao', 'alta', 'nao', 'nao'))));
  if v_got not like '22023|resultado_invalido: aprofundar so com bom alvo%' then
    raise exception 'FALHOU % (nao/alta): %', v_caso, v_got;
  end if;
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r1 and j.company_slug = pg_temp._t42_s('c') and j.etapa = 'home';
  v_dec := jsonb_set(pg_temp._t42_dec(v_d0, 'nao', 'baixa', 'sim', 'nao'), '{ajustes}', '["concorrente_nao_e_cliente"]');
  v_got := pg_temp._t42_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, ''[]''::jsonb, ''suite-042'', false)', v_job, v_cl,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://c.example.com/', 'modelo', 'm',
                       'aprofundar', true, 'decisao', v_dec)));
  if v_got not like '22023|resultado_invalido: aprofundar so com bom alvo%' then
    raise exception 'FALHOU % (concorrente): %', v_caso, v_got;
  end if;
  v_j := public.ob_cx_site_apply(v_job, v_cl, jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido',
           'url_lida', 'https://c.example.com/', 'modelo', 'm', 'aprofundar', false, 'decisao', v_dec), '[]', 'suite-042', false);
  if v_j ->> 'status' <> 'feito' or (v_j ->> 'deep_criado')::boolean
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('c') and not aprofundar
                      and decisao #>> '{concorrente,valor}' = 'sim') then
    raise exception 'FALHOU % (sem aprofundar): %', v_caso, v_j;
  end if;
  -- 5.0 (045b, a rede de protecao): o "nao" de ALTA confianca de quem e potencial cliente (e nao e concorrente) aprofunda -
  -- numa rodada e numa empresa proprias (R4, h), para nao mexer na fila que os casos 07, 12 e 18 conferem
  v_r4 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-042', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r4;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r4, 'enriquecendo', 'enriquecimento_autorizado', 'suite-042', '{}'::jsonb);
  insert into pg_temp._t42_emp (letra, slug) values ('h', 'zzt42' || v_tag || '-h');
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website)
  values (pg_temp._t42_s('h'), 'https://www.linkedin.com/company/' || pg_temp._t42_s('h'), 'Empresa H',
          'https://' || pg_temp._t42_s('h') || '.example.com/');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r4, pg_temp._t42_s('h'), 'home');
  v_j := public.ob_cx_site_claim(v_worker, 1, 420, array[v_r4], 'suite-042', false);
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r4 and j.company_slug = pg_temp._t42_s('h') and j.etapa = 'home';
  v_j := public.ob_cx_site_apply(v_job, v_cl, jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido',
           'url_lida', 'https://h.example.com/', 'modelo', 'm', 'aprofundar', true,
           'decisao', pg_temp._t42_dec(v_d0, 'nao', 'alta', 'nao', 'sim')), '[]', 'suite-042', false);
  if v_j ->> 'status' <> 'feito' or not (v_j ->> 'deep_criado')::boolean
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('h') and aprofundar
                      and decisao #>> '{bom_alvo,valor}' = 'nao' and decisao #>> '{potencial_cliente,valor}' = 'sim') then
    raise exception 'FALHOU % (a rede do RF-14): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 apply: RF-11 continua (situacao <> lido nunca tem decisao) ============================
  v_caso := '07 apply: decisao valida com situacao fora_do_ar continua recusada (decisao_sem_leitura - RF-11)';
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r1 and j.company_slug = pg_temp._t42_s('b') and j.etapa = 'home';
  v_got := pg_temp._t42_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, ''[]''::jsonb, ''suite-042'', false)', v_job, v_cl,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'fora_do_ar', 'modelo', 'm', 'decisao', v_d0)));
  if v_got not like '22023|decisao_sem_leitura:%' then raise exception 'FALHOU %: %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 08 cancel: dry_run padrao ============================
  v_caso := '08 cancel: sem dizer nada e SIMULACAO (dry_run true por padrao) - conta e nao grava (retrato da fixture)';
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r2, pg_temp._t42_s('e'), 'home'),
                                                                          (v_r2, pg_temp._t42_s('f'), 'home');
  v_j := public.ob_cx_site_claim(v_worker, 1, 420, array[v_r2], 'suite-042', false);
  if (v_j ->> 'entregues')::int <> 1 then raise exception 'FALHOU % (claim): %', v_caso, v_j; end if;
  v_job := (v_j -> 'itens' -> 0 ->> 'job_id')::uuid;
  v_cl := (v_j -> 'itens' -> 0 ->> 'claim_id')::uuid;
  select md5(string_agg(row(j.*)::text, '|' order by j.id)) into v_h1 from public.ob_cx_site_jobs j where j.round_id = v_r2;
  v_j := public.ob_cx_site_cancel(v_r2);
  select md5(string_agg(row(j.*)::text, '|' order by j.id)) into v_h2 from public.ob_cx_site_jobs j where j.round_id = v_r2;
  if not (v_j ->> 'dry_run')::boolean or (v_j ->> 'cancelados')::int <> 2 or (v_j ->> 'em_voo')::int <> 1
     or v_h1 <> v_h2 or exists (select 1 from public.ob_cx_events where round_id = v_r2 and event_type = 'site_cancelado') then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 cancel: gravando ============================
  v_caso := '09 cancel gravando: pendente e em_voo -> cancelado/rodada_cancelada, lease limpo, a reserva do em_voo vira '
         || 'presumido (cancelado, 0,032, preso no reservado), um evento site_cancelado so com contadores';
  v_j := public.ob_cx_site_cancel(v_r2, 'suite-042', false);
  if (v_j ->> 'cancelados')::int <> 2 or (v_j ->> 'pendentes')::int <> 1 or (v_j ->> 'em_voo')::int <> 1
     or (v_j ->> 'presumido_usd')::numeric <> 0.032
     or exists (select 1 from public.ob_cx_site_jobs where round_id = v_r2
                 and (status <> 'cancelado' or motivo <> 'rodada_cancelada' or claim_id is not null or lease_ate is not null
                      or reservado_usd is not null))
     or not exists (select 1 from public.ob_cx_site_presumidos where claim_id = v_cl and causa = 'cancelado' and usd = 0.032
                     and liquidado_em is null)
     or public.ob_cx_site_reservado(v_r2) <> 0.032
     or (select count(*) from public.ob_cx_events where round_id = v_r2 and event_type = 'site_cancelado'
           and data = '{"pendentes": 1, "em_voo": 1, "presumido_usd": 0.032}'::jsonb) <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 cancel: o apply atrasado ============================
  v_caso := '10 o apply atrasado do claim cancelado: claim_perdido, custo real gravado e em spent_usd, presumido liquidado';
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho":"concluido","situacao":"fora_do_ar","motivo":"no_answer"}',
                                 '[{"fonte":"crawl4ai_scrape","creditos":0.5,"paginas":0,"ok":false,"motivo":"no_answer"}]',
                                 'suite-042', false);
  if not (v_j ->> 'claim_perdido')::boolean or not (v_j ->> 'presumido_liquidado')::boolean
     or not exists (select 1 from public.ob_cx_site_presumidos where claim_id = v_cl and liquidado_usd = 0.0005)
     or public.ob_cx_site_reservado(v_r2) <> 0
     or (select spent_usd from public.ob_cx_rounds where id = v_r2) <> 0.0005
     or exists (select 1 from public.ob_cx_sites where company_slug in (pg_temp._t42_s('e'), pg_temp._t42_s('f'))) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 cancel: de novo e as recusas ============================
  v_caso := '11 cancel de novo nao faz nada (0, sem evento novo); recusas dry_run_nulo, autor_obrigatorio, rodada_inexistente';
  v_j := public.ob_cx_site_cancel(v_r2, 'suite-042', false);
  if (v_j ->> 'cancelados')::int <> 0
     or (select count(*) from public.ob_cx_events where round_id = v_r2 and event_type = 'site_cancelado') <> 1 then
    raise exception 'FALHOU % (de novo): %', v_caso, v_j;
  end if;
  v_got := pg_temp._t42_try(format('select public.ob_cx_site_cancel(%L::uuid, ''x'', null)', v_r2));
  if v_got not like '22023|dry_run_nulo:%' then raise exception 'FALHOU % (dry_run): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_try(format('select public.ob_cx_site_cancel(%L::uuid, ''  '', true)', v_r2));
  if v_got not like '22023|autor_obrigatorio:%' then raise exception 'FALHOU % (autor): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_try(format('select public.ob_cx_site_cancel(%L::uuid, ''x'', true)', gen_random_uuid()));
  if v_got not like '22023|rodada_inexistente:%' then raise exception 'FALHOU % (rodada): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 12 cancel nao tira a rodada de ativa ============================
  v_caso := '12 cancel fecha a fila e NAO para a rodada (quem para e o enriquecimento_cancelado): rodada_ativa verdadeiro';
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r3, pg_temp._t42_s('d'), 'home');
  v_j := public.ob_cx_site_cancel(v_r3, 'suite-042', false);
  if not (v_j ->> 'rodada_ativa')::boolean or (v_j ->> 'pendentes')::int <> 1
     or public.ob_cx_site_has_work(array[v_r3]) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 causa cancelado ============================
  v_caso := '13 CHECK ob_cx_site_presumidos_causa_check aceita cancelado (042c) e continua recusando o resto';
  select pg_get_constraintdef(oid) into v_txt from pg_constraint where conname = 'ob_cx_site_presumidos_causa_check';
  v_got := pg_temp._t42_chk(format('insert into public.ob_cx_site_presumidos (claim_id, job_id, round_id, usd, causa) '
                                   || 'values (gen_random_uuid(), %L::uuid, %L::uuid, 0, ''sumiu'')', v_job, v_r2));
  if v_txt not like '%''cancelado''%' or v_got <> '23514|ob_cx_site_presumidos_causa_check' then
    raise exception 'FALHOU %: % / %', v_caso, v_txt, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 blindagem dos validadores ============================
  v_caso := '14 validadores e motivos (042e): imutaveis, search_path vazio, fechados para todos os papeis (o CHECK e o apply rodam '
         || 'como o dono)';
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_decisao_erro(jsonb)'::regprocedure, 'public.ob_cx_site_decisao_ok(jsonb)'::regprocedure,
                   'public.ob_cx_site_motivos_bom_alvo()'::regprocedure, 'public.ob_cx_site_motivo_legivel(text)'::regprocedure)
     and p.provolatile = 'i' and 'search_path=""' = any (p.proconfig)
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 4 then raise exception 'FALHOU %: %', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 15 blindagem do cancel ============================
  v_caso := '15 cancel e reler: SECURITY DEFINER, search_path fixo, lock_timeout, EXECUTE so service_role, dry_run DEFAULT true por ultimo';
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_reler(text[], uuid, text, boolean)'::regprocedure)
     and p.prosecdef and 'search_path=public, pg_temp' = any (p.proconfig) and 'lock_timeout=5s' = any (p.proconfig)
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and (p.proargnames)[p.pronargs] = 'p_dry_run' and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true';
  if v_n <> 2 then raise exception 'FALHOU %: %', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 16 corpos = arquivo ============================
  v_caso := '16 corpos vivos = arquivos 042b/042e (md5 de prosrc): apply, cancel, decisao_erro, decisao_ok, reler, motivos';
  select string_agg(p.proname, ', ' order by p.proname) into v_txt
    from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1)
     and md5(p.prosrc) <> split_part(m, ':', 2);
  select count(*) into v_n from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1);
  if v_txt is not null or v_n <> cardinality(c_md5) then raise exception 'FALHOU %: % (%)', v_caso, v_txt, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 17 apply v4: as recusas novas ============================
  v_caso := '17 apply v4 (042e): tokens na leitura do crawl4ai, tokens negativos, redirecionado sem url_lida ou que nao e '
         || 'booleano -> recusa nomeada; o CHECK de tokens na tabela isolado';
  select j.id, j.claim_id into v_job, v_cl from public.ob_cx_site_jobs j
   where j.round_id = v_r1 and j.company_slug = pg_temp._t42_s('d') and j.etapa = 'home';
  v_txt := 'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, %L::jsonb, ''suite-042'', false)';
  v_got := pg_temp._t42_try(format(v_txt, v_job, v_cl, '{"desfecho":"retentar","motivo":"crawl4ai_502"}',
                                   '[{"fonte":"crawl4ai_scrape","creditos":0,"ok":false,"tokens_entrada":10}]'));
  if v_got not like '22023|custo_invalido: chamada do crawl4ai leva creditos >= 0 (e nao cost_usd, modelo nem tokens)%' then
    raise exception 'FALHOU % (tokens no crawl4ai): %', v_caso, v_got;
  end if;
  v_got := pg_temp._t42_try(format(v_txt, v_job, v_cl, '{"desfecho":"retentar","motivo":"openrouter_http_5xx"}',
                                   '[{"fonte":"openrouter_site_home","cost_usd":0,"modelo":"m","ok":false,"tokens_saida":-1}]'));
  if v_got not like '22023|custo_invalido: tokens de 0 a 10 milhoes%' then raise exception 'FALHOU % (negativo): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_try(format(v_txt, v_job, v_cl, '{"desfecho":"concluido","situacao":"sem_site","motivo":"url_invalida","redirecionado":true}', '[]'));
  if v_got not like '22023|resultado_invalido: redirecionado so com url_lida%' then raise exception 'FALHOU % (sem url): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_try(format(v_txt, v_job, v_cl, '{"desfecho":"retentar","motivo":"sem_tempo","redirecionado":false}', '[]'));
  if v_got not like '22023|resultado_invalido: retentar nao leva situacao, decisao, resumo, aprofundar nem redirecionado%' then
    raise exception 'FALHOU % (retentar): %', v_caso, v_got;
  end if;
  v_got := pg_temp._t42_try(format(v_txt, v_job, v_cl, '{"desfecho":"concluido","situacao":"lido","url_lida":"https://d.example.com/","motivo":"decisao_indisponivel","redirecionado":"sim"}', '[]'));
  if v_got not like '22023|resultado_invalido: redirecionado e verdadeiro ou falso%' then raise exception 'FALHOU % (tipo): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_chk(format(
    'insert into public.ob_cx_site_calls (round_id, job_id, claim_id, company_slug, fonte, creditos, paginas, cost_usd, '
    || 'cost_usd_exato, ok, actor, tokens_entrada) values (%L::uuid, %L::uuid, gen_random_uuid(), %L, ''crawl4ai_scrape'', 0.5, 1, '
    || '0.0005, 0.0005, true, ''suite-042'', 10)', v_r1, v_job, pg_temp._t42_s('d')));
  if v_got <> '23514|ob_cx_site_calls_tokens_check'
     or exists (select 1 from public.ob_cx_site_calls where job_id = v_job) then
    raise exception 'FALHOU % (CHECK): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 18 ob_cx_site_reler ============================
  v_caso := '18 reler (042e): simula por padrao (nada muda); gravando invalida o cache (validade cai, nada apagado), reabre o '
         || 'job feito, cria o que falta, deixa o em voo e conta o sem cadastro; um evento so com contadores; a claim entrega '
         || 'de novo; a leitura nova zera invalidado_em; recusas';
  v_slug := 'zzt42' || v_tag || '-inexistente';
  select md5(string_agg(row(s.*)::text, '|' order by s.company_slug)) into v_h1 from public.ob_cx_sites s
   where s.company_slug like 'zzt42' || v_tag || '%';
  select md5(string_agg(row(j.*)::text, '|' order by j.id)) into v_h2 from public.ob_cx_site_jobs j where j.round_id = v_r1;
  v_j := public.ob_cx_site_reler(array[pg_temp._t42_s('a'), pg_temp._t42_s('b'), pg_temp._t42_s('e'), v_slug, ' '], v_r1);
  select md5(string_agg(row(s.*)::text, '|' order by s.company_slug)) into v_h3 from public.ob_cx_sites s
   where s.company_slug like 'zzt42' || v_tag || '%';
  if not (v_j ->> 'dry_run')::boolean or (v_j ->> 'empresas')::int <> 4 or (v_j ->> 'cache_invalidado')::int <> 1
     or (v_j ->> 'jobs_reabertos')::int <> 1 or (v_j ->> 'jobs_criados')::int <> 1 or (v_j ->> 'em_voo')::int <> 1
     or (v_j ->> 'sem_cadastro')::int <> 1 or v_h1 <> v_h3
     or v_h2 <> (select md5(string_agg(row(j.*)::text, '|' order by j.id)) from public.ob_cx_site_jobs j where j.round_id = v_r1)
     or exists (select 1 from public.ob_cx_events where round_id = v_r1 and event_type = 'site_releitura_pedida') then
    raise exception 'FALHOU % (simulado): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_reler(array[pg_temp._t42_s('a'), pg_temp._t42_s('b'), pg_temp._t42_s('e'), v_slug], v_r1, 'suite-042', false);
  if (v_j ->> 'dry_run')::boolean or (v_j ->> 'cache_invalidado')::int <> 1 or (v_j ->> 'jobs_reabertos')::int <> 1
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('a') and invalidado_em = now()
                      and valido_ate = now() and decisao = v_d0)
     or not exists (select 1 from public.ob_cx_site_jobs where round_id = v_r1 and company_slug = pg_temp._t42_s('a')
                      and etapa = 'home' and status = 'pendente' and tentativas = 0 and liberacoes = 0 and motivo is null)
     or not exists (select 1 from public.ob_cx_site_jobs where round_id = v_r1 and company_slug = pg_temp._t42_s('e')
                      and etapa = 'home' and status = 'pendente')
     or not exists (select 1 from public.ob_cx_site_jobs where round_id = v_r1 and company_slug = pg_temp._t42_s('b')
                      and etapa = 'home' and status = 'em_voo')
     or (select count(*) from public.ob_cx_events where round_id = v_r1 and event_type = 'site_releitura_pedida'
           and actor = 'suite-042'
           and data = '{"empresas": 4, "em_voo": 1, "ja_na_fila": 0, "jobs_criados": 1, "sem_cadastro": 1, "jobs_reabertos": 1, "cache_invalidado": 1}'::jsonb) <> 1 then
    raise exception 'FALHOU % (gravando): %', v_caso, v_j;
  end if;
  -- de novo: o cache ja esta invalidado e o job na fila - nada a fazer alem de contar
  v_j := public.ob_cx_site_reler(array[pg_temp._t42_s('a')], v_r1, 'suite-042', false);
  if (v_j ->> 'cache_invalidado')::int <> 0 or (v_j ->> 'ja_na_fila')::int <> 1 then
    raise exception 'FALHOU % (de novo): %', v_caso, v_j;
  end if;
  -- a claim entrega a releitura (o cache invalidado nao e reaproveitado) e a leitura nova zera a invalidacao
  v_j := public.ob_cx_site_claim(v_worker, 4, 420, array[v_r1], 'suite-042', false);
  select (x ->> 'job_id')::uuid, (x ->> 'claim_id')::uuid into v_job, v_cl
    from jsonb_array_elements(v_j -> 'itens') x where x ->> 'company_slug' = pg_temp._t42_s('a') and x ->> 'etapa' = 'home';
  if v_job is null or (v_j ->> 'reaproveitados')::int <> 0 then raise exception 'FALHOU % (claim): %', v_caso, v_j; end if;
  v_j := public.ob_cx_site_apply(v_job, v_cl, jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido',
           'url_lida', 'https://a.example.com/', 'modelo', 'm', 'decisao', jsonb_set(v_d0, '{bom_alvo,motivo}', '"sinal_da_oferta"'),
           'redirecionado', false), '[]', 'suite-042', false);
  if v_j ->> 'status' <> 'feito'
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t42_s('a') and invalidado_em is null
                      and valido_ate > now() and decisao #>> '{bom_alvo,motivo}' = 'sinal_da_oferta'
                      and not redireciona_outro_dominio) then
    raise exception 'FALHOU % (leitura nova): %', v_caso, v_j;
  end if;
  -- recusas
  v_got := pg_temp._t42_try(format('select public.ob_cx_site_reler(array[%L], %L::uuid, ''x'', null)', pg_temp._t42_s('a'), v_r1));
  if v_got not like '22023|dry_run_nulo:%' then raise exception 'FALHOU % (dry_run): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_try('select public.ob_cx_site_reler(array['' '']::text[])');
  if v_got not like '22023|empresas_obrigatorias:%' then raise exception 'FALHOU % (lista): %', v_caso, v_got; end if;
  v_got := pg_temp._t42_try(format('select public.ob_cx_site_reler(array[%L], %L::uuid)', pg_temp._t42_s('a'), gen_random_uuid()));
  if v_got not like '22023|rodada_inexistente:%' then raise exception 'FALHOU % (rodada): %', v_caso, v_got; end if;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r3, 'enriquecendo', 'enriquecimento_cancelado', 'suite-042', '{}'::jsonb);
  v_got := pg_temp._t42_try(format('select public.ob_cx_site_reler(array[%L], %L::uuid)', pg_temp._t42_s('a'), v_r3));
  if v_got not like '22023|rodada_inativa:%' then raise exception 'FALHOU % (inativa): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 19 a lista de motivos e a traducao ============================
  v_caso := '19 motivos (042e): a lista fechada (7, os 3 de sim primeiro), cada codigo com traducao legivel propria, '
         || 'o desconhecido volta como veio; o CHECK recusa a v2 com motivo livre';
  if public.ob_cx_site_motivos_bom_alvo() <> array['setor_da_oferta','sinal_da_oferta','pouca_informacao','concorrente',
                                                   'contraindicacao_em_todas','fora_dos_setores','nao_e_potencial_cliente']
     or exists (select 1 from unnest(public.ob_cx_site_motivos_bom_alvo()) m
                 where public.ob_cx_site_motivo_legivel(m) = m or char_length(public.ob_cx_site_motivo_legivel(m)) < 20)
     or (select count(distinct public.ob_cx_site_motivo_legivel(m)) from unnest(public.ob_cx_site_motivos_bom_alvo()) m) <> 7
     or public.ob_cx_site_motivo_legivel('outro') <> 'outro' then
    raise exception 'FALHOU %', v_caso;
  end if;
  v_got := pg_temp._t42_chk(format('insert into public.ob_cx_sites (company_slug, url_lida, situacao, decisao, modelo_home) '
                                   || 'values (%L, ''https://g.example.com/'', ''lido'', %L::jsonb, ''m'')', pg_temp._t42_s('f'),
                                   jsonb_set(v_d0, '{bom_alvo,motivo}', '"Seguradora regulada."')::text));
  if v_got <> '23514|ob_cx_sites_decisao_conteudo_check' then raise exception 'FALHOU % (CHECK): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ placar ============================
  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 042: % de %', v_ok, c_total;
  end if;
  raise exception 'PLACAR 042 (decisao, prompt, cancel da leitura do site): %/% PASS', v_ok, c_total;
end $suite$;
