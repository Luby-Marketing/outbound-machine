// v2/Unipile — unipile-admin (ferramenta de admin; TRAVADA por segredo em 27/07).
// Deployada no nearsmart como edge `unipile-admin` (verify_jwt=false + auth própria).
//   ?action=check             -> env visivel (booleans) + dsn resolvido (host:porta, nao-secreto)
//   ?action=register-webhooks -> registra webhooks 'messaging' e 'users' -> unipile-webhook
//   ?action=list-webhooks     -> lista webhooks registrados
//   ?action=add-message-read  -> cria webhook messaging SEPARADO events=["message_read"] (feed linkedin_opened)
//   ?action=delete-webhook&id=<id> -> remove um webhook (reversao)
// Loga em public.li_admin_log. Antes ficava EXPOSTA (sobra do trial): qualquer um podia
// registrar/duplicar os webhooks da Unipile ou vazar quais secrets estao setados + o DSN.
// Agora exige header x-li-secret == LI_PUSH_SECRET (mesmo padrao da unipile-push).
// Validado: sem segredo -> 401; com segredo -> 200. Ociosa desde o setup de 30/06.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const WEBHOOK_URL = "https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-webhook";

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o, null, 2), { status, headers: { "Content-Type": "application/json" } });
}

function resolveDsn(): string {
  let dsn = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (dsn && !/^https?:\/\//i.test(dsn)) dsn = "https://" + dsn;
  return dsn;
}

async function logRow(action: string, ok: boolean, result: unknown) {
  try {
    const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    await sb.from("li_admin_log").insert({ action, ok, result });
  } catch (e) { console.error("li_admin_log insert:", String(e)); }
}

Deno.serve(async (req: Request) => {
  // AUTH: exige o segredo (mesmo padrao da unipile-push). Sem isso a edge fica exposta.
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const url = new URL(req.url);
  const action = url.searchParams.get("action") ?? "check";
  const key = Deno.env.get("UNIPILE_API_KEY");
  const dsn = resolveDsn();
  const env = {
    UNIPILE_API_KEY: !!key,
    UNIPILE_DSN: !!Deno.env.get("UNIPILE_DSN"),
    OPENROUTER_API_KEY: !!Deno.env.get("OPENROUTER_API_KEY"),
    DISCORD_WEBHOOK_URL_US: !!Deno.env.get("DISCORD_WEBHOOK_URL_US"),
  };

  if (action === "check") { const r = { ok: true, env, dsn_resolved: dsn }; await logRow("check", true, r); return j(r); }

  if (!key || !dsn) {
    const r = { error: "UNIPILE_API_KEY/UNIPILE_DSN ausentes", env, dsn_resolved: dsn };
    await logRow(action, false, r); return j(r, 400);
  }

  if (action === "register-webhooks") {
    const mk = async (source: string, name: string) => {
      try {
        const resp = await fetch(`${dsn}/api/v1/webhooks`, {
          method: "POST",
          headers: { "X-API-KEY": key, "Content-Type": "application/json", accept: "application/json" },
          body: JSON.stringify({ source, request_url: WEBHOOK_URL, name, headers: [{ key: "Content-Type", value: "application/json" }] }),
        });
        const txt = await resp.text();
        let body: unknown; try { body = JSON.parse(txt); } catch { body = txt; }
        return { source, status: resp.status, body };
      } catch (e) { return { source, error: String(e) }; }
    };
    const result = { base: dsn, messaging: await mk("messaging", "v2 li message_received"), users: await mk("users", "v2 li new_relation") };
    const ok = [result.messaging, result.users].every((x: any) => x.status && x.status < 300);
    await logRow("register-webhooks", ok, result);
    return j({ ok, result });
  }

  if (action === "list-webhooks") {
    try {
      const resp = await fetch(`${dsn}/api/v1/webhooks`, { headers: { "X-API-KEY": key, accept: "application/json" } });
      const body = await resp.json().catch(() => null);
      await logRow("list-webhooks", resp.ok, { base: dsn, status: resp.status, body });
      return j({ status: resp.status, body });
    } catch (e) { const r = { error: String(e) }; await logRow("list-webhooks", false, r); return j(r, 500); }
  }

  // add-message-read (27/07): assina message_read num webhook messaging SEPARADO (events=["message_read"]),
  //   apontando p/ o mesmo unipile-webhook. NAO toca no webhook de message_received (pipeline de resposta).
  //   O trigger li_webhook_raw_ingest ja converte message_read -> linkedin_opened (dedupe_key identico ao n8n).
  //   Reversivel: delete-webhook?id=<webhook_id>.
  if (action === "add-message-read") {
    try {
      const resp = await fetch(`${dsn}/api/v1/webhooks`, {
        method: "POST",
        headers: { "X-API-KEY": key, "Content-Type": "application/json", accept: "application/json" },
        body: JSON.stringify({
          source: "messaging", request_url: WEBHOOK_URL, name: "v2 li message_read",
          events: ["message_read"], headers: [{ key: "Content-Type", value: "application/json" }],
        }),
      });
      const txt = await resp.text();
      let body: unknown; try { body = JSON.parse(txt); } catch { body = txt; }
      const r = { source: "messaging", events: ["message_read"], status: resp.status, body };
      await logRow("add-message-read", resp.ok, r);
      return j(r, resp.ok ? 200 : 400);
    } catch (e) { const r = { error: String(e) }; await logRow("add-message-read", false, r); return j(r, 500); }
  }

  // delete-webhook?id=<webhook_id> (27/07): reversao de qualquer webhook criado aqui.
  if (action === "delete-webhook") {
    const id = url.searchParams.get("id");
    if (!id) return j({ error: "missing ?id=" }, 400);
    try {
      const resp = await fetch(`${dsn}/api/v1/webhooks/${id}`, {
        method: "DELETE", headers: { "X-API-KEY": key, accept: "application/json" },
      });
      const txt = await resp.text();
      let body: unknown; try { body = JSON.parse(txt); } catch { body = txt; }
      const r = { deleted_id: id, status: resp.status, body };
      await logRow("delete-webhook", resp.ok, r);
      return j(r, resp.ok ? 200 : 400);
    } catch (e) { const r = { error: String(e) }; await logRow("delete-webhook", false, r); return j(r, 500); }
  }

  return j({ error: "unknown action", actions: ["check", "register-webhooks", "list-webhooks", "add-message-read", "delete-webhook"] }, 400);
});
