-- =============================================================================
-- 056d_ob_cx_site_local_estado.sql  -  migration ob_cx_site_v9d_estado_do_leitor
-- Tarefa 9.0 de prd-site-empresa-e-ofertas - o que o LACO do leitor local pergunta quando uma volta nao pegou nada (o
-- kick da nuvem virou o proprio laco): ha trabalho agora, trabalho mais tarde (recuo, a mesma empresa com outro leitor)
-- ou nada? ob_cx_site_pendencia e um ajudante FECHADO (sem EXECUTE para o service_role, como os outros ajudantes): em vez
-- de abrir o ajudante, uma RPC nova so de leitura, no molde do ob_cx_site_plan (SECURITY DEFINER, so o service_role):
--   ob_cx_site_leitor_estado(p_round_id) -> a pendencia da rodada (a MESMA regra da triagem) + has_work so desta rodada
--   + se ha leitor com o lease valido nela (leitor_ativo, lease_ate) - nunca o worker_id.
-- Nada vivo muda (funcao nova). So leitura: sem dry_run (como o ob_cx_site_plan). Nenhum objeto removido.
-- =============================================================================

do $guarda$
begin
  if to_regprocedure('public.ob_cx_site_leitor_estado(uuid)') is not null then
    raise exception 'guarda_056d: ob_cx_site_leitor_estado ja existe';
  end if;
  if to_regclass('public.ob_cx_site_worker') is null
     or not exists (select 1 from information_schema.columns
                     where table_schema = 'public' and table_name = 'ob_cx_site_worker' and column_name = 'round_id') then
    raise exception 'guarda_056d: aplicar a 056b antes (o lease por rodada)';
  end if;
end $guarda$;

create function public.ob_cx_site_leitor_estado(p_round_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(public.ob_cx_site_pendencia(p_round_id), '{}'::jsonb)
         || jsonb_build_object(
              'has_work', public.ob_cx_site_has_work(array[p_round_id]),
              'leitor_ativo', exists (select 1 from public.ob_cx_site_worker w
                                       where w.round_id = p_round_id and w.lease_ate > now()),
              'lease_ate', (select w.lease_ate from public.ob_cx_site_worker w
                             where w.round_id = p_round_id and w.lease_ate > now()))
$$;

comment on function public.ob_cx_site_leitor_estado(uuid) is
  'O estado da leitura do site de UMA rodada para o laco do leitor local (9.0): a pendencia (a regra da triagem), o '
  'has_work so desta rodada e se ha leitor com lease valido nela. So leitura; so o service_role (pela edge fina).';

revoke all on function public.ob_cx_site_leitor_estado(uuid) from public, anon, authenticated;
grant execute on function public.ob_cx_site_leitor_estado(uuid) to service_role;
