// =============================================================================
// Testes unitários da edge ob-engine-alert v19 (tarefa 2.0 de prd-alertas-acionaveis; v19 = review M2 da 3.0:
// bloco F, a marcação de posted_at no que o Discord aceitou)
//
// Mesmo harness da 8.0 do engajamento (engajamento/ob-engine-alert.unit.test.mjs, que segue testando
// a v17 = rollback): o Deno não está instalado, então o harness carrega o PRÓPRIO index.ts no Node 24
// (type-stripping nativo), troca o único import remoto por um stub, injeta um global Deno, captura o
// handler de Deno.serve e mocka o fetch (Discord) e o supabase-js. O que roda é o código de produção.
// Aborta se a troca do import não acontecer ou se o handler não for capturado.
//
// Rodar:   node index.unit.test.mjs
// Mutante: OB_ENGINE_ALERT_SRC=<arquivo> node index.unit.test.mjs   (usado por index.mutantes.mjs)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = process.env.OB_ENGINE_ALERT_SRC ?? join(HERE, "index.ts");

// ── 1. Deno global + captura do handler ---------------------------------------
const ENV = new Map(Object.entries({
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
  LI_PUSH_SECRET: "s3cr3t",
  OB_ENGINE_ALERT_DISCORD_WEBHOOK: "https://discord.test/webhook/eng",
}));
let HANDLER = null;
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: (h) => { HANDLER = h; } };

// ── 2. carregar a edge (proxy com delegação tardia: createClient roda no topo do módulo) ──
globalThis.__createClient = () => ({
  rpc: (...a) => globalThis.__sb.rpc(...a),
  from: (...a) => globalThis.__sb.from(...a),
});
const shimmed = readFileSync(SRC, "utf8").replace(
  /^import \{ createClient \}.*$/m,
  "const createClient = globalThis.__createClient;",
);
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto não foi substituído");
const tmp = join(mkdtempSync(join(tmpdir(), "ob-alert-v19-")), "index.ts");
writeFileSync(tmp, shimmed);
await import(pathToFileURL(tmp).href);
if (typeof HANDLER !== "function") throw new Error("harness: handler não foi capturado de Deno.serve");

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

// ── 4. supabase-js falso ------------------------------------------------------
// rpcs: { nome: {data} | {error} | fn(args) }. from(): delete/update → in() → select(), como a v18 usa.
function makeSb(rpcs = {}, { tableError = null } = {}) {
  const calls = { rpcs: [], deletes: [], updates: [] };
  const rpc = async (name, args) => {
    calls.rpcs.push({ name, args });
    const r = rpcs[name];
    if (r === undefined) return { data: null, error: { message: `rpc não mockada: ${name}` } };
    const out = typeof r === "function" ? r(args) : r;
    return { data: out.data ?? null, error: out.error ?? null };
  };
  const from = (table) => ({
    delete() {
      const rec = { table, keys: null };
      calls.deletes.push(rec);
      return { in: (_c, keys) => { rec.keys = keys; return { select: async () => tableError
        ? { data: null, error: tableError } : { data: keys.map((k) => ({ alert_key: k })), error: null } }; } };
    },
    update(vals) {
      const rec = { table, vals, keys: null };
      calls.updates.push(rec);
      return { in: (_c, keys) => { rec.keys = keys; return { select: async () => tableError
        ? { data: null, error: tableError } : { data: keys.map((k) => ({ alert_key: k })), error: null } }; } };
    },
  });
  return { sb: { rpc, from }, calls };
}

// ── 5. Discord falso ----------------------------------------------------------
function makeFetch({ status = 204, statuses = null, throwOn = null } = {}) {
  const seen = { n: 0, bodies: [], signals: [] };
  globalThis.fetch = async (_url, init) => {
    const i = seen.n;
    const s = statuses ? (statuses[i] ?? statuses[statuses.length - 1]) : status;
    seen.n++;
    seen.bodies.push(JSON.parse(init.body));
    seen.signals.push(init.signal ?? null);
    if (throwOn === i) throw new TypeError("error sending request: connection reset");
    return { ok: s < 400, status: s, json: async () => ({}) };
  };
  return seen;
}
const embedsOf = (seen) => seen.bodies.flatMap((b) => b.embeds);

// ── 6. fixtures ---------------------------------------------------------------
const post = (body, { secret = "s3cr3t", method = "POST", raw = null } = {}) => HANDLER(
  new Request("https://x/ob-engine-alert", {
    method,
    headers: secret === null ? {} : { "Content-Type": "application/json", "x-li-secret": secret },
    ...(method === "POST" ? { body: raw ?? JSON.stringify(body ?? {}) } : {}),
  }),
);
const tr = (o = {}) => ({
  transition: o.transition ?? "open",
  alert_key: o.alert_key ?? "campaign_stale:c1",
  severity: o.severity ?? "error",
  severity_antes: o.severity_antes ?? null,
  title: o.title ?? "Campanha sem envio há >26h",
  detail: o.detail ?? "Campanha X",
  notify: o.notify ?? true,
  motivo_classe: o.motivo_classe ?? null,
  motivo: o.motivo ?? null,
});
const ROT = "11111111-1111-1111-1111-111111111111";
const os = (o = {}) => ({
  log_id: o.log_id ?? 1,
  prefixo: o.prefixo ?? "eng_lifecycle",
  evento: o.evento === undefined ? "activated" : o.evento,
  ref: o.ref ?? ROT,
  alert_key: o.alert_key ?? `eng_lifecycle:${o.evento ?? "activated"}:${ROT}`,
  severity: o.severity ?? "info",
  title: o.title ?? "Rotina de engajamento ativada",
  detail: o.detail ?? 'A rotina "X" foi ativada.',
  ts: o.ts ?? "2026-11-06T12:00:00.000Z",
});
// a marcação da v19 (ob_alert_marcar_postado) falsa: marca tudo o que recebeu, como a função real quando acha as linhas
const MARCA = (a) => ({ data: { marcadas: a.p_postadas.length, falhas: [] } });
const RPC_OK = {
  ob_alert_reconcile_engine_v2: { data: [] },
  ob_alert_reconcile_email: { data: [] },
  ob_alert_oneshot_claim: { data: [] },
  ob_alert_marcar_postado: MARCA,
};
const marcaArgs = (calls) => calls.rpcs.filter((c) => c.name === "ob_alert_marcar_postado").map((c) => c.args);
const fonte = (nome, o = {}) => ({ alert_key: `fonte:${nome}`, severity: o.severity ?? "info",
  title: nome === "engine" ? "alertas do motor" : "alertas de e-mail",
  detail: o.detail ?? "última rodada boa há 3 min", aberto_ha: "00:03:00", source: nome, tipo: "fonte",
  idade_texto: o.idade ?? "há 3 min" });
const alerta = (i, o = {}) => ({ alert_key: o.alert_key ?? `campaign_stale:c${i}`, severity: o.severity ?? "error",
  title: o.title ?? `Campanha ${i} sem envio`, detail: o.detail ?? `detalhe ${i}`, aberto_ha: "5 days",
  source: "engine", tipo: "alerta", idade_texto: o.idade ?? "há 5 dias" });

console.log("\n== ob-engine-alert v19 ==\n");

// ── A. portaria ---------------------------------------------------------------
await t("A01 GET = 405", async () => {
  const { sb } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  eq((await post(null, { method: "GET" })).status, 405); eq(f.n, 0);
});
await t("A02 sem x-li-secret = 401, sem RPC", async () => {
  const { sb, calls } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  eq((await post({}, { secret: null })).status, 401); eq(calls.rpcs.length, 0); eq(f.n, 0);
});
await t("A03 x-li-secret errado = 401", async () => {
  const { sb } = makeSb(); globalThis.__sb = sb; makeFetch();
  eq((await post({}, { secret: "errado" })).status, 401);
});
await t("A04 sem webhook = 500 e nenhuma RPC", async () => {
  const { sb, calls } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  ENV.delete("OB_ENGINE_ALERT_DISCORD_WEBHOOK");
  const r = await post({});
  ENV.set("OB_ENGINE_ALERT_DISCORD_WEBHOOK", "https://discord.test/webhook/eng");
  eq(r.status, 500); eq(calls.rpcs.length, 0); eq(f.n, 0);
});
await t("A05 webhook cai para DISCORD_WEBHOOK_URL", async () => {
  const { sb } = makeSb(RPC_OK); globalThis.__sb = sb; makeFetch();
  ENV.delete("OB_ENGINE_ALERT_DISCORD_WEBHOOK"); ENV.set("DISCORD_WEBHOOK_URL", "https://discord.test/webhook/geral");
  const r = await post({});
  ENV.set("OB_ENGINE_ALERT_DISCORD_WEBHOOK", "https://discord.test/webhook/eng"); ENV.delete("DISCORD_WEBHOOK_URL");
  eq(r.status, 200);
});
await t("A06 corpo que não é JSON = 400, sem RPC (a v17 rodava o cron)", async () => {
  const { sb, calls } = makeSb(RPC_OK); globalThis.__sb = sb; makeFetch();
  const r = await post(null, { raw: "nao-e-json" });
  eq(r.status, 400); eq(calls.rpcs.length, 0);
});
await t("A07 corpo lista = 400", async () => {
  const { sb, calls } = makeSb(RPC_OK); globalThis.__sb = sb; makeFetch();
  eq((await post(null, { raw: "[1]" })).status, 400); eq(calls.rpcs.length, 0);
});
await t("A08 modo desconhecido = 400, sem RPC", async () => {
  const { sb, calls } = makeSb(RPC_OK); globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "digets" });
  eq(r.status, 400); eq(calls.rpcs.length, 0); eq(f.n, 0);
});

// ── B. {test:true} ------------------------------------------------------------
await t("B01 {test:true} posta UM embed azul e não chama RPC", async () => {
  const { sb, calls } = makeSb(); globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ test: true }); const b = await r.json();
  eq(r.status, 200); eq(b.posted, true); eq(calls.rpcs.length, 0); eq(f.n, 1);
  eq(embedsOf(f)[0].color, 0x3498db); ok(embedsOf(f)[0].title.includes("teste"));
});
await t("B02 {test:true} com Discord fora = posted:false", async () => {
  const { sb } = makeSb(); globalThis.__sb = sb; makeFetch({ status: 500 });
  const b = await (await post({ test: true })).json();
  eq(b.ok, false); eq(b.posted, false); eq(b.discord_status, 500);
});

// ── C. rodada do cron: as duas fontes ------------------------------------------
await t("C01 sem transição: nada postado; ordem engine → email → disparo único", async () => {
  const { sb, calls } = makeSb(RPC_OK); globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 200); eq(b.ok, true); eq(b.transitions, 0); eq(f.n, 0);
  eq(calls.rpcs.map((c) => c.name), ["ob_alert_reconcile_engine_v2", "ob_alert_reconcile_email", "ob_alert_oneshot_claim"]);
  eq(Object.keys(b.fontes), ["engine", "email"], "status por fonte");
});
await t("C02 notify=false não posta", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [tr({ alert_key: "send_error:email", notify: false })] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({})).json();
  eq(b.fontes.engine.transitions, 1); eq(b.fontes.engine.notified, 0); eq(f.n, 0);
});
await t("C03 abertura: warn = 🟡 Atenção amarelo; error = 🔴 Ação vermelho", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [
    tr({ severity: "warn", alert_key: "cold_call_enrich:pendente_48h", title: "Cold call" }),
    tr({ severity: "error", title: "Campanha sem envio" }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  const e = embedsOf(f);
  eq(e[0].title, "🟡 Atenção — Cold call"); eq(e[0].color, 0xf1c40f);
  eq(e[1].title, "🔴 Ação — Campanha sem envio"); eq(e[1].color, 0xe74c3c);
});
await t("C04 escalada = 🔴 Piorou, vermelho, diz que passou de atenção para ação", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [
    tr({ transition: "escalate", severity: "error", severity_antes: "warn", title: "Bounce inválido", detail: "3,2% — limite 3%" }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  const e = embedsOf(f)[0];
  eq(e.title, "🔴 Piorou — Bounce inválido"); eq(e.color, 0xe74c3c);
  eq(e.description, "Passou de atenção para ação.\n3,2% — limite 3%");
});
await t("C05 fechamento resolvido = 🟢 Resolvido, verde, motivo na 1ª linha", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [
    tr({ transition: "recover", motivo_classe: "resolvido", motivo: "A campanha voltou a enviar.", detail: "Campanha X" }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  const e = embedsOf(f)[0];
  eq(e.title, "🟢 Resolvido — Campanha sem envio há >26h"); eq(e.color, 0x2ecc71);
  eq(e.description.split("\n")[0], "A campanha voltou a enviar.");
  eq(e.description, "A campanha voltou a enviar.\nÚltimo aviso: Campanha X");
});
await t("C06 fechamento encerrado = ⚪ Encerrado, cinza, motivo na 1ª linha", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [
    tr({ transition: "recover", motivo_classe: "encerrado", motivo: "A campanha foi pausada, sem envio desde o aviso." }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  const e = embedsOf(f)[0];
  ok(e.title.startsWith("⚪ Encerrado — ")); eq(e.color, 0x95a5a6);
  eq(e.description.split("\n")[0], "A campanha foi pausada, sem envio desde o aviso.");
});
await t("C07 fechamento sem classe NUNCA diz resolvido", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [tr({ transition: "recover" })] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  const e = embedsOf(f)[0];
  ok(e.title.startsWith("⚪ Encerrado — "), "sem prova não é resolvido"); eq(e.description.split("\n")[0], "Motivo não informado.");
});
await t("C08 100% dos fechamentos postados trazem palavra e motivo", async () => {
  const recs = [
    tr({ transition: "recover", alert_key: "a", motivo_classe: "resolvido", motivo: "M1." }),
    tr({ transition: "recover", alert_key: "b", motivo_classe: "encerrado", motivo: "M2." }),
    tr({ transition: "recover", alert_key: "c", motivo_classe: "encerrado", motivo: "M3.", detail: null }),
  ];
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: recs } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  const e = embedsOf(f);
  eq(e.length, 3);
  eq(e.map((x) => x.title.split(" — ")[0]), ["🟢 Resolvido", "⚪ Encerrado", "⚪ Encerrado"]);
  eq(e.map((x) => x.description.split("\n")[0]), ["M1.", "M2.", "M3."]);
});
// o desfazer do banco (ob_alert_desfazer) falso: conta o que recebeu, como a função real
const DESFAZ = { data: (args) => ({
  abertas: args.p_recusadas.filter((x) => x.transition === "open").length,
  escaladas: args.p_recusadas.filter((x) => x.transition === "escalate").length,
  fechamentos_nao_postados: args.p_recusadas.filter((x) => x.transition === "recover").length,
  falhas: [],
}) };
const desfazArgs = (calls) => calls.rpcs.filter((c) => c.name === "ob_alert_desfazer").map((c) => c.args.p_recusadas);
await t("C09 Discord recusa: abertura, escalada E fechamento vão para o desfazer do banco, 502, pula disparo único", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK, ob_alert_desfazer: (a) => ({ data: DESFAZ.data(a) }),
    ob_alert_reconcile_engine_v2: { data: [
      tr({ transition: "open", alert_key: "k_open" }),
      tr({ transition: "escalate", alert_key: "k_esc", severity: "error", severity_antes: "warn" }),
      tr({ transition: "recover", alert_key: "k_rec", motivo_classe: "resolvido", motivo: "ok" }),
    ] } });
  globalThis.__sb = sb; makeFetch({ status: 502 });
  const r = await post({}); const b = await r.json();
  eq(r.status, 502); eq(b.ok, false);
  eq(desfazArgs(calls), [[{ transition: "open", alert_key: "k_open" }, { transition: "escalate", alert_key: "k_esc" },
                          { transition: "recover", alert_key: "k_rec" }]], "tudo o que não saiu vai para o banco");
  eq(calls.deletes.length + calls.updates.length, 0, "a edge não mexe na tabela direto");
  eq(b.fontes.engine.rolled_back_open, 1); eq(b.fontes.engine.rolled_back_escalate, 1);
  eq(b.fontes.engine.recover_nao_postado, 1, "o fechamento perdido aparece na resposta");
  eq(b.oneshot.skipped, "discord_indisponivel");
  ok(!calls.rpcs.some((c) => c.name === "ob_alert_oneshot_claim"), "não reivindica evento para devolver");
});
await t("C10 falha no 2º lote: desfaz só o que não saiu", async () => {
  const many = Array.from({ length: 10 }, (_, i) => tr({ transition: "open", alert_key: "o" + i }));
  many.push(tr({ transition: "open", alert_key: "o10" }));
  many.push(tr({ transition: "escalate", alert_key: "e11", severity: "error", severity_antes: "warning" }));
  const { sb, calls } = makeSb({ ...RPC_OK, ob_alert_desfazer: (a) => ({ data: DESFAZ.data(a) }),
    ob_alert_reconcile_engine_v2: { data: many } });
  globalThis.__sb = sb; makeFetch({ statuses: [204, 500] });
  const b = await (await post({})).json();
  eq(b.fontes.engine.posted, 10);
  eq(desfazArgs(calls), [[{ transition: "open", alert_key: "o10" }, { transition: "escalate", alert_key: "e11" }]]);
});

// C11: o contrato inteiro com um banco falso que faz o diff de verdade (open/escalate a partir do estado)
await t("C11 abertura e escalada recusadas voltam e saem UMA vez no ciclo seguinte (nada duplicado)", async () => {
  const estado = new Map([["k_esc", "warn"]]);     // k_esc já aberta em atenção
  const atual = new Map([["k_open", "error"], ["k_esc", "error"]]);
  const nivel = (s) => (s === "error" ? 2 : s === "warn" ? 1 : 0);
  const antes = new Map();                         // o que ob_alert_log.antes guardaria
  const reconcile = () => {
    const out = [];
    for (const [k, sev] of atual) {
      if (!estado.has(k)) { estado.set(k, sev); out.push(tr({ transition: "open", alert_key: k, severity: sev })); }
      else if (nivel(sev) > nivel(estado.get(k))) {
        antes.set(k, estado.get(k));
        out.push(tr({ transition: "escalate", alert_key: k, severity: sev, severity_antes: estado.get(k) }));
        estado.set(k, sev);
      }
    }
    return { data: out, error: null };
  };
  const desfazer = (args) => {
    for (const x of args.p_recusadas) {
      if (x.transition === "open") estado.delete(x.alert_key);
      if (x.transition === "escalate") estado.set(x.alert_key, antes.get(x.alert_key));
    }
    return { data: { abertas: 1, escaladas: 1, fechamentos_nao_postados: 0, falhas: [] }, error: null };
  };
  const sbStateful = {
    rpc: async (name, args) => name === "ob_alert_reconcile_engine_v2" ? reconcile()
      : name === "ob_alert_desfazer" ? desfazer(args) : { data: [], error: null },
    from: () => { throw new Error("a edge não deve mexer na tabela direto"); },
  };
  globalThis.__sb = sbStateful;
  const aceitos = [];
  // ciclo 1: Discord recusa tudo
  makeFetch({ status: 500 });
  eq((await post({})).status, 502);
  eq([...estado.entries()].sort(), [["k_esc", "warn"]], "estado voltou ao de antes do ciclo");
  // ciclo 2: Discord aceita
  let f = makeFetch({ status: 204 });
  eq((await post({})).status, 200);
  aceitos.push(...embedsOf(f).map((e) => e.title));
  // ciclo 3: nada novo
  f = makeFetch({ status: 204 });
  eq((await post({})).status, 200);
  aceitos.push(...embedsOf(f).map((e) => e.title));
  eq(aceitos.length, 2, "uma abertura e uma escalada, cada uma uma vez só");
  eq(aceitos.filter((x) => x.startsWith("🔴 Piorou")).length, 1);
  eq(aceitos.filter((x) => x.startsWith("🔴 Ação")).length, 1);
});
await t("C12 fetch que LANÇA também desfaz (status 0)", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK, ob_alert_desfazer: (a) => ({ data: DESFAZ.data(a) }),
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "open", alert_key: "k1" })] } });
  globalThis.__sb = sb; makeFetch({ throwOn: 0 });
  const r = await post({}); const b = await r.json();
  eq(r.status, 502); eq(b.fontes.engine.discord_status, 0);
  eq(desfazArgs(calls), [[{ transition: "open", alert_key: "k1" }]]);
});
await t("C13 erro na fonte engine NÃO impede a email; resposta diz qual falhou; 500", async () => {
  const { sb, calls } = makeSb({
    ob_alert_reconcile_engine_v2: { error: { message: "canceling statement due to statement timeout" } },
    ob_alert_reconcile_email: { data: [tr({ alert_key: "resend_conta_bounce", severity: "warn", title: "Bounce da conta" })] },
    ob_alert_oneshot_claim: { data: [] },
    ob_alert_marcar_postado: MARCA,
  });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); eq(b.ok, false);
  eq(b.fontes.engine.ok, false); ok(b.fontes.engine.error.includes("statement timeout"));
  eq(b.fontes.email.ok, true); eq(b.fontes.email.posted, 1);
  eq(embedsOf(f)[0].title, "🟡 Atenção — Bounce da conta");
  ok(calls.rpcs.some((c) => c.name === "ob_alert_oneshot_claim"), "a faixa de disparo único também roda");
});
await t("C14 erro na fonte email não impede a engine", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [tr()] }, ob_alert_reconcile_email: { error: { message: "boom" } } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); eq(b.fontes.engine.posted, 1); eq(b.fontes.email.error, "boom"); eq(f.n, 1);
});
await t("C15 desfazer que falha aparece no retorno e vira 500 (não é engolido)", async () => {
  const { sb } = makeSb({ ...RPC_OK, ob_alert_desfazer: { error: { message: "permission denied for function ob_alert_desfazer" } },
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "open", alert_key: "k1" })] } });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); eq(b.fontes.engine.rolled_back_open, 0);
  ok(String(b.fontes.engine.undo_error).includes("permission denied"));
});
await t("C16 falha parcial do desfazer (linha não achada) é erro visível e 500", async () => {
  const { sb } = makeSb({ ...RPC_OK,
    ob_alert_desfazer: { data: { abertas: 0, escaladas: 0, fechamentos_nao_postados: 0,
      falhas: [{ alert_key: "k1", transition: "escalate", erro: "escalada sem o estado de antes" }] } },
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "escalate", alert_key: "k1", severity_antes: "warn" })] } });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); ok(String(b.fontes.engine.undo_error).includes("estado de antes"));
});
await t("C16b só fechamento recusado: marcado como não postado, sem erro de RPC (502)", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK, ob_alert_desfazer: (a) => ({ data: DESFAZ.data(a) }),
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "recover", alert_key: "k_rec", motivo_classe: "encerrado", motivo: "m" })] } });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({}); const b = await r.json();
  eq(r.status, 502); eq(b.fontes.engine.recover_nao_postado, 1);
  eq(desfazArgs(calls), [[{ transition: "recover", alert_key: "k_rec" }]]);
});
await t("C17 mais de 10 embeds em lotes de 10", async () => {
  const many = Array.from({ length: 23 }, (_, i) => tr({ alert_key: "k" + i }));
  const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: many } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({});
  eq(f.bodies.map((x) => x.embeds.length), [10, 10, 3]);
});
await t("C18 resposta: transitions total e transitions_posted por fonte (sem detalhe)", async () => {
  const { sb } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "recover", alert_key: "k1", motivo_classe: "encerrado", motivo: "m" })] },
    ob_alert_reconcile_email: { data: [tr({ alert_key: "k2", notify: false })] } });
  globalThis.__sb = sb; makeFetch();
  const b = await (await post({})).json();
  eq(b.transitions, 2);
  eq(b.fontes.engine.transitions_posted, [{ transition: "recover", alert_key: "k1", motivo_classe: "encerrado" }]);
});
await t("C19 transição postada e disparo único recusado: 502, a transição fica postada", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "open", alert_key: "k1" })] },
    ob_alert_oneshot_claim: { data: [os({ log_id: 5 })] }, ob_alert_oneshot_unclaim: { data: 1 } });
  globalThis.__sb = sb; makeFetch({ statuses: [204, 500] });
  const r = await post({}); const b = await r.json();
  eq(r.status, 502); eq(b.oneshot.unclaimed, 1); eq(calls.deletes.length, 0);
});
await t("C20 erro na claim do disparo único: 500, a transição já postada não é desfeita", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "open", alert_key: "k1" })] },
    ob_alert_oneshot_claim: { error: { message: "boom" } } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); eq(b.oneshot.error, "boom"); eq(calls.deletes.length, 0); eq(f.n, 1);
});
await t("C21 rodada do cron entrega transição E evento pendente (retentativa)", async () => {
  const { sb } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ transition: "open", alert_key: "k1" })] },
    ob_alert_oneshot_claim: { data: [os({ log_id: 42, evento: "completed" })] } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 200); eq(b.oneshot.posted, 1);
  eq(embedsOf(f).map((e) => e.color), [0xe74c3c, 0x3498db]);
});

// ── D. disparo único ({mode:'event'}) ------------------------------------------
await t("D01 {mode:'event'}: só a claim; ciclo de vida azul, ícone, rodapé com a rotina, hora do gesto", async () => {
  const { sb, calls } = makeSb({ ob_alert_oneshot_claim: { data: [os({ log_id: 7 })] } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "event" }); const b = await r.json();
  eq(r.status, 200); eq(b.mode, "event"); eq(b.claimed, 1); eq(b.posted, 1);
  eq(calls.rpcs.map((c) => c.name), ["ob_alert_oneshot_claim"]);
  const e = embedsOf(f)[0];
  eq(e.color, 0x3498db); ok(e.title.startsWith("▶️")); eq(e.footer.text, `rotina ${ROT}`);
  eq(e.timestamp, "2026-11-06T12:00:00.000Z");
});
await t("D02 os dois prefixos no mesmo lote: ciclo de vida azul e reclamação de spam 🔴 Ação", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { data: [
    os({ log_id: 1 }),
    os({ log_id: 2, prefixo: "spam_complaint", evento: null, ref: "ev-1", alert_key: "spam_complaint:ev-1",
         severity: "error", title: "Reclamação de spam — Campanha X", detail: "caixa de envio vendas-1 · 0,1% em 7 dias" }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "event" })).json();
  eq(b.posted, 2);
  const e = embedsOf(f);
  eq(e[0].color, 0x3498db);
  eq(e[1].title, "🔴 Ação — Reclamação de spam — Campanha X"); eq(e[1].color, 0xe74c3c);
  ok(e[1].footer === undefined, "spam não leva rodapé de rotina");
});
await t("D03 cada gesto tem seu ícone", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { data: ["activated", "paused", "stopped", "completed"].map((ev, i) => os({ log_id: i + 1, evento: ev })) } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({ mode: "event" });
  eq(embedsOf(f).map((e) => e.title.split(" ")[0]), ["▶️", "⏸️", "⏹️", "🏁"]);
});
await t("D04 prefixo desconhecido ainda posta, com ícone neutro", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { data: [os({ prefixo: "outro", evento: null })] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({ mode: "event" });
  ok(embedsOf(f)[0].title.startsWith("🔵"));
});
await t("D05 nada pendente: 200 sem tocar o Discord", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { data: [] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "event" })).json();
  eq(b.ok, true); eq(b.claimed, 0); eq(f.n, 0);
});
await t("D06 Discord recusa: devolve à fila (unclaim) e 502", async () => {
  const { sb, calls } = makeSb({ ob_alert_oneshot_claim: { data: [os({ log_id: 11 }), os({ log_id: 12, prefixo: "spam_complaint", evento: null })] },
                                 ob_alert_oneshot_unclaim: { data: 2 } });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({ mode: "event" }); const b = await r.json();
  eq(r.status, 502); eq(b.unclaimed, 2);
  eq(calls.rpcs.find((c) => c.name === "ob_alert_oneshot_unclaim").args, { p_log_ids: [11, 12] });
});
await t("D07 unclaim falhando: erro visível e 500", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { data: [os({ log_id: 9 })] }, ob_alert_oneshot_unclaim: { error: { message: "sem permissao" } } });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({ mode: "event" }); const b = await r.json();
  eq(r.status, 500); eq(b.unclaimed, 0); ok(String(b.error).includes("unclaim falhou"));
});
await t("D08 erro na claim = 500 e nada postado", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { error: { message: "relation nao existe" } } });
  globalThis.__sb = sb; const f = makeFetch();
  eq((await post({ mode: "event" })).status, 500); eq(f.n, 0);
});
await t("D09 falha no 2º lote devolve SÓ os 2 que não saíram", async () => {
  const many = Array.from({ length: 12 }, (_, i) => os({ log_id: i + 1 }));
  const { sb, calls } = makeSb({ ob_alert_oneshot_claim: { data: many }, ob_alert_oneshot_unclaim: { data: 2 } });
  globalThis.__sb = sb; makeFetch({ statuses: [204, 500] });
  const b = await (await post({ mode: "event" })).json();
  eq(b.posted, 10);
  eq(calls.rpcs.find((c) => c.name === "ob_alert_oneshot_unclaim").args, { p_log_ids: [11, 12] });
});
await t("D10 fetch que LANÇA devolve à fila", async () => {
  const { sb, calls } = makeSb({ ob_alert_oneshot_claim: { data: [os({ log_id: 77 })] }, ob_alert_oneshot_unclaim: { data: 1 } });
  globalThis.__sb = sb; makeFetch({ throwOn: 0 });
  const r = await post({ mode: "event" });
  eq(r.status, 502);
  eq(calls.rpcs.find((c) => c.name === "ob_alert_oneshot_unclaim").args, { p_log_ids: [77] });
});
await t("D11 todo POST ao Discord leva timeout (AbortSignal)", async () => {
  const { sb } = makeSb({ ob_alert_oneshot_claim: { data: [os()] } });
  globalThis.__sb = sb; const f = makeFetch();
  await post({ mode: "event" });
  ok(f.signals[0] != null);
});

// ── E. resumo diário ({mode:'digest'}) ------------------------------------------
await t("E01 resumo vazio (fontes em dia) não posta", async () => {
  const { sb, calls } = makeSb({ ob_alert_digest: { data: [fonte("engine"), fonte("email")] } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "digest" }); const b = await r.json();
  eq(r.status, 200); eq(b.posted, false); eq(b.alertas, 0); eq(f.n, 0);
  eq(calls.rpcs, [{ name: "ob_alert_digest", args: { p_dias: 3 } }]);
});
await t("E02 resumo com alertas: um embed, ícone e palavra, idade, ordem do banco, rodapé por fonte", async () => {
  const { sb } = makeSb({ ob_alert_digest: { data: [
    alerta(1, { severity: "warn", title: "Cold call - telefone do Apollo nao chegou", idade: "há 5 dias", detail: "1 pessoa" }),
    alerta(2, { severity: "error", title: "Campanha sem envio há >26h", idade: "há 4 dias", detail: "Talent Pool US (email)" }),
    fonte("engine"), fonte("email", { idade: "há 2 min" }),
  ] } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "digest" }); const b = await r.json();
  eq(r.status, 200); eq(b.posted, true); eq(b.alertas, 2); eq(b.cortados, 0); eq(f.n, 1);
  const e = embedsOf(f);
  eq(e.length, 1);
  eq(e[0].title, "📋 Resumo diário — 2 alertas abertos há mais de 3 dias");
  eq(e[0].description,
    "🟡 Atenção · **Cold call - telefone do Apollo nao chegou** · aberto há 5 dias\n1 pessoa\n\n" +
    "🔴 Ação · **Campanha sem envio há >26h** · aberto há 4 dias\nTalent Pool US (email)");
  eq(e[0].footer.text, "Última rodada boa · alertas do motor: há 3 min · alertas de e-mail: há 2 min");
});
await t("E03 resumo acima de 4.096 caracteres corta com +N e não passa do limite", async () => {
  const muitos = Array.from({ length: 60 }, (_, i) => alerta(i, { detail: "x".repeat(250) }));
  const { sb } = makeSb({ ob_alert_digest: { data: [...muitos, fonte("engine"), fonte("email")] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "digest" })).json();
  const d = embedsOf(f)[0].description;
  ok(d.length <= 4096, `descrição com ${d.length}`);
  ok(b.cortados > 0); eq(b.listados + b.cortados, 60);
  ok(d.endsWith(`+${b.cortados} alertas não listados`), "termina com +N");
  eq((d.match(/· \*\*/g) ?? []).length, b.listados, "listados = itens na descrição");
  const total = JSON.stringify(embedsOf(f)[0]).length;
  ok(total < 6000, `embed com ${total} caracteres no JSON`);
});
await t("E04 o último item que não cabe vira '+1 alerta não listado' (singular, cabe no limite)", async () => {
  // cada item tem 344–345 caracteres: 11 cabem (3.805), o 12º passaria de 4.096 → corta exatamente 1
  const itens = Array.from({ length: 12 }, (_, i) => alerta(i, { detail: "y".repeat(290) }));
  const { sb } = makeSb({ ob_alert_digest: { data: [...itens, fonte("engine"), fonte("email")] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "digest" })).json();
  const d = embedsOf(f)[0].description;
  eq(b.listados, 11); eq(b.cortados, 1);
  ok(d.endsWith("\n\n+1 alerta não listado"), d.slice(-40));
  ok(d.length <= 4096, `descrição com ${d.length}`);
});
await t("E05 sem alerta mas com fonte atrasada: posta o aviso", async () => {
  const { sb } = makeSb({ ob_alert_digest: { data: [
    fonte("engine", { severity: "warn", detail: "última rodada boa há 2 h", idade: "há 2 h" }), fonte("email") ] } });
  globalThis.__sb = sb; const f = makeFetch();
  const b = await (await post({ mode: "digest" })).json();
  eq(b.posted, true); eq(b.fontes_atrasadas, ["engine"]);
  const e = embedsOf(f)[0];
  eq(e.description, "⚠️ alertas do motor: última rodada boa há 2 h. Os alertas podem estar desatualizados.");
});
await t("E06 erro do resumo = 500, nada postado", async () => {
  const { sb } = makeSb({ ob_alert_digest: { error: { message: "boom" } } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({ mode: "digest" });
  eq(r.status, 500); eq(f.n, 0);
});
await t("E07 Discord recusa o resumo = 502 posted:false", async () => {
  const { sb } = makeSb({ ob_alert_digest: { data: [alerta(1), fonte("engine"), fonte("email")] } });
  globalThis.__sb = sb; makeFetch({ status: 500 });
  const r = await post({ mode: "digest" }); const b = await r.json();
  eq(r.status, 502); eq(b.posted, false);
});
await t("E08 o modo digest não roda reconcile nem disparo único", async () => {
  const { sb, calls } = makeSb({ ob_alert_digest: { data: [alerta(1), fonte("engine"), fonte("email")] }, ...RPC_OK });
  globalThis.__sb = sb; makeFetch();
  await post({ mode: "digest" });
  eq(calls.rpcs.map((c) => c.name), ["ob_alert_digest"]);
});

// ── F. v19: posted_at no que o Discord aceitou (review M2 da 3.0) ------------------
await t("F01 depois do 2xx, marca o que saiu, por fonte, com a lista de transitions_posted", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ alert_key: "k1" }), tr({ transition: "recover", alert_key: "k2", motivo_classe: "resolvido", motivo: "ok" })] },
    ob_alert_reconcile_email: { data: [tr({ transition: "escalate", alert_key: "bounce_invalido:c9", severity: "error", severity_antes: "warn" })] } });
  globalThis.__sb = sb; makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 200);
  eq(marcaArgs(calls), [
    { p_source: "engine", p_postadas: [{ transition: "open", alert_key: "k1" }, { transition: "recover", alert_key: "k2" }] },
    { p_source: "email", p_postadas: [{ transition: "escalate", alert_key: "bounce_invalido:c9" }] },
  ]);
  eq([b.fontes.engine.marked, b.fontes.email.marked], [2, 1]);
  eq(calls.rpcs.map((c) => c.name), ["ob_alert_reconcile_engine_v2", "ob_alert_marcar_postado", "ob_alert_reconcile_email",
                                     "ob_alert_marcar_postado", "ob_alert_oneshot_claim"], "marca logo depois do post da fonte");
});
await t("F02 notify=false não é marcado; fonte sem nada postado não chama a marcação", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ alert_key: "calado", notify: false })] } });
  globalThis.__sb = sb; makeFetch();
  const r = await post({});
  eq(r.status, 200); eq(marcaArgs(calls), []);
});
await t("F03 o Discord aceita 10 e recusa o resto: marca só os 10, desfaz os outros, 502", async () => {
  const many = Array.from({ length: 12 }, (_, i) => tr({ alert_key: `k${i}` }));
  const { sb, calls } = makeSb({ ...RPC_OK, ob_alert_desfazer: (a) => ({ data: DESFAZ.data(a) }),
    ob_alert_reconcile_engine_v2: { data: many } });
  globalThis.__sb = sb; makeFetch({ statuses: [204, 502] });
  const r = await post({}); const b = await r.json();
  eq(r.status, 502);
  eq(marcaArgs(calls).map((a) => a.p_postadas.map((x) => x.alert_key)), [many.slice(0, 10).map((x) => x.alert_key)]);
  eq(desfazArgs(calls).map((l) => l.map((x) => x.alert_key)), [["k10", "k11"]]);
  eq(b.fontes.engine.marked, 10);
});
await t("F04 marcação com falha transitória (57014): 503, mark_transitorio, nada reenviado nem desfeito", async () => {
  const { sb, calls } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ alert_key: "k1" })] },
    ob_alert_marcar_postado: { error: { message: "canceling statement due to statement timeout", code: "57014" } } });
  globalThis.__sb = sb; const f = makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 503); eq(b.ok, false);
  eq(b.fontes.engine.mark_transitorio, true); ok(b.fontes.engine.mark_error.includes("statement timeout"));
  eq(f.n, 1, "o Discord foi chamado uma vez só"); eq(desfazArgs(calls), [], "nada desfeito");
  eq(b.fontes.engine.posted, 1);
});
await t("F05 marcação com falha de configuração (42883): 500, mark_transitorio false", async () => {
  const { sb } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_email: { data: [tr({ alert_key: "bounce_bloqueio:c1" })] },
    ob_alert_marcar_postado: { error: { message: "function public.ob_alert_marcar_postado(text, jsonb) does not exist", code: "42883" } } });
  globalThis.__sb = sb; makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); eq(b.fontes.email.mark_transitorio, false); eq(b.fontes.engine.ok, true);
});
await t("F06 a RPC devolve linha não encontrada: 500 com a falha no corpo (não é transitório)", async () => {
  const { sb } = makeSb({ ...RPC_OK,
    ob_alert_reconcile_engine_v2: { data: [tr({ alert_key: "k1" })] },
    ob_alert_marcar_postado: { data: { marcadas: 0, falhas: [{ alert_key: "k1", transition: "open", erro: "linha do log não encontrada" }] } } });
  globalThis.__sb = sb; makeFetch();
  const r = await post({}); const b = await r.json();
  eq(r.status, 500); eq(b.fontes.engine.mark_transitorio, false); ok(b.fontes.engine.mark_error.includes("linha do log"));
});
await t("F07 erro de rede sem código (fetch failed) é transitório; PGRST202 não é", async () => {
  const run = async (err) => {
    const { sb } = makeSb({ ...RPC_OK, ob_alert_reconcile_engine_v2: { data: [tr({ alert_key: "k1" })] }, ob_alert_marcar_postado: { error: err } });
    globalThis.__sb = sb; makeFetch();
    const r = await post({}); return [r.status, (await r.json()).fontes.engine.mark_transitorio];
  };
  eq(await run({ message: "TypeError: fetch failed", code: "" }), [503, true]);
  eq(await run({ message: "Could not find the function", code: "PGRST202" }), [500, false]);
});

// ── placar, com guarda de contagem --------------------------------------------
const ESPERADAS = 58;
const total = pass + fails.length;
console.log(`\n${pass}/${ESPERADAS} PASS`);
if (total !== ESPERADAS) {
  console.log(`SUITE INCOMPLETA: rodaram ${total} de ${ESPERADAS} asserções. Não leia como placar.`);
  process.exit(1);
}
if (fails.length) { console.log("FALHARAM:\n - " + fails.join("\n - ")); process.exit(1); }
