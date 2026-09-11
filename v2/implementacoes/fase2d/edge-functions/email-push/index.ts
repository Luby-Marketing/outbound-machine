// email-push — envia 1 e-mail do email_outbox (fire-and-confirm).
// Auth: x-ob-secret fail-closed (#1). Idempotency key no Resend (#9). NÃO incrementa
// contador (a reserva de cap é atômica no ob_tick, #8).
// v12: copy por IA (prompt_version setado) enviada como está; sem isso, template Liquid.
// v13: REMETENTE É DONO DO FORMATO — texto puro vira parágrafos, HTML passa direto, e SEMPRE
//   vai também o campo `text`. Assinatura (nome + cargo) só no caminho de IA.
// v14: BACKOFF para 429/5xx do Resend — transitório volta para `queued` SEM gastar tentativa;
//   erro definitivo (400/422/403) vai para `failed`.
// v15 (envio em massa): HEADER `List-Unsubscribe` + `List-Unsubscribe-Post` (One-Click).
//   POR QUÊ: é um dos sinais mais pesados que Gmail/Yahoo usam para classificar remetente em
//   volume. Sem descadastro fácil, o único caminho do destinatário irritado é "marcar como
//   spam" — exatamente o sinal que destrói reputação. O header TROCA reclamação por
//   descadastro limpo, e o descadastro cai no `ob_suppression` (bloqueia o endereço em TODAS
//   as campanhas, não só nesta).
// v16 (threading real, T3.1/D19): `In-Reply-To` + `References` apontando para o PRIMEIRO envio
//   do MESMO enrollment, para o toque 2 cair na conversa original — inclusive no Outlook, que
//   agrupa só por header e não por assunto.
// v17 (correção da v16): o threading virou **OPT-IN por step** (`content.thread = true`).
//   POR QUÊ: a v16 encadeava TODO envio que tivesse um anterior no mesmo enrollment, sem opção de
//   desligar. Isso quebrava silenciosamente o padrão oposto, que é legítimo e está em uso: campanha
//   multi-toque com um ÂNGULO NOVO por toque, cada um com assunto próprio, desenhado para chegar
//   como e-mail NOVO na caixa (ex.: "Are you the right person?" -> "Two weeks, not two months").
//   Com `References` preenchido, o cliente agrupa pela thread e IGNORA o assunto novo — o toque
//   novo some dentro da conversa antiga.
//   Agora o default é o comportamento histórico (sem header) e só encadeia quem pedir. Isso
//   restaura byte a byte o envio de TODAS as campanhas existentes, não só o do primeiro toque.
//   A busca do Message-ID raiz só roda quando a flag está ligada, e vai envolvida em try/catch:
//   qualquer falha apenas segue sem os headers — nunca bloqueia o envio.
// v24 (fix formatação IA): a heurística de "já é HTML" passa a exigir uma tag de BLOCO
//   (<p>/<div>/<table>/<h*>/…). ANTES (HTML_HINT), uma única tag inline (o link <a> do CV) fazia o
//   corpo inteiro passar como "HTML pronto" — e as quebras \n\n cruas do modelo colapsavam num
//   bloco só (bug medido no canário da oferta). Agora corpo texto/misto SEM tag de bloco é
//   normalizado em <p>/<br> PRESERVANDO as tags inline (o <a> NÃO é escapado). HTML de bloco
//   (todos os templates Liquid e a copy-IA já em <p>) continua passando byte a byte igual —
//   regressão provada sobre os 21 templates usados nos últimos 90d (0 mudam de ramo).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Resend } from "https://esm.sh/resend@4";
import { Liquid } from "https://esm.sh/liquidjs@10";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const liquid = new Liquid({ strictVariables: false });
const UNSUB_URL = `${Deno.env.get("SUPABASE_URL")}/functions/v1/email-unsubscribe`;

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

// v24: só tags de BLOCO marcam "já é HTML" (o autor/modelo controla o layout) -> pass-through.
// (antes: HTML_HINT também casava <a>/<br>, o que fazia um único link classificar o corpo todo
//  como HTML e colapsar as quebras cruas.)
const HAS_BLOCK = /<(?:p|div|ul|ol|li|table|thead|tbody|tr|td|h[1-6]|blockquote|section|article|header|footer|hr)(?:\s[^>]*)?>/i;

function escapeHtml(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&#39;");
}

// v24: escapa SÓ o texto fora de tags; preserva tags inline já presentes (<a>, <strong>, <em>…).
function escapeTextKeepTags(s: string): string {
  return s.split(/(<[^>]+>)/).map((tok, i) => (i % 2 === 1 ? tok : escapeHtml(tok))).join("");
}

// v24: texto (ou texto+inline, SEM bloco) -> parágrafos <p> com <br>, preservando tags inline.
// CRLF e <br> viram \n para um caminho único de quebras; linha em branco separa parágrafos.
// Para texto puro (sem tags) o resultado é byte a byte igual ao textToHtml anterior.
function textToHtml(s: string): string {
  let t = s.replace(/\r\n/g, "\n").replace(/<\s*br\s*\/?>/gi, "\n");
  t = escapeTextKeepTags(t);
  return t.split(/\n{2,}/)
    .map((p) => p.trim()).filter(Boolean)
    .map((p) => `<p style="margin:0 0 16px">${p.replace(/\n/g, "<br>")}</p>`)
    .join("\n");
}

function htmlToText(s: string): string {
  return s
    .replace(/<\s*br\s*\/?>/gi, "\n")
    .replace(/<\/\s*(?:p|div|li|h[1-6]|tr)\s*>/gi, "\n\n")
    .replace(/<\s*li(?:\s[^>]*)?>/gi, "- ")
    .replace(/<[^>]+>/g, "")
    // &amp; por ÚLTIMO: decodificar antes transformaria "&amp;lt;" em "<".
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

// token assinado do descadastro (mesmo formato que a edge email-unsubscribe valida)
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

// v16 — Message-ID do PRIMEIRO envio deste enrollment, ou null.
// Escopo por ob_enrollment_id, NUNCA por lead nem por e-mail: o mesmo lead pode estar em várias
// campanhas, e cruzar thread entre campanhas exporia ao destinatário que ele está em duas cadências.
// Ordena por sent_at ASC e pega o primeiro: a thread se ancora na mensagem raiz, não na anterior
// imediata. Com 2 toques dá no mesmo; com 3+ é o que mantém a conversa única.
// Nunca lança: em qualquer erro devolve null e o envio segue sem os headers.
async function rootMessageId(enrollmentId: string): Promise<string | null> {
  try {
    const { data } = await sb.from("email_outbox")
      .select("message_id_header")
      .eq("ob_enrollment_id", enrollmentId)
      .eq("status", "sent")
      .not("message_id_header", "is", null)
      .order("sent_at", { ascending: true })
      .limit(1)
      .maybeSingle();
    return data?.message_id_header ?? null;
  } catch (_e) {
    return null;   // falha benigna: cliente de e-mail apenas não agrupa a conversa
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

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

    let subject: string, rawBody: string;
    if (isAi) {
      subject = String(outbox.subject_rendered ?? "").trim();
      rawBody = String(outbox.body_rendered ?? "").trim();
      if (!subject || !rawBody) throw new Error("ai copy ausente (subject/body vazio)");
    } else {
      const { data: template } = await sb.from("ob_email_templates").select("*").eq("id", outbox.template_id).single();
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

    // v24: classifica por tag de BLOCO. Bloco -> pass-through (idêntico ao anterior).
    //      Sem bloco (texto/misto) -> normaliza em <p>/<br> preservando <a>.
    const isBlockHtml = HAS_BLOCK.test(rawBody);
    const bodyHtml = isBlockHtml ? rawBody : textToHtml(rawBody);
    const bodyText = isBlockHtml ? htmlToText(rawBody) : htmlToText(textToHtml(rawBody));
    const sig = isAi ? signatureOf(sender) : { html: "", text: "" };

    const html = `<div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;font-size:14px;line-height:1.6;color:#111">${bodyHtml}${sig.html}</div>`;
    const text = `${bodyText}${sig.text}`;

    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (!resendKey) throw new Error("RESEND_API_KEY não configurada");
    const resend = new Resend(resendKey);

    // ── v15: headers de descadastro ───────────────────────────────────────
    // Só HTTPS (One-Click). NÃO usamos mailto: de propósito — um mailto que ninguém
    // processa é PIOR que header nenhum: o destinatário pede saída, nada acontece, e ele
    // marca como spam.
    const headers: Record<string, string> = { "Message-ID": outbox.message_id_header };
    const tok = await unsubToken(String(enrollment_id));
    if (tok) {
      headers["List-Unsubscribe"] = `<${UNSUB_URL}?t=${tok}>`;
      headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click";
    }

    // ── v17: threading OPT-IN por step (T3.1 / D19) ───────────────────────────
    // Só encadeia quando o step pede explicitamente `content.thread = true`. Mesmo idioma do
    // `content.language`: a intenção fica junto da copy, não escondida no motor.
    // Sem a flag, nada é acrescentado e o envio sai idêntico ao de antes da v16.
    const { data: stepRow } = await sb.from("ob_steps").select("content")
      .eq("id", step_id).maybeSingle();
    const wantsThread = (stepRow?.content as Record<string, unknown> | null)?.thread === true;

    const rootId = wantsThread ? await rootMessageId(String(enrollment_id)) : null;
    const threaded = !!rootId && rootId !== outbox.message_id_header;
    if (threaded) {
      headers["In-Reply-To"] = rootId!;
      headers["References"] = rootId!;
    }

    const payload = {
      from: `${sender.display_name} <${sender.from_email}>`,
      to: [lead.email],
      subject,
      html,
      text,
      replyTo: sender.reply_to_email,
      headers,
      tags: [
        { name: "enrollment_id", value: String(enrollment_id) },
        { name: "step_id", value: String(step_id) },
        { name: "campaign_id", value: String(enr.campaign_id) },
      ],
    };
    const opts = { idempotencyKey: `${enrollment_id}:${step_id}` };

    const MAX_TRIES = 3;
    let sent: { id?: string } | null = null;
    let lastErr: unknown = null;
    let tries = 0;

    for (let attempt = 1; attempt <= MAX_TRIES; attempt++) {
      tries = attempt;
      const { data, error } = await resend.emails.send(payload, opts);
      if (!error && data?.id) { sent = data; lastErr = null; break; }
      lastErr = error ?? new Error("Resend returned no id");
      if (!isRetryable(lastErr) || attempt === MAX_TRIES) break;
      await sleep(Math.round(2 ** (attempt - 1) * 1000 + Math.random() * 400));
    }

    if (!sent?.id) {
      if (isRetryable(lastErr)) {
        const msg = lastErr instanceof Error ? lastErr.message : String((lastErr as any)?.message ?? lastErr);
        await sb.from("email_outbox").update({
          status: "queued",
          error_message: `rate_limit_ou_transitorio (${tries}x): ${msg}`.slice(0, 500),
          updated_at: new Date().toISOString(),
        }).eq("id", outbox.id);
        console.warn("email-push: transitório, devolvido para queued:", msg);
        return j({ ok: false, retryable: true, tries, note: "requeued_sem_gastar_tentativa" }, 429);
      }
      throw new Error(lastErr instanceof Error ? lastErr.message : String((lastErr as any)?.message ?? lastErr));
    }

    await sb.from("email_outbox").update({
      status: "sent", resend_email_id: sent.id,
      subject_rendered: subject, body_rendered: html,
      sent_at: new Date().toISOString(), updated_at: new Date().toISOString(),
    }).eq("id", outbox.id);

    await sb.from("ob_activities").insert({
      enrollment_id, lead_id: lead.id, campaign_id: enr.campaign_id, step_id,
      channel: "email", event_type: "email_sent", external_id: sent.id,
      payload: { subject, from_email: sender.from_email, message_id: outbox.message_id_header,
        resend_id: sent.id, ai: isAi, prompt_version: outbox.prompt_version ?? null,
        body_was_html: isBlockHtml, signed: !!sig.html, tries, unsub_header: !!tok,
        wants_thread: wantsThread, threaded, in_reply_to: threaded ? rootId : null },
    });

    return j({ ok: true, resend_id: sent.id, ai: isAi, body_was_html: isBlockHtml,
      signed: !!sig.html, tries, unsub_header: !!tok, wants_thread: wantsThread, threaded });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error("email-push error:", msg);
    await sb.from("email_outbox").update({ status: "failed", error_message: msg, updated_at: new Date().toISOString() })
      .eq("ob_enrollment_id", enrollment_id).eq("ob_step_id", step_id)
      .eq("status", "sending").is("resend_email_id", null);
    return j({ ok: false, error: msg }, 500);
  }
});
