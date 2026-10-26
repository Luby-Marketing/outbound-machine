-- =============================================================================
-- 045d_ob_cx_site_review_5_0.sql
-- Catalogo de ofertas e leitura do site das empresas  |  Tarefa 5.0 - o tratamento do review (05_task_review.md, 22/10/2026)
--
-- O review achou tres buracos na promessa "a triagem espera os sites e a fila anda sozinha" e quatro menores. Aqui, o lado
-- da fila e dos planos (a triagem esta na 047b):
--
--   M1  ob_cx_site_pendencia: `nao_autorizada` - a rodada que NUNCA recebeu o "sim" (nenhum enriquecimento_autorizado nem
--       _cancelado) e tem empresa com site sem leitura valida. Antes, sem o "sim" a pendencia so contava o job em voo, e a
--       triagem passava sem ler site nenhum (o corte de concorrente sumia). O plano do site so diz `completo` com ela zero.
--   M2  ob_cx_site_pendencia: `sem_saldo` e a parada `site_teto_insuficiente` - o teto que acabou no meio (a claim avisou e
--       o job pendente nao cabe no saldo) deixava a triagem dizendo "termine o enriquecimento" sem fim. E o plano do site
--       ganhou a MARGEM DA RESERVA (`orcamento.margem_reserva_usd`: ate `simultaneas` jobs presos juntos, cada um com a
--       reserva - no deep 0,145 contra 0,075 estimados): `cabe_no_teto` = estimativa + margem <= saldo; o plano da etapa 5
--       soma a margem no total (`custo_projetado.site_margem_reserva_usd`) - o total que o start compara com o saldo.
--   M3  ob_cx_site_apply (v8): o `sem_tempo` sem custo so nao conta quando e TARDIO e o 1o seguido do job. O que nao caberia
--       nem com o poll inteiro (a edge v12 manda `sem_tempo_no_inicio`) conta e recua, e na 5a devolucao fecha
--       `falhou/nao_cabe_no_poll`; o 2o tardio seguido tambem conta (a rede para o caminho que a edge nao classifica). Antes
--       (045c), um deep que nunca cabia voltava toda hora pelo cron, sem fim, e a triagem esperava para sempre.
--   m3  ob_cx_enrich_reserve: o "sim" com tudo reaproveitado so grava `so_site: true` quando a Apify tambem nao cobra nada
--       (sem empresa a buscar); senao quem autoriza e a reserva do run de empresa do mesmo start.
--   m4  ob_cx_site_parametros: a IA estimada da home e a MEDIDA (0,018, mediana das integracoes), nao a meta do PRD (0,01) -
--       a estimativa por empresa vai de 0,012 a 0,020; a reserva nao muda. E o plano do site diz a espera do cron
--       (`mais_espera_do_cron_ate_min: 60`), como a linha da Apify diz a dela (20).
--
-- Funcoes vivas que MUDAM (create or replace a partir do corpo vivo de 22/10 ~15:40 UTC; cada troca aparece uma vez no
-- corpo de antes; a prova reversa por md5 esta no Tratamento do 05_task_review.md): ob_cx_site_parametros,
-- ob_cx_site_pendencia, ob_cx_site_plan, ob_cx_site_apply (da feature do site; o cron ob_cx_site_poll chama o kick, que
-- nao muda) e ob_cx_enrich_plan, ob_cx_enrich_reserve (a etapa 5 - a edge ob-cx-enrich chama o plano e a reserva).
-- Nenhuma funcao fora do prefixo ob_cx_ muda. Nenhum objeto removido, nenhuma tabela esvaziada.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.ob_cx_site_parametros()
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE PARALLEL SAFE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'credito_usd', 0.001,
    'tentativas_max', 2,
    'liberacoes_max', 5,
    'recuo_s', 300,
    'historico_minimo', 20,
    'razao_empresas_min', 0.5,
    'lease_s', 420,
    -- review m4 da 5.0: a IA estimada da home e a MEDIDA (mediana US$ 0,018 por empresa nas integracoes da 3.0 e da 5.0),
    -- nao a meta do PRD (0,01); a reserva (ia_max_usd) nao muda
    'home', jsonb_build_object('creditos_max', 2, 'ia_estimada_usd', 0.018, 'ia_max_usd', 0.03, 'segundos', 15),
    'deep', jsonb_build_object('creditos_max', 25, 'paginas_max', 20, 'ia_estimada_usd', 0.05, 'ia_max_usd', 0.12,
                               'segundos', 40),
    'ritmo', jsonb_build_object('por_minuto', 10, 'simultaneas', 2, 'plano', 'gratuito'))
$function$;

comment on function public.ob_cx_site_parametros() is
  'Precos, tetos e ritmo da leitura do site num lugar so: credito US$ 0,001; home 2 creditos + IA 0,018 (plano: a mediana '
  'medida - review m4 da 5.0) / 0,03 (reserva); deep 25 creditos + IA 0,05 / 0,12; 2 tentativas pagas, 5 devolucoes, recuo '
  '300 s; ritmo do plano gratuito (10/min, 2 simultaneas).';

CREATE OR REPLACE FUNCTION public.ob_cx_site_pendencia(p_round_id uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO 'public', 'pg_temp'
AS $function$
  -- 5.0 (5.4): o que ainda falta ler do site NESTA rodada - a regra unica da espera da triagem (ob_cx_screen), do
  -- completo do plano do site e do plano da etapa 5. Com a rodada em leitura (enriquecendo + o ultimo evento de
  -- autorizacao e enriquecimento_autorizado): os jobs abertos (pendente/em_voo), as homes que a claim ainda vai criar e os
  -- deeps que faltam a quem reaproveitou a home. Sem leitura (antes do "sim", depois do enriquecimento_cancelado, ou fora
  -- de enriquecendo): so o job em voo com lease valido (a edge esta no meio dele). Parada por configuracao (credito ou
  -- conta) = em leitura e nao ativa: os jobs ficam pendentes e a triagem espera ate retomar ou cancelar o site.
  -- Review da 5.0 (045d): M1 - a rodada que NUNCA recebeu o "sim" (nenhum evento de autorizacao nem de cancelamento) e
  -- tem empresa com site sem leitura valida: `nao_autorizada` = quantas (a triagem recusa com o motivo nomeado; o "sim"
  -- CANCELADO segue nao segurando - e decisao explicita). M2 - o teto que acabou no meio: com o aviso dado
  -- (site_teto_insuficiente) e job pendente cuja reserva nao cabe no saldo, `sem_saldo` = quantos e a leitura esta
  -- PARADA com parou_por = site_teto_insuficiente (a saida: cancelar o resto do site ou uma rodada com teto maior).
  with r as (
    select x.id, x.phase,
           coalesce((select e.event_type from public.ob_cx_events e
                      where e.round_id = x.id and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')
                      order by e.id desc limit 1) = 'enriquecimento_autorizado', false) as autorizada,
           public.ob_cx_site_rodada_ativa(x.id) as ativa,
           not exists (select 1 from public.ob_cx_events e
                        where e.round_id = x.id
                          and e.event_type in ('enriquecimento_autorizado','enriquecimento_cancelado')) as nunca_autorizada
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
             order by e.id desc limit 1) as ultima_parada,
           case when public.ob_cx_site_teto_avisado(r.id)
                then (select count(*) from public.ob_cx_site_jobs j
                       where j.round_id = r.id and j.status = 'pendente'
                         and public.ob_cx_site_reserva_usd(j.etapa) > public.ob_cx_site_saldo(r.id))::int
                else 0 end as sem_saldo,
           case when r.nunca_autorizada
                then (select count(distinct p.company_slug) from public.ob_cx_round_items it
                        join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
                        join public.ob_cx_companies co on co.company_slug = p.company_slug
                        left join public.ob_cx_sites s on s.company_slug = p.company_slug
                       where it.round_id = r.id and it.status = 'listado'
                         and nullif(btrim(coalesce(co.website, '')), '') is not null
                         and not coalesce(s.valido_ate > now(), false))::int
                else 0 end as nao_autorizada
      from r
  )
  select jsonb_build_object(
           'autorizada', c.autorizada,
           'ativa', c.ativa,
           'parada', c.em_leitura and (not c.ativa or c.sem_saldo > 0),
           'parou_por', case when c.em_leitura and not c.ativa then c.ultima_parada
                             when c.em_leitura and c.sem_saldo > 0 then 'site_teto_insuficiente' end,
           'sem_saldo', case when c.em_leitura then c.sem_saldo else 0 end,
           'nao_autorizada', c.nao_autorizada,
           'jobs_abertos', case when c.em_leitura then c.abertos else c.em_voo_vivo end,
           'homes_a_criar', case when c.em_leitura then c.homes else 0 end,
           'deeps_a_criar', case when c.em_leitura then c.deeps else 0 end,
           'pendentes', case when c.em_leitura then c.abertos + c.homes + c.deeps else c.em_voo_vivo end)
    from c
$function$;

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
  v_margem     numeric;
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
  -- review M2 da 5.0: a MARGEM DA RESERVA - a claim so entrega com a reserva inteira no saldo (no deep, quase o dobro da
  -- estimativa) e ate `simultaneas` jobs ficam presos juntos; no fim da fila o teto tem de caber a estimativa + essa
  -- diferenca dos ultimos (os deeps primeiro), senao os ultimos ficam pendentes sem saldo (site_teto_insuficiente)
  v_margem := least((c_par -> 'ritmo' ->> 'simultaneas')::int, v_aprof_con + v_aprof_desc)
                * (public.ob_cx_site_reserva_usd('deep') - v_deep_usd)
              + least(greatest((c_par -> 'ritmo' ->> 'simultaneas')::int - (v_aprof_con + v_aprof_desc), 0), v_a_ler + v_desc)
                * (public.ob_cx_site_reserva_usd('home') - v_home_usd);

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
    -- review m4 da 5.0: sem o kick depois do "sim", a 1a leitura espera o cron ob_cx_site_poll (de hora em hora)
    'mais_espera_do_cron_ate_min', 60,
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
      'margem_reserva_usd', v_margem, 'cabe_no_teto', v_custo + v_margem <= v_saldo),
    -- 5.0 (m4 da 2.0): completo = nada a ler nesta rodada - os jobs abertos E as homes/deeps que a claim ainda vai
    -- criar (ob_cx_site_pendencia, a regra da triagem). Antes do "sim" nao ha leitura em curso: completo vale com
    -- autorizado = false - quem quer saber se a leitura ja comecou le os dois. Review M1 da 5.0: antes do "sim", a
    -- empresa com site sem leitura valida (pendencia.nao_autorizada) tambem deixa completo falso.
    'pendencia', v_pend,
    'completo', (v_pend ->> 'pendentes')::int = 0 and (v_pend ->> 'nao_autorizada')::int = 0);
end;
$function$;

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
  v_site_marg  numeric;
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
  -- review M2 da 5.0: a margem da reserva do site (ob_cx_site_plan) entra no total e no cabe_no_teto - e o total que o
  -- start da ob-cx-enrich compara com o saldo antes de gastar
  v_site_marg := coalesce((v_site -> 'orcamento' ->> 'margem_reserva_usd')::numeric, 0);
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
      'site_margem_reserva_usd', v_site_marg,
      'total_pior_caso_usd', v_custo_p + v_custo_cmax + v_site_usd + v_site_marg,
      'preco_perfil_usd', public.ob_cx_apify_item_usd('profile'),
      'preco_empresa_usd', public.ob_cx_apify_item_usd('company'),
      'preco_run_empresa_usd', public.ob_cx_apify_run_usd('company')),
    'orcamento', jsonb_build_object(
      'teto_usd', v_round.budget_usd, 'gasto_usd', v_round.spent_usd, 'reservado_usd', v_reservado + v_res_site,
      'reservado_enriquecimento_usd', v_reservado, 'reservado_site_usd', v_res_site,
      'saldo_usd', v_saldo, 'cabe_no_teto', v_custo_p + v_custo_cmax + v_site_usd + v_site_marg <= v_saldo),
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
      -- review m3 da 5.0: so quando a Apify tambem nao vai cobrar nada - com empresa a buscar, quem autoriza e a reserva
      -- do run de empresa (a chamada `company` do mesmo start), e o `so_site: true` diria o contrario na trilha
      if v_site and v_aut is distinct from 'enriquecimento_autorizado'
         and (p_kind = 'company' or not exists (select 1 from public.ob_cx_enrich_candidates(p_round_id, 'company'))) then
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

CREATE OR REPLACE FUNCTION public.ob_cx_site_apply(p_job_id uuid, p_claim_id uuid, p_resultado jsonb, p_custo jsonb DEFAULT '[]'::jsonb, p_actor text DEFAULT 'ob-cx-site'::text, p_dry_run boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
 SET lock_timeout TO '5s'
AS $function$
declare
  c_par     constant jsonb := public.ob_cx_site_parametros();
  c_chaves  constant text[] := array['desfecho','situacao','url_lida','decisao','modelo','resumo','storage_prefix',
                                     'aprofundar','motivo','lido_em','redirecionado'];
  c_ckeys   constant text[] := array['fonte','creditos','cost_usd','modelo','paginas','ok','motivo','status_http',
                                     'duracao_ms','tokens_entrada','tokens_saida','tokens_raciocinio'];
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
  v_redir   boolean;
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
  if coalesce(jsonb_typeof(p_resultado -> 'redirecionado'), 'null') not in ('boolean','null') then
    raise exception 'resultado_invalido: redirecionado e verdadeiro ou falso' using errcode = '22023';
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
  v_redir  := (p_resultado ->> 'redirecionado')::boolean;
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
    foreach v_k in array array['creditos','cost_usd','paginas','status_http','duracao_ms','tokens_entrada','tokens_saida',
                               'tokens_raciocinio'] loop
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
         or v_e ? 'cost_usd' or v_e ? 'modelo' or v_e ? 'tokens_entrada' or v_e ? 'tokens_saida' or v_e ? 'tokens_raciocinio' then
        raise exception 'custo_invalido: chamada do crawl4ai leva creditos >= 0 (e nao cost_usd, modelo nem tokens)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'creditos')::numeric * (c_par ->> 'credito_usd')::numeric;
    else
      if (v_e ->> 'cost_usd') is null or (v_e ->> 'cost_usd')::numeric not between 0 and 1000
         or char_length(btrim(coalesce(v_e ->> 'modelo', ''))) not between 1 and 100 or v_e ? 'creditos' then
        raise exception 'custo_invalido: chamada de IA leva cost_usd >= 0 e o modelo usado (e nao creditos)' using errcode = '22023';
      end if;
      v_exato := (v_e ->> 'cost_usd')::numeric;
    end if;
    foreach v_k in array array['paginas','status_http','duracao_ms','tokens_entrada','tokens_saida','tokens_raciocinio'] loop
      if (v_e ->> v_k) is not null and (v_e ->> v_k)::numeric <> trunc((v_e ->> v_k)::numeric) then
        raise exception 'custo_invalido: % e inteiro', v_k using errcode = '22023';
      end if;
    end loop;
    if (v_e ->> 'paginas') is not null and (v_e ->> 'paginas')::numeric not between 0 and 100
       or (v_e ->> 'status_http') is not null and (v_e ->> 'status_http')::numeric not between 100 and 599
       or (v_e ->> 'duracao_ms') is not null and (v_e ->> 'duracao_ms')::numeric not between 0 and 2000000000 then
      raise exception 'custo_invalido: paginas 0-100, status_http 100-599, duracao_ms >= 0' using errcode = '22023';
    end if;
    -- m2 (review da 3.0): os tokens da chamada de IA (entrada, saida, raciocinio), para medir de onde vem o custo
    if (v_e ->> 'tokens_entrada') is not null and (v_e ->> 'tokens_entrada')::numeric not between 0 and 10000000
       or (v_e ->> 'tokens_saida') is not null and (v_e ->> 'tokens_saida')::numeric not between 0 and 10000000
       or (v_e ->> 'tokens_raciocinio') is not null and (v_e ->> 'tokens_raciocinio')::numeric not between 0 and 10000000 then
      raise exception 'custo_invalido: tokens de 0 a 10 milhoes' using errcode = '22023';
    end if;
    v_cob := ceil(v_exato * 10000) / 10000;
    v_total := v_total + v_cob;
    v_ncalls := v_ncalls + 1;
    v_calls := v_calls || jsonb_build_array(jsonb_build_object(
      'fonte', v_fonte, 'creditos', v_e -> 'creditos', 'paginas', v_e -> 'paginas', 'exato', v_exato, 'cobrado', v_cob,
      'modelo', nullif(btrim(v_e ->> 'modelo'), ''), 'ok', v_e -> 'ok', 'motivo', v_e -> 'motivo',
      'status_http', v_e -> 'status_http', 'duracao_ms', v_e -> 'duracao_ms', 'tokens_entrada', v_e -> 'tokens_entrada',
      'tokens_saida', v_e -> 'tokens_saida', 'tokens_raciocinio', v_e -> 'tokens_raciocinio'));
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
    -- m11 (review da 3.0): redirecionado diz se o endereco do cadastro levou a outro dominio - so com o endereco lido
    if v_redir is not null and v_url is null then
      raise exception 'resultado_invalido: redirecionado so com url_lida' using errcode = '22023';
    end if;
    -- m7 (review da 2.0, 042b): o conteudo da decisao e o do RF-09, fechado - o codigo da regra, nunca o valor
    -- 042e: e so a VERSAO 2 se grava (a 1, de motivo livre, fica no CHECK so para as linhas de antes)
    if v_dec is not null then
      v_txt := coalesce(public.ob_cx_site_decisao_erro(v_dec),
                        case when v_dec -> 'versao' is distinct from '2'::jsonb then 'versao_1_so_registro' end);
      if v_txt is not null then
        raise exception 'resultado_invalido: decisao fora do contrato do RF-09 (%)', v_txt using errcode = '22023';
      end if;
    end if;
    -- RF-14 no banco (042b): aprofundar so com bom alvo = sim, ou nao com confianca baixa - e nunca concorrente.
    -- 5.0 (decisao 13 da dona, a rede de protecao): tambem o "nao" de quem e potencial cliente (e nao e concorrente)
    if v_aprof and (v_dec #>> '{concorrente,valor}' = 'sim'
                    or not coalesce(v_dec #>> '{bom_alvo,valor}' = 'sim'
                                    or (v_dec #>> '{bom_alvo,valor}' = 'nao' and v_dec #>> '{bom_alvo,confianca}' = 'baixa')
                                    or (v_dec #>> '{bom_alvo,valor}' = 'nao' and v_dec #>> '{potencial_cliente,valor}' = 'sim'),
                                    false)) then
      raise exception 'resultado_invalido: aprofundar so com bom alvo = sim, ou nao com confianca baixa ou de potencial cliente, e nunca concorrente (RF-14)'
        using errcode = '22023';
    end if;
  elsif v_des = 'concluido' then
    if v_resumo is null or v_mod is null or v_lido is null then
      raise exception 'resultado_invalido: o aprofundamento concluido leva resumo, o modelo usado e o lido_em da leitura'
        using errcode = '22023';
    end if;
    if v_sit is not null or v_dec is not null or v_aprof or v_url is not null or v_redir is not null then
      raise exception 'resultado_invalido: situacao, url_lida, decisao, aprofundar e redirecionado sao da etapa home' using errcode = '22023';
    end if;
    -- 044c (m7 do review da 2.0): o conteudo do resumo e o do RF-16, fechado - o codigo da regra, nunca o valor
    v_txt := public.ob_cx_site_resumo_erro(v_resumo);
    if v_txt is not null then
      raise exception 'resultado_invalido: resumo fora do contrato do RF-16 (%)', v_txt using errcode = '22023';
    end if;
    -- 044c: o Markdown da leitura mora em <company_slug>/<lido_em>/ - o prefixo de outra leitura nao e aceito
    if v_pref is not null and v_pref is distinct from public.ob_cx_site_prefixo(v_job.company_slug, v_lido) then
      raise exception 'resultado_invalido: storage_prefix e o da leitura (ob_cx_site_prefixo: <company_slug>/<lido_em>/)'
        using errcode = '22023';
    end if;
  elsif v_sit is not null or v_dec is not null or v_resumo is not null or v_aprof or v_redir is not null then
    raise exception 'resultado_invalido: % nao leva situacao, decisao, resumo, aprofundar nem redirecionado', v_des using errcode = '22023';
  end if;
  if v_pref is not null and not (v_des = 'concluido' and v_job.etapa = 'deep') then
    raise exception 'resultado_invalido: storage_prefix so no aprofundamento concluido' using errcode = '22023';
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
                                         cost_usd_exato, modelo_usado, ok, motivo, status_http, duracao_ms, actor,
                                         tokens_entrada, tokens_saida, tokens_raciocinio)
    select v_job.round_id, v_job.id, p_claim_id, v_job.company_slug, x.fonte, x.creditos, x.paginas, x.cobrado, x.exato,
           x.modelo, x.ok, x.motivo, x.status_http, x.duracao_ms, v_actor,
           x.tokens_entrada, x.tokens_saida, x.tokens_raciocinio
      from jsonb_to_recordset(v_calls) as x(fonte text, creditos numeric, paginas smallint, exato numeric,
                                            cobrado numeric, modelo text, ok boolean, motivo text,
                                            status_http smallint, duracao_ms integer, tokens_entrada integer,
                                            tokens_saida integer, tokens_raciocinio integer);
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
    -- 5.0 (achado da integracao, 22/10): `sem_tempo` SEM custo e o prazo do PROPRIO poll (o job chegou tarde demais para
    -- caber), nao o provedor - nao conta devolucao e volta SEM recuo: o kick do fim do poll ve o trabalho e o poll
    -- seguinte o pega com o tempo inteiro. Com recuo, a cadeia parava (o has_work dormia 5 min e so o cron de hora em
    -- hora acordava) e cada poll gastava uma devolucao de cada deep - na 5a, falhou/provedor_indisponivel, o diagnostico
    -- errado. A edge (v11) para a faixa depois dele (nada de laco no mesmo poll). Com custo, e tentativa paga (como antes).
    -- Review M3 da 5.0 (045d, apply v8): so o 1o `sem_tempo` TARDIO seguido do job nao conta. O que nao caberia nem com o
    -- poll inteiro a edge (v12) manda `sem_tempo_no_inicio`: conta e recua, e na 5a fecha falhou/nao_cabe_no_poll. E o
    -- 2o tardio seguido (o job ja tinha voltado `sem_tempo` - o poll seguinte o pega primeiro, pela ordem da claim, e ele
    -- de novo nao coube) tambem conta e recua: a rede para qualquer caminho que a edge nao saiba classificar.
    if v_total > 0 then
      v_tent := v_tent + 1;
    elsif v_mot = 'sem_tempo' and v_job.motivo is distinct from 'sem_tempo' then
      null;
    else
      v_lib := v_lib + 1;
    end if;
    if v_tent >= (c_par ->> 'tentativas_max')::int then
      v_status := 'falhou';
      v_mjob := 'tentativas_esgotadas';
      v_evento := 'site_falhou';
    elsif v_lib >= (c_par ->> 'liberacoes_max')::int then
      v_status := 'falhou';
      v_mjob := case when v_total = 0 and v_mot in ('sem_tempo', 'sem_tempo_no_inicio') then 'nao_cabe_no_poll'
                     else 'provedor_indisponivel' end;
      v_evento := 'site_falhou';
    else
      v_status := 'pendente';
      v_prox := case when v_total = 0 and v_mot = 'sem_tempo' and v_job.motivo is distinct from 'sem_tempo' then null
                     else now() + make_interval(secs => (c_par ->> 'recuo_s')::int) end;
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
                                          modelo_home, modelo_resumo, motivo, lido_em, aprofundado_em, aprofundar,
                                          redireciona_outro_dominio, invalidado_em)
      values (v_job.company_slug, v_web, v_url, v_sit, v_dec, null, v_pref,
              case when v_dec is not null then v_mod end, null, v_mot, now(), null, v_aprof, v_redir, null)
      on conflict (company_slug) do update
         set url_cadastro = excluded.url_cadastro, url_lida = excluded.url_lida, situacao = excluded.situacao,
             decisao = excluded.decisao, resumo = null, storage_prefix = excluded.storage_prefix,
             modelo_home = excluded.modelo_home, modelo_resumo = null, motivo = excluded.motivo,
             lido_em = excluded.lido_em, aprofundado_em = null, aprofundar = excluded.aprofundar,
             redireciona_outro_dominio = excluded.redireciona_outro_dominio, invalidado_em = null;
      if v_deep then
        -- 044c: o deep desta rodada que ja terminou (feito, falhou ou cancelado - era da leitura ANTERIOR) volta a
        -- pendente, como um pedido novo; pendente ou em voo fica como esta
        insert into public.ob_cx_site_jobs (round_id, company_slug, etapa)
        values (v_job.round_id, v_job.company_slug, 'deep')
        on conflict (round_id, company_slug, etapa) do update
           set status = 'pendente', motivo = null, proxima_em = null, tentativas = 0, liberacoes = 0
         where public.ob_cx_site_jobs.status in ('feito', 'falhou', 'cancelado');
        get diagnostics v_deepn = row_count;
      end if;
    elsif v_des = 'concluido' and v_status = 'feito' then
      update public.ob_cx_sites
         set resumo = v_resumo, modelo_resumo = v_mod, aprofundado_em = now(), storage_prefix = v_pref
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
                                    and etapa = 'deep' and status in ('pendente', 'em_voo')) then 0 else 1 end;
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
$function$;
