-- ═══════════════════════════════════════════════════════════════════════════
-- ob_metrics_health_views  (aplicada 2026-07-27 no nearsmart pbvjsixlqnuzcnqahbxu)
-- ---------------------------------------------------------------------------
-- FASE 1 do item (c) VISIBILIDADE do card "Luby multichannel machine": métricas + health
-- por VIEWS read-only (travadas em service_role). Derivam da VERDADE de cada canal
-- (li_outbox p/ LinkedIn, email_outbox p/ e-mail), não do outbound_events.
--
-- Substitui a ob_campaign_funnel (email-centric, sem funil LinkedIn, e conta reply por um
-- event_type que não existe → total_replied sempre 0). A funnel NÃO foi dropada (pode ter
-- consumidor); use ob_campaign_metrics daqui pra frente.
--
-- Validadas contra dado real (27/07): Talent = 1051 convites → 130 aceites (12,4%) → 218 msgs
-- → 21 respostas (16,2%); sender_health mostrou 6/7 senders LinkedIn em cap_reached (caps do dia
-- gastos), Marine com folga, 0 contas caídas.
--
-- ⚠️ FASE 2 (separada, pendente): completar o feed do outbound_events p/ o lado ob_*
-- (falta `unipile/linkedin_invite_sent`; `linkedin_invite_accepted` com event_ts NULL).
-- Isso mexe em webhook ao vivo — item à parte.
--
-- ℹ️ Nota: email_senders é POR CAIXA (não por pessoa). Uma persona (mesmo display_name) tem VÁRIAS
-- caixas em vários domínios (ex.: Wagner ~14 caixas em lubysoftware.co/.com + nearsmarter.com), para
-- espalhar volume/deliverability — NÃO são duplicatas. A ob_sender_health traz a coluna `account`
-- (from_email) que desambigua; sempre olhar `account`, não só `sender`.

-- ── 1) MÉTRICAS: funil por campanha, CROSS-CANAL ──
CREATE OR REPLACE VIEW public.ob_campaign_metrics AS
SELECT
  c.id AS campaign_id, c.name AS campaign_name, c.status AS campaign_status,
  enr.enrolled, enr.active, enr.waiting, enr.completed, enr.replied AS enr_replied,
  enr.error, enr.paused_sender, enr.expired, enr.do_not_contact,
  li.invites_sent  AS li_invites_sent,
  li.accepted      AS li_accepted,
  round(100.0 * li.accepted  / NULLIF(li.invites_sent,0), 1) AS li_accept_rate_pct,
  li.messages_sent AS li_messages_sent,
  li.replied       AS li_replied,
  round(100.0 * li.replied   / NULLIF(li.accepted,0), 1)     AS li_reply_rate_pct,
  em.sent AS em_sent, em.delivered AS em_delivered, em.opened AS em_opened,
  em.clicked AS em_clicked, em.replied AS em_replied, em.bounced AS em_bounced,
  round(100.0 * em.opened  / NULLIF(em.delivered,0), 1) AS em_open_rate_pct,
  round(100.0 * em.replied / NULLIF(em.delivered,0), 1) AS em_reply_rate_pct
FROM public.ob_campaigns c
LEFT JOIN LATERAL (
  SELECT count(*) enrolled,
    count(*) FILTER (WHERE status='active')         active,
    count(*) FILTER (WHERE status='waiting')        waiting,
    count(*) FILTER (WHERE status='completed')      completed,
    count(*) FILTER (WHERE status='replied')        replied,
    count(*) FILTER (WHERE status='error')          error,
    count(*) FILTER (WHERE status='paused_sender')  paused_sender,
    count(*) FILTER (WHERE status='expired')        expired,
    count(*) FILTER (WHERE status='do_not_contact') do_not_contact
  FROM public.ob_enrollments e WHERE e.campaign_id=c.id
) enr ON true
LEFT JOIN LATERAL (
  SELECT
    count(*) FILTER (WHERE lo.connection_sent_at IS NOT NULL)     invites_sent,
    count(*) FILTER (WHERE lo.connection_accepted_at IS NOT NULL) accepted,
    count(*) FILTER (WHERE lo.replied_at IS NOT NULL)             replied,
    (SELECT count(*) FROM public.li_outbox_steps st
       JOIN public.li_outbox lo2 ON lo2.id=st.outbox_id
       JOIN public.ob_enrollments e2 ON e2.id=lo2.ob_enrollment_id
      WHERE e2.campaign_id=c.id AND st.action IN ('message','inmail') AND st.status='sent') messages_sent
  FROM public.ob_enrollments e
  JOIN public.li_outbox lo ON lo.ob_enrollment_id=e.id
  WHERE e.campaign_id=c.id
) li ON true
LEFT JOIN LATERAL (
  SELECT
    count(*) FILTER (WHERE eo.sent_at IS NOT NULL)      sent,
    count(*) FILTER (WHERE eo.delivered_at IS NOT NULL) delivered,
    count(*) FILTER (WHERE eo.opened_at IS NOT NULL)    opened,
    count(*) FILTER (WHERE eo.clicked_at IS NOT NULL)   clicked,
    count(*) FILTER (WHERE eo.replied_at IS NOT NULL)   replied,
    count(*) FILTER (WHERE eo.bounced_at IS NOT NULL)   bounced
  FROM public.ob_enrollments e
  JOIN public.email_outbox eo ON eo.ob_enrollment_id=e.id
  WHERE e.campaign_id=c.id
) em ON true;
REVOKE ALL ON public.ob_campaign_metrics FROM anon, authenticated, PUBLIC;
GRANT SELECT ON public.ob_campaign_metrics TO service_role;

-- ── 2) HEALTH de campanha: está fluindo? backlog, erros, parkeados, último envio ──
-- ⚠️ SUPERADA em 2026-09-17 por ../engajamento/028_ob_campaign_health_engajamento.sql
--    (prd-comentarios-linkedin, tarefa 5.0): last_dispatch_at passou a contar também
--    li_profile_visited, li_post_liked e li_post_commented. O texto abaixo é o de ANTES
--    (md5 do pg_get_viewdef 5358ad6b…); a definição viva é a da 028 (1baf6c76…).
CREATE OR REPLACE VIEW public.ob_campaign_health AS
SELECT
  c.id AS campaign_id, c.name AS campaign_name, c.status AS campaign_status,
  h.live, h.due_now, h.overdue_15m, h.waiting, h.error, h.paused_sender, h.expired,
  h.next_run_soonest, act.last_activity_at, act.last_dispatch_at,
  CASE WHEN c.status <> 'active'                                THEN c.status
       WHEN h.live = 0                                          THEN 'idle'
       WHEN act.last_dispatch_at IS NULL                        THEN 'never_dispatched'
       WHEN act.last_dispatch_at < now() - interval '26 hours'  THEN 'stale_gt_26h'
       WHEN h.overdue_15m > 0                                   THEN 'backlog'
       ELSE 'ok' END AS flow_flag
FROM public.ob_campaigns c
LEFT JOIN LATERAL (
  SELECT
    count(*) FILTER (WHERE status IN ('active','waiting'))                                  live,
    count(*) FILTER (WHERE status IN ('active','waiting') AND next_run_at <= now())          due_now,
    count(*) FILTER (WHERE status IN ('active','waiting') AND next_run_at <= now()-interval '15 minutes') overdue_15m,
    count(*) FILTER (WHERE status='waiting')                                                 waiting,
    count(*) FILTER (WHERE status='error')                                                   error,
    count(*) FILTER (WHERE status='paused_sender')                                           paused_sender,
    count(*) FILTER (WHERE status='expired')                                                 expired,
    min(next_run_at) FILTER (WHERE status IN ('active','waiting'))                           next_run_soonest
  FROM public.ob_enrollments e WHERE e.campaign_id=c.id
) h ON true
LEFT JOIN LATERAL (
  SELECT max(created_at) last_activity_at,
         max(created_at) FILTER (WHERE event_type IN ('li_invite_sent','li_message_sent','email_sent')) last_dispatch_at
  FROM public.ob_activities a WHERE a.campaign_id=c.id
) act ON true;
REVOKE ALL ON public.ob_campaign_health FROM anon, authenticated, PUBLIC;
GRANT SELECT ON public.ob_campaign_health TO service_role;

-- ── 3) HEALTH de sender (LinkedIn + e-mail): cap usado/left, token, atribuídos, contas caídas ──
CREATE OR REPLACE VIEW public.ob_sender_health AS
SELECT
  'linkedin'::text AS channel,
  s.display_name AS sender, s.unipile_account_id AS account, s.active,
  s.daily_invite_cap AS daily_cap,
  (s.daily_invite_cap - b.invites_left) AS used_today,
  b.invites_left AS left_today,
  s.weekly_invite_cap AS weekly_cap, b.weekly_left AS weekly_left,
  s.action_tokens AS token_balance,
  al.assigned_live, al.assigned_paused, dc.disconnected_24h,
  CASE WHEN NOT s.active AND al.assigned_live>0        THEN 'inactive_with_queue'
       WHEN NOT s.active                               THEN 'inactive'
       WHEN dc.disconnected_24h>0                      THEN 'disconnected_recent'
       WHEN COALESCE(b.invites_left,0)<=0 OR COALESCE(b.weekly_left,0)<=0 THEN 'cap_reached'
       ELSE 'ok' END AS flag
FROM public.li_senders s
LEFT JOIN LATERAL public.ob_li_budget(s.unipile_account_id) b ON true
LEFT JOIN LATERAL (
  SELECT count(*) FILTER (WHERE status IN ('active','waiting')) assigned_live,
         count(*) FILTER (WHERE status='paused_sender')          assigned_paused
  FROM public.ob_enrollments e WHERE e.assigned_linkedin_account=s.unipile_account_id
) al ON true
LEFT JOIN LATERAL (
  SELECT count(*) disconnected_24h FROM public.li_outbox_steps st
   JOIN public.li_outbox lo ON lo.id=st.outbox_id
   WHERE lo.unipile_account_id=s.unipile_account_id
     AND st.error_reason ILIKE '%disconnected_account%' AND st.updated_at > now()-interval '24 hours'
) dc ON true
UNION ALL
SELECT
  'email'::text AS channel,
  es.display_name AS sender, es.from_email AS account, (es.status='active') AS active,
  es.daily_limit AS daily_cap,
  (CASE WHEN es.last_reset_date=(now() AT TIME ZONE 'America/New_York')::date THEN es.today_sent_count ELSE 0 END) AS used_today,
  GREATEST(es.daily_limit - (CASE WHEN es.last_reset_date=(now() AT TIME ZONE 'America/New_York')::date THEN es.today_sent_count ELSE 0 END), 0) AS left_today,
  NULL::int AS weekly_cap, NULL::int AS weekly_left,
  es.send_tokens AS token_balance,
  al.assigned_live, al.assigned_paused, NULL::bigint AS disconnected_24h,
  CASE WHEN es.status<>'active' AND al.assigned_live>0 THEN 'inactive_with_queue'
       WHEN es.status<>'active'                        THEN 'inactive'
       ELSE 'ok' END AS flag
FROM public.email_senders es
LEFT JOIN LATERAL (
  SELECT count(*) FILTER (WHERE status IN ('active','waiting')) assigned_live,
         count(*) FILTER (WHERE status='paused_sender')          assigned_paused
  FROM public.ob_enrollments e WHERE e.assigned_email_sender_id=es.id
) al ON true;
REVOKE ALL ON public.ob_sender_health FROM anon, authenticated, PUBLIC;
GRANT SELECT ON public.ob_sender_health TO service_role;
