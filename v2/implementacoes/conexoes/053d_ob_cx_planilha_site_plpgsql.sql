-- =============================================================================
-- 053d_ob_cx_planilha_site_plpgsql.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 7.0 (prd-site-empresa-e-ofertas) - fatia d: as duas funcoes das celulas
-- em plpgsql (mesma regra, mesmo texto, mais baratas por chamada)
--
-- Depois da 053c (uma conta por EMPRESA), medido numa rodada sintetica de 1.000 pessoas em 600 empresas com site (tudo
-- desfeito no fim): ida 1.239 ms, volta 1.816 ms (revisao 1) e 2.465 ms (revisao 2). ~2 ms por empresa distinta - e ha conta
-- com 3.413 conexoes (li_first_connections), ~2.000 empresas numa rodada dela. O custo de ob_cx_site_celulas e
-- ob_cx_porte_planilha em SQL vem das chamadas ANINHADAS: cada chamada da funcao de fora monta o executor do corpo dela de
-- novo, e as funcoes SQL de dentro (legiveis, bom alvo final, porte minimo...) sao preparadas outra vez a cada chamada. Em
-- plpgsql as expressoes ficam preparadas na transacao. Medido na mesma rodada, na mesma transacao: row_values 1.253 ms (SQL)
-- -> 785 ms (plpgsql), com o md5 das 1.000 linhas IGUAL (66d809db...). O resto e ob_cx_mercado_da_empresa (~850 us por
-- empresa), que e do ob_cx_pessoa e fica como esta (mudar o mercado e mudar o que a nota ve).
-- So as duas funcoes puras da 053/053b mudam de linguagem (guarda de md5: os corpos da 053b); immutable, search_path vazio,
-- so o postgres executa. So leitura.
-- =============================================================================

do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_site_celulas(jsonb,jsonb,jsonb,jsonb,text,boolean)'::regprocedure) <> '8b968d729f192fb6c7026d6b19601d69'
     or (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_porte_planilha(text,integer,text,jsonb)'::regprocedure) <> '0ae0c2544ec139c0e4d23380b211f396' then
    raise exception 'corpo_inesperado: ob_cx_site_celulas ou ob_cx_porte_planilha nao e o da 053b - nada aplicado';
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
  v_motivo text;
  v_conf   text;
  v_host   text;
  v_paises text;
  v_ofertas text;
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
  select string_agg(y.nome || ': ' || case y.ad when 'alta' then 'aderência alta' when 'media' then 'aderência média'
                                               when 'baixa' then 'aderência baixa' else 'não encaixa' end,
                    '; ' order by array_position(array['alta','media','baixa','nenhuma'], y.ad), y.nome)
    into v_ofertas
    from (select coalesce(case when o.x ->> 'oferta_id' = p_oferta ->> 'id' then p_oferta ->> 'name' end,
                          p_catalogo #>> array[o.x ->> 'oferta_id', 'name'], o.x ->> 'oferta_id') as nome,
                 o.x ->> 'aderencia' as ad
            from jsonb_array_elements(case when jsonb_typeof(p_resumo -> 'ofertas') = 'array' then p_resumo -> 'ofertas'
                                           else '[]'::jsonb end) as o(x)
           where o.x ->> 'aderencia' in ('alta', 'media', 'baixa', 'nenhuma')
             and case when o.x ->> 'oferta_id' = p_oferta ->> 'id'
                      then o.x -> 'versao_oferta' = p_oferta -> 'version'
                      else o.x -> 'versao_oferta' = p_catalogo #> array[o.x ->> 'oferta_id', 'version'] end) as y;
  return jsonb_build_object(
    'setor_site',
      nullif(concat_ws(' ', public.ob_cx_setor_legivel(p_decisao #>> '{setor,valor}'),
                       case when p_outro_dominio and v_host is not null then '(site lido em ' || v_host || ', outro domínio)' end), ''),
    'potencial_cliente',
      case p_decisao #>> '{potencial_cliente,valor}' when 'sim' then 'Sim' when 'nao' then 'Não' end,
    'concorrente',
      case p_decisao #>> '{concorrente,valor}'
        when 'sim' then 'Sim' || coalesce(' (confiança ' || v_conf || ')', '')
        when 'nao' then 'Não' end,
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

create or replace function public.ob_cx_porte_planilha(p_range text, p_count integer, p_mercado text, p_oferta jsonb)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_minimo integer;
  v_porte  text;
  v_pais   text;
begin
  if jsonb_typeof(p_oferta -> 'porte_minimo') is distinct from 'object' then
    return public.ob_cx_porte(p_range, p_count);
  end if;
  v_minimo := public.ob_cx_porte_minimo(p_mercado, p_oferta);
  v_pais := public.ob_cx_pais_legivel(p_mercado);
  v_porte := case when nullif(btrim(p_range), '') is not null and p_count is not null
                  then btrim(p_range) || ' funcionários (' || p_count || ' pessoas no LinkedIn)'
                  else public.ob_cx_porte(p_range, p_count) end;
  if v_minimo is null then
    return concat_ws(' - ', v_porte, 'a oferta não pede porte mínimo' || coalesce(' para ' || v_pais, ''));
  end if;
  return concat_ws(' - ', v_porte,
    case public.ob_cx_porte_alcanca(p_range, p_count, v_minimo)
      when 'sim' then 'alcança o mínimo de '
      when 'nao' then 'abaixo do mínimo de '
      else 'não dá para saber se alcança o mínimo de ' end
    || v_minimo || ' funcionários'
    || coalesce(' (' || v_pais || ')', ' (mercado fora da oferta ou desconhecido: vale o menor mínimo)'));
end;
$$;

revoke all on function public.ob_cx_site_celulas(jsonb, jsonb, jsonb, jsonb, text, boolean) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_porte_planilha(text, integer, text, jsonb) from public, anon, authenticated, service_role;
