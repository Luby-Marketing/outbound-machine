// resend-webhook — eventos do Resend → email_outbox + ob_activities.
// verify SVIX HARD-FAIL (#2), complaint suprime (#10), status SEM downgrade (#11).
// v10: trata `email.failed` (o Resend desistiu) e `email.delivery_delayed`. Sem isso o outbox
//   ficava 'sent' para sempre e o ob_tick AVANÇAVA o enrollment como se o toque tivesse chegado.
// v11 (24/07): GRAVA `provider_message_id` — o Message-ID REAL que saiu no e-mail.
//   POR QUÊ: é por ele que a RESPOSTA é casada (o In-Reply-To do prospect aponta para ele).
//   O motor propõe um Message-ID com o token do enrollment, mas medimos que **o SES nem sempre
//   respeita**: em 23/07 substituiu por `<...@email.amazonses.com>`, em 24/07 preservou o nosso.
//   Comportamento inconsistente ⇒ o match por token falha de forma INTERMITENTE. Guardar o ID
//   que de fato saiu torna o match determinístico, independente desse capricho do provedor.
//   O valor já vinha de graça no payload — só não era salvo.
// v13 (27/07): FEED do outbound_events (FASE 2). Chama `ingest_outbound_event` para TODO evento
//   `email.*`, espelhando EXATAMENTE a normalização do worker n8n legado, então nosso lado e o
//   n8n COEXISTEM sem duplicar (mesmo `dedupe_key = 'resend:'+svix-id`; ON CONFLICT DO NOTHING).
//   `svix-id` é o `msg_...` da Svix, COMPARTILHADO entre endpoints do mesmo app ⇒ o mesmo evento
//   entregue ao endpoint do n8n e ao nosso carrega o MESMO svix-id ⇒ dedupe-safe.
//   Contrato copiado do n8n (medido em outbound_events): provider='resend', channel='email',
//   event_type = tipo sem `email.` (delivery_delayed→delayed), raw_event_type = tipo cru,
//   event_ts = created_at do TOPO, provider_event_id = svix-id, provider_message_id = data.email_id,
//   contact_email/email_to = data.to[0], campaign = null, payload = corpo inteiro.
//   BLINDADO em try/catch: falha no feed NUNCA pode regredir o status/bounce/complaint abaixo.
// v14 (28/07): ISOLAMENTO do WARM-UP. E-mails de warm-up (tag Resend `type=warmup` OU cujo
//   email_id está no warmup_log) são IGNORADOS aqui — não entram no outbound_events nem tocam o
//   email_outbox. Mantém as métricas das campanhas limpas do tráfego de aquecimento.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Webhook } from "https://esm.sh/svix@1";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const RANK: Record<string, number> = {
  queued: 0, sending: 1, failed: 1, sent: 2, delivered: 3, opened: 4, clicked: 5,
  bounced_soft: 6, bounced_hard: 7, complained: 8, replied: 9,
};
const EVENT_ACTIVITY: Record<string, string> = {
  "email.delivered": "email_delivered", "email.opened": "email_opened",
  "email.clicked": "email_clicked", "email.bounced": "email_bounced",
  "email.complained": "email_complained",
  "email.failed": "email_failed", "email.delivery_delayed": "email_delayed",
};
const EVENT_STATUS: Record<string, string> = {
  "email.delivered": "delivered", "email.opened": "opened", "email.clicked": "clicked",
};
const TS_FIELD: Record<string, string> = {
  "email.delivered": "delivered_at", "email.opened": "opened_at",
  "email.clicked": "clicked_at", "email.bounced": "bounced_at",
};
// v13: normalização IDÊNTICA ao n8n (fallback p/ o tipo cru, como o n8n fez com email.suppressed).
const OUTBOUND_EVENT_TYPE: Record<string, string> = {
  "email.sent": "sent", "email.delivered": "delivered", "email.delivery_delayed": "delayed",
  "email.opened": "opened", "email.clicked": "clicked", "email.bounced": "bounced",
  "email.received": "received", "email.complained": "complained", "email.failed": "failed",
};

function j(o: unknown, s = 200): Response {
  return new Response(typeof o === "string" ? o : JSON.stringify(o), {
    status: s, headers: { "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const raw = await req.text();

  const secret = Deno.env.get("RESEND_WEBHOOK_SECRET");
  if (!secret) return j({ error: "RESEND_WEBHOOK_SECRET não configurado" }, 500);
  const svixId = req.headers.get("svix-id") ?? "";
  try {
    new Webhook(secret).verify(raw, {
      "svix-id": svixId,
      "svix-timestamp": req.headers.get("svix-timestamp") ?? "",
      "svix-signature": req.headers.get("svix-signature") ?? "",
    });
  } catch {
    return j({ error: "invalid signature" }, 401);
  }

  const payload = JSON.parse(raw);
  const type: string = payload.type;
  const data = payload.data ?? {};
  const emailId: string | undefined = data.email_id;

  // --- v14: ISOLAMENTO do WARM-UP — pula e-mail de aquecimento (tag type=warmup OU email_id no
  //   warmup_log). A tag pega o email.sent (sem race); o warmup_log pega delivered/opened (após o
  //   log commitar). Sem isso o warm-up poluiria o outbound_events das campanhas.
  try {
    const tags = data.tags;
    let isWarmup = Array.isArray(tags) && tags.some((t: any) => t?.value === "warmup");
    if (!isWarmup && emailId) {
      const { data: wl } = await sb.from("warmup_log").select("id").eq("resend_email_id", emailId).limit(1).maybeSingle();
      isWarmup = !!wl;
    }
    if (isWarmup) return j({ ok: true, note: "warmup_skipped" });
  } catch (e) { console.error("resend-webhook warmup-skip:", String(e)); }

  // --- v13: FEED do outbound_events (analytics), ANTES de qualquer early-return, p/ TODO email.* ---
  // Nunca lança pra fora: um erro aqui não pode afetar o status/bounce/complaint abaixo.
  try {
    if (svixId && typeof type === "string" && type.startsWith("email.")) {
      const toArr = Array.isArray(data.to) ? data.to : (data.to ? [data.to] : []);
      const to0 = toArr[0] ?? null;
      await sb.rpc("ingest_outbound_event", {
        event: {
          provider: "resend", channel: "email",
          event_type: OUTBOUND_EVENT_TYPE[type] ?? type,
          raw_event_type: type,
          event_ts: payload.created_at ?? null,
          provider_event_id: svixId,
          provider_message_id: data.email_id ?? null,
          campaign: null,
          contact_email: to0, linkedin_url: null,
          email_from: data.from ?? null, email_to: to0,
          subject: data.subject ?? null,
          payload,
          dedupe_key: `resend:${svixId}`,
        },
      });
    }
  } catch (e) {
    console.error("ingest_outbound_event(resend) falhou (ignorado):", String(e));
  }

  if (!emailId || !(type in EVENT_ACTIVITY)) return j({ ok: true, note: "ignored" });

  const { data: outbox } = await sb.from("email_outbox").select("*")
    .eq("resend_email_id", emailId).maybeSingle();
  if (!outbox) return j({ ok: true, note: "not_found" });

  const { data: enr } = await sb.from("ob_enrollments")
    .select("campaign_id, lead_id").eq("id", outbox.ob_enrollment_id).single();

  const isBounce = type === "email.bounced";
  const isComplaint = type === "email.complained";
  const isFailed = type === "email.failed";
  const bounceRaw = String(payload.data?.bounce?.type ?? payload.data?.bounce?.subType ?? "");
  const softBounce = isBounce && /transient|soft/i.test(bounceRaw);

  const newStatus = isBounce ? (softBounce ? "bounced_soft" : "bounced_hard")
    : isComplaint ? "complained"
    : EVENT_STATUS[type];

  const upd: Record<string, unknown> = { updated_at: new Date().toISOString() };
  if (newStatus && (RANK[newStatus] ?? 0) > (RANK[outbox.status] ?? 0)) upd.status = newStatus;
  const tsField = TS_FIELD[type];
  if (tsField) upd[tsField] = new Date().toISOString();
  if (isBounce) upd.bounce_type = softBounce ? "soft" : "hard";
  // failed: não passa pelo RANK de propósito ('sent' tem rank maior e bloquearia a descida)
  if (isFailed) {
    upd.status = "failed";
    upd.error_message = String(payload.data?.failed?.reason ?? payload.data?.reason ?? "resend_failed").slice(0, 500);
  }
  // v11: o Message-ID que REALMENTE saiu — chave do match de resposta. Só grava se ainda
  // não tem (o 1º evento que chegar define; os seguintes trazem o mesmo valor).
  const providerMsgId = payload.data?.message_id ?? null;
  if (providerMsgId && !outbox.provider_message_id) upd.provider_message_id = providerMsgId;

  await sb.from("email_outbox").update(upd).eq("id", outbox.id);

  const activityType = isBounce ? `email_bounced_${softBounce ? "soft" : "hard"}` : EVENT_ACTIVITY[type];
  await sb.from("ob_activities").insert({
    enrollment_id: outbox.ob_enrollment_id,
    lead_id: outbox.lead_id ?? enr?.lead_id,
    campaign_id: enr?.campaign_id,
    step_id: outbox.ob_step_id,
    channel: "email", event_type: activityType, external_id: emailId,
    payload: payload.data ?? {},
  });

  if (isBounce && !softBounce) {
    await sb.rpc("ob_stop_on_bounce", {
      p_enrollment_id: outbox.ob_enrollment_id, p_bounce_type: "hard",
      p_bounce_code: payload.data?.bounce?.code ?? null,
    });
  }
  if (isComplaint) {
    await sb.rpc("ob_stop_on_complaint", {
      p_enrollment_id: outbox.ob_enrollment_id, p_reason: "resend_complaint",
    });
  }

  return j({ ok: true, type, provider_message_id_gravado: !!upd.provider_message_id });
});
