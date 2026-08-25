// email-reply-check — poller IMAP multi-caixa, incremental e paralelo.
// Lê as caixas ativas de public.ob_reply_mailboxes ("cada caixa lê a própria").
// Match: In-Reply-To/References token → fallback por From do lead.
// v15 (2g): no match, dual-write no messages_received (ob-aware).
// v16: extrai texto limpo do corpo (parte text/plain + decode quoted-printable/UTF-8) em vez de MIME cru.
// v17: RESILIÊNCIA — uma caixa pendurada não pode mais matar o run inteiro.
//      (a) timeout por caixa (BOX_TIMEOUT_MS) via Promise.race + client.close() → vira {error:"timeout_*"};
//      (b) timeouts explícitos de conexão/greeting/socket no ImapFlow;
//      (c) CHUNK 5→8 (mais paralelismo);
//      (d) caixas varridas da MAIS ANTIGA p/ a mais nova (updated_at asc) → nenhuma caixa é starved;
//      (e) orçamento global do run (RUN_BUDGET_MS) → o que sobrar volta como "skipped_run_budget"
//          em vez de estourar os 150s da plataforma e a resposta (com os erros por caixa) se perder.
//      Lógica de MATCHING e de CURSOR inalteradas.
// v18: loga o erro REAL da caixa abortada (antes era engolido) → console "box_late_error".
// v19: `resolvePass` separa "segredo não existe" (`secret_ausente`, config) de "consulta ao Vault
//      falhou" (`secret_lookup_failed`, transitório) + 1 retry. Antes o erro do PostgREST era
//      descartado e a caixa era reportada como sem segredo — diagnóstico falso, varredura perdida.
// v20: QUARENTENA. Caixa que falha N vezes seguidas é estacionada por um tempo (escada 30min/2h/12h)
//      via RPC `ob_reply_mailbox_report`; o poller pula quem está de quarentena. Separa INTENÇÃO
//      (`active`, de quem manda é o `ob_sync_reply_mailboxes`) de ESTADO OPERACIONAL
//      (`quarantined_until`) — antes `active=false` na mão não grudava, o sync re-ativava em 1h.
//      Falha de infra NOSSA (`secret_lookup_failed`, `skipped_run_budget`) NÃO conta p/ quarentena.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { ImapFlow } from "npm:imapflow@1";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
const CHUNK = 8;
const BOX_TIMEOUT_MS = 20_000;   // teto por caixa
const RUN_BUDGET_MS = 115_000;   // teto do run (plataforma mata em 150s)

const TOKEN = /([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}@/i;

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

// decodifica quoted-printable respeitando UTF-8 (=C3=A9 -> é)
function qpDecode(s: string): string {
  s = s.split("=\r\n").join("").split("=\n").join("");
  const bytes: number[] = [];
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (c === "=" && i + 2 < s.length) {
      const hex = s.substr(i + 1, 2);
      if (/^[0-9a-fA-F]{2}$/.test(hex)) { bytes.push(parseInt(hex, 16)); i += 2; continue; }
    }
    bytes.push(c.charCodeAt(0) & 0xff);
  }
  try { return new TextDecoder("utf-8").decode(new Uint8Array(bytes)); } catch { return s; }
}

// extrai a parte text/plain de um BODY[TEXT] MIME (fallback: raw)
function extractText(raw: string): string {
  if (!raw) return "";
  const li = raw.toLowerCase().indexOf("text/plain");
  if (li >= 0) {
    const rest = raw.slice(li);
    let nl = rest.indexOf("\r\n\r\n"); let skip = 4;
    if (nl < 0) { nl = rest.indexOf("\n\n"); skip = 2; }
    if (nl >= 0) {
      const partHead = rest.slice(0, nl).toLowerCase();
      let body = rest.slice(nl + skip);
      const bnd = body.indexOf("\n--");
      if (bnd > 0) body = body.slice(0, bnd);
      if (partHead.includes("quoted-printable")) body = qpDecode(body);
      return body;
    }
  }
  return raw;
}

function cleanReply(s: string): string {
  if (!s) return "";
  return extractText(String(s)).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().slice(0, 2000);
}

// v19: distingue "o segredo NÃO existe" de "a CONSULTA ao Vault falhou" — o supabase-js NÃO lança
// em erro do PostgREST (devolve {data:null, error}), então a versão antiga engolia o erro e
// reportava `secret_ausente`, mentindo sobre a causa e deixando a caixa sem varredura em silêncio.
// Tenta 2x (falha transitória do Vault/PostgREST); erro real sobe no retorno.
async function resolvePass(name: string): Promise<{ pass: string | null; err: string | null }> {
  let lastErr: string | null = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const { data, error } = await sb.rpc("ob_reply_secret", { p_name: name });
      if (error) { lastErr = error.message ?? String(error); }
      else if (data) return { pass: data as string, err: null };
      else break;  // RPC ok e sem segredo → repetir não ajuda
    } catch (e) { lastErr = String(e); }
    if (attempt === 0) await new Promise((r) => setTimeout(r, 200));
  }
  const env = Deno.env.get(name) ?? null;   // fallback: segredo legado no Edge env
  return { pass: env, err: env ? null : lastErr };
}

async function enrollmentFromLead(email: string): Promise<string | null> {
  const { data: lead } = await sb.from("ob_leads").select("id").ilike("email", email).limit(1).maybeSingle();
  if (!lead) return null;
  const { data: enr } = await sb.from("ob_enrollments").select("id")
    .eq("lead_id", lead.id).in("status", ["active", "waiting"])
    .order("enrolled_at", { ascending: false }).limit(1).maybeSingle();
  return enr?.id ?? null;
}

async function writeInbox(enrollmentId: string, msg: any, boxEmail: string): Promise<void> {
  try {
    const { data: enr } = await sb.from("ob_enrollments")
      .select("id, lead_id, campaign_id, assigned_email_sender_id").eq("id", enrollmentId).maybeSingle();
    if (!enr) return;
    const { data: lead } = await sb.from("ob_leads")
      .select("id, first_name, last_name, email, company, linkedin_url, people_id").eq("id", enr.lead_id).maybeSingle();
    let campaignName: string | null = null;
    if (enr.campaign_id) {
      const { data: oc } = await sb.from("ob_campaigns").select("name").eq("id", enr.campaign_id).maybeSingle();
      campaignName = oc?.name ?? null;
    }
    const { data: ob } = await sb.from("email_outbox")
      .select("subject_rendered, body_rendered, sent_at, template_id").eq("ob_enrollment_id", enrollmentId)
      .order("created_at", { ascending: false }).limit(1).maybeSingle();
    let senderName: string | null = null;
    if (enr.assigned_email_sender_id) {
      const { data: snd } = await sb.from("email_senders").select("from_email, display_name").eq("id", enr.assigned_email_sender_id).maybeSingle();
      senderName = snd?.display_name ?? snd?.from_email ?? null;
    }
    const fromAddr = msg.envelope?.from?.[0]?.address ?? null;
    const subject = msg.envelope?.subject ?? null;
    const replyAt = msg.envelope?.date ? new Date(msg.envelope.date).toISOString() : new Date().toISOString();
    let bodyText = "";
    try {
      const part = msg.bodyParts?.get("text");
      if (part) bodyText = cleanReply(new TextDecoder().decode(part));
    } catch (_) { /* ignore */ }
    await sb.from("messages_received").upsert({
      reply_key: `email:${boxEmail}:${msg.uid}`, channel: "email", ob_enrollment_id: enrollmentId,
      campaign_id: enr.campaign_id ?? null, campaign_name: campaignName,
      lead_id: lead?.id ?? null, contact_id: lead?.people_id ?? null,
      first_name: lead?.first_name ?? null, last_name: lead?.last_name ?? null,
      email: fromAddr ?? lead?.email ?? null, company: lead?.company ?? null, linkedin_url: lead?.linkedin_url ?? null,
      reply_subject: subject, reply_type: "email_reply", reply_at: replyAt,
      reply_message_text: bodyText || subject || null,
      send_user_name: senderName,
      approach_subject: ob?.subject_rendered ?? null, approach_message_text: ob?.body_rendered ?? null,
      approach_template_name: ob?.template_id ?? null, approach_type: "email", approach_sent_at: ob?.sent_at ?? null,
      updated_at: new Date().toISOString(),
    }, { onConflict: "reply_key", ignoreDuplicates: true });
  } catch (e) { console.error("writeInbox:", String(e)); }
}

type Box = {
  email: string; imap_host: string; imap_port: number; imap_user: string;
  imap_secret_name: string; last_uid: number | null; uid_validity: string | null;
  quarantined_until: string | null; consecutive_failures: number | null;
};

// v20: contabiliza o resultado da caixa (quarentena). Falha de infra NOSSA não pune a caixa.
async function reportBox(email: string, ok: boolean, error?: string): Promise<unknown> {
  const countable = !ok && !!error &&
    !error.startsWith("secret_lookup_failed") && error !== "skipped_run_budget";
  try {
    const { data } = await sb.rpc("ob_reply_mailbox_report", {
      p_email: email, p_ok: ok, p_error: error ?? null, p_countable: ok ? true : countable,
    });
    return data ?? null;
  } catch (e) { console.error("reportBox:", email, String(e)); return null; }
}

async function scanBox(client: ImapFlow, box: Box, debug: boolean): Promise<Record<string, unknown>> {
  await client.connect();
  try {
    const lock = await client.getMailboxLock("INBOX");
    try {
      const mb = client.mailbox as { uidValidity?: bigint | number; uidNext?: bigint | number };
      const uidValidity = String(mb?.uidValidity ?? "");
      const uidNext = Number(mb?.uidNext ?? 1);

      if (debug) {
        const since = new Date(Date.now() - 24 * 60 * 60 * 1000);
        const uids = (await client.search({ since }, { uid: true })) || [];
        const sample: unknown[] = [];
        for await (const msg of client.fetch(uids.slice(-10),
          { uid: true, envelope: true, flags: true, headers: ["in-reply-to", "references"] }, { uid: true })) {
          const hdrs = msg.headers ? new TextDecoder().decode(msg.headers) : "";
          sample.push({
            uid: msg.uid, from: msg.envelope?.from?.[0]?.address, subject: msg.envelope?.subject,
            date: msg.envelope?.date, seen: msg.flags?.has("\\Seen") ?? false,
            has_reply_hdr: /in-reply-to|references/i.test(hdrs) || !!msg.envelope?.inReplyTo,
          });
        }
        return { total_desde_24h: uids.length, uidValidity, uidNext, last_uid: box.last_uid, sample };
      }

      const lastUid = (box.uid_validity && box.uid_validity !== uidValidity) ? null : box.last_uid;
      if (lastUid == null) {
        const newLast = Math.max(0, uidNext - 1);
        await sb.from("ob_reply_mailboxes").update({
          last_uid: newLast, uid_validity: uidValidity, updated_at: new Date().toISOString(),
        }).eq("email", box.email);
        return { processed: 0, matched: 0, errors: 0, baseline: newLast };
      }

      const found = (await client.search({ uid: `${lastUid + 1}:*` }, { uid: true })) || [];
      const fresh = found.filter((u) => u > lastUid);
      let processed = 0, matched = 0, errors = 0, maxUid = lastUid;
      if (fresh.length) {
        for await (const msg of client.fetch(fresh,
          { uid: true, envelope: true, headers: ["in-reply-to", "references", "from"], bodyParts: ["text"] }, { uid: true })) {
          processed++;
          if (msg.uid > maxUid) maxUid = msg.uid;
          try {
            const hdrs = msg.headers ? new TextDecoder().decode(msg.headers) : "";
            const haystack = `${msg.envelope?.inReplyTo ?? ""} ${hdrs}`;
            let enrollmentId: string | null = null;
            const m = TOKEN.exec(haystack);
            if (m) enrollmentId = m[1];
            let method = "imap";
            if (!enrollmentId) {
              const fromAddr = msg.envelope?.from?.[0]?.address?.toLowerCase();
              if (fromAddr) { enrollmentId = await enrollmentFromLead(fromAddr); method = "imap_from_fallback"; }
            }
            if (enrollmentId) {
              const snippet = msg.envelope?.subject?.slice(0, 200) ?? "";
              const { data: stopped } = await sb.rpc("ob_stop_on_reply", {
                p_enrollment_id: enrollmentId, p_reply_snippet: snippet, p_detection_method: method,
              });
              await writeInbox(enrollmentId, msg, box.email);
              if (stopped) matched++;
            }
          } catch (e) { console.error("reply msg error:", e); errors++; }
        }
      }
      await sb.from("ob_reply_mailboxes").update({
        last_uid: maxUid, uid_validity: uidValidity, updated_at: new Date().toISOString(),
      }).eq("email", box.email);
      return { processed, matched, errors, from_uid: lastUid + 1, to_uid: maxUid };
    } finally {
      lock.release();
    }
  } finally {
    await client.logout().catch(() => {});
  }
}

// v17: teto de tempo por caixa. Caixa que pendura é abortada (client.close()) e vira erro
// VISÍVEL no perBox, sem levar o run inteiro junto.
async function scanBoxGuarded(box: Box, pass: string, debug: boolean): Promise<Record<string, unknown>> {
  const client = new ImapFlow({
    host: box.imap_host, port: box.imap_port, secure: true,
    auth: { user: box.imap_user, pass }, logger: false,
    connectionTimeout: 12_000, greetingTimeout: 8_000, socketTimeout: BOX_TIMEOUT_MS,
  });
  let timer: number | undefined;
  const guard = new Promise<never>((_, reject) => {
    timer = setTimeout(() => {
      try { client.close(); } catch (_) { /* ignore */ }
      reject(new Error(`timeout_${BOX_TIMEOUT_MS}ms`));
    }, BOX_TIMEOUT_MS);
  });
  const scan = scanBox(client, box, debug);
  // a caixa abortada rejeita DEPOIS da corrida (a resposta já foi montada) — logar em vez de
  // engolir: é o único lugar onde o erro REAL do IMAP (auth, socket, etc.) aparece.
  scan.catch((e) => console.error("box_late_error", box.email, String(e)));
  try {
    return await Promise.race([scan, guard]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

Deno.serve(async (req: Request) => {
  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return j({ error: "OB_PUSH_SECRET não configurado" }, 403);
  if (req.headers.get("x-ob-secret") !== secret) return j({ error: "unauthorized" }, 401);
  const reqBody = await req.json().catch(() => ({}));
  const debug = reqBody?.debug === true;
  const t0 = Date.now();

  let all: Box[] = [];
  // v17: da mais ANTIGA p/ a mais nova — se o orçamento acabar, quem ficou de fora
  // é o primeiro da próxima rodada (nenhuma caixa fica sem varredura indefinidamente).
  const { data } = await sb.from("ob_reply_mailboxes").select("*").eq("active", true)
    .order("updated_at", { ascending: true, nullsFirst: true });
  all = (data ?? []) as Box[];
  if (all.length === 0 && Deno.env.get("IMAP_REPLY_HOST")) {
    all = [{
      email: Deno.env.get("IMAP_REPLY_USER") ?? "env",
      imap_host: Deno.env.get("IMAP_REPLY_HOST")!,
      imap_port: parseInt(Deno.env.get("IMAP_REPLY_PORT") ?? "993"),
      imap_user: Deno.env.get("IMAP_REPLY_USER")!,
      imap_secret_name: "IMAP_REPLY_PASS", last_uid: null, uid_validity: null,
      quarantined_until: null, consecutive_failures: 0,
    }];
  }

  // v20: quem está de quarentena é PULADO (mas segue visível no perBox, com o prazo).
  // `force:true` no body ignora a quarentena — para testar logo depois de consertar uma caixa.
  const force = reqBody?.force === true;
  const nowMs = Date.now();
  const perBox: Record<string, unknown>[] = [];
  const boxes: Box[] = [];
  for (const b of all) {
    const until = b.quarantined_until ? Date.parse(b.quarantined_until) : 0;
    if (!force && until > nowMs) {
      perBox.push({
        box: b.email, quarantined_until: b.quarantined_until,
        falhas_seguidas: b.consecutive_failures ?? 0, skipped: "quarantined",
      });
    } else boxes.push(b);
  }
  const quarantined = perBox.length;

  let skipped = 0;
  for (let i = 0; i < boxes.length; i += CHUNK) {
    if (Date.now() - t0 > RUN_BUDGET_MS) {
      for (const b of boxes.slice(i)) {
        perBox.push({ box: b.email, error: "skipped_run_budget" });
        skipped++;
        await reportBox(b.email, false, "skipped_run_budget");   // não conta p/ quarentena
      }
      break;
    }
    const group = boxes.slice(i, i + CHUNK);
    const results = await Promise.all(group.map(async (box) => {
      const tb = Date.now();
      const { pass, err } = await resolvePass(box.imap_secret_name);
      if (!pass) {
        // erro de CONSULTA (transitório, a caixa existe) ≠ segredo realmente ausente (config)
        const error = err ? `secret_lookup_failed:${box.imap_secret_name}:${err}`
                          : `secret_ausente:${box.imap_secret_name}`;
        const q = await reportBox(box.email, false, error);
        return { box: box.email, error, elapsed_ms: Date.now() - tb, quarentena: q };
      }
      try {
        const r = await scanBoxGuarded(box, pass, debug);
        if (!debug) await reportBox(box.email, true);
        return { box: box.email, ...r, elapsed_ms: Date.now() - tb };
      } catch (e) {
        const error = String(e);
        const q = debug ? null : await reportBox(box.email, false, error);
        return { box: box.email, error, elapsed_ms: Date.now() - tb, quarentena: q };
      }
    }));
    perBox.push(...results);
  }

  let processed = 0, matched = 0, errors = 0;
  for (const r of perBox) {
    if (!debug && typeof r.processed === "number") {
      processed += r.processed as number; matched += r.matched as number; errors += r.errors as number;
    }
    if (r.error) errors++;
  }
  return j({
    mailboxes: all.length, varridas: boxes.length, quarantined,
    processed, matched, errors, skipped,
    elapsed_ms: Date.now() - t0, perBox,
  });
});
