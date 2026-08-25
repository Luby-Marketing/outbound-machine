-- ob_ingest_leads_perf  (version 20260811124723, aplicada 11/08/2026)
-- Perf da ingestão em escala: índices funcionais + statement_timeout nas RPCs.
-- Fix do "canceling statement due to statement timeout" no enroll quando a campanha já tem milhares.
--
-- CONTEXTO: no teste real (campanha de 4.805 pessoas), o enroll estourava o statement timeout porque
-- ob_leads não tinha índice em lower(email) → o match lower(o.email)=... fazia SEQ SCAN por linha.
-- Com os índices funcionais + match de linkedin case-insensitive: enroll de 500 leads contra
-- campanha de 4.805 = 0,3s (antes: timeout). Ver [[ob-ingest-leads-endpoint]] na memória.

create index if not exists idx_ob_leads_email_lower
  on public.ob_leads (lower(email)) where email is not null;
create index if not exists idx_ob_leads_linkedin_lower
  on public.ob_leads (lower(linkedin_url)) where linkedin_url is not null;

-- dedup+insert: timeout generoso + match de linkedin case-insensitive (usa o índice novo)
create or replace function public.ob_import_dedup_insert(p_job_id uuid, p_batch_label text)
returns jsonb language plpgsql security definer
set search_path = public set statement_timeout to '120s' as $$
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
           or (s.li_norm    is not null and s.li_norm    <> '' and lower(o.linkedin_url) = s.li_norm)
      )
    returning 1
  )
  select count(*) into v_inserted from ins;

  return jsonb_build_object('valid', v_valid, 'inserted_new', v_inserted, 'matched_existing', v_valid - v_inserted);
end $$;

-- enroll: timeout generoso (o gargalo era aqui) + match de linkedin case-insensitive
create or replace function public.ob_import_enroll(p_job_id uuid, p_campaign_id uuid, p_dry_run boolean)
returns jsonb language plpgsql security definer
set search_path = public set statement_timeout to '300s' as $$
declare v_ids uuid[]; v_res jsonb;
begin
  select coalesce(array_agg(distinct o.id), '{}') into v_ids
  from ob_import_staging s
  join ob_leads o on (
       (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
    or (s.li_norm    is not null and s.li_norm    <> '' and lower(o.linkedin_url) = s.li_norm)
  )
  where s.job_id = p_job_id and s.is_valid;

  v_res := ob_load_campaign(p_campaign_id, v_ids, p_dry_run);
  return jsonb_build_object('lead_ids_matched', coalesce(array_length(v_ids, 1), 0), 'load_result', v_res);
end $$;
