// v3/Unipile — unipile-push (step-aware): lookup / invite / message / withdraw por PASSO.
// lookup = read-only. invite/message/withdraw = travados ate LI_PUSH_SECRET. Bloco A: ob_activities quando ob_enrollment_id.
// v17: acao 'withdraw' — retira convite pendente (DELETE /users/invite/sent/{invitation_id}?account_id=), usado no timeout 30d.
// v18: withdraw falho -> 'li_withdraw_failed' (nao 'enrollment_error') pra nao poluir metrica.
// v20 (27/07): emite linkedin_invite_sent no outbound_events (ingest_outbound_event) ao enviar convite —
//   nenhum webhook cobre isso (a Unipile nao avisa envio de convite). try/catch: nunca quebra o envio.
// v22 (11/08): CLASSIFICA erro de envio (invite/message) em transiente x permanente, em vez de somar
//   sempre 1 attempt (o backstop de 6 do ob_tick matava o lead num throttle temporario do LinkedIn):
//     permanente (cannot_invite_attendee / already_invited) -> attempts=6 (falha rapido, sem gastar 6 retries/budget)
//     transiente  (cannot_resend_yet / disconnected / 429 / 5xx) -> attempts+1 + BACKOFF de 2h no enrollment
//                  (atravessa o limite temporario em ~12h em vez de re-tentar a cada 5min e morrer em 30min)
//     desconhecido -> attempts+1 (comportamento antigo).
//   So mexe nos ramos de FALHA; sucesso inalterado. Simetrico ao email-push v14 (backoff 429/5xx).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

function apiBase(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d + "/api/v1";
}
function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
function identFromUrl(url?: string | null): string | null {
  if (!url) return null;
  const m = String(url).match(/\/in\/([^/?#]+)/i);
  return m ? decodeURIComponent(m[1]) : null;
}
// v22/v23: classifica o erro de envio do LinkedIn. `data.type` vem como "errors/<tipo>".
// v23 (12/08): no_connection_with_recipient / not_first_degree -> PERMANENTE (mensagem p/ nao-conexao / 2o grau
//   nunca vai; falha rapido em vez de gastar 6 retries). Achado no 1o uso real da analise de perfil.
function classifyLiError(status: number, data: any): "transient" | "permanent" | "unknown" {
  const type = String(data?.type ?? "").toLowerCase();
  if (type.includes("cannot_invite_attendee") || type.includes("already_invited")
      || type.includes("no_connection") || type.includes("not_first_degree")) return "permanent";
  if (type.includes("cannot_resend_yet") || type.includes("disconnected")
      || status === 429 || status >= 500) return "transient";
  return "unknown";
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
  const B = apiBase();
  const H: Record<string, string> = { "X-API-KEY": key, accept: "application/json" };

  const body = await req.json().catch(() => ({} as any));
  const action = body.action as string | undefined;

  if (action === "invite" || action === "message" || action === "withdraw") {
    const secret = Deno.env.get("LI_PUSH_SECRET");
    if (!secret) return j({ error: "envios desabilitados: configure LI_PUSH_SECRET" }, 403);
    if (req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);
  }

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  let row: any = null;
  if (body.outbox_id) {
    const { data } = await sb.from("li_outbox").select("*").eq("id", body.outbox_id).maybeSingle();
    if (!data) return j({ error: "outbox_id nao encontrado" }, 404);
    row = data;
  }
  const accountId = body.account_id ?? row?.unipile_account_id;
  if (!accountId) return j({ error: "sem account_id" }, 400);
  const stepNo = Number(body.step_no ?? row?.current_step ?? 1);

  async function logOb(act: string, ok: boolean, extId: string | null): Promise<void> {
    if (!body.ob_enrollment_id) return;
    try {
      const { data: enr } = await sb.from("ob_enrollments").select("campaign_id, lead_id").eq("id", body.ob_enrollment_id).maybeSingle();
      const map: Record<string, string> = { lookup: "li_lookup_done", invite: "li_invite_sent", message: "li_message_sent", withdraw: "li_invite_withdrawn" };
      await sb.from("ob_activities").insert({
        enrollment_id: body.ob_enrollment_id,
        lead_id: body.lead_id ?? enr?.lead_id ?? null,
        campaign_id: enr?.campaign_id ?? null,
        step_id: body.ob_step_id ?? null,
        channel: "linkedin",
        event_type: ok ? (map[act] ?? `li_${act}_done`) : (act === "withdraw" ? "li_withdraw_failed" : "enrollment_error"),
        external_id: extId,
        payload: { action: act, ok, account: accountId },
      });
    } catch (e) { console.error("logOb:", String(e)); }
  }

  async function getStep(): Promise<any> {
    if (!row) return null;
    const { data } = await sb.from("li_outbox_steps").select("*").eq("outbox_id", row.id).eq("step_no", stepNo).maybeSingle();
    return data ?? null;
  }

  // v22: aplica a politica de attempts/backoff por classe de erro (so no caminho de FALHA)
  async function applyFailurePolicy(kind: string, status: number, data: any): Promise<string> {
    const cls = classifyLiError(status, data);
    const newAttempts = cls === "permanent" ? 6 : (row.attempts ?? 0) + 1;
    await sb.from("li_outbox").update({ error_reason: `${kind} ${status} [${cls}]`, attempts: newAttempts, locked_at: null }).eq("id", row.id);
    if (cls === "transient" && body.ob_enrollment_id) {
      await sb.from("ob_enrollments").update({ next_run_at: new Date(Date.now() + 2 * 3600 * 1000).toISOString() }).eq("id", body.ob_enrollment_id);
    }
    return cls;
  }

  try {
    if (action === "lookup") {
      const identifier = body.identifier ?? row?.provider_id ?? row?.public_identifier ?? identFromUrl(row?.linkedin_url) ?? identFromUrl(body.linkedin_url);
      if (!identifier) return j({ error: "sem identifier p/ lookup" }, 400);
      const r = await fetch(`${B}/users/${encodeURIComponent(identifier)}?account_id=${encodeURIComponent(accountId)}&notify=false`, { headers: H });
      const data: any = await r.json().catch(() => null);
      if (row && data) {
        await sb.from("li_outbox").update({
          provider_id: data.provider_id ?? row.provider_id,
          public_identifier: data.public_identifier ?? row.public_identifier,
          network_distance: data.network_distance ?? row.network_distance,
          prompt_inputs: { ...((row.prompt_inputs as any) ?? {}), person: data },
          locked_at: null,
        }).eq("id", row.id);
      }
      await logOb("lookup", r.ok, data?.provider_id ?? null);
      return j({ ok: r.ok, status: r.status, provider_id: data?.provider_id, network_distance: data?.network_distance, public_identifier: data?.public_identifier });
    }

    if (action === "invite") {
      const step = await getStep();
      if (step?.status === "sent" || row?.connection_sent_at) return j({ ok: true, skipped: "already_invited" });
      const providerId = body.provider_id ?? row?.provider_id;
      const note = body.note ?? step?.body_text ?? row?.connection_note ?? "";
      if (!providerId) return j({ error: "sem provider_id p/ convite" }, 400);
      const r = await fetch(`${B}/users/invite`, { method: "POST", headers: { ...H, "Content-Type": "application/json" }, body: JSON.stringify({ account_id: accountId, provider_id: providerId, message: (note && note.length ? note : undefined) }) });
      const data: any = await r.json().catch(() => null);
      const nowIso = new Date().toISOString();
      if (row) {
        if (r.ok) {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: "invite", status: "sent", sent_at: nowIso, unipile_invite_id: data?.invitation_id ?? null, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await sb.from("li_outbox").update({ status: "li_running", connection_sent_at: nowIso, unipile_invite_id: data?.invitation_id ?? null, provider_id: providerId, current_step: stepNo + 1, locked_at: null, updated_at: nowIso }).eq("id", row.id);
          // v20: outbound_events — invite_sent (nenhum webhook cobre; so o motor sabe do envio)
          try {
            await sb.rpc("ingest_outbound_event", { event: {
              provider: "unipile", channel: "linkedin",
              event_type: "linkedin_invite_sent", raw_event_type: "invite_sent",
              event_ts: nowIso,
              provider_event_id: data?.invitation_id ?? null,
              provider_message_id: data?.invitation_id ?? null,
              campaign: null, contact_email: "",
              linkedin_url: row.linkedin_url ?? null,
              email_from: null, email_to: null, subject: null,
              payload: { source: "unipile-push", event: "invite_sent", account_id: accountId, provider_id: providerId, invitation_id: data?.invitation_id ?? null, outbox_id: row.id },
              dedupe_key: "unipile:invite_sent:" + (data?.invitation_id ?? (accountId + ":" + providerId)),
            }});
          } catch (e) { console.error("ingest invite_sent:", String(e)); }
        } else {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: "invite", status: "failed", error_reason: `invite ${r.status}: ${JSON.stringify(data).slice(0, 300)}`, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await applyFailurePolicy("invite", r.status, data);
        }
      }
      await logOb("invite", r.ok, data?.invitation_id ?? null);
      return j({ ok: r.ok, status: r.status, invitation_id: data?.invitation_id ?? null, raw: data });
    }

    if (action === "message") {
      const step = await getStep();
      if (step?.status === "sent") return j({ ok: true, skipped: "already_sent_step" });
      const providerId = body.provider_id ?? row?.provider_id;
      const text = body.text ?? step?.body_text ?? row?.first_message;
      if (!providerId || !text) return j({ error: "sem provider_id/text" }, 400);
      const isInmail = body.inmail === true;
      let apiKind: string | null = null;
      if (isInmail) {
        const { data: snd } = await sb.from("li_senders").select("feature").eq("unipile_account_id", accountId).maybeSingle();
        apiKind = snd?.feature === "sales_navigator" ? "sales_navigator" : "recruiter";
      }
      const form = new FormData();
      form.append("account_id", accountId);
      form.append("attendees_ids", providerId);
      form.append("text", text);
      if (isInmail) { form.append("linkedin[inmail]", "true"); if (apiKind) form.append("linkedin[api]", apiKind); }
      const r = await fetch(`${B}/chats`, { method: "POST", headers: H, body: form });
      const data: any = await r.json().catch(() => null);
      const chatId = data?.chat_id ?? data?.id ?? null;
      const nowIso = new Date().toISOString();
      if (row) {
        if (r.ok) {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: isInmail ? "inmail" : "message", status: "sent", sent_at: nowIso, unipile_message_id: data?.message_id ?? null, unipile_chat_id: chatId, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await sb.from("li_outbox").update({ status: "li_running", unipile_chat_id: chatId ?? row.unipile_chat_id, msg1_sent_at: row.msg1_sent_at ?? nowIso, current_step: stepNo + 1, locked_at: null, updated_at: nowIso }).eq("id", row.id);
        } else {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: isInmail ? "inmail" : "message", status: "failed", error_reason: `message ${r.status}: ${JSON.stringify(data).slice(0, 300)}`, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await applyFailurePolicy(isInmail ? "inmail" : "message", r.status, data);
        }
      }
      await logOb("message", r.ok, (data?.message_id ?? chatId) ?? null);
      return j({ ok: r.ok, status: r.status, chat_id: chatId, raw: data });
    }

    if (action === "withdraw") {
      const invitationId = body.invitation_id ?? row?.unipile_invite_id;
      if (!invitationId) return j({ error: "sem invitation_id p/ withdraw" }, 400);
      const r = await fetch(`${B}/users/invite/sent/${encodeURIComponent(invitationId)}?account_id=${encodeURIComponent(accountId)}`, { method: "DELETE", headers: H });
      const data: any = await r.json().catch(() => null);
      const nowIso = new Date().toISOString();
      if (row) {
        await sb.from("li_outbox").update({ error_reason: r.ok ? "invite_withdrawn_stale_30d" : `withdraw ${r.status}`, locked_at: null, updated_at: nowIso }).eq("id", row.id);
      }
      await logOb("withdraw", r.ok, invitationId);
      return j({ ok: r.ok, status: r.status, raw: data });
    }

    return j({ error: "unknown action", actions: ["lookup", "invite", "message", "withdraw"] }, 400);
  } catch (e) {
    if (row) await sb.from("li_outbox").update({ error_reason: String(e), attempts: (row.attempts ?? 0) + 1, locked_at: null }).eq("id", row.id);
    return j({ error: String(e) }, 500);
  }
});
