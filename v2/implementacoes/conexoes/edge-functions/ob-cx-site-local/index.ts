// ob-cx-site-local — a edge FINA do leitor local do site (prd-site-empresa-e-ofertas, 9.6). Contratos no
// conexoes/README.md; aqui, so o mapa.
//
// O leitor local (no computador de quem roda a analise: plugins/.../campanha-conexoes/leitor/) NUNCA tem a service role:
// tudo o que ele pede ao banco passa por aqui, e aqui so se REPASSA - nenhuma regra nova (a regra e das RPCs ob_cx_site_*).
// POST + header x-cx-site-local (o segredo PROPRIO desta edge, CX_SITE_LOCAL_SECRET no Vault - nunca o LI_PUSH_SECRET, que
// abre as edges do LinkedIn). FALHA FECHADA: sem o header, 401 sem tocar no banco; com ele, o BANCO confere
// (ob_cx_site_local_confere: o segredo nao fica no ambiente desta edge) - secret_ausente (configuracao, 500) x
// secret_lookup_failed (passageiro, 503). verify_jwt=false. O autor gravado e sempre o desta edge (o cliente nao escolhe).
//   claim    {worker_id, round_id, lease_s?}    -> ob_cx_site_claim(worker, 1, lease, [round_id], ator, false) - UMA rodada
//   apply    {job_id, claim_id, resultado, custo} -> ob_cx_site_apply(..., ator, false)
//   release  {worker_id}                        -> ob_cx_site_worker_release(worker, ator, false)
//   insumos  {}                                 -> os prompts ob_cx_site_home_v2 / ob_cx_site_deep_v1 (+ prompt_configs) e as
//                                                  ofertas ativas no formato 2 - o que a edge da nuvem lia por sb.from
//   pendencia {round_id}                        -> ob_cx_site_leitor_estado(round_id): a pendencia, o has_work DESTA rodada e
//                                                  o leitor ativo - so leitura (o laco do leitor e o kick: ele decide se
//                                                  espera ou sai)
//   purga    {}                                 -> ob_cx_site_purga_lista + remove no bucket cx-sites (a purga de hoje, ate a
//                                                  10.0 esvaziar o bucket) - os nomes vem do BANCO, nunca do pedido
// Resposta: 200 {ok: true, action, data}; recusa do banco: {ok: false, action, motivo, natureza, erro_banco: {code,
// message}} (o cliente do leitor a devolve ao codigo da edge no formato do supabase-js). LGPD: o log so tem a acao, o
// status e o tempo - nunca o corpo (o resultado leva trechos curtos de pagina, que vao so ao banco).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

export const ATOR = "ob-cx-site-local";
export const CABECALHO = "x-cx-site-local";
export const PROMPTS = ["ob_cx_site_home_v2", "ob_cx_site_deep_v1"];
export const BUCKET = "cx-sites";
export const DB_TIMEOUT_MS = 8_000;
export const LEASE_PADRAO = 420;
export const ACOES = ["claim", "apply", "release", "insumos", "pendencia", "purga"];
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Natureza = "pedido" | "configuracao" | "transitorio" | "banco";
export const FALHAS: Record<string, { natureza: Natureza; http: number }> = {
  metodo_invalido: { natureza: "pedido", http: 405 },
  nao_autorizado: { natureza: "pedido", http: 401 },
  corpo_invalido: { natureza: "pedido", http: 400 },
  acao_invalida: { natureza: "pedido", http: 400 },
  parametro_invalido: { natureza: "pedido", http: 400 },
  secret_ausente: { natureza: "configuracao", http: 500 },
  secret_lookup_failed: { natureza: "transitorio", http: 503 },
  db_indisponivel: { natureza: "transitorio", http: 503 },
  recusa_do_banco: { natureza: "banco", http: 409 },
  db_erro: { natureza: "configuracao", http: 500 },
};

type Erro = { code?: string; message?: string } | null | undefined;
const obj = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : null;

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
function log(action: string | null, status: number, t0: number, extra: Record<string, number> = {}) {
  console.log("ob-cx-site-local:", JSON.stringify({ action, status, ms: Date.now() - t0, ...extra }));
}
function falhar(action: string | null, motivo: string, t0: number, detalhe: Record<string, unknown> | null = null): Response {
  const f = FALHAS[motivo] ?? FALHAS.db_erro;
  log(action, f.http, t0);
  return j({ ok: false, action, motivo, natureza: f.natureza, detalhe }, f.http);
}

// O erro do banco como o cliente do leitor o devolve ao codigo da edge (code + message: o rpcFailure de la classifica).
// supabase-js NAO lanca em erro de PostgREST: devolve {data: null, error}.
export function classificar(e: Erro): string {
  const code = String(e?.code ?? "");
  if (code === "22023") return "recusa_do_banco";
  if (/^PGRST00[0-3]$/.test(code) || code === "" || ["57014", "55P03", "40001", "40P01", "53300", "57P01", "08000", "08003", "08006"].includes(code)) return "db_indisponivel";
  return "db_erro";
}
function doBanco(action: string, e: Erro, t0: number): Response {
  const motivo = classificar(e);
  const f = FALHAS[motivo];
  log(action, f.http, t0);
  return j({ ok: false, action, motivo, natureza: f.natureza,
    erro_banco: { code: String(e?.code ?? ""), message: String(e?.message ?? "").slice(0, 300) } }, f.http);
}
const okR = (action: string, data: unknown, t0: number, extra: Record<string, number> = {}) => {
  log(action, 200, t0, extra);
  return j({ ok: true, action, data }, 200);
};

const uuid = (v: unknown) => typeof v === "string" && UUID_RE.test(v);

export async function handler(req: Request): Promise<Response> {
  const t0 = Date.now();
  if (req.method !== "POST") return falhar(null, "metodo_invalido", t0);
  // FALHA FECHADA: sem o header, nada de banco
  const segredo = req.headers.get(CABECALHO) ?? "";
  if (!segredo) return falhar(null, "nao_autorizado", t0);
  const url = Deno.env.get("SUPABASE_URL");
  const chave = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !chave) return falhar(null, "secret_ausente", t0, { segredo: !url ? "SUPABASE_URL" : "SUPABASE_SERVICE_ROLE_KEY" });
  const sb = createClient(url, chave, {
    auth: { persistSession: false },
    global: { fetch: (i: RequestInfo | URL, init?: RequestInit) => fetch(i, { ...init, signal: AbortSignal.timeout(DB_TIMEOUT_MS) }) },
  });
  // o banco confere o segredo (o valor nao fica aqui): ausente = configuracao; a leitura que falhou = passageiro
  const conf = await sb.rpc("ob_cx_site_local_confere", { p_segredo: segredo });
  if (conf.error) {
    const m = /^(secret_ausente|secret_lookup_failed):/.exec(String(conf.error.message ?? ""));
    return falhar(null, m && conf.error.code === "22023" ? m[1] : "secret_lookup_failed", t0);
  }
  if (conf.data !== true) return falhar(null, "nao_autorizado", t0);

  const body = obj(await req.json().catch(() => null));
  if (!body) return falhar(null, "corpo_invalido", t0);
  const action = typeof body.action === "string" ? body.action : "";
  if (!ACOES.includes(action)) return falhar(null, "acao_invalida", t0, { acoes: ACOES });

  if (action === "claim") {
    const lease = body.lease_s === undefined || body.lease_s === null ? LEASE_PADRAO : body.lease_s;
    if (!uuid(body.worker_id) || !uuid(body.round_id) || !(Number.isInteger(lease) && (lease as number) >= 30 && (lease as number) <= 900)) {
      return falhar(action, "parametro_invalido", t0, { esperado: "worker_id e round_id (uuid), lease_s 30-900" });
    }
    const r = await sb.rpc("ob_cx_site_claim", { p_worker_id: body.worker_id, p_limit: 1, p_lease_s: lease,
      p_rounds: [body.round_id], p_actor: ATOR, p_dry_run: false });
    if (r.error) return doBanco(action, r.error, t0);
    return okR(action, r.data, t0, { entregues: Number(obj(r.data)?.entregues ?? 0) });
  }
  if (action === "apply") {
    if (!uuid(body.job_id) || !uuid(body.claim_id) || !obj(body.resultado) || !Array.isArray(body.custo)) {
      return falhar(action, "parametro_invalido", t0, { esperado: "job_id e claim_id (uuid), resultado (objeto), custo (lista)" });
    }
    const r = await sb.rpc("ob_cx_site_apply", { p_job_id: body.job_id, p_claim_id: body.claim_id, p_resultado: body.resultado,
      p_custo: body.custo, p_actor: ATOR, p_dry_run: false });
    if (r.error) return doBanco(action, r.error, t0);
    return okR(action, r.data, t0, { chamadas: Number(obj(r.data)?.chamadas ?? 0) });
  }
  if (action === "release") {
    if (!uuid(body.worker_id)) return falhar(action, "parametro_invalido", t0, { esperado: "worker_id (uuid)" });
    const r = await sb.rpc("ob_cx_site_worker_release", { p_worker_id: body.worker_id, p_actor: ATOR, p_dry_run: false });
    if (r.error) return doBanco(action, r.error, t0);
    return okR(action, r.data, t0);
  }
  if (action === "insumos") {
    const pr = await sb.from("prompts").select("id, prompt").in("id", PROMPTS);
    if (pr.error) return doBanco(action, pr.error, t0);
    const pc = await sb.from("prompt_configs").select("prompt_id, llm_model, temperature, active").in("prompt_id", PROMPTS);
    if (pc.error) return doBanco(action, pc.error, t0);
    const of = await sb.from("ob_offers_luby")
      .select("id, name, resolve, setores, porte_minimo, mercados, contraindicacoes, sinais_v2, version")
      .eq("active", true).not("setores", "is", null).order("id");
    if (of.error) return doBanco(action, of.error, t0);
    const prompts: Record<string, unknown> = {};
    for (const id of PROMPTS) {
      const p = (pr.data ?? []).find((x: Record<string, unknown>) => x.id === id);
      const c = (pc.data ?? []).find((x: Record<string, unknown>) => x.prompt_id === id);
      if (p && c) prompts[id] = { prompt: p.prompt, llm_model: c.llm_model, temperature: c.temperature, active: c.active };
    }
    return okR(action, { prompts, ofertas: of.data ?? [] }, t0, { prompts: Object.keys(prompts).length, ofertas: (of.data ?? []).length });
  }
  if (action === "pendencia") {
    if (!uuid(body.round_id)) return falhar(action, "parametro_invalido", t0, { esperado: "round_id (uuid)" });
    const p = await sb.rpc("ob_cx_site_leitor_estado", { p_round_id: body.round_id });
    if (p.error) return doBanco(action, p.error, t0);
    return okR(action, obj(p.data) ?? {}, t0);
  }
  // purga: a lista vem do banco (o que nao e da leitura atual e valida); o pedido nao escolhe nome nenhum
  const l = await sb.rpc("ob_cx_site_purga_lista", { p_limite: 1000 });
  if (l.error) return doBanco(action, l.error, t0);
  const nomes = (Array.isArray(l.data) ? l.data as unknown[] : []).filter((x): x is string => typeof x === "string" && x.length > 0);
  if (!nomes.length) return okR(action, { listados: 0, apagados: 0, falhou: 0 }, t0);
  const rm = await sb.storage.from(BUCKET).remove(nomes);
  const apagados = rm.error ? 0 : Array.isArray(rm.data) ? rm.data.length : 0;
  return okR(action, { listados: nomes.length, apagados, falhou: rm.error ? nomes.length : 0 }, t0, { apagados });
}

Deno.serve((req) => handler(req));
