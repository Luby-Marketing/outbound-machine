-- =============================================================================
-- 040_ob_cx_site.test.sql - Tarefa 2.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite da estrutura da leitura do site: 040 + 041 + o tratamento do review (041b/041c/041d) + a 3.0 (042b/042c: o
-- apply v3 com o validador da decisao e o RF-14, ob_cx_site_cancel, os validadores) + o review da 3.0 (042e: o apply v4,
-- o validador v2, ob_cx_site_reler e as funcoes do motivo) - o cache (validade por situacao, aprofundar), a fila (lease,
-- worker, presumidos), o custo, o bucket, ob_cx_site_plan / _claim / _apply / _has_work / _kick / _worker_release /
-- _reler e o ramo novo de ob_cx_cost_daily.
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. ESCOPADA A FIXTURE (review m5):
-- toda claim e todo has_work recebem p_rounds = as rodadas da fixture, e o kick e exercitado numa copia do corpo
-- VIVO com so a chamada do has_work escopada (md5 do corpo vivo no placar) - roda com a fila viva em uso. O lease
-- do worker vivo e tomado dentro da transacao (volta atras): uma claim viva que chegue durante a suite espera a trava
-- e cai no lock_timeout de 5 s (o poll seguinte tenta de novo) - nada vivo e entregue, fechado ou gravado.
-- Fixture SINTETICA (conta t-cx-suite-040-*, empresas zzt40*, rodadas da oferta modernizacao-de-legado) e TERMINA
-- SEMPRE EM `raise exception`: o placar sai na mensagem e tudo volta atras - inclusive o net.http_post do caso 34
-- (a fila do pg_net e transacional: nada sai). Nao remove linha nenhuma. Nao toca no Vault: so le.
-- now() e o relogio da transacao (constante): lease, recuo e validade vencidos sao simulados mudando o carimbo.
--
-- Recusa de RPC vem de `raise ... using errcode = '22023'` (constraint_name vazio): conferida pelo CODIGO no inicio da
-- mensagem. Recusa de CHECK: pelo NOME da constraint, com cada INSERT isolando o CHECK em teste (os CHECKs sao
-- avaliados em ordem de nome). "dry_run nao escreve" e conferido nas linhas DA FIXTURE (licao da 030).
-- 3.0 (21/10): toda decisao gravada pela suite e v_dv - uma decisao VALIDA pelo validador da 042b (o CHECK
-- ob_cx_sites_decisao_conteudo_check recusa as antigas {"bom_alvo": ...}); as variantes mudam so o motivo ou o valor do bom alvo.
-- Review da 3.0 (21/10, 042e): v_dv e a VERSAO 2 (o motivo do bom alvo e um codigo da lista, coerente com os campos - o
-- apply v4 so grava a 2); as variantes trocam um codigo por outro (leitura 1 = sinal_da_oferta) e o "nao" vem com o
-- motivo e o potencial cliente que o sustentam; o caso 36 conta ob_cx_site_reler entre as RPCs. Diff desta revisao contra
-- a da 3.0 no Tratamento do 03_task_review.md (m14).
-- Os casos do validador, do RF-14 no apply, do cancel e do reler estao na suite 042.
-- 4.0 (21/10, 044b/044c): o apply e a v5 (o resumo passa no validador e o storage_prefix e o da leitura - CHECK novo),
-- entao todo resumo gravado pela suite e v_rv (o R0 da 044) e o prefixo e ob_cx_site_prefixo(slug, lido_em); a linha
-- valida do caso 04 virou uma leitura completa (o prefixo so existe com resumo); o caso 36 conta as 6 funcoes novas
-- e a RPC ob_cx_site_purga_lista. Os casos do resumo, do prefixo, da reabertura do deep e da purga estao na suite 044.
-- Review da 4.0 (21/10, 044d): o kick e a v3 (sem trabalho, chama a edge so para purgar quando a lista da purga nao esta
-- vazia - caso 12 da 044); aqui a copia do corpo vivo troca TAMBEM a lista da purga por vazia (o bucket vivo nao decide
-- os casos 01/34/35); os md5 da equipe, do validador v2 e do kick v3 sao os do arquivo 044d.
-- 5.0 (21/10, 045/045b/046): o has_work, a claim e o plano do site mudaram (as homes que faltam, homes_criadas, o completo
-- pela pendencia); o validador v3 e o apply v6 (a rede do RF-14); duas funcoes novas (homes_faltando, pendencia - fechadas
-- como os outros ajudantes); as v1 renomeadas sairam (apagadas pela dona em 21/10); e o cron ob_cx_site_poll existe (046) -
-- o caso 36 confere que e o UNICO e que chama so o kick. A fixture da 040 nao tem home faltando em rodada ativa (toda
-- empresa com site da R1 ja tem o job), entao nenhum numero dos casos 01-35 muda; a 045 cobre a criacao das homes.
-- 9.0 (26/10, 056/056b/056c/056d - o leitor local): o lease do worker e POR RODADA (ob_cx_site_worker, uma linha por rodada;
-- a de uma linha so virou ob_cx_site_worker_v1_obsoleta) - a claim da suite pede as 9 rodadas da fixture e toma o lease de
-- cada uma, entao os casos 11-13 conferem as linhas DA FIXTURE (nunca a tabela inteira: outro leitor pode estar lendo outra
-- analise); o apply e a v9 (as fontes locais) e a claim a do lease por rodada (md5 novos); o caso 36 conta as 2 RPCs novas
-- (ob_cx_site_local_confere, ob_cx_site_leitor_estado) e o cron: SE existir, e o unico e chama so o kick; desde a 9.8 (a
-- nuvem desligada) ele nao existe - o placar diz qual dos dois viu. Os casos do lease por rodada e das fontes estao na 056.
-- Na mesma revisao, o que a 7.0 e a 8.0 deixaram de fora (a 040 nao rodou nelas): ob_cx_site_celulas (053d),
-- ob_cx_site_trechos_celula (055) e a RPC ob_cx_site_retomar (054) entram nos corpos com o md5 que as suites 018, 055 e 054
-- ja conferem; a retomar conta entre as RPCs (12) e entre as que tem dry_run DEFAULT true por ultimo (6).
-- =============================================================================
do $suite$
declare
  c_total constant int := 36;
  -- corpos vivos = arquivos 041 (os que nao mudaram), 041b (situacoes), 041d (o tratamento), 042b (cancel, decisao_ok),
  -- 042e (reler, motivos), 044b (prefixo, chave, purga), 044d (equipe v2, resumo_erro v2, kick v3), 045 (has_work, claim,
  -- plano, homes_faltando, pendencia), 045b (decisao_erro v3), 045c (apply v7: sem_tempo sem custo nao conta nem recua) e
  -- 045d (o review da 5.0: parametros com a IA da home medida, pendencia, plano com a margem da reserva, apply v8)
  -- e 049b (6.0, decisao 16 da dona: destino e deeps_faltando criam o deep de novo quando o resumo e de outra versao da oferta)
  c_md5 constant text[] := array[
    'ob_cx_site_apply:64311daef783955e251e78bbc5b2a407', 'ob_cx_site_cancel:eefdfe4267f99e3478cb97a6cd56ded0',
    'ob_cx_site_url_de_equipe:8f3a51c0d8f5a249735ee888c79e1e04', 'ob_cx_site_prefixo:3da204236777934a5a7b6849f33f2313',
    'ob_cx_site_chave:e050fed6735369eafe8976dc6c355bfd', 'ob_cx_site_resumo_erro:772163cd6e83513cbb4e8e03b8eb57fd',
    'ob_cx_site_resumo_ok:1b60c74f47f51283c7e6512e7b619237', 'ob_cx_site_purga_lista:11bd2fb9e6357815efa7fa1010ca990c',
    'ob_cx_site_claim:deaf7459357987080b92bfd18655ce9d',
    'ob_cx_site_decisao_erro:1657a34ec9230d6064f29e8d90180e0d', 'ob_cx_site_decisao_ok:b3ebf385be5d8dc4dcfb1053344c3357',
    'ob_cx_site_reler:86e68754481b4e21c2a0e4b2396e26d2', 'ob_cx_site_motivos_bom_alvo:99ec563c606459081d314cd26bd9b084',
    'ob_cx_site_motivo_legivel:bbc320b655bc372bcb2fd8c35cc5ad14',
    'ob_cx_site_homes_faltando:85c0e648c72613c3fca0c67dc13e3b23', 'ob_cx_site_pendencia:67f498b7fe56b1d5b4d664f4956bc084',
    'ob_cx_site_deeps_faltando:53e8cb1caa9e0563e8f4297e10e321e0', 'ob_cx_site_destino:53f8165e6b969a74ccab8af1bd43a401',
    'ob_cx_site_has_work:688038f2dfa1d42a029c210873c2507f',
    'ob_cx_site_kick:f6c63aa2887b2f017cd7c94faf43fa87', 'ob_cx_site_ocupada:66ebf6f09831a7be7b450a45508f7988',
    'ob_cx_site_parametros:0727bd6cbb2e638b36b5b10458dbcd85', 'ob_cx_site_pior_caso_usd:ef502d7d5b75a6bed8f672e2c9944cde',
    'ob_cx_site_plan:a909f20a53925081de673ded82241326', 'ob_cx_site_reserva_usd:31466fd35b838cafea038e3bb549d212',
    'ob_cx_site_reservado:abb9fa3238812dcea3291dcf78af49d3', 'ob_cx_site_rodada_ativa:e60439eb4e3baf997f2b1f566a103f65',
    'ob_cx_site_saldo:2e9d8b187407432598a556b2ca9163e1', 'ob_cx_site_situacoes:5fb2d9b584c5b37bfc3838e4b67c26f4',
    'ob_cx_site_teto_avisado:3ede49e7926d46f0f1b218f8b18365ff',
    'ob_cx_site_worker_release:d4335b9d39c94fa691a0d6bc71d9fecf',
    -- 6.0 (049/049b; 051 no review da 6.0 - as chaves projetadas): o objeto do site para a nota e a copy, o bom alvo final e o deep da oferta
    'ob_cx_site_da_pessoa:4c41b0ddc0a53473888fba3ab0c7a382', 'ob_cx_site_bom_alvo_final:2ba7dd9ef4af865c0c66e962a960cec4',
    'ob_cx_site_resumo_cobre:61579803e4d65327acb3d92d40208476', 'ob_cx_site_deep_da_oferta:1ac37a3130a997105444e4af6f47120a',
    -- 9.0 (056c/056d): a conferencia do segredo da edge fina e o estado da rodada para o laco do leitor local
    'ob_cx_site_local_confere:b3bffc1275459dfa7d2fe090ba3fa1b9', 'ob_cx_site_leitor_estado:251acd35cde9da34c26af5908c8fb52f',
    -- 7.0 (053d) e 8.0 (054, 055): as celulas da planilha, a RPC de retomar e os trechos da revisao 2
    'ob_cx_site_celulas:4bbf1e31d131e11ab8562e34371c33d5', 'ob_cx_site_retomar:1a1882500d07e937fc5a1bd9c469eb01',
    'ob_cx_site_trechos_celula:c92b2123d3e06dacb75407f8d38402af'];
  v_ok     int := 0;
  -- uma decisao VALIDA (a D0 da suite 042): versao 2, motivo em codigo
  v_dv     jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"publico":null,"potencial_cliente":{"valor":"sim","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  -- um resumo VALIDO (o R0 da suite 044): o CHECK ob_cx_sites_resumo_conteudo_check recusa os de antes da 4.0
  v_rv     jsonb := '{"versao":1,"ofertas":[{"oferta_id":"modernizacao-de-legado","versao_oferta":3,"aderencia":"alta","motivo":"Opera um core proprio desde 1985.","evidencias":[{"trecho":"o nosso core proprio desde 1985","url":"https://www.x.com.br/servicos"}]},{"oferta_id":"agentes-de-ia","versao_oferta":1,"aderencia":null,"motivo":null,"evidencias":[]}],"ganchos":[{"fato":"Lancou o app Exemplo em 2026","trecho":"Lancamos o app Exemplo em 2026","url":"https://www.x.com.br/servicos"}],"paginas":[{"url":"https://www.x.com.br/","nivel":1},{"url":"https://www.x.com.br/servicos","nivel":2}],"descartados":{"evidencias":0,"ganchos":0}}';
  v_caso   text;
  v_got    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_n      int;
  v_n2     int;
  v_hp     int;
  v_he     int;
  v_razao  numeric;
  v_frac   numeric;
  v_desc   int;
  v_ac     int;
  v_ad     int;
  v_num    numeric;
  v_txt    text;
  v_h      text;
  v_src    text;
  v_md5    text;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_worker uuid := gen_random_uuid();
  v_w2     uuid := gen_random_uuid();
  v_r1 uuid; v_r2 uuid; v_r3 uuid; v_r4 uuid; v_r5 uuid; v_r6 uuid; v_r7 uuid; v_r8 uuid; v_r9 uuid;
  v_rounds uuid[];
  v_slugs  text[];
  v_job    uuid; v_job2 uuid; v_jd uuid;
  v_cl     uuid; v_cl_a uuid; v_cl_c uuid; v_cl_d uuid;
  v_lido   text;
  v_res    jsonb;
  v_custo  jsonb;
  v_k      int;
  v_cron   text;
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t40_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create function pg_temp._t40_chk(p_sql text) returns text
  language plpgsql as $f$
  declare s text; c text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, c = constraint_name;
    return s || '|' || coalesce(c, '');
  end $f$;

  create function pg_temp._t40_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got = 'OK' then
      raise exception 'FALHOU %: esperava a recusa % e a chamada PASSOU', p_caso, p_codigo;
    end if;
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;

  create temporary table _t40_emp (letra text primary key, slug text not null) on commit drop;
  create temporary table _t40_ctx (worker uuid not null, rounds uuid[] not null) on commit drop;
  create function pg_temp._t40_s(p text) returns text
  language sql as $f$ select slug from pg_temp._t40_emp where letra = p $f$;

  -- toda claim da suite e escopada as rodadas da fixture e usa o worker da suite
  create function pg_temp._t40_claim(p_lim int, p_dry boolean) returns jsonb
  language sql as $f$
    select public.ob_cx_site_claim((select worker from pg_temp._t40_ctx), p_lim, 420, (select rounds from pg_temp._t40_ctx),
                                   'suite-040', p_dry)
  $f$;

  create function pg_temp._t40_apply(p_job uuid, p_claim uuid, p_res jsonb, p_custo jsonb, p_dry boolean) returns jsonb
  language sql as $f$ select public.ob_cx_site_apply(p_job, p_claim, p_res, p_custo, 'suite-040', p_dry) $f$;

  create function pg_temp._t40_tapply(p_job uuid, p_claim uuid, p_res jsonb, p_custo jsonb) returns text
  language sql as $f$
    select pg_temp._t40_try(format('select pg_temp._t40_apply(%L::uuid, %L::uuid, %L::jsonb, %L::jsonb, false)',
                                   p_job, p_claim, p_res, p_custo))
  $f$;

  create function pg_temp._t40_job(p_round uuid, p_letra text, p_etapa text) returns uuid
  language sql as $f$
    select id from public.ob_cx_site_jobs
     where round_id = p_round and company_slug = pg_temp._t40_s(p_letra) and etapa = p_etapa
  $f$;

  create function pg_temp._t40_novo_job(p_round uuid, p_letra text, p_etapa text, p_idade int) returns uuid
  language sql as $f$
    insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, created_at)
    values (p_round, pg_temp._t40_s(p_letra), p_etapa, now() - make_interval(secs => p_idade))
    returning id
  $f$;

  create function pg_temp._t40_ev(p_rounds uuid[], p_tipo text) returns int
  language sql as $f$
    select count(*)::int from public.ob_cx_events where round_id = any (p_rounds) and event_type = p_tipo
  $f$;

  create function pg_temp._t40_cancela(p_round uuid) returns void
  language sql as $f$
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round, 'enriquecendo', 'enriquecimento_cancelado', 'suite-040', '{}')
  $f$;

  -- o retrato da fixture: jobs, cache, custo, presumidos, eventos e gasto (o "nada gravou" do dry_run)
  create function pg_temp._t40_hash(p_rounds uuid[], p_slugs text[]) returns text
  language sql as $f$
    select md5(coalesce((select string_agg(row(j.*)::text, '|' order by j.id)
                           from public.ob_cx_site_jobs j where j.round_id = any (p_rounds)), '')
            || '#' || coalesce((select string_agg(row(s.*)::text, '|' order by s.company_slug)
                                  from public.ob_cx_sites s where s.company_slug = any (p_slugs)), '')
            || '#' || coalesce((select string_agg(row(c.*)::text, '|' order by c.id)
                                  from public.ob_cx_site_calls c where c.round_id = any (p_rounds)), '')
            || '#' || coalesce((select string_agg(row(p.*)::text, '|' order by p.claim_id)
                                  from public.ob_cx_site_presumidos p where p.round_id = any (p_rounds)), '')
            || '#' || (select count(*) from public.ob_cx_events e where e.round_id = any (p_rounds))::text
            || '#' || (select sum(spent_usd) from public.ob_cx_rounds r where r.id = any (p_rounds))::text)
  $f$;

  -- ============================ fixture: rodadas, contexto e o kick escopado ============================
  v_acc := 't-cx-suite-040-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active)
  values (v_acc, '[TESTE] cx 040', 'br', true);
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 0.05, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r4 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r5 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r6 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r7 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r8 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_r9 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-040', null, false) ->> 'round_id')::uuid;
  v_rounds := array[v_r1, v_r2, v_r3, v_r4, v_r5, v_r6, v_r7, v_r8, v_r9];
  update public.ob_cx_rounds set phase = 'enriquecendo' where id in (v_r1, v_r2, v_r3, v_r4, v_r6, v_r7, v_r8);
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  select r, 'enriquecendo', 'enriquecimento_autorizado', 'suite-040', '{}'::jsonb
    from unnest(array[v_r1, v_r2, v_r3, v_r4, v_r6, v_r7, v_r8]) r;
  insert into pg_temp._t40_ctx values (v_worker, v_rounds);
  -- 9.0: o lease e por rodada - as linhas da fixture comecam livres (nenhum leitor vivo e tocado)
  update public.ob_cx_site_worker set worker_id = null, lease_ate = null where round_id = any (v_rounds);

  -- o kick e exercitado numa COPIA do corpo vivo com so o has_work escopado (e, na 2a copia, a leitura do Vault
  -- trocada por uma view que erra no filtro - o Vault nao deixa corromper uma cifra)
  select prosrc, md5(prosrc) into v_src, v_md5 from pg_proc where oid = 'public.ob_cx_site_kick(text)'::regprocedure;
  if (length(v_src) - length(replace(v_src, 'public.ob_cx_site_has_work()', ''))) / length('public.ob_cx_site_has_work()') <> 1
     or (length(v_src) - length(replace(v_src, 'from vault.decrypted_secrets where', ''))) / length('from vault.decrypted_secrets where') <> 1
     or (length(v_src) - length(replace(v_src, 'public.ob_cx_site_purga_lista(1)', ''))) / length('public.ob_cx_site_purga_lista(1)') <> 1 then
    raise exception 'FALHOU fixture: o corpo vivo do kick nao chama o has_work, a lista da purga e o Vault uma vez cada, desse jeito';
  end if;
  v_txt := replace(replace(v_src, 'public.ob_cx_site_has_work()', format('public.ob_cx_site_has_work(%L::uuid[])', v_rounds)),
                   'public.ob_cx_site_purga_lista(1)', '''{}''::text[]');
  execute format('create function pg_temp._t40_kick(p_secret_name text default ''LI_PUSH_SECRET'') returns jsonb '
                 || 'language plpgsql as %L', v_txt);
  create function pg_temp._t40_vault_fora() returns text language plpgsql volatile as $f$
  begin
    raise exception 'vault fora do ar (simulado)';
  end $f$;
  create temp view _t40_vault as select pg_temp._t40_vault_fora() as name, null::text as decrypted_secret;
  execute format('create function pg_temp._t40_kick_vault(p_secret_name text) returns jsonb language plpgsql as %L',
                 replace(v_txt, 'from vault.decrypted_secrets where', 'from pg_temp._t40_vault where'));

  -- ============================ 01 sem trabalho ============================
  v_caso := '01 sem trabalho (escopado): has_work falso e o kick NAO chama nada (nem le o Vault, nem com um nome de teste)';
  select count(*) into v_n from net.http_request_queue;
  v_j := pg_temp._t40_kick();
  v_j2 := pg_temp._t40_kick('t040-ausente-' || v_tag);
  if public.ob_cx_site_has_work(v_rounds)
     or v_j <> '{"chamado": false, "motivo": "sem_trabalho"}'::jsonb or v_j2 <> v_j
     or (select count(*) from net.http_request_queue) <> v_n then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ fixture: empresas, perfis, cache e fila ============================
  insert into pg_temp._t40_emp (letra, slug)
  select l, 'zzt40' || v_tag || '-' || l
    from unnest(array['a','b','c','d','e','f','g','h','i','j','k','l','m','n','p','q','o','r','s','t','u','v','w',
                      'ax','ay','az','bl']) l;
  select array_agg(slug order by letra) into v_slugs from pg_temp._t40_emp;
  -- empresas no cadastro (e nao esta: so o perfil a cita); d sem site
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count, hq_location, website)
  select slug, 'https://www.linkedin.com/company/' || slug, 'Empresa ' || upper(letra), 'Insurance', 500, 'Brazil',
         case when letra = 'd' then null else 'https://' || slug || '.example.com/' end
    from pg_temp._t40_emp where letra <> 'e';
  -- perfis da rodada 1 (a com duas pessoas; x sem perfil)
  insert into public.ob_cx_profiles (public_identifier, company_slug)
  select 'zzt40' || v_tag || '-p' || p, pg_temp._t40_s(l)
    from (values ('a1','a'), ('a2','a'), ('b','b'), ('c','c'), ('d','d'), ('e','e'), ('f','f')) v(p, l);
  insert into public.ob_cx_round_items (round_id, public_identifier)
  select v_r1, 'zzt40' || v_tag || '-p' || p from unnest(array['a1','a2','b','c','d','e','f','x']) p;
  -- cache: b lido e aprofundado ha 10 dias (valido); c lido ha 91 dias (vencido)
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, resumo, modelo_home,
                                  modelo_resumo, lido_em, aprofundado_em)
  values (pg_temp._t40_s('b'), 'https://x/', 'https://' || pg_temp._t40_s('b') || '.example.com/', 'lido',
          v_dv, v_rv, 'google/gemini-3.8-flash', 'anthropic/claude-sonnet-5.5',
          now() - interval '10 days', now() - interval '10 days'),
         (pg_temp._t40_s('c'), 'https://x/', 'https://' || pg_temp._t40_s('c') || '.example.com/', 'lido',
          v_dv, null, 'google/gemini-3.8-flash', null, now() - interval '91 days', null);
  -- a fila da rodada 1: b, a, c (nessa ordem de chegada) e f ja esgotada
  perform pg_temp._t40_novo_job(v_r1, 'b', 'home', 50);
  perform pg_temp._t40_novo_job(v_r1, 'a', 'home', 40);
  perform pg_temp._t40_novo_job(v_r1, 'c', 'home', 30);
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, tentativas, motivo, created_at)
  values (v_r1, pg_temp._t40_s('f'), 'home', 'falhou', 2, 'tentativas_esgotadas', now() - interval '60 seconds');

  -- ============================ 02 catalogo ============================
  v_caso := '02 catalogo: 5 tabelas com RLS e team_read, ACL (anon nada; authenticated e service_role so leem), sequencia '
         || 'fechada, FKs, indices, updated_at, valido_ate gerada e nao gravavel, aprofundar, o worker POR RODADA (9.0), CHECK de '
         || 'situacao lendo ob_cx_site_situacoes() (com bloqueado)';
  select string_agg(c.relname || ':' || c.relrowsecurity::text, ',' order by c.relname) into v_txt
    from pg_class c where c.oid in ('public.ob_cx_sites'::regclass, 'public.ob_cx_site_jobs'::regclass,
                                    'public.ob_cx_site_calls'::regclass, 'public.ob_cx_site_presumidos'::regclass,
                                    'public.ob_cx_site_worker'::regclass);
  if v_txt <> 'ob_cx_site_calls:true,ob_cx_site_jobs:true,ob_cx_site_presumidos:true,ob_cx_site_worker:true,ob_cx_sites:true' then
    raise exception 'FALHOU % (RLS): %', v_caso, v_txt;
  end if;
  select count(*) into v_n from pg_policy
   where polname = 'team_read' and polcmd = 'r'
     and polrelid in ('public.ob_cx_sites'::regclass, 'public.ob_cx_site_jobs'::regclass, 'public.ob_cx_site_calls'::regclass,
                      'public.ob_cx_site_presumidos'::regclass, 'public.ob_cx_site_worker'::regclass);
  if v_n <> 5 then raise exception 'FALHOU % (policies %)', v_caso, v_n; end if;
  select string_agg(c.relname || ':' || coalesce(a.grantee::regrole::text, 'PUBLIC') || ':' || a.privilege_type, ', ') into v_txt
    from pg_class c, aclexplode(c.relacl) a
   where c.oid in ('public.ob_cx_sites'::regclass, 'public.ob_cx_site_jobs'::regclass, 'public.ob_cx_site_calls'::regclass,
                   'public.ob_cx_site_presumidos'::regclass, 'public.ob_cx_site_worker'::regclass)
     and (a.grantee = 0 or a.grantee = 'anon'::regrole
          or (a.grantee in ('authenticated'::regrole, 'service_role'::regrole) and a.privilege_type <> 'SELECT'));
  if v_txt is not null or not has_table_privilege('service_role', 'public.ob_cx_site_presumidos', 'SELECT') then
    raise exception 'FALHOU % (ACL): %', v_caso, v_txt;
  end if;
  select string_agg(coalesce(a.grantee::regrole::text, 'PUBLIC') || ':' || a.privilege_type, ', ') into v_txt
    from pg_class c, aclexplode(c.relacl) a
   where c.oid = pg_get_serial_sequence('public.ob_cx_site_calls', 'id')::regclass and a.grantee <> c.relowner;
  if v_txt is not null then raise exception 'FALHOU % (sequencia: %)', v_caso, v_txt; end if;
  select string_agg(conname || '=' || confdeltype::text, ',' order by conname) into v_txt
    from pg_constraint where contype = 'f'
     and conrelid in ('public.ob_cx_sites'::regclass, 'public.ob_cx_site_jobs'::regclass, 'public.ob_cx_site_calls'::regclass,
                      'public.ob_cx_site_presumidos'::regclass, 'public.ob_cx_site_worker'::regclass);
  if v_txt <> 'ob_cx_site_calls_job_id_fkey=n,ob_cx_site_calls_round_id_fkey=c,ob_cx_site_jobs_company_slug_fkey=c,'
             || 'ob_cx_site_jobs_round_id_fkey=c,ob_cx_site_presumidos_job_id_fkey=c,ob_cx_site_presumidos_round_id_fkey=c,'
             || 'ob_cx_site_worker_round_id_fkey=c,ob_cx_sites_company_slug_fkey=c' then
    raise exception 'FALHOU % (FKs): %', v_caso, v_txt;
  end if;
  if to_regclass('public.ob_cx_site_jobs_fila_idx') is null or to_regclass('public.ob_cx_site_jobs_company_idx') is null
     or to_regclass('public.ob_cx_site_calls_claim_idx') is null or to_regclass('public.ob_cx_site_presumidos_aberto_idx') is null
     or (select count(*) from pg_trigger where not tgisinternal
          and tgname in ('ob_cx_sites_moddatetime','ob_cx_site_jobs_moddatetime','ob_cx_site_worker_moddatetime')) <> 3 then
    raise exception 'FALHOU % (indices/triggers)', v_caso;
  end if;
  if (select attgenerated from pg_attribute where attrelid = 'public.ob_cx_sites'::regclass and attname = 'valido_ate') <> 's'
     or (select count(*) from public.ob_cx_sites s where s.company_slug = any (v_slugs)
           and s.valido_ate = s.lido_em + interval '90 days') <> 2
     or pg_temp._t40_chk(format('update public.ob_cx_sites set valido_ate = now() where company_slug = %L', pg_temp._t40_s('b')))
        not like '428C9|%'
     or not exists (select 1 from pg_attribute a join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                     where a.attrelid = 'public.ob_cx_sites'::regclass and a.attname = 'aprofundar' and a.attnotnull
                       and pg_get_expr(d.adbin, d.adrelid) = 'false') then
    raise exception 'FALHOU % (valido_ate gerada / aprofundar)', v_caso;
  end if;
  if (select string_agg(a.attname, ',' order by a.attnum) from pg_index i join pg_attribute a on a.attrelid = i.indrelid
        and a.attnum = any (i.indkey) where i.indrelid = 'public.ob_cx_site_worker'::regclass and i.indisprimary) <> 'round_id'
     or to_regclass('public.ob_cx_site_worker_v1_obsoleta') is null
     or has_table_privilege('authenticated', 'public.ob_cx_site_worker_v1_obsoleta', 'SELECT')
     or has_table_privilege('service_role', 'public.ob_cx_site_worker_v1_obsoleta', 'SELECT')
     or pg_get_constraintdef((select oid from pg_constraint where conname = 'ob_cx_sites_situacao_check'))
        !~ '^CHECK \(\(situacao = ANY \((public\.)?ob_cx_site_situacoes\(\)\)\)\)$'
     or public.ob_cx_site_situacoes() <> array['lido', 'sem_site', 'so_vagas_de_terceiros', 'fora_do_ar', 'bloqueado',
                                               'bloqueado_robots', 'robots_inalcancavel', 'sem_conteudo', 'so_login',
                                               'nao_e_o_site'] then
    raise exception 'FALHOU % (worker / situacoes)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 bucket ============================
  v_caso := '03 bucket cx-sites: privado, 5 MiB, so text/markdown; nenhuma policy de storage.objects o cita e TODA expressao '
         || 'de policy e exatamente "(bucket_id = ''<outro>''::text)" (um OR true seria acusado)';
  if not exists (select 1 from storage.buckets where id = 'cx-sites' and name = 'cx-sites' and not public
                   and file_size_limit = 5242880 and allowed_mime_types = array['text/markdown']) then
    raise exception 'FALHOU % (bucket): %', v_caso, (select row_to_json(b)::text from storage.buckets b where id = 'cx-sites');
  end if;
  select string_agg(polname, ', ') into v_txt from pg_policy
   where polrelid = 'storage.objects'::regclass
     and ((coalesce(pg_get_expr(polqual, polrelid), '') || coalesce(pg_get_expr(polwithcheck, polrelid), '')) like '%cx-sites%'
          or (polqual is not null and pg_get_expr(polqual, polrelid) !~ '^\(bucket_id = ''[^'']+''::text\)$')
          or (polwithcheck is not null and pg_get_expr(polwithcheck, polrelid) !~ '^\(bucket_id = ''[^'']+''::text\)$'));
  if v_txt is not null
     or '((bucket_id = ''x''::text) OR true)' ~ '^\(bucket_id = ''[^'']+''::text\)$'
     or '(bucket_id = ''x''::text)' !~ '^\(bucket_id = ''[^'']+''::text\)$' then
    raise exception 'FALHOU % (policies): %', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 CHECKs de ob_cx_sites ============================
  v_caso := '04 CHECKs de ob_cx_sites isolados: situacao, RF-11 (decisao sem lido), resumo sem decisao, aprofundado sem '
         || 'resumo, aprofundar sem decisao, lido sem url, prefixo de outra empresa, motivo';
  v_txt := 'insert into public.ob_cx_sites (company_slug, url_lida, situacao, decisao, resumo, storage_prefix, modelo_home, '
        || 'modelo_resumo, motivo, aprofundado_em, aprofundar) values (%L, %L, %L, %L::jsonb, %L::jsonb, %L, %L, %L, %L, '
        || '%L::timestamptz, %L::boolean)';
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'quebrado', null, null, null, null, null, null, null, false));
  if v_got <> '23514|ob_cx_sites_situacao_check' then raise exception 'FALHOU % (situacao): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'fora_do_ar', v_dv::text, null, null, 'm', null, null, null, false));
  if v_got <> '23514|ob_cx_sites_decisao_check' then raise exception 'FALHOU % (RF-11): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), 'https://d/', 'lido', null, '{"x":1}', null, null, 'm', null, now(), false));
  if v_got <> '23514|ob_cx_sites_resumo_check' then raise exception 'FALHOU % (resumo): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), 'https://d/', 'lido', v_dv::text, null, null, 'm', null, null, now(), false));
  if v_got <> '23514|ob_cx_sites_aprofundado_check' then raise exception 'FALHOU % (aprofundado): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'sem_site', null, null, null, null, null, null, null, true));
  if v_got <> '23514|ob_cx_sites_aprofundar_check' then raise exception 'FALHOU % (aprofundar): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'lido', null, null, null, null, null, null, null, false));
  if v_got <> '23514|ob_cx_sites_lido_check' then raise exception 'FALHOU % (lido sem url): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'sem_site', null, null, pg_temp._t40_s('a') || '/x/', null, null, null, null, false));
  if v_got <> '23514|ob_cx_sites_storage_prefix_check' then raise exception 'FALHOU % (prefixo): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('d'), null, 'sem_site', null, null, null, null, null, 'Texto livre', null, false));
  if v_got <> '23514|ob_cx_sites_motivo_check' then raise exception 'FALHOU % (motivo): %', v_caso, v_got; end if;
  -- a linha valida usa a empresa q, que nao entra em nenhum outro caso (a linha fica ate o fim); 4.0: o prefixo so existe
  -- com resumo e e o da leitura (ob_cx_site_prefixo; lido_em = now(), o padrao)
  v_got := pg_temp._t40_chk(format(v_txt, pg_temp._t40_s('q'), 'https://q.example.com/', 'lido', v_dv::text, v_rv::text,
                                   public.ob_cx_site_prefixo(pg_temp._t40_s('q'), now()), 'm', 'm', null, now(), false));
  if v_got <> 'OK' then raise exception 'FALHOU % (linha valida): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 05 CHECKs de ob_cx_site_jobs ============================
  v_caso := '05 CHECKs de ob_cx_site_jobs isolados: etapa, status, 3 tentativas, lease incoerente, falhou sem motivo, '
         || 'recuo fora de pendente, e a unica (rodada, empresa, etapa)';
  v_txt := 'insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, tentativas, claim_id, lease_ate, '
        || 'reservado_usd, motivo, proxima_em) values (%L, %L, %L, %L, %s, %L::uuid, %L::timestamptz, %L::numeric, %L, %L::timestamptz)';
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'site', 'pendente', 0, null, null, null, null, null));
  if v_got <> '23514|ob_cx_site_jobs_etapa_check' then raise exception 'FALHOU % (etapa): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'home', 'rodando', 0, null, null, null, null, null));
  if v_got <> '23514|ob_cx_site_jobs_status_check' then raise exception 'FALHOU % (status): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'home', 'pendente', 3, null, null, null, null, null));
  if v_got <> '23514|ob_cx_site_jobs_tentativas_check' then raise exception 'FALHOU % (tentativas): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'home', 'em_voo', 0, gen_random_uuid(), now(), null, null, null));
  if v_got <> '23514|ob_cx_site_jobs_lease_check' then raise exception 'FALHOU % (lease): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'home', 'falhou', 0, null, null, null, null, null));
  if v_got <> '23514|ob_cx_site_jobs_fim_check' then raise exception 'FALHOU % (fim): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'home', 'feito', 0, null, null, null, null, now()));
  if v_got <> '23514|ob_cx_site_jobs_proxima_check' then raise exception 'FALHOU % (recuo): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r1, pg_temp._t40_s('a'), 'home', 'pendente', 0, null, null, null, null, null));
  if v_got <> '23505|ob_cx_site_jobs_round_company_etapa_key' then raise exception 'FALHOU % (unica): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 06 CHECKs de ob_cx_site_calls ============================
  v_caso := '06 CHECKs de ob_cx_site_calls isolados: fonte, crawl4ai sem creditos, IA sem modelo, cobrado abaixo do exato';
  v_txt := 'insert into public.ob_cx_site_calls (round_id, company_slug, fonte, creditos, cost_usd, cost_usd_exato, '
        || 'modelo_usado, ok, actor) values (%L, %L, %L, %L::numeric, %s, %s, %L, true, ''suite-040'')';
  -- fonte fora da lista com o resto coerente com "nao e crawl4ai" (sem creditos, com modelo): so o fonte_check cai
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'firecrawl', null, 0.001, 0.001, 'm'));
  if v_got <> '23514|ob_cx_site_calls_fonte_check' then raise exception 'FALHOU % (fonte): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'crawl4ai_scrape', null, 0.001, 0.001, null));
  if v_got <> '23514|ob_cx_site_calls_fonte_campos_check' then raise exception 'FALHOU % (creditos): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'openrouter_site_home', null, 0.001, 0.001, null));
  if v_got <> '23514|ob_cx_site_calls_fonte_campos_check' then raise exception 'FALHOU % (modelo): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_chk(format(v_txt, v_r5, pg_temp._t40_s('g'), 'crawl4ai_scrape', 0.5, 0.0001, 0.0005, null));
  if v_got <> '23514|ob_cx_site_calls_cost_check' then raise exception 'FALHOU % (cobrado): %', v_caso, v_got; end if;
  v_ok := v_ok + 1;

  -- ============================ 07 parametros ============================
  v_caso := '07 parametros: reserva home 0,032 / deep 0,145 (creditos max x 0,001 + IA max); estimativa 0,020 / 0,075 (review m4 da 5.0: a IA da home pela medida); '
         || 'ritmo do plano gratuito (10/min, 2); 2 tentativas, 5 devolucoes, recuo 300 s, lease 420 s, razao minima 0,5';
  if public.ob_cx_site_reserva_usd('home') <> 0.032 or public.ob_cx_site_reserva_usd('deep') <> 0.145
     or public.ob_cx_site_pior_caso_usd('home') <> 0.020 or public.ob_cx_site_pior_caso_usd('deep') <> 0.075
     or public.ob_cx_site_reserva_usd('x') is not null
     or public.ob_cx_site_parametros() -> 'ritmo' <> '{"plano": "gratuito", "por_minuto": 10, "simultaneas": 2}'::jsonb
     or (public.ob_cx_site_parametros() ->> 'tentativas_max')::int <> 2
     or (public.ob_cx_site_parametros() ->> 'liberacoes_max')::int <> 5
     or (public.ob_cx_site_parametros() ->> 'recuo_s')::int <> 300
     or (public.ob_cx_site_parametros() ->> 'lease_s')::int <> 420
     or (public.ob_cx_site_parametros() ->> 'razao_empresas_min')::numeric <> 0.5 then
    raise exception 'FALHOU %: %', v_caso, public.ob_cx_site_parametros();
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 validade por situacao ============================
  v_caso := '08 validade por situacao (decisao da sessao principal): 7 dias para fora_do_ar, robots_inalcancavel, bloqueado e '
         || 'lido sem decisao; 90 dias para o resto (bloqueado_robots, lido com decisao, sem_site)';
  insert into public.ob_cx_sites (company_slug, situacao, url_lida, decisao, modelo_home, lido_em)
  select pg_temp._t40_s(x.l), x.sit, case when x.sit = 'lido' then 'https://x/' end,
         case when x.l = 'v' then v_dv end, case when x.l = 'v' then 'm' end, now()
    from (values ('o','bloqueado_robots'), ('r','fora_do_ar'), ('s','robots_inalcancavel'), ('t','bloqueado'),
                 ('u','lido'), ('v','lido'), ('w','sem_site')) x(l, sit);
  select string_agg(x.l || ':' || extract(day from s.valido_ate - s.lido_em)::int, ',' order by x.l) into v_txt
    from (values ('o'), ('r'), ('s'), ('t'), ('u'), ('v'), ('w')) x(l)
    join public.ob_cx_sites s on s.company_slug = pg_temp._t40_s(x.l);
  if v_txt <> 'o:90,r:7,s:7,t:7,u:7,v:90,w:90' then raise exception 'FALHOU %: %', v_caso, v_txt; end if;
  v_ok := v_ok + 1;

  -- ============================ 09 plan ============================
  v_caso := '09 plan (M3): rodada_inexistente; a_ler/aprofundar/custo/tempo sao o TOTAL (conhecidas + desconhecidas pela razao '
         || 'empresas/pessoa do cache); reuso < 90 dias, sem site, a colher, sem perfil; estimativa x reserva; fila; SO LEITURA';
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try(format('select public.ob_cx_site_plan(%L::uuid)', gen_random_uuid())),
                              'rodada_inexistente');
  v_h := pg_temp._t40_hash(v_rounds, v_slugs);
  v_j := public.ob_cx_site_plan(v_r1);
  -- as regras da funcao, recalculadas aqui sobre o cache (vivo + fixture): aprofundar e razao empresas/pessoa
  select count(*) filter (where situacao = 'lido' and decisao is not null), count(*) filter (where aprofundado_em is not null)
    into v_n, v_n2 from public.ob_cx_sites;
  v_frac := case when v_n >= 20 then v_n2::numeric / v_n else 1 end;
  select count(*), count(distinct company_slug) into v_hp, v_he from public.ob_cx_profiles where company_slug is not null;
  v_razao := case when v_hp >= 20 then greatest(0.5, round(v_he::numeric / v_hp, 4)) else 1 end;
  v_desc := 1 + ceil(1 * v_razao)::int;           -- a colher (e) + a pessoa sem perfil (x)
  v_ac := ceil(2 * v_frac)::int;                  -- a e c
  v_ad := ceil(v_desc * v_frac)::int;
  if v_j -> 'empresas' <> jsonb_build_object('da_rodada', 6, 'a_ler_conhecidas', 2, 'desconhecidas_estimadas', v_desc,
                                             'razao_empresas_por_pessoa', v_razao,
                                             'razao_base', case when v_hp >= 20 then 'historico' else 'pior_caso' end,
                                             'reuso', 1, 'reuso_com_resumo', 1, 'sem_site_no_cadastro', 1, 'a_colher', 1,
                                             'falharam_nesta_rodada', 1, 'pessoas_sem_perfil', 1)
     or (v_j ->> 'a_ler')::int <> 2 + v_desc or (v_j ->> 'reuso')::int <> 1
     or (v_j ->> 'aprofundar_estimado')::int <> v_ac + v_ad
     or v_j ->> 'aprofundar_base' <> (case when v_n >= 20 then 'historico' else 'pior_caso' end)
     or (v_j ->> 'custo_conhecidas_usd')::numeric <> 2 * 0.020 + v_ac * 0.075
     or (v_j ->> 'custo_desconhecidas_usd')::numeric <> v_desc * 0.020 + v_ad * 0.075
     or (v_j ->> 'custo_pior_caso_usd')::numeric <> 2 * 0.020 + v_ac * 0.075 + v_desc * 0.020 + v_ad * 0.075
     or (v_j ->> 'tempo_estimado_s')::numeric
        <> ceil(greatest((2 + v_desc + v_ac + v_ad) * 6.0, ((2 + v_desc) * 15 + (v_ac + v_ad) * 40) / 2.0))
     or v_j -> 'por_empresa_usd' <> '{"home_estimado": 0.020, "deep_estimado": 0.075, "home_reserva": 0.032, '
                                    '"deep_reserva": 0.145, "tentativas_pagas_max": 2}'::jsonb
     or v_j ->> 'custo_base' not like 'estimativa, nao limite:%'
     or v_j -> 'orcamento' <> jsonb_build_object('teto_usd', 15.00, 'gasto_usd', 0.0000, 'reservado_enriquecimento_usd', 0,
                                                 'reservado_site_usd', 0, 'presumido_site_usd', 0, 'saldo_usd', 15.0000,
                                                 -- review M2 da 5.0: ate 2 jobs presos com a reserva inteira
                                                 'margem_reserva_usd', least(2, v_ac + v_ad) * 0.070
                                                   + least(greatest(2 - (v_ac + v_ad), 0), 2 + v_desc) * 0.012,
                                                 'cabe_no_teto', true)
     or v_j -> 'fila' -> 'home' <> '{"pendente": 3, "em_voo": 0, "feito": 0, "falhou": 1, "cancelado": 0}'::jsonb
     or v_j -> 'fila' -> 'deep' <> '{"pendente": 0, "em_voo": 0, "feito": 0, "falhou": 0, "cancelado": 0}'::jsonb
     or not (v_j ->> 'autorizado')::boolean or not (v_j ->> 'ativa')::boolean or (v_j ->> 'completo')::boolean
     or v_j -> 'ritmo' <> public.ob_cx_site_parametros() -> 'ritmo' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  if pg_temp._t40_hash(v_rounds, v_slugs) <> v_h
     or (select provolatile from pg_proc where oid = 'public.ob_cx_site_plan(uuid)'::regprocedure) <> 's' then
    raise exception 'FALHOU % (escreveu ou nao e stable)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 claim: recusas ============================
  v_caso := '10 claim recusa dry_run nulo, autor vazio, worker ausente (gravando), lote fora de 1-20 e lease fora de 30-900';
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(gen_random_uuid(), 4, 420, null, ''x'', null)'), 'dry_run_nulo');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(gen_random_uuid(), 4, 420, null, ''  '', true)'), 'autor_obrigatorio');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(null, 4, 420, null, ''x'', false)'), 'worker_obrigatorio');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(gen_random_uuid(), 0, 420, null, ''x'', true)'), 'limite_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(gen_random_uuid(), 21, 420, null, ''x'', true)'), 'limite_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(gen_random_uuid(), 4, 29, null, ''x'', true)'), 'lease_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_claim(gen_random_uuid(), 4, 901, null, ''x'', true)'), 'lease_invalido');
  v_ok := v_ok + 1;

  -- ============================ 11 claim: dry_run ============================
  v_caso := '11 claim dry_run (o padrao): mostra a e c na ordem, b reaproveitado, sem claim_id, worker livre - e NADA grava';
  v_h := pg_temp._t40_hash(v_rounds, v_slugs);
  v_j := public.ob_cx_site_claim(v_worker, 10, 420, v_rounds);
  if (v_j ->> 'dry_run')::boolean is not true or (v_j ->> 'entregues')::int <> 2 or (v_j ->> 'reaproveitados')::int <> 1
     or not (v_j ->> 'worker_livre')::boolean
     or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t40_s('a')
     or v_j -> 'itens' -> 1 ->> 'company_slug' <> pg_temp._t40_s('c')
     or v_j -> 'itens' -> 0 -> 'claim_id' <> 'null'::jsonb or v_j -> 'lease_ate' <> 'null'::jsonb
     or (v_j -> 'itens' -> 0 ->> 'reserva_usd')::numeric <> 0.032
     or v_j -> 'itens' -> 0 ->> 'url_cadastro' <> 'https://' || pg_temp._t40_s('a') || '.example.com/'
     or v_j -> 'itens' -> 0 -> 'cadastro' ->> 'name' <> 'Empresa A' or v_j -> 'itens' -> 0 -> 'site' <> 'null'::jsonb
     or exists (select 1 from public.ob_cx_site_worker where round_id = any (v_rounds) and worker_id is not null) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  if pg_temp._t40_hash(v_rounds, v_slugs) <> v_h then raise exception 'FALHOU % (gravou)', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 12 claim: lease, reuso, idempotencia ============================
  v_caso := '12 claim gravando: toma o lease do worker; fecha b (leitura < 90 dias) como reaproveitado, entrega a com lease '
         || '420 s/reserva/claim_id; a 2a claim NAO reentrega a (lease valido) e entrega c (cache de 91 dias)';
  v_j := pg_temp._t40_claim(1, false);
  v_cl_a := (v_j -> 'itens' -> 0 ->> 'claim_id')::uuid;
  if (v_j ->> 'entregues')::int <> 1 or (v_j ->> 'reaproveitados')::int <> 1 or (v_j ->> 'worker_ocupado')::boolean
     or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t40_s('a') or v_cl_a is null
     or (v_j ->> 'lease_ate')::timestamptz <> now() + interval '420 seconds'
     or not exists (select 1 from public.ob_cx_site_worker where worker_id = v_worker and lease_ate = now() + interval '420 seconds')
     or not exists (select 1 from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r1, 'a', 'home') and status = 'em_voo'
                      and claim_id = v_cl_a and lease_ate = now() + interval '420 seconds' and reservado_usd = 0.032
                      and tentativas = 0)
     or not exists (select 1 from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r1, 'b', 'home') and status = 'feito'
                      and motivo = 'reaproveitado' and claim_id is null)
     or (select status from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r1, 'c', 'home')) <> 'pendente' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_j := pg_temp._t40_claim(10, false);
  v_cl_c := (v_j -> 'itens' -> 0 ->> 'claim_id')::uuid;
  if (v_j ->> 'entregues')::int <> 1 or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t40_s('c')
     or (select claim_id from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r1, 'a', 'home')) <> v_cl_a
     or public.ob_cx_site_reservado(v_r1) <> 0.064 or public.ob_cx_site_saldo(v_r1) <> 15 - 0.064 then
    raise exception 'FALHOU % (2a claim): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 worker: um por vez ============================
  v_caso := '13 m3 um worker por vez EM CADA RODADA (9.0: o lease e da rodada): outro worker nao recebe lote das rodadas que o 1o tem (worker_ocupado) e o dry_run o ve ocupado; soltar so vale '
         || 'para o proprio worker (dry_run padrao nao solta); solto, o outro toma o lease';
  v_j := public.ob_cx_site_claim(v_w2, 10, 420, v_rounds, 'suite-040', false);
  v_j2 := public.ob_cx_site_claim(v_w2, 10, 420, v_rounds);
  if not (v_j ->> 'worker_ocupado')::boolean or (v_j ->> 'entregues')::int <> 0 or (v_j2 ->> 'worker_livre')::boolean
     or exists (select 1 from public.ob_cx_site_worker where round_id = any (v_rounds) and worker_id is distinct from v_worker) then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  -- cada chamada que grava num comando proprio: as subconsultas de um mesmo comando leem o retrato do INICIO dele
  v_j := public.ob_cx_site_worker_release(v_worker);
  if not (v_j ->> 'liberado')::boolean
     or exists (select 1 from public.ob_cx_site_worker where round_id = any (v_rounds) and worker_id is distinct from v_worker) then
    raise exception 'FALHOU % (release dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_worker_release(v_w2, 'suite-040', false);
  v_j2 := public.ob_cx_site_worker_release(v_worker, 'suite-040', false);
  if (v_j ->> 'liberado')::boolean or not (v_j2 ->> 'liberado')::boolean
     or exists (select 1 from public.ob_cx_site_worker where round_id = any (v_rounds) and (worker_id is not null or lease_ate is not null)) then
    raise exception 'FALHOU % (release): % / %', v_caso, v_j, v_j2;
  end if;
  v_j := public.ob_cx_site_claim(v_w2, 10, 420, v_rounds, 'suite-040', false);
  if (v_j ->> 'worker_ocupado')::boolean
     or exists (select 1 from public.ob_cx_site_worker where round_id = any (v_rounds) and worker_id is distinct from v_w2) then
    raise exception 'FALHOU % (o outro toma): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_worker_release(v_w2, 'suite-040', false);
  if not (v_j ->> 'liberado')::boolean then
    raise exception 'FALHOU % (o outro solta): %', v_caso, v_j;
  end if;
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try('select public.ob_cx_site_worker_release(null, ''x'', false)'), 'worker_obrigatorio');
  v_ok := v_ok + 1;

  -- ============================ 14 apply: o contrato ============================
  v_caso := '14 apply recusa (contrato edge x banco): dry_run nulo, autor, job/claim nulos, chave e desfecho desconhecidos, '
         || 'motivo, RF-11 (decisao ou aprofundar sem site lido), lido sem url, decisao sem modelo, lido_em na home ou '
         || 'ilegivel, custo malformado, job inexistente';
  v_job := pg_temp._t40_job(v_r1, 'a', 'home');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, ''{"desfecho":"falhou","motivo":"x"}'', ''[]'', ''s'', null)', v_job, v_cl_a)), 'dry_run_nulo');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, ''{"desfecho":"falhou","motivo":"x"}'', ''[]'', '' '', true)', v_job, v_cl_a)), 'autor_obrigatorio');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try(format(
    'select public.ob_cx_site_apply(null, %L::uuid, ''{"desfecho":"falhou","motivo":"x"}'')', v_cl_a)), 'job_obrigatorio');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_try(format(
    'select public.ob_cx_site_apply(%L::uuid, null, ''{"desfecho":"falhou","motivo":"x"}'')', v_job)), 'claim_obrigatorio');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '["x"]', '[]'), 'resultado_invalido');
  v_got := pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"concluido","situacao":"lido","texto":"pagina"}', '[]');
  if v_got <> '22023|resultado_invalido: chave desconhecida (texto)' then raise exception 'FALHOU % (chave): %', v_caso, v_got; end if;
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"ok"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"retentar"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"Fora do ar"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"concluido","situacao":"offline"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"concluido","situacao":"fora_do_ar","decisao":{"bom_alvo":"nao"},"modelo":"m"}', '[]'), 'decisao_sem_leitura');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"concluido","situacao":"sem_site","aprofundar":true}', '[]'), 'decisao_sem_leitura');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"concluido","situacao":"lido","url_lida":"ftp://x"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"concluido","situacao":"lido","url_lida":"https://x/","decisao":{"a":1}}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"concluido","situacao":"lido","url_lida":"https://x/","resumo":{"a":1},"modelo":"m"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"concluido","situacao":"sem_site","lido_em":"2026-10-21T00:00:00+00:00"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a,
    '{"desfecho":"falhou","motivo":"x","lido_em":"ontem"}', '[]'), 'resultado_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}', '{}'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"firecrawl","creditos":1,"ok":true}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"crawl4ai_scrape","ok":true}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"crawl4ai_scrape","creditos":0.5,"cost_usd":0.0005,"ok":true}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"openrouter_site_home","cost_usd":0.007,"ok":true}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"openrouter_site_home","cost_usd":-1,"modelo":"m","ok":true}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"crawl4ai_scrape","creditos":0.5}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"crawl4ai_scrape","creditos":0.5,"ok":true,"paginas":1.5}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_job, v_cl_a, '{"desfecho":"falhou","motivo":"x"}',
    '[{"fonte":"crawl4ai_scrape","creditos":0.5,"ok":true,"markdown":"texto"}]'), 'custo_invalido');
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(gen_random_uuid(), v_cl_a, '{"desfecho":"falhou","motivo":"x"}', '[]'),
    'job_inexistente');
  v_ok := v_ok + 1;

  -- ============================ 15 apply: dry_run ============================
  v_res := jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido',
             'url_lida', 'https://' || pg_temp._t40_s('a') || '.example.com/',
             'decisao', v_dv,
             'modelo', 'google/gemini-3.8-flash', 'aprofundar', true);
  v_custo := '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "paginas": 1, "ok": true, "status_http": 200, "duracao_ms": 2000},
               {"fonte": "openrouter_site_home", "cost_usd": 0.00673, "modelo": "google/gemini-3.8-flash", "ok": true,
                "status_http": 200, "duracao_ms": 11000}]';
  v_caso := '15 apply dry_run (o padrao): projeta feito + site_lido + deep + custo 0,0073 - e NADA grava';
  v_h := pg_temp._t40_hash(v_rounds, v_slugs);
  v_j := public.ob_cx_site_apply(v_job, v_cl_a, v_res, v_custo);
  if (v_j ->> 'dry_run')::boolean is not true or v_j ->> 'status' <> 'feito' or v_j ->> 'evento' <> 'site_lido'
     or not (v_j ->> 'deep_criado')::boolean or (v_j ->> 'custo_usd')::numeric <> 0.0073 or (v_j ->> 'chamadas')::int <> 2
     or (v_j ->> 'gasto_depois_usd')::numeric <> 0 or (v_j ->> 'claim_perdido')::boolean then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  if pg_temp._t40_hash(v_rounds, v_slugs) <> v_h then raise exception 'FALHOU % (gravou)', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 16 apply: o escritor unico ============================
  v_caso := '16 apply gravando (home lido): cache com aprofundar e valido_ate = agora + 90 d, 2 chamadas (creditos x 0,001; IA '
         || 'para cima), spent_usd += 0,0073, job feito com a reserva solta, deep criado, UM evento site_lido so com contadores';
  v_j := pg_temp._t40_apply(v_job, v_cl_a, v_res, v_custo, false);
  if v_j ->> 'status' <> 'feito' or not (v_j ->> 'deep_criado')::boolean or (v_j ->> 'acima_da_reserva')::boolean
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('a') and situacao = 'lido'
                      and url_lida = v_res ->> 'url_lida' and url_cadastro = 'https://' || pg_temp._t40_s('a') || '.example.com/'
                      and decisao = v_res -> 'decisao' and modelo_home = 'google/gemini-3.8-flash' and resumo is null
                      and aprofundar and lido_em = now() and valido_ate = now() + interval '90 days')
     or (select string_agg(fonte || ':' || cost_usd || ':' || cost_usd_exato || ':' || coalesce(creditos::text, '-') || ':'
                           || coalesce(modelo_usado, '-') || ':' || (claim_id = v_cl_a)::text, ',' order by fonte)
           from public.ob_cx_site_calls where job_id = v_job)
        <> 'crawl4ai_scrape:0.0005:0.00050000:0.500:-:true,openrouter_site_home:0.0068:0.00673000:-:google/gemini-3.8-flash:true'
     or (select spent_usd from public.ob_cx_rounds where id = v_r1) <> 0.0073
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'feito' and claim_id is null
                      and lease_ate is null and reservado_usd is null and ultimo_claim = v_cl_a and motivo is null)
     or not exists (select 1 from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r1, 'a', 'deep') and status = 'pendente')
     or pg_temp._t40_ev(array[v_r1], 'site_lido') <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  select string_agg(k, ',' order by k collate "C") into v_txt
    from public.ob_cx_events e, jsonb_object_keys(e.data) k where e.round_id = v_r1 and e.event_type = 'site_lido';
  if v_txt <> 'acima_da_reserva,chamadas,company_slug,custo_usd,deep_criado,desfecho,etapa,job_id,liberacoes,motivo,'
              || 'situacao,status,tentativas' then
    raise exception 'FALHOU % (chaves do evento): %', v_caso, v_txt;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 17 replay ============================
  v_caso := '17 o mesmo (job, claim) de novo e replay: nada dobra (custo, gasto, evento, deep)';
  v_h := pg_temp._t40_hash(v_rounds, v_slugs);
  v_j := pg_temp._t40_apply(v_job, v_cl_a, v_res, v_custo, false);
  if not (v_j ->> 'replay')::boolean or pg_temp._t40_hash(v_rounds, v_slugs) <> v_h then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 18 lease vencido: presumido + claim perdido ============================
  v_caso := '18 M2 lease vencido: c volta com claim novo e a tentativa contada, e a reserva ANTIGA fica presa como presumido '
         || '(reentregue); o claim velho grava o custo pago uma vez (claim_perdido) e LIQUIDA o presumido; repetir e replay';
  v_job2 := pg_temp._t40_job(v_r1, 'c', 'home');
  update public.ob_cx_site_jobs set lease_ate = now() - interval '1 second' where id = v_job2;
  if public.ob_cx_site_has_work(v_rounds) is not true then raise exception 'FALHOU % (has_work)', v_caso; end if;
  v_j := pg_temp._t40_claim(10, false);
  v_jd := pg_temp._t40_job(v_r1, 'a', 'deep');
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job2;
  select claim_id into v_cl_d from public.ob_cx_site_jobs where id = v_jd;
  select x -> 'site' ->> 'lido_em' into v_lido from jsonb_array_elements(v_j -> 'itens') x where x ->> 'etapa' = 'deep';
  if (v_j ->> 'entregues')::int <> 2 or (v_j ->> 'presumidos')::int <> 1 or v_cl is null or v_cl = v_cl_c or v_cl_d is null
     or (select tentativas from public.ob_cx_site_jobs where id = v_job2) <> 1
     or (select x -> 'site' ->> 'situacao' from jsonb_array_elements(v_j -> 'itens') x where x ->> 'etapa' = 'deep') <> 'lido'
     or (select x -> 'site' -> 'decisao' from jsonb_array_elements(v_j -> 'itens') x where x ->> 'etapa' = 'deep')
        <> v_res -> 'decisao'
     or v_lido::timestamptz <> now()
     or not exists (select 1 from public.ob_cx_site_presumidos where claim_id = v_cl_c and job_id = v_job2 and usd = 0.032
                      and causa = 'reentregue' and liquidado_em is null)
     or public.ob_cx_site_reservado(v_r1) <> 0.032 + 0.032 + 0.145 then
    raise exception 'FALHOU % (reentrega): % reservado %', v_caso, v_j, public.ob_cx_site_reservado(v_r1);
  end if;
  v_j := pg_temp._t40_apply(v_job2, v_cl_c, '{"desfecho": "retentar", "motivo": "timeout_edge"}',
                            '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "ok": true}]', false);
  if not (v_j ->> 'claim_perdido')::boolean or not (v_j ->> 'presumido_liquidado')::boolean
     or (v_j ->> 'custo_usd')::numeric <> 0.0005
     or (select spent_usd from public.ob_cx_rounds where id = v_r1) <> 0.0078
     or (select count(*) from public.ob_cx_site_calls where job_id = v_job2 and claim_id = v_cl_c) <> 1
     or not exists (select 1 from public.ob_cx_site_presumidos where claim_id = v_cl_c and liquidado_em = now()
                      and liquidado_usd = 0.0005)
     or public.ob_cx_site_reservado(v_r1) <> 0.032 + 0.145
     or (select claim_id from public.ob_cx_site_jobs where id = v_job2) <> v_cl
     or (select status from public.ob_cx_site_jobs where id = v_job2) <> 'em_voo'
     or (select lido_em from public.ob_cx_sites where company_slug = pg_temp._t40_s('c')) <> now() - interval '91 days'
     or not exists (select 1 from public.ob_cx_events where round_id = v_r1 and event_type = 'site_claim_perdido'
                      and (data ->> 'presumido_liquidado')::boolean) then
    raise exception 'FALHOU % (perdido): %', v_caso, v_j;
  end if;
  v_h := pg_temp._t40_hash(v_rounds, v_slugs);
  v_j := pg_temp._t40_apply(v_job2, v_cl_c, '{"desfecho": "retentar", "motivo": "timeout_edge"}',
                            '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "ok": true}]', false);
  if not (v_j ->> 'replay')::boolean or pg_temp._t40_hash(v_rounds, v_slugs) <> v_h then
    raise exception 'FALHOU % (replay do perdido): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 19 esgotar pelo lease ============================
  v_caso := '19 o 2o lease vencido esgota: c falhou/tentativas_esgotadas (2), evento site_falhou (lease_expirado), a reserva '
         || 'vira presumido (esgotado) e CONTINUA no reservado (M2), e o job nunca mais e entregue';
  update public.ob_cx_site_jobs set lease_ate = now() - interval '1 second' where id = v_job2;
  if public.ob_cx_site_destino((select j from public.ob_cx_site_jobs j where j.id = v_job2)) <> 'esgotar' then
    raise exception 'FALHOU % (destino)', v_caso;
  end if;
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'esgotados')::int <> 1 or (v_j ->> 'entregues')::int <> 0 or (v_j ->> 'presumidos')::int <> 1
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job2 and status = 'falhou'
                      and motivo = 'tentativas_esgotadas' and tentativas = 2 and claim_id is null and reservado_usd is null)
     or not exists (select 1 from public.ob_cx_events where round_id = v_r1 and event_type = 'site_falhou'
                      and data ->> 'causa' = 'lease_expirado' and (data ->> 'job_id')::uuid = v_job2)
     or not exists (select 1 from public.ob_cx_site_presumidos where claim_id = v_cl and causa = 'esgotado' and usd = 0.032
                      and liquidado_em is null)
     or public.ob_cx_site_reservado(v_r1) <> 0.032 + 0.145 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 0 or (select status from public.ob_cx_site_jobs where id = v_job2) <> 'falhou' then
    raise exception 'FALHOU % (de novo): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 20 deep ============================
  v_caso := '20 apply do deep: sem lido_em e recusado; com o lido_em da claim grava resumo, modelo, prefixo e aprofundado_em; '
         || 'custo do lote (4,25 creditos para cima = 0,0043) + IA; evento site_aprofundado; so o presumido fica preso';
  perform pg_temp._t40_expect(v_caso, pg_temp._t40_tapply(v_jd, v_cl_d,
    '{"desfecho":"concluido","modelo":"m","resumo":{"a":1}}', '[]'), 'resultado_invalido');
  v_j := pg_temp._t40_apply(v_jd, v_cl_d,
           jsonb_build_object('desfecho', 'concluido', 'modelo', 'anthropic/claude-sonnet-5.5', 'lido_em', v_lido,
                              'storage_prefix', public.ob_cx_site_prefixo(pg_temp._t40_s('a'), v_lido::timestamptz),
                              'resumo', v_rv),
           '[{"fonte": "crawl4ai_batch", "creditos": 4.25, "paginas": 8, "ok": true},
             {"fonte": "openrouter_site_deep", "cost_usd": 0.035, "modelo": "anthropic/claude-sonnet-5.5", "ok": true}]', false);
  if v_j ->> 'status' <> 'feito' or v_j ->> 'evento' <> 'site_aprofundado' or (v_j ->> 'custo_usd')::numeric <> 0.0393
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('a') and aprofundado_em = now()
                      and modelo_resumo = 'anthropic/claude-sonnet-5.5' and resumo = v_rv
                      and storage_prefix = public.ob_cx_site_prefixo(pg_temp._t40_s('a'), v_lido::timestamptz)
                      and decisao = v_res -> 'decisao')
     or (select spent_usd from public.ob_cx_rounds where id = v_r1) <> 0.0471
     or public.ob_cx_site_reservado(v_r1) <> 0.032 or pg_temp._t40_ev(array[v_r1], 'site_aprofundado') <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 21 deep reaproveitado / sem home ============================
  v_caso := '21 claim do deep: empresa ja aprofundada e valida = reaproveitado; sem leitura da home = cancelado '
         || '(sem_leitura_da_home); nenhum entregue';
  perform pg_temp._t40_novo_job(v_r2, 'b', 'deep', 20);
  perform pg_temp._t40_novo_job(v_r2, 'g', 'deep', 19);
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 0 or (v_j ->> 'reaproveitados')::int <> 1 or (v_j ->> 'sem_home')::int <> 1
     or (select status || '/' || motivo from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r2, 'b', 'deep')) <> 'feito/reaproveitado'
     or (select status || '/' || motivo from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r2, 'g', 'deep'))
        <> 'cancelado/sem_leitura_da_home' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 22 retentar pago ============================
  v_caso := '22 retentar COM custo conta tentativa e recua 5 min (a fila nao o ve); vencido o recuo volta; a 2a paga esgota';
  v_job := pg_temp._t40_novo_job(v_r2, 'h', 'home', 18);
  v_custo := '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "ok": true},
               {"fonte": "openrouter_site_home", "cost_usd": 0.002, "modelo": "typesafe/jev-router", "ok": false,
                "motivo": "openrouter_503", "status_http": 503}]';
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "openrouter_503"}', v_custo, false);
  v_j2 := pg_temp._t40_claim(10, false);
  if v_j ->> 'status' <> 'pendente' or v_j ->> 'evento' <> 'site_retentar'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'pendente' and tentativas = 1
                      and liberacoes = 0 and proxima_em = now() + interval '300 seconds' and motivo = 'openrouter_503'
                      and claim_id is null and reservado_usd is null)
     or public.ob_cx_site_destino((select j from public.ob_cx_site_jobs j where j.id = v_job)) is not null
     or (v_j2 ->> 'entregues')::int <> 0 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  update public.ob_cx_site_jobs set proxima_em = now() - interval '1 second' where id = v_job;
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  if (v_j ->> 'entregues')::int <> 1 or (v_j -> 'itens' -> 0 ->> 'tentativas')::int <> 1 or v_cl is null then
    raise exception 'FALHOU % (volta): %', v_caso, v_j;
  end if;
  v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "openrouter_503"}', v_custo, false);
  v_j2 := pg_temp._t40_claim(10, false);
  if v_j ->> 'status' <> 'falhou'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'falhou' and tentativas = 2
                      and motivo = 'tentativas_esgotadas' and proxima_em is null)
     or (v_j2 ->> 'entregues')::int <> 0
     or (select spent_usd from public.ob_cx_rounds where id = v_r2) <> 0.0050 then
    raise exception 'FALHOU % (esgota): % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 23 devolucoes sem custo ============================
  v_caso := '23 retentar SEM custo conta devolucao (tentativa paga nao): na 5a, falhou/provedor_indisponivel; nenhum custo';
  v_job := pg_temp._t40_novo_job(v_r2, 'i', 'home', 17);
  for v_k in 1..5 loop
    update public.ob_cx_site_jobs set proxima_em = now() - interval '1 second' where id = v_job and proxima_em is not null;
    v_j := pg_temp._t40_claim(10, false);
    select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
    if v_cl is null then raise exception 'FALHOU % (claim %): %', v_caso, v_k, v_j; end if;
    v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "crawl4ai_429"}', '[]', false);
  end loop;
  if not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'falhou' and motivo = 'provedor_indisponivel'
                   and liberacoes = 5 and tentativas = 0)
     or exists (select 1 from public.ob_cx_site_calls where job_id = v_job)
     or pg_temp._t40_ev(array[v_r2], 'site_retentar') <> 1 + 4 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 24 a mesma empresa em duas rodadas ============================
  v_caso := '24 a mesma empresa em duas rodadas: so UMA em voo; o resultado (so_vagas_de_terceiros: RF-11, sem decisao) '
         || 'vira cache e a outra rodada reaproveita sem pagar';
  perform pg_temp._t40_novo_job(v_r1, 'k', 'home', 16);
  perform pg_temp._t40_novo_job(v_r2, 'k', 'home', 16);
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 1 or (v_j ->> 'mesma_empresa_em_voo')::int <> 1
     or (select count(*) from public.ob_cx_site_jobs where company_slug = pg_temp._t40_s('k') and status = 'em_voo') <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where company_slug = pg_temp._t40_s('k') and status = 'em_voo';
  v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "concluido", "situacao": "so_vagas_de_terceiros"}', '[]', false);
  v_j2 := pg_temp._t40_claim(10, false);
  if v_j ->> 'evento' <> 'site_sem_site' or (v_j2 ->> 'reaproveitados')::int <> 1
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('k')
                      and situacao = 'so_vagas_de_terceiros' and decisao is null and valido_ate = now() + interval '90 days')
     or (select string_agg(status || '/' || coalesce(motivo, '-'), ',' order by status, motivo)
           from public.ob_cx_site_jobs where company_slug = pg_temp._t40_s('k')) <> 'feito/reaproveitado,feito/-' then
    raise exception 'FALHOU % (reuso): % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 25 configuracao para a rodada ============================
  v_caso := '25 configuracao (402) devolve o job sem contar nada e PARA a rodada (site_credito_esgotado); site_retomado '
         || 'religa; outra configuracao (site_configuracao) para de novo';
  v_job := pg_temp._t40_novo_job(v_r4, 'j', 'home', 15);
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "configuracao", "motivo": "no_credit"}', '[]', false);
  v_j2 := pg_temp._t40_claim(10, false);
  if v_j ->> 'evento' <> 'site_credito_esgotado' or public.ob_cx_site_rodada_ativa(v_r4)
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'pendente' and tentativas = 0
                      and liberacoes = 0 and proxima_em is null and claim_id is null)
     or public.ob_cx_site_destino((select j from public.ob_cx_site_jobs j where j.id = v_job)) <> 'entregar'
     or (v_j2 ->> 'entregues')::int <> 0 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r4, 'enriquecendo', 'site_retomado', 'suite-040', '{}');
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  if not public.ob_cx_site_rodada_ativa(v_r4) or (v_j ->> 'entregues')::int <> 1 or v_cl is null then
    raise exception 'FALHOU % (retomado): %', v_caso, v_j;
  end if;
  v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "configuracao", "motivo": "secret_ausente"}', '[]', false);
  if v_j ->> 'evento' <> 'site_configuracao' or public.ob_cx_site_rodada_ativa(v_r4) then
    raise exception 'FALHOU % (de novo): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 26 rodada ativa ============================
  v_caso := '26 a fila so anda em rodada enriquecendo com o ULTIMO evento = enriquecimento_autorizado (o mesmo "sim" da '
         || 'etapa 5); cancelar para, autorizar de novo religa, outra fase para';
  if public.ob_cx_site_rodada_ativa(v_r5) or public.ob_cx_site_rodada_ativa(gen_random_uuid()) then
    raise exception 'FALHOU % (criada)', v_caso;
  end if;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r5;
  if public.ob_cx_site_rodada_ativa(v_r5) then raise exception 'FALHOU % (sem autorizacao)', v_caso; end if;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r5, 'enriquecendo', 'enriquecimento_autorizado', 'suite-040', '{}');
  if not public.ob_cx_site_rodada_ativa(v_r5) then raise exception 'FALHOU % (autorizada)', v_caso; end if;
  perform pg_temp._t40_cancela(v_r5);
  if public.ob_cx_site_rodada_ativa(v_r5) then raise exception 'FALHOU % (cancelada)', v_caso; end if;
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  values (v_r5, 'enriquecendo', 'enriquecimento_autorizado', 'suite-040', '{}');
  if not public.ob_cx_site_rodada_ativa(v_r5) then raise exception 'FALHOU % (reautorizada)', v_caso; end if;
  update public.ob_cx_rounds set phase = 'triada' where id = v_r5;
  if public.ob_cx_site_rodada_ativa(v_r5) then raise exception 'FALHOU % (triada)', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 27 C1: reaproveitar a home cria o deep que faltou ============================
  v_caso := '27 M1 (C1): a rodada A le a home de X com aprofundar e e cancelada antes do deep; a rodada B reaproveita a home '
         || 'e GANHA o seu deep (aprofundamentos_criados), e o has_work o enxerga';
  perform pg_temp._t40_novo_job(v_r6, 'ax', 'home', 9);
  v_j := pg_temp._t40_claim(10, false);
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r6, 'ax', 'home');
  v_j := pg_temp._t40_apply(v_job, v_cl,
           jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://ax.example.com/',
                              'decisao', v_dv, 'modelo', 'google/gemini-3.8-flash', 'aprofundar', true),
           '[]', false);
  perform pg_temp._t40_cancela(v_r6);
  perform pg_temp._t40_novo_job(v_r7, 'ax', 'home', 8);
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'reaproveitados')::int <> 1 or (v_j ->> 'aprofundamentos_criados')::int <> 1
     or (v_j ->> 'entregues')::int <> 0
     or (select status from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r7, 'ax', 'home')) <> 'feito'
     or (select status from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r7, 'ax', 'deep')) <> 'pendente'
     or (select status from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r6, 'ax', 'deep')) <> 'pendente'
     or not public.ob_cx_site_has_work(v_rounds)
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('ax') and aprofundar
                      and aprofundado_em is null) then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  -- a rodada B sai da fila para nao mexer nos contadores dos casos seguintes
  perform pg_temp._t40_cancela(v_r7);
  v_ok := v_ok + 1;

  -- ============================ 28 C2: job morto nao trava a empresa ============================
  v_caso := '28 M4 (C2): o job de Y da rodada C fica em voo com lease vencido e C e cancelada; a rodada B pede Y: has_work '
         || 'verdadeiro E a claim entrega (ocupada so com lease valido)';
  perform pg_temp._t40_novo_job(v_r8, 'ay', 'home', 7);
  v_j := pg_temp._t40_claim(10, false);
  update public.ob_cx_site_jobs set lease_ate = now() - interval '1 second' where id = pg_temp._t40_job(v_r8, 'ay', 'home');
  perform pg_temp._t40_cancela(v_r8);
  v_job := pg_temp._t40_novo_job(v_r2, 'ay', 'home', 6);
  if public.ob_cx_site_ocupada(pg_temp._t40_s('ay'), 'home', v_job) or not public.ob_cx_site_has_work(v_rounds) then
    raise exception 'FALHOU % (ocupada/has_work)', v_caso;
  end if;
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 1 or (v_j ->> 'mesma_empresa_em_voo')::int <> 0
     or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t40_s('ay')
     or (select status from public.ob_cx_site_jobs where id = v_job) <> 'em_voo'
     or (select status from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r8, 'ay', 'home')) <> 'em_voo' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 29 C3: resumo de leitura antiga nao cai na nova ============================
  v_caso := '29 m1 (C3): o deep de Z sai com a leitura 1; a leitura vence e outra rodada rele a home (leitura 2); o deep velho '
         || 'aplica: cancelado/leitura_trocada, custo gravado, o resumo NAO e gravado sobre a leitura 2';
  insert into public.ob_cx_sites (company_slug, situacao, url_lida, decisao, modelo_home, aprofundar, lido_em)
  values (pg_temp._t40_s('az'), 'lido', 'https://az.example.com/', jsonb_set(v_dv, '{bom_alvo,motivo}', '"sinal_da_oferta"'), 'm', true,
          now() - interval '89 days');
  v_jd := pg_temp._t40_novo_job(v_r2, 'az', 'deep', 5);
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl_d from public.ob_cx_site_jobs where id = v_jd;
  select x -> 'site' ->> 'lido_em' into v_lido from jsonb_array_elements(v_j -> 'itens') x where (x ->> 'job_id')::uuid = v_jd;
  update public.ob_cx_sites set lido_em = now() - interval '91 days' where company_slug = pg_temp._t40_s('az');
  v_job := pg_temp._t40_novo_job(v_r1, 'az', 'home', 4);
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  if v_cl is null or v_cl_d is null or v_lido::timestamptz <> now() - interval '89 days' then
    raise exception 'FALHOU % (claims): %', v_caso, v_j;
  end if;
  v_j := pg_temp._t40_apply(v_job, v_cl,
           jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://az.example.com/',
                              'decisao', jsonb_set(v_dv, '{bom_alvo,motivo}', '"setor_da_oferta"'), 'modelo', 'm'), '[]', false);
  v_j := pg_temp._t40_apply(v_jd, v_cl_d,
           jsonb_build_object('desfecho', 'concluido', 'modelo', 'm', 'lido_em', v_lido, 'resumo', v_rv),
           '[{"fonte": "crawl4ai_batch", "creditos": 4.25, "paginas": 8, "ok": true}]', false);
  if v_j ->> 'status' <> 'cancelado' or v_j ->> 'motivo' <> 'leitura_trocada' or v_j ->> 'evento' <> 'site_falhou'
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('az')
                      and decisao = jsonb_set(v_dv, '{bom_alvo,motivo}', '"setor_da_oferta"')
                      and resumo is null and aprofundado_em is null and lido_em = now())
     or (select count(*) from public.ob_cx_site_calls where job_id = v_jd) <> 1 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 30 bloqueado ============================
  v_caso := '30 M5: a situacao bloqueado (anti-robo/WAF) e aceita, vira site_bloqueado e vale 7 dias';
  v_job := pg_temp._t40_novo_job(v_r2, 'bl', 'home', 3);
  v_j := pg_temp._t40_claim(10, false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  v_j := pg_temp._t40_apply(v_job, v_cl, '{"desfecho": "concluido", "situacao": "bloqueado", "motivo": "c4_blocked"}', '[]', false);
  if v_j ->> 'evento' <> 'site_bloqueado' or v_j ->> 'status' <> 'feito'
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t40_s('bl') and situacao = 'bloqueado'
                      and motivo = 'c4_blocked' and valido_ate = now() + interval '7 days') then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 31 C4: rede nova ============================
  -- 2.600 pessoas: com a razao no piso (0,5) e NENHUM aprofundamento, so as homes ja passam de US$ 15 (1.300 x 0,020) -
  -- a assercao vale com qualquer cache vivo
  v_caso := '31 M3 (C4): rede nova (2.600 pessoas, nenhum perfil): a_ler e custo sao das desconhecidas (razao empresas/pessoa '
         || 'do cache), nao zero, e cabe_no_teto = false quando so elas estouram o teto de US$ 15';
  insert into public.ob_cx_round_items (round_id, public_identifier)
  select v_r9, 'zzt40' || v_tag || '-n' || g from generate_series(1, 2600) g;
  v_j := public.ob_cx_site_plan(v_r9);
  select count(*) filter (where situacao = 'lido' and decisao is not null), count(*) filter (where aprofundado_em is not null)
    into v_n, v_n2 from public.ob_cx_sites;
  v_frac := case when v_n >= 20 then v_n2::numeric / v_n else 1 end;
  v_desc := ceil(2600 * v_razao)::int;
  v_ad := ceil(v_desc * v_frac)::int;
  if (v_j ->> 'a_ler')::int <> v_desc or (v_j -> 'empresas' ->> 'a_ler_conhecidas')::int <> 0
     or (v_j ->> 'custo_conhecidas_usd')::numeric <> 0
     or (v_j ->> 'custo_pior_caso_usd')::numeric <> v_desc * 0.020 + v_ad * 0.075
     or (v_j ->> 'custo_pior_caso_usd')::numeric <= 15 or (v_j -> 'orcamento' ->> 'cabe_no_teto')::boolean
     or (v_j ->> 'tempo_estimado_s')::numeric <= 0 or (v_j ->> 'aprofundar_estimado')::int <> v_ad then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 32 reserva x saldo ============================
  v_caso := '32 reserva x saldo (teto 0,05): entrega l (0,032) e segura m; avisa site_teto_insuficiente UMA vez; o custo '
         || 'real libera m; o run aberto da Apify (0,02) tambem conta no saldo e segura de novo (novo aviso)';
  perform pg_temp._t40_novo_job(v_r3, 'l', 'home', 14);
  perform pg_temp._t40_novo_job(v_r3, 'm', 'home', 13);
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 1 or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t40_s('l')
     or v_j -> 'rodadas_sem_saldo' <> jsonb_build_array(v_r3) or pg_temp._t40_ev(array[v_r3], 'site_teto_insuficiente') <> 1
     or not public.ob_cx_site_teto_avisado(v_r3) or public.ob_cx_site_saldo(v_r3) <> 0.018 then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 0 or pg_temp._t40_ev(array[v_r3], 'site_teto_insuficiente') <> 1 then
    raise exception 'FALHOU % (sem 2o aviso): %', v_caso, v_j;
  end if;
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where id = pg_temp._t40_job(v_r3, 'l', 'home');
  v_j := pg_temp._t40_apply(v_job, v_cl,
           jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://l.example.com/',
                              'decisao', jsonb_set(jsonb_set(jsonb_set(v_dv, '{bom_alvo,valor}', '"nao"'), '{bom_alvo,motivo}',
                                                   '"fora_dos_setores"'), '{potencial_cliente,valor}', '"nao"'),
                              'modelo', 'google/gemini-3.8-flash'),
           '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "ok": true},
             {"fonte": "openrouter_site_home", "cost_usd": 0.00673, "modelo": "google/gemini-3.8-flash", "ok": true}]', false);
  if public.ob_cx_site_saldo(v_r3) <> 0.05 - 0.0073 or public.ob_cx_site_teto_avisado(v_r3)
     or (v_j ->> 'deep_criado')::boolean then
    raise exception 'FALHOU % (custo real): % saldo %', v_caso, v_j, public.ob_cx_site_saldo(v_r3);
  end if;
  insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd)
  values (v_r3, 'profile', 'harvestapi~linkedin-profile-scraper', 1, 0.02);
  v_j := pg_temp._t40_claim(10, false);
  if (v_j ->> 'entregues')::int <> 0 or public.ob_cx_site_saldo(v_r3) <> 0.05 - 0.0073 - 0.02
     or pg_temp._t40_ev(array[v_r3], 'site_teto_insuficiente') <> 2
     or (public.ob_cx_site_plan(v_r3) -> 'orcamento' ->> 'reservado_enriquecimento_usd')::numeric <> 0.02
     or (public.ob_cx_site_plan(v_r3) -> 'orcamento' ->> 'saldo_usd')::numeric <> 0.0227 then
    raise exception 'FALHOU % (Apify): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 33 ob_cx_cost_daily ============================
  v_caso := '33 ob_cx_cost_daily com o ramo do site: por fonte (chamadas, paginas, custo, falhas) = ob_cx_site_calls, e o '
         || 'total das rodadas = spent_usd; security_invoker mantido';
  select string_agg(fonte || ':' || chamadas || ':' || itens || ':' || custo_usd || ':' || falhas, ',' order by fonte) into v_txt
    from public.ob_cx_cost_daily where round_id = v_r1;
  if v_txt <> 'crawl4ai_batch:1:8:0.0043:0,crawl4ai_scrape:2:1:0.0010:0,openrouter_site_deep:1:0:0.0350:0,'
              || 'openrouter_site_home:1:0:0.0068:0' then
    raise exception 'FALHOU % (r1): %', v_caso, v_txt;
  end if;
  select string_agg(fonte || ':' || chamadas || ':' || itens || ':' || custo_usd || ':' || falhas, ',' order by fonte) into v_txt
    from public.ob_cx_cost_daily where round_id = v_r2;
  if v_txt <> 'crawl4ai_batch:1:8:0.0043:0,crawl4ai_scrape:2:0:0.0010:0,openrouter_site_home:2:0:0.0040:2' then
    raise exception 'FALHOU % (r2): %', v_caso, v_txt;
  end if;
  if (select sum(custo_usd) from public.ob_cx_cost_daily where round_id = any (v_rounds))
       <> (select sum(spent_usd) from public.ob_cx_rounds where id = any (v_rounds))
     or not coalesce((select reloptions @> array['security_invoker=true'] from pg_class
                       where oid = 'public.ob_cx_cost_daily'::regclass), false) then
    raise exception 'FALHOU % (total/invoker)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 34 kick ============================
  v_caso := '34 kick: segredo travado (corpo vivo); na copia escopada, com trabalho e o lease do worker valido NAO chama; '
         || 'solto: secret_ausente, secret_lookup_failed, e a chamada a ob-cx-site {action: poll} (desfeita com a suite)';
  foreach v_got in array array['OB_PUSH_SECRET', 'imappw-x@luby.com.br', ''] loop
    v_got := pg_temp._t40_try(format('select public.ob_cx_site_kick(%L)', v_got));
    if v_got not like '22023|segredo_invalido:%' then raise exception 'FALHOU % (segredo): %', v_caso, v_got; end if;
  end loop;
  if pg_temp._t40_try('select public.ob_cx_site_kick(null)') not like '22023|segredo_invalido:%' then
    raise exception 'FALHOU % (null)', v_caso;
  end if;
  perform pg_temp._t40_novo_job(v_r2, 'n', 'home', 2);
  v_j := pg_temp._t40_claim(10, false);
  perform pg_temp._t40_novo_job(v_r2, 'p', 'home', 1);
  select count(*) into v_n from net.http_request_queue;
  v_j := pg_temp._t40_kick();
  if not public.ob_cx_site_has_work(v_rounds) or v_j <> '{"chamado": false, "motivo": "worker_em_voo"}'::jsonb
     or (select count(*) from net.http_request_queue) <> v_n then
    raise exception 'FALHOU % (worker): %', v_caso, v_j;
  end if;
  perform public.ob_cx_site_worker_release(v_worker, 'suite-040', false);
  v_got := pg_temp._t40_try(format('select pg_temp._t40_kick(%L)', 't040-ausente-' || v_tag || '-nao-existe'));
  if v_got not like '22023|secret_ausente:%' then raise exception 'FALHOU % (ausente): %', v_caso, v_got; end if;
  v_got := pg_temp._t40_try(format('select pg_temp._t40_kick_vault(%L)', 't040-ausente-' || v_tag));
  if v_got not like '22023|secret_lookup_failed:%' then raise exception 'FALHOU % (lookup): %', v_caso, v_got; end if;
  select count(*) into v_n from net.http_request_queue;
  v_j := pg_temp._t40_kick();
  if not (v_j ->> 'chamado')::boolean or (v_j ->> 'request_id') is null
     or (select count(*) from net.http_request_queue) <> v_n + 1
     or not exists (select 1 from net.http_request_queue q where q.id = (v_j ->> 'request_id')::bigint
                     and q.url = 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-site'
                     and convert_from(q.body, 'UTF8')::jsonb = '{"action": "poll"}'::jsonb
                     and q.headers ? 'x-li-secret' and q.timeout_milliseconds = 150000) then
    raise exception 'FALHOU % (chamada): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 35 has_work ============================
  v_caso := '35 has_work (escopado): verdadeiro com trabalho; falso quando as rodadas saem de enriquecendo (o kick volta a '
         || 'sem_trabalho)';
  if not public.ob_cx_site_has_work(v_rounds) then raise exception 'FALHOU % (com trabalho)', v_caso; end if;
  update public.ob_cx_rounds set phase = 'triada' where id = any (v_rounds);
  v_j := pg_temp._t40_kick();
  if public.ob_cx_site_has_work(v_rounds) or v_j <> '{"chamado": false, "motivo": "sem_trabalho"}'::jsonb then
    raise exception 'FALHOU % (sem trabalho): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 36 blindagem e corpos ============================
  v_caso := '36 blindagem: RPCs SECURITY DEFINER, search_path fixo, EXECUTE so service_role; ajudantes e v1 renomeadas '
         || 'fechadas; dry_run DEFAULT true por ultimo; SKIP LOCKED + trava + lease do worker na claim; o cron e SO o da 046 '
         || '(35 * * * *, so o kick); corpos = '
         || 'arquivos';
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_plan(uuid)'::regprocedure,
                   'public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean)'::regprocedure,
                   'public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean)'::regprocedure,
                   'public.ob_cx_site_has_work(uuid[])'::regprocedure, 'public.ob_cx_site_kick(text)'::regprocedure,
                   'public.ob_cx_site_worker_release(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_reler(text[], uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_purga_lista(integer)'::regprocedure,
                   'public.ob_cx_site_local_confere(text)'::regprocedure, 'public.ob_cx_site_leitor_estado(uuid)'::regprocedure,
                   'public.ob_cx_site_retomar(uuid, text, boolean)'::regprocedure)
     and p.prosecdef and 'search_path=public, pg_temp' = any (p.proconfig)
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 12 then raise exception 'FALHOU % (RPCs: %)', v_caso, v_n; end if;
  select string_agg(p.proname, ', ') into v_txt from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname like 'ob\_cx\_site\_%' and p.proname <> 'ob_cx_site_domain'
     and (p.proconfig is null or has_function_privilege('anon', p.oid, 'EXECUTE')
          or has_function_privilege('authenticated', p.oid, 'EXECUTE')
          or (p.proname not in ('ob_cx_site_plan','ob_cx_site_claim','ob_cx_site_apply','ob_cx_site_has_work',
                                'ob_cx_site_kick','ob_cx_site_worker_release','ob_cx_site_cancel','ob_cx_site_reler',
                                'ob_cx_site_purga_lista','ob_cx_site_local_confere','ob_cx_site_leitor_estado',
                                'ob_cx_site_retomar')
              and has_function_privilege('service_role', p.oid, 'EXECUTE')));
  if v_txt is not null then raise exception 'FALHOU % (ajudantes: %)', v_caso, v_txt; end if;
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean)'::regprocedure,
                   'public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean)'::regprocedure,
                   'public.ob_cx_site_worker_release(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_cancel(uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_reler(text[], uuid, text, boolean)'::regprocedure,
                   'public.ob_cx_site_retomar(uuid, text, boolean)'::regprocedure)
     and (p.proargnames)[p.pronargs] = 'p_dry_run' and pg_get_function_arguments(p.oid) like '%p_dry_run boolean DEFAULT true';
  if v_n <> 6 then raise exception 'FALHOU % (dry_run: %)', v_caso, v_n; end if;
  select prosrc into v_src from pg_proc where oid = 'public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean)'::regprocedure;
  if v_src not like '%for update of j skip locked%' or v_src not like '%pg_advisory_xact_lock(hashtext(''ob_cx_site_claim''))%'
     or v_src not like '%insert into public.ob_cx_site_worker as w (round_id, worker_id, lease_ate)%' then
    raise exception 'FALHOU % (claim sem SKIP LOCKED/trava/worker)', v_caso;
  end if;
  -- 9.0: o cron da nuvem, SE existir, e o unico e chama so o kick; depois da 9.8 ele nao existe (v_cron diz qual)
  v_cron := case when exists (select 1 from cron.job where jobname = 'ob_cx_site_poll') then 'presente' else 'ausente' end;
  if (select count(*) from cron.job where command ilike '%ob_cx_site%' or jobname ilike '%cx_site%') <> (case v_cron when 'presente' then 1 else 0 end)
     or (v_cron = 'presente' and not exists (select 1 from cron.job where jobname = 'ob_cx_site_poll' and schedule = '35 * * * *'
                                               and command = 'select public.ob_cx_site_kick()' and active)) then
    raise exception 'FALHOU % (cron)', v_caso;
  end if;
  select string_agg(p.proname, ', ' order by p.proname) into v_txt
    from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1)
     and md5(p.prosrc) <> split_part(m, ':', 2);
  select count(*) into v_n from pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname like 'ob\_cx\_site\_%' and p.proname <> 'ob_cx_site_domain';
  if v_txt is not null or v_n <> cardinality(c_md5) then
    raise exception 'FALHOU % (corpos: % / % funcoes)', v_caso, v_txt, v_n;
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 040: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 040 (fila do site: cache, lease, worker por rodada, presumidos, escritor unico, reserva x saldo, kick; kick vivo md5 %; cron %): %/% OK. SUITE ENCERRADA COM ROLLBACK.',
    v_md5, v_cron, v_ok, c_total;
end
$suite$;
