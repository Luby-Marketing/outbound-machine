// v2/Unipile — unipile-accounts
//   ?action=link      (POST {name, country?})     -> gera link de Hosted Auth p/ conta NOVA (id novo).
//   ?action=reconnect (POST {account_id, name?})  -> gera link de RECONEXAO da MESMA conta (id igual).
//   ?action=notify    (Unipile chama)             -> ao conectar, faz upsert em li_senders (active=false p/ revisao)
//   ?action=list      (GET)                       -> lista as contas conectadas no Unipile (diagnostico)
// Le UNIPILE_API_KEY/UNIPILE_DSN do env. Loga em li_admin_log.
//
// v17 (11/08): AUTH POR AÇÃO — `link` e `list` exigem header `x-li-secret == LI_PUSH_SECRET`
//   (são chamados SÓ pelos helpers SQL li_gerar_link/li_sync_senders, que agora mandam o header do
//   Vault). `notify` FICA ABERTO de propósito: é callback da Unipile (POST no notify_url que demos),
//   sem nenhum header nosso — gatear quebraria a conexão de conta. notify só cria linha inerte
//   (active=false, revisão humana antes de enviar).
//
// v18 (19/08): AÇÃO `reconnect`. Quando a sessão do LinkedIn expira, a conta NÃO some do Unipile —
//   ela fica com sources[].status='CREDENTIALS', com o MESMO id. `link` manda type:"create" e por
//   isso devolve um id NOVO; como o id do Unipile é gravado como TEXTO em li_outbox.unipile_account_id,
//   ob_enrollments.assigned_linkedin_account e ob_campaign_senders.linkedin_account_id, um id novo
//   ORFANA toda a fila da conta. `reconnect` manda type:"reconnect" + reconnect_account=<id>, que
//   preserva o id (e o proxy/país originais) — nada a migrar, a fila volta a andar no próximo tick.
//   O payload de reconexão NAO aceita `providers` nem `country` (a Unipile reusa os da conta).
//   ⚠️ O callback `notify` dispara também na reconexão, com o MESMO account_id -> o upsert grava
//   active=false. Depois de reconectar é preciso reativar à mão:
//     UPDATE li_senders SET active=true WHERE unipile_account_id='<ID>';
//   v18 também para de sobrescrever display_name com NULL no notify (só grava se vier preenchido).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const FN_BASE = "https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1";

function dsnBase(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d;
}
function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
// v17: gate por ação (link/list). v18: reconnect entra no mesmo gate. notify fica aberto (callback da Unipile).
const LI_SECRET = Deno.env.get("LI_PUSH_SECRET");
function authed(req: Request): boolean {
  return !!LI_SECRET && (req.headers.get("x-li-secret") ?? "") === LI_SECRET;
}
async function logRow(sb: any, action: string, ok: boolean, result: unknown) {
  try { await sb.from("li_admin_log").insert({ action, ok, result }); } catch (e) { console.error("log:", String(e)); }
}

Deno.serve(async (req: Request) => {
  const url = new URL(req.url);
  const action = url.searchParams.get("action");
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // ===== LISTAR CONTAS CONECTADAS (diagnostico, read-only) — AUTH =====
  if (action === "list") {
    if (!authed(req)) return j({ error: "unauthorized" }, 401);
    const key = Deno.env.get("UNIPILE_API_KEY");
    if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
    const dsn = dsnBase();
    try {
      const r = await fetch(`${dsn}/api/v1/accounts`, { headers: { "X-API-KEY": key, accept: "application/json" } });
      const txt = await r.text(); let data: any; try { data = JSON.parse(txt); } catch { data = txt; }
      return j({ ok: r.ok, status: r.status, data });
    } catch (e) { return j({ error: String(e) }, 500); }
  }

  // ===== GERAR LINK DE HOSTED AUTH (CONTA NOVA) — AUTH =====
  if (action === "link") {
    if (!authed(req)) return j({ error: "unauthorized" }, 401);
    const key = Deno.env.get("UNIPILE_API_KEY");
    if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
    const body = await req.json().catch(() => ({} as any));
    const name = body.name ?? url.searchParams.get("name") ?? null;
    const country = (body.country ?? url.searchParams.get("country") ?? "BR").toUpperCase(); // pais do PROXY
    const dsn = dsnBase();
    const expiresOn = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
    const payload: any = {
      type: "create",
      providers: ["LINKEDIN"],
      api_url: dsn,
      expiresOn,
      name,
      country,                 // <== forca o proxy no pais certo (evita LinkedIn barrar por login de outro pais)
      notify_url: `${FN_BASE}/unipile-accounts?action=notify`,
      success_redirect_url: "https://www.luby.com.br",
      failure_redirect_url: "https://www.luby.com.br",
    };
    try {
      const r = await fetch(`${dsn}/api/v1/hosted/accounts/link`, {
        method: "POST",
        headers: { "X-API-KEY": key, "Content-Type": "application/json", accept: "application/json" },
        body: JSON.stringify(payload),
      });
      const txt = await r.text(); let data: any; try { data = JSON.parse(txt); } catch { data = txt; }
      await logRow(sb, "hosted-link", r.ok, { name, country, status: r.status, url: data?.url ?? null, data });
      return j({ ok: r.ok, status: r.status, url: data?.url ?? null, country, raw: data });
    } catch (e) { await logRow(sb, "hosted-link", false, { name, error: String(e) }); return j({ error: String(e) }, 500); }
  }

  // ===== GERAR LINK DE RECONEXAO (MESMA conta, MESMO id) — AUTH =====
  if (action === "reconnect") {
    if (!authed(req)) return j({ error: "unauthorized" }, 401);
    const key = Deno.env.get("UNIPILE_API_KEY");
    if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
    const body = await req.json().catch(() => ({} as any));
    const accountId = body.account_id ?? url.searchParams.get("account_id") ?? null;
    if (!accountId) return j({ error: "account_id obrigatorio (id da conta no Unipile)" }, 400);
    const name = body.name ?? url.searchParams.get("name") ?? null;
    const dsn = dsnBase();
    const expiresOn = new Date(Date.now() + 7 * 24 * 3600 * 1000).toISOString();
    const payload: any = {
      type: "reconnect",
      reconnect_account: accountId,   // <== preserva o id -> nao orfana li_outbox/ob_enrollments
      api_url: dsn,
      expiresOn,
      notify_url: `${FN_BASE}/unipile-accounts?action=notify`,
      success_redirect_url: "https://www.luby.com.br",
      failure_redirect_url: "https://www.luby.com.br",
    };
    if (name) payload.name = name;   // so rotulo do wizard; sem providers/country (a Unipile reusa os da conta)
    try {
      const r = await fetch(`${dsn}/api/v1/hosted/accounts/link`, {
        method: "POST",
        headers: { "X-API-KEY": key, "Content-Type": "application/json", accept: "application/json" },
        body: JSON.stringify(payload),
      });
      const txt = await r.text(); let data: any; try { data = JSON.parse(txt); } catch { data = txt; }
      await logRow(sb, "hosted-reconnect", r.ok, { account_id: accountId, name, status: r.status, url: data?.url ?? null, data });
      return j({ ok: r.ok, status: r.status, url: data?.url ?? null, account_id: accountId, raw: data });
    } catch (e) { await logRow(sb, "hosted-reconnect", false, { account_id: accountId, error: String(e) }); return j({ error: String(e) }, 500); }
  }

  // ===== NOTIFY — ABERTO (callback da Unipile, sem header nosso) =====
  if (action === "notify") {
    const b = await req.json().catch(() => ({} as any));
    await logRow(sb, "account-notify", true, b);
    const accountId = b.account_id ?? null;
    const name = b.name ?? null;
    const status = b.status ?? null;
    if (accountId) {
      const row: any = {
        unipile_account_id: accountId,
        active: false,
        warmup: true,
        connected_at: new Date().toISOString(),
        notes: `hosted-auth ${status ?? ""}`.trim(),
      };
      if (name) row.display_name = name;   // v18: nao apaga o nome ja gravado quando a Unipile manda null
      await sb.from("li_senders").upsert(row, { onConflict: "unipile_account_id" });
    }
    return j({ ok: true });
  }

  return j({ error: "unknown action", actions: ["link", "reconnect", "notify", "list"] }, 400);
});
