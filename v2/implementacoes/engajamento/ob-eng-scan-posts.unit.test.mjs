// =============================================================================
// Testes unitarios da edge ob-eng-scan-posts (tarefa 4.0)
//
// COMO ISSO RODA SEM DENO
// Nao ha runner local de edge neste ambiente (CLAUDE.md: "Edge functions are
// single-file Deno with no local test runner") e o Deno nao esta instalado. Em
// vez de escrever teste que nunca roda, o harness abaixo carrega o PROPRIO
// index.ts da edge dentro do Node 24 (que faz type-stripping nativo de .ts):
//   1. le o fonte e troca o unico import remoto (esm.sh) por um stub local;
//   2. injeta um global `Deno` (env + serve no-op) antes do import;
//   3. mocka `fetch` (Unipile + OpenRouter) e o cliente supabase-js.
// O que roda e o codigo de producao, linha por linha — nao uma copia.
//
// Rodar:  node ob-eng-scan-posts.unit.test.mjs
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = join(HERE, "edge-functions", "ob-eng-scan-posts", "index.ts");

// ── 1. Deno global ------------------------------------------------------------
const ENV = new Map(Object.entries({
  UNIPILE_DSN: "api50.unipile.com:18017",
  UNIPILE_API_KEY: "k-unipile",
  OPENROUTER_API_KEY: "k-openrouter",
  LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
}));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

// ── 2. carregar a edge --------------------------------------------------------
globalThis.__createClient = () => globalThis.__sb;
const shimmed = readFileSync(SRC, "utf8").replace(
  /^import \{ createClient \}.*$/m,
  "const createClient = globalThis.__createClient;",
);
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "eng-scan-")), "index.ts");
writeFileSync(tmp, shimmed);
const edge = await import(pathToFileURL(tmp).href);

// ── 3. mini-runner ------------------------------------------------------------
let pass = 0;
const fails = [];
const t = async (name, fn) => {
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };
// v6: a edge passou a chamar uma RPC de LEITURA (o corte de ano). Os testes de ledger
// aferem so a escrita, que e a ob_eng_record_action.
const ledger = (calls) => calls.rpcs.filter((r) => r.name === "ob_eng_record_action");

// ── 4. fake supabase ----------------------------------------------------------
function makeSb(rows, opts = {}) {
  const calls = { updates: [], upserts: [], rpcs: [], selects: [] };
  const from = (table) => {
    const filters = [];
    const run = () => (rows[table] ?? []).filter((r) => filters.every(([kind, col, a, b]) => {
      if (kind === "eq") return r[col] === a;
      if (kind === "in") return a.includes(r[col]);
      if (kind === "not") return a === "is" && b === null ? r[col] != null : true;
      return true;
    }));
    const api = {
      select() { calls.selects.push(table); return api; },
      eq(c, v) { filters.push(["eq", c, v]); return api; },
      in(c, v) { filters.push(["in", c, v]); return api; },
      not(c, op, v) { filters.push(["not", c, op, v]); return api; },
      maybeSingle: async () => ({ data: run()[0] ?? null, error: null }),
      update(patch) {
        const rec = { table, patch, filters: [] };
        calls.updates.push(rec);
        return { eq: async (c, v) => { rec.filters.push([c, v]); return { error: null }; } };
      },
      upsert: async (row, opts) => { calls.upserts.push({ table, row, opts }); return { error: null }; },
      then: (res, rej) => Promise.resolve({ data: run(), error: null }).then(res, rej),
    };
    return api;
  };
  const rpc = async (name, args) => {
    calls.rpcs.push({ name, args });
    // v6: o corte de ano vigente e LEITURA e tem falha propria. O default e um corte
    // fixo e antigo, para os testes das outras regras nao dependerem do calendario
    // (um YESTERDAY em 1o de janeiro seria "ano anterior").
    if (name === "ob_eng_post_min_posted_at") {
      if (opts.cutoffError) return { data: null, error: { message: opts.cutoffError } };
      return { data: "minPostedAt" in opts ? opts.minPostedAt : CORTE_PADRAO, error: null };
    }
    return opts.rpcError ? { data: null, error: { message: opts.rpcError } } : { data: { ok: true }, error: null };
  };
  return { sb: { from, rpc }, calls };
}

// ── 5. fake fetch -------------------------------------------------------------
const res = (body, status = 200) => ({ ok: status < 400, status, json: async () => body });
function makeFetch({ posts = [], lookup = null, llm = null, postsStatus = 200, lookupStatus = 200 }) {
  const seen = { posts: 0, lookup: 0, llm: 0, llmBodies: [] };
  globalThis.fetch = async (url, init) => {
    const u = String(url);
    if (u.includes("openrouter.ai")) {
      seen.llm++; seen.llmBodies.push(JSON.parse(init.body));
      if (llm instanceof Error) throw llm;
      if (llm?.__status) return res({}, llm.__status);
      return res({ choices: [{ message: { content: JSON.stringify(llm) } }] });
    }
    if (/\/users\/[^/?]+\/posts/.test(u)) {
      seen.posts++;
      return res(postsStatus >= 400 ? { type: "errors/x" } : { object: "PostList", items: posts, cursor: null }, postsStatus);
    }
    seen.lookup++;
    return res(lookupStatus >= 400 ? { type: "errors/not_found" } : lookup, lookupStatus);
  };
  return seen;
}

// ── 6. fixtures ---------------------------------------------------------------
const ROUTINE = "11111111-1111-1111-1111-111111111111";
const TARGET = "22222222-2222-2222-2222-222222222222";
const LEAD = "33333333-3333-3333-3333-333333333333";
const ACCOUNT = "WFlzk3F2QFi2V9_nfDJyLA";
const YESTERDAY = new Date(Date.now() - 864e5).toISOString();
const LAST_WEEK = new Date(Date.now() - 7 * 864e5).toISOString();
const MODELO = "openai/gpt-4o-mini";   // o mesmo que a prompt_configs usa em producao
// v6: corte de ano vigente que o fake devolve por padrao (ver makeSb). Fixo e antigo de
// proposito: os testes das outras regras nao podem virar vermelho em 1o de janeiro.
const CORTE_PADRAO = "2000-01-01T00:00:00.000Z";

// `??` nao serve aqui: varios testes passam social_id null/"" de proposito e
// precisam que o valor CHEGUE assim na normalizacao.
const pick = (o, k, dflt) => (k in o ? o[k] : dflt);
const rawPost = (o = {}) => ({
  object: "Post", provider: "LINKEDIN",
  social_id: pick(o, "social_id", "urn:li:activity:7000000000000000001"),
  id: o.id ?? "7000000000000000001",
  share_url: o.share_url ?? "https://www.linkedin.com/posts/x-activity-7000000000000000001",
  text: pick(o, "text", "Fechamos a migracao da plataforma para Kubernetes. Ganho de 40% em deploy."),
  parsed_datetime: pick(o, "parsed_datetime", YESTERDAY),
  is_repost: o.is_repost ?? false,
  permissions: pick(o, "permissions", { can_react: true }),
  author: pick(o, "author", { id: "PROVIDER_LEAD", name: "Lead" }),
});

const baseRows = (over = {}) => ({
  ob_eng_targets: [{
    id: TARGET, routine_id: ROUTINE, lead_id: LEAD, status: "active",
    assigned_account_id: ACCOUNT, provider_id: "PROVIDER_LEAD",
    reactions_done: 0, error_reason: null,
    created_at: new Date(Date.now() - 3 * 864e5).toISOString(),
    ...(over.target ?? {}),
  }],
  ob_eng_routines: [{
    id: ROUTINE, status: "active", screen_enabled: true,
    max_per_lead: 3, backfill_recent: 1, ...(over.routine ?? {}),
  }],
  ob_eng_accounts: over.accounts ?? [{ routine_id: ROUTINE, unipile_account_id: ACCOUNT, is_active: true }],
  ob_eng_actions: over.actions ?? [],
  ob_eng_post_candidates: over.candidates ?? [],
  ob_leads: [{ id: LEAD, linkedin_url: "https://www.linkedin.com/in/lead-teste" }],
  prompts: over.prompts ?? [{ id: "eng-screen-post-v1", prompt: "PROMPT {{post_text}}", updated_at: "2026-01-01T00:00:00.000Z" }],
  prompt_configs: over.configs ?? [{ prompt_id: "eng-screen-post-v1", llm_model: MODELO, temperature: 0, active: true, updated_at: "2026-01-01T00:00:00.000Z" }],
});

const call = (body, headers = { "x-li-secret": "s3cr3t" }) =>
  edge.handler(new Request("https://x/ob-eng-scan-posts", {
    method: "POST", headers: { ...headers, "content-type": "application/json" },
    body: JSON.stringify({ routine_id: ROUTINE, target_id: TARGET, lead_id: LEAD, ...body }),
  }));

const run = async (rows, fetchCfg, body = {}, sbOpts = {}) => {
  const { sb, calls } = makeSb(rows, sbOpts);
  globalThis.__sb = sb;
  const seen = makeFetch(fetchCfg);
  const out = await (await call(body)).json();
  return { out, calls, seen };
};

console.log("\ncorrecoes do review da 4.0");

// --- C-1: locked_at ----------------------------------------------------------
const destravou = (calls) => calls.updates.some((u) => u.table === "ob_eng_targets" && u.patch.locked_at === null);

await t("C-1 rotina pausada destrava o alvo", async () => {
  const { calls } = await run(baseRows({ routine: { status: "paused" } }), { posts: [rawPost()] });
  ok(destravou(calls), "alvo ficou travado");
});

await t("C-1 erro inesperado (RPC fora do ar) destrava no catch-all", async () => {
  const { calls } = await run(baseRows(), {
    posts: [rawPost()], llm: { safe: false, screen_reason: "politica", post_summary: "x" },
  }, {}, { rpcError: "PostgREST em manutencao" });
  ok(destravou(calls), "catch-all tem de destravar, senao o lead some da rotina");
});

await t("C-1 alvo de outra rotina (409) destrava", async () => {
  const { sb, calls } = makeSb(baseRows({ target: { routine_id: "outra-rotina" } }));
  globalThis.__sb = sb; makeFetch({ posts: [] });
  const r = await call({});
  eq(r.status, 409);
  ok(destravou(calls));
});

await t("C-1 dry_run nao escreve nem para destravar", async () => {
  const { calls } = await run(baseRows({ routine: { status: "paused" } }), { posts: [] }, { dry_run: true });
  eq(calls.updates.length, 0);
});

// --- M-1: teto depois do dedup ----------------------------------------------
const cincoPosts = () => [1, 2, 3, 4, 5].map((n) => rawPost({
  social_id: `urn:li:activity:${n}`,
  parsed_datetime: new Date(Date.now() - n * 3600e3).toISOString(),
}));

await t("M-1 posts alem do teto sao avaliados quando os recentes ja foram triados", async () => {
  const jaTriados = [1, 2, 3].map((n) => ({
    target_id: TARGET, post_id: `urn:li:activity:${n}`, status: "screened_out",
  }));
  const { out, seen } = await run(baseRows({ actions: jaTriados }), {
    posts: cincoPosts(), llm: { safe: true, screen_reason: null, post_summary: "ok" },
  });
  eq(out.already_known, 3);
  eq(seen.llm, 2, "os posts 4 e 5 tinham de ser triados - antes ficavam presos para sempre");
  eq(out.candidates.length, 2);
});

await t("M-1 o teto ainda limita quantos posts NOVOS sao triados por vez", async () => {
  const { out, seen } = await run(baseRows(), {
    posts: cincoPosts(), llm: { safe: true, screen_reason: null, post_summary: "ok" },
  });
  eq(seen.llm, 3, "max_per_lead=3");
  eq(out.budget_deferred, 2);
});

// --- M-3: 401/403 grita ------------------------------------------------------
await t("M-3 401 da Unipile ao listar posts devolve 502, nao no-op verde", async () => {
  const { sb, calls } = makeSb(baseRows());
  globalThis.__sb = sb; makeFetch({ postsStatus: 401 });
  const r = await call({});
  eq(r.status, 502);
  eq((await r.json()).error, "unipile_auth");
  eq(calls.updates.find((u) => "error_reason" in u.patch), undefined,
     "chave global errada nao pode marcar sentinela lead a lead");
});

await t("M-3 mas 401 que o provedor atribui a conta continua sendo no-op por lead", async () => {
  const { sb } = makeSb(baseRows());
  globalThis.__sb = sb;
  globalThis.fetch = async (u) => /\/posts/.test(String(u))
    ? res({ type: "errors/disconnected_account" }, 401) : res({});
  const r = await call({});
  eq(r.status, 200);
  eq((await r.json()).noop, "account_unavailable");
});

// --- M-4: cache invalida -----------------------------------------------------
const cacheDeOutroAlvo = (over = {}) => [{
  target_id: "outro-target", post_id: "urn:li:activity:7000000000000000001",
  screen_safe: true, screen_reason: null, post_summary: "Resumo do cache.",
  screen_model: MODELO, screened_at: "2026-06-01T00:00:00.000Z", ...over,
}];

await t("M-4 cache de outro modelo e ignorado (a barreira mudou)", async () => {
  const { out, seen } = await run(
    baseRows({ candidates: cacheDeOutroAlvo({ screen_model: "modelo-antigo" }) }),
    { posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "novo" } });
  eq(seen.llm, 1, "modelo diferente tem de retriar");
  eq(out.cache_hits, 0);
});

await t("M-4 cache anterior a edicao do prompt e ignorado", async () => {
  const { out, seen } = await run(baseRows({
    candidates: cacheDeOutroAlvo({ screened_at: "2026-01-01T00:00:00.000Z" }),
    prompts: [{ id: "eng-screen-post-v1", prompt: "PROMPT NOVO {{post_text}}", updated_at: "2026-07-01T00:00:00.000Z" }],
  }), { posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "novo" } });
  eq(seen.llm, 1, "prompt editado invalida o veredito antigo - e o motivo de o prompt viver no banco");
  eq(out.cache_hits, 0);
});

await t("M-4 cache do mesmo modelo e posterior ao prompt continua valendo", async () => {
  const { out, seen } = await run(baseRows({ candidates: cacheDeOutroAlvo() }),
    { posts: [rawPost()], llm: { safe: true } });
  eq(seen.llm, 0);
  eq(out.cache_hits, 1);
});

// --- M-5 / RF-12: reagendamento ---------------------------------------------
const proximaVarredura = (calls) => calls.updates.find((u) => "next_poll_at" in u.patch)?.patch?.next_poll_at;

await t("M-5 lead sem conta fixa reagenda (nao vira loop a cada tick)", async () => {
  const { out, calls } = await run(baseRows({ target: { assigned_account_id: null } }), { posts: [] });
  eq(out.noop, "no_assigned_account");
  ok(proximaVarredura(calls), "sem next_poll_at o tick rechama este lead para sempre");
});

await t("RF-12 conta removida da rotina e no-op e nao gasta leitura", async () => {
  const { out, seen, calls } = await run(baseRows({ accounts: [] }), { posts: [rawPost()] });
  eq(out.noop, "account_not_in_routine");
  eq(seen.posts + seen.lookup, 0);
  ok(proximaVarredura(calls));
});

await t("RF-12 conta desativada na rotina tambem e no-op", async () => {
  const { out } = await run(
    baseRows({ accounts: [{ routine_id: ROUTINE, unipile_account_id: ACCOUNT, is_active: false }] }),
    { posts: [rawPost()] });
  eq(out.noop, "account_not_in_routine");
});

// --- m-3 / m-4 / m-5: visibilidade e auditoria -------------------------------
await t("m-3 lead que so tem repost ganha sentinela propria", async () => {
  const { out, calls } = await run(baseRows(), {
    posts: [rawPost({ is_repost: true }), rawPost({ social_id: "urn:li:activity:9", is_repost: true })] });
  eq(out.noop, "no_eligible_posts");
  eq(calls.updates.find((u) => "error_reason" in u.patch).patch.error_reason, "err:sem post elegivel");
});

await t("m-4 sentinela err: antiga e limpa depois de uma varredura boa", async () => {
  const { calls } = await run(baseRows({ target: { error_reason: "err:posts 500" } }), {
    posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "ok" } });
  eq(calls.updates.filter((u) => u.table === "ob_eng_targets").pop().patch.error_reason, null);
});

await t("m-5 o proprio veredito nao e reescrito como se fosse cache", async () => {
  const meu = [{
    target_id: TARGET, post_id: "urn:li:activity:7000000000000000001",
    screen_safe: true, screen_reason: null, post_summary: "Resumo original.",
    screen_model: MODELO, screened_at: "2026-06-01T00:00:00.000Z",
  }];
  const { out, calls, seen } = await run(baseRows({ candidates: meu }), { posts: [rawPost()], llm: { safe: true } });
  eq(seen.llm, 0);
  eq(out.cache_hits, 0, "veredito proprio nao e cache");
  eq(out.candidates[0].source, "stored");
  eq(calls.upserts.length, 0, "nao pode reescrever screen_source/screened_at do registro original");
});

// --- m-6 / m-1 ---------------------------------------------------------------
await t("m-6 linkedin_url do corpo e ignorado (a fonte e ob_leads)", async () => {
  const { sb } = makeSb(baseRows({ target: { provider_id: null } }));
  globalThis.__sb = sb;
  let urlUsada = null;
  globalThis.fetch = async (u) => {
    const str = String(u);
    if (/\/users\/[^/?]+\/posts/.test(str)) return res({ items: [] });
    urlUsada = str;
    return res({ provider_id: "PROVIDER_LEAD" });
  };
  await call({ linkedin_url: "https://www.linkedin.com/in/perfil-do-atacante" });
  ok(urlUsada.includes("lead-teste"), "usou o url do corpo: " + urlUsada);
  ok(!urlUsada.includes("atacante"));
});

await t("m-1 LGPD: a chamada ao LLM pede data_collection deny", async () => {
  const { sb } = makeSb(baseRows()); globalThis.__sb = sb;
  const seen = makeFetch({ posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "ok" } });
  await call({});
  eq(seen.llmBodies[0].provider, { data_collection: "deny" });
  eq(seen.llmBodies[0].model, MODELO);
});

console.log("\nsegunda rodada do review (N-2, N-4)");

await t("N-2 candidatos ja na fila consomem o teto do lead", async () => {
  // 5 posts novos; 3 deles ja tem candidato liberado gravado por ESTE alvo.
  // Teto 3 => os 3 stored ocupam a fila inteira e nada mais pode ser triado.
  const cinco = [1, 2, 3, 4, 5].map((n) => rawPost({
    social_id: `urn:li:activity:${n}`,
    parsed_datetime: new Date(Date.now() - n * 3600e3).toISOString(),
  }));
  const jaNaFila = [1, 2, 3].map((n) => ({
    target_id: TARGET, post_id: `urn:li:activity:${n}`, screen_safe: true,
    screen_reason: null, post_summary: "ok", screen_model: MODELO,
    screened_at: "2026-06-01T00:00:00.000Z",
  }));
  const { out, seen } = await run(baseRows({ candidates: jaNaFila }), {
    posts: cinco, llm: { safe: true, screen_reason: null, post_summary: "ok" },
  });
  eq(out.candidates.length, 3, "nunca mais candidatos do que o teto do lead");
  eq(seen.llm, 0, "triagem paga que nunca seria usada");
  eq(out.budget_deferred, 2);
});

await t("N-2 com a fila pela metade, o teto restante ainda e usado", async () => {
  const tres = [1, 2, 3].map((n) => rawPost({
    social_id: `urn:li:activity:${n}`,
    parsed_datetime: new Date(Date.now() - n * 3600e3).toISOString(),
  }));
  const umNaFila = [{
    target_id: TARGET, post_id: "urn:li:activity:1", screen_safe: true,
    screen_reason: null, post_summary: "ok", screen_model: MODELO,
    screened_at: "2026-06-01T00:00:00.000Z",
  }];
  const { out, seen } = await run(baseRows({ candidates: umNaFila }), {
    posts: tres, llm: { safe: true, screen_reason: null, post_summary: "ok" },
  });
  eq(seen.llm, 2, "sobravam 2 vagas de 3");
  eq(out.candidates.length, 3);
  eq(out.budget_deferred, 0);
});

// --- N-4: cache falha fechada ------------------------------------------------
await t("N-4 veredito sem modelo nao e aceito como cache", async () => {
  const orfao = [{
    target_id: "outro-target", post_id: "urn:li:activity:7000000000000000001",
    screen_safe: true, screen_reason: null, post_summary: "x",
    screen_model: null, screened_at: "2026-06-01T00:00:00.000Z",
  }];
  const { out, seen } = await run(baseRows({ candidates: orfao }),
    { posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "novo" } });
  eq(seen.llm, 1, "sem saber qual modelo julgou, tem de retriar");
  eq(out.cache_hits, 0);
});

await t("N-4 veredito sem data nao e aceito como cache", async () => {
  const orfao = [{
    target_id: "outro-target", post_id: "urn:li:activity:7000000000000000001",
    screen_safe: true, screen_reason: null, post_summary: "x",
    screen_model: MODELO, screened_at: null,
  }];
  const { out, seen } = await run(baseRows({ candidates: orfao }),
    { posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "novo" } });
  eq(seen.llm, 1, "sem data nao da para comparar com a edicao do prompt");
  eq(out.cache_hits, 0);
});

await t("N-4 a funcao pura falha fechada nos dois campos", () => {
  const bom = { screen_model: MODELO, screened_at: "2026-06-01T00:00:00.000Z", screen_safe: true };
  eq(edge.cacheStillValid(bom, MODELO, "2026-01-01T00:00:00.000Z"), true);
  eq(edge.cacheStillValid({ ...bom, screen_model: null }, MODELO, null), false);
  eq(edge.cacheStillValid({ ...bom, screened_at: null }, MODELO, null), false);
  eq(edge.cacheStillValid(null, MODELO, null), false);
});

// =============================================================================
console.log("\nob-eng-scan-posts — testes unitarios\n");

console.log("normalizePost / pickPosts / parseScreening (puros)");

await t("normalizePost usa o social_id e nunca o id curto (contrato #13)", () => {
  const p = edge.normalizePost(rawPost());
  eq(p.post_id, "urn:li:activity:7000000000000000001");
  eq(p.short_id, "7000000000000000001");
  ok(p.post_id.startsWith("urn:li:"), "post_id tem de ser urn");
});

await t("normalizePost recusa social_id ausente ou fora do formato urn", () => {
  eq(edge.normalizePost(rawPost({ social_id: null })).post_id, null);
  eq(edge.normalizePost(rawPost({ social_id: "7000000000000000001" })).post_id, null);
});

await t("normalizePost so bloqueia can_react quando o provedor diz false", () => {
  eq(edge.normalizePost(rawPost({ permissions: undefined })).can_react, true);
  eq(edge.normalizePost(rawPost({ permissions: { can_react: false } })).can_react, false);
});

await t("pickPosts descarta repost, sem-urn, can_react=false e outro autor", () => {
  const posts = [
    rawPost({ social_id: "urn:li:activity:1" }),
    rawPost({ social_id: "urn:li:activity:2", is_repost: true }),
    rawPost({ social_id: null }),
    rawPost({ social_id: "urn:li:activity:4", permissions: { can_react: false } }),
    rawPost({ social_id: "urn:li:activity:5", author: { id: "OUTRO" } }),
  ].map(edge.normalizePost);
  const r = edge.pickPosts(posts, { since: LAST_WEEK, backfillRecent: 1, providerId: "PROVIDER_LEAD" });
  eq(r.chosen.map((p) => p.post_id), ["urn:li:activity:1"]);
  eq(r.skipped, { no_social_id: 1, repost: 1, cannot_react: 1, other_author: 1, before_year: 0 });
});

console.log("\ntrava de ano vigente (v6)");

// A piloto de 2026-09-11 curtiu posts de marco e junho e tinha um candidato de 2024.
// O corte abaixo e 1o de janeiro no fuso de NY (05:00 UTC): um post das 23h UTC de 31/12
// ainda e do ano anterior em NY, e e ele que prova a fronteira.
const CORTE_2026_NY = "2026-01-01T05:00:00.000Z";

await t("v6 pickPosts: post de ano anterior e post sem data nao sao elegiveis", () => {
  const posts = [
    rawPost({ social_id: "urn:li:activity:a2026", parsed_datetime: "2026-03-24T23:46:17.000Z" }),
    rawPost({ social_id: "urn:li:activity:a2025", parsed_datetime: "2025-12-31T23:00:00.000Z" }),
    rawPost({ social_id: "urn:li:activity:a2024", parsed_datetime: "2024-05-29T01:41:15.000Z" }),
    rawPost({ social_id: "urn:li:activity:asemdata", parsed_datetime: null }),
  ].map(edge.normalizePost);
  const r = edge.pickPosts(posts, { since: "2026-09-11T03:49:04.000Z", backfillRecent: 3, providerId: null, minPostedAt: CORTE_2026_NY });
  eq(r.chosen.map((p) => p.post_id), ["urn:li:activity:a2026"]);
  eq(r.skipped.before_year, 3);
  eq(r.usable, 1);
});

await t("v6 pickPosts: o backfill nao cava ano anterior (so post de 2024 => nada)", () => {
  const posts = [rawPost({ social_id: "urn:li:activity:e2024", parsed_datetime: "2024-05-29T01:41:15.000Z" })].map(edge.normalizePost);
  const r = edge.pickPosts(posts, { since: "2026-09-11T03:49:04.000Z", backfillRecent: 1, providerId: null, minPostedAt: CORTE_2026_NY });
  eq(r.chosen.length, 0);
  eq(r.usable, 0, "sem usable a edge grava a sentinela err:sem post elegivel");
});

await t("v6 pickPosts: corte ilegivel estoura em vez de virar sem trava", () => {
  let threw = false;
  try { edge.pickPosts([], { since: null, backfillRecent: 1, providerId: null, minPostedAt: "ontem" }); } catch { threw = true; }
  ok(threw, "corte ilegivel nao pode desligar a trava");
});

await t("v6 lead que so tem post de ano anterior: sentinela, sem triagem e sem candidato", async () => {
  const { out, calls, seen } = await run(baseRows(), {
    posts: [rawPost({ parsed_datetime: "2024-05-29T01:41:15.000Z" })],
    llm: { safe: true, screen_reason: null, post_summary: "ok" },
  }, {}, { minPostedAt: CORTE_2026_NY });
  eq(out.noop, "no_eligible_posts");
  eq(out.skipped.before_year, 1);
  eq(out.min_posted_at, CORTE_2026_NY);
  eq(seen.llm, 0, "post de ano anterior nao pode gastar triagem");
  eq(calls.upserts.length, 0);
  eq(calls.updates.find((u) => "error_reason" in u.patch).patch.error_reason, "err:sem post elegivel");
});

await t("v6 o corte e pedido ao banco pela conta do lead, e post do ano segue virando candidato", async () => {
  const { out, calls } = await run(baseRows(), {
    posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "ok" },
  }, {}, { minPostedAt: new Date(Date.now() - 30 * 864e5).toISOString() });
  const pedido = calls.rpcs.filter((r) => r.name === "ob_eng_post_min_posted_at");
  eq(pedido.length, 1);
  eq(pedido[0].args, { p_account_id: ACCOUNT });
  eq(out.candidates.length, 1);
  eq(out.skipped.before_year, 0);
});

await t("v6 banco sem resposta para o corte: 500, destrava e nao toca na Unipile (falha fechada)", async () => {
  const { sb, calls } = makeSb(baseRows(), { cutoffError: "PostgREST em manutencao" });
  globalThis.__sb = sb;
  const seen = makeFetch({ posts: [rawPost()], llm: { safe: true } });
  const r = await call({});
  eq(r.status, 500);
  ok(destravou(calls), "sem destravar, o lead some da rotina");
  eq(seen.posts + seen.lookup + seen.llm, 0, "nenhuma chamada externa sem o corte");
});

await t("v6 corte nulo tambem falha fechado (nunca vira sem trava)", async () => {
  const { sb } = makeSb(baseRows(), { minPostedAt: null });
  globalThis.__sb = sb;
  const seen = makeFetch({ posts: [rawPost()], llm: { safe: true } });
  const r = await call({});
  eq(r.status, 500);
  eq(seen.posts + seen.llm, 0);
});

await t("pickPosts pega todos os novos + apenas backfill_recent antigos (Q3)", () => {
  const old = (n, d) => rawPost({ social_id: `urn:li:activity:o${n}`, parsed_datetime: new Date(Date.now() - d * 864e5).toISOString() });
  const posts = [
    rawPost({ social_id: "urn:li:activity:n1", parsed_datetime: YESTERDAY }),
    rawPost({ social_id: "urn:li:activity:n2", parsed_datetime: new Date(Date.now() - 2 * 864e5).toISOString() }),
    old(1, 10), old(2, 20), old(3, 30),
  ].map(edge.normalizePost);
  const since = new Date(Date.now() - 5 * 864e5).toISOString();
  const r = edge.pickPosts(posts, { since, backfillRecent: 1, providerId: null });
  eq(r.chosen.map((p) => p.post_id), ["urn:li:activity:n1", "urn:li:activity:n2", "urn:li:activity:o1"]);
  eq(edge.pickPosts(posts, { since, backfillRecent: 0, providerId: null }).chosen.length, 2);
});

await t("pickPosts: publicacoes ANTERIORES a entrada so passam pelo backfill (fixture da suite 014)", () => {
  // Espelha o cenario do E2E da 10.0: o lead entra agora e as duas publicacoes da Ana sao de
  // 3h e 26h atras. Com backfill 1 a edge real guardaria so a mais recente; a 014 grava as
  // duas, entao a rotina dela TEM de nascer com backfill >= 2 (review da 10.0, M1; #77).
  const ago = (h) => new Date(Date.now() - h * 36e5).toISOString();
  const posts = [
    rawPost({ social_id: "urn:li:activity:e2eana1", parsed_datetime: ago(3) }),
    rawPost({ social_id: "urn:li:activity:e2eana2", parsed_datetime: ago(26) }),
  ].map(edge.normalizePost);
  const since = new Date().toISOString();
  eq(edge.pickPosts(posts, { since, backfillRecent: 1, providerId: null }).chosen.map((p) => p.post_id),
     ["urn:li:activity:e2eana1"]);
  eq(edge.pickPosts(posts, { since, backfillRecent: 3, providerId: null }).chosen.map((p) => p.post_id),
     ["urn:li:activity:e2eana1", "urn:li:activity:e2eana2"]);
});

await t("pickPosts NAO corta pelo teto — o corte e depois do dedup (v3)", () => {
  const posts = [1, 2, 3, 4].map((n) => edge.normalizePost(rawPost({ social_id: `urn:li:activity:${n}` })));
  eq(edge.pickPosts(posts, { since: LAST_WEEK, backfillRecent: 1, providerId: null }).chosen.length, 4);
});

await t("parseScreening aceita JSON cercado e corta o resumo em 280 (LGPD)", () => {
  const v = edge.parseScreening('```json\n{"safe":true,"screen_reason":null,"post_summary":"' + "x".repeat(400) + '"}\n```');
  eq(v.safe, true);
  eq(v.post_summary.length, 280);
});

await t("parseScreening estoura quando nao ha veredito booleano", () => {
  let threw = 0;
  for (const s of ["", "sem json", '{"screen_reason":"x"}', '{"safe":"sim"}']) {
    try { edge.parseScreening(s); } catch { threw++; }
  }
  eq(threw, 4, "todas as respostas invalidas deviam estourar");
});

await t("scanSentinel nao trata 401/403 cru como conta indisponivel", () => {
  eq(edge.scanSentinel(401, {}), null);
  eq(edge.scanSentinel(403, {}), null);
  eq(edge.scanSentinel(200, { type: "errors/disconnected_account" }), "account_unavailable");
  eq(edge.scanSentinel(404, {}), "profile_not_found");
});

console.log("\ngate e paradas");

await t("sem x-li-secret correto responde 401 e nao toca no provedor", async () => {
  const { sb } = makeSb(baseRows());
  globalThis.__sb = sb;
  const seen = makeFetch({ posts: [rawPost()] });
  const r = await call({}, { "x-li-secret": "errado" });
  eq(r.status, 401);
  eq(seen.posts + seen.lookup + seen.llm, 0, "nenhuma chamada externa");
});

await t("rotina pausada e no-op (RF-10: pg_net drena depois do cron)", async () => {
  const { out, seen, calls } = await run(baseRows({ routine: { status: "paused" } }), { posts: [rawPost()] });
  eq(out.noop, "routine_paused");
  eq(seen.posts, 0);
  eq(calls.upserts.length, 0, "rotina pausada nao gera candidato");
});

await t("alvo nao-ativo e no-op", async () => {
  eq((await run(baseRows({ target: { status: "stopped" } }), { posts: [rawPost()] })).out.noop, "target_stopped");
});

await t("lead sem conta fixa e no-op (RF-06, janela do RF-12)", async () => {
  eq((await run(baseRows({ target: { assigned_account_id: null } }), { posts: [] })).out.noop, "no_assigned_account");
});

await t("lead com teto esgotado nao gasta leitura nem LLM", async () => {
  const { out, seen } = await run(baseRows({ target: { reactions_done: 3 } }), { posts: [rawPost()] });
  eq(out.noop, "lead_budget_exhausted");
  eq(seen.posts + seen.llm, 0);
});

console.log("\ntriagem");

await t("post seguro vira candidato e NAO entra no ledger", async () => {
  const { out, calls, seen } = await run(baseRows(), {
    posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "Migracao para Kubernetes." },
  });
  eq(out.candidates.length, 1);
  eq(out.screened_out, 0);
  eq(seen.llm, 1);
  eq(ledger(calls).length, 0, "candidato liberado nao escreve no ledger");
  const cand = calls.upserts.find((u) => u.table === "ob_eng_post_candidates");
  eq(cand.row.screen_safe, true);
  eq(cand.row.post_id, "urn:li:activity:7000000000000000001");
  eq(cand.opts.onConflict, "target_id,post_id");
});

await t("post reprovado vira screened_out no ledger pela RPC (contrato #16)", async () => {
  const { out, calls } = await run(baseRows(), {
    posts: [rawPost({ text: "Minha opiniao sobre a eleicao e o partido X." })],
    llm: { safe: false, screen_reason: "politica partidaria", post_summary: "Post politico." },
  });
  eq(out.screened_out, 1);
  eq(out.candidates.length, 0);
  eq(ledger(calls).length, 1);
  const rpc = ledger(calls)[0];
  eq(rpc.name, "ob_eng_record_action");
  eq(rpc.args.p_outcome, "screened_out");
  eq(rpc.args.p_screen_safe, false);
  eq(rpc.args.p_reaction_type, null, "nada foi reagido");
  eq(rpc.args.p_post_id, "urn:li:activity:7000000000000000001");
});

await t("nenhuma escrita direta em ob_eng_actions nem em ob_activities", async () => {
  const { calls } = await run(baseRows(), {
    posts: [rawPost()], llm: { safe: false, screen_reason: "x", post_summary: "y" },
  });
  const touched = [...calls.upserts, ...calls.updates].map((c) => c.table);
  ok(!touched.includes("ob_eng_actions"), "ledger so pela RPC (contrato #16)");
  ok(!touched.includes("ob_activities"), "ob_activities nao aceita engajamento (contrato #20)");
});

await t("LGPD: o texto integral do post nunca e persistido", async () => {
  const texto = "Texto secreto e longo do post que nao pode ir para o banco. ".repeat(6);
  const { calls } = await run(baseRows(), {
    posts: [rawPost({ text: texto })], llm: { safe: true, screen_reason: null, post_summary: "Resumo curto." },
  });
  const gravado = JSON.stringify([calls.upserts, calls.rpcs]);
  ok(!gravado.includes("Texto secreto"), "o texto do post vazou para uma escrita");
  const cand = calls.upserts.find((u) => u.table === "ob_eng_post_candidates");
  eq(cand.row.post_summary, "Resumo curto.");
});

await t("resumo acima de 280 e cortado antes do CHECK do banco", async () => {
  const { calls } = await run(baseRows(), {
    posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "z".repeat(500) },
  });
  eq(calls.upserts.find((u) => u.table === "ob_eng_post_candidates").row.post_summary.length, 280);
});

await t("triagem desligada libera sem chamar o LLM", async () => {
  const { out, seen, calls } = await run(baseRows({ routine: { screen_enabled: false } }), { posts: [rawPost()] });
  eq(seen.llm, 0);
  eq(out.candidates.length, 1);
  const cand = calls.upserts.find((u) => u.table === "ob_eng_post_candidates");
  eq(cand.row.screen_safe, null);
  eq(cand.row.screen_source, "disabled");
});

console.log("\ndedup e cache");

await t("post ja reagido nao volta para a triagem (filtro pelo ledger)", async () => {
  const { out, seen, calls } = await run(
    baseRows({ actions: [{ target_id: TARGET, post_id: "urn:li:activity:7000000000000000001", status: "reacted" }] }),
    { posts: [rawPost()], llm: { safe: true } });
  eq(out.already_known, 1);
  eq(out.candidates.length, 0);
  eq(seen.llm, 0, "nao pode chamar o LLM de novo");
  eq(ledger(calls).length, 0);
});

await t("post ja reprovado (screened_out) tambem nao volta", async () => {
  const { out, seen } = await run(
    baseRows({ actions: [{ target_id: TARGET, post_id: "urn:li:activity:7000000000000000001", status: "screened_out" }] }),
    { posts: [rawPost()], llm: { safe: true } });
  eq(out.already_known, 1);
  eq(seen.llm, 0);
});

await t("reacao que falhou continua candidata (retry do tick)", async () => {
  const { out, seen } = await run(
    baseRows({ actions: [{ target_id: TARGET, post_id: "urn:li:activity:7000000000000000001", status: "failed" }] }),
    { posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "ok" } });
  eq(out.already_known, 0);
  eq(out.candidates.length, 1);
  eq(seen.llm, 1);
});

await t("cache por post_id reusa o veredito de outro target sem chamar o LLM", async () => {
  const { out, seen, calls } = await run(baseRows({
    candidates: [{
      target_id: "outro-target", post_id: "urn:li:activity:7000000000000000001",
      screen_safe: true, screen_reason: null, post_summary: "Resumo do cache.",
      screen_model: MODELO, screened_at: "2026-06-01T00:00:00.000Z",
    }],
  }), { posts: [rawPost()], llm: { safe: true } });
  eq(seen.llm, 0, "cache tem de evitar a chamada");
  eq(out.cache_hits, 1);
  eq(out.candidates[0].source, "cache");
  eq(calls.upserts.find((u) => u.table === "ob_eng_post_candidates").row.screen_source, "cache");
});

await t("cache de veredito NEGATIVO tambem grava screened_out para este lead", async () => {
  const { out, calls, seen } = await run(baseRows({
    candidates: [{
      target_id: "outro-target", post_id: "urn:li:activity:7000000000000000001",
      screen_safe: false, screen_reason: "politica", post_summary: "Post politico.",
      screen_model: MODELO, screened_at: "2026-06-01T00:00:00.000Z",
    }],
  }), { posts: [rawPost()], llm: { safe: true } });
  eq(seen.llm, 0);
  eq(out.screened_out, 1);
  eq(ledger(calls)[0].args.p_outcome, "screened_out");
});

console.log("\nRF-15: sem acao nao e erro");

await t("perfil sem posts: no-op, sentinela no_posts, alvo segue ativo", async () => {
  const { out, calls } = await run(baseRows(), { posts: [] });
  eq(out.noop, "no_posts");
  const upd = calls.updates.find((u) => u.table === "ob_eng_targets");
  eq(upd.patch.error_reason, "no_posts");
  ok(!("status" in upd.patch), "no_posts nao muda o status do alvo");
});

await t("sentinela antiga e limpa quando o lead volta a ter post (contrato #4)", async () => {
  const { calls } = await run(baseRows({ target: { error_reason: "no_posts" } }), {
    posts: [rawPost()], llm: { safe: true, screen_reason: null, post_summary: "ok" },
  });
  const upd = calls.updates.filter((u) => u.table === "ob_eng_targets").pop();
  eq(upd.patch.error_reason, null);
  eq(upd.patch.locked_at, null);
});

await t("post sem texto nao vira candidato NEM veredito permanente (v3)", async () => {
  const { out, calls, seen } = await run(baseRows(), { posts: [rawPost({ text: "" })] });
  eq(seen.llm, 0);
  eq(out.no_text, 1);
  eq(out.candidates.length, 0, "sem texto nao pode virar candidato");
  eq(out.screened_out, 0, "e nao pode virar screened_out: a barreira nem julgou");
  eq(ledger(calls).length, 0);
  eq(calls.upserts.length, 0, "texto ausente pode ser soluco do provedor - a proxima varredura reavalia");
});

await t("perfil nao resolvido marca no_profile sem derrubar a rotina", async () => {
  const { out, calls } = await run(baseRows({ target: { provider_id: null } }), { lookupStatus: 404 });
  eq(out.noop, "profile_not_found");
  const upd = calls.updates.find((u) => u.table === "ob_eng_targets");
  eq(upd.patch.status, "no_profile");
  eq(upd.patch.error_reason, "profile_not_found");
});

await t("conta caida no lookup nao vira no_profile (preserva o alvo)", async () => {
  const { sb, calls } = makeSb(baseRows({ target: { provider_id: null } }));
  globalThis.__sb = sb;
  globalThis.fetch = async (u) => String(u).includes("/posts")
    ? res({ items: [] })
    : res({ type: "errors/disconnected_account" }, 503);
  const out = await (await call({})).json();
  eq(out.noop, "account_unavailable");
  const upd = calls.updates.find((u) => u.table === "ob_eng_targets");
  eq(upd.patch.error_reason, "account_unavailable");
  ok(!("status" in upd.patch), "conta caida nao pode marcar o lead como sem perfil");
});

await t("falha ao listar posts devolve 200 (a rotina segue)", async () => {
  const { sb } = makeSb(baseRows());
  globalThis.__sb = sb;
  makeFetch({ postsStatus: 500 });
  const r = await call({});
  eq(r.status, 200);
  eq((await r.json()).noop, "posts_fetch_failed");
});

console.log("\nfalha de LLM e transitoria, nunca veredito");

await t("erro do LLM nao grava nada e deixa o post para a proxima varredura", async () => {
  const { out, calls } = await run(baseRows(), { posts: [rawPost()], llm: new Error("timeout") });
  eq(out.llm_errors, 1);
  eq(out.candidates.length, 0, "falhar fechado: nao vira candidato");
  eq(out.screened_out, 0, "e nao vira veredito permanente");
  eq(ledger(calls).length, 0);
  eq(calls.upserts.filter((u) => u.table === "ob_eng_post_candidates").length, 0);
});

await t("HTTP != 2xx do OpenRouter tem o mesmo tratamento", async () => {
  const { out } = await run(baseRows(), { posts: [rawPost()], llm: { __status: 429 } });
  eq(out.llm_errors, 1);
  eq(out.screened_out, 0);
});

await t("JSON invalido do LLM tambem nao vira veredito", async () => {
  const { sb, calls } = makeSb(baseRows());
  globalThis.__sb = sb;
  globalThis.fetch = async (u) => {
    if (String(u).includes("openrouter")) return res({ choices: [{ message: { content: "desculpe, nao posso" } }] });
    if (/\/posts/.test(String(u))) return res({ items: [rawPost()] });
    return res({});
  };
  const out = await (await call({})).json();
  eq(out.llm_errors, 1);
  eq(ledger(calls).length, 0);
});

console.log("\ndry-run");

await t("dry_run nao chama LLM nem escreve nada", async () => {
  const { out, calls, seen } = await run(baseRows(), { posts: [rawPost()] }, { dry_run: true });
  eq(out.dry_run, true);
  eq(seen.llm, 0);
  eq(ledger(calls).length, 0);
  eq(calls.upserts.length, 0);
  eq(calls.updates.length, 0);
  eq(out.candidates.length, 1, "mas mostra o que seria triado");
});

// =============================================================================
console.log(`\n${pass} passaram, ${fails.length} falharam`);
if (fails.length) { console.log("falhas: " + fails.join(", ")); process.exit(1); }
