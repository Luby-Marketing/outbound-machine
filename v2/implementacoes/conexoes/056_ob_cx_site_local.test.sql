-- =============================================================================
-- 056_ob_cx_site_local.test.sql - Tarefa 9.0 (prd-site-empresa-e-ofertas).  NAO E MIGRACAO.
-- Suite das migrations do leitor local: 056 (as fontes de custo local_* e claude_code_site_* em ob_cx_site_calls, a
-- coluna equivalente_api_usd e os CHECKs), 056b (UM LEITOR POR ANALISE: o lease do worker por rodada, a claim e o release),
-- 056c (o apply v9 com as fontes novas, ob_cx_cost_daily com o equivalente a parte, ob_cx_site_local_confere) e 056d
-- (ob_cx_site_leitor_estado).
-- Prova: as fontes novas aceitas com US$ 0 e as antigas ainda validas; cada CHECK novo isolado; o apply que recusa o que
-- nao e do contrato local; DOIS LEITORES EM DUAS RODADAS ANDANDO JUNTOS; A MESMA EMPRESA NUNCA EM VOO DUAS VEZES (e o que
-- um le o outro reaproveita); o lease da rodada (ocupado, solto, vencido, so o proprio); a claim gravando so com rodada;
-- dry_run que nao grava; a vista do custo; o confere do segredo (secret_ausente x secret_lookup_failed numa COPIA do corpo
-- vivo, sem tocar no Vault); o estado da rodada; a blindagem; e os corpos = arquivos (o kick e o has_work NAO mudaram).
-- Limite: a corrida de duas claims em SESSOES diferentes nao cabe numa transacao - a serializacao e a trava consultiva da
-- claim (a mesma de antes, provada na 040/caso 36 pelo texto do corpo); aqui as duas claims sao em sequencia.
--
-- Como rodar: no envelope de md5 do README (execute_sql). Fixture SINTETICA (conta t-cx-suite-056-*, empresas zzt56*,
-- rodadas da oferta modernizacao-de-legado) e TERMINA SEMPRE EM `raise exception`: o placar sai na mensagem e tudo volta
-- atras. Nao remove linha nenhuma, nao le nem altera o Vault de verdade, nao chama a rede, nao toca lease de rodada viva.
-- =============================================================================
do $suite$
declare
  c_total constant int := 16;
  c_md5 constant text[] := array[
    'ob_cx_site_claim:deaf7459357987080b92bfd18655ce9d', 'ob_cx_site_worker_release:d4335b9d39c94fa691a0d6bc71d9fecf',
    'ob_cx_site_apply:64311daef783955e251e78bbc5b2a407', 'ob_cx_site_local_confere:b3bffc1275459dfa7d2fe090ba3fa1b9',
    'ob_cx_site_leitor_estado:251acd35cde9da34c26af5908c8fb52f',
    -- os que a 9.0 NAO mudou (o kick e o has_work leem a tabela do worker pelo nome; a ocupacao por empresa e a mesma)
    'ob_cx_site_has_work:688038f2dfa1d42a029c210873c2507f', 'ob_cx_site_kick:f6c63aa2887b2f017cd7c94faf43fa87',
    'ob_cx_site_ocupada:66ebf6f09831a7be7b450a45508f7988', 'ob_cx_site_pendencia:67f498b7fe56b1d5b4d664f4956bc084',
    'ob_cx_site_destino:53f8165e6b969a74ccab8af1bd43a401', 'ob_cx_site_purga_lista:11bd2fb9e6357815efa7fa1010ca990c'];
  -- uma decisao VALIDA (a v_dv da 040)
  v_dv     jsonb := '{"versao":2,"setor":{"valor":"seguros","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"vende":{"valor":"servico","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"publico":null,"potencial_cliente":{"valor":"sim","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"concorrente":{"valor":"nao","trecho":"seguro auto e residencial","url":"https://www.x.com.br/"},"setor_regulado":{"valor":"sim","trecho":"autorizada pela SUSEP","url":"https://www.x.com.br/"},"ti_propria":null,"sinais_legado":[{"valor":"desde 1985","trecho":"desde 1985 no mercado","url":"https://www.x.com.br/"}],"paises":[{"valor":"BR","trecho":"em todo o Brasil","url":"https://www.x.com.br/"}],"idioma_site":"pt","bom_alvo":{"valor":"sim","motivo":"setor_da_oferta","confianca":"media","trecho":"Somos uma seguradora","url":"https://www.x.com.br/"},"descartados":[],"ajustes":[]}';
  v_ok     int := 0;
  v_caso   text;
  v_got    text;
  v_txt    text;
  v_j      jsonb;
  v_j2     jsonb;
  v_n      int;
  v_h      text;
  v_src    text;
  v_tag    text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  v_acc    text;
  v_r1 uuid; v_r2 uuid; v_r3 uuid;
  v_rounds uuid[];
  v_wa uuid := gen_random_uuid(); v_wb uuid := gen_random_uuid(); v_wc uuid := gen_random_uuid(); v_wd uuid := gen_random_uuid();
  v_ja uuid; v_jx uuid; v_cla uuid; v_clx uuid;
  v_spent  numeric;
begin
  -- ============================ helpers (pg_temp: somem no rollback) ============================
  create function pg_temp._t56_try(p_sql text) returns text
  language plpgsql as $f$
  declare s text; m text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, m = message_text;
    return s || '|' || m;
  end $f$;
  create function pg_temp._t56_chk(p_sql text) returns text
  language plpgsql as $f$
  declare s text; c text;
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    get stacked diagnostics s = returned_sqlstate, c = constraint_name;
    return s || '|' || coalesce(c, '');
  end $f$;
  create function pg_temp._t56_expect(p_caso text, p_got text, p_codigo text) returns void
  language plpgsql as $f$
  begin
    if p_got not like '22023|' || p_codigo || ':%' then
      raise exception 'FALHOU %: esperava 22023 %, veio %', p_caso, p_codigo, p_got;
    end if;
  end $f$;
  create temporary table _t56_emp (letra text primary key, slug text not null) on commit drop;
  create function pg_temp._t56_s(p text) returns text language sql as $f$ select slug from pg_temp._t56_emp where letra = p $f$;
  create function pg_temp._t56_job(p_round uuid, p_letra text) returns uuid
  language sql as $f$ select id from public.ob_cx_site_jobs where round_id = p_round and company_slug = pg_temp._t56_s(p_letra) and etapa = 'home' $f$;
  create function pg_temp._t56_hash(p_rounds uuid[]) returns text
  language sql as $f$
    select md5(coalesce((select string_agg(row(j.*)::text, '|' order by j.id) from public.ob_cx_site_jobs j where j.round_id = any (p_rounds)), '')
            || '#' || coalesce((select string_agg(row(w.*)::text, '|' order by w.round_id) from public.ob_cx_site_worker w where w.round_id = any (p_rounds)), '')
            || '#' || (select count(*) from public.ob_cx_site_calls c where c.round_id = any (p_rounds))::text)
  $f$;

  -- ============================ fixture ============================
  v_acc := 't-cx-suite-056-' || v_tag;
  insert into public.li_senders (unipile_account_id, display_name, market, active) values (v_acc, '[TESTE] cx 056', 'br', true);
  v_r1 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-056', null, false) ->> 'round_id')::uuid;
  v_r2 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-056', null, false) ->> 'round_id')::uuid;
  v_r3 := (public.ob_cx_round_create(v_acc, 'modernizacao-de-legado', 'pt-BR', 15, 'suite-056', null, false) ->> 'round_id')::uuid;
  v_rounds := array[v_r1, v_r2, v_r3];
  update public.ob_cx_rounds set phase = 'enriquecendo' where id in (v_r1, v_r2);
  insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
  select r, 'enriquecendo', 'enriquecimento_autorizado', 'suite-056', '{}'::jsonb from unnest(array[v_r1, v_r2]) r;
  insert into pg_temp._t56_emp (letra, slug) select l, 'zzt56' || v_tag || '-' || l from unnest(array['a','b','x']) l;
  insert into public.ob_cx_companies (company_slug, linkedin_url, name, industry, employee_count, hq_location, website)
  select slug, 'https://www.linkedin.com/company/' || slug, 'Empresa ' || upper(letra), 'Insurance', 500, 'Brazil',
         'https://' || slug || '.example.com/' from pg_temp._t56_emp;
  -- R1: a (mais antiga), x; R2: b (mais antiga), x - a mesma empresa x nas duas analises
  insert into public.ob_cx_site_jobs (round_id, company_slug, etapa, created_at) values
    (v_r1, pg_temp._t56_s('a'), 'home', now() - interval '50 seconds'), (v_r1, pg_temp._t56_s('x'), 'home', now() - interval '40 seconds'),
    (v_r2, pg_temp._t56_s('b'), 'home', now() - interval '50 seconds'), (v_r2, pg_temp._t56_s('x'), 'home', now() - interval '40 seconds');

  -- ============================ 01 corpos ============================
  v_caso := '01 corpos = arquivos (056b claim/release, 056c apply/confere, 056d estado) e o kick, o has_work, a ocupacao, a pendencia, o destino e a purga IGUAIS aos de antes';
  select string_agg(p.proname || ':' || md5(p.prosrc), ', ' order by p.proname) into v_txt
    from unnest(c_md5) m, pg_proc p
   where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1) and md5(p.prosrc) <> split_part(m, ':', 2);
  select count(*) into v_n from unnest(c_md5) m, pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = split_part(m, ':', 1);
  if v_txt is not null or v_n <> cardinality(c_md5) then raise exception 'FALHOU %: % (%)', v_caso, v_txt, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 02 catalogo ============================
  v_caso := '02 catalogo: ob_cx_site_worker POR RODADA (PK round_id, FK on delete cascade, lease_check, RLS + team_read, so SELECT para authenticated/service_role, moddatetime); a de uma linha aposentada e FECHADA; as RPCs novas SECURITY DEFINER, search_path fixo, so o service_role';
  if (select string_agg(a.attname, ',') from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey)
       where i.indrelid = 'public.ob_cx_site_worker'::regclass and i.indisprimary) <> 'round_id'
     or (select confdeltype from pg_constraint where conname = 'ob_cx_site_worker_round_id_fkey') <> 'c'
     or not exists (select 1 from pg_constraint where conname = 'ob_cx_site_worker_lease_check' and conrelid = 'public.ob_cx_site_worker'::regclass)
     or not (select relrowsecurity from pg_class where oid = 'public.ob_cx_site_worker'::regclass)
     or not exists (select 1 from pg_policy where polrelid = 'public.ob_cx_site_worker'::regclass and polname = 'team_read' and polcmd = 'r')
     or not exists (select 1 from pg_trigger where tgrelid = 'public.ob_cx_site_worker'::regclass and tgname = 'ob_cx_site_worker_moddatetime')
     or exists (select 1 from pg_class c, aclexplode(c.relacl) a where c.oid = 'public.ob_cx_site_worker'::regclass
                 and (a.grantee = 0 or a.grantee = 'anon'::regrole
                      or (a.grantee in ('authenticated'::regrole, 'service_role'::regrole) and a.privilege_type <> 'SELECT')))
     or not has_table_privilege('service_role', 'public.ob_cx_site_worker', 'SELECT') then
    raise exception 'FALHOU % (worker)', v_caso;
  end if;
  if to_regclass('public.ob_cx_site_worker_v1_obsoleta') is null
     or not (select relrowsecurity from pg_class where oid = 'public.ob_cx_site_worker_v1_obsoleta'::regclass)
     or has_table_privilege('authenticated', 'public.ob_cx_site_worker_v1_obsoleta', 'SELECT')
     or has_table_privilege('service_role', 'public.ob_cx_site_worker_v1_obsoleta', 'SELECT')
     or has_table_privilege('anon', 'public.ob_cx_site_worker_v1_obsoleta', 'SELECT') then
    raise exception 'FALHOU % (a de uma linha)', v_caso;
  end if;
  select count(*) into v_n from pg_proc p
   where p.oid in ('public.ob_cx_site_local_confere(text)'::regprocedure, 'public.ob_cx_site_leitor_estado(uuid)'::regprocedure)
     and p.prosecdef and 'search_path=public, pg_temp' = any (p.proconfig)
     and has_function_privilege('service_role', p.oid, 'EXECUTE')
     and not has_function_privilege('anon', p.oid, 'EXECUTE') and not has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if v_n <> 2 then raise exception 'FALHOU % (RPCs novas: %)', v_caso, v_n; end if;
  v_ok := v_ok + 1;

  -- ============================ 03 os CHECKs de ob_cx_site_calls ============================
  v_caso := '03 CHECKs isolados das fontes novas (056): local_* sem creditos nem modelo, claude_code_* com modelo e US$ 0, o equivalente so na IA local, tokens so na IA, fonte fora da lista; as quatro familias validas inseridas';
  v_txt := 'insert into public.ob_cx_site_calls (round_id, company_slug, fonte, creditos, cost_usd, cost_usd_exato, modelo_usado, '
        || 'tokens_entrada, equivalente_api_usd, ok, actor) values (%L, %L, %L, %s, %s, %s, %L, %s, %s, true, ''suite-056'')';
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'local_scrape', '0.5', '0', '0', null, 'null', 'null'));
  if v_got <> '23514|ob_cx_site_calls_fonte_campos_check' then raise exception 'FALHOU % (local com creditos): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'local_batch', 'null', '0', '0', 'm', 'null', 'null'));
  if v_got <> '23514|ob_cx_site_calls_fonte_campos_check' then raise exception 'FALHOU % (local com modelo): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'claude_code_site_home', 'null', '0', '0', null, 'null', 'null'));
  if v_got <> '23514|ob_cx_site_calls_fonte_campos_check' then raise exception 'FALHOU % (IA local sem modelo): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'claude_code_site_home', 'null', '0.01', '0.01', 'claude-sonnet-5-5', 'null', 'null'));
  if v_got <> '23514|ob_cx_site_calls_local_check' then raise exception 'FALHOU % (IA local com dinheiro): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'local_robots', 'null', '0.001', '0.001', null, 'null', 'null'));
  if v_got <> '23514|ob_cx_site_calls_local_check' then raise exception 'FALHOU % (leitura local com dinheiro): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'crawl4ai_scrape', '0.5', '0.0005', '0.0005', null, 'null', '0.1'));
  if v_got <> '23514|ob_cx_site_calls_equivalente_check' then raise exception 'FALHOU % (equivalente na nuvem): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'claude_code_site_deep', 'null', '0', '0', 'claude-sonnet-5-5', 'null', '-1'));
  if v_got <> '23514|ob_cx_site_calls_equivalente_check' then raise exception 'FALHOU % (equivalente negativo): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'local_scrape', 'null', '0', '0', null, '10', 'null'));
  if v_got <> '23514|ob_cx_site_calls_tokens_check' then raise exception 'FALHOU % (tokens na leitura local): %', v_caso, v_got; end if;
  v_got := pg_temp._t56_chk(format(v_txt, v_r3, pg_temp._t56_s('a'), 'local_outra', 'null', '0', '0', null, 'null', 'null'));
  if v_got <> '23514|ob_cx_site_calls_fonte_check' then raise exception 'FALHOU % (fonte fora): %', v_caso, v_got; end if;
  foreach v_got in array array[
      format(v_txt, v_r3, pg_temp._t56_s('a'), 'local_scrape', 'null', '0', '0', null, 'null', 'null'),
      format(v_txt, v_r3, pg_temp._t56_s('a'), 'claude_code_site_home', 'null', '0', '0', 'claude-sonnet-5-5', '3100', '0.0512'),
      format(v_txt, v_r3, pg_temp._t56_s('a'), 'crawl4ai_scrape', '0.5', '0.0005', '0.0005', null, 'null', 'null'),
      format(v_txt, v_r3, pg_temp._t56_s('a'), 'openrouter_site_home', 'null', '0.0177', '0.0177', 'google/gemini-3.8-flash', '3000', 'null')] loop
    v_txt := pg_temp._t56_chk(v_got);
    if v_txt <> 'OK' then raise exception 'FALHOU % (valida recusada: %)', v_caso, v_txt; end if;
    v_txt := 'insert into public.ob_cx_site_calls (round_id, company_slug, fonte, creditos, cost_usd, cost_usd_exato, modelo_usado, '
          || 'tokens_entrada, equivalente_api_usd, ok, actor) values (%L, %L, %L, %s, %s, %s, %L, %s, %s, true, ''suite-056'')';
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 04 a claim gravando exige a rodada ============================
  v_caso := '04 a claim GRAVANDO exige a(s) rodada(s) (rodada_obrigatoria: null, vazio, elemento nulo) - o lease e da analise; simulando, null vale (worker_livre)';
  perform pg_temp._t56_expect(v_caso, pg_temp._t56_try(format('select public.ob_cx_site_claim(%L::uuid, 1, 420, null, ''suite-056'', false)', v_wa)), 'rodada_obrigatoria');
  perform pg_temp._t56_expect(v_caso, pg_temp._t56_try(format('select public.ob_cx_site_claim(%L::uuid, 1, 420, ''{}''::uuid[], ''suite-056'', false)', v_wa)), 'rodada_obrigatoria');
  perform pg_temp._t56_expect(v_caso, pg_temp._t56_try(format('select public.ob_cx_site_claim(%L::uuid, 1, 420, array[%L::uuid, null], ''suite-056'', false)', v_wa, v_r1)), 'rodada_obrigatoria');
  v_j := public.ob_cx_site_claim(v_wa, 1, 420, null);
  if (v_j ->> 'dry_run')::boolean is not true or not (v_j ? 'worker_livre') then raise exception 'FALHOU % (dry null): %', v_caso, v_j; end if;
  if exists (select 1 from public.ob_cx_site_worker where worker_id = v_wa) then raise exception 'FALHOU % (gravou lease)', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 05 dry_run nao grava ============================
  v_caso := '05 dry_run (o padrao): a claim de R1 mostra a e x, worker livre - e NADA grava (jobs, lease, custo)';
  v_h := pg_temp._t56_hash(v_rounds);
  v_j := public.ob_cx_site_claim(v_wa, 10, 420, array[v_r1]);
  if (v_j ->> 'entregues')::int <> 2 or not (v_j ->> 'worker_livre')::boolean
     or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t56_s('a') or v_j -> 'itens' -> 0 -> 'claim_id' <> 'null'::jsonb then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  if pg_temp._t56_hash(v_rounds) <> v_h then raise exception 'FALHOU % (gravou)', v_caso; end if;
  v_ok := v_ok + 1;

  -- ============================ 06 dois leitores em duas rodadas ============================
  v_caso := '06 DOIS LEITORES EM DUAS RODADAS ANDANDO JUNTOS: A toma o lease de R1 e recebe a; B toma o de R2 e recebe b - os dois leases validos ao mesmo tempo, cada um so na sua rodada';
  v_j := public.ob_cx_site_claim(v_wa, 1, 420, array[v_r1], 'suite-056', false);
  v_j2 := public.ob_cx_site_claim(v_wb, 1, 420, array[v_r2], 'suite-056', false);
  v_cla := (v_j -> 'itens' -> 0 ->> 'claim_id')::uuid;
  if (v_j ->> 'worker_ocupado')::boolean or (v_j2 ->> 'worker_ocupado')::boolean
     or v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t56_s('a') or v_j2 -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t56_s('b')
     or (select count(*) from public.ob_cx_site_worker where round_id = any (v_rounds) and lease_ate > now()) <> 2
     or not exists (select 1 from public.ob_cx_site_worker where round_id = v_r1 and worker_id = v_wa and lease_ate = now() + interval '420 seconds')
     or not exists (select 1 from public.ob_cx_site_worker where round_id = v_r2 and worker_id = v_wb and lease_ate = now() + interval '420 seconds')
     or exists (select 1 from public.ob_cx_site_worker where round_id = v_r3) then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 07 a mesma empresa nunca em voo duas vezes ============================
  v_caso := '07 A MESMA EMPRESA NUNCA EM VOO DUAS VEZES: A pega x em R1; B, na R2, NAO recebe x (mesma_empresa_em_voo = 1) enquanto o lease de A nela vale';
  v_j := public.ob_cx_site_claim(v_wa, 1, 420, array[v_r1], 'suite-056', false);
  v_clx := (v_j -> 'itens' -> 0 ->> 'claim_id')::uuid;
  v_j2 := public.ob_cx_site_claim(v_wb, 1, 420, array[v_r2], 'suite-056', false);
  if v_j -> 'itens' -> 0 ->> 'company_slug' <> pg_temp._t56_s('x') or (v_j2 ->> 'entregues')::int <> 0
     or (v_j2 ->> 'mesma_empresa_em_voo')::int <> 1 or (v_j2 ->> 'worker_ocupado')::boolean
     or (select count(*) from public.ob_cx_site_jobs where company_slug = pg_temp._t56_s('x') and status = 'em_voo' and lease_ate > now()) <> 1 then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 08 o lease da rodada ============================
  v_caso := '08 o lease DA RODADA: C nao recebe lote de R1 (worker_ocupado) e o dry_run o ve ocupado; soltar so vale para o proprio worker (o padrao e simular); solto, C toma R1; o lease de R2 (de B) nao muda';
  v_j := public.ob_cx_site_claim(v_wc, 1, 420, array[v_r1], 'suite-056', false);
  v_j2 := public.ob_cx_site_claim(v_wc, 1, 420, array[v_r1]);
  if not (v_j ->> 'worker_ocupado')::boolean or (v_j2 ->> 'worker_livre')::boolean then raise exception 'FALHOU % (ocupado): % / %', v_caso, v_j, v_j2; end if;
  v_j := public.ob_cx_site_worker_release(v_wa);
  if not (v_j ->> 'liberado')::boolean or (select worker_id from public.ob_cx_site_worker where round_id = v_r1) <> v_wa then
    raise exception 'FALHOU % (release simulado): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_worker_release(v_wc, 'suite-056', false);
  v_j2 := public.ob_cx_site_worker_release(v_wa, 'suite-056', false);
  if (v_j ->> 'liberado')::boolean or not (v_j2 ->> 'liberado')::boolean
     or exists (select 1 from public.ob_cx_site_worker where round_id = v_r1 and worker_id is not null) then
    raise exception 'FALHOU % (release): % / %', v_caso, v_j, v_j2;
  end if;
  v_j := public.ob_cx_site_claim(v_wc, 1, 420, array[v_r1], 'suite-056', false);
  if (v_j ->> 'worker_ocupado')::boolean or (v_j ->> 'entregues')::int <> 0
     or (select worker_id from public.ob_cx_site_worker where round_id = v_r1) <> v_wc
     or (select worker_id from public.ob_cx_site_worker where round_id = v_r2) <> v_wb then
    raise exception 'FALHOU % (C toma R1): %', v_caso, v_j;
  end if;
  perform public.ob_cx_site_worker_release(v_wc, 'suite-056', false);
  v_ok := v_ok + 1;

  -- ============================ 09 lease vencido ============================
  v_caso := '09 o lease VENCIDO de uma rodada (o leitor morreu, o computador desligou) e tomado por outro worker; release solta so o do proprio';
  update public.ob_cx_site_worker set lease_ate = now() - interval '1 second' where round_id = v_r2;
  v_j := public.ob_cx_site_claim(v_wd, 1, 420, array[v_r2], 'suite-056', false);
  if (v_j ->> 'worker_ocupado')::boolean or (select worker_id from public.ob_cx_site_worker where round_id = v_r2) <> v_wd then
    raise exception 'FALHOU % (toma o vencido): %', v_caso, v_j;
  end if;
  v_j := public.ob_cx_site_worker_release(v_wb, 'suite-056', false);
  if (v_j ->> 'liberado')::boolean or (select worker_id from public.ob_cx_site_worker where round_id = v_r2) <> v_wd then
    raise exception 'FALHOU % (B soltou o de D): %', v_caso, v_j;
  end if;
  perform public.ob_cx_site_worker_release(v_wd, 'suite-056', false);
  v_ok := v_ok + 1;

  -- ============================ 10 o apply com as fontes locais ============================
  v_caso := '10 o apply v9 com as fontes do leitor local: a home de x concluida (decisao com o modelo real) - as chamadas gravadas com US$ 0, sem creditos, o equivalente so na IA, os tokens; o gasto da rodada NAO sobe';
  select spent_usd into v_spent from public.ob_cx_rounds where id = v_r1;
  v_jx := pg_temp._t56_job(v_r1, 'x');
  v_j := public.ob_cx_site_apply(v_jx, v_clx,
    jsonb_build_object('desfecho', 'concluido', 'situacao', 'lido', 'url_lida', 'https://' || pg_temp._t56_s('x') || '.example.com/',
                       'decisao', v_dv, 'modelo', 'claude-sonnet-5-5', 'aprofundar', false, 'redirecionado', false),
    '[{"fonte":"local_robots","paginas":0,"ok":true,"motivo":"regras_3","duracao_ms":800},
      {"fonte":"local_scrape","paginas":1,"ok":true,"status_http":200,"duracao_ms":2100},
      {"fonte":"claude_code_site_home","cost_usd":0,"modelo":"claude-sonnet-5-5","ok":true,"status_http":200,"duracao_ms":12000,"tokens_entrada":3100,"tokens_saida":900,"equivalente_api_usd":0.0512}]',
    'suite-056', false);
  if v_j ->> 'status' <> 'feito' or (v_j ->> 'custo_usd')::numeric <> 0
     or (select spent_usd from public.ob_cx_rounds where id = v_r1) <> v_spent
     or (select string_agg(fonte || ':' || coalesce(creditos::text, '-') || ':' || (cost_usd = 0 and cost_usd_exato = 0)::text || ':'
                           || coalesce(equivalente_api_usd::text, '-') || ':' || coalesce(modelo_usado, '-') || ':'
                           || coalesce(tokens_entrada::text, '-') || ':' || actor, ',' order by id)
           from public.ob_cx_site_calls where job_id = v_jx)
        <> 'local_robots:-:true:-:-:-:suite-056,local_scrape:-:true:-:-:-:suite-056,claude_code_site_home:-:true:0.0512:claude-sonnet-5-5:3100:suite-056'
     or not exists (select 1 from public.ob_cx_sites where company_slug = pg_temp._t56_s('x') and situacao = 'lido' and modelo_home = 'claude-sonnet-5-5') then
    raise exception 'FALHOU %: % / %', v_caso, v_j, (select string_agg(fonte || ':' || coalesce(creditos::text, '-') || ':' || cost_usd, ',') from public.ob_cx_site_calls where job_id = v_jx);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 11 o que um le o outro reaproveita ============================
  v_caso := '11 O QUE UM LE, O OUTRO REAPROVEITA: depois que A leu x, a claim de R2 fecha o x de R2 como reaproveitado (sem ler de novo)';
  v_j := public.ob_cx_site_claim(v_wd, 1, 420, array[v_r2], 'suite-056', false);
  if (v_j ->> 'reaproveitados')::int <> 1
     or (select status || ':' || motivo from public.ob_cx_site_jobs where id = pg_temp._t56_job(v_r2, 'x')) <> 'feito:reaproveitado' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  perform public.ob_cx_site_worker_release(v_wd, 'suite-056', false);
  v_ok := v_ok + 1;

  -- ============================ 12 o passageiro do leitor ============================
  v_caso := '12 o 429 de um site no leitor (leitor_site_429, US$ 0): o job de a volta a fila COM recuo e conta uma devolucao (nao tentativa paga: no leitor local nada e cobrado - o limite e o das 5 devolucoes; a regra da cota e da 11.0)';
  v_ja := pg_temp._t56_job(v_r1, 'a');
  v_j := public.ob_cx_site_apply(v_ja, v_cla, '{"desfecho":"retentar","motivo":"leitor_site_429"}',
    '[{"fonte":"local_scrape","paginas":0,"ok":false,"motivo":"leitor_site_429","status_http":429,"duracao_ms":40}]', 'suite-056', false);
  if (select status || ':' || tentativas || ':' || liberacoes || ':' || (proxima_em = now() + interval '300 seconds')::text
        from public.ob_cx_site_jobs where id = v_ja) <> 'pendente:0:1:true' or v_j ->> 'evento' <> 'site_retentar' then
    raise exception 'FALHOU %: %', v_caso, v_j;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 13 o apply recusa o que nao e do contrato local ============================
  v_caso := '13 o apply recusa (custo_invalido, antes de qualquer gravacao): leitura local com creditos, dinheiro, modelo, tokens ou equivalente; IA local com dinheiro; equivalente na IA da nuvem ou negativo';
  foreach v_txt in array array[
      '[{"fonte":"local_scrape","creditos":0,"ok":true}]', '[{"fonte":"local_scrape","cost_usd":0,"ok":true}]',
      '[{"fonte":"local_batch","modelo":"m","ok":true}]', '[{"fonte":"local_robots","tokens_entrada":1,"ok":true}]',
      '[{"fonte":"local_scrape","equivalente_api_usd":0.01,"ok":true}]',
      '[{"fonte":"claude_code_site_home","cost_usd":0.01,"modelo":"claude-sonnet-5-5","ok":true}]',
      '[{"fonte":"openrouter_site_home","cost_usd":0.01,"modelo":"x","equivalente_api_usd":0.01,"ok":true}]',
      '[{"fonte":"claude_code_site_deep","cost_usd":0,"modelo":"claude-sonnet-5-5","equivalente_api_usd":-1,"ok":true}]',
      '[{"fonte":"crawl4ai_scrape","creditos":0.5,"equivalente_api_usd":0.01,"ok":true}]'] loop
    perform pg_temp._t56_expect(v_caso || ' ' || v_txt,
      pg_temp._t56_try(format('select public.ob_cx_site_apply(gen_random_uuid(), gen_random_uuid(), ''{"desfecho":"falhou","motivo":"x"}'', %L::jsonb, ''suite-056'', false)', v_txt)),
      'custo_invalido');
  end loop;
  v_ok := v_ok + 1;

  -- ============================ 14 a vista do custo ============================
  v_caso := '14 ob_cx_cost_daily: as fontes locais com custo_usd 0 e o equivalente em coluna PROPRIA (a ultima), nunca somado ao dinheiro; security_invoker';
  if (select string_agg(fonte || ':' || chamadas || ':' || custo_usd || ':' || equivalente_api_usd, ',' order by fonte)
        from public.ob_cx_cost_daily where round_id = v_r1)
       <> 'claude_code_site_home:1:0.0000:0.0512,local_robots:1:0.0000:0.0000,local_scrape:2:0.0000:0.0000'
     or (select column_name from information_schema.columns where table_schema = 'public' and table_name = 'ob_cx_cost_daily'
          order by ordinal_position desc limit 1) <> 'equivalente_api_usd'
     or not coalesce((select reloptions @> array['security_invoker=true'] from pg_class where oid = 'public.ob_cx_cost_daily'::regclass), false) then
    raise exception 'FALHOU %: %', v_caso, (select string_agg(fonte || ':' || chamadas || ':' || custo_usd || ':' || equivalente_api_usd, ',') from public.ob_cx_cost_daily where round_id = v_r1);
  end if;
  v_ok := v_ok + 1;

  -- ============================ 15 o estado da rodada para o laco do leitor ============================
  v_caso := '15 ob_cx_site_leitor_estado: a pendencia (a mesma regra da triagem) + o has_work SO desta rodada + o leitor ativo (lease valido, nunca o worker_id)';
  insert into public.ob_cx_site_worker (round_id, worker_id, lease_ate) values (v_r1, v_wc, now() + interval '1 minute')
  on conflict (round_id) do update set worker_id = excluded.worker_id, lease_ate = excluded.lease_ate;
  v_j := public.ob_cx_site_leitor_estado(v_r1);
  v_j2 := public.ob_cx_site_leitor_estado(v_r3);
  if (v_j ->> 'pendentes')::int <> 1 or (v_j ->> 'has_work')::boolean or not (v_j ->> 'leitor_ativo')::boolean
     or (v_j ->> 'lease_ate')::timestamptz <> now() + interval '1 minute' or v_j::text like '%' || v_wc::text || '%'
     or (v_j - array['pendentes','has_work','leitor_ativo','lease_ate']) <> public.ob_cx_site_pendencia(v_r1) - 'pendentes'
     or (v_j2 ->> 'leitor_ativo')::boolean or (v_j2 ->> 'has_work')::boolean then
    raise exception 'FALHOU %: % / %', v_caso, v_j, v_j2;
  end if;
  v_ok := v_ok + 1;

  -- ============================ 16 o confere do segredo da edge fina ============================
  v_caso := '16 ob_cx_site_local_confere: falso para o errado, o nulo e o curto; numa COPIA do corpo vivo (o Vault de verdade nao e tocado), a linha ausente = secret_ausente e a leitura que falha = secret_lookup_failed';
  if public.ob_cx_site_local_confere(repeat('0', 64)) or public.ob_cx_site_local_confere(null) is not false
     or public.ob_cx_site_local_confere('curto') then
    raise exception 'FALHOU % (respostas)', v_caso;
  end if;
  select prosrc into v_src from pg_proc where oid = 'public.ob_cx_site_local_confere(text)'::regprocedure;
  if (length(v_src) - length(replace(v_src, 'from vault.decrypted_secrets where', ''))) / length('from vault.decrypted_secrets where') <> 1 then
    raise exception 'FALHOU % (o corpo le o Vault uma vez, desse jeito)', v_caso;
  end if;
  create temp view _t56_vazio as select null::text as name, null::text as decrypted_secret where false;
  create function pg_temp._t56_falha() returns text language plpgsql volatile as $f$ begin raise exception 'vault fora do ar (simulado)'; end $f$;
  create temp view _t56_fora as select pg_temp._t56_falha() as name, null::text as decrypted_secret;
  execute format('create function pg_temp._t56_conf_vazio(p_segredo text) returns boolean language plpgsql as %L',
                 replace(v_src, 'from vault.decrypted_secrets where', 'from pg_temp._t56_vazio where'));
  execute format('create function pg_temp._t56_conf_fora(p_segredo text) returns boolean language plpgsql as %L',
                 replace(v_src, 'from vault.decrypted_secrets where', 'from pg_temp._t56_fora where'));
  perform pg_temp._t56_expect(v_caso, pg_temp._t56_try('select pg_temp._t56_conf_vazio(repeat(''a'', 64))'), 'secret_ausente');
  perform pg_temp._t56_expect(v_caso, pg_temp._t56_try('select pg_temp._t56_conf_fora(repeat(''a'', 64))'), 'secret_lookup_failed');
  v_ok := v_ok + 1;

  if v_ok <> c_total then
    raise exception 'SUITE INCOMPLETA 056: % de % asercoes', v_ok, c_total;
  end if;
  raise exception 'PLACAR 056 (leitor local: fontes locais, um leitor por analise, apply v9, custo, estado, confere; confere vivo md5 %): %/% OK. SUITE ENCERRADA COM ROLLBACK.',
    md5(v_src), v_ok, c_total;
end
$suite$;
