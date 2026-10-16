// =============================================================================
// 008_ob_cx_list.unit.test.mjs - suite da edge ob-cx-list (tarefa 2.0 de prd-campanha-conexoes)
//
// COMO ISSO RODA SEM DENO (mesmo harness de ../engajamento/ob-eng-scan-posts.unit.test.mjs):
// o PROPRIO edge-functions/ob-cx-list/index.ts e carregado no Node 24 (type-stripping nativo):
//   1. o unico import remoto (esm.sh) vira um stub local;
//   2. um global `Deno` (env + serve no-op) e injetado antes do import;
//   3. `fetch` (Unipile) e o cliente supabase-js sao falsos, com um "banco" em memoria que imita
//      a idempotencia das RPCs da 007 (a regra de verdade e provada na suite de banco 007).
// O que roda e o codigo de producao, linha por linha. Sem rede.
//
// Rodar:  node 008_ob_cx_list.unit.test.mjs
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
// OB_CX_LIST_SRC: rodar a mesma suite contra um mutante (prova de que ela pega o defeito).
const SRC = process.env.OB_CX_LIST_SRC ?? join(HERE, "edge-functions", "ob-cx-list", "index.ts");

// ── 1. Deno global ------------------------------------------------------------
const ENV_PADRAO = {
  UNIPILE_DSN: "api50.unipile.com:18017",
  UNIPILE_API_KEY: "k-unipile",
  LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
};
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

// ── 2. carregar a edge --------------------------------------------------------
let clientsCriados = 0;
globalThis.__createClient = (...args) => { clientsCriados++; globalThis.__clientArgs = args; return globalThis.__sb; };
const shimmed = readFileSync(SRC, "utf8").replace(
  /^import \{ createClient \}.*$/m,
  "const createClient = globalThis.__createClient;",
);
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-list-")), "index.ts");
writeFileSync(tmp, shimmed);
const edge = await import(pathToFileURL(tmp).href);

// ── 3. mini-runner ------------------------------------------------------------
let pass = 0;
const fails = [];
const t = async (name, fn) => {
  ENV = new Map(Object.entries(ENV_PADRAO));
  clientsCriados = 0;
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };

// Os logs da edge sao capturados: tambem sao auditados (LGPD), e nao poluem o placar.
const logs = [];
for (const k of ["log", "warn", "error"]) {
  const orig = console[k];
  console[k] = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-list:") ? logs.push(a.join(" ")) : orig(...a));
}

// ── 4. banco falso: imita a 007 (normaliza, idempotente, nao reabre) ----------
const ROUND = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const ACC = "WFlzk3F2QFi2V9_nfDJyLA";
const norm = (p) => {
  const v = String(p ?? "").replace(/^ +| +$/g, "").toLowerCase();
  return /^[^/\s?#]+$/.test(v) && v.length <= 200 ? v : null;
};
function makeDb({ phase = "criada", round = true, roundError = null, rpcErrors = {} } = {}) {
  const db = { network: new Map(), items: new Map(), events: [], phase, calls: [] };
  const sb = {
    from(table) {
      const api = {
        select() { return api; },
        eq() { return api; },
        maybeSingle: async () => {
          if (roundError) return { data: null, error: roundError };
          return { data: round ? { id: ROUND, unipile_account_id: ACC, phase: db.phase } : null, error: null };
        },
      };
      if (table !== "ob_cx_rounds") throw new Error("edge leu tabela inesperada: " + table);
      return api;
    },
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args) });
      const err = typeof rpcErrors[name] === "function" ? rpcErrors[name](db) : rpcErrors[name];
      if (err) return { data: null, error: err };
      if (name === "ob_cx_network_apply") {
        const vistos = new Map();
        let sem = 0;
        for (const it of args.p_items) {
          const pid = norm(it.public_identifier);
          if (!pid) sem++; else vistos.set(pid, it);
        }
        let novosRede = 0, atual = 0, novosItem = 0;
        for (const [pid, it] of vistos) {
          if (db.network.has(pid)) atual++; else novosRede++;
          if (!db.items.has(pid)) novosItem++;
          if (!args.p_dry_run) {
            db.network.set(pid, { ...db.network.get(pid), ...it });
            if (!db.items.has(pid)) db.items.set(pid, { status: "listado" });
          }
        }
        return { data: { recebidos: args.p_items.length, validos: vistos.size, sem_identificador: sem,
          repetidos: args.p_items.length - sem - vistos.size, data_invalida: 0,
          novos_na_rede: novosRede, atualizados_na_rede: atual, novos_na_rodada: novosItem }, error: null };
      }
      if (name === "ob_cx_list_finish") {
        const ids = [...new Set(args.p_identifiers.map(norm).filter(Boolean))];
        if (ids.length === 0) return { data: null, error: { code: "22023", message: "rede_vazia: sem conexao" } };
        const faltaRede = ids.filter((p) => !db.network.has(p)).length;
        const faltaRodada = ids.filter((p) => !db.items.has(p)).length;
        if (!args.p_dry_run && (faltaRede || faltaRodada)) {
          return { data: null, error: { code: "22023", message: "contagem_divergente: relistar" } };
        }
        const anterior = db.phase;
        if (!args.p_dry_run) { db.phase = "listada"; db.events.push({ type: "rede_listada", data: args.p_contadores }); }
        return { data: { fase_anterior: anterior, fase: args.p_dry_run ? anterior : "listada", itens: ids.length,
          faltam_na_rede: faltaRede, faltam_na_rodada: faltaRodada, fora_desta_listagem: 0,
          relistagem: anterior === "listada" }, error: null };
      }
      if (name === "ob_cx_list_fail") {
        db.events.push({ type: "listagem_falhou", motivo: args.p_motivo, data: args.p_detalhe });
        return { data: { motivo: args.p_motivo }, error: null };
      }
      throw new Error("rpc inesperada: " + name);
    },
  };
  globalThis.__sb = sb;
  return db;
}

// ── 5. Unipile falsa ----------------------------------------------------------
// pages: { "<cursor ou ''>": resposta } ; resposta = {items, cursor} | {__status, body} | Error | "json"
function makeUnipile(pages, { account = { status: 200, body: { object: "Account", sources: [{ id: "x", status: "OK" }] } } } = {}) {
  const seen = { urls: [], relations: [], accounts: 0 };
  globalThis.fetch = async (url, init) => {
    const u = new URL(String(url));
    seen.urls.push(u.pathname);
    if (init?.headers?.["X-API-KEY"] !== "k-unipile") throw new Error("fetch sem X-API-KEY");
    if (u.pathname === "/api/v1/users/relations") {
      const cur = u.searchParams.get("cursor") ?? "";
      seen.relations.push({ cursor: cur, limit: u.searchParams.get("limit"), account: u.searchParams.get("account_id") });
      const p = typeof pages === "function" ? pages(cur, seen.relations.length) : pages[cur];
      if (p instanceof Error) throw p;
      if (p === "json") return new Response("<html>oops", { status: 200 });
      if (p === undefined) throw new Error("teste: pagina nao prevista para cursor " + cur);
      if (p.__status) return new Response(JSON.stringify(p.body ?? {}), { status: p.__status });
      return new Response(JSON.stringify({ object: "UserRelationsList", ...p }), { status: 200 });
    }
    if (u.pathname.startsWith("/api/v1/accounts/")) {
      seen.accounts++;
      if (account instanceof Error) throw account;
      return new Response(JSON.stringify(account.body ?? {}), { status: account.status });
    }
    throw new Error("edge chamou rota fora da fronteira: " + u.pathname);
  };
  return seen;
}

const pessoa = (pid, extra = {}) => ({
  object: "UserRelation", first_name: "Nome-" + pid, last_name: "Sobrenome", headline: "Headline " + pid,
  public_identifier: pid, public_profile_url: "https://www.linkedin.com/in/" + pid, created_at: 1700000000000,
  member_id: "ACoA" + pid, member_urn: "urn:li:member:" + pid, connection_urn: "urn:li:fsd_connection:" + pid,
  profile_picture_url: "https://media.licdn.com/" + pid + ".jpg", ...extra,
});
// 3 paginas MENORES que o limit pedido (500), com cursor: tem de seguir pelo cursor, nunca parar pelo tamanho.
const TRES_PAGINAS = {
  "": { items: [pessoa("ana"), pessoa("bruno"), pessoa("carla")], cursor: "c1" },
  c1: { items: [pessoa("davi"), pessoa("eva")], cursor: "c2" },
  c2: { items: [pessoa("fabio")], cursor: null },
};

const call = (body, headers = { "x-li-secret": "s3cr3t" }, method = "POST") =>
  edge.handler(new Request("https://x/functions/v1/ob-cx-list", {
    method, headers: { "Content-Type": "application/json", ...headers },
    body: method === "POST" ? (typeof body === "string" ? body : JSON.stringify(body)) : undefined,
  }));
const run = async (body, headers) => {
  const r = await call(body, headers);
  return { status: r.status, body: await r.json() };
};
const LIST = { action: "list", round_id: ROUND, dry_run: false };
const DENTRO_DA_FRONTEIRA = /^\/api\/v1\/(users\/relations|accounts\/[^/]+)$/;

// ── 6. testes -----------------------------------------------------------------
console.log("ob-cx-list");

await t("01 sem header: 401 SEM tocar banco nem Unipile", async () => {
  makeDb(); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST, {});
  eq(r.status, 401); eq(r.body.motivo, "nao_autorizado");
  eq(u.urls.length, 0, "chamadas a Unipile"); eq(clientsCriados, 0, "cliente do banco criado");
});

await t("02 segredo errado: 401 SEM chamada externa", async () => {
  makeDb(); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST, { "x-li-secret": "errado" });
  eq(r.status, 401); eq(u.urls.length, 0); eq(clientsCriados, 0);
});

await t("03 LI_PUSH_SECRET ausente: secret_ausente (configuracao), fechado, sem chamada", async () => {
  ENV.delete("LI_PUSH_SECRET");
  makeDb(); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST, { "x-li-secret": "" });
  eq(r.status, 500); eq(r.body.motivo, "secret_ausente"); eq(r.body.natureza, "configuracao");
  eq(r.body.detalhe.segredo, "LI_PUSH_SECRET"); eq(u.urls.length, 0); eq(clientsCriados, 0);
});

await t("04 UNIPILE_API_KEY / UNIPILE_DSN ausentes: secret_ausente nomeando o segredo, sem chamada", async () => {
  for (const nome of ["UNIPILE_API_KEY", "UNIPILE_DSN"]) {
    ENV = new Map(Object.entries(ENV_PADRAO)); ENV.delete(nome);
    makeDb(); const u = makeUnipile(TRES_PAGINAS);
    const r = await run(LIST);
    eq(r.status, 500, nome); eq(r.body.motivo, "secret_ausente"); eq(r.body.detalhe.segredo, nome); eq(u.urls.length, 0);
  }
});

await t("05 rodada inexistente: 404 SEM chamada ao provedor", async () => {
  makeDb({ round: false }); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST);
  eq(r.status, 404); eq(r.body.motivo, "rodada_inexistente"); eq(u.urls.length, 0);
});

await t("06 rodada fora de criada/listada: fase_invalida 409, sem chamada", async () => {
  makeDb({ phase: "enriquecendo" }); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST);
  eq(r.status, 409); eq(r.body.motivo, "fase_invalida"); eq(r.body.detalhe.fase, "enriquecendo"); eq(u.urls.length, 0);
});

await t("07 corpo, acao, round_id e dry_run invalidos: 400 nomeado, sem chamada", async () => {
  makeDb(); const u = makeUnipile(TRES_PAGINAS);
  eq((await run("nao e json")).body.motivo, "corpo_invalido");
  eq((await run({ action: "profile", round_id: ROUND })).body.motivo, "acao_invalida");
  eq((await run({ action: "list", round_id: "123" })).body.motivo, "round_id_invalido");
  const r = await run({ action: "list", round_id: ROUND, dry_run: "false" });
  eq(r.status, 400); eq(r.body.motivo, "dry_run_invalido");
  eq(u.urls.length, 0);
  eq((await call(null, { "x-li-secret": "s3cr3t" }, "GET")).status, 405);
});

await t("08 erro do banco ao ler a rodada: sem SQLSTATE = db_indisponivel (transitorio), sem chamada", async () => {
  makeDb({ roundError: { message: "fetch failed" } }); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST);
  eq(r.status, 503); eq(r.body.motivo, "db_indisponivel"); eq(r.body.natureza, "transitorio"); eq(u.urls.length, 0);
});

await t("09 pagina pelo CURSOR ate null, mesmo com paginas menores que o limit pedido", async () => {
  const db = makeDb(); const u = makeUnipile(TRES_PAGINAS);
  const r = await run(LIST);
  eq(r.status, 200); eq(r.body.ok, true);
  eq(u.relations.map((x) => x.cursor), ["", "c1", "c2"], "cursores na ordem");
  ok(u.relations.every((x) => x.limit === "500" && x.account === ACC), "limit 500 e a conta da rodada em toda pagina");
  eq([r.body.paginas, r.body.itens, r.body.novos, r.body.cursor_esgotado], [3, 6, 6, true]);
  eq(r.body.fase, "listada"); eq(db.phase, "listada");
  eq(db.calls.filter((c) => c.name === "ob_cx_network_apply").length, 3, "uma gravacao por pagina");
  const fin = db.calls.filter((c) => c.name === "ob_cx_list_finish");
  eq(fin.length, 1); eq(fin[0].args.p_identifiers.sort(), ["ana", "bruno", "carla", "davi", "eva", "fabio"]);
  eq(fin[0].args.p_paginas, 3); eq(fin[0].args.p_dry_run, false); eq(fin[0].args.p_actor, "ob-cx-list");
});

await t("10 mapeia SO os campos que a lista devolve (sem foto, sem `object`, sem objeto aninhado)", async () => {
  const db = makeDb();
  makeUnipile({ "": { items: [pessoa("ana", { company: { name: "X" }, extra: "y", headline: { nested: true } })], cursor: null } });
  await run(LIST);
  const it = db.calls.find((c) => c.name === "ob_cx_network_apply").args.p_items[0];
  eq(Object.keys(it).sort(), ["connection_urn", "created_at", "first_name", "last_name", "member_id", "member_urn",
                              "public_identifier", "public_profile_url"].sort());
  eq(it.created_at, 1700000000000, "created_at vai como numero (ms) para a RPC converter");
  ok(!("headline" in it), "headline objeto nao vai");
  eq([...edge.LIST_FIELDS].sort(), ["connection_urn", "created_at", "first_name", "headline", "last_name", "member_id",
                                    "member_urn", "public_identifier", "public_profile_url"]);
});

await t("11 dry_run e o PADRAO: lista, mas toda RPC vai com p_dry_run=true e a falha nao grava trilha", async () => {
  const db = makeDb(); makeUnipile(TRES_PAGINAS);
  const r = await run({ action: "list", round_id: ROUND });
  eq(r.body.dry_run, true); eq(r.body.fase, "criada"); eq(db.phase, "criada");
  ok(db.calls.every((c) => c.args.p_dry_run === true), "alguma RPC foi sem dry_run");
  eq(db.network.size, 0); eq(r.body.novos, 6, "novos do dry_run vem do finish (por pessoa distinta)");
  const db2 = makeDb(); makeUnipile({ "": { items: [], cursor: null } });
  const r2 = await run({ action: "list", round_id: ROUND });
  eq(r2.body.motivo, "rede_vazia"); eq(r2.body.trilha, "dry_run");
  eq(db2.calls.filter((c) => c.name === "ob_cx_list_fail").length, 0);
});

await t("12 lista vazia e FALHA (rede_vazia, 422), nunca 'conta sem conexoes'; finish nao e chamado", async () => {
  const db = makeDb(); makeUnipile({ "": { items: [], cursor: null } });
  const r = await run(LIST);
  eq(r.status, 422); eq(r.body.ok, false); eq(r.body.motivo, "rede_vazia"); eq(r.body.cursor_esgotado, false);
  eq(db.calls.filter((c) => c.name === "ob_cx_list_finish").length, 0); eq(db.phase, "criada");
  eq(db.events.map((e) => e.motivo), ["rede_vazia"], "a falha foi para a trilha"); eq(r.body.trilha, "gravada");
});

await t("13 401 da lista + /accounts tambem 401: chave_recusada (configuracao), NAO conta desconectada", async () => {
  makeDb();
  const u = makeUnipile({ "": { __status: 401, body: { type: "errors/invalid_api_key" } } }, { account: { status: 401, body: {} } });
  const r = await run(LIST);
  eq(r.status, 502); eq(r.body.motivo, "chave_recusada"); eq(r.body.natureza, "configuracao");
  eq(u.accounts, 1); eq(r.body.detalhe.http_accounts, 401);
});

await t("14 401 da lista + conta em CREDENTIALS: conta_desconectada, e o remedio e RECONECTAR", async () => {
  makeDb();
  makeUnipile({ "": { __status: 401, body: { type: "errors/unknown" } } },
              { account: { status: 200, body: { sources: [{ id: "s", status: "CREDENTIALS" }] } } });
  const r = await run(LIST);
  eq(r.status, 409); eq(r.body.motivo, "conta_desconectada"); eq(r.body.natureza, "conta");
  eq(r.body.detalhe.estado, "CREDENTIALS"); ok(/RECONECTAR/.test(r.body.o_que_fazer) && /Nunca criar/.test(r.body.o_que_fazer));
});

await t("15 401 'disconnected' com conta OK na Unipile: conta_desconectada pelo tipo; 404 em /accounts e motivo PROPRIO", async () => {
  makeDb();
  makeUnipile({ "": { __status: 401, body: { type: "errors/disconnected_account" } } });
  eq((await run(LIST)).body.motivo, "conta_desconectada");
  makeDb();
  makeUnipile({ "": { __status: 401, body: {} } }, { account: { status: 404, body: {} } });
  const r = await run(LIST);
  // review da 2.0 (M1): reconectar preserva o id - e a Unipile nao conhece este id. O remedio e outro.
  eq([r.body.motivo, r.body.natureza], ["conta_inexistente_na_unipile", "conta"]);
  ok(/NAO resolve/.test(r.body.o_que_fazer), "o que fazer nao pode mandar reconectar");
});

await t("16 403 com chave e conta sadias: conta_recusada (nem chave, nem reconectar)", async () => {
  makeDb();
  makeUnipile({ "": { __status: 403, body: { type: "errors/feature_not_subscribed" } } });
  const r = await run(LIST);
  eq(r.body.motivo, "conta_recusada"); eq(r.body.detalhe.tipo, "errors/feature_not_subscribed");
});

await t("17 transitorios nomeados: 429, 5xx, silencio (timeout) e rede", async () => {
  for (const [p, motivo] of [
    [{ __status: 429, body: { type: "errors/too_many_requests" } }, "http_429"],
    [{ __status: 503, body: {} }, "http_5xx"],
    [Object.assign(new Error("t"), { name: "TimeoutError" }), "unipile_sem_resposta"],
    [new TypeError("fetch failed"), "falha_de_rede"],
  ]) {
    makeDb(); const u = makeUnipile({ "": p });
    const r = await run(LIST);
    eq(r.body.motivo, motivo); eq(r.body.natureza, "transitorio", motivo); eq(r.status, 503, motivo);
    eq(u.accounts, 0, "so 401/403 consultam /accounts");
  }
});

await t("18 interrompida no meio da pagina 2: o lido fica gravado; chamar de novo termina sem perdido nem duplicado", async () => {
  const db = makeDb();
  makeUnipile({ ...TRES_PAGINAS, c1: new TypeError("connection reset") });
  const r1 = await run(LIST);
  eq(r1.body.motivo, "falha_de_rede"); eq(r1.body.paginas, 1); eq(db.phase, "criada", "a fase nao anda sem o cursor esgotar");
  eq(db.items.size, 3, "a pagina 1 ja estava gravada"); eq(db.events.at(-1).motivo, "falha_de_rede");
  const u = makeUnipile(TRES_PAGINAS);
  const r2 = await run(LIST);
  eq(u.relations[0].cursor, "", "a retomada relista do zero (o cursor nao e guardado)");
  eq([r2.body.ok, r2.body.itens, r2.body.novos, r2.body.fase], [true, 6, 3, "listada"]);
  eq(db.items.size, 6); eq(db.network.size, 6);
});

await t("19 relistar a mesma rede: contadores iguais e novos 0 na segunda", async () => {
  const db = makeDb(); makeUnipile(TRES_PAGINAS);
  const a = (await run(LIST)).body;
  makeUnipile(TRES_PAGINAS);
  const b = (await run(LIST)).body;
  eq([a.itens, a.paginas, a.novos], [6, 3, 6]);
  eq([b.itens, b.paginas, b.novos, b.novos_na_rede, b.atualizados_na_rede, b.relistagem], [6, 3, 0, 0, 6, true]);
  eq(db.items.size, 6);
});

await t("20 cursor repetido e paginas vazias seguidas: paginacao_travada (nunca laco infinito)", async () => {
  makeDb();
  makeUnipile({ "": { items: [pessoa("ana")], cursor: "c1" }, c1: { items: [pessoa("bia")], cursor: "c1" } });
  eq((await run(LIST)).body.motivo, "paginacao_travada");
  makeDb();
  const u = makeUnipile((cur, n) => ({ items: [], cursor: "v" + n }));
  const r = await run(LIST);
  eq(r.body.motivo, "paginacao_travada"); eq(u.relations.length, edge.MAX_EMPTY_PAGES);
});

await t("21 resposta sem items e corpo que nao e JSON: nomeados, nada dado como lido", async () => {
  const db = makeDb(); makeUnipile({ "": { cursor: null } });
  eq((await run(LIST)).body.motivo, "resposta_inesperada");
  makeDb(); makeUnipile({ "": "json" });
  eq((await run(LIST)).body.motivo, "json_invalido");
  eq(db.calls.filter((c) => c.name === "ob_cx_network_apply").length, 0);
});

await t("22 erro da RPC: codigo 22023 vira o motivo; SQLSTATE vira db_erro; sem codigo vira db_indisponivel", async () => {
  for (const [err, motivo, natureza] of [
    [{ code: "22023", message: "contagem_divergente: relistar" }, "contagem_divergente", "transitorio"],
    [{ code: "42883", message: "function does not exist" }, "db_erro", "configuracao"],
    [{ message: "TypeError: fetch failed" }, "db_indisponivel", "transitorio"],
    [{ code: "57014", message: "canceling statement due to statement timeout" }, "db_indisponivel", "transitorio"],
  ]) {
    makeDb({ rpcErrors: { ob_cx_network_apply: err } }); makeUnipile(TRES_PAGINAS);
    const r = await run(LIST);
    eq([r.body.motivo, r.body.natureza], [motivo, natureza], JSON.stringify(err));
  }
  makeDb({ rpcErrors: { ob_cx_list_fail: { message: "fetch failed" } } }); makeUnipile({ "": { items: [], cursor: null } });
  const r = await run(LIST);
  eq([r.body.motivo, r.body.trilha], ["rede_vazia", "nao_gravada"], "falha da trilha nao esconde o motivo original");
});

await t("23 tempo esgotado: para antes da parede da edge, com o lido gravado", async () => {
  const db = makeDb();
  const realNow = Date.now;
  let base = realNow();
  Date.now = () => base;
  makeUnipile((cur) => {
    base += edge.TIME_BUDGET_MS + 1;   // a primeira pagina demora mais que o orcamento inteiro
    return TRES_PAGINAS[cur];
  });
  try {
    const r = await run(LIST);
    eq(r.body.motivo, "tempo_esgotado"); eq(r.body.paginas, 1); eq(db.items.size, 3);
  } finally { Date.now = realNow; }
});

await t("24 FRONTEIRA: nenhuma rota de perfil em nenhum cenario; LGPD: nada de texto de perfil em erro nem log", async () => {
  const todas = [];
  for (const pages of [TRES_PAGINAS, { "": { __status: 401, body: { type: "x", detail: "Nome-ana" } } }]) {
    makeDb(); const u = makeUnipile(pages);
    const r = await run(LIST);
    todas.push(...u.urls);
    ok(!JSON.stringify(r.body).includes("Nome-") && !JSON.stringify(r.body).includes("Headline"), "texto de perfil na resposta");
  }
  ok(todas.length > 0 && todas.every((p) => DENTRO_DA_FRONTEIRA.test(p)), "rota fora da fronteira: " + todas.join(","));
  ok(!logs.some((l) => l.includes("Nome-") || l.includes("Headline ")), "texto de perfil no log");
  const src = readFileSync(SRC, "utf8");
  ok(!/\/users\/(?!relations)[^"'`]*|\/linkedin\/|\/profile/i.test(src.replace(/^\s*\/\/.*$/gm, "")),
     "o fonte cita rota de perfil");
});

// ── 6b. achados do review da 2.0 (02_task_review.md) ---------------------------
await t("25 M1: falha PASSAGEIRA do /accounts num 401 e transitoria, nunca diagnostico de conta", async () => {
  for (const [account, motivo] of [
    [{ status: 429, body: { type: "errors/too_many_requests" } }, "http_429"],
    [{ status: 503, body: {} }, "http_5xx"],
    [new TypeError("fetch failed"), "falha_de_rede"],
  ]) {
    makeDb(); makeUnipile({ "": { __status: 401, body: {} } }, { account });
    const r = await run(LIST);
    eq([r.body.motivo, r.body.natureza], [motivo, "transitorio"], JSON.stringify(account));
  }
  // 200 que nao e JSON no /accounts: nao da para afirmar nada da conta
  makeDb();
  globalThis.fetch = async (url) => {
    const u = new URL(String(url));
    if (u.pathname === "/api/v1/users/relations") return new Response("{}", { status: 401 });
    return new Response("<html>manutencao</html>", { status: 200 });
  };
  const r = await run(LIST);
  eq(r.body.motivo, "json_invalido"); eq(r.body.detalhe.diagnostico, "accounts_json_invalido");
});

await t("26 M2: corpo da lista cortado no meio e transitorio (rede ou silencio), nunca 'contrato mudou'", async () => {
  for (const [erro, motivo] of [[new TypeError("terminated"), "falha_de_rede"],
                                [Object.assign(new Error("t"), { name: "TimeoutError" }), "unipile_sem_resposta"]]) {
    makeDb();
    globalThis.fetch = async () => new Response(new ReadableStream({ start(c) { c.error(erro); } }), { status: 200 });
    const r = await run(LIST);
    eq([r.body.motivo, r.body.natureza], [motivo, "transitorio"], motivo);
  }
});

await t("27 m1: MAX_PAGES nao barra o teto do LinkedIn (30 mil = 63 paginas) - quem limita e o tempo (CX-29)", async () => {
  const db = makeDb();
  const POR_PAGINA = 480, TOTAL = 30000;
  makeUnipile((cur) => {
    const n = cur === "" ? 0 : Number(cur.slice(1));
    const items = [];
    for (let i = n; i < Math.min(n + POR_PAGINA, TOTAL); i++) items.push({ public_identifier: "p" + i, created_at: 1700000000000 });
    const prox = n + POR_PAGINA;
    return { items, cursor: prox < TOTAL ? "c" + prox : null };
  });
  const r = await run(LIST);
  eq([r.body.ok, r.body.paginas, r.body.itens, r.body.cursor_esgotado], [true, 63, 30000, true]);
  ok(edge.MAX_PAGES * POR_PAGINA >= 30000 * 1.2, "MAX_PAGES sem folga para o teto do LinkedIn");
  eq(db.items.size, 30000);
});

await t("28 m2: PGRST com a natureza certa, e recusa 22023 desconhecida nao vira 'erro de SQL'", async () => {
  for (const [err, motivo, natureza] of [
    [{ code: "PGRST202", message: "Could not find the function" }, "db_erro", "configuracao"],
    [{ code: "PGRST301", message: "JWT expired" }, "db_erro", "configuracao"],
    [{ code: "PGRST116", message: "multiple rows" }, "db_erro", "configuracao"],
    [{ code: "PGRST001", message: "could not connect" }, "db_indisponivel", "transitorio"],
    [{ code: "22023", message: "autor_obrigatorio: diga quem" }, "recusa_do_banco", "configuracao"],
  ]) {
    makeDb({ rpcErrors: { ob_cx_network_apply: err } }); makeUnipile(TRES_PAGINAS);
    const r = await run(LIST);
    eq([r.body.motivo, r.body.natureza], [motivo, natureza], JSON.stringify(err));
  }
});

await t("29 m3: o orcamento cabe na parede (pagina + /accounts + duas RPCs) e o banco tem timeout proprio", async () => {
  // pior caminho depois da ultima checagem: pagina + RPC da pagina + finish + trilha da falha
  const pior = edge.TIME_BUDGET_MS + edge.FETCH_TIMEOUT_MS + 3 * edge.DB_TIMEOUT_MS;
  ok(pior <= 150000, `pior caso ${pior} ms passa da parede de 150 s`);
  ok(edge.FETCH_TIMEOUT_MS + edge.ACCOUNTS_TIMEOUT_MS + edge.DB_TIMEOUT_MS <= edge.FETCH_TIMEOUT_MS + 3 * edge.DB_TIMEOUT_MS,
     "o caminho do 401/403 passou a ser o pior");
  makeDb(); makeUnipile(TRES_PAGINAS);
  await run(LIST);
  const opts = globalThis.__clientArgs?.[2];
  ok(typeof opts?.global?.fetch === "function", "createClient sem fetch com timeout");
  // o fetch do cliente aborta sozinho: a chamada pendurada tem de rejeitar
  const realFetch = globalThis.fetch;
  let sinal = null;
  globalThis.fetch = (u, init) => { sinal = init?.signal; return new Promise(() => {}); };
  opts.global.fetch("https://x/rest/v1/rpc/y", {});
  globalThis.fetch = realFetch;
  ok(sinal && typeof sinal.aborted === "boolean", "o fetch do cliente nao leva AbortSignal");
});

await t("31 m3: o relogio comeca ANTES da leitura da rodada (uma leitura lenta conta no orcamento)", async () => {
  const db = makeDb();
  const realNow = Date.now;
  let base = realNow();
  Date.now = () => base;
  const sb = globalThis.__sb;
  const from0 = sb.from.bind(sb);
  sb.from = (t) => { const api = from0(t); const ms = api.maybeSingle; api.maybeSingle = async () => { base += edge.TIME_BUDGET_MS + 1; return ms(); }; return api; };
  const u = makeUnipile(TRES_PAGINAS);
  try {
    const r = await run(LIST);
    eq([r.body.motivo, r.body.paginas], ["tempo_esgotado", 0]); eq(u.relations.length, 0, "nem pediu a 1a pagina");
    eq(db.items.size, 0);
  } finally { Date.now = realNow; }
});

await t("32 m2: lock_timeout (55P03) do banco e transitorio; queda_suspeita do finish chega na resposta", async () => {
  makeDb({ rpcErrors: { ob_cx_network_apply: { code: "55P03", message: "canceling statement due to lock timeout" } } });
  makeUnipile(TRES_PAGINAS);
  const r = await run(LIST);
  eq([r.body.motivo, r.body.natureza], ["db_indisponivel", "transitorio"]);
  makeDb(); makeUnipile(TRES_PAGINAS);
  ok("queda_suspeita" in (await run(LIST)).body, "resposta sem queda_suspeita");
});

await t("30 M3: a resposta tem a forma do contrato no sucesso E na falha (itens/novos sempre presentes)", async () => {
  makeDb(); makeUnipile(TRES_PAGINAS);
  const ok1 = (await run(LIST)).body;
  for (const k of ["paginas", "itens", "novos", "cursor_esgotado", "marcados_fora_da_rede", "voltaram_a_rede"]) ok(k in ok1, "sucesso sem " + k);
  makeDb(); makeUnipile({ "": { __status: 503, body: {} } });
  const f = (await run(LIST)).body;
  for (const k of ["paginas", "itens", "novos", "cursor_esgotado"]) ok(k in f, "falha sem " + k);
  eq([f.itens, f.novos, f.cursor_esgotado], [null, null, false]);
});

// ── 7. placar -----------------------------------------------------------------
console.log(`\nPLACAR 008 (edge ob-cx-list): ${pass}/${pass + fails.length} OK`);
if (fails.length) { console.log("FALHARAM: " + fails.join(" | ")); process.exit(1); }
