-- =============================================================================
-- ob_eng_events  |  Tarefa 3.0  -  log de eventos APPEND-ONLY do subsistema
--
-- POR QUE UMA TABELA NOVA E NAO ob_activities:
--   ob_activities.enrollment_id e ob_activities.campaign_id sao NOT NULL, com FK
--   para ob_enrollments/ob_campaigns. Uma rotina de engajamento pode existir
--   SOZINHA (RF-02, "campanha so de engajamento") - nao tem enrollment nem
--   campanha. Espelhar em ob_activities exigiria afrouxar um invariante de uma
--   tabela viva (~137k linhas) lida por ob_tick e por 3 views do motor.
--   Decisao tomada em 2026-09-09: log proprio, motor intocado.
--
-- POR QUE APPEND-ONLY (contrato #11 do README, que a tarefa 8.0 depende):
--   o ledger ob_eng_actions e reescrito por UPDATE (o UNIQUE(target_id,post_id)
--   obriga upsert no retry). Entao um 'failed' que depois vira 'reacted' SOME do
--   ledger. A taxa de falha em 2h do alerta eng_error tem de sair DAQUI.
--   Consequencia: esta tabela NAO tem updated_at nem trigger de moddatetime, e
--   nada no subsistema pode dar UPDATE nela. So INSERT.
--
-- APLICADO em 2026-09-09 como DUAS migrations: ob_eng_events_v1 e, depois do
-- teste 51 pegar o defeito de cascade, ob_eng_events_lead_cascade_fix. Este
-- arquivo ja reflete o estado FINAL - aplicar so ele num banco novo basta.
-- =============================================================================

create table if not exists public.ob_eng_events (
  id                  uuid primary key default gen_random_uuid(),
  routine_id          uuid not null,
  target_id           uuid not null,
  lead_id             uuid not null,
  action_id           uuid null,                 -- null quando a falha ocorre antes do ledger
  unipile_account_id  text null,
  event_type          text not null,
  post_id             text null,
  payload             jsonb not null default '{}'::jsonb,
  created_at          timestamptz not null default now(),

  -- Os 4 tipos declarados no CLAUDE.md para esta feature. A 8.0 estende se
  -- precisar de eventos de ciclo de vida.
  constraint ob_eng_events_event_type_check check (event_type in (
    'li_post_reacted', 'li_reaction_undone', 'li_post_screened', 'li_react_failed')),

  -- LGPD: payload e rotulo curto/tecnico, nunca o texto da publicacao.
  -- char_length(jsonb::text) e nao pg_column_size(): a segunda e STABLE e o
  -- Postgres recusa funcao nao-imutavel em CHECK.
  constraint ob_eng_events_payload_size_check check (char_length(payload::text) <= 2048),

  constraint ob_eng_events_routine_id_fkey
    foreign key (routine_id) references public.ob_eng_routines(id),

  -- Coerencia, no mesmo molde do ledger: o evento nao pode apontar para um
  -- target de outra rotina nem para um lead que nao e o daquele target.
  constraint ob_eng_events_routine_id_target_id_fkey
    foreign key (routine_id, target_id) references public.ob_eng_targets(routine_id, id),

  constraint ob_eng_events_target_id_lead_id_fkey
    foreign key (target_id, lead_id) references public.ob_eng_targets(id, lead_id),

  -- O cascade da erasure LGPD vem DIRETO de ob_leads, nunca da FK composta para o
  -- target. Cascatear pela composta conflita com a NO ACTION irma (as duas apontam
  -- para ob_eng_targets) e o DELETE do lead falha com 23503 - foi o que o teste 51
  -- pegou. Mesmo desenho ja provado no ledger ob_eng_actions.
  constraint ob_eng_events_lead_id_fkey
    foreign key (lead_id) references public.ob_leads(id) on delete cascade,

  constraint ob_eng_events_action_id_fkey
    foreign key (action_id) references public.ob_eng_actions(id) on delete cascade,

  constraint ob_eng_events_unipile_account_id_fkey
    foreign key (unipile_account_id) references public.li_senders(unipile_account_id)
    on delete restrict
);

comment on table public.ob_eng_events is
  'Log APPEND-ONLY do subsistema de engajamento. Existe porque ob_activities exige '
  'enrollment_id/campaign_id NOT NULL e a rotina pode ser standalone (RF-02). '
  'NUNCA dar UPDATE aqui: a taxa de falha do alerta eng_error (8.0) depende de o '
  'historico ser imutavel, ja que o ledger ob_eng_actions e reescrito no retry.';

comment on column public.ob_eng_events.action_id is
  'Linha do ledger que originou o evento. Null quando a falha aconteceu antes de '
  'existir linha no ledger.';

comment on column public.ob_eng_events.payload is
  'Rotulo tecnico curto (status HTTP, classe do erro, versao da API usada). LGPD: '
  'nunca o texto da publicacao.';

-- Indice que a 8.0 usa: taxa de falha por rotina numa janela recente.
create index if not exists ob_eng_events_routine_type_created_idx
  on public.ob_eng_events (routine_id, event_type, created_at desc);

-- Historico por lead (status RF-14 e auditoria de erasure).
create index if not exists ob_eng_events_lead_created_idx
  on public.ob_eng_events (lead_id, created_at desc);

-- -----------------------------------------------------------------------------
-- RLS e grants - mesmo padrao das outras 4 tabelas ob_eng_* (003_hardening).
-- ATENCAO: o grant sozinho e no-op; o ALTER DEFAULT PRIVILEGES do schema public
-- ja deu ALL a anon/authenticated no CREATE TABLE. Quem fecha e o revoke.
-- Conferir SEMPRE com has_table_privilege(), nunca com
-- information_schema.role_table_grants (que so mostra o que o papel atual ve).
-- -----------------------------------------------------------------------------
alter table public.ob_eng_events enable row level security;

drop policy if exists team_read on public.ob_eng_events;
create policy team_read on public.ob_eng_events
  for select to authenticated using ((select public.is_luby_team()));

revoke all on public.ob_eng_events from anon;
revoke insert, update, delete, truncate, references, trigger
  on public.ob_eng_events from authenticated;
grant select on public.ob_eng_events to authenticated;
