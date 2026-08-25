-- Fase 2: jitter de horário do warm-up.
--
-- Antes: intervalo mínimo fixo de 15min entre envios da MESMA caixa -> os envios ficavam
-- alinhados à grade do cron (:00/:20/:40), um padrão detectável por provedor.
-- Depois: intervalo sorteado por caixa a cada tick, 8..35 min (média ~21.5). Draws maiores
-- que o período do cron fazem a caixa "pular" um tick de forma imprevisível => os envios de
-- uma caixa se espalham por minutos diferentes ao longo dos dias. Min 8min evita rajada.
--
-- Acompanha (fora desta migration): cron warmup_tick 20min -> 10min
--   select cron.alter_job(job_id := 36, schedule := '*/10 11-23 * * 1-5');
-- Mais ticks = mais oportunidades de espalhar. O RITMO NÃO muda (é governado por
-- daily_target + intervalo, não pela frequência do cron). Capacidade média ~720/21.5 ≈ 33/dia,
-- cobre o teto 30 dos estabelecidos.

CREATE OR REPLACE FUNCTION public.warmup_due_senders(p_limit integer DEFAULT 20)
 RETURNS TABLE(address text)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with box as (
    select m.address,
           least(m.daily_cap, greatest(2, 2 + (current_date - m.warmup_started_at) * m.ramp_step)) as daily_target,
           (select count(*) from warmup_log l
             where l.from_addr = m.address and l.direction = 'open'
               and l.sent_at >= date_trunc('day', now())) as sent_today,
           (select max(l2.sent_at) from warmup_log l2
             where l2.from_addr = m.address and l2.direction = 'open') as last_open
    from warmup_mailboxes m
    where m.enabled and m.can_send
  )
  select address from box
  where sent_today < daily_target
    and (last_open is null
         or last_open < now() - (interval '8 minutes' + random() * interval '27 minutes'))
  order by random()
  limit greatest(0, p_limit);
$function$;
