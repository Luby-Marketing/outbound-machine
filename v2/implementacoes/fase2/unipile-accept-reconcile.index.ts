// 2e — rede de segurança p/ aceite de convite (fallback do webhook new_relation).
// Deployada no nearsmart como edge `unipile-accept-reconcile` (verify_jwt=false; gate próprio por LI_PUSH_SECRET).
// GENTIL: lista as PRÓPRIAS conexões da conta (GET /users/relations — não vê perfis alheios),
// casa member_id contra convites pendentes e chama o RPC ob_li_reconcile_accepts.
// Pula a Unipile se a conta não tem pendente; só pagina até o convite pendente mais antigo.
// Cron: ob_li_accept_reconcile '0 */6 * * 1-5'.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

function apiBase(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d + "/api/v1";
}
function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);
  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
  const B = apiBase();
  const H: Record<string,string> = { "X-API-KEY": key, accept: "application/json" };
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  const body: any = await req.json().catch(() => ({}));
  const onlyAccount: string | null = body.account_id ?? null;
  const dryRun: boolean = body.dry_run === true;
  const maxPages: number = Number(body.max_pages ?? 10);
  const pageSize: number = Number(body.limit ?? 50);

  let sq = sb.from("li_senders").select("unipile_account_id, display_name").eq("active", true);
  if (onlyAccount) sq = sq.eq("unipile_account_id", onlyAccount);
  const { data: senders, error: se } = await sq;
  if (se) return j({ error: String(se) }, 500);

  const results: any[] = [];
  let totMatched = 0, totAccepted = 0, totApiCalls = 0;

  for (const s of senders ?? []) {
    const acct = s.unipile_account_id as string;
    const { data: op } = await sb.from("li_outbox").select("connection_sent_at")
      .eq("unipile_account_id", acct)
      .not("connection_sent_at", "is", null).is("connection_accepted_at", null).not("ob_enrollment_id", "is", null)
      .order("connection_sent_at", { ascending: true }).limit(1).maybeSingle();
    if (!op) { results.push({ acct, name: s.display_name, pending: 0, skipped: true }); continue; }
    const stopMs = new Date(op.connection_sent_at as string).getTime() - 24 * 3600 * 1000; // margem 1d

    const rels: Array<{ m: string; t: number }> = [];
    let cursor: string | null = null, pages = 0, apiErr: number | null = null;
    for (let p = 0; p < maxPages; p++) {
      const cq = cursor ? `&cursor=${encodeURIComponent(cursor)}` : "";
      const url = `${B}/users/relations?account_id=${encodeURIComponent(acct)}&limit=${pageSize}${cq}`;
      const r = await fetch(url, { headers: H }); totApiCalls++;
      if (!r.ok) { apiErr = r.status; break; }
      const data: any = await r.json().catch(() => null);
      const items: any[] = data?.items ?? [];
      let minMs = Number.POSITIVE_INFINITY;
      for (const it of items) {
        if (it.member_id && typeof it.created_at === "number") { rels.push({ m: it.member_id, t: it.created_at }); if (it.created_at < minMs) minMs = it.created_at; }
      }
      pages++;
      cursor = data?.cursor ?? null;
      if (!cursor || items.length === 0 || minMs < stopMs) break; // passou do convite pendente mais antigo
    }

    const { data: rpc, error: re } = await sb.rpc("ob_li_reconcile_accepts", { p_account_id: acct, p_relations: rels, p_dry_run: dryRun });
    const matched = Number(rpc?.matched ?? 0), accepted = Number(rpc?.accepted ?? 0);
    totMatched += matched; totAccepted += accepted;
    results.push({ acct, name: s.display_name, pages, relations: rels.length, apiErr, matched, accepted, rpc_error: re ? String(re) : null });
  }

  return j({ ok: true, dry_run: dryRun, accounts: (senders ?? []).length, api_calls: totApiCalls, matched: totMatched, accepted: totAccepted, results });
});
