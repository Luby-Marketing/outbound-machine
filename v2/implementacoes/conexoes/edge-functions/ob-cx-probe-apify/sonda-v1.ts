// ob-cx-probe-apify — SONDA TEMPORARIA da subtarefa 3.1 de prd-campanha-conexoes.
//
// ⚠️ NAO E PARTE DO MOTOR. Nao tem cron, ninguem a chama, e deve ser APAGADA pelo painel
//    (Edge Functions -> ob-cx-probe-apify -> Delete) depois que as tres provas estiverem registradas.
//
// As tres provas, com chamadas de 1 item, pelo caminho ASSINCRONO (o que a ob-cx-enrich vai usar):
//   (a) profileScraperMode fixado e o preco que ele cobra   -> action:"start" kind:"profile" + action:"run"
//   (b) o elo pessoa -> empresa (experience[].companyLinkedinUrl) -> action:"run" kind:"profile"
//   (c) o preco real do ator de empresa                       -> action:"start" kind:"company" + action:"run"
// E o comportamento do teto: maxTotalChargeUsd minusculo -> o que a Apify faz com o run.
//
// LGPD: devolve FORMA (chave, tipo, tamanho, contagem) e campos de COBRANCA do run. Nunca texto de
// perfil nem de empresa. Comparacoes com o que foi pedido saem como booleano.

const ACTORS: Record<string, string> = {
  profile: "harvestapi~linkedin-profile-scraper",
  company: "harvestapi~linkedin-company",
};
const MODO = "Profile details no email ($4 per 1k)";

function j(body: unknown, status = 200) {
  return new Response(JSON.stringify(body, null, 2), { status, headers: { "Content-Type": "application/json" } });
}

function typeOf(v: unknown): string {
  if (v === null) return "null";
  if (Array.isArray(v)) return "array";
  return typeof v;
}
function sizeOf(v: unknown): number | null {
  if (typeof v === "string") return v.length;
  if (Array.isArray(v)) return v.length;
  if (v && typeof v === "object") return Object.keys(v as object).length;
  return null;
}
function shapeValue(v: unknown, depth = 0): unknown {
  if (depth > 3) return typeOf(v);
  if (Array.isArray(v)) return v.length === 0 ? "array(0)" : { _array: v.length, _item: shapeValue(v[0], depth + 1) };
  if (v && typeof v === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, vv] of Object.entries(v as Record<string, unknown>)) out[k] = shapeValue(vv, depth + 1);
    return out;
  }
  const s = sizeOf(v);
  return s === null ? typeOf(v) : `${typeOf(v)}(${s})`;
}

// Classificacao da URL de empresa, sem devolver a URL.
function classUrl(u: unknown): string {
  if (typeof u !== "string" || u.trim() === "") return "ausente";
  if (/linkedin\.com\/company\/[^/?#\s]+/i.test(u)) return /\/company\/\d+\/?$/i.test(u) ? "pagina_id_numerico" : "pagina_slug";
  if (/linkedin\.com\/search\//i.test(u)) return "busca";
  if (/linkedin\.com\/school\//i.test(u)) return "escola";
  return "outra";
}

async function apify(path: string, init: RequestInit = {}) {
  const token = Deno.env.get("APIFY_API_TOKEN");
  if (!token) return { motivo: "secret_ausente" as const };
  const t0 = Date.now();
  let r: Response;
  try {
    r = await fetch("https://api.apify.com" + path, {
      ...init,
      headers: { ...(init.headers ?? {}), Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      signal: AbortSignal.timeout(90_000),
    });
  } catch (e) {
    return { motivo: "falha_de_rede" as const, erro: String((e as Error)?.name ?? e) };
  }
  const txt = await r.text();
  let body: unknown = null;
  try { body = JSON.parse(txt); } catch { /* corpo nao-JSON */ }
  return { http: r.status, ms: Date.now() - t0, body, tam: txt.length };
}

function billing(run: Record<string, unknown> | null) {
  if (!run) return null;
  const stats = (run.stats ?? {}) as Record<string, unknown>;
  return {
    id: run.id, status: run.status,
    statusMessage_tam: typeof run.statusMessage === "string" ? run.statusMessage.length : null,
    isStatusMessageTerminal: run.isStatusMessageTerminal ?? null,
    exitCode: run.exitCode ?? null,
    startedAt: run.startedAt, finishedAt: run.finishedAt,
    defaultDatasetId_presente: typeof run.defaultDatasetId === "string",
    usageTotalUsd: run.usageTotalUsd ?? null,
    platformUsageBillingModel: run.platformUsageBillingModel ?? null,
    chargedEventCounts: run.chargedEventCounts ?? null,
    accountedChargedEventCounts: (run as Record<string, unknown>).accountedChargedEventCounts ?? null,
    pricingInfo: run.pricingInfo ?? null,
    options: run.options ?? null,
    runTimeSecs: stats.runTimeSecs ?? null,
    chaves_do_run: Object.keys(run).sort(),
  };
}

function analisarPerfil(it: Record<string, unknown>, pedidos: string[]) {
  const ped = new Set(pedidos.map((p) => p.toLowerCase()));
  const oq = it.originalQuery;
  const exp = Array.isArray(it.experience) ? it.experience as Record<string, unknown>[] : null;
  const chavesExp = new Set<string>();
  const urls: Record<string, number> = {};
  let semFim = 0, comFimPresente = 0;
  for (const e of exp ?? []) {
    Object.keys(e ?? {}).forEach((k) => chavesExp.add(k));
    const c = classUrl(e?.companyLinkedinUrl);
    urls[c] = (urls[c] ?? 0) + 1;
    const fim = e?.endDate as Record<string, unknown> | string | null | undefined;
    if (fim === undefined || fim === null || (typeof fim === "object" && Object.keys(fim).length === 0)) semFim++;
    else if (/present|atual|momento|now/i.test(JSON.stringify(fim))) comFimPresente++;
  }
  const cp = Array.isArray(it.currentPosition) ? it.currentPosition as Record<string, unknown>[] : null;
  return {
    chaves: Object.keys(it).sort(),
    originalQuery: { tipo: typeOf(oq), forma: shapeValue(oq),
      // string ou objeto com algum valor igual ao pedido?
      casa_com_pedido: typeof oq === "string" ? ped.has(oq.toLowerCase())
        : oq && typeof oq === "object" ? Object.values(oq).some((v) => typeof v === "string" && ped.has(v.toLowerCase())) : false },
    requestId: typeOf(it.requestId),
    publicIdentifier: { tipo: typeOf(it.publicIdentifier),
      casa_com_pedido: typeof it.publicIdentifier === "string" && ped.has(it.publicIdentifier.toLowerCase()) },
    experience: exp ? { itens: exp.length, chaves: [...chavesExp].sort(), forma_0: shapeValue(exp[0]),
      url_empresa: urls, sem_data_fim: semFim, fim_presente: comFimPresente } : typeOf(it.experience),
    currentPosition: cp ? { itens: cp.length, forma_0: shapeValue(cp[0]),
      url_empresa_0: classUrl(cp[0]?.companyLinkedinUrl) } : typeOf(it.currentPosition),
    location: shapeValue(it.location),
    headline: typeOf(it.headline),
    education: shapeValue(it.education),
    skills: shapeValue(it.skills),
    topSkills: shapeValue(it.topSkills),
  };
}

function analisarEmpresa(it: Record<string, unknown>, pedidos: string[]) {
  const ped = new Set(pedidos.map((p) => p.toLowerCase().replace(/\/+$/, "")));
  const norm = (v: unknown) => typeof v === "string" ? v.toLowerCase().replace(/\/+$/, "") : null;
  const oq = it.originalQuery ?? it.input ?? it.query;
  return {
    chaves: Object.keys(it).sort(),
    originalQuery: { tipo: typeOf(oq), forma: shapeValue(oq),
      casa_com_pedido: (typeof oq === "string" && ped.has(norm(oq)!))
        || (!!oq && typeof oq === "object" && Object.values(oq).some((v) => typeof v === "string" && ped.has(norm(v)!))) },
    linkedinUrl: { tipo: typeOf(it.linkedinUrl), classe: classUrl(it.linkedinUrl), casa_com_pedido: ped.has(norm(it.linkedinUrl) ?? "") },
    universalName: typeOf(it.universalName),
    industries: shapeValue(it.industries),
    employeeCount: shapeValue(it.employeeCount),
    employeeCountRange: shapeValue(it.employeeCountRange),
    locations: shapeValue(it.locations),
    website: typeOf(it.website),
    name: typeOf(it.name),
  };
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return j({ error: "use POST" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);
  const body = await req.json().catch(() => ({})) as Record<string, unknown>;
  const kind = String(body.kind ?? "");
  const actor = ACTORS[kind];
  if (!actor) return j({ error: "kind = profile | company" }, 400);
  const ids = (Array.isArray(body.ids) ? body.ids : []).map(String).slice(0, 5);

  if (body.action === "start") {
    if (ids.length === 0) return j({ error: "ids vazio" }, 400);
    const input = kind === "profile"
      ? { profileScraperMode: MODO, publicIdentifiers: ids }
      : { companies: ids };
    const qs = new URLSearchParams({ waitForFinish: "60" });
    if (body.maxItems !== undefined) qs.set("maxItems", String(body.maxItems));
    if (body.maxTotalChargeUsd !== undefined) qs.set("maxTotalChargeUsd", String(body.maxTotalChargeUsd));
    const r = await apify(`/v2/acts/${actor}/runs?${qs}`, { method: "POST", body: JSON.stringify(input) });
    if ("motivo" in r) return j({ ok: false, ...r });
    const run = ((r.body as Record<string, unknown>)?.data ?? null) as Record<string, unknown> | null;
    const err = (r.body as Record<string, unknown>)?.error as Record<string, unknown> | undefined;
    return j({ ok: r.http < 300, http: r.http, ms: r.ms, actor, chaves_input: Object.keys(input),
      erro_tipo: err?.type ?? null, erro_msg_tam: typeof err?.message === "string" ? err.message.length : null,
      erro_msg: typeof err?.message === "string" && !/linkedin\.com\/in\//i.test(err.message) ? err.message.slice(0, 200) : null,
      run: billing(run) });
  }

  if (body.action === "run") {
    const runId = String(body.run_id ?? "");
    if (!/^[A-Za-z0-9]+$/.test(runId)) return j({ error: "run_id invalido" }, 400);
    const r = await apify(`/v2/actor-runs/${runId}`);
    if ("motivo" in r) return j({ ok: false, ...r });
    const run = ((r.body as Record<string, unknown>)?.data ?? null) as Record<string, unknown> | null;
    const ds = run?.defaultDatasetId;
    let itens: Record<string, unknown>[] = [];
    let dsHttp: number | null = null;
    let total: string | null = null;
    if (typeof ds === "string") {
      const token = Deno.env.get("APIFY_API_TOKEN")!;
      const d = await fetch(`https://api.apify.com/v2/datasets/${ds}/items?offset=0&limit=50&clean=true`, {
        headers: { Authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(60_000) });
      dsHttp = d.status;
      total = d.headers.get("x-apify-pagination-total");
      const arr = await d.json().catch(() => null);
      itens = Array.isArray(arr) ? arr : [];
    }
    return j({
      ok: true, actor, run: billing(run),
      dataset: { http: dsHttp, itens: itens.length, header_total: total,
        headers_paginacao: ["x-apify-pagination-total", "x-apify-pagination-offset", "x-apify-pagination-count"] },
      analise: itens.map((it) => kind === "profile" ? analisarPerfil(it, ids) : analisarEmpresa(it, ids)),
    });
  }
  return j({ error: "action = start | run" }, 400);
});
