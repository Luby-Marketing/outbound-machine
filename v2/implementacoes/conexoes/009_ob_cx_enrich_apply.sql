-- =============================================================================
-- 009_ob_cx_enrich_apply.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 3.0 (prd-campanha-conexoes)
--
-- O enriquecimento sem sessao (Apify), a UNICA etapa da feature que gasta dinheiro.
-- A edge ob-cx-enrich e adaptador fino: fala com a Apify e entrega a estas RPCs o que
-- recebeu, ja reduzido aos campos que decidem. Quem escolhe o que pedir, quanto pode
-- gastar, como casar a linha com quem a pediu, o que guardar e quem sai da rodada e
-- o plpgsql daqui - um lugar so para a regra.
--
--   ob_cx_apify_item_usd / _run_usd / _actor  - a tabela de precos e atores (3.1, CX-34)
--   ob_cx_enrich_candidates  - quem/qual empresa falta (a regra unica de "a buscar")
--   ob_cx_enrich_reservado   - quanto do teto esta preso em run aberto
--   ob_cx_enrich_plan        - READ-ONLY: reuso x a buscar x custo x saldo x tempo medido
--   ob_cx_enrich_reserve     - cria o run e os pedidos, prende o teto (FOR UPDATE na rodada)
--   ob_cx_enrich_started     - a Apify aceitou: runId e datasetId
--   ob_cx_enrich_run_fail    - a Apify recusou (ou nao se sabe se aceitou) o inicio
--   ob_cx_enrich_resolve_incerto - concilia o inicio incerto: liga o run achado ou libera
--   ob_cx_enrich_harvest     - O ESCRITOR UNICO da colheita: pagina do dataset + fechamento
--   ob_cx_enrich_cancel      - marca os runs da rodada para abortar
--   ob_cx_enrich_has_work    - o cron so chama a edge quando ha o que fazer
--   ob_cx_ai_cost_record     - o custo de OpenRouter por chamada (CX-27, usado pela 5.0/6.0)
--   view ob_cx_cost_daily    - custo por dia, rodada e fonte
--
-- UM TETO SO (decisao 24): perfil + empresa + IA saem de ob_cx_rounds.budget_usd. O run
-- leva maxTotalChargeUsd = itens x preco (+ inicio), e so nasce se couber no saldo
-- (teto - gasto real - o que esta preso em run aberto). spent_usd recebe o custo REAL do
-- run, uma vez, na transicao para o estado final.
--
-- CUSTO REAL (prova 3.1): a cobranca do run ASSENTA DEPOIS do SUCCEEDED - na resposta do
-- proprio start ela veio 0 e, segundos depois, 0,004. A edge so fecha o run quando o
-- finishedAt tem mais de 60 s, e o fechamento usa o MAIOR entre usageTotalUsd, a soma dos
-- eventos e o piso itens x preco: o custo nunca e registrado abaixo do real.
--
-- IDEMPOTENCIA: a colheita anda por harvest_offset - pagina com offset diferente do
-- gravado e repetida e nao faz nada; o fechamento so acontece uma vez (lock + estado); o
-- upsert do cache e por chave. Item que nao esta 'listado' nunca e tocado (removido
-- segue removido), e o motivo 'fora_da_rede' (CX-33) nunca e gravado nem retentado aqui.
--
-- LGPD: o payload cru do ator nao chega aqui - a edge so manda os campos listados em
-- cada funcao, e esta camada ainda corta tamanho e descarta o resto. Evento so leva
-- contadores e custos.
--
-- lock_timeout = 5s nas RPCs que escrevem (mesma razao da 007: o auto_explain loga o
-- parametro inteiro de chamada acima de 10 s).
--
-- dry_run DEFAULT true e ultimo argumento (CX-23); NULL e recusado.
-- Blindagem: SECURITY DEFINER, search_path fixo, EXECUTE so para service_role (suite 006).
--
-- APLICADO em 2026-10-14 em CINCO partes (ob_cx_enrich_apply_v1_precos, _tabelas,
-- _plan_reserve, _harvest, _cancel_custo): o conector do MCP devolve "declined" para
-- migration com comando destrutivo (DROP ... IF EXISTS, TRUNCATE), mesmo aprovada. Por
-- isso este arquivo nao tem drop nem truncate - os objetos sao novos, e a tabela
-- temporaria da colheita separa as chamadas por lote em vez de ser esvaziada.
-- Depois: ob_cx_enrich_apply_v2_suite (achados da suite 009), ob_cx_enrich_apply_v3_review (o
-- review da 3.0, delta em 012_ob_cx_enrich_review.sql) e ob_cx_enrich_apply_v4_has_work (o has_work
-- com a conta da reserva, tambem na 012). ESTE ARQUIVO JA REFLETE O ESTADO FINAL.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 0) Tabela de precos e atores - medida na 3.1 (14/10/2026), contrato CX-34
-- -----------------------------------------------------------------------------
-- Perfil: evento `profile` a US$ 0,004 com profileScraperMode "no email" (o modo com
-- e-mail custa 0,01 - a edge fixa o modo). Sem evento de inicio.
-- Empresa: `apify-default-dataset-item` a US$ 0,004 + `apify-actor-start` a US$ 0,00005
-- por run (256 MB = 1 evento). A tabela dizia "$3" num lugar e "$4" em outro: vale $4.
create or replace function public.ob_cx_apify_item_usd(p_kind text)
returns numeric language sql immutable set search_path = public, pg_temp
as $$ select case p_kind when 'profile' then 0.004 when 'company' then 0.004 end::numeric $$;

create or replace function public.ob_cx_apify_run_usd(p_kind text)
returns numeric language sql immutable set search_path = public, pg_temp
as $$ select case p_kind when 'profile' then 0 when 'company' then 0.00005 end::numeric $$;

create or replace function public.ob_cx_apify_actor(p_kind text)
returns text language sql immutable set search_path = public, pg_temp
as $$ select case p_kind when 'profile' then 'harvestapi~linkedin-profile-scraper'
                         when 'company' then 'harvestapi~linkedin-company' end $$;

comment on function public.ob_cx_apify_item_usd(text) is
  'Preco por item cobrado pela Apify (CX-34, medido na 3.1): perfil 0,004 (modo "no email"), empresa 0,004.';
comment on function public.ob_cx_apify_run_usd(text) is
  'Preco fixo por run (CX-34): perfil 0, empresa 0,00005 (apify-actor-start).';

-- -----------------------------------------------------------------------------
-- 1) Colunas novas em ob_cx_enrich_runs (tabela da 1.0, so da feature)
-- -----------------------------------------------------------------------------
alter table public.ob_cx_enrich_runs
  add column if not exists cancel_requested_at timestamptz,
  -- de onde saiu o custo: usageTotalUsd, soma dos eventos e o piso. So numeros.
  add column if not exists cost_detail jsonb,
  -- true = lancado pela colheita (empresas depois dos perfis), nao pelo start.
  add column if not exists auto boolean not null default false,
  -- contadores somados da colheita (elo pessoa -> empresa, nao_pedidos, repetidos, vazios) - review M5
  add column if not exists harvest_stats jsonb;

alter table public.ob_cx_enrich_runs add constraint ob_cx_enrich_runs_cost_detail_check
  check (cost_detail is null or (jsonb_typeof(cost_detail) = 'object' and char_length(cost_detail::text) <= 1024));
alter table public.ob_cx_enrich_runs add constraint ob_cx_enrich_runs_harvest_stats_check
  check (harvest_stats is null or (jsonb_typeof(harvest_stats) = 'object' and char_length(harvest_stats::text) <= 1024));
alter table public.ob_cx_enrich_runs add constraint ob_cx_enrich_runs_error_code_check
  check (error_code is null or error_code ~ '^[a-z0-9_]{1,60}$');
alter table public.ob_cx_enrich_runs add constraint ob_cx_enrich_runs_apify_ids_check
  check ((apify_run_id is null or apify_run_id ~ '^[A-Za-z0-9]{1,40}$')
     and (dataset_id   is null or dataset_id   ~ '^[A-Za-z0-9]{1,40}$'));

-- -----------------------------------------------------------------------------
-- 2) ob_cx_enrich_requests - o elo run -> pedidos (CX-27)
-- -----------------------------------------------------------------------------
-- Uma linha por chave pedida num run: public_identifier (perfil) ou slug (empresa).
-- E por ela que um run FAILED sabe quem marcar sem_dado, que um run aberto impede o
-- mesmo pedido de ser pago duas vezes (por qualquer rodada), e que uma empresa que a
-- Apify nao encontra nao e paga de novo.
create table if not exists public.ob_cx_enrich_requests (
  run_id      uuid        not null,
  round_id    uuid        not null,
  kind        text        not null,
  key         text        not null,
  status      text        not null default 'pedido',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),

  constraint ob_cx_enrich_requests_pkey primary key (run_id, key),
  constraint ob_cx_enrich_requests_kind_check check (kind in ('profile','company')),
  constraint ob_cx_enrich_requests_status_check
    check (status in ('pedido','colhido','nao_encontrado','falhou','cancelado')),
  constraint ob_cx_enrich_requests_key_check
    check (key ~ '^[^/\s?#]+$' and key = lower(key) and char_length(key) <= 200),
  constraint ob_cx_enrich_requests_run_id_fkey
    foreign key (run_id) references public.ob_cx_enrich_runs (id) on delete cascade,
  constraint ob_cx_enrich_requests_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade
);

comment on table public.ob_cx_enrich_requests is
  'O elo run -> pedidos (CX-27): cada chave pedida a um run da Apify e o que aconteceu com ela. Escrita SO pelas '
  'RPCs ob_cx_enrich_* (009).';

create index if not exists idx_ob_cx_enrich_requests_open
  on public.ob_cx_enrich_requests (kind, key) where status = 'pedido';
create index if not exists idx_ob_cx_enrich_requests_kind_key
  on public.ob_cx_enrich_requests (kind, key, status);
create index if not exists idx_ob_cx_enrich_requests_round
  on public.ob_cx_enrich_requests (round_id);

create trigger ob_cx_enrich_requests_moddatetime before update on public.ob_cx_enrich_requests
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- 3) ob_cx_ai_calls - o custo de OpenRouter por chamada (CX-27, para a 5.0/6.0)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_cx_ai_calls (
  id          bigint      generated always as identity primary key,
  round_id    uuid        not null,
  purpose     text        not null,
  model       text        not null,
  tokens_in   integer,
  tokens_out  integer,
  -- o que foi COBRADO do teto (arredondado para cima em 4 casas) - review M2
  cost_usd    numeric(10,6) not null,
  cost_usd_exato numeric(14,8),
  actor       text        not null,
  created_at  timestamptz not null default now(),

  constraint ob_cx_ai_calls_purpose_check check (purpose in ('score','voice','copy')),
  constraint ob_cx_ai_calls_model_check check (char_length(btrim(model)) between 1 and 100),
  constraint ob_cx_ai_calls_tokens_check
    check ((tokens_in is null or tokens_in >= 0) and (tokens_out is null or tokens_out >= 0)),
  constraint ob_cx_ai_calls_cost_check check (cost_usd >= 0),
  constraint ob_cx_ai_calls_actor_check check (char_length(btrim(actor)) between 1 and 60),
  constraint ob_cx_ai_calls_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade
);

comment on table public.ob_cx_ai_calls is
  'Custo de cada chamada de IA (OpenRouter) de uma rodada: modelo, tokens e custo REAL. Soma em '
  'ob_cx_rounds.spent_usd pelo mesmo teto da Apify (decisao 24). Escrita SO por ob_cx_ai_cost_record.';

create index if not exists idx_ob_cx_ai_calls_round on public.ob_cx_ai_calls (round_id, created_at);

-- -----------------------------------------------------------------------------
-- 4) Ajudantes puros
-- -----------------------------------------------------------------------------
-- Slug da pagina de empresa: SO de URL /company/<slug>. URL de busca ou de escola nao
-- serve ao ator de empresa (revisao do plano, M12) e devolve NULL.
create or replace function public.ob_cx_company_slug(p_url text)
returns text language sql immutable set search_path = public, pg_temp
as $$
  select case when s ~ '^[^/\s?#]+$' and char_length(s) <= 200 then s end
    from (select lower(substring(btrim(coalesce(p_url, ''))
                 from '(?i)^https?://(?:[a-z]{2,3}\.)?(?:www\.)?linkedin\.com/company/([^/?#\s]+)')) as s) x
$$;

-- Tira elementos do FIM do array ate o texto caber no teto (os CHECKs de tamanho de
-- ob_cx_profiles sao a trava estrutural de LGPD; aqui ninguem e recusado por isso).
create or replace function public.ob_cx_jsonb_fit(p_arr jsonb, p_max integer)
returns jsonb language plpgsql immutable set search_path = public, pg_temp
as $$
declare
  v jsonb := coalesce(p_arr, '[]'::jsonb);
begin
  if jsonb_typeof(v) <> 'array' then
    return null;
  end if;
  while char_length(v::text) > p_max and jsonb_array_length(v) > 0 loop
    v := v - (jsonb_array_length(v) - 1);
  end loop;
  return case when jsonb_array_length(v) = 0 then null else v end;
end;
$$;

-- Casamento pela forma canonica, contadores e as 2 tentativas pagas (review, 012).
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

create or replace function public.ob_cx_enrich_tentativas(p_kind text, p_key text)
returns integer language sql stable set search_path = public, pg_temp
as $$
  select count(*)::int
    from public.ob_cx_enrich_requests q
    join public.ob_cx_enrich_runs r on r.id = q.run_id
   where q.kind = p_kind and q.key = p_key and q.status = 'falhou' and r.apify_run_id is not null
$$;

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

-- -----------------------------------------------------------------------------
-- 5) ob_cx_enrich_candidates - a regra UNICA de "falta buscar"
-- -----------------------------------------------------------------------------
-- Perfil: item 'listado' da rodada sem perfil no cache, mais o sem_dado que a PROPRIA 3.0
-- marcou por falha ou cancelamento (retentar). Nunca 'fora_da_rede' (CX-33), nunca
-- 'perfil_nao_encontrado', nunca outro estado.
-- Empresa: slug da empresa ATUAL dos perfis dos itens 'listado' da rodada, sem cache, e
-- que a Apify nao tenha dito que nao existe.
-- Nos dois: nada que ja esteja num pedido aberto, de QUALQUER rodada - a mesma pessoa
-- conectada a duas contas nao e paga duas vezes (RF-32).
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

-- O que do teto esta PRESO: o teto de cada run ainda sem custo real, aberto ou com
-- inicio incerto (a Apify pode ter aceitado e nao sabemos - o dinheiro fica reservado).
create or replace function public.ob_cx_enrich_reservado(p_round_id uuid)
returns numeric language sql stable set search_path = public, pg_temp
as $$
  select coalesce(sum(r.max_charge_usd), 0)
    from public.ob_cx_enrich_runs r
   where r.round_id = p_round_id and r.cost_usd is null
     and (r.status in ('iniciado','rodando','sucedido') or r.error_code = 'inicio_incerto')
$$;

-- -----------------------------------------------------------------------------
-- 6) ob_cx_enrich_plan - READ-ONLY: "quanto custa e quanto tempo leva" ANTES de gastar
-- -----------------------------------------------------------------------------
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

comment on function public.ob_cx_enrich_plan(uuid) is
  'READ-ONLY. O que o enriquecimento da rodada vai buscar e custar ANTES de gastar: reuso x a buscar (perfis e '
  'empresas), custo projetado (empresas no pior caso), saldo do teto unico e o tempo MEDIDO nos runs ja colhidos.';

-- -----------------------------------------------------------------------------
-- 7) ob_cx_enrich_reserve - cria o run e os pedidos e prende o teto
-- -----------------------------------------------------------------------------
-- O dinheiro so sai depois disto: o run nasce aqui com o teto que vai no proprio run
-- (maxTotalChargeUsd = itens x preco + inicio) e so nasce se couber no saldo. FOR UPDATE
-- na rodada serializa dois starts ao mesmo tempo - o segundo ve o teto ja preso.
-- p_auto = true e a colheita encadeando as empresas depois dos perfis: so anda se o
-- ultimo gesto da rodada foi autorizar (nao cancelar), e nao recusa - devolve o bloqueio.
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

comment on function public.ob_cx_enrich_reserve(uuid, text, integer, boolean, text, boolean) is
  'Cria o run da Apify (status iniciado) e os pedidos, com o teto do proprio run = itens x preco + inicio, so se '
  'couber no saldo do teto unico da rodada (teto_insuficiente). Anda listada -> enriquecendo. Empresas so depois de '
  'todos os perfis. p_auto: encadeamento da colheita, que respeita o cancelamento. dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 8) ob_cx_enrich_started / ob_cx_enrich_run_fail - o resultado do POST de inicio
-- -----------------------------------------------------------------------------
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

-- A Apify recusou o inicio (4xx), ou o POST nao respondeu e NAO SE SABE se o run existe
-- (inicio_incerto: o teto fica preso em ob_cx_enrich_reservado, porque pode estar
-- gastando). Ninguem e marcado sem_dado: nada foi lido. Os pedidos ficam 'falhou' e as
-- chaves voltam a ser candidatas.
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

-- -----------------------------------------------------------------------------
-- 9) ob_cx_enrich_harvest - O ESCRITOR UNICO da colheita
-- -----------------------------------------------------------------------------
-- Chamado pela edge (poll) com o status da Apify e, depois do fim do run, com as
-- paginas do dataset em ordem (p_offset = de onde a pagina comeca) e por fim com
-- p_final = true e o custo lido do run.
--
-- Cada item da pagina chega ja reduzido pela edge (pickProfile / pickCompany):
--   perfil:  {consulta, retornado, location, atual:[{position, companyName,
--             companyLinkedinUrl}], experiencia:[{position, companyName,
--             companyLinkedinUrl, inicio, fim}], formacao:[{schoolName, degree,
--             fieldOfStudy, period}], competencias:[nome]}
--   empresa: {consulta, retornado, universalName, name, industry, employeeCount,
--             employeeCountRange:{start,end}, hq, website}
-- `consulta` e o originalQuery (o que NOS pedimos) - e por ele que a linha casa com o
-- pedido (prova 3.1: originalQuery.publicIdentifier / originalQuery.search). Linha que
-- nao casa com um pedido DESTE run e ignorada (nao_pedidos).
--
-- Fechamento (p_final), uma vez so:
--   SUCCEEDED com 0 linha        -> run falhou 'zero_linhas'; NINGUEM vira "sem dados"
--   SUCCEEDED e o teto acabou    -> colhido 'teto_do_run'; quem faltou segue 'listado'
--   SUCCEEDED                    -> quem faltou: perfil sem_dado 'perfil_nao_encontrado'
--   FAILED / TIMED-OUT / ABORTED -> quem faltou: perfil sem_dado 'enriquecimento_falhou'
--                                   ('enriquecimento_cancelado' se a rodada cancelou)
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

comment on function public.ob_cx_enrich_harvest(uuid, text, integer, jsonb, boolean, jsonb, text, boolean) is
  'ESCRITOR UNICO da colheita da Apify: status, paginas do dataset (por harvest_offset - pagina repetida nao faz '
  'nada), upsert do cache sem prazo (so os campos que decidem, com teto de tamanho) e o fechamento uma vez so: custo '
  'REAL (maior entre usageTotalUsd, eventos e piso) em spent_usd, zero_linhas como FALHA, sem_dado com motivo. '
  'dry_run DEFAULT TRUE.';

-- -----------------------------------------------------------------------------
-- 10) ob_cx_enrich_cancel - para o que esta rodando
-- -----------------------------------------------------------------------------
-- Run ainda sem runId: cancelado aqui mesmo (nada foi lido, ninguem e marcado). Run na
-- Apify: marca cancel_requested_at e devolve os runIds para a edge abortar; a colheita
-- seguinte fecha como 'cancelado' e quem nao voltou fica sem_dado
-- 'enriquecimento_cancelado' (retentavel). O evento enriquecimento_cancelado tambem
-- impede a colheita de encadear as empresas (p_auto).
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

-- -----------------------------------------------------------------------------
-- 11) ob_cx_enrich_has_work - o cron so chama a edge quando ha o que fazer
-- -----------------------------------------------------------------------------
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

-- -----------------------------------------------------------------------------
-- 12) ob_cx_ai_cost_record - o custo de IA no mesmo teto (CX-27)
-- -----------------------------------------------------------------------------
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
-- 13) ob_cx_cost_daily - o custo por dia, rodada e fonte
-- -----------------------------------------------------------------------------
-- Dia em America/Sao_Paulo (a dona le em horario de Brasilia). Run entra no dia em que foi
-- COLHIDO (quando o custo real e conhecido); run aberto aparece com o teto preso.
-- ATENCAO (21/10): esta e a versao da 3.0. O ESTADO ATUAL da view (+ o ramo da leitura do site, crawl4ai_* e
-- openrouter_site_*) esta em 041_ob_cx_site_funcoes.sql (migration ob_cx_site_v1b_funcoes).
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
 group by 1, 2, 3;

comment on view public.ob_cx_cost_daily is
  'Custo por dia (America/Sao_Paulo), rodada e fonte (apify_profile, apify_company, openrouter_<finalidade>): '
  'chamadas, itens, custo REAL e teto ainda preso em run aberto. security_invoker.';

-- -----------------------------------------------------------------------------
-- 14) RLS, privilegios e blindagem (padrao da 004 + CX-24)
-- -----------------------------------------------------------------------------
alter table public.ob_cx_enrich_requests enable row level security;
alter table public.ob_cx_ai_calls        enable row level security;

revoke all on public.ob_cx_enrich_requests, public.ob_cx_ai_calls, public.ob_cx_cost_daily from anon;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_cx_enrich_requests, public.ob_cx_ai_calls, public.ob_cx_cost_daily from authenticated;
grant select on public.ob_cx_enrich_requests, public.ob_cx_ai_calls, public.ob_cx_cost_daily to authenticated;

create policy team_read on public.ob_cx_enrich_requests
  for select to authenticated using ((select public.is_luby_team()));
create policy team_read on public.ob_cx_ai_calls
  for select to authenticated using ((select public.is_luby_team()));

revoke all on function public.ob_cx_apify_item_usd(text) from public, anon, authenticated;
revoke all on function public.ob_cx_apify_run_usd(text) from public, anon, authenticated;
revoke all on function public.ob_cx_apify_actor(text) from public, anon, authenticated;
revoke all on function public.ob_cx_company_slug(text) from public, anon, authenticated;
revoke all on function public.ob_cx_jsonb_fit(jsonb, integer) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_candidates(uuid, text) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_reservado(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_plan(uuid) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_reserve(uuid, text, integer, boolean, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_started(uuid, text, text, text, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_run_fail(uuid, text, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_harvest(uuid, text, integer, jsonb, boolean, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_cancel(uuid, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_has_work() from public, anon, authenticated;
revoke all on function public.ob_cx_ai_cost_record(uuid, text, text, integer, integer, numeric, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_url_decode(text) from public, anon, authenticated;
revoke all on function public.ob_cx_ident_canon(text) from public, anon, authenticated;
revoke all on function public.ob_cx_jsonb_soma(jsonb, jsonb) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_tentativas(text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_chave_presa(text, text) from public, anon, authenticated;
revoke all on function public.ob_cx_enrich_resolve_incerto(uuid, text, text, text, boolean) from public, anon, authenticated;

grant execute on function public.ob_cx_enrich_plan(uuid) to service_role;
grant execute on function public.ob_cx_enrich_reserve(uuid, text, integer, boolean, text, boolean) to service_role;
grant execute on function public.ob_cx_enrich_started(uuid, text, text, text, text, boolean) to service_role;
grant execute on function public.ob_cx_enrich_run_fail(uuid, text, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_enrich_harvest(uuid, text, integer, jsonb, boolean, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_enrich_cancel(uuid, text, boolean) to service_role;
grant execute on function public.ob_cx_enrich_has_work() to service_role;
grant execute on function public.ob_cx_ai_cost_record(uuid, text, text, integer, integer, numeric, text, boolean) to service_role;
grant execute on function public.ob_cx_enrich_resolve_incerto(uuid, text, text, text, boolean) to service_role;
