-- =============================================================================
-- 041_ob_cx_site_funcoes.sql  -  migration ob_cx_site_v1b_funcoes (tarefa 2.0 de prd-site-empresa-e-ofertas)
--
-- As funcoes da leitura do site, INERTES (nenhum cron, nenhuma edge as chama ao fim da 2.0):
--   ob_cx_site_parametros   - precos, tetos e ritmo (o plano gratuito do crawl4ai) num lugar so
--   ob_cx_site_reserva_usd  - o teto que um job prende enquanto esta em voo (o maximo de UMA empresa)
--   ob_cx_site_pior_caso_usd- o que o plano projeta por empresa (creditos no maximo + IA estimada)
--   ob_cx_site_reservado    - quanto do teto da rodada esta preso em job em voo
--   ob_cx_site_saldo        - teto - gasto - preso no enriquecimento - preso no site
--   ob_cx_site_rodada_ativa - rodada em 'enriquecendo', autorizada e nao parada por configuracao
--   ob_cx_site_destino      - o que a claim faz com um job (entregar, reaproveitar, sem_home, esgotar)
--   ob_cx_site_teto_avisado - o evento site_teto_insuficiente ja foi gravado desde o ultimo andamento
--   ob_cx_site_plan         - SO LEITURA: empresas a ler e reaproveitadas, custo pior caso, tempo pelo ritmo
--   ob_cx_site_claim        - o lease (FOR UPDATE SKIP LOCKED), com reserva x saldo; dry_run padrao true
--   ob_cx_site_apply        - O ESCRITOR UNICO: cache, custo, spent_usd, evento; idempotente por (job, claim)
--   ob_cx_site_has_work     - ha o que a claim faria (o kick so chama a edge com isso)
--   ob_cx_site_kick         - o despertar no molde do ob_cx_enrich_poll_kick (segredo do Vault), SEM cron
--   view ob_cx_cost_daily   - + o ramo do site (crawl4ai_*, openrouter_site_*), lido de ob_cx_site_calls
--
-- RESERVA x SALDO (RF-22, "como na etapa 5"): o site respeita o teto da rodada (a IA da nota nao). Um job so entra em
-- voo se a reserva dele (o maximo de uma empresa) cabe no saldo = teto - gasto real - o preso em run aberto da Apify
-- (ob_cx_enrich_reservado, chamada como esta) - o preso nos jobs em voo. O apply troca a reserva pelo custo REAL.
-- Quando nada cabe, a claim grava site_teto_insuficiente UMA vez (o molde M6 da 3.0) e o has_work dorme.
-- ATENCAO: o lado do enriquecimento ainda NAO enxerga a reserva do site (ob_cx_enrich_reserve/_has_work sao funcoes vivas):
-- somar as duas e a ligacao da 5.0.
--
-- IDEMPOTENCIA: cada claim gera um claim_id por job. O apply do mesmo (job, claim) de novo e "replay" e nao grava
-- nada. Lease perdido (o job foi entregue de novo) = claim_perdido: o custo PAGO e gravado mesmo assim (uma vez, pela
-- marca claim_id em ob_cx_site_calls), o resultado nao.
-- TENTATIVAS: no maximo 2 PAGAS por job - retentar com custo, ou lease que expirou (presume-se que gastou). A 2a
-- esgota (falhou/tentativas_esgotadas) e o job nunca mais e entregue. Devolucao sem custo (429/503/rede) recua
-- 5 min e tem teto de 5 (falhou/provedor_indisponivel): sem laco de edge enquanto o provedor esta fora.
-- CONFIGURACAO (402 do crawl4ai, segredo): o job volta para a fila sem contar nada e a rodada PARA (evento
-- site_credito_esgotado | site_configuracao) ate um site_retomado ou uma nova autorizacao.
-- ORDEM DAS TRAVAS: job -> rodada -> site, no apply; a claim trava job (SKIP LOCKED) e so referencia a rodada pela FK
-- do evento - sem ciclo.
--
-- Blindagem: SECURITY DEFINER e search_path fixo nas RPCs, EXECUTE so para service_role; ajudantes fechados (guarda
-- 006). lock_timeout = 5s nas que escrevem. dry_run DEFAULT true e ultimo argumento; NULL e recusado (CX-23).
-- Sem DROP nem TRUNCATE. Contratos CX-87.. em conexoes/README.md.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) Parametros, reserva e pior caso
-- -----------------------------------------------------------------------------
-- Precos medidos na sonda (20/10): 0,5 credito por pagina, credito x US$ 0,001; decisao da home pelo jev ~US$ 0,007
-- (mediana); aprofundamento ~US$ 0,04-0,05 (Sonnet). ia_estimada = a meta do PRD por empresa (US$ 0,01 home, US$ 0,05
-- aprofundamento) - e o que o PLANO projeta. ia_max = 2 chamadas pagas com folga - e o que a RESERVA prende.
-- Ritmo: o plano gratuito do crawl4ai (10 leituras/min, 2 simultaneas - techspec, Dependencias). A edge le o seu
-- ritmo de CRAWL4AI_POR_MINUTO / CRAWL4AI_SIMULTANEAS; trocar de plano = mudar la E aqui.
-- tentativas_max/liberacoes_max: os CHECKs de ob_cx_site_jobs (2 e 5) sao a ultima linha - mudar aqui exige mudar la.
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
    'home', jsonb_build_object('creditos_max', 2, 'ia_estimada_usd', 0.01, 'ia_max_usd', 0.03, 'segundos', 15),
    'deep', jsonb_build_object('creditos_max', 25, 'paginas_max', 20, 'ia_estimada_usd', 0.05, 'ia_max_usd', 0.12,
                               'segundos', 40),
    'ritmo', jsonb_build_object('por_minuto', 10, 'simultaneas', 2, 'plano', 'gratuito'))
$$;

comment on function public.ob_cx_site_parametros() is
  'Precos, tetos e ritmo da leitura do site num lugar so: credito US$ 0,001; home 2 creditos + IA 0,01 (plano) / 0,03 '
  '(reserva); deep 25 creditos + IA 0,05 / 0,12; 2 tentativas pagas, 5 devolucoes, recuo 300 s; ritmo do plano '
  'gratuito (10/min, 2 simultaneas).';

-- O teto que UM job prende em voo: creditos no maximo + IA no maximo, para cima em 4 casas.
create or replace function public.ob_cx_site_reserva_usd(p_etapa text)
returns numeric
language sql
immutable
set search_path = public, pg_temp
as $$
  select ceil(((p -> p_etapa ->> 'creditos_max')::numeric * (p ->> 'credito_usd')::numeric
               + (p -> p_etapa ->> 'ia_max_usd')::numeric) * 10000) / 10000
    from (select public.ob_cx_site_parametros() as p) x
   where p_etapa in ('home','deep')
$$;

-- O que o plano projeta por empresa: creditos no maximo + IA estimada.
create or replace function public.ob_cx_site_pior_caso_usd(p_etapa text)
returns numeric
language sql
immutable
set search_path = public, pg_temp
as $$
  select ceil(((p -> p_etapa ->> 'creditos_max')::numeric * (p ->> 'credito_usd')::numeric
               + (p -> p_etapa ->> 'ia_estimada_usd')::numeric) * 10000) / 10000
    from (select public.ob_cx_site_parametros() as p) x
   where p_etapa in ('home','deep')
$$;

-- -----------------------------------------------------------------------------
-- 2) Ajudantes de estado (os mesmos para plan, claim, has_work e kick)
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_reservado(p_round_id uuid)
returns numeric
language sql
stable
set search_path = public, pg_temp
as $$
  select coalesce(sum(j.reservado_usd), 0)
    from public.ob_cx_site_jobs j
   where j.round_id = p_round_id and j.status = 'em_voo'
$$;

create or replace function public.ob_cx_site_saldo(p_round_id uuid)
returns numeric
language sql
stable
set search_path = public, pg_temp
as $$
  select r.budget_usd - r.spent_usd - public.ob_cx_enrich_reservado(r.id) - public.ob_cx_site_reservado(r.id)
    from public.ob_cx_rounds r
   where r.id = p_round_id
$$;

-- A rodada anda a fila do site: em 'enriquecendo', com o ULTIMO evento de autorizacao = enriquecimento_autorizado
-- (o mesmo "sim" da etapa 5, RF-07; enriquecimento_cancelado para), e sem parada por configuracao depois da
-- ultima autorizacao/retomada.
create or replace function public.ob_cx_site_rodada_ativa(p_round_id uuid)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select coalesce((
    select r.phase = 'enriquecendo'
       and (select e.event_type from public.ob_cx_events e
             where e.round_id = r.id and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
             order by e.id desc limit 1) = 'enriquecimento_autorizado'
       and not exists (
             select 1 from public.ob_cx_events e
              where e.round_id = r.id and e.event_type in ('site_credito_esgotado','site_configuracao')
                and e.id > coalesce((select max(x.id) from public.ob_cx_events x
                                      where x.round_id = r.id
                                        and x.event_type in ('enriquecimento_autorizado','site_retomado')), 0))
      from public.ob_cx_rounds r
     where r.id = p_round_id), false)
$$;

-- O que a claim faz com um job (NULL = nao e trabalho agora: em voo com lease valido, recuo, ou fim):
--   reaproveitar - home de empresa com leitura valida (< 90 dias), ou deep de empresa ja aprofundada e valida
--   sem_home     - deep sem leitura valida da home com decisao (nao ha o que aprofundar)
--   esgotar      - lease expirado na 2a tentativa (a expirada conta como paga)
--   entregar     - o resto: vai para o lease
create or replace function public.ob_cx_site_destino(p_job public.ob_cx_site_jobs)
returns text
language sql
stable
set search_path = public, pg_temp
as $$
  select case
    when not ((p_job.status = 'pendente' and (p_job.proxima_em is null or p_job.proxima_em <= now()))
              or (p_job.status = 'em_voo' and p_job.lease_ate <= now())) then null
    when p_job.etapa = 'home' and s.valido then 'reaproveitar'
    when p_job.etapa = 'deep' and s.valido and s.aprofundado_em is not null then 'reaproveitar'
    when p_job.etapa = 'deep' and not coalesce(s.valido and s.situacao = 'lido' and s.decisao is not null, false)
      then 'sem_home'
    when p_job.status = 'em_voo'
         and p_job.tentativas + 1 >= (public.ob_cx_site_parametros() ->> 'tentativas_max')::int then 'esgotar'
    else 'entregar'
  end
    from (select 1) um
    left join lateral (select x.valido_ate > now() as valido, x.situacao, x.decisao, x.aprofundado_em
                         from public.ob_cx_sites x where x.company_slug = p_job.company_slug) s on true
$$;

-- O aviso de teto ja foi dado desde o ultimo andamento da rodada (autorizacao, retomada ou qualquer outro site_*).
create or replace function public.ob_cx_site_teto_avisado(p_round_id uuid)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.ob_cx_events e
     where e.round_id = p_round_id and e.event_type = 'site_teto_insuficiente'
       and e.id > coalesce((select max(x.id) from public.ob_cx_events x
                             where x.round_id = p_round_id
                               and (x.event_type in ('enriquecimento_autorizado','site_retomado')
                                    or (x.event_type like 'site\_%' and x.event_type <> 'site_teto_insuficiente'))), 0))
$$;

-- -----------------------------------------------------------------------------
-- 3) ob_cx_site_plan - SO LEITURA: o quadro da linha do site antes do "sim" (RF-07/RF-22)
-- -----------------------------------------------------------------------------
-- As empresas da rodada sao as dos perfis dos itens 'listado' (como o plano da etapa 5). a_ler = com site no cadastro
-- e sem leitura valida (fora as que ja falharam nesta rodada); reuso = com leitura valida (qualquer situacao).
-- custo_pior_caso_usd = a_ler x (home) + aprofundar_estimado x (deep), por empresa = creditos no maximo + IA estimada.
-- aprofundar_estimado: pela proporcao do cache (aprofundadas / lidas com decisao) quando ha historico suficiente; sem
-- historico, TODAS (pior caso). Tempo pelo ritmo: o maior entre o limite por minuto e a simultaneidade.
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
  v_aprof      int;
  v_base       text;
  v_home_usd   numeric := public.ob_cx_site_pior_caso_usd('home');
  v_deep_usd   numeric := public.ob_cx_site_pior_caso_usd('deep');
  v_custo      numeric;
  v_custo_desc numeric;
  v_res_enr    numeric;
  v_res_site   numeric;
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

  -- pessoas ainda sem perfil: cada uma pode trazer uma empresa nova (desconhecida ate a colheita)
  select count(*) into v_sem_perfil
    from public.ob_cx_round_items it
   where it.round_id = p_round_id and it.status = 'listado'
     and not exists (select 1 from public.ob_cx_profiles p where p.public_identifier = it.public_identifier);

  select count(*) into v_deep_fila
    from public.ob_cx_site_jobs j
   where j.round_id = p_round_id and j.etapa = 'deep' and j.status in ('pendente','em_voo');

  select count(*) filter (where situacao = 'lido' and decisao is not null),
         count(*) filter (where aprofundado_em is not null)
    into v_hist_dec, v_hist_aprof
    from public.ob_cx_sites;
  if v_hist_dec >= (c_par ->> 'historico_minimo')::int then
    v_aprof := ceil(v_a_ler * v_hist_aprof::numeric / v_hist_dec)::int + v_deep_fila;
    v_base := 'historico';
  else
    v_aprof := v_a_ler + v_deep_fila;
    v_base := 'pior_caso';
  end if;

  v_custo := v_a_ler * v_home_usd + v_aprof * v_deep_usd;
  v_custo_desc := (v_a_colher + v_sem_perfil) * (v_home_usd + v_deep_usd);
  v_tempo := ceil(greatest(
               (v_a_ler + v_aprof) * 60.0 / (c_par -> 'ritmo' ->> 'por_minuto')::numeric,
               (v_a_ler * (c_par -> 'home' ->> 'segundos')::numeric + v_aprof * (c_par -> 'deep' ->> 'segundos')::numeric)
                 / (c_par -> 'ritmo' ->> 'simultaneas')::numeric));

  v_res_enr  := public.ob_cx_enrich_reservado(p_round_id);
  v_res_site := public.ob_cx_site_reservado(p_round_id);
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
    'a_ler', v_a_ler,
    'reuso', v_reuso,
    'aprofundar_estimado', v_aprof,
    'aprofundar_base', v_base,
    'custo_pior_caso_usd', v_custo,
    'custo_desconhecidas_pior_caso_usd', v_custo_desc,
    'tempo_estimado_s', v_tempo,
    'empresas', jsonb_build_object(
      'da_rodada', v_da_rodada, 'a_ler', v_a_ler, 'reuso', v_reuso, 'reuso_com_resumo', v_reuso_res,
      'sem_site_no_cadastro', v_sem_site, 'a_colher', v_a_colher, 'falharam_nesta_rodada', v_falharam,
      'pessoas_sem_perfil', v_sem_perfil),
    'por_empresa_usd', jsonb_build_object('home', v_home_usd, 'deep', v_deep_usd,
                                          'reserva_home', public.ob_cx_site_reserva_usd('home'),
                                          'reserva_deep', public.ob_cx_site_reserva_usd('deep')),
    'ritmo', c_par -> 'ritmo',
    'fila', v_fila,
    'orcamento', jsonb_build_object(
      'teto_usd', v_round.budget_usd, 'gasto_usd', v_round.spent_usd, 'reservado_enriquecimento_usd', v_res_enr,
      'reservado_site_usd', v_res_site, 'saldo_usd', v_saldo, 'cabe_no_teto', v_custo <= v_saldo),
    'completo', not exists (select 1 from public.ob_cx_site_jobs j
                             where j.round_id = p_round_id and j.status in ('pendente','em_voo')));
end;
$$;

comment on function public.ob_cx_site_plan(uuid) is
  'SO LEITURA. A linha do site no quadro do "sim": empresas a ler e reaproveitadas (< 90 dias), aprofundar estimado, '
  'custo pior caso (creditos no maximo x US$ 0,001 + IA estimada), tempo pelo ritmo do plano, fila e saldo.';

-- -----------------------------------------------------------------------------
-- 4) ob_cx_site_claim - o lease
-- -----------------------------------------------------------------------------
-- Global (todas as rodadas ativas), na ordem de chegada. Uma claim por vez (trava de transacao), e cada linha com
-- FOR UPDATE SKIP LOCKED: um apply em andamento nao segura a fila. No caminho, fecha o que nao e trabalho
-- (reaproveitado, deep sem home, lease expirado na 2a tentativa). Nunca entrega: empresa com leitura valida, job com
-- 2 tentativas pagas, a mesma empresa/etapa ja em voo (em qualquer rodada), nem job cuja reserva nao cabe no saldo.
-- dry_run: o mesmo percurso sem travar e sem gravar (as reservas desta chamada contam por rodada, em memoria).
create or replace function public.ob_cx_site_claim(
  p_limit   integer default 4,
  p_lease_s integer default 180,
  p_actor   text    default 'ob-cx-site',
  p_dry_run boolean default true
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
  v_n        int := 0;
  v_reuso    int := 0;
  v_semhome  int := 0;
  v_esg      int := 0;
  v_ocupada  int := 0;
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
  if p_limit is null or p_limit not between 1 and 20 then
    raise exception 'limite_invalido: o lote e de 1 a 20 empresas (veio %)', coalesce(p_limit::text, 'NULL') using errcode = '22023';
  end if;
  if p_lease_s is null or p_lease_s not between 30 and 900 then
    raise exception 'lease_invalido: o lease e de 30 a 900 segundos (veio %)', coalesce(p_lease_s::text, 'NULL') using errcode = '22023';
  end if;
  v_lease := now() + make_interval(secs => p_lease_s);

  if not p_dry_run then
    perform pg_advisory_xact_lock(hashtext('ob_cx_site_claim'));
  end if;

  v_sql := 'select j.* from public.ob_cx_site_jobs j'
        || ' where j.status in (''pendente'',''em_voo'')'
        || '   and public.ob_cx_site_destino(j) is not null'
        || '   and public.ob_cx_site_rodada_ativa(j.round_id)'
        || ' order by j.created_at, j.id'
        || case when p_dry_run then '' else ' for update of j skip locked' end;

  for v_job in execute v_sql loop
    exit when v_n >= p_limit;
    -- de novo depois da trava: o estado que vale e o da linha travada
    v_dest := public.ob_cx_site_destino(v_job);
    continue when v_dest is null;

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

    -- entregar: a mesma empresa/etapa nunca fica em voo duas vezes (outra rodada ou esta mesma chamada)
    if (v_job.company_slug || '|' || v_job.etapa) = any (v_pegos)
       or exists (select 1 from public.ob_cx_site_jobs o
                   where o.company_slug = v_job.company_slug and o.etapa = v_job.etapa
                     and o.status = 'em_voo' and o.id <> v_job.id) then
      v_ocupada := v_ocupada + 1;
      continue;
    end if;

    -- reserva x saldo: a reserva antiga do proprio job (lease expirado) nao conta contra ele
    v_res := public.ob_cx_site_reserva_usd(v_job.etapa);
    v_saldo := public.ob_cx_site_saldo(v_job.round_id) + coalesce(v_job.reservado_usd, 0)
               - coalesce((v_local ->> v_job.round_id::text)::numeric, 0);
    if v_res > v_saldo then
      if not v_job.round_id = any (v_semsaldo) then
        v_semsaldo := array_append(v_semsaldo, v_job.round_id);
      end if;
      continue;
    end if;

    v_tent := v_job.tentativas + case when v_job.status = 'em_voo' then 1 else 0 end;
    v_pegos := array_append(v_pegos, v_job.company_slug || '|' || v_job.etapa);
    v_n := v_n + 1;
    if p_dry_run then
      v_claim := null;
      v_local := jsonb_set(v_local, array[v_job.round_id::text],
                           to_jsonb(coalesce((v_local ->> v_job.round_id::text)::numeric, 0) + v_res));
    else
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
    'lease_ate', case when p_dry_run then null else v_lease end,
    'itens', v_itens,
    'entregues', v_n,
    'reaproveitados', v_reuso,
    'sem_home', v_semhome,
    'esgotados', v_esg,
    'mesma_empresa_em_voo', v_ocupada,
    'rodadas_sem_saldo', to_jsonb(v_semsaldo));
end;
$$;

comment on function public.ob_cx_site_claim(integer, integer, text, boolean) is
  'O lease da fila do site: ate p_limit jobs (1-20) por p_lease_s (30-900 s), FOR UPDATE SKIP LOCKED, um claim_id '
  'por job. Nunca entrega leitura valida (fecha como reaproveitado), job com 2 tentativas pagas, empresa ja em voo, '
  'nem reserva acima do saldo (avisa site_teto_insuficiente uma vez). dry_run DEFAULT true: nada trava nem grava.';

-- -----------------------------------------------------------------------------
-- 5) ob_cx_site_apply - O ESCRITOR UNICO
-- -----------------------------------------------------------------------------
-- p_resultado: {desfecho: concluido|retentar|configuracao|falhou, situacao, url_lida, decisao, modelo, resumo,
--               storage_prefix, aprofundar, motivo} - nenhuma outra chave (texto de pagina nao entra por engano).
--   concluido/home: situacao obrigatoria; decisao so com 'lido' (RF-11); aprofundar so com 'lido' + decisao -> cria o
--                   job 'deep' da mesma rodada (RF-14 e decidido pela edge). Grava ob_cx_sites (lido_em = agora).
--   concluido/deep: resumo + modelo; grava resumo/aprofundado_em na leitura valida da home.
--   retentar      : com custo conta tentativa (2a = falhou/tentativas_esgotadas); sem custo conta devolucao (5a =
--                   falhou/provedor_indisponivel); volta para a fila com recuo de 5 min.
--   configuracao  : volta para a fila sem contar nada e a rodada PARA (site_credito_esgotado | site_configuracao).
--   falhou        : fim sem leitura (a pessoa segue so com o LinkedIn, RF-11).
-- p_custo: [{fonte, creditos (crawl4ai) | cost_usd + modelo (OpenRouter), paginas, ok, motivo, status_http, duracao_ms}]
--   crawl4ai: custo = creditos x US$ 0,001. Tudo cobrado para cima em 4 casas. Gravado SEMPRE (lease perdido inclusive).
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
                                     'aprofundar','motivo'];
  c_ckeys   constant text[] := array['fonte','creditos','cost_usd','modelo','paginas','ok','motivo','status_http',
                                     'duracao_ms'];
  c_situ    constant text[] := array['lido','sem_site','so_vagas_de_terceiros','fora_do_ar','bloqueado_robots',
                                     'robots_inalcancavel','sem_conteudo','so_login','nao_e_o_site'];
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
  foreach v_k in array array['desfecho','situacao','url_lida','modelo','storage_prefix','motivo'] loop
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
    if v_sit is null or v_sit <> all (c_situ) then
      raise exception 'resultado_invalido: situacao desconhecida (%)', coalesce(v_sit, 'NULL') using errcode = '22023';
    end if;
    if v_resumo is not null then
      raise exception 'resultado_invalido: resumo e da etapa deep' using errcode = '22023';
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
    if v_resumo is null or v_mod is null then
      raise exception 'resultado_invalido: o aprofundamento concluido leva resumo e o modelo usado' using errcode = '22023';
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
    if not p_dry_run and v_total > 0 then
      insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
      values (v_job.round_id, v_round.phase, 'site_claim_perdido', v_actor,
              jsonb_build_object('job_id', v_job.id, 'company_slug', v_job.company_slug, 'etapa', v_job.etapa,
                                 'desfecho', v_des, 'chamadas', v_ncalls, 'custo_usd', v_total));
    end if;
    return jsonb_build_object('dry_run', p_dry_run, 'job_id', p_job_id, 'round_id', v_job.round_id, 'replay', false,
                              'claim_perdido', true, 'status', v_job.status, 'chamadas', v_ncalls, 'custo_usd', v_total,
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
                     when v_sit in ('bloqueado_robots','robots_inalcancavel','so_login') then 'site_bloqueado'
                     else 'site_fora_do_ar' end;
    v_deep := v_aprof;
  elsif v_des = 'concluido' then
    if p_dry_run then
      select * into v_site from public.ob_cx_sites where company_slug = v_job.company_slug;
    else
      select * into v_site from public.ob_cx_sites where company_slug = v_job.company_slug for update;
    end if;
    if found and v_site.valido_ate > now() and v_site.situacao = 'lido' and v_site.decisao is not null then
      v_status := 'feito';
      v_mjob := null;
      v_evento := 'site_aprofundado';
    else
      -- a leitura da home expirou ou mudou durante o voo: nada a quem ligar o resumo
      v_status := 'cancelado';
      v_mjob := 'sem_leitura_da_home';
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
                                          modelo_home, modelo_resumo, motivo, lido_em, aprofundado_em)
      values (v_job.company_slug, v_web, v_url, v_sit, v_dec, null, v_pref,
              case when v_dec is not null then v_mod end, null, v_mot, now(), null)
      on conflict (company_slug) do update
         set url_cadastro = excluded.url_cadastro, url_lida = excluded.url_lida, situacao = excluded.situacao,
             decisao = excluded.decisao, resumo = null, storage_prefix = excluded.storage_prefix,
             modelo_home = excluded.modelo_home, modelo_resumo = null, motivo = excluded.motivo,
             lido_em = excluded.lido_em, aprofundado_em = null;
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
  'O ESCRITOR UNICO da leitura do site: grava o cache (ob_cx_sites), o custo de cada chamada (ob_cx_site_calls, '
  'sempre - lease perdido inclusive), soma em spent_usd, cria o deep (aprofundar) e grava UM evento site_*. '
  'Idempotente por (job, claim): repetir e replay. RF-11 imposto: decisao so com site lido. dry_run DEFAULT true.';

-- -----------------------------------------------------------------------------
-- 6) has_work e kick - o despertar (molde do ob_cx_enrich_poll_kick), SEM cron nesta tarefa
-- -----------------------------------------------------------------------------
-- Ha trabalho = ha job numa rodada ativa que a claim entregaria ou fecharia. Job que nao cabe no saldo so conta ate o
-- aviso de teto ser gravado (acorda a edge UMA vez para a claim avisar; depois dorme).
create or replace function public.ob_cx_site_has_work()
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
       and public.ob_cx_site_rodada_ativa(j.round_id)
       and case public.ob_cx_site_destino(j)
             when 'entregar' then public.ob_cx_site_reserva_usd(j.etapa)
                                    <= public.ob_cx_site_saldo(j.round_id) + coalesce(j.reservado_usd, 0)
                                  or not public.ob_cx_site_teto_avisado(j.round_id)
             when 'reaproveitar' then true
             when 'sem_home' then true
             when 'esgotar' then true
             else false
           end)
$$;

-- O despertar: so faz net.http_post -> ob-cx-site {action:"poll"} quando ha trabalho E nenhum worker em voo (um por
-- vez; o fim de um poll com trabalho chama este kick, e o lease expirado devolve a vez). LI_PUSH_SECRET lido do Vault
-- aqui, com os dois erros separados - a licao do poller IMAP:
--   secret_lookup_failed - a leitura do Vault deu erro (transitorio: o proximo ciclo tenta)
--   secret_ausente       - o Vault respondeu e o segredo nao existe (configuracao)
-- SEM CRON na 2.0: o cron ob_cx_site_poll (minuto 35) e o encadeamento sao da 5.0, com o "sim" da dona.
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
  if exists (select 1 from public.ob_cx_site_jobs where status = 'em_voo' and lease_ate > now()) then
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

comment on function public.ob_cx_site_kick(text) is
  'O despertar da leitura do site: so faz net.http_post -> ob-cx-site {action:"poll"} quando ob_cx_site_has_work() e '
  'nenhum job esta em voo com lease valido. LI_PUSH_SECRET do Vault; secret_lookup_failed (transitorio) x '
  'secret_ausente (configuracao). Sem cron na 2.0.';

-- -----------------------------------------------------------------------------
-- 7) ob_cx_cost_daily - + o ramo do site (estado atual da view; a 009 tem a versao da 3.0)
-- -----------------------------------------------------------------------------
-- Mesmas colunas: o ramo do site agrupa ob_cx_site_calls por dia (America/Sao_Paulo), rodada e fonte (crawl4ai_scrape,
-- crawl4ai_batch, crawl4ai_robots, openrouter_site_home, openrouter_site_deep); itens = paginas; falhas = chamadas com
-- ok = false. O teto preso nos jobs em voo aparece em ob_cx_site_plan (orcamento.reservado_site_usd), nao aqui.
create or replace view public.ob_cx_cost_daily
with (security_invoker = true)
as
select (coalesce(r.harvested_at, r.created_at) at time zone 'America/Sao_Paulo')::date as dia,
       r.round_id,
       'apify_' || r.kind                                       as fonte,
       count(*)::int                                            as chamadas,
       coalesce(sum(r.items_received), 0)::int                  as itens,
       coalesce(sum(r.cost_usd), 0)::numeric(12,4)              as custo_usd,
       -- a MESMA regra de ob_cx_enrich_reservado: run aberto, ou inicio incerto (pode estar gastando)
       coalesce(sum(r.max_charge_usd) filter (where r.cost_usd is null
                                                and (r.status in ('iniciado','rodando','sucedido')
                                                     or r.error_code = 'inicio_incerto')), 0)::numeric(12,4) as reservado_usd,
       count(*) filter (where r.status in ('falhou','cancelado'))::int as falhas
  from public.ob_cx_enrich_runs r
 group by 1, 2, 3
union all
select (a.created_at at time zone 'America/Sao_Paulo')::date,
       a.round_id,
       'openrouter_' || a.purpose,
       count(*)::int,
       0,
       sum(a.cost_usd)::numeric(12,4),
       0::numeric(12,4),
       0
  from public.ob_cx_ai_calls a
 group by 1, 2, 3
union all
select (c.created_at at time zone 'America/Sao_Paulo')::date,
       c.round_id,
       c.fonte,
       count(*)::int,
       coalesce(sum(c.paginas), 0)::int,
       sum(c.cost_usd)::numeric(12,4),
       0::numeric(12,4),
       count(*) filter (where not c.ok)::int
  from public.ob_cx_site_calls c
 group by 1, 2, 3;

comment on view public.ob_cx_cost_daily is
  'Custo por dia (America/Sao_Paulo), rodada e fonte (apify_profile, apify_company, openrouter_<finalidade>, '
  'crawl4ai_scrape|batch|robots, openrouter_site_home|deep): chamadas, itens (paginas no site), custo REAL e teto ainda '
  'preso em run aberto da Apify. security_invoker.';

-- -----------------------------------------------------------------------------
-- 8) Blindagem (guarda 006 pelo prefixo; EXECUTE so para service_role nas RPCs)
-- -----------------------------------------------------------------------------
-- Os ajudantes sao chamados so de dentro das RPCs SECURITY DEFINER (rodam como o dono): fechados tambem para o
-- service_role, que recebe EXECUTE pelo default privileges do schema public.
revoke all on function public.ob_cx_site_parametros() from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_reserva_usd(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_pior_caso_usd(text) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_reservado(uuid) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_saldo(uuid) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_rodada_ativa(uuid) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_destino(public.ob_cx_site_jobs) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_teto_avisado(uuid) from public, anon, authenticated, service_role;
revoke all on function public.ob_cx_site_plan(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_site_claim(integer, integer, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_site_has_work() from public, anon, authenticated;
revoke all on function public.ob_cx_site_kick(text) from public, anon, authenticated;

grant execute on function public.ob_cx_site_plan(uuid) to service_role;
grant execute on function public.ob_cx_site_claim(integer, integer, text, boolean) to service_role;
grant execute on function public.ob_cx_site_apply(uuid, uuid, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_site_has_work() to service_role;
grant execute on function public.ob_cx_site_kick(text) to service_role;
