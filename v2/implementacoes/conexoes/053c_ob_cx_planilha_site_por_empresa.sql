-- =============================================================================
-- 053c_ob_cx_planilha_site_por_empresa.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 7.0 (prd-site-empresa-e-ofertas) - fatia c: as colunas do site e o Porte
-- calculados UMA vez por EMPRESA, nao por pessoa
--
-- Medido depois da 053/053b (rodada sintetica de 285 pessoas em 50 empresas com site lido e deep, tudo desfeito no fim): a
-- planilha da revisao 2 levou 1.385 ms na ida e 1.547 ms na volta (dry_run) - ~4,8 ms por linha, 20 vezes o custo de antes
-- (a 6.0 da feature original mediu 66 ms para a rodada inteira de 811). O custo nao e o tamanho do jsonb (testado: copias ja
-- descomprimidas mudam pouco), e a montagem do executor a cada chamada das funcoes SQL que nao podem ser "inline" (todas tem
-- search_path fixo, regra da 006): por chamada, ob_cx_mercado_da_empresa ~850 us, ob_cx_porte_planilha ~540 us,
-- ob_cx_site_celulas ~400 us. Por pessoa, isso passaria do statement_timeout de 8 s do authenticator perto de 1.600 linhas
-- (o achado da 6.0 da feature original, de volta por outro caminho).
-- Tudo o que a 053 calcula por linha depende SO da empresa (o porte: faixa, contagem, sede, paises do site e a oferta da
-- rodada; as seis colunas: a leitura do site, a oferta da rodada e o catalogo). Esta fatia calcula esses valores numa CTE
-- materializada com UMA linha por empresa da rodada e liga cada pessoa a linha da empresa dela. As regras e os textos nao
-- mudam: as mesmas funcoes (ob_cx_porte_planilha, ob_cx_mercado_da_empresa, ob_cx_site_celulas), com os mesmos argumentos.
-- Funcao viva que muda: ob_cx_review_row_values (guarda de md5: o corpo da 053). So leitura.
-- =============================================================================

do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_review_row_values(uuid)'::regprocedure) <> 'd977f4586e208028086ef1211312fab3' then
    raise exception 'corpo_inesperado: ob_cx_review_row_values nao e o da 053 - nada aplicado';
  end if;
end
$guarda$;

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
           'concorrente',       em.cel ->> 'concorrente',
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
  'Os valores da planilha da revisao (023b + 053 + 053c): as colunas de antes, as seis do site (so leitura - a edge nao as '
  'devolve ao banco na volta), o Porte com o porte_alcanca e a confianca no Motivo do concorrente; o porte e as colunas do site '
  'calculados uma vez por empresa (053c).';
