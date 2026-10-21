-- =============================================================================
-- 041b_ob_cx_site_review_schema.sql  -  migration ob_cx_site_v2a_review_schema
-- Tratamento do review da 2.0 de prd-site-empresa-e-ofertas (02_task_review.md) - a parte de ESQUEMA, sem DROP.
--
--   M5    ob_cx_site_situacoes(): a lista fechada de situacoes num lugar so, agora com 'bloqueado' (anti-robo/WAF,
--         403 blocked do crawl4ai). O CHECK passa a ler daqui na 041c (a unica parte com DROP CONSTRAINT).
--   M1    ob_cx_sites.aprofundar: a decisao do RF-14 fica no cache, para a rodada que REAPROVEITA a home ganhar o
--         seu deep quando o aprofundamento falta (a claim cria; 041d).
--   7/90  decisao da sessao principal: valido_ate = leitura + 7 dias para falha passageira (fora_do_ar,
--         robots_inalcancavel, bloqueado, e lido SEM decisao = decisao_indisponivel) e + 90 dias para o resto. Numeros
--         LITERAIS na expressao: uma coluna STORED nao se recalcula quando uma funcao muda.
--   M2    ob_cx_site_presumidos: a reserva de um claim cujo lease venceu vira um PRESUMIDO (presume-se que a edge
--         gastou) e fica presa ate o apply atrasado daquele claim (claim_perdido) liquidar o custo real.
--   m3    ob_cx_site_worker: o lease do worker numa linha propria - a claim so entrega lote a quem o tem.
--
-- Tabela vazia e nada chamando: tudo aditivo (coluna nova, troca da expressao gerada, duas tabelas novas).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) M5: a lista fechada de situacoes
-- -----------------------------------------------------------------------------
create or replace function public.ob_cx_site_situacoes()
returns text[]
language sql
immutable
parallel safe
set search_path = ''
as $$
  select array['lido', 'sem_site', 'so_vagas_de_terceiros', 'fora_do_ar', 'bloqueado', 'bloqueado_robots',
               'robots_inalcancavel', 'sem_conteudo', 'so_login', 'nao_e_o_site']::text[]
$$;

comment on function public.ob_cx_site_situacoes() is
  'Lista fechada das situacoes da leitura do site (CHECK de ob_cx_sites e o apply leem daqui). bloqueado = anti-robo/'
  'WAF (403 blocked); bloqueado_robots = proibido pelo robots.txt; so_login = 403 login-wall. Mudar = migration nova.';

-- -----------------------------------------------------------------------------
-- 2) M1: a decisao de aprofundar fica no cache
-- -----------------------------------------------------------------------------
alter table public.ob_cx_sites add column aprofundar boolean not null default false;
alter table public.ob_cx_sites add constraint ob_cx_sites_aprofundar_check check (not aprofundar or decisao is not null);

comment on column public.ob_cx_sites.aprofundar is
  'RF-14 decidido pela edge na leitura da home (bom alvo, ou nao com confianca baixa). Com aprofundar e sem '
  'aprofundado_em, toda rodada ativa que reaproveitar a home ganha o seu deep (ob_cx_site_deeps_faltando).';

-- -----------------------------------------------------------------------------
-- 3) Validade por situacao (decisao da sessao principal, 21/10): 7 dias para falha passageira, 90 para o resto
-- -----------------------------------------------------------------------------
alter table public.ob_cx_sites alter column valido_ate set expression as (
  ((lido_em at time zone 'UTC')
   + case when situacao in ('fora_do_ar', 'robots_inalcancavel', 'bloqueado') or (situacao = 'lido' and decisao is null)
          then interval '7 days' else interval '90 days' end)
  at time zone 'UTC');

comment on column public.ob_cx_sites.valido_ate is
  'Gerada: lido_em + 7 dias (UTC) para falha passageira - fora_do_ar, robots_inalcancavel, bloqueado e lido sem '
  'decisao (decisao_indisponivel) -, + 90 dias para o resto. A claim nunca entrega empresa com valido_ate > now().';

-- -----------------------------------------------------------------------------
-- 4) M2: o presumido de um claim vencido
-- -----------------------------------------------------------------------------
-- Uma linha por claim cujo lease venceu e cujo job foi mexido (reentregue, esgotado, reaproveitado ou sem home):
-- a reserva daquele claim fica presa em ob_cx_site_reservado ate o apply atrasado do MESMO claim liquidar o custo
-- real (claim_perdido). Nunca libera saldo de tentativa que pode ter sido paga.
create table public.ob_cx_site_presumidos (
  claim_id       uuid        primary key,
  job_id         uuid        not null,
  round_id       uuid        not null,
  usd            numeric(10,4) not null,
  causa          text        not null,
  liquidado_em   timestamptz,
  liquidado_usd  numeric(10,4),
  created_at     timestamptz not null default now(),

  constraint ob_cx_site_presumidos_job_id_fkey
    foreign key (job_id) references public.ob_cx_site_jobs (id) on delete cascade,
  constraint ob_cx_site_presumidos_round_id_fkey
    foreign key (round_id) references public.ob_cx_rounds (id) on delete cascade,
  constraint ob_cx_site_presumidos_usd_check
    check (usd >= 0 and (liquidado_usd is null or liquidado_usd >= 0)),
  constraint ob_cx_site_presumidos_liquidado_check
    check ((liquidado_em is null) = (liquidado_usd is null)),
  constraint ob_cx_site_presumidos_causa_check
    check (causa in ('reentregue', 'esgotado', 'reaproveitado', 'sem_home'))
);

comment on table public.ob_cx_site_presumidos is
  'Reserva presumida de um claim cujo lease venceu (a edge pode ter gastado): presa em ob_cx_site_reservado ate o '
  'apply atrasado daquele claim (claim_perdido) liquidar o custo real. Escrita so pela claim e pelo apply.';

create index ob_cx_site_presumidos_aberto_idx on public.ob_cx_site_presumidos (round_id) where liquidado_em is null;
create index ob_cx_site_presumidos_job_idx on public.ob_cx_site_presumidos (job_id);

-- -----------------------------------------------------------------------------
-- 5) m3: o lease do worker (um por vez)
-- -----------------------------------------------------------------------------
-- Uma linha so (id = 1). A claim toma o lease (UPDATE atomico: livre, vencido ou do proprio worker) antes de
-- entregar; o fim do poll o solta (ob_cx_site_worker_release) e chama o kick. O kick so chama a edge com o lease
-- livre. Duracao = o lease do job (420 s padrao: a parede da edge no plano Pro e 400 s; o poll orca ~100 s).
create table public.ob_cx_site_worker (
  id          smallint    primary key default 1,
  worker_id   uuid,
  lease_ate   timestamptz,
  updated_at  timestamptz not null default now(),

  constraint ob_cx_site_worker_um_check check (id = 1),
  constraint ob_cx_site_worker_lease_check check ((worker_id is null) = (lease_ate is null))
);

comment on table public.ob_cx_site_worker is
  'O lease do worker da leitura do site (uma linha): so quem o tem recebe lote da ob_cx_site_claim. Solto por '
  'ob_cx_site_worker_release no fim do poll; vence sozinho se a edge morrer.';

insert into public.ob_cx_site_worker (id) values (1);

create trigger ob_cx_site_worker_moddatetime before update on public.ob_cx_site_worker
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- 6) RLS e privilegios (o mesmo padrao da 040: o service_role so le)
-- -----------------------------------------------------------------------------
alter table public.ob_cx_site_presumidos enable row level security;
alter table public.ob_cx_site_worker     enable row level security;

revoke all on public.ob_cx_site_presumidos, public.ob_cx_site_worker from anon;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_cx_site_presumidos, public.ob_cx_site_worker from authenticated;
revoke insert, update, delete, truncate, references, trigger, maintain
  on public.ob_cx_site_presumidos, public.ob_cx_site_worker from service_role;
grant select on public.ob_cx_site_presumidos, public.ob_cx_site_worker to authenticated, service_role;

create policy team_read on public.ob_cx_site_presumidos
  for select to authenticated using ((select public.is_luby_team()));
create policy team_read on public.ob_cx_site_worker
  for select to authenticated using ((select public.is_luby_team()));

-- a lista de situacoes e ajudante (o CHECK e o apply rodam como o dono): fechada para todos os papeis
revoke all on function public.ob_cx_site_situacoes() from public, anon, authenticated, service_role;
