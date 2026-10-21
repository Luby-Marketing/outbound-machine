-- 023 parte d: a purga (orfaos, todas as rodadas, o cron) e os privilegios

-- O que apagar do Storage de UMA rodada: (a) depois de um import real da fase, o upload importado e as exportacoes
-- daquela fase; (b) sempre, todo arquivo registrado com mais de 24 h; (c) objeto ORFAO na pasta da rodada - sem registro,
-- ou com o registro ja purgado (ex.: um 2o PUT na URL de upload depois do import - review m1).
create or replace function public.ob_cx_sheet_files_to_purge(p_round_id uuid, p_fase text, p_apos_import boolean)
returns text[]
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(distinct x.path), '{}'::text[])
    from (select f.storage_path as path
            from public.ob_cx_sheet_files f
           where f.round_id = p_round_id and f.purged_at is null
             and (f.created_at < now() - interval '24 hours'
                  or (p_apos_import and f.fase = p_fase and (f.kind = 'export' or f.imported_at is not null)))
          union
          select o.name
            from storage.objects o
           where o.bucket_id = 'lead-imports' and o.name like 'conexoes/' || p_round_id::text || '/%'
             and not exists (select 1 from public.ob_cx_sheet_files f where f.storage_path = o.name and f.purged_at is null)) x;
$$;

-- O mesmo, para TODAS as rodadas (o cron diario): registrado com mais de 24 h, e orfao com mais de 1 h (um upload em
-- voo tem registro aberto; um orfao novo pode ser o PUT de agora).
create or replace function public.ob_cx_sheet_files_to_purge_all()
returns text[]
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(array_agg(distinct x.path), '{}'::text[])
    from (select f.storage_path as path
            from public.ob_cx_sheet_files f
           where f.purged_at is null and f.created_at < now() - interval '24 hours'
          union
          select o.name
            from storage.objects o
           where o.bucket_id = 'lead-imports' and o.name like 'conexoes/%' and o.created_at < now() - interval '1 hour'
             and not exists (select 1 from public.ob_cx_sheet_files f where f.storage_path = o.name and f.purged_at is null)) x;
$$;

-- O cron da purga: so chama a edge (ob-cx-sheet {action:"purge"}) quando ha o que apagar. Mesmo padrao do 010 -
-- LI_PUSH_SECRET lido do Vault aqui, secret_lookup_failed (transitorio) x secret_ausente (configuracao).
create or replace function public.ob_cx_sheet_purge_kick(p_secret_name text default 'LI_PUSH_SECRET')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_secret text;
  v_req    bigint;
  v_n      int;
begin
  if p_secret_name is distinct from 'LI_PUSH_SECRET' and coalesce(p_secret_name, '') !~ '^t023-ausente-' then
    raise exception 'segredo_invalido: a purga so usa o LI_PUSH_SECRET' using errcode = '22023';
  end if;
  v_n := cardinality(public.ob_cx_sheet_files_to_purge_all());
  if v_n = 0 then
    return jsonb_build_object('chamado', false, 'motivo', 'nada_a_apagar');
  end if;
  begin
    select decrypted_secret into v_secret from vault.decrypted_secrets where name = p_secret_name limit 1;
  exception when others then
    raise exception 'secret_lookup_failed: a leitura do Vault falhou (%) - transitorio, o proximo dia tenta de novo', sqlstate
      using errcode = '22023';
  end;
  if coalesce(v_secret, '') = '' then
    raise exception 'secret_ausente: % nao esta no Vault - cadastrar (configuracao)', p_secret_name using errcode = '22023';
  end if;
  select net.http_post(
           url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-sheet',
           headers := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
           body := '{"action": "purge"}'::jsonb,
           timeout_milliseconds := 60000)
    into v_req;
  return jsonb_build_object('chamado', true, 'arquivos', v_n, 'request_id', v_req);
end;
$$;

comment on function public.ob_cx_sheet_purge_kick(text) is
  'O que o cron ob_cx_sheet_purge chama (diario): so faz net.http_post -> ob-cx-sheet {action:"purge"} quando ha '
  'planilha a apagar (ob_cx_sheet_files_to_purge_all). LGPD: a planilha nominal nao fica no Storage de rodada abandonada.';

revoke all on function public.ob_cx_score_recut(uuid, integer, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_cp1252_lossy(text) from public, anon, authenticated;
revoke all on function public.ob_cx_apply_review(uuid, text, jsonb, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_files_to_purge_all() from public, anon, authenticated;
revoke all on function public.ob_cx_sheet_purge_kick(text) from public, anon, authenticated;
grant execute on function public.ob_cx_score_recut(uuid, integer, text, boolean) to service_role;
grant execute on function public.ob_cx_apply_review(uuid, text, jsonb, jsonb, text, boolean) to service_role;
grant execute on function public.ob_cx_sheet_files_to_purge_all() to service_role;
grant execute on function public.ob_cx_sheet_purge_kick(text) to service_role;

-- O cron da purga (review m1): diario, 07:45 UTC (04:45 em Brasilia) - minuto impar, fora de ...9/...3/37 e dos
-- 17/27/47/57 do poll (CX-12); o warmup_tick usa 41 so das 11h as 23h. So chama a edge quando ha o que apagar.
select cron.schedule('ob_cx_sheet_purge', '45 7 * * *', 'select public.ob_cx_sheet_purge_kick()');
