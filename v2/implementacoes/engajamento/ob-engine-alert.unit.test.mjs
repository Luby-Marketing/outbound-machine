// =============================================================================
// Testes unitarios da edge ob-engine-alert (tarefa 8.0)
//
// COMO ISSO RODA SEM DENO
// Mesmo harness da 4.0 (ob-eng-scan-posts.unit.test.mjs): nao ha runner local de
// edge neste ambiente e o Deno nao esta instalado, entao em vez de escrever teste
// que nunca roda, o harness carrega o PROPRIO index.ts de producao dentro do
// Node 24 (type-stripping nativo de .ts):
//   1. le o fonte e troca o unico import remoto (esm.sh) por um stub local;
//   2. injeta um global `Deno` (env + serve) antes do import e CAPTURA o handler
//      que a edge passa para Deno.serve - esta edge nao exporta o handler;
//   3. mocka `fetch` (o webhook do Discord) e o cliente supabase-js.
// O que roda e o codigo de producao, linha por linha - nao uma copia. O harness
// ABORTA se a troca do import nao acontecer ou se o handler nao for capturado,
// para a suite nunca testar outra coisa por engano.
//
// UMA DIFERENCA QUE IMPORTA em relacao a suite da 4.0: esta edge chama
// createClient() no TOPO DO MODULO, uma vez. O stub entao nao pode ser o objeto
// final - tem de ser um proxy que delega para globalThis.__sb na HORA DA CHAMADA,
// senao todo teste depois do primeiro falaria com o banco falso do primeiro.
//
// Rodar:  node ob-engine-alert.unit.test.mjs
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = join(HERE, "..", "fase2", "ob-engine-alert.index.ts");

// ── 1. Deno global + captura do handler ---------------------------------------
const ENV = new Map(Object.entries({
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
  LI_PUSH_SECRET: "s3cr3t",
  OB_ENGINE_ALERT_DISCORD_WEBHOOK: "https://discord.test/webhook/eng",
}));
let HANDLER = null;
globalThis.Deno = {
  env: { get: (k) => ENV.get(k) },
  serve: (h) => { HANDLER = h; },
};

// ── 2. carregar a edge --------------------------------------------------------
// proxy com delegacao tardia (ver cabecalho)
globalThis.__createClient = () => ({
  rpc: (...a) => globalThis.__sb.rpc(...a),
  from: (...a) => globalThis.__sb.from(...a),
});
const shimmed = readFileSync(SRC, "utf8").replace(
  /^import \{ createClient \}.*$/m,
  "const createClient = globalThis.__createClient;",
);
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "eng-alert-")), "index.ts");
writeFileSync(tmp, shimmed);
await import(pathToFileURL(tmp).href);
if (typeof HANDLER !== "function") throw new Error("harness: handler nao foi capturado de Deno.serve");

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

// ── 4. fake supabase ----------------------------------------------------------
// rpcs: { nome: {data} | {error} | fn(args) }
function makeSb(rpcs = {}) {
  const calls = { rpcs: [], deletes: [] };
  const rpc = async (name, args) => {
    calls.rpcs.push({ name, args });
    const r = rpcs[name];
    if (r === undefined) return { data: null, error: { message: `rpc nao mockada: ${name}` } };
    const out = typeof r === "function" ? r(args) : r;
    return { data: out.data ?? null, error: out.error ?? null };
  };
  const from = (table) => ({
    delete() {
      const rec = { table, keys: null };
      calls.deletes.push(rec);
      return { in: async (_col, keys) => { rec.keys = keys; return { error: null }; } };
    },
  });
  return { sb: { rpc, from }, calls };
}

// ── 5. fake webhook do Discord ------------------------------------------------
// `statuses` e a sequencia de respostas por chamada (para testar o chunk de 10).
// `throwOn` e o indice (0-based) da chamada que deve LANCAR, como um fetch faz em
// falha de rede — que e como o Discord costuma cair visto de dentro de uma edge.
function makeFetch({ status = 204, statuses = null, throwOn = null } = {}) {
  const seen = { n: 0, bodies: [], urls: [], signals: [] };
  globalThis.fetch = async (url, init) => {
    const i = seen.n;
    const s = statuses ? (statuses[i] ?? statuses[statuses.length - 1]) : status;
    seen.n++;
    seen.urls.push(String(url));
    seen.bodies.push(JSON.parse(init.body));
    seen.signals.push(init.signal ?? null);
    if (throwOn === i) throw new TypeError("error sending request: connection reset");
    return { ok: s < 400, status: s, json: async () => ({}) };
  };
  return seen;
}
const embedsOf = (seen) => seen.bodies.flatMap((b) => b.embeds);

// ── 6. fixtures ---------------------------------------------------------------
const ROUTINE = "11111111-1111-1111-1111-111111111111";
const post = (body, { secret = "s3cr3t", method = "POST" } = {}) => HANDLER(
  new Request("https://x/ob-engine-alert", {
    method,
    headers: secret === null ? {} : { "Content-Type": "application/json", "x-li-secret": secret },
    ...(method === "POST" ? { body: JSON.stringify(body ?? {}) } : {}),
  }),
);
const ev = (o = {}) => ({
  log_id: o.log_id ?? 1,
  evento: o.evento ?? "activated",
  routine_id: o.routine_id ?? ROUTINE,
  alert_key: `eng_lifecycle:${o.evento ?? "activated"}:${o.routine_id ?? ROUTINE}`,
  title: o.title ?? "Rotina de engajamento ativada",
  detail: o.detail ?? 'A rotina "X" foi ativada: 10 lead(s), 1 conta(s).',
  ts: o.ts ?? "2026-09-10T12:00:00.000Z",
});
const tr = (o = {}) => ({
  transition: o.transition ?? "open",
  alert_key: o.alert_key ?? "eng_stale:" + ROUTINE,
  severity: o.severity ?? "error",
  title: o.title ?? "Rotina de engajamento parada",
  detail: o.detail ?? "X · nunca reagiu",
  notify: o.notify ?? true,
});

console.log("\n== ob-engine-alert (8.0) ==\n");

// ── A. portaria ---------------------------------------------------------------
await t("GET e recusado com 405", async () => {
  const { sb } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  const r = await post(null, { method: "GET" });
  eq(r.status, 405); eq(f.n, 0, "nao deve tocar o Discord");
});

await t("sem x-li-secret = 401 (fecha antes de qualquer RPC)", async () => {
  const { sb, calls } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}, { secret: null });
  eq(r.status, 401); eq(calls.rpcs.length, 0); eq(f.n, 0);
});

await t("x-li-secret errado = 401", async () => {
  const { sb } = makeSb(); globalThis.__sb = sb; makeFetch();
  eq((await post({}, { secret: "errado" })).status, 401);
});

await t("sem webhook configurado = 500 e nenhuma RPC", async () => {
  const { sb, calls } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  ENV.delete("OB_ENGINE_ALERT_DISCORD_WEBHOOK");
  const r = await post({});
  ENV.set("OB_ENGINE_ALERT_DISCORD_WEBHOOK", "https://discord.test/webhook/eng");
  eq(r.status, 500); eq(calls.rpcs.length, 0); eq(f.n, 0);
});

await t("webhook cai para DISCORD_WEBHOOK_URL quando o especifico falta", async () => {
  const { sb } = makeSb({ ob_engine_alert_reconcile: { data: [] }, ob_eng_lifecycle_claim: { data: [] } });
  globalThis.__sb = sb; const f = makeFetch();
  ENV.delete("OB_ENGINE_ALERT_DISCORD_WEBHOOK");
  ENV.set("DISCORD_WEBHOOK_URL", "https://discord.test/webhook/geral");
  const r = await post({});
  ENV.set("OB_ENGINE_ALERT_DISCORD_WEBHOOK", "https://discord.test/webhook/eng");
  ENV.delete("DISCORD_WEBHOOK_URL");
  eq(r.status, 200); eq(f.n, 0, "sem transicao e sem evento nao posta nada");
});

// ── B. {test:true} ------------------------------------------------------------
await t("{test:true} posta UM embed azul e nao chama RPC nenhuma", async () => {
  const { sb, calls } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ test: true });
  const b = await r.json();
  eq(r.status, 200); eq(b.test, true); eq(b.posted, true);
  eq(calls.rpcs.length, 0, "teste de canal nao mexe em estado");
  eq(f.n, 1);
  const e = embedsOf(f);
  eq(e.length, 1); eq(e[0].color, 0x3498db);
  ok(e[0].title.includes("teste"), "titulo de teste");
});

await t("{test:true} com Discord fora devolve posted:false", async () => {
  const { sb } = makeSb(); globalThis.__sb = sb; makeFetch({ status: 500 });
  const b = await (await post({ test: true })).json();
  eq(b.ok, false); eq(b.posted, false); eq(b.discord_status, 500);
});

// ── C. faixa 1 — reconcile ("caiu -> voltou") ---------------------------------
await t("ciclo do cron sem problema e sem evento: nada postado", async () => {
  const { sb, calls } = makeSb({ ob_engine_alert_reconcile: { data: [] }, ob_eng_lifecycle_claim: { data: [] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({})).json();
  eq(b.ok, true); eq(b.transitions, 0); eq(b.notified, 0);
  eq(f.n, 0, "0 linhas = saudavel, nao posta");
  eq(calls.rpcs.map((c) => c.name), ["ob_engine_alert_reconcile", "ob_eng_lifecycle_claim"]);
});

await t("transicao notify=false NAO posta (anti-spam do motor)", async () => {
  const { sb } = makeSb({
    ob_engine_alert_reconcile: { data: [tr({ alert_key: "send_error:linkedin", notify: false })] },
    ob_eng_lifecycle_claim: { data: [] },
  });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({})).json();
  eq(b.transitions, 1); eq(b.notified, 0); eq(f.n, 0);
});

await t("abertura eng_* error = embed vermelho; recuperacao = verde", async () => {
  const { sb } = makeSb({
    ob_engine_alert_reconcile: { data: [
      tr({ transition: "open",    alert_key: "eng_error:" + ROUTINE, title: "Rotina de engajamento com falhas" }),
      tr({ transition: "recover", alert_key: "eng_account_down:ACC", title: "Conta de engajamento indisponivel" }),
    ] },
    ob_eng_lifecycle_claim: { data: [] },
  });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({})).json();
  eq(b.notified, 2);
  const e = embedsOf(f);
  eq(e[0].color, 0xe74c3c); ok(e[0].title.startsWith("🔴"), "abertura de erro e vermelha");
  eq(e[1].color, 0x2ecc71); ok(e[1].title.startsWith("🟢 Recuperado"), "recuperacao e verde");
});

await t("severity warn = embed amarelo", async () => {
  const { sb } = makeSb({
    ob_engine_alert_reconcile: { data: [tr({ severity: "warn", alert_key: "sender_stuck:x" })] },
    ob_eng_lifecycle_claim: { data: [] },
  });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  eq(embedsOf(f)[0].color, 0xf1c40f);
});

await t("Discord fora: desfaz as ABERTURAS, preserva as recuperacoes, 502", async () => {
  const { sb, calls } = makeSb({
    ob_engine_alert_reconcile: { data: [
      tr({ transition: "open",    alert_key: "eng_stale:" + ROUTINE }),
      tr({ transition: "recover", alert_key: "eng_error:" + ROUTINE }),
    ] },
    ob_eng_lifecycle_claim: { data: [ev()] },
  });
  globalThis.__sb = sb; makeFetch({ status: 502 });
  const r = await post({});
  const b = await r.json();
  eq(r.status, 502); eq(b.ok, false);
  eq(b.rolled_back_open, 1);
  eq(calls.deletes[0].keys, ["eng_stale:" + ROUTINE], "so a abertura volta a fila");
  eq(b.lifecycle_skipped, "discord_indisponivel");
  ok(!calls.rpcs.some((c) => c.name === "ob_eng_lifecycle_claim"),
     "com o Discord fora, nao reivindica evento para devolver em seguida");
});

await t("erro no reconcile = 500 e nada postado", async () => {
  const { sb } = makeSb({ ob_engine_alert_reconcile: { error: { message: "boom" } } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({});
  eq(r.status, 500); eq((await r.json()).error, "boom"); eq(f.n, 0);
});

await t("mais de 10 embeds sao postados em lotes de 10", async () => {
  const many = Array.from({ length: 23 }, (_, i) => tr({ alert_key: "campaign_stale:" + i }));
  const { sb } = makeSb({ ob_engine_alert_reconcile: { data: many }, ob_eng_lifecycle_claim: { data: [] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  eq(f.n, 3, "23 embeds = 10 + 10 + 3");
  eq(f.bodies.map((b) => b.embeds.length), [10, 10, 3]);
});

// ── D. faixa 2 — ciclo de vida (one-shot) -------------------------------------
await t("{mode:'event'} posta um embed AZUL por evento e nao roda reconcile", async () => {
  const { sb, calls } = makeSb({ ob_eng_lifecycle_claim: { data: [ev({ log_id: 7 })] } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "event" });
  const b = await r.json();
  eq(r.status, 200); eq(b.ok, true); eq(b.mode, "event");
  eq(b.claimed, 1); eq(b.posted, 1);
  eq(calls.rpcs.map((c) => c.name), ["ob_eng_lifecycle_claim"],
     "modo de evento nao toca no reconcile");
  const e = embedsOf(f);
  eq(e.length, 1);
  eq(e[0].color, 0x3498db, "ciclo de vida e info/azul, nunca vermelho");
  ok(e[0].title.startsWith("▶️"), "activated usa o icone de iniciar");
  ok(e[0].description.includes("foi ativada"), "descricao vem do detail da auditoria");
  eq(e[0].footer.text, `rotina ${ROUTINE}`, "a rotina fica no rodape - e o que torna acionavel");
  eq(e[0].timestamp, "2026-09-10T12:00:00.000Z",
     "timestamp = quando o gesto ACONTECEU, nao quando o embed saiu");
});

await t("cada gesto tem seu icone (activated/paused/stopped/completed)", async () => {
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { data: [
    ev({ log_id: 1, evento: "activated" }), ev({ log_id: 2, evento: "paused" }),
    ev({ log_id: 3, evento: "stopped" }),   ev({ log_id: 4, evento: "completed" }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({ mode: "event" });
  const icons = embedsOf(f).map((e) => e.title.split(" ")[0]);
  eq(icons, ["▶️", "⏸️", "⏹️", "🏁"]);
  eq(new Set(embedsOf(f).map((e) => e.color)).size, 1, "todos azuis");
});

await t("evento desconhecido ainda posta, com icone neutro", async () => {
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { data: [ev({ evento: "algo_novo" })] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({ mode: "event" });
  ok(embedsOf(f)[0].title.startsWith("🔵"), "sem icone conhecido nao deixa de avisar");
});

await t("nada pendente: 200 sem tocar o Discord", async () => {
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { data: [] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "event" })).json();
  eq(b.ok, true); eq(b.claimed, 0); eq(b.posted, 0); eq(f.n, 0);
});

await t("Discord recusa o evento: devolve a fila (unclaim) e 502", async () => {
  const { sb, calls } = makeSb({
    ob_eng_lifecycle_claim: { data: [ev({ log_id: 11 }), ev({ log_id: 12, evento: "paused" })] },
    ob_eng_lifecycle_unclaim: { data: 2 },
  });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({ mode: "event" });
  const b = await r.json();
  eq(r.status, 502); eq(b.ok, false); eq(b.posted, 0); eq(b.unclaimed, 2);
  const u = calls.rpcs.find((c) => c.name === "ob_eng_lifecycle_unclaim");
  eq(u.args, { p_log_ids: [11, 12] }, "todos os reivindicados voltam");
});

await t("unclaim tambem falhando: o erro aparece no retorno (nao e engolido)", async () => {
  const { sb } = makeSb({
    ob_eng_lifecycle_claim: { data: [ev({ log_id: 9 })] },
    ob_eng_lifecycle_unclaim: { error: { message: "sem permissao" } },
  });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const b = await (await post({ mode: "event" })).json();
  eq(b.ok, false); eq(b.unclaimed, 0);
  ok(String(b.error).includes("unclaim falhou"), "a segunda falha tem de ser visivel");
});

await t("erro na claim = 500 (defeito nosso, nao do Discord)", async () => {
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { error: { message: "relation nao existe" } } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "event" });
  eq(r.status, 500); eq((await r.json()).ok, false); eq(f.n, 0);
});

await t("chunk de 10 tambem vale para evento", async () => {
  const many = Array.from({ length: 12 }, (_, i) => ev({ log_id: i + 1 }));
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { data: many } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "event" })).json();
  eq(f.bodies.map((x) => x.embeds.length), [10, 2]); eq(b.posted, 12);
});

// ── E. as duas faixas no mesmo ciclo do cron ----------------------------------
await t("ciclo do cron entrega transicao E evento pendente (retentativa)", async () => {
  const { sb, calls } = makeSb({
    ob_engine_alert_reconcile: { data: [tr({ transition: "open", alert_key: "eng_stale:" + ROUTINE })] },
    ob_eng_lifecycle_claim: { data: [ev({ log_id: 42, evento: "completed" })] },
  });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({});
  const b = await r.json();
  eq(r.status, 200); eq(b.ok, true);
  eq(b.notified, 1); eq(b.lifecycle.posted, 1);
  eq(calls.rpcs.map((c) => c.name), ["ob_engine_alert_reconcile", "ob_eng_lifecycle_claim"]);
  eq(f.n, 2, "uma chamada por faixa - falha de uma nao derruba a outra");
  eq(embedsOf(f).map((e) => e.color), [0xe74c3c, 0x3498db]);
});

await t("transicao postada e evento recusado: 502, mas a transicao FICA postada", async () => {
  const { sb, calls } = makeSb({
    ob_engine_alert_reconcile: { data: [tr({ transition: "open", alert_key: "eng_stale:" + ROUTINE })] },
    ob_eng_lifecycle_claim: { data: [ev({ log_id: 5 })] },
    ob_eng_lifecycle_unclaim: { data: 1 },
  });
  globalThis.__sb = sb; makeFetch({ statuses: [204, 500] });
  const r = await post({});
  const b = await r.json();
  eq(r.status, 502); eq(b.ok, false);
  eq(b.notified, 1); eq(b.lifecycle.posted, 0); eq(b.lifecycle.unclaimed, 1);
  eq(calls.deletes.length, 0, "a abertura postada com sucesso NAO volta a fila");
});

await t("ciclo do cron com erro na claim nao desfaz a transicao ja postada", async () => {
  const { sb, calls } = makeSb({
    ob_engine_alert_reconcile: { data: [tr({ transition: "open", alert_key: "eng_error:" + ROUTINE })] },
    ob_eng_lifecycle_claim: { error: { message: "boom" } },
  });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({});
  const b = await r.json();
  eq(r.status, 502); eq(b.notified, 1); eq(b.lifecycle.ok, false);
  eq(b.lifecycle.error, "boom");
  eq(calls.deletes.length, 0);
  eq(f.n, 1);
});

// ── F. o que NAO e responsabilidade da edge -----------------------------------
await t("a edge posta exatamente o que a claim devolve (a whitelist e do banco)", async () => {
  // Se um dia alguem tentar filtrar evento aqui, este teste quebra: a decisao de
  // NAO postar `edited` (contrato #74) vive em ob_eng_lifecycle_notifiable, em UM
  // lugar so - a claim nunca devolve `edited`. Duas listas divergiriam (licao #53).
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { data: [ev({ evento: "edited" })] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "event" })).json();
  eq(b.posted, 1, "a edge nao duplica a whitelist - ela confia na claim");
  eq(embedsOf(f).length, 1);
});

// ── G. o Discord caindo de verdade: fetch que LANCA (achado C-1 do review) ----
// Sem o try/catch dentro do postDiscord, o throw subia, matava a request em 500 e o
// desfazer NUNCA rodava: na faixa 2 o posted_at ficava carimbado sem embed nenhum (a
// auditoria afirmando uma entrega que nao houve, e a varredura nao reenvia porque a
// linha deixou de estar pendente); na faixa 1 a abertura ficava em ob_alert_state sem
// ter sido postada, e nao reabria.
await t("evento: fetch que LANCA devolve a fila em vez de matar a request", async () => {
  const { sb, calls } = makeSb({
    ob_eng_lifecycle_claim: { data: [ev({ log_id: 77 })] },
    ob_eng_lifecycle_unclaim: { data: 1 },
  });
  globalThis.__sb = sb; makeFetch({ throwOn: 0 });
  const r = await post({ mode: "event" });
  const b = await r.json();
  eq(r.status, 502); eq(b.ok, false); eq(b.posted, 0);
  eq(b.discord_status, 0, "falha de rede nao tem status HTTP");
  eq(b.unclaimed, 1);
  const u = calls.rpcs.find((c) => c.name === "ob_eng_lifecycle_unclaim");
  eq(u.args, { p_log_ids: [77] }, "o evento TEM de voltar para a fila");
});

await t("cron: fetch que LANCA ainda desfaz a abertura em ob_alert_state", async () => {
  const { sb, calls } = makeSb({
    ob_engine_alert_reconcile: { data: [tr({ transition: "open", alert_key: "eng_stale:" + ROUTINE })] },
    ob_eng_lifecycle_claim: { data: [] },
  });
  globalThis.__sb = sb; makeFetch({ throwOn: 0 });
  const r = await post({});
  const b = await r.json();
  eq(r.status, 502); eq(b.rolled_back_open, 1);
  eq(calls.deletes[0].keys, ["eng_stale:" + ROUTINE]);
});

await t("todo POST ao Discord leva timeout (AbortSignal)", async () => {
  const { sb } = makeSb({ ob_eng_lifecycle_claim: { data: [ev()] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({ mode: "event" });
  ok(f.signals[0] != null, "sem signal, um Discord que nao responde prende a edge");
});

// ── H. sucesso PARCIAL entre lotes (achado M-3 do review) ---------------------
// 12 eventos = 2 lotes. O 1o lote e aceito, o 2o falha. Desfazer os 12 faria o ciclo
// seguinte repostar os 10 que o Discord ja aceitou — duplicado no canal, que e o
// oposto exato do "caiu -> voltou".
await t("evento: falha no 2o lote devolve SO os 2 que nao sairam", async () => {
  const many = Array.from({ length: 12 }, (_, i) => ev({ log_id: i + 1 }));
  const { sb, calls } = makeSb({
    ob_eng_lifecycle_claim: { data: many },
    ob_eng_lifecycle_unclaim: { data: 2 },
  });
  globalThis.__sb = sb; const f = makeFetch({ statuses: [204, 500] });
  const b = await (await post({ mode: "event" })).json();
  eq(f.n, 2);
  eq(b.posted, 10, "o que o Discord aceitou conta como postado");
  eq(b.unclaimed, 2);
  const u = calls.rpcs.find((c) => c.name === "ob_eng_lifecycle_unclaim");
  eq(u.args, { p_log_ids: [11, 12] }, "so os 2 do lote que falhou voltam");
});

await t("cron: falha no 2o lote nao reabre as aberturas ja postadas", async () => {
  const many = Array.from({ length: 12 }, (_, i) =>
    tr({ transition: "open", alert_key: "eng_error:r" + (i + 1) }));
  const { sb, calls } = makeSb({
    ob_engine_alert_reconcile: { data: many },
    ob_eng_lifecycle_claim: { data: [] },
  });
  globalThis.__sb = sb; makeFetch({ statuses: [204, 500] });
  const b = await (await post({})).json();
  eq(b.posted, 10);
  eq(b.rolled_back_open, 2, "so as 2 do lote que falhou reabrem");
  eq(calls.deletes[0].keys, ["eng_error:r11", "eng_error:r12"]);
});

await t("corpo invalido (nao-JSON) cai no ciclo do cron, nao quebra", async () => {
  const { sb } = makeSb({ ob_engine_alert_reconcile: { data: [] }, ob_eng_lifecycle_claim: { data: [] } });
  globalThis.__sb = sb; makeFetch();
  const r = await HANDLER(new Request("https://x/ob-engine-alert", {
    method: "POST", headers: { "x-li-secret": "s3cr3t" }, body: "nao-e-json",
  }));
  eq(r.status, 200);
});

// ── placar, com guarda de contagem ------------------------------------------
// O denominador NAO pode sair do que rodou (era assim, e e o mesmo falso verde que o
// contrato #48 fechou no lado do banco): um teste que desaparecesse por um `return`
// mal colocado imprimiria "32/32 PASS" e pareceria saudavel.
const ESPERADAS = 32;
const total = pass + fails.length;
console.log(`\n${pass}/${ESPERADAS} PASS`);
if (total !== ESPERADAS) {
  console.log(`SUITE INCOMPLETA: rodaram ${total} de ${ESPERADAS} asercoes. Nao leia como placar.`);
  process.exit(1);
}
if (fails.length) { console.log("FALHARAM:\n - " + fails.join("\n - ")); process.exit(1); }
