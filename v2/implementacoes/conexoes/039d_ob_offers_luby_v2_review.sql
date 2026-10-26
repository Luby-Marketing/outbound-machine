-- 039d_ob_offers_luby_v2_review.sql  -  migration ob_offers_luby_v2d_review (review da tarefa 1.0 de prd-site-empresa-e-ofertas)
--
-- O tratamento do review da 1.0 (01_task_review.md), no banco:
--   * M1 + m5 - ob_offers_luby_ausencia (RF-03) com as variantes de superficie que escapavam ("nao utiliza", "faltam",
--     "ausente", "inexistencia", "nunca teve", "ainda nao", "has no", "missing", "lacking", "not using"...) - SEM o "no"
--     solto do ingles (colide com a contracao "no varejo") - e as excecoes que eram falso positivo: "sem fins
--     lucrativos", "sem codigo", a sigla SEM (caixa alta num texto que tem minuscula) e a marca "Sem Parar".
--     Prova ANTES de trocar (o CHECK roda em todo UPDATE da linha, inclusive no disable): a regra nova, rodada por
--     select so de leitura, nao casa com nenhuma das 13 contraindicacoes gravadas nas 3 ofertas (21/10 ~04:50 UTC).
--   * m4 - ob_cx_mercados(): a lista fechada de mercados (ISO 3166-1 alfa-2) com os nomes de pais como aparecem em
--     ob_cx_companies.hq_location (ingles) e em portugues - todos os paises presentes hoje na tabela, mais alguns da
--     America Latina. A 6.0 traduz a sede em mercado por ela. O upsert e um CHECK novo (sem remover o de formato)
--     validam mercados contra ela; as chaves do porte ja sao mercados da oferta (ob_offers_luby_porte_ok).
--   * m3 - setores gravados na ORDEM DA LISTA (ob_cx_setores) e mercados em ordem alfabetica: reenviar o mesmo
--     conjunto em outra ordem e sem_mudanca. Cargos, sinais e contraindicacoes mantem a ordem dada (e o texto de quem
--     cadastrou; a ordem pode dizer prioridade). As 3 ofertas gravadas sao normalizadas aqui SEM subir versao nem
--     gravar evento (o conteudo e o mesmo; so agentes-de-ia muda de ordem).
--   * m2 - a trilha guarda ANTES e DEPOIS dos campos mudados (colunas antes/depois jsonb; o desativar/reativar entra
--     como "active"), e o service_role perde escrita em ob_offers_luby_events: so as RPCs SECURITY DEFINER escrevem.
--     Os 3 eventos gravados antes desta migration ficam sem antes/depois.
--
-- Mesmas assinaturas (create or replace): grants e dependencias ficam. Nada fora de ob_offers_luby* e ob_cx_mercados.

-- -----------------------------------------------------------------------------
-- 1) m4 - a lista fechada de mercados
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_mercados()
returns jsonb
language sql
immutable
parallel safe
set search_path = ''
as $$
  select '{
    "AE": ["United Arab Emirates", "Emirados Árabes Unidos"],
    "AR": ["Argentina"],
    "AT": ["Austria", "Áustria"],
    "AU": ["Australia", "Austrália"],
    "BD": ["Bangladesh"],
    "BM": ["Bermuda", "Bermudas"],
    "BR": ["Brazil", "Brasil"],
    "CA": ["Canada", "Canadá"],
    "CH": ["Switzerland", "Suíça"],
    "CL": ["Chile"],
    "CN": ["People''s Republic of China", "China"],
    "CO": ["Colombia", "Colômbia"],
    "DE": ["Germany", "Alemanha"],
    "DK": ["Denmark", "Dinamarca"],
    "EC": ["Ecuador", "Equador"],
    "EG": ["Egypt", "Egito"],
    "ES": ["Spain", "Espanha"],
    "FR": ["France", "França"],
    "GB": ["United Kingdom", "Reino Unido", "England", "Inglaterra"],
    "IE": ["Ireland", "Irlanda"],
    "IL": ["Israel"],
    "IN": ["India", "Índia"],
    "IT": ["Italy", "Itália"],
    "MX": ["Mexico", "México"],
    "NL": ["Netherlands", "Países Baixos", "Holanda"],
    "OM": ["Oman", "Omã"],
    "PE": ["Peru"],
    "PL": ["Poland", "Polônia"],
    "PT": ["Portugal"],
    "PY": ["Paraguay", "Paraguai"],
    "QA": ["Qatar", "Catar"],
    "SE": ["Sweden", "Suécia"],
    "US": ["United States", "United States of America", "USA", "Estados Unidos", "EUA"],
    "UY": ["Uruguay", "Uruguai"],
    "ZA": ["South Africa", "África do Sul"]
  }'::jsonb
$$;

comment on function public.ob_cx_mercados() is
  'Lista fechada de mercados: {codigo ISO 3166-1 alfa-2: [nomes do pais]} - os nomes como vem em '
  'ob_cx_companies.hq_location (ingles) e em portugues. Mercados da oferta e chaves do porte so daqui; a 6.0 traduz a '
  'sede da empresa em mercado por ela. Mudar a lista = migration nova.';

create or replace function public.ob_offers_luby_mercados_ok(p_mercados text[])
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select p_mercados is not null
     and not exists (select 1 from unnest(p_mercados) m where m is null or not (public.ob_cx_mercados() ? m))
$$;

comment on function public.ob_offers_luby_mercados_ok(text[]) is
  'CHECK dos mercados do formato 2: todo codigo esta em ob_cx_mercados().';

-- -----------------------------------------------------------------------------
-- 2) M1 + m5 - a regra do RF-03, ampliada
-- -----------------------------------------------------------------------------
-- O texto passa por tres passos antes do regex:
--   (a) excecoes de caixa, no texto ORIGINAL: a sigla SEM (caixa alta, num texto que tem minuscula - "SEM, SEO e midia
--       paga") e a marca "Sem Parar" deixam de ser a palavra "sem";
--   (b) lower + translate (acento fora sem depender do locale: "NÃO TÊM" = "nao tem");
--   (c) excecoes de sentido: "sem fins lucrativos" / "nao tem fins lucrativos" e "sem codigo" (no-code) saem.
-- Depois, as formas de ausencia com fronteira de palavra explicita ([^a-z0-9]). O "no" do ingles so entra AMARRADO a
-- um verbo ("with/has/have/had no", "there is/are no"): solto, ele casaria a contracao "no" (no varejo, no site).
-- Limite conhecido: "No legacy systems" (o "no" no comeco da frase) passa.
create or replace function public.ob_offers_luby_ausencia(p_textos text[])
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select u.x
    from unnest(p_textos) with ordinality as u(x, o)
   cross join lateral (
     select regexp_replace(
              translate(
                lower(regexp_replace(
                  case when u.x ~ '[[:lower:]]'
                       then regexp_replace(u.x, '(^|[^[:alnum:]_])SEM([^[:alnum:]_]|$)', '\1sigla\2', 'g')
                       else u.x end,
                  '(^|[^[:alnum:]_])Sem\s+Parar([^[:alnum:]_]|$)', '\1marca\2', 'g')),
                'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn'),
              '(sem|nao\s+(tem|possui|possuem))\s+fins?\s+lucrativos?|sem\s+codigo', ' ', 'g') as t) n
   where n.t ~ ('(^|[^a-z0-9])('
            || 'sem|nenhuma?|nenhuns|faltam?|ausencias?|ausentes?|inexist[a-z]*|carecem?\s+de|carentes?\s+de'
            || '|desprovid[oa]s?\s+de'
            || '|nunca\s+(teve|tiveram|usou|usaram|utilizou|utilizaram|investiu|investiram|contratou|contrataram)'
            || '|ainda\s+nao'
            || '|nao\s+(tem|possui|possuem|usa|usam|utiliza|utilizam|dispoe|dispoem|investe|investem|migrou|migraram'
            ||       '|opera|operam|roda|rodam|ha|existe|existem|contam?\s+com)'
            || '|without|lack\s+of|lacks|lacking|missing|absence\s+of|absent'
            || '|(with|has|have|had)\s+no|there\s+(is|are|was|were)\s+no'
            || '|not\s+using|(does|do|did)\s+not\s+(have|use)|(doesn|don|didn).?t\s+(have|use)'
            || ')([^a-z0-9]|$)')
   order by u.o
   limit 1
$$;

comment on function public.ob_offers_luby_ausencia(text[]) is
  'RF-03: devolve a primeira contraindicacao escrita como AUSENCIA, ou NULL. Formas: sem, nenhum(a), falta(m), '
  'ausencia/ausente, inexistencia, carece/carente de, desprovido de, nunca teve/usou, ainda nao, nao tem/possui/usa/'
  'utiliza/dispoe/investe/migrou/opera/roda/ha/existe/conta com; without, lack of, lacks, lacking, missing, absence of, '
  'with/has/have no, there is/are no, not using, does not have/use. Excecoes: sem fins lucrativos, sem codigo, a sigla '
  'SEM e a marca Sem Parar. CHECK do formato 2 e upsert v2 (039d).';

-- -----------------------------------------------------------------------------
-- 3) m4 - CHECK dos mercados contra a lista (um CHECK novo; o de formato continua)
-- -----------------------------------------------------------------------------
alter table public.ob_offers_luby
  add constraint ob_offers_luby_mercados_lista_check check (
    mercados is null or public.ob_offers_luby_mercados_ok(mercados));

-- -----------------------------------------------------------------------------
-- 4) m2 - a trilha com antes/depois e sem escrita para o service_role
-- -----------------------------------------------------------------------------
alter table public.ob_offers_luby_events
  add column antes  jsonb,
  add column depois jsonb,
  add constraint ob_offers_luby_events_antes_depois_check check (
    (antes is null or jsonb_typeof(antes) = 'object') and (depois is null or jsonb_typeof(depois) = 'object'));

comment on column public.ob_offers_luby_events.antes is
  'Os campos mudados, como eram (criada: nulo; desativada/reativada: "active"). Eventos anteriores a 039d: nulo.';
comment on column public.ob_offers_luby_events.depois is
  'Os campos mudados, como ficaram (criada: a oferta inteira). Eventos anteriores a 039d: nulo.';
comment on column public.ob_offers_luby_events.actor is
  'Quem pediu, como a skill passa em p_by: ''<Nome> (sim no chat, DD/MM/AAAA)''.';

revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_offers_luby_events from service_role;

-- -----------------------------------------------------------------------------
-- 5) ob_offers_luby_upsert v2 - ordem fixa (m3), mercados da lista (m4), antes/depois (m2)
-- -----------------------------------------------------------------------------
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
  c_campos  constant text[] := array['name','resolve','setores','porte_minimo','cargos_decidem','cargos_influenciam',
                                     'sinais','contraindicacoes','mercados'];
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
  v_velho   jsonb;
  v_novo    jsonb;
  v_antes   jsonb;
  v_depois  jsonb;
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

  -- Normalizacao: espaco das pontas; setores em minusculas; mercados em maiusculas.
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

  -- Mercados: codigo de pais de 2 letras, e da lista fechada (ob_cx_mercados - m4).
  select string_agg(format('"%s"', x), ', ' order by o) into v_txt
    from unnest(v_merc) with ordinality u(x, o)
   where x !~ '^[A-Z]{2}$';
  if v_txt is not null then
    raise exception 'mercado_invalido: % nao e codigo de pais de 2 letras (ex.: BR, US)', v_txt using errcode = '22023';
  end if;
  select string_agg(format('"%s"', x), ', ' order by o) into v_txt
    from unnest(v_merc) with ordinality u(x, o)
   where not (public.ob_cx_mercados() ? x);
  if v_txt is not null then
    raise exception 'mercado_invalido: % nao esta(o) na lista de mercados. A lista: %', v_txt,
      (select string_agg(k, ', ' order by k) from jsonb_object_keys(public.ob_cx_mercados()) k) using errcode = '22023';
  end if;

  -- m3: ordem fixa - setores na ordem da lista, mercados em ordem alfabetica. O mesmo conjunto em outra ordem e o mesmo
  -- conteudo (sem_mudanca). Cargos, sinais e contraindicacoes guardam a ordem dada.
  v_setores := array(select s from unnest(public.ob_cx_setores()) with ordinality l(s, n)
                      where s = any (v_setores) order by n);
  v_merc    := array(select m from unnest(v_merc) m order by m collate "C");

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

  -- A oferta nova, com o nome publico dos campos (sinais_v2 sai como "sinais", como no snapshot).
  v_novo := jsonb_build_object(
    'name', v_name, 'resolve', v_resolve, 'setores', to_jsonb(v_setores), 'porte_minimo', v_porte,
    'cargos_decidem', to_jsonb(v_decidem), 'cargos_influenciam', to_jsonb(v_influem), 'sinais', v_sinais,
    'contraindicacoes', to_jsonb(v_contra), 'mercados', to_jsonb(v_merc));

  select * into v_old from public.ob_offers_luby where id = v_id for update;
  v_existe := found;

  if not v_existe then
    v_acao := 'criada';
    v_version := 1;
    v_mudou := c_campos;
    v_antes := null;
    v_depois := v_novo;
  else
    v_velho := jsonb_build_object(
      'name', v_old.name, 'resolve', v_old.resolve, 'setores', to_jsonb(v_old.setores),
      'porte_minimo', v_old.porte_minimo, 'cargos_decidem', to_jsonb(v_old.cargos_decidem),
      'cargos_influenciam', to_jsonb(v_old.cargos_influenciam), 'sinais', v_old.sinais_v2,
      'contraindicacoes', to_jsonb(v_old.contraindicacoes), 'mercados', to_jsonb(v_old.mercados));
    v_mudou := array(select c from unnest(c_campos) with ordinality t(c, n)
                      where (v_velho -> c) is distinct from (v_novo -> c) order by n);
    v_version := v_old.version + case when cardinality(v_mudou) > 0 then 1 else 0 end;
    v_acao := case when not v_old.active then 'reativada'
                   when cardinality(v_mudou) > 0 then 'editada'
                   else 'sem_mudanca' end;
    v_antes  := coalesce((select jsonb_object_agg(c, v_velho -> c) from unnest(v_mudou) c), '{}'::jsonb);
    v_depois := coalesce((select jsonb_object_agg(c, v_novo -> c) from unnest(v_mudou) c), '{}'::jsonb);
    if v_acao = 'reativada' then
      v_antes  := v_antes  || '{"active": false}'::jsonb;
      v_depois := v_depois || '{"active": true}'::jsonb;
    end if;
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
    -- A trilha: toda gravacao que muda algo (inclusive reativar sem mudar campo), com antes e depois. sem_mudanca nao
    -- grava.
    if v_acao <> 'sem_mudanca' then
      insert into public.ob_offers_luby_events (offer_id, version, acao, campos_mudados, actor, antes, depois)
      values (v_id, v_version, v_acao, v_mudou, v_by, v_antes, v_depois);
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
    'oferta',           v_novo || jsonb_build_object('formato', 2, 'id', v_id, 'version', v_version),
    'aviso',            'Rodadas ja criadas continuam com a copia da oferta de quando nasceram; a mudanca vale da proxima rodada em diante.'
  );
end;
$$;

comment on function public.ob_offers_luby_upsert(text, text, text, text[], jsonb, text[], text[], jsonb, text[], text[], text, boolean) is
  'Cadastra/edita (e reativa) uma oferta no FORMATO 2 (RF-01..03). Recusa: oferta_incompleta (lista TODOS os que '
  'faltam, inclusive o autor), oferta_invalida (id, nome, item em branco ou repetido), setor_fora_da_lista, '
  'mercado_invalido (formato ou fora de ob_cx_mercados), porte_invalido, sinal_invalido, contraindicacao_como_ausencia '
  '(RF-03). Setores na ordem da lista e mercados em ordem alfabetica (reordenar = sem_mudanca). dry_run DEFAULT TRUE. '
  'version sobe so quando o conteudo muda; toda gravacao que muda algo grava ob_offers_luby_events com antes/depois. '
  'Rodadas ja criadas nao mudam (offer_snapshot).';

-- -----------------------------------------------------------------------------
-- 6) ob_offers_luby_disable - o evento com antes/depois
-- -----------------------------------------------------------------------------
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
    insert into public.ob_offers_luby_events (offer_id, version, acao, campos_mudados, actor, antes, depois)
    values (v_id, v_old.version, 'desativada', '{}', v_by, '{"active": true}'::jsonb, '{"active": false}'::jsonb);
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
  'ob_offers_luby_events (antes/depois = active). Nao apaga e nao toca rodada/campanha existente. dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 7) m3 - as ofertas gravadas na ordem fixa (mesmo conteudo: sem versao nova e sem evento)
-- -----------------------------------------------------------------------------
update public.ob_offers_luby o
   set setores  = array(select s from unnest(public.ob_cx_setores()) with ordinality l(s, n)
                         where s = any (o.setores) order by n),
       mercados = array(select m from unnest(o.mercados) m order by m collate "C")
 where o.setores is not null
   and (o.setores is distinct from array(select s from unnest(public.ob_cx_setores()) with ordinality l(s, n)
                                          where s = any (o.setores) order by n)
        or o.mercados is distinct from array(select m from unnest(o.mercados) m order by m collate "C"));

-- -----------------------------------------------------------------------------
-- 8) Blindagem das funcoes novas (guarda 006: search_path fixo, fechadas para anon/authenticated)
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_mercados() from public, anon, authenticated;
revoke all on function public.ob_offers_luby_mercados_ok(text[]) from public, anon, authenticated;
grant execute on function public.ob_cx_mercados() to service_role;
grant execute on function public.ob_offers_luby_mercados_ok(text[]) to service_role;
