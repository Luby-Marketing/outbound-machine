-- =====================================================================
-- WARM-UP — FASE 1 (envio): RPC de seleção + guard de isolamento (28/07/2026)
-- Migrations: warmup_due_senders, ingest_outbound_event_warmup_guard, warmup_log_resend_id_index
-- Complementa warmup_foundation.sql. Edges: warmup-send (envio), email-inbound v14 (auto-reply),
--   resend-webhook v14 (skip local). Cron warmup_tick = GO-LIVE (ainda NÃO criado).
-- =====================================================================

-- índice p/ o guard checar rápido se um email_id é de warm-up
create index if not exists idx_warmup_log_resend_id
  on public.warmup_log (resend_email_id) where resend_email_id is not null;

-- remetentes elegíveis AGORA: enabled, sob o alvo diário (curva 2 + ramp_day*2, teto daily_cap),
-- sem envio nos últimos 15min.
create or replace function public.warmup_due_senders(p_limit int default 20)
returns table(address text)
language sql
security definer
set search_path = public
as $$
  with box as (
    select m.address,
           least(m.daily_cap, greatest(2, 2 + (current_date - m.warmup_started_at) * 2)) as daily_target,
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
$$;
revoke all on function public.warmup_due_senders(int) from public, anon, authenticated;

-- GUARD de isolamento DENTRO do ingest_outbound_event (choke point compartilhado nosso + n8n):
-- e-mail de warm-up NUNCA entra no outbound_events. Detecta pela tag Resend `type=warmup` no
-- payload (sem race — vem no objeto {"type":"warmup"}) OU pelo email_id no warmup_log (fallback).
-- (Só o bloco do IF no topo do BEGIN foi acrescentado; o resto da função é o original.)
--   IF (event->'payload'->'data'->'tags')::text ILIKE '%warmup%'
--      OR (event->>'provider' = 'resend'
--          AND event->>'provider_message_id' IS NOT NULL
--          AND EXISTS (SELECT 1 FROM warmup_log WHERE resend_email_id = event->>'provider_message_id')) THEN
--     RETURN jsonb_build_object('id', null, 'skipped', 'warmup');
--   END IF;
-- Definição completa aplicada na migration `ingest_outbound_event_warmup_guard`.
