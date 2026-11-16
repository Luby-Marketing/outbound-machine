-- Cold call (tarefa 8.0, tratamento do review 08_task_review.md): vigia do fecho dos omitidos e prova
-- de retorno mais estrita. Sem mudanca no motor.
--
-- * M1 - ob_cold_call_enrich_alerts() ganha o ramo 1b, cold_call_enrich:fecho_omitidos_parado (warn):
--   linha pending ha mais de 3 h num pedido em que outra linha ja saiu de pending. E' o vigia que a
--   pendente_48h fazia e que a 022 tirou: se o cron ob_cold_call_enrich_omitidos parar, falhar ou for
--   desagendado, os omitidos nao ficam pending em silencio. 3 h: o cron roda de hora em hora e fecha
--   depois de 1 h, entao o omitido sai entre 1 h e 2 h; com 3 h, pelo menos uma rodada falhou.
--   O ramo 1, os ramos 2 e 3 e o tratamento de erro sao byte a byte os da 022 (o declare nao muda).
-- * m4 - ob_cold_call_enrich_fecha_omitidos(): a prova de retorno passa de "found/not_found que nao seja
--   apollo_omitiu" para "found/not_found com error_reason nulo". Numa linha com apollo_request_id so o
--   webhook resolve com error_reason nulo (ob_cold_call_phone_apply zera o campo); o fecho grava
--   apollo_omitiu; um fecho a mao deve gravar um motivo, e entao nao vira prova. Em 16/11: 381 provas,
--   todas com error_reason nulo; 0 com outro motivo - o resultado de hoje nao muda.
--   O resto da funcao (simulacao, UPDATE, retorno) e' o da 022.
-- * ob_engine_alerts(), ob_alert_motivo e ob_cold_call_phone_apply nao mudam. Nenhum cron muda.
--
-- Risco que fica (M1, cenario 1): um erro NOSSO por linha em ob_cold_call_phone_apply (a excecao e'
-- engolida, a edge responde 202, o Apollo nao reenvia) deixa a linha pending, e o fecho a rotula
-- apollo_omitiu uma hora depois. Distinguir exige marca na linha pela phone_apply ou pela edge: decisao
-- do dono (D3 do review).
--
-- Rollback: 024_rollback_ob_cold_call_vigia_fecho_omitidos.sql (nao aplicado).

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

  -- 1b) vigia do fecho (M1 do review da 8.0, migracao 024): linha pending ha mais de 3 h num pedido em
  --     que outra linha ja saiu de pending. O cron ob_cold_call_enrich_omitidos fecha o omitido entre 1 h
  --     e 2 h depois do pedido (de hora em hora, depois de 1 h); passadas 3 h, ao menos uma rodada falhou
  --     ou nao fechou: o cron parou, falha, foi desagendado, ou a irma resolvida nao e' prova de retorno
  --     (um fecho desta feature ou um fecho a mao com error_reason), que o fecho nao aceita.
  select count(*)::int, count(distinct c.apollo_request_id)::int into v_n, v_p
    from ob_cold_call_phone_enrich c
   where c.status = 'pending'
     and c.apollo_request_id is not null
     and c.attempted_at < now() - interval '3 hours'
     and exists (select 1
                   from ob_cold_call_phone_enrich o
                  where o.apollo_request_id = c.apollo_request_id
                    and o.pk <> c.pk
                    and o.status in ('found', 'not_found'));
  if v_n > 0 then
    alert_key := 'cold_call_enrich:fecho_omitidos_parado'; severity := 'warn';
    title := 'Cold call - o fecho de quem o Apollo omitiu nao esta fechando';
    detail := v_n || ' pessoa(s) em ' || v_p || ' pedido(s) que o Apollo ja devolveu seguem pendentes ha mais de 3 h.'
              || ' O cron ob_cold_call_enrich_omitidos (de hora em hora) ja devia te-las fechado: conferir se ele'
              || ' esta agendado e ativo e o cron.job_run_details dele. Se ele roda e nao fecha, a outra linha'
              || ' do pedido foi fechada a mao ou pelo proprio fecho, e nao prova que o Apollo respondeu.';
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
  'Cold call: condicoes de alerta do enriquecimento de telefone, no formato de ob_engine_alerts(). Entra no canal do motor por um ramo union all de ob_engine_alerts(). Ramo 1 desde a 022 (D42): pedido ao Apollo inteiro sem retorno ha mais de 2 h (cold_call_enrich:pedido_sem_retorno). Ramo 1b desde a 024: pendente ha mais de 3 h em pedido que ja voltou, que o fecho dos omitidos devia ter fechado (cold_call_enrich:fecho_omitidos_parado). Nunca lanca.';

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
  -- pelo menos uma OUTRA linha ja foi resolvida pelo retorno. Prova de retorno (m4 do review, 024):
  -- found ou not_found com error_reason NULO - numa linha com apollo_request_id so o webhook resolve
  -- assim; este fecho grava apollo_omitiu e um fecho a mao deve gravar um motivo. Pedido inteiro
  -- pendente nao e' tocado: esse e' o caso do alerta pedido_sem_retorno.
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
                      and o.error_reason is null);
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
                        and o.error_reason is null)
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
  'Cold call (D42): fecha como not_found / apollo_omitiu a linha pending ha mais de 1 h cujo pedido ao Apollo (apollo_request_id) teve outra linha resolvida pelo retorno (found ou not_found com error_reason nulo, desde a 024) - o Apollo devolveu o pedido e deixou a pessoa de fora. Pedido inteiro pendente nao e tocado (alerta pedido_sem_retorno). attempted_at, attempts e credits_est intactos. Segundo escritor de ob_cold_call_phone_enrich, so pending -> not_found. dry_run verdadeiro por padrao; devolve so contagens. So service_role.';
