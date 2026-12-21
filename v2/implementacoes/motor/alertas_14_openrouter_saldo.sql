-- alertas_14_openrouter_saldo.sql — tarefa 13.0 de prd-alertas-acionaveis, subtarefa 13.5: a SONDA DE SALDO do OpenRouter.
-- Depende de alertas_14_openrouter_registro.sql (ob_ia_limpar).
--
-- O que entra:
--   * ob_ia_saldo           - uma linha por consulta da edge ob-ia-saldo (fonte credits = GET /api/v1/credits, saldo da
--                             conta; fonte key = GET /api/v1/key, limite e uso da CHAVE) ou por falha antes dela (fonte
--                             kick = o cron nao conseguiu chamar a edge; fonte edge = a edge sem segredo). So numeros e
--                             codigos: a chave nunca, nem o label nem o id da organizacao;
--   * ob_ia_saldo_gravar(p) - a unica porta de escrita (service_role): recusa chave fora da lista e codigo desconhecido;
--   * ob_ia_saldo_kick()    - o que o cron chama: limpa a retencao (ob_ia_limpar), le o LI_PUSH_SECRET do Vault e chama a
--                             edge. Separa secret_lookup_failed (a leitura do Vault falhou: passageiro) de secret_ausente
--                             (o segredo nao esta la: configuracao) e GRAVA a linha em vez de levantar excecao - um raise
--                             desfaria a linha, e o vigia da sonda (13.6) le esta tabela.
-- O cron entra a parte (alertas_14_openrouter_saldo_cron.sql), so depois do ensaio da edge.
-- Rollback: alertas_14_openrouter_rollback.sql.

create table public.ob_ia_saldo (
  id              bigint generated always as identity primary key,
  ts              timestamptz not null default now(),
  fonte           text not null check (fonte in ('credits', 'key', 'kick', 'edge')),
  chave           text check (chave in ('inferencia', 'gestao')),
  http            smallint check (http between 0 and 599),
  codigo          text not null check (codigo in ('ok', 'sem_permissao', 'chave_recusada', 'limite_de_requisicoes',
                                                  'provedor_fora', 'tempo_esgotado', 'falha_de_rede',
                                                  'resposta_inesperada', 'secret_ausente', 'secret_lookup_failed')),
  total_credits   numeric(14, 6),
  total_usage     numeric(14, 6),
  saldo           numeric(14, 6) generated always as (total_credits - total_usage) stored,
  key_limit       numeric(14, 6),
  limit_remaining numeric(14, 6),
  limit_reset     text check (limit_reset ~ '^[a-z_]{1,20}$'),
  usage           numeric(14, 6),
  usage_daily     numeric(14, 6),
  usage_weekly    numeric(14, 6),
  usage_monthly   numeric(14, 6),
  organizacao     boolean,
  chave_de_gestao boolean,
  free_tier       boolean,
  constraint ob_ia_saldo_ok_tem_numero_ck check (
    codigo <> 'ok'
    or (fonte = 'credits' and total_credits is not null and total_usage is not null)
    or (fonte = 'key' and usage is not null)
  )
);

comment on table public.ob_ia_saldo is
  'Tarefa 13.0 (alertas-acionaveis): sonda de saldo do OpenRouter (edge ob-ia-saldo, de hora em hora). Numeros e codigos; '
  'nunca a chave. Escrita so por ob_ia_saldo_gravar / ob_ia_saldo_kick. Retencao 90 dias (ob_ia_limpar).';

create index ob_ia_saldo_ts_idx on public.ob_ia_saldo (ts);
create index ob_ia_saldo_fonte_ts_idx on public.ob_ia_saldo (fonte, ts desc);

alter table public.ob_ia_saldo enable row level security;
revoke all on table public.ob_ia_saldo from public, anon, authenticated, service_role;
grant select, insert on table public.ob_ia_saldo to service_role;

create or replace function public.ob_ia_saldo_gravar(p jsonb)
returns bigint
language plpgsql
security invoker
set search_path = public, pg_temp
as $f$
declare
  c_chaves constant text[] := array['fonte', 'chave', 'http', 'codigo', 'total_credits', 'total_usage', 'key_limit',
                                    'limit_remaining', 'limit_reset', 'usage', 'usage_daily', 'usage_weekly',
                                    'usage_monthly', 'organizacao', 'chave_de_gestao', 'free_tier'];
  v_extra text;
  v_id    bigint;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'ob_ia_saldo_invalido: p tem de ser um objeto json' using errcode = '22023';
  end if;
  select string_agg(k, ',' order by k) into v_extra from jsonb_object_keys(p) k where k <> all (c_chaves);
  if v_extra is not null then
    raise exception 'ob_ia_saldo_invalido: chave nao permitida (%)', v_extra using errcode = '22023';
  end if;
  begin
    insert into public.ob_ia_saldo (fonte, chave, http, codigo, total_credits, total_usage, key_limit, limit_remaining,
                                    limit_reset, usage, usage_daily, usage_weekly, usage_monthly, organizacao,
                                    chave_de_gestao, free_tier)
    values (p->>'fonte', nullif(p->>'chave', ''), (p->>'http')::smallint, p->>'codigo', (p->>'total_credits')::numeric,
            (p->>'total_usage')::numeric, (p->>'key_limit')::numeric, (p->>'limit_remaining')::numeric,
            nullif(p->>'limit_reset', ''), (p->>'usage')::numeric, (p->>'usage_daily')::numeric,
            (p->>'usage_weekly')::numeric, (p->>'usage_monthly')::numeric, (p->>'organizacao')::boolean,
            (p->>'chave_de_gestao')::boolean, (p->>'free_tier')::boolean)
    returning id into v_id;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
    raise exception 'ob_ia_saldo_invalido: % (%)', sqlerrm, sqlstate using errcode = '22023';
  end;
  return v_id;
end
$f$;

create or replace function public.ob_ia_saldo_kick()
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $f$
declare
  v_secret text;
  v_req    bigint;
  v_limpa  jsonb;
begin
  -- a retencao nunca impede a sonda
  begin
    v_limpa := public.ob_ia_limpar();
  exception when others then
    v_limpa := jsonb_build_object('erro', sqlstate);
  end;

  begin
    select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'LI_PUSH_SECRET' limit 1;
  exception when others then
    insert into public.ob_ia_saldo (fonte, codigo) values ('kick', 'secret_lookup_failed');
    return jsonb_build_object('chamado', false, 'codigo', 'secret_lookup_failed', 'sqlstate', sqlstate,
                              'limpeza', v_limpa);
  end;
  if coalesce(v_secret, '') = '' then
    insert into public.ob_ia_saldo (fonte, codigo) values ('kick', 'secret_ausente');
    return jsonb_build_object('chamado', false, 'codigo', 'secret_ausente', 'limpeza', v_limpa);
  end if;

  select net.http_post(
           url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-ia-saldo',
           headers := jsonb_build_object('Content-Type', 'application/json', 'x-li-secret', v_secret),
           body := '{}'::jsonb,
           timeout_milliseconds := 30000)
    into v_req;
  return jsonb_build_object('chamado', true, 'request_id', v_req, 'limpeza', v_limpa);
end
$f$;

revoke all on function public.ob_ia_saldo_gravar(jsonb) from public, anon, authenticated;
revoke all on function public.ob_ia_saldo_kick() from public, anon, authenticated, service_role;
grant execute on function public.ob_ia_saldo_gravar(jsonb) to service_role;
