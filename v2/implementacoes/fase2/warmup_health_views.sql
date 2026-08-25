-- Fase 2c: observabilidade do warm-up. Views read-only (service_role + authenticated).
--   warmup_health           — por caixa: alvo do ramp x realizado hoje, replies, erros, flag
--   warmup_health_by_domain — rollup por domínio (alvo só de caixas enabled+can_send)

CREATE OR REPLACE VIEW public.warmup_health AS
SELECT
  m.address,
  split_part(m.address,'@',2)                                   AS domain,
  m.enabled,
  m.can_send,
  m.can_receive,
  m.ramp_step,
  m.daily_cap,
  (current_date - m.warmup_started_at)                          AS days_in_ramp,
  least(m.daily_cap, greatest(2, 2 + (current_date - m.warmup_started_at) * m.ramp_step)) AS daily_target,
  (select count(*) from warmup_log l
     where l.from_addr = m.address and l.direction = 'open'
       and l.sent_at >= date_trunc('day', now()))               AS opens_today,
  (select count(*) from warmup_log l
     where l.from_addr = m.address and l.direction = 'reply'
       and l.sent_at >= date_trunc('day', now()))               AS replies_today,
  (select count(*) from warmup_log l
     where l.from_addr = m.address and l.status in ('failed','error')
       and coalesce(l.sent_at, now()) >= date_trunc('day', now())) AS errors_today,
  (select max(l.sent_at) from warmup_log l where l.from_addr = m.address) AS last_activity,
  CASE
    WHEN NOT m.enabled                                    THEN 'disabled'
    WHEN NOT m.can_send                                   THEN 'receive_only'
    WHEN (select count(*) from warmup_log l
            where l.from_addr = m.address and l.status in ('failed','error')
              and coalesce(l.sent_at,now()) >= date_trunc('day', now())) > 0 THEN 'has_errors'
    WHEN (select count(*) from warmup_log l
            where l.from_addr = m.address and l.direction='open'
              and l.sent_at >= date_trunc('day', now()))
         >= least(m.daily_cap, greatest(2, 2 + (current_date - m.warmup_started_at) * m.ramp_step)) THEN 'target_met'
    ELSE 'ramping'
  END                                                          AS flag
FROM warmup_mailboxes m;

CREATE OR REPLACE VIEW public.warmup_health_by_domain AS
SELECT
  domain,
  count(*)                                                        AS caixas,
  count(*) filter (where enabled)                                 AS enabled,
  max(ramp_step)                                                  AS ramp_step,
  max(daily_cap)                                                  AS teto,
  sum(daily_target) filter (where enabled and can_send)           AS alvo_hoje,
  sum(opens_today)                                                AS opens_hoje,
  sum(replies_today)                                              AS replies_hoje,
  sum(errors_today)                                               AS erros_hoje,
  max(last_activity)                                              AS ultima_atividade
FROM warmup_health
GROUP BY domain
ORDER BY domain;

REVOKE ALL ON public.warmup_health FROM PUBLIC, anon;
REVOKE ALL ON public.warmup_health_by_domain FROM PUBLIC, anon;
GRANT SELECT ON public.warmup_health TO service_role, authenticated;
GRANT SELECT ON public.warmup_health_by_domain TO service_role, authenticated;
