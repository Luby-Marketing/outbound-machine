-- =============================================================================
-- 045_ob_cx_site_etapa5.test.sql - Tarefa 5.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite da LIGACAO da leitura do site a etapa 5 (045) e da rede de protecao do RF-14 (045b): as homes que faltam
-- (ob_cx_site_homes_faltando) e quem as cria (a claim) e enxerga (o has_work); a pendencia (ob_cx_site_pendencia, a regra
-- da triagem e do completo); o plano do site e o da etapa 5 (a linha do site, o total somado, o saldo sem o preso do
-- site); o "sim" com tudo reaproveitado (ob_cx_enrich_reserve autoriza os sites); o has_work do enriquecimento com o
-- preso do site; o validador v3 e o apply v6 (o "nao" de quem e potencial cliente vale e aprofunda); o cron da 046; o
-- catalogo e os corpos = arquivo; e o achado da integracao (045c, caso 13): o `sem_tempo` sem custo nao conta devolucao
-- nem recua. A espera da triagem e o empresa_concorrente estao na 013 (casos 16-19).
-- O review da 5.0 (045d/047b, 22/10/2026): caso 04 com as chaves novas da pendencia; 06 com a margem da reserva no total;
-- 14 (M1) a rodada sem NENHUM "sim" com empresa de site sem leitura = nao_autorizada; 15 (M2) a margem no cabe_no_teto e o
-- teto que acaba NO MEIO da leitura - sem_saldo, a parada nomeada, a recusa da triagem com as duas saidas e o cancelamento;
-- 16 (M3) o apply v8: sem_tempo_no_inicio conta e recua, o 2o tardio seguido conta, a 5a fecha nao_cabe_no_poll; 17 (m3/m4)
-- o so_site so sem empresa a buscar e a IA estimada da home pela medida.
--
-- Como rodar: no envelope de md5 do README (execute_sql) ou colado no SQL Editor. ESCOPADA A FIXTURE como a 040: toda
-- claim e todo has_work do site recebem p_rounds = as rodadas da fixture; o lease do worker vivo e tomado dentro da
-- transacao (volta atras) - uma claim viva que chegue durante a suite espera a trava e cai no lock_timeout de 5 s. NAO
-- rodar com uma cadeia de leitura do site em andamento (a claim da suite esperaria o worker). O caso 08 precisa do
-- has_work do enriquecimento FALSO no banco vivo (linha de base conferida; senao a suite diz e para).
-- Fixture SINTETICA (conta t-cx-suite-045-*, empresas e pessoas zzt45*, rodadas da oferta modernizacao-de-legado) e
-- TERMINA SEMPRE EM `raise exception`: o placar sai na mensagem e tudo volta atras. Nao remove linha nenhuma, nao toca no
-- Vault, nao chama a rede.
-- =============================================================================
do $suite$
declare
  c_total constant int := 17;
  -- corpos vivos = arquivos 045 (homes_faltando, has_work, claim, has_work do enriquecimento), 045b (decisao_erro v3) e
  -- 045d (o review da 5.0: parametros, pendencia, plan do site, plan/reserve do enriquecimento e o apply v8)
  c_md5 constant text[] := array[
    'ob_cx_site_homes_faltando:85c0e648c72613c3fca0c67dc13e3b23', 'ob_cx_site_pendencia:67f498b7fe56b1d5b4d664f4956bc084',
    'ob_cx_site_has_work:688038f2dfa1d42a029c210873c2507f', 'ob_cx_site_claim:deaf7459357987080b92bfd18655ce9d',
    'ob_cx_site_plan:a909f20a53925081de673ded82241326', 'ob_cx_enrich_plan:b1806ff508c87027172955146efdeb55',
    'ob_cx_enrich_has_work:4e536883525596fa09231d9c80b43194', 'ob_cx_enrich_reserve:0aec3bb5d0aeb01065922c21e5bef0e9',
    'ob_cx_site_decisao_erro:1657a34ec9230d6064f29e8d90180e0d', 'ob_cx_site_apply:64311daef783955e251e78bbc5b2a407',
    'ob_cx_site_parametros:0727bd6cbb2e638b36b5b10458dbcd85'];
  -- uma decisao VALIDA (a D0 da 042): versao 2, potencial cliente = sim, bom alvo = sim
  v_d0     jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"publico":null,"potencial_cliente":{"valor":"sim","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_txt    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_n      int;
  v_num    numeric;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_worker uuid := gen_random_uuid();
  v_r1 uuid; v_r2 uuid; v_r3 uuid; v_r4 uuid; v_r5 uuid; v_r6 uuid; v_r7 uuid; v_r8 uuid; v_r9 uuid; v_r10 uuid;
  v_r11 uuid; v_r12 uuid; v_r13 uuid; v_r14 uuid;
  v_c      numeric;
  v_m      numeric;
  v_rounds uuid[];
  v_job    uuid;
  v_cl     uuid;
  v_dec    jsonb;
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t45_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;

  create temporary table _t45_ctx (worker uuid not null, rounds uuid[] not null) on commit drop;
  create function pg_temp._t45_s(p text) returns text
  language sql as $f$ select 'zzt45' || (select substr(md5(worker::text), 1, 8) from pg_temp._t45_ctx) || '-' || p $f$;
  create function pg_temp._t45_claim(p_rounds uuid[], p_dry boolean) returns jsonb
  language sql as $f$
    select public.ob_cx_site_claim((select worker from pg_temp._t45_ctx), 10, 420, p_rounds, 'suite-045', p_dry)
  $f$;
  -- uma pessoa listada na rodada, com perfil apontando para a empresa (o perfil e global: nasce uma vez)
  create function pg_temp._t45_pessoa(p_round uuid, p_pid text, p_emp text, p_status text default 'listado') returns void
  language sql as $f$
    insert into public.ob_cx_profiles (public_identifier, company_slug)
    values (pg_temp._t45_s(p_pid), case when p_emp is null then null else pg_temp._t45_s(p_emp) end)
    on conflict (public_identifier) do nothing;
    insert into public.ob_cx_round_items (round_id, public_identifier, status, motivo)
    values (p_round, pg_temp._t45_s(p_pid), p_status, case when p_status <> 'listado' then 'fixture' end);
  $f$;
  create function pg_temp._t45_ev(p_round uuid, p_tipo text) returns void
  language sql as $f$
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round, (select phase from public.ob_cx_rounds where id = p_round), p_tipo, 'suite-045', '{}')
  $f$;
  create function pg_temp._t45_homes(p_round uuid, p_ativas boolean default true) returns text
  language sql as $f$
    select coalesce(string_agg(right(f.company_slug, 1), ',' order by f.company_slug), '-')
      from public.ob_cx_site_homes_faltando(array[p_round], p_ativas) f
  $f$;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-045-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 045', 'br', true);
  v_r1  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r2  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r3  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r4  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r5  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r6  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r7  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r8  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 0.20, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r9  := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 0.01, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_r10 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  v_rounds := array[v_r1, v_r2, v_r3, v_r4, v_r5, v_r6, v_r7, v_r8, v_r9, v_r10];
  insert into pg_temp._t45_ctx values (v_worker, v_rounds);
  update public.ob_cx_site_worker set worker_id = null, lease_ate = null where round_id = any (v_rounds);

  -- empresas: a (site, cache valido e aprofundar, sem resumo), b (site, sem cache), c (SEM site), e (site, job home ja
  -- feito na R1), f e g (site: a R10), i e j (site: o preso do caso 08); zfora nao esta no cadastro
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website)
  select pg_temp._t45_s(l), 'https://www.linkedin.com/company/' || pg_temp._t45_s(l), 'Empresa ' || upper(l),
         case when l = 'c' then null else 'https://' || pg_temp._t45_s(l) || '.example.com/' end
    from unnest(array['a','b','c','e','f','g','i','j']) l;
  insert into public.ob_cx_sites (company_slug, url_cadastro, url_lida, situacao, decisao, modelo_home, lido_em, aprofundar)
  values (pg_temp._t45_s('a'), 'https://x/', 'https://' || pg_temp._t45_s('a') || '.example.com/', 'lido', v_d0, 'm', now(), true);

  -- R1: ativa (enriquecendo + o "sim"): a (duas pessoas), b, c (sem site), e (job feito) e uma sem_dado com a empresa f
  -- (nao conta: so pessoa listada). A empresa fora do cadastro esta na R9 (caso 08): aqui ela seria empresa a buscar
  update public.ob_cx_rounds set phase = 'enriquecendo' where id in (v_r1, v_r2, v_r3, v_r4, v_r10);
  update public.ob_cx_rounds set phase = 'triada' where id = v_r5;
  update public.ob_cx_rounds set phase = 'listada' where id in (v_r6, v_r7, v_r8, v_r9);
  perform pg_temp._t45_ev(r, 'enriquecimento_autorizado') from unnest(array[v_r1, v_r3, v_r4, v_r5, v_r10]) r;
  perform pg_temp._t45_pessoa(v_r1, 'pa1', 'a');
  perform pg_temp._t45_pessoa(v_r1, 'pa2', 'a');
  perform pg_temp._t45_pessoa(v_r1, 'pb', 'b');
  perform pg_temp._t45_pessoa(v_r1, 'pc', 'c');
  perform pg_temp._t45_pessoa(v_r1, 'pe', 'e');
  perform pg_temp._t45_pessoa(v_r1, 'pf', 'f', 'sem_dado');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, motivo)
  values (v_r1, pg_temp._t45_s('e'), 'home', 'feito', 'reaproveitado');
  -- R2: sem "sim"; R3: o "sim" cancelado; R4: o "sim" e depois a parada por configuracao; R5: triada (com o "sim")
  perform pg_temp._t45_pessoa(r, 'pa1', 'a') from unnest(array[v_r2, v_r3, v_r4, v_r5]) r;
  perform pg_temp._t45_ev(v_r3, 'enriquecimento_cancelado');
  perform pg_temp._t45_ev(v_r4, 'site_configuracao');

  -- ============================ 01 homes_faltando ============================
  v_caso := '01 homes_faltando: so rodada em enriquecendo com o "sim" (e ATIVA, por padrao); so pessoa listada; empresa do '
         || 'cadastro COM site e sem o job home na rodada (a leitura valida tambem entra); p_so_ativas=false ve a parada';
  v_got := format('r1=%s r2=%s r3=%s r4=%s r4_parada=%s r5=%s vazio=%s',
                  pg_temp._t45_homes(v_r1), pg_temp._t45_homes(v_r2), pg_temp._t45_homes(v_r3), pg_temp._t45_homes(v_r4),
                  pg_temp._t45_homes(v_r4, false), pg_temp._t45_homes(v_r5),
                  (select count(*) from public.ob_cx_site_homes_faltando('{}'::uuid[])));
  if v_got <> 'r1=a,b r2=- r3=- r4=- r4_parada=a r5=- vazio=0'
     or (select count(*) from public.ob_cx_site_homes_faltando(v_rounds)) <> 2 then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 02 has_work ============================
  v_caso := '02 has_work (escopado) enxerga as homes que faltam na rodada ativa e so nela';
  if not public.ob_cx_site_has_work(array[v_r1]) or public.ob_cx_site_has_work(array[v_r2, v_r3, v_r4, v_r5]) then
    raise exception 'FALHOU %: r1=% outras=%', v_caso, public.ob_cx_site_has_work(array[v_r1]),
      public.ob_cx_site_has_work(array[v_r2, v_r3, v_r4, v_r5]);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 03 a claim cria as homes ============================
  v_caso := '03 claim: dry_run CONTA as homes (homes_criadas) e nao grava; gravando CRIA (a e b), fecha a (leitura valida) '
         || 'como reaproveitado e lhe cria o deep, entrega b; de novo cria 0 e entrega o deep de a';
  v_j := pg_temp._t45_claim(array[v_r1], true);
  if (v_j ->> 'homes_criadas')::int <> 2 or (v_j ->> 'entregues')::int <> 0
     or exists (select 1 from public.ob_cx_site_jobs where round_id = v_r1 and company_slug in (pg_temp._t45_s('a'), pg_temp._t45_s('b'))) then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j - 'itens';
  end if;
  v_j := pg_temp._t45_claim(array[v_r1], false);
  select string_agg(right(company_slug, 1) || ':' || etapa || ':' || status || ':' || coalesce(motivo, '-'), ',' order by company_slug, etapa)
    into v_got from public.ob_cx_site_jobs where round_id = v_r1;
  if (v_j ->> 'homes_criadas')::int <> 2 or (v_j ->> 'reaproveitados')::int <> 1 or (v_j ->> 'entregues')::int <> 1
     or (v_j ->> 'aprofundamentos_criados')::int <> 1 or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t45_s('b')
     or v_got <> 'a:deep:pendente:-,a:home:feito:reaproveitado,b:home:em_voo:-,e:home:feito:reaproveitado' then
    raise exception 'FALHOU % (gravando): % jobs=%', v_caso, v_j - 'itens', v_got;
  end if;
  v_j := pg_temp._t45_claim(array[v_r1], false);
  if (v_j ->> 'homes_criadas')::int <> 0 or (v_j ->> 'entregues')::int <> 1 or v_j -> 'itens' -> 0 ->> 'etapa' <> 'deep'
     or public.ob_cx_site_has_work(array[v_r1]) then
    raise exception 'FALHOU % (idempotente): %', v_caso, v_j - 'itens';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 04 pendencia ============================
  v_caso := '04 pendencia: em leitura conta jobs abertos + homes + deeps a criar; parada por configuracao segura (com o '
         || 'motivo); sem o "sim", cancelada ou fora de enriquecendo, so o job em voo com lease valido';
  v_j := public.ob_cx_site_pendencia(v_r1);
  if v_j <> jsonb_build_object('autorizada', true, 'ativa', true, 'parada', false, 'parou_por', null, 'jobs_abertos', 2,
                               'homes_a_criar', 0, 'deeps_a_criar', 0, 'pendentes', 2, 'sem_saldo', 0, 'nao_autorizada', 0) then
    raise exception 'FALHOU % (r1): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_pendencia(v_r4);
  if (v_j ->> 'pendentes')::int <> 1 or not (v_j ->> 'parada')::boolean or v_j ->> 'parou_por' <> 'site_configuracao'
     or (v_j ->> 'homes_a_criar')::int <> 1 then
    raise exception 'FALHOU % (r4 parada): %', v_caso, v_j;
  end if;
  -- R2 (sem o "sim") e R3 (cancelada): um job pendente nao segura; um em voo com lease valido segura; vencido nao
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa) values (v_r2, pg_temp._t45_s('a'), 'home');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, claim_id, lease_ate, reservado_usd)
  values (v_r3, pg_temp._t45_s('a'), 'home', 'em_voo', gen_random_uuid(), now() + interval '5 minutes', 0.032),
         (v_r3, pg_temp._t45_s('b'), 'home', 'em_voo', gen_random_uuid(), now() - interval '1 minute', 0.032);
  v_got := format('r2=%s r3=%s r5=%s', public.ob_cx_site_pendencia(v_r2) ->> 'pendentes',
                  public.ob_cx_site_pendencia(v_r3) ->> 'pendentes', public.ob_cx_site_pendencia(v_r5) ->> 'pendentes');
  if v_got <> 'r2=0 r3=1 r5=0' or public.ob_cx_site_pendencia(gen_random_uuid()) is not null then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 05 plano do site ============================
  v_caso := '05 plano do site: completo = pendencia.pendentes = 0 (a regra da triagem), e a chave pendencia e a mesma; '
         || 'antes do "sim" completo vale com autorizado = false';
  v_j := public.ob_cx_site_plan(v_r1);
  v_j2 := public.ob_cx_site_plan(v_r2);
  if (v_j ->> 'completo')::boolean or v_j -> 'pendencia' <> public.ob_cx_site_pendencia(v_r1)
     or not (v_j2 ->> 'completo')::boolean or (v_j2 ->> 'autorizado')::boolean
     or (public.ob_cx_site_plan(v_r4) ->> 'completo')::boolean then
    raise exception 'FALHOU %: r1=% r2=%', v_caso, v_j -> 'pendencia', v_j2 -> 'pendencia';
  end if;
  v_ok := v_ok + 1;

  -- ============================ 06 plano da etapa 5 ============================
  v_caso := '06 plano da etapa 5: a linha do site, o total SOMADO (perfis + empresas + site + a margem da reserva do site, '
         || 'review M2), o saldo sem o preso do site '
         || '(reservado_usd = a soma), cabe_no_teto pelo total; completo espera os sites (enriquecimento_completo e o de antes)';
  v_j := public.ob_cx_enrich_plan(v_r1);
  v_j2 := public.ob_cx_site_plan(v_r1);
  v_num := public.ob_cx_site_reservado(v_r1);
  if v_num <> 0.032 + 0.145
     or (v_j -> 'custo_projetado' ->> 'site_usd')::numeric <> (v_j2 ->> 'custo_pior_caso_usd')::numeric
     or (v_j -> 'custo_projetado' ->> 'site_margem_reserva_usd')::numeric
        is distinct from (v_j2 -> 'orcamento' ->> 'margem_reserva_usd')::numeric
     or (v_j -> 'custo_projetado' ->> 'total_pior_caso_usd')::numeric
        <> (v_j -> 'custo_projetado' ->> 'perfis_usd')::numeric + (v_j -> 'custo_projetado' ->> 'empresas_pior_caso_usd')::numeric
           + (v_j2 ->> 'custo_pior_caso_usd')::numeric + (v_j2 -> 'orcamento' ->> 'margem_reserva_usd')::numeric
     or (v_j -> 'orcamento' ->> 'reservado_site_usd')::numeric <> v_num
     or (v_j -> 'orcamento' ->> 'reservado_usd')::numeric <> v_num + public.ob_cx_enrich_reservado(v_r1)
     or (v_j -> 'orcamento' ->> 'saldo_usd')::numeric <> 15 - v_num
     or (v_j -> 'orcamento' ->> 'cabe_no_teto')::boolean
        is distinct from ((v_j -> 'custo_projetado' ->> 'total_pior_caso_usd')::numeric <= 15 - v_num)
     or v_j -> 'site' <> v_j2 - array['round_id', 'fase', 'orcamento']
     or (v_j ->> 'completo')::boolean or not (v_j ->> 'enriquecimento_completo')::boolean then
    raise exception 'FALHOU %: % / %', v_caso, v_j - array['site', 'perfis', 'empresas', 'tempo_medido'], v_num;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 o "sim" com tudo reaproveitado ============================
  v_caso := '07 o "sim" com tudo reaproveitado (a rede ja lida): o start autoriza os sites - dry_run diz autoriza_site e '
         || 'nao grava; gravando: enriquecimento_autorizado (so_site) e fase enriquecendo, UMA vez; sem empresa com site, nada';
  perform pg_temp._t45_pessoa(v_r6, 'pa1', 'a');
  perform pg_temp._t45_pessoa(v_r7, 'pc', 'c');
  v_j := public.ob_cx_enrich_reserve(v_r6, 'profile', 500, false, 'suite-045', true);
  if not (v_j ->> 'nada_a_fazer')::boolean or not coalesce((v_j ->> 'autoriza_site')::boolean, false) or v_j ->> 'fase' <> 'listada'
     or (select phase from public.ob_cx_rounds where id = v_r6) <> 'listada'
     or exists (select 1 from public.ob_cx_events where round_id = v_r6 and event_type = 'enriquecimento_autorizado') then
    raise exception 'FALHOU % (dry_run): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_enrich_reserve(v_r6, 'profile', 500, false, 'suite-045', false);
  v_j2 := public.ob_cx_enrich_reserve(v_r6, 'company', 500, false, 'suite-045', false);
  perform public.ob_cx_enrich_reserve(v_r6, 'profile', 500, false, 'suite-045', false);
  select count(*), max(data::text) into v_n, v_got from public.ob_cx_events where round_id = v_r6 and event_type = 'enriquecimento_autorizado';
  if not coalesce((v_j ->> 'autoriza_site')::boolean, false) or v_j ->> 'fase' <> 'enriquecendo' or v_j2 ? 'autoriza_site'
     or (select phase from public.ob_cx_rounds where id = v_r6) <> 'enriquecendo' or v_n <> 1
     or (v_got::jsonb ->> 'so_site')::boolean is not true or (v_got::jsonb ->> 'saldo_usd')::numeric <> 15
     or pg_temp._t45_homes(v_r6) <> 'a' or not public.ob_cx_site_rodada_ativa(v_r6)
     or exists (select 1 from public.ob_cx_enrich_runs where round_id = v_r6) then
    raise exception 'FALHOU % (gravando): % / % eventos=% %', v_caso, v_j, v_j2, v_n, v_got;
  end if;
  v_j := public.ob_cx_enrich_reserve(v_r7, 'profile', 500, false, 'suite-045', false);
  if v_j ? 'autoriza_site' or (select phase from public.ob_cx_rounds where id = v_r7) <> 'listada'
     or exists (select 1 from public.ob_cx_events where round_id = v_r7 and event_type = 'enriquecimento_autorizado') then
    raise exception 'FALHOU % (sem site): %', v_caso, v_j;
  end if;
  -- a colheita (auto = true) nunca autoriza
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r7;
  v_j := public.ob_cx_enrich_reserve(v_r7, 'profile', 500, true, 'suite-045', false);
  if v_j ->> 'bloqueio' <> 'nao_autorizado' or exists (select 1 from public.ob_cx_events where round_id = v_r7 and event_type = 'enriquecimento_autorizado') then
    raise exception 'FALHOU % (auto): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 o preso do site no saldo do enriquecimento ============================
  v_caso := '08 o preso do site sai do saldo do enriquecimento: a reserva recusa o run que so caberia sem ele (e diz o '
         || 'reservado), o plano mostra o saldo e o has_work dorme com o aviso dado e acorda quando o preso sai';
  -- R8 (teto 0,20): 3 pessoas sem perfil (0,012) e um job do site em voo com 0,19 preso
  insert into public.ob_cx_round_items (round_id, public_identifier)
  select v_r8, pg_temp._t45_s(x) from unnest(array['n1','n2','n3']) x;
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, claim_id, lease_ate, reservado_usd)
  values (v_r8, pg_temp._t45_s('i'), 'home', 'em_voo', gen_random_uuid(), now() + interval '5 minutes', 0.19);
  v_got := pg_temp._t45_try(format('select public.ob_cx_enrich_reserve(%L, ''profile'', 500, false, ''suite-045'', true)', v_r8));
  v_j := public.ob_cx_enrich_plan(v_r8);
  if v_got not like '22023|teto_insuficiente: 3 itens%reservado 0.19%'
     or (v_j -> 'orcamento' ->> 'saldo_usd')::numeric <> 0.01 or (v_j -> 'orcamento' ->> 'reservado_site_usd')::numeric <> 0.19
     or (v_j -> 'orcamento' ->> 'cabe_no_teto')::boolean then
    raise exception 'FALHOU % (reserva/plano): % / %', v_caso, v_got, v_j -> 'orcamento';
  end if;
  -- R9 (teto 0,01, enriquecendo com o "sim"): uma empresa a buscar (0,0041) e 0,008 do site preso -> nao cabe
  if public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU % (linha de base: o has_work do enriquecimento ja era verdadeiro no banco vivo - rodar depois)', v_caso;
  end if;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r9;
  perform pg_temp._t45_ev(v_r9, 'enriquecimento_autorizado');
  perform pg_temp._t45_pessoa(v_r9, 'pz', 'zfora');
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, claim_id, lease_ate, reservado_usd)
  values (v_r9, pg_temp._t45_s('j'), 'home', 'em_voo', gen_random_uuid(), now() + interval '5 minutes', 0.008)
  returning id into v_job;
  perform pg_temp._t45_ev(v_r9, 'teto_insuficiente_auto');
  if pg_temp._t45_homes(v_r9) <> '-' then
    raise exception 'FALHOU % (a empresa fora do cadastro nao vira home): %', v_caso, pg_temp._t45_homes(v_r9);
  end if;
  if public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU % (has_work com o preso do site: devia dormir)', v_caso;
  end if;
  update public.ob_cx_site_jobs set reservado_usd = 0.001 where id = v_job;
  if not public.ob_cx_enrich_has_work() then
    raise exception 'FALHOU % (has_work sem o preso: devia acordar)', v_caso;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 09 a rede de protecao do RF-14 (validador v3) ============================
  v_caso := '09 validador v3 (045b): o "nao" de quem e potencial cliente vale (contraindicacao em todas, fora dos setores); '
         || 'nao_e_potencial_cliente de cliente, concorrente como cliente e o resto continuam recusados';
  v_got := format('%s|%s|%s|%s|%s',
    coalesce(public.ob_cx_site_decisao_erro(v_d0 || '{"bom_alvo":{"valor":"nao","motivo":"contraindicacao_em_todas","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}'), 'ok'),
    coalesce(public.ob_cx_site_decisao_erro(v_d0 || '{"bom_alvo":{"valor":"nao","motivo":"fora_dos_setores","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}'), 'ok'),
    coalesce(public.ob_cx_site_decisao_erro(v_d0 || '{"bom_alvo":{"valor":"nao","motivo":"nao_e_potencial_cliente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}'), 'ok'),
    coalesce(public.ob_cx_site_decisao_erro(v_d0 || '{"concorrente":{"valor":"sim","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"}}'), 'ok'),
    coalesce(public.ob_cx_site_decisao_erro(v_d0 || '{"bom_alvo":{"valor":"sim","motivo":"fora_dos_setores","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}'), 'ok'));
  if v_got <> 'ok|ok|motivo_incoerente|concorrente_como_cliente|motivo_incoerente' then
    raise exception 'FALHOU %: %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 10 o apply v6 ============================
  v_caso := '10 apply v6 (045b): a home com o "nao" de potencial cliente e aprofundar GRAVA, guarda aprofundar e cria o '
         || 'deep; o "nao" de alta confianca de quem NAO e potencial cliente com aprofundar continua recusado (RF-14)';
  perform pg_temp._t45_pessoa(v_r10, 'pf2', 'f');
  perform pg_temp._t45_pessoa(v_r10, 'pg2', 'g');
  v_j := pg_temp._t45_claim(array[v_r10], false);
  if (v_j ->> 'homes_criadas')::int <> 2 or (v_j ->> 'entregues')::int <> 2 then
    raise exception 'FALHOU % (claim): %', v_caso, v_j - 'itens';
  end if;
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where round_id = v_r10 and company_slug = pg_temp._t45_s('f');
  v_dec := v_d0 || '{"bom_alvo":{"valor":"nao","motivo":"contraindicacao_em_todas","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}';
  v_j := public.ob_cx_site_apply(v_job, v_cl, jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido',
           'url_lida', 'https://f.example.com/', 'modelo', 'm', 'aprofundar', true, 'decisao', v_dec), '[]', 'suite-045', false);
  if v_j ->> 'status' <> 'feito' or not (v_j ->> 'deep_criado')::boolean
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t45_s('f') and aprofundar
                      and decisao #>> '{bom_alvo,valor}' = 'nao' and decisao #>> '{potencial_cliente,valor}' = 'sim')
     or not exists (select 1 from public.ob_cx_site_jobs where round_id = v_r10 and company_slug = pg_temp._t45_s('f')
                      and etapa = 'deep' and status = 'pendente') then
    raise exception 'FALHOU % (rede): %', v_caso, v_j;
  end if;
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where round_id = v_r10 and company_slug = pg_temp._t45_s('g');
  v_dec := (v_d0 || '{"potencial_cliente":{"valor":"nao","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}')
           || '{"bom_alvo":{"valor":"nao","motivo":"nao_e_potencial_cliente","confianca":"alta","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"}}';
  v_got := pg_temp._t45_try(format(
    'select public.ob_cx_site_apply(%L::uuid, %L::uuid, %L::jsonb, ''[]''::jsonb, ''suite-045'', false)', v_job, v_cl,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://g.example.com/', 'modelo', 'm',
                       'aprofundar', true, 'decisao', v_dec)));
  if v_got not like '22023|resultado_invalido: aprofundar so com bom alvo = sim, ou nao com confianca baixa ou de potencial cliente%' then
    raise exception 'FALHOU % (fora da rede): %', v_caso, v_got;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 o cron da 046 ============================
  v_caso := '11 o cron ob_cx_site_poll (046): ativo em 35 * * * * chamando SO o kick (sem condicao propria - o relogio da '
         || 'purga); o unico cron do site; o 35 fora dos minutos dos crons da feature (17/27/47/57, 25/55, 45 7)';
  select count(*) into v_n from cron.job
   where jobname = 'ob_cx_site_poll' and schedule = '35 * * * *' and command = 'select public.ob_cx_site_kick()' and active;
  if v_n <> 1 or (select count(*) from cron.job where command ilike '%ob\_cx\_site%' or jobname ilike '%cx\_site%') <> 1
     or exists (select 1 from cron.job where jobname like 'ob\_cx\_%' and jobname <> 'ob_cx_site_poll'
                  and schedule ~ '(^|,)35( |,)') then
    raise exception 'FALHOU %: %', v_caso, (select string_agg(jobname || ' ' || schedule, '; ') from cron.job where jobname like 'ob\_cx\_%');
  end if;
  v_ok := v_ok + 1;

  -- ============================ 12 catalogo e corpos ============================
  v_caso := '12 catalogo: as 2 funcoes novas sao stable, search_path fixo, fechadas para todos os papeis (so as RPCs '
         || 'SECURITY DEFINER as chamam); as RPCs mudadas seguem definer/search_path/lock_timeout/service_role; corpos = arquivo';
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_homes_faltando(uuid[], boolean)'::regprocedure, 'public.ob_cx_site_pendencia(uuid)'::regprocedure)
     and p.provolatile = 's' and not p.prosecdef and 'search_path=public, pg_temp' = any (p.proconfig)
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE')
     and not has_function_privilege('service_role', p.oid, 'EXECUTE');
  if v_n <> 2 then raise exception 'FALHOU % (novas: %)', v_caso, v_n; end if;
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean)'::regprocedure,
                   'public.ob_cx_site_has_work(uuid[])'::regprocedure, 'public.ob_cx_site_plan(uuid)'::regprocedure,
                   'public.ob_cx_enrich_plan(uuid)'::regprocedure, 'public.ob_cx_enrich_has_work()'::regprocedure,
                   'public.ob_cx_enrich_reserve(uuid, text, integer, boolean, text, boolean)'::regprocedure,
                   'public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean)'::regprocedure)
     and p.prosecdef and 'search_path=public, pg_temp' = any (p.proconfig)
     and (p.proname not in ('ob_cx_site_claim', 'ob_cx_enrich_reserve', 'ob_cx_site_apply') or 'lock_timeout=5s' = any (p.proconfig))
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if v_n <> 7 then raise exception 'FALHOU % (mudadas: %)', v_caso, v_n; end if;
  select string_agg(p.proname, ', ' order by p.proname) into v_txt
    from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1) and md5(p.prosrc) <> split_part(m, ':', 2);
  select count(*) into v_n from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1);
  if v_txt is not null or v_n <> cardinality(c_md5) then raise exception 'FALHOU % (corpos: % / %)', v_caso, v_txt, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 13 o achado da integracao (045c) ============================
  v_caso := '13 apply v7 (045c): retentar sem_tempo SEM custo volta pendente SEM recuo e SEM contar devolucao (o has_work o '
         || 've na hora); com custo e tentativa paga com recuo; outra devolucao sem custo (429) segue contando e recuando';
  -- o job g da R10 ficou em voo (o apply do caso 10 foi recusado)
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where round_id = v_r10 and company_slug = pg_temp._t45_s('g');
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo"}', '[]', 'suite-045', false);
  if v_j ->> 'status' <> 'pendente' or v_j ->> 'evento' <> 'site_retentar'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'pendente' and proxima_em is null
                      and liberacoes = 0 and tentativas = 0 and motivo = 'sem_tempo' and claim_id is null)
     or public.ob_cx_site_destino((select j from public.ob_cx_site_jobs j where j.id = v_job)) is distinct from 'entregar'
     or not public.ob_cx_site_has_work(array[v_r10]) then
    raise exception 'FALHOU % (sem custo): %', v_caso, v_j;
  end if;
  -- de novo na fila: a claim o entrega (com o deep da f) e o retorno COM custo e tentativa paga com recuo
  v_j := pg_temp._t45_claim(array[v_r10], false);
  select claim_id into v_cl from public.ob_cx_site_jobs where id = v_job;
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo"}',
           '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "ok": true}]', 'suite-045', false);
  if v_j ->> 'status' <> 'pendente'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and tentativas = 1 and liberacoes = 0
                      and proxima_em = now() + interval '300 seconds') then
    raise exception 'FALHOU % (com custo): %', v_caso, v_j;
  end if;
  -- o deep da f (entregue na mesma claim): uma devolucao sem custo de outra natureza conta e recua, como antes
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs
   where round_id = v_r10 and company_slug = pg_temp._t45_s('f') and etapa = 'deep';
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "crawl4ai_429"}', '[]', 'suite-045', false);
  if v_cl is null or v_j ->> 'status' <> 'pendente'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and liberacoes = 1 and tentativas = 0
                      and proxima_em = now() + interval '300 seconds') then
    raise exception 'FALHOU % (429): % claim=%', v_caso, v_j, v_cl;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 14 review M1: sem NENHUM "sim" ============================
  v_caso := '14 review M1 (045d): sem NENHUM "sim" (nem cancelado), a empresa com site sem leitura valida e nao_autorizada '
         || '(uma vez por empresa, so pessoa listada; pendentes segue 0: nao ha leitura em curso) e o completo dos dois '
         || 'planos e falso; a leitura valida nao conta; o "sim" cancelado zera (decisao explicita); com o "sim", e 0';
  v_r11 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'listada' where id = v_r11;
  perform pg_temp._t45_pessoa(v_r11, 'pa1', 'a');                -- leitura valida no cache: nao conta
  perform pg_temp._t45_pessoa(v_r11, 'pb', 'b');                 -- site, sem leitura
  perform pg_temp._t45_pessoa(v_r11, 'pb2', 'b');                -- a mesma empresa: conta uma vez
  perform pg_temp._t45_pessoa(v_r11, 'pc', 'c');                 -- sem site
  perform pg_temp._t45_pessoa(v_r11, 'pe2', 'e', 'sem_dado');    -- nao listada: nao conta
  v_j := public.ob_cx_site_pendencia(v_r11);
  if v_j <> jsonb_build_object('autorizada', false, 'ativa', false, 'parada', false, 'parou_por', null, 'jobs_abertos', 0,
                               'homes_a_criar', 0, 'deeps_a_criar', 0, 'pendentes', 0, 'sem_saldo', 0, 'nao_autorizada', 1)
     or (public.ob_cx_site_plan(v_r11) ->> 'completo')::boolean or (public.ob_cx_enrich_plan(v_r11) ->> 'completo')::boolean
     or not (public.ob_cx_enrich_plan(v_r11) ->> 'enriquecimento_completo')::boolean then
    raise exception 'FALHOU % (sem o sim): % / completo do site % / da etapa 5 %', v_caso, v_j,
      public.ob_cx_site_plan(v_r11) ->> 'completo', public.ob_cx_enrich_plan(v_r11) ->> 'completo';
  end if;
  perform pg_temp._t45_ev(v_r11, 'enriquecimento_cancelado');
  if (public.ob_cx_site_pendencia(v_r11) ->> 'nao_autorizada')::int <> 0 or not (public.ob_cx_site_plan(v_r11) ->> 'completo')::boolean
     or (public.ob_cx_site_pendencia(v_r1) ->> 'nao_autorizada')::int <> 0 then
    raise exception 'FALHOU % (cancelado / com o sim): % / %', v_caso, public.ob_cx_site_pendencia(v_r11), public.ob_cx_site_pendencia(v_r1);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 review M2: a margem e o teto que acaba no meio ============================
  v_caso := '15 review M2 (045d/047b): o cabe_no_teto do plano do site soma a MARGEM DA RESERVA (ate 2 jobs presos com a '
         || 'reserva inteira) e o da etapa 5 a poe no total; o teto que acaba NO MEIO da leitura (a claim entrega um e avisa) '
         || 'e sem_saldo com a parada site_teto_insuficiente; a triagem recusa dizendo o teto e as duas saidas; cancelar libera';
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, website)
  select pg_temp._t45_s(l), 'https://www.linkedin.com/company/' || pg_temp._t45_s(l), 'Empresa ' || upper(l),
         'https://' || pg_temp._t45_s(l) || '.example.com/'
    from unnest(array['k','l','m','n']) l;
  v_r12 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 0.05, 'suite-045', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'enriquecendo' where id = v_r12;
  perform pg_temp._t45_ev(v_r12, 'enriquecimento_autorizado');
  perform pg_temp._t45_pessoa(v_r12, 'pk', 'k');
  perform pg_temp._t45_pessoa(v_r12, 'pl', 'l');
  -- (a) a margem: 2 empresas a ler; com o teto entre a estimativa e a estimativa + margem, NAO cabe
  v_j := public.ob_cx_site_plan(v_r12);
  v_c := (v_j ->> 'custo_pior_caso_usd')::numeric;
  v_m := (v_j -> 'orcamento' ->> 'margem_reserva_usd')::numeric;
  v_n := (v_j ->> 'aprofundar_estimado')::int;
  if (v_j ->> 'a_ler')::int <> 2 or v_c <> 2 * 0.020 + v_n * 0.075
     or v_m <> least(2, v_n) * (0.145 - 0.075) + least(greatest(2 - v_n, 0), 2) * (0.032 - 0.020) or v_m <= 0.02
     or (v_j ->> 'mais_espera_do_cron_ate_min')::int <> 60 then
    raise exception 'FALHOU % (margem): % / %', v_caso, v_j - array['empresas','fila','pendencia','ritmo'], v_j -> 'orcamento';
  end if;
  v_num := ceil((v_c + v_m / 2) * 100) / 100;
  v_r13 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', v_num, 'suite-045', null, false) ->> 'round_id')::uuid;
  perform pg_temp._t45_pessoa(v_r13, 'pk', 'k');
  perform pg_temp._t45_pessoa(v_r13, 'pl', 'l');
  v_j := public.ob_cx_site_plan(v_r13);
  v_j2 := public.ob_cx_enrich_plan(v_r13);
  if (v_j ->> 'custo_pior_caso_usd')::numeric <> v_c or (v_j -> 'orcamento' ->> 'margem_reserva_usd')::numeric <> v_m
     or v_c > (v_j -> 'orcamento' ->> 'saldo_usd')::numeric or (v_j -> 'orcamento' ->> 'cabe_no_teto')::boolean
     or (v_j2 -> 'custo_projetado' ->> 'site_margem_reserva_usd')::numeric <> v_m
     or (v_j2 -> 'custo_projetado' ->> 'total_pior_caso_usd')::numeric <> v_c + v_m
     or (v_j2 -> 'orcamento' ->> 'cabe_no_teto')::boolean then
    raise exception 'FALHOU % (teto % entre a estimativa % e a estimativa + margem %): % / %', v_caso, v_num, v_c, v_c + v_m,
      v_j -> 'orcamento', v_j2 -> 'custo_projetado';
  end if;
  -- (b) o teto que acaba no meio (R12, teto 0,05): a claim cria as 2 homes, entrega uma (0,032) e a outra nao cabe
  v_j := pg_temp._t45_claim(array[v_r12], false);
  if (v_j ->> 'homes_criadas')::int <> 2 or (v_j ->> 'entregues')::int <> 1 or not (v_j -> 'rodadas_sem_saldo') ? v_r12::text
     or (select count(*) from public.ob_cx_events where round_id = v_r12 and event_type = 'site_teto_insuficiente') <> 1 then
    raise exception 'FALHOU % (claim): %', v_caso, v_j - 'itens';
  end if;
  v_j := public.ob_cx_site_pendencia(v_r12);
  if (v_j ->> 'sem_saldo')::int <> 1 or not (v_j ->> 'parada')::boolean or v_j ->> 'parou_por' <> 'site_teto_insuficiente'
     or (v_j ->> 'pendentes')::int <> 2 or not (v_j ->> 'ativa')::boolean then
    raise exception 'FALHOU % (parada no meio): %', v_caso, v_j;
  end if;
  -- a entregue volta com custo (0,0305): o andamento tira o aviso; a claim seguinte ve que o resto (0,0195) nao cabe e avisa
  select id, claim_id into v_job, v_cl from public.ob_cx_site_jobs where round_id = v_r12 and status = 'em_voo';
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "falhou", "motivo": "origin_error_500"}',
           '[{"fonte": "crawl4ai_scrape", "creditos": 0.5, "ok": false, "motivo": "origin_error_500"}, '
           '{"fonte": "openrouter_site_home", "cost_usd": 0.03, "modelo": "m", "ok": false, "motivo": "x"}]', 'suite-045', false);
  if (public.ob_cx_site_pendencia(v_r12) ->> 'parada')::boolean then
    raise exception 'FALHOU % (o andamento tira o aviso ate a proxima claim): %', v_caso, public.ob_cx_site_pendencia(v_r12);
  end if;
  v_j := pg_temp._t45_claim(array[v_r12], false);
  v_j2 := public.ob_cx_site_pendencia(v_r12);
  if (v_j ->> 'entregues')::int <> 0 or (v_j2 ->> 'sem_saldo')::int <> 1 or v_j2 ->> 'parou_por' <> 'site_teto_insuficiente'
     or (v_j2 ->> 'pendentes')::int <> 1 or public.ob_cx_site_has_work(array[v_r12])
     or (select spent_usd from public.ob_cx_rounds where id = v_r12) <> 0.0305
     or (select count(*) from public.ob_cx_events where round_id = v_r12 and event_type = 'site_teto_insuficiente') <> 2 then
    raise exception 'FALHOU % (sem saldo de vez): % / %', v_caso, v_j - 'itens', v_j2;
  end if;
  v_got := pg_temp._t45_try(format('select public.ob_cx_screen(%L, %L, true)', v_r12, 'suite'));
  if v_got <> '22023|enriquecimento_incompleto: 0 run(s) aberto(s), 0 pessoa(s) sem perfil, 0 empresa(s) a buscar, 1 leitura(s) '
              || 'de site pendente(s) (a leitura do site parou: o teto da rodada acabou com 1 leitura(s) sem saldo - cancelar o '
              || 'resto da leitura do site (ob_cx_site_cancel) para triar sem elas, ou criar uma rodada nova com teto maior) - '
              || 'termine o enriquecimento antes da triagem' then
    raise exception 'FALHOU % (a recusa da triagem): %', v_caso, v_got;
  end if;
  perform public.ob_cx_site_cancel(v_r12, 'suite-045', false);
  v_got := pg_temp._t45_try(format('select public.ob_cx_screen(%L, %L, true)', v_r12, 'suite'));
  if v_got <> 'OK' or (public.ob_cx_site_pendencia(v_r12) ->> 'sem_saldo')::int <> 0 then
    raise exception 'FALHOU % (cancelado o resto do site): % / %', v_caso, v_got, public.ob_cx_site_pendencia(v_r12);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 16 review M3: o apply v8 ============================
  v_caso := '16 review M3 (apply v8, 045d): sem_tempo_no_inicio SEM custo conta devolucao e RECUA, e na 5a fecha '
         || 'falhou/nao_cabe_no_poll; o 1o sem_tempo TARDIO nao conta nem recua, o 2o seguido do mesmo job conta e recua, e o '
         || '5o fecha nao_cabe_no_poll';
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, claim_id, lease_ate, reservado_usd)
  values (v_r10, pg_temp._t45_s('m'), 'home', 'em_voo', gen_random_uuid(), now() + interval '5 minutes', 0.032)
  returning id, claim_id into v_job, v_cl;
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo_no_inicio"}', '[]', 'suite-045', false);
  if v_j ->> 'status' <> 'pendente' or v_j ->> 'evento' <> 'site_retentar'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and liberacoes = 1 and tentativas = 0
                      and motivo = 'sem_tempo_no_inicio' and proxima_em = now() + interval '300 seconds') then
    raise exception 'FALHOU % (no inicio): %', v_caso, v_j;
  end if;
  update public.ob_cx_site_jobs set status = 'em_voo', claim_id = gen_random_uuid(), lease_ate = now() + interval '5 minutes',
                                    reservado_usd = 0.032, proxima_em = null, liberacoes = 4
   where id = v_job returning claim_id into v_cl;
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo_no_inicio"}', '[]', 'suite-045', false);
  if v_j ->> 'status' <> 'falhou' or v_j ->> 'evento' <> 'site_falhou'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'falhou' and liberacoes = 5
                      and motivo = 'nao_cabe_no_poll') then
    raise exception 'FALHOU % (a 5a no inicio): %', v_caso, v_j;
  end if;
  -- o tardio: o 1o seguido nao conta; o 2o seguido conta e recua; o 5o fecha
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, status, claim_id, lease_ate, reservado_usd)
  values (v_r10, pg_temp._t45_s('n'), 'home', 'em_voo', gen_random_uuid(), now() + interval '5 minutes', 0.032)
  returning id, claim_id into v_job, v_cl;
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo"}', '[]', 'suite-045', false);
  if not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'pendente' and liberacoes = 0
                   and proxima_em is null and motivo = 'sem_tempo') then
    raise exception 'FALHOU % (1o tardio): %', v_caso, v_j;
  end if;
  update public.ob_cx_site_jobs set status = 'em_voo', claim_id = gen_random_uuid(), lease_ate = now() + interval '5 minutes',
                                    reservado_usd = 0.032
   where id = v_job returning claim_id into v_cl;
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo"}', '[]', 'suite-045', false);
  if not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'pendente' and liberacoes = 1
                   and proxima_em = now() + interval '300 seconds' and motivo = 'sem_tempo') then
    raise exception 'FALHOU % (2o tardio seguido): %', v_caso, v_j;
  end if;
  update public.ob_cx_site_jobs set status = 'em_voo', claim_id = gen_random_uuid(), lease_ate = now() + interval '5 minutes',
                                    reservado_usd = 0.032, proxima_em = null, liberacoes = 4
   where id = v_job returning claim_id into v_cl;
  v_j := public.ob_cx_site_apply(v_job, v_cl, '{"desfecho": "retentar", "motivo": "sem_tempo"}', '[]', 'suite-045', false);
  if v_j ->> 'status' <> 'falhou'
     or not exists (select 1 from public.ob_cx_site_jobs where id = v_job and status = 'falhou' and motivo = 'nao_cabe_no_poll') then
    raise exception 'FALHOU % (o 5o tardio seguido): %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 17 review m3/m4 ============================
  v_caso := '17 review m3/m4 (045d): o "sim" com os perfis no cache e EMPRESA A BUSCAR nao grava so_site na chamada de perfil '
         || '- quem autoriza e a reserva do run de empresa do mesmo start (sem so_site); a IA estimada da home e a medida '
         || '(0,018: a estimativa por empresa 0,020; a reserva 0,032 e o deep nao mudam)';
  v_r14 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-045', null, false) ->> 'round_id')::uuid;
  update public.ob_cx_rounds set phase = 'listada' where id = v_r14;
  perform pg_temp._t45_pessoa(v_r14, 'pb', 'b');
  perform pg_temp._t45_pessoa(v_r14, 'pz2', 'zfora2');
  v_j := public.ob_cx_enrich_reserve(v_r14, 'profile', 500, false, 'suite-045', true);
  v_j2 := public.ob_cx_enrich_reserve(v_r14, 'profile', 500, false, 'suite-045', false);
  if v_j ? 'autoriza_site' or v_j2 ? 'autoriza_site' or not (v_j2 ->> 'nada_a_fazer')::boolean
     or exists (select 1 from public.ob_cx_events where round_id = v_r14 and event_type = 'enriquecimento_autorizado') then
    raise exception 'FALHOU % (perfil): % / %', v_caso, v_j, v_j2;
  end if;
  v_j := public.ob_cx_enrich_reserve(v_r14, 'company', 500, false, 'suite-045', false);
  select count(*), max(data::text) into v_n, v_got from public.ob_cx_events where round_id = v_r14 and event_type = 'enriquecimento_autorizado';
  if (v_j ->> 'nada_a_fazer')::boolean or (v_j ->> 'itens')::int <> 1 or v_n <> 1 or v_got::jsonb ? 'so_site'
     or (select phase from public.ob_cx_rounds where id = v_r14) <> 'enriquecendo' then
    raise exception 'FALHOU % (empresa): % eventos=% %', v_caso, v_j - 'chaves', v_n, v_got;
  end if;
  if (public.ob_cx_site_parametros() -> 'home' ->> 'ia_estimada_usd')::numeric <> 0.018
     or public.ob_cx_site_pior_caso_usd('home') <> 0.020 or public.ob_cx_site_reserva_usd('home') <> 0.032
     or public.ob_cx_site_pior_caso_usd('deep') <> 0.075 or public.ob_cx_site_reserva_usd('deep') <> 0.145 then
    raise exception 'FALHOU % (parametros): %', v_caso, public.ob_cx_site_parametros();
  end if;
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 045: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 045 (ligacao do site a etapa 5: homes que faltam, claim, pendencia, planos, o "sim" com tudo reaproveitado, o preso do site no saldo, a rede do RF-14, o cron, o sem_tempo; o review: nao_autorizada, a margem e o teto no meio, o apply v8, o so_site e a IA medida): %/% OK. SUITE ENCERRADA COM ROLLBACK.',
    v_ok, c_total;
end
$suite$;
