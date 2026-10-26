-- =============================================================================
-- 045_ob_cx_site_etapa5.sql
-- Catalogo de ofertas e leitura do site das empresas  |  Tarefa 5.0, subtarefas 5.1, 5.2 e a regra da 5.4
-- (tasks/prd-site-empresa-e-ofertas/05_task.md)
--
-- A LIGACAO da leitura do site a etapa 5 (a leitura dos perfis). Ate aqui (2.0-4.0) a fila do site so andava com jobs
-- inseridos a mao; daqui em diante o mesmo "sim" (`enriquecimento_autorizado`) le perfis E sites, no mesmo teto.
--
--   5.1  ob_cx_enrich_plan: a LINHA DO SITE (`site`, o plano do site sem rodada/fase/orcamento) e o total SOMADO
--        (`custo_projetado.site_usd` + `total_pior_caso_usd` = perfis + empresas no pior caso + a estimativa do site - a
--        skill le este; o edge `start` compara este total com o saldo antes de gastar); o saldo desconta o preso nos jobs
--        do site (`ob_cx_site_reservado`: em voo + presumidos abertos - M2 da 2.0, CX-97); `reservado_usd` passa a ser a
--        soma, com `reservado_enriquecimento_usd`/`reservado_site_usd` ao lado; `completo` = perfis, empresas E sites
--        (o de antes fica em `enriquecimento_completo`). ob_cx_enrich_has_work e ob_cx_enrich_reserve: o mesmo saldo.
--   5.1  O "sim" com TUDO reaproveitado (nenhum perfil nem empresa a pedir - a rede ja lida): ob_cx_enrich_reserve, no
--        start (auto = false), grava `enriquecimento_autorizado` (`so_site: true`) e a fase `enriquecendo` quando a rodada
--        tem empresa com site no cadastro - sem isso a leitura do site nunca comecaria. Uma vez so (a 2a chamada ve a
--        autorizacao); em dry_run devolve `autoriza_site: true` e nao grava.
--   5.2  A empresa entra na fila quando a colheita a grava com site (sem mexer na ob-cx-enrich): ob_cx_site_homes_faltando
--        (nova) lista, por rodada ATIVA (o mesmo "sim"), as empresas das pessoas listadas com site no cadastro e sem o job
--        home nesta rodada; a CLAIM as cria (`homes_criadas`, on conflict do nothing - como o deep que falta, CX-99) e o
--        has_work as enxerga (a mesma regra da claim, CX-94). A leitura ainda valida fecha como `reaproveitado` no mesmo
--        laco - e e por esse job que o deep que falta nasce.
--   5.4  ob_cx_site_pendencia (nova): o que falta ler do site na rodada - a regra UNICA da espera da triagem (047), do
--        `completo` do plano do site e do plano da etapa 5 (m4 da 2.0: o `completo` antigo valia com zero job, antes de a
--        claim enfileirar). ob_cx_site_plan: `completo` por ela, e a chave `pendencia`.
--
-- Funcoes vivas que MUDAM (create or replace a partir do corpo vivo de 21/10 23:0x UTC; cada troca aparece uma vez no
-- corpo de antes - a prova reversa por md5 esta no INTEGRACAO-site-5-0.md): ob_cx_site_has_work, ob_cx_site_claim,
-- ob_cx_site_plan (da feature do site, sem cron ate a 046) e ob_cx_enrich_plan, ob_cx_enrich_has_work,
-- ob_cx_enrich_reserve (a etapa 5, viva - o cron ob_cx_enrich_poll chama o has_work; a edge ob-cx-enrich chama o plano
-- e a reserva). Nenhuma funcao fora do prefixo ob_cx_ muda. Sem DROP nem TRUNCATE (o conector recusa).
--
-- APLICADO em 2026-10-21 como ob_cx_site_v5a_etapa5.
-- =============================================================================

-- ------------------------------------------------------------------ funcoes novas (5.2, 5.4)
create or replace function public.ob_cx_site_homes_faltando(p_rounds uuid[] default null, p_so_ativas boolean default true)
returns table (round_id uuid, company_slug text)
language sql
stable
set search_path = public, pg_temp
as $$
  -- 5.0 (5.2): a empresa entra na fila do site quando a colheita a grava COM SITE no cadastro - o job home que falta,
  -- por (rodada, empresa). So rodada em 'enriquecendo' com o mesmo "sim" da etapa 5 (o ultimo evento de autorizacao e
  -- enriquecimento_autorizado); p_so_ativas (o padrao, o da claim e do has_work) exige tambem a rodada ATIVA para o site
  -- (sem parada por configuracao); a triagem passa false (a parada tambem segura a triagem). A leitura valida no cache
  -- tambem ganha o seu job: a claim o fecha como 'reaproveitado' e e por ele que o deep que falta nasce (CX-99).
  with r as materialized (
    select x.id
      from public.ob_cx_rounds x
     where x.phase = 'enriquecendo'
       and (p_rounds is null or x.id = any (p_rounds))
       and case when coalesce(p_so_ativas, true) then public.ob_cx_site_rodada_ativa(x.id)
                else (select e.event_type from public.ob_cx_events e
                       where e.round_id = x.id and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
                       order by e.id desc limit 1) = 'enriquecimento_autorizado'
           end
  )
  select distinct it.round_id, p.company_slug
    from r
    join public.ob_cx_round_items it on it.round_id = r.id and it.status = 'listado'
    join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
    join public.ob_cx_companies c on c.company_slug = p.company_slug
   where nullif(btrim(coalesce(c.website, '')), '') is not null
     and not exists (select 1 from public.ob_cx_site_jobs j
                      where j.round_id = it.round_id and j.company_slug = p.company_slug and j.etapa = 'home')
$$;

comment on function public.ob_cx_site_homes_faltando(uuid[], boolean) is
  'As empresas (com site no cadastro) das pessoas listadas da rodada autorizada que ainda nao tem o job home nesta rodada. '
  'A claim as cria (5.2); o has_work as enxerga; a triagem as espera (com p_so_ativas = false).';
revoke all on function public.ob_cx_site_homes_faltando(uuid[], boolean) from public, anon, authenticated, service_role;

create or replace function public.ob_cx_site_pendencia(p_round_id uuid)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  -- 5.0 (5.4): o que ainda falta ler do site NESTA rodada - a regra unica da espera da triagem (ob_cx_screen), do
  -- completo do plano do site e do plano da etapa 5. Com a rodada em leitura (enriquecendo + o ultimo evento de
  -- autorizacao e enriquecimento_autorizado): os jobs abertos (pendente/em_voo), as homes que a claim ainda vai criar e os
  -- deeps que faltam a quem reaproveitou a home. Sem leitura (antes do "sim", depois do enriquecimento_cancelado, ou fora
  -- de enriquecendo): so o job em voo com lease valido (a edge esta no meio dele). Parada por configuracao (credito ou
  -- conta) = em leitura e nao ativa: os jobs ficam pendentes e a triagem espera ate retomar ou cancelar o site.
  with r as (
    select x.id, x.phase,
           coalesce((select e.event_type from public.ob_cx_events e
                      where e.round_id = x.id and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
                      order by e.id desc limit 1) = 'enriquecimento_autorizado', false) as autorizada,
           public.ob_cx_site_rodada_ativa(x.id) as ativa
      from public.ob_cx_rounds x
     where x.id = p_round_id
  ), c as (
    select r.*, r.phase = 'enriquecendo' and r.autorizada as em_leitura,
           (select count(*) from public.ob_cx_site_jobs j
             where j.round_id = r.id and j.status = 'em_voo' and j.lease_ate > now())::int as em_voo_vivo,
           (select count(*) from public.ob_cx_site_jobs j
             where j.round_id = r.id and j.status in ('pendente','em_voo'))::int as abertos,
           (select count(*) from public.ob_cx_site_homes_faltando(array[r.id], false))::int as homes,
           (select count(*) from public.ob_cx_site_deeps_faltando(array[r.id]))::int as deeps,
           (select e.event_type from public.ob_cx_events e
             where e.round_id = r.id and e.event_type in ('site_credito_esgotado','site_configuracao')
             order by e.id desc limit 1) as ultima_parada
      from r
  )
  select jsonb_build_object(
           'autorizada', c.autorizada,
           'ativa', c.ativa,
           'parada', c.em_leitura and not c.ativa,
           'parou_por', case when c.em_leitura and not c.ativa then c.ultima_parada end,
           'jobs_abertos', case when c.em_leitura then c.abertos else c.em_voo_vivo end,
           'homes_a_criar', case when c.em_leitura then c.homes else 0 end,
           'deeps_a_criar', case when c.em_leitura then c.deeps else 0 end,
           'pendentes', case when c.em_leitura then c.abertos + c.homes + c.deeps else c.em_voo_vivo end)
    from c
$$;

comment on function public.ob_cx_site_pendencia(uuid) is
  'O que falta ler do site na rodada (jobs abertos + homes e deeps a criar), a regra unica da espera da triagem, do '
  'completo do plano do site e do plano da etapa 5. pendentes = 0 libera; parada = leitura parada por configuracao.';
revoke all on function public.ob_cx_site_pendencia(uuid) from public, anon, authenticated, service_role;

-- ------------------------------------------------------------------ o site: has_work, claim e plano
-- has_work: + as homes que faltam (a mesma regra da claim - CX-94)
CREATE OR REPLACE FUNCTION public.ob_cx_site_has_work(p_rounds uuid[] DEFAULT NULL::uuid[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select exists (
    select 1
      from public.ob_cx_site_jobs j
     where j.status in ('pendente','em_voo')
       and (p_rounds is null or j.round_id = any (p_rounds))
       and public.ob_cx_site_rodada_ativa(j.round_id)
       and case public.ob_cx_site_destino(j)
             when 'entregar' then not public.ob_cx_site_ocupada(j.company_slug, j.etapa, j.id)
                                  and (public.ob_cx_site_reserva_usd(j.etapa) <= public.ob_cx_site_saldo(j.round_id)
                                       or not public.ob_cx_site_teto_avisado(j.round_id))
             when 'reaproveitar' then true
             when 'sem_home' then true
             when 'esgotar' then true
             else false
           end)
      or exists (select 1 from public.ob_cx_site_deeps_faltando(p_rounds))
      -- 5.0 (5.2): a empresa colhida com site e sem o job home nesta rodada (a claim o cria)
      or exists (select 1 from public.ob_cx_site_homes_faltando(p_rounds))
$function$;

-- claim: cria as homes que faltam (5.2); devolve homes_criadas
CREATE OR REPLACE FUNCTION public.ob_cx_site_claim(p_worker_id uuid, p_limit integer DEFAULT 4, p_lease_s integer DEFAULT 420, p_rounds uuid[] DEFAULT NULL::uuid[], p_actor text DEFAULT 'ob-cx-site'::text, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
declare
  v_actor    text := btrim(coalesce(p_actor, ''));
  v_job      public.ob_cx_site_jobs%rowtype;
  v_sql      text;
  v_dest     text;
  v_res      numeric;
  v_saldo    numeric;
  v_local    jsonb := '{}'::jsonb;
  v_pegos    text[] := '{}';
  v_itens    jsonb := '[]'::jsonb;
  v_claim    uuid;
  v_tent     int;
  v_lease    timestamptz;
  v_livre    boolean;
  v_n        int := 0;
  v_reuso    int := 0;
  v_semhome  int := 0;
  v_esg      int := 0;
  v_ocupada  int := 0;
  v_presum   int := 0;
  v_deeps    int := 0;
  v_homes    int := 0;
  v_semsaldo uuid[] := '{}';
  v_r        uuid;
  v_phase    text;
  v_site     jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' or char_length(v_actor) > 60 then
    raise exception 'autor_obrigatorio: diga quem pede o lote (ate 60 caracteres)' using errcode = '22023';
  end if;
  if p_worker_id is null and not p_dry_run then
    raise exception 'worker_obrigatorio: diga o worker_id do poll (um uuid por execucao da edge)' using errcode = '22023';
  end if;
  if p_limit is null or p_limit not between 1 and 20 then
    raise exception 'limite_invalido: o lote e de 1 a 20 empresas (veio %)', coalesce(p_limit::text, 'NULL') using errcode = '22023';
  end if;
  if p_lease_s is null or p_lease_s not between 30 and 900 then
    raise exception 'lease_invalido: o lease e de 30 a 900 segundos (veio %)', coalesce(p_lease_s::text, 'NULL') using errcode = '22023';
  end if;
  v_lease := now() + make_interval(secs => p_lease_s);

  select coalesce(w.lease_ate is null or w.lease_ate <= now() or w.worker_id = p_worker_id, false)
    into v_livre from public.ob_cx_site_worker w where w.id = 1;
  v_livre := coalesce(v_livre, false);

  if not p_dry_run then
    perform pg_advisory_xact_lock(hashtext('ob_cx_site_claim'));
    -- m3: um worker por vez - toma o lease (livre, vencido ou o proprio) ou nao entrega nada
    update public.ob_cx_site_worker
       set worker_id = p_worker_id, lease_ate = v_lease
     where id = 1 and (lease_ate is null or lease_ate <= now() or worker_id = p_worker_id);
    if not found then
      return jsonb_build_object('dry_run', false, 'worker_ocupado', true, 'lease_ate', null, 'itens', '[]'::jsonb,
                                'entregues', 0, 'reaproveitados', 0, 'sem_home', 0, 'esgotados', 0,
                                'mesma_empresa_em_voo', 0, 'presumidos', 0, 'aprofundamentos_criados', 0, 'homes_criadas', 0,
                                'rodadas_sem_saldo', '[]'::jsonb);
    end if;
  end if;

  -- 5.0 (5.2): a empresa colhida com site entra na fila aqui - o job home que falta na rodada ativa (o mesmo "sim" da
  -- etapa 5), como o deep que falta (CX-99); a leitura ainda valida fecha como reaproveitado no laco abaixo
  if p_dry_run then
    select count(*) into v_homes from public.ob_cx_site_homes_faltando(p_rounds);
  else
    insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
    select f.round_id, f.company_slug, 'home' from public.ob_cx_site_homes_faltando(p_rounds) f
    on conflict (round_id, company_slug, etapa) do nothing;
    get diagnostics v_homes = row_count;
  end if;

  v_sql := 'select j.* from public.ob_cx_site_jobs j'
        || ' where j.status in (''pendente'',''em_voo'')'
        || '   and ($1 is null or j.round_id = any ($1))'
        || '   and public.ob_cx_site_destino(j) is not null'
        || '   and public.ob_cx_site_rodada_ativa(j.round_id)'
        || ' order by j.created_at, j.id'
        || case when p_dry_run then '' else ' for update of j skip locked' end;

  for v_job in execute v_sql using p_rounds loop
    exit when v_n >= p_limit;
    -- de novo depois da trava: o estado que vale e o da linha travada
    v_dest := public.ob_cx_site_destino(v_job);
    continue when v_dest is null;

    -- M2: o claim vencido de um job que vai ser fechado vira presumido (a edge pode ter gastado)
    if v_job.status = 'em_voo' and v_dest in ('reaproveitar', 'sem_home', 'esgotar') then
      v_presum := v_presum + 1;
      if not p_dry_run then
        insert into public.ob_cx_site_presumidos (claim_id, job_id, round_id, usd, causa)
        values (v_job.claim_id, v_job.id, v_job.round_id, v_job.reservado_usd,
                case v_dest when 'reaproveitar' then 'reaproveitado' when 'sem_home' then 'sem_home' else 'esgotado' end)
        on conflict (claim_id) do nothing;
      end if;
    end if;

    if v_dest = 'reaproveitar' then
      v_reuso := v_reuso + 1;
      if not p_dry_run then
        update public.ob_cx_site_jobs
           set status = 'feito', motivo = 'reaproveitado', claim_id = null, lease_ate = null, reservado_usd = null,
               proxima_em = null
         where id = v_job.id;
      end if;
      continue;
    elsif v_dest = 'sem_home' then
      v_semhome := v_semhome + 1;
      if not p_dry_run then
        update public.ob_cx_site_jobs
           set status = 'cancelado', motivo = 'sem_leitura_da_home', claim_id = null, lease_ate = null,
               reservado_usd = null, proxima_em = null
         where id = v_job.id;
      end if;
      continue;
    elsif v_dest = 'esgotar' then
      v_esg := v_esg + 1;
      if not p_dry_run then
        update public.ob_cx_site_jobs
           set status = 'falhou', motivo = 'tentativas_esgotadas', tentativas = least(tentativas + 1, 2),
               claim_id = null, lease_ate = null, reservado_usd = null, proxima_em = null
         where id = v_job.id;
        select phase into v_phase from public.ob_cx_rounds where id = v_job.round_id;
        insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
        values (v_job.round_id, v_phase, 'site_falhou', v_actor,
                jsonb_build_object('job_id', v_job.id, 'company_slug', v_job.company_slug, 'etapa', v_job.etapa,
                                   'motivo', 'tentativas_esgotadas', 'causa', 'lease_expirado',
                                   'tentativas', least(v_job.tentativas + 1, 2)));
      end if;
      continue;
    end if;

    -- entregar. M4: a mesma empresa/etapa nunca fica em voo duas vezes com lease VALIDO (nem duas vezes no lote)
    if (v_job.company_slug || '|' || v_job.etapa) = any (v_pegos)
       or public.ob_cx_site_ocupada(v_job.company_slug, v_job.etapa, v_job.id) then
      v_ocupada := v_ocupada + 1;
      continue;
    end if;

    -- reserva x saldo. M2: a reserva antiga do proprio job (lease vencido) NAO volta ao saldo - vira presumido
    v_res := public.ob_cx_site_reserva_usd(v_job.etapa);
    v_saldo := public.ob_cx_site_saldo(v_job.round_id) - coalesce((v_local ->> v_job.round_id::text)::numeric, 0);
    if v_res > v_saldo then
      if not v_job.round_id = any (v_semsaldo) then
        v_semsaldo := array_append(v_semsaldo, v_job.round_id);
      end if;
      continue;
    end if;

    v_tent := v_job.tentativas + case when v_job.status = 'em_voo' then 1 else 0 end;
    v_pegos := array_append(v_pegos, v_job.company_slug || '|' || v_job.etapa);
    v_n := v_n + 1;
    if v_job.status = 'em_voo' then
      v_presum := v_presum + 1;
    end if;
    if p_dry_run then
      v_claim := null;
      v_local := jsonb_set(v_local, array[v_job.round_id::text],
                           to_jsonb(coalesce((v_local ->> v_job.round_id::text)::numeric, 0) + v_res));
    else
      if v_job.status = 'em_voo' then
        insert into public.ob_cx_site_presumidos (claim_id, job_id, round_id, usd, causa)
        values (v_job.claim_id, v_job.id, v_job.round_id, v_job.reservado_usd, 'reentregue')
        on conflict (claim_id) do nothing;
      end if;
      update public.ob_cx_site_jobs
         set status = 'em_voo', claim_id = gen_random_uuid(), lease_ate = v_lease, reservado_usd = v_res,
             tentativas = v_tent, proxima_em = null
       where id = v_job.id
      returning claim_id into v_claim;
    end if;

    select case when v_job.etapa = 'deep'
                then jsonb_build_object('situacao', s.situacao, 'url_lida', s.url_lida, 'lido_em', s.lido_em,
                                        'decisao', s.decisao, 'modelo_home', s.modelo_home) end
      into v_site
      from public.ob_cx_sites s where s.company_slug = v_job.company_slug;

    v_itens := v_itens || jsonb_build_array(jsonb_build_object(
      'job_id', v_job.id,
      'claim_id', v_claim,
      'round_id', v_job.round_id,
      'company_slug', v_job.company_slug,
      'etapa', v_job.etapa,
      'tentativas', v_tent,
      'reserva_usd', v_res,
      'url_cadastro', (select nullif(btrim(c.website), '') from public.ob_cx_companies c where c.company_slug = v_job.company_slug),
      'cadastro', (select jsonb_build_object('name', c.name, 'industry', c.industry, 'employee_count', c.employee_count,
                                             'employee_count_range', c.employee_count_range, 'hq_location', c.hq_location,
                                             'website', c.website, 'linkedin_url', c.linkedin_url)
                     from public.ob_cx_companies c where c.company_slug = v_job.company_slug),
      'site', v_site));
  end loop;

  -- M1: a rodada ativa que reaproveitou a home (inclusive nesta chamada) e nao tem o deep ganha o seu
  if p_dry_run then
    select count(*) into v_deeps from public.ob_cx_site_deeps_faltando(p_rounds);
  else
    insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
    select f.round_id, f.company_slug, 'deep' from public.ob_cx_site_deeps_faltando(p_rounds) f
    on conflict (round_id, company_slug, etapa) do nothing;
    get diagnostics v_deeps = row_count;
  end if;

  -- teto: a rodada que nao coube avisa UMA vez (ate o proximo andamento); o has_work dorme depois disso
  if not p_dry_run then
    foreach v_r in array v_semsaldo loop
      if not public.ob_cx_site_teto_avisado(v_r) then
        select phase into v_phase from public.ob_cx_rounds where id = v_r;
        insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
        values (v_r, v_phase, 'site_teto_insuficiente', v_actor,
                jsonb_build_object('saldo_usd', public.ob_cx_site_saldo(v_r),
                                   'reserva_home_usd', public.ob_cx_site_reserva_usd('home'),
                                   'reserva_deep_usd', public.ob_cx_site_reserva_usd('deep')));
      end if;
    end loop;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run,
    'worker_ocupado', false,
    'worker_livre', case when p_dry_run then v_livre else true end,
    'lease_ate', case when p_dry_run then null else v_lease end,
    'itens', v_itens,
    'entregues', v_n,
    'reaproveitados', v_reuso,
    'sem_home', v_semhome,
    'esgotados', v_esg,
    'mesma_empresa_em_voo', v_ocupada,
    'presumidos', v_presum,
    'aprofundamentos_criados', v_deeps,
    'homes_criadas', v_homes,
    'rodadas_sem_saldo', to_jsonb(v_semsaldo));
end;
$function$;

-- plano do site: completo pela pendencia (m4 da 2.0)
CREATE OR REPLACE FUNCTION public.ob_cx_site_plan(p_round_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  c_par        constant jsonb := public.ob_cx_site_parametros();
  v_round      public.ob_cx_rounds%rowtype;
  v_aut        text;
  v_ativa      boolean;
  v_da_rodada  int; v_a_ler int; v_reuso int; v_reuso_res int; v_sem_site int; v_a_colher int; v_falharam int;
  v_sem_perfil int;
  v_deep_fila  int;
  v_hist_dec   int; v_hist_aprof int;
  v_frac       numeric;
  v_base       text;
  v_hist_pes   int; v_hist_emp int;
  v_razao      numeric;
  v_razao_base text;
  v_desc       int;
  v_aprof_con  int;
  v_aprof_desc int;
  v_home_usd   numeric := public.ob_cx_site_pior_caso_usd('home');
  v_deep_usd   numeric := public.ob_cx_site_pior_caso_usd('deep');
  v_custo_con  numeric;
  v_custo_desc numeric;
  v_custo      numeric;
  v_res_enr    numeric;
  v_res_site   numeric;
  v_presum     numeric;
  v_saldo      numeric;
  v_tempo      numeric;
  v_fila       jsonb;
  v_pend       jsonb;
begin
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  select event_type into v_aut
    from public.ob_cx_events
   where round_id = p_round_id and event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
   order by id desc limit 1;
  v_ativa := public.ob_cx_site_rodada_ativa(p_round_id);

  with emp as (
    select distinct p.company_slug
      from public.ob_cx_round_items it
      join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
     where it.round_id = p_round_id and it.status = 'listado' and p.company_slug is not null
  ), x as (
    select e.company_slug,
           c.company_slug is not null                              as cadastrada,
           nullif(btrim(coalesce(c.website, '')), '') is not null  as tem_site,
           coalesce(s.valido_ate > now(), false)                   as valido,
           s.situacao, s.aprofundado_em,
           exists (select 1 from public.ob_cx_site_jobs j
                    where j.round_id = p_round_id and j.company_slug = e.company_slug and j.etapa = 'home'
                      and j.status in ('falhou','cancelado'))       as falhou
      from emp e
      left join public.ob_cx_companies c on c.company_slug = e.company_slug
      left join public.ob_cx_sites s on s.company_slug = e.company_slug
  )
  select count(*),
         count(*) filter (where cadastrada and tem_site and not valido and not falhou),
         count(*) filter (where valido),
         count(*) filter (where valido and situacao = 'lido' and aprofundado_em is not null),
         count(*) filter (where cadastrada and not tem_site and not valido),
         count(*) filter (where not cadastrada and not valido),
         count(*) filter (where cadastrada and tem_site and not valido and falhou)
    into v_da_rodada, v_a_ler, v_reuso, v_reuso_res, v_sem_site, v_a_colher, v_falharam
    from x;

  -- pessoas ainda sem perfil: as empresas delas so se conhecem depois da colheita
  select count(*) into v_sem_perfil
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'listado'
     and not exists (select 1 from public.ob_cx_profiles p where p.public_identifier = it.public_identifier);

  select count(*) into v_deep_fila
    from public.ob_cx_site_jobs j
   where j.round_id = p_round_id and j.etapa = 'deep' and j.status in ('pendente','em_voo');

  -- aprofundamento: a proporcao do cache com historico; sem historico, todas (pior caso)
  select count(*) filter (where situacao = 'lido' and decisao is not null),
         count(*) filter (where aprofundado_em is not null)
    into v_hist_dec, v_hist_aprof
    from public.ob_cx_sites;
  if v_hist_dec >= (c_par ->> 'historico_minimo')::int then
    v_frac := v_hist_aprof::numeric / v_hist_dec;
    v_base := 'historico';
  else
    v_frac := 1;
    v_base := 'pior_caso';
  end if;

  -- M3: empresas por pessoa, do cache de perfis (com piso); sem historico, 1 empresa por pessoa
  select count(*), count(distinct company_slug)
    into v_hist_pes, v_hist_emp
    from public.ob_cx_profiles where company_slug is not null;
  if v_hist_pes >= (c_par ->> 'historico_minimo')::int then
    v_razao := greatest((c_par ->> 'razao_empresas_min')::numeric, round(v_hist_emp::numeric / v_hist_pes, 4));
    v_razao_base := 'historico';
  else
    v_razao := 1;
    v_razao_base := 'pior_caso';
  end if;

  v_desc       := v_a_colher + ceil(v_sem_perfil * v_razao)::int;
  v_aprof_con  := ceil(v_a_ler * v_frac)::int + v_deep_fila;
  v_aprof_desc := ceil(v_desc * v_frac)::int;
  v_custo_con  := v_a_ler * v_home_usd + v_aprof_con * v_deep_usd;
  v_custo_desc := v_desc * v_home_usd + v_aprof_desc * v_deep_usd;
  v_custo      := v_custo_con + v_custo_desc;
  v_tempo := ceil(greatest(
               (v_a_ler + v_desc + v_aprof_con + v_aprof_desc) * 60.0 / (c_par -> 'ritmo' ->> 'por_minuto')::numeric,
               ((v_a_ler + v_desc) * (c_par -> 'home' ->> 'segundos')::numeric
                + (v_aprof_con + v_aprof_desc) * (c_par -> 'deep' ->> 'segundos')::numeric)
                 / (c_par -> 'ritmo' ->> 'simultaneas')::numeric));

  v_res_enr  := public.ob_cx_enrich_reservado(p_round_id);
  v_res_site := public.ob_cx_site_reservado(p_round_id);
  select coalesce(sum(p.usd), 0) into v_presum
    from public.ob_cx_site_presumidos p where p.round_id = p_round_id and p.liquidado_em is null;
  v_saldo    := v_round.budget_usd - v_round.spent_usd - v_res_enr - v_res_site;

  select jsonb_object_agg(etapa, n) into v_fila
    from (select g.etapa, jsonb_build_object(
                   'pendente', count(j.id) filter (where j.status = 'pendente'),
                   'em_voo',   count(j.id) filter (where j.status = 'em_voo'),
                   'feito',    count(j.id) filter (where j.status = 'feito'),
                   'falhou',   count(j.id) filter (where j.status = 'falhou'),
                   'cancelado',count(j.id) filter (where j.status = 'cancelado')) as n
            from (values ('home'), ('deep')) g(etapa)
            left join public.ob_cx_site_jobs j on j.round_id = p_round_id and j.etapa = g.etapa
           group by g.etapa) f;

  v_pend := public.ob_cx_site_pendencia(p_round_id);

  return jsonb_build_object(
    'round_id', p_round_id,
    'fase', v_round.phase,
    'autorizado', coalesce(v_aut = 'enriquecimento_autorizado', false),
    'ativa', v_ativa,
    'a_ler', v_a_ler + v_desc,
    'reuso', v_reuso,
    'aprofundar_estimado', v_aprof_con + v_aprof_desc,
    'aprofundar_base', v_base,
    'custo_pior_caso_usd', v_custo,
    'custo_conhecidas_usd', v_custo_con,
    'custo_desconhecidas_usd', v_custo_desc,
    'custo_base', 'estimativa, nao limite: por empresa, creditos no maximo x US$ 0,001 + a IA pela meta do PRD, uma '
                  || 'tentativa; desconhecidas pela razao empresas/pessoa do cache. O limite e o teto da rodada: cada '
                  || 'empresa so entra em voo com a reserva (por_empresa_usd.*_reserva) dentro do saldo.',
    'tempo_estimado_s', v_tempo,
    'empresas', jsonb_build_object(
      'da_rodada', v_da_rodada, 'a_ler_conhecidas', v_a_ler, 'desconhecidas_estimadas', v_desc,
      'razao_empresas_por_pessoa', v_razao, 'razao_base', v_razao_base,
      'reuso', v_reuso, 'reuso_com_resumo', v_reuso_res, 'sem_site_no_cadastro', v_sem_site, 'a_colher', v_a_colher,
      'falharam_nesta_rodada', v_falharam, 'pessoas_sem_perfil', v_sem_perfil),
    'por_empresa_usd', jsonb_build_object('home_estimado', v_home_usd, 'deep_estimado', v_deep_usd,
                                          'home_reserva', public.ob_cx_site_reserva_usd('home'),
                                          'deep_reserva', public.ob_cx_site_reserva_usd('deep'),
                                          'tentativas_pagas_max', (c_par ->> 'tentativas_max')::int),
    'ritmo', c_par -> 'ritmo',
    'fila', v_fila,
    'orcamento', jsonb_build_object(
      'teto_usd', v_round.budget_usd, 'gasto_usd', v_round.spent_usd, 'reservado_enriquecimento_usd', v_res_enr,
      'reservado_site_usd', v_res_site, 'presumido_site_usd', v_presum, 'saldo_usd', v_saldo,
      'cabe_no_teto', v_custo <= v_saldo),
    -- 5.0 (m4 da 2.0): completo = nada a ler nesta rodada - os jobs abertos E as homes/deeps que a claim ainda vai
    -- criar (ob_cx_site_pendencia, a regra da triagem). Antes do "sim" nao ha leitura em curso: completo vale com
    -- autorizado = false - quem quer saber se a leitura ja comecou le os dois.
    'pendencia', v_pend,
    'completo', (v_pend ->> 'pendentes')::int = 0);
end;
$function$;

-- ------------------------------------------------------------------ a etapa 5 (5.1)
-- plano da etapa 5: a linha do site, o total somado, o saldo sem o preso do site, completo com os sites
CREATE OR REPLACE FUNCTION public.ob_cx_enrich_plan(p_round_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_round      public.ob_cx_rounds%rowtype;
  v_queda      boolean;
  v_aut        text;
  v_p_buscar   integer;
  v_p_retentar integer;
  v_p_reuso    integer;
  v_p_andando  integer;
  v_listados   integer;
  v_c_buscar   integer;
  v_c_reuso    integer;
  v_c_andando  integer;
  v_c_nao_enc  integer;
  v_c_esgot    integer;
  v_sem_emp    integer;
  v_so_nome    integer;
  v_runs_ab    integer;
  v_perfis_ab  integer;
  v_reservado  numeric;
  v_saldo      numeric;
  v_custo_p    numeric;
  v_custo_c    numeric;
  v_custo_cmax numeric;
  v_semdado    jsonb;
  v_seg_p      numeric;
  v_seg_c      numeric;
  v_runs_med   integer;
  v_res_site   numeric;
  v_site       jsonb;
  v_site_usd   numeric;
begin
  select * into v_round from public.ob_cx_rounds where id = p_round_id;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;

  select coalesce((data->>'queda_suspeita')::boolean, false) into v_queda
    from public.ob_cx_events where round_id = p_round_id and event_type = 'rede_listada'
   order by id desc limit 1;
  select event_type into v_aut
    from public.ob_cx_events
   where round_id = p_round_id and event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
   order by id desc limit 1;

  select count(*) filter (where not retentar), count(*) filter (where retentar)
    into v_p_buscar, v_p_retentar
    from public.ob_cx_enrich_candidates(p_round_id, 'profile');

  select count(*) filter (where p.public_identifier is not null),
         count(*) filter (where p.public_identifier is null and q.key is not null),
         count(*)
    into v_p_reuso, v_p_andando, v_listados
    from public.ob_cx_round_items it
    left join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
    left join lateral (
      select q.key from public.ob_cx_enrich_requests q join public.ob_cx_enrich_runs r on r.id = q.run_id
       where q.kind = 'profile' and q.key = it.public_identifier and q.status = 'pedido'
         and r.status in ('iniciado','rodando','sucedido') limit 1) q on true
   where it.round_id = p_round_id and it.status = 'listado';

  select count(*) into v_c_buscar from public.ob_cx_enrich_candidates(p_round_id, 'company');

  -- Empresas dos perfis ja em cache da rodada (o que se sabe hoje).
  select count(distinct p.company_slug) filter (where c.company_slug is not null),
         count(distinct p.company_slug) filter (where c.company_slug is null and exists (
             select 1 from public.ob_cx_enrich_requests q join public.ob_cx_enrich_runs r on r.id = q.run_id
              where q.kind = 'company' and q.key = p.company_slug and q.status = 'pedido'
                and r.status in ('iniciado','rodando','sucedido'))),
         count(distinct p.company_slug) filter (where c.company_slug is null and exists (
             select 1 from public.ob_cx_enrich_requests q
              where q.kind = 'company' and q.key = p.company_slug and q.status = 'nao_encontrado')),
         count(distinct p.company_slug) filter (where c.company_slug is null
                                                  and public.ob_cx_enrich_tentativas('company', p.company_slug) >= 2),
         count(*) filter (where p.company_slug is null and p.company_name is null),
         count(*) filter (where p.company_slug is null and p.company_name is not null)
    into v_c_reuso, v_c_andando, v_c_nao_enc, v_c_esgot, v_sem_emp, v_so_nome
    from public.ob_cx_round_items it
    join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
    left join public.ob_cx_companies c on c.company_slug = p.company_slug
   where it.round_id = p_round_id and it.status = 'listado';

  select count(*), count(*) filter (where kind = 'profile')
    into v_runs_ab, v_perfis_ab
    from public.ob_cx_enrich_runs where round_id = p_round_id and status in ('iniciado','rodando','sucedido');

  select coalesce(jsonb_object_agg(motivo, n), '{}'::jsonb) into v_semdado
    from (select motivo, count(*) n from public.ob_cx_round_items
           where round_id = p_round_id and status = 'sem_dado' group by motivo) x;

  v_reservado := public.ob_cx_enrich_reservado(p_round_id);
  -- 5.0 (5.1, RF-07/RF-22): o site e uma linha propria no MESMO teto - o preso nos jobs do site (em voo e presumidos)
  -- sai do saldo, e a estimativa da leitura soma no total (ob_cx_site_plan: estimativa; o limite e a reserva por empresa)
  v_res_site  := public.ob_cx_site_reservado(p_round_id);
  v_saldo     := v_round.budget_usd - v_round.spent_usd - v_reservado - v_res_site;
  v_site      := public.ob_cx_site_plan(p_round_id);
  v_site_usd  := coalesce((v_site ->> 'custo_pior_caso_usd')::numeric, 0);
  v_custo_p   := (v_p_buscar + v_p_retentar) * public.ob_cx_apify_item_usd('profile');
  v_custo_c   := case when v_c_buscar > 0
                      then v_c_buscar * public.ob_cx_apify_item_usd('company') + public.ob_cx_apify_run_usd('company')
                      else 0 end;
  -- Pior caso das empresas ainda desconhecidas: cada perfil novo traz uma empresa nova.
  -- Na pratica muitas conexoes dividem empregador e o real fica abaixo - mas o TETO tem
  -- de caber no pior caso, porque e ele que o run de empresa vai pedir.
  v_custo_cmax := v_custo_c + case when v_p_buscar + v_p_retentar > 0
                                   then (v_p_buscar + v_p_retentar) * public.ob_cx_apify_item_usd('company')
                                        + public.ob_cx_apify_run_usd('company')
                                   else 0 end;

  -- Tempo: MEDIDO nos runs ja colhidos (de qualquer rodada), nunca extrapolado de tabela.
  select sum(extract(epoch from finished_at - started_at)) filter (where kind = 'profile')
           / nullif(sum(items_received) filter (where kind = 'profile'), 0),
         sum(extract(epoch from finished_at - started_at)) filter (where kind = 'company')
           / nullif(sum(items_received) filter (where kind = 'company'), 0),
         count(*)
    into v_seg_p, v_seg_c, v_runs_med
    from public.ob_cx_enrich_runs
   where status = 'colhido' and started_at is not null and finished_at is not null and items_received > 0;

  return jsonb_build_object(
    'round_id', p_round_id,
    'fase', v_round.phase,
    'pode_iniciar', v_round.phase in ('listada','enriquecendo') and not coalesce(v_queda, false),
    'bloqueio', case when v_round.phase not in ('listada','enriquecendo') then 'fase_invalida'
                     when coalesce(v_queda, false) then 'relistar_antes' end,
    'queda_suspeita', coalesce(v_queda, false),
    'autorizado', coalesce(v_aut = 'enriquecimento_autorizado', false),
    'reuso', v_p_reuso,
    'a_buscar', v_p_buscar,
    'perfis', jsonb_build_object(
      'listados', v_listados, 'reuso', v_p_reuso, 'a_buscar', v_p_buscar, 'retentar', v_p_retentar,
      'em_andamento', v_p_andando),
    'empresas', jsonb_build_object(
      'reuso', v_c_reuso, 'a_buscar', v_c_buscar, 'em_andamento', v_c_andando, 'nao_encontradas', v_c_nao_enc,
      'esgotadas', v_c_esgot,
      'perfis_so_com_nome', v_so_nome, 'perfis_sem_empresa', v_sem_emp,
      'desconhecidas_ate_colher_perfis', v_p_buscar + v_p_retentar),
    'sem_dado', v_semdado,
    'custo_projetado', jsonb_build_object(
      'perfis_usd', v_custo_p,
      'empresas_conhecidas_usd', v_custo_c,
      'empresas_pior_caso_usd', v_custo_cmax,
      'site_usd', v_site_usd,
      'total_pior_caso_usd', v_custo_p + v_custo_cmax + v_site_usd,
      'preco_perfil_usd', public.ob_cx_apify_item_usd('profile'),
      'preco_empresa_usd', public.ob_cx_apify_item_usd('company'),
      'preco_run_empresa_usd', public.ob_cx_apify_run_usd('company')),
    'orcamento', jsonb_build_object(
      'teto_usd', v_round.budget_usd, 'gasto_usd', v_round.spent_usd, 'reservado_usd', v_reservado + v_res_site,
      'reservado_enriquecimento_usd', v_reservado, 'reservado_site_usd', v_res_site,
      'saldo_usd', v_saldo, 'cabe_no_teto', v_custo_p + v_custo_cmax + v_site_usd <= v_saldo),
    -- a linha do site (RF-07): o plano dele, sem o que ja esta aqui (rodada, fase e orcamento)
    'site', v_site - array['round_id','fase','orcamento'],
    'tempo_medido', jsonb_build_object(
      'runs_medidos', v_runs_med,
      'segundos_por_perfil', round(v_seg_p, 3),
      'segundos_por_empresa', round(v_seg_c, 3),
      'segundos_estimados', case when v_seg_p is null then null
                                 else round((v_p_buscar + v_p_retentar) * v_seg_p
                                            + coalesce((v_p_buscar + v_p_retentar) * v_seg_c, 0)) end,
      'mais_espera_do_cron_ate_min', 20),
    'runs_abertos', v_runs_ab,
    -- 5.0: completo = perfis, empresas E sites (a triagem espera os tres); enriquecimento_completo e o de antes
    'enriquecimento_completo', v_runs_ab = 0 and v_p_buscar = 0 and v_c_buscar = 0 and v_p_andando = 0,
    'completo', v_runs_ab = 0 and v_p_buscar = 0 and v_c_buscar = 0 and v_p_andando = 0
                and coalesce((v_site ->> 'completo')::boolean, false)
  );
end;
$function$;

-- has_work do enriquecimento: o saldo sem o preso do site
CREATE OR REPLACE FUNCTION public.ob_cx_enrich_has_work()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
  select exists (select 1 from public.ob_cx_enrich_runs where status in ('iniciado','rodando','sucedido'))
      or exists (
           select 1
             from public.ob_cx_rounds r
             cross join lateral (select count(*) as n from public.ob_cx_enrich_candidates(r.id, 'company')) c
            where r.phase = 'enriquecendo'
              and (select e.event_type from public.ob_cx_events e
                    where e.round_id = r.id and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
                    order by e.id desc limit 1) = 'enriquecimento_autorizado'
              and c.n > 0
              -- A MESMA conta da reserva automatica (review M6): o lote do run (no maximo 500, o MAX_POR_RUN
              -- da edge) e o teto com ceil. Somar todas as empresas faria o cron dormir com um lote que cabe.
              and (ceil((least(c.n, 500) * public.ob_cx_apify_item_usd('company')
                         + public.ob_cx_apify_run_usd('company')) * 10000) / 10000
                     <= r.budget_usd - r.spent_usd - public.ob_cx_enrich_reservado(r.id)
                        -- 5.0 (5.1): o preso nos jobs do site sai do saldo (o mesmo teto - M2 da 2.0, CX-97)
                        - public.ob_cx_site_reservado(r.id)
                   -- Nao cabe: acorda a edge UMA vez, para a reserva gravar teto_insuficiente_auto na trilha;
                   -- depois disso dorme ate um run novo (sem chamar a cada 10 min).
                   or not exists (
                        select 1 from public.ob_cx_events e
                         where e.round_id = r.id and e.event_type = 'teto_insuficiente_auto'
                           and e.id > coalesce((select max(x.id) from public.ob_cx_events x
                                                 where x.round_id = r.id and x.event_type = 'run_reservado'), 0))))
$function$;

-- reserva do enriquecimento: o saldo sem o preso do site; o "sim" com tudo reaproveitado autoriza os sites
CREATE OR REPLACE FUNCTION public.ob_cx_enrich_reserve(p_round_id uuid, p_kind text, p_max_items integer DEFAULT 500, p_auto boolean DEFAULT false, p_actor text DEFAULT 'ob-cx-enrich'::text, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
declare
  v_round     public.ob_cx_rounds%rowtype;
  v_actor     text := btrim(coalesce(p_actor, ''));
  v_queda     boolean;
  v_aut       text;
  v_chaves    text[];
  v_retentar  integer;
  v_n         integer;
  v_teto      numeric;
  v_reservado numeric;
  v_saldo     numeric;
  v_run_id    uuid;
  v_base      jsonb;
  v_site      boolean;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if p_kind is null or p_kind not in ('profile','company') then
    raise exception 'tipo_invalido: kind e profile ou company (veio %)', coalesce(p_kind, 'NULL') using errcode = '22023';
  end if;
  if p_max_items is null or p_max_items not between 1 and 1000 then
    raise exception 'lote_invalido: de 1 a 1000 itens por run (veio %)', p_max_items using errcode = '22023';
  end if;
  if p_auto is null then
    raise exception 'auto_nulo: diga se e o start (false) ou a colheita (true)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem pediu o run' using errcode = '22023';
  end if;

  -- m2 (review): uma reserva por vez no banco inteiro. "Pedido aberto" e checado em TODAS as rodadas;
  -- sem esta trava, duas rodadas (contas diferentes, a mesma pessoa) reservariam a mesma chave juntas.
  perform pg_advisory_xact_lock(hashtext('ob_cx_enrich_reserve'));

  select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;
  if v_round.phase not in ('listada','enriquecendo') then
    raise exception 'fase_invalida: o enriquecimento roda com a rodada em listada ou enriquecendo (esta em %)', v_round.phase
      using errcode = '22023';
  end if;
  -- CX-33/N2: a ultima listagem veio com muita gente a menos e ninguem foi marcado -
  -- pagar agora seria pagar por quem talvez ja saiu.
  select coalesce((data->>'queda_suspeita')::boolean, false) into v_queda
    from public.ob_cx_events where round_id = p_round_id and event_type = 'rede_listada'
   order by id desc limit 1;
  if coalesce(v_queda, false) then
    raise exception 'relistar_antes: a ultima listagem da rodada % teve queda suspeita - relistar antes de enriquecer', p_round_id
      using errcode = '22023';
  end if;

  v_base := jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'kind', p_kind, 'auto', p_auto);

  if p_auto then
    select event_type into v_aut from public.ob_cx_events
     where round_id = p_round_id and event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
     order by id desc limit 1;
    if v_round.phase <> 'enriquecendo' or v_aut is distinct from 'enriquecimento_autorizado' then
      return v_base || jsonb_build_object('nada_a_fazer', true, 'bloqueio', 'nao_autorizado');
    end if;
  end if;

  -- Empresas so depois que TODOS os perfis da rodada voltaram: um run so, com as
  -- empresas deduplicadas, e o que de fato se paga (M13).
  if p_kind = 'company' and exists (
       select 1 from public.ob_cx_enrich_runs
        where round_id = p_round_id and kind = 'profile' and status in ('iniciado','rodando','sucedido')) then
    return v_base || jsonb_build_object('nada_a_fazer', true, 'bloqueio', 'aguardando_perfis');
  end if;

  select array_agg(chave order by chave), count(*) filter (where retentar)
    into v_chaves, v_retentar
    from (select chave, retentar from public.ob_cx_enrich_candidates(p_round_id, p_kind)
           order by retentar, chave limit p_max_items) c;
  v_n := coalesce(cardinality(v_chaves), 0);
  if v_n = 0 then
    -- 5.0 (RF-07): o mesmo "sim" autoriza os sites. Com tudo reaproveitado (nenhum perfil nem empresa a pedir), o start
    -- grava a autorizacao assim mesmo quando a rodada tem empresa com site no cadastro - sem ela a leitura do site nunca
    -- comecaria (so rodada autorizada e lida) e a triagem seguiria sem o site. So o start (auto = false) autoriza.
    if not p_auto then
      select exists (select 1 from public.ob_cx_round_items it
                       join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
                       join public.ob_cx_companies c on c.company_slug = p.company_slug
                      where it.round_id = p_round_id and it.status = 'listado'
                        and nullif(btrim(coalesce(c.website, '')), '') is not null)
        into v_site;
      select event_type into v_aut from public.ob_cx_events
       where round_id = p_round_id and event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
       order by id desc limit 1;
      if v_site and v_aut is distinct from 'enriquecimento_autorizado' then
        if not p_dry_run then
          if v_round.phase = 'listada' then
            update public.ob_cx_rounds set phase = 'enriquecendo' where id = p_round_id;
          end if;
          insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
          values (p_round_id, 'enriquecendo', 'enriquecimento_autorizado', v_actor,
                  jsonb_build_object('saldo_usd', v_round.budget_usd - v_round.spent_usd
                                                  - public.ob_cx_enrich_reservado(p_round_id)
                                                  - public.ob_cx_site_reservado(p_round_id),
                                     'so_site', true));
        end if;
        return v_base || jsonb_build_object('nada_a_fazer', true, 'bloqueio', null, 'autoriza_site', true,
                                            'fase', case when p_dry_run then v_round.phase else 'enriquecendo' end);
      end if;
    end if;
    return v_base || jsonb_build_object('nada_a_fazer', true, 'bloqueio', null);
  end if;

  v_teto := ceil((v_n * public.ob_cx_apify_item_usd(p_kind) + public.ob_cx_apify_run_usd(p_kind)) * 10000) / 10000;
  -- 5.0 (5.1, M2 da 2.0): o preso nos jobs do site (em voo e presumidos, CX-97) sai do saldo - o teto e um so (RF-07)
  v_reservado := public.ob_cx_enrich_reservado(p_round_id) + public.ob_cx_site_reservado(p_round_id);
  v_saldo := v_round.budget_usd - v_round.spent_usd - v_reservado;
  if v_teto > v_saldo then
    if p_auto then
      -- M6 (review): a colheita nao recusa, mas o bloqueio vai para a trilha (uma vez por reserva) -
      -- senao a rodada pararia em 'enriquecendo' em silencio.
      if not p_dry_run and not exists (
           select 1 from public.ob_cx_events e
            where e.round_id = p_round_id and e.event_type = 'teto_insuficiente_auto'
              and e.id > coalesce((select max(x.id) from public.ob_cx_events x
                                    where x.round_id = p_round_id and x.event_type = 'run_reservado'), 0)) then
        insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
        values (p_round_id, v_round.phase, 'teto_insuficiente_auto', v_actor,
                jsonb_build_object('kind', p_kind, 'itens', v_n, 'teto_do_run_usd', v_teto, 'saldo_usd', v_saldo));
      end if;
      return v_base || jsonb_build_object('nada_a_fazer', true, 'bloqueio', 'teto_insuficiente',
                                          'itens', v_n, 'teto_do_run_usd', v_teto, 'saldo_usd', v_saldo);
    end if;
    raise exception 'teto_insuficiente: % itens pedem US$ % e o saldo da rodada e US$ % (teto %, gasto %, reservado %)',
      v_n, v_teto, v_saldo, v_round.budget_usd, v_round.spent_usd, v_reservado using errcode = '22023';
  end if;

  if not p_dry_run then
    insert into public.ob_cx_enrich_runs (round_id, kind, actor, requested_items, max_charge_usd, auto)
    values (p_round_id, p_kind, public.ob_cx_apify_actor(p_kind), v_n, v_teto, p_auto)
    returning id into v_run_id;

    insert into public.ob_cx_enrich_requests (run_id, round_id, kind, key)
    select v_run_id, p_round_id, p_kind, k from unnest(v_chaves) k;

    -- Retentar (so o sem_dado da propria 3.0) e voltar a 'listado'.
    if p_kind = 'profile' and v_retentar > 0 then
      update public.ob_cx_round_items it
         set status = 'listado', motivo = null
       where it.round_id = p_round_id and it.public_identifier = any (v_chaves)
         and it.status = 'sem_dado' and it.motivo in ('enriquecimento_falhou','enriquecimento_cancelado');
    end if;

    if v_round.phase = 'listada' then
      update public.ob_cx_rounds set phase = 'enriquecendo' where id = p_round_id;
    end if;

    if not p_auto then
      select event_type into v_aut from public.ob_cx_events
       where round_id = p_round_id and event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
       order by id desc limit 1;
      if v_aut is distinct from 'enriquecimento_autorizado' then
        insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
        values (p_round_id, 'enriquecendo', 'enriquecimento_autorizado', v_actor,
                jsonb_build_object('saldo_usd', v_saldo));
      end if;
    end if;

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, 'enriquecendo', 'run_reservado', v_actor,
            jsonb_build_object('kind', p_kind, 'itens', v_n, 'retentados', v_retentar, 'teto_do_run_usd', v_teto,
                               'saldo_antes_usd', v_saldo, 'auto', p_auto));
  end if;

  return v_base || jsonb_build_object(
    'nada_a_fazer', false,
    'run_id', v_run_id,
    'actor', public.ob_cx_apify_actor(p_kind),
    'itens', v_n,
    'retentados', v_retentar,
    -- as chaves so viajam quando o run existe (a edge precisa delas para o input)
    'chaves', case when p_dry_run then null else to_jsonb(v_chaves) end,
    'teto_do_run_usd', v_teto,
    'saldo_antes_usd', v_saldo,
    'saldo_depois_usd', v_saldo - v_teto,
    'fase', case when p_dry_run then v_round.phase else 'enriquecendo' end
  );
end;
$function$;
