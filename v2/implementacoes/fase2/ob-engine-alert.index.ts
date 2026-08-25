// ob-engine-alert — saúde do MOTOR ob_* (não warm-up). Chama ob_engine_alert_reconcile()
// e posta no Discord SÓ as transições com notify=true (abrir/recuperar), modelo "caiu -> voltou"
// (sem spam por ciclo). Falhas de envio individuais são registradas (notify=false) mas NÃO postadas.
// Gate x-li-secret == LI_PUSH_SECRET. Canal: OB_ENGINE_ALERT_DISCORD_WEBHOOK (default DISCORD_WEBHOOK_URL).
// Body { test:true } => embed de teste. Invocado pelo cron ob_engine_alert (jobid 38).
// Robustez: se o Discord falhar, desfaz as ABERTURAS não postadas p/ reabrirem no próximo ciclo.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

async function postDiscord(webhook: string, embeds: unknown[]): Promise<{ ok: boolean; status: number }> {
  for (let i = 0; i < embeds.length; i += 10) {
    const chunk = embeds.slice(i, i + 10);
    const res = await fetch(webhook, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ embeds: chunk }),
    });
    if (!res.ok) return { ok: false, status: res.status };
  }
  return { ok: true, status: 204 };
}

function embedFor(t: any) {
  if (t.transition === "recover") {
    return { title: `🟢 Recuperado — ${t.title}`, description: t.detail ?? "", color: 0x2ecc71, timestamp: new Date().toISOString() };
  }
  const isErr = t.severity === "error";
  return {
    title: `${isErr ? "🔴" : "🟡"} ${t.title}`,
    description: t.detail ?? "",
    color: isErr ? 0xe74c3c : 0xf1c40f,
    timestamp: new Date().toISOString(),
  };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const webhook = Deno.env.get("OB_ENGINE_ALERT_DISCORD_WEBHOOK") ?? Deno.env.get("DISCORD_WEBHOOK_URL") ?? "";
  if (!webhook) return j({ error: "nenhum webhook de Discord configurado" }, 500);

  const body = await req.json().catch(() => ({} as any));
  if (body.test === true) {
    const embed = {
      title: "🔔 Motor — teste de alerta",
      description: "Canal de alertas de saúde do MOTOR ob_* conectado. (mensagem de teste — edge ob-engine-alert)",
      color: 0x3498db,
      timestamp: new Date().toISOString(),
    };
    const r = await postDiscord(webhook, [embed]);
    return j({ ok: r.ok, test: true, posted: r.ok, discord_status: r.status });
  }

  const { data: transitions, error } = await sb.rpc("ob_engine_alert_reconcile");
  if (error) return j({ error: String(error.message ?? error) }, 500);
  const all: any[] = transitions ?? [];
  const notifiable = all.filter((t) => t.notify);
  if (!notifiable.length) return j({ ok: true, transitions: all.length, notified: 0 });

  const r = await postDiscord(webhook, notifiable.map(embedFor));
  if (!r.ok) {
    // rollback das aberturas não postadas -> reabrem no próximo ciclo (não perde alerta)
    const openedKeys = notifiable.filter((t) => t.transition === "open").map((t) => t.alert_key);
    if (openedKeys.length) await sb.from("ob_alert_state").delete().in("alert_key", openedKeys);
    return j({ ok: false, posted: false, discord_status: r.status, rolled_back_open: openedKeys.length }, 502);
  }
  return j({ ok: true, notified: notifiable.length, discord_status: r.status, transitions: notifiable });
});
