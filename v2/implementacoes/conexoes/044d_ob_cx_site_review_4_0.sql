-- =============================================================================
-- 044d_ob_cx_site_review_4_0.sql  -  migration ob_cx_site_v4d_review (o tratamento do review da tarefa 4.0 de
-- prd-site-empresa-e-ofertas; 04_task_review.md, secao "Tratamento")
--
--   M2  ob_cx_site_kick v3: SEM trabalho (has_work falso), a edge ainda e chamada quando ob_cx_site_purga_lista(1) nao
--       esta vazia - com {"action": "poll", "purga": true}: a edge toma so o lease do worker, purga, solta e NAO encadeia
--       (o relogio da purga e o cron da 5.0, que chama este kick). O has_work NAO muda (a mesma regra da claim; a triagem
--       da 5.0 espera por ele e nao pode ficar presa a uma purga). Com trabalho, o corpo e a chamada sao os de antes.
--   m1  ob_cx_site_resumo_erro v2: descartados aceita a chave aderencias (a aderencia que o modelo deu e a conferencia
--       da edge tirou), OPCIONAL - os 5 resumos gravados antes dela continuam validos. Inteiro 0-99999, como as outras.
--   m2  ob_cx_site_url_de_equipe v2: a pagina de equipe ficou mais larga - governanca, conselho, corpo clinico, medicos,
--       advogados, professores, colaboradores, especialistas, staff, administracao, directors, executives... (o MESMO
--       texto da EQUIPE da edge v9; a 043 confere). O falso positivo de produto (/time-tracking, /people-analytics) e
--       aceito de proposito: nao ler uma pagina nunca e o erro caro. "quem-somos" e "sobre" continuam lidos.
--       ⚠ Um resumo gravado ANTES (Sisprime, 21/10) cita /governanca: o CHECK nao revalida linha existente; a leitura e
--       invalidada pelo ob_cx_site_reler e o Markdown dela sai na purga (registrado no INTEGRACAO-site-4-0.md).
-- So CREATE OR REPLACE de funcoes do prefixo ob_cx_site_ (as assinaturas, os donos e os GRANTs ficam). Sem DROP nem
-- TRUNCATE. Nada vivo muda: nenhum cron chama o kick ainda (e da 5.0).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) A pagina de equipe (m2)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_url_de_equipe(p_url text)
returns boolean
language sql
immutable
parallel safe
set search_path = ''
as $$
  select lower(regexp_replace(coalesce(p_url, ''), '^[a-z][a-z0-9+.-]*://[^/?#]*', '', 'i'))
         ~ '(^|/)(nossa-|nosso-|nossas-|nossos-|our-|meet-the-|the-)?(equipe|time|team|lideran(c|ç|%c3%a7)a|leadership|diretoria|directors|board|conselhos?|governan(c|ç|%c3%a7)a|governance|executiv(o|os|es)|management|administra(c|ç|%c3%a7)(a|ã|%c3%a3)o|people|pessoas|colaboradores|staff|s(o|ó|%c3%b3)cios|founders|fundadores|corpo-cl(i|í|%c3%ad)nico|m(e|é|%c3%a9)dicos|doctors|physicians|advogados|lawyers|attorneys|professores|faculty|especialistas|experts)(/|$|[-_.])'
$$;

comment on function public.ob_cx_site_url_de_equipe(text) is
  'Verdadeiro quando o caminho da URL e de pagina de equipe/lideranca/socios/governanca/conselho/corpo clinico (044d): a '
  'edge nao le essas paginas e o validador do resumo recusa uma URL delas - nome de pessoa nunca vira contato. O falso '
  'positivo de produto (/time-tracking) e aceito.';

-- -----------------------------------------------------------------------------
-- 2) O validador do resumo (m1: descartados.aderencias)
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

  -- os contadores do que a conferencia descartou (044d, m1 do review da 4.0: + aderencias - a aderencia que o modelo deu e
  -- a conferencia tirou; opcional, os resumos gravados antes dela nao a tem)
  v_e := p_resumo -> 'descartados';
  if jsonb_typeof(v_e) is distinct from 'object' then
    return 'descartados_invalido';
  end if;
  if coalesce((select array_agg(k order by k) from jsonb_object_keys(v_e) k), '{}'::text[])
       not in (array['evidencias','ganchos'], array['aderencias','evidencias','ganchos'])
     or exists (select 1 from jsonb_each(v_e) d
                 where jsonb_typeof(d.value) is distinct from 'number' or (d.value #>> '{}') !~ '^[0-9]{1,5}$') then
    return 'descartados_invalido';
  end if;
  return null;
end;
$$;

comment on function public.ob_cx_site_resumo_erro(jsonb) is
  'Validador do resumo do aprofundamento (RF-16; 044b, v2 na 044d): o PRIMEIRO problema como codigo (nunca o valor), ou '
  'NULL. {versao 1, ofertas[{oferta_id, versao_oferta, aderencia, motivo, evidencias[{trecho, url}]}], ganchos[{fato, '
  'trecho, url}] (<= 5), paginas[{url, nivel}] (1-20), descartados{evidencias, ganchos[, aderencias]}}: chaves fechadas, '
  'aderencia so com motivo e evidencia, trecho 8-300, URL http(s) de pagina lida, nenhuma pagina de equipe.';

-- -----------------------------------------------------------------------------
-- 3) O kick (M2): sem trabalho, chama a edge so para purgar
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_kick(p_secret_name text default 'LI_PUSH_SECRET')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_secret text;
  v_req    bigint;
  v_purga  boolean := false;
begin
  -- So o segredo da propria edge (ou um nome de teste que NAO existe): este parametro nao pode virar um jeito de
  -- mandar outro segredo do Vault num header.
  if p_secret_name is distinct from 'LI_PUSH_SECRET' and coalesce(p_secret_name, '') !~ '^t040-ausente-' then
    raise exception 'segredo_invalido: a leitura do site so usa o LI_PUSH_SECRET' using errcode = '22023';
  end if;

  if not public.ob_cx_site_has_work() then
    -- M2 do review da 4.0: sem trabalho, a edge ainda e chamada quando ha Markdown a purgar (vencido, invalidado, de
    -- empresa sem cache) - o has_work fica como esta (a mesma regra da claim; a triagem da 5.0 espera por ele)
    if coalesce(cardinality(public.ob_cx_site_purga_lista(1)), 0) = 0 then
      return jsonb_build_object('chamado', false, 'motivo', 'sem_trabalho');
    end if;
    v_purga := true;
  end if;
  -- m3: um worker por vez - com o lease do worker valido, quem esta trabalhando chama o kick ao terminar
  if exists (select 1 from public.ob_cx_site_worker where lease_ate > now()) then
    return jsonb_build_object('chamado', false, 'motivo', 'worker_em_voo');
  end if;

  begin
    select decrypted_secret into v_secret from vault.decrypted_secrets where name = p_secret_name limit 1;
  exception when others then
    raise exception 'secret_lookup_failed: a leitura do Vault falhou (%) - transitorio, o proximo ciclo tenta de novo', sqlstate
      using errcode = '22023';
  end;
  if coalesce(v_secret, '') = '' then
    raise exception 'secret_ausente: % nao esta no Vault - cadastrar (configuracao)', p_secret_name using errcode = '22023';
  end if;

  select net.http_post(
           url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-site',
           headers := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
           body := case when v_purga then '{"action": "poll", "purga": true}' else '{"action": "poll"}' end::jsonb,
           timeout_milliseconds := 150000)
    into v_req;
  return jsonb_build_object('chamado', true, 'request_id', v_req)
         || case when v_purga then '{"purga": true}'::jsonb else '{}'::jsonb end;
end;
$$;

comment on function public.ob_cx_site_kick(text) is
  'Chama a edge ob-cx-site (net.http_post, LI_PUSH_SECRET do Vault) quando ha trabalho (has_work) e o lease do worker esta '
  'livre - ou, sem trabalho, quando ha Markdown a purgar (ob_cx_site_purga_lista; a edge recebe purga: true, so purga e '
  'nao encadeia). v3 na 044d (M2 do review da 4.0). Sem cron ate a 5.0.';

-- -----------------------------------------------------------------------------
-- 4) Blindagem (a de antes, repetida: CREATE OR REPLACE mantem o ACL; a 006, a 040/36 e a 044/11 conferem)
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_site_url_de_equipe(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_resumo_erro(jsonb) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_kick(text) from public, anon, authenticated;
grant execute on function public.ob_cx_site_kick(text) to service_role;
