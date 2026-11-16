// =============================================================================
// 043_ob_cx_site.unit.test.mjs - suite da edge ob-cx-site (tarefas 3.0 e 4.0 de prd-site-empresa-e-ofertas)
//
// Mesmo harness das 008/011/020: o PROPRIO edge-functions/ob-cx-site/index.ts carregado no Node 24 (type-stripping
// nativo), com o import remoto trocado por um stub, um `Deno` global, um RELOGIO FALSO (handler(req, now, dormir)) e
// `fetch` FALSO que AFIRMA O HOST: so api.crawl4ai.com, openrouter.ai e o host do site declarado no teste - qualquer
// outro host reprova. O banco falso so roteia RPC (a regra da fila, do cache e do custo e provada nas suites de banco
// 040/042). Aqui se prova o ADAPTADOR: falha fechada, o endereco, o robots.txt (os 12 casos da sonda + 5xx/rede), a
// leitura, a decisao (json_schema strict + require_parameters, sem data_collection), a conferencia de evidencia em
// TODOS os niveis, o RF-11 imposto pelo codigo, as falhas pela natureza (402 para tudo), ritmo/simultaneidade, tempo,
// worker unico e LGPD. Os casos do validador vem do arquivo 042_ob_cx_site_decisao.test.sql (paridade TS x SQL).
// 4.0 (casos 60+): o aprofundamento - escolha de paginas (prioridade, mesma origem, robots, equipe, 20 paginas, 4
// niveis, Crawl-delay), /scrape/batch em NDJSON (custo do resumo do lote, corte no prazo), o resumo pelo Sonnet (deny,
// require_parameters, sem temperature), a conferencia (gancho sem URL cai), o Storage falso (upload, chave, purga) e a
// paridade do validador do resumo com o arquivo 044_ob_cx_site_resumo.test.sql.
// 5.0 (caso 80, e os 24/44/57 ajustados): a rede de protecao do RF-14 - o "nao" de quem e potencial cliente vale e aprofunda.
// 5.0, o achado da integracao (81; edge v11): o deep sem tempo para a faixa.
// Review M3 da 5.0 (82-84; edge v12): o sem_tempo de quem nao caberia nem com o poll inteiro vai `sem_tempo_no_inicio`
// (o banco conta e recua, 045d) e a faixa segue; o de quem so chegou tarde (81, 56, 70, 75, 77) continua `sem_tempo`.
// 9.0 (revisao de 26/10, o leitor local): o codigo mora no plugin (plugins/.../campanha-conexoes/leitor/ob-cx-site.ts =
// a v12 + as bordas do modo local; a v12 publicada fica em edge-functions/ob-cx-site/v12-nuvem.ts). Dois modos:
//   - do ARQUIVO (padrao): o carregador desta suite, como sempre;
//   - CONTRA O LEITOR (OB_CX_SITE_VIA=leitor): o codigo carregado pelo CARREGADOR do leitor (carregar.mjs) e a rede passando
//     pelo ROTEADOR do leitor (rede.mjs): o crawl4ai vai ao endereco do servidor local (127.0.0.1, com o cabecalho proprio e
//     sem a chave da nuvem - a nuvem nunca e chamada), as paginas passam pela conferencia do IP (um DNS falso que diz
//     "publico"). A IA e o banco ficam nas falsas desta suite: o adaptador do claude -p e o cliente da edge fina mudam o
//     contrato por desenho (o 402 do OpenRouter nao existe no claude; o kick vira o laco) e tem a suite propria (058).
//   Os casos 85-90 provam as bordas do modo local (OB_CX_SITE_LOCAL=1): o segredo e o header proprios, a rodada
//   obrigatoria, as fontes locais (US$ 0, sem creditos, com o equivalente em API), os codigos leitor_* e claude_* e o destino
//   interno que a rede do leitor recusa.
//
// Rodar:  node 043_ob_cx_site.unit.test.mjs          (OB_CX_SITE_SRC=<arquivo> roda contra um mutante)
//         OB_CX_SITE_VIA=leitor node 043_ob_cx_site.unit.test.mjs   (contra o leitor)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
// 9.0: o codigo do leitor, no plugin (a edge publicada virou o stub 410)
const LEITOR = join(HERE, "..", "..", "..", "plugins", "outbound-campaigns", "skills", "campanha-conexoes", "leitor");
const SRC = process.env.OB_CX_SITE_SRC ?? join(LEITOR, "ob-cx-site.ts");
const VIA = process.env.OB_CX_SITE_VIA === "leitor";
const SERVIDOR_FALSO = "127.0.0.1:18765";

// ── 1. Deno global ------------------------------------------------------------
const ENV_PADRAO = {
  LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
  CRAWL4AI_API_KEY: "c4-SEGREDO",
  OPENROUTER_API_KEY: "or-SEGREDO",
};
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

// ── 2. carregar a edge --------------------------------------------------------
let clientsCriados = 0;
let opcoesDoCliente = null;
let chaveDoCliente = null;
globalThis.__createClient = (_u, k, opts) => { clientsCriados++; chaveDoCliente = k; opcoesDoCliente = opts ?? null; return globalThis.__sb; };
let edge, rede = null, destinoLeitor = null;
if (VIA) {
  // 9.0: o carregador e o roteador DO LEITOR
  const { carregarEdge } = await import(pathToFileURL(join(LEITOR, "carregar.mjs")).href);
  rede = await import(pathToFileURL(join(LEITOR, "rede.mjs")).href);
  destinoLeitor = await import(pathToFileURL(join(LEITOR, "destino.mjs")).href);
  edge = await carregarEdge({ src: SRC, env: (k) => ENV.get(k), criarCliente: globalThis.__createClient, pasta: mkdtempSync(join(tmpdir(), "cx-site-leitor-")) });
} else {
  const shimmed = readFileSync(SRC, "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
  if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
  const tmp = join(mkdtempSync(join(tmpdir(), "cx-site-")), "index.ts");
  writeFileSync(tmp, shimmed);
  edge = await import(pathToFileURL(tmp).href);
}

// ── 3. mini-runner, relogio falso e logs --------------------------------------
let pass = 0;
const fails = [];
let agora = 1_800_000_000_000;
const now = () => agora;
const dormidas = [];
// atrasoDormir > 0: o sono tambem espera um pouco de tempo REAL (deixa a outra faixa andar antes - o disjuntor)
let atrasoDormir = 0;
const dormir = async (ms) => { dormidas.push(ms); agora += ms; if (atrasoDormir) await new Promise((r) => setTimeout(r, atrasoDormir)); };
const logs = [];
for (const k of ["log", "warn", "error"]) {
  const orig = console[k];
  console[k] = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-site:") ? logs.push(a.join(" ")) : orig(...a));
}
const t = async (name, fn) => {
  ENV = new Map(Object.entries(ENV_PADRAO));
  clientsCriados = 0;
  logs.length = 0;
  dormidas.length = 0;
  atrasoDormir = 0;
  agora += 3_600_000;
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };

// ── 4. a pagina, o modelo e o catalogo ----------------------------------------
const SENT = "TEXTO-SENTINELA-DA-PAGINA-QUE-NUNCA-SAI-DAQUI";
const PAGINA = [
  "# Seguradora Exemplo",
  "Somos uma seguradora com 40 anos de historia, desde 1985 no mercado, presente em todo o Brasil.",
  "[Seguro auto](https://www.empresa.com.br/auto) e residencial para você e sua empresa.",
  "Autorizada pela SUSEP. ![logo](https://www.empresa.com.br/logo.png)",
  `Equipe: ${SENT} ${SENT} ${SENT}`,
].join("\n\n");
const DADOS_OK = () => ({
  situacao_leitura: "lido",
  setor: { valor: "seguros", trecho: "Somos uma seguradora" },
  vende: { valor: "servico", trecho: "Seguro auto e residencial" },
  publico: { valor: "ambos", trecho: "para você e sua empresa" },
  potencial_cliente: { valor: "sim", trecho: "Somos uma seguradora" },
  concorrente: { valor: "nao", trecho: "Seguro auto e residencial" },
  setor_regulado: { valor: "sim", trecho: "Autorizada pela SUSEP" },
  ti_propria: { valor: "nao_da_para_saber", trecho: "" },
  sinais_legado: [{ valor: "desde 1985", trecho: "desde 1985 no mercado" }],
  paises: [{ valor: "BR", trecho: "presente em todo o Brasil" }],
  idioma_site: "pt",
  bom_alvo: { valor: "sim", motivo: "setor_da_oferta", confianca: "media", trecho: "Somos uma seguradora" },
});
const PROMPT = "OFERTAS {{ofertas}} CADASTRO {{cadastro}} URL {{url}} PAGINA <<<{{pagina}}>>> fim";
const CFG = { llm_model: "typesafe/jev-router", temperature: 0, active: true };
const PROMPT_DEEP = "RESUMO OFERTAS {{ofertas}} CADASTRO {{cadastro}} SITE {{url}} PAGINAS {{paginas}} fim";
const CFG_DEEP = { llm_model: "anthropic/claude-sonnet-5.5", temperature: 0, active: true };
const OFERTAS = [
  { id: "agentes-de-ia", name: "Agentes de IA", resolve: "Agentes que automatizam", setores: ["seguros"], porte_minimo: { BR: 200 }, mercados: ["BR"], contraindicacoes: ["A empresa vende chatbot"],
    version: 1, sinais_v2: [{ texto: "SINAL-DO-SITE", onde: "site", peso: "forte" }, { texto: "SINAL-DO-PERFIL", onde: "perfil", peso: "medio" }] },
  { id: "modernizacao-de-legado", name: "Modernizacao de legado", resolve: "Moderniza sistema antigo", setores: ["seguros"], porte_minimo: { BR: 200 }, mercados: ["BR", "US"], contraindicacoes: ["Concorrente"],
    version: 3, sinais_v2: [] },
];
const ROUND = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
let seq = 0;
const item = (url, extra = {}) => ({
  job_id: crypto.randomUUID(), claim_id: crypto.randomUUID(), round_id: ROUND, company_slug: `emp-${++seq}`, etapa: "home",
  tentativas: 1, reserva_usd: 0.032, url_cadastro: url,
  cadastro: { name: "Empresa Exemplo", industry: "Insurance", employee_count: 500, employee_count_range: null, hq_location: "Brazil", website: url, linkedin_url: "https://www.linkedin.com/company/x" },
  site: null, ...extra,
});

// ── 5. banco falso ------------------------------------------------------------
function makeDb({ itens = [], rpc = {}, prompt = PROMPT, cfg = CFG, ofertas = OFERTAS, promptDeep = PROMPT_DEEP, cfgDeep = CFG_DEEP,
                  upload = () => null } = {}) {
  const db = { calls: [], applies: [], selects: [], uploads: [], removes: [] };
  const fila = [...itens];
  const padrao = {
    ob_cx_site_claim: () => { const it = fila.shift(); return { data: { dry_run: false, worker_ocupado: false, itens: it ? [it] : [], entregues: it ? 1 : 0 } }; },
    ob_cx_site_apply: (a) => { db.applies.push(a); return { data: { status: "feito", replay: false } }; },
    ob_cx_site_worker_release: () => ({ data: { dry_run: false, liberado: true } }),
    ob_cx_site_kick: () => ({ data: { chamado: false, motivo: "sem_trabalho" } }),
    ob_cx_site_cancel: (a) => ({ data: { dry_run: a.p_dry_run, cancelados: 2, pendentes: 1, em_voo: 1, presumido_usd: 0.032, rodada_ativa: false } }),
    ob_cx_site_purga_lista: () => ({ data: [] }),
  };
  const sb = {
    from(table) {
      const q = { table, filtros: [] };
      const fonte = () => {
        const deep = q.filtros.some((f) => f[2] === edge.PROMPT_DEEP_ID);
        const pr = deep ? promptDeep : prompt;
        if (table === "prompts") return { data: pr === null ? null : { prompt: pr }, error: null };
        if (table === "prompt_configs") return { data: deep ? cfgDeep : cfg, error: null };
        if (table === "ob_offers_luby") return { data: ofertas, error: null };
        throw new Error("edge leu tabela inesperada: " + table);
      };
      const api = {
        select(c) { q.select = c; return api; },
        eq(c, v) { q.filtros.push(["eq", c, v]); return api; },
        not(c, o, v) { q.filtros.push(["not", c, o, v]); return api; },
        order(c) { q.order = c; return api; },
        async maybeSingle() { db.selects.push(q); return fonte(); },
        then(res, rej) { db.selects.push(q); return Promise.resolve(fonte()).then(res, rej); },
      };
      return api;
    },
    // o Storage falso: grava o que subiu e o que se apagou (upload devolve o erro que o teste mandar)
    storage: { from: (bucket) => ({
      upload: async (path, body, opts) => { db.uploads.push({ bucket, path, body, opts }); const e = upload(path); if (e instanceof Error) throw e; return { data: e ? null : { path }, error: e }; },
      remove: async (paths) => { db.removes.push({ bucket, paths: [...paths] }); return { data: paths.map((name) => ({ name })), error: null }; },
    }) },
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args), t: agora });
      const f = rpc[name] ?? padrao[name];
      if (!f) throw new Error("rpc inesperada: " + name);
      const r = f(args, db);
      if (name === "ob_cx_site_apply" && rpc[name] && !r.error) db.applies.push(args);
      return { data: r.data ?? null, error: r.error ?? null };
    },
  };
  globalThis.__sb = sb;
  return db;
}
const calls = (db, name) => db.calls.filter((c) => c.name === name);

// ── 6. rede falsa: so os hosts do contrato -------------------------------------
const tryJson = (s) => { try { return JSON.parse(s); } catch { return s; } };
const timeoutErr = () => Object.assign(new Error("timeout"), { name: "TimeoutError" });
function resp(r) {
  if (r instanceof Error) throw r;
  if (r === "timeout") throw timeoutErr();
  const body = r.body === undefined || r.body === null ? null : typeof r.body === "string" ? r.body : JSON.stringify(r.body);
  return new Response(r.status >= 300 && r.status < 400 ? null : body, { status: r.status ?? 200, headers: r.headers ?? {} });
}
const c4ok = (markdown = PAGINA, headers = { "x-c4-cost": "0.500", "x-c4-balance": "960.000" }) => ({ status: 200, headers, body: { ok: true, markdown, engine: "fetch" } });
const USO = { cost: 0.0067, prompt_tokens: 3100, completion_tokens: 900, completion_tokens_details: { reasoning_tokens: 620 } };
const iaOk = (dados = DADOS_OK(), extra = {}) => ({ status: 200, body: { model: "google/gemini-3.8-flash", choices: [{ message: { content: JSON.stringify(dados) }, finish_reason: "stop" }], usage: USO, ...extra } });
// um site simples: robots (null = 404), toda outra pagina 200
const site = (robots = null) => (m, u) => u.pathname === "/robots.txt" ? (robots === null ? { status: 404 } : { status: 200, body: robots }) : { status: 200, body: "<html>ok</html>" };

// o lote do crawl4ai: NDJSON em stream - cada linha avanca o relogio falso em `dur` antes de chegar
function ndjson(linhas, dur = 0) {
  const enc = new TextEncoder();
  let i = 0;
  return new ReadableStream({ async pull(ctl) {
    if (i >= linhas.length) { ctl.close(); return; }
    await new Promise((r) => setTimeout(r, 0));
    agora += dur;
    ctl.enqueue(enc.encode(JSON.stringify(linhas[i++]) + "\n"));
  } });
}
function makeNet({ sites = {}, c4 = () => c4ok(), ia = () => iaOk(), lote = null, durC4 = 0, durIA = 0 } = {}) {
  const net = { reqs: [], emVooC4: 0, maxC4: 0 };
  globalThis.fetch = async (url, init = {}) => {
    const u = new URL(String(url));
    const method = init.method ?? "GET";
    const reg = { host: u.hostname, path: u.pathname, url: u.href, method, headers: init.headers ?? {}, body: init.body ? tryJson(init.body) : null, t: agora, redirect: init.redirect };
    net.reqs.push(reg);
    // 9.0, contra o leitor: o crawl4ai e o servidor local (127.0.0.1) - a nuvem nunca; o cabecalho proprio, sem a chave
    if (VIA && u.hostname === "api.crawl4ai.com") throw new Error("o leitor chamou o crawl4ai Cloud");
    if (VIA && u.host === SERVIDOR_FALSO) {
      if (reg.headers["X-Ob-Cx-Leitor"] !== "1" || Object.keys(reg.headers).some((k) => k.toLowerCase() === "authorization")) throw new Error("servidor local sem o cabecalho do leitor, ou com a chave da nuvem");
      reg.host = "api.crawl4ai.com";   // a ponta do crawl4ai (as asercoes contam por ela)
      reg.endereco = u.host;
    }
    if (reg.host === "api.crawl4ai.com") {
      if (method === "POST" && u.pathname === "/scrape/batch" && lote) {
        const r = lote(reg.body, reg);
        if (r.linhas) return new Response(ndjson(r.linhas, r.dur ?? 0), { status: 200, headers: { "content-type": "application/x-ndjson", ...(r.headers ?? {}) } });
        return resp(r);
      }
      if (method !== "POST" || u.pathname !== "/scrape") throw new Error("crawl4ai fora do contrato: " + method + " " + u.pathname);
      net.emVooC4++; net.maxC4 = Math.max(net.maxC4, net.emVooC4);
      await new Promise((r) => setTimeout(r, 1));
      agora += durC4;
      net.emVooC4--;
      return resp(c4(reg.body, reg));
    }
    if (u.hostname === "openrouter.ai") {
      if (method !== "POST" || u.pathname !== "/api/v1/chat/completions") throw new Error("openrouter fora do contrato: " + u.pathname);
      agora += durIA;
      return resp(ia(reg.body, reg));
    }
    const s = sites[u.hostname];
    if (!s) throw new Error("edge chamou host fora do contrato: " + u.hostname);
    return resp(s(method, u, reg));
  };
  if (VIA) {
    // o roteador do leitor na frente da rede falsa: o crawl4ai pelo servidor local, as paginas pela conferencia do IP (o DNS
    // falso diz "publico"; o socket preso e a 058 que prova), a IA passando direto para a falsa desta suite
    const base = globalThis.fetch;
    rede.instalarRotas({ servidor: "http://" + SERVIDOR_FALSO, fetchBase: base, adaptador: (init) => base(rede.OPENROUTER, init),
      destino: destinoLeitor.criarDestino({ resolver: async () => ["93.184.216.34"] }), transporte: (u, init) => base(u.href, init) });
  }
  return net;
}
const de = (net, host) => net.reqs.filter((r) => r.host === host);

const call = (body, headers = { "x-li-secret": "s3cr3t" }, method = "POST") =>
  edge.handler(new Request("https://x/functions/v1/ob-cx-site", { method, headers: { "Content-Type": "application/json", ...headers },
    ...(method === "GET" ? {} : { body: typeof body === "string" ? body : JSON.stringify(body) }) }), now, dormir);
const run = async (body, headers, method) => { const r = await call(body, headers, method); return { status: r.status, body: await r.json() }; };

// uma empresa do comeco ao fim (o caso mais comum)
async function uma(url, { sites, c4, ia, db: dbOpts, env, durC4, durIA, body = {}, extra = {} } = {}) {
  for (const [k, v] of Object.entries(env ?? {})) ENV.set(k, v);
  const it = item(url, extra);
  const db = makeDb({ itens: [it], ...(dbOpts ?? {}) });
  const net = makeNet({ sites: sites ?? { "www.empresa.com.br": site() }, c4, ia, durC4, durIA });
  const r = await run({ action: "poll", ...body });
  const ap = db.applies.find((a) => a.p_job_id === it.job_id);
  return { r, db, net, it, ap, res: ap?.p_resultado, custo: ap?.p_custo ?? [] };
}
const URL0 = "https://www.empresa.com.br/";

// ── 7. testes -----------------------------------------------------------------
console.log("ob-cx-site");

await t("01 sem header: 401 SEM tocar banco nem provedor", async () => {
  makeDb(); const net = makeNet();
  const r = await run({ action: "poll" }, {});
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]); eq(net.reqs.length, 0); eq(clientsCriados, 0);
});

await t("02 segredo errado: 401 SEM tocar banco nem provedor", async () => {
  makeDb(); const net = makeNet();
  const r = await run({ action: "cancel", round_id: ROUND, dry_run: false }, { "x-li-secret": "errado" });
  eq(r.status, 401); eq(net.reqs.length, 0); eq(clientsCriados, 0);
});

await t("03 secret_ausente (configuracao) nomeado: LI_PUSH_SECRET, CRAWL4AI_API_KEY, OPENROUTER_API_KEY; o cancel nao precisa dos provedores", async () => {
  makeDb(); makeNet();
  ENV.delete("LI_PUSH_SECRET");
  let r = await run({ action: "poll" });
  eq([r.status, r.body.motivo, r.body.natureza, r.body.detalhe.segredo], [500, "secret_ausente", "configuracao", "LI_PUSH_SECRET"]);
  for (const k of ["CRAWL4AI_API_KEY", "OPENROUTER_API_KEY"]) {
    ENV = new Map(Object.entries(ENV_PADRAO)); ENV.delete(k);
    r = await run({ action: "poll" });
    eq([r.body.motivo, r.body.detalhe.segredo], ["secret_ausente", k]);
  }
  eq(clientsCriados, 0);
  ENV.delete("CRAWL4AI_API_KEY");
  r = await run({ action: "cancel", round_id: ROUND });
  eq([r.status, r.body.ok], [200, true]);
});

await t("04 pedido invalido: metodo, corpo, acao, round_id, cancel sem rodada, dry_run, limite", async () => {
  makeDb(); makeNet();
  eq((await run(null, undefined, "GET")).status, 405);
  eq((await run("nao e json")).body.motivo, "corpo_invalido");
  eq((await run({ action: "deep" })).body.motivo, "acao_invalida");
  eq((await run({ action: "poll", round_id: "x" })).body.motivo, "round_id_invalido");
  eq((await run({ action: "cancel" })).body.motivo, "round_id_invalido");
  eq((await run({ action: "cancel", round_id: ROUND, dry_run: "nao" })).body.motivo, "dry_run_invalido");
  eq((await run({ action: "poll", limite: 0 })).body.motivo, "limite_invalido");
  eq((await run({ action: "poll", limite: 51 })).body.motivo, "limite_invalido");
});

await t("05 prompt_ausente (marcador faltando, inativo, sem modelo): configuracao ANTES de qualquer claim ou leitura", async () => {
  for (const o of [{ prompt: "sem {{pagina}} so" }, { cfg: { ...CFG, active: false } }, { cfg: { ...CFG, llm_model: "" } }, { prompt: null },
                   { promptDeep: "sem {{paginas}} so" }, { promptDeep: PROMPT }, { cfgDeep: { ...CFG_DEEP, active: false } }, { promptDeep: null }]) {
    const db = makeDb({ itens: [item(URL0)], ...o }); const net = makeNet();
    const r = await run({ action: "poll" });
    eq([r.status, r.body.motivo, r.body.natureza], [500, "prompt_ausente", "configuracao"]);
    eq(r.body.detalhe.prompt_id, "promptDeep" in o || "cfgDeep" in o ? "ob_cx_site_deep_v1" : "ob_cx_site_home_v2", "o prompt que falta e nomeado");
    eq(calls(db, "ob_cx_site_claim").length, 0); eq(net.reqs.length, 0);
  }
});

await t("06 sem oferta ativa no formato 2: configuracao, nenhuma claim; a leitura pede so ativas com setores, por id", async () => {
  let db = makeDb({ ofertas: [] }); makeNet();
  const r = await run({ action: "poll" });
  eq([r.status, r.body.motivo], [409, "sem_oferta_ativa"]); eq(calls(db, "ob_cx_site_claim").length, 0);
  db = makeDb(); makeNet();
  await run({ action: "poll" });
  const q = db.selects.find((s) => s.table === "ob_offers_luby");
  eq(q.filtros, [["eq", "active", true], ["not", "setores", "is", null]]); eq(q.order, "id");
  // 4.0: a leitura traz os sinais e a versao (o deep e por oferta), mas a decisao da home e GERAL - os sinais nao vao ao
  // prompt dela; no deep vao so os que se veem na empresa ou no site (os do perfil da pessoa sao da nota)
  ok(/sinais_v2/.test(q.select) && /version/.test(q.select), "sinais e versao lidos");
  const { net } = await uma(URL0);
  const conteudo = de(net, "openrouter.ai")[0].body.messages[0].content;
  ok(!conteudo.includes("SINAL-DO-SITE") && !conteudo.includes("SINAL-DO-PERFIL"), "os sinais sao da nota, nao da decisao geral");
  const td = JSON.parse(edge.textoOfertas(OFERTAS, true));
  eq([td[0].sinais.map((x) => x.texto), td[1].sinais], [["SINAL-DO-SITE"], []]);
});

await t("07 robots.txt: os 12 casos da sonda (curinga, $, regra mais longa, empate para Allow, ponto literal)", async () => {
  const R = (x) => x.map(([allow, p]) => ({ allow, p }));
  const casos = [
    ["/pt-br/", R([[false, "/api/"], [false, "/*?utm_*"], [false, "/*?ref=*"]]), true],
    ["/pt-br/?utm_source=x", R([[false, "/*?utm_*"]]), false],
    ["/", R([[false, "/_hcms/preview/"], [false, "/*?*hs_preview=*"]]), true],
    ["/pt.html", R([[false, "/app/"], [false, "/*notification"], [false, "/content/dam/*.jpg$"]]), true],
    ["/x/notification", R([[false, "/*notification"]]), false],
    ["/content/dam/a.jpg", R([[false, "/content/dam/*.jpg$"]]), false],
    ["/content/dam/a.jpgx", R([[false, "/content/dam/*.jpg$"]]), true],
    ["/qualquer", R([[false, "/"]]), false],
    ["/app/ok", R([[false, "/app/"], [true, "/app/ok"]]), true],
    ["/app/x", R([[false, "/app/"], [true, "/app/"]]), true],
    ["/aXb", R([[false, "/a.b"]]), true],
    ["/", [], true],
  ];
  for (const [c, r, esp] of casos) eq(edge.permitido(c, r), esp, `permitido(${c})`);
  eq(edge.permitido("/robots.txt", R([[false, "/"]])), true, "o proprio robots.txt e sempre permitido");
});

await t("08 parseRobots (RFC 9309): grupos seguidos, grupos * somados, agente especifico ignorado, sitemap nao fecha grupo, BOM, regra vazia, Crawl-delay", async () => {
  const txt = "\u{FEFF}# comentario\nUser-agent: Googlebot\nDisallow: /so-google\n\nUser-agent: a\nUser-agent: *\nSitemap: https://x/s.xml\nDisallow: /privado # fim\nDisallow:\nCrawl-delay: 5\n\nUser-agent: outro\nDisallow: /outro\n\nUser-agent: *\nAllow: /privado/publico\n";
  const p = edge.parseRobots(txt);
  eq(p.regras, [{ allow: false, p: "/privado" }, { allow: true, p: "/privado/publico" }]);
  eq(p.crawlDelay, 5);
  eq(edge.permitido("/so-google", p.regras), true);
  eq(edge.permitido("/privado/x", p.regras), false);
  eq(edge.permitido("/privado/publico/y", p.regras), true);
  eq(edge.robotsDoMarkdown("```\nUser-agent: \\*\nDisallow: /\\*?utm\\_\\*\n```"), "User-agent: *\nDisallow: /*?utm_*");
});

await t("09 lido com decisao: o pedido ao jev (json_schema strict, require_parameters, SEM data_collection, temperatura do banco), a leitura pelo crawl4ai (chave no header) e o apply", async () => {
  const { r, db, net, it, ap, res, custo } = await uma(URL0);
  eq([r.status, r.body.ok, r.body.lidos, r.body.aprofundar, r.body.processados], [200, true, 1, 1, 1]);
  // o site: o robots.txt ANTES de qualquer GET na origem (m3), e os dois sem seguir sozinhos (m6: salto a mao)
  eq(de(net, "www.empresa.com.br").map((x) => [x.method, x.path, x.redirect]), [["GET", "/robots.txt", "manual"], ["GET", "/", "manual"]]);
  // crawl4ai
  const c4 = de(net, "api.crawl4ai.com");
  eq(c4.length, 1); eq(c4[0].body, { url: URL0, format: "md" }); eq(c4[0].headers.Authorization, VIA ? undefined : "Bearer c4-SEGREDO");
  ok(!c4[0].url.includes("c4-SEGREDO"), "chave fora da URL");
  // OpenRouter
  const ia = de(net, "openrouter.ai");
  eq(ia.length, 1);
  const b = ia[0].body;
  eq([b.model, b.temperature, b.max_tokens, b.response_format.type, b.response_format.json_schema.strict], ["typesafe/jev-router", 0, 5000, "json_schema", true]);
  // m1: o corte cabe no timeout da IA na geracao mais lenta medida (~122 tokens/s): saida longa = saida_cortada, nao aborto pago
  ok(edge.MAX_TOKENS_IA / (edge.IA_MS / 1000) <= 122 && edge.MAX_TOKENS_IA >= 4000, "max_tokens x IA_MS");
  eq(b.provider, { require_parameters: true });
  eq(b.reasoning ?? null, edge.RACIOCINIO, "o esforco de raciocinio e o da constante");
  eq(b.response_format.json_schema.schema.properties.bom_alvo.properties.motivo.enum, edge.MOTIVOS_BOM_ALVO, "o motivo e um codigo da lista");
  ok(!JSON.stringify(b).includes("data_collection"), "decisao da dona: sem data_collection deny nesta chamada");
  eq(ia[0].headers.Authorization, "Bearer or-SEGREDO");
  const conteudo = b.messages[0].content;
  ok(!/\{\{\w+\}\}/.test(conteudo), "todos os marcadores trocados");
  ok(conteudo.includes("modernizacao-de-legado") && conteudo.includes("Empresa Exemplo") && conteudo.includes("URL " + URL0), "ofertas, cadastro e url no prompt");
  ok(conteudo.includes("Seguro auto e residencial") && !conteudo.includes("logo.png"), "o Markdown vai limpo: link vira texto, imagem sai");
  // o apply
  eq([ap.p_job_id, ap.p_claim_id, ap.p_actor, ap.p_dry_run], [it.job_id, it.claim_id, "ob-cx-site", false]);
  eq([res.desfecho, res.situacao, res.url_lida, res.modelo, res.aprofundar, res.redirecionado], ["concluido", "lido", URL0, "google/gemini-3.8-flash", true, false]);
  eq([res.decisao.versao, res.decisao.bom_alvo.motivo], [2, "setor_da_oferta"]);
  eq(edge.decisaoErro(res.decisao), null, "a decisao passa no espelho do validador do banco");
  eq(res.decisao.setor, { valor: "seguros", trecho: "Somos uma seguradora", url: URL0 });
  eq([res.decisao.ti_propria, res.decisao.idioma_site, res.decisao.descartados, res.decisao.ajustes], [null, "pt", [], []]);
  eq(custo.map((x) => [x.fonte, x.creditos ?? x.cost_usd, x.ok, x.modelo ?? null]),
     [["crawl4ai_scrape", 0.5, true, null], ["openrouter_site_home", 0.0067, true, "google/gemini-3.8-flash"]]);
  // m2: os tokens da chamada (entrada, saida, raciocinio) vao no custo; a leitura do crawl4ai nao tem tokens
  eq([custo[1].tokens_entrada, custo[1].tokens_saida, custo[1].tokens_raciocinio, custo[0].tokens_entrada], [3100, 900, 620, undefined]);
  eq([r.body.custo, r.body.creditos_saldo], [{ creditos: 0.5, usd: 0.0067 }, "960.000"]);
  eq(calls(db, "ob_cx_site_claim")[0].args.p_rounds, null);
});

await t("10 conferencia em TODOS os niveis: trecho inventado no campo e DENTRO das listas e descartado (vira nao da para saber), nunca afirmado", async () => {
  const d = DADOS_OK();
  d.setor = { valor: "seguros", trecho: "Lider em seguros de vida desde 1900" };
  d.sinais_legado = [{ valor: "desde 1985", trecho: "desde 1985 no mercado" }, { valor: "mainframe", trecho: "rodamos mainframe IBM ha 40 anos" }];
  d.paises = [{ valor: "BR", trecho: "presente em todo o Brasil" }, { valor: "Brasil", trecho: "presente em todo o Brasil" }, { valor: "US", trecho: "nos Estados Unidos tambem" }];
  // o bom alvo pelo SINAL (nao pelo setor, que vai ser descartado): o motivo continua coerente com o que ficou
  d.bom_alvo.motivo = "sinal_da_oferta";
  const { res } = await uma(URL0, { ia: () => iaOk(d) });
  eq(res.decisao.setor, null);
  eq(res.decisao.sinais_legado.map((x) => x.valor), ["desde 1985"]);
  eq(res.decisao.paises.map((x) => x.valor), ["BR"]);
  eq(res.decisao.descartados, ["setor", "sinais_legado", "paises"]);
  eq(edge.trechosNaoAchados(res.decisao, edge.normalizar(edge.limparMarkdown(PAGINA))), []);
  // a funcao que percorre a arvore pega o trecho em qualquer profundidade
  eq(edge.trechosNaoAchados({ a: { b: [{ c: { trecho: "nao existe na pagina" } }] } }, "x"), ["a.b[0].c"]);
});

await t("11 sem lastro (o trecho do bom alvo nao esta na pagina): uma 2a chamada; de novo sem lastro = lido SEM decisao (decisao_indisponivel)", async () => {
  const d = DADOS_OK();
  d.bom_alvo.trecho = "a maior seguradora do planeta";
  const { r, res, custo, net } = await uma(URL0, { ia: () => iaOk(d) });
  eq(de(net, "openrouter.ai").length, 2);
  eq(res, { desfecho: "concluido", situacao: "lido", url_lida: URL0, motivo: "decisao_indisponivel", redirecionado: false });
  // m12: a 2a chamada NAO e identica - leva a nota do que foi descartado (so nomes de campo)
  const [p1, p2] = de(net, "openrouter.ai").map((x) => x.body.messages[0].content);
  ok(!p1.includes("ATENÇÃO") && p2.startsWith(p1) && p2.endsWith(edge.notaSemLastro(["bom_alvo"]).slice(-60)) && p2.includes(": bom_alvo."), "a nota da 2a chamada");
  eq(custo.filter((x) => x.fonte === "openrouter_site_home").map((x) => [x.ok, x.motivo]), [[false, "sem_lastro"], [false, "sem_lastro"]]);
  eq([r.body.lidos, r.body.sem_decisao], [0, 1]);
});

await t("12 RF-11 imposto pelo codigo: o modelo diz que nao e o site (com bom alvo = nao) -> situacao nao_e_o_site SEM decisao e SEM aprofundar", async () => {
  for (const [sit, esperado] of [["nao_e_o_site_da_empresa", "nao_e_o_site"], ["so_login", "so_login"], ["sem_conteudo", "sem_conteudo"]]) {
    const d = DADOS_OK(); d.situacao_leitura = sit; d.bom_alvo = { valor: "nao", motivo: "x", confianca: "alta", trecho: "Somos uma seguradora" };
    const { res } = await uma(URL0, { ia: () => iaOk(d) });
    eq(res, { desfecho: "concluido", situacao: esperado, motivo: `modelo_${esperado}`, url_lida: URL0, redirecionado: false });
  }
  // situacao fora do contrato e resposta ilegivel (2a chamada), nunca uma situacao inventada
  const d = DADOS_OK(); d.situacao_leitura = "redireciona";
  const { res, net } = await uma(URL0, { ia: () => iaOk(d) });
  eq([res.situacao, res.motivo, de(net, "openrouter.ai").length], ["lido", "decisao_indisponivel", 2]);
  ok(de(net, "openrouter.ai")[1].body.messages[0].content.endsWith(edge.NOTA_ILEGIVEL), "resposta ilegivel: a 2a chamada pede o esquema");
});

await t("13 RF-11: bloqueado, so_login e fora do ar viram SITUACAO da empresa (nunca 'nao'), sem chamar a IA", async () => {
  const casos = [[{ status: 403, body: { error: "blocked" } }, "bloqueado", "blocked"],
    [{ status: 403, body: { error: "login-wall" } }, "so_login", "login_wall"],
    [{ status: 502, body: { error: "no-answer" } }, "fora_do_ar", "no_answer"],
    [{ status: 502, body: { error: "no-answer", reason: "no-answer:empty-render" } }, "fora_do_ar", "no_answer_empty"],
    [{ status: 502, body: { error: "origin-error:500", origin_status: 500 } }, "fora_do_ar", "origin_error_500"],
    [{ status: 502, body: { error: "origin-error:403", origin_status: 403 } }, "bloqueado", "origin_error_403"]];
  for (const [resposta, sit, mot] of casos) {
    const { res, net, custo } = await uma(URL0, { c4: () => resposta });
    eq([res.desfecho, res.situacao, res.motivo, res.url_lida, res.decisao], ["concluido", sit, mot, URL0, undefined]);
    eq(de(net, "openrouter.ai").length, 0);
    eq([custo[0].fonte, custo[0].creditos, custo[0].ok, custo[0].status_http], ["crawl4ai_scrape", 0, false, resposta.status]);
  }
});

await t("14 origin-error 404 numa pagina interna do cadastro: UMA volta pela raiz do mesmo site (que a leu)", async () => {
  const url = "https://www.empresa.com.br/pt/inicio";
  const { res, net } = await uma(url, { c4: (b) => b.url === url ? { status: 502, body: { error: "origin-error:404", origin_status: 404 } } : c4ok() });
  eq(de(net, "api.crawl4ai.com").map((x) => x.body.url), [url, URL0]);
  eq([res.situacao, res.url_lida], ["lido", URL0]);
});

await t("15 sem conteudo: pagina curta = sem_conteudo, sem IA", async () => {
  const { res, net } = await uma(URL0, { c4: () => c4ok("# Bem-vindo") });
  eq([res.situacao, res.motivo, de(net, "openrouter.ai").length], ["sem_conteudo", "pagina_curta", 0]);
});

await t("16 402 do crawl4ai (no_credit, plan_cap, spend_cap): CONFIGURACAO, o poll PARA e avisa (parou_por), nenhuma claim nova", async () => {
  for (const e of ["no_credit", "plan_cap", "spend_cap"]) {
    const db = makeDb({ itens: [item(URL0), item(URL0), item(URL0)] });
    makeNet({ sites: { "www.empresa.com.br": site() }, c4: () => ({ status: 402, body: { error: e, message: "Sem credito" } }) });
    ENV.set("CRAWL4AI_SIMULTANEAS", "1");
    const r = await run({ action: "poll" });
    eq([r.status, r.body.ok, r.body.parou_por, r.body.configuracao], [200, false, e, 1]);
    eq(db.applies.map((a) => a.p_resultado), [{ desfecho: "configuracao", motivo: e }]);
    eq(calls(db, "ob_cx_site_claim").length, 1, "parou: nenhuma claim depois do 402");
  }
});

await t("17 chave recusada (crawl4ai 401, OpenRouter 401) e OpenRouter sem credito (402): configuracao nomeada, para tudo", async () => {
  let x = await uma(URL0, { c4: () => ({ status: 401, body: { error: "unauthorized" } }) });
  eq([x.res.desfecho, x.res.motivo, x.r.body.parou_por], ["configuracao", "crawl4ai_chave_recusada", "crawl4ai_chave_recusada"]);
  x = await uma(URL0, { ia: () => ({ status: 401, body: { error: { message: "No auth" } } }) });
  eq([x.res.desfecho, x.res.motivo], ["configuracao", "openrouter_chave_recusada"]);
  x = await uma(URL0, { ia: () => ({ status: 402, body: { error: { message: "Insufficient credits" } } }) });
  eq([x.res.desfecho, x.res.motivo], ["configuracao", "openrouter_sem_credito"]);
});

await t("18 transitorio do crawl4ai (429, 503 busy, 500, silencio, rede): o job volta para a fila (retentar), sem custo", async () => {
  const casos = [[{ status: 429, body: { error: "rate" } }, "crawl4ai_429"], [{ status: 503, body: { error: "busy" } }, "crawl4ai_busy"],
    [{ status: 500, body: { error: "x" } }, "crawl4ai_5xx"], ["timeout", "crawl4ai_silencio"], [new Error("ECONNRESET"), "crawl4ai_rede"]];
  for (const [resposta, mot] of casos) {
    const { res, custo, net } = await uma(URL0, { c4: () => resposta });
    eq(res, { desfecho: "retentar", motivo: mot });
    eq([custo.length, custo[0].creditos, custo[0].ok], [1, 0, false]);
    eq(de(net, "openrouter.ai").length, 0);
  }
});

await t("19 M2: IA que nao atende o PEDIDO (404 parametros/politica/modelo, 503 de roteamento) e CONFIGURACAO: uma chamada, sem fallback, o poll para e diz o que fazer", async () => {
  const casos = [[404, "No endpoints found that can handle the requested parameters.", "parametros_nao_suportados"],
    [404, "No endpoints found matching your data policy (Paid model training)", "politica_de_dados"],
    [404, "Model typesafe/jev-router does not exist", "modelo_indisponivel"],
    [503, "No available model provider that meets your routing requirements", "parametros_nao_suportados"]];
  for (const [st, msg, mot] of casos) {
    const { r, res, custo, net } = await uma(URL0, { ia: () => ({ status: st, body: { error: { message: msg } } }) });
    eq(de(net, "openrouter.ai").map((x) => x.body.model), ["typesafe/jev-router"], msg);
    eq(res, { desfecho: "configuracao", motivo: "openrouter_" + mot }, msg);
    eq(custo.filter((x) => x.fonte === "openrouter_site_home").map((x) => [x.cost_usd, x.ok, x.motivo, x.status_http]), [[0, false, mot, st]]);
    eq([r.body.ok, r.body.parou_por, r.body.configuracao, r.body.sem_decisao], [false, "openrouter_" + mot, 1, 0]);
    ok(typeof r.body.o_que_fazer === "string" && r.body.o_que_fazer.length > 20, "o que fazer");
  }
  // o 400 generico (pedido recusado) continua da EMPRESA: 2a chamada e depois lido sem decisao
  const { res, net } = await uma(URL0, { ia: () => ({ status: 400, body: { error: { message: "Bad request" } } }) });
  eq([res.motivo, de(net, "openrouter.ai").length], ["decisao_indisponivel", 2]);
});

await t("20 IA: JSON invalido na 1a e valido na 2a = decisao; resposta cortada e 200 sem choices tambem pedem a 2a", async () => {
  for (const ruim of [{ status: 200, body: { model: "m", choices: [{ message: { content: "{nao e json" }, finish_reason: "stop" }], usage: { cost: 0.001 } } },
                      { status: 200, body: { model: "m", choices: [{ message: { content: "" }, finish_reason: "length" }], usage: { cost: 0.002 } } },
                      { status: 200, body: { model: "m", choices: [{ message: { content: '{"situacao_leitura":"lido","setor":{"va' }, finish_reason: "length" }], usage: { cost: 0.004 } } },
                      { status: 200, body: { model: "m", choices: [], usage: { cost: 0.003 } } }]) {
    let n = 0;
    const { res, custo } = await uma(URL0, { ia: () => (n++ === 0 ? ruim : iaOk()) });
    eq([res.situacao, typeof res.decisao], ["lido", "object"]);
    const ias = custo.filter((x) => x.fonte === "openrouter_site_home");
    eq([ias.length, ias[0].ok, ias[1].ok], [2, false, true]);
    eq(ias[0].motivo, ruim.body.choices?.[0]?.finish_reason === "length" ? "saida_cortada" : ruim.body.choices?.length ? "json_invalido" : "resposta_inesperada");
    ok(ias[0].cost_usd > 0, "a chamada ruim foi paga e entra no custo");
  }
});

await t("21 IA transitoria (429, 5xx, silencio, rede): retentar com o custo ja pago; silencio e cobrado (estimado, nunca zero)", async () => {
  const casos = [[{ status: 429, body: { error: { message: "rate" } } }, "openrouter_http_429", 0],
    [{ status: 502, body: { error: { message: "bad gateway" } } }, "openrouter_http_5xx", 0],
    ["timeout", "openrouter_sem_resposta", edge.IA_CUSTO_ESTIMADO_USD], [new Error("reset"), "openrouter_falha_de_rede", 0]];
  for (const [resposta, mot, cobrado] of casos) {
    const { res, custo } = await uma(URL0, { ia: () => resposta });
    eq(res, { desfecho: "retentar", motivo: mot });
    eq(custo.map((x) => x.fonte), ["crawl4ai_scrape", "openrouter_site_home"]);
    eq(custo[1].cost_usd, cobrado);
  }
});

await t("22 IA: 403 de moderacao = sem decisao direto (nao repete); usage.cost ausente = custo ESTIMADO para cima, com o motivo", async () => {
  let x = await uma(URL0, { ia: () => ({ status: 403, body: { error: { message: "flagged by moderation", metadata: { reasons: ["x"] } } } }) });
  eq([x.res.motivo, de(x.net, "openrouter.ai").length], ["decisao_indisponivel", 1]);
  x = await uma(URL0, { ia: () => iaOk(DADOS_OK(), { usage: {} }) });
  const c = x.custo.find((k) => k.fonte === "openrouter_site_home");
  eq([c.cost_usd, c.ok, c.motivo], [edge.IA_CUSTO_ESTIMADO_USD, true, "custo_estimado"]);
});

await t("23 concorrente nunca e potencial cliente nem bom alvo: o codigo ajusta, marca o ajuste e NAO aprofunda", async () => {
  const d = DADOS_OK();
  d.concorrente = { valor: "sim", trecho: "Seguro auto e residencial" };
  const { r, res } = await uma(URL0, { ia: () => iaOk(d) });
  eq(res.decisao.potencial_cliente.valor, "nao");
  eq([res.decisao.bom_alvo.valor, res.decisao.bom_alvo.motivo, res.decisao.bom_alvo.confianca], ["nao", edge.MOTIVO_CONCORRENTE, "alta"]);
  eq([res.decisao.ajustes, res.aprofundar, r.body.concorrentes], [["concorrente_nao_e_cliente"], false, 1]);
  eq(edge.decisaoErro(res.decisao), null);
});

await t("24 RF-14: aprofunda bom alvo = sim e nao de confianca baixa; nao de confianca alta, nao - salvo a REDE da 5.0 (nao de potencial cliente)", async () => {
  for (const [pot, conf, esp] of [["nao", "baixa", true], ["nao", "media", false], ["nao", "alta", false],
                                  ["sim", "media", true], ["sim", "alta", true]]) {
    const d = DADOS_OK(); d.bom_alvo = { valor: "nao", motivo: "fora_dos_setores", confianca: conf, trecho: "Somos uma seguradora" };
    d.potencial_cliente = { valor: pot, trecho: "Somos uma seguradora" };
    const { res } = await uma(URL0, { ia: () => iaOk(d) });
    eq(res.aprofundar, esp, pot + "/" + conf);
  }
});

await t("25 endereco: o 'site' de plataforma NAO e lido nem seguido - Linktree/rede social/LinkedIn = sem_site; vagas de terceiros = so_vagas_de_terceiros", async () => {
  const casos = [["https://linktr.ee/Qualicorp", "sem_site"], ["https://www.instagram.com/vertageoficial/", "sem_site"],
    ["https://carreira.inhire.com.br/carreiras/contabilizei", "so_vagas_de_terceiros"], ["https://superestrela.rhgestor.com.br/", "so_vagas_de_terceiros"],
    ["https://boldhospitality.pandape.infojobs.com.br/", "so_vagas_de_terceiros"], ["https://jobs.solides.com/spacecom", "so_vagas_de_terceiros"]];
  for (const [url, sit] of casos) {
    const { res, net } = await uma(url, { sites: {} });
    eq([res.desfecho, res.situacao, res.url_lida], ["concluido", sit, undefined], url);
    eq(net.reqs.length, 0, "nenhuma chamada: " + url);
  }
});

await t("26 endereco: url invalida ou vazia = sem_site (sem chamada); sem esquema vira https; o embrulho /redir/ do LinkedIn e desfeito", async () => {
  let x = await uma("http://mbrf-global-foods-company", { sites: {} });
  eq([x.res.situacao, x.res.motivo, x.net.reqs.length], ["sem_site", "url_invalida", 0]);
  x = await uma("", { sites: {} });
  eq([x.res.situacao, x.res.motivo], ["sem_site", "sem_site_no_cadastro"]);
  eq(edge.normalizarUrl("felixpago.com").href, "https://felixpago.com/");
  eq(edge.normalizarUrl("ftp://x.com.br"), null);
  x = await uma("https://www.linkedin.com/redir/suspicious-page?url=http%3A%2F%2Fb2h4%2eai", { sites: { "b2h4.ai": site() } });
  eq([x.res.situacao, x.res.url_lida, de(x.net, "api.crawl4ai.com")[0].body.url], ["lido", "http://b2h4.ai/", "http://b2h4.ai/"]);
  // rastreio na home da propria empresa (NextAge, Foundever): a query INTEIRA sai do que se le e se grava (M3)
  x = await uma("https://nextage.com.br/?utm_source=linkedinbio&utm_medium=bio&d=home", { sites: { "nextage.com.br": site() } });
  eq([x.res.url_lida, de(x.net, "api.crawl4ai.com")[0].body.url], ["https://nextage.com.br/", "https://nextage.com.br/"]);
});

await t("27 'site errado' de rastreio (Porto): o link e SEGUIDO, cai na pagina de vagas da PROPRIA empresa -> le a RAIZ do dominio, sem utm", async () => {
  const sites = {
    "porto.vc": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : ({ status: 302, headers: { location: "https://www.portoseguro.com.br/fale-conosco/trabalhe-conosco?utm_source=linkedin&utm_medium=social" } }),
    "www.portoseguro.com.br": site("User-agent: *\nDisallow: /api/"),
  };
  const { res, net } = await uma("http://porto.vc/linkedin", { sites });
  // o robots de CADA origem antes do GET nela (m3): porto.vc e portoseguro, uma vez cada
  eq(de(net, "porto.vc").map((x) => x.path), ["/robots.txt", "/linkedin"]);
  eq(de(net, "www.portoseguro.com.br").map((x) => x.path), ["/robots.txt", "/fale-conosco/trabalhe-conosco", "/"]);
  eq([res.situacao, res.url_lida, res.redirecionado], ["lido", "https://www.portoseguro.com.br/", true]);
  eq(de(net, "api.crawl4ai.com")[0].body.url, "https://www.portoseguro.com.br/");
  // o redirecionamento e seguido como veio (com utm); o que se LE e o que se grava vao sem rastreio
  ok(!de(net, "api.crawl4ai.com")[0].body.url.includes("utm_") && !res.url_lida.includes("utm_"), "utm tirado");
});

await t("28 subdominio de vagas da propria empresa (carreiras.ifood.com.br) -> a raiz do dominio, seguida ate o destino; encurtador que cai em Linktree = sem_site", async () => {
  const sites = {
    "carreiras.ifood.com.br": site(),
    "ifood.com.br": () => ({ status: 301, headers: { location: "https://www.ifood.com.br/" } }),
    "www.ifood.com.br": site(),
  };
  let x = await uma("https://carreiras.ifood.com.br/", { sites });
  eq([x.res.situacao, x.res.url_lida], ["lido", "https://www.ifood.com.br/"]);
  x = await uma("https://bit.ly/abc", { sites: { "bit.ly": () => ({ status: 301, headers: { location: "https://linktr.ee/empresa" } }) } });
  eq([x.res.situacao, de(x.net, "api.crawl4ai.com").length], ["sem_site", 0]);
  eq(edge.raizSeVagas(new URL("https://vagas.csdvarejo.com.br/")).href, "https://csdvarejo.com.br/");
  eq(edge.raizSeVagas(new URL("https://careers.td.com/")).href, "https://td.com/");
  eq(edge.raizSeVagas(new URL("https://www.mercadolivre.com/empregos")).href, "https://www.mercadolivre.com/");
  eq(edge.raizSeVagas(new URL("https://rh.com.br/")), null, "nunca a raiz de um sufixo publico");
  eq(edge.raizSeVagas(new URL("https://www.crown.com/pt-br")), null);
});

await t("29 redirecionamentos: no maximo 5 (o 6o nao e seguido); falha de rede ao seguir = le o endereco do cadastro mesmo assim", async () => {
  let n = 0;
  let x = await uma("https://laco.com.br/", { sites: { "laco.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 302, headers: { location: `/p${++n}` } } } });
  // o cadastro: 6 GETs (o 6o redirecionamento nao e seguido); caiu numa pagina interna -> a raiz, de novo no maximo 6
  eq(de(x.net, "laco.com.br").filter((r) => r.path !== "/robots.txt").map((r) => r.path),
     ["/", "/p1", "/p2", "/p3", "/p4", "/p5", "/", "/p7", "/p8", "/p9", "/p10", "/p11"]);
  eq([x.res.url_lida, de(x.net, "laco.com.br").filter((r) => r.path === "/robots.txt").length], ["https://laco.com.br/p11", 1]);
  x = await uma(URL0, { sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : new Error("TLS") } });
  eq([x.res.situacao, de(x.net, "api.crawl4ai.com")[0].body.url], ["lido", URL0]);
});

await t("30 robots 2xx que proibe a pagina: bloqueado_robots, NENHUMA leitura (nem custo); 4xx = pode ler, sem 2a tentativa", async () => {
  let x = await uma(URL0, { sites: { "www.empresa.com.br": site("User-agent: *\nDisallow: /") } });
  eq([x.res.situacao, x.res.motivo, x.res.url_lida], ["bloqueado_robots", "robots_proibe", URL0]);
  eq([de(x.net, "api.crawl4ai.com").length, x.custo.length], [0, 0]);
  // m3 (X6 do review): a pagina proibida NAO recebe GET nenhum - so o robots.txt foi pedido
  eq(de(x.net, "www.empresa.com.br").map((r) => r.path), ["/robots.txt"]);
  x = await uma(URL0, { sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 403 } : { status: 200 } } });
  eq([x.res.situacao, de(x.net, "api.crawl4ai.com").map((r) => r.body.url)], ["lido", [URL0]]);
});

await t("31 robots 5xx: 2a tentativa pelo PROVEDOR (Markdown com escapes); o que ele le vale - Disallow / = bloqueado_robots, com o custo do robots", async () => {
  const { res, custo, net } = await uma(URL0, {
    sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 503 } : { status: 200 } },
    c4: (b) => b.url.endsWith("/robots.txt") ? c4ok("User-agent: \\*\nDisallow: /") : c4ok(),
  });
  eq(de(net, "api.crawl4ai.com").map((r) => r.body), [{ url: URL0 + "robots.txt", format: "md" }]);
  eq([res.situacao, custo.map((c) => [c.fonte, c.creditos, c.ok, c.motivo])], ["bloqueado_robots", [["crawl4ai_robots", 0.5, true, "regras_1"]]]);
  eq(de(net, "www.empresa.com.br").map((r) => r.path), ["/robots.txt"]);
});

await t("32 robots inalcancavel: rede do nosso lado E o provedor nao consegue (origin 5xx) = robots_inalcancavel, NAO le; origin 404 pelo provedor = pode ler", async () => {
  const sites = { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? new Error("ECONNREFUSED") : { status: 200 } };
  let x = await uma(URL0, { sites, c4: (b) => b.url.endsWith("/robots.txt") ? { status: 502, body: { error: "origin-error:503", origin_status: 503 } } : c4ok() });
  eq([x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length], ["robots_inalcancavel", "robots_rede", 1]);
  x = await uma(URL0, { sites, c4: (b) => b.url.endsWith("/robots.txt") ? { status: 502, body: { error: "origin-error:404", origin_status: 404 } } : c4ok() });
  eq([x.res.situacao, de(x.net, "api.crawl4ai.com").length], ["lido", 2]);
  // o provedor ocupado na 2a tentativa e passageiro (volta para a fila), nao "inalcancavel"
  x = await uma(URL0, { sites, c4: () => ({ status: 503, body: { error: "busy" } }) });
  eq(x.res, { desfecho: "retentar", motivo: "crawl4ai_busy" });
});

await t("33 x-c4-cost ausente numa leitura que deu certo: custo desconhecido NAO e zero (o maximo da home), com o motivo", async () => {
  const { custo } = await uma(URL0, { c4: () => c4ok(PAGINA, {}) });
  eq([custo[0].creditos, custo[0].ok, custo[0].motivo], [edge.CREDITOS_DESCONHECIDOS, true, "custo_estimado"]);
});

await t("34 um worker por vez: sem o lease (worker_ocupado) o poll termina sem ler, sem soltar e sem chamar o kick", async () => {
  const db = makeDb({ rpc: { ob_cx_site_claim: () => ({ data: { worker_ocupado: true, itens: [] } }) } });
  const net = makeNet();
  const r = await run({ action: "poll" });
  eq([r.status, r.body.worker_ocupado, r.body.processados], [200, true, 0]);
  eq([calls(db, "ob_cx_site_worker_release").length, calls(db, "ob_cx_site_kick").length, net.reqs.length], [0, 0, 0]);
});

await t("35 o worker_id e UM por poll (toda claim e o release), lease 420, lote de 1; release ANTES do kick; reinvocar = o kick chamou", async () => {
  const db = makeDb({ itens: [item(URL0), item(URL0)], rpc: { ob_cx_site_kick: () => ({ data: { chamado: true, request_id: 9 } }) } });
  makeNet({ sites: { "www.empresa.com.br": site() } });
  const r = await run({ action: "poll", round_id: ROUND });
  const cl = calls(db, "ob_cx_site_claim");
  const w = cl[0].args.p_worker_id;
  ok(/^[0-9a-f-]{36}$/.test(w));
  ok(cl.every((c) => c.args.p_worker_id === w && c.args.p_lease_s === 420 && c.args.p_limit === 1 && c.args.p_dry_run === false
    && JSON.stringify(c.args.p_rounds) === JSON.stringify([ROUND])), "toda claim com o mesmo worker");
  eq(calls(db, "ob_cx_site_worker_release")[0].args, { p_worker_id: w, p_actor: "ob-cx-site", p_dry_run: false });
  const nomes = db.calls.map((c) => c.name);
  ok(nomes.lastIndexOf("ob_cx_site_worker_release") === nomes.length - 2 && nomes[nomes.length - 1] === "ob_cx_site_kick", "release e depois kick, no fim");
  eq([r.body.reinvocar, r.body.kick, r.body.processados], [true, "chamado", 2]);
  // outro poll, outro worker
  makeDb({ itens: [] }); makeNet();
  const db2 = makeDb({ itens: [] }); makeNet();
  await run({ action: "poll" });
  ok(calls(db2, "ob_cx_site_claim")[0].args.p_worker_id !== w);
});

await t("36 tempo: nenhuma empresa comeca depois de INICIO_MS (45 s; com a IA levando 25 s, 2 empresas e para); limite segura o lote", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "1");
  let db = makeDb({ itens: Array.from({ length: 6 }, () => item(URL0)) });
  makeNet({ sites: { "www.empresa.com.br": site() }, durIA: 25_000 });
  let r = await run({ action: "poll" });
  eq([calls(db, "ob_cx_site_claim").length, db.applies.length, r.body.lidos, edge.INICIO_MS], [2, 2, 2, 45_000]);
  const t0 = calls(db, "ob_cx_site_claim")[0].t;
  ok(calls(db, "ob_cx_site_claim").every((c) => c.t - t0 <= edge.INICIO_MS), "nenhuma claim depois de INICIO_MS");
  db = makeDb({ itens: Array.from({ length: 6 }, () => item(URL0)) }); makeNet({ sites: { "www.empresa.com.br": site() } });
  r = await run({ action: "poll", limite: 2 });
  eq(db.applies.length, 2);
});

await t("37 tempo: sem IA_MIN_MS pela frente a IA NAO e chamada (abortada seria cobrada): volta para a fila com o custo da leitura", async () => {
  const { res, custo, net } = await uma(URL0, { durC4: edge.PRAZO_MS - 10_000 });
  eq(res, { desfecho: "retentar", motivo: "sem_tempo" });
  eq([de(net, "openrouter.ai").length, custo.map((c) => c.fonte)], [0, ["crawl4ai_scrape"]]);
});

await t("38 ritmo do plano: as leituras saem a 60000/CRAWL4AI_POR_MINUTO ms uma da outra e nunca mais de CRAWL4AI_SIMULTANEAS ao mesmo tempo", async () => {
  // o relogio falso e um so: com 1 faixa os carimbos sao exatos; com 2, vale a simultaneidade
  ENV.set("CRAWL4AI_SIMULTANEAS", "1");
  let db = makeDb({ itens: Array.from({ length: 4 }, () => item(URL0)) });
  let net = makeNet({ sites: { "www.empresa.com.br": site() } });
  await run({ action: "poll" });
  let ts = de(net, "api.crawl4ai.com").map((r) => r.t);
  eq(ts.length, 4);
  for (let i = 1; i < ts.length; i++) eq(ts[i] - ts[i - 1], 6_000, "padrao do plano gratuito: 10 por minuto");
  eq(net.maxC4, 1);
  ENV.set("CRAWL4AI_POR_MINUTO", "20");
  db = makeDb({ itens: Array.from({ length: 3 }, () => item(URL0)) });
  net = makeNet({ sites: { "www.empresa.com.br": site() } });
  await run({ action: "poll" });
  ts = de(net, "api.crawl4ai.com").map((r) => r.t);
  for (let i = 1; i < ts.length; i++) eq(ts[i] - ts[i - 1], 3_000, "20 por minuto");
  ENV = new Map(Object.entries(ENV_PADRAO));
  db = makeDb({ itens: Array.from({ length: 6 }, () => item(URL0)) });
  net = makeNet({ sites: { "www.empresa.com.br": site() } });
  await run({ action: "poll" });
  eq([db.applies.length, net.maxC4], [6, 2], "padrao: 2 ao mesmo tempo, nunca mais");
  ENV.set("CRAWL4AI_SIMULTANEAS", "3");
  db = makeDb({ itens: Array.from({ length: 6 }, () => item(URL0)) });
  net = makeNet({ sites: { "www.empresa.com.br": site() } });
  await run({ action: "poll" });
  ok(net.maxC4 <= 3, "simultaneas " + net.maxC4);
  eq(edge.ritmoDoAmbiente((k) => ({ CRAWL4AI_POR_MINUTO: "abc", CRAWL4AI_SIMULTANEAS: "99" })[k]), { por_minuto: 10, simultaneas: 2 });
});

// ── o aprofundamento (4.0): fixtures --------------------------------------------
const LIDO = "2026-10-21T09:01:46.238555+00:00";
const H = "https://www.empresa.com.br";
const PG = {
  "/servicos": `# Servicos\n\nAtendemos 2 milhoes de segurados com o nosso core proprio desde 1985.\n\nLancamos o app Exemplo Seguros em 2026.\n\n${SENT}`,
  "/sobre": `# Sobre\n\nA Seguradora Exemplo tem 40 anos e opera em todo o Brasil.\n\n${SENT}`,
};
const deepItem = (extra = {}) => item(URL0, { etapa: "deep", reserva_usd: 0.145,
  site: { situacao: "lido", url_lida: URL0, lido_em: LIDO, decisao: { versao: 2 }, modelo_home: "google/gemini-3.8-flash" }, ...extra });
const homeComLinks = (paths, md = PAGINA) => ({ status: 200, headers: { "x-c4-cost": "0.500", "x-c4-balance": "950.000" },
  body: { ok: true, markdown: md, parse: { links: { internal: paths.map((p) => ({ href: p.startsWith("http") ? p : H + p, text: "" })), external: [] } } } });
const linha = (path, links = null, cost = "0.500") => ({ url: H + path, ok: true, cost, effort: 1,
  result: { markdown: PG[path] ?? `# ${path}\n\nTexto da pagina ${path} com conteudo da empresa.`, ...(links ? { parse: { links: { internal: links.map((h) => ({ href: H + h })) } } } : {}) } });
const fimLote = (n, cost) => ({ summary: { cost: String(cost), priced: n, urls: n } });
const loteOk = (links = {}) => (b) => ({ linhas: [...b.urls.map((u) => linha(new URL(u).pathname, links[new URL(u).pathname] ?? null)), fimLote(b.urls.length, 0.5 * b.urls.length)] });
const RESUMO_OK = () => ({
  ofertas: [
    { oferta_id: "modernizacao-de-legado", aderencia: "alta", motivo: "Opera um core proprio desde 1985.", evidencias: [{ trecho: "o nosso core proprio desde 1985", url: H + "/servicos" }] },
    { oferta_id: "agentes-de-ia", aderencia: "media", motivo: "Atende milhoes de segurados.", evidencias: [{ trecho: "Atendemos 2 milhoes de segurados", url: H + "/servicos" }] },
  ],
  ganchos: [
    { fato: "Lancou o app Exemplo Seguros em 2026", trecho: "Lancamos o app Exemplo Seguros em 2026", url: H + "/servicos" },
    { fato: "Tem 40 anos e opera em todo o Brasil", trecho: "tem 40 anos e opera em todo o Brasil", url: H + "/sobre/" },
  ],
});
const USO_DEEP = { cost: 0.0312, prompt_tokens: 11000, completion_tokens: 1200, completion_tokens_details: { reasoning_tokens: 300 } };
const iaDeep = (dados = RESUMO_OK(), extra = {}) => ({ status: 200, body: { model: "anthropic/claude-sonnet-5.5",
  choices: [{ message: { content: JSON.stringify(dados) }, finish_reason: "stop" }], usage: USO_DEEP, ...extra } });
async function umDeep({ links = ["/servicos", "/sobre"], lote, ia, c4, sites, db: dbOpts, extra, env, durIA } = {}) {
  for (const [k, v] of Object.entries(env ?? {})) ENV.set(k, v);
  const it = deepItem(extra);
  const db = makeDb({ itens: [it], ...(dbOpts ?? {}) });
  const net = makeNet({ sites: sites ?? { "www.empresa.com.br": site() }, c4: c4 ?? (() => homeComLinks(links)),
    lote: lote ?? loteOk(), ia: ia ?? (() => iaDeep()), durIA });
  const r = await run({ action: "poll" });
  const ap = db.applies.find((a) => a.p_job_id === it.job_id);
  return { r, db, net, it, ap, res: ap?.p_resultado, custo: ap?.p_custo ?? [] };
}
const lotes = (net) => net.reqs.filter((x) => x.host === "api.crawl4ai.com" && x.path === "/scrape/batch");

// O porte do validador ob_cx_site_resumo_erro (044b), so na suite: confere o que a edge monta (o banco recusaria?) e roda
// os mesmos casos do bloco CASOS_RESUMO da 044 (paridade por construcao, como a 042 x decisaoErro)
const EQUIPE_SQL = /(^|\/)(nossa-|nosso-|nossas-|nossos-|our-|meet-the-|the-)?(equipe|time|team|lideran(c|ç|%c3%a7)a|leadership|diretoria|directors|board|conselhos?|governan(c|ç|%c3%a7)a|governance|executiv(o|os|es)|management|administra(c|ç|%c3%a7)(a|ã|%c3%a3)o|people|pessoas|colaboradores|staff|s(o|ó|%c3%b3)cios|founders|fundadores|corpo-cl(i|í|%c3%ad)nico|m(e|é|%c3%a9)dicos|doctors|physicians|advogados|lawyers|attorneys|professores|faculty|especialistas|experts)(\/|$|[-_.])/;
function resumoErroJS(r) {
  const o = (v) => v !== null && typeof v === "object" && !Array.isArray(v);
  const ks = (x) => Object.keys(x).sort().join();
  const cs = (s) => [...s].length;
  const url = (u) => typeof u === "string" && /^https?:\/\/\S+$/i.test(u) && cs(u) <= 500;
  if (!o(r)) return "resumo_nao_e_objeto";
  const C = ["descartados", "ganchos", "ofertas", "paginas", "versao"];
  const fora = Object.keys(r).filter((k) => !C.includes(k)).sort();
  if (fora.length) return "chave_desconhecida:" + fora[0].slice(0, 40);
  const falta = C.filter((k) => !(k in r));
  if (falta.length) return "chave_faltando:" + falta[0];
  if (r.versao !== 1) return "versao_invalida";
  if (!Array.isArray(r.paginas) || r.paginas.length < 1 || r.paginas.length > 20) return "paginas_invalida";
  const urls = [];
  for (const p of r.paginas) {
    if (!o(p) || ks(p) !== "nivel,url" || !Number.isInteger(p.nivel) || p.nivel < 1 || p.nivel > 4) return "pagina_invalida";
    if (!url(p.url)) return "url_invalida";
    if (EQUIPE_SQL.test(p.url.replace(/^[a-z][a-z0-9+.-]*:\/\/[^/?#]*/i, "").toLowerCase())) return "pagina_de_equipe";
    urls.push(p.url);
  }
  if (new Set(urls).size !== urls.length) return "pagina_repetida";
  if (!Array.isArray(r.ofertas) || r.ofertas.length < 1 || r.ofertas.length > 20) return "ofertas_invalida";
  for (const f of r.ofertas) {
    if (!o(f) || ks(f) !== "aderencia,evidencias,motivo,oferta_id,versao_oferta") return "oferta_invalida";
    if (typeof f.oferta_id !== "string" || !/^[a-z0-9-]{1,60}$/.test(f.oferta_id)) return "oferta_id_invalido";
    if (!Number.isInteger(f.versao_oferta) || f.versao_oferta < 1 || f.versao_oferta > 999999) return "versao_oferta_invalida";
    if (f.aderencia !== null && !["alta", "media", "baixa", "nenhuma"].includes(f.aderencia)) return "aderencia_invalida";
    if (f.motivo !== null && (typeof f.motivo !== "string" || cs(f.motivo.trim()) < 1 || cs(f.motivo.trim()) > 240)) return "motivo_invalido";
    if (!Array.isArray(f.evidencias) || f.evidencias.length > 3) return "evidencias_invalida";
    if (f.evidencias.some((e) => !o(e) || ks(e) !== "trecho,url")) return "evidencia_invalida";
    if (f.aderencia === null) { if (f.motivo !== null || f.evidencias.length) return "lastro_sem_aderencia"; }
    else if (f.motivo === null || !f.evidencias.length) return "aderencia_sem_lastro";
  }
  if (new Set(r.ofertas.map((f) => f.oferta_id)).size !== r.ofertas.length) return "oferta_repetida";
  if (!Array.isArray(r.ganchos) || r.ganchos.length > 5) return "ganchos_invalida";
  for (const g of r.ganchos) {
    if (!o(g) || ks(g) !== "fato,trecho,url") return "gancho_invalido";
    if (typeof g.fato !== "string" || cs(g.fato.trim()) < 10 || cs(g.fato.trim()) > 200) return "fato_invalido";
  }
  for (const e of [...r.ganchos, ...r.ofertas.flatMap((f) => f.evidencias)]) {
    if (typeof e.trecho !== "string" || cs(e.trecho) < 8 || cs(e.trecho) > 300) return "trecho_invalido";
    if (!url(e.url)) return "url_invalida";
    if (!urls.includes(e.url)) return "url_fora_das_paginas";
  }
  const d = r.descartados;
  // 044d (m1 do review da 4.0): + aderencias, opcional
  if (!o(d) || !["evidencias,ganchos", "aderencias,evidencias,ganchos"].includes(ks(d))
      || !Object.values(d).every((n) => Number.isInteger(n) && n >= 0 && n <= 99999)) return "descartados_invalido";
  return null;
}

await t("39 deep de ponta a ponta: robots, a home com os links, o lote do nivel 2 (com links), o resumo no Sonnet (deny, require_parameters, SEM temperature), o Markdown no Storage e o apply com o lido_em da claim", async () => {
  const { r, db, net, it, res, custo } = await umDeep();
  eq([r.status, r.body.ok, r.body.processados, r.body.aprofundados, r.body.paginas, r.body.ganchos, r.body.markdown_falhou],
     [200, true, 1, 1, 3, 2, 0]);
  // o site so recebe o robots.txt (as paginas vem pelo provedor)
  eq(de(net, "www.empresa.com.br").map((x) => [x.method, x.path]), [["GET", "/robots.txt"]]);
  const c4 = de(net, "api.crawl4ai.com");
  eq(c4.map((x) => x.path), ["/scrape", "/scrape/batch"]);
  eq(c4[0].body, { url: URL0, format: "md", parse: { links: true } });
  eq(c4[1].body, { urls: [H + "/servicos", H + "/sobre"], format: "md", parse: { links: true } });
  eq(c4[1].headers.Authorization, VIA ? undefined : "Bearer c4-SEGREDO");
  // o resumo: Sonnet de prompt_configs, data_collection deny + require_parameters, SEM temperature (mesmo com a do banco)
  const ia = de(net, "openrouter.ai");
  eq(ia.length, 1);
  const b = ia[0].body;
  eq([b.model, "temperature" in b, b.max_tokens, b.reasoning, b.provider], ["anthropic/claude-sonnet-5.5", false, 4000,
     { effort: "low", exclude: true }, { data_collection: "deny", require_parameters: true }]);
  eq([b.response_format.type, b.response_format.json_schema.strict, b.response_format.json_schema.name], ["json_schema", true, "resumo_empresa"]);
  eq(b.response_format.json_schema.schema.properties.ofertas.items.properties.oferta_id.enum, ["agentes-de-ia", "modernizacao-de-legado"]);
  const conteudo = b.messages[0].content;
  ok(!/\{\{\w+\}\}/.test(conteudo) && conteudo.startsWith("RESUMO OFERTAS"), "o prompt do deep, com os marcadores trocados");
  ok(conteudo.includes("### URL: " + H + "/servicos") && conteudo.includes("### URL: " + URL0) && conteudo.includes("SITE " + URL0), "as paginas com a URL");
  ok(conteudo.includes("SINAL-DO-SITE") && !conteudo.includes("SINAL-DO-PERFIL"), "os sinais do site entram, os do perfil nao");
  // o apply: o lido_em EXATO que a claim entregou, o prefixo <slug>/<lido_em>/, o resumo conferido
  eq([res.desfecho, res.modelo, res.lido_em, res.storage_prefix], ["concluido", "anthropic/claude-sonnet-5.5", LIDO, `${it.company_slug}/20261021T090146238Z/`]);
  eq(resumoErroJS(res.resumo), null, "o banco aceita o resumo (o porte do validador)");
  eq(res.resumo.ofertas.map((o) => [o.oferta_id, o.versao_oferta, o.aderencia]), [["agentes-de-ia", 1, "media"], ["modernizacao-de-legado", 3, "alta"]]);
  eq(res.resumo.ganchos.map((g) => g.url), [H + "/servicos", H + "/sobre"], "a URL do gancho e a da pagina lida (a barra do modelo nao conta)");
  eq(res.resumo.paginas, [{ url: URL0, nivel: 1 }, { url: H + "/servicos", nivel: 2 }, { url: H + "/sobre", nivel: 2 }]);
  eq(res.resumo.descartados, { evidencias: 0, ganchos: 0, aderencias: 0 });
  // o Markdown: um objeto por pagina, no bucket cx-sites, text/markdown com upsert, SO o texto da pagina
  eq(db.uploads.map((u) => [u.bucket, u.path, u.opts]), [1, 2, 3].map((n) => ["cx-sites", `${it.company_slug}/20261021T090146238Z/${n}.md`, { contentType: "text/markdown", upsert: true }]));
  ok(db.uploads[1].body.includes("core proprio desde 1985") && db.uploads[0].body === PAGINA, "o Markdown da pagina vai inteiro");
  // o custo: a home, o lote (o custo da linha de resumo) e a IA com os tokens
  eq(custo.map((x) => [x.fonte, x.creditos ?? x.cost_usd, x.paginas ?? null, x.ok]),
     [["crawl4ai_scrape", 0.5, 1, true], ["crawl4ai_batch", 1, 2, true], ["openrouter_site_deep", 0.0312, null, true]]);
  eq([custo[2].modelo, custo[2].tokens_entrada, custo[2].tokens_raciocinio], ["anthropic/claude-sonnet-5.5", 11000, 300]);
  eq(r.body.custo, { creditos: 1.5, usd: 0.0312 });
  // a purga roda no fim, com o lease do worker, ANTES de soltar
  const nomes = db.calls.map((c) => c.name);
  ok(nomes.indexOf("ob_cx_site_purga_lista") > nomes.lastIndexOf("ob_cx_site_apply") && nomes.indexOf("ob_cx_site_purga_lista") < nomes.indexOf("ob_cx_site_worker_release"), "purga antes do release");
  eq(r.body.purga, { apagados: 0, falhou: 0 });
});

await t("40 cancel: dry_run TRUE por padrao; dry_run false grava; nunca chama provedor; recusa do banco nomeada", async () => {
  let db = makeDb(); const net = makeNet();
  let r = await run({ action: "cancel", round_id: ROUND });
  eq(calls(db, "ob_cx_site_cancel")[0].args, { p_round_id: ROUND, p_actor: "ob-cx-site", p_dry_run: true });
  eq([r.body.ok, r.body.dry_run, r.body.cancelados, r.body.em_voo, r.body.presumido_usd], [true, true, 2, 1, 0.032]);
  r = await run({ action: "cancel", round_id: ROUND, dry_run: false });
  eq(calls(db, "ob_cx_site_cancel")[1].args.p_dry_run, false);
  eq(net.reqs.length, 0);
  db = makeDb({ rpc: { ob_cx_site_cancel: () => ({ error: { code: "22023", message: "rodada_inexistente: nao ha rodada x" } }) } });
  r = await run({ action: "cancel", round_id: ROUND });
  eq([r.status, r.body.motivo], [404, "rodada_inexistente"]);
});

await t("41 o banco recusou a decisao (resultado_invalido): grava a leitura SEM ela - o custo pago nunca se perde", async () => {
  let n = 0;
  const { db } = await uma(URL0, { db: { rpc: { ob_cx_site_apply: (a) => (n++ === 0
    ? { error: { code: "22023", message: "resultado_invalido: decisao fora do contrato do RF-09 (x)" } } : { data: { status: "feito" } }) } } });
  const ap = calls(db, "ob_cx_site_apply");
  eq(ap.length, 2);
  eq(ap[1].args.p_resultado, { desfecho: "concluido", situacao: "lido", url_lida: URL0, motivo: "decisao_recusada_pelo_banco", redirecionado: false });
  eq(ap[1].args.p_custo, ap[0].args.p_custo);
});

await t("42 banco: erro do PostgREST na claim para o poll com o motivo (db_erro x db_indisponivel); o cliente tem timeout", async () => {
  let db = makeDb({ rpc: { ob_cx_site_claim: () => ({ error: { code: "PGRST301", message: "JWT" } }) } }); makeNet();
  let r = await run({ action: "poll" });
  eq([r.body.parou_por, r.body.processados], ["claim_db_erro", 0]);
  db = makeDb({ rpc: { ob_cx_site_claim: () => ({ error: { code: "PGRST000", message: "x" } }) } }); makeNet();
  r = await run({ action: "poll" });
  eq(r.body.parou_por, "claim_db_indisponivel");
  ok(typeof opcoesDoCliente?.global?.fetch === "function", "o cliente do banco passa pelo fetch com timeout");
});

await t("43 LGPD: o texto da pagina nunca sai - nem log, nem resposta, nem apply (so trechos curtos); nem a chave", async () => {
  const { r, ap } = await uma(URL0);
  const tudo = JSON.stringify(r.body) + logs.join("\n") + JSON.stringify(ap);
  ok(!tudo.includes(SENT), "sentinela da pagina vazou");
  ok(!tudo.includes("c4-SEGREDO") && !tudo.includes("or-SEGREDO"), "chave vazou");
  ok(logs.length >= 1 && logs.every((l) => !l.includes("Somos uma seguradora")), "trecho de pagina no log");
  const trechos = JSON.stringify(ap.p_resultado.decisao).match(/"trecho":"[^"]*"/g);
  ok(trechos.every((x) => x.length < 320));
});

await t("44 paridade TS x SQL: o espelho decisaoErro da edge da o MESMO codigo que ob_cx_site_decisao_erro nos casos da 042", async () => {
  const sql = readFileSync(join(HERE, "042_ob_cx_site_decisao.test.sql"), "utf8").replace(/\r/g, "");
  const d0 = JSON.parse(/v_d0 jsonb := '(.*)';/.exec(sql)[1]);
  const bloco = sql.slice(sql.indexOf("-- CASOS_DECISAO"), sql.indexOf("-- FIM_CASOS_DECISAO"));
  const re = /^\s*\('([^']*)', '(.*)', (null|'[^']*'), (null|'[^']*')\)[,;]\s*$/gm;
  const casos = [...bloco.matchAll(re)];
  eq(casos.length, 43, "os 43 casos da 042");
  const tira = (s) => (s === "null" ? null : s.slice(1, -1));
  for (const [, nome, patchTxt, rem, esp] of casos) {
    const patch = JSON.parse(patchTxt.replace("__301__", "x".repeat(301)));
    let dec = patch;
    if (patch && typeof patch === "object" && !Array.isArray(patch)) { dec = { ...d0, ...patch }; if (tira(rem)) delete dec[tira(rem)]; }
    eq(edge.decisaoErro(dec), tira(esp), nome);
  }
});

await t("45 a lista de setores da edge e a de ob_cx_setores() (039b); o esquema da decisao e strict e fechado em todos os niveis", async () => {
  const sql = readFileSync(join(HERE, "039b_ob_offers_luby_v2_esquema.sql"), "utf8");
  const arr = /create or replace function public\.ob_cx_setores\(\)[\s\S]*?select array\[([\s\S]*?)\]::text\[\]/.exec(sql)[1];
  eq(edge.SETORES, [...arr.matchAll(/'([a-z_]+)'/g)].map((m) => m[1]));
  const fechados = [];
  const andar = (s) => { if (s && typeof s === "object") { if (s.type === "object") fechados.push(s.additionalProperties === false && Array.isArray(s.required) && s.required.length === Object.keys(s.properties).length); Object.values(s).forEach(andar); } };
  andar(edge.DECISAO_SCHEMA);
  ok(fechados.length >= 10 && fechados.every(Boolean), "todo objeto do esquema fechado e com todos os campos obrigatorios");
  ok(!JSON.stringify(edge.corpoIA({ model: "m", temperature: null, prompt: "" }, "x")).includes("temperature"), "temperatura nula nao vai");
});

await t("46 normalizar: link vira texto, imagem sai, aspas/tracos unificados, Markdown e espacos - os dois lados pela mesma funcao", async () => {
  eq(edge.normalizar("**Seguro** [auto](https://x) — “top”\n\n  já"), "seguro auto - \"top\" já");
  ok(edge.achado("Seguro auto e residencial", edge.normalizar(PAGINA)));
  ok(!edge.achado("seguros", edge.normalizar(PAGINA)), "trecho de menos de 8 caracteres nao vale");
  ok(!edge.achado("x".repeat(301), "x".repeat(400)), "trecho de mais de 300 nao vale");
});

// ── 8. o tratamento do review da 3.0 (03_task_review.md) ----------------------
await t("47 M1: 403 e 502 SEM o codigo do provedor nunca viram situacao da empresa - 502 de gateway/upstream = retentar sem custo; 403 da conta/WAF = configuracao (para tudo)", async () => {
  const transit = [[{ status: 502, body: "<html><body><h1>502 Bad Gateway</h1></body></html>" }, "X1 502 HTML"],
    [{ status: 502, body: { error: "upstream_timeout" } }, "X1b 502 upstream"]];
  for (const [resposta, nome] of transit) {
    const { res, custo, net, r } = await uma(URL0, { c4: () => resposta });
    eq(res, { desfecho: "retentar", motivo: "crawl4ai_502" }, nome);
    eq([custo.length, custo[0].creditos, de(net, "openrouter.ai").length, r.body.retentar], [1, 0, 0, 1], nome);
  }
  const conta = [[{ status: 403, body: { error: "forbidden", message: "API key does not have access to this endpoint" } }, "X2 403 conta"],
    [{ status: 403, body: "<html>Access denied | Cloudflare</html>" }, "X2b 403 WAF"]];
  for (const [resposta, nome] of conta) {
    const db = makeDb({ itens: [item(URL0), item(URL0)] });
    const net = makeNet({ sites: { "www.empresa.com.br": site() }, c4: () => resposta });
    ENV.set("CRAWL4AI_SIMULTANEAS", "1");
    const r = await run({ action: "poll" });
    eq(db.applies.map((a) => a.p_resultado), [{ desfecho: "configuracao", motivo: "crawl4ai_403" }], nome);
    eq([r.body.ok, r.body.parou_por, calls(db, "ob_cx_site_claim").length, de(net, "api.crawl4ai.com").length], [false, "crawl4ai_403", 1, 1], nome);
    ok(/CONTA/.test(r.body.o_que_fazer), "o que fazer diz que e a conta");
  }
  // com o codigo do provedor continua situacao (caso 13), e a classificacao exige o codigo
  eq(edge.classificarC4(403, { error: "please login to the dashboard" }), { desfecho: "configuracao", motivo: "crawl4ai_403" });
  eq(edge.classificarC4(502, {}), { desfecho: "retentar", motivo: "crawl4ai_502" });
});

await t("48 M2 disjuntor (X3): IA em configuracao com 3 empresas e 2 faixas - para na hora, nenhuma 3a empresa, nada pago depois, tudo devolvido (configuracao), nenhuma 'lido sem decisao'", async () => {
  const db = makeDb({ itens: [item(URL0), item(URL0), item(URL0)] });
  const net = makeNet({ sites: { "www.empresa.com.br": site() },
    ia: () => ({ status: 404, body: { error: { message: "No endpoints found that can handle the requested parameters." } } }) });
  const r = await run({ action: "poll" });
  eq([r.body.ok, r.body.parou_por, r.body.sem_decisao, r.body.lidos], [false, "openrouter_parametros_nao_suportados", 0, 0]);
  ok(calls(db, "ob_cx_site_claim").length <= 2, "nenhuma claim depois do disjuntor");
  ok(db.applies.length >= 1 && db.applies.every((a) => a.p_resultado.desfecho === "configuracao"), "todas devolvidas como configuracao");
  ok(de(net, "openrouter.ai").length <= de(net, "api.crawl4ai.com").length && de(net, "api.crawl4ai.com").length <= 2, "no maximo uma leitura e uma IA por faixa");
  // a faixa que estava ESPERANDO a vez quando o disjuntor caiu nao paga a leitura dela
  const db2 = makeDb({ itens: [item(URL0), item(URL0)] });
  ENV.set("CRAWL4AI_POR_MINUTO", "1");
  atrasoDormir = 30;
  const net2 = makeNet({ sites: { "www.empresa.com.br": site() },
    ia: () => ({ status: 401, body: { error: { message: "No auth credentials found" } } }) });
  const r2 = await run({ action: "poll" });
  eq([r2.body.parou_por, de(net2, "api.crawl4ai.com").length, de(net2, "openrouter.ai").length], ["openrouter_chave_recusada", 1, 1]);
  eq(db2.applies.map((a) => [a.p_resultado.desfecho, a.p_resultado.motivo, a.p_custo.length]),
     [["configuracao", "openrouter_chave_recusada", 2], ["configuracao", "openrouter_chave_recusada", 0]]);
  eq([calls(db2, "ob_cx_site_worker_release").length, calls(db2, "ob_cx_site_kick").length], [1, 1]);
});

await t("49 M3: rastreio que cai numa pagina INTERNA (Fidelity: go.fidelity.com/LIterms -> /social-media/linkedin?ccsource) le a RAIZ do destino, sem query; raiz de idioma fica", async () => {
  const sites = {
    "go.fidelity.com": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 301, headers: { location: "https://www.fidelity.com/social-media/linkedin?ccsource=LinkedIn" } },
    "www.fidelity.com": site("User-agent: *\nDisallow: /api/"),
  };
  let x = await uma("http://go.fidelity.com/LIterms", { sites });
  eq(de(x.net, "www.fidelity.com").map((r) => r.path), ["/robots.txt", "/social-media/linkedin", "/"]);
  eq([x.res.situacao, x.res.url_lida, x.res.redirecionado, de(x.net, "api.crawl4ai.com")[0].body.url],
     ["lido", "https://www.fidelity.com/", false, "https://www.fidelity.com/"]);
  // a raiz de idioma (/pt-br/) e o destino de verdade: fica, sem a query
  x = await uma("https://crown.com/", { sites: { "crown.com": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 301, headers: { location: "https://www.crown.com/pt-br/?origem=x" } },
                                                  "www.crown.com": site() } });
  eq([x.res.url_lida, de(x.net, "www.crown.com").map((r) => r.path)], ["https://www.crown.com/pt-br/", ["/robots.txt", "/pt-br/"]]);
  ok(edge.RAIZ_IDIOMA.test("/br/en") && edge.RAIZ_IDIOMA.test("/") && !edge.RAIZ_IDIOMA.test("/social-media/linkedin") && !edge.RAIZ_IDIOMA.test("/LIterms"), "raiz de idioma");
  // sem redirecionamento, o caminho do cadastro e o da empresa (unitau.br/aerotau/): fica
  x = await uma("https://www.empresa.com.br/aerotau/", {});
  eq(x.res.url_lida, "https://www.empresa.com.br/aerotau/");
});

await t("50 m3: o robots de OUTRA origem e conferido ANTES do GET nela - o salto para um site que proibe nao recebe GET da pagina", async () => {
  const sites = {
    "a.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 302, headers: { location: "https://b.com.br/x" } },
    "b.com.br": site("User-agent: *\nDisallow: /"),
  };
  const { res, net, custo } = await uma("https://a.com.br/", { sites });
  eq([res.situacao, res.motivo, res.url_lida, res.redirecionado], ["bloqueado_robots", "robots_proibe", "https://b.com.br/x", true]);
  eq([de(net, "b.com.br").map((r) => r.path), de(net, "api.crawl4ai.com").length, custo.length], [["/robots.txt"], 0, 0]);
});

await t("51 m4: robots.txt do PROVEDOR nunca falha aberto - diretivas coladas numa linha (X7) sao separadas de novo (proibe); a Sisprime colada e lida; texto sem diretiva = robots_inalcancavel/robots_ilegivel; vazio libera", async () => {
  const sites = { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 503 } : { status: 200 } };
  const viaProvedor = (md) => uma(URL0, { sites, c4: (b) => b.url.endsWith("/robots.txt") ? c4ok(md) : c4ok() });
  // X7: "User-agent: * Disallow: /" numa linha so - antes virava um user-agent "* disallow: /" e liberava tudo
  let x = await viaProvedor("User-agent: \\* Disallow: /");
  eq([x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length, x.custo[0].motivo], ["bloqueado_robots", "robots_proibe", 1, "regras_1"]);
  // a Sisprime da releitura (o arquivo de 5 linhas colado num paragrafo): as regras dela valem e a home e lida
  x = await viaProvedor("User-agent: \\* Disallow: /wp-admin/ Allow: /wp-admin/admin-ajax.php Sitemap: https://www.empresa.com.br/sitemap\\_index.xml");
  eq([x.res.situacao, x.custo[0].motivo], ["lido", "regras_2"]);
  x = await viaProvedor("# Página não encontrada\n\nVolte para a home.");
  eq([x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length], ["robots_inalcancavel", "robots_ilegivel", 1]);
  eq(x.custo.map((c) => [c.fonte, c.ok, c.motivo]), [["crawl4ai_robots", true, "robots_ilegivel"]]);
  x = await viaProvedor("");
  eq([x.res.situacao, x.custo[0].motivo], ["lido", "regras_0"]);
  eq(edge.robotsDoMarkdown("User-agent: \\* Disallow: /a Allow: /a/b"), "User-agent: *\nDisallow: /a\nAllow: /a/b");
  eq(edge.robotsIlegivel("User-agent: * Disallow: /", edge.parseRobots("User-agent: * Disallow: /")), true, "o parser sozinho ainda ve a linha colada");
  eq(edge.robotsIlegivel("User-agent: *\nDisallow: /", edge.parseRobots("User-agent: *\nDisallow: /")), false);
});

await t("59 robots que proibe so a QUERY do cadastro (NextAge: Disallow: /*?utm_): segue-se o endereco SEM a query, que e o que se le - nenhum GET com o utm", async () => {
  const sites = { "nextage.com.br": site("User-agent: *\nAllow: /\nDisallow: /*?utm_\nDisallow: /admin/") };
  let x = await uma("https://nextage.com.br/?utm_source=linkedinbio&utm_medium=bio", { sites });
  eq([x.res.situacao, x.res.url_lida], ["lido", "https://nextage.com.br/"]);
  eq(de(x.net, "nextage.com.br").map((r) => r.url), ["https://nextage.com.br/robots.txt", "https://nextage.com.br/"]);
  // a pagina proibida tambem sem a query continua bloqueada
  x = await uma("https://nextage.com.br/admin/?utm_source=x", { sites });
  eq([x.res.situacao, x.res.motivo, de(x.net, "nextage.com.br").map((r) => r.path)], ["bloqueado_robots", "robots_proibe", ["/robots.txt"]]);
});

await t("52 m6: nenhum salto para IP, localhost ou nome interno (X5) - nem da pagina, nem do robots.txt; o cadastro com IP nao e site", async () => {
  let x = await uma("https://www.empresa.com.br/", { sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 302, headers: { location: "http://169.254.169.254/latest/meta-data/" } } } });
  eq([x.res.situacao, x.res.motivo], ["fora_do_ar", "destino_interno"]);
  ok(!x.net.reqs.some((r) => /169\.254|localhost|internal/.test(r.host)) && de(x.net, "api.crawl4ai.com").length === 0, "nenhuma chamada ao destino interno nem ao provedor");
  x = await uma(URL0, { sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 301, headers: { location: "http://localhost:8080/robots.txt" } } : { status: 200 } } });
  eq([x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length], ["robots_inalcancavel", "robots_destino_interno", 0]);
  ok(!x.net.reqs.some((r) => r.host === "localhost"), "o robots nao seguiu para localhost");
  for (const h of ["localhost", "metadata.google.internal", "x.local", "10.0.0.1", "169.254.169.254", "intranet"]) eq(edge.hostValido(h), false, h);
  for (const h of ["www.empresa.com.br", "b2h4.ai", "xn--80ak6aa92e.xn--p1ai"]) eq(edge.hostValido(h), true, h);
  eq(edge.normalizarUrl("http://169.254.169.254/latest/"), null);
  eq(edge.normalizarUrl("http://10.0.0.1/"), null);
});

await t("53 m7: excecao inesperada no meio do poll - responde 200 com parou_por, SOLTA o worker e chama o kick; o log leva so o NOME do erro", async () => {
  const db = makeDb({ itens: [item(URL0)], rpc: { ob_cx_site_apply: () => { throw new TypeError("quebrou com " + SENT); } } });
  makeNet({ sites: { "www.empresa.com.br": site() } });
  const r = await run({ action: "poll" });
  eq([r.status, r.body.ok, r.body.parou_por], [200, false, "erro_inesperado"]);
  eq([calls(db, "ob_cx_site_worker_release").length, calls(db, "ob_cx_site_kick").length], [1, 1]);
  ok(logs.some((l) => l.includes("erro_inesperado") && l.includes("TypeError")) && !logs.join("\n").includes(SENT), "so o nome no log");
});

await t("54 m9: a empresa que E a plataforma (Gupy com gupy.io) tem o site lido; o cliente na plataforma continua so_vagas_de_terceiros", async () => {
  const sites = { "www.gupy.io": site() };
  let x = await uma("https://www.gupy.io/", { sites, extra: { company_slug: "gupy", cadastro: { name: "Gupy", website: "https://www.gupy.io/" } } });
  eq([x.res.situacao, x.res.url_lida], ["lido", "https://www.gupy.io/"]);
  x = await uma("https://jobs.solides.com/spacecom", { sites: {}, extra: { company_slug: "spacecom", cadastro: { name: "Spacecom" } } });
  eq([x.res.situacao, x.net.reqs.length], ["so_vagas_de_terceiros", 0]);
  eq(edge.classificarHost("www.catho.com.br", ["catho-online", "Catho"]), null);
  eq(edge.classificarHost("www.catho.com.br", ["Empresa X"]).situacao, "so_vagas_de_terceiros");
  eq(edge.classificarHost("empresa.gupy.io", ["Gupy"]).situacao, "so_vagas_de_terceiros", "subdominio de cliente nunca e a propria");
});

await t("55 m11: redirecionado = o cadastro levou a OUTRO dominio (Faurecia -> forvia.com); mesmo dominio (go.x -> www.x) nao", async () => {
  const sites = { "www.faurecia.com": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 301, headers: { location: "https://www.forvia.com/" } },
                  "www.forvia.com": site() };
  const { res } = await uma("https://www.faurecia.com/", { sites });
  eq([res.situacao, res.url_lida, res.redirecionado], ["lido", "https://www.forvia.com/", true]);
  eq([edge.dominioBase("go.fidelity.com"), edge.dominioBase("www.portoseguro.com.br"), edge.dominioBase("b2h4.ai")], ["fidelity.com", "portoseguro.com.br", "b2h4.ai"]);
});

await t("56 m15: a vez do provedor so e reservada se, na hora dela, couberem a leitura e a IA inteira - senao volta SEM dormir e sem pagar", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "4");
  ENV.set("CRAWL4AI_POR_MINUTO", "2");
  const db = makeDb({ itens: [item(URL0), item(URL0), item(URL0), item(URL0)] });
  const net = makeNet({ sites: { "www.empresa.com.br": site() } });
  await run({ action: "poll" });
  eq(de(net, "api.crawl4ai.com").length, 3, "as vezes de 0, 30 e 60 s cabem; a de 90 s nao (110 - 45 - 3 = 62)");
  const devolvida = db.applies.find((a) => a.p_resultado.desfecho === "retentar");
  eq([devolvida?.p_resultado.motivo, devolvida?.p_custo.length], ["sem_tempo", 0]);
  eq(dormidas.length, 2, "a 4a faixa nao reservou nem dormiu: " + dormidas.join(","));
});

await t("57 M4/M5: o motivo do bom alvo e CODIGO coerente - texto livre, nao_e_potencial_cliente de cliente ou motivo sem o campo que o sustenta: bom alvo descartado (sem lastro)", async () => {
  const casos = [
    ["texto livre (X11)", (d) => { d.bom_alvo.motivo = "900 mil clientes, legado em COBOL e forte aderencia as solucoes da Luby"; }],
    ["texto livre num nao (coerente com o resto - so a lista o pega)", (d) => { d.potencial_cliente = { valor: "nao", trecho: "Somos uma seguradora" };
      d.bom_alvo = { valor: "nao", motivo: "Sem perfil para as ofertas da Luby", confianca: "alta", trecho: "Somos uma seguradora" }; }],
    ["nao_e_potencial_cliente de quem e potencial cliente", (d) => { d.bom_alvo = { valor: "nao", motivo: "nao_e_potencial_cliente", confianca: "alta", trecho: "Somos uma seguradora" }; }],
    ["setor_da_oferta sem setor", (d) => { d.setor = { valor: "nao_da_para_saber", trecho: "" }; }],
    ["pouca_informacao de confianca alta", (d) => { d.bom_alvo.motivo = "pouca_informacao"; d.bom_alvo.confianca = "alta"; }],
    ["trecho de juizo curto (m8)", (d) => { d.potencial_cliente = { valor: "sim", trecho: "uma seguradora" }; d.bom_alvo.trecho = "uma seguradora"; }],
  ];
  for (const [nome, muda] of casos) {
    const d = DADOS_OK(); muda(d);
    const m = edge.montarDecisao(d, PAGINA, URL0);
    eq(m.tipo, "sem_lastro", nome);
    ok(m.descartados.includes("bom_alvo"), nome);
  }
  // o trecho curto descarta SO o campo de juizo dele; o resto fica
  const d = DADOS_OK(); d.setor_regulado = { valor: "sim", trecho: "pela SUSEP." };
  const m = edge.montarDecisao(d, PAGINA, URL0);
  eq([m.tipo, m.decisao.setor_regulado, m.descartados], ["decisao", null, ["setor_regulado"]]);
  // pouca informacao = "sim" de confianca baixa, e aprofunda (nunca "nao" por falta de informacao)
  const d2 = DADOS_OK(); d2.bom_alvo = { valor: "sim", motivo: "pouca_informacao", confianca: "baixa", trecho: "Somos uma seguradora" };
  const m2 = edge.montarDecisao(d2, PAGINA, URL0);
  eq([m2.tipo, m2.aprofundar, edge.decisaoErro(m2.decisao)], ["decisao", true, null]);
});

await t("58 a lista de motivos da edge e a de ob_cx_site_motivos_bom_alvo() (042e); TRECHO_JUIZO_MIN e o do validador; o prompt lido e o v2", async () => {
  const sql = readFileSync(join(HERE, "042e_ob_cx_site_review_3_0.sql"), "utf8").replace(/\r/g, "");
  const arr = /create or replace function public\.ob_cx_site_motivos_bom_alvo\(\)[\s\S]*?select array\[([\s\S]*?)\]::text\[\]/.exec(sql)[1];
  eq(edge.MOTIVOS_BOM_ALVO, [...arr.matchAll(/'([a-z_]+)'/g)].map((m) => m[1]));
  ok(sql.includes("char_length(p_decisao #>> array[v_k, 'trecho']) < " + edge.TRECHO_JUIZO_MIN), "o minimo do trecho de juizo");
  ok(/c_sim\s+constant text\[\] := array\['setor_da_oferta','sinal_da_oferta','pouca_informacao'\]/.test(sql) && edge.MOTIVOS_SIM.join() === "setor_da_oferta,sinal_da_oferta,pouca_informacao", "os motivos de sim");
  eq([edge.PROMPT_ID, edge.IA_MIN_MS, edge.IA_MS, edge.IA_CUSTO_ESTIMADO_USD >= 0.03], ["ob_cx_site_home_v2", edge.IA_MS, 45_000, true]);
});

// ── 4.0: o aprofundamento ------------------------------------------------------
await t("60 escolha de paginas (RF-15): PRIORIDADE (servicos/solucoes/produtos, sobre, cases/clientes, carreiras, o resto), mesma origem, sem query, robots, nunca equipe/login/arquivo, sem repetir, no maximo n", async () => {
  const links = ["/blog/post-1", "/sobre", "/servicos/seguro-auto", "https://outro.com/servicos", "http://www.empresa.com.br/solucoes",
    "/nossa-equipe", "/about/leadership", "/login", "/manual.pdf", "/servicos?utm=1#x", "/cases", "/carreiras", "/privado/servicos",
    "/sobre/", "/Lideran%C3%A7a", "#topo", "mailto:x@empresa.com.br", "/team-building"];
  const R = [{ allow: false, p: "/privado" }];
  // m3 do review da 4.0: o blog sai; m5: o http:// do mesmo host e o mesmo site (lido pela origem da home)
  eq(edge.escolher(links, H, R, new Set(["/"]), 20),
     [H + "/solucoes", H + "/servicos", H + "/servicos/seguro-auto", H + "/sobre", H + "/cases", H + "/carreiras"]);
  eq(edge.escolher(links, H, R, new Set(["/"]), 2), [H + "/solucoes", H + "/servicos"]);
  // m2: governanca, conselho, corpo clinico, medicos, administracao (RI) nunca; "quem somos" sim; o falso positivo de
  // produto (/time-tracking) e aceito. m3: noticias, imprensa. m5: www. x raiz e o mesmo site, nos dois sentidos
  eq(edge.escolher(["https://empresa.com.br/servicos", "https://outro.com.br/x", "/governanca-corporativa", "/conselho-de-administracao",
    "/corpo-clinico", "/nossos-medicos", "/investidores/administracao", "/quem-somos", "/noticias/x", "/blog", "/sala-de-imprensa",
    "/press-releases", "/time-tracking", "/Not%C3%ADcias"], H, [], new Set(["/"]), 20), [H + "/servicos", H + "/quem-somos"]);
  eq(edge.escolher(["https://www.empresa.com.br/sobre"], "https://empresa.com.br", [], new Set(["/"]), 5), ["https://empresa.com.br/sobre"]);
  eq(edge.escolher(["/", "/sobre"], H, [], new Set(["/", "/sobre"]), 5), [], "o que ja foi visto nao volta");
  eq(edge.linksDe({ parse: { links: { internal: [{ href: "/a" }, { href: "" }, "/b"] } } }), ["/a", "/b"]);
});

await t("61 niveis e 20 paginas: home com 30 links = UM lote de 19 (a home e a 1a), sem links no lote cheio; site pequeno vai ate o nivel 4 e para (o ultimo lote sem parse.links)", async () => {
  let x = await umDeep({ links: Array.from({ length: 30 }, (_, i) => `/p${i + 1}`),
    ia: () => iaDeep({ ofertas: [], ganchos: [{ fato: "Tem uma pagina p1 com conteudo", trecho: "Texto da pagina /p1 com conteudo", url: H + "/p1" }] }) });
  eq([lotes(x.net).length, lotes(x.net)[0].body.urls.length, x.r.body.paginas, x.res.resumo.paginas.length], [1, 19, 20, 20]);
  x = await umDeep({ links: ["/a"], lote: loteOk({ "/a": ["/b"], "/b": ["/c"], "/c": ["/d"] }),
    ia: () => iaDeep({ ofertas: [], ganchos: [{ fato: "Tem uma pagina c com conteudo", trecho: "Texto da pagina /c com conteudo", url: H + "/c" }] }) });
  const ls = lotes(x.net);
  eq(ls.map((l) => [l.body.urls, "parse" in l.body]), [[[H + "/a"], true], [[H + "/b"], true], [[H + "/c"], false]]);
  eq(x.res.resumo.paginas.map((p) => p.nivel), [1, 2, 3, 4]);
  eq([edge.NIVEIS_MAX, edge.PAGINAS_MAX], [4, 20]);
  // o texto ao modelo: 20 paginas longas cabem em TEXTO_DEEP_MAX (24 mil caracteres - a entrada e ~80% do custo, 4.4)
  const p30 = Array.from({ length: 30 }, (_, i) => `/p${i + 1}`);
  const longa = (u) => ({ ...linha(new URL(u).pathname), result: { markdown: ("palavra " + new URL(u).pathname + " ").repeat(800) } });
  x = await umDeep({ links: p30, c4: () => homeComLinks(p30, "inicio ".repeat(3000)),
    lote: (b) => ({ linhas: [...b.urls.map(longa), fimLote(b.urls.length, 0.5 * b.urls.length)] }),
    ia: () => iaDeep({ ofertas: [], ganchos: [{ fato: "Tem uma pagina p1 longa", trecho: "palavra /p1 palavra /p1", url: H + "/p1" }] }) });
  const tamanho = de(x.net, "openrouter.ai")[0].body.messages[0].content.length;
  ok(tamanho > 20 * 1100 && tamanho < edge.TEXTO_DEEP_MAX + 2_500, "o texto das 20 paginas no teto: " + tamanho);
  eq(edge.TEXTO_DEEP_MAX, 24_000);
});

await t("62 robots no lote e Crawl-delay: pagina proibida nunca e pedida; com Crawl-delay, UMA pagina por pedido e o intervalo do site entre eles (lote menor); o robots e lido uma vez", async () => {
  const { net, res } = await umDeep({ links: ["/servicos", "/privado/x", "/sobre"],
    sites: { "www.empresa.com.br": site("User-agent: *\nDisallow: /privado\nCrawl-delay: 7\n") } });
  const ls = lotes(net);
  eq(ls.map((l) => l.body.urls), [[H + "/servicos"], [H + "/sobre"]]);
  ok(!JSON.stringify(net.reqs).includes("/privado/x"), "a pagina proibida nao e pedida");
  ok(dormidas.includes(7000), "o Crawl-delay do site entre os pedidos");
  eq(de(net, "www.empresa.com.br").filter((x) => x.path === "/robots.txt").length, 1);
  eq(res.desfecho, "concluido");
});

await t("63 conferencia em todos os niveis: gancho sem URL, de pagina NAO lida ou com trecho inventado cai; evidencia inventada tira a aderencia (null, nao 'nenhuma'); o resto passa no validador", async () => {
  const d = RESUMO_OK();
  d.ofertas[0].evidencias = [{ trecho: "migramos tudo para a nuvem em 2024", url: H + "/servicos" }];
  d.ganchos.push({ fato: "Gancho sem endereco nenhum", trecho: "Lancamos o app Exemplo Seguros em 2026", url: "" },
                 { fato: "Gancho de pagina nao lida", trecho: "Lancamos o app Exemplo Seguros em 2026", url: H + "/outra" },
                 { fato: "Gancho com trecho inventado", trecho: "somos lideres absolutos do mercado", url: H + "/servicos" });
  const { res } = await umDeep({ ia: () => iaDeep(d) });
  eq(res.resumo.ofertas.find((o) => o.oferta_id === "modernizacao-de-legado"), { oferta_id: "modernizacao-de-legado", versao_oferta: 3, aderencia: null, motivo: null, evidencias: [] });
  eq(res.resumo.ganchos.length, 2);
  eq(res.resumo.descartados, { evidencias: 4, ganchos: 3, aderencias: 1 }, "m1: a aderencia tirada pela conferencia e contada");
  eq(resumoErroJS(res.resumo), null);
  // montarResumo direto: oferta fora da resposta = null; gancho de fato curto cai
  const m = edge.montarResumo({ ofertas: [], ganchos: [{ fato: "curto", trecho: "Lancamos o app Exemplo Seguros em 2026", url: H + "/servicos" }] },
    [{ url: H + "/servicos", nivel: 2, texto: PG["/servicos"] }], OFERTAS);
  eq(m.tipo, "sem_lastro");
  // RF-20 (4.4, a Kev: "Mais de 21 milhoes" com um trecho sem o 21): o numero do fato tem de estar no trecho dele; o do motivo,
  // numa evidencia da oferta - senao o gancho cai e a aderencia vira "nao da para saber"
  const d2 = RESUMO_OK();
  d2.ganchos[0].fato = "Lancou o app em 2026 para 5 milhoes de clientes";
  d2.ofertas[1].motivo = "Atende 3 milhoes de segurados.";
  const x2 = await umDeep({ ia: () => iaDeep(d2) });
  eq([x2.res.resumo.ganchos.map((g) => g.fato), x2.res.resumo.ofertas.find((o) => o.oferta_id === "agentes-de-ia").aderencia],
     [["Tem 40 anos e opera em todo o Brasil"], null]);
  eq([edge.numerosNoTrecho("Mais de 21 milhoes de apolices", ["de apolices emitidas em 5 anos"]),
      edge.numerosNoTrecho("Ultrapassou R$ 2,6 bilhoes em 2025", ["ultrapassamos R$ 2,6 bilhoes em faturamento em 2025"]),
      edge.numerosNoTrecho("Opera desde 1985", ["fundada em 1990", "desde 1985"])], [false, true, true]);
});

await t("64 sem lastro: nada conferido = uma 2a chamada COM a nota (nunca identica); de novo sem lastro = falhou/resumo_indisponivel, as duas pagas, NENHUM objeto no Storage", async () => {
  const vazio = { ofertas: [{ oferta_id: "agentes-de-ia", aderencia: "alta", motivo: "x x x", evidencias: [{ trecho: "nao esta na pagina de jeito nenhum", url: H + "/servicos" }] }], ganchos: [] };
  const { net, res, custo, db } = await umDeep({ ia: () => iaDeep(vazio) });
  const ia = de(net, "openrouter.ai");
  eq(ia.length, 2);
  ok(ia[1].body.messages[0].content.endsWith(edge.NOTA_SEM_LASTRO_DEEP), "a 2a leva a nota");
  eq(res, { desfecho: "falhou", motivo: "resumo_indisponivel" });
  eq(custo.filter((c) => c.fonte === "openrouter_site_deep").map((c) => [c.ok, c.motivo]), [[false, "sem_lastro"], [false, "sem_lastro"]]);
  eq(db.uploads.length, 0);
});

await t("65 Storage: um upload falhou = os desta leitura sao apagados e o resumo vai SEM prefixo (markdown_falhou); o slug com % vira ! na chave e fica com % no prefixo gravado", async () => {
  let x = await umDeep({ db: { upload: (p) => (p.endsWith("/2.md") ? { message: "Invalid key" } : null) } });
  eq([x.res.desfecho, "storage_prefix" in x.res, x.r.body.markdown_falhou], ["concluido", false, 1]);
  eq(x.db.removes[0].paths, [1, 2, 3].map((n) => `${x.it.company_slug}/20261021T090146238Z/${n}.md`));
  x = await umDeep({ db: { upload: (p) => (p.endsWith("/3.md") ? new Error("rede") : null) } });
  eq([x.res.desfecho, "storage_prefix" in x.res, x.db.removes.length], ["concluido", false, 1]);
  x = await umDeep({ extra: { company_slug: "sicoob-crediceripa-cooperativa-de-cr%c3%a9dito" } });
  eq(x.res.storage_prefix, "sicoob-crediceripa-cooperativa-de-cr%c3%a9dito/20261021T090146238Z/");
  eq(x.db.uploads[0].path, "sicoob-crediceripa-cooperativa-de-cr!c3!a9dito/20261021T090146238Z/1.md");
  eq([edge.carimbo(LIDO), edge.chaveStorage("a%c3b/x/"), edge.BUCKET], ["20261021T090146238Z", "a!c3b/x/", "cx-sites"]);
});

await t("66 a purga: o banco lista (ob_cx_site_purga_lista), a edge apaga pela API do Storage no bucket cx-sites; sem o lease do worker nao purga; sem tempo, nao purga", async () => {
  const nomes = ["x/20200101T000000000Z/1.md", "y/20261021T090146238Z/2.md"];
  let db = makeDb({ itens: [], rpc: { ob_cx_site_purga_lista: () => ({ data: nomes }) } }); makeNet();
  let r = await run({ action: "poll" });
  eq([db.removes, r.body.purga], [[{ bucket: "cx-sites", paths: nomes }], { apagados: 2, falhou: 0 }]);
  eq(calls(db, "ob_cx_site_purga_lista")[0].args, {});
  db = makeDb({ rpc: { ob_cx_site_claim: () => ({ data: { worker_ocupado: true, itens: [] } }), ob_cx_site_purga_lista: () => ({ data: nomes }) } }); makeNet();
  r = await run({ action: "poll" });
  eq([calls(db, "ob_cx_site_purga_lista").length, db.removes.length, r.body.purga], [0, 0, null]);
  // a home levou o tempo todo: a purga fica para o proximo poll (o pior caso de 142 s se mantem)
  db = makeDb({ itens: [item(URL0)], rpc: { ob_cx_site_purga_lista: () => ({ data: nomes }) } });
  makeNet({ sites: { "www.empresa.com.br": site() }, durIA: edge.PRAZO_MS - 10_000 });
  r = await run({ action: "poll" });
  eq([r.body.purga, calls(db, "ob_cx_site_purga_lista").length], ["sem_tempo", 0]);
});

await t("67 lote cortado no prazo da leitura (prazo - DEEP_FIM_MS - FOLGA_MS): o que chegou fica, o resto nao e esperado; o custo e o das linhas que chegaram (motivo lote_cortado) e o resumo comeca com o tempo inteiro", async () => {
  const { res, custo, net } = await umDeep({ links: ["/servicos", "/sobre", "/p3", "/p4"],
    lote: (b) => ({ linhas: [...b.urls.map((u) => linha(new URL(u).pathname)), fimLote(4, 2)], dur: 15_000 }) });
  eq(custo.find((c) => c.fonte === "crawl4ai_batch"), { fonte: "crawl4ai_batch", creditos: 1.5, paginas: 3, ok: true, motivo: "lote_cortado", duracao_ms: 45_000 });
  eq([res.desfecho, res.resumo.paginas.length], ["concluido", 4]);
  eq(de(net, "openrouter.ai").length, 1);
  eq([edge.DEEP_FIM_MS, edge.IA_DEEP_MS + edge.STORAGE_MS], [58_000, 58_000]);
  // o fim da leitura: LOTE_MS depois do pedido, e nunca depois de prazo - DEEP_FIM_MS - FOLGA_MS (no relogio real, o
  // AbortSignal corta ali e o cancel do stream leva uns ms: sem a folga, o resumo ficaria a ms de DEEP_FIM_MS e voltaria pago)
  eq([edge.fimLeitura(0, 110_000), edge.fimLeitura(20_000, 110_000), edge.fimLeitura(60_000, 110_000), edge.FOLGA_MS], [40_000, 51_000, 51_000, 1_000]);
});

await t("68 falhas do lote e da home pela natureza: 402 = configuracao (para tudo); no_credit numa linha = configuracao; 429 no 1o lote = retentar com o custo da home; 429 no 3o nivel = segue com o que leu; home 403 blocked = falhou; robots que agora proibe a home = falhou sem leitura", async () => {
  let x = await umDeep({ lote: () => ({ status: 402, body: { error: "no_credit" } }) });
  eq([x.res, x.r.body.parou_por, de(x.net, "openrouter.ai").length], [{ desfecho: "configuracao", motivo: "no_credit" }, "no_credit", 0]);
  x = await umDeep({ lote: (b) => ({ linhas: [linha("/servicos"), { url: H + "/sobre", ok: false, error: "no_credit", cost: "0" }, fimLote(2, 0.5)] }) });
  eq([x.res, x.r.body.parou_por], [{ desfecho: "configuracao", motivo: "no_credit" }, "no_credit"]);
  x = await umDeep({ lote: () => ({ status: 429, body: { error: "rate_limited" } }) });
  eq([x.res, x.custo.map((c) => [c.fonte, c.creditos])], [{ desfecho: "retentar", motivo: "crawl4ai_429" }, [["crawl4ai_scrape", 0.5], ["crawl4ai_batch", 0]]]);
  let n = 0;
  x = await umDeep({ links: ["/a"], lote: (b) => (++n === 2 ? { status: 429, body: {} } : loteOk({ "/a": ["/b"] })(b)),
    ia: () => iaDeep({ ofertas: [], ganchos: [{ fato: "Tem uma pagina a com conteudo", trecho: "Texto da pagina /a com conteudo", url: H + "/a" }] }) });
  eq([x.res.desfecho, x.res.resumo.paginas.length], ["concluido", 2]);
  x = await umDeep({ c4: () => ({ status: 403, body: { error: "blocked" } }) });
  eq([x.res, lotes(x.net).length, de(x.net, "openrouter.ai").length], [{ desfecho: "falhou", motivo: "blocked" }, 0, 0]);
  x = await umDeep({ sites: { "www.empresa.com.br": site("User-agent: *\nDisallow: /\n") } });
  eq([x.res, de(x.net, "api.crawl4ai.com").length], [{ desfecho: "falhou", motivo: "robots_proibe" }, 0]);
});

await t("69 falhas da IA do resumo: configuracao (404 de parametros, 503 de roteamento, 402) para tudo SEM a 2a; 429/5xx = retentar; moderacao = falhou; silencio e cobrado pelo teto do deep (0,07)", async () => {
  for (const [st, msg, mo] of [[404, "No endpoints found that can handle the requested parameters", "openrouter_parametros_nao_suportados"],
                                [503, "No available model provider that meets your routing requirements", "openrouter_parametros_nao_suportados"],
                                [402, "Insufficient credits", "openrouter_sem_credito"]]) {
    const x = await umDeep({ ia: () => ({ status: st, body: { error: { message: msg } } }) });
    eq([x.res, x.r.body.parou_por, de(x.net, "openrouter.ai").length], [{ desfecho: "configuracao", motivo: mo }, mo, 1], mo);
  }
  let x = await umDeep({ ia: () => ({ status: 503, body: { error: { message: "upstream" } } }) });
  eq(x.res, { desfecho: "retentar", motivo: "openrouter_http_5xx" });
  x = await umDeep({ ia: () => ({ status: 403, body: { error: { message: "flagged", metadata: { reasons: ["x"] } } } }) });
  eq(x.res, { desfecho: "falhou", motivo: "openrouter_moderacao" });
  x = await umDeep({ ia: () => "timeout" });
  eq([x.res, x.custo.find((c) => c.fonte === "openrouter_site_deep").cost_usd], [{ desfecho: "retentar", motivo: "openrouter_sem_resposta" }, edge.IA_DEEP_CUSTO_ESTIMADO_USD]);
  ok(edge.IA_DEEP_CUSTO_ESTIMADO_USD >= 0.07 && edge.IA_DEEP_CUSTO_ESTIMADO_USD <= 0.12, "estimado <= a IA da reserva do deep (0,12)");
});

await t("70 tempo: o deep que chega sem DEEP_FIM_MS + DEEP_LEITURA_MIN_MS pela frente volta para a fila sem chamar ninguem (sem custo); sem leitura da home = falhou", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "1");
  const home = item(URL0), dp = deepItem();
  const db = makeDb({ itens: [home, dp] });
  const net = makeNet({ sites: { "www.empresa.com.br": site() }, durIA: 44_000, c4: (b) => (b.parse ? homeComLinks(["/servicos"]) : c4ok()) });
  await run({ action: "poll" });
  const ap = db.applies.find((a) => a.p_job_id === dp.job_id);
  eq([ap.p_resultado, ap.p_custo], [{ desfecho: "retentar", motivo: "sem_tempo" }, []]);
  eq(de(net, "api.crawl4ai.com").length, 1, "so a home da 1a empresa");
  eq(de(net, "www.empresa.com.br").map((r) => r.path), ["/robots.txt", "/"], "o deep nao comeca: nem o robots.txt e pedido de novo");
  const x = await umDeep({ extra: { site: { situacao: "lido", url_lida: null, lido_em: LIDO } } });
  eq([x.res, x.net.reqs.length], [{ desfecho: "falhou", motivo: "sem_leitura_da_home" }, 0]);
});

await t("71 LGPD: o texto das paginas so vai ao Storage - nunca ao log, a resposta ou ao apply (so trechos curtos); nem a chave", async () => {
  const { r, ap, db } = await umDeep();
  const tudo = JSON.stringify(r.body) + logs.join("\n") + JSON.stringify(ap);
  ok(!tudo.includes(SENT), "sentinela da pagina vazou");
  ok(!tudo.includes("c4-SEGREDO") && !tudo.includes("or-SEGREDO"), "chave vazou");
  ok(db.uploads.some((u) => u.body.includes(SENT)), "o Markdown (inteiro) vai para o bucket privado");
  ok(JSON.stringify(ap.p_resultado.resumo).match(/"trecho":"[^"]*"/g).every((x) => x.length < 320));
});

await t("72 o banco recusou o resumo (resultado_invalido): fecha o deep (falhou/resumo_recusado_pelo_banco) com o MESMO custo - nunca se perde", async () => {
  let n = 0;
  const { db } = await umDeep({ db: { rpc: { ob_cx_site_apply: () => (n++ === 0
    ? { error: { code: "22023", message: "resultado_invalido: resumo fora do contrato do RF-16 (x)" } } : { data: { status: "falhou" } }) } } });
  const ap = calls(db, "ob_cx_site_apply");
  eq(ap.length, 2);
  eq(ap[1].args.p_resultado, { desfecho: "falhou", motivo: "resumo_recusado_pelo_banco" });
  eq(ap[1].args.p_custo, ap[0].args.p_custo);
});

await t("73 paridade TS x SQL: o carimbo e o de ob_cx_site_prefixo, a pagina de equipe e o texto de ob_cx_site_url_de_equipe (044d), os limites os do validador (044b) e os de ob_cx_site_parametros().deep (041d)", async () => {
  const sql = readFileSync(join(HERE, "044b_ob_cx_site_resumo.sql"), "utf8").replace(/\r/g, "");
  const re = /\n\s+~ '([^']+)'\n\$\$;/.exec(readFileSync(join(HERE, "044d_ob_cx_site_review_4_0.sql"), "utf8").replace(/\r/g, ""))[1];
  eq(edge.EQUIPE.source.replace(/\\\//g, "/"), re, "o mesmo texto da expressao");
  eq(EQUIPE_SQL.source.replace(/\\\//g, "/"), re, "o porte da suite tambem");
  ok(sql.includes("'YYYYMMDD\"T\"HH24MISSMS\"Z\"'") && sql.includes("replace(p_caminho, '%', '!')"), "o formato do carimbo e a troca da chave");
  ok(sql.includes("jsonb_array_length(v_e) not between 1 and 20") && sql.includes("'^[1-4]$'") && sql.includes("jsonb_array_length(v_e) > 5")
     && sql.includes("not between 10 and 200") && sql.includes("not between 1 and 240"), "os limites do validador");
  eq([edge.PAGINAS_MAX, edge.NIVEIS_MAX, edge.GANCHOS_MAX, edge.ADERENCIAS], [20, 4, 5, ["alta", "media", "baixa", "nenhuma"]]);
  const par = readFileSync(join(HERE, "041d_ob_cx_site_review_funcoes.sql"), "utf8");
  ok(par.includes("'deep', jsonb_build_object('creditos_max', 25, 'paginas_max', 20"), "20 paginas = o parametro do banco");
  // os casos que o banco provou com to_char (044, caso 03; e a releitura da Kev de 21/10)
  eq([edge.carimbo("2026-10-21T06:01:46.999999-03:00"), edge.carimbo("2026-10-21T09:01:46+00:00")], ["20261021T090146999Z", "20261021T090146000Z"]);
  eq([edge.PROMPT_DEEP_ID, edge.MARCADORES_DEEP], ["ob_cx_site_deep_v1", ["{{ofertas}}", "{{cadastro}}", "{{url}}", "{{paginas}}"]]);
});

await t("74 paridade do validador do resumo: o porte da suite da o MESMO codigo que ob_cx_site_resumo_erro nos 44 casos da 044", async () => {
  const sql = readFileSync(join(HERE, "044_ob_cx_site_resumo.test.sql"), "utf8").replace(/\r/g, "");
  const r0 = JSON.parse(/v_r0 jsonb := '(.*)';/.exec(sql)[1]);
  const bloco = sql.slice(sql.indexOf("-- CASOS_RESUMO"), sql.indexOf("-- FIM_CASOS_RESUMO"));
  const casos = [...bloco.matchAll(/^\s*\('([^']*)', '(.*)', (null|'[^']*'), (null|'[^']*')\)[,;]\s*$/gm)];
  eq(casos.length, 44, "os 44 casos da 044");
  const tira = (s) => (s === "null" ? null : s.slice(1, -1));
  for (const [, nome, patchTxt, rem, esp] of casos) {
    const patch = JSON.parse(patchTxt.replace("__301__", "x".repeat(301)).replace("__241__", "y".repeat(241)));
    let res = patch;
    if (patch && typeof patch === "object" && !Array.isArray(patch)) { res = { ...r0, ...patch }; if (tira(rem)) delete res[tira(rem)]; }
    eq(resumoErroJS(res), tira(esp), nome);
  }
  eq(resumoErroJS({ ...r0, paginas: Array.from({ length: 21 }, (_, i) => ({ url: H + "/p" + i, nivel: 2 })) }), "paginas_invalida");
});

await t("75 a home do deep so e paga se, depois da vez dela, couberem mais duas vezes do ritmo antes do lote (4.4: a Sicoob pagou a home e voltou sem vez para o lote) - senao volta SEM custo", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "1"); ENV.set("CRAWL4AI_POR_MINUTO", "4");
  const home = item(URL0), dp = deepItem();
  const db = makeDb({ itens: [home, dp] });
  const net = makeNet({ sites: { "www.empresa.com.br": site() }, durIA: 38_000, c4: (b) => (b.parse ? homeComLinks(["/servicos"]) : c4ok()) });
  await run({ action: "poll" });
  const ap = db.applies.find((a) => a.p_job_id === dp.job_id);
  eq([ap.p_resultado, ap.p_custo], [{ desfecho: "retentar", motivo: "sem_tempo" }, []], "sem custo: e devolucao, nao tentativa paga");
  eq(de(net, "api.crawl4ai.com").length, 1, "so a home da 1a empresa");
});

// ── o tratamento do review da 4.0 (04_task_review.md) --------------------------
const LINKS19 = Array.from({ length: 19 }, (_, i) => `/p${i + 1}`);
const iaP1 = () => iaDeep({ ofertas: [], ganchos: [{ fato: "Tem uma pagina p1 com conteudo", trecho: "Texto da pagina /p1 com conteudo", url: H + "/p1" }] });
const comDelay = (s) => ({ "www.empresa.com.br": site(`User-agent: *\nCrawl-delay: ${s}\n`) });

await t("76 M1: Crawl-delay 5/10 s com 19 links = le o que cabe (uma pagina por pedido, o intervalo do site ANTES de cada uma) e o resumo comeca com o tempo inteiro; 30/3600 s = falhou/crawl_delay_alto SEM pagar a home; nenhum sono passa do fim da leitura", async () => {
  for (const [s, n] of [[5, 9], [10, 5]]) {
    const t0 = agora;
    dormidas.length = 0;
    const x = await umDeep({ links: LINKS19, ia: iaP1, sites: comDelay(s) });
    const c4 = de(x.net, "api.crawl4ai.com"), ia = de(x.net, "openrouter.ai");
    eq([x.res.desfecho, ia.length, x.res.resumo.paginas.length], ["concluido", 1, n], `${s} s`);
    ok(lotes(x.net).every((l) => l.body.urls.length === 1), "uma pagina por pedido");
    ok(c4.slice(1).every((r, i) => r.t - c4[i].t >= s * 1000), "o intervalo do site entre os pedidos (a home inclusive)");
    ok(ia[0].t - t0 <= edge.PRAZO_MS - edge.DEEP_FIM_MS, `o resumo comeca com o tempo inteiro (${ia[0].t - t0})`);
    ok(dormidas.filter((d) => d === s * 1000).length === n - 1, "um sono do site por pagina pedida: " + dormidas.join(","));
    ok(x.r.body.ms <= edge.PRAZO_MS, "nada passa do prazo: " + x.r.body.ms);
  }
  for (const s of [30, 3600]) {
    dormidas.length = 0;
    const x = await umDeep({ links: LINKS19, ia: iaP1, sites: comDelay(s) });
    eq([x.res, x.custo, de(x.net, "api.crawl4ai.com").length, de(x.net, "openrouter.ai").length, dormidas],
       [{ desfecho: "falhou", motivo: "crawl_delay_alto" }, [], 0, 0, []], `${s} s`);
    ok(x.r.body.ms < 1_000, "nenhum sono: " + x.r.body.ms);
  }
  eq(edge.CRAWL_DELAY_MAX_MS, 20_000);
});

await t("77 M1: a home do deep so e paga se, depois dela, couber tambem o intervalo do site (Crawl-delay 20 s com o deep comecando aos 20 s = volta SEM custo)", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "1");
  const home = item(URL0), dp = deepItem();
  const db = makeDb({ itens: [home, dp] });
  const net = makeNet({ sites: comDelay(20), durIA: 20_000, c4: (b) => (b.parse ? homeComLinks(LINKS19) : c4ok()), lote: loteOk(), ia: (b) => (b.model === CFG.llm_model ? iaOk() : iaP1()) });
  await run({ action: "poll" });
  const ap = db.applies.find((a) => a.p_job_id === dp.job_id);
  eq([ap.p_resultado, ap.p_custo], [{ desfecho: "retentar", motivo: "sem_tempo" }, []], "devolucao sem custo");
  eq(de(net, "api.crawl4ai.com").length, 1, "so a home da 1a empresa");
});

await t("78 M2: {purga: true} (o kick sem trabalho) = so o lease (claim com p_rounds VAZIO), a purga e o release - nao le prompt nem oferta, nao chama provedor e NAO encadeia (sem kick: o relogio e o cron)", async () => {
  const nomes = ["x/20200101T000000000Z/1.md", "y/20261021T090146238Z/2.md"];
  const db = makeDb({ prompt: null, promptDeep: null, rpc: { ob_cx_site_purga_lista: () => ({ data: nomes }) } });
  const net = makeNet();
  const r = await run({ action: "poll", purga: true });
  eq([r.status, r.body.ok, r.body.processados, r.body.purga, r.body.kick, r.body.reinvocar], [200, true, 0, { apagados: 2, falhou: 0 }, null, false]);
  eq(calls(db, "ob_cx_site_claim").map((c) => [c.args.p_rounds, c.args.p_limit]), [[[], 1]], "uma claim, sem rodada nenhuma");
  eq([db.selects.length, calls(db, "ob_cx_site_kick").length, calls(db, "ob_cx_site_worker_release").length, net.reqs.length, db.removes.length], [0, 0, 1, 0, 1]);
  // o poll normal continua encadeando; e o purga que nao e true e ignorado (poll normal)
  const db2 = makeDb({ prompt: null });
  eq((await run({ action: "poll", purga: "sim" })).body.motivo, "prompt_ausente");
  eq(calls(db2, "ob_cx_site_claim").length, 0);
});

await t("79 M3/m2/m1: o fato com a GRANDEZA e as palavras com maiuscula do trecho (os 3 casos do review); cargo + nome de pessoa cai; a aderencia tirada e contada", async () => {
  const PGX = [{ url: H + "/servicos", nivel: 2, texto: "Atendemos 21 milhões de segurados. Faturamos R$ 2,6 milhões em 2024. Nosso CEO, João Silva, lidera a expansão. Sede em Curitiba. O Dr. Paulo Souza fundou a clinica." }];
  const g = (fato, trecho) => edge.montarResumo({ ofertas: [], ganchos: [{ fato, trecho, url: H + "/servicos" }] }, PGX, OFERTAS, "Seguradora Exemplo").tipo;
  eq([g("Atende mais de 21 bilhões de segurados", "Atendemos 21 milhões de segurados"),
      g("Faturou R$ 2,6 bilhões em 2024", "Faturamos R$ 2,6 milhões em 2024"),
      g("Líder nacional em seguro digital, com sede em Curitiba e operação no Chile", "Atendemos 21 milhões de segurados")],
     ["sem_lastro", "sem_lastro", "sem_lastro"], "os 3 casos do review (antes: aceitos)");
  eq([g("Atende mais de 21 milhões de segurados", "Atendemos 21 milhões de segurados"),
      g("A Seguradora Exemplo tem sede em Curitiba", "Sede em Curitiba")], ["resumo", "resumo"], "a grandeza igual; o nome da empresa e o lugar do trecho");
  eq([g("O CEO lidera a expansão da empresa", "Nosso CEO, João Silva, lidera a expansão"),
      g("A clinica foi fundada por um medico", "O Dr. Paulo Souza fundou a clinica")], ["sem_lastro", "sem_lastro"], "m2: cargo + nome no trecho");
  eq([edge.numerosNoTrecho("Mais de 2,6 mi de vidas", ["2,6 milhões de vidas"]), edge.numerosNoTrecho("21 mil clientes", ["21.000 clientes"]),
      edge.numerosNoTrecho("Cresceu 30% em 2025", ["cresceu 30 % em 2025"]), edge.numerosNoTrecho("5 bi em ativos", ["5 bairros"])],
     [true, false, true, false]);
  eq([edge.temPessoa("Nosso CEO, João Silva, lidera"), edge.temPessoa("Atendemos clientes em São Paulo e no Rio"), edge.temPessoa("O head de TI")], [true, false, false]);
  // m1: a aderencia que o modelo deu e a conferencia tirou (motivo vazio; numero do motivo fora da evidencia) e contada
  const m = edge.montarResumo({ ofertas: [
      { oferta_id: "agentes-de-ia", aderencia: "alta", motivo: "", evidencias: [{ trecho: "Atendemos 21 milhões de segurados", url: H + "/servicos" }] },
      { oferta_id: "modernizacao-de-legado", aderencia: "media", motivo: "Atende 5 milhões de segurados", evidencias: [{ trecho: "Atendemos 21 milhões de segurados", url: H + "/servicos" }] }],
    ganchos: [{ fato: "Atende 21 milhões de segurados", trecho: "Atendemos 21 milhões de segurados", url: H + "/servicos" }] }, PGX, OFERTAS);
  eq([m.tipo, m.resumo.descartados, m.resumo.ofertas.map((o) => o.aderencia)], ["resumo", { evidencias: 0, ganchos: 0, aderencias: 2 }, [null, null]]);
  eq(resumoErroJS(m.resumo), null, "o banco aceita (044d)");
});

await t("80 5.0, a REDE DE PROTECAO do RF-14 (decisao 13 da dona): o nao de quem e potencial cliente (contraindicacao em todas, fora dos setores) e decisao gravavel e APROFUNDA; concorrente nunca", async () => {
  for (const motivo of ["contraindicacao_em_todas", "fora_dos_setores"]) {
    const d = DADOS_OK(); d.bom_alvo = { valor: "nao", motivo, confianca: "alta", trecho: "Somos uma seguradora" };
    const m = edge.montarDecisao(d, PAGINA, URL0);
    eq([m.tipo, m.aprofundar, m.concorrente, m.decisao?.bom_alvo?.valor, m.decisao?.potencial_cliente?.valor, edge.decisaoErro(m.decisao)],
       ["decisao", true, false, "nao", "sim", null], motivo);
    eq(edge.bomAlvoIncoerente(m.decisao), false, motivo);
  }
  // pela edge inteira: o apply recebe aprofundar = true e a decisao com o "nao" (o Pipefy da 3.0, que antes ficava sem decisao)
  const d = DADOS_OK(); d.bom_alvo = { valor: "nao", motivo: "contraindicacao_em_todas", confianca: "alta", trecho: "Somos uma seguradora" };
  const { r, res, net } = await uma(URL0, { ia: () => iaOk(d) });
  eq([res.desfecho, res.aprofundar, res.decisao.bom_alvo.valor, r.body.aprofundar, r.body.lidos, de(net, "openrouter.ai").length],
     ["concluido", true, "nao", 1, 1, 1]);
  // o concorrente continua fora da rede (o ajuste o tira de potencial cliente e ele nao aprofunda)
  const dc = DADOS_OK(); dc.concorrente = { valor: "sim", trecho: "Seguro auto e residencial" };
  dc.bom_alvo = { valor: "nao", motivo: "contraindicacao_em_todas", confianca: "alta", trecho: "Somos uma seguradora" };
  const mc = edge.montarDecisao(dc, PAGINA, URL0);
  eq([mc.tipo, mc.aprofundar, mc.decisao.potencial_cliente.valor, mc.decisao.bom_alvo.motivo], ["decisao", false, "nao", "concorrente"]);
});

await t("81 5.0 (v11, o achado da integracao): o deep que volta sem_tempo SEM custo PARA a faixa - nao pega o proximo deep no mesmo poll (antes: devolvia um atras do outro, cada um gastando uma devolucao)", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "1"); ENV.set("CRAWL4AI_POR_MINUTO", "4");
  const home = item(URL0), dp1 = deepItem(), dp2 = deepItem();
  const db = makeDb({ itens: [home, dp1, dp2], rpc: { ob_cx_site_kick: () => ({ data: { chamado: true, request_id: 7 } }) } });
  const net = makeNet({ sites: { "www.empresa.com.br": site() }, durIA: 38_000, c4: (b) => (b.parse ? homeComLinks(["/servicos"]) : c4ok()) });
  const r = await run({ action: "poll" });
  const ap1 = db.applies.find((a) => a.p_job_id === dp1.job_id);
  eq([ap1.p_resultado, ap1.p_custo], [{ desfecho: "retentar", motivo: "sem_tempo" }, []]);
  eq([calls(db, "ob_cx_site_claim").length, db.applies.some((a) => a.p_job_id === dp2.job_id)], [2, false], "a faixa parou: o dp2 nao foi pego");
  // houve progresso (a home): o kick e chamado e a cadeia segue
  eq([calls(db, "ob_cx_site_kick").length, r.body.kick, r.body.reinvocar], [1, "chamado", true]);
  ok(edge.semTempoSemCusto({ resultado: { desfecho: "retentar", motivo: "sem_tempo" }, custo: [] }), "sem custo");
  ok(!edge.semTempoSemCusto({ resultado: { desfecho: "retentar", motivo: "sem_tempo" }, custo: [{ creditos: 0.5 }] }), "com credito e tentativa paga");
  ok(!edge.semTempoSemCusto({ resultado: { desfecho: "retentar", motivo: "crawl4ai_429" }, custo: [] }), "outra devolucao");
});

await t("82 review M3 (v12): o deep 1o do poll que nao caberia nem com o poll inteiro (ritmo 1/min: a home do deep exige 58 + 2 x 60 + 3 s) volta sem_tempo_no_inicio SEM custo - o banco conta e recua (045d) - e a faixa SEGUE (pega o proximo); sem a guarda sem_progresso da v11, o kick e chamado", async () => {
  ENV.set("CRAWL4AI_SIMULTANEAS", "1"); ENV.set("CRAWL4AI_POR_MINUTO", "1");
  const dp1 = deepItem(), dp2 = deepItem();
  const db = makeDb({ itens: [dp1, dp2], rpc: { ob_cx_site_kick: () => ({ data: { chamado: true, request_id: 8 } }) } });
  const net = makeNet({ sites: { "www.empresa.com.br": site() }, c4: () => homeComLinks(["/servicos"]) });
  const r = await run({ action: "poll" });
  const ap = (it) => db.applies.find((a) => a.p_job_id === it.job_id);
  eq([ap(dp1)?.p_resultado, ap(dp1)?.p_custo, ap(dp2)?.p_resultado],
     [{ desfecho: "retentar", motivo: "sem_tempo_no_inicio" }, [], { desfecho: "retentar", motivo: "sem_tempo_no_inicio" }],
     "os dois: nem com o poll inteiro (e a faixa nao parou no 1o)");
  eq([r.body.processados, r.body.retentar, r.body.kick, r.body.reinvocar, calls(db, "ob_cx_site_kick").length,
      calls(db, "ob_cx_site_worker_release").length, de(net, "api.crawl4ai.com").length], [2, 2, "chamado", true, 1, 1, 0]);
});

// o robots.txt que leva `ms` (saltos de ate 8 s, o ROBOTS_MS) e diz Crawl-delay `delay`
const robotsLento = (ms, delay = 20) => ({ "www.empresa.com.br": (m, u) => {
  const txt = { status: 200, body: `User-agent: *\nCrawl-delay: ${delay}\n` };
  if (u.pathname === "/robots.txt") { agora += Math.min(ms, 8_000); return ms > 8_000 ? { status: 301, headers: { location: "/r2/robots.txt" } } : txt; }
  if (u.pathname === "/r2/robots.txt") { agora += ms - 8_000; return txt; }
  return { status: 200, body: "<html>ok</html>" };
} });

await t("83 review M3 (o cenario do revisor): o deep 1o e unico do poll com Crawl-delay 20 s e o robots.txt levando 16 s (dois saltos de 8 s) nao caberia nem com o poll inteiro -> sem_tempo_no_inicio SEM custo e sem chamar provedor; com o robots em 0 e 12 s, le", async () => {
  for (const ms of [0, 12_000]) {
    const x = await umDeep({ sites: robotsLento(ms) });
    eq([x.res?.desfecho, x.r.body.aprofundados], ["concluido", 1], `robots em ${ms} ms`);
  }
  const x = await umDeep({ sites: robotsLento(16_000) });
  eq([x.res, x.custo, de(x.net, "api.crawl4ai.com").length, de(x.net, "openrouter.ai").length, x.r.body.retentar],
     [{ desfecho: "retentar", motivo: "sem_tempo_no_inicio" }, [], 0, 0, 1], "robots em 16 s");
});

await t("84 review M3: a HOME 1a do poll que gasta 80 s no robots.txt (5 redirecionamentos: 6 pedidos de 8 s) e nos saltos do proprio endereco (4 GETs de 8 s) nao caberia nem inteira (a IA exige 45 + 3 s) -> sem_tempo_no_inicio SEM custo; a faixa sem vez so pelo ritmo continua sem_tempo (caso 56)", async () => {
  const lento = { "www.empresa.com.br": (m, u) => {
    agora += 8_000;
    const n = /^\/r(\d)\/robots\.txt$/.exec(u.pathname);
    if (u.pathname === "/robots.txt" || n) { const i = n ? Number(n[1]) : 0; return i < 5 ? { status: 301, headers: { location: `/r${i + 1}/robots.txt` } } : { status: 404 }; }
    return u.pathname === "/" ? { status: 301, headers: { location: "/inicio" } } : { status: 200, body: "<html>ok</html>" };
  } };
  const { res, custo, net, r } = await uma(URL0, { sites: lento });
  eq([res, custo, de(net, "api.crawl4ai.com").length, de(net, "openrouter.ai").length, r.body.retentar],
     [{ desfecho: "retentar", motivo: "sem_tempo_no_inicio" }, [], 0, 0, 1]);
  ok(r.body.ms > 62_000, "o proprio job passou de PRAZO_MS - IA_MIN_MS - CHAMADA_MIN_MS: " + r.body.ms);
});

// ── 9.0: o modo local (OB_CX_SITE_LOCAL=1) ----------------------------------------
// o ambiente do leitor: o segredo da edge fina; o LI_PUSH_SECRET e a service role ESTAO aqui so para provar que nao servem
const ENV_LOCAL = { OB_CX_SITE_LOCAL: "1", CX_SITE_LOCAL_SECRET: "segredo-local", LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co", SUPABASE_SERVICE_ROLE_KEY: "k-service" };
const comoLocal = () => { ENV = new Map(Object.entries(ENV_LOCAL)); };
const HL = { "x-cx-site-local": "segredo-local" };
const USO_LOCAL = { cost: 0, prompt_tokens: 3100, completion_tokens: 900, equivalente_api_usd: 0.0512 };
const c4local = (markdown = PAGINA) => ({ status: 200, headers: { "x-c4-cost": "0" }, body: { ok: true, markdown } });
const iaLocal = (dados = DADOS_OK(), uso = USO_LOCAL) => ({ status: 200, body: { model: "claude-sonnet-5-5",
  choices: [{ message: { content: JSON.stringify(dados) }, finish_reason: "stop" }], usage: uso } });
async function umLocal(url, { sites, c4 = () => c4local(), ia = () => iaLocal(), lote, extra = {}, etapa, db: dbOpts } = {}) {
  comoLocal();
  const it = etapa === "deep" ? deepItem(extra) : item(url, extra);
  const db = makeDb({ itens: [it], ...(dbOpts ?? {}) });
  const net = makeNet({ sites: sites ?? { "www.empresa.com.br": site() }, c4, ia, lote });
  const r = await run({ action: "poll", round_id: ROUND }, HL);
  const ap = db.applies.find((a) => a.p_job_id === it.job_id);
  return { r, db, net, it, ap, res: ap?.p_resultado, custo: ap?.p_custo ?? [] };
}

await t("85 9.0 modo local: as fontes do leitor (local_* sem creditos, claude_code_site_* com US$ 0 e o equivalente em API), o resultado igual ao da nuvem, a claim de UMA rodada e o fim do poll SEM purga e SEM kick (o laco do leitor faz os dois)", async () => {
  const { r, db, res, custo } = await umLocal(URL0);
  eq([r.status, r.body.ok, r.body.lidos, r.body.kick, r.body.purga, r.body.reinvocar, r.body.custo], [200, true, 1, "laco_do_leitor", "no_leitor", false, { creditos: 0, usd: 0 }]);
  eq([res.desfecho, res.situacao, res.modelo, res.aprofundar], ["concluido", "lido", "claude-sonnet-5-5", true]);
  eq(custo.map((x) => [x.fonte, "creditos" in x, x.cost_usd ?? null, x.equivalente_api_usd ?? null, x.modelo ?? null, x.tokens_entrada ?? null]),
     [["local_scrape", false, null, null, null, null], ["claude_code_site_home", false, 0, 0.0512, "claude-sonnet-5-5", 3100]]);
  eq([calls(db, "ob_cx_site_kick").length, calls(db, "ob_cx_site_purga_lista").length, calls(db, "ob_cx_site_worker_release").length, db.uploads.length, db.removes.length], [0, 0, 1, 0, 0]);
  eq(calls(db, "ob_cx_site_claim")[0].args.p_rounds, [ROUND]);
  eq(chaveDoCliente, "segredo-local", "o cliente recebe o segredo da edge fina, nunca a service role");
});

await t("86 9.0 modo local, o deep: local_scrape e local_batch sem creditos, claude_code_site_deep com US$ 0 e o equivalente; o upload recusado pelo cliente do leitor = o resumo vale SEM storage_prefix (markdown_falhou, provisorio ate a 10.0)", async () => {
  const x = await umLocal(URL0, { etapa: "deep",
    c4: () => ({ ...homeComLinks(["/servicos", "/sobre"]), headers: { "x-c4-cost": "0" } }),
    lote: (b) => ({ linhas: [...b.urls.map((u) => linha(new URL(u).pathname, null, "0")), fimLote(b.urls.length, 0)] }),
    ia: () => iaLocal(RESUMO_OK(), { ...USO_LOCAL, equivalente_api_usd: 0.081 }),
    db: { upload: () => ({ message: "upload_recusado_no_leitor" }) } });
  eq([x.r.body.aprofundados, x.r.body.markdown_falhou, x.res.desfecho, "storage_prefix" in x.res, x.res.modelo], [1, 1, "concluido", false, "claude-sonnet-5-5"]);
  eq(x.custo.map((c) => [c.fonte, "creditos" in c, c.cost_usd ?? null, c.equivalente_api_usd ?? null]),
     [["local_scrape", false, null, null], ["local_batch", false, null, null], ["claude_code_site_deep", false, 0, 0.081]]);
});

await t("87 9.0 modo local, falha fechada: sem CX_SITE_LOCAL_SECRET = secret_ausente (nomeado); o x-li-secret com o LI_PUSH_SECRET NAO abre; o poll sem round_id e recusado - tudo antes do banco e da rede; e a service role e as chaves da nuvem nao sao exigidas", async () => {
  comoLocal(); ENV.delete("CX_SITE_LOCAL_SECRET");
  makeDb(); let net = makeNet();
  let r = await run({ action: "poll", round_id: ROUND }, HL);
  eq([r.status, r.body.motivo, r.body.detalhe], [500, "secret_ausente", { segredo: "CX_SITE_LOCAL_SECRET" }]);
  comoLocal();
  r = await run({ action: "poll", round_id: ROUND }, { "x-li-secret": "s3cr3t" });
  eq([r.status, r.body.motivo], [401, "nao_autorizado"], "o LI_PUSH_SECRET nao abre o leitor");
  r = await run({ action: "poll", round_id: ROUND }, { "x-cx-site-local": "outro" });
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]);
  r = await run({ action: "poll" }, HL);
  eq([r.status, r.body.motivo], [400, "round_id_invalido"]);
  eq([net.reqs.length, clientsCriados], [0, 0]);
  comoLocal(); ENV.delete("SUPABASE_SERVICE_ROLE_KEY");
  makeDb({ itens: [] }); net = makeNet();
  r = await run({ action: "poll", round_id: ROUND }, HL);
  eq([r.status, r.body.ok, clientsCriados, chaveDoCliente], [200, true, 1, "segredo-local"]);
});

await t("88 9.0 os codigos do servidor local: navegador quebrado, versao errada, servidor fora, pedido invalido e codigo DESCONHECIDO = CONFIGURACAO (para tudo, sem chamar a IA, com o que fazer); leitor_site_429 = passageiro (retentar, nunca bloqueado); leitor_destino_interno = fora_do_ar/destino_interno", async () => {
  for (const cod of ["leitor_navegador_quebrado", "leitor_versao_errada", "leitor_servidor_fora", "leitor_pedido_invalido", "leitor_desconhecido_novo"]) {
    const x = await umLocal(URL0, { c4: () => ({ status: 503, body: { ok: false, error: cod } }) });
    eq([x.res, x.r.body.ok, x.r.body.parou_por, de(x.net, "openrouter.ai").length], [{ desfecho: "configuracao", motivo: cod }, false, cod, 0], cod);
    ok(x.r.body.o_que_fazer, "o que fazer: " + cod);
    eq(x.custo.map((c) => [c.fonte, c.motivo]), [["local_scrape", cod]]);
  }
  let x = await umLocal(URL0, { c4: () => ({ status: 429, body: { ok: false, error: "leitor_site_429" } }) });
  eq([x.res, x.r.body.ok, x.r.body.retentar, x.r.body.parou_por], [{ desfecho: "retentar", motivo: "leitor_site_429" }, true, 1, null]);
  x = await umLocal(URL0, { c4: () => ({ status: 403, body: { ok: false, error: "leitor_destino_interno" } }) });
  eq([x.res.desfecho, x.res.situacao, x.res.motivo, de(x.net, "openrouter.ai").length], ["concluido", "fora_do_ar", "destino_interno", 0]);
  // o motivo do provedor no modo local vira do leitor (o servidor caiu no meio: rede)
  x = await umLocal(URL0, { c4: () => new Error("ECONNRESET") });
  eq(x.res, { desfecho: "retentar", motivo: "leitor_rede" });
});

await t("89 9.0 os codigos do adaptador do claude -p: cota esgotada, sem login, ausente, saida ilegivel = CONFIGURACAO (o disjuntor: sem a 2a chamada, US$ 0); erro da API e silencio = passageiros; no modo local o silencio custa US$ 0 (nunca o teto estimado); codigo fora da lista segue a regra de hoje", async () => {
  for (const cod of ["claude_cota_esgotada", "claude_sem_login", "claude_ausente", "claude_saida_ilegivel"]) {
    const x = await umLocal(URL0, { ia: () => ({ status: 402, body: { error: { code: cod, message: cod } } }) });
    eq([x.res, x.r.body.parou_por, de(x.net, "openrouter.ai").length], [{ desfecho: "configuracao", motivo: cod }, cod, 1], cod);
    eq(x.custo.filter((c) => c.fonte === "claude_code_site_home").map((c) => [c.cost_usd, c.ok, c.motivo]), [[0, false, cod]]);
    ok(x.r.body.o_que_fazer, "o que fazer: " + cod);
  }
  let x = await umLocal(URL0, { ia: () => ({ status: 503, body: { error: { code: "claude_erro_api", message: "x" } } }) });
  eq([x.res, x.r.body.ok], [{ desfecho: "retentar", motivo: "claude_erro_api" }, true]);
  x = await umLocal(URL0, { ia: () => "timeout" });
  eq([x.res, x.custo.find((c) => c.fonte === "claude_code_site_home")?.cost_usd], [{ desfecho: "retentar", motivo: "claude_sem_resposta" }, 0]);
  x = await umLocal(URL0, { ia: () => ({ status: 402, body: { error: { code: "claude_inventado", message: "x" } } }) });
  eq([x.res, x.r.body.parou_por], [{ desfecho: "configuracao", motivo: "claude_sem_credito" }, "claude_sem_credito"]);
});

await t("90 9.0 a rede do leitor recusa o IP (Recusa, name DestinoInterno): no robots da origem = fora_do_ar/destino_interno SEM chamar o crawl4ai; num salto do endereco = o mesmo; no deep = falhou/destino_interno; a falha de rede comum NAO vira destino interno", async () => {
  const recusa = () => Object.assign(new Error("destino_interno"), { name: "DestinoInterno" });
  let x = await umLocal(URL0, { sites: { "www.empresa.com.br": () => recusa() } });
  eq([x.res.desfecho, x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length, de(x.net, "openrouter.ai").length], ["concluido", "fora_do_ar", "destino_interno", 0, 0]);
  x = await umLocal("https://a.com.br/", { sites: {
    "a.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : { status: 302, headers: { location: "https://b.com.br/" } },
    "b.com.br": () => recusa() } });
  eq([x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length], ["fora_do_ar", "destino_interno", 0]);
  // o DNS que muda entre o robots (publico) e o GET da pagina (interno): a recusa no GET do salto tambem fecha a empresa
  x = await umLocal(URL0, { sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : recusa() } });
  eq([x.res.situacao, x.res.motivo, de(x.net, "api.crawl4ai.com").length, de(x.net, "openrouter.ai").length], ["fora_do_ar", "destino_interno", 0, 0]);
  x = await umLocal(URL0, { etapa: "deep", sites: { "www.empresa.com.br": () => recusa() } });
  eq(x.res, { desfecho: "falhou", motivo: "destino_interno" });
  x = await umLocal(URL0, { sites: { "www.empresa.com.br": (m, u) => u.pathname === "/robots.txt" ? { status: 404 } : new Error("ECONNRESET") } });
  eq([x.res.situacao, x.res.motivo ?? null], ["lido", null]);
});

console.log(`\n${pass} de ${pass + fails.length} ok`);
if (fails.length) { console.log("FALHAS:\n" + fails.join("\n")); process.exit(1); }
