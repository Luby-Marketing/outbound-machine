-- =============================================================================
-- 012_ob_cx_enrich_review.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 3.0 - tratamento do review (03_task_review.md)
--
-- So objetos ob_cx_* (nenhuma tabela ou funcao viva do motor). Sem DROP nem TRUNCATE: o conector do
-- MCP recusa migration com comando destrutivo. A 009_ob_cx_enrich_apply.sql ja reflete o estado final.
--
--   M1/M7  no maximo 2 tentativas PAGAS por chave (perfil ou empresa): quem esgota sai da fila, e o
--          perfil vira sem_dado/'tentativas_esgotadas' - sem laco pagando o mesmo erro a cada ciclo.
--   M7     casamento da linha tambem pela forma CANONICA da chave (decodifica %XX, NFC, minusculas):
--          53 das 811 chaves da rede de teste tem caractere fora do ASCII.
--   M2     custo sempre arredondado PARA CIMA em 4 casas (Apify e IA); o custo exato da IA fica em
--          ob_cx_ai_calls.cost_usd_exato.
--   M3     inicio_incerto PRENDE as chaves junto com o teto (nao paga duas vezes pelo mesmo grupo), e
--          ob_cx_enrich_resolve_incerto concilia: liga o run achado na Apify ou libera. O cancel nao
--          zera mais o run sem runId: marca, e o started devolve cancelar = true para a edge abortar.
--   M5     os contadores da colheita (elo pessoa -> empresa, nao_pedidos, repetidos, vazios) somam em
--          ob_cx_enrich_runs.harvest_stats e vao para o evento run_colhido.
--   M6     teto insuficiente na colheita automatica registra o evento teto_insuficiente_auto (uma vez).
--   m1     a colheita trava rodada -> run (a mesma ordem do cancel): sem deadlock entre os dois.
--   m2     a reserva serializa por trava global (duas rodadas da mesma pessoa nao pagam duas vezes).
--   m4     linha que casa mas vem vazia nao conta como colhida (vira vazio; no fim, nao encontrado).
--
-- APLICADO em 2026-10-15 como ob_cx_enrich_apply_v3_review (em partes, como a 009), e o has_work do fim
-- deste arquivo como ob_cx_enrich_apply_v4_has_work.
-- =============================================================================

-- ------------------------------------------------------------------ DDL aditiva
alter table public.ob_cx_enrich_runs add column if not exists harvest_stats jsonb;
alter table public.ob_cx_enrich_runs add constraint ob_cx_enrich_runs_harvest_stats_check
  check (harvest_stats is null or (jsonb_typeof(harvest_stats) = 'object' and char_length(harvest_stats::text) <= 1024));
-- O que foi COBRADO do teto (arredondado para cima) fica em cost_usd; o custo exato informado, aqui.
alter table public.ob_cx_ai_calls add column if not exists cost_usd_exato numeric(14,8);

-- ------------------------------------------------------------------ ajudantes
-- %XX -> bytes UTF-8. Entrada que nao decodifica volta como veio (nunca erro no meio da colheita).
create or replace function public.ob_cx_url_decode(p text)
returns text language plpgsql immutable set search_path = public, pg_temp
as $$
declare
  r bytea := ''::bytea;
  i integer := 1;
  n integer := char_length(coalesce(p, ''));
  c text;
begin
  if p is null or position('%' in p) = 0 then
    return p;
  end if;
  while i <= n loop
    c := substr(p, i, 1);
    if c = '%' and i + 2 <= n and substr(p, i + 1, 2) ~ '^[0-9A-Fa-f]{2}$' then
      r := r || decode(substr(p, i + 1, 2), 'hex');
      i := i + 3;
    else
      r := r || convert_to(c, 'UTF8');
      i := i + 1;
    end if;
  end loop;
  return convert_from(r, 'UTF8');
exception when others then
  return p;
end;
$$;

-- A forma canonica de uma chave para casar a linha com o pedido: %XX decodificado, NFC, minusculas.
create or replace function public.ob_cx_ident_canon(p text)
returns text language sql immutable set search_path = public, pg_temp
as $$ select lower(normalize(btrim(public.ob_cx_url_decode(coalesce(p, ''))), NFC)) $$;

-- Soma, chave a chave, dois objetos de contadores (o que nao e numero e ignorado).
create or replace function public.ob_cx_jsonb_soma(a jsonb, b jsonb)
returns jsonb language sql immutable set search_path = public, pg_temp
as $$
  select coalesce(jsonb_object_agg(k, coalesce(case when jsonb_typeof(a->k) = 'number' then (a->>k)::numeric end, 0)
                                    + coalesce(case when jsonb_typeof(b->k) = 'number' then (b->>k)::numeric end, 0)),
                  '{}'::jsonb)
    from (select jsonb_object_keys(coalesce(a, '{}'::jsonb)) k
          union
          select jsonb_object_keys(coalesce(b, '{}'::jsonb))) ks
$$;

-- Quantas vezes a chave foi a um run que RODOU na Apify e voltou sem ela (zero_linhas, FAILED,
-- teto do run). Recusa no inicio e cancelamento nao contam: nao foram tentativas pagas.
create or replace function public.ob_cx_enrich_tentativas(p_kind text, p_key text)
returns integer language sql stable set search_path = public, pg_temp
as $$
  select count(*)::int
    from public.ob_cx_enrich_requests q
    join public.ob_cx_enrich_runs r on r.id = q.run_id
   where q.kind = p_kind and q.key = p_key and q.status = 'falhou' and r.apify_run_id is not null
$$;

-- A chave nao pode ir a um run novo: ja esta num pedido aberto (de QUALQUER rodada), num run de
-- inicio incerto (pode estar sendo cobrada), ou esgotou as 2 tentativas pagas.
create or replace function public.ob_cx_enrich_chave_presa(p_kind text, p_key text)
returns boolean language sql stable set search_path = public, pg_temp
as $$
  select exists (select 1 from public.ob_cx_enrich_requests q
                   join public.ob_cx_enrich_runs r on r.id = q.run_id
                  where q.kind = p_kind and q.key = p_key and q.status = 'pedido'
                    and (r.status in ('iniciado','rodando','sucedido')
                         or (r.error_code = 'inicio_incerto' and r.cost_usd is null)))
      or public.ob_cx_enrich_tentativas(p_kind, p_key) >= 2
$$;

-- ------------------------------------------------------------------ candidatos
create or replace function public.ob_cx_enrich_candidates(p_round_id uuid, p_kind text)
returns table (chave text, retentar boolean)
language sql stable set search_path = public, pg_temp
as $$
  select it.public_identifier, it.status = 'sem_dado'
    from public.ob_cx_round_items it
   where p_kind = 'profile'
     and it.round_id = p_round_id
     and (it.status = 'listado'
          or (it.status = 'sem_dado' and it.motivo in ('enriquecimento_falhou','enriquecimento_cancelado')))
     and not exists (select 1 from public.ob_cx_profiles p where p.public_identifier = it.public_identifier)
     and not public.ob_cx_enrich_chave_presa('profile', it.public_identifier)
  union all
  select distinct p.company_slug, false
    from public.ob_cx_round_items it
    join public.ob_cx_profiles p on p.public_identifier = it.public_identifier
   where p_kind = 'company'
     and it.round_id = p_round_id
     and it.status = 'listado'
     and p.company_slug is not null
     and not exists (select 1 from public.ob_cx_companies c where c.company_slug = p.company_slug)
     and not exists (select 1 from public.ob_cx_enrich_requests q
                      where q.kind = 'company' and q.key = p.company_slug and q.status = 'nao_encontrado')
     and not public.ob_cx_enrich_chave_presa('company', p.company_slug)
$$;

-- ------------------------------------------------------------------ funcoes revistas
create or replace function public.ob_cx_enrich_plan(p_round_id uuid)
returns jsonb
language plpgsql stable security definer
set search_path = public, pg_temp
as $$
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
  v_saldo     := v_round.budget_usd - v_round.spent_usd - v_reservado;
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
      'total_pior_caso_usd', v_custo_p + v_custo_cmax,
      'preco_perfil_usd', public.ob_cx_apify_item_usd('profile'),
      'preco_empresa_usd', public.ob_cx_apify_item_usd('company'),
      'preco_run_empresa_usd', public.ob_cx_apify_run_usd('company')),
    'orcamento', jsonb_build_object(
      'teto_usd', v_round.budget_usd, 'gasto_usd', v_round.spent_usd, 'reservado_usd', v_reservado,
      'saldo_usd', v_saldo, 'cabe_no_teto', v_custo_p + v_custo_cmax <= v_saldo),
    'tempo_medido', jsonb_build_object(
      'runs_medidos', v_runs_med,
      'segundos_por_perfil', round(v_seg_p, 3),
      'segundos_por_empresa', round(v_seg_c, 3),
      'segundos_estimados', case when v_seg_p is null then null
                                 else round((v_p_buscar + v_p_retentar) * v_seg_p
                                            + coalesce((v_p_buscar + v_p_retentar) * v_seg_c, 0)) end,
      'mais_espera_do_cron_ate_min', 20),
    'runs_abertos', v_runs_ab,
    'completo', v_runs_ab = 0 and v_p_buscar = 0 and v_c_buscar = 0 and v_p_andando = 0
  );
end;
$$;

create or replace function public.ob_cx_enrich_reserve(
  p_round_id  uuid,
  p_kind      text,
  p_max_items integer default 500,
  p_auto      boolean default false,
  p_actor     text    default 'ob-cx-enrich',
  p_dry_run   boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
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
    return v_base || jsonb_build_object('nada_a_fazer', true, 'bloqueio', null);
  end if;

  v_teto := ceil((v_n * public.ob_cx_apify_item_usd(p_kind) + public.ob_cx_apify_run_usd(p_kind)) * 10000) / 10000;
  v_reservado := public.ob_cx_enrich_reservado(p_round_id);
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
$$;

create or replace function public.ob_cx_enrich_started(
  p_run_id       uuid,
  p_apify_run_id text,
  p_dataset_id   text,
  p_apify_status text,
  p_actor        text    default 'ob-cx-enrich',
  p_dry_run      boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_run   public.ob_cx_enrich_runs%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem iniciou o run' using errcode = '22023';
  end if;
  if coalesce(p_apify_run_id, '') !~ '^[A-Za-z0-9]{1,40}$' or coalesce(p_dataset_id, '') !~ '^[A-Za-z0-9]{1,40}$' then
    raise exception 'id_apify_invalido: runId e datasetId sao alfanumericos' using errcode = '22023';
  end if;

  select * into v_run from public.ob_cx_enrich_runs where id = p_run_id for update;
  if not found then
    raise exception 'run_inexistente: nao ha run %', p_run_id using errcode = '22023';
  end if;
  if v_run.status <> 'iniciado' then
    if v_run.apify_run_id = p_apify_run_id then
      return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'ja_registrado', true, 'status', v_run.status);
    end if;
    raise exception 'estado_invalido: o run % esta em % (so iniciado recebe o runId)', p_run_id, v_run.status
      using errcode = '22023';
  end if;

  if not p_dry_run then
    update public.ob_cx_enrich_runs
       set status = 'rodando', apify_run_id = p_apify_run_id, dataset_id = p_dataset_id,
           apify_status = left(p_apify_status, 20), started_at = now()
     where id = p_run_id;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_run.round_id, 'enriquecendo', 'run_iniciado', v_actor,
            jsonb_build_object('kind', v_run.kind, 'itens', v_run.requested_items,
                               'teto_do_run_usd', v_run.max_charge_usd, 'auto', v_run.auto,
                               'cancelar', v_run.cancel_requested_at is not null));
  end if;
  -- M3 (review): a rodada cancelou enquanto o POST estava em andamento. O run e registrado assim mesmo
  -- (a colheita fecha com o custo REAL) e a edge o aborta na Apify.
  return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'status', 'rodando',
                            'cancelar', v_run.cancel_requested_at is not null);
end;
$$;

create or replace function public.ob_cx_enrich_run_fail(
  p_run_id     uuid,
  p_error_code text,
  p_detalhe    jsonb   default '{}'::jsonb,
  p_actor      text    default 'ob-cx-enrich',
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_run   public.ob_cx_enrich_runs%rowtype;
  v_code  text := btrim(coalesce(p_error_code, ''));
  v_actor text := btrim(coalesce(p_actor, ''));
  v_det   jsonb := '{}'::jsonb;
  v_k     text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_code !~ '^[a-z0-9_]{1,60}$' then
    raise exception 'motivo_invalido: o motivo e um codigo (a-z, 0-9, _), veio "%"', left(v_code, 80) using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem registrou a falha' using errcode = '22023';
  end if;

  select * into v_run from public.ob_cx_enrich_runs where id = p_run_id for update;
  if not found then
    raise exception 'run_inexistente: nao ha run %', p_run_id using errcode = '22023';
  end if;
  if v_run.status <> 'iniciado' then
    raise exception 'estado_invalido: o run % esta em % (so o inicio falha por aqui)', p_run_id, v_run.status
      using errcode = '22023';
  end if;

  if jsonb_typeof(p_detalhe) = 'object' then
    foreach v_k in array array['http','ms'] loop
      if jsonb_typeof(p_detalhe->v_k) = 'number' then
        v_det := v_det || jsonb_build_object(v_k, p_detalhe->v_k);
      end if;
    end loop;
    if jsonb_typeof(p_detalhe->'tipo') = 'string' then
      v_det := v_det || jsonb_build_object('tipo', left(p_detalhe->>'tipo', 100));
    end if;
  end if;

  if not p_dry_run then
    update public.ob_cx_enrich_runs set status = 'falhou', error_code = v_code, finished_at = now() where id = p_run_id;
    -- M3 (review): no inicio incerto as chaves ficam PRESAS com o teto (o run pode existir e estar
    -- cobrando); so ob_cx_enrich_resolve_incerto as solta. Recusa da Apify devolve as chaves a fila.
    if v_code <> 'inicio_incerto' then
      update public.ob_cx_enrich_requests set status = 'falhou' where run_id = p_run_id and status = 'pedido';
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_run.round_id, 'enriquecendo', 'run_falhou', v_actor,
            v_det || jsonb_build_object('kind', v_run.kind, 'motivo', v_code, 'itens', v_run.requested_items,
                                        'teto_preso_usd', case when v_code = 'inicio_incerto' then v_run.max_charge_usd else 0 end));
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'status', 'falhou', 'motivo', v_code,
                            'teto_preso', v_code = 'inicio_incerto');
end;
$$;

create or replace function public.ob_cx_enrich_harvest(
  p_run_id       uuid,
  p_apify_status text,
  p_offset       integer default 0,
  p_items        jsonb   default '[]'::jsonb,
  p_final        boolean default false,
  p_custo        jsonb   default '{}'::jsonb,
  p_actor        text    default 'ob-cx-enrich',
  p_dry_run      boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_run       public.ob_cx_enrich_runs%rowtype;
  v_round     public.ob_cx_rounds%rowtype;
  v_actor     text := btrim(coalesce(p_actor, ''));
  v_status    text := upper(btrim(coalesce(p_apify_status, '')));
  v_terminal  boolean;
  v_n         integer;
  v_casados   integer := 0;
  v_nao_ped   integer := 0;
  v_repet     integer := 0;
  v_elo       jsonb := '{}'::jsonb;
  v_item_usd  numeric;
  v_recebidos integer;
  v_pend      integer;
  v_usage     numeric;
  v_eventos   numeric;
  v_piso      numeric;
  v_custo     numeric;
  v_final_st  text;
  v_final_err text;
  v_req_st    text;
  v_motivo    text;
  v_marcados  integer := 0;
  v_cancel    boolean;
  v_teto_fim  boolean;
  v_ini       timestamptz;
  v_fim       timestamptz;
  v_completo  boolean;
  v_lote      uuid;
  v_round_id  uuid;
  v_vazios    integer := 0;
  v_esgot     integer := 0;
  v_add       jsonb := '{}'::jsonb;
  v_stats     jsonb;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem colheu' using errcode = '22023';
  end if;
  if v_status not in ('READY','RUNNING','SUCCEEDED','FAILED','TIMING-OUT','TIMED-OUT','ABORTING','ABORTED') then
    raise exception 'status_apify_invalido: % nao e status de run da Apify', left(v_status, 30) using errcode = '22023';
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'pagina_invalida: os itens sao um array' using errcode = '22023';
  end if;
  v_n := jsonb_array_length(p_items);
  if v_n > 500 then
    raise exception 'pagina_invalida: % itens numa pagina (o teto e 500)', v_n using errcode = '22023';
  end if;
  if p_offset is null or p_offset < 0 or p_final is null then
    raise exception 'pagina_invalida: offset >= 0 e final true/false' using errcode = '22023';
  end if;
  v_terminal := v_status in ('SUCCEEDED','FAILED','TIMED-OUT','ABORTED');

  -- m1 (review): trava RODADA -> RUN, a mesma ordem da reserva e do cancel (sem deadlock entre eles).
  select round_id into v_round_id from public.ob_cx_enrich_runs where id = p_run_id;
  if not found then
    raise exception 'run_inexistente: nao ha run %', p_run_id using errcode = '22023';
  end if;
  perform 1 from public.ob_cx_rounds where id = v_round_id for update;
  select * into v_run from public.ob_cx_enrich_runs where id = p_run_id for update;
  if v_run.status in ('colhido','falhou','cancelado') then
    -- Idempotente: colher de novo um run fechado nao faz nada (nem soma custo).
    return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'ja_fechado', true, 'status', v_run.status);
  end if;
  if v_run.status = 'iniciado' then
    raise exception 'estado_invalido: o run % ainda nao tem runId (iniciado)', p_run_id using errcode = '22023';
  end if;
  if not v_terminal and (v_n > 0 or p_final) then
    raise exception 'run_nao_terminou: o run % esta em % - so se colhe run terminado', p_run_id, v_status
      using errcode = '22023';
  end if;

  -- Run ainda andando na Apify: so o status.
  if not v_terminal then
    if not p_dry_run then
      update public.ob_cx_enrich_runs set apify_status = v_status, status = 'rodando' where id = p_run_id;
    end if;
    return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'status', 'rodando', 'apify_status', v_status);
  end if;

  if not p_dry_run and (v_run.status <> 'sucedido' or v_run.apify_status is distinct from v_status) then
    update public.ob_cx_enrich_runs set status = 'sucedido', apify_status = v_status where id = p_run_id;
  end if;

  -- ------------------------------ a pagina -----------------------------------
  if v_n > 0 then
    if p_offset <> v_run.harvest_offset then
      -- Pagina repetida (ou fora de ordem): nao faz nada. Quem colhe pede a partir do
      -- harvest_offset devolvido.
      return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'pagina_repetida', true,
                                'harvest_offset', v_run.harvest_offset);
    end if;
    v_item_usd := public.ob_cx_apify_item_usd(v_run.kind);

    -- Cada chamada marca as proprias linhas com um lote (a tabela vive ate o fim da
    -- transacao, e uma transacao pode colher varias paginas). Sem esvaziar a tabela:
    -- o conector do MCP recusa migration com comando destrutivo.
    v_lote := gen_random_uuid();
    create temp table if not exists pg_temp._cx_harv (
      lote uuid, ord int, chave text, x jsonb, pedido boolean, vazio boolean default false
    ) on commit drop;

    -- A mesma chave duas vezes na pagina: vale a ULTIMA (distinct on). Linha sem chave
    -- reconhecivel fica, com chave nula, so para ser contada como nao pedida.
    insert into pg_temp._cx_harv (lote, ord, chave, x, pedido)
    select distinct on (coalesce(p.chave, '#' || p.ord)) v_lote, p.ord, p.chave, p.x, false
      from (select e.ord,
                   case when v_run.kind = 'profile'
                        then coalesce(public.ob_cx_norm_identifier(e.x->>'consulta'),
                                      public.ob_cx_norm_identifier(e.x->>'retornado'))
                        else coalesce(public.ob_cx_company_slug(e.x->>'consulta'),
                                      public.ob_cx_company_slug(e.x->>'retornado'),
                                      public.ob_cx_norm_identifier(e.x->>'universalName')) end as chave,
                   case when jsonb_typeof(e.x) = 'object' then e.x else '{}'::jsonb end as x
              from jsonb_array_elements(p_items) with ordinality e(x, ord)) p
     order by coalesce(p.chave, '#' || p.ord), p.ord desc;
    get diagnostics v_casados = row_count;
    v_repet := v_n - v_casados;
    update pg_temp._cx_harv h set pedido = true
      from public.ob_cx_enrich_requests q
     where q.run_id = p_run_id and q.key = h.chave and h.lote = v_lote;
    -- M7 (review): o eco da Apify pode trazer a mesma chave em outra forma (%XX, NFD, caixa): casa
    -- pela canonica e passa a usar a chave do PEDIDO.
    update pg_temp._cx_harv h set chave = q.key, pedido = true
      from public.ob_cx_enrich_requests q
     where h.lote = v_lote and not h.pedido and h.chave is not null and q.run_id = p_run_id
       and public.ob_cx_ident_canon(q.key) = public.ob_cx_ident_canon(h.chave);
    -- m4 (review): linha que casa mas nao traz nada que decida nao e "colhida" - fica vazia e, no
    -- fechamento, a pessoa e nao encontrada (nunca um perfil vazio guardado como enriquecido).
    update pg_temp._cx_harv h set pedido = false, vazio = true
     where h.lote = v_lote and h.pedido
       and case when v_run.kind = 'profile'
                then coalesce(jsonb_array_length(case when jsonb_typeof(h.x->'atual') = 'array' then h.x->'atual' end), 0) = 0
                 and coalesce(jsonb_array_length(case when jsonb_typeof(h.x->'experiencia') = 'array' then h.x->'experiencia' end), 0) = 0
                 and coalesce(jsonb_array_length(case when jsonb_typeof(h.x->'formacao') = 'array' then h.x->'formacao' end), 0) = 0
                 and coalesce(jsonb_array_length(case when jsonb_typeof(h.x->'competencias') = 'array' then h.x->'competencias' end), 0) = 0
                 and btrim(coalesce(h.x->>'location', '')) = ''
                else btrim(coalesce(h.x->>'name', '')) = '' and btrim(coalesce(h.x->>'industry', '')) = '' end;

    select count(distinct chave) filter (where pedido), count(*) filter (where not pedido and not vazio),
           count(*) filter (where vazio)
      into v_casados, v_nao_ped, v_vazios from pg_temp._cx_harv where lote = v_lote;

    if v_run.kind = 'profile' then
      -- O elo pessoa -> empresa (prova 3.1/b): de onde veio a empresa ATUAL.
      select jsonb_build_object(
               'empresa_pagina',   count(*) filter (where public.ob_cx_company_slug(a->>'companyLinkedinUrl') is not null),
               'empresa_url_busca', count(*) filter (where public.ob_cx_company_slug(a->>'companyLinkedinUrl') is null
                                                       and coalesce(a->>'companyLinkedinUrl', '') ~* 'linkedin\.com/search/'),
               'empresa_url_outra', count(*) filter (where public.ob_cx_company_slug(a->>'companyLinkedinUrl') is null
                                                       and btrim(coalesce(a->>'companyLinkedinUrl', '')) <> ''
                                                       and coalesce(a->>'companyLinkedinUrl', '') !~* 'linkedin\.com/search/'),
               'empresa_so_nome',  count(*) filter (where btrim(coalesce(a->>'companyLinkedinUrl', '')) = ''
                                                       and btrim(coalesce(a->>'companyName', '')) <> ''),
               'sem_empresa_atual', count(*) filter (where btrim(coalesce(a->>'companyLinkedinUrl', '')) = ''
                                                       and btrim(coalesce(a->>'companyName', '')) = ''))
        into v_elo
        from (select case when jsonb_typeof(h.x->'atual') = 'array' then h.x->'atual'->0 end as a
                from pg_temp._cx_harv h where h.pedido and h.lote = v_lote) s;
    end if;

    -- M5 (review): os contadores da pagina somam no run e vao para o evento do fechamento - e daqui
    -- que sai a taxa de URL de busca medida na rede inteira.
    v_add := coalesce(v_elo, '{}'::jsonb) || jsonb_build_object('casados', v_casados, 'nao_pedidos', v_nao_ped,
                                                                'repetidos', v_repet, 'vazios', v_vazios);

    if not p_dry_run then
      if v_run.kind = 'profile' then
        insert into public.ob_cx_profiles as pr
          (public_identifier, title, company_name, company_linkedin_url, company_slug, location,
           experience, education, skills, enrich_run_id, cost_usd, fetched_at)
        select h.chave,
               left(nullif(btrim(a->>'position'), ''), 300),
               left(nullif(btrim(a->>'companyName'), ''), 300),
               case when public.ob_cx_company_slug(a->>'companyLinkedinUrl') is not null
                         and char_length(btrim(a->>'companyLinkedinUrl')) <= 300
                    then btrim(a->>'companyLinkedinUrl') end,
               case when char_length(btrim(coalesce(a->>'companyLinkedinUrl', ''))) <= 300
                    then public.ob_cx_company_slug(a->>'companyLinkedinUrl') end,
               left(nullif(btrim(h.x->>'location'), ''), 200),
               public.ob_cx_jsonb_fit((
                 select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                          'cargo',        left(nullif(btrim(e->>'position'), ''), 120),
                          'empresa',      left(nullif(btrim(e->>'companyName'), ''), 120),
                          'empresa_slug', public.ob_cx_company_slug(e->>'companyLinkedinUrl'),
                          'inicio',       left(nullif(btrim(e->>'inicio'), ''), 20),
                          'fim',          left(nullif(btrim(e->>'fim'), ''), 20))) order by o)
                   from jsonb_array_elements(case when jsonb_typeof(h.x->'experiencia') = 'array'
                                                  then h.x->'experiencia' else '[]' end) with ordinality ex(e, o)
                  where o <= 10 and jsonb_typeof(e) = 'object'), 8192),
               public.ob_cx_jsonb_fit((
                 select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
                          'instituicao', left(nullif(btrim(e->>'schoolName'), ''), 120),
                          'grau',        left(nullif(btrim(e->>'degree'), ''), 100),
                          'area',        left(nullif(btrim(e->>'fieldOfStudy'), ''), 100),
                          'periodo',     left(nullif(btrim(e->>'period'), ''), 40))) order by o)
                   from jsonb_array_elements(case when jsonb_typeof(h.x->'formacao') = 'array'
                                                  then h.x->'formacao' else '[]' end) with ordinality ed(e, o)
                  where o <= 5 and jsonb_typeof(e) = 'object'), 4096),
               public.ob_cx_jsonb_fit((
                 select jsonb_agg(to_jsonb(left(btrim(e #>> '{}'), 60)) order by o)
                   from jsonb_array_elements(case when jsonb_typeof(h.x->'competencias') = 'array'
                                                  then h.x->'competencias' else '[]' end) with ordinality sk(e, o)
                  where o <= 30 and jsonb_typeof(e) = 'string' and btrim(e #>> '{}') <> ''), 2048),
               p_run_id, v_item_usd, now()
          from (select distinct on (chave) * from pg_temp._cx_harv
                 where lote = v_lote and pedido order by chave, ord desc) h
          cross join lateral (select case when jsonb_typeof(h.x->'atual') = 'array'
                                          and jsonb_typeof(h.x->'atual'->0) = 'object'
                                          then h.x->'atual'->0 else '{}'::jsonb end as a) cur
         where h.pedido and h.lote = v_lote
        on conflict (public_identifier) do update
          set title = excluded.title, company_name = excluded.company_name,
              company_linkedin_url = excluded.company_linkedin_url, company_slug = excluded.company_slug,
              location = excluded.location, experience = excluded.experience, education = excluded.education,
              skills = excluded.skills, enrich_run_id = excluded.enrich_run_id, cost_usd = excluded.cost_usd,
              fetched_at = excluded.fetched_at;
      else
        insert into public.ob_cx_companies as co
          (company_slug, linkedin_url, name, industry, employee_count, employee_count_range, hq_location, website,
           enrich_run_id, cost_usd, fetched_at)
        select h.chave,
               'https://www.linkedin.com/company/' || h.chave || '/',
               left(nullif(btrim(h.x->>'name'), ''), 300),
               left(nullif(btrim(h.x->>'industry'), ''), 200),
               case when jsonb_typeof(h.x->'employeeCount') = 'number' and (h.x->>'employeeCount')::numeric between 0 and 2000000000
                    then (h.x->>'employeeCount')::numeric::integer end,
               left(case when jsonb_typeof(h.x->'employeeCountRange'->'start') = 'number'
                         then (h.x->'employeeCountRange'->>'start')
                              || coalesce('-' || case when jsonb_typeof(h.x->'employeeCountRange'->'end') = 'number'
                                                      then h.x->'employeeCountRange'->>'end' end, '+') end, 50),
               left(nullif(btrim(h.x->>'hq'), ''), 300),
               left(nullif(btrim(h.x->>'website'), ''), 300),
               p_run_id, v_item_usd, now()
          from (select distinct on (chave) * from pg_temp._cx_harv
                 where lote = v_lote and pedido order by chave, ord desc) h
         where h.pedido and h.lote = v_lote and char_length(h.chave) <= 200
        on conflict (company_slug) do update
          set name = excluded.name, industry = excluded.industry, employee_count = excluded.employee_count,
              employee_count_range = excluded.employee_count_range, hq_location = excluded.hq_location,
              website = excluded.website, enrich_run_id = excluded.enrich_run_id, cost_usd = excluded.cost_usd,
              fetched_at = excluded.fetched_at;
      end if;

      update public.ob_cx_enrich_requests q set status = 'colhido'
        from pg_temp._cx_harv h
       where q.run_id = p_run_id and q.key = h.chave and h.pedido and h.lote = v_lote and q.status <> 'colhido';

      update public.ob_cx_enrich_runs
         set harvest_offset = harvest_offset + v_n,
             items_received = coalesce(items_received, 0) + v_n,
             harvest_stats = public.ob_cx_jsonb_soma(harvest_stats, v_add)
       where id = p_run_id;
    end if;
  end if;

  if not p_final then
    return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'status', 'sucedido', 'apify_status', v_status,
                              'recebidos', v_n, 'casados', v_casados, 'nao_pedidos', v_nao_ped, 'repetidos', v_repet,
                              'vazios', v_vazios, 'elo', v_elo, 'harvest_offset', v_run.harvest_offset + case when p_dry_run then 0 else v_n end);
  end if;

  -- ---------------------------- o fechamento ---------------------------------
  select * into v_run from public.ob_cx_enrich_runs where id = p_run_id;
  v_recebidos := coalesce(v_run.items_received, 0) + case when p_dry_run then v_n else 0 end;
  select count(*) into v_pend from public.ob_cx_enrich_requests where run_id = p_run_id and status = 'pedido';
  v_pend := v_pend - case when p_dry_run then v_casados else 0 end;

  v_usage   := case when jsonb_typeof(p_custo->'usage_total_usd') = 'number' then (p_custo->>'usage_total_usd')::numeric end;
  v_eventos := case when jsonb_typeof(p_custo->'eventos_usd') = 'number' then (p_custo->>'eventos_usd')::numeric end;
  v_piso    := v_recebidos * public.ob_cx_apify_item_usd(v_run.kind) + public.ob_cx_apify_run_usd(v_run.kind);
  -- Nunca abaixo do real: a cobranca assenta depois do fim (prova 3.1), e o arredondamento e PARA
  -- CIMA em 4 casas (M2 do review) - round() poria parte de um centavo de dolar para baixo.
  v_custo   := ceil(greatest(coalesce(v_usage, 0), coalesce(v_eventos, 0), v_piso) * 10000) / 10000;
  v_ini     := case when p_custo->>'started_at' ~ '^\d{4}-\d\d-\d\dT' then (p_custo->>'started_at')::timestamptz end;
  v_fim     := case when p_custo->>'finished_at' ~ '^\d{4}-\d\d-\d\dT' then (p_custo->>'finished_at')::timestamptz end;
  v_cancel  := v_run.cancel_requested_at is not null;
  -- O teto acabou se nao cabe mais um item no que sobrou.
  v_teto_fim := v_custo + public.ob_cx_apify_item_usd(v_run.kind) > v_run.max_charge_usd;

  if v_status = 'SUCCEEDED' then
    if v_recebidos = 0 then
      v_final_st := 'falhou'; v_final_err := 'zero_linhas'; v_req_st := 'falhou'; v_motivo := null;
    elsif v_pend > 0 and v_teto_fim then
      v_final_st := 'colhido'; v_final_err := 'teto_do_run'; v_req_st := 'falhou'; v_motivo := null;
    else
      v_final_st := 'colhido'; v_final_err := null; v_req_st := 'nao_encontrado';
      v_motivo := case when v_run.kind = 'profile' then 'perfil_nao_encontrado' end;
    end if;
  elsif v_cancel and v_status = 'ABORTED' then
    v_final_st := 'cancelado'; v_final_err := 'cancelado_pela_rodada'; v_req_st := 'cancelado';
    v_motivo := case when v_run.kind = 'profile' then 'enriquecimento_cancelado' end;
  else
    v_final_st := 'falhou';
    v_final_err := case v_status when 'FAILED' then 'apify_run_failed' when 'TIMED-OUT' then 'apify_run_timed_out'
                                 else 'apify_run_aborted' end;
    v_req_st := 'falhou';
    v_motivo := case when v_run.kind = 'profile' then 'enriquecimento_falhou' end;
  end if;

  if not p_dry_run then
    select * into v_round from public.ob_cx_rounds where id = v_run.round_id for update;

    if v_motivo is not null then
      -- So quem esta 'listado': removido segue removido, fora_da_rede nao e tocado.
      update public.ob_cx_round_items it set status = 'sem_dado', motivo = v_motivo
        from public.ob_cx_enrich_requests q
       where q.run_id = p_run_id and q.status = 'pedido' and q.kind = 'profile'
         and it.round_id = v_run.round_id and it.public_identifier = q.key and it.status = 'listado';
      get diagnostics v_marcados = row_count;
    end if;
    update public.ob_cx_enrich_requests set status = v_req_st where run_id = p_run_id and status = 'pedido';

    -- M1/M7 (review): perfil que voltou de 2 runs PAGOS sem dado sai da fila de vez - nada de pagar o
    -- mesmo erro a cada start. (Empresa esgotada sai dos candidatos por ob_cx_enrich_chave_presa.)
    if v_run.kind = 'profile' then
      update public.ob_cx_round_items it set status = 'sem_dado', motivo = 'tentativas_esgotadas'
        from public.ob_cx_enrich_requests q
       where q.run_id = p_run_id and q.kind = 'profile' and q.status = 'falhou'
         and it.round_id = v_run.round_id and it.public_identifier = q.key
         and (it.status = 'listado' or (it.status = 'sem_dado' and it.motivo = 'enriquecimento_falhou'))
         and public.ob_cx_enrich_tentativas('profile', q.key) >= 2;
      get diagnostics v_esgot = row_count;
    end if;

    update public.ob_cx_enrich_runs
       set status = v_final_st, error_code = v_final_err, cost_usd = v_custo,
           cost_detail = jsonb_strip_nulls(jsonb_build_object('usage_total_usd', v_usage, 'eventos_usd', v_eventos,
                                                              'piso_usd', v_piso, 'itens', v_recebidos)),
           started_at = coalesce(v_ini, started_at), finished_at = coalesce(v_fim, now()), harvested_at = now()
     where id = p_run_id
    returning harvest_stats into v_stats;

    -- O custo REAL entra no teto unico uma vez so (este bloco so roda na transicao).
    update public.ob_cx_rounds set spent_usd = spent_usd + v_custo where id = v_run.round_id;

    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_run.round_id, v_round.phase, case when v_final_st = 'colhido' then 'run_colhido' else 'run_falhou' end, v_actor,
            jsonb_build_object('kind', v_run.kind, 'apify_status', v_status, 'motivo', v_final_err,
                               'pedidos', v_run.requested_items, 'recebidos', v_recebidos,
                               'sem_retorno', v_pend, 'marcados_sem_dado', v_marcados,
                               'custo_usd', v_custo, 'teto_do_run_usd', v_run.max_charge_usd,
                               'acima_do_teto_do_run', v_custo > v_run.max_charge_usd,
                               'esgotados', v_esgot, 'contadores', v_stats,
                               'segundos', case when v_ini is not null and v_fim is not null
                                                then round(extract(epoch from v_fim - v_ini)::numeric, 1) end));

    -- Fim do enriquecimento da rodada: nada aberto e nada a buscar.
    v_completo := not exists (select 1 from public.ob_cx_enrich_runs
                               where round_id = v_run.round_id and status in ('iniciado','rodando','sucedido'))
              and not exists (select 1 from public.ob_cx_enrich_candidates(v_run.round_id, 'profile') c where not c.retentar)
              and not exists (select 1 from public.ob_cx_enrich_candidates(v_run.round_id, 'company'));
    if v_completo then
      insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
      select v_run.round_id, v_round.phase, 'enriquecimento_concluido', v_actor,
             jsonb_build_object('gasto_usd', v_round.spent_usd + v_custo, 'teto_usd', v_round.budget_usd)
       where not exists (select 1 from public.ob_cx_events e
                          where e.round_id = v_run.round_id and e.event_type = 'enriquecimento_concluido'
                            and e.id > coalesce((select max(id) from public.ob_cx_events
                                                  where round_id = v_run.round_id and event_type = 'run_reservado'), 0));
    end if;
  end if;

  return jsonb_build_object(
    'dry_run', p_dry_run, 'run_id', p_run_id, 'round_id', v_run.round_id, 'kind', v_run.kind,
    'status', v_final_st, 'motivo', v_final_err, 'apify_status', v_status,
    'recebidos', v_recebidos, 'casados', v_casados, 'nao_pedidos', v_nao_ped, 'repetidos', v_repet, 'elo', v_elo,
    'sem_retorno', v_pend, 'marcados_sem_dado', v_marcados, 'esgotados', v_esgot, 'custo_usd', v_custo,
    'teto_do_run_usd', v_run.max_charge_usd, 'completo', v_completo);
end;
$$;

create or replace function public.ob_cx_enrich_cancel(
  p_round_id uuid,
  p_actor    text    default 'ob-cx-enrich',
  p_dry_run  boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round   public.ob_cx_rounds%rowtype;
  v_actor   text := btrim(coalesce(p_actor, ''));
  v_abortar jsonb;
  v_locais  integer;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem cancelou' using errcode = '22023';
  end if;
  select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('run_id', id, 'apify_run_id', apify_run_id) order by created_at), '[]'::jsonb)
    into v_abortar
    from public.ob_cx_enrich_runs
   where round_id = p_round_id and status in ('rodando','sucedido') and apify_run_id is not null;
  select count(*) into v_locais from public.ob_cx_enrich_runs where round_id = p_round_id and status = 'iniciado';

  if not p_dry_run then
    -- M3 (review): run ainda sem runId pode estar com o POST em andamento, entao NAO e dado como
    -- cancelado de graca: fica marcado. O started devolve cancelar = true e a edge aborta (a colheita
    -- fecha com o custo real); se o POST nunca voltar, a colheita o leva a inicio_incerto.
    update public.ob_cx_enrich_runs set cancel_requested_at = coalesce(cancel_requested_at, now())
     where round_id = p_round_id and status in ('iniciado','rodando','sucedido');
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (p_round_id, v_round.phase, 'enriquecimento_cancelado', v_actor,
            jsonb_build_object('runs_a_abortar', jsonb_array_length(v_abortar), 'runs_nao_iniciados', v_locais));
  end if;

  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'abortar', v_abortar,
                            'runs_nao_iniciados', v_locais);
end;
$$;

create or replace function public.ob_cx_ai_cost_record(
  p_round_id   uuid,
  p_purpose    text,
  p_model      text,
  p_tokens_in  integer,
  p_tokens_out integer,
  p_cost_usd   numeric,
  p_actor      text    default 'ob-cx-ai',
  p_dry_run    boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_round public.ob_cx_rounds%rowtype;
  v_actor text := btrim(coalesce(p_actor, ''));
  v_cobrado numeric;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if p_purpose is null or p_purpose not in ('score','voice','copy') then
    raise exception 'finalidade_invalida: score, voice ou copy (veio %)', coalesce(p_purpose, 'NULL') using errcode = '22023';
  end if;
  if char_length(btrim(coalesce(p_model, ''))) not between 1 and 100 then
    raise exception 'modelo_invalido: diga o modelo usado' using errcode = '22023';
  end if;
  -- Custo desconhecido NAO e zero: quem chama tem de saber quanto gastou.
  if p_cost_usd is null or p_cost_usd < 0 then
    raise exception 'custo_invalido: o custo real da chamada e obrigatorio e >= 0' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem chamou a IA' using errcode = '22023';
  end if;

  -- M2 (review): o que entra no teto e o custo arredondado PARA CIMA em 4 casas (uma chamada de
  -- US$ 0,00004 nao pode somar zero); o exato fica em cost_usd_exato.
  v_cobrado := ceil(p_cost_usd * 10000) / 10000;

  select * into v_round from public.ob_cx_rounds where id = p_round_id for update;
  if not found then
    raise exception 'rodada_inexistente: nao ha rodada %', p_round_id using errcode = '22023';
  end if;

  if not p_dry_run then
    insert into public.ob_cx_ai_calls (round_id, purpose, model, tokens_in, tokens_out, cost_usd, cost_usd_exato, actor)
    values (p_round_id, p_purpose, btrim(p_model), p_tokens_in, p_tokens_out, v_cobrado, p_cost_usd, v_actor);
    update public.ob_cx_rounds set spent_usd = spent_usd + v_cobrado where id = p_round_id;
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'round_id', p_round_id, 'custo_usd', p_cost_usd, 'cobrado_usd', v_cobrado,
                            'gasto_depois_usd', v_round.spent_usd + case when p_dry_run then 0 else v_cobrado end,
                            'teto_usd', v_round.budget_usd);
end;
$$;

-- -----------------------------------------------------------------------------
-- ob_cx_enrich_resolve_incerto - a conciliacao do inicio incerto (M3 do review)
-- -----------------------------------------------------------------------------
-- O POST de inicio nao respondeu: a Apify pode ter criado o run. Ate alguem conferir, o teto e as
-- chaves ficam presos. Quem confere (no console da Apify, pelo horario e pelo ator) diz o que achou:
--   com runId + datasetId -> o run e LIGADO: volta a 'rodando' e a colheita segue com o custo real;
--   sem nada             -> o run nao existe: custo 0, o teto e as chaves sao liberados (nao conta
--                           como tentativa paga).
create or replace function public.ob_cx_enrich_resolve_incerto(
  p_run_id       uuid,
  p_apify_run_id text    default null,
  p_dataset_id   text    default null,
  p_actor        text    default 'ob-cx-enrich',
  p_dry_run      boolean default true
) returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
set lock_timeout = '5s'
as $$
declare
  v_run      public.ob_cx_enrich_runs%rowtype;
  v_round_id uuid;
  v_phase    text;
  v_actor    text := btrim(coalesce(p_actor, ''));
  v_acao     text;
begin
  if p_dry_run is null then
    raise exception 'dry_run_nulo: diga true (simular) ou false (gravar)' using errcode = '22023';
  end if;
  if v_actor = '' then
    raise exception 'autor_obrigatorio: diga quem conciliou' using errcode = '22023';
  end if;
  if (p_apify_run_id is null) <> (p_dataset_id is null)
     or (p_apify_run_id is not null
         and (p_apify_run_id !~ '^[A-Za-z0-9]{1,40}$' or p_dataset_id !~ '^[A-Za-z0-9]{1,40}$')) then
    raise exception 'id_apify_invalido: runId e datasetId vem juntos, alfanumericos (ou nenhum dos dois)' using errcode = '22023';
  end if;

  select round_id into v_round_id from public.ob_cx_enrich_runs where id = p_run_id;
  if not found then
    raise exception 'run_inexistente: nao ha run %', p_run_id using errcode = '22023';
  end if;
  select phase into v_phase from public.ob_cx_rounds where id = v_round_id for update;
  select * into v_run from public.ob_cx_enrich_runs where id = p_run_id for update;
  if v_run.status <> 'falhou' or v_run.error_code is distinct from 'inicio_incerto' or v_run.cost_usd is not null then
    raise exception 'estado_invalido: so run de inicio_incerto ainda preso se concilia (o run % esta em %/%)',
      p_run_id, v_run.status, coalesce(v_run.error_code, '-') using errcode = '22023';
  end if;
  v_acao := case when p_apify_run_id is null then 'liberado' else 'ligado' end;

  if not p_dry_run then
    if p_apify_run_id is not null then
      update public.ob_cx_enrich_runs
         set status = 'rodando', error_code = null, apify_run_id = p_apify_run_id, dataset_id = p_dataset_id,
             apify_status = null, started_at = coalesce(started_at, now()), finished_at = null
       where id = p_run_id;
    else
      update public.ob_cx_enrich_runs set cost_usd = 0, finished_at = coalesce(finished_at, now()) where id = p_run_id;
      update public.ob_cx_enrich_requests set status = 'falhou' where run_id = p_run_id and status = 'pedido';
    end if;
    insert into public.ob_cx_events (round_id, phase, event_type, actor, data)
    values (v_round_id, v_phase, 'run_conciliado', v_actor,
            jsonb_build_object('kind', v_run.kind, 'acao', v_acao, 'itens', v_run.requested_items,
                               'teto_do_run_usd', v_run.max_charge_usd));
  end if;
  return jsonb_build_object('dry_run', p_dry_run, 'run_id', p_run_id, 'acao', v_acao);
end;
$$;

comment on function public.ob_cx_enrich_resolve_incerto(uuid, text, text, text, boolean) is
  'Concilia um run de inicio_incerto: com runId+datasetId o liga (a colheita segue com o custo real); sem eles o '
  'libera (custo 0, teto e chaves soltos, sem contar tentativa paga). dry_run DEFAULT TRUE.';

-- ------------------------------------------------------------------ blindagem
revoke all on function public.ob_cx_url_decode(text) from public, anon, authenticated;
revoke all on function public.ob_cx_ident_canon(text) from public, anon, authenticated;
revoke all on function public.ob_cx_jsonb_soma(jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_tentativas(text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_chave_presa(text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_resolve_incerto(uuid, text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.ob_cx_enrich_resolve_incerto(uuid, text, text, text, boolean) to service_role;

-- ------------------------------------------------------------------ M6: has_work = a conta da reserva
-- (aplicado como ob_cx_enrich_apply_v4_has_work) O lote e o do run (ate 500), com ceil; e quando nada cabe
-- a edge e acordada UMA vez para a reserva gravar teto_insuficiente_auto - antes, com mais de 500 empresas
-- ou varios starts com limite, o cron dormia e a rodada parava em 'enriquecendo' sem rastro.
create or replace function public.ob_cx_enrich_has_work()
returns boolean
language sql stable security definer
set search_path = public, pg_temp
as $$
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
                   -- Nao cabe: acorda a edge UMA vez, para a reserva gravar teto_insuficiente_auto na trilha;
                   -- depois disso dorme ate um run novo (sem chamar a cada 10 min).
                   or not exists (
                        select 1 from public.ob_cx_events e
                         where e.round_id = r.id and e.event_type = 'teto_insuficiente_auto'
                           and e.id > coalesce((select max(x.id) from public.ob_cx_events x
                                                 where x.round_id = r.id and x.event_type = 'run_reservado'), 0))))
$$;
