-- =============================================================================
-- Rotina de Engajamento no LinkedIn (v1 - curtir/reagir)  |  Tarefa 2.0
-- Subsistema ob_eng_*: 4 tabelas + coluna de pacing + indices + view de saude.
--
-- Projeto: nearsmart / pbvjsixlqnuzcnqahbxu
-- Spec:    profile_engagement/tasks/prd-engajamento-linkedin/techspec.md
--          secao "Modelos de dados" + "Sequenciamento do desenvolvimento" (item 1)
--
-- Migration ADITIVA: so cria objetos novos + 1 coluna com default em li_senders
-- (default constante => sem rewrite de tabela). Nao altera nada do motor ob_*/li_*.
--
-- >>> ESTE ARQUIVO SOZINHO NAO E O ESTADO FINAL. Aplique tambem o
-- >>> 003_ob_eng_hardening.sql, que corrige/aperta:
-- >>>   - os grants (a secao 8 aqui e no-op: o ALTER DEFAULT PRIVILEGES do
-- >>>     schema public ja da ALL para anon/authenticated em tabela nova);
-- >>>   - completude do ledger para status reacted/undone;
-- >>>   - FKs compostas (coerencia ledger<->target e RF-06);
-- >>>   - CHECK nas sentinelas de error_reason;
-- >>>   - ends_at derivado por trigger.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1) ob_eng_routines - a rotina
-- -----------------------------------------------------------------------------
create table if not exists public.ob_eng_routines (
  id                   uuid        primary key default gen_random_uuid(),
  name                 text        not null,
  status               text        not null default 'paused',
  reaction_type        text        not null default 'linkedin_like',
  duration_days        integer     not null,
  starts_at            timestamptz,
  ends_at              timestamptz,
  screen_enabled       boolean     not null default true,
  max_per_lead         integer     not null default 3,
  max_per_lead_per_day integer     not null default 1,
  backfill_recent      integer     not null default 1,
  market               text        not null default 'us',
  source_campaign_id   uuid,
  created_by           text,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),

  constraint ob_eng_routines_status_check
    check (status in ('paused','active','completed')),
  -- RF-04: like default, configuravel para uma das reacoes suportadas pelo Unipile.
  -- ATENCAO: a doc do provedor tem a inconsistencia "insighful"; a string correta
  -- deve ser reconfirmada no build do executor (tarefa 3.0).
  constraint ob_eng_routines_reaction_type_check
    check (reaction_type in ('linkedin_like','linkedin_celebrate','linkedin_support',
                             'linkedin_love','linkedin_insightful','linkedin_funny')),
  constraint ob_eng_routines_duration_days_check   check (duration_days > 0),
  constraint ob_eng_routines_max_per_lead_check    check (max_per_lead > 0),
  constraint ob_eng_routines_max_per_day_check     check (max_per_lead_per_day > 0
                                                      and max_per_lead_per_day <= max_per_lead),
  constraint ob_eng_routines_backfill_check        check (backfill_recent >= 0),
  -- ob_li_in_window()/li_market_config casam por lower(market): garante o mesmo caso.
  constraint ob_eng_routines_market_lower_check    check (market = lower(market)),
  constraint ob_eng_routines_window_check
    check (starts_at is null or ends_at is null or ends_at > starts_at),

  constraint ob_eng_routines_market_fkey
    foreign key (market) references public.li_market_config (market) on delete restrict,
  constraint ob_eng_routines_source_campaign_id_fkey
    foreign key (source_campaign_id) references public.ob_campaigns (id) on delete set null
);

comment on table  public.ob_eng_routines is
  'Rotina de engajamento no LinkedIn (v1: reagir aos posts do proprio lead). status: paused|active|completed. Regra do motor: cria-se paused, ativa-se por ultimo.';
comment on column public.ob_eng_routines.ends_at is
  'starts_at + duration_days. RF-13: ob_eng_tick encerra a rotina (completed) quando now() >= ends_at.';
comment on column public.ob_eng_routines.market is
  'FK para li_market_config: define a janela comercial/fuso (RF-08). Existem us e br.';
comment on column public.ob_eng_routines.screen_enabled is
  'RF-05/Q2: triagem de conteudo por IA antes de reagir. Default ON.';
comment on column public.ob_eng_routines.backfill_recent is
  'Q3: quantos posts recentes ja existentes engajar no inicio (0 = so posts novos).';

-- -----------------------------------------------------------------------------
-- 2) ob_eng_accounts - contas Unipile atribuidas a rotina (ponte para li_senders)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_eng_accounts (
  id                 uuid        primary key default gen_random_uuid(),
  routine_id         uuid        not null,
  unipile_account_id text        not null,
  is_active          boolean     not null default true,
  added_at           timestamptz not null default now(),
  removed_at         timestamptz,

  constraint ob_eng_accounts_routine_id_fkey
    foreign key (routine_id) references public.ob_eng_routines (id) on delete cascade,
  -- restrict: espelha o gotcha do motor "nunca desligue um sender com fila" -
  -- apagar o sender deixaria targets orfaos e reacoes sem como desfazer.
  constraint ob_eng_accounts_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete restrict,
  constraint ob_eng_accounts_routine_id_unipile_account_id_key
    unique (routine_id, unipile_account_id)
);

comment on table public.ob_eng_accounts is
  'RF-06: as N contas Unipile de uma rotina. Remover uma conta = is_active=false + removed_at; os leads dela sao redistribuidos entre as restantes (RF-12), a linha nunca e apagada.';

-- -----------------------------------------------------------------------------
-- 3) ob_eng_targets - um lead da rotina (analogo ao enrollment)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_eng_targets (
  id                  uuid        primary key default gen_random_uuid(),
  routine_id          uuid        not null,
  lead_id             uuid        not null,
  assigned_account_id text,
  provider_id         text,
  status              text        not null default 'active',
  reactions_done      integer     not null default 0,
  last_reacted_on     date,
  next_poll_at        timestamptz not null default now(),
  locked_at           timestamptz,
  error_reason        text,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),

  constraint ob_eng_targets_status_check
    check (status in ('active','stopped','exhausted','no_profile','skipped')),
  constraint ob_eng_targets_reactions_done_check check (reactions_done >= 0),

  constraint ob_eng_targets_routine_id_fkey
    foreign key (routine_id) references public.ob_eng_routines (id) on delete cascade,
  constraint ob_eng_targets_lead_id_fkey
    foreign key (lead_id) references public.ob_leads (id) on delete cascade,
  constraint ob_eng_targets_assigned_account_id_fkey
    foreign key (assigned_account_id) references public.li_senders (unipile_account_id) on delete restrict,
  constraint ob_eng_targets_routine_id_lead_id_key
    unique (routine_id, lead_id)
);

comment on table public.ob_eng_targets is
  'Um lead dentro de uma rotina. status: active|stopped|exhausted|no_profile|skipped. Editar a rotina (RF-12) muda status, nunca apaga a linha - o historico e preservado.';
comment on column public.ob_eng_targets.assigned_account_id is
  'RF-06: conta FIXA do lead enquanto essa conta continuar na rotina. So e reatribuida quando a conta e removida (RF-12).';
comment on column public.ob_eng_targets.provider_id is
  'provider_id do LinkedIn em cache (resolvido a partir de ob_leads.linkedin_url), para nao re-resolver o perfil a cada poll.';
comment on column public.ob_eng_targets.next_poll_at is
  'Quando este lead pode ser varrido de novo. Limita a leitura a <= 1 poll/lead/dia (nao ha webhook de post novo).';
comment on column public.ob_eng_targets.locked_at is
  'Lock otimista do ob_eng_tick para nao processar o mesmo target em ticks concorrentes.';
-- Contrato de sentinelas: consumido pela view ob_eng_health e pelo ob_eng_status (RF-14).
comment on column public.ob_eng_targets.error_reason is
  'RF-15 (sem acao != erro). Sentinelas do contrato: no_posts (lead sem publicacoes - o target segue active, pode publicar amanha), profile_not_found (com status=no_profile), account_unavailable. Texto livre so para erro inesperado.';

-- -----------------------------------------------------------------------------
-- 4) ob_eng_actions - O LEDGER (coracao do status, da idempotencia e - desde que o
--    RF-11 saiu do escopo em 2026-09-09 - da lista de remocao MANUAL)
-- -----------------------------------------------------------------------------
create table if not exists public.ob_eng_actions (
  id                 uuid        primary key default gen_random_uuid(),
  routine_id         uuid        not null,
  target_id          uuid        not null,
  lead_id            uuid        not null,
  unipile_account_id text,
  post_id            text        not null,
  post_url           text,
  post_summary       text,
  reaction_type      text,
  status             text        not null,
  screen_safe        boolean,
  screen_reason      text,
  reacted_at         timestamptz,
  undone_at          timestamptz,
  error_reason       text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),

  constraint ob_eng_actions_status_check
    check (status in ('reacted','undone','failed','screened_out')),
  constraint ob_eng_actions_reaction_type_check
    check (reaction_type is null or reaction_type in
           ('linkedin_like','linkedin_celebrate','linkedin_support',
            'linkedin_love','linkedin_insightful','linkedin_funny')),
  -- LGPD: post_summary e um rotulo curto e opcional. O texto do post NAO e persistido.
  constraint ob_eng_actions_post_summary_len_check
    check (post_summary is null or char_length(post_summary) <= 280),
  -- so se pode desfazer o que foi reagido
  constraint ob_eng_actions_undone_check
    check (undone_at is null or reacted_at is not null),

  -- NO ACTION (e nao cascade): apagar uma rotina/target que ja tem ledger falha de
  -- proposito. Uma linha perdida e uma reacao que nunca mais pode ser desfeita.
  -- Parar/remover uma rotina e mudanca de status, nunca DELETE (RF-10).
  -- Ja lead_id e CASCADE: apagar o lead (direito ao esquecimento/LGPD) leva junto o
  -- ledger dele - e NO ACTION, checado no fim do comando, nao trava esse apagamento.
  constraint ob_eng_actions_routine_id_fkey
    foreign key (routine_id) references public.ob_eng_routines (id) on delete no action,
  constraint ob_eng_actions_target_id_fkey
    foreign key (target_id) references public.ob_eng_targets (id) on delete no action,
  constraint ob_eng_actions_lead_id_fkey
    foreign key (lead_id) references public.ob_leads (id) on delete cascade,
  constraint ob_eng_actions_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders (unipile_account_id) on delete restrict,

  -- Idempotencia: 1 reacao por (lead da rotina, post). Guarda o dedup, o undo e o
  -- cache da triagem. Repetir a varredura do mesmo post NAO gera nova acao.
  constraint ob_eng_actions_target_id_post_id_key
    unique (target_id, post_id)
);

comment on table public.ob_eng_actions is
  'LEDGER do engajamento: 1 linha por post/lead. E ao mesmo tempo a fonte do status (RF-14), '
  'a guarda de idempotencia e - como o desfazer automatico NAO existe no v1 (RF-11 fora de '
  'escopo desde 2026-09-09, sem rota de remocao no provedor) - a UNICA lista do que precisa ser '
  'descurtido a mao. post_id e post_url tem de ser gravados ATOMICAMENTE no sucesso da reacao: '
  'linha perdida e curtida publica e permanente que ninguem mais consegue localizar.';
comment on column public.ob_eng_actions.status is
  'reacted (reagiu) | undone (RESERVADO - nada escreve no v1: sem rota de remocao, marcar undone '
  'seria mentir que a curtida saiu do LinkedIn) | failed (tentou e falhou) | screened_out (triagem '
  'IA vetou - nunca chegou a reagir).';

-- Aplicado tambem como migration ob_eng_actions_comment_rf11_out_of_scope (2026-09-09).
comment on column public.ob_eng_actions.undone_at is
  'RESERVADO no v1 - sempre null. So pode ser preenchido com confirmacao do provedor de que a '
  'reacao saiu do LinkedIn, e essa rota nao existe nesta instancia (RF-11 fora de escopo).';
comment on column public.ob_eng_actions.post_summary is
  'LGPD: rotulo curto e OPCIONAL (<= 280 chars) so para o usuario reconhecer o post. Nao guardar o texto da publicacao.';
comment on column public.ob_eng_actions.unipile_account_id is
  'Conta que executou. Usada para o teto diario de reacoes (li_senders.daily_react_cap), que e por conta e global - nao por rotina.';

-- -----------------------------------------------------------------------------
-- 5) li_senders.daily_react_cap - cota de REACOES, separada de convite/mensagem
-- -----------------------------------------------------------------------------
alter table public.li_senders
  add column if not exists daily_react_cap integer not null default 80;

do $mig$
begin
  if not exists (select 1 from pg_constraint
                 where conrelid = 'public.li_senders'::regclass
                   and conname  = 'li_senders_daily_react_cap_check') then
    alter table public.li_senders
      add constraint li_senders_daily_react_cap_check check (daily_react_cap >= 0);
  end if;
end
$mig$;

comment on column public.li_senders.daily_react_cap is
  'RF-07/Q4: teto diario de REACOES por conta. O Unipile conta reacao numa cota propria - reagir NAO consome daily_invite_cap, daily_message_cap, weekly_invite_cap nem os token buckets. Default 80, conservador. Na duvida, baixe.';

-- -----------------------------------------------------------------------------
-- 6) Indices
-- -----------------------------------------------------------------------------
-- fila do tick: quem esta devido nesta rotina
create index if not exists idx_ob_eng_targets_due
  on public.ob_eng_targets (routine_id, status, next_poll_at);
-- ledger por rotina: undo, status e taxa de falha
create index if not exists idx_ob_eng_actions_routine_status
  on public.ob_eng_actions (routine_id, status);
-- teto diario por conta (view ob_eng_health + ob_eng_tick) e tambem o indice da FK
create index if not exists idx_ob_eng_actions_account_day
  on public.ob_eng_actions (unipile_account_id, reacted_at desc);
-- indices das demais FKs (as outras ja sao cobertas pela coluna-lider de um indice acima)
create index if not exists idx_ob_eng_targets_lead
  on public.ob_eng_targets (lead_id);
create index if not exists idx_ob_eng_targets_account
  on public.ob_eng_targets (assigned_account_id);
create index if not exists idx_ob_eng_accounts_account
  on public.ob_eng_accounts (unipile_account_id);
create index if not exists idx_ob_eng_actions_lead
  on public.ob_eng_actions (lead_id);
create index if not exists idx_ob_eng_routines_source_campaign
  on public.ob_eng_routines (source_campaign_id);

-- -----------------------------------------------------------------------------
-- 7) updated_at automatico (mesma convencao das tabelas li_*)
-- -----------------------------------------------------------------------------
drop trigger if exists ob_eng_routines_moddatetime on public.ob_eng_routines;
create trigger ob_eng_routines_moddatetime before update on public.ob_eng_routines
  for each row execute function extensions.moddatetime (updated_at);

drop trigger if exists ob_eng_targets_moddatetime on public.ob_eng_targets;
create trigger ob_eng_targets_moddatetime before update on public.ob_eng_targets
  for each row execute function extensions.moddatetime (updated_at);

drop trigger if exists ob_eng_actions_moddatetime on public.ob_eng_actions;
create trigger ob_eng_actions_moddatetime before update on public.ob_eng_actions
  for each row execute function extensions.moddatetime (updated_at);

-- -----------------------------------------------------------------------------
-- 8) RLS - mesmo padrao das demais tabelas ob_* (leitura so para o time Luby;
--    escrita so por service_role / RPC security definer). Sem acesso para anon.
-- -----------------------------------------------------------------------------
alter table public.ob_eng_routines enable row level security;
alter table public.ob_eng_accounts enable row level security;
alter table public.ob_eng_targets  enable row level security;
alter table public.ob_eng_actions  enable row level security;

drop policy if exists team_read on public.ob_eng_routines;
create policy team_read on public.ob_eng_routines
  for select to authenticated using ((select public.is_luby_team()));

drop policy if exists team_read on public.ob_eng_accounts;
create policy team_read on public.ob_eng_accounts
  for select to authenticated using ((select public.is_luby_team()));

drop policy if exists team_read on public.ob_eng_targets;
create policy team_read on public.ob_eng_targets
  for select to authenticated using ((select public.is_luby_team()));

drop policy if exists team_read on public.ob_eng_actions;
create policy team_read on public.ob_eng_actions
  for select to authenticated using ((select public.is_luby_team()));

-- ATENCAO: estes grants sao NO-OP sozinhos. O ALTER DEFAULT PRIVILEGES do schema
-- public ja concedeu ALL a anon e authenticated no momento do CREATE TABLE.
-- Quem realmente fecha isso e o 003_ob_eng_hardening.sql (revoke). Confira com
-- has_table_privilege(), nunca com information_schema.role_table_grants.
grant select on public.ob_eng_routines to authenticated;
grant select on public.ob_eng_accounts to authenticated;
grant select on public.ob_eng_targets  to authenticated;
grant select on public.ob_eng_actions  to authenticated;
