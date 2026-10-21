// =============================================================================
// 011_ob_cx_enrich.unit.test.mjs - suite da edge ob-cx-enrich (tarefa 3.0 de prd-campanha-conexoes)
//
// Mesmo harness da 008: o PROPRIO edge-functions/ob-cx-enrich/index.ts carregado no Node 24
// (type-stripping nativo), com o import remoto trocado por um stub, um `Deno` global e `fetch` (Apify) +
// supabase-js FALSOS. O banco falso so roteia RPC: a regra (o que pedir, teto, colheita idempotente,
// zero_linhas, sem_dado) e provada na suite de banco 009. Aqui se prova o ADAPTADOR: falha fechada, o
// corpo do run (profileScraperMode SEMPRE presente, teto no proprio run), o token fora da URL, a
// classificacao dos erros, paginas e retomada, espera da cobranca, teto de tempo e LGPD. Sem rede.
//
// Rodar:  node 011_ob_cx_enrich.unit.test.mjs          (OB_CX_ENRICH_SRC=<arquivo> roda contra um mutante)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = process.env.OB_CX_ENRICH_SRC ?? join(HERE, "edge-functions", "ob-cx-enrich", "index.ts");

// ── 1. Deno global ------------------------------------------------------------
const ENV_PADRAO = {
  APIFY_API_TOKEN: "tok-apify-SEGREDO",
  LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
};
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

// ── 2. carregar a edge --------------------------------------------------------
let clientsCriados = 0;
let opcoesDoCliente = null;
globalThis.__createClient = (_url, _key, opts) => { clientsCriados++; opcoesDoCliente = opts ?? null; return globalThis.__sb; };
const shimmed = readFileSync(SRC, "utf8").replace(
  /^import \{ createClient \}.*$/m,
  "const createClient = globalThis.__createClient;",
);
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-enrich-")), "index.ts");
writeFileSync(tmp, shimmed);
const edge = await import(pathToFileURL(tmp).href);

// ── 3. mini-runner ------------------------------------------------------------
let pass = 0;
const fails = [];
const t = async (name, fn) => {
  ENV = new Map(Object.entries(ENV_PADRAO));
  clientsCriados = 0;
  logs.length = 0;
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };

const logs = [];
for (const k of ["log", "warn", "error"]) {
  const orig = console[k];
  console[k] = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-enrich:") ? logs.push(a.join(" ")) : orig(...a));
}

// ── 4. banco falso: so roteia, com respostas roteirizadas por teste ----------
const ROUND = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const RUN = "11111111-2222-4333-8444-555555555555";
const PLAN = { reuso: 3, a_buscar: 2,
  custo_projetado: { perfis_usd: 0.008, total_pior_caso_usd: 0.01605, preco_perfil_usd: 0.004, preco_empresa_usd: 0.004, preco_run_empresa_usd: 0.00005 },
  orcamento: { saldo_usd: 15 } };
// Dataset por offset: o que nao estiver no mapa e a pagina VAZIA (o fim).
const porOffset = (mapa) => (u) => ({ body: mapa[u.searchParams.get("offset")] ?? [] });

function makeDb({ rpc = {}, runs = [], rounds = [] } = {}) {
  const db = { calls: [], runs, rounds, selects: [] };
  const padrao = {
    ob_cx_enrich_plan: () => ({ data: PLAN }),
    ob_cx_enrich_reserve: () => ({ data: { nada_a_fazer: true, bloqueio: null } }),
    ob_cx_enrich_started: (a) => ({ data: { run_id: a.p_run_id, status: "rodando" } }),
    ob_cx_enrich_run_fail: (a) => ({ data: { run_id: a.p_run_id, status: "falhou", motivo: a.p_error_code } }),
    ob_cx_enrich_harvest: (a) => ({ data: a.p_final
      ? { status: "colhido", motivo: null, recebidos: a.p_offset, custo_usd: 0.008, completo: true }
      : { status: "sucedido", harvest_offset: a.p_offset + a.p_items.length } }),
    ob_cx_enrich_cancel: () => ({ data: { abortar: [], runs_nao_iniciados: 0 } }),
  };
  const sb = {
    from(table) {
      const q = { table, filtros: [] };
      const api = {
        select() { return api; },
        in(c, v) { q.filtros.push(["in", c, v]); return api; },
        eq(c, v) { q.filtros.push(["eq", c, v]); return api; },
        order() { return api; },
        limit() { return api; },
        then(res, rej) {
          db.selects.push(q);
          const fonte = table === "ob_cx_enrich_runs" ? db.runs : table === "ob_cx_rounds" ? db.rounds : null;
          if (!fonte) return Promise.reject(new Error("edge leu tabela inesperada: " + table)).then(res, rej);
          const linhas = fonte.filter((r) => q.filtros.every(([op, c, v]) => op === "in" ? v.includes(r[c]) : r[c] === v));
          return Promise.resolve({ data: linhas, error: null }).then(res, rej);
        },
      };
      return api;
    },
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args) });
      const f = rpc[name] ?? padrao[name];
      if (!f) throw new Error("rpc inesperada: " + name);
      const r = f(args, db);
      return { data: r.data ?? null, error: r.error ?? null };
    },
  };
  globalThis.__sb = sb;
  return db;
}
const calls = (db, name) => db.calls.filter((c) => c.name === name);

// ── 5. Apify falsa ------------------------------------------------------------
// rotas: (metodo, pathname, url) -> {status, body} | Error | "json"
function makeApify(rota) {
  const seen = { reqs: [] };
  globalThis.fetch = async (url, init = {}) => {
    const u = new URL(String(url));
    const auth = init.headers?.Authorization ?? init.headers?.authorization;
    seen.reqs.push({ method: init.method ?? "GET", path: u.pathname, url: String(url), auth, body: init.body ? JSON.parse(init.body) : null, qs: Object.fromEntries(u.searchParams) });
    if (u.hostname !== "api.apify.com") throw new Error("edge chamou host fora da Apify: " + u.hostname);
    const r = rota(init.method ?? "GET", u.pathname, u);
    if (r instanceof Error) throw r;
    if (r === "json") return new Response("<html>", { status: 200 });
    if (r === undefined) throw new Error("teste: rota nao prevista " + (init.method ?? "GET") + " " + u.pathname);
    if (r.status === 204) return new Response(null, { status: 204 });   // sem corpo, como a Apify no DELETE
    return new Response(JSON.stringify(r.body ?? {}), { status: r.status ?? 200 });
  };
  return seen;
}
const timeoutErr = () => Object.assign(new Error("timeout"), { name: "TimeoutError" });

// Linha do ator de perfil como a 3.1 mediu, com texto SENTINELA nos campos que nao podem sair daqui.
const SENT = "TEXTO-PRIVADO-DO-PERFIL";
const perfil = (pid, extra = {}) => ({
  originalQuery: { publicIdentifier: pid }, publicIdentifier: pid, firstName: SENT, lastName: SENT, about: SENT,
  emails: [SENT + "@x.com"], headline: SENT, photo: "https://x/" + SENT,
  location: { linkedinText: "Sao Paulo", parsed: { text: "Sao Paulo, Brasil" } },
  currentPosition: [{ position: "CTO", companyName: "Acme", companyLinkedinUrl: "https://www.linkedin.com/company/acme/", description: SENT }],
  experience: [{ position: "CTO", companyName: "Acme", companyLinkedinUrl: "https://www.linkedin.com/company/acme/",
                 startDate: { month: "Jan", year: 2020, text: "Jan 2020" }, endDate: { text: "Present" }, description: SENT }],
  education: [{ schoolName: "USP", degree: "BSc", fieldOfStudy: "CS", period: "2010 - 2014", description: SENT }],
  skills: [{ name: "Java", positions: [SENT] }, { name: "Go" }],
  ...extra,
});
const RUN_OK = (status, extra = {}) => ({ data: { id: "ApRun1", defaultDatasetId: "Ds1", status, ...extra } });

const call = (body, headers = { "x-li-secret": "s3cr3t" }, now) =>
  edge.handler(new Request("https://x/functions/v1/ob-cx-enrich", {
    method: "POST", headers: { "Content-Type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  }), now);
const run = async (body, headers, now) => {
  const r = await call(body, headers, now);
  return { status: r.status, body: await r.json() };
};

const RESERVA = (kind, extra = {}) => ({
  data: { nada_a_fazer: false, run_id: RUN, kind, actor: kind === "profile" ? "harvestapi~linkedin-profile-scraper" : "harvestapi~linkedin-company",
          itens: 2, teto_do_run_usd: kind === "profile" ? 0.008 : 0.0081, chaves: kind === "profile" ? ["ana", "bruno"] : ["acme", "globex"], auto: false, ...extra },
});
// Reserva que lanca UM run de perfil e depois diz "nada a fazer".
const umPerfil = (extra) => {
  let n = 0;
  return (a) => (a.p_kind === "profile" && !a.p_dry_run && n++ === 0 ? RESERVA("profile", extra) : { data: { nada_a_fazer: true, bloqueio: a.p_kind === "company" ? "aguardando_perfis" : null } });
};

// ── 6. testes -----------------------------------------------------------------
console.log("ob-cx-enrich");

await t("01 sem header: 401 SEM tocar banco nem Apify", async () => {
  makeDb(); const a = makeApify(() => undefined);
  const r = await run({ action: "plan", round_id: ROUND }, {});
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]); eq(a.reqs.length, 0); eq(clientsCriados, 0);
});

await t("02 segredo errado: 401 SEM tocar banco nem Apify", async () => {
  makeDb(); const a = makeApify(() => undefined);
  const r = await run({ action: "start", round_id: ROUND, dry_run: false }, { "x-li-secret": "errado" });
  eq(r.status, 401); eq(a.reqs.length, 0); eq(clientsCriados, 0);
});

await t("03 secret_ausente (configuracao) e nomeado: LI_PUSH_SECRET e APIFY_API_TOKEN", async () => {
  makeDb(); makeApify(() => undefined);
  ENV.delete("LI_PUSH_SECRET");
  let r = await run({ action: "plan", round_id: ROUND });
  eq([r.status, r.body.motivo, r.body.natureza, r.body.detalhe.segredo], [500, "secret_ausente", "configuracao", "LI_PUSH_SECRET"]);
  ENV = new Map(Object.entries(ENV_PADRAO)); ENV.delete("APIFY_API_TOKEN");
  r = await run({ action: "plan", round_id: ROUND });
  eq([r.body.motivo, r.body.detalhe.segredo], ["secret_ausente", "APIFY_API_TOKEN"]); eq(clientsCriados, 0);
});

await t("04 pedido invalido: acao, round_id e dry_run; so o poll dispensa round_id", async () => {
  makeDb({ runs: [] }); makeApify(() => undefined);
  eq((await run({ action: "list", round_id: ROUND })).body.motivo, "acao_invalida");
  eq((await run({ action: "start" })).body.motivo, "round_id_invalido");
  eq((await run({ action: "plan", round_id: "x" })).body.motivo, "round_id_invalido");
  eq((await run({ action: "start", round_id: ROUND, dry_run: "nao" })).body.motivo, "dry_run_invalido");
  const p = await run({ action: "poll" });
  eq([p.status, p.body.ok, p.body.action], [200, true, "poll"]);
});

await t("05 plan e READ-ONLY: so ob_cx_enrich_plan, zero chamada a Apify, contrato {reuso, a_buscar, custo_projetado, runs}", async () => {
  const db = makeDb(); const a = makeApify(() => undefined);
  const r = await run({ action: "plan", round_id: ROUND });
  eq(a.reqs.length, 0); eq(db.calls.map((c) => c.name), ["ob_cx_enrich_plan"]);
  eq([r.body.reuso, r.body.a_buscar, r.body.custo_projetado, r.body.runs], [3, 2, PLAN.custo_projetado, []]);
});

await t("06 start sem dry_run e SIMULACAO: reservas em dry_run, zero POST na Apify", async () => {
  const db = makeDb(); const a = makeApify(() => undefined);
  const r = await run({ action: "start", round_id: ROUND });
  eq(r.body.dry_run, true); eq(a.reqs.length, 0);
  const rs = calls(db, "ob_cx_enrich_reserve");
  eq(rs.map((c) => [c.args.p_kind, c.args.p_dry_run]), [["profile", true], ["company", true]]);
});

await t("07 start real: run ASSINCRONO com teto e maxItems no proprio run, profileScraperMode fixado, token no header", async () => {
  const db = makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil() } });
  const a = makeApify((m, p) => (m === "POST" && p === "/v2/acts/harvestapi~linkedin-profile-scraper/runs" ? { status: 201, body: RUN_OK("READY") } : undefined));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(r.body.ok, true);
  eq(a.reqs.length, 1);
  const q = a.reqs[0];
  ok(!q.path.includes("run-sync"), "caminho sincrono");
  eq([q.qs.maxItems, q.qs.maxTotalChargeUsd], ["2", "0.008"]);
  eq(q.body, { profileScraperMode: edge.MODO_PERFIL, publicIdentifiers: ["ana", "bruno"] });
  eq(edge.MODO_PERFIL, "Profile details no email ($4 per 1k)");
  ok(!q.url.includes("tok-apify"), "token na URL"); eq(q.auth, "Bearer tok-apify-SEGREDO");
  const st = calls(db, "ob_cx_enrich_started")[0].args;
  eq([st.p_apify_run_id, st.p_dataset_id, st.p_dry_run], ["ApRun1", "Ds1", false]);
  eq(r.body.runs[0].status, "rodando");
});

await t("08 runInput: perfil SEMPRE com profileScraperMode; empresa por URL da pagina (campo companies)", async () => {
  eq(Object.keys(edge.runInput("profile", ["x"])).sort(), ["profileScraperMode", "publicIdentifiers"]);
  eq(edge.runInput("profile", []).profileScraperMode, edge.MODO_PERFIL);
  eq(edge.runInput("company", ["acme", "123"]), { companies: ["https://www.linkedin.com/company/acme/", "https://www.linkedin.com/company/123/"] });
});

await t("09 Apify 401 no inicio: token_recusado (configuracao), run_fail gravado, e PARA (nao reserva de novo)", async () => {
  let reservas = 0;
  const db = makeDb({ rpc: { ob_cx_enrich_reserve: (a) => (a.p_kind === "profile" && reservas++ < 5 ? RESERVA("profile") : { data: { nada_a_fazer: true } }) } });
  const a = makeApify(() => ({ status: 401, body: { error: { type: "token-not-valid", message: "x" } } }));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(a.reqs.length, 1, "POSTs"); eq(reservas, 1, "reservas");
  eq(calls(db, "ob_cx_enrich_run_fail")[0].args.p_error_code, "token_recusado");
  eq([r.status, r.body.ok, r.body.parou_por, r.body.runs[0].motivo], [502, false, "token_recusado", "token_recusado"]);   // review m10
});

await t("10 POST de inicio sem resposta (rede ou silencio): inicio_incerto — o teto fica preso", async () => {
  for (const erro of [new TypeError("fetch failed"), timeoutErr()]) {
    const db = makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil() } });
    makeApify(() => erro);
    const r = await run({ action: "start", round_id: ROUND, dry_run: false });
    const f = calls(db, "ob_cx_enrich_run_fail")[0].args;
    eq(f.p_error_code, "inicio_incerto"); eq(r.body.runs[0].motivo, "inicio_incerto");
    eq(calls(db, "ob_cx_enrich_started").length, 0);
  }
});

await t("11 classificacao: 429 transitorio, 402 sem saldo, 400 com tipo = apify_recusou, 5xx transitorio", async () => {
  eq(edge.classifyApify(429, null), "http_429"); eq(edge.FALHAS.http_429.natureza, "transitorio");
  eq(edge.classifyApify(402, null), "apify_sem_saldo"); eq(edge.FALHAS.apify_sem_saldo.natureza, "configuracao");
  eq(edge.classifyApify(400, "max-total-charge-usd-below-minimum"), "apify_recusou");
  eq(edge.classifyApify(503, null), "http_5xx"); eq(edge.classifyApify(403, null), "token_recusado");
  const db = makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil() } });
  makeApify(() => ({ status: 429, body: {} }));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(calls(db, "ob_cx_enrich_run_fail")[0].args.p_error_code, "http_429"); eq(r.body.runs[0].motivo, "http_429");
});

await t("12 o banco recusa o run ja criado na Apify (cancelado no meio): a edge ABORTA o run orfao", async () => {
  makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil(), ob_cx_enrich_started: () => ({ error: { code: "22023", message: "estado_invalido: x" } }) } });
  const a = makeApify((m, p) => (p.endsWith("/runs") ? { status: 201, body: RUN_OK("READY") } : p === "/v2/actor-runs/ApRun1/abort" ? { status: 200, body: {} } : undefined));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(a.reqs.map((q) => q.path), ["/v2/acts/harvestapi~linkedin-profile-scraper/runs", "/v2/actor-runs/ApRun1/abort"]);
  eq([r.body.runs[0].status, r.body.runs[0].abortado], ["orfao", true]);
});

const RUN_ABERTO = (extra = {}) => ({ id: RUN, round_id: ROUND, kind: "profile", status: "rodando", apify_run_id: "ApRun1", dataset_id: "Ds1", harvest_offset: 0, created_at: new Date().toISOString(), ...extra });
const ANTIGO = new Date(Date.now() - 10 * 60_000).toISOString();

await t("13 poll com run RUNNING: grava so o status, nao le o dataset", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()] });
  const a = makeApify((m, p) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("RUNNING") } : undefined));
  const r = await run({ action: "poll" });
  eq(a.reqs.map((q) => q.path), ["/v2/actor-runs/ApRun1"]);
  const h = calls(db, "ob_cx_enrich_harvest")[0].args;
  eq([h.p_apify_status, h.p_items, h.p_final], ["RUNNING", [], false]); eq(r.body.runs[0].status, "rodando");
});

await t("14 poll SUCCEEDED: paginas pelo offset com `fields`, linha REDUZIDA, e fechamento com o custo lido do run", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()] });
  const pagina = (off) => Array.from({ length: off === 0 ? 100 : 7 }, (_, i) => perfil("p" + (off + i)));
  const a = makeApify((m, p, u) => {
    if (p === "/v2/actor-runs/ApRun1") return { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO, usageTotalUsd: 0.428,
      chargedEventCounts: { profile: 107, profile_with_email: 0 },
      pricingInfo: { pricingPerEvent: { actorChargeEvents: { profile: { eventPriceUsd: 0.004 }, profile_with_email: { eventPriceUsd: 0.01 } } } } }) };
    if (p === "/v2/datasets/Ds1/items") return porOffset({ 0: pagina(0), 100: pagina(100) })(u);
  });
  const r = await run({ action: "poll" });
  const ds = a.reqs.filter((q) => q.path === "/v2/datasets/Ds1/items");
  // review m3: a pagina curta (7) NAO e o fim - so a vazia; e sem `clean` (o offset e o do dataset cru)
  eq(ds.map((q) => q.qs.offset), ["0", "100", "107"]); eq(ds[0].qs.fields, edge.FIELDS.profile); eq(ds[0].qs.clean, undefined);
  const hs = calls(db, "ob_cx_enrich_harvest");
  eq(hs.map((h) => [h.args.p_offset, h.args.p_items.length, h.args.p_final]), [[0, 100, false], [100, 7, false], [107, 0, true]]);
  const linha = hs[0].args.p_items[0];
  eq(Object.keys(linha).sort(), ["atual", "competencias", "consulta", "experiencia", "formacao", "location", "retornado"]);
  eq([linha.consulta, linha.atual[0].companyLinkedinUrl, linha.experiencia[0].fim, linha.competencias], ["p0", "https://www.linkedin.com/company/acme/", "Present", ["Java", "Go"]]);
  const custo = hs[2].args.p_custo;
  eq([custo.usage_total_usd, custo.eventos_usd], [0.428, 0.428]);
  eq([r.body.runs[0].status, r.body.runs[0].custo_usd], ["colhido", 0.008]);
});

await t("15 a cobranca assenta DEPOIS do fim: finishedAt de 30 s atras = aguardando_cobranca, sem fechar o run", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()] });
  makeApify((m, p, u) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("SUCCEEDED", { finishedAt: new Date(Date.now() - 30_000).toISOString() }) }
                     : p === "/v2/datasets/Ds1/items" ? porOffset({ 0: [perfil("ana")] })(u) : undefined));
  const r = await run({ action: "poll" });
  eq(calls(db, "ob_cx_enrich_harvest").map((h) => h.args.p_final), [false]);
  eq(r.body.runs[0].status, "aguardando_cobranca");
});

await t("16 SUCCEEDED com dataset VAZIO: o fechamento acontece (a RPC decide zero_linhas), nunca 'nada a fazer'", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()], rpc: { ob_cx_enrich_harvest: (a) => ({ data: a.p_final ? { status: "falhou", motivo: "zero_linhas" } : {} }) } });
  makeApify((m, p) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO }) }
                     : p === "/v2/datasets/Ds1/items" ? { body: [] } : undefined));
  const r = await run({ action: "poll" });
  const h = calls(db, "ob_cx_enrich_harvest");
  eq(h.map((x) => [x.args.p_offset, x.args.p_final]), [[0, true]]);
  eq([r.body.runs[0].status, r.body.runs[0].motivo], ["falhou", "zero_linhas"]);
});

await t("17 run FAILED: passa o status para a RPC fechar (apify_run_failed) e colhe o que o dataset tiver", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()], rpc: { ob_cx_enrich_harvest: (a) => ({ data: a.p_final ? { status: "falhou", motivo: "apify_run_failed", marcados_sem_dado: 1 } : { harvest_offset: a.p_offset + a.p_items.length } }) } });
  makeApify((m, p, u) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("FAILED", { finishedAt: ANTIGO }) }
                     : p === "/v2/datasets/Ds1/items" ? porOffset({ 0: [perfil("ana")] })(u) : undefined));
  const r = await run({ action: "poll" });
  eq(calls(db, "ob_cx_enrich_harvest").map((h) => [h.args.p_apify_status, h.args.p_final]), [["FAILED", false], ["FAILED", true]]);
  eq([r.body.runs[0].motivo, r.body.runs[0].marcados_sem_dado], ["apify_run_failed", 1]);
});

await t("18 pagina repetida: a colheita retoma do harvest_offset que o banco devolveu", async () => {
  // O banco ja estava em 150 (outra colheita andou): a proxima pagina tem de vir de 150, nao de 0 + 100.
  const db = makeDb({ runs: [RUN_ABERTO({ harvest_offset: 0 })], rpc: { ob_cx_enrich_harvest: (a) => ({ data:
    a.p_final ? { status: "colhido" } : a.p_offset === 0 ? { pagina_repetida: true, harvest_offset: 150 } : { harvest_offset: a.p_offset + a.p_items.length } }) } });
  const a = makeApify((m, p, u) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO }) }
    : p === "/v2/datasets/Ds1/items" ? porOffset({ 0: Array.from({ length: 100 }, (_, i) => perfil("a" + i)), 150: [perfil("z")] })(u) : undefined));
  await run({ action: "poll" });
  eq(a.reqs.filter((q) => q.path.endsWith("/items")).map((q) => q.qs.offset), ["0", "150", "151"]);
  eq(calls(db, "ob_cx_enrich_harvest").map((h) => h.args.p_offset), [0, 150, 151]);
});

await t("19 teto de TEMPO: para antes de estourar a parede e devolve reinvocar (retomada pelo offset)", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()] });
  let clock = 0;
  const now = () => clock;
  // 25 s por chamada: GET do run (25) + 1a pagina (50). Com o orcamento de 40 s (review M4) a 2a pagina ja nao
  // cabe: tem de parar ANTES de pedi-la.
  const a = makeApify((m, p, u) => { clock += 25_000; return p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO }) }
    : p === "/v2/datasets/Ds1/items" ? { body: Number(u.searchParams.get("offset")) < 300 ? Array.from({ length: 100 }, (_, i) => perfil("x" + i)) : [] } : undefined; });
  const r = await run({ action: "poll" }, undefined, now);
  eq(r.body.reinvocar, true); eq([r.body.runs[0].status, r.body.runs[0].harvest_offset], ["colhendo", 100]);
  eq(a.reqs.filter((q) => q.path.includes("datasets")).length, 1, "paginas pedidas depois do tempo");
  eq(calls(db, "ob_cx_enrich_harvest").filter((h) => h.args.p_final).length, 0, "fechou sem terminar");
});

await t("20 run reservado sem runId ha mais de 5 min: inicio_incerto; recente: fica", async () => {
  const db = makeDb({ runs: [RUN_ABERTO({ status: "iniciado", apify_run_id: null, created_at: ANTIGO }),
                             RUN_ABERTO({ id: "r2", status: "iniciado", apify_run_id: null, created_at: new Date(Date.now() - 2 * 60_000).toISOString() })] });
  const a = makeApify(() => undefined);
  const r = await run({ action: "poll" });
  eq(a.reqs.length, 0); eq(calls(db, "ob_cx_enrich_run_fail").map((c) => [c.args.p_run_id, c.args.p_error_code]), [[RUN, "inicio_incerto"]]);
  eq(r.body.runs.map((x) => x.status), ["falhou", "iniciado"]);
});

await t("21 empresas depois dos perfis: o poll pede a reserva AUTO de cada rodada em enriquecendo e lanca o run", async () => {
  const db = makeDb({ runs: [], rounds: [{ id: ROUND, phase: "enriquecendo" }],
                      rpc: { ob_cx_enrich_reserve: (a) => (a.p_auto ? RESERVA("company", { auto: true }) : { data: { nada_a_fazer: true } }) } });
  const a = makeApify((m, p) => (p === "/v2/acts/harvestapi~linkedin-company/runs" ? { status: 201, body: RUN_OK("READY") } : undefined));
  const r = await run({ action: "poll" });
  const res = calls(db, "ob_cx_enrich_reserve")[0].args;
  eq([res.p_kind, res.p_auto, res.p_dry_run], ["company", true, false]);
  eq(a.reqs[0].body, { companies: ["https://www.linkedin.com/company/acme/", "https://www.linkedin.com/company/globex/"] });
  eq(r.body.runs[0].status, "rodando");
});

await t("22 cancel: dry_run por padrao nao aborta nada; gravando, aborta cada run na Apify", async () => {
  const ab = { data: { abortar: [{ run_id: RUN, apify_run_id: "ApRun1" }], runs_nao_iniciados: 1 } };
  let db = makeDb({ rpc: { ob_cx_enrich_cancel: () => ab } });
  let a = makeApify(() => undefined);
  let r = await run({ action: "cancel", round_id: ROUND });
  eq(a.reqs.length, 0); eq(calls(db, "ob_cx_enrich_cancel")[0].args.p_dry_run, true); eq(r.body.runs[0].status, "seria_abortado");
  db = makeDb({ rpc: { ob_cx_enrich_cancel: () => ab } });
  a = makeApify((m, p) => (m === "POST" && p === "/v2/actor-runs/ApRun1/abort" ? { body: {} } : undefined));
  r = await run({ action: "cancel", round_id: ROUND, dry_run: false });
  eq(a.reqs.map((q) => q.path), ["/v2/actor-runs/ApRun1/abort"]); eq([r.body.runs[0].status, r.body.runs_nao_iniciados], ["abortado", 1]);
});

await t("23 recusa nomeada do banco vira motivo da edge (relistar_antes, teto_insuficiente); PGRST000 e transitorio", async () => {
  makeDb({ rpc: { ob_cx_enrich_reserve: () => ({ error: { code: "22023", message: "relistar_antes: queda" } }) } });
  makeApify(() => undefined);
  let r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq([r.status, r.body.motivo, r.body.natureza], [409, "relistar_antes", "dado"]);
  makeDb({ rpc: { ob_cx_enrich_reserve: () => ({ error: { code: "22023", message: "teto_insuficiente: 811 itens" } }) } });
  r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(r.body.motivo, "teto_insuficiente");
  eq(edge.rpcFailure({ code: "PGRST000" }).motivo, "db_indisponivel");
  eq(edge.rpcFailure({ code: "22023", message: "codigo_novo: x" }).motivo, "recusa_do_banco");
  eq(edge.rpcFailure({ code: "55P03" }).motivo, "db_indisponivel");
});

await t("24 custoDoRun: soma contagem x preco por evento e le usageTotalUsd", async () => {
  const c = edge.custoDoRun({ usageTotalUsd: 0.00405, startedAt: "2026-10-14T23:12:59.463Z", finishedAt: "2026-10-14T23:13:17.114Z",
    chargedEventCounts: { "apify-actor-start": 1, "apify-default-dataset-item": 1 },
    pricingInfo: { pricingPerEvent: { actorChargeEvents: { "apify-actor-start": { eventPriceUsd: 0.00005 }, "apify-default-dataset-item": { eventPriceUsd: 0.004 } } } } });
  eq([c.usage_total_usd, c.eventos_usd, c.finished_at], [0.00405, 0.00405, "2026-10-14T23:13:17.114Z"]);
  eq(edge.custoDoRun({}).usage_total_usd, null);
});

await t("25 pickCompany: casa pelo originalQuery.search, sede pelo headquarter, faixa so numerica", async () => {
  const c = edge.pickCompany({ originalQuery: { search: "https://www.linkedin.com/company/acme/", location: "" }, linkedinUrl: "https://www.linkedin.com/company/acme",
    universalName: "acme", name: "Acme", industries: [{ name: "Software" }], employeeCount: 120, employeeCountRange: { start: 51, end: 200 },
    locations: [{ headquarter: false, parsed: { text: "Rio" } }, { headquarter: true, parsed: { text: "Sao Paulo" } }],
    website: "https://acme.com", description: SENT, phone: SENT });
  eq(c, { consulta: "https://www.linkedin.com/company/acme/", retornado: "https://www.linkedin.com/company/acme", universalName: "acme", name: "Acme",
          industry: "Software", employeeCount: 120, employeeCountRange: { start: 51, end: 200 }, hq: "Sao Paulo", website: "https://acme.com" });
});

await t("26 LGPD: nem a resposta, nem o log, nem o que vai ao banco levam texto que nao decide (about, e-mail, descricao)", async () => {
  const db = makeDb({ runs: [RUN_ABERTO()] });
  makeApify((m, p, u) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO }) }
                     : p === "/v2/datasets/Ds1/items" ? porOffset({ 0: [perfil("ana"), perfil("bia")] })(u) : undefined));
  const r = await run({ action: "poll" });
  ok(!JSON.stringify(r.body).includes(SENT), "resposta vazou");
  ok(!logs.join("\n").includes(SENT), "log vazou");
  ok(!JSON.stringify(db.calls).includes(SENT), "o banco recebeu texto que nao decide");
});

await t("27 FRONTEIRA: nenhuma chamada fora de api.apify.com, e nenhuma rota sincrona", async () => {
  makeDb({ runs: [RUN_ABERTO()], rpc: { ob_cx_enrich_reserve: umPerfil() } });
  const a = makeApify((m, p) => (p.endsWith("/runs") ? { status: 201, body: RUN_OK("READY") } : p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("RUNNING") } : undefined));
  await run({ action: "start", round_id: ROUND, dry_run: false });
  await run({ action: "poll" });
  ok(a.reqs.length >= 2); ok(a.reqs.every((q) => /^\/v2\/(acts\/[^/]+\/runs|actor-runs\/\w+(\/abort)?|datasets\/\w+(\/items)?)$/.test(q.path)), JSON.stringify(a.reqs.map((q) => q.path)));
});

await t("28 limite: o start pede SO o limite, num run so (piloto de 5 sem abrir a rede); limite invalido e recusado", async () => {
  let n = 0;
  const db = makeDb({ rpc: { ob_cx_enrich_reserve: (a) => (a.p_kind === "profile" && n++ < 3 ? RESERVA("profile", { itens: a.p_max_items }) : { data: { nada_a_fazer: true } }) } });
  const a = makeApify((m, p) => (p.endsWith("/runs") ? { status: 201, body: RUN_OK("READY") } : undefined));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false, limite: 5 });
  const rs = calls(db, "ob_cx_enrich_reserve").filter((c) => c.args.p_kind === "profile");
  eq([rs.length, rs[0].args.p_max_items], [1, 5]); eq(a.reqs.length, 1); eq(r.body.runs[0].status, "rodando");
  for (const lim of [0, 1001, 2.5, "5"]) {
    eq((await run({ action: "start", round_id: ROUND, limite: lim })).body.motivo, "limite_invalido", "limite " + lim);
  }
});

await t("29 review M6: o start RECUSA quando o pior caso (perfis + empresas) nao cabe no saldo - zero reserva, zero POST", async () => {
  const pobre = { ...PLAN, orcamento: { saldo_usd: 0.01 } };
  const db = makeDb({ rpc: { ob_cx_enrich_plan: () => ({ data: pobre }), ob_cx_enrich_reserve: umPerfil() } });
  const a = makeApify(() => undefined);
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq([r.status, r.body.motivo, r.body.natureza], [409, "teto_insuficiente", "dado"]);
  eq(calls(db, "ob_cx_enrich_reserve").length, 0); eq(a.reqs.length, 0);
  // com limite pequeno o pior caso e o do limite: 1 x (0,004 + 0,004) + 0,00005 cabe em 0,01
  const r2 = await run({ action: "start", round_id: ROUND, dry_run: true, limite: 1 });
  eq([r2.body.cabe_no_teto, r2.body.pior_caso_usd], [true, 0.00805]);
});

await t("30 review M3: o started devolve cancelar (a rodada cancelou durante o POST) - a edge aborta o run na hora", async () => {
  makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil(), ob_cx_enrich_started: (x) => ({ data: { run_id: x.p_run_id, status: "rodando", cancelar: true } }) } });
  const a = makeApify((m, p) => (p.endsWith("/runs") ? { status: 201, body: RUN_OK("READY") } : p === "/v2/actor-runs/ApRun1/abort" ? { body: {} } : undefined));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(a.reqs.map((q) => q.path), ["/v2/acts/harvestapi~linkedin-profile-scraper/runs", "/v2/actor-runs/ApRun1/abort"]);
  eq([r.body.runs[0].status, r.body.runs[0].abortado], ["cancelado_no_inicio", true]);
});

await t("31 review m7 (LGPD): fechado o run, o dataset e APAGADO na Apify; falha no DELETE nao derruba a colheita", async () => {
  for (const okDelete of [true, false]) {
    makeDb({ runs: [RUN_ABERTO()] });
    const a = makeApify((m, p, u) => (p === "/v2/actor-runs/ApRun1" ? { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO }) }
      : p === "/v2/datasets/Ds1/items" ? porOffset({ 0: [perfil("ana")] })(u)
      : m === "DELETE" && p === "/v2/datasets/Ds1" ? (okDelete ? { status: 204, body: {} } : { status: 500, body: {} }) : undefined));
    const r = await run({ action: "poll" });
    eq(a.reqs.filter((q) => q.method === "DELETE").map((q) => q.path), ["/v2/datasets/Ds1"]);
    eq([r.body.runs[0].status, r.body.runs[0].dataset_apagado], ["colhido", okDelete]);
  }
});

await t("32 review M4: orcamento de tempo de 40 s - com o pior caso depois da ultima checagem fica abaixo dos 150 s", async () => {
  eq(edge.TIME_BUDGET_MS, 40_000);
  ok(edge.TIME_BUDGET_MS + 15_000 + 30_000 + 15_000 + 30_000 + 15_000 < 150_000);
});

await t("33 review m6: 2xx SEM id no inicio e inicio_incerto (o teto e as chaves ficam presos), nunca uma falha que libera", async () => {
  const db = makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil() } });
  makeApify((m, p) => (p.endsWith("/runs") ? { status: 201, body: { data: { status: "READY" } } } : undefined));
  const r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq(calls(db, "ob_cx_enrich_run_fail").map((c) => c.args.p_error_code), ["inicio_incerto"]);
  eq(calls(db, "ob_cx_enrich_started").length, 0);
  eq([r.body.runs[0].status, r.body.runs[0].motivo], ["falhou", "inicio_incerto"]);
});

await t("34 review m6: `abortado` diz a verdade - abort que falha volta false (orfao e cancelado_no_inicio)", async () => {
  const abortFalha = (m, p) => (p.endsWith("/runs") ? { status: 201, body: RUN_OK("READY") } : p === "/v2/actor-runs/ApRun1/abort" ? { status: 500, body: {} } : undefined);
  makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil(), ob_cx_enrich_started: () => ({ error: { code: "22023", message: "estado_invalido: x" } }) } });
  makeApify(abortFalha);
  let r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq([r.body.runs[0].status, r.body.runs[0].abortado], ["orfao", false]);
  makeDb({ rpc: { ob_cx_enrich_reserve: umPerfil(), ob_cx_enrich_started: (x) => ({ data: { run_id: x.p_run_id, status: "rodando", cancelar: true } }) } });
  makeApify(abortFalha);
  r = await run({ action: "start", round_id: ROUND, dry_run: false });
  eq([r.body.runs[0].status, r.body.runs[0].abortado], ["cancelado_no_inicio", false]);
});

await t("35 review M4: o encadeamento de empresas checa o tempo ANTES de cada rodada (nao reserva depois do orcamento)", async () => {
  let clock = 0;
  const db = makeDb({ runs: [], rounds: [{ id: ROUND, phase: "enriquecendo" }, { id: "r-2", phase: "enriquecendo" }],
                      rpc: { ob_cx_enrich_reserve: () => { clock += 45_000; return { data: { nada_a_fazer: true, bloqueio: null } }; } } });
  makeApify(() => undefined);
  const r = await run({ action: "poll" }, undefined, () => clock);
  eq(calls(db, "ob_cx_enrich_reserve").map((c) => c.args.p_round_id), [ROUND]);
  eq(r.body.reinvocar, true);
});

await t("36 review m6: o cliente do banco corta a chamada em DB_TIMEOUT_MS (signal em todo fetch do supabase-js)", async () => {
  makeDb(); makeApify(() => undefined);
  await run({ action: "plan", round_id: ROUND });
  const f = opcoesDoCliente?.global?.fetch;
  ok(typeof f === "function", "createClient sem fetch com timeout");
  let visto = null;
  const orig = globalThis.fetch;
  globalThis.fetch = async (_u, init) => { visto = init?.signal ?? null; return new Response("{}"); };
  try { await f("https://example.supabase.co/rest/v1/rpc/x", {}); } finally { globalThis.fetch = orig; }
  ok(visto instanceof AbortSignal, "fetch do banco sem signal");
  eq(edge.DB_TIMEOUT_MS, 15_000);
});

await t("37 review M4: dataset lido e o tempo acabou - para ANTES do GET de custo e do fechamento (reinvocar)", async () => {
  let clock = Date.now();   // relogio real de base: o finishedAt ANTIGO tem de ficar mais de 60 s para tras
  const db = makeDb({ runs: [RUN_ABERTO()] });
  // GET do run +5 s, 1a pagina +5 s (1 linha), pagina vazia +35 s: 45 s > 40 s quando o dataset acaba
  const a = makeApify((m, p, u) => {
    if (p === "/v2/actor-runs/ApRun1") { clock += 5_000; return { body: RUN_OK("SUCCEEDED", { finishedAt: ANTIGO }) }; }
    if (p === "/v2/datasets/Ds1/items") { const o = u.searchParams.get("offset"); clock += o === "0" ? 5_000 : 35_000; return { body: o === "0" ? [perfil("ana")] : [] }; }
    return undefined;
  });
  const r = await run({ action: "poll" }, undefined, () => clock);
  eq(a.reqs.filter((q) => q.path === "/v2/actor-runs/ApRun1").length, 1, "GETs do run");
  eq(calls(db, "ob_cx_enrich_harvest").filter((h) => h.args.p_final).length, 0, "fechou depois do tempo");
  eq([r.body.runs[0].status, r.body.runs[0].reinvocar, r.body.reinvocar], ["colhendo", true, true]);
});

// ── 7. placar -----------------------------------------------------------------
console.log(`\nPLACAR 011 (edge ob-cx-enrich): ${pass}/${pass + fails.length} OK`);
if (fails.length) { console.log("FALHARAM: " + fails.join(" | ")); process.exit(1); }
