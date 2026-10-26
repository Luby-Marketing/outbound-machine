-- =============================================================================
-- 013_ob_cx_screen.test.sql - Tarefa 4.0 (prd-campanha-conexoes).  NAO E MIGRACAO.
-- Suite da triagem: ob_cx_linkedin_ident, ob_cx_block_match, ob_cx_screen_verdicts e
-- ob_cx_screen (013_ob_cx_screen.sql).
--
-- Como rodar: no envelope de md5 pelo execute_sql, ou colado no SQL Editor. Fixture
-- SINTETICA (conta de teste em li_senders, rodadas criadas pela RPC, leads, campanhas,
-- matriculas e linhas de block_company com o prefixo zzt13), e TERMINA EM `raise
-- exception`: o placar sai na mensagem e tudo volta atras. Nao apaga linha (o execute_sql
-- do MCP recusa bloco com a palavra do apagamento).
--
-- A rodada principal (R1) tem 32 itens 'listado', um por regra, e 3 que ja tinham saido
-- antes (fora_da_rede, perfil_nao_encontrado, removido). O veredito esperado de CADA item
-- esta escrito na asercao 06 - a suite nao confere so "bate com o dono", confere o motivo.
-- Depois do review (04_task_review.md): 2a empresa atual (M2), supressao por URL e por
-- dominio (M3), motivo_detalhe (M4, asercao 14), site com porta/query (m4), as fontes de
-- supressao pelo catalogo (15) e determinismo na rodada de 32 itens (06).
-- 5.0 de prd-site-empresa-e-ofertas (047, 21/10/2026): a triagem ESPERA os sites (casos 16-18: a pendencia de
-- ob_cx_site_pendencia - homes e deeps a criar, jobs abertos, a parada por configuracao, o "sim" cancelado) e corta
-- empresa_concorrente na prioridade bloqueada > concorrente > opt-out (19); "nao e bom alvo" so e contado. O resultado
-- ganhou a chave `site` (os casos 10 e 11 a conferem a parte). As rodadas novas (R6-R10) nao tocam a R1 de 32 itens.
-- O review da 5.0 (047b, 22/10/2026): M1 - sem NENHUM "sim" a triagem RECUSA (`leitura_do_site_nao_autorizada`) quando ha
-- empresa com site sem leitura valida: o caso 16 passou a exigir a recusa; as empresas com site da R1 entram com a leitura
-- valida no cache (a rede "ja lida", que passa sem o "sim") e a R9 do caso 19 com o "sim" cancelado (a leitura vencida
-- da concv nao segura). m5 - o motivo_detalhe do concorrente guarda a confianca (19). O teto que acaba no meio esta na 045 (15).
-- =============================================================================
do $suite$
declare
  c_total  constant int := 19;
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_exp    jsonb;
  v_exp_cont jsonb;
  v_map    jsonb;
  v_n3     int;
  v_acc    text := 't-cx-suite-013-' || replace(gen_random_uuid()::text, '-', '');
  v_r0 uuid; v_r1 uuid; v_r2 uuid; v_r3 uuid; v_r4 uuid; v_r5 uuid;
  v_c1 uuid; v_c2 uuid; v_s1 uuid; v_s2 uuid;
  v_l  uuid;
  v_lcamp uuid;
  v_md5a text; v_md5b text;
  v_n int; v_n2 int;
  v_row record;
  -- 5.0: uma decisao da home VALIDA (a D0 da 042) e as variantes que a triagem le
  v_dv  jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"publico":null,"potencial_cliente":{"valor":"sim","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  v_dconc jsonb;
  v_dnao  jsonb;
  v_drede jsonb;
  v_r6 uuid; v_r7 uuid; v_r8 uuid; v_r9 uuid; v_r10 uuid;
  v_lido timestamptz;
begin
  create function pg_temp._t13_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t13_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  -- item 'listado' + perfil (cache global, chave zzt13 - nao colide com a rede real)
  create function pg_temp._t13_item(p_round uuid, p_pid text, p_company text, p_slug text default null)
  returns void language sql as $f$
    insert into public.ob_cx_round_items (round_id, public_identifier) values (p_round, p_pid);
    insert into public.ob_cx_profiles (public_identifier, title, company_name, company_slug)
    values (p_pid, 'Cargo', p_company, p_slug)
    on conflict (public_identifier) do nothing;
  $f$;

  create function pg_temp._t13_lead(p_url text, p_email text, p_company text,
                                    p_dnc boolean default false, p_unsub boolean default false)
  returns uuid language sql as $f$
    insert into public.ob_leads (linkedin_url, email, company, do_not_contact, unsubscribed)
    values (p_url, p_email, p_company, p_dnc, p_unsub) returning id;
  $f$;

  create function pg_temp._t13_md5(p_round uuid) returns text
  language sql as $f$
    select md5(coalesce((select string_agg(row(it.*)::text, ',' order by it.id)
                           from public.ob_cx_round_items it where it.round_id = p_round), '')
               || (select phase from public.ob_cx_rounds where id = p_round)
               || (select count(*)::text from public.ob_cx_events where round_id = p_round));
  $f$;

  -- ============================ fixture ============================
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 013', 'br', true);
  -- 21/10/2026 (039c): o upsert do FORMATO 2
  perform public.ob_offers_luby_upsert('zzt13-outra', 'Oferta de teste 013', 'Resolve um problema de teste',
                                       array['software_produto'], '{"BR": 200}'::jsonb, array['CTO'], null,
                                       '[{"texto": "sinal de teste", "onde": "perfil", "peso": "forte"}]'::jsonb,
                                       array['contra de teste'], array['BR'], 'suite-013', false);

  v_r0 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r4 := (public.ob_cx_round_create(v_acc, 'zzt13-outra', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r5 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id in (v_r0, v_r1);
  update public.ob_cx_rounds set phase = 'revisao1' where id in (v_r2, v_r4);
  update public.ob_cx_rounds set phase = 'abortada', aborted_reason = 'suite 013' where id = v_r3;
  update public.ob_cx_rounds set phase = 'listada' where id = v_r5;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r5, 'listada', 'rede_listada', 'suite-013', '{"queda_suspeita": true}');

  insert into public.block_company (company_name, domain, motivo, market, blocked, origem, atualizado_por) values
    ('Zzt13 Bloq',             'zzt13bloq.com', 'cliente',     'br', true,  'manual', 'suite-013'),
    ('Zzt13 Nome Sem Dominio', null,            'parceiro',    'br', true,  'manual', 'suite-013'),
    ('Zzt13 Dom Dois',         'zzt13dom2.com', 'concorrente', 'us', true,  'manual', 'suite-013'),
    ('Zzt13 Liberada',         'zzt13lib.com',  'ex-cliente',  'us', false, 'manual', 'suite-013');

  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website) values
    ('zzt13-co-pagina', 'https://www.linkedin.com/company/zzt13-co-pagina', 'Zzt13 Nome Sem Dominio', null),
    ('zzt13-co-site',   'https://www.linkedin.com/company/zzt13-co-site',   'Xpto Zzt13', 'https://www.zzt13bloq.com/sobre'),
    ('zzt13-co-supdom', 'https://www.linkedin.com/company/zzt13-co-supdom', 'Supdom Zzt13', 'http://zzt13supdom.com:8080?x=1'),
    ('zzt13-co-bounce', 'https://www.linkedin.com/company/zzt13-co-bounce', 'Bounce Zzt13', 'zzt13bounce.com');
  -- review M1 da 5.0: a R1 nunca recebe o "sim" - as empresas dela com site entram com a leitura VALIDA no cache (a D0: nao
  -- concorrente, bom alvo), a rede ja lida; sem isso a triagem recusaria com leitura_do_site_nao_autorizada (caso 16)
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, modelo_home, lido_em, aprofundar)
  select s, 'https://x/', 'https://' || s || '.example.com/', 'lido', v_dv, 'm', now(), false
    from unnest(array['zzt13-co-site', 'zzt13-co-supdom', 'zzt13-co-bounce']) s;
  insert into public.ob_suppression (type, value, reason) values
    ('linkedin_url', 'https://www.linkedin.com/in/ZZT13-SUP-URL/', 'manual'),
    ('domain',       'zzt13supdom.com',                            'unsubscribe'),
    ('domain',       'zzt13bounce.com',                            'bounce');

  insert into public.ob_campaigns (name, status) values ('[TESTE] cx 013 pausada', 'paused') returning id into v_c1;
  insert into public.ob_campaigns (name, status) values ('[TESTE] cx 013 arquivada', 'archived') returning id into v_c2;
  insert into public.ob_sequences (campaign_id, version) values (v_c1, 'A') returning id into v_s1;
  insert into public.ob_sequences (campaign_id, version) values (v_c2, 'A') returning id into v_s2;

  -- R1: um item por regra (o esperado de cada um esta na asercao 06)
  perform pg_temp._t13_item(v_r1, 'zzt13-bloq-nome',    'Zzt13 Bloq Ltda');
  perform pg_temp._t13_item(v_r1, 'zzt13-bloq-pagina',  'Outra Coisa Zzt13', 'zzt13-co-pagina');
  perform pg_temp._t13_item(v_r1, 'zzt13-bloq-site',    'Xpto Zzt13',        'zzt13-co-site');
  perform pg_temp._t13_item(v_r1, 'zzt13-luby',         'Luby Software');
  perform pg_temp._t13_item(v_r1, 'zzt13-luby-us',      'Luby US LLC');
  perform pg_temp._t13_item(v_r1, 'zzt13-dono-nome',    'Empresa Nova Zzt13');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-dono-nome', null, 'Zzt13 Bloq');
  perform pg_temp._t13_item(v_r1, 'zzt13-dono-email',   'Qualquer Zzt13');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-dono-email', 'pessoa@zzt13dom2.com', 'Qualquer Zzt13');
  perform pg_temp._t13_item(v_r1, 'zzt13-opt-dnc',      'Neutra Zzt13 A');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-opt-dnc/', null, null, true);
  perform pg_temp._t13_item(v_r1, 'zzt13-opt-unsub',    'Neutra Zzt13 B');
  perform pg_temp._t13_lead('HTTP://LINKEDIN.COM/IN/ZZT13-OPT-UNSUB?trk=1', null, null, false, true);
  perform pg_temp._t13_item(v_r1, 'zzt13-opt-sub',      'Neutra Zzt13 C');
  perform pg_temp._t13_lead('https://br.linkedin.com/in/zzt13-opt-sub/pt', null, null, true);
  perform pg_temp._t13_item(v_r1, 'zzt13-jos%c3%a9',    'Neutra Zzt13 D');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-josé', null, null, true);
  perform pg_temp._t13_item(v_r1, 'zzt13-opt-enr',      'Neutra Zzt13 E');
  v_l := pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-opt-enr', null, null);
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values (v_l, v_c1, v_s1, 'unsubscribed');
  perform pg_temp._t13_item(v_r1, 'zzt13-abord',        'Neutra Zzt13 F');
  perform pg_temp._t13_item(v_r1, 'zzt13-abord-abortada', 'Neutra Zzt13 G');
  perform pg_temp._t13_item(v_r1, 'zzt13-abord-outra',  'Neutra Zzt13 H');
  perform pg_temp._t13_item(v_r1, 'zzt13-abord-pont',   'Neutra Zzt13 I');
  perform pg_temp._t13_item(v_r1, 'zzt13-sem-emp',      null);
  perform pg_temp._t13_item(v_r1, 'zzt13-nao-latino',   '株式会社ゼット');
  perform pg_temp._t13_item(v_r1, 'zzt13-resp',         'Neutra Zzt13 J');
  v_l := pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-resp', null, null);
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values (v_l, v_c1, v_s1, 'replied');
  perform pg_temp._t13_item(v_r1, 'zzt13-camp',         'Neutra Zzt13 K');
  v_lcamp := pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-camp', null, null);
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values
    (v_lcamp, v_c1, v_s1, 'active'), (v_lcamp, v_c2, v_s2, 'active');
  perform pg_temp._t13_item(v_r1, 'zzt13-limpo',        'Neutra Zzt13 L');
  -- prioridade
  perform pg_temp._t13_item(v_r1, 'zzt13-p-bloq-opt',   'Neutra Zzt13 M');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-p-bloq-opt', null, 'Zzt13 Bloq', true);
  perform pg_temp._t13_item(v_r1, 'zzt13-p-perfil-bloq', 'Zzt13 Bloq S.A.');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-p-perfil-bloq', null, null, true);
  perform pg_temp._t13_item(v_r1, 'zzt13-p-opt-abord',  'Neutra Zzt13 N');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-p-opt-abord', null, null, true);
  perform pg_temp._t13_item(v_r1, 'zzt13-p-abord-sem',  null);
  perform pg_temp._t13_item(v_r1, 'zzt13-p-bloq-resp',  'Neutra Zzt13 O');
  v_l := pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-p-bloq-resp', null, 'Zzt13 Bloq');
  insert into public.ob_enrollments (lead_id, campaign_id, sequence_id, status) values (v_l, v_c1, v_s1, 'replied');
  -- review M2: a 2a empresa ATUAL conta (nome e site da pagina); a passada nao
  perform pg_temp._t13_item(v_r1, 'zzt13-luby-2a',      'Neutra Zzt13 P');
  update public.ob_cx_profiles set experience = '[{"empresa":"Neutra Zzt13 P","fim":"Present"},{"empresa":"Luby Software","fim":"Present"}]'
   where public_identifier = 'zzt13-luby-2a';
  perform pg_temp._t13_item(v_r1, 'zzt13-luby-passado', 'Neutra Zzt13 Q');
  update public.ob_cx_profiles set experience = '[{"empresa":"Luby","fim":"Mar 2020"}]'
   where public_identifier = 'zzt13-luby-passado';
  perform pg_temp._t13_item(v_r1, 'zzt13-exp-site',     'Neutra Zzt13 R');
  update public.ob_cx_profiles set experience = '[{"empresa":"Outra Zzt13 R","empresa_slug":"zzt13-co-site","fim":null}]'
   where public_identifier = 'zzt13-exp-site';
  -- review M3: ob_suppression por valor (sem lead nenhum); m4: site com porta e query
  perform pg_temp._t13_item(v_r1, 'zzt13-sup-url',      'Neutra Zzt13 S');
  perform pg_temp._t13_item(v_r1, 'zzt13-sup-dom',      'Neutra Zzt13 T', 'zzt13-co-supdom');
  perform pg_temp._t13_item(v_r1, 'zzt13-sup-bounce',   'Neutra Zzt13 U', 'zzt13-co-bounce');
  -- ja tinham saido antes da triagem (nao podem ser tocados)
  insert into public.ob_cx_round_items (round_id, public_identifier, status, motivo) values
    (v_r1, 'zzt13-fora', 'sem_dado', 'fora_da_rede'),
    (v_r1, 'zzt13-pnf',  'sem_dado', 'perfil_nao_encontrado'),
    (v_r1, 'zzt13-rem',  'removido', 'revisao_1');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-rem', null, null, true);

  -- as outras rodadas (RF-32 / CX-26)
  insert into public.ob_cx_round_items (round_id, public_identifier, status, score, justificativa) values
    (v_r2, 'zzt13-abord',          'aprovado', 80, 'teste'),
    (v_r2, 'zzt13-abord-pont',     'pontuado', 80, 'teste'),
    (v_r2, 'zzt13-p-opt-abord',    'aprovado', 80, 'teste'),
    (v_r2, 'zzt13-p-abord-sem',    'aprovado', 80, 'teste'),
    (v_r3, 'zzt13-abord-abortada', 'aprovado', 80, 'teste'),
    (v_r4, 'zzt13-abord-outra',    'aprovado', 80, 'teste');

  -- ============================ recusas ============================
  v_caso := '01 dry_run NULO, sem autor, rodada inexistente, fase invalida e queda suspeita sao recusados com codigo';
  perform pg_temp._t13_expect(v_caso, pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, null)', v_r1, 'suite')), 'dry_run_nulo');
  perform pg_temp._t13_expect(v_caso, pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r1, '  ')), 'autor_obrigatorio');
  perform pg_temp._t13_expect(v_caso, pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', gen_random_uuid(), 'suite')), 'rodada_inexistente');
  perform pg_temp._t13_expect(v_caso, pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r2, 'suite')), 'fase_invalida');
  perform pg_temp._t13_expect(v_caso, pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r5, 'suite')), 'relistar_antes');
  v_ok := v_ok + 1;

  v_caso := '02 enriquecimento incompleto: pessoa sem perfil e empresa a buscar recusam; completo, passa';
  insert into public.ob_cx_round_items (round_id, public_identifier) values (v_r0, 'zzt13-x0');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r0, 'suite'));
  perform pg_temp._t13_expect(v_caso, v_got, 'enriquecimento_incompleto');
  if v_got not like '%0 run(s) aberto(s), 1 pessoa(s) sem perfil, 0 empresa(s)%' then
    raise exception 'FALHOU % (sem perfil): %', v_caso, v_got;
  end if;
  insert into public.ob_cx_profiles (public_identifier, company_name, company_slug) values ('zzt13-x0', 'Zzt13 X0', 'zzt13-co-x0');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r0, 'suite'));
  perform pg_temp._t13_expect(v_caso, v_got, 'enriquecimento_incompleto');
  if v_got not like '%0 pessoa(s) sem perfil, 1 empresa(s) a buscar%' then
    raise exception 'FALHOU % (empresa): %', v_caso, v_got;
  end if;
  insert into public.ob_cx_companies (company_slug, linkedin_url, name) values ('zzt13-co-x0', 'https://www.linkedin.com/company/zzt13-co-x0', 'Zzt13 X0');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r0, 'suite'));
  if v_got <> 'OK' then
    raise exception 'FALHOU % (completo): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ a chave de pessoa ============================
  v_caso := '03 ob_cx_linkedin_ident: as variantes de escrita da URL dao a mesma chave; o que nao e /in/ da NULL';
  select string_agg(format('[%s]=>%s', u, coalesce(public.ob_cx_linkedin_ident(u), 'NULL')), ' ; ')
    into v_got
    from unnest(array[
      'https://www.linkedin.com/in/Zzt13-Ana/', 'http://linkedin.com/in/zzt13-ana?trk=abc',
      'https://br.linkedin.com/in/zzt13-ana', 'linkedin.com/in/zzt13-ana/pt', 'https://www.linkedin.com/in/zzt13-ana#x',
      ' HTTPS://WWW.LINKEDIN.COM/IN/ZZT13-ANA ', 'https://m.linkedin.com/in/zzt13-ana/details/experience/']) u
   where public.ob_cx_linkedin_ident(u) is distinct from 'zzt13-ana';
  if v_got is not null then
    raise exception 'FALHOU %: variantes que nao deram zzt13-ana: %', v_caso, v_got;
  end if;
  if public.ob_cx_linkedin_ident('https://www.linkedin.com/in/zzt13-jos%C3%A9/') is distinct from 'zzt13-josé'
     or public.ob_cx_linkedin_ident('https://www.linkedin.com/in/zzt13-josé') is distinct from 'zzt13-josé'
     or public.ob_cx_ident_canon('zzt13-jos%c3%a9') is distinct from 'zzt13-josé'
     or public.ob_cx_linkedin_ident('https://www.linkedin.com/company/zzt13-ana') is not null
     or public.ob_cx_linkedin_ident(null) is not null
     or public.ob_cx_linkedin_ident('') is not null then
    raise exception 'FALHOU % (%%XX / nao-/in/ / nulo)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ a regra de empresa ============================
  v_caso := '04 ob_cx_block_match: nome (sufixo e pontuacao), dominio do site, dominio ganha, desbloqueada nao casa, Luby real';
  select jsonb_object_agg(k, coalesce(r, 'nada')) into v_j
    from (values
      ('nome',        (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['ZZT13 BLOQ, Inc.'], null) m join public.block_company b on b.id = m.block_company_id)),
      ('nome_2o',     (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array[null, 'Zzt13-Nome Sem Dominio'], null) m join public.block_company b on b.id = m.block_company_id)),
      ('site',        (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Outra'], 'http://WWW.zzt13bloq.com/x?y') m join public.block_company b on b.id = m.block_company_id)),
      ('dom_ganha',   (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Zzt13 Nome Sem Dominio'], 'zzt13dom2.com') m join public.block_company b on b.id = m.block_company_id)),
      ('liberada',    (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Zzt13 Liberada'], 'zzt13lib.com') m join public.block_company b on b.id = m.block_company_id)),
      ('vazio',       (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(null, null) m join public.block_company b on b.id = m.block_company_id)),
      ('luby_soft',   (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Luby Software'], null) m join public.block_company b on b.id = m.block_company_id)),
      ('luby_us',     (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Luby US LLC'], null) m join public.block_company b on b.id = m.block_company_id)),
      ('luby_site',   (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Outra'], 'https://www.luby.com.br/') m join public.block_company b on b.id = m.block_company_id)),
      ('site_porta',  (select b.company_name || '/' || m.nivel from public.ob_cx_block_match(array['Outra'], 'zzt13bloq.com:443?a=1') m join public.block_company b on b.id = m.block_company_id))
    ) t(k, r);
  v_exp := '{"nome":"Zzt13 Bloq/nome","nome_2o":"Zzt13 Nome Sem Dominio/nome","site":"Zzt13 Bloq/dominio",
             "dom_ganha":"Zzt13 Dom Dois/dominio","liberada":"nada","vazio":"nada",
             "luby_soft":"Luby/nome","luby_us":"Luby US/nome","luby_site":"Luby/dominio","site_porta":"Zzt13 Bloq/dominio"}';
  if v_j <> v_exp then
    raise exception 'FALHOU %: veio % esperava %', v_caso, v_j, v_exp;
  end if;
  -- a linha com dominio casa pelo NOME tambem (name_norm dela e NULL - CX-11)
  if (select name_norm from public.block_company where company_name = 'Zzt13 Bloq') is not null then
    raise exception 'FALHOU % (premissa: name_norm da linha com dominio devia ser NULL)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ simular ============================
  v_caso := '05 dry_run (padrao) devolve a contagem e NAO escreve nada';
  v_md5a := pg_temp._t13_md5(v_r1);
  v_j := public.ob_cx_screen(v_r1, 'suite');
  v_md5b := pg_temp._t13_md5(v_r1);
  if v_md5a <> v_md5b or not (v_j->>'dry_run')::boolean or v_j->>'fase' <> 'enriquecendo'
     or (v_j->>'total')::int <> 35 or (v_j->>'aprovados')::int <> 9 or (v_j->'agora'->>'cortados')::int <> 23 then
    raise exception 'FALHOU %: md5 % -> %, %', v_caso, v_md5a, v_md5b, v_j;
  end if;
  v_ok := v_ok + 1;

  v_caso := '06 o veredito de CADA item (cada motivo isolado e a prioridade entre dois), igual em duas chamadas';
  select jsonb_object_agg(public_identifier, coalesce(motivo, 'passa')) into v_j
    from public.ob_cx_screen_verdicts(v_r1);
  v_exp := jsonb_build_object(
    'zzt13-bloq-nome', 'empresa_bloqueada', 'zzt13-bloq-pagina', 'empresa_bloqueada',
    'zzt13-bloq-site', 'empresa_bloqueada', 'zzt13-luby', 'empresa_bloqueada', 'zzt13-luby-us', 'empresa_bloqueada',
    'zzt13-dono-nome', 'empresa_bloqueada', 'zzt13-dono-email', 'empresa_bloqueada',
    'zzt13-opt-dnc', 'opt_out', 'zzt13-opt-unsub', 'opt_out', 'zzt13-opt-sub', 'opt_out',
    'zzt13-jos%c3%a9', 'opt_out', 'zzt13-opt-enr', 'opt_out',
    'zzt13-abord', 'ja_abordado_nesta_oferta', 'zzt13-abord-abortada', 'passa',
    'zzt13-abord-outra', 'passa', 'zzt13-abord-pont', 'passa',
    'zzt13-sem-emp', 'sem_empresa', 'zzt13-nao-latino', 'passa',
    'zzt13-resp', 'passa', 'zzt13-camp', 'passa', 'zzt13-limpo', 'passa',
    'zzt13-p-bloq-opt', 'empresa_bloqueada', 'zzt13-p-perfil-bloq', 'empresa_bloqueada',
    'zzt13-p-opt-abord', 'opt_out', 'zzt13-p-abord-sem', 'ja_abordado_nesta_oferta',
    'zzt13-p-bloq-resp', 'empresa_bloqueada',
    'zzt13-luby-2a', 'empresa_bloqueada', 'zzt13-luby-passado', 'passa', 'zzt13-exp-site', 'empresa_bloqueada',
    'zzt13-sup-url', 'opt_out', 'zzt13-sup-dom', 'opt_out', 'zzt13-sup-bounce', 'passa');
  v_map := v_exp;
  -- determinismo (review m6): duas chamadas na rodada de 32 itens, linha a linha
  select jsonb_agg(to_jsonb(v) order by v.item_id) into v_j2 from public.ob_cx_screen_verdicts(v_r1) v;
  if v_j2 is distinct from (select jsonb_agg(to_jsonb(v) order by v.item_id) from public.ob_cx_screen_verdicts(v_r1) v)
     or jsonb_array_length(v_j2) <> 32 then
    raise exception 'FALHOU % (deterministico): % itens', v_caso, jsonb_array_length(v_j2);
  end if;
  if v_j is distinct from v_exp then
    select string_agg(format('%s: veio %s, esperava %s', k, v_j->>k, v_exp->>k), ' ; ') into v_got
      from (select jsonb_object_keys(v_exp) k union select jsonb_object_keys(v_j)) s
     where (v_j->>k) is distinct from (v_exp->>k);
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '07 o DONO decide quem tem lead: bloqueio so pelo lead (nome sem e-mail; dominio do e-mail) - a regra do perfil sozinha nao casaria';
  select count(*) into v_n
    from public.ob_cx_screen_verdicts(v_r1) v
    join public.ob_cx_profiles p on p.public_identifier = v.public_identifier
   where v.public_identifier in ('zzt13-dono-nome','zzt13-dono-email','zzt13-p-bloq-opt','zzt13-p-bloq-resp')
     and v.motivo = 'empresa_bloqueada' and v.lead_ids is not null
     and not exists (select 1 from public.ob_cx_block_match(array[p.company_name], null));
  if v_n <> 4 then
    raise exception 'FALHOU %: % de 4', v_caso, v_n;
  end if;
  -- e o dono de fato diz isso dos leads (chamado como esta)
  select count(*) into v_n2
    from public.ob_eng_lead_suppression(array(select id from public.ob_leads
                                               where linkedin_url like '%zzt13-dono-%' or linkedin_url like '%zzt13-p-bloq-%')) s
   where s.motivo = 'empresa_bloqueada';
  if v_n2 <> 4 then
    raise exception 'FALHOU % (dono direto): % de 4', v_caso, v_n2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '08 o lead e achado pela URL em qualquer variante (www/barra, caixa+query, subdominio+sufixo de idioma, %XX) e item sem lead nao tem lead';
  select count(*) filter (where lead_ids is not null and cardinality(lead_ids) = 1),
         count(*) filter (where public_identifier in ('zzt13-limpo','zzt13-sem-emp','zzt13-luby') and lead_ids is null)
    into v_n, v_n2
    from public.ob_cx_screen_verdicts(v_r1)
   where public_identifier in ('zzt13-opt-dnc','zzt13-opt-unsub','zzt13-opt-sub','zzt13-jos%c3%a9',
                               'zzt13-limpo','zzt13-sem-emp','zzt13-luby');
  if v_n <> 4 or v_n2 <> 3 then
    raise exception 'FALHOU %: com lead % de 4, sem lead % de 3', v_caso, v_n, v_n2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '09 marcas: ja_respondeu e em_campanha MARCAM e nao cortam; matricula em campanha arquivada nao conta';
  select * into v_row from public.ob_cx_screen_verdicts(v_r1) where public_identifier = 'zzt13-resp';
  if v_row.motivo is not null or not v_row.ja_respondeu or v_row.em_campanha is not null then
    raise exception 'FALHOU % (resp): %', v_caso, row_to_json(v_row);
  end if;
  select * into v_row from public.ob_cx_screen_verdicts(v_r1) where public_identifier = 'zzt13-camp';
  if v_row.motivo is not null or v_row.ja_respondeu or jsonb_array_length(v_row.em_campanha) <> 1
     or v_row.em_campanha->0->>'campaign_id' <> v_c1::text or v_row.em_campanha->0->>'status_matricula' <> 'active'
     or v_row.em_campanha->0->>'status_campanha' <> 'paused' or v_row.em_campanha->0->>'campanha' <> '[TESTE] cx 013 pausada' then
    raise exception 'FALHOU % (camp): %', v_caso, row_to_json(v_row);
  end if;
  select * into v_row from public.ob_cx_screen_verdicts(v_r1) where public_identifier = 'zzt13-limpo';
  if v_row.motivo is not null or v_row.ja_respondeu or v_row.em_campanha is not null then
    raise exception 'FALHOU % (limpo): %', v_caso, row_to_json(v_row);
  end if;
  v_ok := v_ok + 1;

  -- ============================ gravar ============================
  v_caso := '10 gravando: status/motivo por item, ninguem que ja saiu e tocado, lead_id nao e escrito, fase triada, evento so com numeros';
  v_j := public.ob_cx_screen(v_r1, 'suite-013', false);
  v_exp := '{"total":35,"aprovados":9,"suprimidos":22,"sem_dado":3,"outros":1,
             "por_motivo":{"empresa_bloqueada":12,"fora_da_rede":1,"ja_abordado_nesta_oferta":2,"opt_out":8,
                           "perfil_nao_encontrado":1,"sem_empresa":1},
             "marcados":{"ja_respondeu":1,"em_campanha":1,"total":2}}';
  v_exp_cont := v_exp;
  if (v_j - array['dry_run','round_id','fase','fase_anterior','agora','limites','site']) <> v_exp
     or v_j->'site' <> '{"nao_e_bom_alvo":0,"concorrentes":0}'::jsonb
     or v_j->>'fase' <> 'triada' or v_j->>'fase_anterior' <> 'enriquecendo' or (v_j->>'dry_run')::boolean
     or v_j->'agora' <> '{"triados":32,"cortados":23,"com_lead":13,
                         "por_motivo":{"empresa_bloqueada":12,"ja_abordado_nesta_oferta":2,"opt_out":8,"sem_empresa":1}}'::jsonb
     or (v_j->'limites'->>'leads_opt_out_sem_linkedin')::int
          <> (select count(*) from public.ob_leads where linkedin_url is null and (do_not_contact or unsubscribed)) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  -- a soma fecha: por_motivo + aprovados + outros = total
  if (select sum(value::int) from jsonb_each_text(v_j->'por_motivo')) + 9 + 1 <> 35 then
    raise exception 'FALHOU % (soma)', v_caso;
  end if;
  -- cada item gravado como o veredito da 06 manda; lead_id nao e escrito (so na carga, 7.0)
  select count(*) filter (where it.status = case v.m when 'passa' then 'listado' when 'sem_empresa' then 'sem_dado' else 'suprimido' end
                                and it.motivo is not distinct from nullif(v.m, 'passa')),
         count(*) filter (where it.lead_id is not null),
         count(*)
    into v_n, v_n2, v_n3
    from public.ob_cx_round_items it
    join jsonb_each_text(v_map) v(pid, m) on v.pid = it.public_identifier
   where it.round_id = v_r1;
  if v_n <> 32 or v_n2 <> 0 or v_n3 <> 32 then
    raise exception 'FALHOU % (itens): conferem % de %, com lead_id %', v_caso, v_n, v_n3, v_n2;
  end if;
  select string_agg(public_identifier || '=' || status || '/' || motivo, ',' order by public_identifier) into v_got
    from public.ob_cx_round_items where round_id = v_r1 and public_identifier in ('zzt13-fora','zzt13-pnf','zzt13-rem');
  if v_got <> 'zzt13-fora=sem_dado/fora_da_rede,zzt13-pnf=sem_dado/perfil_nao_encontrado,zzt13-rem=removido/revisao_1' then
    raise exception 'FALHOU % (os que ja tinham saido): %', v_caso, v_got;
  end if;
  select count(*), max(data::text) into v_n, v_got
    from public.ob_cx_events where round_id = v_r1 and event_type = 'triagem_concluida' and phase = 'triada' and actor = 'suite-013';
  if v_n <> 1 or (select phase from public.ob_cx_rounds where id = v_r1) <> 'triada'
     or (v_got::jsonb->>'itens_cortados')::int <> 23 or (v_got::jsonb->>'marcas_gravadas')::int <> 2
     or v_got ~* '(zzt13|luby|neutra)' then
    raise exception 'FALHOU % (evento/fase): % %', v_caso, v_n, v_got;
  end if;
  select ja_respondeu, em_campanha into v_row from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'zzt13-resp';
  if not v_row.ja_respondeu or v_row.em_campanha is not null then
    raise exception 'FALHOU % (marca resp gravada)', v_caso;
  end if;
  select em_campanha into v_j2 from public.ob_cx_round_items where round_id = v_r1 and public_identifier = 'zzt13-camp';
  if jsonb_array_length(v_j2) <> 1 or v_j2->0->>'campaign_id' <> v_c1::text then
    raise exception 'FALHOU % (marca camp gravada): %', v_caso, v_j2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '11 idempotente: de novo da a MESMA contagem e nao reescreve item';
  select md5(string_agg(row(it.*)::text, ',' order by it.id)) into v_md5a from public.ob_cx_round_items it where it.round_id = v_r1;
  v_j2 := public.ob_cx_screen(v_r1, 'suite-013', false);
  select md5(string_agg(row(it.*)::text, ',' order by it.id)) into v_md5b from public.ob_cx_round_items it where it.round_id = v_r1;
  if (v_j2 - array['dry_run','round_id','fase','fase_anterior','agora','limites','site']) <> v_exp_cont
     or v_j2->'agora' <> '{"triados":9,"cortados":0,"com_lead":2,"por_motivo":{}}'::jsonb
     or v_j2->>'fase_anterior' <> 'triada' or v_md5a <> v_md5b then
    raise exception 'FALHOU %: % md5 % -> %', v_caso, v_j2, v_md5a, v_md5b;
  end if;
  v_ok := v_ok + 1;

  v_caso := '12 item removido pela revisao nao reabre e marca de triagem anterior nao e apagada';
  update public.ob_cx_round_items set status = 'removido', motivo = 'revisao_1'
   where round_id = v_r1 and public_identifier = 'zzt13-limpo';
  update public.ob_enrollments set status = 'completed' where lead_id = v_lcamp and campaign_id = v_c1;
  -- o veredito de agora ja nao ve a campanha (matricula concluida)...
  select em_campanha into v_j from public.ob_cx_screen_verdicts(v_r1) where public_identifier = 'zzt13-camp';
  v_j2 := public.ob_cx_screen(v_r1, 'suite-013', false);
  select string_agg(public_identifier || '=' || status || '/' || coalesce(motivo, '-') || '/' || coalesce(jsonb_array_length(em_campanha), 0)
                    || '/' || ja_respondeu, ',' order by public_identifier) into v_got
    from public.ob_cx_round_items where round_id = v_r1 and public_identifier in ('zzt13-limpo','zzt13-camp','zzt13-resp');
  -- ...mas a marca gravada fica (a foto do momento da triagem)
  if v_j is not null
     or v_got <> 'zzt13-camp=listado/-/1/false,zzt13-limpo=removido/revisao_1/0/false,zzt13-resp=listado/-/0/true'
     or (v_j2->>'aprovados')::int <> 8 or (v_j2->>'outros')::int <> 2 or (v_j2->>'total')::int <> 35 then
    raise exception 'FALHOU %: verdict_camp=% itens=% %', v_caso, v_j, v_got, v_j2;
  end if;
  v_ok := v_ok + 1;

  v_caso := '13 catalogo: so a triagem e security definer (com lock_timeout), search_path nas 5, volatilidade, EXECUTE so para service_role';
  select count(*) filter (where p.proname = 'ob_cx_screen' and p.prosecdef and 'lock_timeout=5s' = any (p.proconfig)),
         count(*) filter (where p.proname <> 'ob_cx_screen' and not p.prosecdef),
         count(*) filter (where exists (select 1 from unnest(p.proconfig) c where c like 'search\_path=%')),
         count(*) filter (where (p.proname in ('ob_cx_linkedin_ident','ob_cx_site_domain') and p.provolatile = 'i')
                             or (p.proname in ('ob_cx_block_match','ob_cx_screen_verdicts') and p.provolatile = 's')),
         count(*) filter (where has_function_privilege('anon', p.oid, 'EXECUTE')
                             or has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    into v_n, v_n2, v_n3, v_md5a, v_got
    from pg_proc p
   where p.oid in ('public.ob_cx_linkedin_ident(text)'::regprocedure, 'public.ob_cx_block_match(text[], text)'::regprocedure,
                   'public.ob_cx_site_domain(text)'::regprocedure,
                   'public.ob_cx_screen_verdicts(uuid)'::regprocedure, 'public.ob_cx_screen(uuid, text, boolean)'::regprocedure);
  if v_n <> 1 or v_n2 <> 4 or v_n3 <> 5 or v_md5a <> '4' or v_got <> '0'
     or not has_function_privilege('service_role', 'public.ob_cx_screen(uuid, text, boolean)'::regprocedure, 'EXECUTE') then
    raise exception 'FALHOU %: definer=% invoker=% search_path=% volatil=% exec_publico=%', v_caso, v_n, v_n2, v_n3, v_md5a, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '14 motivo_detalhe gravado: qual empresa e em que nivel (perfil x lead), de onde veio o opt-out, qual rodada abordou';
  select string_agg(it.public_identifier || '=' || coalesce(it.motivo_detalhe->>'fonte', '-') || '/'
                    || coalesce(it.motivo_detalhe->>'nivel', '-') || '/' || coalesce(b.company_name, '-')
                    || case when it.motivo_detalhe ? 'round_id' then '/r=' || ((it.motivo_detalhe->>'round_id')::uuid = v_r2)::text else '' end,
                    ',' order by it.public_identifier)
    into v_got
    from public.ob_cx_round_items it
    left join public.block_company b on b.id = (it.motivo_detalhe->>'block_company_id')::uuid
   where it.round_id = v_r1 and it.public_identifier in
         ('zzt13-bloq-nome','zzt13-bloq-site','zzt13-dono-email','zzt13-dono-nome','zzt13-luby-2a','zzt13-exp-site',
          'zzt13-opt-dnc','zzt13-sup-url','zzt13-sup-dom','zzt13-abord','zzt13-sem-emp','zzt13-resp');
  if v_got <> 'zzt13-abord=-/-/-/r=true,zzt13-bloq-nome=perfil/nome/Zzt13 Bloq,zzt13-bloq-site=perfil/dominio/Zzt13 Bloq,'
            || 'zzt13-dono-email=lead/dominio/Zzt13 Dom Dois,zzt13-dono-nome=lead/nome/Zzt13 Bloq,zzt13-exp-site=perfil/dominio/Zzt13 Bloq,'
            || 'zzt13-luby-2a=perfil/nome/Luby,zzt13-opt-dnc=lead/-/-,zzt13-resp=-/-/-,zzt13-sem-emp=-/-/-,'
            || 'zzt13-sup-dom=supressao_dominio/-/-,zzt13-sup-url=supressao_linkedin_url/-/-' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  if exists (select 1 from public.ob_cx_round_items where round_id = v_r1 and motivo_detalhe::text ~* '(zzt13|neutra|luby)') then
    raise exception 'FALHOU % (motivo_detalhe com nome)', v_caso;
  end if;
  v_ok := v_ok + 1;

  v_caso := '15 as fontes de supressao, pelo catalogo: ob_suppression so tem email/domain/linkedin_url; o dono le so email (por lead); a triagem le as outras duas';
  select string_agg(m[1], ',' order by m[1]) into v_got
    from pg_constraint c, regexp_matches(pg_get_constraintdef(c.oid), '''(\w+)''::text', 'g') m
   where c.conrelid = 'public.ob_suppression'::regclass and c.contype = 'c' and pg_get_constraintdef(c.oid) ~ '\mtype\M';
  select prosrc into v_md5a from pg_proc where oid = 'public.ob_lead_opt_out(uuid[])'::regprocedure;
  select prosrc into v_md5b from pg_proc where oid = 'public.ob_cx_screen_verdicts(uuid)'::regprocedure;
  if v_got <> 'domain,email,linkedin_url'
     or (select count(*) from regexp_matches(v_md5a, 'ob_suppression', 'g')) <> 1 or v_md5a !~ 's\.type = ''email'''
     or v_md5b !~ 's\.type = ''linkedin_url''' or v_md5b !~ 's\.type = ''domain''' then
    raise exception 'FALHOU %: tipos=[%] (se apareceu tipo novo em ob_suppression, a triagem tem de le-lo)', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 5.0: a triagem espera os sites ============================
  v_dconc := v_dv || '{"concorrente":{"valor":"sim","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"potencial_cliente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"bom_alvo":{"valor":"nao","motivo":"concorrente","confianca":"alta","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"ajustes":["concorrente_nao_e_cliente"]}';
  v_dnao  := v_dv || '{"potencial_cliente":{"valor":"nao","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"bom_alvo":{"valor":"nao","motivo":"nao_e_potencial_cliente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}';
  v_drede := v_dv || '{"bom_alvo":{"valor":"nao","motivo":"contraindicacao_em_todas","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}';
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website)
  select s, 'https://www.linkedin.com/company/' || s, 'Pagina ' || s, 'https://' || s || '.example.com/'
    from unnest(array['zzt13-co-s1','zzt13-co-s2','zzt13-co-s3','zzt13-co-conc','zzt13-co-concv','zzt13-co-naobom',
                      'zzt13-co-rede']) s;
  v_r6  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r7  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r8  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r9  := (public.ob_cx_round_create(v_acc, 'zzt13-outra', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  v_r10 := (public.ob_cx_round_create(v_acc, 'zzt13-outra', 'pt-BR', null, 'suite-013', null, false)->>'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id in (v_r6, v_r7, v_r8, v_r9, v_r10);

  v_caso := '16 5.0: a triagem ESPERA os sites (o mesmo "sim"): sem NENHUM "sim" e com empresa de site sem leitura valida, '
         || 'RECUSA com leitura_do_site_nao_autorizada (review M1; a rede ja lida da R1 passa); com o "sim", a home a '
         || 'criar, o job pendente e o deep a criar seguram (4o numero da mensagem); tudo feito, passa';
  perform pg_temp._t13_item(v_r6, 'zzt13-s1', 'Neutra Zzt13 S1', 'zzt13-co-s1');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r6, 'suite'));
  perform pg_temp._t13_expect(v_caso, v_got, 'leitura_do_site_nao_autorizada');
  if v_got <> '22023|leitura_do_site_nao_autorizada: 1 empresa(s) com site sem leitura valida e a leitura do site nunca foi '
              || 'autorizada - dar o "sim" da etapa 5 (o start; com os perfis ja lidos ele so autoriza os sites e nao paga a '
              || 'Apify) antes da triagem'
     or (public.ob_cx_site_pendencia(v_r1) ->> 'nao_autorizada')::int <> 0 then
    raise exception 'FALHOU % (sem o sim): % / r1 %', v_caso, v_got, public.ob_cx_site_pendencia(v_r1);
  end if;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r6, 'enriquecendo', 'enriquecimento_autorizado', 'suite-013', '{}');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r6, 'suite'));
  perform pg_temp._t13_expect(v_caso, v_got, 'enriquecimento_incompleto');
  if v_got not like '%0 run(s) aberto(s), 0 pessoa(s) sem perfil, 0 empresa(s) a buscar, 1 leitura(s) de site pendente(s) - termine%' then
    raise exception 'FALHOU % (home a criar): %', v_caso, v_got;
  end if;
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r6, 'zzt13-co-s1', 'home');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r6, 'suite'));
  if v_got not like '22023|enriquecimento_incompleto:%, 1 leitura(s) de site pendente(s) - termine%' then
    raise exception 'FALHOU % (job pendente): %', v_caso, v_got;
  end if;
  update public.ob_cx_site_jobs set status = 'feito', motivo = 'reaproveitado' where round_id = v_r6;
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, modelo_home, lido_em, aprofundar)
  values ('zzt13-co-s1', 'https://x/', 'https://zzt13-co-s1.example.com/', 'lido', v_dv, 'm', now(), true);
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r6, 'suite'));
  if v_got not like '22023|enriquecimento_incompleto:%, 1 leitura(s) de site pendente(s) - termine%'
     or (public.ob_cx_site_pendencia(v_r6) ->> 'deeps_a_criar')::int <> 1 then
    raise exception 'FALHOU % (deep a criar): %', v_caso, v_got;
  end if;
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, motivo) values (v_r6, 'zzt13-co-s1', 'deep', 'falhou', 'crawl_delay_alto');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r6, 'suite'));
  if v_got <> 'OK' then raise exception 'FALHOU % (tudo feito): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  v_caso := '17 5.0: a leitura do site PARADA por configuracao segura a triagem e diz o motivo; cancelar o site (ob_cx_site_cancel) libera';
  perform pg_temp._t13_item(v_r7, 'zzt13-s2', 'Neutra Zzt13 S2', 'zzt13-co-s2');
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r7, 'enriquecendo', 'enriquecimento_autorizado', 'suite-013', '{}');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r7, 'zzt13-co-s2', 'home');
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r7, 'enriquecendo', 'site_credito_esgotado', 'suite-013', '{}');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r7, 'suite'));
  if v_got not like '22023|enriquecimento_incompleto:%, 1 leitura(s) de site pendente(s) (a leitura do site parou: site_credito_esgotado - retomar ou cancelar a leitura do site) - termine%' then
    raise exception 'FALHOU % (parada): %', v_caso, v_got;
  end if;
  perform public.ob_cx_site_cancel(v_r7, 'suite-013', false);
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r7, 'suite'));
  if v_got <> 'OK' then raise exception 'FALHOU % (cancelado o site): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  v_caso := '18 5.0: o "sim" CANCELADO (enriquecimento_cancelado): o job pendente nao segura; o em voo com lease valido segura';
  perform pg_temp._t13_item(v_r8, 'zzt13-s3', 'Neutra Zzt13 S3', 'zzt13-co-s3');
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r8, 'enriquecendo', 'enriquecimento_autorizado', 'suite-013', '{}'),
         (v_r8, 'enriquecendo', 'enriquecimento_cancelado', 'suite-013', '{}');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r8, 'zzt13-co-s3', 'home');
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r8, 'suite'));
  if v_got <> 'OK' then raise exception 'FALHOU % (pendente): %', v_caso, v_got; end if;
  update public.ob_cx_site_jobs set status = 'em_voo', claim_id = gen_random_uuid(), lease_ate = now() + interval '5 minutes',
                                    reservado_usd = 0.032
   where round_id = v_r8;
  v_got := pg_temp._t13_try(format('select public.ob_cx_screen(%L, %L, true)', v_r8, 'suite'));
  if v_got not like '22023|enriquecimento_incompleto:%, 1 leitura(s) de site pendente(s) - termine%' then
    raise exception 'FALHOU % (em voo): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  v_caso := '19 5.0: empresa_concorrente pela leitura VALIDA do site (bloqueada > concorrente > opt-out), motivo_detalhe '
         || '{fonte: site, lido_em, confianca} sem nome (m5 do review), o texto legivel; leitura vencida nao corta (com o '
         || '"sim" cancelado: sem nenhum, ela seguraria - M1); "nao e bom alvo" (e a rede do '
         || 'RF-14) passa e e contado; gravando: suprimido/empresa_concorrente';
  v_lido := now() - interval '3 days';
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, modelo_home, lido_em, aprofundar)
  values ('zzt13-co-conc',   'https://x/', 'https://zzt13-co-conc.example.com/',   'lido', v_dconc, 'm', v_lido, false),
         ('zzt13-co-concv',  'https://x/', 'https://zzt13-co-concv.example.com/',  'lido', v_dconc, 'm', now() - interval '91 days', false),
         ('zzt13-co-naobom', 'https://x/', 'https://zzt13-co-naobom.example.com/', 'lido', v_dnao,  'm', now(), false),
         ('zzt13-co-rede',   'https://x/', 'https://zzt13-co-rede.example.com/',   'lido', v_drede, 'm', now(), true);
  perform pg_temp._t13_item(v_r9, 'zzt13-conc',       'Neutra Zzt13 V1', 'zzt13-co-conc');
  perform pg_temp._t13_item(v_r9, 'zzt13-conc-bloq',  'Zzt13 Bloq Ltda', 'zzt13-co-conc');
  perform pg_temp._t13_item(v_r9, 'zzt13-conc-opt',   'Neutra Zzt13 V2', 'zzt13-co-conc');
  perform pg_temp._t13_lead('https://www.linkedin.com/in/zzt13-conc-opt', null, null, true);
  perform pg_temp._t13_item(v_r9, 'zzt13-conc-velho', 'Neutra Zzt13 V3', 'zzt13-co-concv');
  perform pg_temp._t13_item(v_r9, 'zzt13-naobom',     'Neutra Zzt13 V4', 'zzt13-co-naobom');
  perform pg_temp._t13_item(v_r9, 'zzt13-rede',       'Neutra Zzt13 V5', 'zzt13-co-rede');
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r9, 'enriquecendo', 'enriquecimento_autorizado', 'suite-013', '{}'),
         (v_r9, 'enriquecendo', 'enriquecimento_cancelado', 'suite-013', '{}');
  select jsonb_object_agg(public_identifier, coalesce(motivo, 'passa')) into v_j from public.ob_cx_screen_verdicts(v_r9);
  v_exp := '{"zzt13-conc":"empresa_concorrente","zzt13-conc-bloq":"empresa_bloqueada","zzt13-conc-opt":"empresa_concorrente",
             "zzt13-conc-velho":"passa","zzt13-naobom":"passa","zzt13-rede":"passa"}';
  if v_j is distinct from v_exp then raise exception 'FALHOU % (vereditos): %', v_caso, v_j; end if;
  select motivo_detalhe into v_j2 from public.ob_cx_screen_verdicts(v_r9) where public_identifier = 'zzt13-conc';
  if v_j2 <> jsonb_build_object('fonte', 'site', 'lido_em', v_lido, 'confianca', 'alta')
     or public.ob_cx_motivo_legivel('empresa_concorrente', v_j2) <> 'Empresa concorrente da Luby (pelo site dela)' then
    raise exception 'FALHOU % (detalhe/legivel): %', v_caso, v_j2;
  end if;
  v_j := public.ob_cx_screen(v_r9, 'suite');
  if v_j->'site' <> '{"nao_e_bom_alvo":2,"concorrentes":2}'::jsonb
     or v_j->'por_motivo' <> '{"empresa_bloqueada":1,"empresa_concorrente":2}'::jsonb
     or (v_j->>'aprovados')::int <> 3 or (v_j->'agora'->>'cortados')::int <> 3 then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_screen(v_r9, 'suite-013', false);
  select string_agg(public_identifier || '=' || status || '/' || coalesce(motivo, '-'), ',' order by public_identifier) into v_got
    from public.ob_cx_round_items where round_id = v_r9;
  if v_got <> 'zzt13-conc=suprimido/empresa_concorrente,zzt13-conc-bloq=suprimido/empresa_bloqueada,'
            || 'zzt13-conc-opt=suprimido/empresa_concorrente,zzt13-conc-velho=listado/-,zzt13-naobom=listado/-,zzt13-rede=listado/-'
     or exists (select 1 from public.ob_cx_round_items where round_id = v_r9 and motivo_detalhe::text ~* '(zzt13|neutra|luby)')
     or (select (data->'site'->>'concorrentes')::int from public.ob_cx_events where round_id = v_r9 and event_type = 'triagem_concluida') <> 2 then
    raise exception 'FALHOU % (gravado): %', v_caso, v_got;
  end if;
  -- a rodada da oferta diferente nao muda nada: a R10 sem item nao tem veredito e passa
  if (public.ob_cx_screen(v_r10, 'suite')->>'total')::int <> 0 then raise exception 'FALHOU % (r10)', v_caso; end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 013: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 013 (triagem ob_cx_screen): %/% OK. SUITE ENCERRADA COM ROLLBACK.', v_ok, c_total;
end
$suite$;
