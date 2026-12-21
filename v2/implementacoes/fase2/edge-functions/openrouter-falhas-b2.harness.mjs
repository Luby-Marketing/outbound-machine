// openrouter-falhas-b2.harness.mjs — harness local da tarefa 13.0 de prd-alertas-acionaveis, etapa B2 (subtarefa 13.4):
// ob-profile-insights v4 (classifica pelo bloco comum + registra + max_tokens) e ob-eng-scan-posts v21, ob-li-engage v22 e
// ob-cx-ai v19 (so passam a REGISTRAR cada chamada ao OpenRouter em ob_ia_chamadas; o comportamento delas nao muda).
// Nao toca producao: roda os BYTES dos espelhos (e, para comparar, os publicados anteriores *.rollback.ts) no Node 24
// (stripTypeScriptTypes), com um Deno falso (Deno.serve captura o handler), um fetch falso (OpenRouter e Unipile de cada
// cenario) e um supabase-js falso cuja RPC ob_ia_chamada_registrar aplica as regras da migracao
// alertas_14_openrouter_registro.sql (chaves permitidas, codigo conhecido, natureza = a do codigo, ref_id uuid).
// Unicas trocas no texto: a linha `import { createClient } from "https://esm.sh/..."` vira a leitura do cliente falso, e no
// fim do arquivo carregado entra um `export { ... }` das funcoes internas que o teste chama direto (screenPost, callLlm,
// handlePrepare, chamar, pontuarUm) - so a costura de teste, o corpo das funcoes e o do arquivo.
// O que prova, por edge: sucesso registra `ok` (com tokens, custo, max_tokens, acao e ref_id); 402 registra `sem_credito`;
// 200 com error 402 no corpo, 402 em voo com Retry-After, 403 de moderacao, 429, 502, timeout, rede e corpo ilegivel
// registram o codigo certo; erro/excecao/rejeicao/pendura da RPC nao quebram nem atrasam a edge; nenhum texto de pessoa,
// prompt ou resposta no que e gravado nem no log do registro; e, nas tres que ja classificavam, o MESMO resultado (retorno,
// erro lancado e pedido ao OpenRouter) que o publicado anterior em todos os cenarios.
// Uso (na pasta v2/implementacoes/fase2/edge-functions/; Node >= 24):
//   node openrouter-falhas-b2.harness.mjs > openrouter-falhas-b2.harness.saida.txt
// Mutantes: B2_SRC_PERFIL / B2_SRC_SCAN / B2_SRC_ENGAGE / B2_SRC_CXAI apontam para uma copia sabotada
// (openrouter-falhas-b2.mutantes.py).
import { readFileSync, writeFileSync, mkdirSync, rmSync } from "node:fs";
import { join, dirname } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath, pathToFileURL } from "node:url";
import { stripTypeScriptTypes } from "node:module";

const AQUI = dirname(fileURLToPath(import.meta.url));
const IMPL = join(AQUI, "..", "..");
const TMP = join(tmpdir(), `obh13b2-${process.pid}`);
mkdirSync(TMP, { recursive: true });
const IMPORT = 'import { createClient } from "https://esm.sh/@supabase/supabase-js@2";';

const SRC = {
  perfil: process.env.B2_SRC_PERFIL ?? join(AQUI, "ob-profile-insights", "index.ts"),
  perfil_rb: join(AQUI, "ob-profile-insights", "ob-profile-insights.v23.rollback.ts"),
  scan: process.env.B2_SRC_SCAN ?? join(IMPL, "engajamento", "edge-functions", "ob-eng-scan-posts", "index.ts"),
  scan_rb: join(IMPL, "engajamento", "edge-functions", "ob-eng-scan-posts", "ob-eng-scan-posts.v19.rollback.ts"),
  engage: process.env.B2_SRC_ENGAGE ?? join(IMPL, "engajamento", "edge-functions", "ob-li-engage", "index.ts"),
  engage_rb: join(IMPL, "engajamento", "edge-functions", "ob-li-engage", "index.v21.rollback.ts"),
  cx: process.env.B2_SRC_CXAI ?? join(IMPL, "conexoes", "edge-functions", "ob-cx-ai", "index.ts"),
  cx_rb: join(IMPL, "conexoes", "edge-functions", "ob-cx-ai", "ob-cx-ai.v18.rollback.ts"),
  gen: join(AQUI, "gen-li-copy", "index.ts"),
};

// ── dados de pessoa FICTICIOS: se algum aparecer no que e gravado ou no log do registro, a assercao LGPD reprova
const LEAD = { nome: "Fulana", sobrenome: "Zzt13", empresa: "Empresa Zzt13", url: "https://www.linkedin.com/in/zzt13-fulana", ident: "zzt13-fulana" };
const TEXTO_MODELO = "texto gerado pelo modelo zzt13";
const TEXTO_POST = "Post da Fulana Zzt13 sobre a empresa";
const PII = [LEAD.nome, LEAD.sobrenome, LEAD.empresa, LEAD.url, LEAD.ident, "zzt13", TEXTO_MODELO, "sk-or-"];

// ── regras do banco (alertas_14_openrouter_registro.sql)
const NAT = { ok: "ok" };
for (const c of ["sem_credito", "limite_da_chave", "orcamento", "chave_recusada", "modelo_indisponivel", "pedido_recusado", "secret_ausente"]) NAT[c] = "configuracao";
for (const c of ["orcamento_em_voo", "limite_de_requisicoes", "provedor_fora", "tempo_esgotado", "falha_de_rede", "resposta_sem_campo"]) NAT[c] = "transitorio";
const CHAVES_REG = new Set(["edge", "acao", "modelo", "http", "codigo", "natureza", "limit_source", "retry_after_s", "tokens_in", "tokens_out", "max_tokens", "custo", "ref_id"]);
const RE_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// ── placar
let total = 0, falhas = 0;
const linhas = [];
function ok(cond, nome, detalhe = "") {
  total++;
  if (cond) linhas.push(`  ok   ${nome}`);
  else { falhas++; linhas.push(`  FALHA ${nome}${detalhe ? `  -> ${detalhe}` : ""}`); }
}
function secao(t) { linhas.push(`\n== ${t}`); }
const semPII = (s) => !PII.some((p) => String(s).includes(p));

// ── console capturado
let LOGS = [];
for (const k of ["log", "info", "warn", "error", "debug"]) {
  console[k] = (...a) => { LOGS.push(a.map((x) => (typeof x === "string" ? x : JSON.stringify(x))).join(" ")); };
}
const escreve = (s) => process.stdout.write(s + "\n");

// ── EdgeRuntime.waitUntil falso
let ESPERAS = [];
globalThis.EdgeRuntime = { waitUntil: (p) => { ESPERAS.push(p); } };

// ── supabase-js falso
function novoSb({ registro = "ok", tabelas = {}, rpcs = {}, lancaEm = null } = {}) {
  const db = { t: structuredClone(tabelas), registros: [], recusados: [], rpc: [], escritas: [] };
  class Q {
    constructor(t) { this.t = t; this.f = []; this.op = "select"; this.vals = null; this.modo = "lista"; }
    select() { return this; }
    eq(c, v) { this.f.push((r) => r[c] === v); return this; }
    gt(c, v) { this.f.push((r) => r[c] > v); return this; }
    order() { return this; }
    limit() { return this; }
    maybeSingle() { this.modo = "talvez"; return this; }
    single() { this.modo = "um"; return this; }
    update(v) { this.op = "update"; this.vals = v; return this; }
    upsert(v, o) { this.op = "upsert"; this.vals = v; this.onc = o?.onConflict; return this; }
    insert(v) { this.op = "insert"; this.vals = v; return this; }
    then(a, b) { return Promise.resolve().then(() => this.exec()).then(a, b); }
    exec() {
      const lin = (db.t[this.t] ??= []);
      const casa = (r) => this.f.every((f) => f(r));
      if (this.op === "select") {
        const out = lin.filter(casa);
        if (this.modo === "lista") return { data: out, error: null };
        return { data: out[0] ? structuredClone(out[0]) : null, error: null };
      }
      db.escritas.push({ t: this.t, op: this.op, vals: structuredClone(this.vals) });
      if (this.op === "update") { lin.filter(casa).forEach((r) => Object.assign(r, structuredClone(this.vals))); return { data: null, error: null }; }
      if (this.op === "upsert" || this.op === "insert") { lin.push(structuredClone(this.vals)); return { data: null, error: null }; }
      return { data: null, error: null };
    }
  }
  const sb = {
    from: (t) => { if (t === lancaEm) throw new Error(`falha inesperada lendo ${t} de Fulana Zzt13`); return new Q(t); },
    rpc(nome, args) {
      db.rpc.push({ nome, args: structuredClone(args) });
      if (nome === "ob_ia_chamada_registrar") {
        if (registro === "lanca") throw new Error("rpc lancou: Fulana Zzt13");
        if (registro === "rejeita") return Promise.reject(new Error("rpc rejeitou: Fulana Zzt13"));
        if (registro === "pendura") return new Promise(() => {});
        if (registro === "erro") return Promise.resolve({ data: null, error: { code: "22023", message: "ob_ia_chamada_invalida: Fulana Zzt13" } });
        const p = args?.p ?? {};
        const extra = Object.keys(p).filter((k) => !CHAVES_REG.has(k));
        const recusa = extra.length ? `chave ${extra}` : !(p.codigo in NAT) ? `codigo ${p.codigo}` : ("natureza" in p && p.natureza !== NAT[p.codigo]) ? "natureza"
          : ("ref_id" in p && !RE_UUID.test(p.ref_id)) ? "ref_id" : null;
        if (recusa) { db.recusados.push({ p, recusa }); return Promise.resolve({ data: null, error: { code: "22023", message: `ob_ia_chamada_invalida: ${recusa}` } }); }
        db.registros.push(structuredClone(p));
        return Promise.resolve({ data: db.registros.length, error: null });
      }
      if (rpcs[nome]) return Promise.resolve(rpcs[nome](args));
      return Promise.resolve({ data: null, error: { code: "PGRST202", message: `rpc ${nome} nao simulada` } });
    },
  };
  return { sb, db };
}

// ── OpenRouter falso: cenarios
const okCorpo = (content, extra = {}) => ({ id: "gen-1", model: "openai/gpt-4o-mini", choices: [{ message: { content }, finish_reason: "stop", ...extra }], usage: { prompt_tokens: 812, completion_tokens: 64, cost: 0.00021 } });
const erro402 = { error: { code: 402, message: "Insufficient credits for Fulana Zzt13", metadata: { limit_source: "openrouter_credits" } } };
function cenarios(content) {
  return {
    ok: { status: 200, corpo: okCorpo(content), espera: "ok", http: 200 },
    "402_credits": { status: 402, corpo: erro402, espera: "sem_credito", http: 402, ls: "openrouter_credits" },
    "200_com_error_402": { status: 200, corpo: erro402, espera: "sem_credito", http: 402 },
    "402_em_voo_retry_after": { status: 402, corpo: { error: { code: 402, message: "in flight", metadata: { limit_source: "openrouter_in_flight_budget" } } }, headers: { "retry-after": "30" }, espera: "orcamento_em_voo", ra: 30 },
    "402_key_limit": { status: 402, corpo: { error: { code: 402, message: "key limit", metadata: { limit_source: "openrouter_key_limit" } } }, espera: "limite_da_chave" },
    "401": { status: 401, corpo: { error: { code: 401, message: "No auth credentials found" } }, espera: "chave_recusada" },
    "403_moderacao_pii": { status: 403, corpo: { error: { code: 403, message: "Your input was flagged", metadata: { reasons: ["harassment"], flagged_input: `Fulana Zzt13 ${TEXTO_POST}`, provider_name: "x" } } }, espera: "pedido_recusado" },
    "404_modelo": { status: 404, corpo: { error: { code: 404, message: "Model not found" } }, espera: "modelo_indisponivel" },
    "400_parametro": { status: 400, corpo: { error: { code: 400, message: "No endpoints found that support the requested parameters" } }, espera: "modelo_indisponivel" },
    "429": { status: 429, corpo: { error: { code: 429, message: "Rate limit" } }, espera: "limite_de_requisicoes" },
    "502_html": { status: 502, texto: "<html>Bad gateway</html>", espera: "provedor_fora" },
    "503_roteamento": { status: 503, corpo: { error: { code: 503, message: "No available model provider meets your routing requirements" } }, espera: "modelo_indisponivel" },
    "200_ilegivel": { status: 200, texto: "isto nao e json Fulana", espera: "resposta_sem_campo" },
    "200_sem_choices": { status: 200, corpo: { id: "x" }, espera: "resposta_sem_campo" },
    "200_cortada_length": { status: 200, corpo: okCorpo(content, { finish_reason: "length" }), espera: "resposta_sem_campo" },
    "200_choice_error": { status: 200, corpo: { choices: [{ message: { content }, finish_reason: "error", error: { code: 502, message: "provider died mid-stream" } }] }, espera: "provedor_fora", http: 502 },
    timeout: { lanca: "TimeoutError", espera: "tempo_esgotado" },
    rede: { lanca: "TypeError", espera: "falha_de_rede" },
  };
}

let PEDIDOS_OR = [];
let UNIPILE = () => ({ status: 404, corpo: { message: "rota nao simulada" } });
function instalaFetch(cen) {
  PEDIDOS_OR = [];
  globalThis.fetch = async (url, init = {}) => {
    const u = String(url);
    if (u.startsWith("https://openrouter.ai/api/v1/chat/completions")) {
      PEDIDOS_OR.push(JSON.parse(init.body));
      if (cen.lanca) { const e = new Error(`fetch falhou para Fulana Zzt13 (${cen.lanca})`); e.name = cen.lanca; throw e; }
      return new Response(cen.texto ?? JSON.stringify(cen.corpo), { status: cen.status, headers: cen.headers ?? {} });
    }
    const r = UNIPILE(u, init);
    if (r instanceof Error) throw r;
    return new Response(JSON.stringify(r.corpo), { status: r.status });
  };
}

// ── carregar um index.ts como modulo (com a costura de export)
let SERVIDO = null, nCarga = 0;
const ENV = {};
globalThis.Deno = { env: { get: (k) => ENV[k] }, serve: (h) => { SERVIDO = h; } };
async function carregar(caminho, exportar = []) {
  let src = readFileSync(caminho, "utf8");
  if (!src.includes(IMPORT)) throw new Error(`import esperado ausente em ${caminho}`);
  src = src.replace(IMPORT, "const createClient = (..._a) => globalThis.__SB;");
  if (exportar.length) src += `\nexport { ${exportar.join(", ")} };\n`;
  const js = stripTypeScriptTypes(src, { mode: "strip" });
  const arq = join(TMP, `m${nCarga++}.mjs`);
  writeFileSync(arq, js);
  SERVIDO = null;
  const m = await import(pathToFileURL(arq).href);
  return { m, handler: SERVIDO };
}

const espera = (ms) => new Promise((r) => setTimeout(r, ms));
async function comTeto(p, ms) {
  let t;
  const r = await Promise.race([p.then((v) => ({ v }), (e) => ({ e })), new Promise((res) => { t = setTimeout(() => res({ pendurou: true }), ms); })]);
  clearTimeout(t);
  return r;
}
const descreve = (r) => r.pendurou ? "PENDUROU" : r.e ? `throw ${r.e?.constructor?.name}:${r.e?.message}` : `ret ${JSON.stringify(r.v)}`;

// ── conferencias comuns de um registro
function confereRegistro(db, rotulo, edge, cen, extra = {}) {
  const regs = db.registros;
  ok(db.recusados.length === 0, `${rotulo}: nenhuma linha recusada pela RPC`, JSON.stringify(db.recusados));
  ok(regs.length === 1, `${rotulo}: exatamente 1 registro`, `n=${regs.length}`);
  const p = regs[0] ?? {};
  ok(p.edge === edge && p.codigo === cen.espera && p.natureza === NAT[cen.espera], `${rotulo}: codigo ${cen.espera} (${NAT[cen.espera]})`, JSON.stringify(p));
  if (cen.http !== undefined) ok(p.http === cen.http, `${rotulo}: http ${cen.http}`, String(p.http));
  if (cen.ls) ok(p.limit_source === cen.ls, `${rotulo}: limit_source`, String(p.limit_source));
  if (cen.ra) ok(p.retry_after_s === cen.ra, `${rotulo}: retry_after_s`, String(p.retry_after_s));
  for (const [k, v] of Object.entries(extra)) ok(p[k] === v, `${rotulo}: ${k} = ${v}`, String(p[k]));
  ok(semPII(JSON.stringify(regs)), `${rotulo}: nada de pessoa/prompt/resposta no registro`, JSON.stringify(regs));
  const logReg = LOGS.filter((l) => l.includes("registro_ia"));
  ok(logReg.every((l) => /^[a-z-]+ passo=registro_ia codigo=[a-z_]+ erro=[A-Za-z0-9_.:?-]+$/.test(l) && semPII(l)), `${rotulo}: log do registro so com codigos`, JSON.stringify(logReg));
}

// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
// 0. Blocos identicos (texto)
// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
secao("0. blocos identicos e costura");
const recorta = (s, ini, fim) => { const a = s.indexOf(ini); const b = s.indexOf(fim, a); return a < 0 || b < 0 ? null : s.slice(a, b + fim.length); };
const txt = Object.fromEntries(Object.entries(SRC).map(([k, v]) => [k, readFileSync(v, "utf8")]));
const BLOCO_GEN = recorta(txt.gen, "// ── IA: chamada ao OpenRouter, classificador e registro", "// ── IA: fim");
ok(!!BLOCO_GEN && recorta(txt.perfil, "// ── IA: chamada ao OpenRouter, classificador e registro", "// ── IA: fim") === BLOCO_GEN,
  "ob-profile-insights: bloco comum byte a byte o da gen-li-copy");
const BL = (s) => recorta(s, "// ── IA registro: cada chamada ao OpenRouter", "// ── IA registro: fim");
ok(!!BL(txt.scan) && BL(txt.scan) === BL(txt.engage) && BL(txt.engage) === BL(txt.cx), "bloco 'IA registro' identico nas tres edges");
const fn = (s, nome) => recorta(s, `export function ${nome}(`, "\n}\n");
ok(!!fn(txt.gen, "classificarOpenRouter") && fn(BL(txt.scan) ?? "", "classificarOpenRouter") === fn(txt.gen, "classificarOpenRouter"),
  "classificarOpenRouter do bloco de registro = o do bloco comum (gen-li-copy)");
for (const re of ["RE_CONTEUDO", "RE_CONTA_403", "RE_POLITICA", "RE_PARAMETRO"]) {
  const linha = (s) => s.split("\n").find((l) => l.startsWith(`const ${re} =`));
  ok(!!linha(txt.gen) && linha(BL(txt.scan) ?? "") === linha(txt.gen), `${re} = o do bloco comum`);
}
for (const [k, v] of Object.entries(SRC)) {
  const b = readFileSync(v);
  ok(!b.includes(13), `${k}: sem CR (LF)`);
}
ok(txt.scan.includes("verdict = await screenPost(screen, p.text, sb, target_id);"), "scan: a triagem passa sb e target_id (ref_id) ao screenPost");
ok((txt.cx.match(/  if \(!Deno\.env\.get\("OPENROUTER_API_KEY"\)\) registrarChamadaIA\(c\.sb, ACTOR, null, null, registroSemChamadaIA\("secret_ausente"\), null, null\);\n  const key = Deno\.env\.get\("OPENROUTER_API_KEY"\);\n  if \(!key\) return falhar\(/g) ?? []).length === 3,
  "cx-ai: a falta da OPENROUTER_API_KEY registra secret_ausente nas tres acoes (score, copy, voice)");
ok((txt.cx.match(/\{ sb: c\.sb, ref: id \}\);/g) ?? []).length === 4 && (txt.cx.match(/\{ sb: c\.sb, ref: null \}\);/g) ?? []).length === 1,
  "cx-ai: as 5 chamadas passam o registro (4 com o item_id da pessoa, a voz sem pessoa)");

// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
// 1. As funcoes do bloco de registro (de cada uma das tres edges)
// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
secao("1. funcoes do bloco de registro");
const SCAN = await carregar(SRC.scan, ["screenPost"]);
const SCAN_RB = await carregar(SRC.scan_rb, ["screenPost"]);
const ENG = await carregar(SRC.engage, ["callLlm", "handlePrepare"]);
const ENG_RB = await carregar(SRC.engage_rb, ["callLlm"]);
const CX = await carregar(SRC.cx, ["chamar", "pontuarUm"]);
const CX_RB = await carregar(SRC.cx_rb, ["chamar", "pontuarUm"]);
for (const [nome, mod] of [["scan", SCAN.m], ["engage", ENG.m], ["cx", CX.m]]) {
  for (const [cn, cen] of Object.entries(cenarios('{"x":1}'))) {
    if (cen.lanca) {
      const e = new Error("x"); e.name = cen.lanca;
      ok(mod.registroDaExcecaoIA(e).codigo === cen.espera, `${nome}: excecao ${cen.lanca} -> ${cen.espera}`);
      continue;
    }
    const r = mod.registroDaRespostaIA(cen.status, cen.texto ?? JSON.stringify(cen.corpo), cen.headers?.["retry-after"] ?? null);
    ok(r.codigo === cen.espera, `${nome}: ${cn} -> ${cen.espera}`, r.codigo);
    if (cen.corpo) ok(mod.registroDaRespostaIA(cen.status, cen.corpo, cen.headers?.["retry-after"] ?? null).codigo === cen.espera, `${nome}: ${cn} (corpo ja lido) -> ${cen.espera}`);
  }
  for (const c of Object.keys(NAT)) ok(mod.naturezaIA(c) === NAT[c], `${nome}: naturezaIA(${c}) = ${NAT[c]} (a do banco)`);
  // registrar: chaves, validacoes, nunca lanca, waitUntil
  for (const modo of ["ok", "erro", "lanca", "rejeita", "pendura"]) {
    LOGS = []; ESPERAS = [];
    const { sb, db } = novoSb({ registro: modo });
    let lancou = null, p = null;
    try { p = mod.registrarChamadaIA(sb, "ob-teste", "prompt-v1", "openai/gpt-4o-mini", mod.registroDaRespostaIA(402, JSON.stringify(erro402), null), 300, "11111111-1111-4111-8111-111111111111"); } catch (e) { lancou = e; }
    ok(lancou === null, `${nome}: registrar com RPC '${modo}' nao lanca`);
    const fim = await comTeto(p ?? Promise.resolve(), 300);
    ok(modo === "pendura" ? fim.pendurou === true : (!fim.e && !fim.pendurou), `${nome}: registrar com RPC '${modo}' ${modo === "pendura" ? "fica pendente sem segurar ninguem" : "resolve sem rejeitar"}`);
    ok(ESPERAS.length === 1, `${nome}: RPC '${modo}' entregue ao EdgeRuntime.waitUntil`, `n=${ESPERAS.length}`);
    if (modo === "ok") ok(db.registros.length === 1 && db.registros[0].codigo === "sem_credito" && db.registros[0].max_tokens === 300 && db.registros[0].acao === "prompt-v1" && db.registros[0].ref_id === "11111111-1111-4111-8111-111111111111", `${nome}: registro com acao, max_tokens e ref_id`, JSON.stringify(db.registros));
    if (modo === "erro" || modo === "lanca" || modo === "rejeita") {
      ok(LOGS.length === 1 && /^ob-teste passo=registro_ia codigo=sem_credito erro=(22023|excecao)$/.test(LOGS[0]), `${nome}: RPC '${modo}' vira uma linha de log so com codigos`, JSON.stringify(LOGS));
    }
  }
  {
    const { sb, db } = novoSb();
    await mod.registrarChamadaIA(sb, "ob-teste", "acao com espaco Fulana", "modelo invalido Fulana", mod.registroSemChamadaIA("ok"), 0, "nao-e-uuid Fulana");
    const p = db.registros[0] ?? {};
    ok(db.registros.length === 1 && db.recusados.length === 0 && !("acao" in p) && !("modelo" in p) && !("ref_id" in p) && !("max_tokens" in p) && semPII(JSON.stringify(p)),
      `${nome}: acao/modelo/ref_id/max_tokens fora do formato ficam de fora (a linha entra, sem texto livre)`, JSON.stringify({ p, recusados: db.recusados }));
  }
}

// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
// 2. ob-eng-scan-posts: screenPost
// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
secao("2. ob-eng-scan-posts (screenPost)");
const TARGET = "22222222-2222-4222-8222-222222222222";
const CFG_SCAN = { prompt: `Triagem: {{post_text}}`, model: "openai/gpt-4o-mini", temperature: 0 };
async function rodaScan(mod, cen, sb) {
  instalaFetch(cen);
  LOGS = []; ESPERAS = [];
  const r = await comTeto(mod.screenPost(CFG_SCAN, TEXTO_POST, sb, TARGET), 1500);
  return { r, pedidos: PEDIDOS_OR.slice() };
}
ENV.OPENROUTER_API_KEY = "sk-or-teste";
for (const [cn, cen] of Object.entries(cenarios('{"safe":true,"screen_reason":null,"post_summary":"resumo"}'))) {
  const novo = novoSb();
  const a = await rodaScan(SCAN.m, cen, novo.sb);
  await espera(5);
  confereRegistro(novo.db, `scan ${cn}`, "ob-eng-scan-posts", cen, { acao: "eng-screen-post-v1", ref_id: TARGET, max_tokens: 300, modelo: "openai/gpt-4o-mini" });
  if (cen.espera === "ok") ok(novo.db.registros[0]?.tokens_in === 812 && novo.db.registros[0]?.tokens_out === 64 && novo.db.registros[0]?.custo === 0.00021, "scan ok: tokens e custo no registro");
  const b = await rodaScan(SCAN_RB.m, cen, novoSb().sb);
  ok(descreve(a.r) === descreve(b.r), `scan ${cn}: mesmo resultado que o publicado v19`, `${descreve(a.r)} x ${descreve(b.r)}`);
  ok(JSON.stringify(a.pedidos) === JSON.stringify(b.pedidos), `scan ${cn}: mesmo pedido ao OpenRouter que o v19`);
}
for (const modo of ["erro", "lanca", "rejeita", "pendura"]) {
  for (const cn of ["ok", "402_credits"]) {
    const cen = cenarios('{"safe":true,"screen_reason":null,"post_summary":"resumo"}')[cn];
    const a = await rodaScan(SCAN.m, cen, novoSb({ registro: modo }).sb);
    const b = await rodaScan(SCAN_RB.m, cen, novoSb().sb);
    ok(!a.r.pendurou && descreve(a.r) === descreve(b.r), `scan ${cn} com RPC '${modo}': a triagem nao quebra nem espera (mesmo resultado do v19)`, `${descreve(a.r)} x ${descreve(b.r)}`);
  }
}
{
  delete ENV.OPENROUTER_API_KEY;
  const novo = novoSb();
  const a = await rodaScan(SCAN.m, cenarios("{}").ok, novo.sb);
  const b = await rodaScan(SCAN_RB.m, cenarios("{}").ok, novoSb().sb);
  ok(novo.db.registros[0]?.codigo === "secret_ausente" && novo.db.registros[0]?.ref_id === TARGET && descreve(a.r) === descreve(b.r) && a.pedidos.length === 0, "scan sem a chave: registra secret_ausente e lanca o mesmo erro, sem chamar");
  ENV.OPENROUTER_API_KEY = "sk-or-teste";
}
{
  // MI1 da review da B2 (v21): conteudo que nao e JSON valido no meio do objeto - o SyntaxError do V8 cita o trecho
  const cen = { status: 200, corpo: okCorpo(`{"safe": true, "post_summary": ${LEAD.nome} ${LEAD.sobrenome}}`), espera: "ok" };
  const a = await rodaScan(SCAN.m, cen, novoSb().sb);
  const b = await rodaScan(SCAN_RB.m, cen, novoSb().sb);
  ok(a.r.e && /^triagem ilegivel \[finish=stop chars=\d+ choices=1 provider=\?\]: json_invalido$/.test(a.r.e.message) && semPII(a.r.e.message),
    "scan MI1: triagem ilegivel sai com json_invalido, sem trecho da resposta", a.r.e?.message);
  ok(b.r.e && !semPII(b.r.e.message), "scan MI1: (controle) o v19/v20 citava a resposta no erro");
  ok(txt.scan.includes('error: e instanceof SyntaxError ? "json_invalido" : String(e) }));'),
    "scan MI1: o console.warn da triagem troca SyntaxError (r.json do corpo ilegivel) por json_invalido");
}

// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
// 3. ob-li-engage: callLlm (+ handlePrepare guarda a matricula; preview nao registra)
// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
secao("3. ob-li-engage (callLlm)");
const ENR = "33333333-3333-4333-8333-333333333333";
const CFG_ENG = { promptId: "li-comment-writer-v1", prompt: "Escreva sobre {{post_text}}", model: "anthropic/claude-haiku-5.5", temperature: 0.4, updatedAt: null, readAt: "x" };
const ctxEng = (sb, readOnly = false) => ({ sb, unipileKey: "u", startedAt: Date.now(), calls: { unipile: 0, llm: 0 }, prompts: new Map(), action: readOnly ? "preview" : "prepare", readOnly, ...(readOnly ? {} : { iaRef: ENR }) });
async function rodaEng(mod, cen, ctx) {
  instalaFetch(cen);
  LOGS = []; ESPERAS = [];
  const r = await comTeto(mod.callLlm(ctx, CFG_ENG, { post_text: TEXTO_POST }, 700), 1500);
  return { r, pedidos: PEDIDOS_OR.slice() };
}
for (const [cn, cen] of Object.entries(cenarios('{"comment":"ok"}'))) {
  const novo = novoSb();
  const a = await rodaEng(ENG.m, cen, ctxEng(novo.sb));
  await espera(5);
  confereRegistro(novo.db, `engage ${cn}`, "ob-li-engage", cen, { acao: "li-comment-writer-v1", ref_id: ENR, max_tokens: 700, modelo: "anthropic/claude-haiku-5.5" });
  const rb = ctxEng(novoSb().sb); delete rb.iaRef;
  const b = await rodaEng(ENG_RB.m, cen, rb);
  ok(descreve(a.r) === descreve(b.r), `engage ${cn}: mesmo resultado que o publicado v21`, `${descreve(a.r)} x ${descreve(b.r)}`);
  ok(JSON.stringify(a.pedidos) === JSON.stringify(b.pedidos), `engage ${cn}: mesmo pedido ao OpenRouter que o v21`);
  const ro = novoSb();
  const c = await rodaEng(ENG.m, cen, ctxEng(ro.sb, true));
  ok(ro.db.rpc.length === 0 && descreve(c.r) === descreve(b.r), `engage ${cn} no preview (somente leitura): nada registrado, mesmo resultado`);
}
for (const modo of ["erro", "lanca", "rejeita", "pendura"]) {
  for (const cn of ["ok", "402_credits", "200_ilegivel"]) {
    const cen = cenarios('{"comment":"ok"}')[cn];
    const a = await rodaEng(ENG.m, cen, ctxEng(novoSb({ registro: modo }).sb));
    const rb = ctxEng(novoSb().sb); delete rb.iaRef;
    const b = await rodaEng(ENG_RB.m, cen, rb);
    ok(!a.r.pendurou && descreve(a.r) === descreve(b.r), `engage ${cn} com RPC '${modo}': nao quebra nem espera (mesmo resultado do v21)`, `${descreve(a.r)} x ${descreve(b.r)}`);
  }
}
{
  delete ENV.OPENROUTER_API_KEY;
  const novo = novoSb();
  const a = await rodaEng(ENG.m, cenarios("{}").ok, ctxEng(novo.sb));
  ok(novo.db.registros[0]?.codigo === "secret_ausente" && novo.db.registros[0]?.ref_id === ENR && a.r.e?.message === "OPENROUTER_API_KEY ausente" && a.pedidos.length === 0, "engage sem a chave: registra secret_ausente e lanca o mesmo erro");
  const ro = novoSb();
  await rodaEng(ENG.m, cenarios("{}").ok, ctxEng(ro.sb, true));
  ok(ro.db.rpc.length === 0, "engage sem a chave no preview: nada registrado");
  ENV.OPENROUTER_API_KEY = "sk-or-teste";
}
{
  const { sb } = novoSb();
  const ctx = { sb, unipileKey: "u", startedAt: Date.now(), calls: { unipile: 0, llm: 0 }, prompts: new Map(), action: "prepare", readOnly: false };
  const resp = await ENG.m.handlePrepare(ctx, ENR, "44444444-4444-4444-8444-444444444444");
  ok(ctx.iaRef === ENR && resp.status === 404, "handlePrepare guarda a matricula como ref_id do registro (antes de carregar o passo)", `${ctx.iaRef} ${resp.status}`);
}

// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
// 4. ob-cx-ai: chamar e pontuarUm
// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
secao("4. ob-cx-ai (chamar, pontuarUm)");
const ITEM = "55555555-5555-4555-8555-555555555555";
const CFG_CX = { id: "ob_cx_score_v9", model: "anthropic/claude-haiku-5.5", temperature: null, prompt: "Oferta {{oferta}} pessoa {{pessoa}}", raciocinio: true };
async function rodaCx(mod, cen, reg) {
  instalaFetch(cen);
  LOGS = []; ESPERAS = [];
  const r = await comTeto(mod.chamar("sk-or-teste", CFG_CX, `pessoa ${LEAD.nome} ${LEAD.sobrenome}`, { type: "json_object" }, 2000, 25000, reg), 1500);
  return { r, pedidos: PEDIDOS_OR.slice() };
}
for (const [cn, cen] of Object.entries(cenarios('{"nota":80}'))) {
  const novo = novoSb();
  const a = await rodaCx(CX.m, cen, { sb: novo.sb, ref: ITEM });
  await espera(5);
  confereRegistro(novo.db, `cx ${cn}`, "ob-cx-ai", cen, { acao: "ob_cx_score_v9", ref_id: ITEM, max_tokens: 2000, modelo: "anthropic/claude-haiku-5.5" });
  const b = await rodaCx(CX_RB.m, cen, undefined);
  ok(descreve(a.r) === descreve(b.r), `cx ${cn}: mesmo resultado que o publicado v18`, `${descreve(a.r)} x ${descreve(b.r)}`);
  ok(JSON.stringify(a.pedidos) === JSON.stringify(b.pedidos), `cx ${cn}: mesmo pedido ao OpenRouter que o v18`);
  const sem = novoSb();
  const c = await rodaCx(CX.m, cen, null);
  ok(sem.db.rpc.length === 0 && descreve(c.r) === descreve(b.r), `cx ${cn} sem registro (reg null): mesmo resultado`);
}
for (const modo of ["erro", "lanca", "rejeita", "pendura"]) {
  for (const cn of ["ok", "402_credits", "timeout"]) {
    const cen = cenarios('{"nota":80}')[cn];
    const a = await rodaCx(CX.m, cen, { sb: novoSb({ registro: modo }).sb, ref: ITEM });
    const b = await rodaCx(CX_RB.m, cen, undefined);
    ok(!a.r.pendurou && descreve(a.r) === descreve(b.r), `cx ${cn} com RPC '${modo}': nao quebra nem espera (mesmo resultado do v18)`, `${descreve(a.r)} x ${descreve(b.r)}`);
  }
}
{
  // pelo ponto de uso: pontuarUm passa o item_id da pessoa como ref_id, e o resultado e o do v18
  const PESSOA = { nome: LEAD.nome, cargo: "CTO", empresa: LEAD.empresa };
  for (const cn of ["ok", "402_credits"]) {
    const cen = cenarios(JSON.stringify({ nota: 80, justificativa: "Cargo de CTO.", evidencias: [] }))[cn];
    const novo = novoSb();
    instalaFetch(cen); LOGS = [];
    const c = { sb: novo.sb, key: "sk-or-teste", t0: Date.now(), now: Date.now };
    const a = await comTeto(CX.m.pontuarUm(c, CFG_CX, { ...CFG_CX, id: "ob_cx_score_juiz_v3" }, { name: "Oferta" }, [], { item_id: ITEM, pessoa: PESSOA }), 1500);
    instalaFetch(cen);
    const b = await comTeto(CX_RB.m.pontuarUm({ sb: novoSb().sb, key: "sk-or-teste", t0: Date.now(), now: Date.now }, CFG_CX, { ...CFG_CX, id: "ob_cx_score_juiz_v3" }, { name: "Oferta" }, [], { item_id: ITEM, pessoa: PESSOA }), 1500);
    await espera(5);
    ok(novo.db.registros.length >= 1 && novo.db.registros.every((r) => r.ref_id === ITEM) && novo.db.registros[0].codigo === cen.espera && novo.db.registros[0].acao === "ob_cx_score_v9",
      `cx pontuarUm ${cn}: registro com o item_id da pessoa e o prompt`, JSON.stringify(novo.db.registros));
    ok(descreve(a) === descreve(b), `cx pontuarUm ${cn}: mesmo resultado que o v18`, `${descreve(a)} x ${descreve(b)}`);
    ok(semPII(JSON.stringify(novo.db.registros)), `cx pontuarUm ${cn}: nada da pessoa no registro`);
  }
}

// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
// 5. ob-profile-insights: o handler inteiro
// ════════════════════════════════════════════════════════════════════════════════════════════════════════════════════
secao("5. ob-profile-insights (handler)");
const OUTBOX = "66666666-6666-4666-8666-666666666666";
const ANO = new Date().getUTCFullYear();
const tabelasPerfil = () => ({
  li_outbox: [{ id: OUTBOX, prompt_inputs: { person: { headline: `Head ${LEAD.nome} ${LEAD.sobrenome}`, location: "SP" } }, unipile_account_id: "acc-1", provider_id: `prov-${LEAD.ident}`, public_identifier: LEAD.ident, linkedin_url: LEAD.url, person_id: null, ob_enrollment_id: null, language: "en-US" }],
  prompts: [{ id: "li-profile-digest-v1", prompt: "Dossie {dossier} idioma {language}" }],
  prompt_configs: [{ prompt_id: "li-profile-digest-v1", llm_model: "openai/gpt-4o-mini", temperature: 0.3 }],
  ob_profile_insights: [],
});
const DIGEST = JSON.stringify({ tone: "formal", themes: ["x"], hooks: ["h"], recent_activity_summary: "r", summary: "s" });
const PERFIL = await carregar(SRC.perfil);
const PERFIL_RB = await carregar(SRC.perfil_rb);
Object.assign(ENV, { LI_PUSH_SECRET: "segredo-li", UNIPILE_API_KEY: "uk", UNIPILE_DSN: "api.unipile.test", SUPABASE_URL: "http://sb.test", SUPABASE_SERVICE_ROLE_KEY: "srk", OPENROUTER_API_KEY: "sk-or-teste" });
UNIPILE = (u) => u.includes("/posts") ? { status: 200, corpo: { items: [{ parsed_datetime: `${ANO}-03-01T10:00:00Z`, text: TEXTO_POST, reaction_counter: 3 }] } } : { status: 404, corpo: {} };
async function rodaPerfil(h, cen, opts = {}) {
  const { sb, db } = novoSb({ registro: opts.registro ?? "ok", tabelas: tabelasPerfil(), lancaEm: opts.lancaEm ?? null, rpcs: { ob_li_reserve_read: () => ({ data: "ok", error: null }) } });
  globalThis.__SB = sb;
  instalaFetch(cen);
  LOGS = []; ESPERAS = [];
  const req = new Request("http://edge/ob-profile-insights", { method: "POST", headers: { "x-li-secret": "segredo-li" }, body: JSON.stringify(opts.body ?? { outbox_id: OUTBOX }) });
  const r = await comTeto(h(req), 2000);
  const json = r.v ? await r.v.json() : null;
  return { r, json, db, pedidos: PEDIDOS_OR.slice(), status: r.v?.status };
}
for (const [cn, cen] of Object.entries(cenarios(DIGEST))) {
  const a = await rodaPerfil(PERFIL.handler, cen);
  const b = await rodaPerfil(PERFIL_RB.handler, cen);
  confereRegistro(a.db, `perfil ${cn}`, "ob-profile-insights", cen, { acao: "li-profile-digest-v1", ref_id: OUTBOX, max_tokens: 1024, modelo: "openai/gpt-4o-mini" });
  ok(a.pedidos[0]?.max_tokens === 1024, `perfil ${cn}: max_tokens 1024 no pedido`, JSON.stringify(a.pedidos[0]?.max_tokens));
  const semMax = a.pedidos.map(({ max_tokens, ...x }) => x);
  ok(JSON.stringify(semMax) === JSON.stringify(b.pedidos), `perfil ${cn}: o pedido so ganhou max_tokens (resto igual ao v23)`);
  const espelho = (db) => db.escritas.filter((e) => e.t === "li_outbox").map((e) => JSON.stringify(e.vals.prompt_inputs?.insights));
  const cache = (db) => db.escritas.filter((e) => e.t === "ob_profile_insights").map((e) => JSON.stringify(e.vals.digest));
  if (cen.espera === "ok") {
    ok(a.json?.ok === true && a.json?.distill_error === null && a.json?.digest?.tone === "formal", `perfil ${cn}: digest gerado`, JSON.stringify(a.json));
    ok(JSON.stringify(espelho(a.db)) === JSON.stringify(espelho(b.db)) && JSON.stringify(cache(a.db)) === JSON.stringify(cache(b.db)), `perfil ${cn}: mesmo cache e espelho que o v23`);
  } else {
    const esperado = new RegExp(`^ob-profile-insights: openrouter ${cen.espera} \\(`);
    ok(a.json?.ok === true && a.json?.digest === null && esperado.test(a.json?.distill_error ?? ""), `perfil ${cn}: distill_error com a causa real`, a.json?.distill_error);
    ok(semPII(a.json?.distill_error ?? "") && semPII(a.json?.posts_error ?? ""), `perfil ${cn}: nada de pessoa no erro`);
    ok(JSON.stringify(espelho(a.db)) === JSON.stringify(["{}"]) && cache(a.db).length === 0,
      `perfil ${cn}: a pessoa nao vai a erro (espelho insights={}, sem cache - a copy sai sem a analise)`);
    if (cache(b.db).length === 0) ok(JSON.stringify(espelho(a.db)) === JSON.stringify(espelho(b.db)), `perfil ${cn}: mesmo espelho que o v23`);
    else ok(["200_cortada_length", "200_choice_error"].includes(cn), `perfil ${cn}: diferenca INTENCIONAL - o v23 aproveitava conteudo parcial (finish_reason length/error) como digest; o v4 nao (regra M2 do bloco comum)`);
  }
}
{
  const cen = cenarios(JSON.stringify({ themes: ["sem tone"] })).ok;
  const a = await rodaPerfil(PERFIL.handler, cen);
  ok(a.db.registros[0]?.codigo === "resposta_sem_campo" && /openrouter resposta_sem_campo \(200\)/.test(a.json?.distill_error ?? ""), "perfil: resposta sem `tone` registra resposta_sem_campo", JSON.stringify(a.db.registros));
}
for (const modo of ["erro", "lanca", "rejeita"]) {
  const a = await rodaPerfil(PERFIL.handler, cenarios(DIGEST).ok, { registro: modo });
  ok(a.status === 200 && a.json?.digest?.tone === "formal", `perfil com RPC '${modo}': a edge segue e entrega o digest`, JSON.stringify(a.json));
  ok(LOGS.filter((l) => l.includes("registro_ia")).every(semPII), `perfil com RPC '${modo}': log sem dado de pessoa`);
}
{
  delete ENV.OPENROUTER_API_KEY;
  const a = await rodaPerfil(PERFIL.handler, cenarios(DIGEST).ok);
  ok(a.db.registros[0]?.codigo === "secret_ausente" && a.db.registros[0]?.ref_id === OUTBOX && a.json?.distill_error === "OPENROUTER_API_KEY ausente" && a.pedidos.length === 0, "perfil sem a chave: registra secret_ausente, nao chama", JSON.stringify(a.json));
  ENV.OPENROUTER_API_KEY = "sk-or-teste";
}
{
  UNIPILE = (u) => { const e = new TypeError(`error sending request for url (${u})`); return e; };
  const a = await rodaPerfil(PERFIL.handler, cenarios(DIGEST).ok);
  const b = await rodaPerfil(PERFIL_RB.handler, cenarios(DIGEST).ok);
  ok(a.json?.posts_error === "TypeError" && semPII(JSON.stringify(a.json?.posts_error)), "perfil: posts_error so com o nome do erro (a mensagem do fetch cita a URL com o identificador)", a.json?.posts_error);
  ok(!semPII(b.json?.posts_error ?? ""), "perfil: (controle) o v23 vazava o identificador no posts_error");
  UNIPILE = (u) => u.includes("/posts") ? { status: 200, corpo: { items: [] } } : { status: 404, corpo: {} };
}
{
  const a = await rodaPerfil(PERFIL.handler, cenarios(DIGEST).ok, { lancaEm: "prompt_configs" });
  ok(a.json?.distill_error === "ob-profile-insights: excecao Error" && a.db.registros.length === 0, "perfil: excecao inesperada no destilador sai so pelo nome (a mensagem pode citar a pessoa)", a.json?.distill_error);
}
{
  const a = await rodaPerfil(PERFIL.handler, cenarios(DIGEST).ok, { body: { identifier: LEAD.ident } });
  ok(a.status === 400 && semPII(JSON.stringify(a.json)), "perfil: 400 sem account nao devolve o identificador", JSON.stringify(a.json));
}

// ── fim
rmSync(TMP, { recursive: true, force: true });
for (const l of linhas) escreve(l);
escreve(`\nopenrouter-falhas-b2: ${total - falhas}/${total}`);
process.exit(falhas ? 1 : 0);
