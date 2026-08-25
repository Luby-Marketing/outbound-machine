// email-inbound — recebe a RESPOSTA do prospect por WEBHOOK (Resend Receiving) em vez de IMAP.
//
// POR QUE SUBSTITUIR O POLLER: o `email-reply-check` varre TODAS as caixas numa única invocação
// (24 caixas/~23s, orçamento 115s). NÃO ESCALA: com 40-70 caixas não fecha, a resposta demora
// a ser vista e o motor segue mandando follow-up para quem JÁ RESPONDEU. O webhook é push.
//
// ORDEM DE MATCH: 1) Message-ID do provedor no In-Reply-To/References (determinístico)
//                 2) fallback por endereço (RPC compartilhada, acha até enrollment terminado)
//
// FIX v9: busca corpo+headers na Received Emails API (o webhook só traz metadados).
// FIX v10: extrai In-Reply-To/References do MESMO fetch p/ religar o match por Message-ID.
// FIX v11: grava prompt_version na messages_received.
// v12: forward_to aceita MÚLTIPLOS endereços (split por ,/;).
// v13: OB_INBOUND_FALLBACK_TO ganha default karime.kumagai@luby.com.br.
// v14 (28/07): RAMO WARM-UP. Se o e-mail é de warm-up (header X-Warmup OU remetente é uma caixa
//   do warmup_mailboxes), CURTO-CIRCUITA a campanha (não casa enrollment, não stop-on-reply, não
//   grava messages_received, NÃO reencaminha pra humano) e, com ~80%, AUTO-RESPONDE de volta
//   (thread real, In-Reply-To, header X-Warmup-Depth cap 3). Loga em warmup_log. Tag Resend
//   `type=warmup` p/ o resend-webhook ignorar nas métricas. Isolamento total do motor.
// v16 (11/08): NOTIFICAÇÃO DISCORD na 1ª resposta de e-mail (espelha o unipile-webhook do LinkedIn).
//   Mercado por CAMPANHA (ob_campaigns.timezone: America/Sao_Paulo->br, senão us). Webhook+template
//   por mercado em li_market_config (discord_webhook_url reusado; discord_template_email próprio;
//   fallback env DISCORD_WEBHOOK_URL_<MARKET>). Só posta no MATCH + 1ª resposta do enrollment
//   (evita spam a cada follow-up). Best-effort: falha no Discord não quebra o webhook.
// v17 (20/08): NOTIFICACAO DISCORD SEM HTML. O {senderText} (nosso e-mail) ia CRU do
//   email_outbox.body_rendered, entao a notificacao mostrava a tag <div style=...> inteira. Agora passa
//   pelo clean(). O clean() virou de verdade: mata script/style/comentario, converte <br>/</p>/</div>/<li>
//   em quebra de linha, decodifica entidades (&nbsp; &amp; &#39; ...) e so mexe na string se ela parecer
//   HTML (corpo em texto puro com "<fulano@empresa.com>" nao perde o endereco).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Resend } from "https://esm.sh/resend@4";
import { Webhook } from "https://esm.sh/svix@1";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

// template padrão do Discord p/ e-mail (usado se li_market_config.discord_template_email estiver vazio)
const DEFAULT_EMAIL_TPL = "📧 **Nova RESPOSTA de e-mail** — {who}\nCampanha: {campaign}\nRemetente (nosso): {sender}\nDe: {email}\nEmpresa: {company}\nAssunto: {subject}\n\n💬 Resposta:\n{text}\n\n📤 E-mail que enviamos:\n{senderText}";

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}
// entidades HTML mais comuns em corpo de e-mail (o runtime do edge nao tem DOMParser)
const HTML_ENTITIES: Record<string, string> = {
  amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", ensp: " ", emsp: " ", thinsp: " ",
  hellip: "…", mdash: "—", ndash: "–", lsquo: "‘", rsquo: "’", ldquo: "“", rdquo: "”",
  bull: "•", middot: "·", copy: "©", reg: "®", trade: "™", euro: "€", pound: "£", deg: "°",
};
function decodeEntities(s: string): string {
  return String(s ?? "")
    .replace(/&#x([0-9a-f]+);/gi, (_m: string, h: string) => { try { return String.fromCodePoint(parseInt(h, 16)); } catch { return _m; } })
    .replace(/&#(\d+);/g, (_m: string, n: string) => { try { return String.fromCodePoint(parseInt(n, 10)); } catch { return _m; } })
    .replace(/&([a-z]+);/gi, (_m: string, k: string) => HTML_ENTITIES[k.toLowerCase()] ?? _m);
}
// HTML -> texto legivel: mata script/style/comentario, converte as quebras estruturais em \n e tira as tags.
function htmlToText(s: string): string {
  return String(s ?? "")
    .replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/<!\[CDATA\[[\s\S]*?\]\]>/g, " ")
    .replace(/<(script|style|head|title)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, " ")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|li|tr|table|h[1-6]|blockquote|section|article|ul|ol|pre)\s*>/gi, "\n")
    .replace(/<(hr|li|tr)\b[^>]*>/gi, "\n")
    .replace(/<[^>]+>/g, " ");
}
// texto limpo p/ Discord / inbox: sem tag, sem entidade, sem espaco e linha sobrando.
// so conta como HTML se tiver TAG DE VERDADE — "<fulano@empresa.com>" num texto puro nao e tag
const HTML_TAG_RE = /<\/?(?:p|br|div|span|a|img|table|tbody|tr|td|th|ul|ol|li|h[1-6]|b|i|u|em|strong|font|style|script|head|body|html|meta|blockquote|pre|hr|section|article|center|small|sup|sub|title)\b[^>]*>/i;
function clean(s: string, max = 2000): string {
  const raw = String(s ?? "");
  const body = HTML_TAG_RE.test(raw) ? htmlToText(raw) : raw;
  return decodeEntities(body)
    .replace(/\r/g, "")
    .split("\n").map((l: string) => l.replace(/\s+/g, " ").trim()).join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim()
    .slice(0, max);
}
function escapeHtml(s: string): string {
  return String(s ?? "").replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}
// header case-insensitive; aceita headers como objeto {nome:valor} OU array [{name,value}]
function headerVal(headers: any, name: string): string {
  if (!headers) return "";
  const want = name.toLowerCase();
  if (Array.isArray(headers)) {
    const hit = headers.find((x: any) => String(x?.name ?? "").toLowerCase() === want);
    return hit ? String(hit.value ?? "") : "";
  }
  if (typeof headers === "object") {
    const key = Object.keys(headers).find((k) => k.toLowerCase() === want);
    return key ? String((headers as any)[key] ?? "") : "";
  }
  return "";
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const raw = await req.text();

  const secrets = [
    Deno.env.get("RESEND_INBOUND_SECRET"),
    Deno.env.get("RESEND_WEBHOOK_SECRET"),
  ].filter(Boolean) as string[];
  if (secrets.length === 0) return j({ error: "nenhum signing secret configurado" }, 500);
  const svixHeaders = {
    "svix-id": req.headers.get("svix-id") ?? "",
    "svix-timestamp": req.headers.get("svix-timestamp") ?? "",
    "svix-signature": req.headers.get("svix-signature") ?? "",
  };
  let verified = false;
  for (const s of secrets) {
    try { new Webhook(s).verify(raw, svixHeaders); verified = true; break; } catch { /* próximo */ }
  }
  if (!verified) return j({ error: "invalid signature" }, 401);

  const payload = JSON.parse(raw);
  if (payload.type !== "email.received") return j({ ok: true, note: "ignored", type: payload.type });

  const d = payload.data ?? {};
  const fromAddr = String(d.from?.address ?? d.from ?? "").toLowerCase().replace(/.*<|>.*/g, "").trim();
  const toList: string[] = Array.isArray(d.to) ? d.to.map((x: any) => String(x?.address ?? x).toLowerCase()) : [];
  const boxEmail = toList[0] ?? "";
  const subject = String(d.subject ?? "");
  let text = String(d.text ?? "");
  let html = String(d.html ?? "");
  const msgId = String(d.message_id ?? d.email_id ?? crypto.randomUUID());
  let inReplyTo = String(d.in_reply_to ?? "");
  let references = String(d.references ?? "");

  // ── 0) BUSCA CORPO + HEADERS (o webhook só traz metadados) ──
  let fetchedHeaders: any = null;
  const resendApiKey = Deno.env.get("RESEND_API_KEY");
  if (d.email_id && resendApiKey && ((!text && !html) || !inReplyTo)) {
    try {
      const rr = await fetch(`https://api.resend.com/emails/receiving/${d.email_id}`, {
        headers: { Authorization: `Bearer ${resendApiKey}` },
      });
      if (rr.ok) {
        const full = await rr.json();
        fetchedHeaders = full?.headers ?? null;
        if (!text) text = String(full?.text ?? "");
        if (!html) html = String(full?.html ?? "");
        if (!inReplyTo) inReplyTo = headerVal(full?.headers, "in-reply-to");
        if (!references) references = headerVal(full?.headers, "references");
      } else {
        console.error("email-inbound fetch body:", rr.status, await rr.text().catch(() => ""));
      }
    } catch (e) { console.error("email-inbound fetch body:", String(e)); }
  }

  // ── v14) RAMO WARM-UP — isolado do motor. Detecta por header X-Warmup OU remetente ser caixa do pool.
  //   NÃO toca em campanha (match/stop/inbox/forward). Só decide auto-responder (thread real).
  let isWarmup = !!headerVal(fetchedHeaders, "x-warmup");
  if (!isWarmup && fromAddr) {
    const { data: wmFrom } = await sb.from("warmup_mailboxes")
      .select("id").eq("address", fromAddr).eq("enabled", true).maybeSingle();
    isWarmup = !!wmFrom;
  }
  if (isWarmup) {
    let replied = false;
    try {
      const depth = parseInt(headerVal(fetchedHeaders, "x-warmup-depth") || "1", 10) || 1;
      const wid = headerVal(fetchedHeaders, "x-warmup-id") || crypto.randomUUID();
      const MAX_DEPTH = 3;
      // só responde se a NOSSA caixa (destino) está habilitada p/ warm-up e pode enviar
      const { data: box } = await sb.from("warmup_mailboxes")
        .select("enabled, can_send").eq("address", boxEmail).maybeSingle();
      const canReply = !!box?.enabled && box?.can_send !== false && depth < MAX_DEPTH
        && Math.random() < 0.8 && !!fromAddr && !!resendApiKey;
      if (canReply) {
        const { data: tpls } = await sb.from("warmup_templates")
          .select("body").eq("kind", "reply").eq("enabled", true);
        const body = (tpls && tpls.length) ? tpls[Math.floor(Math.random() * tpls.length)].body : "Ok, obrigado!";
        const reSubject = /^re:/i.test(subject) ? subject : `Re: ${subject || "(sem assunto)"}`;
        const refs = `${references} ${msgId}`.trim();
        const resend = new Resend(resendApiKey);
        const { data: sent, error } = await resend.emails.send({
          from: boxEmail, to: [fromAddr], subject: reSubject, text: body,
          headers: {
            "X-Warmup": "1", "X-Warmup-Id": wid, "X-Warmup-Depth": String(depth + 1),
            "In-Reply-To": msgId, "References": refs,
          },
          tags: [{ name: "type", value: "warmup" }],
        });
        if (error) {
          await sb.from("warmup_log").insert({ warmup_id: wid, from_addr: boxEmail, to_addr: fromAddr,
            direction: "reply", status: "failed", error: String(error.message ?? error) });
        } else {
          replied = true;
          await sb.from("warmup_log").insert({ warmup_id: wid, from_addr: boxEmail, to_addr: fromAddr,
            direction: "reply", status: "sent", resend_email_id: sent?.id ?? null });
        }
      }
    } catch (e) { console.error("email-inbound warmup:", String(e)); }
    return j({ ok: true, warmup: true, replied, box: boxEmail });
  }

  // ── 1) MATCH ──────────────────────────────────────────────────────
  let enrollmentId: string | null = null;
  let method = "webhook_message_id";
  const refHay = `${inReplyTo} ${references}`.trim();
  if (refHay) {
    const { data: mt } = await sb.rpc("ob_match_reply_by_message_id", { p_message_id: refHay });
    enrollmentId = (mt as string) ?? null;
  }
  if (!enrollmentId && fromAddr) {
    const { data: mt } = await sb.rpc("ob_match_reply_enrollment", { p_email: fromAddr });
    enrollmentId = (mt as string) ?? null;
    method = "webhook_from_fallback";
  }
  console.log("email-inbound match:", JSON.stringify({
    box: boxEmail, from: fromAddr, metodo: enrollmentId ? method : null,
    in_reply_to: inReplyTo.slice(0, 120),
  }));

  let stopped = false;
  if (enrollmentId) {
    // ── 2) PARA A SEQUÊNCIA ──
    const { data: st } = await sb.rpc("ob_stop_on_reply", {
      p_enrollment_id: enrollmentId, p_reply_snippet: subject.slice(0, 200), p_detection_method: method,
    });
    stopped = !!st;

    // ── 3) REGISTRA NO INBOX (+ 3b: NOTIFICA DISCORD na 1ª resposta, por mercado) ──
    try {
      const { data: enr } = await sb.from("ob_enrollments")
        .select("id, lead_id, campaign_id, assigned_email_sender_id").eq("id", enrollmentId).maybeSingle();
      if (enr) {
        const { data: lead } = await sb.from("ob_leads")
          .select("id, first_name, last_name, email, company, linkedin_url, people_id")
          .eq("id", enr.lead_id).maybeSingle();
        let campaignName: string | null = null;
        let market = "us"; // mercado por CAMPANHA via timezone (America/Sao_Paulo -> br; senão us)
        if (enr.campaign_id) {
          const { data: oc } = await sb.from("ob_campaigns").select("name, timezone").eq("id", enr.campaign_id).maybeSingle();
          campaignName = oc?.name ?? null;
          const tz = String(oc?.timezone ?? "").toLowerCase();
          if (/sao_paulo|fortaleza|recife|bahia|manaus|brazil/.test(tz)) market = "br";
        }
        const { data: ob } = await sb.from("email_outbox")
          .select("subject_rendered, body_rendered, sent_at, template_id, prompt_version")
          .eq("ob_enrollment_id", enrollmentId).order("created_at", { ascending: false }).limit(1).maybeSingle();
        let senderName: string | null = null;
        if (enr.assigned_email_sender_id) {
          const { data: snd } = await sb.from("email_senders")
            .select("from_email, display_name").eq("id", enr.assigned_email_sender_id).maybeSingle();
          senderName = snd?.display_name ?? snd?.from_email ?? null;
        }

        // 1ª resposta de E-MAIL deste enrollment? (evita spam no Discord a cada follow-up)
        const { count: priorEmailReplies } = await sb.from("messages_received")
          .select("id", { count: "exact", head: true })
          .eq("ob_enrollment_id", enrollmentId).eq("channel", "email");
        const isFirstReply = (priorEmailReplies ?? 0) === 0;

        const { data: mrIns } = await sb.from("messages_received").upsert({
          reply_key: `email:resend:${msgId}`, channel: "email", ob_enrollment_id: enrollmentId,
          campaign_id: enr.campaign_id ?? null, campaign_name: campaignName,
          lead_id: lead?.id ?? null, contact_id: lead?.people_id ?? null,
          first_name: lead?.first_name ?? null, last_name: lead?.last_name ?? null,
          email: fromAddr || lead?.email || null, company: lead?.company ?? null,
          linkedin_url: lead?.linkedin_url ?? null,
          reply_subject: subject, reply_type: "email_reply", reply_at: new Date().toISOString(),
          reply_message_text: clean(text || html) || subject || null,
          reply_message_html: html || null,
          send_user_name: senderName,
          approach_subject: ob?.subject_rendered ?? null, approach_message_text: ob?.body_rendered ?? null,
          approach_template_name: ob?.template_id ?? null, prompt_version: ob?.prompt_version ?? null, approach_type: "email",
          approach_sent_at: ob?.sent_at ?? null,
          updated_at: new Date().toISOString(),
        }, { onConflict: "reply_key", ignoreDuplicates: true }).select("id");
        const mrInserted = Array.isArray(mrIns) && mrIns.length > 0;

        // ── 3b) DISCORD por MERCADO (espelha o unipile-webhook): SÓ no match + 1ª resposta ──
        if (isFirstReply && mrInserted) {
          const { data: mc } = await sb.from("li_market_config")
            .select("discord_webhook_url, discord_template_email").eq("market", market).maybeSingle();
          const hook = mc?.discord_webhook_url
            ?? Deno.env.get(`DISCORD_WEBHOOK_URL_${market.toUpperCase()}`)
            ?? Deno.env.get("DISCORD_WEBHOOK_URL_US");
          if (hook) {
            const whoName = [lead?.first_name, lead?.last_name].filter(Boolean).join(" ").trim() || (fromAddr || "Lead");
            const vals: Record<string, string> = {
              who: whoName, email: fromAddr || lead?.email || "—", subject: subject || "—",
              text: clean(text || html, 1000) || "—", sender: senderName ?? "—",
              campaign: campaignName ?? "—", market, company: lead?.company ?? "—",
              linkedinUrl: lead?.linkedin_url ?? "—", senderText: clean(ob?.body_rendered ?? "", 500) || "—",
            };
            const tpl = (mc?.discord_template_email && mc.discord_template_email.length) ? mc.discord_template_email : DEFAULT_EMAIL_TPL;
            const content = tpl.replace(/\{\s*(\w+)\s*\}/g, (_m: string, k: string) => (k in vals ? vals[k] : _m)).slice(0, 1990);
            await fetch(hook, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ content }) })
              .catch((e) => console.error("email-inbound discord:", String(e)));
          }
        }
      }
    } catch (e) { console.error("email-inbound writeInbox:", String(e)); }
  }

  // ── 4) REENCAMINHA para a(s) caixa(s) humana(s) ──
  let forwarded = false;
  let forwardTarget: string | null = null;
  let forwardTargets: string[] = [];
  let forwardSource: string | null = null;
  let forwardError: string | null = null;
  try {
    if (boxEmail) {
      const { data: snd } = await sb.from("email_senders")
        .select("from_email, reply_to_email, forward_to")
        .or(`reply_to_email.ilike.${boxEmail},from_email.ilike.${boxEmail}`)
        .not("forward_to", "is", null).limit(1).maybeSingle();
      if (snd?.forward_to) { forwardTarget = snd.forward_to; forwardSource = "email_senders.forward_to"; }
    }
    if (!forwardTarget) {
      const fb = Deno.env.get("OB_INBOUND_FALLBACK_TO") ?? "karime.kumagai@luby.com.br";
      if (fb) { forwardTarget = fb; forwardSource = "fallback_global"; }
    }
    forwardTargets = [...new Set(
      (forwardTarget ?? "").split(/[,;]/).map((s) => s.trim().toLowerCase()).filter(Boolean),
    )];
    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (forwardTargets.length && resendKey) {
      const resend = new Resend(resendKey);
      const aviso = [
        `Resposta de ${fromAddr || "(remetente desconhecido)"} recebida em ${boxEmail}`,
        enrollmentId ? null : "ATENCAO: nao casou com nenhuma campanha",
        forwardSource === "fallback_global" ? "(sem forward_to mapeado — caixa de seguranca)" : null,
      ].filter(Boolean).join(" · ");
      const { error } = await resend.emails.send({
        from: `${fromAddr || "resposta"} via Luby <${boxEmail}>`,
        to: forwardTargets, subject: subject || "(sem assunto)",
        replyTo: fromAddr || undefined,
        text: `${aviso}\n\n---\n\n${text || clean(html)}`,
        html: `<p style="color:#888;font-size:12px">${escapeHtml(aviso)}</p><hr>${html || `<pre style="white-space:pre-wrap;font-family:inherit">${escapeHtml(text)}</pre>`}`,
        headers: { "X-Luby-Forwarded": "email-inbound" },
      }, { idempotencyKey: `fwd:${msgId}:${boxEmail}` });
      if (error) forwardError = error.message ?? String(error);
      else forwarded = true;
    } else if (!forwardTargets.length) {
      forwardError = `SEM DESTINO: ${boxEmail} sem forward_to em email_senders e OB_INBOUND_FALLBACK_TO nao configurado`;
    }
  } catch (e) { forwardError = String(e); }
  if (forwardError) console.error("email-inbound forward:", forwardError);

  return j({ ok: true, matched: !!enrollmentId, stopped, method: enrollmentId ? method : null,
             forwarded, forward_to: forwardTarget, forward_count: forwardTargets.length,
             forward_source: forwardSource, forward_error: forwardError, box: boxEmail });
});
