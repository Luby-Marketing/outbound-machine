-- Fase 2a: ramp de warm-up por caixa/domínio.
--
-- Antes: curva uniforme p/ todas as caixas — start 2/dia, +2/dia, teto 30 (daily_cap),
-- em warmup_due_senders: least(daily_cap, greatest(2, 2 + dias*2)).
-- Problema: domínios NOVOS (nearsmarter.com subiu p=reject 24/07 c/ DKIM pendente;
-- lubysoftware.co migrado 25/07, sem histórico) empurrados no mesmo ritmo dos estabelecidos.
--
-- Depois: passo do ramp POR CAIXA (coluna ramp_step). Novos: +1/dia, teto 15.
-- Estabelecidos (lubysoftware.com / .com.br): +2/dia, teto 30 (inalterado).
-- Default conservador (1 / 15) p/ caixas futuras que entrem via warmup_sync_pool.
--
-- Curva resultante (D0 / D+7 / D+14):
--   novos:        2 / 9 / 15
--   estabelecidos: 2 / 16 / 30

ALTER TABLE public.warmup_mailboxes
  ADD COLUMN IF NOT EXISTS ramp_step integer NOT NULL DEFAULT 1;

ALTER TABLE public.warmup_mailboxes
  ALTER COLUMN daily_cap SET DEFAULT 15;

UPDATE public.warmup_mailboxes
   SET ramp_step = 2, daily_cap = 30, updated_at = now()
 WHERE split_part(address,'@',2) IN ('lubysoftware.com','lubysoftware.com.br');

UPDATE public.warmup_mailboxes
   SET ramp_step = 1, daily_cap = 15, updated_at = now()
 WHERE split_part(address,'@',2) IN ('nearsmarter.com','lubysoftware.co');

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
    and (last_open is null or last_open < now() - interval '15 minutes')
  order by random()
  limit greatest(0, p_limit);
$function$;
