-- =============================================================================
-- 055_ob_cx_revisao2_trechos.test.sql - Tarefa 8.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite da coluna "Trechos do site (para conferir a mensagem)" da revisao 2 (055): a regra do nome de pessoa no trecho igual a
-- do temPessoa da ob-cx-ai (os casos de `c_casos` sao os MESMOS que a Node 028, caso 15, confere contra o index.ts publicado), a
-- celula (ordem, repeticao, nome de pessoa, sem endereco, data no fuso de Sao Paulo, vazia = NULL), a chave `trechos_site` na
-- planilha da revisao 2 (uma vez por empresa, o objeto do ob_cx_site_da_pessoa) e NULA na revisao 1, as linhas do
-- ob_cx_copy_review_rows com ela, a blindagem e "nada vivo mudou" com a prova reversa da ob_cx_review_row_values.
-- O custo por empresa com os trechos e medido na 025 (caso 34: a rodada do volume esta em `copy`, 600 empresas com site).
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. Fixture SINTETICA (conta
-- t-cx-suite-055-*, empresas e pessoas zzt55*) e TERMINA SEMPRE EM `raise exception`: o placar sai na mensagem e tudo volta
-- atras. Nao remove linha nenhuma, nao chama a rede.
-- =============================================================================
do $suite$
declare
  c_total constant int := 7;
  -- >>> os casos da regra do nome de pessoa: [texto, o que o temPessoa da ob-cx-ai v9 diz] (a 028 le esta linha)
  c_casos constant jsonb := '[["CEO João Silva fundou a empresa",true],["Nosso CEO, Ana Maria, diz",true],["Fundadora Maria das Dores",true],["Sócio Pedro Álvares",true],["SÓCIO Pedro Álvares",true],["Dra. Beatriz Souza atende",true],["o diretor Carlos e Silva",true],["Head de Dados Lucas Ferreira",true],["CEOs de grandes empresas confiam",false],["Mais de 200 clientes no Brasil",false],["Somos uma seguradora com sede em Curitiba",false],["Atendemos Grupo Pão de Açúcar",false],["Founder & CEO",false],["a vp de vendas",false],["VP Mariana Costa",true],["Presidente do Conselho Fiscal",true],["gerente de projetos joão silva",false],["Diretor-Presidente Roberto Lima",true],["Chairman Emeritus",true],["Éder Ávila, CTO",true],["cto da empresa",false],["co-founder Ana Lima",true],["Cofounder Ana Lima",true],["Sra. Helena Rocha",true]]';
  -- corpos: as novas = arquivo 055; a viva mudada; e os vizinhos que NAO podem ter mudado
  c_md5 constant text[] := array[
    'ob_cx_tem_pessoa:0e0638020be304a8e206d5370e223162', 'ob_cx_site_trechos_celula:c92b2123d3e06dacb75407f8d38402af',
    'ob_cx_review_row_values:db181daa753f13c2deca25d09f7bdda3',
    'ob_cx_apply_review:70e48a8b715d3e2d2a3483393552ee6c', 'ob_cx_apply_copy_review:ad7884188516e6a91caccb3f8869900a',
    'ob_cx_review_rows:d4337477ebd806fd4fc7fae1c8f0d76f', 'ob_cx_copy_review_rows:cdd9e3900632ba783a528e64975341ac',
    'ob_cx_site_da_pessoa:4c41b0ddc0a53473888fba3ab0c7a382', 'ob_cx_pessoa:7cd007b86d8718f6fc6242719ade0908',
    'ob_cx_site_celulas:4bbf1e31d131e11ab8562e34371c33d5', 'ob_cx_porte_planilha:a2dd8a6a2e1e3d4eb0817274d368e6fb'];
  -- uma decisao VALIDA (versao 2, a da 049) e um resumo com UM gancho
  v_dec    jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"TRECHO-SETOR somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"TRECHO-VENDE seguro auto","url":"https://www.x.com.br/"},"publico":{"valor":"empresas","trecho":"TRECHO-PUBLICO para empresas","url":"https://www.x.com.br/"},"potencial_cliente":{"valor":"sim","trecho":"TRECHO-POTENCIAL somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"TRECHO-CONCORRENTE seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"TRECHO-REGULADO autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"TRECHO-LEGADO desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"TRECHO-PAISES em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"TRECHO-BOMALVO somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  v_res    jsonb := '{"versao":1,"ofertas":[{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":"alta","motivo":"MOTIVO-ADERENCIA atendimento com fila","evidencias":[{"trecho":"TRECHO-EVID central de atendimento 24 horas","url":"https://www.x.com.br/ti"}]}],"ganchos":[{"fato":"FATO-GANCHO lancou o app Exemplo","trecho":"TRECHO-GANCHO lancamos o app Exemplo","url":"https://www.x.com.br/ti"}],"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/ti","nivel":2}],"descartados":{"evidencias":0,"ganchos":0}}';
  v_card   jsonb := '{"tom":"direta","tratamento":"você","abertura":"Oi","fechamento":"pergunta","tamanho":"curto","vocabulario":[],"evita":[],"exemplos_de_frase":[]}';
  c_esp_a  constant text := E'Do site da empresa, lido em 21/10/2026:\n'
                         || E'• "TRECHO-SETOR somos uma seguradora" (https://www.x.com.br/)\n'
                         || E'• "TRECHO-VENDE seguro auto" (https://www.x.com.br/)\n'
                         || E'• "TRECHO-PUBLICO para empresas" (https://www.x.com.br/)\n'
                         || '• "TRECHO-GANCHO lancamos o app Exemplo" (https://www.x.com.br/ti)';
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_n      int;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_r      uuid;   -- em copy
  v_p      uuid;   -- em pontuada
  v_x      jsonb;
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t55_s(p_tag text, p text) returns text
  language sql immutable as $f$ select 'zzt55' || p_tag || '-' || p $f$;
  -- a celula de uma pessoa na planilha da rodada (o que a edge leria)
  create function pg_temp._t55_cel(p_round uuid, p_pid text) returns text
  language sql as $f$
    select coalesce(v.valores ->> 'trechos_site', '-')
      from public.ob_cx_review_row_values(p_round) v
      join public.ob_cx_round_items it on it.id = v.item_id
     where it.public_identifier = p_pid
  $f$;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-055-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 055', 'br', true);
  -- empresas: a (site v2 valido, com o deep), b (sem site lido), d (fora do ar: sem decisao)
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website)
  select pg_temp._t55_s(v_tag, l), 'https://www.linkedin.com/company/' || pg_temp._t55_s(v_tag, l), 'Empresa ' || upper(l),
         'https://' || pg_temp._t55_s(v_tag, l) || '.example.com/'
    from unnest(array['a', 'b', 'd']) l;
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, resumo, modelo_home, modelo_resumo,
                                  lido_em, aprofundado_em, aprofundar)
  values (pg_temp._t55_s(v_tag, 'a'), 'https://x/', 'https://www.x.com.br/', 'lido', v_dec, v_res, 'm', 'm',
          '2026-10-21T15:00:00Z', now(), true);
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, lido_em)
  values (pg_temp._t55_s(v_tag, 'd'), 'https://x/', null, 'fora_do_ar', now());
  insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug)
  select pg_temp._t55_s(v_tag, p), 'CTO', 'Empresa', pg_temp._t55_s(v_tag, e)
    from (values ('pa1', 'a'), ('pa2', 'a'), ('pb', 'b'), ('pd', 'd')) x(p, e);
  -- R: em copy (o caminho da 035); P: em pontuada, com as mesmas pessoas
  v_r := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', null, 'suite-055', null, false) ->> 'round_id')::uuid;
  v_p := (public.ob_cx_round_create(v_acc, 'agentes-de-ia', 'pt-BR', null, 'suite-055', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'revisao1' where id = v_r;
  insert into public.ob_cx_voices (unipile_account_id, status, card, approved_at, approved_by)
  values (v_acc, 'aprovado', v_card, now(), 'suite-055');
  update public.ob_cx_rounds set voice_id = (select id from public.ob_cx_voices where unipile_account_id = v_acc and status = 'aprovado'),
                                 voice_snapshot = v_card, phase = 'voz' where id = v_r;
  update public.ob_cx_rounds set copy_toques = 2, copy_char_limit = 600, phase = 'copy' where id = v_r;
  v_x := jsonb_build_object('t1', 'Oi, tudo bem?', 't2', 'Voltando aqui.');
  insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa, copy)
  select v_r, pg_temp._t55_s(v_tag, p), 'copy_pronto', 80, 'CTO da Empresa.', v_x
    from unnest(array['pa1', 'pa2', 'pb', 'pd']) p;
  update public.ob_cx_rounds set phase = 'pontuada' where id = v_p;
  insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa)
  select v_p, pg_temp._t55_s(v_tag, p), 'pontuado', 80, 'CTO da Empresa.' from unnest(array['pa1', 'pa2', 'pb', 'pd']) p;

  -- ============================ 01 o nome de pessoa: paridade com a ob-cx-ai ============================
  v_caso := '01 ob_cx_tem_pessoa = o temPessoa da ob-cx-ai v9 nos casos de c_casos (a 028 confere os mesmos contra o index.ts)';
  if jsonb_array_length(c_casos) < 20 then raise exception 'FALHOU %: poucos casos', v_caso; end if;
  select string_agg(x ->> 0, ' | ') into v_got
    from jsonb_array_elements(c_casos) x
   where public.ob_cx_tem_pessoa(x ->> 0) is distinct from (x ->> 1)::boolean;
  if v_got is not null then raise exception 'FALHOU %: divergem: %', v_caso, v_got; end if;
  if public.ob_cx_tem_pessoa(null) is distinct from false then raise exception 'FALHOU %: nulo nao e falso', v_caso; end if;
  -- os dois lados contam: so cargo nao basta, so nome nao basta
  if (select count(*) filter (where (x ->> 1)::boolean) from jsonb_array_elements(c_casos) x) < 8
     or (select count(*) filter (where not (x ->> 1)::boolean) from jsonb_array_elements(c_casos) x) < 8 then
    raise exception 'FALHOU %: os casos nao cobrem os dois lados', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 a celula ============================
  v_caso := '02 ob_cx_site_trechos_celula: setor, vende, publico e ganchos na ordem, sem repetir, sem nome de pessoa, sem endereco quando nao ha, data em Sao Paulo; vazia = NULL';
  v_got := public.ob_cx_site_trechos_celula(jsonb_build_object(
             'setor',   jsonb_build_object('valor', 'seguros', 'trecho', 'Somos uma seguradora', 'url', 'https://u1/'),
             'vende',   jsonb_build_object('valor', 'servico', 'trecho', ' Somos uma seguradora ', 'url', 'https://u1/'),
             'publico', jsonb_build_object('valor', 'empresas', 'trecho', 'CEO João Silva fundou a empresa', 'url', 'https://u1/'),
             'ganchos', jsonb_build_array(jsonb_build_object('trecho', 'Lançamos o app em 2021', 'url', 'https://u2/'),
                                          jsonb_build_object('trecho', 'sem endereço', 'url', null),
                                          'texto solto',
                                          jsonb_build_object('trecho', '   ', 'url', 'https://u3/'))),
           '2026-10-21T02:30:00Z');
  if v_got is distinct from E'Do site da empresa, lido em 20/10/2026:\n• "Somos uma seguradora" (https://u1/)\n'
                            || E'• "Lançamos o app em 2021" (https://u2/)\n• "sem endereço"' then
    raise exception 'FALHOU %: veio %', v_caso, v_got;
  end if;
  if public.ob_cx_site_trechos_celula(null, now()) is not null or public.ob_cx_site_trechos_celula('{}', now()) is not null
     or public.ob_cx_site_trechos_celula('[]', now()) is not null or public.ob_cx_site_trechos_celula('"x"', now()) is not null
     or public.ob_cx_site_trechos_celula('{"setor": {"trecho": "Diretor Carlos Lima aprova"}}', now()) is not null then
    raise exception 'FALHOU %: celula sem trecho nao e NULL', v_caso;
  end if;
  if public.ob_cx_site_trechos_celula('{"setor": {"trecho": "Somos uma seguradora"}}', null)
     is distinct from E'Do site da empresa, lido em data desconhecida:\n• "Somos uma seguradora"' then
    raise exception 'FALHOU %: sem data', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 a planilha da revisao 2 ============================
  v_caso := '03 trechos_site na rodada em copy: a empresa com site lido traz os trechos do objeto da copy (ob_cx_site_da_pessoa); a mesma empresa, o mesmo texto; sem leitura valida, NULL';
  if pg_temp._t55_cel(v_r, pg_temp._t55_s(v_tag, 'pa1')) is distinct from c_esp_a
     or pg_temp._t55_cel(v_r, pg_temp._t55_s(v_tag, 'pa2')) is distinct from c_esp_a then
    raise exception 'FALHOU %: veio %', v_caso, pg_temp._t55_cel(v_r, pg_temp._t55_s(v_tag, 'pa1'));
  end if;
  if pg_temp._t55_cel(v_r, pg_temp._t55_s(v_tag, 'pb')) <> '-' or pg_temp._t55_cel(v_r, pg_temp._t55_s(v_tag, 'pd')) <> '-' then
    raise exception 'FALHOU %: sem leitura valida e nao veio vazia', v_caso;
  end if;
  -- e o mesmo texto que a copy recebe: os trechos de setor/vende/publico/ganchos do objeto do site da pessoa
  v_j := public.ob_cx_site_da_pessoa(pg_temp._t55_s(v_tag, 'a'), (select offer_snapshot from public.ob_cx_rounds where id = v_r));
  if public.ob_cx_site_trechos_celula(v_j, '2026-10-21T15:00:00Z') is distinct from c_esp_a then
    raise exception 'FALHOU %: a celula nao sai do objeto da copy', v_caso;
  end if;
  -- a chave existe em todas as linhas (nula ou nao) e o resto das chaves e o de antes + ela
  if exists (select 1 from public.ob_cx_review_row_values(v_r) v
              where (select array_agg(k order by k) from jsonb_object_keys(v.valores) k)
                    <> array['bom_alvo','cargo','concorrente','em_campanha','empresa','id','idioma','industria','ja_respondeu','justificativa',
                             'motivo','nome','nota','oferta','ofertas_site','paises_site','perfil','porte','potencial_cliente','setor_site',
                             'trechos_site']) then
    raise exception 'FALHOU %: as chaves nao sao as 20 de antes + trechos_site', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 a revisao 1 nao paga a conta ============================
  v_caso := '04 trechos_site e NULO na rodada fora de copy/revisao2 (a planilha da revisao 1 nao calcula os trechos)';
  select count(*) into v_n from public.ob_cx_review_row_values(v_p) v where v.valores ->> 'trechos_site' is not null;
  if v_n <> 0 or (select count(*) from public.ob_cx_review_row_values(v_p)) <> 4 then
    raise exception 'FALHOU %: % com trechos', v_caso, v_n;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 as linhas da revisao 2 ============================
  v_caso := '05 ob_cx_copy_review_rows: as linhas levam trechos_site (a edge v7 poe a coluna ao lado das mensagens)';
  v_j := public.ob_cx_copy_review_rows(v_r);
  if (v_j ->> 'total')::int <> 4
     or (select count(*) from jsonb_array_elements(v_j -> 'linhas') l where l ? 'trechos_site') <> 4
     or (select count(*) from jsonb_array_elements(v_j -> 'linhas') l where l ->> 'trechos_site' = c_esp_a) <> 2 then
    raise exception 'FALHOU %: %', v_caso, v_j ->> 'total';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 06 blindagem ============================
  v_caso := '06 as duas novas: search_path fixo, fechadas para todos os papeis (so o dono roda a planilha); a viva segue com o mesmo ACL';
  select count(*) into v_n
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('ob_cx_tem_pessoa', 'ob_cx_site_trechos_celula')
     and exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')
     and not p.prosecdef
     and not has_function_privilege('anon', p.oid, 'EXECUTE')
     and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 2 then raise exception 'FALHOU %: (achei %)', v_caso, v_n; end if;
  if has_function_privilege('anon', 'public.ob_cx_review_row_values(uuid)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.ob_cx_review_row_values(uuid)', 'EXECUTE')
     or not (select prosecdef from pg_proc where oid = 'public.ob_cx_review_row_values(uuid)'::regprocedure) then
    raise exception 'FALHOU %: o ACL da ob_cx_review_row_values mudou', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 nada vivo mudou ============================
  v_caso := '07 os corpos: as novas e a viva = arquivo 055, os vizinhos com o md5 de antes; desfazer as 3 trocas devolve o corpo da 053e';
  foreach v_got in array c_md5 loop
    if not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname = 'public' and p.proname = split_part(v_got, ':', 1) and md5(p.prosrc) = split_part(v_got, ':', 2)) then
      raise exception 'FALHOU %: % mudou', v_caso, split_part(v_got, ':', 1);
    end if;
  end loop;
  select md5(replace(replace(replace(prosrc,
           E'           public.ob_cx_site_celulas(st.decisao, st.resumo, r.offer_snapshot, cat.j, st.url_lida, st.redireciona_outro_dominio) as cel,\n'
           || E'           -- 055 (8.0): os trechos do site que a mensagem pode citar - so para a planilha da revisao 2 (rodada em copy/revisao2)\n'
           || E'           case when r.phase in (''copy'', ''revisao2'')\n'
           || E'                then public.ob_cx_site_trechos_celula(public.ob_cx_site_da_pessoa(c.company_slug, r.offer_snapshot), st.lido_em) end as trechos\n',
           E'           public.ob_cx_site_celulas(st.decisao, st.resumo, r.offer_snapshot, cat.j, st.url_lida, st.redireciona_outro_dominio) as cel\n'),
           E'      left join lateral (select s.decisao, s.resumo, s.url_lida, s.redireciona_outro_dominio, s.lido_em\n',
           E'      left join lateral (select s.decisao, s.resumo, s.url_lida, s.redireciona_outro_dominio\n'),
           E'           ''trechos_site'',      em.trechos,\n', ''))
    into v_got
    from pg_proc where oid = 'public.ob_cx_review_row_values(uuid)'::regprocedure;
  if v_got <> '561054224e8055d55fb6cc8748a2159e' then raise exception 'FALHOU %: prova reversa deu %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  raise exception 'PLACAR 055 %/% - suite encerrada com rollback (nada fica gravado)', v_ok, c_total;
end $suite$;
