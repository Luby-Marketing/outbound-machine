// Harness local da unipile-push (bugfix 2026-12-21, v28: 422 errors/invalid_recipient e do LEAD;
// marca na 1a resposta, encerra na 2a SEGUIDA - decisao da dona depois do review).
// Ficha: v2/implementacoes/fase2/bugfix_unipile_push_invalid_recipient.md
//
// Uso, de dentro de v2/implementacoes/fase2:   node unipile-push.unit.test.mjs
// Contra o codigo PUBLICADO antes da correcao (v44 da plataforma), para ver o que reprova:
//   UNIPILE_PUSH_SRC=edge-functions/unipile-push/index.v44.rollback.ts node unipile-push.unit.test.mjs
// Mutantes: node unipile-push.mutantes.mjs
//
// Nao toca producao. Carrega o index.ts do espelho no Node (type stripping do Node >= 23.6), troca o
// import remoto do supabase-js por um banco falso em memoria e o fetch por uma Unipile falsa, e chama o
// handler que a edge registra no Deno.serve. Um mini ob_tick (simTick) reproduz SO as regras do ob_tick
// vivo que decidem quantas vezes a edge e chamada para um lead (md5 do prosrc conferido em 21/12:
// 066a986c...): backstop `attempts >= 6` -> error `li_max_attempts`; `network_distance` nulo -> lookup sem
// ob_enrollment_id no corpo; convite -> uma ficha do balde (ob_li_reserve_action) por disparo.
//
// Cada cenario de "fora do bugfix" roda tambem contra o rollback v44 e compara banco final + resposta:
// a correcao nao pode mudar nada fora do 422 invalid_recipient (salvo o type no rotulo `[unknown]`).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = resolve(HERE, process.env.UNIPILE_PUSH_SRC ?? join("edge-functions", "unipile-push", "index.ts"));
const OLD_SRC = join(HERE, "edge-functions", "unipile-push", "index.v44.rollback.ts");
const ENGAGE_SRC = join(HERE, "..", "engajamento", "edge-functions", "ob-li-engage", "index.ts");
const SCAN_SRC = join(HERE, "..", "engajamento", "edge-functions", "ob-eng-scan-posts", "index.ts");

// Guarda de contagem: placar que sai do que rodou esconde teste que sumiu.
const ESPERADAS = 25;

// ── 1. Deno falso e carga das edges ------------------------------------------
const ENV = new Map(Object.entries({
  UNIPILE_DSN: "api99.unipile.test:1234",
  UNIPILE_API_KEY: "k-unipile",
  LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
}));
let registered = null;
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: (h) => { registered = h; } };

const LOGS = [];
for (const level of ["info", "warn", "error", "log"]) {
  console[level] = (...args) => LOGS.push({ level, text: args.map(String).join(" ") });
}
const say = (...args) => process.stdout.write(args.join(" ") + "\n");

const readText = (path) => readFileSync(path, "utf8").replace(/\r\n?/g, "\n");
async function loadHandler(path, tag) {
  globalThis.__createClient = () => globalThis.__sb;
  const shimmed = readText(path).replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
  if (shimmed.includes("esm.sh")) throw new Error(`harness: import remoto nao foi substituido em ${tag}`);
  const tmp = join(mkdtempSync(join(tmpdir(), `${tag}-`)), "index.ts");
  writeFileSync(tmp, shimmed);
  registered = null;
  await import(pathToFileURL(tmp).href);
  if (!registered) throw new Error(`harness: ${tag} nao registrou handler no Deno.serve`);
  return registered;
}
const NEW = await loadHandler(SRC, "unipile-push");
const OLD = await loadHandler(OLD_SRC, "unipile-push-v44");

// Recorta uma funcao do fonte pelo nome, do `function nome(` ate o primeiro "\n}\n" (o `export ` de
// quem exporta fica de fora). E o mesmo recorte da asercao 107 da ob-li-engage.
function functionText(path, name) {
  const m = readText(path).match(new RegExp(`function ${name}\\([\\s\\S]*?\\n}\\n`));
  return m ? m[0] : null;
}

// ── 2. mini-runner ------------------------------------------------------------
let pass = 0;
const fails = [];
const t = async (name, fn) => {
  LOGS.length = 0;
  try { await fn(); pass++; say(`  ok   ${name}`); }
  catch (e) { fails.push(name); say(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };

// ── 3. banco falso --------------------------------------------------------------
// Builder encadeavel no formato do supabase-js v2: select/eq/in/maybeSingle/update/insert/upsert, e o
// `await` resolve {data, error}. `fail` injeta erro do PostgREST por "tabela:operacao".
function makeDb(seed, fail = {}) {
  const db = JSON.parse(JSON.stringify(seed));
  const calls = [];
  const from = (table) => {
    const q = { op: "select", filters: [], patch: null, rows: null, returning: false, single: false };
    const match = (r) => q.filters.every(([k, col, v]) => (k === "eq" ? r[col] === v : v.includes(r[col])));
    const exec = () => {
      calls.push({ table, op: q.op, patch: q.patch, rows: q.rows, filters: q.filters.map(([k, c, v]) => [k, c, v]) });
      const err = fail[`${table}:${q.op}`];
      if (err) return { data: null, error: { message: err } };
      const list = (db[table] ??= []);
      if (q.op === "select") {
        const out = list.filter(match).map((r) => ({ ...r }));
        return { data: q.single ? (out[0] ?? null) : out, error: null };
      }
      if (q.op === "update") {
        const hit = list.filter(match);
        hit.forEach((r) => Object.assign(r, q.patch));
        return { data: q.returning ? hit.map((r) => ({ ...r })) : null, error: null };
      }
      if (q.op === "insert") { q.rows.forEach((r) => list.push({ ...r })); return { data: null, error: null }; }
      if (q.op === "upsert") {
        const keys = q.onConflict.split(",");
        for (const row of q.rows) {
          const idx = list.findIndex((r) => keys.every((k) => r[k] === row[k]));
          if (idx >= 0) list[idx] = { ...list[idx], ...row }; else list.push({ ...row });
        }
        return { data: null, error: null };
      }
      throw new Error(`harness: op ${q.op}`);
    };
    const b = {
      select() { if (q.op === "select") return b; q.returning = true; return b; },
      update(p) { q.op = "update"; q.patch = JSON.parse(JSON.stringify(p)); return b; },
      insert(r) { q.op = "insert"; q.rows = [].concat(r); return b; },
      upsert(r, o) { q.op = "upsert"; q.rows = [].concat(r); q.onConflict = o?.onConflict; return b; },
      eq(col, v) { q.filters.push(["eq", col, v]); return b; },
      in(col, v) { q.filters.push(["in", col, v]); return b; },
      maybeSingle() { q.single = true; return b; },
      then(res, rej) { return Promise.resolve().then(exec).then(res, rej); },
    };
    return b;
  };
  const rpc = async (name, args) => { calls.push({ table: `rpc:${name}`, op: "rpc", rows: [args] }); return { data: null, error: null }; };
  return { sb: { from, rpc }, db, calls };
}

// ── 4. Unipile falsa --------------------------------------------------------------
const INVALID_RECIPIENT = { status: 422, type: "errors/invalid_recipient", title: "Recipient cannot be reached", detail: "Make sure that the recipient ID is valid and that the corresponding profile is not locked." };
const reply = (status, body) => ({ status, body });
// spec: { lookup, invite, chats } -> reply() (ou funcao n -> reply, n = numero da chamada daquela rota)
function installFetch(spec = {}) {
  const seen = [];
  globalThis.fetch = async (url, init = {}) => {
    const u = new URL(String(url));
    const method = (init.method ?? "GET").toUpperCase();
    const route = method === "GET" && /\/api\/v1\/users\/[^/]+$/.test(u.pathname) ? "lookup"
      : method === "POST" && u.pathname === "/api/v1/users/invite" ? "invite"
      : method === "POST" && u.pathname === "/api/v1/chats" ? "chats"
      : method === "POST" && u.pathname === "/api/v1/posts/reaction" ? "reaction"
      : `${method} ${u.pathname}`;
    seen.push(route);
    let r = spec[route] ?? reply(404, { message: `Cannot ${method} ${u.pathname}` });
    if (typeof r === "function") r = r(seen.filter((x) => x === route).length);
    return new Response(r.body === undefined ? "" : JSON.stringify(r.body), { status: r.status });
  };
  return seen;
}

// ── 5. fixtures (sinteticas: nenhum dado de lead real) ----------------------------
const ACC = "_t_conta_y8";
const ENR = "00000000-0000-4000-8000-00000000e001";
const LEAD = "00000000-0000-4000-8000-00000000d001";
const CAMP = "00000000-0000-4000-8000-00000000c001";
const STEP = "00000000-0000-4000-8000-00000000a001";
const OUTBOX = "00000000-0000-4000-8000-00000000b001";
const URL_LEAD = "https://www.linkedin.com/in/lead-sintetico-x9";
const PID = "ACoAASINTETICOSINTETICOSINTETICO1";

function seed({ outbox = {}, enrollment = {}, withEnrollment = true } = {}) {
  return {
    li_outbox: [{
      id: OUTBOX, unipile_account_id: ACC, linkedin_url: URL_LEAD, provider_id: null, public_identifier: null,
      network_distance: null, attempts: 0, error_reason: null, status: "li_queued", current_step: 1,
      connection_sent_at: null, prompt_inputs: {}, ob_enrollment_id: withEnrollment ? ENR : null, ...outbox,
    }],
    ob_enrollments: withEnrollment ? [{
      id: ENR, lead_id: LEAD, campaign_id: CAMP, status: "active", error_reason: null, error_at: null,
      next_run_at: "2026-12-16T14:05:00.000Z", current_step_id: STEP, ...enrollment,
    }] : [],
    li_outbox_steps: [], ob_activities: [], li_senders: [{ unipile_account_id: ACC, feature: "sales_navigator" }],
  };
}

async function call(handler, sb, body) {
  globalThis.__sb = sb;
  const res = await handler(new Request("https://x.test/functions/v1/unipile-push", {
    method: "POST", headers: { "content-type": "application/json", "x-li-secret": "s3cr3t" }, body: JSON.stringify(body),
  }));
  return { status: res.status, json: await res.json() };
}
const lookupBody = () => ({ action: "lookup", outbox_id: OUTBOX });                         // o ob_tick manda so isso
const inviteBody = () => ({ action: "invite", outbox_id: OUTBOX, step_no: 2, ob_enrollment_id: ENR, ob_step_id: STEP, lead_id: LEAD });
const messageBody = (inmail = false) => ({ action: "message", outbox_id: OUTBOX, step_no: 3, ob_enrollment_id: ENR, ob_step_id: STEP, lead_id: LEAD, text: "oi", inmail });

// Mini ob_tick (so as regras que decidem quantas chamadas um lead recebe; ver cabecalho).
async function simTick(handler, env, maxPasses = 20) {
  let fichas = 0;
  for (let pass = 0; pass < maxPasses; pass++) {
    const e = env.db.ob_enrollments[0];
    const lo = env.db.li_outbox[0];
    if (e.status !== "active") return { fichas, passes: pass, fim: e.status };
    if ((lo.attempts ?? 0) >= 6) {
      Object.assign(e, { status: "error", error_reason: "li_max_attempts", next_run_at: null });
      env.db.ob_activities.push({ enrollment_id: e.id, event_type: "enrollment_error", origem: "backstop" });
      return { fichas, passes: pass, fim: "backstop" };
    }
    if (lo.network_distance == null) { await call(handler, env.sb, lookupBody()); continue; }
    fichas++;
    await call(handler, env.sb, inviteBody());
    if (lo.connection_sent_at || env.db.li_outbox[0].connection_sent_at) return { fichas, passes: pass + 1, fim: "convite_enviado" };
  }
  return { fichas, passes: maxPasses, fim: "nao_parou" };
}

const enr = (env) => env.db.ob_enrollments[0];
const lo = (env) => env.db.li_outbox[0];
const acts = (env) => env.db.ob_activities;

// =============================================================================
say("\nclassificacao");

await t("01 classifyLeadFailure da unipile-push e COPIA BYTE A BYTE do da ob-li-engage (#188)", async () => {
  const mine = functionText(SRC, "classifyLeadFailure");
  ok(mine, "classifyLeadFailure ausente na unipile-push");
  eq(mine, functionText(ENGAGE_SRC, "classifyLeadFailure"));
});

await t("02 classifyLiError continua identico nas tres edges (o bugfix nao o tocou; #125, asercao 107)", async () => {
  const push = functionText(SRC, "classifyLiError");
  ok(push, "classifyLiError ausente");
  eq(push, functionText(ENGAGE_SRC, "classifyLiError"), "ob-li-engage");
  eq(push, functionText(SCAN_SRC, "classifyLiError"), "ob-eng-scan-posts");
  eq(push, functionText(OLD_SRC, "classifyLiError"), "publicado v44");
});

await t("03 diagnostico: o [unknown] leva o type da Unipile, limpo (so [a-z0-9_/.-]) e cortado em 60; sem type fica [unknown]", async () => {
  const cases = [
    [{ type: "errors/nunca_visto" }, "lookup 422 [unknown:errors/nunca_visto]"],
    [{ type: "Errors/Tipo Com Espaco<x>" }, "lookup 422 [unknown:errors/tipocomespacox]"],
    [{ type: "errors/" + "z".repeat(100) }, `lookup 422 [unknown:${("errors/" + "z".repeat(100)).slice(0, 60)}]`],
    [{ title: "sem type" }, "lookup 422 [unknown]"],
    [null, "lookup 422 [unknown]"],
  ];
  for (const [body, expected] of cases) {
    const env = makeDb(seed());
    installFetch({ lookup: reply(422, body) });
    await call(NEW, env.sb, lookupBody());
    eq(lo(env).error_reason, expected, JSON.stringify(body));
  }
});

// =============================================================================
say("\n422 invalid_recipient: marca na 1a, encerra na 2a SEGUIDA");

const MARK_LOOKUP = "lookup 422 [invalid_recipient]";

await t("04 lookup, 1a ocorrencia: NAO encerra; caminho de hoje (attempts+1) com a marca [invalid_recipient]", async () => {
  const env = makeDb(seed());
  const seen = installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  const r = await call(NEW, env.sb, lookupBody());
  eq([r.status, r.json.ok, r.json.status, seen], [200, false, 422, ["lookup"]]);
  eq([lo(env).attempts, lo(env).error_reason], [1, MARK_LOOKUP]);
  eq([enr(env).status, enr(env).error_reason, enr(env).next_run_at], ["active", null, "2026-12-16T14:05:00.000Z"]);
  eq(acts(env).length, 0);
  eq(lo(env).prompt_inputs, {}, "o corpo do erro nao vai para prompt_inputs.person (v27)");
});

await t("05 lookup, 2a SEGUIDA (a ficha ja tem a marca): ficha attempts=6, matricula error com motivo proprio e um enrollment_error", async () => {
  const env = makeDb(seed({ outbox: { attempts: 1, error_reason: MARK_LOOKUP } }));
  installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, lookupBody());
  eq([lo(env).attempts, lo(env).error_reason, lo(env).locked_at], [6, MARK_LOOKUP, null]);
  eq([enr(env).status, enr(env).error_reason, enr(env).next_run_at], ["error", "li_lookup_422_profile_unreachable", null]);
  ok(enr(env).error_at, "error_at gravado");
  eq(acts(env).length, 1);
  const a = acts(env)[0];
  eq([a.enrollment_id, a.lead_id, a.campaign_id, a.step_id, a.channel, a.event_type],
     [ENR, LEAD, CAMP, STEP, "linkedin", "enrollment_error"], "a matricula vem da FICHA (o lookup nao traz ob_enrollment_id)");
  eq(a.payload, { action: "lookup", ok: false, account: ACC, motivo: "li_lookup_422_profile_unreachable", http: 422, type: "errors/invalid_recipient" });
});

await t("06 ciclo do ob_tick com lookup invalid_recipient: 2 chamadas a Unipile (eram 6), 0 fichas, sem li_max_attempts", async () => {
  const env = makeDb(seed());
  const seen = installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  const s = await simTick(NEW, env);
  eq([seen.length, s.fichas, s.fim], [2, 0, "error"]);
  eq(enr(env).error_reason, "li_lookup_422_profile_unreachable");
  eq(acts(env).filter((a) => a.origem === "backstop").length, 0, "o backstop nao chegou a rodar");
});

await t("07 convite (POST) invalid_recipient: 2 POSTs e 2 fichas (eram 6); o encerramento grava UM enrollment_error so (review m1)", async () => {
  const env = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_2" } }));
  const seen = installFetch({ invite: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, inviteBody());
  eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [1, "invite 422 [invalid_recipient]", "active"], "1a");
  const antes = acts(env).length;
  const s = await simTick(NEW, env);
  eq([seen, s.fichas + 1, s.fim], [["invite", "invite"], 2, "error"]);
  eq([lo(env).attempts, enr(env).error_reason], [6, "li_invite_422_profile_unreachable"]);
  eq(env.db.li_outbox_steps[0].status, "failed");
  const doEncerramento = acts(env).slice(antes);
  eq(doEncerramento.map((a) => [a.event_type, a.step_id, a.payload?.motivo ?? null]),
     [["enrollment_error", STEP, "li_invite_422_profile_unreachable"]]);
});

await t("08 mensagem e inmail: 1a marca, 2a encerra com li_message_/li_inmail_422_profile_unreachable", async () => {
  for (const [inmail, kind] of [[false, "message"], [true, "inmail"]]) {
    const env = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_1" } }));
    const seen = installFetch({ chats: reply(422, INVALID_RECIPIENT) });
    await call(NEW, env.sb, messageBody(inmail));
    eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [1, `${kind} 422 [invalid_recipient]`, "active"], `${kind} 1a`);
    const antes = acts(env).length;
    await call(NEW, env.sb, messageBody(inmail));
    eq(seen, ["chats", "chats"], kind);
    eq([lo(env).attempts, enr(env).status, enr(env).error_reason], [6, "error", `li_${kind}_422_profile_unreachable`], `${kind} 2a`);
    eq(acts(env).slice(antes).length, 1, `${kind}: um evento so no encerramento`);
  }
});

await t("09 um SUCESSO entre as duas zera a contagem (lookup ok apaga a marca; convite seguinte e 1a de novo); sucesso nao mexe em outro motivo", async () => {
  const env = makeDb(seed());
  let n = 0;
  installFetch({
    lookup: () => (++n === 1 ? reply(422, INVALID_RECIPIENT) : reply(200, { provider_id: PID, network_distance: "DISTANCE_2", public_identifier: "x" })),
    invite: reply(422, INVALID_RECIPIENT),
  });
  await call(NEW, env.sb, lookupBody());
  eq(lo(env).error_reason, MARK_LOOKUP);
  await call(NEW, env.sb, lookupBody());
  eq([lo(env).error_reason, lo(env).network_distance], [null, "DISTANCE_2"], "o sucesso apagou a marca");
  await call(NEW, env.sb, inviteBody());
  eq([lo(env).error_reason, enr(env).status], ["invite 422 [invalid_recipient]", "active"], "1a de novo, nao encerra");
  await call(NEW, env.sb, inviteBody());
  eq([enr(env).status, enr(env).error_reason], ["error", "li_invite_422_profile_unreachable"]);
  // mensagem que sai apaga a marca
  const env2 = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_1", attempts: 1, error_reason: "message 422 [invalid_recipient]" } }));
  installFetch({ chats: reply(201, { chat_id: "c1", message_id: "m1" }) });
  await call(NEW, env2.sb, messageBody());
  eq(lo(env2).error_reason, null, "mensagem enviada apaga a marca");
  // convite que sai apaga a marca
  const env3 = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_2", attempts: 1, error_reason: "invite 422 [invalid_recipient]" } }));
  installFetch({ invite: reply(201, { invitation_id: "inv-1" }) });
  await call(NEW, env3.sb, inviteBody());
  eq(lo(env3).error_reason, null, "convite enviado apaga a marca");
  // e o sucesso NAO apaga um motivo que nao e a marca (= v44)
  const env4 = makeDb(seed({ outbox: { attempts: 1, error_reason: "lookup 429 [transient]" } }));
  installFetch({ lookup: reply(200, { provider_id: PID, network_distance: "DISTANCE_2" }) });
  await call(NEW, env4.sb, lookupBody());
  eq(lo(env4).error_reason, "lookup 429 [transient]");
});

await t("10 1a depois de OUTRO erro nao encerra (inclusive o [unknown:errors/invalid_recipient] de um 400)", async () => {
  for (const prev of ["lookup 429 [transient]", "lookup 400 [unknown:errors/invalid_recipient]", "lookup 422 [unknown]", "Error: boom"]) {
    const env = makeDb(seed({ outbox: { attempts: 1, error_reason: prev } }));
    installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
    await call(NEW, env.sb, lookupBody());
    eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [2, MARK_LOOKUP, "active"], prev);
  }
});

await t("11 matricula que ja saiu (respondeu) NAO e sobrescrita nem ganha atividade; a ficha trava assim mesmo", async () => {
  const env = makeDb(seed({ outbox: { attempts: 1, error_reason: MARK_LOOKUP }, enrollment: { status: "replied", next_run_at: null } }));
  installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, lookupBody());
  eq([enr(env).status, enr(env).error_reason], ["replied", null]);
  eq(acts(env).length, 0);
  eq(lo(env).attempts, 6);
});

await t("12 matricula em waiting (gate de aceite da mensagem) tambem encerra na 2a", async () => {
  const env = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_1", attempts: 1, error_reason: "message 422 [invalid_recipient]" }, enrollment: { status: "waiting" } }));
  installFetch({ chats: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, messageBody());
  eq([enr(env).status, enr(env).error_reason], ["error", "li_message_422_profile_unreachable"]);
});

await t("13 falha do PostgREST ao encerrar a matricula: loga so ids, ficha com attempts=6 e o backstop encerra sem nova chamada", async () => {
  const env = makeDb(seed({ outbox: { attempts: 1, error_reason: MARK_LOOKUP } }), { "ob_enrollments:update": "boom" });
  const seen = installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  const s = await simTick(NEW, env);
  eq([seen.length, s.fim], [1, "backstop"], "sem 2a chamada; o backstop do ob_tick fecha");
  eq(acts(env).filter((a) => a.event_type === "enrollment_error" && a.payload).length, 0);
  const err = LOGS.filter((l) => l.level === "error").map((l) => l.text).join("\n");
  ok(err.includes(ENR) && err.includes("boom"), `log com o id e o erro: ${err}`);
  ok(!err.includes(URL_LEAD) && !err.includes("lead-sintetico"), "LGPD: o log nao leva a URL do lead");
});

await t("14 falha ao gravar a atividade: a matricula fica encerrada, o erro vai ao log e o convite cai no evento generico (um so)", async () => {
  const env = makeDb(seed({ outbox: { attempts: 1, error_reason: MARK_LOOKUP } }), { "ob_activities:insert": "boom-act" });
  installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, lookupBody());
  eq(enr(env).status, "error");
  ok(LOGS.some((l) => l.level === "error" && l.text.includes("boom-act") && l.text.includes(ENR)));
  const env2 = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_2", attempts: 1, error_reason: "invite 422 [invalid_recipient]" } }), { "ob_activities:insert": "boom-act" });
  installFetch({ invite: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env2.sb, inviteBody());
  eq(env2.calls.filter((c) => c.table === "ob_activities" && c.op === "insert").length, 2, "o do encerramento falhou; o generico do logOb tenta");
});

await t("15 ficha sem matricula (pipeline li_* antigo): na 2a so a ficha trava, nada em ob_enrollments", async () => {
  const env = makeDb(seed({ withEnrollment: false, outbox: { attempts: 1, error_reason: MARK_LOOKUP } }));
  installFetch({ lookup: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, lookupBody());
  eq([lo(env).attempts, lo(env).error_reason], [6, MARK_LOOKUP]);
  eq(env.calls.filter((c) => c.table === "ob_enrollments").length, 0);
});

await t("16 LGPD: nenhuma linha de log com URL, provider_id ou corpo da Unipile nas duas respostas do convite", async () => {
  const env = makeDb(seed({ outbox: { provider_id: PID, network_distance: "DISTANCE_2" } }));
  installFetch({ invite: reply(422, INVALID_RECIPIENT) });
  await call(NEW, env.sb, inviteBody());
  await call(NEW, env.sb, inviteBody());
  eq(enr(env).status, "error");
  eq(LOGS.length, 0, JSON.stringify(LOGS));
});

// =============================================================================
say("\nfora do bugfix: comportamento de hoje (e igual ao publicado v44, salvo o type no [unknown])");

// Roda o mesmo cenario no codigo novo e no rollback e compara banco final (sem relogio) + resposta.
// O `[unknown:<type>]` da v28 e normalizado para `[unknown]` antes de comparar - o teste do proprio
// cenario confere o type explicitamente.
async function parity(name, seedOpts, body, spec, check) {
  const out = [];
  for (const h of [NEW, OLD]) {
    const env = makeDb(seed(seedOpts));
    const seen = installFetch(spec);
    const r = await call(h, env.sb, body);
    if (h === NEW) check?.(env, r, seen);
    const scrub = (v) => JSON.parse(JSON.stringify(v, (k, x) => (/(_at|^error_at)$/.test(k) && x ? "<ts>" : x))
      .replace(/\[unknown:[^\]"]*\]/g, "[unknown]"));
    out.push({ db: scrub(env.db), r, seen });
  }
  eq(out[0], out[1], `${name}: novo difere do publicado`);
}

await t("17 lookup 422 de OUTRO type (inclusive parecido): attempts+1, [unknown:<type>], matricula intocada (= v44)", async () => {
  for (const type of ["errors/nunca_visto", "errors/recipient_blocked_x"]) {
    await parity(`422 ${type}`, {}, lookupBody(), { lookup: reply(422, { type }) }, (env) => {
      eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [1, `lookup 422 [unknown:${type}]`, "active"], type);
    });
  }
});

await t("18 o mesmo type com status 400 nao e do lead: [unknown:errors/invalid_recipient], sem marca (= v44)", async () => {
  await parity("400 invalid_recipient", {}, lookupBody(), { lookup: reply(400, { type: "errors/invalid_recipient" }) }, (env) => {
    eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [1, "lookup 400 [unknown:errors/invalid_recipient]", "active"]);
  });
});

await t("19 422 de outro type no ciclo do ob_tick: 6 lookups e li_max_attempts, como hoje", async () => {
  const env = makeDb(seed());
  const seen = installFetch({ lookup: reply(422, { type: "errors/nunca_visto" }) });
  const s = await simTick(NEW, env);
  eq([seen.length, s.fim, enr(env).error_reason], [6, "backstop", "li_max_attempts"]);
});

await t("20 429 no lookup: transitorio, backoff de 2h so com ob_enrollment_id no corpo (= v44)", async () => {
  await parity("429 lookup", {}, lookupBody(), { lookup: reply(429, {}) }, (env) => {
    eq([lo(env).attempts, lo(env).error_reason, enr(env).status, enr(env).next_run_at], [1, "lookup 429 [transient]", "active", "2026-12-16T14:05:00.000Z"]);
  });
});

await t("21 convite 503 e 429: transitorio, attempts+1 e next_run_at +2h; matricula ativa (= v44)", async () => {
  for (const [st, b] of [[503, {}], [429, { type: "errors/too_many_requests" }]]) {
    await parity(`invite ${st}`, { outbox: { provider_id: PID, network_distance: "DISTANCE_2" } }, inviteBody(), { invite: reply(st, b) }, (env) => {
      eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [1, `invite ${st} [transient]`, "active"]);
      ok(enr(env).next_run_at !== "2026-12-16T14:05:00.000Z", "next_run_at empurrado");
    });
  }
});

await t("22 convite 422 cannot_invite_attendee: permanente, attempts=6, matricula SO pelo backstop (= v44)", async () => {
  await parity("cannot_invite", { outbox: { provider_id: PID, network_distance: "DISTANCE_2" } }, inviteBody(),
    { invite: reply(422, { type: "errors/cannot_invite_attendee" }) }, (env) => {
      eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [6, "invite 422 [permanent]", "active"]);
    });
});

await t("23 lookup 200, convite 201 e mensagem 201: sucesso inalterado sem marca (= v44)", async () => {
  await parity("lookup ok", {}, lookupBody(), { lookup: reply(200, { provider_id: PID, network_distance: "DISTANCE_2", public_identifier: "x" }) });
  await parity("invite ok", { outbox: { provider_id: PID, network_distance: "DISTANCE_2" } }, inviteBody(), { invite: reply(201, { invitation_id: "inv-1" }) });
  await parity("message ok", { outbox: { provider_id: PID, network_distance: "DISTANCE_1", error_reason: "invite 503 [transient]" } }, messageBody(), { chats: reply(201, { chat_id: "c1" }) });
});

await t("24 mensagem 400 no_connection_with_recipient: permanente como hoje (= v44)", async () => {
  await parity("no_connection", { outbox: { provider_id: PID, network_distance: "DISTANCE_2" } }, messageBody(),
    { chats: reply(400, { type: "errors/no_connection_with_recipient" }) }, (env) => {
      eq([lo(env).attempts, lo(env).error_reason, enr(env).status], [6, "message 400 [permanent]", "active"]);
    });
});

await t("25 react com 422 invalid_recipient: o ledger de curtida (v1) segue igual ao v44 ([unknown], 502)", async () => {
  const s = { ...seed(), ob_eng_targets: [{ id: "tg1", routine_id: "ro1", lead_id: LEAD, status: "active", assigned_account_id: ACC }],
              ob_eng_routines: [{ id: "ro1", status: "active" }], ob_eng_actions: [] };
  const body = { action: "react", account_id: ACC, routine_id: "ro1", target_id: "tg1", lead_id: LEAD, post_id: "urn:li:activity:1" };
  const out = [];
  for (const h of [NEW, OLD]) {
    const env = makeDb(s);
    installFetch({ reaction: reply(422, INVALID_RECIPIENT) });
    const r = await call(h, env.sb, body);
    out.push([r.status, r.json.klass, env.calls.filter((c) => c.op === "rpc").map((c) => c.rows[0].p_error_reason)]);
  }
  eq(out[0], [502, "unknown", ["react 422 [unknown]"]]);
  eq(out[0], out[1]);
});

// -----------------------------------------------------------------------------
const total = pass + fails.length;
say(`\n${pass} passaram, ${fails.length} falharam (${total} de ${ESPERADAS} esperadas)`);
if (total !== ESPERADAS) say(`GUARDA: rodaram ${total}, esperadas ${ESPERADAS}`);
say(`fonte: ${SRC}`);
process.exit(fails.length || total !== ESPERADAS ? 1 : 0);
