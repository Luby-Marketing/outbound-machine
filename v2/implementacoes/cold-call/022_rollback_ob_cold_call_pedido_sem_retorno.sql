-- ROLLBACK da migracao 022 (ob_cold_call_022_pedido_sem_retorno). NAO APLICADO.
-- Volta ob_cold_call_enrich_alerts() ao corpo da 017 (md5 do prosrc ecc63749bd083bd4ea25751e7dde4cae),
-- tira o cron ob_cold_call_enrich_omitidos e apaga a funcao de fecho. ob_engine_alerts() nao muda (nunca
-- mudou: chama ob_cold_call_enrich_alerts() pelo ramo 19, mesma assinatura).
--
-- A guarda logo depois do begin aborta se o corpo vivo de ob_cold_call_enrich_alerts nao for o da 022
-- (d6f3b40491e723c92e683c48947790dc) ou o da funcao de fecho nao for o da 022 (8db3644f...). Com a 024
-- no ar, rodar ANTES o 024_rollback_ob_cold_call_vigia_fecho_omitidos.sql (volta os dois corpos a 022).
-- Testar antes numa transacao que termina em raise exception.
--
-- Efeito no alerta: a chave cold_call_enrich:pedido_sem_retorno deixa de ser emitida e fecha na rodada
-- seguinte do cron 38 (ob_alert_motivo nao tem ramo para ela: "A condicao deixou de aparecer, sem prova
-- de solucao"); a cold_call_enrich:pendente_48h volta a abrir se houver pending de 48 h a 7 dias.
--
-- As linhas fechadas como omitidas (error_reason = 'apollo_omitiu') FICAM fechadas: reabri-las faz o
-- alerta antigo voltar a abrir por elas. Se o dono quiser reabrir mesmo assim (decisao dele):
--   update public.ob_cold_call_phone_enrich
--      set status = 'pending', resolved_at = null, error_reason = null
--    where status = 'not_found' and error_reason = 'apollo_omitiu';

begin;

do $guarda$
begin
  -- aborta se o corpo vivo nao for o da 022 (alguem ja mexeu: este arquivo nao vale)
  if (select md5(prosrc) from pg_proc where oid = 'public.ob_cold_call_enrich_alerts()'::regprocedure)
     is distinct from 'd6f3b40491e723c92e683c48947790dc' then
    raise exception 'rollback abortado: ob_cold_call_enrich_alerts nao e'' o corpo da 022 (d6f3b40491e723c92e683c48947790dc)';
  end if;
  if (select md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = 'ob_cold_call_enrich_fecha_omitidos')
     is distinct from '8db3644f60293185e3a8ab8ef55e1373' then
    raise exception 'rollback abortado: ob_cold_call_enrich_fecha_omitidos nao e'' o corpo da 022 (8db3644f60293185e3a8ab8ef55e1373)';
  end if;
end
$guarda$;

select cron.unschedule('ob_cold_call_enrich_omitidos');

drop function public.ob_cold_call_enrich_fecha_omitidos(boolean);

-- corpo da 017 (017_ob_cold_call_enrich_review.sql), byte a byte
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
   where c.status = 'pending'
     -- janela (achado M3 do review): o pendente antigo nao fica abrindo o alerta para sempre e nao
     -- esconde um webhook que parou agora. Passados 7 dias o alerta fecha sozinho.
     and c.attempted_at < now() - interval '48 hours'
     and c.attempted_at > now() - interval '7 days';
  if v_n > 0 then
    alert_key := 'cold_call_enrich:pendente_48h'; severity := 'warn';
    title := 'Cold call - telefone do Apollo nao chegou';
    detail := v_n || ' pessoa(s) aguardam o telefone ha mais de 48 h (pedidos dos ultimos 7 dias). O webhook ob-cold-call-phone-webhook'
              || ' nao recebeu o retorno delas (ver logs da edge e a consulta de acompanhamento 011).';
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
  'Cold call: condicoes de alerta do enriquecimento de telefone, no formato de ob_engine_alerts(). Entra no canal do motor por um ramo union all de ob_engine_alerts(). Nunca lanca.';

commit;

-- Conferir depois:
--   select md5(prosrc) from pg_proc where oid = 'public.ob_cold_call_enrich_alerts()'::regprocedure;  -- ecc63749...
--   select count(*) from cron.job where jobname = 'ob_cold_call_enrich_omitidos';                     -- 0
