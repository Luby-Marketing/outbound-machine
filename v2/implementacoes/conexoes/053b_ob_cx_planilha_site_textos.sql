-- =============================================================================
-- 053b_ob_cx_planilha_site_textos.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 7.0 (prd-site-empresa-e-ofertas) - fatia b: os textos, lidos nas rodadas
-- de teste da 6.0 depois da 053
--
-- Lido celula a celula nas rodadas de teste (500406c5, 46d046ef), tres frases ficaram piores do que precisavam:
--   * "51-200 funcionarios (23 no LinkedIn)": "23 no LinkedIn" nao diz o que e 23 -> "(23 pessoas no LinkedIn)";
--   * "(mercado da empresa fora da oferta ou desconhecido: vale o menor minimo)" -> "(mercado fora da oferta ou desconhecido:
--     vale o menor minimo)";
--   * "Nao - A empresa vende o mesmo que a Luby (concorrente) (confianca alta)": dois parenteses seguidos. O bom alvo passa a
--     "Sim - <motivo>. Confianca alta." / "Nao - <motivo>. Confianca alta." e, quando o aprofundamento virou o "nao" da home,
--     "Sim, pelo site aprofundado. A pagina inicial dizia nao (confianca baixa): <motivo>."
-- So as duas funcoes puras da 053 mudam (guarda de md5: os corpos da 053). A regra nao muda; so o texto.
-- =============================================================================

do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_site_celulas(jsonb,jsonb,jsonb,jsonb,text,boolean)'::regprocedure) <> '0bd8d9df5892d6d2a890391ed3e64857'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_porte_planilha(text,integer,text,jsonb)'::regprocedure) <> '6f2ed41d4df099076f5c74ccbcf83104' then
    raise exception 'corpo_inesperado: ob_cx_site_celulas ou ob_cx_porte_planilha nao e o da 053 - nada aplicado';
  end if;
end
$guarda$;

create or replace function public.ob_cx_site_celulas(p_decisao jsonb, p_resumo jsonb, p_oferta jsonb, p_catalogo jsonb,
                                                     p_url_lida text default null, p_outro_dominio boolean default null)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select case when jsonb_typeof(p_decisao) is distinct from 'object' then '{}'::jsonb else jsonb_build_object(
    'setor_site',
      nullif(concat_ws(' ',
        public.ob_cx_setor_legivel(p_decisao #>> '{setor,valor}'),
        case when p_outro_dominio and h.host is not null then '(site lido em ' || h.host || ', outro domínio)' end), ''),
    'potencial_cliente',
      case p_decisao #>> '{potencial_cliente,valor}' when 'sim' then 'Sim' when 'nao' then 'Não' end,
    'concorrente',
      case p_decisao #>> '{concorrente,valor}'
        when 'sim' then 'Sim' || coalesce(' (confiança ' || public.ob_cx_confianca_legivel(p_decisao #>> '{bom_alvo,confianca}') || ')', '')
        when 'nao' then 'Não' end,
    'bom_alvo',
      case public.ob_cx_site_bom_alvo_final(p_decisao, p_resumo)
        when 'sim' then
          case when p_decisao #>> '{bom_alvo,valor}' = 'sim'
               then 'Sim - ' || coalesce(b.motivo, 'sem motivo escrito') || '.' || coalesce(' Confiança ' || b.conf || '.', '')
               when p_decisao #>> '{bom_alvo,valor}' = 'nao'
               then 'Sim, pelo site aprofundado. A página inicial dizia não' || coalesce(' (confiança ' || b.conf || ')', '')
                    || ': ' || coalesce(b.motivo, 'sem motivo escrito') || '.'
               else 'Sim, pelo site aprofundado.' end
        when 'nao' then 'Não - ' || coalesce(b.motivo, 'sem motivo escrito') || '.' || coalesce(' Confiança ' || b.conf || '.', '')
      end,
    'paises_site',
      (select string_agg(public.ob_cx_pais_legivel(x.p ->> 'valor'), ', ' order by x.o)
         from jsonb_array_elements(case when jsonb_typeof(p_decisao -> 'paises') = 'array' then p_decisao -> 'paises'
                                        else '[]'::jsonb end) with ordinality as x(p, o)),
    'ofertas_site',
      (select string_agg(y.nome || ': ' || case y.ad when 'alta' then 'aderência alta' when 'media' then 'aderência média'
                                                     when 'baixa' then 'aderência baixa' else 'não encaixa' end,
                         '; ' order by array_position(array['alta','media','baixa','nenhuma'], y.ad), y.nome)
         from (select coalesce(case when o.x ->> 'oferta_id' = p_oferta ->> 'id' then p_oferta ->> 'name' end,
                               p_catalogo #>> array[o.x ->> 'oferta_id', 'name'], o.x ->> 'oferta_id') as nome,
                      o.x ->> 'aderencia' as ad
                 from jsonb_array_elements(case when jsonb_typeof(p_resumo -> 'ofertas') = 'array' then p_resumo -> 'ofertas'
                                                else '[]'::jsonb end) as o(x)
                where o.x ->> 'aderencia' in ('alta', 'media', 'baixa', 'nenhuma')
                  and case when o.x ->> 'oferta_id' = p_oferta ->> 'id'
                           then o.x -> 'versao_oferta' = p_oferta -> 'version'
                           else o.x -> 'versao_oferta' = p_catalogo #> array[o.x ->> 'oferta_id', 'version'] end) as y)
  ) end
  from (select public.ob_cx_site_motivo_legivel(p_decisao #>> '{bom_alvo,motivo}') as motivo,
               public.ob_cx_confianca_legivel(p_decisao #>> '{bom_alvo,confianca}') as conf) as b,
       (select nullif(regexp_replace(lower(substring(coalesce(p_url_lida, '') from '^[A-Za-z][A-Za-z0-9+.-]*://([^/:?#]+)')),
                                     '^www\.', ''), '') as host) as h
$$;

create or replace function public.ob_cx_porte_planilha(p_range text, p_count integer, p_mercado text, p_oferta jsonb)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_oferta -> 'porte_minimo') is distinct from 'object' then public.ob_cx_porte(p_range, p_count)
    else concat_ws(' - ',
      case when nullif(btrim(p_range), '') is not null and p_count is not null
           then btrim(p_range) || ' funcionários (' || p_count || ' pessoas no LinkedIn)'
           else public.ob_cx_porte(p_range, p_count) end,
      case
        when m.minimo is null then
          'a oferta não pede porte mínimo' || coalesce(' para ' || public.ob_cx_pais_legivel(p_mercado), '')
        else
          case public.ob_cx_porte_alcanca(p_range, p_count, m.minimo)
            when 'sim' then 'alcança o mínimo de '
            when 'nao' then 'abaixo do mínimo de '
            else 'não dá para saber se alcança o mínimo de ' end
          || m.minimo || ' funcionários'
          || coalesce(' (' || public.ob_cx_pais_legivel(p_mercado) || ')', ' (mercado fora da oferta ou desconhecido: vale o menor mínimo)')
      end)
  end
  from (select public.ob_cx_porte_minimo(p_mercado, p_oferta) as minimo) as m
$$;

revoke all on function public.ob_cx_site_celulas(jsonb, jsonb, jsonb, jsonb, text, boolean) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_porte_planilha(text, integer, text, jsonb) from public, anon, authenticated, service_role;
