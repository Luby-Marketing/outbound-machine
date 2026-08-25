-- ob-ingest-leads — ingestão server-side de listas de leads (CSV/XLSX) para o motor ob_*.
-- OBJETIVO: nunca trafegar os dados em massa pelo contexto do modelo (era a causa do erro
-- "Claude atingiu o tamanho máximo para esta mensagem"). O arquivo vai direto da máquina do
-- usuário -> Storage -> Edge Function (parse/dedup/insert no servidor). O time não instala nada.
--
-- Componentes desta migration:
--   1) bucket privado `lead-imports`  (arquivo cru)
--   2) tabela `ob_import_jobs`        (estado + contadores + auditoria de cada importação)
--   3) tabela `ob_import_staging`     (linhas parseadas, escopo por job -> dedup/enroll SET-BASED)
--   4) RPC `ob_import_dedup_insert`   (insere no ob_leads só o que ainda não existe: por email OU linkedin)
--   5) RPC `ob_import_enroll`         (resolve os ob_leads.id do arquivo — novos + já existentes — e chama ob_load_campaign)
--
-- A Edge Function `ob-ingest-leads` (service_role) orquestra: download -> parse -> valida ->
-- stage (insert em lote) -> dedup_insert -> enroll(dry-run) -> confirm(enroll real).

-- ─────────────────────────────────────────────────────────────────────────────
-- 1) Bucket privado para o arquivo cru
insert into storage.buckets (id, name, public)
values ('lead-imports', 'lead-imports', false)
on conflict (id) do nothing;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2) Jobs de importação
create table if not exists public.ob_import_jobs (
  id uuid primary key default gen_random_uuid(),
  campaign_id uuid,
  channels text not null check (channels in ('email','linkedin','both')),
  batch_label text not null,
  storage_path text,
  filename text,
  status text not null default 'awaiting_upload'
    check (status in ('awaiting_upload','parsing','preview_ready','enrolling','done','error')),
  rows_total int not null default 0,
  rows_valid int not null default 0,
  rows_rejected int not null default 0,
  inserted_new int not null default 0,
  matched_existing int not null default 0,
  enroll_preview_new int,
  enroll_preview_skip int,
  enrolled int,
  rejected_sample jsonb,
  enroll_result jsonb,
  error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists idx_ob_import_jobs_status on public.ob_import_jobs(status, created_at desc);

-- ─────────────────────────────────────────────────────────────────────────────
-- 3) Staging das linhas parseadas (escopo por job)
create table if not exists public.ob_import_staging (
  id bigserial primary key,
  job_id uuid not null references public.ob_import_jobs(id) on delete cascade,
  first_name text, last_name text,
  email text, email_norm text,
  linkedin_url text, li_norm text,
  company text, title text,
  variables jsonb not null default '{}'::jsonb,
  is_valid boolean not null default false,
  reject_reason text
);
create index if not exists idx_ob_import_staging_job on public.ob_import_staging(job_id);
create index if not exists idx_ob_import_staging_job_valid on public.ob_import_staging(job_id) where is_valid;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4) dedup + insert: só as linhas VÁLIDAS do job que ainda NÃO existem no ob_leads
--    (dedup dentro do arquivo já foi feito no parse/TS -> as válidas são únicas entre si).
create or replace function public.ob_import_dedup_insert(p_job_id uuid, p_batch_label text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_valid int; v_inserted int;
begin
  select count(*) into v_valid from ob_import_staging where job_id = p_job_id and is_valid;

  with ins as (
    insert into ob_leads (first_name, last_name, email, linkedin_url, company, title, variables)
    select s.first_name, s.last_name, s.email, s.linkedin_url, s.company, s.title,
           coalesce(s.variables, '{}'::jsonb) || jsonb_build_object('_src', p_batch_label)
    from ob_import_staging s
    where s.job_id = p_job_id and s.is_valid
      and not exists (
        select 1 from ob_leads o
        where (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
           or (s.li_norm    is not null and s.li_norm    <> '' and o.linkedin_url  = s.li_norm)
      )
    returning 1
  )
  select count(*) into v_inserted from ins;

  return jsonb_build_object(
    'valid', v_valid,
    'inserted_new', v_inserted,
    'matched_existing', v_valid - v_inserted
  );
end $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5) enroll: resolve TODOS os ob_leads.id do arquivo (novos + já existentes) e chama ob_load_campaign.
--    ob_load_campaign deduplica quem já está matriculado; dry_run controla simulação x real.
create or replace function public.ob_import_enroll(p_job_id uuid, p_campaign_id uuid, p_dry_run boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_ids uuid[]; v_res jsonb;
begin
  select coalesce(array_agg(distinct o.id), '{}') into v_ids
  from ob_import_staging s
  join ob_leads o on (
       (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
    or (s.li_norm    is not null and s.li_norm    <> '' and o.linkedin_url  = s.li_norm)
  )
  where s.job_id = p_job_id and s.is_valid;

  v_res := ob_load_campaign(p_campaign_id, v_ids, p_dry_run);
  return jsonb_build_object('lead_ids_matched', coalesce(array_length(v_ids, 1), 0), 'load_result', v_res);
end $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 6) Permissões: só service_role (a Edge Function). Revoga o resto.
revoke all on function public.ob_import_dedup_insert(uuid, text)        from public;
revoke all on function public.ob_import_enroll(uuid, uuid, boolean)     from public;
grant execute on function public.ob_import_dedup_insert(uuid, text)     to service_role;
grant execute on function public.ob_import_enroll(uuid, uuid, boolean)  to service_role;

-- RLS (service_role bypassa; políticas mínimas p/ hygiene)
alter table public.ob_import_jobs    enable row level security;
alter table public.ob_import_staging enable row level security;
drop policy if exists ob_import_jobs_read on public.ob_import_jobs;
create policy ob_import_jobs_read on public.ob_import_jobs for select to authenticated using (true);
