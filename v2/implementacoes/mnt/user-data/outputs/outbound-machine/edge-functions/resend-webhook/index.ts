/**
 * resend-webhook — Edge Function
 * Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
 *
 * Registrar no Resend Dashboard:
 *   URL: https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/resend-webhook
 *   Events: email.sent, email.delivered, email.opened, email.clicked,
 *           email.bounced, email.complained
 *
 * Verifica assinatura via Svix (Resend usa Svix para webhooks).
 * Env vars necessárias:
 *   RESEND_WEBHOOK_SECRET — secret gerado no Resend Dashboard
 */

import { createClient } from 'jsr:@supabase/supabase-js@2';
import { Webhook } from 'npm:svix@1';

const supabase = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
);

// Mapeamento Resend event_type → ob_activities.event_type
const EVENT_MAP: Record<string, string> = {
  'email.sent':       'email_sent',       // raramente chegará (já gravamos no push)
  'email.delivered':  'email_delivered',
  'email.opened':     'email_opened',
  'email.clicked':    'email_clicked',
  'email.bounced':    'email_bounced',    // checar bounce_type no payload
  'email.complained': 'email_complained',
};

// Atualização de status por evento
const STATUS_MAP: Record<string, string> = {
  'email.delivered':  'delivered',
  'email.opened':     'opened',
  'email.clicked':    'clicked',
  'email.bounced':    'bounced_hard',     // ajustado se soft abaixo
  'email.complained': 'complained',
};

const TIMESTAMP_FIELD: Record<string, string> = {
  'email.delivered':  'delivered_at',
  'email.opened':     'opened_at',
  'email.clicked':    'clicked_at',
  'email.bounced':    'bounced_at',
};

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return new Response('method not allowed', { status: 405 });

  const rawBody = await req.text();

  // ── Verificação de assinatura Svix ───────────────────────
  const secret = Deno.env.get('RESEND_WEBHOOK_SECRET');
  if (secret) {
    const wh = new Webhook(secret);
    try {
      wh.verify(rawBody, {
        'svix-id':        req.headers.get('svix-id') ?? '',
        'svix-timestamp': req.headers.get('svix-timestamp') ?? '',
        'svix-signature': req.headers.get('svix-signature') ?? '',
      });
    } catch {
      console.warn('resend-webhook: assinatura inválida');
      return new Response('invalid signature', { status: 401 });
    }
  }

  const payload = JSON.parse(rawBody);
  const resendEventType: string = payload.type;
  const resendEmailId:   string = payload.data?.email_id;

  if (!EVENT_MAP[resendEventType] || !resendEmailId) {
    return new Response('ignored', { status: 200 });
  }

  // ── Buscar email_outbox pelo resend_email_id ──────────────
  const { data: outbox, error } = await supabase
    .from('email_outbox')
    .select('*')
    .eq('resend_email_id', resendEmailId)
    .maybeSingle();

  if (error) console.error('resend-webhook: DB error', error);
  if (!outbox) {
    // Evento para um email que não é nosso ou ainda não foi gravado
    return new Response('not_found', { status: 200 });
  }

  // ── Buscar enrollment para campaign_id ────────────────────
  const { data: enrollment } = await supabase
    .from('ob_enrollments')
    .select('campaign_id, lead_id, current_step_id')
    .eq('id', outbox.ob_enrollment_id)
    .single();

  // ── Atualizar email_outbox ────────────────────────────────
  const isBounce    = resendEventType === 'email.bounced';
  const bounceType  = payload.data?.bounce?.type ?? 'hard'; // 'hard' | 'soft'
  const finalStatus = isBounce
    ? (bounceType === 'soft' ? 'bounced_soft' : 'bounced_hard')
    : STATUS_MAP[resendEventType];

  const outboxUpdate: Record<string, unknown> = {
    status:     finalStatus,
    updated_at: new Date().toISOString(),
  };
  if (isBounce) {
    outboxUpdate.bounce_type = bounceType;
    outboxUpdate.bounced_at  = new Date().toISOString();
  }
  const tsField = TIMESTAMP_FIELD[resendEventType];
  if (tsField) outboxUpdate[tsField] = new Date().toISOString();

  await supabase.from('email_outbox').update(outboxUpdate).eq('id', outbox.id);

  // ── Gravar ob_activities ──────────────────────────────────
  const activityEventType = isBounce
    ? `email_bounced_${bounceType}`
    : EVENT_MAP[resendEventType];

  await supabase.from('ob_activities').insert({
    enrollment_id: outbox.ob_enrollment_id,
    lead_id:       outbox.lead_id ?? enrollment?.lead_id,
    campaign_id:   enrollment?.campaign_id,
    step_id:       outbox.ob_step_id,
    channel:       'email',
    event_type:    activityEventType,
    external_id:   resendEmailId,
    payload:       payload.data ?? {},
  });

  // ── Hard bounce → parar enrollment + suprimir lead ────────
  if (isBounce && bounceType === 'hard') {
    await supabase.rpc('ob_stop_on_bounce', {
      p_enrollment_id: outbox.ob_enrollment_id,
      p_bounce_type:   'hard',
      p_bounce_code:   payload.data?.bounce?.code ?? null,
    });
  }

  console.info(`resend-webhook: ${resendEventType} — ${resendEmailId}`);
  return new Response('ok', { status: 200 });
});
