-- Cold call (tarefa 1.0, subtarefa 1.1): tabelas de apoio da fila ob_cold_call_queue.
-- Rollback: drop table public.ob_cold_call_deliveries; drop table public.ob_cold_call_phone_enrich;

-- Controle e cache do enriquecimento de telefone: uma linha por pessoa.
-- Nasce vazia: quem preenche e' a tarefa 4.0. A view ja a le.
create table public.ob_cold_call_phone_enrich (
  pk               text primary key,
  lead_id          uuid,
  people_id        uuid,
  apollo_person_id text,
  status           text not null default 'pending',
  attempted_at     timestamptz not null default now(),
  resolved_at      timestamptz,
  attempts         integer not null default 1,
  credits_est      integer not null default 0,
  error_reason     text,
  phone            text,
  constraint ob_cold_call_phone_enrich_status_check
    check (status in ('pending','found','not_found','no_match','error')),
  constraint ob_cold_call_phone_enrich_attempts_check check (attempts >= 0),
  constraint ob_cold_call_phone_enrich_credits_check check (credits_est >= 0)
);

comment on table public.ob_cold_call_phone_enrich is
  'Cold call: controle e cache do enriquecimento de telefone (Apollo). Uma linha por pessoa da fila, com o estado da tentativa. A coluna phone e'' reserva: so e'' usada quando nao foi possivel criar people. Sem FK para ob_leads/people de proposito (a feature nao toca nas tabelas do motor).';

-- o pk da fila muda de ob_leads.id para people_id quando o enriquecimento cria a pessoa:
-- a view casa tambem por lead_id e people_id.
create index ob_cold_call_phone_enrich_lead_idx
  on public.ob_cold_call_phone_enrich (lead_id) where lead_id is not null;
create index ob_cold_call_phone_enrich_people_idx
  on public.ob_cold_call_phone_enrich (people_id) where people_id is not null;
create index ob_cold_call_phone_enrich_apollo_idx
  on public.ob_cold_call_phone_enrich (apollo_person_id) where apollo_person_id is not null;

alter table public.ob_cold_call_phone_enrich enable row level security;

-- Registro das listas entregues: base da marca novo/antigo. So insercao.
create table public.ob_cold_call_deliveries (
  id           uuid primary key default gen_random_uuid(),
  pk           text not null,
  lead_id      uuid not null,
  batch        text not null,
  delivered_at timestamptz not null default now(),
  market       text not null,
  formato      text not null,
  faixa        text not null,
  pts_30d      integer not null,
  had_phone    boolean not null,
  delivered_by text not null,
  constraint ob_cold_call_deliveries_pk_batch_key unique (pk, batch),
  constraint ob_cold_call_deliveries_batch_check check (btrim(batch) <> ''),
  constraint ob_cold_call_deliveries_by_check check (btrim(delivered_by) <> ''),
  constraint ob_cold_call_deliveries_market_check check (market in ('br','us')),
  constraint ob_cold_call_deliveries_formato_check check (formato in ('csv','painel')),
  constraint ob_cold_call_deliveries_faixa_check
    check (faixa in ('ligar_urgente','ligar','aquecer','cadencia'))
);

comment on table public.ob_cold_call_deliveries is
  'Cold call: registro de cada lista entregue (quem saiu, quando, em qual lote, com qual faixa). Base da marca novo/antigo e do destaque de quem subiu de faixa. Escrita so pela RPC ob_cold_call_register_delivery, depois do sim do operador. So insercao; desfazer um lote indevido e'' operacao manual pelo rotulo (batch).';

create index ob_cold_call_deliveries_lead_idx on public.ob_cold_call_deliveries (lead_id);

alter table public.ob_cold_call_deliveries enable row level security;

-- O default do schema public da tudo a anon/authenticated. Estas tabelas carregam telefone
-- e a trilha de entrega: sem acesso anonimo nem autenticado; RLS ligada e sem policies.
revoke all on table public.ob_cold_call_phone_enrich from public, anon, authenticated;
revoke all on table public.ob_cold_call_deliveries   from public, anon, authenticated;

-- service_role: a edge de enriquecimento (4.0) escreve no controle; o registro de entrega e' so insercao.
revoke all on table public.ob_cold_call_deliveries from service_role;
grant select, insert on table public.ob_cold_call_deliveries to service_role;
