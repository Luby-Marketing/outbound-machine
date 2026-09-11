-- =============================================================================
-- Endurecimento do subsistema ob_eng_*  |  Tarefa 2.0 (achados do review)
--
-- Aplicado em 2026-09-09 como as migrations ob_eng_hardening_v1 e
-- ob_eng_ends_at_trigger_fix, com as 4 tabelas ainda VAZIAS - nenhuma
-- constraint aqui precisou de backfill.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- C1) Privilegios. O ALTER DEFAULT PRIVILEGES do schema public JA tinha dado ALL
-- para anon/authenticated nas tabelas novas, entao o "grant select" da migration
-- original foi no-op: anon ficou com INSERT/UPDATE/DELETE/TRUNCATE no ledger.
-- A RLS segura INSERT/UPDATE/DELETE (nao ha policy de escrita), mas TRUNCATE
-- NAO passa por RLS - e o ledger e a unica coisa insubstituivel do subsistema.
--
-- Nota para quem for conferir: information_schema.role_table_grants MENTE aqui,
-- porque so mostra grants visiveis ao papel atual. Use has_table_privilege().
--
-- Mesmo padrao da migration s2b_rls_e_grants_ob_alert_state.
-- -----------------------------------------------------------------------------
revoke all on public.ob_eng_routines, public.ob_eng_accounts,
              public.ob_eng_targets,  public.ob_eng_actions,
              public.ob_eng_health
  from anon;

revoke insert, update, delete, truncate, references, trigger
  on public.ob_eng_routines, public.ob_eng_accounts,
     public.ob_eng_targets,  public.ob_eng_actions
  from authenticated;

grant select on public.ob_eng_routines, public.ob_eng_accounts,
                public.ob_eng_targets,  public.ob_eng_actions,
                public.ob_eng_health
  to authenticated;

-- -----------------------------------------------------------------------------
-- C2) Ledger completo. Uma linha 'reacted'/'undone' sem reacted_at, sem conta ou
-- sem tipo de reacao:
--   (a) NAO e contada no teto diario (ob_eng_health conta com reacted_at is not
--       null), entao a conta parece ter 80 sobrando e pode estourar o limite; e
--   (b) NAO pode ser desfeita - o DELETE /posts/{id}/reactions do Unipile exige
--       reaction + account_id. Seria uma reacao viva no LinkedIn sem volta.
-- -----------------------------------------------------------------------------
alter table public.ob_eng_actions
  add constraint ob_eng_actions_reacted_complete_check
  check (status not in ('reacted','undone')
      or (reacted_at is not null
      and unipile_account_id is not null
      and reaction_type is not null));

alter table public.ob_eng_actions
  add constraint ob_eng_actions_undone_complete_check
  check (status <> 'undone' or undone_at is not null);

-- -----------------------------------------------------------------------------
-- M2) Coerencia do ledger com o target. lead_id/routine_id no ledger sao
-- desnormalizacao; sem FK composta um valor divergente quebra a erasure LGPD
-- (o target some por cascade, a action fica, o NO ACTION vira erro duro) e
-- falseia as metricas por rotina.
-- -----------------------------------------------------------------------------
alter table public.ob_eng_targets
  add constraint ob_eng_targets_id_lead_id_key    unique (id, lead_id);
alter table public.ob_eng_targets
  add constraint ob_eng_targets_routine_id_id_key unique (routine_id, id);

-- a FK composta ja garante a existencia do target: a simples virou redundante
alter table public.ob_eng_actions drop constraint ob_eng_actions_target_id_fkey;

alter table public.ob_eng_actions
  add constraint ob_eng_actions_target_id_lead_id_fkey
  foreign key (target_id, lead_id)
  references public.ob_eng_targets (id, lead_id) on delete no action;

alter table public.ob_eng_actions
  add constraint ob_eng_actions_routine_id_target_id_fkey
  foreign key (routine_id, target_id)
  references public.ob_eng_targets (routine_id, id) on delete no action;

-- -----------------------------------------------------------------------------
-- M3) RF-06 vira invariante de schema: a conta fixa de um lead tem de ser uma
-- conta DAQUELA rotina, nao um sender qualquer. Fecha tambem a redistribuicao
-- do RF-12. O UNIQUE de apoio ja existia em ob_eng_accounts.
-- (assigned_account_id nullable + MATCH SIMPLE => target sem conta continua ok)
-- -----------------------------------------------------------------------------
alter table public.ob_eng_targets drop constraint ob_eng_targets_assigned_account_id_fkey;

alter table public.ob_eng_targets
  add constraint ob_eng_targets_routine_id_assigned_account_id_fkey
  foreign key (routine_id, assigned_account_id)
  references public.ob_eng_accounts (routine_id, unipile_account_id) on delete no action;

-- indice da FK nova; serve tambem "leads da conta X nesta rotina" (RF-12)
drop index if exists public.idx_ob_eng_targets_account;
create index if not exists idx_ob_eng_targets_routine_account
  on public.ob_eng_targets (routine_id, assigned_account_id);

-- -----------------------------------------------------------------------------
-- M5) As sentinelas de error_reason viram contrato de verdade - a view le
-- 'no_posts' literalmente, e todo o resto do subsistema tem CHECK.
-- Prefixo err: e a valvula para erro inesperado.
-- -----------------------------------------------------------------------------
alter table public.ob_eng_targets
  add constraint ob_eng_targets_error_reason_check
  check (error_reason is null
      or error_reason in ('no_posts','profile_not_found','account_unavailable')
      or error_reason like 'err:%');

comment on column public.ob_eng_targets.error_reason is
  'RF-15 (sem acao != erro). Sentinelas (CHECK): no_posts (lead sem publicacoes - o target segue active, pode publicar amanha), profile_not_found (com status=no_profile), account_unavailable. Erro inesperado usa o prefixo err:. IMPORTANTE: limpar para NULL quando a situacao se resolve, senao o lead fica contado em ob_eng_health.leads_no_post para sempre.';

-- -----------------------------------------------------------------------------
-- M4) ends_at passa a ser DERIVADO de starts_at + duration_days. O RF-12 deixa
-- editar a duracao e o RF-13 encerra por ends_at: sem isto, editar a duracao
-- seria silenciosamente ignorado pelo tick e a rotina encerraria na data velha.
--
-- Nao da para fazer com CHECK: timestamptz + interval e STABLE (depende do
-- TimeZone da sessao), e CHECK exige IMMUTABLE.
-- -----------------------------------------------------------------------------
create or replace function public.ob_eng_set_ends_at()
returns trigger language plpgsql set search_path = public as $fn$
begin
  if new.starts_at is null then
    new.ends_at := null;
  else
    new.ends_at := new.starts_at + make_interval(days => new.duration_days);
  end if;
  return new;
end
$fn$;

comment on function public.ob_eng_set_ends_at() is
  'Mantem ob_eng_routines.ends_at = starts_at + duration_days. duration_days e a verdade; ends_at e derivado (RF-12 edita a duracao, RF-13 encerra pela data).';

-- ATENCAO: SEM lista de colunas (nada de "update of starts_at, duration_days").
-- Com a lista, um "update ... set ends_at = <qualquer coisa>" nao dispara o
-- trigger e o valor gruda - que e exatamente o jeito de quebrar o RF-13 em
-- silencio. Isso foi pego pelo teste 10 da suite.
drop trigger if exists ob_eng_routines_ends_at on public.ob_eng_routines;
create trigger ob_eng_routines_ends_at
  before insert or update on public.ob_eng_routines
  for each row execute function public.ob_eng_set_ends_at();

comment on column public.ob_eng_routines.ends_at is
  'DERIVADO por trigger: starts_at + duration_days. Nao gravar a mao - qualquer valor e sobrescrito. RF-13: ob_eng_tick encerra (completed) quando now() >= ends_at.';
comment on column public.ob_eng_routines.duration_days is
  'RF-01: a duracao em dias e a fonte de verdade; ends_at e recalculado a partir dela (RF-12 permite editar a duracao com a rotina em andamento).';
