// warmup-send — envia e-mails de WARM-UP entre as nossas próprias caixas (pool warmup_mailboxes).
// Gate por header x-li-secret == LI_PUSH_SECRET (mesmo padrão do unipile-push/unipile-admin).
// verify_jwt=false + auth própria. Invocado pelo cron warmup_tick e manualmente p/ teste.
//
// FLUXO: pega remetentes elegíveis (RPC warmup_due_senders — respeita ramp + intervalo) → escolhe
//   parceiro do pool (prefere OUTRO domínio) → envia 'open' via Resend com tag `type=warmup` +
//   headers X-Warmup/X-Warmup-Id/X-Warmup-Depth=1 → loga em warmup_log. A AUTO-RESPOSTA é do
//   email-inbound (v14). Isolado do motor: nada toca campanha/outbound_events (tag + warmup_log).
//
// Body opcional: { limit?, from?, to?, pace_ms? }  (from+to = modo teste, 1 par fixo)
//
// ── v4 (19/08/2026): RETRY em falha transitória + PACING próprio ──────────────────────────────────
// O v3 fazia `catch → loga failed → SEGUE`: e-mail de warm-up perdido de vez, sem tentativa de
// recuperação. No incidente de 19/08, 8 envios foram descartados assim — e warm-up perdido é rampa de
// reputação perdida, que é o bloqueador nº1 histórico do canal.
// ⚠️ A rajada daquele incidente NÃO nasceu deste loop: foi COLISÃO com os `net.http_post` do
//    email-push (17 num único segundo, despachados pelo pg_net ~2min após o tick). Isso foi resolvido
//    pelo envio em LOTE (ob_campaigns.batch_send). Ver INDEX.md §Resend Batch.
//    O que se conserta AQUI é a recuperação e a margem própria, que faltavam de qualquer forma.
// Classificação segue a regra do repo: transitório (429/5xx/rede) SE recupera com backoff; permanente
// (endereço inválido, domínio não verificado) falha na hora, sem gastar retry.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Resend } from "https://esm.sh/resend@4";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const PACE_MS_DEFAULT = 150;   // ~6,6 req/s de teto PRÓPRIO, com folga sob os 10/s da conta Resend
const MAX_ATTEMPTS = 3;        // 1 tentativa + 2 retries
const BACKOFF_MS = [500, 1500];
const RUN_BUDGET_MS = 110_000; // a plataforma mata a request em 150s; sobra p/ fechar os inserts

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}
const domainOf = (a: string) => (a.split("@")[1] ?? "").toLowerCase();
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

// transitório = vale retry (a conta/caixa está boa, o momento é que não estava)
// permanente  = retry só queima cota (config errada, endereço inválido)
function classify(err: unknown): "transient" | "permanent" {
  const e = err as Record<string, unknown> | null;
  const msg = String((e?.message as string) ?? err ?? "").toLowerCase();
  const name = String((e?.name as string) ?? "").toLowerCase();
  const code = Number(e?.statusCode ?? e?.status ?? 0);
  if (code === 429 || code >= 500) return "transient";
  if (name.includes("rate_limit")) return "transient";
  if (/too many requests|rate.?limit|timeout|socket|network|fetch failed|econnreset|503|502/.test(msg)) {
    return "transient";
  }
  return "permanent";
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const resendKey = Deno.env.get("RESEND_API_KEY");
  if (!resendKey) return j({ error: "RESEND_API_KEY ausente" }, 500);
  const resend = new Resend(resendKey);

  const body = await req.json().catch(() => ({} as any));
  const limit = Math.max(0, Math.min(200, Number(body.limit ?? 20)));
  const paceMs = Math.max(0, Math.min(2000, Number(body.pace_ms ?? PACE_MS_DEFAULT)));

  // ── monta os pares (from → to) ──
  let pairs: Array<{ from: string; to: string }> = [];
  if (body.from && body.to) {
    pairs = [{ from: String(body.from).toLowerCase(), to: String(body.to).toLowerCase() }];
  } else {
    const { data: due } = await sb.rpc("warmup_due_senders", { p_limit: limit });
    const senders: string[] = (due ?? []).map((r: any) => r.address);
    if (!senders.length) return j({ ok: true, sent: 0, pairs: 0, note: "nada devido" });
    const { data: pool } = await sb.from("warmup_mailboxes")
      .select("address, can_receive").eq("enabled", true);
    const receivers: string[] = (pool ?? []).filter((p: any) => p.can_receive).map((p: any) => p.address);
    for (const from of senders) {
      const cands = receivers.filter((a) => a !== from);
      if (!cands.length) continue;
      const diff = cands.filter((a) => domainOf(a) !== domainOf(from));   // prefere domínio diferente
      const bag = diff.length ? diff : cands;
      pairs.push({ from, to: bag[Math.floor(Math.random() * bag.length)] });
    }
  }

  // ── banco de 'open' ──
  const { data: opens } = await sb.from("warmup_templates")
    .select("subject, body").eq("kind", "open").eq("enabled", true);
  const pick = () => (opens && opens.length)
    ? opens[Math.floor(Math.random() * opens.length)]
    : { subject: "Oi", body: "Tudo certo por aí?" };

  const t0 = Date.now();
  let sent = 0, failed = 0, retried = 0, skipped = 0;
  const results: any[] = [];

  for (let i = 0; i < pairs.length; i++) {
    // orçamento do run: o que não couber volta como skipped (visível), em vez de estourar os 150s
    if (Date.now() - t0 > RUN_BUDGET_MS) { skipped = pairs.length - i; break; }
    if (i > 0 && paceMs) await sleep(paceMs);   // margem própria sob o limite da conta

    const p = pairs[i];
    const wid = crypto.randomUUID();
    const tpl = pick();
    let ok = false, emailId: string | null = null;
    let lastErr = "", kind: "transient" | "permanent" = "permanent", attempts = 0;

    for (let a = 1; a <= MAX_ATTEMPTS; a++) {
      attempts = a;
      try {
        const { data: r, error } = await resend.emails.send({
          from: p.from, to: [p.to], subject: tpl.subject ?? "Oi", text: tpl.body,
          headers: { "X-Warmup": "1", "X-Warmup-Id": wid, "X-Warmup-Depth": "1" },
          tags: [{ name: "type", value: "warmup" }],
        });
        if (!error) { ok = true; emailId = r?.id ?? null; break; }
        lastErr = String(error.message ?? error);
        kind = classify(error);
      } catch (e) {
        lastErr = String(e);
        kind = classify(e);
      }
      if (kind === "permanent" || a === MAX_ATTEMPTS) break;   // permanente nao gasta retry
      retried++;
      await sleep(BACKOFF_MS[a - 1] ?? 1500);
    }

    if (ok) {
      sent++;
      await sb.from("warmup_log").insert({
        warmup_id: wid, from_addr: p.from, to_addr: p.to,
        direction: "open", status: "sent", resend_email_id: emailId,
      });
      results.push({ ...p, ok: true, id: emailId, attempts });
    } else {
      failed++;
      // mensagem original PRIMEIRO (é o "ex:" que aparece no Discord), diagnóstico depois
      await sb.from("warmup_log").insert({
        warmup_id: wid, from_addr: p.from, to_addr: p.to,
        direction: "open", status: "failed", sent_at: new Date().toISOString(),
        error: `${lastErr} [${kind}, ${attempts}x]`.slice(0, 500),
      });
      results.push({ ...p, ok: false, kind, attempts, error: lastErr });
    }
  }

  return j({ ok: true, sent, failed, retried, skipped_run_budget: skipped, pairs: pairs.length, results });
});
