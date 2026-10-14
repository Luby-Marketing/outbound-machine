-- Cold call (tarefa 4.0, subtarefa 4.10): registro de execucoes do enriquecimento e alerta no canal
-- do motor (ob-engine-alert), pedido pelo dono em 14/10/2026.
--
-- * ob_cold_call_enrich_runs: uma linha por execucao da edge ob-cold-call-enrich (simulacao ou real),
--   so contagens e o motivo da parada. Sem dado pessoal. Escrita so por ob_cold_call_enrich_log_run.
-- * ob_cold_call_enrich_alerts(): tres condicoes, no formato de ob_engine_alerts() (alert_key,
--   severity, title, detail, notify). Nunca lanca: se a propria checagem falhar, devolve uma linha
--   dizendo isso, para nao derrubar o alerta do motor inteiro.
--     1. telefone pendente ha mais de 48 h (o webhook do Apollo nao chegou);
--     2. as duas ultimas execucoes reais terminaram em erro;
--     3. o cron rodou 2 vezes ou mais sem nenhuma execucao registrada depois (a edge nem chegou a
--        registrar: chave, token, rede).
-- * ob_engine_alerts(): ganha um ramo no fim, "union all" com a funcao acima. O corpo vivo so e'
--   emendado se o md5 for o esperado (o da 033 do engajamento); o resto fica byte a byte igual.
--   ob_alert_reconcile e a edge ob-engine-alert nao mudam: abrir e fechar no Discord ja e' delas.
--
-- Rollback:
--   reaplicar ob_engine_alerts() com o corpo de md5 684c0890f6a635647255adead89ef2ef
--   (engajamento/033); drop function public.ob_cold_call_enrich_alerts();
--   drop function public.ob_cold_call_enrich_log_run(jsonb); drop table public.ob_cold_call_enrich_runs;

create table public.ob_cold_call_enrich_runs (
  id           bigint generated always as identity primary key,
  at           timestamptz not null default now(),
  dry_run      boolean not null,
  http_status  integer not null,
  parou_por    text,
  candidatos   integer not null default 0,
  religados    integer not null default 0,
  enviados     integer not null default 0,
  casados      integer not null default 0,
  sem_match    integer not null default 0,
  pendentes    integer not null default 0,
  creditos_max integer not null default 0,
  erros        integer not null default 0,
  motivo       text
);

comment on table public.ob_cold_call_enrich_runs is
  'Cold call: uma linha por execucao da edge ob-cold-call-enrich (simulacao ou real). So contagens e motivo; sem dado pessoal. Base do alerta "duas execucoes seguidas com erro".';

create index ob_cold_call_enrich_runs_at_idx on public.ob_cold_call_enrich_runs (at desc) where not dry_run;

alter table public.ob_cold_call_enrich_runs enable row level security;
revoke all on table public.ob_cold_call_enrich_runs from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------
create or replace function public.ob_cold_call_enrich_log_run(p jsonb)
returns bigint
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_id bigint;
begin
  if p is null or jsonb_typeof(p) <> 'object' then
    raise exception 'ob_cold_call_enrich_log_run: p deve ser um objeto jsonb';
  end if;
  insert into ob_cold_call_enrich_runs
         (dry_run, http_status, parou_por, candidatos, religados, enviados, casados, sem_match,
          pendentes, creditos_max, erros, motivo)
  values (coalesce((p->>'dry_run')::boolean, true),
          coalesce((p->>'http_status')::int, 0),
          left(nullif(btrim(p->>'parou_por'), ''), 40),
          greatest(coalesce((p->>'candidatos')::int, 0), 0),
          greatest(coalesce((p->>'religados')::int, 0), 0),
          greatest(coalesce((p->>'enviados')::int, 0), 0),
          greatest(coalesce((p->>'casados')::int, 0), 0),
          greatest(coalesce((p->>'sem_match')::int, 0), 0),
          greatest(coalesce((p->>'pendentes')::int, 0), 0),
          greatest(coalesce((p->>'creditos_max')::int, 0), 0),
          greatest(coalesce((p->>'erros')::int, 0), 0),
          left(nullif(btrim(p->>'motivo'), ''), 200))
  returning id into v_id;
  return v_id;
end
$function$;

comment on function public.ob_cold_call_enrich_log_run(jsonb) is
  'Cold call: registra uma execucao da edge ob-cold-call-enrich em ob_cold_call_enrich_runs. So contagens e motivo (codigo), nunca dado pessoal. So service_role.';

-- ---------------------------------------------------------------------------------------------
create or replace function public.ob_cold_call_enrich_alerts()
returns table(alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_n     integer;
  v_ult   timestamptz;
begin
  -- 1) telefone pedido ao Apollo ha mais de 48 h e o webhook nao chegou
  select count(*)::int into v_n
    from ob_cold_call_phone_enrich c
   where c.status = 'pending' and c.attempted_at < now() - interval '48 hours';
  if v_n > 0 then
    alert_key := 'cold_call_enrich:pendente_48h'; severity := 'warn';
    title := 'Cold call - telefone do Apollo nao chegou';
    detail := v_n || ' pessoa(s) aguardam o telefone ha mais de 48 h. O webhook ob-cold-call-phone-webhook'
              || ' nao recebeu o retorno delas (ver logs da edge e a consulta de acompanhamento 011).';
    notify := true;
    return next;
  end if;

  -- 2) as duas ultimas execucoes reais terminaram em erro
  select count(*)::int into v_n
    from (select r.http_status, r.parou_por
            from ob_cold_call_enrich_runs r
           where not r.dry_run
           order by r.at desc
           limit 2) u
   where u.http_status >= 500 or u.parou_por like 'erro%';
  if v_n = 2 then
    alert_key := 'cold_call_enrich:erro_2_execucoes'; severity := 'error';
    title := 'Cold call - busca de telefone com erro duas vezes seguidas';
    detail := 'As duas ultimas execucoes de ob-cold-call-enrich terminaram em erro (ultimo motivo: '
              || coalesce((select coalesce(r.motivo, r.parou_por, 'http ' || r.http_status)
                             from ob_cold_call_enrich_runs r where not r.dry_run order by r.at desc limit 1), '?')
              || '). Ver ob_cold_call_enrich_runs e os logs da edge.';
    notify := true;
    return next;
  end if;

  -- 3) o cron rodou 2+ vezes e nenhuma execucao foi registrada depois (a edge nem registrou)
  select max(r.at) into v_ult from ob_cold_call_enrich_runs r where not r.dry_run;
  select count(*)::int into v_n
    from cron.job_run_details d
    join cron.job j on j.jobid = d.jobid
   where j.jobname = 'ob_cold_call_enrich_daily'
     and j.active
     and d.start_time > coalesce(v_ult, '-infinity'::timestamptz)
     and d.start_time < now() - interval '30 minutes';
  if v_n >= 2 then
    alert_key := 'cold_call_enrich:sem_execucao'; severity := 'error';
    title := 'Cold call - busca de telefone nao esta rodando';
    detail := 'O agendamento ob_cold_call_enrich_daily rodou ' || v_n || ' vez(es) desde a ultima execucao'
              || ' registrada da edge ob-cold-call-enrich. Conferir net._http_response, a chave'
              || ' OB_PUSH_SECRET e os logs da edge.';
    notify := true;
    return next;
  end if;
  return;
exception when others then
  -- a checagem nao pode derrubar o alerta do motor inteiro
  alert_key := 'cold_call_enrich:checagem_falhou'; severity := 'warn';
  title := 'Cold call - a checagem do enriquecimento falhou';
  detail := 'ob_cold_call_enrich_alerts: ' || sqlstate || ' ' || left(sqlerrm, 200);
  notify := true;
  return next;
end
$function$;

comment on function public.ob_cold_call_enrich_alerts() is
  'Cold call: condicoes de alerta do enriquecimento de telefone, no formato de ob_engine_alerts(). Entra no canal do motor por um ramo union all de ob_engine_alerts(). Nunca lanca.';

revoke all on function public.ob_cold_call_enrich_log_run(jsonb) from public, anon, authenticated;
revoke all on function public.ob_cold_call_enrich_alerts()       from public, anon, authenticated;
grant execute on function public.ob_cold_call_enrich_log_run(jsonb) to service_role;
grant execute on function public.ob_cold_call_enrich_alerts()       to service_role;

-- ---------------------------------------------------------------------------------------------
-- emenda o ramo no fim de ob_engine_alerts(), com trava de md5 no corpo vivo
do $patch$
declare
  c_md5_antes constant text := '684c0890f6a635647255adead89ef2ef';
  c_ramo constant text := chr(10)
    || '  union all' || chr(10)
    || '  -- =========================================================================' || chr(10)
    || '  -- 19) COLD CALL - enriquecimento de telefone (pendente 48h, erro 2x, sem execucao) - NOTIFICA' || chr(10)
    || '  --     condicoes em ob_cold_call_enrich_alerts(), que nunca lanca (feature /cold-call, tarefa 4.0)' || chr(10)
    || '  select a.alert_key, a.severity, a.title, a.detail, a.notify from public.ob_cold_call_enrich_alerts() a;' || chr(10);
  v_src  text;
  v_novo text;
  v_pos  int;
begin
  select p.prosrc into v_src from pg_proc p where p.oid = 'public.ob_engine_alerts()'::regprocedure;
  if v_src is null then
    raise exception 'ABORTA: public.ob_engine_alerts() nao existe.';
  end if;
  if md5(v_src) <> c_md5_antes then
    raise exception 'ABORTA: o corpo vivo de ob_engine_alerts() mudou (md5 % <> %). Refazer a emenda.',
      md5(v_src), c_md5_antes;
  end if;
  -- o corpo termina em ") p;" + quebra de linha: o ramo entra no lugar do ultimo ";"
  v_novo := rtrim(v_src, E' \n');
  if right(v_novo, 1) <> ';' then
    raise exception 'ABORTA: o corpo de ob_engine_alerts() nao termina em ";".';
  end if;
  v_novo := left(v_novo, length(v_novo) - 1) || c_ramo;
  execute 'create or replace function public.ob_engine_alerts()'
       || ' returns table(alert_key text, severity text, title text, detail text, notify boolean)'
       || ' language sql volatile security definer set search_path to ''public'''
       || ' as ' || quote_literal(v_novo);
  raise notice 'ob_engine_alerts(): md5 novo %', (select md5(p.prosrc) from pg_proc p
                                                   where p.oid = 'public.ob_engine_alerts()'::regprocedure);
end
$patch$;
