-- =============================================================================
-- 049_ob_cx_pessoa_site.sql
-- Catalogo estruturado e site da empresa  |  Tarefa 6.0 (prd-site-empresa-e-ofertas), subtarefa 6.2
--
-- O QUE O MODELO VE DA EMPRESA passa a incluir a leitura do site (RF-18, RF-20). O dado do site entra pelo SQL (decisao 3
-- da techspec): a edge ob-cx-ai so muda a barreira. Mudancas:
--
--   * ob_cx_pessoa(p_account, p_public_identifier, p_oferta jsonb DEFAULT NULL) - a v1 (sem p_oferta) vira
--     ob_cx_pessoa_v1_obsoleta (rename + fechada para todos os papeis: o conector recusa remover funcao; apagar e gesto da
--     dona pelo SQL Editor). Com dois argumentos a chamada continua valendo (p_oferta nulo: sem "mercado" e sem a oferta no
--     site). O objeto e o de antes, com tres trocas em "empresa":
--       - "site" deixa de ser o endereco do cadastro (c.website) e passa a ser O OBJETO DA LEITURA (ob_cx_site_da_pessoa),
--         SO quando ha leitura valida com decisao (situacao lido, valido_ate no futuro, decisao versao 2). "Lido" sem
--         decisao, nao_e_o_site, sem_site, bloqueado, fora do ar, vencido ou invalidado = SEM "site" (nunca "nao" - 5.0);
--       - "mercado": o mercado da OFERTA em que a empresa esta, que escolhe o porte minimo (ob_cx_mercado_da_empresa);
--       - o resto (nome, industria, porte, sede) como antes.
--   * o objeto do site (ob_cx_site_da_pessoa), SO campos com evidencia conferida (herdado do review da 3.0, m8):
--       - "setor", "vende", "publico" da decisao, cada um {valor, trecho, url} - NUNCA paises, setor_regulado,
--         sinais_legado, ti_propria, potencial_cliente, concorrente nem idioma (o m8: "achado" nao e "mostra o valor");
--       - "bom_alvo": o bom alvo FINAL (ob_cx_site_bom_alvo_final, m6 do review da 4.0, decisao 14 da dona): home "sim", OU
--         deep com >= 1 oferta aderente (alta, media OU baixa; nenhuma e null nao contam); senao "nao" (so com o "nao" da
--         home); sem bom alvo na home e sem aderencia, ausente. O MOTIVO do bom alvo e um codigo da planilha, nao fato (M5
--         do review da 3.0): nao entra;
--       - "oferta": a aderencia do resumo a OFERTA DA RODADA, {aderencia, evidencias[{trecho, url}]}, so quando o resumo
--         tem a oferta com o oferta_id E a versao_oferta do offer_snapshot (m8 do review da 4.0). A oferta que nao casa
--         (ou que nao esta no resumo, ou "nao_da_para_saber") fica AUSENTE - "nao da para saber", nunca "nenhuma". O
--         MOTIVO da aderencia (texto que deduz) nao entra (review da 4.0);
--       - "ganchos": os do resumo, {fato, trecho, url}. O LASTRO e o TRECHO (M3 do review da 4.0): a edge v8 tira o "fato"
--         do corpus da barreira e do que o juiz ve; o redator da mensagem o recebe como SUGESTAO.
--   * o mercado da empresa (ob_cx_mercado_da_empresa; techspec, "offer_snapshot formato 2"): a sede do cadastro, quando o
--     pais dela (ob_cx_pais_da_sede, pela lista fechada ob_cx_mercados(): a ultima parte de hq_location) e um mercado da
--     oferta; senao, os paises da decisao do site que sao mercados da oferta - entre eles, o de MENOR porte minimo (falta de
--     dado nao pesa contra); senao, ausente (o prompt v2 manda usar o MENOR minimo da oferta). Os paises do site servem SO
--     para escolher o porte, nunca como fato. Sede fora dos mercados da oferta nao escolhe porte (cai nos paises do site,
--     depois no menor minimo) - ver as perguntas para a dona no INTEGRACAO-site-6-0.md.
--   * ob_cx_score_claim e ob_cx_copy_claim passam o offer_snapshot da rodada ao ob_cx_pessoa (uma linha cada; o resto do
--     corpo = o vivo, provado pela troca reversa: score 52d9232d... = 018/023a, copy 4050de1e... = 025b).
--
-- Nada fora do prefixo ob_cx_ e tocado. Sem dry_run proprio: so leitura (as duas claims ja tinham o seu).
-- =============================================================================

-- 1) o pais da sede, pela lista fechada de mercados (a ultima parte do hq_location: "Curitiba, Brazil" -> BR)
create or replace function public.ob_cx_pais_da_sede(p_sede text)
returns text
language sql
immutable
set search_path = ''
as $$
  select e.k
    from jsonb_each(public.ob_cx_mercados()) as e(k, v)
   where e.k = btrim(regexp_replace(coalesce(p_sede, ''), '^.*,', ''))
      or exists (select 1 from jsonb_array_elements_text(e.v) as n(nome)
                  where lower(n.nome) = lower(btrim(regexp_replace(coalesce(p_sede, ''), '^.*,', ''))))
   order by e.k
   limit 1
$$;

-- 2) o mercado da OFERTA em que a empresa esta (escolhe o porte minimo): sede -> paises do site (o de menor minimo) -> nulo
create or replace function public.ob_cx_mercado_da_empresa(p_sede text, p_decisao jsonb, p_oferta jsonb)
returns text
language sql
immutable
set search_path = ''
as $$
  with m as (
    select array(select jsonb_array_elements_text(p_oferta -> 'mercados')) as mercados
     where jsonb_typeof(p_oferta -> 'mercados') = 'array'
  )
  select coalesce(
           (select public.ob_cx_pais_da_sede(p_sede) where public.ob_cx_pais_da_sede(p_sede) = any (m.mercados)),
           (select x.valor
              from (select distinct t.p ->> 'valor' as valor
                      from jsonb_array_elements(case when jsonb_typeof(p_decisao -> 'paises') = 'array'
                                                     then p_decisao -> 'paises' else '[]'::jsonb end) as t(p)) x
             where x.valor = any (m.mercados)
             order by case when (p_oferta -> 'porte_minimo' ->> x.valor) ~ '^[0-9]{1,8}$'
                           then (p_oferta -> 'porte_minimo' ->> x.valor)::int else 0 end, x.valor
             limit 1))
    from m
$$;

-- 3) o bom alvo FINAL (m6 do review da 4.0; decisao 14 da dona: "aderente" inclui baixa) - o que a nota e a planilha (7.0)
--    consomem; o ob_cx_sites.decisao da home nao muda (e o registro da home)
create or replace function public.ob_cx_site_bom_alvo_final(p_decisao jsonb, p_resumo jsonb)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when jsonb_typeof(p_decisao) is distinct from 'object' then null
    when p_decisao #>> '{bom_alvo,valor}' = 'sim' then 'sim'
    when exists (select 1
                   from jsonb_array_elements(case when jsonb_typeof(p_resumo -> 'ofertas') = 'array'
                                                  then p_resumo -> 'ofertas' else '[]'::jsonb end) as o(x)
                  where o.x ->> 'aderencia' in ('alta', 'media', 'baixa')) then 'sim'
    when p_decisao #>> '{bom_alvo,valor}' = 'nao' then 'nao'
  end
$$;

-- 4) o objeto do site para a pessoa: so com leitura valida e decisao versao 2; so campos com evidencia; nada de motivo
create or replace function public.ob_cx_site_da_pessoa(p_company_slug text, p_oferta jsonb)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select nullif(jsonb_strip_nulls(jsonb_build_object(
           'setor',    case when jsonb_typeof(s.decisao -> 'setor') = 'object' then s.decisao -> 'setor' end,
           'vende',    case when jsonb_typeof(s.decisao -> 'vende') = 'object' then s.decisao -> 'vende' end,
           'publico',  case when jsonb_typeof(s.decisao -> 'publico') = 'object' then s.decisao -> 'publico' end,
           'bom_alvo', public.ob_cx_site_bom_alvo_final(s.decisao, s.resumo),
           'oferta',   (select jsonb_build_object('aderencia', o.x -> 'aderencia', 'evidencias', o.x -> 'evidencias')
                          from jsonb_array_elements(case when jsonb_typeof(s.resumo -> 'ofertas') = 'array'
                                                         then s.resumo -> 'ofertas' else '[]'::jsonb end) as o(x)
                         where o.x ->> 'oferta_id' = p_oferta ->> 'id'
                           and o.x -> 'versao_oferta' = p_oferta -> 'version'
                           and jsonb_typeof(o.x -> 'aderencia') = 'string'
                         limit 1),
           'ganchos',  case when jsonb_typeof(s.resumo -> 'ganchos') = 'array' and jsonb_array_length(s.resumo -> 'ganchos') > 0
                            then s.resumo -> 'ganchos' end)),
         '{}'::jsonb)
    from public.ob_cx_sites s
   where s.company_slug = p_company_slug
     and s.valido_ate > now() and s.situacao = 'lido'
     and jsonb_typeof(s.decisao) = 'object' and s.decisao -> 'versao' = '2'::jsonb
$$;

-- 5) ob_cx_pessoa com a oferta da rodada. A v1 sai por rename (com as duas, a chamada de 2 argumentos seria ambigua)
alter function public.ob_cx_pessoa(text, text) rename to ob_cx_pessoa_v1_obsoleta;
revoke all on function public.ob_cx_pessoa_v1_obsoleta(text, text) from public, anon, authenticated, service_role;
comment on function public.ob_cx_pessoa_v1_obsoleta(text, text) is
  'OBSOLETA (049, prd-site-empresa-e-ofertas 6.0): a v1 de ob_cx_pessoa, sem a oferta e sem o site. Fechada para todos os '
  'papeis; apagar e gesto da dona pelo SQL Editor (o conector recusa remover funcao).';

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
                              'nome',      c.name,
                              'industria', c.industry,
                              'porte',     public.ob_cx_porte(c.employee_count_range, c.employee_count),
                              'sede',      c.hq_location,
                              'mercado',   public.ob_cx_mercado_da_empresa(c.hq_location, d.decisao, p_oferta),
                              'site',      public.ob_cx_site_da_pessoa(c.company_slug, p_oferta))), '{}'::jsonb)))
    from (select p_public_identifier as pi) k
    left join public.ob_cx_network  n on n.unipile_account_id = p_account and n.public_identifier = k.pi
    left join public.ob_cx_profiles p on p.public_identifier = k.pi
    left join public.ob_cx_companies c on c.company_slug = p.company_slug
    left join lateral (select s.decisao from public.ob_cx_sites s
                        where s.company_slug = c.company_slug and s.valido_ate > now() and s.situacao = 'lido'
                          and jsonb_typeof(s.decisao) = 'object' and s.decisao -> 'versao' = '2'::jsonb) d on true;
$$;
comment on function public.ob_cx_pessoa(text, text, jsonb) is
  'O que o modelo ve de uma pessoa (049): o enriquecimento (sem nome, e-mail, post nem marcas) e, em empresa, o mercado da '
  'oferta (escolhe o porte minimo) e o objeto da leitura do site (so campos com evidencia; o lastro e o trecho). p_oferta = '
  'o offer_snapshot da rodada (casa a versao da oferta no resumo).';

-- 6) as duas claims passam a oferta da rodada (o resto do corpo = o vivo)
create or replace function public.ob_cx_score_claim(
  p_round_id uuid,
  p_limit    integer default 10,
  p_actor    text    default 'ob-cx-ai',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_lease constant interval := interval '5 minutes';
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_claim uuid;
  v_itens jsonb := '[]'::jsonb;
  v_a_pontuar int;
  v_em_voo int;
  v_hist jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem pontua' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 100 then
    raise exception 'limite_invalido: o lote e de 1 a 100 itens (veio %)', coalesce(p_limit::text, 'NULL') using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('triada','pontuada') then
    raise exception 'fase_invalida: a pontuacao roda com a rodada triada (esta em %)', v_round.phase using errcode = '22023';
  end if;

  select count(*), count(*) filter (where it.ai_claim_id is not null and it.ai_claimed_at > now() - c_lease)
    into v_a_pontuar, v_em_voo
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'listado';

  -- Historico de custo (todas as rodadas, ultimas 200 chamadas pagas): a projecao do dry_run.
  select jsonb_build_object('chamadas', count(*), 'custo_medio_usd', round(avg(h.custo), 8))
    into v_hist
    from (select coalesce(a.cost_usd_exato, a.cost_usd) as custo
            from public.ob_cx_ai_calls a
           where a.purpose = 'score' and a.resultado is not null
           order by a.created_at desc limit 200) h;

  if not p_dry_run and v_round.phase = 'triada' then
    v_claim := gen_random_uuid();
    with alvo as (
      select it.id
        from public.ob_cx_round_items it
       where it.round_id = p_round_id and it.status = 'listado'
         and (it.ai_claim_id is null or it.ai_claimed_at <= now() - c_lease)
       order by it.id
       limit p_limit
       for update skip locked
    ), marcado as (
      update public.ob_cx_round_items it
         set ai_claim_id = v_claim, ai_claimed_at = now()
        from alvo
       where it.id = alvo.id
      returning it.id, it.public_identifier
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'item_id',    m.id,
             'pessoa',     public.ob_cx_pessoa(v_round.unipile_account_id, m.public_identifier, v_round.offer_snapshot),
             'tentativas', (select count(*) from public.ob_cx_ai_calls a
                             where a.item_id = m.id and a.purpose = 'score'
                               and a.resultado in ('reprovado','sem_saida_util')
                               and coalesce(a.motivo, '') not in ('saida_cortada','juiz_indisponivel')))
             order by m.id), '[]'::jsonb)
      into v_itens
      from marcado m;
  end if;

  return jsonb_build_object(
    'dry_run',        p_dry_run,
    'round_id',       p_round_id,
    'fase',           v_round.phase,
    'claim_id',       v_claim,
    'itens',          v_itens,
    'a_pontuar',      v_a_pontuar,
    'em_voo',         v_em_voo,
    'disponiveis',    v_a_pontuar - v_em_voo,
    'tentativas_max', 3,
    'corte',          v_round.cut_score,
    'oferta',         v_round.offer_snapshot,
    'historico',      v_hist);
end;
$$;

create or replace function public.ob_cx_copy_claim(
  p_round_id uuid,
  p_limit    integer default 5,
  p_actor    text    default 'ob-cx-ai',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_lease constant interval := interval '5 minutes';
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_claim uuid;
  v_itens jsonb := '[]'::jsonb;
  v_a_escrever int;
  v_em_voo int;
  v_hist jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem escreve' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 50 then
    raise exception 'limite_invalido: o lote e de 1 a 50 itens (veio %)', coalesce(p_limit::text, 'NULL') using errcode = '22023';
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = p_round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  end if;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  -- em dry_run a rodada ainda pode estar em 'voz' (a skill pergunta o custo ANTES de comecar)
  if v_round.phase not in ('copy') and not (p_dry_run and v_round.phase = 'voz') then
    raise exception 'fase_invalida: o copy roda com a rodada em copy (esta em %)', v_round.phase using errcode = '22023';
  end if;

  select count(*), count(*) filter (where it.ai_claim_id is not null and it.ai_claimed_at > now() - c_lease)
    into v_a_escrever, v_em_voo
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'aprovado';

  select jsonb_build_object('chamadas', count(*), 'custo_medio_usd', round(avg(h.custo), 8))
    into v_hist
    from (select coalesce(a.cost_usd_exato, a.cost_usd) as custo
            from public.ob_cx_ai_calls a
           where a.purpose = 'copy' and a.resultado is not null
           order by a.created_at desc limit 200) h;

  if not p_dry_run then
    v_claim := gen_random_uuid();
    with alvo as (
      select it.id
        from public.ob_cx_round_items it
       where it.round_id = p_round_id and it.status = 'aprovado'
         and (it.ai_claim_id is null or it.ai_claimed_at <= now() - c_lease)
       order by it.id
       limit p_limit
       for update skip locked
    ), marcado as (
      update public.ob_cx_round_items it
         set ai_claim_id = v_claim, ai_claimed_at = now()
        from alvo
       where it.id = alvo.id
      returning it.id, it.public_identifier
    )
    select coalesce(jsonb_agg(jsonb_build_object(
             'item_id',          m.id,
             'pessoa',           public.ob_cx_pessoa(v_round.unipile_account_id, m.public_identifier, v_round.offer_snapshot),
             -- so o PRIMEIRO nome, e so para a edge encaixar no lugar de {{nome}} depois da barreira
             'primeiro_nome',    (select nullif(btrim(split_part(btrim(coalesce(n.first_name, '')), ' ', 1)), '')
                                    from public.ob_cx_network n
                                   where n.unipile_account_id = v_round.unipile_account_id
                                     and n.public_identifier = m.public_identifier),
             'conectados_desde', (select to_char(n.connected_at at time zone 'America/Sao_Paulo', 'YYYY-MM')
                                    from public.ob_cx_network n
                                   where n.unipile_account_id = v_round.unipile_account_id
                                     and n.public_identifier = m.public_identifier),
             'tentativas',       (select count(*) from public.ob_cx_ai_calls a
                                   where a.item_id = m.id and a.purpose = 'copy'
                                     and a.resultado in ('reprovado','sem_saida_util')
                                     and coalesce(a.motivo, '') not in ('saida_cortada','juiz_indisponivel')))
             order by m.id), '[]'::jsonb)
      into v_itens
      from marcado m;
  end if;

  return jsonb_build_object(
    'dry_run',           p_dry_run,
    'round_id',          p_round_id,
    'fase',              v_round.phase,
    'claim_id',          v_claim,
    'itens',             v_itens,
    'a_escrever',        v_a_escrever,
    'em_voo',            v_em_voo,
    'disponiveis',       v_a_escrever - v_em_voo,
    'tentativas_max',    3,
    'oferta',            v_round.offer_snapshot,
    'voz',               v_round.voice_snapshot,
    'idioma',            v_round.language,
    'toques',            v_round.copy_toques,
    'limite_caracteres', v_round.copy_char_limit,
    'historico',         v_hist);
end;
$$;

-- 7) privilegios: os ajudantes sao internos (so as funcoes do banco os chamam); ob_cx_pessoa como a v1 (service_role)
revoke all on function public.ob_cx_pais_da_sede(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_mercado_da_empresa(text, jsonb, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_bom_alvo_final(jsonb, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_da_pessoa(text, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_pessoa(text, text, jsonb) from public, anon, authenticated;
grant execute on function public.ob_cx_pessoa(text, text, jsonb) to service_role;
