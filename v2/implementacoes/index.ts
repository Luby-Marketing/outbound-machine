/**
 * email-push — Edge Function
 * Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
 *
 * Chamada por: ob_tick() via pg_net (async)
 * Responsabilidade:
 *   1. Recebe enrollment_id + step_id + lead_id
 *   2. Busca email_outbox entry em status='queued'
 *   3. Adquire lock (queued → sending)
 *   4. Renderiza template Liquid com variáveis do lead
 *   5. Envia via Resend
 *   6. Atualiza email_outbox (sent | failed)
 *   7. Grava ob_activities
 *   8. Incrementa contador do sender
 *   9. Idempotente: se email_outbox já está em 'sent', retorna 200 silencioso
 */

import { createClient } from 'jsr:@supabase/supabase-js@2';
import { Resend } from 'npm:resend@3';
import { Liquid } from 'npm:liquidjs@10';

const supabase = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
);
const resend = new Resend(Deno.env.get('RESEND_API_KEY')!);
const liquid = new Liquid({ strictVariables: false });

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return new Response('method not allowed', { status: 405 });

  const body = await req.json().catch(() => null);
  if (!body?.enrollment_id || !body?.step_id || !body?.lead_id) {
    return new Response('missing fields', { status: 400 });
  }

  const { enrollment_id, step_id, lead_id } = body;

  try {
    // ── 1. Buscar o email_outbox entry ───────────────────────
    const { data: outbox, error: outboxErr } = await supabase
      .from('email_outbox')
      .select('*')
      .eq('ob_enrollment_id', enrollment_id)
      .eq('ob_step_id', step_id)
      .in('status', ['queued', 'sending'])
      .order('created_at', { ascending: false })
      .limit(1)
      .single();

    if (outboxErr || !outbox) {
      // Pode já estar em 'sent' (race condition entre dois pg_net calls)
      console.warn('email-push: outbox not found or already processed', enrollment_id, step_id);
      return new Response('already_processed', { status: 200 });
    }

    // ── 2. Lock otimista: queued → sending ───────────────────
    const { count } = await supabase
      .from('email_outbox')
      .update({ status: 'sending', updated_at: new Date().toISOString() })
      .eq('id', outbox.id)
      .eq('status', 'queued')  // apenas se ainda está em queued
      .select('id', { count: 'exact', head: true });

    if ((count ?? 0) === 0) {
      // Outro processo pegou o lock
      return new Response('locked_by_other', { status: 200 });
    }

    // ── 3. Buscar dados necessários ───────────────────────────
    const [enrollmentRes, stepRes, leadRes, senderRes] = await Promise.all([
      supabase.from('ob_enrollments').select('*, ob_campaigns(*)').eq('id', enrollment_id).single(),
      supabase.from('ob_steps').select('*, ob_email_templates(*)').eq('id', step_id).single(),
      supabase.from('ob_leads').select('*').eq('id', lead_id).single(),
      supabase.from('email_senders').select('*').eq('id', outbox.sender_id).single(),
    ]);

    const enrollment = enrollmentRes.data;
    const step       = stepRes.data;
    const lead       = leadRes.data;
    const sender     = senderRes.data;

    if (!enrollment || !step || !lead || !sender) {
      throw new Error('Missing required data: enrollment/step/lead/sender');
    }

    const template = step.ob_email_templates;
    if (!template) throw new Error(`Template not found for step ${step_id}`);

    // ── 4. Renderizar Liquid ──────────────────────────────────
    // Mesma sintaxe dos li_prompts do LinkedIn Engine
    const ctx = {
      firstName:  lead.first_name  ?? '',
      lastName:   lead.last_name   ?? '',
      company:    lead.company     ?? '',
      title:      lead.title       ?? '',
      senderName: sender.display_name ?? 'The Luby Team',
      ...lead.variables,   // variáveis customizadas (icebreaker, city, etc.)
    };

    const [subjectRendered, bodyRendered] = await Promise.all([
      liquid.parseAndRender(template.subject,   ctx),
      liquid.parseAndRender(template.body_html, ctx),
    ]);

    // ── 5. Enviar via Resend ──────────────────────────────────
    const messageId = outbox.message_id_header;
    const { data: sent, error: sendErr } = await resend.emails.send({
      from:     `${sender.display_name} <${sender.from_email}>`,
      to:       [lead.email],
      subject:  subjectRendered,
      html:     bodyRendered,
      reply_to: sender.reply_to_email,
      headers:  { 'Message-ID': messageId },
      tags:     [
        { name: 'enrollment_id', value: enrollment_id },
        { name: 'step_id',       value: step_id },
        { name: 'campaign_id',   value: enrollment.campaign_id },
      ],
    });

    if (sendErr || !sent?.id) {
      throw new Error(sendErr?.message ?? 'Resend returned no ID');
    }

    // ── 6. Atualizar email_outbox → sent ──────────────────────
    await supabase.from('email_outbox').update({
      status:           'sent',
      resend_email_id:  sent.id,
      subject_rendered: subjectRendered,
      body_rendered:    bodyRendered,
      sent_at:          new Date().toISOString(),
      updated_at:       new Date().toISOString(),
    }).eq('id', outbox.id);

    // ── 7. Gravar activity ────────────────────────────────────
    await supabase.from('ob_activities').insert({
      enrollment_id,
      lead_id,
      campaign_id:  enrollment.campaign_id,
      step_id,
      channel:      'email',
      event_type:   'email_sent',
      external_id:  sent.id,
      payload: {
        subject:    subjectRendered,
        from_email: sender.from_email,
        message_id: messageId,
        resend_id:  sent.id,
      },
    });

    // ── 8. Incrementar contador do sender ─────────────────────
    await supabase.rpc('ob_increment_email_count', { p_sender_id: outbox.sender_id });

    console.info(`email-push: OK — enrollment ${enrollment_id}, resend ${sent.id}`);
    return new Response(JSON.stringify({ ok: true, resend_id: sent.id }), {
      headers: { 'Content-Type': 'application/json' },
    });

  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error('email-push: ERROR —', msg);

    // Atualiza email_outbox para 'failed' (ob_tick vai retentear)
    await supabase.from('email_outbox').update({
      status:        'failed',
      error_message: msg,
      updated_at:    new Date().toISOString(),
    })
    .eq('ob_enrollment_id', enrollment_id)
    .eq('ob_step_id', step_id)
    .eq('status', 'sending');

    return new Response(JSON.stringify({ ok: false, error: msg }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    });
  }
});
