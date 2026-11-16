// =============================================================================
// 057_ob_cx_site_local.unit.test.mjs - suite da edge FINA ob-cx-site-local (tarefa 9.0 de prd-site-empresa-e-ofertas)
//
// Mesmo harness das 008/011/043: o PROPRIO edge-functions/ob-cx-site-local/index.ts no Node 24 (type-stripping), o import
// remoto trocado por um stub, um `Deno` global e um banco FALSO que so aceita as RPCs e as tabelas do contrato (qualquer
// outra reprova). Aqui se prova: a FALHA FECHADA (sem o header nada de banco; o banco confere o segredo; secret_ausente x
// secret_lookup_failed), que ela SO REPASSA (cada acao vira exatamente uma chamada, com UMA rodada na claim, gravando,
// com o autor dela - nunca o do pedido), a purga com os nomes DO BANCO, a recusa do banco devolvida com o codigo, e o log
// so com contadores (LGPD).
//
// Rodar:  node 057_ob_cx_site_local.unit.test.mjs     (OB_CX_SITE_LOCAL_SRC=<arquivo> roda contra um mutante)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = process.env.OB_CX_SITE_LOCAL_SRC ?? join(HERE, "edge-functions", "ob-cx-site-local", "index.ts");

const ENV_PADRAO = { SUPABASE_URL: "https://example.supabase.co", SUPABASE_SERVICE_ROLE_KEY: "k-service" };
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };
let clientes = 0;
globalThis.__createClient = () => { clientes++; return globalThis.__sb; };
const shim = readFileSync(SRC, "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
if (shim.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-site-local-")), "index.ts");
writeFileSync(tmp, shim);
const edge = await import(pathToFileURL(tmp).href);

let pass = 0;
const fails = [];
const logs = [];
for (const k of ["log", "warn", "error"]) {
  const orig = console[k];
  console[k] = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-site-local:") ? logs.push(a.join(" ")) : orig(...a));
}
const t = async (name, fn) => {
  ENV = new Map(Object.entries(ENV_PADRAO));
  clientes = 0;
  logs.length = 0;
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => { const [x, y] = [JSON.stringify(a), JSON.stringify(b)]; if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`); };
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };

const SEGREDO = "a".repeat(64);
const SENT = "TEXTO-SENTINELA-DA-PAGINA-QUE-NUNCA-SAI-DAQUI";
const R = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const W = "11111111-2222-4333-8444-555555555555";
const J = "99999999-8888-4777-8666-555555555555";
const C = "12345678-1234-4234-8234-123456789012";

// o banco falso: o confere diz se o header e o segredo; cada RPC/tabela fora do contrato reprova
function makeDb({ confere, rpc = {}, tabelas = {}, purga = [] } = {}) {
  const db = { calls: [], selects: [], removes: [] };
  const padrao = {
    ob_cx_site_local_confere: (a) => (confere ? confere(a) : { data: a.p_segredo === SEGREDO }),
    ob_cx_site_claim: () => ({ data: { worker_ocupado: false, entregues: 1, itens: [{ job_id: J }] } }),
    ob_cx_site_apply: () => ({ data: { status: "feito", chamadas: 2 } }),
    ob_cx_site_worker_release: () => ({ data: { liberado: true } }),
    ob_cx_site_leitor_estado: () => ({ data: { pendentes: 3, parada: false, autorizada: true, has_work: true, leitor_ativo: false, lease_ate: null } }),
    ob_cx_site_purga_lista: () => ({ data: purga }),
  };
  const T = {
    prompts: [{ id: "ob_cx_site_home_v2", prompt: "P-HOME {{pagina}}" }, { id: "ob_cx_site_deep_v1", prompt: "P-DEEP {{paginas}}" }, { id: "outro_prompt", prompt: "X" }],
    prompt_configs: [{ prompt_id: "ob_cx_site_home_v2", llm_model: "typesafe/jev-router", temperature: 0, active: true },
      { prompt_id: "ob_cx_site_deep_v1", llm_model: "anthropic/claude-sonnet-5.5", temperature: null, active: true },
      { prompt_id: "outro_prompt", llm_model: "x", temperature: 0, active: true }],
    ob_offers_luby: [{ id: "agentes-de-ia", name: "Agentes", setores: ["seguros"], version: 1 }],
    ...tabelas,
  };
  globalThis.__sb = {
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args) });
      const f = rpc[name] ?? padrao[name];
      if (!f) throw new Error("rpc fora do contrato: " + name);
      const r = f(args);
      return { data: r.data ?? null, error: r.error ?? null };
    },
    from(tabela) {
      if (!(tabela in T)) throw new Error("tabela fora do contrato: " + tabela);
      const q = { tabela, filtros: [] };
      const api = {
        select(c) { q.select = c; return api; },
        in(c, v) { q.filtros.push(["in", c, v]); return api; },
        eq(c, v) { q.filtros.push(["eq", c, v]); return api; },
        not(c, o, v) { q.filtros.push(["not", c, o, v]); return api; },
        order(c) { q.order = c; return api; },
        then(res, rej) {
          db.selects.push(q);
          let linhas = T[tabela];
          for (const [op, c, v] of q.filtros) if (op === "in") linhas = linhas.filter((x) => v.includes(x[c]));
          return Promise.resolve(tabelas.erro?.[tabela] ? { data: null, error: tabelas.erro[tabela] } : { data: linhas, error: null }).then(res, rej);
        },
      };
      return api;
    },
    storage: { from: (b) => ({ remove: async (nomes) => { db.removes.push({ b, nomes: [...nomes] }); return { data: nomes.map((name) => ({ name })), error: null }; } }) },
  };
  return db;
}
const req = (body, headers = { "x-cx-site-local": SEGREDO }, method = "POST") =>
  edge.handler(new Request("https://x/functions/v1/ob-cx-site-local", { method, headers: { "Content-Type": "application/json", ...headers },
    ...(method === "GET" ? {} : { body: typeof body === "string" ? body : JSON.stringify(body) }) }));
const run = async (...a) => { const r = await req(...a); return { status: r.status, body: await r.json() }; };
const nomes = (db) => db.calls.map((c) => c.name);

console.log("ob-cx-site-local");

await t("01 falha fechada: sem o header (ou vazio) = 401 SEM criar cliente nem tocar no banco; GET = 405", async () => {
  const db = makeDb();
  let r = await run({ action: "claim" }, {});
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]);
  r = await run({ action: "claim" }, { "x-cx-site-local": "" });
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]);
  r = await run(null, { "x-cx-site-local": SEGREDO }, "GET");
  eq([r.status, r.body.motivo], [405, "metodo_invalido"]);
  eq([db.calls.length, clientes], [0, 0]);
});

await t("02 o BANCO confere o segredo: o header errado = 401 depois SO do confere; o LI_PUSH_SECRET no x-li-secret nao abre", async () => {
  const db = makeDb();
  let r = await run({ action: "claim", worker_id: W, round_id: R }, { "x-cx-site-local": "b".repeat(64) });
  eq([r.status, r.body.motivo, nomes(db)], [401, "nao_autorizado", ["ob_cx_site_local_confere"]]);
  eq(db.calls[0].args, { p_segredo: "b".repeat(64) });
  r = await run({ action: "claim", worker_id: W, round_id: R }, { "x-li-secret": SEGREDO });
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]);
});

await t("03 secret_ausente (configuracao, 500) x secret_lookup_failed (passageiro, 503): pelo codigo do banco; banco fora do ar = lookup_failed; nada mais e chamado", async () => {
  let db = makeDb({ confere: () => ({ error: { code: "22023", message: "secret_ausente: CX_SITE_LOCAL_SECRET nao esta no Vault" } }) });
  let r = await run({ action: "claim", worker_id: W, round_id: R });
  eq([r.status, r.body.motivo, r.body.natureza, nomes(db)], [500, "secret_ausente", "configuracao", ["ob_cx_site_local_confere"]]);
  db = makeDb({ confere: () => ({ error: { code: "22023", message: "secret_lookup_failed: a leitura do Vault falhou (XX000)" } }) });
  r = await run({ action: "claim", worker_id: W, round_id: R });
  eq([r.status, r.body.motivo, r.body.natureza], [503, "secret_lookup_failed", "transitorio"]);
  db = makeDb({ confere: () => ({ error: { code: "PGRST000", message: "timeout" } }) });
  r = await run({ action: "claim", worker_id: W, round_id: R });
  eq([r.status, r.body.motivo], [503, "secret_lookup_failed"]);
  // a mensagem com o prefixo mas SEM o codigo 22023 (um erro qualquer que cite a palavra) nao vira ausente
  db = makeDb({ confere: () => ({ error: { code: "XX000", message: "secret_ausente: forjado" } }) });
  r = await run({ action: "claim", worker_id: W, round_id: R });
  eq([r.status, r.body.motivo], [503, "secret_lookup_failed"]);
  // o confere que devolve algo que nao e true (null, "true") = recusado
  for (const v of [null, "true", 1]) {
    makeDb({ confere: () => ({ data: v }) });
    r = await run({ action: "insumos" });
    eq(r.status, 401, "confere = " + JSON.stringify(v));
  }
});

await t("04 a service role e o endereco do banco: ausentes = secret_ausente nomeado (configuracao), antes de qualquer chamada", async () => {
  ENV.delete("SUPABASE_SERVICE_ROLE_KEY");
  const db = makeDb();
  const r = await run({ action: "insumos" });
  eq([r.status, r.body.motivo, r.body.detalhe, db.calls.length, clientes], [500, "secret_ausente", { segredo: "SUPABASE_SERVICE_ROLE_KEY" }, 0, 0]);
});

await t("05 claim: UMA rodada (a da analise), lote de 1, gravando, com o autor DESTA edge (o do pedido e ignorado); lease padrao 420; parametros invalidos = 400 SEM chamar a claim", async () => {
  let db = makeDb();
  let r = await run({ action: "claim", worker_id: W, round_id: R, p_actor: "outro", actor: "outro", p_rounds: [R, J], p_dry_run: true });
  eq([r.status, r.body.ok, r.body.data.entregues], [200, true, 1]);
  eq(db.calls[1], { name: "ob_cx_site_claim", args: { p_worker_id: W, p_limit: 1, p_lease_s: 420, p_rounds: [R], p_actor: "ob-cx-site-local", p_dry_run: false } });
  r = await run({ action: "claim", worker_id: W, round_id: R, lease_s: 600 });
  eq(db.calls.at(-1).args.p_lease_s, 600);
  for (const b of [{ worker_id: W }, { round_id: R }, { worker_id: "x", round_id: R }, { worker_id: W, round_id: R, lease_s: 29 },
                   { worker_id: W, round_id: R, lease_s: 901 }, { worker_id: W, round_id: R, lease_s: "420" }]) {
    db = makeDb();
    r = await run({ action: "claim", ...b });
    eq([r.status, r.body.motivo, nomes(db)], [400, "parametro_invalido", ["ob_cx_site_local_confere"]], JSON.stringify(b));
  }
});

await t("06 apply: repassa o resultado e o custo COMO VIERAM (byte a byte), gravando, com o autor da edge; a recusa do banco volta com o codigo e a mensagem (409) e o cliente do leitor a devolve ao codigo da edge", async () => {
  let db = makeDb();
  const resultado = { desfecho: "concluido", situacao: "lido", url_lida: "https://x.com.br/", decisao: { versao: 2, setor: { trecho: SENT } }, modelo: "claude-sonnet-5-5" };
  const custo = [{ fonte: "local_scrape", paginas: 1, ok: true, duracao_ms: 900 }, { fonte: "claude_code_site_home", cost_usd: 0, modelo: "claude-sonnet-5-5", ok: true, equivalente_api_usd: 0.05 }];
  let r = await run({ action: "apply", job_id: J, claim_id: C, resultado, custo, p_dry_run: true, p_actor: "x" });
  eq([r.status, r.body.data.status], [200, "feito"]);
  eq(db.calls[1], { name: "ob_cx_site_apply", args: { p_job_id: J, p_claim_id: C, p_resultado: resultado, p_custo: custo, p_actor: "ob-cx-site-local", p_dry_run: false } });
  db = makeDb({ rpc: { ob_cx_site_apply: () => ({ error: { code: "22023", message: "resultado_invalido: decisao fora do contrato do RF-09 (trecho_invalido)" } }) } });
  r = await run({ action: "apply", job_id: J, claim_id: C, resultado, custo });
  eq([r.status, r.body.motivo, r.body.erro_banco], [409, "recusa_do_banco", { code: "22023", message: "resultado_invalido: decisao fora do contrato do RF-09 (trecho_invalido)" }]);
  db = makeDb({ rpc: { ob_cx_site_apply: () => ({ error: { code: "PGRST000", message: "x" } }) } });
  r = await run({ action: "apply", job_id: J, claim_id: C, resultado, custo });
  eq([r.status, r.body.motivo, r.body.natureza], [503, "db_indisponivel", "transitorio"]);
  for (const b of [{ job_id: J, claim_id: C, resultado: [], custo }, { job_id: J, claim_id: C, resultado, custo: {} }, { job_id: "x", claim_id: C, resultado, custo }]) {
    db = makeDb();
    r = await run({ action: "apply", ...b });
    eq([r.status, nomes(db)], [400, ["ob_cx_site_local_confere"]]);
  }
});

await t("07 release e pendencia: so repassam (gravando no release; a pendencia e o estado DAQUELA rodada - ob_cx_site_leitor_estado, 056d)", async () => {
  let db = makeDb();
  let r = await run({ action: "release", worker_id: W, p_dry_run: true });
  eq([r.status, db.calls[1]], [200, { name: "ob_cx_site_worker_release", args: { p_worker_id: W, p_actor: "ob-cx-site-local", p_dry_run: false } }]);
  db = makeDb();
  r = await run({ action: "pendencia", round_id: R });
  eq([r.status, r.body.data], [200, { pendentes: 3, parada: false, autorizada: true, has_work: true, leitor_ativo: false, lease_ate: null }]);
  eq(db.calls.slice(1), [{ name: "ob_cx_site_leitor_estado", args: { p_round_id: R } }]);
  db = makeDb();
  r = await run({ action: "pendencia", round_id: "x" });
  eq([r.status, r.body.motivo, nomes(db)], [400, "parametro_invalido", ["ob_cx_site_local_confere"]]);
});

await t("08 insumos: so os DOIS prompts da leitura do site (com o prompt_configs) e as ofertas ativas no formato 2 - a mesma consulta da edge da nuvem", async () => {
  const db = makeDb();
  const r = await run({ action: "insumos" });
  eq(Object.keys(r.body.data.prompts), ["ob_cx_site_home_v2", "ob_cx_site_deep_v1"]);
  eq(r.body.data.prompts.ob_cx_site_deep_v1, { prompt: "P-DEEP {{paginas}}", llm_model: "anthropic/claude-sonnet-5.5", temperature: null, active: true });
  eq(r.body.data.ofertas.length, 1);
  // so le os dois prompts (nada do resto da tabela de prompts sai daqui)
  eq(db.selects.filter((q) => q.tabela !== "ob_offers_luby").map((q) => [q.tabela, q.filtros]),
     [["prompts", [["in", "id", ["ob_cx_site_home_v2", "ob_cx_site_deep_v1"]]]], ["prompt_configs", [["in", "prompt_id", ["ob_cx_site_home_v2", "ob_cx_site_deep_v1"]]]]]);
  const of = db.selects.find((q) => q.tabela === "ob_offers_luby");
  eq([of.select, of.filtros, of.order], ["id, name, resolve, setores, porte_minimo, mercados, contraindicacoes, sinais_v2, version",
    [["eq", "active", true], ["not", "setores", "is", null]], "id"]);
});

await t("09 purga: os nomes vem do BANCO (ob_cx_site_purga_lista) - os do pedido sao ignorados; lista vazia = nada removido", async () => {
  let db = makeDb({ purga: ["emp-a/20261020T000000000Z/1.md", "emp-b/x/1.md"] });
  let r = await run({ action: "purga", nomes: ["emp-c/qualquer.md"], p_limite: 5 });
  eq([r.status, r.body.data], [200, { listados: 2, apagados: 2, falhou: 0 }]);
  eq(db.removes, [{ b: "cx-sites", nomes: ["emp-a/20261020T000000000Z/1.md", "emp-b/x/1.md"] }]);
  eq(db.calls[1], { name: "ob_cx_site_purga_lista", args: { p_limite: 1000 } });
  db = makeDb({ purga: [] });
  r = await run({ action: "purga" });
  eq([r.body.data, db.removes.length], [{ listados: 0, apagados: 0, falhou: 0 }, 0]);
});

await t("10 so as acoes do contrato: acao desconhecida (inclusive 'rpc', 'kick', 'poll', 'cancel') = 400 sem chamar nada alem do confere; corpo que nao e JSON = 400", async () => {
  for (const a of ["rpc", "kick", "poll", "cancel", "reler", "", null]) {
    const db = makeDb();
    const r = await run({ action: a, nome: "ob_cx_site_kick" });
    eq([r.status, r.body.motivo, nomes(db)], [400, "acao_invalida", ["ob_cx_site_local_confere"]], String(a));
  }
  makeDb();
  const r = await run("{nao e json");
  eq([r.status, r.body.motivo], [400, "corpo_invalido"]);
});

await t("11 LGPD: o log so tem a acao, o status, o tempo e contadores - nunca o corpo (trechos de pagina, segredo) nem a resposta do banco", async () => {
  makeDb({ rpc: { ob_cx_site_apply: () => ({ data: { status: "feito", eco: SENT, chamadas: 1 } }) } });
  await run({ action: "apply", job_id: J, claim_id: C, resultado: { desfecho: "concluido", decisao: { trecho: SENT } }, custo: [] });
  await run({ action: "claim", worker_id: W, round_id: R }, { "x-cx-site-local": "b".repeat(64) });
  const tudo = logs.join("\n");
  ok(logs.length === 2, "um log por pedido: " + logs.length);
  ok(!tudo.includes(SENT) && !tudo.includes(SEGREDO) && !tudo.includes("b".repeat(64)), "vazou: " + tudo);
  for (const l of logs) {
    const o = JSON.parse(l.slice("ob-cx-site-local: ".length));
    ok(Object.keys(o).every((k) => ["action", "status", "ms", "entregues", "chamadas", "prompts", "ofertas", "apagados"].includes(k)), "chave de log: " + Object.keys(o));
  }
});

await t("12 o STUB da nuvem desligada (edge-functions/ob-cx-site/stub-410.ts, a 9.8): qualquer metodo, com ou sem segredo, com qualquer corpo = 410 'desligada'; o arquivo nao le ambiente, nao abre banco, nao chama rede e nao le o corpo", async () => {
  const src = readFileSync(process.env.OB_CX_SITE_STUB_SRC ?? join(HERE, "edge-functions", "ob-cx-site", "stub-410.ts"), "utf8");
  const codigo = src.split("\n").filter((l) => !l.trimStart().startsWith("//")).join("\n");
  ok(!/Deno\.env|createClient|fetch\(|import |vault|\.json\(\)|\.text\(\)/.test(codigo), "o stub faz mais do que responder");
  let h = null;
  const antes = globalThis.Deno.serve;
  globalThis.Deno.serve = (fn) => { h = fn; };
  const arq = join(mkdtempSync(join(tmpdir(), "cx-site-stub-")), "stub.ts");
  writeFileSync(arq, src);
  try { await import(pathToFileURL(arq).href); } finally { globalThis.Deno.serve = antes; }
  ok(typeof h === "function", "o stub nao registrou o handler");
  for (const [metodo, cab, corpo] of [["POST", { "x-li-secret": "qualquer" }, '{"action":"poll"}'], ["POST", {}, '{"action":"poll","purga":true}'],
    ["GET", {}, null], ["POST", { "x-li-secret": "x" }, "{nao e json"], ["OPTIONS", {}, null]]) {
    const r = await h(new Request("https://example.supabase.co/functions/v1/ob-cx-site", { method: metodo, headers: cab, body: corpo }));
    eq([r.status, await r.json()], [410, { ok: false, erro: "desligada", motivo: "a leitura do site saiu da nuvem: quem le e o leitor local (ob-cx-site-local)" }], metodo);
  }
});

console.log(`\n${pass} de ${pass + fails.length} ok`);
if (fails.length) { console.log("FALHAS:\n" + fails.join("\n")); process.exit(1); }
