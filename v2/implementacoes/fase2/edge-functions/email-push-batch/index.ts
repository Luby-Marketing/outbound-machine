// email-push-batch (v2) — DRAINER: envia até 100 linhas copy-ready do email_outbox numa ÚNICA
// requisição /emails/batch do Resend. Colapsa N envios de um tick em 1 request → fica sob os 10 req/s
// do Resend (destrava o 2k/dia). ESPELHA a renderização do email-push v17 byte-a-byte.
//
// Correlação preservada: o /emails/batch devolve os ids NA MESMA ORDEM do input → mapeamos por ÍNDICE
//   de volta p/ cada linha (email_outbox.resend_email_id). É por esse id que o resend-webhook casa o
//   evento (NÃO pelas tags). O Message-ID header (chave do match de resposta) vai por mensagem.
//
// Batch é ATÔMICO (1 msg inválida derruba as 100). Defesa: (1) PRÉ-VALIDA cada msg antes de montar o
//   lote (email válido, subject/body não vazios) e tira as ruins; (2) se o lote falhar mesmo assim,
//   FALLBACK 1-a-1 pra isolar a culpada e ainda entregar as boas.
//
// Idempotência: request-level (chave = ids do lote) + o guard de status queued→sending deduplica no banco.
// Auth: x-ob-secret fail-closed (igual email-push).
// dry:true  → monta o payload e RETORNA sem enviar NEM mutar (validação P1).
// outbox_ids:[...] → alvo explícito (teste manual, sem filtro de campanha).
// Sem outbox_ids (uso do cron ob_drain_email): RPC ob_batch_drain_candidates = linhas 'batching'
//   de campanha com ob_campaigns.batch_send=true e copy pronta. O token de envio JÁ foi reservado
//   pelo ob_tick (pacing/cap por sender inalterados) — aqui só se colapsa o HTTP.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Resend } from "https://esm.sh/resend@4";
import { Liquid } from "https://esm.sh/liquidjs@10";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const liquid = new Liquid({ strictVariables: false });
const UNSUB_URL = `${Deno.env.get("SUPABASE_URL")}/functions/v1/email-unsubscribe`;
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

const HTML_HINT = /<(?:p|br|div|a|ul|ol|li|table|h[1-6])(?:\s[^>]*)?\/?>/i;

function escapeHtml(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}
function textToHtml(s: string): string {
  return s.replace(/\r\n/g, "\n").split(/\n{2,}/)
    .map((p) => p.trim()).filter(Boolean)
    .map((p) => `<p style="margin:0 0 16px">${escapeHtml(p).replace(/\n/g, "<br>")}</p>`)
    .join("\n");
}
function htmlToText(s: string): string {
  return s
    .replace(/<\s*br\s*\/?>/gi, "\n")
    .replace(/<\/\s*(?:p|div|li|h[1-6]|tr)\s*>/gi, "\n\n")
    .replace(/<\s*li(?:\s[^>]*)?>/gi, "- ")
    .replace(/<[^>]+>/g, "")
    .replace(/&nbsp;/gi, " ").replace(/&lt;/gi, "<").replace(/&gt;/gi, ">")
    .replace(/&quot;/gi, '"').replace(/&#39;/gi, "'").replace(/&amp;/gi, "&")
    .replace(/\n{3,}/g, "\n\n").trim();
}
function signatureOf(sender: Record<string, unknown>): { html: string; text: string } {
  const name = String(sender.display_name ?? "").trim();
  const title = String(sender.signature_title ?? "").trim();
  if (!name) return { html: "", text: "" };
  const lines = title ? [name, title] : [name];
  return {
    html: `<p style="margin:24px 0 0">${lines.map(escapeHtml).join("<br>")}</p>`,
    text: `\n\n${lines.join("\n")}`,
  };
}
function isRetryable(err: unknown): boolean {
  if (!err) return false;
  const e = err as Record<string, unknown>;
  const code = Number(e.statusCode ?? e.status ?? 0);
  if (code === 429 || (code >= 500 && code <= 599)) return true;
  const txt = `${e.name ?? ""} ${e.message ?? ""}`.toLowerCase();
  return txt.includes("rate_limit") || txt.includes("rate limit") || txt.includes("too many") ||
         txt.includes("timeout") || txt.includes("econnreset") || txt.includes("socket");
}
async function unsubToken(enrollmentId: string): Promise<string | null> {
  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return null;
  const b64url = (s: string) => btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
  const key = await crypto.subtle.importKey(
    "raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"],
  );
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(enrollmentId));
  const sig = btoa(String.fromCharCode(...new Uint8Array(mac)))
    .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "").slice(0, 22);
  return `${b64url(enrollmentId)}.${sig}`;
}
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
const nowIso = () => new Date().toISOString();

// Monta a mensagem de UMA linha — ESPELHO do email-push v17.
async function buildMessage(outbox: any, lead: any, sender: any, campaignId: string, template: any | null) {
  const isAi = !!outbox.prompt_version;
  let subject: string, rawBody: string;
  if (isAi) {
    subject = String(outbox.subject_rendered ?? "").trim();
    rawBody = String(outbox.body_rendered ?? "").trim();
    if (!subject || !rawBody) throw new Error("ai copy ausente (subject/body vazio)");
  } else {
    if (!template) throw new Error("missing template");
    const ctx = {
      firstName: lead.first_name ?? "", lastName: lead.last_name ?? "",
      company: lead.company ?? "", title: lead.title ?? "",
      senderName: sender.display_name ?? "The Luby Team",
      ...(lead.variables ?? {}),
    };
    [subject, rawBody] = await Promise.all([
      liquid.parseAndRender(template.subject, ctx),
      liquid.parseAndRender(template.body_html, ctx),
    ]);
    subject = subject.trim();
    rawBody = rawBody.trim();
  }
  const alreadyHtml = HTML_HINT.test(rawBody);
  const bodyHtml = alreadyHtml ? rawBody : textToHtml(rawBody);
  const bodyText = alreadyHtml ? htmlToText(rawBody) : rawBody.replace(/\r\n/g, "\n").trim();
  const sig = isAi ? signatureOf(sender) : { html: "", text: "" };
  const html = `<div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;font-size:14px;line-height:1.6;color:#111">${bodyHtml}${sig.html}</div>`;
  const text = `${bodyText}${sig.text}`;

  const headers: Record<string, string> = {};
  if (outbox.message_id_header) headers["Message-ID"] = outbox.message_id_header;
  const tok = await unsubToken(String(outbox.ob_enrollment_id));
  if (tok) {
    headers["List-Unsubscribe"] = `<${UNSUB_URL}?t=${tok}>`;
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click";
  }
  const tags = [
    { name: "enrollment_id", value: String(outbox.ob_enrollment_id) },
    { name: "step_id", value: String(outbox.ob_step_id) },
    { name: "campaign_id", value: String(campaignId) },
  ];
  const msg: Record<string, unknown> = {
    from: `${sender.display_name} <${sender.from_email}>`,
    to: [lead.email], subject, html, text, headers, tags,
    _meta: { isAi, alreadyHtml, signed: !!sig.html, unsub: !!tok },
  };
  if (sender.reply_to_email) msg.replyTo = sender.reply_to_email;
  return msg;
}

async function markSent(outbox: any, lead: any, campaignId: string, resendId: string, msg: any, tries: number) {
  await sb.from("email_outbox").update({
    status: "sent", resend_email_id: resendId,
    subject_rendered: msg.subject, body_rendered: msg.html,
    sent_at: nowIso(), updated_at: nowIso(),
  }).eq("id", outbox.id);
  await sb.from("ob_activities").insert({
    enrollment_id: outbox.ob_enrollment_id, lead_id: lead.id, campaign_id: campaignId, step_id: outbox.ob_step_id,
    channel: "email", event_type: "email_sent", external_id: resendId,
    payload: { subject: msg.subject, from_email: (msg.from as string), message_id: outbox.message_id_header,
      resend_id: resendId, ai: msg._meta.isAi, prompt_version: outbox.prompt_version ?? null,
      body_was_html: msg._meta.alreadyHtml, signed: msg._meta.signed, tries, unsub_header: msg._meta.unsub, via: "batch" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return j({ error: "envios desabilitados: configure OB_PUSH_SECRET" }, 403);
  if (req.headers.get("x-ob-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const body = await req.json().catch(() => ({} as any));
  const dry = !!body.dry;
  const limit = Math.max(1, Math.min(100, Number(body.limit ?? 100)));
  const outboxIds: string[] | null = Array.isArray(body.outbox_ids) && body.outbox_ids.length ? body.outbox_ids : null;

  try {
    // ── seleção ──
    let rows: any[] = [];
    if (outboxIds) {
      const { data } = await sb.from("email_outbox").select("*").in("id", outboxIds);
      rows = data ?? [];
    } else {
      // elegível = 'batching' + campanha flagada + copy-ready. O filtro roda ANTES do limite (no SQL),
      // então 100 candidatos = 100 enviáveis (o v1 pegava 100 quaisquer e só depois filtrava).
      const { data: cand, error: cErr } = await sb.rpc("ob_batch_drain_candidates", { p_limit: limit });
      if (cErr) throw new Error(`ob_batch_drain_candidates: ${cErr.message}`);
      const candIds = (cand ?? []).map((r: any) => r.id);
      if (!candIds.length) return j({ ok: true, note: "nada elegivel", count: 0 });
      const { data } = await sb.from("email_outbox").select("*")
        .in("id", candIds).order("created_at", { ascending: true });
      rows = data ?? [];
    }
    if (!rows.length) return j({ ok: true, note: "nada elegivel", count: 0 });

    // ── bulk fetch (evita N+1) ──
    const uniq = (a: any[]) => [...new Set(a.filter(Boolean))];
    const [{ data: senders }, { data: leads }, { data: enrs }, { data: tmpls }] = await Promise.all([
      sb.from("email_senders").select("*").in("id", uniq(rows.map((r) => r.sender_id))),
      sb.from("ob_leads").select("*").in("id", uniq(rows.map((r) => r.lead_id))),
      sb.from("ob_enrollments").select("id,campaign_id,lead_id").in("id", uniq(rows.map((r) => r.ob_enrollment_id))),
      sb.from("ob_email_templates").select("*").in("id", uniq(rows.filter((r) => !r.prompt_version).map((r) => r.template_id))),
    ]);
    const sMap = new Map((senders ?? []).map((x: any) => [x.id, x]));
    const lMap = new Map((leads ?? []).map((x: any) => [x.id, x]));
    const eMap = new Map((enrs ?? []).map((x: any) => [x.id, x]));
    const tMap = new Map((tmpls ?? []).map((x: any) => [x.id, x]));

    // ── render + pré-validação (ORDEM preservada p/ mapear a resposta por índice) ──
    const built = await Promise.all(rows.map(async (row) => {
      try {
        const sender = sMap.get(row.sender_id);
        const lead = lMap.get(row.lead_id ?? row.lead_id);
        const enr = eMap.get(row.ob_enrollment_id);
        if (!sender || !lead || !enr) return { row, error: "missing sender/lead/enrollment" };
        const tmpl = row.prompt_version ? null : tMap.get(row.template_id);
        const msg = await buildMessage(row, lead, sender, enr.campaign_id, tmpl);
        if (!EMAIL_RE.test(String(lead.email ?? ""))) return { row, error: "email invalido" };
        if (!msg.subject || !msg.html) return { row, error: "subject/body vazio" };
        return { row, lead, campaignId: enr.campaign_id, msg };
      } catch (e) {
        return { row, error: e instanceof Error ? e.message : String(e) };
      }
    }));
    let valid = built.filter((b: any) => b.msg) as any[];
    const invalid = built.filter((b: any) => b.error).map((b: any) => ({ id: b.row.id, reason: b.error }));

    // ── DRY: retorna o payload montado, SEM enviar nem mutar ──
    if (dry) {
      return j({
        ok: true, dry: true, selected: rows.length, valid: valid.length, invalid_count: invalid.length, invalid,
        messages: valid.map((v) => ({
          outbox_id: v.row.id, status_atual: v.row.status, ai: v.msg._meta.isAi,
          from: v.msg.from, to: v.msg.to, subject: v.msg.subject,
          html_len: String(v.msg.html).length, text_len: String(v.msg.text).length,
          message_id: (v.msg.headers as any)["Message-ID"] ?? null,
          has_unsub: !!(v.msg.headers as any)["List-Unsubscribe"],
          reply_to: v.msg.replyTo ?? null,
          tags: (v.msg.tags as any[]).map((t) => `${t.name}=${String(t.value).slice(0, 8)}…`),
        })),
      });
    }

    if (!valid.length) return j({ ok: true, note: "nenhuma msg valida", invalid });

    // ── claim atômico: 'batching'/'queued' → 'sending', e só se envia o que o claim GANHOU.
    //    O .select() devolve as linhas realmente transicionadas ⇒ dois drains concorrentes (ou um
    //    drain competindo com o push per-send) não duplicam envio: quem perdeu a corrida sai da lista.
    const origStatus = new Map<string, string>(valid.map((v: any) => [v.row.id as string, v.row.status as string]));
    const { data: claimedRows, error: claimErr } = await sb.from("email_outbox")
      .update({ status: "sending", updated_at: nowIso() })
      .in("id", valid.map((v: any) => v.row.id))
      .in("status", ["batching", "queued"])
      .select("id");
    if (claimErr) throw new Error(`claim: ${claimErr.message}`);
    const claimedIds = new Set((claimedRows ?? []).map((r: any) => r.id));
    const lost = valid.length - claimedIds.size;
    valid = valid.filter((v: any) => claimedIds.has(v.row.id));
    if (!valid.length) return j({ ok: true, note: "nada claimado (linha ja saiu ou outro drain levou)", lost });
    const validIds = valid.map((v: any) => v.row.id);

    // devolve ao status de ORIGEM ('batching' p/ campanha em lote, 'queued' p/ alvo manual) — voltar
    // tudo p/ 'queued' faria o ob_tick reservar OUTRO token e contar o envio 2x no cap diário.
    const requeue = async (ids: string[], msg: string) => {
      const byStatus = new Map<string, string[]>();
      for (const id of ids) {
        const s = origStatus.get(id) ?? "queued";
        byStatus.set(s, [...(byStatus.get(s) ?? []), id]);
      }
      for (const [s, group] of byStatus) {
        await sb.from("email_outbox")
          .update({ status: s, error_message: msg.slice(0, 500), updated_at: nowIso() })
          .in("id", group).eq("status", "sending");
      }
    };

    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (!resendKey) throw new Error("RESEND_API_KEY não configurada");
    const resend = new Resend(resendKey);
    const payloads = valid.map((v) => {
      const { _meta, ...clean } = v.msg; // _meta não vai pro Resend
      return clean;
    });
    const idem = `batch:${[...validIds].sort().join(",")}`.slice(0, 240);

    let data: any = null, error: any = null;
    try {
      const r: any = await resend.batch.send(payloads, { idempotencyKey: idem });
      data = r?.data; error = r?.error;
    } catch (e) { error = e; }

    if (error) {
      if (isRetryable(error)) {
        const m = (error?.message ?? String(error)).toString();
        await requeue(validIds, `batch_transitorio: ${m}`);
        return j({ ok: false, retryable: true, note: "requeued_sem_gastar_tentativa", count: validIds.length }, 429);
      }
      // ── FALLBACK 1-a-1: batch atômico falhou por validação → isola a culpada, entrega as boas ──
      let sent = 0, failed = 0, requeued = 0;
      for (const v of valid) {
        const { _meta, ...clean } = v.msg;
        let ok = false, lastErr: any = null;
        for (let a = 1; a <= 2; a++) {
          const rr: any = await resend.emails.send(clean, { idempotencyKey: `${v.row.ob_enrollment_id}:${v.row.ob_step_id}` });
          if (!rr?.error && rr?.data?.id) { await markSent(v.row, v.lead, v.campaignId, rr.data.id, { ...clean, _meta }, a); ok = true; sent++; break; }
          lastErr = rr?.error ?? new Error("sem id"); if (!isRetryable(lastErr) || a === 2) break;
          await sleep(400 * a);
        }
        if (!ok) {
          if (isRetryable(lastErr)) { await requeue([v.row.id], "fallback_transitorio"); requeued++; }
          else { await sb.from("email_outbox").update({ status: "failed", error_message: `fallback: ${(lastErr?.message ?? lastErr)}`.slice(0, 500), updated_at: nowIso() }).eq("id", v.row.id).eq("status", "sending"); failed++; }
        }
      }
      return j({ ok: true, mode: "fallback_per_message", sent, failed, requeued, lost, invalid_count: invalid.length });
    }

    // ── sucesso: data.data = array de {id} NA MESMA ORDEM → mapeia por índice ──
    const ids: any[] = Array.isArray(data?.data) ? data.data : [];
    let sent = 0, orphan = 0;
    for (let i = 0; i < valid.length; i++) {
      const v = valid[i], rid = ids[i]?.id;
      if (!rid) { await requeue([v.row.id], `batch sem id no indice ${i}`); orphan++; continue; }
      await markSent(v.row, v.lead, v.campaignId, rid, v.msg, 1);
      sent++;
    }
    return j({ ok: true, mode: "batch", sent, orphan, lost, invalid_count: invalid.length });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error("email-push-batch error:", msg);
    return j({ ok: false, error: msg }, 500);
  }
});
