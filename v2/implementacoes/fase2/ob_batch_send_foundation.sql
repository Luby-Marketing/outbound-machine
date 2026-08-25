-- P3 do Resend Batch — FUNDACAO (aplicada 16/08/2026, migration ob_batch_send_foundation)
-- INERTE: nada muda de comportamento enquanto nenhuma campanha tiver batch_send=true.
--
-- Contexto: o limite do Resend e 10 req/s POR CONTA. O ob_tick fazia 1 net.http_post(email-push)
-- por linha => a 2k/dia os ticks soltariam lotes densos e tomariam 429 NA CAMPANHA. O fix colapsa
-- N envios num unico /emails/batch (<=100/req). Ver tambem:
--   ob_tick_batch_send_handoff.sql · ob_drain_email_cron_and_batch_stuck_alert.sql
--   edge-functions/email-push-batch/index.ts (v2)

-- 1) flag opt-in por campanha (canario -> ramp)
ALTER TABLE public.ob_campaigns
  ADD COLUMN IF NOT EXISTS batch_send BOOLEAN NOT NULL DEFAULT FALSE;

COMMENT ON COLUMN public.ob_campaigns.batch_send IS
  'Opt-in do envio de e-mail em LOTE (Resend /emails/batch). TRUE => o ob_tick NAO faz push per-send: reserva o token normalmente, deixa a linha do email_outbox em ''batching'' e o drainer (edge email-push-batch, cron ob_drain_email) colapsa ate 100 numa unica request. FALSE (default) = comportamento antigo, push 1-a-1.';

-- 2) novo status do outbox: 'batching' = token reservado, copy pronta, aguardando o drainer
ALTER TABLE public.email_outbox DROP CONSTRAINT email_outbox_status_check;
ALTER TABLE public.email_outbox ADD CONSTRAINT email_outbox_status_check
  CHECK (status = ANY (ARRAY[
    'awaiting_copy'::text, 'queued'::text, 'batching'::text, 'sending'::text, 'sent'::text,
    'delivered'::text, 'opened'::text, 'clicked'::text, 'replied'::text, 'failed'::text,
    'bounced_hard'::text, 'bounced_soft'::text, 'complained'::text]));

CREATE INDEX IF NOT EXISTS idx_email_outbox_batching
  ON public.email_outbox (created_at) WHERE (status = 'batching');

-- 3) fila do drainer: SO campanha flagada + SO copy pronta (o limite entra DEPOIS do filtro,
--    diferente do v1 da edge que pegava 100 quaisquer e so entao filtrava copy-ready)
CREATE OR REPLACE FUNCTION public.ob_batch_drain_candidates(p_limit INTEGER DEFAULT 100)
RETURNS TABLE(id UUID)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT o.id
  FROM public.email_outbox o
  JOIN public.ob_enrollments e ON e.id = o.ob_enrollment_id
  JOIN public.ob_campaigns   c ON c.id = e.campaign_id
  WHERE o.status = 'batching'
    AND c.batch_send
    AND (CASE WHEN o.prompt_version IS NOT NULL
              THEN COALESCE(o.subject_rendered,'') <> '' AND COALESCE(o.body_rendered,'') <> ''
              ELSE o.template_id IS NOT NULL END)
  ORDER BY o.created_at
  LIMIT GREATEST(1, LEAST(100, COALESCE(p_limit, 100)));
$function$;

REVOKE ALL ON FUNCTION public.ob_batch_drain_candidates(INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.ob_batch_drain_candidates(INTEGER) TO service_role;
