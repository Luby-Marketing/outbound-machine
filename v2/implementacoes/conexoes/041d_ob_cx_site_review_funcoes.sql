-- =============================================================================
-- 041d_ob_cx_site_review_funcoes.sql  -  migration ob_cx_site_v2c_review_funcoes
-- Tratamento do review da 2.0 de prd-site-empresa-e-ofertas (02_task_review.md) - as FUNCOES. Delta sobre a 041
-- (que fica como foi aplicada); o estado atual das funcoes da leitura do site e: 041 + esta.
--
--   M1  ob_cx_site_deeps_faltando + a claim: a rodada ativa que reaproveitou a home de uma empresa com aprofundar e
--       sem resumo ganha o SEU deep (rodada cancelada antes do deep, deep esgotado em outra rodada: um novo "sim").
--       O apply da home grava ob_cx_sites.aprofundar.
--   M2  o claim vencido vira PRESUMIDO (ob_cx_site_presumidos) em todo caminho que mexe no job (reentregue,
--       esgotado, reaproveitado, sem home): a reserva antiga nao volta ao saldo; ob_cx_site_reservado soma os
--       presumidos abertos; o apply atrasado do mesmo claim (claim_perdido) liquida com o custo real.
--   M3  o plano: custo_pior_caso_usd e o TOTAL (conhecidas + desconhecidas), a_ler e aprofundar_estimado tambem; as
--       desconhecidas pela razao empresas/pessoa do cache (piso 0,5; sem historico, 1 por pessoa); cabe_no_teto e o
--       tempo sobre o total.
--   M4  "empresa ocupada" so com lease VALIDO (ob_cx_site_ocupada), a mesma regra na claim e no has_work: job morto
--       de rodada inativa nao trava a empresa, e has_work verdadeiro = a claim entrega ou fecha algo.
--   M5  o apply le a lista de situacoes de ob_cx_site_situacoes() (com 'bloqueado' -> site_bloqueado).
--   m1  o deep leva lido_em (o carimbo da leitura que a claim entregou): leitura trocada = cancelado/leitura_trocada.
--   m3  o lease do worker: a claim so entrega a quem tem ob_cx_site_worker (UPDATE atomico); o kick so chama com o
--       lease livre; ob_cx_site_worker_release solta no fim do poll. Lease padrao 420 s (parede de 400 s no Pro; o
--       poll orca ~100 s).
--   m4  o plano diz o que e estimativa e o que e limite (custo_base, por_empresa_usd.*_estimado x *_reserva).
--   m5  claim e has_work aceitam p_rounds (null = todas): a suite roda escopada a fixture com a fila viva em uso.
--
-- Assinaturas novas na claim e no has_work: as v1 sao RENOMEADAS (o conector recusa remover funcao) e fechadas para
-- todos os papeis - apagar pelo SQL Editor. Sem DROP nem TRUNCATE.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Parametros (+ a razao minima de empresas por pessoa e o lease padrao)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_parametros()
returns jsonb
language sql
immutable
parallel safe
set search_path = ''
as $$
  select jsonb_build_object(
    'credito_usd', 0.001,
    'tentativas_max', 2,
    'liberacoes_max', 5,
    'recuo_s', 300,
    'historico_minimo', 20,
    'razao_empresas_min', 0.5,
    'lease_s', 420,
    'home', jsonb_build_object('creditos_max', 2, 'ia_estimada_usd', 0.01, 'ia_max_usd', 0.03, 'segundos', 15),
    'deep', jsonb_build_object('creditos_max', 25, 'paginas_max', 20, 'ia_estimada_usd', 0.05, 'ia_max_usd', 0.12,
                               'segundos', 40),
    'ritmo', jsonb_build_object('por_minuto', 10, 'simultaneas', 2, 'plano', 'gratuito'))
$$;

-- -----------------------------------------------------------------------------
-- 2) M2: o reservado soma os presumidos abertos
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_reservado(p_round_id uuid)
returns numeric
language sql
stable
set search_path = public, pg_temp
as $$
  select coalesce((select sum(j.reservado_usd) from public.ob_cx_site_jobs j
                    where j.round_id = p_round_id and j.status = 'em_voo'), 0)
       + coalesce((select sum(p.usd) from public.ob_cx_site_presumidos p
                    where p.round_id = p_round_id and p.liquidado_em is null), 0)
$$;

-- -----------------------------------------------------------------------------
-- 3) M4: empresa ocupada = outro job da mesma empresa/etapa em voo com lease VALIDO (a mesma regra na claim e no
--    has_work). Job morto (lease vencido) de rodada inativa nao trava ninguem.
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_ocupada(p_company_slug text, p_etapa text, p_job_id uuid)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select exists (select 1 from public.ob_cx_site_jobs o
                  where o.company_slug = p_company_slug and o.etapa = p_etapa and o.status = 'em_voo'
                    and o.lease_ate > now() and o.id is distinct from p_job_id)
$$;

-- -----------------------------------------------------------------------------
-- 4) M1: as rodadas ativas que reaproveitaram a home e ainda nao tem o deep
-- -----------------------------------------------------------------------------
-- Home 'feito' numa rodada ativa, cache valido com aprofundar e sem resumo, nenhum deep da empresa andando (pendente
-- em rodada ativa, ou em voo com lease valido ou em rodada ativa) e nenhum deep desta rodada para a empresa (um
-- deep que esgotou NESTA rodada nao se repete nela). Uma rodada por empresa de cada vez (a mais antiga).
create or replace function public.ob_cx_site_deeps_faltando(p_rounds uuid[] default null)
returns table (round_id uuid, company_slug text)
language sql
stable
set search_path = public, pg_temp
as $$
  select distinct on (h.company_slug) h.round_id, h.company_slug
    from public.ob_cx_site_jobs h
    join public.ob_cx_sites s on s.company_slug = h.company_slug
   where h.etapa = 'home' and h.status = 'feito'
     and (p_rounds is null or h.round_id = any (p_rounds))
     and s.valido_ate > now() and s.aprofundar and s.aprofundado_em is null
     and public.ob_cx_site_rodada_ativa(h.round_id)
     and not exists (select 1 from public.ob_cx_site_jobs d
                      where d.company_slug = h.company_slug and d.etapa = 'deep'
                        and ((d.status = 'pendente' and public.ob_cx_site_rodada_ativa(d.round_id))
                             or (d.status = 'em_voo' and (d.lease_ate > now() or public.ob_cx_site_rodada_ativa(d.round_id)))))
     and not exists (select 1 from public.ob_cx_site_jobs d
                      where d.round_id = h.round_id and d.company_slug = h.company_slug and d.etapa = 'deep')
   order by h.company_slug, h.created_at, h.round_id
$$;

-- -----------------------------------------------------------------------------
-- 5) As v1 de assinatura antiga saem do caminho (renomeadas e fechadas; apagar pelo SQL Editor)
-- -----------------------------------------------------------------------------
alter function public.ob_cx_site_claim(integer, integer, text, boolean) rename to ob_cx_site_claim_v1_obsoleta;
alter function public.ob_cx_site_has_work() rename to ob_cx_site_has_work_v1_obsoleta;
revoke all on function public.ob_cx_site_claim_v1_obsoleta(integer, integer, text, boolean)
  from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_has_work_v1_obsoleta() from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 6) ob_cx_site_claim - o lease (v2: worker, p_rounds, presumidos, deeps faltando, ocupada so com lease valido)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_claim(
  p_worker_id uuid,
  p_limit     integer default 4,
  p_lease_s   integer default 420,
  p_rounds    uuid[]  default null,
  p_actor     text    default 'ob-cx-site',
  p_dry_run   boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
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
                                'mesma_empresa_em_voo', 0, 'presumidos', 0, 'aprofundamentos_criados', 0,
                                'rodadas_sem_saldo', '[]'::jsonb);
    end if;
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
    'rodadas_sem_saldo', to_jsonb(v_semsaldo));
end;
$$;

comment on function public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean) is
  'O lease da fila do site (v2): so para quem tem o lease do worker (ob_cx_site_worker); ate p_limit jobs (1-20) por '
  'p_lease_s (30-900 s, padrao 420), FOR UPDATE SKIP LOCKED, um claim_id por job; p_rounds restringe (null = todas). '
  'Fecha reaproveitado/sem home/esgotado; claim vencido vira presumido; cria o deep que falta a quem reaproveitou. '
  'dry_run DEFAULT true: nada trava nem grava.';

-- -----------------------------------------------------------------------------
-- 7) ob_cx_site_has_work (v2) - verdadeiro = a claim entregaria, fecharia ou criaria algo
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_has_work(p_rounds uuid[] default null)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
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
$$;

comment on function public.ob_cx_site_has_work(uuid[]) is
  'Ha trabalho na fila do site: um job de rodada ativa que a claim entregaria (empresa nao ocupada por lease valido, '
  'reserva no saldo - ou ainda sem o aviso de teto), fecharia (reaproveitado, sem home, esgotado), ou um deep que '
  'falta a quem reaproveitou a home. A MESMA regra da claim (M4). p_rounds null = todas.';

-- -----------------------------------------------------------------------------
-- 8) ob_cx_site_apply - O ESCRITOR UNICO (v2: aprofundar no cache, lido_em do deep, bloqueado, presumido liquidado)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_apply(
  p_job_id    uuid,
  p_claim_id  uuid,
  p_resultado jsonb,
  p_custo     jsonb   default '[]'::jsonb,
  p_actor     text    default 'ob-cx-site',
  p_dry_run   boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  c_par     constant jsonb := public.ob_cx_site_parametros();
  c_chaves  constant text[] := array['desfecho','situacao','url_lida','decisao','modelo','resumo','storage_prefix',
                                     'aprofundar','motivo','lido_em'];
  c_ckeys   constant text[] := array['fonte','creditos','cost_usd','modelo','paginas','ok','motivo','status_http',
                                     'duracao_ms'];
  v_actor   text := btrim(coalesce(p_actor, ''));
  v_job     public.ob_cx_site_jobs%rowtype;
  v_round   public.ob_cx_rounds%rowtype;
  v_site    public.ob_cx_sites%rowtype;
  v_txt     text;
  v_des     text;
  v_sit     text;
  v_url     text;
  v_dec     jsonb;
  v_resumo  jsonb;
  v_mod     text;
  v_pref    text;
  v_aprof   boolean;
  v_mot     text;
  v_lido    timestamptz;
  v_e       jsonb;
  v_fonte   text;
  v_exato   numeric;
  v_cob     numeric;
  v_calls   jsonb := '[]'::jsonb;
  v_total   numeric := 0;
  v_ncalls  int := 0;
  v_valido  boolean;
  v_status  text;
  v_tent    int;
  v_lib     int;
  v_mjob    text;
  v_prox    timestamptz;
  v_evento  text;
  v_deep    boolean := false;
  v_deepn   int := 0;
  v_acima   boolean := false;
  v_web     text;
  v_k       text;
  v_liq     int := 0;
begin
  -- ------------------------------------------------------------- o contrato (erro da EDGE, nao da empresa)
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' or char_length(v_actor) > 60 then
    raise exception 'autor_obrigatorio: diga quem grava (ate 60 caracteres)' using errcode = '22023';
  end if;
  if p_job_id is null then
    raise exception 'job_obrigatorio: diga o job_id' using errcode = '22023';
  end if;
  if p_claim_id is null then
    raise exception 'claim_obrigatorio: diga o claim_id que a claim devolveu' using errcode = '22023';
  end if;
  if p_resultado is null or jsonb_typeof(p_resultado) <> 'object' then
    raise exception 'resultado_invalido: o resultado e um objeto' using errcode = '22023';
  end if;
  select string_agg(k, ', ' order by k) into v_txt from jsonb_object_keys(p_resultado) k where k <> all (c_chaves);
  if v_txt is not null then
    raise exception 'resultado_invalido: chave desconhecida (%)', v_txt using errcode = '22023';
  end if;
  foreach v_k in array array['desfecho','situacao','url_lida','modelo','storage_prefix','motivo','lido_em'] loop
    if coalesce(jsonb_typeof(p_resultado -> v_k), 'null') not in ('string','null') then
      raise exception 'resultado_invalido: % e texto', v_k using errcode = '22023';
    end if;
  end loop;
  foreach v_k in array array['decisao','resumo'] loop
    if coalesce(jsonb_typeof(p_resultado -> v_k), 'null') not in ('object','null') then
      raise exception 'resultado_invalido: % e um objeto', v_k using errcode = '22023';
    end if;
  end loop;
  if coalesce(jsonb_typeof(p_resultado -> 'aprofundar'), 'null') not in ('boolean','null') then
    raise exception 'resultado_invalido: aprofundar e verdadeiro ou falso' using errcode = '22023';
  end if;
  v_des    := p_resultado ->> 'desfecho';
  v_sit    := p_resultado ->> 'situacao';
  v_url    := nullif(btrim(p_resultado ->> 'url_lida'), '');
  v_dec    := case when jsonb_typeof(p_resultado -> 'decisao') = 'object' then p_resultado -> 'decisao' end;
  v_resumo := case when jsonb_typeof(p_resultado -> 'resumo') = 'object' then p_resultado -> 'resumo' end;
  v_mod    := nullif(btrim(p_resultado ->> 'modelo'), '');
  v_pref   := nullif(btrim(p_resultado ->> 'storage_prefix'), '');
  v_aprof  := coalesce((p_resultado ->> 'aprofundar')::boolean, false);
  v_mot    := p_resultado ->> 'motivo';
  if (p_resultado ->> 'lido_em') is not null then
    begin
      v_lido := (p_resultado ->> 'lido_em')::timestamptz;
    exception when others then
      raise exception 'resultado_invalido: lido_em nao e uma data (o carimbo que a claim devolveu em site.lido_em)'
        using errcode = '22023';
    end;
  end if;
  if v_des is null or v_des not in ('concluido','retentar','configuracao','falhou') then
    raise exception 'resultado_invalido: desfecho e concluido, retentar, configuracao ou falhou (veio %)', coalesce(v_des, 'NULL')
      using errcode = '22023';
  end if;
  if v_mot is not null and v_mot !~ '^[a-z0-9_]{1,60}$' then
    raise exception 'resultado_invalido: motivo e um codigo (a-z, 0-9, _)' using errcode = '22023';
  end if;
  if v_des <> 'concluido' and v_mot is null then
    raise exception 'resultado_invalido: % sem motivo nomeado', v_des using errcode = '22023';
  end if;
  if v_mod is not null and char_length(v_mod) > 100 then
    raise exception 'resultado_invalido: modelo com mais de 100 caracteres' using errcode = '22023';
  end if;

  -- ------------------------------------------------------------- o custo
  if p_custo is null or jsonb_typeof(p_custo) <> 'array' or jsonb_array_length(p_custo) > 50 then
    raise exception 'custo_invalido: uma lista de ate 50 chamadas' using errcode = '22023';
  end if;
  for v_e in select value from jsonb_array_elements(p_custo) loop
    if jsonb_typeof(v_e) <> 'object' then
      raise exception 'custo_invalido: cada chamada e um objeto' using errcode = '22023';
    end if;
    select string_agg(k, ', ' order by k) into v_txt from jsonb_object_keys(v_e) k where k <> all (c_ckeys);
    if v_txt is not null then
      raise exception 'custo_invalido: chave desconhecida (%)', v_txt using errcode = '22023';
    end if;
    foreach v_k in array array['creditos','cost_usd','paginas','status_http','duracao_ms'] loop
      if coalesce(jsonb_typeof(v_e -> v_k), 'null') not in ('number','null') then
        raise exception 'custo_invalido: % e numero', v_k using errcode = '22023';
      end if;
    end loop;
    v_fonte := v_e ->> 'fonte';
    if v_fonte is null or v_fonte not in ('crawl4ai_scrape','crawl4ai_batch','crawl4ai_robots',
                                         'openrouter_site_home','openrouter_site_deep') then
      raise exception 'custo_invalido: fonte desconhecida (%)', coalesce(v_fonte, 'NULL') using errcode = '22023';
    end if;
    if jsonb_typeof(v_e -> 'ok') is distinct from 'boolean' then
      raise exception 'custo_invalido: ok (verdadeiro ou falso) e obrigatorio' using errcode = '22023';
    end if;
    if (v_e ->> 'motivo') is not null and (v_e ->> 'motivo') !~ '^[a-z0-9_]{1,60}$' then
      raise exception 'custo_invalido: motivo e um codigo (a-z, 0-9, _)' using errcode = '22023';
    end if;
    if v_fonte like 'crawl4ai\_%' then
      -- custo desconhecido NAO e zero: o crawl4ai informa os creditos (x-c4-cost)
      if (v_e ->> 'creditos') is null or (v_e ->> 'creditos')::numeric not between 0 and 100000
         or v_e ? 'cost_usd' or v_e ? 'modelo' then
        raise exception 'custo_invalido: chamada do crawl4ai leva creditos >= 0 (e nao cost_usd nem modelo)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'creditos')::numeric * (c_par ->> 'credito_usd')::numeric;
    else
      if (v_e ->> 'cost_usd') is null or (v_e ->> 'cost_usd')::numeric not between 0 and 1000
         or char_length(btrim(coalesce(v_e ->> 'modelo', ''))) not between 1 and 100 or v_e ? 'creditos' then
        raise exception 'custo_invalido: chamada de IA leva cost_usd >= 0 e o modelo usado (e nao creditos)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'cost_usd')::numeric;
    end if;
    foreach v_k in array array['paginas','status_http','duracao_ms'] loop
      if (v_e ->> v_k) is not null and (v_e ->> v_k)::numeric <> trunc((v_e ->> v_k)::numeric) then
        raise exception 'custo_invalido: % e inteiro', v_k using errcode = '22023';
      end if;
    end loop;
    if (v_e ->> 'paginas') is not null and (v_e ->> 'paginas')::numeric not between 0 and 100
       or (v_e ->> 'status_http') is not null and (v_e ->> 'status_http')::numeric not between 100 and 599
       or (v_e ->> 'duracao_ms') is not null and (v_e ->> 'duracao_ms')::numeric not between 0 and 2000000000 then
      raise exception 'custo_invalido: paginas 0-100, status_http 100-599, duracao_ms >= 0' using errcode = '22023';
    end if;
    v_cob := ceil(v_exato * 10000) / 10000;
    v_total := v_total + v_cob;
    v_ncalls := v_ncalls + 1;
    v_calls := v_calls || jsonb_build_array(jsonb_build_object(
      'fonte', v_fonte, 'creditos', v_e -> 'creditos', 'paginas', v_e -> 'paginas', 'exato', v_exato, 'cobrado', v_cob,
      'modelo', nullif(btrim(v_e ->> 'modelo'), ''), 'ok', v_e -> 'ok', 'motivo', v_e -> 'motivo',
      'status_http', v_e -> 'status_http', 'duracao_ms', v_e -> 'duracao_ms'));
  end loop;

  -- ------------------------------------------------------------- o job (trava: job -> rodada -> site)
  if p_dry_run then
    select * into v_job from public.ob_cx_site_jobs where id = p_job_id;
  else
    select * into v_job from public.ob_cx_site_jobs where id = p_job_id for update;
  end if;
  if not found then
    raise exception 'job_inexistente: nao ha job %', p_job_id using errcode = '22023';
  end if;

  -- o resultado tem de caber na etapa (contrato), mesmo que o lease tenha sido perdido
  if v_des = 'concluido' and v_job.etapa = 'home' then
    if v_sit is null or v_sit <> all (public.ob_cx_site_situacoes()) then
      raise exception 'resultado_invalido: situacao desconhecida (%)', coalesce(v_sit, 'NULL') using errcode = '22023';
    end if;
    if v_resumo is not null or v_lido is not null then
      raise exception 'resultado_invalido: resumo e lido_em sao da etapa deep' using errcode = '22023';
    end if;
    if v_dec is not null and v_sit <> 'lido' then
      raise exception 'decisao_sem_leitura: situacao % nao tem decisao (RF-11: falha nunca vira "nao")', v_sit using errcode = '22023';
    end if;
    if v_aprof and (v_sit <> 'lido' or v_dec is null) then
      raise exception 'decisao_sem_leitura: so se aprofunda site lido com decisao (RF-11/RF-14)' using errcode = '22023';
    end if;
    if v_sit = 'lido' and (v_url is null or v_url !~* '^https?://[^\s]+$' or char_length(v_url) > 500) then
      raise exception 'resultado_invalido: site lido exige url_lida http(s) de ate 500 caracteres' using errcode = '22023';
    end if;
    if v_dec is not null and v_mod is null then
      raise exception 'resultado_invalido: decisao sem o modelo usado' using errcode = '22023';
    end if;
  elsif v_des = 'concluido' then
    if v_resumo is null or v_mod is null or v_lido is null then
      raise exception 'resultado_invalido: o aprofundamento concluido leva resumo, o modelo usado e o lido_em da leitura'
        using errcode = '22023';
    end if;
    if v_sit is not null or v_dec is not null or v_aprof or v_url is not null then
      raise exception 'resultado_invalido: situacao, url_lida, decisao e aprofundar sao da etapa home' using errcode = '22023';
    end if;
  elsif v_sit is not null or v_dec is not null or v_resumo is not null or v_aprof then
    raise exception 'resultado_invalido: % nao leva situacao, decisao, resumo nem aprofundar', v_des using errcode = '22023';
  end if;

  -- replay: o mesmo (job, claim) ja foi aplicado (resultado, ou o custo de um lease perdido)
  if v_job.ultimo_claim = p_claim_id
     or exists (select 1 from public.ob_cx_site_calls c where c.claim_id = p_claim_id and c.job_id = p_job_id) then
    return jsonb_build_object('dry_run', p_dry_run, 'job_id', p_job_id, 'replay', true, 'status', v_job.status,
                              'custo_usd', 0, 'chamadas', 0);
  end if;

  if p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = v_job.round_id;
  else
    select * into v_round from public.ob_cx_rounds where id = v_job.round_id for no key update;
  end if;
  v_valido := v_job.status = 'em_voo' and v_job.claim_id = p_claim_id;

  -- ------------------------------------------------------------- o custo, SEMPRE (chamada paga nunca se perde)
  if not p_dry_run and v_ncalls > 0 then
    insert into public.ob_cx_site_calls (round_id, job_id, claim_id, company_slug, fonte, creditos, paginas, cost_usd,
                                         cost_usd_exato, modelo_usado, ok, motivo, status_http, duracao_ms, actor)
    select v_job.round_id, v_job.id, p_claim_id, v_job.company_slug, x.fonte, x.creditos, x.paginas, x.cobrado, x.exato,
           x.modelo, x.ok, x.motivo, x.status_http, x.duracao_ms, v_actor
      from jsonb_to_recordset(v_calls) as x(fonte text, creditos numeric, paginas smallint, exato numeric,
                                            cobrado numeric, modelo text, ok boolean, motivo text,
                                            status_http smallint, duracao_ms integer);
    update public.ob_cx_rounds set spent_usd = spent_usd + v_total where id = v_job.round_id;
  end if;

  if not v_valido then
    -- M2: o lease perdido liquida o seu presumido - troca a presuncao pelo custo real (zero, se a edge nao gastou)
    if not p_dry_run then
      update public.ob_cx_site_presumidos
         set liquidado_em = now(), liquidado_usd = v_total
       where claim_id = p_claim_id and job_id = p_job_id and liquidado_em is null;
      get diagnostics v_liq = row_count;
      if v_total > 0 or v_liq > 0 then
        insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
        values (v_job.round_id, v_round.phase, 'site_claim_perdido', v_actor,
                jsonb_build_object('job_id', v_job.id, 'company_slug', v_job.company_slug, 'etapa', v_job.etapa,
                                   'desfecho', v_des, 'chamadas', v_ncalls, 'custo_usd', v_total,
                                   'presumido_liquidado', v_liq > 0));
      end if;
    else
      select count(*) into v_liq from public.ob_cx_site_presumidos
       where claim_id = p_claim_id and job_id = p_job_id and liquidado_em is null;
    end if;
    return jsonb_build_object('dry_run', p_dry_run, 'job_id', p_job_id, 'round_id', v_job.round_id, 'replay', false,
                              'claim_perdido', true, 'status', v_job.status, 'chamadas', v_ncalls, 'custo_usd', v_total,
                              'presumido_liquidado', v_liq > 0,
                              'gasto_depois_usd', v_round.spent_usd + case when p_dry_run then 0 else v_total end);
  end if;

  -- ------------------------------------------------------------- o desfecho
  v_tent := v_job.tentativas;
  v_lib  := v_job.liberacoes;
  v_mjob := v_mot;
  v_prox := null;
  v_acima := v_total > v_job.reservado_usd;

  if v_des = 'concluido' and v_job.etapa = 'home' then
    v_status := 'feito';
    v_mjob := null;
    v_evento := case when v_sit = 'lido' then 'site_lido'
                     when v_sit in ('sem_site','so_vagas_de_terceiros','nao_e_o_site') then 'site_sem_site'
                     when v_sit in ('bloqueado','bloqueado_robots','robots_inalcancavel','so_login') then 'site_bloqueado'
                     else 'site_fora_do_ar' end;
    v_deep := v_aprof;
  elsif v_des = 'concluido' then
    if p_dry_run then
      select * into v_site from public.ob_cx_sites where company_slug = v_job.company_slug;
    else
      select * into v_site from public.ob_cx_sites where company_slug = v_job.company_slug for update;
    end if;
    if found and v_site.valido_ate > now() and v_site.situacao = 'lido' and v_site.decisao is not null
       and v_site.lido_em = v_lido then
      v_status := 'feito';
      v_mjob := null;
      v_evento := 'site_aprofundado';
    else
      -- m1: a leitura a que o resumo pertence venceu ou foi trocada durante o voo - nada a quem ligar o resumo
      v_status := 'cancelado';
      v_mjob := case when found and v_site.lido_em is distinct from v_lido then 'leitura_trocada' else 'sem_leitura_da_home' end;
      v_evento := 'site_falhou';
    end if;
  elsif v_des = 'retentar' then
    if v_total > 0 then
      v_tent := v_tent + 1;
    else
      v_lib := v_lib + 1;
    end if;
    if v_tent >= (c_par ->> 'tentativas_max')::int then
      v_status := 'falhou';
      v_mjob := 'tentativas_esgotadas';
      v_evento := 'site_falhou';
    elsif v_lib >= (c_par ->> 'liberacoes_max')::int then
      v_status := 'falhou';
      v_mjob := 'provedor_indisponivel';
      v_evento := 'site_falhou';
    else
      v_status := 'pendente';
      v_prox := now() + make_interval(secs => (c_par ->> 'recuo_s')::int);
      v_evento := 'site_retentar';
    end if;
  elsif v_des = 'configuracao' then
    v_status := 'pendente';
    v_evento := case when v_mot ~ '^(no_credit|plan_cap|spend_cap)' then 'site_credito_esgotado' else 'site_configuracao' end;
  else
    v_status := 'falhou';
    v_evento := 'site_falhou';
  end if;

  if not p_dry_run then
    if v_des = 'concluido' and v_job.etapa = 'home' then
      select nullif(btrim(website), '') into v_web from public.ob_cx_companies where company_slug = v_job.company_slug;
      insert into public.ob_cx_sites as s (company_slug, url_cadastro, url_lida, situacao, decisao, resumo, storage_prefix,
                                          modelo_home, modelo_resumo, motivo, lido_em, aprofundado_em, aprofundar)
      values (v_job.company_slug, v_web, v_url, v_sit, v_dec, null, v_pref,
              case when v_dec is not null then v_mod end, null, v_mot, now(), null, v_aprof)
      on conflict (company_slug) do update
         set url_cadastro = excluded.url_cadastro, url_lida = excluded.url_lida, situacao = excluded.situacao,
             decisao = excluded.decisao, resumo = null, storage_prefix = excluded.storage_prefix,
             modelo_home = excluded.modelo_home, modelo_resumo = null, motivo = excluded.motivo,
             lido_em = excluded.lido_em, aprofundado_em = null, aprofundar = excluded.aprofundar;
      if v_deep then
        insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
        values (v_job.round_id, v_job.company_slug, 'deep')
        on conflict (round_id, company_slug, etapa) do nothing;
        get diagnostics v_deepn = row_count;
      end if;
    elsif v_des = 'concluido' and v_status = 'feito' then
      update public.ob_cx_sites
         set resumo = v_resumo, modelo_resumo = v_mod, aprofundado_em = now(),
             storage_prefix = coalesce(v_pref, storage_prefix)
       where company_slug = v_job.company_slug;
    end if;

    update public.ob_cx_site_jobs
       set status = v_status, tentativas = v_tent, liberacoes = v_lib, claim_id = null, lease_ate = null,
           reservado_usd = null, ultimo_claim = p_claim_id, proxima_em = v_prox, motivo = v_mjob
     where id = p_job_id;

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_job.round_id, v_round.phase, v_evento, v_actor,
            jsonb_build_object('job_id', v_job.id, 'company_slug', v_job.company_slug, 'etapa', v_job.etapa,
                               'desfecho', v_des, 'situacao', v_sit, 'motivo', coalesce(v_mjob, v_mot),
                               'status', v_status, 'tentativas', v_tent, 'liberacoes', v_lib, 'chamadas', v_ncalls,
                               'custo_usd', v_total, 'acima_da_reserva', v_acima, 'deep_criado', v_deepn > 0));
  elsif v_deep then
    v_deepn := case when exists (select 1 from public.ob_cx_site_jobs
                                  where round_id = v_job.round_id and company_slug = v_job.company_slug
                                    and etapa = 'deep') then 0 else 1 end;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run,
    'job_id', p_job_id,
    'round_id', v_job.round_id,
    'company_slug', v_job.company_slug,
    'etapa', v_job.etapa,
    'replay', false,
    'claim_perdido', false,
    'desfecho', v_des,
    'evento', v_evento,
    'status', v_status,
    'motivo', v_mjob,
    'situacao', v_sit,
    'tentativas', v_tent,
    'liberacoes', v_lib,
    'deep_criado', v_deepn > 0,
    'chamadas', v_ncalls,
    'custo_usd', v_total,
    'acima_da_reserva', v_acima,
    'gasto_depois_usd', v_round.spent_usd + case when p_dry_run then 0 else v_total end,
    'teto_usd', v_round.budget_usd);
end;
$$;

comment on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) is
  'O ESCRITOR UNICO da leitura do site (v2): cache (com aprofundar), custo de cada chamada (sempre - lease perdido '
  'inclusive, e o presumido daquele claim e liquidado), spent_usd, o deep (aprofundar) e UM evento site_*. O deep '
  'leva lido_em: leitura trocada = cancelado/leitura_trocada. Idempotente por (job, claim). dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 9) ob_cx_site_plan (v2) - o TOTAL (conhecidas + desconhecidas), e o que e estimativa x limite
-- -----------------------------------------------------------------------------
-- custo_pior_caso_usd, a_ler, aprofundar_estimado e tempo_estimado_s sao o TOTAL: as empresas ja conhecidas (dos perfis
-- colhidos) + as desconhecidas (empresas a colher + pessoas sem perfil x a razao empresas/pessoa do cache, com piso
-- de 0,5; sem historico - menos de 20 perfis com empresa -, 1 empresa por pessoa). O custo por empresa e ESTIMATIVA
-- (creditos no maximo + IA pela meta do PRD, uma tentativa); o LIMITE e o teto da rodada: cada empresa so entra em
-- voo com a reserva (por_empresa_usd.*_reserva) dentro do saldo.
create or replace function public.ob_cx_site_plan(p_round_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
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
    'completo', not exists (select 1 from public.ob_cx_site_jobs j
                             where j.round_id = p_round_id and j.status in ('pendente','em_voo')));
end;
$$;

comment on function public.ob_cx_site_plan(uuid) is
  'SO LEITURA (v2). A linha do site no quadro do "sim", sobre o TOTAL (conhecidas + desconhecidas pela razao '
  'empresas/pessoa do cache): a_ler, aprofundar_estimado, custo_pior_caso_usd (ESTIMATIVA - ver custo_base), tempo '
  'pelo ritmo do plano, fila e saldo (com os presumidos). O limite e o teto da rodada.';

-- -----------------------------------------------------------------------------
-- 10) ob_cx_site_kick (v2) - o lease do worker no lugar do "algum job em voo"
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
begin
  -- So o segredo da propria edge (ou um nome de teste que NAO existe): este parametro nao pode virar um jeito de
  -- mandar outro segredo do Vault num header.
  if p_secret_name is distinct from 'LI_PUSH_SECRET' and coalesce(p_secret_name, '') !~ '^t040-ausente-' then
    raise exception 'segredo_invalido: a leitura do site so usa o LI_PUSH_SECRET' using errcode = '22023';
  end if;

  if not public.ob_cx_site_has_work() then
    return jsonb_build_object('chamado', false, 'motivo', 'sem_trabalho');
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
           body := '{"action": "poll"}'::jsonb,
           timeout_milliseconds := 150000)
    into v_req;
  return jsonb_build_object('chamado', true, 'request_id', v_req);
end;
$$;

-- -----------------------------------------------------------------------------
-- 11) m3: soltar o lease do worker no fim do poll (antes de chamar o kick do encadeamento)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_worker_release(
  p_worker_id uuid,
  p_actor     text    default 'ob-cx-site',
  p_dry_run   boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_actor text := btrim(coalesce(p_actor, ''));
  v_n     int := 0;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' or char_length(v_actor) > 60 then
    raise exception 'autor_obrigatorio: diga quem solta o lease (ate 60 caracteres)' using errcode = '22023';
  end if;
  if p_worker_id is null then
    raise exception 'worker_obrigatorio: diga o worker_id que tomou o lease' using errcode = '22023';
  end if;
  if p_dry_run then
    select count(*) into v_n from public.ob_cx_site_worker where id = 1 and worker_id = p_worker_id;
  else
    update public.ob_cx_site_worker set worker_id = null, lease_ate = null where id = 1 and worker_id = p_worker_id;
    get diagnostics v_n = row_count;
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'liberado', v_n > 0);
end;
$$;

comment on function public.ob_cx_site_worker_release(uuid, text, boolean) is
  'Solta o lease do worker da leitura do site (so o do proprio worker_id): o fim do poll chama isto e depois o kick. '
  'dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 12) Blindagem
-- -----------------------------------------------------------------------------
revoke all on function public.ob_cx_site_parametros() from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_reservado(uuid) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_ocupada(text, text, uuid) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_deeps_faltando(uuid[]) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_site_has_work(uuid[]) from public, anon, authenticated;
revoke all on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_site_plan(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_site_kick(text) from public, anon, authenticated;
revoke all on function public.ob_cx_site_worker_release(uuid, text, boolean) from public, anon, authenticated;

grant execute on function public.ob_cx_site_claim(uuid, integer, integer, uuid[], text, boolean) to service_role;
grant execute on function public.ob_cx_site_has_work(uuid[]) to service_role;
grant execute on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_site_plan(uuid) to service_role;
grant execute on function public.ob_cx_site_kick(text) to service_role;
grant execute on function public.ob_cx_site_worker_release(uuid, text, boolean) to service_role;
