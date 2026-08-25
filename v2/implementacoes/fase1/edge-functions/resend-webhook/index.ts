// resend-webhook — eventos do Resend → email_outbox + ob_activities.
// Correções: verify SVIX HARD-FAIL (#2), complaint suprime (#10),
// status SEM downgrade por rank (#11). Registrar no Resend Dashboard.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Webhook } from "https://esm.sh/svix@1";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

// Rank de status: nunca rebaixar (#11). failed/queued baixos; terminais altos.
const RANK: Record<string, number> = {
  queued: 0, sending: 1, failed: 1, sent: 2, delivered: 3, opened: 4, clicked: 5,
  bounced_soft: 6, bounced_hard: 7, complained: 8, replied: 9,
};
const EVENT_ACTIVITY: Record<string, string> = {
  "email.delivered": "email_delivered", "email.opened": "email_opened",
  "email.clicked": "email_clicked", "email.bounced": "email_bounced",
  "email.complained": "email_complained",
};
const EVENT_STATUS: Record<string, string> = {
  "email.delivered": "delivered", "email.opened": "opened", "email.clicked": "clicked",
};
const TS_FIELD: Record<string, string> = {
  "email.delivered": "delivered_at", "email.opened": "opened_at",
  "email.clicked": "clicked_at", "email.bounced": "bounced_at",
};

function j(o: unknown, s = 200): Response {
  return new Response(typeof o === "string" ? o : JSON.stringify(o), {
    status: s, headers: { "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const raw = await req.text();

  // ── Verificação SVIX HARD-FAIL (#2) ──
  const secret = Deno.env.get("RESEND_WEBHOOK_SECRET");
  if (!secret) return j({ error: "RESEND_WEBHOOK_SECRET não configurado" }, 500);
  try {
    new Webhook(secret).verify(raw, {
      "svix-id": req.headers.get("svix-id") ?? "",
      "svix-timestamp": req.headers.get("svix-timestamp") ?? "",
      "svix-signature": req.headers.get("svix-signature") ?? "",
    });
  } catch {
    return j({ error: "invalid signature" }, 401);
  }

  const payload = JSON.parse(raw);
  const type: string = payload.type;
  const emailId: string | undefined = payload.data?.email_id;
  if (!emailId || !(type in EVENT_ACTIVITY)) return j({ ok: true, note: "ignored" });

  const { data: outbox } = await sb.from("email_outbox").select("*")
    .eq("resend_email_id", emailId).maybeSingle();
  if (!outbox) return j({ ok: true, note: "not_found" });

  const { data: enr } = await sb.from("ob_enrollments")
    .select("campaign_id, lead_id").eq("id", outbox.ob_enrollment_id).single();

  const isBounce = type === "email.bounced";
  const isComplaint = type === "email.complained";
  const bounceRaw = String(payload.data?.bounce?.type ?? payload.data?.bounce?.subType ?? "");
  const softBounce = isBounce && /transient|soft/i.test(bounceRaw); // resto (Permanent/Undetermined) = hard

  const newStatus = isBounce ? (softBounce ? "bounced_soft" : "bounced_hard")
    : isComplaint ? "complained"
    : EVENT_STATUS[type];

  // ── Update (sem downgrade #11) ──
  const upd: Record<string, unknown> = { updated_at: new Date().toISOString() };
  if (newStatus && (RANK[newStatus] ?? 0) > (RANK[outbox.status] ?? 0)) upd.status = newStatus;
  const tsField = TS_FIELD[type];
  if (tsField) upd[tsField] = new Date().toISOString();
  if (isBounce) upd.bounce_type = softBounce ? "soft" : "hard";
  await sb.from("email_outbox").update(upd).eq("id", outbox.id);

  // ── Activity ──
  const activityType = isBounce ? `email_bounced_${softBounce ? "soft" : "hard"}` : EVENT_ACTIVITY[type];
  await sb.from("ob_activities").insert({
    enrollment_id: outbox.ob_enrollment_id,
    lead_id: outbox.lead_id ?? enr?.lead_id,
    campaign_id: enr?.campaign_id,
    step_id: outbox.ob_step_id,
    channel: "email", event_type: activityType, external_id: emailId,
    payload: payload.data ?? {},
  });

  // ── Stop conditions ──
  if (isBounce && !softBounce) {
    await sb.rpc("ob_stop_on_bounce", {
      p_enrollment_id: outbox.ob_enrollment_id, p_bounce_type: "hard",
      p_bounce_code: payload.data?.bounce?.code ?? null,
    });
  }
  if (isComplaint) {
    // #10 — complaint SEMPRE suprime + para o enrollment
    await sb.rpc("ob_stop_on_complaint", {
      p_enrollment_id: outbox.ob_enrollment_id, p_reason: "resend_complaint",
    });
  }

  return j({ ok: true, type });
});
