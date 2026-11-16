-- =============================================================================
-- 056b_ob_cx_site_local_leitor.sql  -  migration ob_cx_site_v9b_um_leitor_por_analise
-- Tarefa 9.0 de prd-site-empresa-e-ofertas - UM LEITOR POR ANALISE (decisao H da dona, 26/10). O lease do worker deixa
-- de ser uma linha so no sistema inteiro (ob_cx_site_worker, id = 1, feito para o limite do plano da nuvem) e passa a ser
-- POR RODADA: dois leitores, cada um na sua analise, andam juntos; a mesma empresa continua nunca em voo duas vezes (a
-- trava por empresa, ob_cx_site_ocupada, e a mesma, e a trava consultiva da claim continua serializando as claims).
--   1. a tabela de uma linha vira ob_cx_site_worker_v1_obsoleta (fechada: apagar e gesto da dona, depois da 13.0) e nasce
--      ob_cx_site_worker com uma linha por rodada (round_id PK -> ob_cx_rounds, on delete cascade), mesmo RLS/ACL;
--   2. ob_cx_site_claim: gravando, exige a(s) rodada(s) (rodada_obrigatoria) e toma o lease de CADA rodada pedida - so as
--      rodadas cujo lease o worker tem entregam lote (o leitor local pede UMA: a dele);
--   3. ob_cx_site_worker_release: solta todas as rodadas daquele worker.
-- ob_cx_site_has_work e ob_cx_site_kick NAO mudam: o has_work nao depende de quem le (a ocupacao e por empresa) e o kick
-- le "algum lease valido" pelo nome da tabela - agora qualquer leitor em voo (o kick so chama a edge da nuvem, que vira
-- o stub 410 na 9.8; o kick sem a edge e da 11.0). Guarda de md5 dos dois corpos vivos que mudam; prova reversa no
-- 09_task.md. Nenhum objeto removido.
-- =============================================================================

do $guarda$
declare v text;
begin
  select string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname) into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('ob_cx_site_claim', 'ob_cx_site_worker_release');
  if v is distinct from 'ob_cx_site_claim:54c9920a8d67d3942f0b855a80578488,ob_cx_site_worker_release:b718e27c0a3641465e5b2c9a1dc49023' then
    raise exception 'guarda_056b: o corpo vivo nao e o que esta migration conhece (%)', v;
  end if;
end $guarda$;

do $guarda2$
begin
  if to_regclass('public.ob_cx_site_worker_v1_obsoleta') is not null then
    raise exception 'guarda_056b: ob_cx_site_worker_v1_obsoleta ja existe';
  end if;
  if (select count(*) from public.ob_cx_site_worker) <> 1
     or exists (select 1 from public.ob_cx_site_worker where lease_ate > now()) then
    raise exception 'guarda_056b: a linha unica do worker nao esta como esperado (ou a nuvem esta lendo agora)';
  end if;
end $guarda2$;

-- 1. a tabela de uma linha, aposentada e fechada
alter table public.ob_cx_site_worker rename to ob_cx_site_worker_v1_obsoleta;
alter table public.ob_cx_site_worker_v1_obsoleta rename constraint ob_cx_site_worker_pkey to ob_cx_site_worker_v1_obsoleta_pkey;
alter table public.ob_cx_site_worker_v1_obsoleta rename constraint ob_cx_site_worker_um_check to ob_cx_site_worker_v1_obsoleta_um_check;
alter table public.ob_cx_site_worker_v1_obsoleta rename constraint ob_cx_site_worker_lease_check to ob_cx_site_worker_v1_obsoleta_lease_check;
alter trigger ob_cx_site_worker_moddatetime on public.ob_cx_site_worker_v1_obsoleta rename to ob_cx_site_worker_v1_obsoleta_moddatetime;
revoke select on public.ob_cx_site_worker_v1_obsoleta from authenticated, service_role;
comment on table public.ob_cx_site_worker_v1_obsoleta is
  'APOSENTADA na 9.0 (056b): o lease de um worker so no sistema inteiro (a nuvem). O lease passou a ser por rodada em '
  'ob_cx_site_worker. Nada a le nem escreve; apagar e gesto da dona, depois da 13.0.';

-- 2. o lease por rodada
create table public.ob_cx_site_worker (
  round_id    uuid        primary key references public.ob_cx_rounds (id) on delete cascade,
  worker_id   uuid,
  lease_ate   timestamptz,
  updated_at  timestamptz not null default now(),

  constraint ob_cx_site_worker_lease_check check ((worker_id is null) = (lease_ate is null))
);

comment on table public.ob_cx_site_worker is
  'O lease de quem le o site, POR RODADA (9.0, decisao H: um leitor por analise): so o worker com o lease de uma rodada '
  'recebe lote dela na ob_cx_site_claim; solto por ob_cx_site_worker_release no fim do poll; vence sozinho se o leitor '
  'morrer (computador desligado = pausa). A mesma empresa nunca fica em voo duas vezes (ob_cx_site_ocupada).';

create trigger ob_cx_site_worker_moddatetime before update on public.ob_cx_site_worker
  for each row execute function extensions.moddatetime (updated_at);

alter table public.ob_cx_site_worker enable row level security;
revoke all on public.ob_cx_site_worker from anon;
revoke insert, update, delete, truncate, references, trigger, maintain on public.ob_cx_site_worker from authenticated;
revoke insert, update, delete, truncate, references, trigger, maintain on public.ob_cx_site_worker from service_role;
grant select on public.ob_cx_site_worker to authenticated, service_role;
create policy team_read on public.ob_cx_site_worker
  for select to authenticated using ((select public.is_luby_team()));

-- 3. a claim e o release (corpos vivos com as trocas de _056_trocas.json)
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
  v_meus     uuid[];
  v_rodadas  uuid[];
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
  -- 9.0 (decisao H, um leitor por analise): gravando, a claim diz a(s) rodada(s) de quem le - o lease e da analise
  if not p_dry_run and (p_rounds is null or cardinality(p_rounds) = 0 or array_position(p_rounds, null) is not null) then
    raise exception 'rodada_obrigatoria: gravando, a claim diz a rodada (p_rounds = array[round_id]) - o lease e da analise'
      using errcode = '22023';
  end if;
  v_lease := now() + make_interval(secs => p_lease_s);

  -- 9.0: livre = nenhuma das rodadas pedidas com o lease valido de OUTRO worker
  v_livre := not exists (select 1 from public.ob_cx_site_worker w
                          where (p_rounds is null or w.round_id = any (p_rounds))
                            and w.lease_ate > now() and w.worker_id is distinct from p_worker_id);
  v_rodadas := p_rounds;

  if not p_dry_run then
    perform pg_advisory_xact_lock(hashtext('ob_cx_site_claim'));
    -- 9.0 (decisao H): o lease e de CADA rodada pedida (livre, vencido ou o proprio) - so as rodadas cujo lease este worker
    -- tem entregam lote; outro leitor em outra analise anda junto. A trava por empresa (ob_cx_site_ocupada) nao muda: a
    -- trava acima serializa as claims, entao a mesma empresa nunca fica em voo duas vezes.
    insert into public.ob_cx_site_worker as w (round_id, worker_id, lease_ate)
    select x.r, p_worker_id, v_lease
      from (select distinct r from unnest(p_rounds) r) x
     where exists (select 1 from public.ob_cx_rounds o where o.id = x.r)
    on conflict (round_id) do update
       set worker_id = excluded.worker_id, lease_ate = excluded.lease_ate
     where w.lease_ate is null or w.lease_ate <= now() or w.worker_id = excluded.worker_id;
    select coalesce(array_agg(w.round_id), '{}'::uuid[]) into v_meus
      from public.ob_cx_site_worker w where w.worker_id = p_worker_id and w.round_id = any (p_rounds);
    v_rodadas := v_meus;
    if cardinality(v_meus) = 0 then
      return jsonb_build_object('dry_run', false, 'worker_ocupado', true, 'lease_ate', null, 'itens', '[]'::jsonb,
                                'entregues', 0, 'reaproveitados', 0, 'sem_home', 0, 'esgotados', 0,
                                'mesma_empresa_em_voo', 0, 'presumidos', 0, 'aprofundamentos_criados', 0, 'homes_criadas', 0,
                                'rodadas_sem_saldo', '[]'::jsonb);
    end if;
  end if;

  -- 5.0 (5.2): a empresa colhida com site entra na fila aqui - o job home que falta na rodada ativa (o mesmo "sim" da
  -- etapa 5), como o deep que falta (CX-99); a leitura ainda valida fecha como reaproveitado no laco abaixo
  if p_dry_run then
    select count(*) into v_homes from public.ob_cx_site_homes_faltando(v_rodadas);
  else
    insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
    select f.round_id, f.company_slug, 'home' from public.ob_cx_site_homes_faltando(v_rodadas) f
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

  for v_job in execute v_sql using v_rodadas loop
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
    select count(*) into v_deeps from public.ob_cx_site_deeps_faltando(v_rodadas);
  else
    insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
    select f.round_id, f.company_slug, 'deep' from public.ob_cx_site_deeps_faltando(v_rodadas) f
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
$function$
;

CREATE OR REPLACE FUNCTION public.ob_cx_site_worker_release(p_worker_id uuid, p_actor text DEFAULT 'ob-cx-site'::text, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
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
    select count(*) into v_n from public.ob_cx_site_worker where worker_id = p_worker_id;
  else
    update public.ob_cx_site_worker set worker_id = null, lease_ate = null where worker_id = p_worker_id;
    get diagnostics v_n = row_count;
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'liberado', v_n > 0);
end;
$function$
;

-- a conferencia do que ficou (o md5 dos corpos novos, calculado do arquivo antes de aplicar)
do $confere$
declare v text;
begin
  select string_agg(p.proname || ':' || md5(p.prosrc), ',' order by p.proname) into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.proname in ('ob_cx_site_claim', 'ob_cx_site_worker_release');
  if v is distinct from 'ob_cx_site_claim:deaf7459357987080b92bfd18655ce9d,ob_cx_site_worker_release:d4335b9d39c94fa691a0d6bc71d9fecf' then
    raise exception 'confere_056b: o corpo gravado nao e o deste arquivo (%)', v;
  end if;
end $confere$;
