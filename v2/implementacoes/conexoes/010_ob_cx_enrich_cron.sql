-- =============================================================================
-- 010_ob_cx_enrich_cron.sql
-- Campanha a partir das conexoes de 1o grau  |  Tarefa 3.0 (prd-campanha-conexoes)
--
-- O cron de espera do enriquecimento (RF-03): colhe os runs da Apify enquanto o usuario
-- faz outra coisa, e encadeia as empresas depois dos perfis.
--
--   ob_cx_enrich_poll_kick()  - o que o cron chama. So faz o net.http_post se houver o que
--                               fazer (ob_cx_enrich_has_work): sem rodada enriquecendo, o
--                               cron roda e nao chama ninguem.
--   cron ob_cx_enrich_poll    - '17,27,47,57 * * * *' (CX-12)
--
-- MINUTOS (CX-12): impares, fora de ...9 (ob_eng_tick), ...3 (ob_drain_email) e 37
-- (ob_li_comment_watch); par colidiria com ob_tick_* (*/2) em 100% das execucoes. Conferido
-- em 14/10: o 17 coincide com ob_cold_call_enrich_daily ('17 13 * * 1-5') UMA vez por dia, as
-- 13:17 de dia util. Aceito: aquele job fala com o Apollo, este com a Apify (limites por
-- segundo de provedores diferentes), e este so chama a edge quando ha run aberto. E o que
-- importa e quando o pg_net DRENA (rajada ~2 min depois do enfileiramento), nao o minuto.
--
-- SEGREDO lido do Vault DENTRO do SQL (padrao do motor), com os dois erros separados -
-- a licao do poller IMAP: falha de leitura do Vault (transitoria) nunca vira "segredo
-- ausente" (configuracao):
--   secret_lookup_failed - a leitura do Vault deu erro (transitorio: o proximo minuto tenta)
--   secret_ausente       - o Vault respondeu e o segredo nao existe (configuracao)
-- O erro aparece em cron.job_run_details.return_message com o codigo no inicio.
--
-- APLICADO em 2026-10-14 como ob_cx_enrich_cron_v1.
-- =============================================================================

create or replace function public.ob_cx_enrich_poll_kick(p_secret_name text default 'LI_PUSH_SECRET')
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_secret text;
  v_req    bigint;
begin
  -- So o segredo da propria edge (ou um nome de teste que NAO existe): este parametro nao
  -- pode virar um jeito de mandar outro segredo do Vault num header.
  if p_secret_name is distinct from 'LI_PUSH_SECRET' and coalesce(p_secret_name, '') !~ '^t010-ausente-' then
    raise exception 'segredo_invalido: o poll so usa o LI_PUSH_SECRET' using errcode = '22023';
  end if;

  if not public.ob_cx_enrich_has_work() then
    return jsonb_build_object('chamado', false, 'motivo', 'sem_trabalho');
  end if;

  begin
    select decrypted_secret into v_secret from vault.decrypted_secrets where name = p_secret_name limit 1;
  exception when others then
    raise exception 'secret_lookup_failed: a leitura do Vault falhou (%) - transitorio, o proximo ciclo tenta de novo', sqlstate
      using errcode = '22023';
  end;
  if coalesce(v_secret, '') = '' then
    raise exception 'secret_ausente: % nao esta no Vault - cadastrar (configuracao)', p_secret_name using errcode = '22023';
  end if;

  select net.http_post(
           url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-cx-enrich',
           headers := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
           body := '{"action": "poll"}'::jsonb,
           timeout_milliseconds := 150000)
    into v_req;
  return jsonb_build_object('chamado', true, 'request_id', v_req);
end;
$$;

comment on function public.ob_cx_enrich_poll_kick(text) is
  'O que o cron ob_cx_enrich_poll chama: so faz net.http_post -> ob-cx-enrich {action:"poll"} quando '
  'ob_cx_enrich_has_work(). LI_PUSH_SECRET lido do Vault aqui; secret_lookup_failed (transitorio) x '
  'secret_ausente (configuracao).';

revoke all on function public.ob_cx_enrich_poll_kick(text) from public, anon, authenticated;
grant execute on function public.ob_cx_enrich_poll_kick(text) to service_role;

select cron.schedule('ob_cx_enrich_poll', '17,27,47,57 * * * *', 'select public.ob_cx_enrich_poll_kick()');
