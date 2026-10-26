-- =============================================================================
-- 055_ob_cx_revisao2_trechos.sql
-- Catalogo de ofertas e leitura do site das empresas  |  Tarefa 8.0 (prd-site-empresa-e-ofertas) - os trechos do site na revisao 2
--
-- Herdado do review da 6.0 (M2, 06_task_review.md; 08_task.md): a revisao 2 mostra ao dono, AO LADO de cada mensagem, o
-- trecho do site da empresa que a mensagem pode citar - o portao humano do lastro da copy. A copy so pode afirmar sobre a
-- empresa o que esta num trecho de `setor`/`vende`/`publico` da decisao da home ou de um gancho do aprofundamento
-- (`paraCopy` da ob-cx-ai v9; decisao 18); o juiz confere, mas a edge nao guarda o par afirmacao x trecho. Com a coluna, o
-- dono le a mensagem e, do lado, os trechos que ela podia usar (com o endereco da pagina e a data da leitura) e confere a
-- afirmacao e a DATA ("lancamos em 2021" lido hoje nao e novidade).
--
--   ob_cx_tem_pessoa(text)              - a MESMA regra do `temPessoa` da ob-cx-ai (cargo + Nome Sobrenome no trecho): trecho
--                                         com nome de pessoa nunca e lastro da copy, e nao vai a planilha. Paridade TS x SQL
--                                         nos mesmos casos: suite 055 (caso 01) e Node 028 (caso 15).
--   ob_cx_site_trechos_celula(jsonb, timestamptz) - a celula: os trechos de setor, vende, publico e dos ganchos, na ordem, sem
--                                         repetir e sem trecho com nome de pessoa, cada um com o endereco da pagina; no topo a
--                                         data em que o site foi lido. Sem trecho: NULL (celula vazia = a mensagem nao tinha o
--                                         que citar do site).
--   ob_cx_review_row_values             - VIVA (guarda de md5 = o corpo da 053e): a chave nova `trechos_site`, calculada UMA
--                                         vez por empresa (a CTE de empresas) e SO com a rodada em `copy`/`revisao2` - a planilha
--                                         da revisao 1 nao paga a conta. O objeto do site e o do `ob_cx_site_da_pessoa` (051), o
--                                         mesmo que a copy recebe.
-- A coluna e SO DE LEITURA (edge ob-cx-sheet v7): a volta a reconhece e nao a manda ao banco - os applies nao mudam.
-- Prova reversa: desfazer as 3 trocas no corpo publicado devolve o md5 de antes (561054224e8055d55fb6cc8748a2159e).
-- Nenhum objeto removido; nenhuma funcao fora do prefixo ob_cx_ muda.
-- =============================================================================

do $guarda$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cx_review_row_values(uuid)'::regprocedure) <> '561054224e8055d55fb6cc8748a2159e' then
    raise exception 'corpo_inesperado: ob_cx_review_row_values nao e o da 053e - nada aplicado';
  end if;
end
$guarda$;

-- 1) a regra do nome de pessoa no trecho - a do temPessoa da ob-cx-ai (CARGO_PESSOA + Nome Sobrenome), em ARE do Postgres
create or replace function public.ob_cx_tem_pessoa(p text)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select coalesce(
    p ~* '(^|[^[:alpha:]])(ceo|cto|cfo|coo|cio|cmo|presidente|fundador[a]?|fundad[ao]|co-?founder|founder|s[oó]ci[oa]s?|diretor[a]?|director|gerente|head|chairman|vp|dra?\.|sra?\.)(?![[:alpha:]])'
    and p ~ '[[:upper:]][[:lower:]]+\s+(?:(?:d[aeo]s?|e)\s+)?[[:upper:]][[:lower:]]+',
    false)
$$;

comment on function public.ob_cx_tem_pessoa(text) is
  'Trecho com cargo + Nome Sobrenome (a regra do temPessoa da ob-cx-ai v9, paridade nas suites 055/028): nunca lastro da copy, '
  'nunca na planilha. 055.';

-- 2) a celula dos trechos
create or replace function public.ob_cx_site_trechos_celula(p_site jsonb, p_lido_em timestamptz)
returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_linhas text[] := '{}';
  v_vistos text[] := '{}';
  v_t      text;
  v_u      text;
  r        record;
begin
  if jsonb_typeof(p_site) is distinct from 'object' then
    return null;
  end if;
  for r in
    select x.e
      from (select p_site -> 'setor' as e, 1::bigint as o
            union all select p_site -> 'vende', 2
            union all select p_site -> 'publico', 3
            union all select g.e, 3 + g.o
                        from jsonb_array_elements(case when jsonb_typeof(p_site -> 'ganchos') = 'array'
                                                       then p_site -> 'ganchos' else '[]'::jsonb end)
                             with ordinality as g(e, o)) x
     order by x.o
  loop
    continue when jsonb_typeof(r.e) is distinct from 'object';
    v_t := btrim(coalesce(r.e ->> 'trecho', ''));
    continue when v_t = '' or v_t = any (v_vistos) or public.ob_cx_tem_pessoa(v_t);
    v_vistos := v_vistos || v_t;
    v_u := nullif(btrim(coalesce(r.e ->> 'url', '')), '');
    v_linhas := v_linhas || ('• "' || v_t || '"' || coalesce(' (' || v_u || ')', ''));
  end loop;
  if cardinality(v_linhas) = 0 then
    return null;
  end if;
  return 'Do site da empresa, lido em '
         || coalesce(to_char(p_lido_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY'), 'data desconhecida') || ':'
         || chr(10) || array_to_string(v_linhas, chr(10));
end;
$$;

comment on function public.ob_cx_site_trechos_celula(jsonb, timestamptz) is
  'A celula "Trechos do site (para conferir a mensagem)" da revisao 2: os trechos de setor, vende, publico e dos ganchos do objeto '
  'do site (ob_cx_site_da_pessoa), na ordem, sem repetir e sem nome de pessoa, cada um com o endereco da pagina, e a data da '
  'leitura no topo. Sem trecho: NULL. 055.';

-- 3) a planilha: a chave trechos_site, uma vez por empresa, so na revisao 2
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
           public.ob_cx_site_celulas(st.decisao, st.resumo, r.offer_snapshot, cat.j, st.url_lida, st.redireciona_outro_dominio) as cel,
           -- 055 (8.0): os trechos do site que a mensagem pode citar - so para a planilha da revisao 2 (rodada em copy/revisao2)
           case when r.phase in ('copy', 'revisao2')
                then public.ob_cx_site_trechos_celula(public.ob_cx_site_da_pessoa(c.company_slug, r.offer_snapshot), st.lido_em) end as trechos
      from (select distinct p.company_slug
              from public.ob_cx_round_items it
              join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
             where it.round_id = p_round_id and p.company_slug is not null) e
      join public.ob_cx_companies c on c.company_slug = e.company_slug
      join public.ob_cx_rounds r on r.id = p_round_id
      cross join cat
      left join lateral (select s.decisao, s.resumo, s.url_lida, s.redireciona_outro_dominio, s.lido_em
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
           'trechos_site',      em.trechos,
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
  'Os valores da planilha da revisao (023b + 053 + 053c + 053e + 055): as colunas de antes, as seis do site (so leitura - a edge nao '
  'as devolve ao banco na volta, nem o Porte), o Porte com o porte_alcanca, a confianca no Motivo do concorrente (na lista de quem '
  'saiu, a coluna Concorrente sem confianca) e, com a rodada em copy/revisao2, os trechos do site que a mensagem pode citar '
  '(trechos_site, so leitura); o porte, as colunas e os trechos do site calculados uma vez por empresa.';

-- 4) blindagem: as duas novas sao ajudantes puros (o dono roda a planilha); fechadas para todos os papeis
revoke all on function public.ob_cx_tem_pessoa(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_trechos_celula(jsonb, timestamptz) from public, anon, authenticated, service_role;
