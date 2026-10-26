-- 039c_ob_offers_luby_v2_rpcs.sql  -  migration ob_offers_luby_v2c_rpcs (tarefa 1.0 de prd-site-empresa-e-ofertas)
--
-- As RPCs do catalogo no FORMATO 2 (RF-01..RF-03, RF-06):
--   * ob_offers_luby_upsert v2 - assinatura nova (techspec, "Principais interfaces"); p_dry_run continua o ULTIMO
--     argumento, DEFAULT true (suite 035, casos 01/02). Valida e normaliza o formato 2, recusa contraindicacao
--     escrita como ausencia (RF-03), diz TODOS os campos que faltam de uma vez, sobe a versao so quando o conteudo
--     muda e grava a trilha em ob_offers_luby_events. Nao escreve para_quem nem sinais text[] (formato 1, historico).
--   * A v1 sai por RENAME (o apply_migration recusa remover funcao): ob_offers_luby_upsert_v1_obsoleta, fechada para
--     todos os papeis. Apagar e gesto da dona pelo SQL Editor.
--   * ob_offers_luby_disable - mesma assinatura; agora exige quem desativa e grava o evento `desativada`.
--   * ob_cx_round_create - mesma assinatura e o corpo do 005 com a mudanca minima: recusa oferta ainda no formato 1
--     (oferta_formato_antigo, com o que falta) e congela o offer_snapshot no formato 2.
--     Corpo vivo ANTES desta migration: md5(prosrc) = dcd456b314086991fa47cd920920747d (o do 005 + ob_cx_review_1_0),
--     conferido em 21/10/2026 02:20 UTC.
--
-- Erros: `raise ... using errcode = '22023'`, mensagem comecando por um CODIGO estavel seguido de ':' (CX-23).
-- Codigos novos: setor_fora_da_lista, mercado_invalido, porte_invalido, sinal_invalido,
-- contraindicacao_como_ausencia, oferta_formato_antigo. Os de antes continuam (oferta_incompleta, oferta_invalida,
-- oferta_inexistente, oferta_desativada, dry_run_nulo, autor_obrigatorio, ...).

-- -----------------------------------------------------------------------------
-- 1) A v1 sai do caminho (rename, nao remocao) e fica fechada
-- -----------------------------------------------------------------------------
alter function public.ob_offers_luby_upsert(text, text, text, text, text[], text[], text, boolean)
  rename to ob_offers_luby_upsert_v1_obsoleta;

revoke all on function public.ob_offers_luby_upsert_v1_obsoleta(text, text, text, text, text[], text[], text, boolean)
  from public, anon, authenticated, service_role;

comment on function public.ob_offers_luby_upsert_v1_obsoleta(text, text, text, text, text[], text[], text, boolean) is
  'OBSOLETA (039c, 21/10/2026): o upsert do formato 1 (para_quem, sinais text[]). Fechada para todos os papeis; '
  'o caminho e ob_offers_luby_upsert v2. Apagar pelo SQL Editor.';

-- -----------------------------------------------------------------------------
-- 2) ob_offers_luby_upsert v2
-- -----------------------------------------------------------------------------
-- Cadastrar e editar sao o mesmo gesto. A oferta sai ATIVA: editar uma oferta desativada a reativa (acao
-- 'reativada', com evento mesmo sem campo mudado). version sobe so quando o CONTEUDO muda. Rodadas ja criadas nao
-- sao tocadas: carregam offer_snapshot (RF-06). Uma oferta do formato 1 regravada aqui vira formato 2 ("convertida":
-- todos os campos novos entram em campos_mudados); para_quem e sinais text[] ficam na linha como historico.
create or replace function public.ob_offers_luby_upsert(
  p_id                 text,
  p_name               text,
  p_resolve            text,
  p_setores            text[],
  p_porte_minimo       jsonb,
  p_cargos_decidem     text[],
  p_cargos_influenciam text[],
  p_sinais             jsonb,
  p_contraindicacoes   text[],
  p_mercados           text[],
  p_by                 text,
  p_dry_run            boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id      text := lower(btrim(coalesce(p_id, '')));
  v_name    text := btrim(coalesce(p_name, ''));
  v_resolve text := btrim(coalesce(p_resolve, ''));
  v_by      text := btrim(coalesce(p_by, ''));
  v_setores text[];
  v_decidem text[];
  v_influem text[];
  v_contra  text[];
  v_merc    text[];
  v_porte   jsonb := '{}'::jsonb;
  v_sinais  jsonb := '[]'::jsonb;
  v_falta   text[] := '{}';
  v_txt     text;
  v_k       text;
  v_v       jsonb;
  v_el      jsonb;
  v_i       integer;
  v_onde    text;
  v_peso    text;
  v_num_ok  boolean;
  v_old     public.ob_offers_luby%rowtype;
  v_existe  boolean;
  v_mudou   text[] := '{}';
  v_acao    text;
  v_version integer;
begin
  -- NULL nao e "simular": a resposta diria 'criada' sem gravar nada.
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;

  -- Campos obrigatorios, todos de uma vez: a conversa pergunta o que falta, nao um campo por tentativa.
  -- porte_minimo e cargos_influenciam podem vir nulos (= {} e lista vazia). O autor e obrigatorio: o evento precisa
  -- de quem.
  if v_id = ''      then v_falta := array_append(v_falta, 'id'); end if;
  if v_name = ''    then v_falta := array_append(v_falta, 'name'); end if;
  if v_resolve = '' then v_falta := array_append(v_falta, 'resolve'); end if;
  if coalesce(cardinality(p_setores), 0) = 0 then v_falta := array_append(v_falta, 'setores'); end if;
  if coalesce(cardinality(p_cargos_decidem), 0) = 0 then v_falta := array_append(v_falta, 'cargos_decidem'); end if;
  if p_sinais is null or jsonb_typeof(p_sinais) = 'null'
     or (jsonb_typeof(p_sinais) = 'array' and jsonb_array_length(p_sinais) = 0) then
    v_falta := array_append(v_falta, 'sinais');
  end if;
  if coalesce(cardinality(p_contraindicacoes), 0) = 0 then v_falta := array_append(v_falta, 'contraindicacoes'); end if;
  if coalesce(cardinality(p_mercados), 0) = 0 then v_falta := array_append(v_falta, 'mercados'); end if;
  if v_by = '' then v_falta := array_append(v_falta, 'autor'); end if;
  if cardinality(v_falta) > 0 then
    raise exception 'oferta_incompleta: faltam %', array_to_string(v_falta, ', ') using errcode = '22023';
  end if;

  if v_id !~ '^[a-z0-9]+(-[a-z0-9]+)*$' or char_length(v_id) > 60 then
    raise exception 'oferta_invalida: o id "%" tem de ser minusculo, sem acento, com hifen entre palavras (ate 60)', v_id
      using errcode = '22023';
  end if;
  if char_length(v_name) > 120 then
    raise exception 'oferta_invalida: o nome passa de 120 caracteres' using errcode = '22023';
  end if;

  -- Item em branco nao e "conserto silencioso": e recusado.
  select string_agg(f.c, ', ' order by f.o) into v_txt
    from (values (1, 'setores', p_setores), (2, 'cargos_decidem', p_cargos_decidem),
                 (3, 'cargos_influenciam', p_cargos_influenciam), (4, 'contraindicacoes', p_contraindicacoes),
                 (5, 'mercados', p_mercados)) as f(o, c, a)
   where exists (select 1 from unnest(f.a) x where btrim(coalesce(x, '')) = '');
  if v_txt is not null then
    raise exception 'oferta_invalida: ha item em branco em %', v_txt using errcode = '22023';
  end if;

  -- Normalizacao: espaco das pontas; setores em minusculas; mercados em maiusculas. A ordem dada e mantida.
  v_setores := array(select lower(btrim(x)) from unnest(p_setores) with ordinality u(x, o) order by o);
  v_decidem := array(select btrim(x) from unnest(p_cargos_decidem) with ordinality u(x, o) order by o);
  v_influem := array(select btrim(x) from unnest(p_cargos_influenciam) with ordinality u(x, o) order by o);
  v_contra  := array(select btrim(x) from unnest(p_contraindicacoes) with ordinality u(x, o) order by o);
  v_merc    := array(select upper(btrim(x)) from unnest(p_mercados) with ordinality u(x, o) order by o);

  -- Repetido (sem diferenca de caixa) em qualquer lista.
  select string_agg(distinct format('%s ("%s")', z.c, z.x), '; ') into v_txt
    from (select a.c, x, count(*) over (partition by a.c, lower(x)) as n
            from (values ('setores', v_setores), ('cargos_decidem', v_decidem), ('cargos_influenciam', v_influem),
                         ('contraindicacoes', v_contra), ('mercados', v_merc)) as a(c, arr),
                 unnest(a.arr) x) z
   where z.n > 1;
  if v_txt is not null then
    raise exception 'oferta_invalida: ha item repetido em %', v_txt using errcode = '22023';
  end if;

  -- Setores: so da lista fechada (ob_cx_setores), e a recusa diz quais e qual e a lista.
  select string_agg(x, ', ' order by o) into v_txt
    from unnest(v_setores) with ordinality u(x, o)
   where not (x = any (public.ob_cx_setores()));
  if v_txt is not null then
    raise exception 'setor_fora_da_lista: % nao esta(o) na lista de setores. A lista: %',
      v_txt, array_to_string(public.ob_cx_setores(), ', ') using errcode = '22023';
  end if;

  -- Mercados: codigo de pais de 2 letras.
  select string_agg(format('"%s"', x), ', ' order by o) into v_txt
    from unnest(v_merc) with ordinality u(x, o)
   where x !~ '^[A-Z]{2}$';
  if v_txt is not null then
    raise exception 'mercado_invalido: % nao e codigo de pais de 2 letras (ex.: BR, US)', v_txt using errcode = '22023';
  end if;

  -- Porte minimo POR MERCADO: nulo = {} (sem minimo). Chave so de mercado da oferta; valor inteiro 0..10.000.000.
  if p_porte_minimo is not null and jsonb_typeof(p_porte_minimo) <> 'null' then
    if jsonb_typeof(p_porte_minimo) <> 'object' then
      raise exception 'porte_invalido: o porte minimo e um objeto {mercado: funcionarios}, ex. {"BR": 200, "US": 10}'
        using errcode = '22023';
    end if;
    for v_k, v_v in select e.key, e.value from jsonb_each(p_porte_minimo) e order by e.key loop
      v_txt := upper(btrim(v_k));
      if v_porte ? v_txt then
        raise exception 'porte_invalido: o mercado "%" aparece duas vezes no porte minimo', v_txt using errcode = '22023';
      end if;
      if not (v_txt = any (v_merc)) then
        raise exception 'porte_invalido: o porte minimo tem o mercado "%", que nao esta nos mercados da oferta (%)',
          v_txt, array_to_string(v_merc, ', ') using errcode = '22023';
      end if;
      -- Em dois passos: o cast de um valor texto para numeric estoura, e o Postgres nao garante a ordem de um OR.
      v_num_ok := jsonb_typeof(v_v) = 'number';
      if v_num_ok then
        v_num_ok := (v_v)::numeric = trunc((v_v)::numeric) and (v_v)::numeric between 0 and 10000000;
      end if;
      if not v_num_ok then
        raise exception 'porte_invalido: o porte minimo de "%" tem de ser um numero inteiro de funcionarios, de 0 a 10000000 (veio %)',
          v_txt, v_v using errcode = '22023';
      end if;
      v_porte := v_porte || jsonb_build_object(v_txt, (v_v)::numeric::bigint);
    end loop;
  end if;

  -- Sinais: [{texto, onde: perfil|empresa|site, peso: forte|medio}], sem outra chave. onde/peso aceitam caixa e
  -- acento ("Médio") e saem normalizados.
  if jsonb_typeof(p_sinais) <> 'array' then
    raise exception 'sinal_invalido: sinais e uma lista [{texto, onde, peso}]' using errcode = '22023';
  end if;
  for v_el, v_i in select s.e, s.o::integer from jsonb_array_elements(p_sinais) with ordinality s(e, o) order by s.o loop
    if jsonb_typeof(v_el) <> 'object' then
      raise exception 'sinal_invalido: o sinal % nao e um objeto {texto, onde, peso}', v_i using errcode = '22023';
    end if;
    select string_agg(k, ', ' order by k) into v_txt
      from jsonb_object_keys(v_el) k where k not in ('texto', 'onde', 'peso');
    if v_txt is not null then
      raise exception 'sinal_invalido: o sinal % tem chave a mais (%); so texto, onde e peso', v_i, v_txt
        using errcode = '22023';
    end if;
    if jsonb_typeof(v_el -> 'texto') is distinct from 'string' or btrim(v_el ->> 'texto') = '' then
      raise exception 'sinal_invalido: o sinal % esta sem texto', v_i using errcode = '22023';
    end if;
    v_onde := case when jsonb_typeof(v_el -> 'onde') = 'string'
                   then translate(lower(btrim(v_el ->> 'onde')), 'áéíóúâêôãõç', 'aeiouaeoaoc') end;
    v_peso := case when jsonb_typeof(v_el -> 'peso') = 'string'
                   then translate(lower(btrim(v_el ->> 'peso')), 'áéíóúâêôãõç', 'aeiouaeoaoc') end;
    if v_onde is null or v_onde not in ('perfil', 'empresa', 'site') then
      raise exception 'sinal_invalido: o sinal % tem onde %; vale perfil, empresa ou site', v_i,
        coalesce((v_el -> 'onde')::text, '(nada)') using errcode = '22023';
    end if;
    if v_peso is null or v_peso not in ('forte', 'medio') then
      raise exception 'sinal_invalido: o sinal % tem peso %; vale forte ou medio', v_i,
        coalesce((v_el -> 'peso')::text, '(nada)') using errcode = '22023';
    end if;
    v_sinais := v_sinais || jsonb_build_array(jsonb_build_object(
                  'texto', btrim(v_el ->> 'texto'), 'onde', v_onde, 'peso', v_peso));
  end loop;
  select string_agg(distinct format('"%s"', z.t), '; ') into v_txt
    from (select e ->> 'texto' as t, count(*) over (partition by lower(e ->> 'texto')) as n
            from jsonb_array_elements(v_sinais) e) z
   where z.n > 1;
  if v_txt is not null then
    raise exception 'oferta_invalida: ha sinal repetido: %', v_txt using errcode = '22023';
  end if;

  -- RF-03: contraindicacao e algo que se VE. A mesma regra do CHECK ob_offers_luby_contra_ausencia_check.
  v_txt := public.ob_offers_luby_ausencia(v_contra);
  if v_txt is not null then
    raise exception 'contraindicacao_como_ausencia: "%" descreve o que FALTA; escreva o que se VE (ex.: "a empresa vende desenvolvimento de software sob demanda")',
      v_txt using errcode = '22023';
  end if;

  select * into v_old from public.ob_offers_luby where id = v_id for update;
  v_existe := found;

  if not v_existe then
    v_acao := 'criada';
    v_version := 1;
    v_mudou := array['name','resolve','setores','porte_minimo','cargos_decidem','cargos_influenciam','sinais',
                     'contraindicacoes','mercados'];
  else
    -- O nome publico de sinais_v2 e "sinais" (e assim que sai no snapshot).
    if v_old.name               is distinct from v_name    then v_mudou := array_append(v_mudou, 'name'); end if;
    if v_old.resolve            is distinct from v_resolve then v_mudou := array_append(v_mudou, 'resolve'); end if;
    if v_old.setores            is distinct from v_setores then v_mudou := array_append(v_mudou, 'setores'); end if;
    if v_old.porte_minimo       is distinct from v_porte   then v_mudou := array_append(v_mudou, 'porte_minimo'); end if;
    if v_old.cargos_decidem     is distinct from v_decidem then v_mudou := array_append(v_mudou, 'cargos_decidem'); end if;
    if v_old.cargos_influenciam is distinct from v_influem then v_mudou := array_append(v_mudou, 'cargos_influenciam'); end if;
    if v_old.sinais_v2          is distinct from v_sinais  then v_mudou := array_append(v_mudou, 'sinais'); end if;
    if v_old.contraindicacoes   is distinct from v_contra  then v_mudou := array_append(v_mudou, 'contraindicacoes'); end if;
    if v_old.mercados           is distinct from v_merc    then v_mudou := array_append(v_mudou, 'mercados'); end if;
    v_version := v_old.version + case when cardinality(v_mudou) > 0 then 1 else 0 end;
    v_acao := case when not v_old.active then 'reativada'
                   when cardinality(v_mudou) > 0 then 'editada'
                   else 'sem_mudanca' end;
  end if;

  if not p_dry_run then
    if v_acao = 'criada' then
      insert into public.ob_offers_luby
        (id, name, resolve, setores, porte_minimo, cargos_decidem, cargos_influenciam, sinais_v2, contraindicacoes,
         mercados, created_by, updated_by)
      values (v_id, v_name, v_resolve, v_setores, v_porte, v_decidem, v_influem, v_sinais, v_contra,
              v_merc, v_by, v_by);
    elsif v_acao <> 'sem_mudanca' then
      update public.ob_offers_luby
         set name = v_name, resolve = v_resolve, setores = v_setores, porte_minimo = v_porte,
             cargos_decidem = v_decidem, cargos_influenciam = v_influem, sinais_v2 = v_sinais,
             contraindicacoes = v_contra, mercados = v_merc,
             version = v_version, active = true, disabled_at = null, updated_by = v_by
       where id = v_id;
    end if;
    -- A trilha: toda gravacao que muda algo (inclusive reativar sem mudar campo). sem_mudanca nao grava.
    if v_acao <> 'sem_mudanca' then
      insert into public.ob_offers_luby_events (offer_id, version, acao, campos_mudados, actor)
      values (v_id, v_version, v_acao, v_mudou, v_by);
    end if;
  end if;

  return jsonb_build_object(
    'dry_run',          p_dry_run,
    'acao',             v_acao,
    'id',               v_id,
    'version',          v_version,
    'version_anterior', case when v_existe then v_old.version end,
    'formato_anterior', case when not v_existe then null when v_old.setores is null then 1 else 2 end,
    'campos_mudados',   to_jsonb(v_mudou),
    'ativa',            true,
    'oferta',           jsonb_build_object(
                          'formato', 2, 'id', v_id, 'name', v_name, 'resolve', v_resolve,
                          'setores', to_jsonb(v_setores), 'porte_minimo', v_porte,
                          'cargos_decidem', to_jsonb(v_decidem), 'cargos_influenciam', to_jsonb(v_influem),
                          'sinais', v_sinais, 'contraindicacoes', to_jsonb(v_contra),
                          'mercados', to_jsonb(v_merc), 'version', v_version),
    'aviso',            'Rodadas ja criadas continuam com a copia da oferta de quando nasceram; a mudanca vale da proxima rodada em diante.'
  );
end;
$$;

comment on function public.ob_offers_luby_upsert(text, text, text, text[], jsonb, text[], text[], jsonb, text[], text[], text, boolean) is
  'Cadastra/edita (e reativa) uma oferta no FORMATO 2 (RF-01..03). Recusa: oferta_incompleta (lista TODOS os que '
  'faltam, inclusive o autor), oferta_invalida (id, nome, item em branco ou repetido), setor_fora_da_lista, '
  'mercado_invalido, porte_invalido, sinal_invalido, contraindicacao_como_ausencia (RF-03). dry_run DEFAULT TRUE. '
  'version sobe so quando o conteudo muda; toda gravacao que muda algo grava ob_offers_luby_events. Rodadas ja '
  'criadas nao mudam (offer_snapshot).';

-- -----------------------------------------------------------------------------
-- 3) ob_offers_luby_disable - com autor e evento
-- -----------------------------------------------------------------------------
-- Desativar = a oferta some da escolha de rodada nova. Nao apaga (as rodadas antigas apontam para ela) e nao toca
-- rodada nem campanha existente. Grava o evento `desativada` quando de fato desativa.
create or replace function public.ob_offers_luby_disable(
  p_id      text,
  p_by      text    default null,
  p_dry_run boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id    text := lower(btrim(coalesce(p_id, '')));
  v_by    text := btrim(coalesce(p_by, ''));
  v_old   public.ob_offers_luby%rowtype;
  v_acao  text;
  v_abert integer;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_by = '' then
    raise exception 'autor_obrigatorio: diga quem esta desativando a oferta' using errcode = '22023';
  end if;

  select * into v_old from public.ob_offers_luby where id = v_id for update;
  if not found then
    raise exception 'oferta_inexistente: nao ha oferta "%" no catalogo', v_id using errcode = '22023';
  end if;

  v_acao := case when v_old.active then 'desativada' else 'ja_desativada' end;

  select count(*) into v_abert
    from public.ob_cx_rounds r
   where r.offer_id = v_id and r.phase not in ('ativada','abortada');

  if not p_dry_run and v_old.active then
    update public.ob_offers_luby
       set active = false, disabled_at = now(), updated_by = v_by
     where id = v_id;
    insert into public.ob_offers_luby_events (offer_id, version, acao, campos_mudados, actor)
    values (v_id, v_old.version, 'desativada', '{}', v_by);
  end if;

  return jsonb_build_object(
    'dry_run',               p_dry_run,
    'acao',                  v_acao,
    'id',                    v_id,
    'rodadas_em_andamento',  v_abert,
    'aviso',                 'Rodadas e campanhas que ja usam esta oferta seguem como estao; ela so deixa de aparecer para rodada nova.'
  );
end;
$$;

comment on function public.ob_offers_luby_disable(text, text, boolean) is
  'Desativa uma oferta do catalogo. Exige o autor (autor_obrigatorio) e grava o evento desativada em '
  'ob_offers_luby_events. Nao apaga e nao toca rodada/campanha existente. dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 4) ob_cx_round_create - congela o formato 2
-- -----------------------------------------------------------------------------
-- A rodada so nasce com: idioma explicito (RF-26), conta existente e ATIVA em li_senders (RF-02), oferta existente,
-- ATIVA e no FORMATO 2 (RF-04 da conexoes; RF-01/06 do site-empresa). O catalogo e copiado para offer_snapshot aqui,
-- e nada depois le o catalogo para decidir (RF-14). p_budget_usd / p_cut_score nulos = o DEFAULT da coluna.
create or replace function public.ob_cx_round_create(
  p_account    text,
  p_offer_id   text,
  p_language   text,
  p_budget_usd numeric,
  p_created_by text,
  p_cut_score  integer default null,
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_sender  public.li_senders%rowtype;
  v_offer   public.ob_offers_luby%rowtype;
  v_budget  numeric;
  v_cut     integer;
  v_by      text := btrim(coalesce(p_created_by, ''));
  v_offer_id text := lower(btrim(coalesce(p_offer_id, '')));
  v_id      uuid;
  v_prefix  text;
  v_label   text;
  v_snap    jsonb;
  v_abert   integer;
  v_try     integer := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;

  if p_language is null or btrim(p_language) = '' then
    raise exception 'idioma_obrigatorio: a rodada precisa de idioma explicito (pt-BR ou en-US); sem ele o motor cai em ingles fixo'
      using errcode = '22023';
  end if;
  if p_language not in ('pt-BR','en-US') then
    raise exception 'idioma_invalido: "%" nao e pt-BR nem en-US', p_language using errcode = '22023';
  end if;

  select * into v_sender from public.li_senders where unipile_account_id = p_account;
  if not found then
    raise exception 'conta_inexistente: a conta "%" nao esta conectada ao motor', p_account using errcode = '22023';
  end if;
  if not v_sender.active then
    raise exception 'conta_inativa: a conta de % esta desativada no motor', coalesce(v_sender.display_name, p_account)
      using errcode = '22023';
  end if;

  -- Mesma normalizacao do upsert: caixa e espaco nao fazem a oferta "sumir".
  select * into v_offer from public.ob_offers_luby where id = v_offer_id;
  if not found then
    raise exception 'oferta_inexistente: nao ha oferta "%" no catalogo', v_offer_id using errcode = '22023';
  end if;
  if not v_offer.active then
    raise exception 'oferta_desativada: a oferta "%" esta desativada no catalogo', v_offer.name using errcode = '22023';
  end if;
  -- Formato 2 (039c): oferta ainda no formato 1 nao congela - regravar pelo ob_offers_luby_upsert v2.
  if num_nulls(v_offer.setores, v_offer.porte_minimo, v_offer.cargos_decidem, v_offer.cargos_influenciam,
               v_offer.sinais_v2, v_offer.mercados) > 0 then
    raise exception 'oferta_formato_antigo: a oferta "%" ainda esta no formato antigo; faltam %. Regrave-a pelo cadastro de ofertas (ob_offers_luby_upsert)',
      v_offer.name,
      array_to_string(array_remove(array[
        case when v_offer.setores            is null then 'setores' end,
        case when v_offer.porte_minimo       is null then 'porte_minimo' end,
        case when v_offer.cargos_decidem     is null then 'cargos_decidem' end,
        case when v_offer.cargos_influenciam is null then 'cargos_influenciam' end,
        case when v_offer.sinais_v2          is null then 'sinais' end,
        case when v_offer.mercados           is null then 'mercados' end], null), ', ')
      using errcode = '22023';
  end if;

  -- budget_usd e numeric(10,2): 0.001 vira 0.00 e estouraria o CHECK sem codigo.
  if p_budget_usd is not null and round(p_budget_usd, 2) <= 0 then
    raise exception 'teto_invalido: o teto de gasto tem de ser maior que zero (veio %)', p_budget_usd using errcode = '22023';
  end if;
  if p_cut_score is not null and (p_cut_score < 0 or p_cut_score > 100) then
    raise exception 'corte_invalido: a nota de corte vai de 0 a 100 (veio %)', p_cut_score using errcode = '22023';
  end if;
  if v_by = '' then
    raise exception 'autor_obrigatorio: diga quem esta criando a rodada' using errcode = '22023';
  end if;

  -- Defaults da propria coluna: um lugar so para o numero (CX-18).
  select coalesce(p_budget_usd, pg_get_expr(d.adbin, d.adrelid)::numeric) into v_budget
    from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
   where d.adrelid = 'public.ob_cx_rounds'::regclass and a.attname = 'budget_usd';
  select coalesce(p_cut_score, pg_get_expr(d.adbin, d.adrelid)::integer) into v_cut
    from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum
   where d.adrelid = 'public.ob_cx_rounds'::regclass and a.attname = 'cut_score';
  if v_budget is null or v_cut is null then
    raise exception 'default_ausente: ob_cx_rounds perdeu o DEFAULT de budget_usd ou cut_score (CX-18)'
      using errcode = '22023';
  end if;

  -- offer_snapshot FORMATO 2 (o CHECK ob_cx_rounds_offer_snapshot_check aceita o 1, das rodadas antigas, ou o 2).
  v_snap := jsonb_build_object(
    'formato',            2,
    'id',                 v_offer.id,
    'name',               v_offer.name,
    'resolve',            v_offer.resolve,
    'setores',            to_jsonb(v_offer.setores),
    'porte_minimo',       v_offer.porte_minimo,
    'cargos_decidem',     to_jsonb(v_offer.cargos_decidem),
    'cargos_influenciam', to_jsonb(v_offer.cargos_influenciam),
    'sinais',             v_offer.sinais_v2,
    'contraindicacoes',   to_jsonb(v_offer.contraindicacoes),
    'mercados',           to_jsonb(v_offer.mercados),
    'version',            v_offer.version,
    'congelada_em',       now());

  select count(*) into v_abert
    from public.ob_cx_rounds r
   where r.unipile_account_id = p_account and r.phase not in ('ativada','abortada');

  if not p_dry_run then
    -- O prefixo da copy e unico (ob_cx_rounds_copy_slug_prefix_key): 8 hex podem
    -- colidir, e colidir aqui faria duas rodadas lerem a copy uma da outra.
    loop
      v_try := v_try + 1;
      v_id := gen_random_uuid();
      v_prefix := 'cx' || left(v_id::text, 8);
      exit when not exists (select 1 from public.ob_cx_rounds where copy_slug_prefix = v_prefix);
      if v_try >= 5 then
        raise exception 'prefixo_em_colisao: 5 tentativas de prefixo de copy colidiram' using errcode = '23505';
      end if;
    end loop;

    v_label := 'conexoes-' || v_offer.id || '-'
               || to_char(now() at time zone 'America/Sao_Paulo', 'YYYYMMDD') || '-' || left(v_id::text, 8);

    insert into public.ob_cx_rounds
      (id, unipile_account_id, offer_id, offer_snapshot, language, cut_score, budget_usd, batch_label, created_by)
    values (v_id, p_account, v_offer.id, v_snap, p_language, v_cut, v_budget, v_label, v_by);

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_id, 'criada', 'rodada_criada', v_by,
            jsonb_build_object('conta', p_account, 'oferta', v_offer.id, 'oferta_versao', v_offer.version,
                               'idioma', p_language, 'teto_usd', v_budget, 'corte', v_cut,
                               'batch_label', v_label));
  end if;

  return jsonb_build_object(
    'dry_run',                  p_dry_run,
    'round_id',                 v_id,
    'fase',                     case when p_dry_run then null else 'criada' end,
    'conta',                    p_account,
    'conta_nome',               v_sender.display_name,
    'mercado',                  v_sender.market,
    'oferta',                   v_offer.id,
    'oferta_nome',              v_offer.name,
    'oferta_versao',            v_offer.version,
    'idioma',                   p_language,
    'teto_usd',                 v_budget,
    'corte',                    v_cut,
    'batch_label',              v_label,
    'copy_slug_prefix',         v_prefix,
    'rodadas_abertas_da_conta', v_abert
  );
end;
$$;

comment on function public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean) is
  'Cria a rodada (fase criada) com a oferta congelada em offer_snapshot FORMATO 2 e um evento rodada_criada. Recusa: '
  'idioma ausente/invalido, conta inexistente/inativa, oferta inexistente/desativada/no formato antigo '
  '(oferta_formato_antigo), teto <= 0, corte fora de 0..100, autor vazio. budget/corte nulos = default da coluna. '
  'dry_run DEFAULT TRUE (nao escreve nada).';

-- -----------------------------------------------------------------------------
-- 5) Blindagem: EXECUTE so para service_role
-- -----------------------------------------------------------------------------
revoke all on function public.ob_offers_luby_upsert(text, text, text, text[], jsonb, text[], text[], jsonb, text[], text[], text, boolean)
  from public, anon, authenticated;
revoke all on function public.ob_offers_luby_disable(text, text, boolean)
  from public, anon, authenticated;
revoke all on function public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean)
  from public, anon, authenticated;

grant execute on function public.ob_offers_luby_upsert(text, text, text, text[], jsonb, text[], text[], jsonb, text[], text[], text, boolean)
  to service_role;
grant execute on function public.ob_offers_luby_disable(text, text, boolean)
  to service_role;
grant execute on function public.ob_cx_round_create(text, text, text, numeric, text, integer, boolean)
  to service_role;
