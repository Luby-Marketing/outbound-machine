-- ROLLBACK da migracao 024 (ob_cold_call_024_vigia_fecho_omitidos). NAO APLICADO.
-- Volta ob_cold_call_enrich_alerts() (sem o ramo 1b, fecho_omitidos_parado) e
-- ob_cold_call_enrich_fecha_omitidos() (prova de retorno "nao e' apollo_omitiu") aos corpos da 022:
-- md5 do prosrc d6f3b40491e723c92e683c48947790dc e 8db3644f60293185e3a8ab8ef55e1373. O cron e as
-- permissoes nao mudam (create or replace mantem o grant). ob_engine_alerts() nao muda.
--
-- A guarda logo depois do begin aborta se os corpos vivos nao forem os da 024
-- (84da0f99c5a299ea235a74bb2fe3ea16 e 0bfb6be72f33d3ebdb336eef286504a9). Testar antes numa transacao
-- que termina em raise exception.
--
-- Efeito no alerta: a chave cold_call_enrich:fecho_omitidos_parado deixa de ser emitida e o cron 38 a
-- fecha com o generico do ob_alert_motivo. Um fecho a mao com motivo volta a valer como prova de retorno.

begin;

do $guarda$
begin
  -- aborta se o corpo vivo nao for o da 024 (alguem ja mexeu: este arquivo nao vale)
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cold_call_enrich_alerts()'::regprocedure)
     is distinct from '84da0f99c5a299ea235a74bb2fe3ea16' then
    raise exception 'rollback abortado: ob_cold_call_enrich_alerts nao e'' o corpo da 024 (84da0f99c5a299ea235a74bb2fe3ea16)';
  end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'ob_cold_call_enrich_fecha_omitidos')
     is distinct from '0bfb6be72f33d3ebdb336eef286504a9' then
    raise exception 'rollback abortado: ob_cold_call_enrich_fecha_omitidos nao e'' o corpo da 024 (0bfb6be72f33d3ebdb336eef286504a9)';
  end if;
end
$guarda$;

-- corpos da 022 (022_ob_cold_call_pedido_sem_retorno.sql), byte a byte
create or replace function public.ob_cold_call_enrich_alerts()
returns table(alert_key text, severity text, title text, detail text, notify boolean)
language plpgsql
stable
security definer
set search_path to 'public'
as $function$
declare
  v_n     integer;
  v_p     integer;
  v_ult   timestamptz;
begin
  -- 1) pedido ao Apollo sem NENHUM retorno (D42, tarefa 8.0): todas as linhas do pedido
  --    (apollo_request_id) seguem pending ha mais de 2 h, em pedidos dos ultimos 7 dias. E' o sinal de
  --    webhook parado. Linha pending sem apollo_request_id conta como pedido proprio (conservador).
  --    A pessoa que o Apollo deixa de fora de um pedido que voltou NAO abre este alerta: o cron
  --    ob_cold_call_enrich_omitidos a fecha como not_found / apollo_omitiu depois de 1 h.
  --    2 h: o retorno mais lento ja visto levou 4,7 min (385 pedidos de pessoa, 14/10 a 13/11).
  select count(*)::int, coalesce(sum(g.n), 0)::int into v_p, v_n
    from (select count(*) as n, min(c.attempted_at) as pri, max(c.attempted_at) as ult
            from ob_cold_call_phone_enrich c
           group by coalesce('req:' || c.apollo_request_id, 'pk:' || c.pk)
          having bool_and(c.status = 'pending')) g
   where g.ult < now() - interval '2 hours'
     and g.pri > now() - interval '7 days';
  if v_p > 0 then
    alert_key := 'cold_call_enrich:pedido_sem_retorno'; severity := 'warn';
    title := 'Cold call - o Apollo nao devolveu um pedido de telefone';
    detail := v_p || ' pedido(s) de telefone ao Apollo (' || v_n || ' pessoa(s)) sem nenhum retorno ha mais de 2 h'
              || ' (pedidos dos ultimos 7 dias). O Apollo nao devolveu nenhum retorno do pedido: o webhook'
              || ' ob-cold-call-phone-webhook pode ter parado (ver os logs da edge e a consulta de acompanhamento 011).'
              || ' Pessoa que o Apollo deixou de fora de um pedido que voltou nao entra aqui: e'' fechada sozinha.';
    notify := true;
    return next;
  end if;

  -- 2) as duas ultimas execucoes reais terminaram em erro
  select count(*)::int into v_n
    from (select r.http_status, r.parou_por, r.at
            from ob_cold_call_enrich_runs r
           where not r.dry_run
           order by r.at desc
           limit 2) u
   where u.http_status >= 500 or u.parou_por like 'erro%'
      -- execucao que abriu e nunca fechou (a edge morreu no meio) tambem e' erro
      or (u.parou_por = 'em_andamento' and u.at < now() - interval '10 minutes');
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
  'Cold call: condicoes de alerta do enriquecimento de telefone, no formato de ob_engine_alerts(). Entra no canal do motor por um ramo union all de ob_engine_alerts(). Ramo 1 desde a 022 (D42): pedido ao Apollo inteiro sem retorno ha mais de 2 h (cold_call_enrich:pedido_sem_retorno). Nunca lanca.';

-- ---------------------------------------------------------------------------------------------
create or replace function public.ob_cold_call_enrich_fecha_omitidos(p_dry_run boolean default true)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_dry boolean := coalesce(p_dry_run, true);
  v_n   integer;
  v_p   integer;
  v_ant timestamptz;
begin
  -- Fecha quem o Apollo omitiu: linha pending ha mais de 1 h num pedido (apollo_request_id) em que
  -- pelo menos uma OUTRA linha ja foi resolvida pelo retorno (found ou not_found que nao seja um fecho
  -- desta funcao). Pedido inteiro pendente nao e' tocado: esse e' o caso do alerta pedido_sem_retorno.
  -- So a transicao pending -> not_found; attempted_at, attempts e credits_est ficam como estao.
  -- Corrida com o webhook: o UPDATE reconfere status = 'pending' na linha que trava (o retorno que
  -- chegou antes ganha); o que chegar depois do fecho e' ignorado por ob_cold_call_phone_apply
  -- (ja_resolvido) e o numero se perde (margem: 1 h contra 4,7 min do retorno mais lento ja visto).
  if v_dry then
    select count(*)::int, count(distinct c.apollo_request_id)::int, min(c.attempted_at)
      into v_n, v_p, v_ant
      from ob_cold_call_phone_enrich c
     where c.status = 'pending'
       and c.apollo_request_id is not null
       and c.attempted_at < now() - interval '1 hour'
       and exists (select 1
                     from ob_cold_call_phone_enrich o
                    where o.apollo_request_id = c.apollo_request_id
                      and o.pk <> c.pk
                      and o.status in ('found', 'not_found')
                      and o.error_reason is distinct from 'apollo_omitiu');
  else
    with f as (
      update ob_cold_call_phone_enrich c
         set status       = 'not_found',
             resolved_at  = now(),
             error_reason = 'apollo_omitiu'
       where c.status = 'pending'
         and c.apollo_request_id is not null
         and c.attempted_at < now() - interval '1 hour'
         and exists (select 1
                       from ob_cold_call_phone_enrich o
                      where o.apollo_request_id = c.apollo_request_id
                        and o.pk <> c.pk
                        and o.status in ('found', 'not_found')
                        and o.error_reason is distinct from 'apollo_omitiu')
      returning c.apollo_request_id, c.attempted_at)
    select count(*)::int, count(distinct f.apollo_request_id)::int, min(f.attempted_at)
      into v_n, v_p, v_ant
      from f;
  end if;

  return jsonb_build_object(
    'dry_run',              v_dry,
    'fechados',             v_n,
    'pedidos',              v_p,
    'mais_antigo_horas',    case when v_ant is null then null
                                 else floor(extract(epoch from now() - v_ant) / 3600)::int end,
    'pendentes_restantes',  (select count(*)::int from ob_cold_call_phone_enrich c where c.status = 'pending')
                            - case when v_dry then v_n else 0 end);
end
$function$;

comment on function public.ob_cold_call_enrich_fecha_omitidos(boolean) is
  'Cold call (D42): fecha como not_found / apollo_omitiu a linha pending ha mais de 1 h cujo pedido ao Apollo (apollo_request_id) teve outra linha resolvida - o Apollo devolveu o pedido e deixou a pessoa de fora. Pedido inteiro pendente nao e tocado (alerta pedido_sem_retorno). attempted_at, attempts e credits_est intactos. Segundo escritor de ob_cold_call_phone_enrich, so pending -> not_found. dry_run verdadeiro por padrao; devolve so contagens. So service_role.';

commit;

-- Conferir depois:
--   select md5(prosrc) from pg_proc where oid = 'public.ob_cold_call_enrich_alerts()'::regprocedure;               -- d6f3b404...
--   select md5(prosrc) from pg_proc where oid = 'public.ob_cold_call_enrich_fecha_omitidos(boolean)'::regprocedure; -- 8db3644f...
