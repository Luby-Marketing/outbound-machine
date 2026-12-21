-- alertas_14_openrouter_registro.sql — tarefa 13.0 de prd-alertas-acionaveis (aviso de falha do OpenRouter),
-- subtarefa 13.2: o REGISTRO DE CHAMADAS ao OpenRouter das edges do motor.
-- (O prefixo alertas_13_ ja e do PR #24 - alertas_13_ramo8_pendente_desde.sql -, por isso esta tarefa usa alertas_14_.)
--
-- O que entra:
--   * ob_ia_natureza(codigo)        - a natureza de cada codigo (ok | configuracao | transitorio), fonte unica da regra;
--   * ob_ia_codigo_conta(codigo)    - true para as falhas que sao da CONTA/CHAVE/MODELO e nao da pessoa (K13.2: nao
--                                     somam tentativa e acionam o freio); pedido_recusado e configuracao mas fica fora
--                                     (um 400/403 de moderacao pode ser do texto de uma pessoa so);
--   * ob_ia_chamadas                - uma linha por chamada: so contadores e codigos. NENHUM texto de lead, de prompt
--                                     ou de resposta (LGPD); ref_id e o id do outbox (li_outbox / email_outbox), nao dado;
--   * ob_ia_chamada_registrar(p)    - a unica porta de escrita: recusa chave fora da lista (ninguem acrescenta "texto"),
--                                     codigo desconhecido e natureza que nao bate com o codigo;
--   * ob_ia_freio(edge, modelo)     - "falha de configuracao da conta ha menos de 15 min, sem sucesso depois?" -> a edge
--                                     nao chama o OpenRouter (adia); expira sozinho e a 1a chamada depois disso prova;
--   * ob_ia_limpar()                - retencao: 30 dias em ob_ia_chamadas e 90 dias em ob_ia_saldo (chamada pela sonda
--                                     de hora em hora, alertas_14_openrouter_saldo.sql).
-- Permissoes: o pg_default_acl de public concede EXECUTE (funcoes) e tudo (tabelas) a anon/authenticated em todo objeto
-- novo (e o de service_role, tudo) - revogado explicitamente aqui, inclusive de service_role, que recebe de volta so o
-- que as edges usam; postgres (dono, cron) faz o resto.
-- Rollback: alertas_14_openrouter_rollback.sql.

create or replace function public.ob_ia_natureza(p_codigo text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $f$
  select case
    when p_codigo = 'ok' then 'ok'
    when p_codigo in ('sem_credito', 'limite_da_chave', 'orcamento', 'chave_recusada', 'modelo_indisponivel',
                      'pedido_recusado', 'secret_ausente') then 'configuracao'
    when p_codigo in ('orcamento_em_voo', 'limite_de_requisicoes', 'provedor_fora', 'tempo_esgotado', 'falha_de_rede',
                      'resposta_sem_campo') then 'transitorio'
    else null
  end
$f$;

create or replace function public.ob_ia_codigo_conta(p_codigo text)
returns boolean
language sql
immutable
set search_path = public, pg_temp
as $f$
  select coalesce(p_codigo in ('sem_credito', 'limite_da_chave', 'orcamento', 'chave_recusada', 'modelo_indisponivel',
                               'secret_ausente'), false)
$f$;

create table public.ob_ia_chamadas (
  id            bigint generated always as identity primary key,
  ts            timestamptz not null default now(),
  edge          text not null check (edge ~ '^[a-z0-9][a-z0-9-]{0,59}$'),
  acao          text check (acao ~ '^[A-Za-z0-9][A-Za-z0-9._:-]{0,119}$'),
  modelo        text check (modelo ~ '^[A-Za-z0-9][A-Za-z0-9._:/@~+-]{0,119}$'),
  http          smallint check (http between 0 and 599),
  codigo        text not null,
  natureza      text not null,
  limit_source  text check (limit_source ~ '^[a-z][a-z0-9_]{0,59}$'),
  retry_after_s integer check (retry_after_s >= 0),
  tokens_in     integer check (tokens_in >= 0),
  tokens_out    integer check (tokens_out >= 0),
  max_tokens    integer check (max_tokens > 0),
  custo         numeric(14, 8) check (custo >= 0),
  ref_id        uuid,
  constraint ob_ia_chamadas_codigo_ck check (public.ob_ia_natureza(codigo) is not null),
  constraint ob_ia_chamadas_natureza_ck check (natureza = public.ob_ia_natureza(codigo))
);

comment on table public.ob_ia_chamadas is
  'Tarefa 13.0 (alertas-acionaveis): uma linha por chamada das edges do motor ao OpenRouter. So contadores e codigos - '
  'nenhum texto de lead, prompt ou resposta. Escrita so por ob_ia_chamada_registrar. Retencao 30 dias (ob_ia_limpar).';

create index ob_ia_chamadas_ts_idx on public.ob_ia_chamadas (ts);
create index ob_ia_chamadas_natureza_ts_idx on public.ob_ia_chamadas (natureza, ts);
create index ob_ia_chamadas_edge_modelo_ts_idx on public.ob_ia_chamadas (edge, modelo, ts desc);

alter table public.ob_ia_chamadas enable row level security;
revoke all on table public.ob_ia_chamadas from public, anon, authenticated, service_role;
grant select, insert on table public.ob_ia_chamadas to service_role;

create or replace function public.ob_ia_chamada_registrar(p jsonb)
returns bigint
language plpgsql
security invoker
set search_path = public, pg_temp
as $f$
declare
  c_chaves constant text[] := array['edge', 'acao', 'modelo', 'http', 'codigo', 'natureza', 'limit_source',
                                    'retry_after_s', 'tokens_in', 'tokens_out', 'max_tokens', 'custo', 'ref_id'];
  v_extra  text;
  v_nat    text;
  v_id     bigint;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'ob_ia_chamada_invalida: p tem de ser um objeto json' using errcode = '22023';
  end if;
  select string_agg(k, ',' order by k) into v_extra from jsonb_object_keys(p) k where k <> all (c_chaves);
  if v_extra is not null then
    raise exception 'ob_ia_chamada_invalida: chave nao permitida (%)', v_extra using errcode = '22023';
  end if;
  v_nat := public.ob_ia_natureza(p->>'codigo');
  if v_nat is null then
    raise exception 'ob_ia_chamada_invalida: codigo desconhecido (%)', left(coalesce(p->>'codigo', '<nulo>'), 40)
      using errcode = '22023';
  end if;
  if p ? 'natureza' and (p->>'natureza') is distinct from v_nat then
    raise exception 'ob_ia_chamada_invalida: natureza % nao e a do codigo % (%)',
      left(coalesce(p->>'natureza', '<nulo>'), 20), p->>'codigo', v_nat using errcode = '22023';
  end if;
  begin
    insert into public.ob_ia_chamadas (edge, acao, modelo, http, codigo, natureza, limit_source, retry_after_s,
                                       tokens_in, tokens_out, max_tokens, custo, ref_id)
    values (p->>'edge', nullif(p->>'acao', ''), nullif(p->>'modelo', ''), (p->>'http')::smallint, p->>'codigo', v_nat,
            nullif(p->>'limit_source', ''), (p->>'retry_after_s')::integer, (p->>'tokens_in')::integer,
            (p->>'tokens_out')::integer, (p->>'max_tokens')::integer, (p->>'custo')::numeric, (p->>'ref_id')::uuid)
    returning id into v_id;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range
                 or datetime_field_overflow then
    raise exception 'ob_ia_chamada_invalida: % (%)', sqlerrm, sqlstate using errcode = '22023';
  end;
  return v_id;
end
$f$;

create or replace function public.ob_ia_freio(p_edge text, p_modelo text, p_janela interval default interval '15 minutes')
returns jsonb
language sql
stable
security invoker
set search_path = public, pg_temp
as $f$
  with ult as (
    select c.ts, c.codigo
      from public.ob_ia_chamadas c
     where c.edge = p_edge
       and c.modelo is not distinct from p_modelo
       and c.ts > now() - p_janela
       and public.ob_ia_codigo_conta(c.codigo)
     order by c.ts desc
     limit 1
  )
  select coalesce((
    select case
             when exists (select 1 from public.ob_ia_chamadas o
                           where o.edge = p_edge and o.modelo is not distinct from p_modelo
                             and o.codigo = 'ok' and o.ts > u.ts)
               then jsonb_build_object('frear', false)
             else jsonb_build_object('frear', true, 'codigo', u.codigo, 'desde', u.ts, 'ate', u.ts + p_janela)
           end
      from ult u), jsonb_build_object('frear', false))
$f$;

-- ob_ia_saldo nasce em alertas_14_openrouter_saldo.sql; to_regclass evita depender da ordem das migracoes.
create or replace function public.ob_ia_limpar()
returns jsonb
language plpgsql
security invoker
set search_path = public, pg_temp
as $f$
declare
  v_chamadas bigint := 0;
  v_saldo    bigint := 0;
begin
  delete from public.ob_ia_chamadas where ts < now() - interval '30 days';
  get diagnostics v_chamadas = row_count;
  if to_regclass('public.ob_ia_saldo') is not null then
    execute 'delete from public.ob_ia_saldo where ts < now() - interval ''90 days''';
    get diagnostics v_saldo = row_count;
  end if;
  return jsonb_build_object('chamadas_apagadas', v_chamadas, 'saldo_apagadas', v_saldo);
end
$f$;

revoke all on function public.ob_ia_natureza(text) from public, anon, authenticated;
revoke all on function public.ob_ia_codigo_conta(text) from public, anon, authenticated;
revoke all on function public.ob_ia_chamada_registrar(jsonb) from public, anon, authenticated;
revoke all on function public.ob_ia_freio(text, text, interval) from public, anon, authenticated;
revoke all on function public.ob_ia_limpar() from public, anon, authenticated, service_role;
grant execute on function public.ob_ia_natureza(text) to service_role;
grant execute on function public.ob_ia_codigo_conta(text) to service_role;
grant execute on function public.ob_ia_chamada_registrar(jsonb) to service_role;
grant execute on function public.ob_ia_freio(text, text, interval) to service_role;
-- ob_ia_limpar: so postgres (a sonda chama por ob_ia_saldo_kick, security definer); service_role nao apaga.
