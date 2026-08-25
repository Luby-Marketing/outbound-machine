// email-push — envia 1 e-mail do email_outbox (fire-and-confirm).
// Auth: x-ob-secret fail-closed (#1). Idempotency key no Resend (#9). NÃO incrementa
// contador (a reserva de cap é atômica no ob_tick, #8).
// v12 (Fase 2d): suporta copy por IA — se email_outbox.prompt_version está setado, a copy já foi
//   gerada pelo gen-email-copy → envia subject_rendered/body_rendered COMO ESTÁ (não re-renderiza Liquid).
//   Sem prompt_version = e-mail template (Liquid), caminho da Fase 1 INALTERADO.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Resend } from "https://esm.sh/resend@4";
import { Liquid } from "https://esm.sh/liquidjs@10";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const liquid = new Liquid({ strictVariables: false });

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);

  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return j({ error: "envios desabilitados: configure OB_PUSH_SECRET" }, 403);
  if (req.headers.get("x-ob-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const body = await req.json().catch(() => null);
  if (!body?.enrollment_id || !body?.step_id) return j({ error: "missing fields" }, 400);
  const { enrollment_id, step_id } = body;

  try {
    const { data: outbox } = await sb.from("email_outbox").select("*")
      .eq("ob_enrollment_id", enrollment_id).eq("ob_step_id", step_id)
      .in("status", ["queued", "sending"])
      .order("created_at", { ascending: false }).limit(1).maybeSingle();
    if (!outbox) return j({ ok: true, note: "already_processed" });

    await sb.from("email_outbox").update({ status: "sending", updated_at: new Date().toISOString() })
      .eq("id", outbox.id).eq("status", "queued");

    const isAi = !!outbox.prompt_version;

    const [{ data: enr }, { data: lead }, { data: sender }] = await Promise.all([
      sb.from("ob_enrollments").select("campaign_id").eq("id", enrollment_id).single(),
      sb.from("ob_leads").select("*").eq("id", outbox.lead_id ?? body.lead_id).single(),
      sb.from("email_senders").select("*").eq("id", outbox.sender_id).single(),
    ]);
    if (!enr || !lead || !sender) throw new Error("missing enrollment/lead/sender");

    let subject: string, html: string;
    if (isAi) {
      // copy já gerada pelo gen-email-copy → envia como está (não re-renderiza)
      subject = String(outbox.subject_rendered ?? "").trim();
      html = String(outbox.body_rendered ?? "").trim();
      if (!subject || !html) throw new Error("ai copy ausente (subject/body vazio)");
    } else {
      const { data: template } = await sb.from("ob_email_templates").select("*").eq("id", outbox.template_id).single();
      if (!template) throw new Error("missing template");
      const ctx = {
        firstName: lead.first_name ?? "", lastName: lead.last_name ?? "",
        company: lead.company ?? "", title: lead.title ?? "",
        senderName: sender.display_name ?? "The Luby Team",
        ...(lead.variables ?? {}),
      };
      [subject, html] = await Promise.all([
        liquid.parseAndRender(template.subject, ctx),
        liquid.parseAndRender(template.body_html, ctx),
      ]);
    }

    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (!resendKey) throw new Error("RESEND_API_KEY não configurada");
    const resend = new Resend(resendKey);

    const { data: sent, error: sendErr } = await resend.emails.send({
      from: `${sender.display_name} <${sender.from_email}>`,
      to: [lead.email],
      subject,
      html,
      replyTo: sender.reply_to_email,
      headers: { "Message-ID": outbox.message_id_header },
      tags: [
        { name: "enrollment_id", value: String(enrollment_id) },
        { name: "step_id", value: String(step_id) },
        { name: "campaign_id", value: String(enr.campaign_id) },
      ],
    }, { idempotencyKey: `${enrollment_id}:${step_id}` });

    if (sendErr || !sent?.id) throw new Error(sendErr?.message ?? "Resend returned no id");

    await sb.from("email_outbox").update({
      status: "sent", resend_email_id: sent.id,
      subject_rendered: subject, body_rendered: html,
      sent_at: new Date().toISOString(), updated_at: new Date().toISOString(),
    }).eq("id", outbox.id);

    await sb.from("ob_activities").insert({
      enrollment_id, lead_id: lead.id, campaign_id: enr.campaign_id, step_id,
      channel: "email", event_type: "email_sent", external_id: sent.id,
      payload: { subject, from_email: sender.from_email, message_id: outbox.message_id_header,
        resend_id: sent.id, ai: isAi, prompt_version: outbox.prompt_version ?? null },
    });

    return j({ ok: true, resend_id: sent.id, ai: isAi });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error("email-push error:", msg);
    await sb.from("email_outbox").update({ status: "failed", error_message: msg, updated_at: new Date().toISOString() })
      .eq("ob_enrollment_id", enrollment_id).eq("ob_step_id", step_id)
      .eq("status", "sending").is("resend_email_id", null);
    return j({ ok: false, error: msg }, 500);
  }
});
