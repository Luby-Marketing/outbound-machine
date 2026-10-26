-- =============================================================================
-- 051_ob_cx_porte_alcanca.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas) - tratamento do review (M1, M2, m3)
--
-- M1 do review da 6.0: o porte "alcancado" por uma faixa do LinkedIn que so ENCOSTA no minimo. O prompt v3 decidia "a faixa
-- que chega ao minimo = alcanca" e a contagem de funcionarios (employee_count, em 482 de 482 empresas do cache) nunca chegava
-- ao modelo: "2-10" alcancava o minimo 10 dos EUA e "51-200" o 200 do Brasil - 6 dos 10 aprovados da v3 tinham contagem abaixo
-- do minimo. A aritmetica sai do LLM, como o mercado ja tinha saido (049):
--   * ob_cx_porte_minimo(p_mercado, p_oferta): o porte_minimo da oferta no mercado da empresa; sem mercado, o MENOR minimo da
--     oferta; mercado sem numero (ou oferta sem porte_minimo) = sem minimo (nulo).
--   * ob_cx_porte_alcanca(p_range, p_count, p_minimo) -> 'sim' | 'nao' | 'nao_da_para_saber'. A REGRA fica ISOLADA aqui (e a
--     recomendacao da coordenacao a dona; mudar a regra = uma migration so desta funcao):
--       - sem minimo: 'sim' (a oferta nao pede porte para essa empresa);
--       - com a contagem (employee_count): compara o numero - >= minimo 'sim', abaixo 'nao';
--       - so com a faixa do LinkedIn: 'sim' se o PISO >= minimo; 'nao' se o TOPO < minimo; a faixa que ENCOSTA ou ATRAVESSA o
--         minimo ("2-10" x 10, "51-200" x 200) = 'nao_da_para_saber' - neutro: nao soma nem tira;
--       - sem dado nenhum (ou faixa ilegivel): 'nao_da_para_saber'.
--   * ob_cx_pessoa: a empresa ganha "porte_minimo" e "porte_alcanca" (so com a oferta da rodada e com o cadastro da empresa).
--     "porte" (o texto da faixa) fica: a justificativa continua escrevendo a faixa como esta. O prompt da nota v6 (052) le
--     o codigo em vez de interpretar a faixa.
-- M2 e m3 do review da 6.0: ob_cx_site_da_pessoa PROJETA as chaves (lista fechada, a mesma do paraLastro da edge):
--   setor/vende/publico {valor, trecho, url}; oferta {aderencia, evidencias[{trecho, url}]}; ganchos [{trecho, url}]. O "fato"
--   do gancho deixa de sair do banco (o redator o copiava quase palavra por palavra - a 3d97a40a; a edge v9 tambem o tira), e
--   uma chave nova no esquema da decisao ou do deep (confianca, motivo...) nao chega a modelo nenhum sem review. A URL fica
--   so como REFERENCIA: a edge v9 a tira do lastro e do que os modelos veem.
-- Funcoes vivas que mudam: ob_cx_site_da_pessoa e ob_cx_pessoa (guarda de md5 abaixo; prova reversa no registro). Nada fora
-- do prefixo ob_cx_. So leitura (sem dry_run proprio: quem escreve sao as claims, que ja tinham o seu).
-- =============================================================================

-- 0) guarda: os dois corpos vivos sao os da 049 (senao, nada se aplica)
do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_pessoa(text,text,jsonb)'::regprocedure) <> '701a5e5f40702aaa728728763bd2bd71'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_site_da_pessoa(text,jsonb)'::regprocedure) <> '994a627d8a1d6f44370e7e62b494e513' then
    raise exception 'corpo_inesperado: ob_cx_pessoa ou ob_cx_site_da_pessoa nao e o da 049 - nada aplicado';
  end if;
end
$guarda$;

-- 1) o minimo que vale para a empresa: o do mercado dela; sem mercado, o menor da oferta; sem numero, nenhum
create or replace function public.ob_cx_porte_minimo(p_mercado text, p_oferta jsonb)
returns integer
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_oferta -> 'porte_minimo') is distinct from 'object' then null
    when p_mercado is not null then
      case when (p_oferta -> 'porte_minimo' ->> p_mercado) ~ '^[0-9]{1,8}$' then (p_oferta -> 'porte_minimo' ->> p_mercado)::int end
    else (select min(e.v::int) from jsonb_each_text(p_oferta -> 'porte_minimo') as e(k, v) where e.v ~ '^[0-9]{1,8}$')
  end
$$;

-- 2) A REGRA do porte (isolada: e o que a dona pode mudar)
create or replace function public.ob_cx_porte_alcanca(p_range text, p_count integer, p_minimo integer)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_minimo is null then 'sim'
    when p_count is not null then case when p_count >= p_minimo then 'sim' else 'nao' end
    when f.m is null then 'nao_da_para_saber'
    when f.m[1]::bigint >= p_minimo then 'sim'
    when f.m[2] is not null and f.m[2]::bigint < p_minimo then 'nao'
    else 'nao_da_para_saber'
  end
  from (select regexp_match(btrim(coalesce(p_range, '')), '^([0-9]{1,7})\s*(?:-\s*([0-9]{1,7})|\+)$') as m) f
$$;
comment on function public.ob_cx_porte_alcanca(text, integer, integer) is
  'A regra do porte da nota (051, M1 do review da 6.0): sem minimo = sim; com a contagem, o numero decide; so com a faixa, '
  'piso >= minimo = sim, topo < minimo = nao, a faixa que encosta ou atravessa o minimo = nao_da_para_saber (neutro); sem '
  'dado = nao_da_para_saber. Recomendacao a dona - mudar e uma migration so desta funcao.';

-- 3) as provas de uma lista (evidencias, ganchos): so {trecho, url}, na ordem
create or replace function public.ob_cx_provas(p jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('trecho', x.e -> 'trecho', 'url', x.e -> 'url') order by x.o), '[]'::jsonb)
    from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]'::jsonb end) with ordinality as x(e, o)
   where jsonb_typeof(x.e) = 'object'
$$;

-- 4) o objeto do site para a pessoa, com as chaves PROJETADAS (m3) e sem o fato do gancho (M2)
create or replace function public.ob_cx_site_da_pessoa(p_company_slug text, p_oferta jsonb)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select nullif(jsonb_strip_nulls(jsonb_build_object(
           'setor',    case when jsonb_typeof(s.decisao -> 'setor') = 'object' then jsonb_build_object(
                         'valor', s.decisao #> '{setor,valor}', 'trecho', s.decisao #> '{setor,trecho}', 'url', s.decisao #> '{setor,url}') end,
           'vende',    case when jsonb_typeof(s.decisao -> 'vende') = 'object' then jsonb_build_object(
                         'valor', s.decisao #> '{vende,valor}', 'trecho', s.decisao #> '{vende,trecho}', 'url', s.decisao #> '{vende,url}') end,
           'publico',  case when jsonb_typeof(s.decisao -> 'publico') = 'object' then jsonb_build_object(
                         'valor', s.decisao #> '{publico,valor}', 'trecho', s.decisao #> '{publico,trecho}', 'url', s.decisao #> '{publico,url}') end,
           'bom_alvo', public.ob_cx_site_bom_alvo_final(s.decisao, s.resumo),
           'oferta',   (select jsonb_build_object('aderencia', o.x -> 'aderencia', 'evidencias', public.ob_cx_provas(o.x -> 'evidencias'))
                          from jsonb_array_elements(case when jsonb_typeof(s.resumo -> 'ofertas') = 'array'
                                                         then s.resumo -> 'ofertas' else '[]'::jsonb end) as o(x)
                         where o.x ->> 'oferta_id' = p_oferta ->> 'id'
                           and o.x -> 'versao_oferta' = p_oferta -> 'version'
                           and jsonb_typeof(o.x -> 'aderencia') = 'string'
                         limit 1),
           'ganchos',  nullif(public.ob_cx_provas(s.resumo -> 'ganchos'), '[]'::jsonb))),
         '{}'::jsonb)
    from public.ob_cx_sites s
   where s.company_slug = p_company_slug
     and s.valido_ate > now() and s.situacao = 'lido'
     and jsonb_typeof(s.decisao) = 'object' and s.decisao -> 'versao' = '2'::jsonb
$$;

-- 5) ob_cx_pessoa com o porte calculado (o resto = o da 049)
create or replace function public.ob_cx_pessoa(p_account text, p_public_identifier text, p_oferta jsonb default null)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select jsonb_strip_nulls(jsonb_build_object(
           'headline',      n.headline,
           'cargo',         p.title,
           'empresa_atual', p.company_name,
           'localidade',    p.location,
           'experiencia',   (select jsonb_agg(e - 'empresa_slug' order by o)
                               from jsonb_array_elements(coalesce(p.experience, '[]')) with ordinality x(e, o)),
           'formacao',      p.education,
           'competencias',  p.skills,
           'empresa',       nullif(jsonb_strip_nulls(jsonb_build_object(
                              'nome',          c.name,
                              'industria',     c.industry,
                              'porte',         public.ob_cx_porte(c.employee_count_range, c.employee_count),
                              'sede',          c.hq_location,
                              'mercado',       mk.mercado,
                              'porte_minimo',  case when c.company_slug is not null and p_oferta is not null then mk.minimo end,
                              'porte_alcanca', case when c.company_slug is not null and p_oferta is not null
                                                    then public.ob_cx_porte_alcanca(c.employee_count_range, c.employee_count, mk.minimo) end,
                              'site',          public.ob_cx_site_da_pessoa(c.company_slug, p_oferta))), '{}'::jsonb)))
    from (select p_public_identifier as pi) k
    left join public.ob_cx_network  n on n.unipile_account_id = p_account and n.public_identifier = k.pi
    left join public.ob_cx_profiles p on p.public_identifier = k.pi
    left join public.ob_cx_companies c on c.company_slug = p.company_slug
    left join lateral (select s.decisao from public.ob_cx_sites s
                        where s.company_slug = c.company_slug and s.valido_ate > now() and s.situacao = 'lido'
                          and jsonb_typeof(s.decisao) = 'object' and s.decisao -> 'versao' = '2'::jsonb) d on true
    left join lateral (select x.mercado, public.ob_cx_porte_minimo(x.mercado, p_oferta) as minimo
                         from (select public.ob_cx_mercado_da_empresa(c.hq_location, d.decisao, p_oferta) as mercado) x) mk on true;
$$;
comment on function public.ob_cx_pessoa(text, text, jsonb) is
  'O que o modelo ve de uma pessoa (049 + 051): o enriquecimento (sem nome, e-mail, post nem marcas) e, em empresa, o mercado '
  'da oferta, o porte minimo que vale e se a empresa o alcanca (ob_cx_porte_alcanca, 051) e o objeto da leitura do site '
  '(chaves projetadas: so trecho, valor, url e os codigos; sem o fato do gancho). p_oferta = o offer_snapshot da rodada.';

-- 6) privilegios: os ajudantes sao internos; ob_cx_pessoa como antes (service_role)
revoke all on function public.ob_cx_porte_minimo(text, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_porte_alcanca(text, integer, integer) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_provas(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_da_pessoa(text, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_pessoa(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.ob_cx_pessoa(text, text, jsonb) to service_role;
