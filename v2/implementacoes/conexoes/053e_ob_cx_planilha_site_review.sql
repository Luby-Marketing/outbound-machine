-- =============================================================================
-- 053e_ob_cx_planilha_site_review.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 7.0 (prd-site-empresa-e-ofertas) - tratamento do review (m1, m2, m6)
--
-- m1 + m2 do review da 7.0 ("Ofertas que encaixam"), decisao da sessao principal:
--   * a OFERTA DESTA ANALISE vem PRIMEIRO e MARCADA - "Modernizacao de legado (oferta desta analise): aderencia alta" -, na versao do
--     offer_snapshot da rodada (a mesma que a nota ve, CX-147);
--   * "nao encaixa" so para ela; das OUTRAS ofertas (na versao ATIVA do catalogo na hora da exportacao), so as que encaixam
--     (alta/media/baixa), depois, por aderencia e nome. Se nenhuma encaixa e a desta analise tambem nao, a celula diz isso UMA vez
--     ("<oferta> (oferta desta analise): nao encaixa"). Oferta desta analise sem leitura na versao certa e nenhuma outra encaixando:
--     celula vazia (nao da para saber).
-- m6 do review da 7.0 (a confianca do concorrente duas vezes na lista de quem saiu): na lista de quem saiu, a coluna Concorrente diz
--   so "Sim"/"Nao" - a confianca que aparece e a do Motivo, a que a triagem gravou (a que decidiu o corte). Na revisao (quem passou), a
--   coluna segue com a confianca da leitura atual. ob_cx_site_celulas passa a devolver tambem 'concorrente_simples' (sem confianca), e
--   ob_cx_review_row_values escolhe pela situacao do item.
-- O M1 do mesmo review (o Porte volatil comparado na volta) e tratado na edge (ob-cx-sheet v6: o Porte entra nas colunas so de
-- leitura) - nenhum apply muda.
-- Funcoes que mudam: ob_cx_site_celulas (053d) e ob_cx_review_row_values (053c; viva - guarda de md5 e prova reversa no registro).
-- So leitura.
-- =============================================================================

do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_site_celulas(jsonb,jsonb,jsonb,jsonb,text,boolean)'::regprocedure) <> 'e4eda26493eaefdf6adcbfe62fa32c1c'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_review_row_values(uuid)'::regprocedure) <> 'f27b4a291f0b211c428634feea8c75f9' then
    raise exception 'corpo_inesperado: ob_cx_site_celulas ou ob_cx_review_row_values nao e o da 053d/053c - nada aplicado';
  end if;
end
$guarda$;

create or replace function public.ob_cx_site_celulas(p_decisao jsonb, p_resumo jsonb, p_oferta jsonb, p_catalogo jsonb,
                                                     p_url_lida text default null, p_outro_dominio boolean default null)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_motivo   text;
  v_conf     text;
  v_host     text;
  v_paises   text;
  v_ad_desta text;
  v_outras   text;
  v_ofertas  text;
  v_conc     text;
begin
  if jsonb_typeof(p_decisao) is distinct from 'object' then
    return '{}'::jsonb;
  end if;
  v_motivo := coalesce(public.ob_cx_site_motivo_legivel(p_decisao #>> '{bom_alvo,motivo}'), 'sem motivo escrito');
  v_conf := public.ob_cx_confianca_legivel(p_decisao #>> '{bom_alvo,confianca}');
  v_host := nullif(regexp_replace(lower(substring(coalesce(p_url_lida, '') from '^[A-Za-z][A-Za-z0-9+.-]*://([^/:?#]+)')),
                                  '^www\.', ''), '');
  select string_agg(public.ob_cx_pais_legivel(x.p ->> 'valor'), ', ' order by x.o)
    into v_paises
    from jsonb_array_elements(case when jsonb_typeof(p_decisao -> 'paises') = 'array' then p_decisao -> 'paises'
                                   else '[]'::jsonb end) with ordinality as x(p, o);
  -- a oferta desta analise: na versao do snapshot da rodada; "nao encaixa" so para ela
  select o.x ->> 'aderencia'
    into v_ad_desta
    from jsonb_array_elements(case when jsonb_typeof(p_resumo -> 'ofertas') = 'array' then p_resumo -> 'ofertas'
                                   else '[]'::jsonb end) as o(x)
   where o.x ->> 'oferta_id' = p_oferta ->> 'id'
     and o.x -> 'versao_oferta' = p_oferta -> 'version'
     and o.x ->> 'aderencia' in ('alta', 'media', 'baixa', 'nenhuma')
   limit 1;
  -- as outras: so as que encaixam, na versao ativa do catalogo
  select string_agg(y.nome || ': ' || case y.ad when 'alta' then 'aderência alta' when 'media' then 'aderência média'
                                               else 'aderência baixa' end,
                    '; ' order by array_position(array['alta','media','baixa'], y.ad), y.nome)
    into v_outras
    from (select coalesce(p_catalogo #>> array[o.x ->> 'oferta_id', 'name'], o.x ->> 'oferta_id') as nome,
                 o.x ->> 'aderencia' as ad
            from jsonb_array_elements(case when jsonb_typeof(p_resumo -> 'ofertas') = 'array' then p_resumo -> 'ofertas'
                                           else '[]'::jsonb end) as o(x)
           where o.x ->> 'oferta_id' is distinct from p_oferta ->> 'id'
             and o.x ->> 'aderencia' in ('alta', 'media', 'baixa')
             and o.x -> 'versao_oferta' = p_catalogo #> array[o.x ->> 'oferta_id', 'version']) as y;
  v_ofertas := nullif(concat_ws('; ',
                 case when v_ad_desta is not null then
                   coalesce(p_oferta ->> 'name', p_oferta ->> 'id') || ' (oferta desta análise): '
                   || case v_ad_desta when 'alta' then 'aderência alta' when 'media' then 'aderência média'
                                      when 'baixa' then 'aderência baixa' else 'não encaixa' end end,
                 v_outras), '');
  v_conc := case p_decisao #>> '{concorrente,valor}' when 'sim' then 'Sim' when 'nao' then 'Não' end;
  return jsonb_build_object(
    'setor_site',
      nullif(concat_ws(' ', public.ob_cx_setor_legivel(p_decisao #>> '{setor,valor}'),
                       case when p_outro_dominio and v_host is not null then '(site lido em ' || v_host || ', outro domínio)' end), ''),
    'potencial_cliente',
      case p_decisao #>> '{potencial_cliente,valor}' when 'sim' then 'Sim' when 'nao' then 'Não' end,
    'concorrente',
      case when v_conc = 'Sim' then 'Sim' || coalesce(' (confiança ' || v_conf || ')', '') else v_conc end,
    'concorrente_simples', v_conc,
    'bom_alvo',
      case public.ob_cx_site_bom_alvo_final(p_decisao, p_resumo)
        when 'sim' then
          case when p_decisao #>> '{bom_alvo,valor}' = 'sim'
               then 'Sim - ' || v_motivo || '.' || coalesce(' Confiança ' || v_conf || '.', '')
               when p_decisao #>> '{bom_alvo,valor}' = 'nao'
               then 'Sim, pelo site aprofundado. A página inicial dizia não' || coalesce(' (confiança ' || v_conf || ')', '')
                    || ': ' || v_motivo || '.'
               else 'Sim, pelo site aprofundado.' end
        when 'nao' then 'Não - ' || v_motivo || '.' || coalesce(' Confiança ' || v_conf || '.', '')
      end,
    'paises_site', v_paises,
    'ofertas_site', v_ofertas);
end;
$$;

create or replace function public.ob_cx_review_row_values(p_round_id uuid)
returns table (item_id uuid, status text, score smallint, nome_ordem text, valores jsonb)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  with cat as (
    -- as ofertas ATIVAS do catalogo: "Ofertas que encaixam" casa a versao das que nao sao a da rodada (m8)
    select coalesce(jsonb_object_agg(o.id, jsonb_build_object('name', o.name, 'version', o.version)), '{}'::jsonb) as j
      from public.ob_offers_luby o
     where o.active
  ), emp as materialized (
    -- 053c: o porte e as seis colunas do site, UMA vez por empresa da rodada (dependem so da empresa, da oferta e do catalogo)
    select c.company_slug,
           public.ob_cx_porte_planilha(c.employee_count_range, c.employee_count,
             public.ob_cx_mercado_da_empresa(c.hq_location,
               case when st.decisao -> 'versao' = '2'::jsonb then st.decisao end, r.offer_snapshot),
             r.offer_snapshot) as porte,
           public.ob_cx_site_celulas(st.decisao, st.resumo, r.offer_snapshot, cat.j, st.url_lida, st.redireciona_outro_dominio) as cel
      from (select distinct p.company_slug
              from public.ob_cx_round_items it
              join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
             where it.round_id = p_round_id and p.company_slug is not null) e
      join public.ob_cx_companies c on c.company_slug = e.company_slug
      join public.ob_cx_rounds r on r.id = p_round_id
      cross join cat
      left join lateral (select s.decisao, s.resumo, s.url_lida, s.redireciona_outro_dominio
                           from public.ob_cx_sites s
                          where s.company_slug = c.company_slug and s.valido_ate > now() and s.situacao = 'lido'
                            and jsonb_typeof(s.decisao) = 'object') st on true
  )
  select it.id, it.status, it.score,
         lower(coalesce(nullif(btrim(concat_ws(' ', n.first_name, n.last_name)), ''), it.public_identifier)),
         jsonb_build_object(
           'id',                it.id::text,
           'nome',              nullif(btrim(concat_ws(' ', n.first_name, n.last_name)), ''),
           'cargo',             p.title,
           'empresa',           coalesce(nullif(btrim(c.name), ''), p.company_name),
           'industria',         c.industry,
           'porte',             em.porte,
           'setor_site',        em.cel ->> 'setor_site',
           'potencial_cliente', em.cel ->> 'potencial_cliente',
           -- 053e (m6): na lista de quem saiu, sem a confianca da leitura atual - a que vale e a do Motivo, gravada na triagem
           'concorrente',       case when it.status in ('sem_dado','suprimido','cortado','removido')
                                     then em.cel ->> 'concorrente_simples' else em.cel ->> 'concorrente' end,
           'bom_alvo',          em.cel ->> 'bom_alvo',
           'paises_site',       em.cel ->> 'paises_site',
           'ofertas_site',      em.cel ->> 'ofertas_site',
           'oferta',            r.offer_snapshot->>'name',
           'nota',              it.score::text,
           'justificativa',     it.justificativa,
           'idioma',            r.language,
           'em_campanha',       public.ob_cx_em_campanha_legivel(it.em_campanha),
           'ja_respondeu',      case when it.ja_respondeu then 'sim' end,
           'perfil',            coalesce(n.public_profile_url, 'https://www.linkedin.com/in/' || it.public_identifier),
           'motivo',            case when it.status in ('sem_dado','suprimido','cortado','removido')
                                     then public.ob_cx_motivo_legivel(it.motivo, it.motivo_detalhe)
                                          || case when it.motivo = 'empresa_bloqueada' and nullif(btrim(bc.motivo), '') is not null
                                                  then ' - motivo: ' || btrim(bc.motivo) else '' end
                                          || case when it.motivo = 'empresa_concorrente'
                                                   and public.ob_cx_confianca_legivel(it.motivo_detalhe->>'confianca') is not null
                                                  then ' - confiança ' || public.ob_cx_confianca_legivel(it.motivo_detalhe->>'confianca')
                                                  else '' end end)
    from public.ob_cx_round_items it
    join public.ob_cx_rounds r on r.id = it.round_id
    left join public.ob_cx_network n on n.unipile_account_id = r.unipile_account_id and n.public_identifier = it.public_identifier
    left join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
    left join public.ob_cx_companies c on c.company_slug = p.company_slug
    left join emp em on em.company_slug = c.company_slug
    left join public.block_company bc on bc.id::text = it.motivo_detalhe->>'block_company_id'
   where it.round_id = p_round_id;
$$;

comment on function public.ob_cx_review_row_values(uuid) is
  'Os valores da planilha da revisao (023b + 053 + 053c + 053e): as colunas de antes, as seis do site (so leitura - a edge nao as '
  'devolve ao banco na volta, nem o Porte), o Porte com o porte_alcanca, a confianca no Motivo do concorrente (na lista de quem saiu, '
  'a coluna Concorrente sem confianca); o porte e as colunas do site calculados uma vez por empresa.';

revoke all on function public.ob_cx_site_celulas(jsonb, jsonb, jsonb, jsonb, text, boolean) from public, anon, authenticated, service_role;
