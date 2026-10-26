-- =============================================================================
-- 044b_ob_cx_site_resumo.sql  -  migration ob_cx_site_v4b_resumo (tarefa 4.0 de prd-site-empresa-e-ofertas)
--
-- O que a 4.0 herdou do review da 2.0 (02_task_review.md, Tratamento) e faz aqui, no banco:
--   m7  o VALIDADOR do resumo (RF-16): ob_cx_site_resumo_erro(jsonb) -> o primeiro problema como codigo (nunca o
--       valor) ou NULL, e ob_cx_site_resumo_ok(jsonb); imutaveis, chamados pelo apply (044c) E por um CHECK novo. Chaves
--       fechadas em todos os niveis (resumo, oferta, evidencia, gancho, pagina), trecho 8-300, URL http(s) <= 500,
--       gancho SO com URL - e uma URL de pagina LIDA (paginas[]) -, aderencia so com lastro (motivo + evidencia), e
--       nenhuma URL de pagina de EQUIPE (ob_cx_site_url_de_equipe): "nome de pessoa de pagina de equipe nunca vira
--       contato" - a edge nunca le essas paginas, e o banco recusa um resumo que as cite.
--   m2  a PURGA por empresa: ob_cx_site_purga_lista() lista o bucket cx-sites por pasta de empresa e devolve TODO objeto
--       que nao e o Markdown da leitura atual e valida daquela empresa (storage_prefix do cache, com resumo e valido_ate
--       no futuro) - inclusive o prefixo antigo que a releitura da home zerou, e o objeto sem registro nenhum. A edge
--       apaga pela API do Storage (o banco nao apaga objeto). Criterio: nenhum objeto no bucket sem o registro.
--   O prefixo do Markdown e <company_slug>/<lido_em>/ (ob_cx_site_prefixo: lido_em em UTC, ate o milissegundo - o
--       mesmo carimbo que a edge calcula do site.lido_em da claim, conferido nas duas suites); um CHECK novo amarra
--       storage_prefix a um resumo e a leitura (nenhum prefixo de outra leitura). Na CHAVE do Storage o "%" do slug vira
--       "!" (ob_cx_site_chave): o Storage nao aceita "%" (22 das 482 empresas da rede tem slug com "%", a Sicoob
--       Crediceripa entre elas).
-- Aditiva: funcoes novas e dois CHECKs novos (add constraint) - hoje nenhuma linha de ob_cx_sites tem resumo nem
-- storage_prefix (o deep nunca rodou), entao a validacao das linhas existentes passa. Sem DROP nem TRUNCATE.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Pagina de equipe, o carimbo e a chave do Storage
-- -----------------------------------------------------------------------------
-- A MESMA expressao da edge (EQUIPE, no caminho decodificado e em minusculas; aqui o caminho pode vir codificado, dai
-- as formas %c3%a7/%c3%b3). A 043 confere que a edge usa este texto.
create or replace function public.ob_cx_site_url_de_equipe(p_url text)
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select lower(regexp_replace(coalesce(p_url, ''), '^[a-z][a-z0-9+.-]*://[^/?#]*', '', 'i'))
         ~ '(^|/)(nossa-|nosso-|our-|meet-the-|the-)?(equipe|time|team|lideran(c|ç|%c3%a7)a|leadership|diretoria|board|executivos?|management|people|pessoas|s(o|ó|%c3%b3)cios|founders|fundadores)(/|$|[-_.])'
$$;

comment on function public.ob_cx_site_url_de_equipe(text) is
  'Verdadeiro quando o caminho da URL e de pagina de equipe/lideranca/socios (044b): a edge nao le essas paginas e o '
  'validador do resumo recusa uma URL delas - nome de pessoa de pagina de equipe nunca vira contato.';

create or replace function public.ob_cx_site_prefixo(p_company_slug text, p_lido_em timestamptz)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select p_company_slug || '/' || to_char(p_lido_em at time zone 'UTC', 'YYYYMMDD"T"HH24MISSMS"Z"') || '/'
$$;

comment on function public.ob_cx_site_prefixo(text, timestamptz) is
  'O prefixo do Markdown de uma leitura no bucket cx-sites: <company_slug>/<lido_em em UTC, AAAAMMDDTHHMMSSmmmZ>/ (044b). '
  'A edge calcula o mesmo do site.lido_em da claim; o apply (044c) e o CHECK ob_cx_sites_storage_prefix_leitura_check '
  'exigem este valor.';

create or replace function public.ob_cx_site_chave(p_caminho text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select replace(p_caminho, '%', '!')
$$;

comment on function public.ob_cx_site_chave(text) is
  'A chave do Storage de um caminho do cache (044b): o "%" do slug vira "!" (o Storage nao aceita "%"; nenhum slug tem "!").';

-- -----------------------------------------------------------------------------
-- 2) O validador do resumo (RF-16; m7 do review da 2.0)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_resumo_erro(p_resumo jsonb)
returns text
language plpgsql
immutable
parallel safe
set search_path = ''
as $$
declare
  c_chaves constant text[] := array['descartados','ganchos','ofertas','paginas','versao'];
  v_k    text;
  v_e    jsonb;
  v_ev   jsonb;
  v_urls text[] := '{}';
begin
  if p_resumo is null or jsonb_typeof(p_resumo) <> 'object' then
    return 'resumo_nao_e_objeto';
  end if;
  select min(k) into v_k from jsonb_object_keys(p_resumo) k where k <> all (c_chaves);
  if v_k is not null then
    return 'chave_desconhecida:' || left(v_k, 40);
  end if;
  select min(k) into v_k from unnest(c_chaves) k where not (p_resumo ? k);
  if v_k is not null then
    return 'chave_faltando:' || v_k;
  end if;
  if p_resumo -> 'versao' is distinct from '1'::jsonb then
    return 'versao_invalida';
  end if;

  -- as paginas lidas (o indice + 1 e o <n>.md no Storage): 1 a 20, {url, nivel 1-4}, sem repetir, nunca de equipe
  v_e := p_resumo -> 'paginas';
  if jsonb_typeof(v_e) is distinct from 'array' or jsonb_array_length(v_e) not between 1 and 20 then
    return 'paginas_invalida';
  end if;
  for v_ev in select x from jsonb_array_elements(v_e) as t(x) loop
    if jsonb_typeof(v_ev) is distinct from 'object'
       or (select array_agg(k order by k) from jsonb_object_keys(v_ev) k) is distinct from array['nivel','url']
       or jsonb_typeof(v_ev -> 'nivel') is distinct from 'number' or (v_ev ->> 'nivel') !~ '^[1-4]$' then
      return 'pagina_invalida';
    end if;
    if jsonb_typeof(v_ev -> 'url') is distinct from 'string'
       or (v_ev ->> 'url') !~* '^https?://[^\s]+$' or char_length(v_ev ->> 'url') > 500 then
      return 'url_invalida';
    end if;
    if public.ob_cx_site_url_de_equipe(v_ev ->> 'url') then
      return 'pagina_de_equipe';
    end if;
    v_urls := v_urls || (v_ev ->> 'url');
  end loop;
  if (select count(distinct u) from unnest(v_urls) u) <> cardinality(v_urls) then
    return 'pagina_repetida';
  end if;

  -- uma linha por oferta ativa: {oferta_id, versao_oferta, aderencia, motivo, evidencias}; aderencia so com lastro
  v_e := p_resumo -> 'ofertas';
  if jsonb_typeof(v_e) is distinct from 'array' or jsonb_array_length(v_e) not between 1 and 20 then
    return 'ofertas_invalida';
  end if;
  for v_ev in select x from jsonb_array_elements(v_e) as t(x) loop
    if jsonb_typeof(v_ev) is distinct from 'object'
       or (select array_agg(k order by k) from jsonb_object_keys(v_ev) k)
          is distinct from array['aderencia','evidencias','motivo','oferta_id','versao_oferta'] then
      return 'oferta_invalida';
    end if;
    if jsonb_typeof(v_ev -> 'oferta_id') is distinct from 'string' or (v_ev ->> 'oferta_id') !~ '^[a-z0-9-]{1,60}$' then
      return 'oferta_id_invalido';
    end if;
    if jsonb_typeof(v_ev -> 'versao_oferta') is distinct from 'number' or (v_ev ->> 'versao_oferta') !~ '^[1-9][0-9]{0,5}$' then
      return 'versao_oferta_invalida';
    end if;
    if jsonb_typeof(v_ev -> 'aderencia') <> 'null'
       and (jsonb_typeof(v_ev -> 'aderencia') <> 'string' or (v_ev ->> 'aderencia') not in ('alta','media','baixa','nenhuma')) then
      return 'aderencia_invalida';
    end if;
    if jsonb_typeof(v_ev -> 'motivo') <> 'null'
       and (jsonb_typeof(v_ev -> 'motivo') <> 'string' or char_length(btrim(v_ev ->> 'motivo')) not between 1 and 240) then
      return 'motivo_invalido';
    end if;
    if jsonb_typeof(v_ev -> 'evidencias') is distinct from 'array' or jsonb_array_length(v_ev -> 'evidencias') > 3 then
      return 'evidencias_invalida';
    end if;
    if exists (select 1 from jsonb_array_elements(v_ev -> 'evidencias') as t(x)
                where jsonb_typeof(t.x) <> 'object'
                   or (select array_agg(k order by k) from jsonb_object_keys(t.x) k) is distinct from array['trecho','url']) then
      return 'evidencia_invalida';
    end if;
    if jsonb_typeof(v_ev -> 'aderencia') = 'null' then
      if jsonb_typeof(v_ev -> 'motivo') <> 'null' or jsonb_array_length(v_ev -> 'evidencias') > 0 then
        return 'lastro_sem_aderencia';
      end if;
    elsif jsonb_typeof(v_ev -> 'motivo') = 'null' or jsonb_array_length(v_ev -> 'evidencias') = 0 then
      return 'aderencia_sem_lastro';
    end if;
  end loop;
  if (select count(distinct x ->> 'oferta_id') from jsonb_array_elements(v_e) as t(x)) <> jsonb_array_length(v_e) then
    return 'oferta_repetida';
  end if;

  -- os ganchos: no maximo 5, {fato, trecho, url} - o gancho sem URL nao existe
  v_e := p_resumo -> 'ganchos';
  if jsonb_typeof(v_e) is distinct from 'array' or jsonb_array_length(v_e) > 5 then
    return 'ganchos_invalida';
  end if;
  for v_ev in select x from jsonb_array_elements(v_e) as t(x) loop
    if jsonb_typeof(v_ev) is distinct from 'object'
       or (select array_agg(k order by k) from jsonb_object_keys(v_ev) k) is distinct from array['fato','trecho','url'] then
      return 'gancho_invalido';
    end if;
    if jsonb_typeof(v_ev -> 'fato') is distinct from 'string' or char_length(btrim(v_ev ->> 'fato')) not between 10 and 200 then
      return 'fato_invalido';
    end if;
  end loop;

  -- TODA evidencia (das ofertas e dos ganchos): trecho 8-300, URL http(s) <= 500 e de uma pagina LIDA
  for v_ev in
    select g.x from jsonb_array_elements(p_resumo -> 'ganchos') as g(x)
    union all
    select e.x from jsonb_array_elements(p_resumo -> 'ofertas') as o(x), jsonb_array_elements(o.x -> 'evidencias') as e(x)
  loop
    if jsonb_typeof(v_ev -> 'trecho') is distinct from 'string' or char_length(v_ev ->> 'trecho') not between 8 and 300 then
      return 'trecho_invalido';
    end if;
    if jsonb_typeof(v_ev -> 'url') is distinct from 'string'
       or (v_ev ->> 'url') !~* '^https?://[^\s]+$' or char_length(v_ev ->> 'url') > 500 then
      return 'url_invalida';
    end if;
    if (v_ev ->> 'url') <> all (v_urls) then
      return 'url_fora_das_paginas';
    end if;
  end loop;

  -- os contadores do que a conferencia descartou
  v_e := p_resumo -> 'descartados';
  if jsonb_typeof(v_e) is distinct from 'object'
     or (select array_agg(k order by k) from jsonb_object_keys(v_e) k) is distinct from array['evidencias','ganchos']
     or jsonb_typeof(v_e -> 'evidencias') is distinct from 'number' or (v_e ->> 'evidencias') !~ '^[0-9]{1,5}$'
     or jsonb_typeof(v_e -> 'ganchos') is distinct from 'number' or (v_e ->> 'ganchos') !~ '^[0-9]{1,5}$' then
    return 'descartados_invalido';
  end if;
  return null;
end;
$$;

comment on function public.ob_cx_site_resumo_erro(jsonb) is
  'Validador do resumo do aprofundamento (RF-16; 044b, m7 do review da 2.0): o PRIMEIRO problema como codigo (nunca o '
  'valor), ou NULL. {versao 1, ofertas[{oferta_id, versao_oferta, aderencia, motivo, evidencias[{trecho, url}]}], '
  'ganchos[{fato, trecho, url}] (<= 5), paginas[{url, nivel}] (1-20), descartados{evidencias, ganchos}}: chaves '
  'fechadas, aderencia so com motivo e evidencia, trecho 8-300, URL http(s) de pagina lida, nenhuma pagina de equipe.';

create or replace function public.ob_cx_site_resumo_ok(p_resumo jsonb)
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select public.ob_cx_site_resumo_erro(p_resumo) is null
$$;

comment on function public.ob_cx_site_resumo_ok(jsonb) is
  'O resumo passa no validador ob_cx_site_resumo_erro (044b) - o que o CHECK ob_cx_sites_resumo_conteudo_check chama.';

-- -----------------------------------------------------------------------------
-- 3) Os CHECKs novos (nomes que ordenam DEPOIS dos antigos: os CHECKs sao avaliados em ordem de nome)
-- -----------------------------------------------------------------------------
alter table public.ob_cx_sites
  add constraint ob_cx_sites_resumo_conteudo_check
    check (resumo is null or public.ob_cx_site_resumo_ok(resumo));

alter table public.ob_cx_sites
  add constraint ob_cx_sites_storage_prefix_leitura_check
    check (storage_prefix is null
           or (resumo is not null and storage_prefix = public.ob_cx_site_prefixo(company_slug, lido_em)));

-- -----------------------------------------------------------------------------
-- 4) A purga (m2 do review da 2.0): o que apagar do bucket cx-sites
-- -----------------------------------------------------------------------------
-- Por pasta de empresa (<chave do slug>/): fica SO o que esta sob o storage_prefix da leitura atual, com resumo e ainda
-- valida (valido_ate no futuro; a releitura e o ob_cx_site_reler a derrubam); todo o resto sai - o prefixo antigo, o
-- expirado, o de empresa sem linha no cache e o que subiu sem o apply gravar (edge que morreu no meio). So le; quem
-- apaga e a edge, pela API do Storage, no fim do poll e com o lease do worker (nenhum upload anda ao mesmo tempo).
create or replace function public.ob_cx_site_purga_lista(p_limite int default 1000)
returns text[]
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(x.name order by x.name), '{}'::text[])
    from (select o.name
            from storage.objects o
           where o.bucket_id = 'cx-sites'
             and not exists (
               select 1
                 from public.ob_cx_sites s
                where public.ob_cx_site_chave(s.company_slug) = split_part(o.name, '/', 1)
                  and s.storage_prefix is not null and s.resumo is not null and s.valido_ate > now()
                  and starts_with(o.name, public.ob_cx_site_chave(s.storage_prefix)))
           order by o.name
           limit greatest(1, least(coalesce(p_limite, 1000), 1000))) x
$$;

comment on function public.ob_cx_site_purga_lista(int) is
  'A purga do bucket cx-sites (044b, m2 do review da 2.0): por pasta de empresa, todo objeto que NAO esta sob o '
  'storage_prefix da leitura atual, com resumo e valida (ate 1.000 por chamada). So le; a edge ob-cx-site apaga pela API '
  'do Storage no fim do poll. Criterio: nenhum objeto no bucket sem o registro em ob_cx_sites.';

-- -----------------------------------------------------------------------------
-- 5) Blindagem (a guarda 006 e o caso 36 da 040 cobrem pelo prefixo)
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_site_url_de_equipe(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_prefixo(text, timestamptz) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_chave(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_resumo_erro(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_resumo_ok(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_purga_lista(int) from public, anon, authenticated;
grant execute on function public.ob_cx_site_purga_lista(int) to service_role;
