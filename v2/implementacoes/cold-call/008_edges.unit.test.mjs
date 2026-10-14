// =============================================================================
// Testes unitarios das edges da tarefa 4.0 do /cold-call
//   ob-cold-call-phone-webhook  e  ob-cold-call-enrich
//
// COMO RODA SEM DENO: as duas edges exportam buildHandler(deps) e so sobem servidor
// quando sao o entrypoint (import.meta.main). O Node 24 importa o PROPRIO index.ts de
// producao (type-stripping nativo); nenhuma copia, nenhum import remoto no topo.
// Banco (rpc), Apollo (fetch), relogio e log sao injetados.
//
// Rodar:  node 008_edges.unit.test.mjs
// =============================================================================
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const W = await import(pathToFileURL(join(HERE, "edge-functions", "ob-cold-call-phone-webhook", "index.ts")).href);
const E = await import(pathToFileURL(join(HERE, "edge-functions", "ob-cold-call-enrich", "index.ts")).href);
if (typeof W.buildHandler !== "function" || typeof E.buildHandler !== "function") {
  throw new Error("harness: buildHandler nao exportado");
}

let ok = 0, falhas = 0;
async function t(nome, fn) {
  try { await fn(); ok++; console.log(`ok   ${nome}`); }
  catch (e) { falhas++; console.log(`FAIL ${nome}\n     ${e?.stack ?? e}`); }
}
function eq(a, b, msg) {
  const A = JSON.stringify(a), B = JSON.stringify(b);
  if (A !== B) throw new Error(`${msg ?? "diferente"}: obtido ${A}, esperado ${B}`);
}
function assert(c, msg) { if (!c) throw new Error(msg ?? "falso"); }

function capLog() {
  const linhas = [];
  const f = (level) => (msg, extra) => linhas.push({ level, msg, extra });
  return { log: { info: f("info"), warn: f("warn"), error: f("error") }, linhas, texto: () => JSON.stringify(linhas) };
}

const TOKEN = "a".repeat(64);
const TEL = "+15551234567";
const EMAIL = "pessoa@empresa-ficticia.test";

// ─────────────────────────────── webhook ───────────────────────────────────
function webhook({ token = TOKEN, tokenErr = null, applyResp = null, applyErr = null } = {}) {
  const L = capLog();
  const calls = [];
  const h = W.buildHandler({
    getToken: async () => ({ token, error: tokenErr }),
    apply: async (rows) => { calls.push(rows); return { data: applyResp ?? { gravados_people: rows.length, erros: [] }, error: applyErr }; },
    log: L.log,
  });
  return { h, calls, L };
}
const URL_OK = `https://x.supabase.co/functions/v1/ob-cold-call-phone-webhook/${TOKEN}`;
const req = (url, body, method = "POST", headers = {}) =>
  new Request(url, { method, headers: { "Content-Type": "application/json", ...headers },
                     body: method === "GET" ? undefined : (typeof body === "string" ? body : JSON.stringify(body)) });
const PAYLOAD = {
  status: "success", credits_consumed: 8,
  people: [{
    id: "apollo-1", status: "success",
    phone_numbers: [{ _id: "x", raw_number: "(555) 123-4567", sanitized_number: TEL, type_cd: "mobile",
                      status_cd: "valid_number", confidence_cd: "high", position: 0,
                      dnc_status_cd: "not_dnc", dnc_other_info: { country: "US" } }],
  }],
};

await t("webhook: GET -> 405", async () => {
  const { h } = webhook();
  eq((await h(req(URL_OK, null, "GET"))).status, 405);
});
await t("webhook: sem token no caminho -> 401", async () => {
  const { h, calls } = webhook();
  eq((await h(req("https://x.supabase.co/functions/v1/ob-cold-call-phone-webhook", PAYLOAD))).status, 401);
  eq(calls.length, 0);
});
await t("webhook: token errado -> 401 e nada aplicado", async () => {
  const { h, calls } = webhook();
  eq((await h(req(URL_OK.replace(/a{64}$/, "b".repeat(64)), PAYLOAD))).status, 401);
  eq((await h(req(URL_OK + "a", PAYLOAD))).status, 401, "prefixo do token nao basta");
  eq(calls.length, 0);
});
await t("webhook: token nao configurado -> 401 (falha fechada) e log de erro de configuracao", async () => {
  const { h, calls, L } = webhook({ token: null });
  eq((await h(req(URL_OK, PAYLOAD))).status, 401);
  eq(calls.length, 0);
  assert(L.linhas.some((l) => l.level === "error" && l.msg === "token_ausente"));
});
await t("webhook: falha ao ler o token -> 503 (transitorio), log warn, nao confunde com ausente", async () => {
  const { h, calls, L } = webhook({ tokenErr: new Error("conexao recusada") });
  eq((await h(req(URL_OK, PAYLOAD))).status, 503);
  eq(calls.length, 0);
  assert(L.linhas.some((l) => l.level === "warn" && l.msg === "token_lookup_failed"));
  assert(!L.linhas.some((l) => l.msg === "token_ausente"));
});
await t("webhook: JSON invalido -> 400", async () => {
  const { h } = webhook();
  eq((await h(req(URL_OK, "{nao json"))).status, 400);
});
await t("webhook: payload sem people / array / null -> 400", async () => {
  const { h, calls } = webhook();
  eq((await h(req(URL_OK, { status: "success" }))).status, 400);
  eq((await h(req(URL_OK, [1, 2]))).status, 400);
  eq((await h(req(URL_OK, "null"))).status, 400);
  eq(calls.length, 0);
});
await t("webhook: payload valido -> 202 e a RPC recebe so os campos do numero", async () => {
  const { h, calls } = webhook();
  const r = await h(req(URL_OK, PAYLOAD));
  eq(r.status, 202);
  eq(calls.length, 1);
  eq(calls[0], [{ evento: "webhook", apollo_person_id: "apollo-1", status: "success",
                  phone_numbers: [{ sanitized_number: TEL, raw_number: "(555) 123-4567", type_cd: "mobile",
                                    status_cd: "valid_number", confidence_cd: "high", dnc_status_cd: "not_dnc", position: 0 }] }]);
});
await t("webhook: pessoa sem id e' descartada; lista vazia -> 202 sem chamar a RPC", async () => {
  const { h, calls } = webhook();
  const r = await h(req(URL_OK, { people: [{ status: "success" }, null, "x"] }));
  eq(r.status, 202);
  eq((await r.json()).descartadas, 3);
  eq(calls.length, 0);
});
await t("webhook: reentrega -> 202 com ja_resolvidos (idempotencia e' da RPC)", async () => {
  const { h } = webhook({ applyResp: { ja_resolvidos: 1, erros: [] } });
  const r = await h(req(URL_OK, PAYLOAD));
  eq(r.status, 202);
  eq((await r.json()).ja_resolvidos, 1);
});
await t("webhook: pessoa desconhecida -> 202 (o Apollo nao insiste)", async () => {
  const { h } = webhook({ applyResp: { desconhecidos: 1, erros: [] } });
  const r = await h(req(URL_OK, PAYLOAD));
  eq(r.status, 202);
  eq((await r.json()).desconhecidos, 1);
});
await t("webhook: falha na gravacao -> 500 (o Apollo repete) e log de erro", async () => {
  const { h, L } = webhook({ applyErr: { message: "deadlock" } });
  eq((await h(req(URL_OK, PAYLOAD))).status, 500);
  assert(L.linhas.some((l) => l.level === "error" && l.msg === "apply_falhou"));
});
await t("webhook: erros por linha viram warn com o motivo", async () => {
  const { h, L } = webhook({ applyResp: { erros: [{ indice: 0, erro: "sem_apollo_person_id" }] } });
  eq((await h(req(URL_OK, PAYLOAD))).status, 202);
  assert(L.linhas.some((l) => l.level === "warn" && l.msg === "webhook_com_erros"));
});
await t("webhook: logs e resposta nunca levam telefone nem token", async () => {
  const { h, L } = webhook();
  const r = await h(req(URL_OK, PAYLOAD));
  const corpo = await r.text();
  assert(!L.texto().includes("555") && !corpo.includes("555"), "telefone vazou");
  assert(!L.texto().includes(TOKEN) && !corpo.includes(TOKEN), "token vazou");
});
await t("webhook: tokenFromPath e safeEqual", async () => {
  eq(W.tokenFromPath("https://h/functions/v1/ob-cold-call-phone-webhook/abc"), "abc");
  eq(W.tokenFromPath("https://h/ob-cold-call-phone-webhook/abc?x=1"), "abc");
  eq(W.tokenFromPath("https://h/functions/v1/ob-cold-call-phone-webhook/"), null);
  eq(W.safeEqual("abc", "abc"), true);
  eq(W.safeEqual("abc", "abd"), false);
  eq(W.safeEqual("abc", "abcd"), false);
  eq(W.safeEqual("", ""), true);
});

// ─────────────────────────────── disparo ───────────────────────────────────
const SECRET = "s3cr3t";
const cand = (n, acao, extra = {}) => ({
  pk: `pk-${n}`, lead_id: `lead-${n}`, faixa: n < 3 ? "ligar" : "cadencia", pts_30d: n < 3 ? 4 : 1, acao,
  ...(acao !== "apollo" ? { reuse_people_id: `people-${n}` } : {}),
  ...(acao !== "religar" ? { details: { email: `p${n}@${EMAIL.split("@")[1]}`, first_name: `N${n}` } } : {}),
  ...extra,
});

function enrich(opts = {}) {
  // secret e apolloKey sem valor padrao no destructuring: undefined explicito tem de chegar como undefined
  const secret = "secret" in opts ? opts.secret : SECRET;
  const apolloKey = "apolloKey" in opts ? opts.apolloKey : "k-apollo";
  const {
    candidatos = [], restantes = 0, token = TOKEN, tokenErr = null,
    apollo = null, rpcOver = {}, now = null, candErr = null, inicio = null,
  } = opts;
  const L = capLog();
  const rpcCalls = [];
  const fetchCalls = [];
  const relogio = 0;
  const deps = {
    secret, apolloKey, supabaseUrl: "https://x.supabase.co/",
    getToken: async () => ({ token, error: tokenErr }),
    rpc: async (fn, args) => {
      rpcCalls.push({ fn, args });
      if (rpcOver[fn]) return rpcOver[fn](args, rpcCalls);
      if (fn === "ob_cold_call_enrich_start") return { data: inicio ?? { ocupado: false, id: 77, creditos_hoje: 0 }, error: null };
      if (fn === "ob_cold_call_enrich_candidates") {
        return { data: candErr ? null : { sem_telefone: candidatos.length + restantes, fora: { pendente: 0 },
                                           restantes_apollo: restantes, candidatos }, error: candErr };
      }
      if (fn === "ob_enrich_apply") return { data: { erros: [] }, error: null };
      if (fn === "ob_cold_call_phone_apply") return { data: { tentativas: args.p_rows.length, erros: [] }, error: null };
      if (fn === "ob_cold_call_enrich_log_run") return { data: 77, error: null };
      throw new Error(`rpc inesperada ${fn}`);
    },
    fetch: async (url, init) => {
      fetchCalls.push({ url, body: JSON.parse(init.body) });
      if (apollo) return apollo(url, init, fetchCalls.length);
      const det = JSON.parse(init.body).details;
      return new Response(JSON.stringify({ matches: det.map((d, i) => ({ id: `ap-${fetchCalls.length}-${i}`, organization: { name: "Org" } })) }), { status: 200 });
    },
    now: now ?? (() => relogio),
    log: L.log,
  };
  return { h: E.buildHandler(deps), rpcCalls, fetchCalls, L };
}
const post = (body, secret = SECRET) =>
  new Request("https://x.supabase.co/functions/v1/ob-cold-call-enrich",
              { method: "POST", headers: { "Content-Type": "application/json", "x-ob-secret": secret },
                body: typeof body === "string" ? body : JSON.stringify(body) });
// escrita em dado (controle, people, leads); abertura e registro da execucao sao conferidos a parte
const NAO_DADO = ["ob_cold_call_enrich_candidates", "ob_cold_call_enrich_log_run", "ob_cold_call_enrich_start"];
const escritas = (rpcCalls) => rpcCalls.filter((c) => !NAO_DADO.includes(c.fn));
const registros = (rpcCalls) => rpcCalls.filter((c) => c.fn === "ob_cold_call_enrich_log_run").map((c) => c.args.p);
const tentativasDe = (rpcCalls) => rpcCalls.filter((c) => c.fn === "ob_cold_call_phone_apply").map((c) => c.args.p_rows);
const ehVoo = (rows) => rows.every((r) => r.error_reason === "apollo_em_voo");
// as gravacoes que fecham o bloco (sem as marcas "em voo")
const fechamentos = (rpcCalls) => tentativasDe(rpcCalls).filter((rows) => !ehVoo(rows));

await t("disparo: GET -> 405; sem OB_PUSH_SECRET -> 403; header errado -> 401", async () => {
  eq((await enrich().h(new Request("https://x/y", { method: "GET" }))).status, 405);
  const s = enrich({ secret: undefined });
  eq((await s.h(post({}))).status, 403);
  assert(s.L.linhas.some((l) => l.level === "error" && l.msg === "secret_ausente"));
  const e = enrich();
  eq((await e.h(post({}, "errado"))).status, 401);
  eq((await e.h(post({}, SECRET + "x"))).status, 401, "prefixo do segredo nao basta");
  eq(e.rpcCalls.length, 0);
});
await t("disparo: parametros invalidos -> 400 (inclui retry_days < 7 e teto_diario fora da faixa)", async () => {
  const { h, rpcCalls } = enrich();
  eq((await h(post({ limit: 0 }))).status, 400);
  eq((await h(post({ limit: 201 }))).status, 400);
  eq((await h(post({ max_credits: 2001 }))).status, 400);
  eq((await h(post({ max_credits: -1 }))).status, 400);
  eq((await h(post({ limit: "abc" }))).status, 400);
  eq((await h(post({ retry_days: 0 }))).status, 400);
  eq((await h(post({ retry_days: 6 }))).status, 400);
  eq((await h(post({ teto_diario: 2001 }))).status, 400);
  eq((await h(post([1]))).status, 400);
  eq(rpcCalls.length, 0, "parametro invalido nao abre execucao");
});
await t("disparo: corpo que nao e' JSON -> 400 (nunca vira simulacao); corpo vazio -> padroes", async () => {
  const { h, rpcCalls } = enrich();
  eq((await h(post('{"dry_run": false, "limit": 50'))).status, 400);
  eq(rpcCalls.length, 0);
  const r = await h(new Request("https://x/y", { method: "POST", headers: { "x-ob-secret": SECRET } }));
  eq(r.status, 200);
  eq((await r.json()).dry_run, true);
});
await t("disparo: execucao real em andamento -> 409, nada lido nem gasto", async () => {
  const { h, rpcCalls, fetchCalls, L } = enrich({ candidatos: [cand(1, "apollo")], inicio: { ocupado: true } });
  eq((await h(post({ dry_run: false }))).status, 409);
  eq(rpcCalls.map((c) => c.fn), ["ob_cold_call_enrich_start"]);
  eq(fetchCalls.length, 0);
  assert(L.linhas.some((l) => l.level === "warn" && l.msg === "execucao_em_andamento"));
});
await t("disparo: falha ao abrir a execucao -> 503 transitorio, nada gasto", async () => {
  const { h, fetchCalls } = enrich({ candidatos: [cand(1, "apollo")],
    rpcOver: { ob_cold_call_enrich_start: () => ({ data: null, error: { message: "timeout" } }) } });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 503);
  eq(fetchCalls.length, 0);
});
await t("disparo: dry_run e' o padrao — nao chama o Apollo e nao grava; contagens batem com os candidatos", async () => {
  const c = [cand(0, "religar"), cand(1, "religar_e_apollo"), cand(2, "apollo"), cand(3, "apollo")];
  const { h, rpcCalls, fetchCalls } = enrich({ candidatos: c, restantes: 7 });
  const r = await h(post({}));
  eq(r.status, 200);
  const b = await r.json();
  eq(fetchCalls.length, 0, "Apollo chamado em dry_run");
  eq(escritas(rpcCalls).length, 0, "gravou em dry_run");
  eq(rpcCalls.find((x) => x.fn === "ob_cold_call_enrich_start").args, { p_dry_run: true });
  eq(rpcCalls.find((x) => x.fn === "ob_cold_call_enrich_candidates").args, { p_limit: 50, p_retry_days: 90 });
  eq([b.dry_run, b.candidatos, b.religados_sem_custo, b.telefone_sem_custo, b.enviados_apollo, b.creditos.estimativa_maxima],
     [true, 4, 2, 1, 3, 27]);
  eq([b.parou_por, b.reinvocar, b.restantes_apollo], ["limite", true, 7]);
  eq(b.por_faixa, { ligar: 2, cadencia: 1 });
});
await t("disparo: dry_run respeita o teto (18 creditos = 2 pessoas)", async () => {
  const c = [0, 1, 2, 3, 4].map((n) => cand(n, "apollo"));
  const b = await (await enrich({ candidatos: c }).h(post({ max_credits: 18 }))).json();
  eq([b.enviados_apollo, b.creditos.estimativa_maxima, b.parou_por, b.restantes_apollo], [2, 18, "teto_de_creditos", 3]);
});
await t("disparo: teto diario — o que ja foi usado hoje reduz o teto da execucao", async () => {
  const c = Array.from({ length: 12 }, (_, k) => cand(k, "apollo"));
  const a = enrich({ candidatos: c, inicio: { ocupado: false, id: 1, creditos_hoje: 432 } });
  const b = await (await a.h(post({ dry_run: false }))).json();
  eq(a.fetchCalls.map((f) => f.body.details.length), [2]);
  eq([b.creditos.teto, b.creditos.usados_hoje, b.creditos.teto_diario, b.creditos.estimativa_maxima], [18, 432, 450, 18]);
  const z = enrich({ candidatos: c, inicio: { ocupado: false, id: 1, creditos_hoje: 450 } });
  const bz = await (await z.h(post({ dry_run: false }))).json();
  eq(z.fetchCalls.length, 0, "teto diario esgotado nao chama o Apollo");
  eq(bz.parou_por, "teto_de_creditos");
  const x = enrich({ candidatos: c, inicio: { ocupado: false, id: 1, creditos_hoje: 450 } });
  await x.h(post({ dry_run: false, teto_diario: 900, max_credits: 90 }));
  eq(x.fetchCalls.map((f) => f.body.details.length), [10], "teto_diario explicito libera mais um lote");
});
await t("disparo: falha ao ler candidatos -> 503, sem texto do banco na resposta", async () => {
  const r = await enrich({ candErr: { message: "relation people does not exist" } }).h(post({}));
  eq(r.status, 503);
  assert(!(await r.text()).includes("relation"), "texto do banco vazou na resposta");
});
await t("disparo real: sem APOLLO_API_KEY -> 500 configuracao, nada gravado, nada gasto", async () => {
  const { h, rpcCalls, fetchCalls, L } = enrich({ candidatos: [cand(0, "religar"), cand(1, "apollo")], apolloKey: undefined });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 500);
  eq((await r.json()).tipo, "configuracao");
  eq(escritas(rpcCalls).length, 0);
  eq(fetchCalls.length, 0);
  assert(L.linhas.some((l) => l.level === "error" && l.msg === "apollo_key_ausente"));
});
await t("disparo real: token do webhook ausente -> 500 configuracao; falha ao ler -> 503 transitorio", async () => {
  const a = enrich({ candidatos: [cand(1, "apollo")], token: null });
  eq((await a.h(post({ dry_run: false }))).status, 500);
  eq(escritas(a.rpcCalls).length + a.fetchCalls.length, 0);
  const b = enrich({ candidatos: [cand(1, "apollo")], tokenErr: new Error("x") });
  eq((await b.h(post({ dry_run: false }))).status, 503);
  eq(escritas(b.rpcCalls).length + b.fetchCalls.length, 0);
  assert(b.L.linhas.some((l) => l.level === "warn" && l.msg === "token_lookup_failed"));
});
await t("disparo real: so religar (sem Apollo) nao exige chave nem token", async () => {
  const { h, rpcCalls, fetchCalls } = enrich({ candidatos: [cand(0, "religar")], apolloKey: undefined, token: null });
  const b = await (await h(post({ dry_run: false }))).json();
  eq(fetchCalls.length, 0);
  eq([b.religados_sem_custo, b.telefone_sem_custo, b.enviados_apollo], [1, 1, 0]);
  const d = escritas(rpcCalls);
  eq(d[0], { fn: "ob_enrich_apply", args: { p_rows: [{ lead_id: "lead-0", people_id: "people-0", status: "reused" }], p_dry_run: false } });
  eq(d[1].args.p_rows, [{ evento: "tentativa", lead_id: "lead-0", status: "found", credits_est: 0 }]);
});
await t("disparo real: caminho feliz — religa, marca em voo, chama o Apollo em serie (10 + 2), grava pendentes e sem-match", async () => {
  const c = [cand(0, "religar"), cand(1, "religar_e_apollo"), ...Array.from({ length: 11 }, (_, k) => cand(k + 2, "apollo"))];
  const { h, rpcCalls, fetchCalls } = enrich({
    candidatos: c,
    apollo: (url, init, n) => {
      const det = JSON.parse(init.body).details;
      // no 1o bloco, a 3a pessoa nao casa
      const matches = det.map((d, i) => (n === 1 && i === 2 ? null : { id: `ap-${n}-${i}`, organization: { name: "Org" } }));
      return new Response(JSON.stringify({ matches, request_id: 777 }), { status: 200 });
    },
  });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 200);
  const b = await r.json();
  eq(fetchCalls.length, 2);
  eq(fetchCalls.map((f) => f.body.details.length), [10, 2]);
  const u = new URL(fetchCalls[0].url);
  eq(u.searchParams.get("reveal_phone_number"), "true");
  eq(u.searchParams.get("webhook_url"), `https://x.supabase.co/functions/v1/ob-cold-call-phone-webhook/${TOKEN}`);
  eq([b.religados_sem_custo, b.telefone_sem_custo, b.enviados_apollo, b.casados, b.sem_match, b.pendentes],
     [2, 1, 12, 11, 1, 11]);
  eq([b.creditos.estimativa_maxima, b.creditos.estimados_ate_agora, b.parou_por, b.reinvocar], [108, 11, null, false]);
  // em voo: cada bloco e' marcado antes da sua chamada ao Apollo
  const voos = tentativasDe(rpcCalls).filter(ehVoo);
  eq(voos.map((v) => v.length), [10, 2]);
  // 1o bloco: o lead-1 foi religado nesta execucao -> nao vai a ob_enrich_apply como matched
  const apply1 = rpcCalls.filter((x) => x.fn === "ob_enrich_apply")[1].args.p_rows;
  assert(!apply1.some((x) => x.lead_id === "lead-1"), "lead religado foi recriado");
  eq(apply1.find((x) => x.lead_id === "lead-3"), { lead_id: "lead-3", status: "no_match" });
  eq(apply1.filter((x) => x.status === "matched").length, 8);
  const tent1 = fechamentos(rpcCalls)[1];
  eq(tent1[0], { evento: "tentativa", lead_id: "lead-1", status: "pending", apollo_person_id: "ap-1-0", apollo_request_id: "777", credits_est: 1 });
  eq(tent1[2], { evento: "tentativa", lead_id: "lead-3", status: "no_match", credits_est: 0 });
});
await t("disparo real: ordem por bloco = marca em voo -> Apollo -> tentativa -> ob_enrich_apply (o webhook acha a linha)", async () => {
  const seq = [];
  const { h } = enrich({
    candidatos: [cand(1, "apollo"), cand(2, "apollo")],
    rpcOver: {
      ob_cold_call_phone_apply: (args) => { seq.push(ehVoo(args.p_rows) ? "voo" : "tentativa"); return { data: { erros: [] }, error: null }; },
      ob_enrich_apply: () => { seq.push("enrich_apply"); return { data: { erros: [] }, error: null }; },
    },
    apollo: (url, init) => { seq.push("apollo"); const det = JSON.parse(init.body).details;
      return new Response(JSON.stringify({ matches: det.map((d, i) => ({ id: `ap-${i}` })) }), { status: 200 }); },
  });
  await h(post({ dry_run: false }));
  eq(seq, ["voo", "apollo", "tentativa", "enrich_apply"]);
});
await t("disparo real: lead que ja tem people nao passa por ob_enrich_apply como matched", async () => {
  const { h, rpcCalls } = enrich({ candidatos: [cand(5, "apollo", { people_id: "people-x" })] });
  await h(post({ dry_run: false }));
  eq(rpcCalls.filter((x) => x.fn === "ob_enrich_apply").length, 0);
  eq(fechamentos(rpcCalls).at(-1)[0].status, "pending");
});
await t("disparo real: teto de creditos nunca e' passado (45 creditos -> 5 pessoas numa chamada)", async () => {
  const c = Array.from({ length: 12 }, (_, k) => cand(k, "apollo"));
  const { h, fetchCalls } = enrich({ candidatos: c });
  const b = await (await h(post({ dry_run: false, max_credits: 45 }))).json();
  eq(fetchCalls.map((f) => f.body.details.length), [5]);
  eq([b.enviados_apollo, b.creditos.estimativa_maxima, b.parou_por, b.restantes_apollo, b.reinvocar], [5, 45, "teto_de_creditos", 7, true]);
  assert(b.creditos.estimativa_maxima <= 45);
});
await t("disparo real: max_credits abaixo de 9 nao chama o Apollo nem marca ninguem", async () => {
  const { h, fetchCalls, rpcCalls } = enrich({ candidatos: [cand(1, "apollo")] });
  const b = await (await h(post({ dry_run: false, max_credits: 8 }))).json();
  eq(fetchCalls.length, 0);
  eq(tentativasDe(rpcCalls).length, 0);
  eq(b.parou_por, "teto_de_creditos");
});
await t("disparo real: erro transitorio (rede) para; o bloco que falhou fica em voo (7 dias), nao volta amanha", async () => {
  const c = Array.from({ length: 15 }, (_, k) => cand(k, "apollo"));
  const { h, rpcCalls, fetchCalls, L } = enrich({
    candidatos: c,
    apollo: (url, init, n) => {
      if (n === 2) throw new TypeError("fetch failed");
      const det = JSON.parse(init.body).details;
      return new Response(JSON.stringify({ matches: det.map((d, i) => ({ id: `ap-${i}` })) }), { status: 200 });
    },
  });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 200);
  const b = await r.json();
  eq(fetchCalls.length, 2);
  eq([b.enviados_apollo, b.parou_por, b.reinvocar, b.restantes_apollo], [10, "erro_transitorio", true, 5]);
  eq(tentativasDe(rpcCalls).map((x) => [x.length, ehVoo(x)]), [[10, true], [10, false], [5, true]]);
  assert(L.linhas.some((l) => l.level === "warn" && l.msg === "apollo_transitorio" && l.extra.em_voo === 5));
  assert(!L.linhas.some((l) => l.level === "error"));
});
await t("disparo real: 429 e 503 sao transitorios (o bloco fica em voo)", async () => {
  for (const st of [429, 503]) {
    const { h, rpcCalls } = enrich({ candidatos: [cand(1, "apollo")], apollo: () => new Response("{}", { status: st }) });
    const b = await (await h(post({ dry_run: false }))).json();
    eq(b.parou_por, "erro_transitorio", `status ${st}`);
    eq(tentativasDe(rpcCalls).map(ehVoo), [true]);
  }
});
await t("disparo real: 401 do Apollo e' configuracao -> 500, log de erro, bloco em voo", async () => {
  const { h, rpcCalls, L } = enrich({ candidatos: [cand(1, "apollo")], apollo: () => new Response("{}", { status: 401 }) });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 500);
  eq((await r.json()).parou_por, "erro_configuracao");
  eq(tentativasDe(rpcCalls).map(ehVoo), [true]);
  assert(L.linhas.some((l) => l.level === "error" && l.msg === "apollo_configuracao"));
});
await t("disparo real: 422 e' contrato — troca a marca do bloco por apollo_422 e para", async () => {
  const c = Array.from({ length: 12 }, (_, k) => cand(k, "apollo"));
  const { h, rpcCalls, fetchCalls } = enrich({ candidatos: c, apollo: () => new Response("{}", { status: 422 }) });
  const b = await (await h(post({ dry_run: false }))).json();
  eq(fetchCalls.length, 1);
  eq(b.parou_por, "erro_apollo");
  const rows = fechamentos(rpcCalls)[0];
  eq(rows.length, 10);
  eq(rows[0], { evento: "tentativa", lead_id: "lead-0", status: "error", error_reason: "apollo_422" });
});
await t("disparo real: sem conseguir marcar em voo, nao chama o Apollo (erro_gravacao, 500)", async () => {
  const c = Array.from({ length: 15 }, (_, k) => cand(k, "apollo"));
  const { h, fetchCalls } = enrich({
    candidatos: c,
    rpcOver: { ob_cold_call_phone_apply: () => ({ data: null, error: { message: "permission denied" } }) },
  });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 500);
  const b = await r.json();
  eq(fetchCalls.length, 0, "gastou sem marcar");
  eq([b.parou_por, b.reinvocar], ["erro_gravacao", false]);
  assert(!JSON.stringify(b).includes("permission"), "texto do banco vazou na resposta");
});
await t("disparo real: falha ao registrar a tentativa depois do Apollo -> para (erro_gravacao, 500), bloco em voo", async () => {
  const c = Array.from({ length: 15 }, (_, k) => cand(k, "apollo"));
  const { h, fetchCalls } = enrich({
    candidatos: c,
    rpcOver: { ob_cold_call_phone_apply: (args) => (ehVoo(args.p_rows)
      ? { data: { erros: [] }, error: null } : { data: null, error: { message: "permission denied" } }) },
  });
  const r = await h(post({ dry_run: false }));
  eq(r.status, 500);
  const b = await r.json();
  eq(fetchCalls.length, 1, "continuou gastando sem registrar");
  eq([b.parou_por, b.reinvocar], ["erro_gravacao", false]);
});
await t("disparo real: phone_enrichment 'skipped' fecha como not_found; casamento sem id vira erro", async () => {
  const { h, rpcCalls } = enrich({
    candidatos: [cand(1, "apollo"), cand(2, "apollo")],
    apollo: () => new Response(JSON.stringify({ matches: [
      { id: "ap-1", phone_enrichment: { status: "skipped" } }, { organization: {} }] }), { status: 200 }),
  });
  await h(post({ dry_run: false }));
  const rows = fechamentos(rpcCalls).at(-1);
  eq(rows[0].status, "not_found");
  eq([rows[1].status, rows[1].error_reason], ["error", "apollo_sem_id"]);
});
await t("disparo real: orcamento de tempo para a execucao e pede reinvocar", async () => {
  let n = 0;
  const c = Array.from({ length: 25 }, (_, k) => cand(k, "apollo"));
  const { h, fetchCalls } = enrich({ candidatos: c, now: () => (n++ < 3 ? 0 : 200_000) });
  const b = await (await h(post({ dry_run: false }))).json();
  eq(b.parou_por, "tempo");
  assert(fetchCalls.length >= 1 && fetchCalls.length < 3);
  eq(b.reinvocar, true);
});
await t("disparo real: falha na religacao de uma pessoa marca erro so para quem nao tinha Apollo", async () => {
  const { h, rpcCalls } = enrich({
    candidatos: [cand(0, "religar"), cand(1, "religar_e_apollo")],
    rpcOver: {
      ob_enrich_apply: (args) => ({ data: { erros: args.p_rows[0]?.status === "reused"
        ? [{ lead_id: "lead-0", erro: "people_inexistente" }, { lead_id: "lead-1", erro: "people_inexistente" }] : [] }, error: null }),
    },
  });
  const b = await (await h(post({ dry_run: false }))).json();
  eq(tentativasDe(rpcCalls)[0], [{ evento: "tentativa", lead_id: "lead-0", status: "error", error_reason: "religar_falhou" }]);
  // o lead-1 nao foi religado: vai ao Apollo e passa por ob_enrich_apply como matched
  const m = rpcCalls.filter((x) => x.fn === "ob_enrich_apply")[1].args.p_rows;
  eq(m[0].status, "matched");
  eq(b.religados_sem_custo, 0);
});
await t("disparo: logs nunca levam e-mail nem token", async () => {
  const c = [cand(1, "apollo"), cand(2, "religar_e_apollo")];
  const a = enrich({ candidatos: c });
  await a.h(post({}));
  await a.h(post({ dry_run: false }));
  const txt = a.L.texto();
  assert(!txt.includes("@"), "e-mail vazou no log");
  assert(!txt.includes(TOKEN), "token vazou no log");
});
await t("disparo: classificarStatus e safeEqual", async () => {
  eq([401, 403, 429, 500, 502, 400, 404, 422].map(E.classificarStatus),
     ["configuracao", "configuracao", "transitorio", "transitorio", "transitorio", "contrato", "contrato", "contrato"]);
  eq([E.safeEqual("a", "a"), E.safeEqual("a", "b"), E.safeEqual("a", "ab")], [true, false, false]);
});

await t("registro: simulacao fecha a execucao aberta (id, http 200, dry_run, contagens)", async () => {
  const c = [cand(0, "religar"), cand(1, "apollo"), cand(2, "apollo")];
  const { h, rpcCalls } = enrich({ candidatos: c, restantes: 4 });
  await h(post({}));
  const r = registros(rpcCalls);
  eq(r.length, 1);
  eq([r[0].id, r[0].dry_run, r[0].http_status, r[0].parou_por, r[0].candidatos, r[0].religados, r[0].enviados, r[0].creditos_max],
     [77, true, 200, "limite", 3, 1, 2, 18]);
});
await t("registro: erro de configuracao grava execucao 500 com o motivo; transitorio grava 503", async () => {
  const a = enrich({ candidatos: [cand(1, "apollo")], apolloKey: undefined });
  await a.h(post({ dry_run: false }));
  eq(registros(a.rpcCalls).map((x) => [x.http_status, x.parou_por, x.motivo]), [[500, "erro_configuracao", "apollo_key_ausente"]]);
  const b = enrich({ candidatos: [cand(1, "apollo")], tokenErr: new Error("x") });
  await b.h(post({ dry_run: false }));
  eq(registros(b.rpcCalls).map((x) => [x.http_status, x.parou_por]), [[503, "erro_transitorio"]]);
  const c = enrich({ candErr: { message: "timeout" } });
  await c.h(post({}));
  eq(registros(c.rpcCalls).map((x) => [x.http_status, x.motivo]), [[503, "candidatos_falhou"]]);
});
await t("registro: execucao real grava contagens; erro de gravacao grava 500", async () => {
  const c = Array.from({ length: 12 }, (_, k) => cand(k, "apollo"));
  const a = enrich({ candidatos: c });
  await a.h(post({ dry_run: false }));
  const r = registros(a.rpcCalls);
  eq(r.length, 1);
  eq([r[0].dry_run, r[0].http_status, r[0].enviados, r[0].casados, r[0].pendentes, r[0].creditos_max, r[0].erros],
     [false, 200, 12, 12, 12, 108, 0]);
  const b = enrich({ candidatos: c, rpcOver: { ob_cold_call_phone_apply: (args) => (ehVoo(args.p_rows)
    ? { data: { erros: [] }, error: null } : { data: null, error: { message: "x" } }) } });
  await b.h(post({ dry_run: false }));
  eq(registros(b.rpcCalls).map((x) => [x.http_status, x.parou_por, x.motivo]), [[500, "erro_gravacao", "tentativa"]]);
});
await t("registro: falha ao registrar nao muda a resposta e vira warn", async () => {
  const { h, L } = enrich({ candidatos: [cand(1, "apollo")],
    rpcOver: { ob_cold_call_enrich_log_run: () => ({ data: null, error: { message: "permission denied" } }) } });
  const r = await h(post({}));
  eq(r.status, 200);
  assert(L.linhas.some((l) => l.level === "warn" && l.msg === "registro_execucao_falhou"));
});
await t("request_id: guarda o de nivel superior (o que a consulta aceita), nao o de phone_enrichment", async () => {
  const { h, rpcCalls } = enrich({
    candidatos: [cand(1, "apollo")],
    apollo: () => new Response('{"request_id": -1783604882614419382, "matches": [{"id": "ap-1", "phone_enrichment": {"status": "pending", "request_id": "6acf8f0f63ee62001ca6ace5"}}]}', { status: 200 }),
  });
  await h(post({ dry_run: false }));
  const t1 = fechamentos(rpcCalls).at(-1)[0];
  // JSON.parse arredondaria o inteiro de 64 bits; a edge le o valor exato do texto
  eq(t1.apollo_request_id, "-1783604882614419382");
  assert(String(-1783604882614419382) !== "-1783604882614419382", "premissa do teste: o double perde precisao");
  const { h: h2, rpcCalls: r2 } = enrich({
    candidatos: [cand(1, "apollo")],
    apollo: () => new Response(JSON.stringify({ matches: [{ id: "ap-1", phone_enrichment: { status: "pending", request_id: "abc" } }] }), { status: 200 }),
  });
  await h2(post({ dry_run: false }));
  eq(fechamentos(r2).at(-1)[0].apollo_request_id, "abc", "sem o de nivel superior, guarda o que houver");
});
await t("formato da resposta: log so com nomes de campos, nunca valores", async () => {
  const { h, L } = enrich({
    candidatos: [cand(1, "apollo")],
    apollo: () => new Response(JSON.stringify({ status: "success", request_id: 42,
      matches: [{ id: "ap-1", email: "x@y.test", phone_enrichment: { status: "pending", request_id: "segredo-123" } }] }), { status: 200 }),
  });
  await h(post({ dry_run: false }));
  const f = L.linhas.find((l) => l.msg === "apollo_resposta_formato");
  assert(f, "sem log de formato");
  eq(f.extra, { chaves: ["status", "request_id", "matches"], request_id_tipo: "number", phone_enrichment_chaves: [],
                match_phone_enrichment_chaves: ["status", "request_id"] });
  assert(!L.texto().includes("segredo-123") && !L.texto().includes("x@y.test"), "valor vazou no log");
});

console.log(`\n${ok} ok, ${falhas} falha(s)`);
process.exitCode = falhas ? 1 : 0;
