// openrouter-falhas.harness.mjs — harness local da tarefa 13.0 de prd-alertas-acionaveis (etapa A + ajustes da review):
// gen-li-copy v31, gen-email-copy v13 e ob-ia-saldo v1. Desde a review: os 403 de conteudo (M1), choices[0].error e
// finish_reason error/length (M2), 400/404/503 de parametro/politica (MI2), o freio por conta + prova unica (MI1, regra de
// alertas_14b_openrouter_freio.sql reimplementada no falso), as guardas de status do e-mail (MI3), o timeout de 60 s e o
// llm_raw_output so com codigos na falha (MI6/O1).
// Nao toca producao: roda os BYTES dos espelhos (./gen-li-copy/index.ts, ./gen-email-copy/index.ts, ./ob-ia-saldo/index.ts
// e, para comparar, os publicados anteriores *.rollback.ts) com um Deno falso (Deno.serve captura o handler), um fetch
// falso (o OpenRouter de cada cenario) e um supabase-js falso (tabelas em memoria + as RPCs ob_ia_chamada_registrar,
// ob_ia_freio e ob_ia_saldo_gravar reimplementadas com as regras da migracao alertas_14_openrouter_registro.sql).
// Unica troca no texto: a linha `import { createClient } from "https://esm.sh/..."` vira a leitura do cliente falso.
// Cenarios (as respostas "mutantes" do OpenRouter): sucesso; 200 com error 402; 402 credits; 402 em voo com e sem
// Retry-After; 402/403 key_limit; 403 guardrail; 403 moderacao; 401; 404; 400; 429; 502 HTML; 200 corpo ilegivel; 200 sem
// choices; 200 sem o campo da copy; timeout; falha de rede; freio; freio com erro no banco (falha aberta); registro com
// erro; segredo ausente. Para cada um confere codigo, natureza, error_reason/error_message, tentativa somada ou nao, o
// registro (e que ele so leva as chaves permitidas), max_tokens no pedido, e que nenhum log nem resposta leva dado de lead.
// Uso (na pasta v2/implementacoes/fase2/edge-functions/; Node >= 23.6, que le .ts sem flag):
//   node openrouter-falhas.harness.mjs > openrouter-falhas.harness.saida.txt
// Saida em 21/12/2026: openrouter-falhas.harness.saida.txt.
import { readFileSync, writeFileSync, mkdirSync, rmSync } from "node:fs";
import { join, dirname } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath, pathToFileURL } from "node:url";

const AQUI = dirname(fileURLToPath(import.meta.url));
const TMP = join(tmpdir(), `obh13-${process.pid}`);
mkdirSync(TMP, { recursive: true });
const IMPORT = 'import { createClient } from "https://esm.sh/@supabase/supabase-js@2";';

// ── dados de pessoa FICTICIOS: se algum aparecer em log ou resposta de falha, a asserção LGPD reprova
const LEAD = { nome: "Fulana", sobrenome: "Zzt13", email: "fulana.zzt13@example.invalid", empresa: "Empresa Zzt13",
               url: "https://www.linkedin.com/in/zzt13-fulana" };
const TEXTO_MODELO = "Oi Fulana, texto gerado pelo modelo zzt13";
const PII = [LEAD.nome, LEAD.sobrenome, LEAD.email, LEAD.empresa, LEAD.url, "texto gerado pelo modelo", "sk-or-"];

// ── regras do banco (alertas_14_openrouter_registro.sql), reimplementadas para o falso
const NAT = { ok: "ok" };
for (const c of ["sem_credito", "limite_da_chave", "orcamento", "chave_recusada", "modelo_indisponivel", "pedido_recusado", "secret_ausente"]) NAT[c] = "configuracao";
for (const c of ["orcamento_em_voo", "limite_de_requisicoes", "provedor_fora", "tempo_esgotado", "falha_de_rede", "resposta_sem_campo"]) NAT[c] = "transitorio";
const CONTA = new Set(["sem_credito", "limite_da_chave", "orcamento", "chave_recusada", "modelo_indisponivel", "secret_ausente"]);
const CHAVES_REG = new Set(["edge", "acao", "modelo", "http", "codigo", "natureza", "limit_source", "retry_after_s", "tokens_in", "tokens_out", "max_tokens", "custo", "ref_id"]);
const CHAVES_SALDO = new Set(["fonte", "chave", "http", "codigo", "total_credits", "total_usage", "key_limit", "limit_remaining", "limit_reset", "usage", "usage_daily", "usage_weekly", "usage_monthly", "organizacao", "chave_de_gestao", "free_tier"]);

// ── supabase-js falso
let DB = null;
function novoDb(tabelas, opts = {}) {
  const db = { t: structuredClone(tabelas), chamadas: [], saldo: [], escritas: [], sondas: {}, rpcErro: opts.rpcErro ?? {}, agora: () => Date.now() };
  class Q {
    constructor(t) { this.t = t; this.f = []; this.op = "select"; this.vals = null; this.modo = "lista"; this.retorna = false; this.lim = null; }
    select() { if (this.op !== "select") this.retorna = true; return this; }
    eq(c, v) { this.f.push([c, v]); return this; }
    order() { return this; }
    limit(n) { this.lim = n; return this; }
    maybeSingle() { this.modo = "talvez"; return this; }
    single() { this.modo = "um"; return this; }
    update(v) { this.op = "update"; this.vals = v; return this; }
    upsert(v, o) { this.op = "upsert"; this.vals = v; this.onc = o?.onConflict; return this; }
    then(ok, falha) { return Promise.resolve().then(() => this.exec()).then(ok, falha); }
    exec() {
      const linhas = (db.t[this.t] ??= []);
      const casa = (r) => this.f.every(([c, v]) => r[c] === v);
      const forma = (arr) => {
        if (this.modo === "lista") return { data: arr, error: null };
        if (arr.length === 0) return this.modo === "um" ? { data: null, error: { code: "PGRST116" } } : { data: null, error: null };
        return { data: structuredClone(arr[0]), error: null };
      };
      if (this.op === "select") { let out = linhas.filter(casa); if (this.lim) out = out.slice(0, this.lim); return forma(out); }
      if (this.op === "update") {
        const alvo = linhas.filter(casa);
        alvo.forEach((r) => Object.assign(r, structuredClone(this.vals)));
        db.escritas.push({ t: this.t, op: "update", filtro: this.f, vals: this.vals, n: alvo.length });
        return this.retorna ? forma(alvo.map((r) => ({ id: r.id }))) : { data: null, error: null };
      }
      if (this.op === "upsert") {
        const ks = (this.onc ?? "id").split(",");
        const ex = linhas.find((r) => ks.every((k) => r[k] === this.vals[k]));
        if (ex) Object.assign(ex, structuredClone(this.vals)); else linhas.push(structuredClone(this.vals));
        db.escritas.push({ t: this.t, op: "upsert", vals: this.vals });
        return { data: null, error: null };
      }
      throw new Error("op nao suportada " + this.op);
    }
  }
  db.from = (t) => new Q(t);
  db.rpc = async (nome, args) => {
    if (db.rpcErro[nome]) return { data: null, error: { code: db.rpcErro[nome], message: "erro simulado" } };
    if (nome === "ob_ia_chamada_registrar") {
      const p = args?.p ?? {};
      const extra = Object.keys(p).filter((k) => !CHAVES_REG.has(k));
      if (extra.length) return { data: null, error: { code: "22023", message: "chave nao permitida " + extra } };
      if (!NAT[p.codigo]) return { data: null, error: { code: "22023", message: "codigo desconhecido" } };
      if ("natureza" in p && p.natureza !== NAT[p.codigo]) return { data: null, error: { code: "22023", message: "natureza" } };
      db.chamadas.push({ ...p, natureza: NAT[p.codigo], ts: db.agora() });
      return { data: db.chamadas.length, error: null };
    }
    if (nome === "ob_ia_freio") {
      // = alertas_14b_openrouter_freio.sql: falha da conta freia a edge (qualquer modelo); modelo_indisponivel so o
      // modelo; vencida a janela, UMA prova por vez (vaga de 2 min); horizonte 24 h
      const agora = db.agora();
      const mod = args.p_modelo ?? null;
      const vale = (c) => c.codigo !== "modelo_indisponivel" || (c.modelo ?? null) === mod;
      const ult = db.chamadas.filter((c) => c.edge === args.p_edge && CONTA.has(c.codigo) && c.ts > agora - 24 * 3600_000 && vale(c))
        .sort((a, b) => b.ts - a.ts)[0];
      if (!ult) return { data: { frear: false }, error: null };
      const soltou = db.chamadas.some((o) => o.edge === args.p_edge && o.codigo === "ok" && o.ts > ult.ts
        && (ult.codigo !== "modelo_indisponivel" || (o.modelo ?? null) === mod));
      if (soltou) return { data: { frear: false }, error: null };
      if (ult.ts > agora - 15 * 60_000) {
        return { data: { frear: true, codigo: ult.codigo, desde: new Date(ult.ts).toISOString(), ate: new Date(ult.ts + 15 * 60_000).toISOString() }, error: null };
      }
      const k = args.p_edge + "|" + (ult.codigo === "modelo_indisponivel" ? (mod ?? "") : "*");
      if (!(db.sondas[k] > agora)) { db.sondas[k] = agora + 2 * 60_000; return { data: { frear: false, sonda: true, codigo: ult.codigo }, error: null }; }
      return { data: { frear: true, codigo: ult.codigo, aguardando_sonda: true, ate: new Date(db.sondas[k]).toISOString() }, error: null };
    }
    if (nome === "ob_ia_saldo_gravar") {
      const p = args?.p ?? {};
      const extra = Object.keys(p).filter((k) => !CHAVES_SALDO.has(k));
      if (extra.length) return { data: null, error: { code: "22023", message: "chave nao permitida " + extra } };
      db.saldo.push(p);
      return { data: db.saldo.length, error: null };
    }
    return { data: null, error: { code: "PGRST202", message: "rpc desconhecida " + nome } };
  };
  return db;
}
globalThis.__supa = { createClient: () => ({ from: (t) => DB.from(t), rpc: (n, a) => DB.rpc(n, a) }) };

// ── Deno falso
let ENV = {};
let HANDLER = null;
globalThis.Deno = { serve: (h) => { HANDLER = h; }, env: { get: (k) => ENV[k] } };

// ── AbortSignal.timeout observado (MI6/X7): guarda os ms pedidos
const TIMEOUTS = [];
const timeoutOrig = AbortSignal.timeout.bind(AbortSignal);
AbortSignal.timeout = (ms) => { TIMEOUTS.push(ms); return timeoutOrig(ms); };

// ── fetch falso: cada cenario troca RESPOSTA; registra os pedidos
let RESPOSTA = null;
let PEDIDOS = [];
globalThis.fetch = async (url, init) => {
  PEDIDOS.push({ url: String(url), corpo: init?.body ? JSON.parse(init.body) : null, auth: init?.headers?.Authorization ?? null });
  if (typeof RESPOSTA === "function") return RESPOSTA(String(url), init);
  return RESPOSTA;
};

// ── logs
const LOGS = [];
const orig = { log: console.log, warn: console.warn, error: console.error };
function capturar() { LOGS.length = 0; for (const k of ["log", "warn", "error"]) console[k] = (...a) => LOGS.push(a.map(String).join(" ")); }
function soltar() { Object.assign(console, orig); }

async function carregar(rel, nome) {
  const fonte = readFileSync(join(AQUI, rel), "utf8");
  if (fonte.split(IMPORT).length !== 2) throw new Error(`${rel}: import do supabase-js nao achado uma vez`);
  const arq = join(TMP, nome + ".ts");
  writeFileSync(arq, fonte.replace(IMPORT, "const { createClient } = (globalThis as any).__supa;"));
  HANDLER = null;
  const mod = await import(pathToFileURL(arq).href);
  if (!HANDLER) throw new Error(`${rel}: Deno.serve nao chamado`);
  return { handler: HANDLER, mod, fonte };
}

// ── placar
let total = 0, falhas = 0;
function ok(cond, msg) { total++; if (!cond) falhas++; orig.log(`${cond ? "ok  " : "FALHOU"} ${msg}`); }

// ── respostas do OpenRouter
const jsonResp = (status, corpo, headers = {}) => new Response(JSON.stringify(corpo), { status, headers: { "Content-Type": "application/json", ...headers } });
const erroOR = (code, message, metadata) => ({ error: { code, message, ...(metadata ? { metadata } : {}) } });
const usage = { prompt_tokens: 1500, completion_tokens: 180, cost: 0.00034 };
const sucessoLi = () => jsonResp(200, { choices: [{ message: { content: JSON.stringify({ first_message: TEXTO_MODELO }) }, finish_reason: "stop" }], usage });
const sucessoEm = () => jsonResp(200, { choices: [{ message: { content: JSON.stringify({ subject: "Assunto zzt13", body: TEXTO_MODELO }) } }], usage });
const timeout = () => { const e = new Error("signal timed out"); e.name = "TimeoutError"; throw e; };
const semRede = () => { throw new TypeError("fetch failed"); };

const parcial = (fr, extra = {}) => () => jsonResp(200, { choices: [{ message: { content: '{"first_message": "Oi Fulana, texto gerado pelo modelo zzt13 cort' }, finish_reason: fr, ...extra }], usage });
const MUTANTES = [
  // [nome, resposta, codigo esperado, http esperado, complemento do motivo]
  ["200 com error 402 no corpo (o caso de 21/10 e 23/11)", () => jsonResp(200, erroOR(402, "This request requires more credits", { limit_source: "openrouter_credits" })), "sem_credito", 402],
  ["402 sem credito", () => jsonResp(402, erroOR(402, "Insufficient credits", { limit_source: "openrouter_credits" })), "sem_credito", 402],
  ["402 em voo COM Retry-After", () => jsonResp(402, erroOR(402, "in-flight budget", { limit_source: "openrouter_in_flight_budget" }), { "Retry-After": "7" }), "orcamento_em_voo", 402],
  ["402 em voo SEM Retry-After", () => jsonResp(402, erroOR(402, "in-flight budget", { limit_source: "openrouter_in_flight_budget" })), "sem_credito", 402],
  ["402 limite da chave", () => jsonResp(402, erroOR(402, "key limit", { limit_source: "openrouter_key_limit" })), "limite_da_chave", 402],
  ["403 limite da chave", () => jsonResp(403, erroOR(403, "key limit", { limit_source: "openrouter_key_limit" })), "limite_da_chave", 403],
  ["403 orcamento de guardrail", () => jsonResp(403, erroOR(403, "budget", { limit_source: "guardrail_budget" })), "orcamento", 403],
  ["403 moderacao", () => jsonResp(403, erroOR(403, "Input was flagged by moderation")), "pedido_recusado", 403],
  ["401 chave recusada", () => jsonResp(401, erroOR(401, "No auth credentials found")), "chave_recusada", 401],
  ["404 modelo indisponivel", () => jsonResp(404, erroOR(404, "Not Found")), "modelo_indisponivel", 404],
  ["404 sem endpoints para o modelo", () => jsonResp(404, erroOR(404, "No endpoints found for model")), "modelo_indisponivel", 404],
  ["400 pedido recusado", () => jsonResp(400, erroOR(400, "context length exceeded")), "pedido_recusado", 400],
  ["429 limite de requisicoes", () => jsonResp(429, erroOR(429, "Rate limit exceeded"), { "Retry-After": "30" }), "limite_de_requisicoes", 429],
  ["502 com corpo HTML", () => new Response("<html>bad gateway</html>", { status: 502 }), "provedor_fora", 502],
  ["503 com error", () => jsonResp(503, erroOR(503, "provider unavailable")), "provedor_fora", 503],
  ["200 com error sem codigo numerico", () => jsonResp(200, { error: { code: "server_error", message: "x" } }), "provedor_fora", 200],
  ["200 corpo ilegivel", () => new Response("{nao e json", { status: 200 }), "resposta_sem_campo", 200],
  ["200 sem choices", () => jsonResp(200, { id: "gen-1", usage }), "resposta_sem_campo", 200],
  ["timeout", timeout, "tempo_esgotado", null],
  ["falha de rede", semRede, "falha_de_rede", null],
  // review M1: 403 de conteudo sem "moderat"/"flagged" e 403 sem sinal -> pedido_recusado (soma); so sinal de chave = conta
  ["403 content_policy_violation", () => jsonResp(403, { error: { code: 403, message: "Your request violates our content policy", type: "content_policy_violation" } }), "pedido_recusado", 403],
  ["403 refusal", () => jsonResp(403, erroOR(403, "The model refused to answer")), "pedido_recusado", 403],
  ["403 guardrail prompt injection (patterns)", () => jsonResp(403, erroOR(403, "Request blocked: prompt injection patterns detected", { patterns: ["ignore previous"] })), "pedido_recusado", 403],
  ["403 com reasons e mensagem 'Forbidden'", () => jsonResp(403, erroOR(403, "Forbidden", { reasons: ["x"], flagged_input: `${LEAD.nome} ${LEAD.email}` })), "pedido_recusado", 403],
  ["403 sem sinal nenhum", () => jsonResp(403, erroOR(403, "x")), "pedido_recusado", 403],
  ["403 guardrail com 'Forbidden' na mensagem", () => jsonResp(403, erroOR(403, "Forbidden: blocked by your organization guardrail")), "pedido_recusado", 403],
  ["403 chave desativada", () => jsonResp(403, erroOR(403, "API key is disabled")), "chave_recusada", 403],
  // review MI2: 400/404/503 de parametro, politica de dados ou roteamento = o modelo nao atende (nao soma)
  ["400 parametro nao suportado", () => jsonResp(400, erroOR(400, "max_tokens is not a supported parameter for this model")), "modelo_indisponivel", 400],
  ["400 politica de dados", () => jsonResp(400, erroOR(400, "No endpoints found matching your data policy")), "modelo_indisponivel", 400],
  ["503 roteamento", () => jsonResp(503, erroOR(503, "No available model provider that meets your routing requirements")), "modelo_indisponivel", 503],
  // review M2: erro no meio da geracao e corte no max_tokens, com conteudo parcial
  ["200 com choices[0].error e conteudo parcial", parcial("error", { error: { code: 502, message: "Provider disconnected" } }), "provedor_fora", 502, ", erro no meio da geracao"],
  ["200 com finish_reason error", parcial("error"), "provedor_fora", 200, ", erro no meio da geracao"],
  ["200 cortada no max_tokens (finish_reason length)", parcial("length"), "resposta_sem_campo", 200, ", cortada no max_tokens"],
];

function semPii(textos, msg) {
  const junto = textos.join("\n");
  const achados = PII.filter((p) => junto.includes(p));
  ok(achados.length === 0, `${msg}: sem dado de pessoa/segredo (achou: ${achados.join(",") || "nada"})`);
}

// ════════════════════════════ gen-li-copy ════════════════════════════
const fixLi = () => ({
  li_outbox: [{ id: "00000000-0000-4000-8000-0000000000a1", campaign_id: null, person_id: null, ob_enrollment_id: "e1", current_step: 1,
                prompt_version: "li-zzt13-ai-v1", language: "en-US", attempts: 2, prompt_inputs: null }],
  li_outbox_steps: [{ outbox_id: "00000000-0000-4000-8000-0000000000a1", step_no: 1, action: "message", prompt_version: "li-zzt13-ai-v1", status: "pending" }],
  prompts: [{ id: "li-zzt13-ai-v1", prompt: "Write to {lead} in {language}, max {char_limit}." }],
  prompt_configs: [{ prompt_id: "li-zzt13-ai-v1", mode: "ai", llm_model: "openai/gpt-4o-mini", temperature: 0.6, msg_char_limit: 500, note_char_limit: 300 }],
  ob_enrollments: [{ id: "e1", lead_id: "l1" }],
  ob_leads: [{ id: "l1", first_name: LEAD.nome, last_name: LEAD.sobrenome, email: LEAD.email, company: LEAD.empresa, title: "CTO", linkedin_url: LEAD.url, variables: {} }],
});
const OUTBOX_LI = "00000000-0000-4000-8000-0000000000a1";
const ENV_LI = { SUPABASE_URL: "http://falso", SUPABASE_SERVICE_ROLE_KEY: "falsa", OPENROUTER_API_KEY: "sk-or-falsa-zzt13" };

async function rodarLi(h, resposta, { env = ENV_LI, db = null } = {}) {
  DB = db ?? novoDb(fixLi());
  ENV = env; RESPOSTA = typeof resposta === "function" ? resposta : resposta; PEDIDOS = [];
  capturar();
  let res, corpo;
  try {
    res = await h(new Request("http://falso/gen-li-copy", { method: "POST", body: JSON.stringify({ outbox_id: OUTBOX_LI, step_no: 1 }) }));
    corpo = await res.text();
  } finally { soltar(); }
  return { status: res.status, corpo, json: JSON.parse(corpo), db: DB, logs: [...LOGS], pedidos: PEDIDOS };
}

orig.log("════ gen-li-copy v31 (espelho) ════");
const li = await carregar("gen-li-copy/index.ts", "gen-li-copy");
const liVelho = await carregar("gen-li-copy/gen-li-copy.v47.rollback.ts", "gen-li-copy-v47");

{ // sucesso
  const r = await rodarLi(li.handler, sucessoLi);
  const passo = r.db.t.li_outbox_steps[0], out = r.db.t.li_outbox[0], reg = r.db.chamadas;
  ok(r.status === 200 && passo.status === "copy_ready" && passo.body_text === TEXTO_MODELO, "li sucesso: 200, copy_ready, texto do modelo gravado");
  ok(out.attempts === 2, "li sucesso: tentativa intacta");
  ok(r.pedidos.length === 1 && r.pedidos[0].corpo.max_tokens === 1024 && r.pedidos[0].corpo.model === "openai/gpt-4o-mini", "li sucesso: pedido com max_tokens 1024 e o modelo do prompt_configs");
  ok(reg.length === 1 && reg[0].codigo === "ok" && reg[0].natureza === "ok" && reg[0].tokens_in === 1500 && reg[0].tokens_out === 180 && reg[0].custo === 0.00034
     && reg[0].max_tokens === 1024 && reg[0].edge === "gen-li-copy" && reg[0].acao === "li-zzt13-ai-v1" && reg[0].ref_id === OUTBOX_LI && reg[0].http === 200,
     "li sucesso: registro ok com tokens, custo, max_tokens, acao e ref_id");
  semPii(r.logs, "li sucesso: logs");
  ok(TIMEOUTS.at(-1) === 60_000, "li sucesso: a chamada ao OpenRouter usa o timeout de 60 s (OPENROUTER_TIMEOUT_MS)");
}

for (const [nome, resp, codigo, http, extra = ""] of MUTANTES) {
  const r = await rodarLi(li.handler, resp);
  const passo = r.db.t.li_outbox_steps[0], out = r.db.t.li_outbox[0], reg = r.db.chamadas;
  const conta = CONTA.has(codigo);
  const motivo = `gen_copy: openrouter ${codigo} (${http ?? "sem_http"}${extra})`;
  const raw = passo.llm_raw_output?.openrouter_falha;
  ok(raw && Object.keys(passo.llm_raw_output).length === 1 && raw.codigo === codigo && raw.http === http
     && Object.keys(raw).sort().join(",") === "code,codigo,finish_reason,http,limit_source"
     && !JSON.stringify(passo.llm_raw_output).match(/message|flagged|reasons|patterns|choices|content/),
     `li ${nome}: llm_raw_output so com codigos (O1)`);
  ok(reg.length === 1 && reg[0].codigo === codigo && reg[0].natureza === NAT[codigo] && (reg[0].http ?? null) === http,
     `li ${nome}: registro ${codigo}/${NAT[codigo]} http ${http}`);
  ok(passo.status === "failed" && passo.error_reason === motivo && out.error_reason === motivo, `li ${nome}: error_reason "${motivo}"`);
  ok(out.attempts === (conta ? 2 : 3), `li ${nome}: tentativa ${conta ? "NAO somada (falha da conta, K13.2)" : "somada"}`);
  ok(r.status === (conta ? 503 : 422) && r.json.codigo === codigo && r.json.conta_tentativa === !conta && !("sample" in r.json),
     `li ${nome}: resposta ${conta ? 503 : 422} com o codigo, sem "sample"`);
  ok(!JSON.stringify(passo).includes("LLM sem campo util"), `li ${nome}: nada de "LLM sem campo util"`);
  semPii([...r.logs, r.corpo, JSON.stringify(passo), JSON.stringify(out)], `li ${nome}: logs, resposta e o que foi gravado`);
}

{ // o modelo respondeu mas sem o campo da copy
  const r = await rodarLi(li.handler, () => jsonResp(200, { choices: [{ message: { content: JSON.stringify({ outra_coisa: TEXTO_MODELO }) } }], usage }));
  ok(r.db.chamadas[0]?.codigo === "resposta_sem_campo" && r.db.chamadas[0]?.tokens_out === 180 && r.db.t.li_outbox[0].attempts === 3
     && r.db.t.li_outbox_steps[0].error_reason === "gen_copy: openrouter resposta_sem_campo (200)" && r.status === 422,
     "li campo vazio: resposta_sem_campo com tokens, tentativa somada, 422");
  semPii([...r.logs, r.corpo], "li campo vazio: logs e resposta");
}

{ // freio: falha da conta registrada ha pouco -> nao chama o OpenRouter, nao soma
  const db = novoDb(fixLi());
  const r1 = await rodarLi(li.handler, () => jsonResp(402, erroOR(402, "x", { limit_source: "openrouter_credits" })), { db });
  const r2 = await rodarLi(li.handler, sucessoLi, { db });
  ok(r1.pedidos.length === 1 && r2.pedidos.length === 0, "li freio: 2a chamada com sem_credito aberto NAO vai ao OpenRouter");
  ok(r2.status === 503 && r2.json.adiado === true && r2.json.codigo === "sem_credito" && db.t.li_outbox[0].attempts === 2
     && db.t.li_outbox_steps[0].error_reason === "gen_copy: adiado, openrouter sem_credito (freio de 15 min)" && db.chamadas.length === 1,
     "li freio: 503 adiado, tentativa intacta, sem registro novo");
  db.agora = () => Date.now() + 16 * 60_000;
  const r3 = await rodarLi(li.handler, sucessoLi, { db });
  ok(r3.pedidos.length === 1 && r3.status === 200 && db.t.li_outbox_steps[0].status === "copy_ready" && db.chamadas.at(-1).codigo === "ok",
     "li freio: 16 min depois a chamada passa e o passo volta sozinho (copy_ready)");
  const r4 = await rodarLi(li.handler, sucessoLi, { db: novoDb(fixLi(), { rpcErro: { ob_ia_freio: "PGRST301" } }) });
  ok(r4.pedidos.length === 1 && r4.status === 200 && r4.logs.some((l) => l === "gen-li-copy passo=freio_ia erro=PGRST301"),
     "li freio com erro no banco: falha ABERTA (chama) e loga o codigo");
  const db5 = novoDb(fixLi());
  await rodarLi(li.handler, () => jsonResp(429, erroOR(429, "x")), { db: db5 });
  const r5 = await rodarLi(li.handler, sucessoLi, { db: db5 });
  ok(r5.pedidos.length === 1 && r5.status === 200, "li freio: um 429 (transitorio) nao freia");
  const db6 = novoDb(fixLi());
  await rodarLi(li.handler, () => jsonResp(402, erroOR(402, "x")), { db: db6 });
  db6.t.prompt_configs[0].llm_model = "anthropic/claude-sonnet-4.6";
  const r6 = await rodarLi(li.handler, sucessoLi, { db: db6 });
  ok(r6.pedidos.length === 0 && r6.json.adiado === true, "li freio (MI1): sem credito e da conta - outro modelo da edge tambem espera");
  const db7 = novoDb(fixLi());
  await rodarLi(li.handler, () => jsonResp(404, erroOR(404, "No endpoints found for model")), { db: db7 });
  db7.t.prompt_configs[0].llm_model = "anthropic/claude-sonnet-4.6";
  const r7 = await rodarLi(li.handler, sucessoLi, { db: db7 });
  ok(r7.pedidos.length === 1 && r7.status === 200, "li freio (MI1): modelo indisponivel e por modelo - outro modelo chama");
  const db8 = novoDb(fixLi());
  await rodarLi(li.handler, () => jsonResp(403, erroOR(403, "x")), { db: db8 });
  const r8 = await rodarLi(li.handler, sucessoLi, { db: db8 });
  ok(r8.pedidos.length === 1 && r8.status === 200, "li freio (M1): 403 de uma pessoa nao freia o modelo para os outros");
  const db9 = novoDb(fixLi());
  await rodarLi(li.handler, () => jsonResp(402, erroOR(402, "x")), { db: db9 });
  db9.agora = () => Date.now() + 16 * 60_000;
  const r9 = await rodarLi(li.handler, () => jsonResp(402, erroOR(402, "x")), { db: db9 });
  const r9b = await rodarLi(li.handler, sucessoLi, { db: db9 });
  ok(r9.pedidos.length === 1 && r9b.pedidos.length === 0 && r9b.json.adiado === true,
     "li freio (MI1): a prova de 16 min depois falha de novo -> rearma, a seguinte espera");
}

{ // registro com erro: a copy segue
  const r = await rodarLi(li.handler, sucessoLi, { db: novoDb(fixLi(), { rpcErro: { ob_ia_chamada_registrar: "42501" } }) });
  ok(r.status === 200 && r.db.t.li_outbox_steps[0].status === "copy_ready" && r.logs.some((l) => l === "gen-li-copy passo=registro_ia codigo=ok erro=42501"),
     "li registro com erro: copy gravada assim mesmo, log so com o codigo");
}

{ // segredo ausente
  const r = await rodarLi(li.handler, sucessoLi, { env: { ...ENV_LI, OPENROUTER_API_KEY: undefined } });
  ok(r.pedidos.length === 0 && r.db.chamadas[0]?.codigo === "secret_ausente" && r.db.t.li_outbox[0].attempts === 2 && r.status === 503
     && r.db.t.li_outbox_steps[0].error_reason === "gen_copy: openrouter secret_ausente (sem_http)",
     "li sem OPENROUTER_API_KEY: registra secret_ausente, nao soma, 503");
}

{ // modo template nao chama nem registra
  const db = novoDb(fixLi()); db.t.prompt_configs[0].mode = "template"; db.t.prompt_configs[0].template_message = "Oi {first_name}";
  const r = await rodarLi(li.handler, sucessoLi, { db });
  ok(r.status === 200 && r.pedidos.length === 0 && db.chamadas.length === 0, "li modo template: nenhuma chamada nem registro");
}

{ // comparacao com o publicado anterior (v47): o mesmo 200-com-error 402
  const r = await rodarLi(liVelho.handler, () => jsonResp(200, erroOR(402, "x", { limit_source: "openrouter_credits" })));
  ok(r.db.t.li_outbox_steps[0].error_reason === "LLM sem campo util" && r.db.t.li_outbox[0].attempts === 3,
     "v47 (antes): o mesmo 402 vira \"LLM sem campo util\" e soma tentativa - o bug que a v30 corrige");
}

// ════════════════════════════ gen-email-copy ════════════════════════════
const OUTBOX_EM = "00000000-0000-4000-8000-0000000000b1";
const fixEm = (attempts = 1) => ({
  email_outbox: [{ id: OUTBOX_EM, ob_enrollment_id: "e1", ob_step_id: "s1", lead_id: "l1", status: "awaiting_copy", attempts, error_message: null }],
  ob_steps: [{ id: "s1", type: "email", content: { prompt_id: "em-zzt13-ai-v1", language: "en-US" } }],
  prompts: [{ id: "em-zzt13-ai-v1", prompt: "Email to {lead} at {company_name}" }],
  prompt_configs: [{ prompt_id: "em-zzt13-ai-v1", mode: "ai", llm_model: "openai/gpt-4o-mini", temperature: 0.7, msg_char_limit: 900, note_char_limit: 120 }],
  ob_leads: [{ id: "l1", first_name: LEAD.nome, last_name: LEAD.sobrenome, email: LEAD.email, company: LEAD.empresa, title: "CTO", variables: {}, people_id: null }],
});
const ENV_EM = { ...ENV_LI, OB_PUSH_SECRET: "seg-zzt13" };
async function rodarEm(h, resposta, { env = ENV_EM, db = null } = {}) {
  DB = db ?? novoDb(fixEm());
  ENV = env; RESPOSTA = resposta; PEDIDOS = [];
  capturar();
  let res, corpo;
  try {
    res = await h(new Request("http://falso/gen-email-copy", { method: "POST", headers: { "x-ob-secret": "seg-zzt13" },
      body: JSON.stringify({ enrollment_id: "e1", step_id: "s1", lead_id: "l1" }) }));
    corpo = await res.text();
  } finally { soltar(); }
  return { status: res.status, corpo, json: JSON.parse(corpo), db: DB, logs: [...LOGS], pedidos: PEDIDOS };
}

orig.log("════ gen-email-copy v13 (espelho) ════");
const em = await carregar("gen-email-copy/index.ts", "gen-email-copy");
const emVelho = await carregar("gen-email-copy/gen-email-copy.v24.rollback.ts", "gen-email-copy-v24");

{
  const r = await rodarEm(em.handler, sucessoEm);
  const o = r.db.t.email_outbox[0];
  ok(r.status === 200 && o.status === "queued" && o.subject_rendered === "Assunto zzt13" && o.attempts === 1, "email sucesso: queued, assunto do modelo, tentativa intacta");
  ok(r.pedidos[0]?.corpo.max_tokens === 1500, "email sucesso: pedido com max_tokens 1500");
  ok(r.db.chamadas.length === 1 && r.db.chamadas[0].codigo === "ok" && r.db.chamadas[0].edge === "gen-email-copy" && r.db.chamadas[0].ref_id === OUTBOX_EM
     && r.db.chamadas[0].acao === "em-zzt13-ai-v1" && r.db.chamadas[0].tokens_out === 180, "email sucesso: registro ok");
}

for (const [nome, resp, codigo, http, extra = ""] of MUTANTES) {
  const r = await rodarEm(em.handler, resp);
  const o = r.db.t.email_outbox[0];
  const conta = CONTA.has(codigo);
  const motivo = `gen_copy: openrouter ${codigo} (${http ?? "sem_http"}${extra})`;
  ok(o.status === "awaiting_copy" && o.body_rendered === undefined && o.subject_rendered === undefined,
     `email ${nome}: nada vira e-mail (sem assunto nem corpo gravados)`);
  ok(r.db.chamadas.length === 1 && r.db.chamadas[0].codigo === codigo && (r.db.chamadas[0].http ?? null) === http, `email ${nome}: registro ${codigo}`);
  ok(o.status === "awaiting_copy" && o.error_message === motivo, `email ${nome}: error_message "${motivo}"`);
  ok(o.attempts === (conta ? 0 : 1), `email ${nome}: tentativa do tick ${conta ? "DESCONTADA (1 -> 0)" : "mantida (1)"}`);
  ok(r.status === (conta ? 503 : 422) && !("sample" in r.json), `email ${nome}: ${conta ? 503 : 422}, sem "sample"`);
  semPii([...r.logs, r.corpo, JSON.stringify(o)], `email ${nome}: logs, resposta e o que foi gravado`);
}

{
  const r = await rodarEm(em.handler, () => jsonResp(402, erroOR(402, "x")), { db: novoDb(fixEm(0)) });
  ok(r.db.t.email_outbox[0].attempts === 0, "email 1o disparo (attempts 0) com sem_credito: continua 0, nunca negativo");
  const db = novoDb(fixEm(1));
  const r2 = await rodarEm(em.handler, () => { db.t.email_outbox[0].attempts = 2; return jsonResp(402, erroOR(402, "x")); }, { db });
  ok(db.t.email_outbox[0].attempts === 2 && db.t.email_outbox[0].error_message === "gen_copy: openrouter sem_credito (402)",
     "email guarda: se o tick somou de novo durante a chamada, a edge nao desconta (attempts lido != atual)");
}

{
  const db = novoDb(fixEm(1));
  await rodarEm(em.handler, () => jsonResp(401, erroOR(401, "x")), { db });
  db.t.email_outbox[0].attempts = 1; // o tick redisparou e somou
  const r = await rodarEm(em.handler, sucessoEm, { db });
  ok(r.pedidos.length === 0 && r.status === 503 && r.json.adiado === true && db.t.email_outbox[0].attempts === 0
     && db.t.email_outbox[0].error_message === "gen_copy: adiado, openrouter chave_recusada (freio de 15 min)",
     "email freio: nao chama, desconta a tentativa do tick, 503 adiado");
}

{ // MI3: as guardas de status - a linha virou queued durante a chamada (outra chamada terminou): nada se grava nela
  const db = novoDb(fixEm(1));
  const r = await rodarEm(em.handler, () => { db.t.email_outbox[0].status = "queued"; return jsonResp(402, erroOR(402, "x")); }, { db });
  ok(db.t.email_outbox[0].error_message === null && db.t.email_outbox[0].attempts === 1 && r.status === 503,
     "email guarda de status (MI3): linha ja queued nao recebe error_message nem desconto");
  const db2 = novoDb(fixEm(1));
  await rodarEm(em.handler, () => { db2.t.email_outbox[0].status = "error"; return jsonResp(429, erroOR(429, "x")); }, { db: db2 });
  ok(db2.t.email_outbox[0].error_message === null, "email guarda de status (MI3): linha ja em error nao recebe error_message");
  const r3 = await rodarEm(em.handler, sucessoEm);
  ok(r3.status === 200 && TIMEOUTS.at(-1) === 60_000, "email: a chamada ao OpenRouter usa o timeout de 60 s");
  // M2: o JSON cortado que o looseExtract aceitaria, com finish_reason length -> nunca vira e-mail
  const r4 = await rodarEm(em.handler, () => jsonResp(200, { choices: [{ message: { content: '{"subject": "Assunto zzt13", "body": "Oi, texto que para no meio da fra' }, finish_reason: "length" }], usage }));
  ok(r4.db.t.email_outbox[0].status === "awaiting_copy" && r4.db.t.email_outbox[0].body_rendered === undefined
     && r4.db.chamadas[0]?.codigo === "resposta_sem_campo" && r4.db.t.email_outbox[0].error_message === "gen_copy: openrouter resposta_sem_campo (200, cortada no max_tokens)",
     "email M2: corpo cortado no max_tokens nao vira e-mail (o looseExtract nem e chamado)");
  const r5 = await rodarEm(em.handler, () => jsonResp(200, { choices: [{ message: { content: '{"subject": "a", "body": "texto parcial' }, finish_reason: "error", error: { code: 502, message: "x" } }], usage }));
  ok(r5.db.t.email_outbox[0].status === "awaiting_copy" && r5.db.chamadas[0]?.codigo === "provedor_fora" && r5.db.chamadas[0]?.http === 502,
     "email M2: choices[0].error com corpo parcial -> provedor_fora 502, nada enviado");
}

{
  const r = await rodarEm(em.handler, () => jsonResp(200, { choices: [{ message: { content: "" } }], usage }));
  ok(r.db.chamadas[0]?.codigo === "resposta_sem_campo" && r.db.t.email_outbox[0].attempts === 1, "email conteudo vazio: resposta_sem_campo, tentativa mantida");
  const r2 = await rodarEm(em.handler, () => jsonResp(200, { choices: [{ message: { content: '{"subject": "a", "body": ' } }], usage }));
  ok(r2.db.chamadas[0]?.codigo === "resposta_sem_campo" && r2.db.t.email_outbox[0].error_message === "LLM sem corpo util" && r2.status === 422,
     "email JSON quebrado sem corpo: motivo antigo preservado, registro resposta_sem_campo");
  semPii([...r2.logs, r2.corpo], "email JSON quebrado: logs e resposta");
}

{
  const r = await rodarEm(em.handler, sucessoEm, { env: { ...ENV_EM, OPENROUTER_API_KEY: undefined } });
  ok(r.pedidos.length === 0 && r.db.chamadas[0]?.codigo === "secret_ausente" && r.db.t.email_outbox[0].attempts === 0 && r.status === 503,
     "email sem OPENROUTER_API_KEY: secret_ausente, desconta, 503");
  const r2 = await rodarEm(em.handler, sucessoEm, { db: novoDb(fixEm(1), { rpcErro: { ob_ia_chamada_registrar: "42501" } }) });
  ok(r2.status === 200 && r2.db.t.email_outbox[0].status === "queued" && r2.logs.some((l) => l === "gen-email-copy passo=registro_ia codigo=ok erro=42501"),
     "email registro com erro: e-mail gerado assim mesmo, log so com o codigo");
}

{
  const r = await rodarEm(emVelho.handler, () => jsonResp(200, erroOR(402, "x", { limit_source: "openrouter_credits" })));
  ok(r.db.t.email_outbox[0].error_message === "LLM sem corpo util" && r.db.t.email_outbox[0].attempts === 1,
     "v24 (antes): o mesmo 402 vira \"LLM sem corpo util\" e a tentativa do tick fica");
}

// ════════════════════════════ o bloco comum ════════════════════════════
const recorte = (f) => f.slice(f.indexOf("// ── IA: chamada ao OpenRouter"), f.indexOf("// ── IA: fim"));
ok(recorte(li.fonte).length > 5000 && recorte(li.fonte) === recorte(em.fonte), "o bloco IA e identico nas duas edges");
ok(Object.keys(NAT).every((c) => li.mod.naturezaIA(c) === NAT[c]) && [...CONTA].every((c) => li.mod.CODIGOS_CONTA.has(c)) && li.mod.CODIGOS_CONTA.size === CONTA.size,
   "naturezaIA e CODIGOS_CONTA da edge = ob_ia_natureza/ob_ia_codigo_conta do banco (14 codigos, 6 da conta)");

// ════════════════════════════ ob-ia-saldo ════════════════════════════
orig.log("════ ob-ia-saldo v1 (espelho) ════");
const saldo = await carregar("ob-ia-saldo/index.ts", "ob-ia-saldo");
const ENV_S = { SUPABASE_URL: "http://falso", SUPABASE_SERVICE_ROLE_KEY: "falsa", OPENROUTER_API_KEY: "sk-or-falsa-zzt13", LI_PUSH_SECRET: "li-zzt13" };
async function rodarS(resp, { env = ENV_S, corpo = {}, segredo = "li-zzt13", db = null } = {}) {
  DB = db ?? novoDb({}); ENV = env; RESPOSTA = resp; PEDIDOS = [];
  capturar();
  let res, txt;
  try {
    res = await saldo.handler(new Request("http://falso/ob-ia-saldo", { method: "POST", headers: segredo ? { "x-li-secret": segredo } : {}, body: JSON.stringify(corpo) }));
    txt = await res.text();
  } finally { soltar(); }
  return { status: res.status, corpo: txt, json: JSON.parse(txt), db: DB, logs: [...LOGS], pedidos: PEDIDOS };
}
const rotas = (credits, key) => (url) => (url.endsWith("/credits") ? credits() : key());
const keyOk = () => jsonResp(200, { data: { label: "sk-or-v1-abc...xyz", usage: 21.7, usage_daily: 0.1, usage_weekly: 0.5, usage_monthly: 2, limit: null,
  limit_remaining: null, limit_reset: null, is_free_tier: false, is_management_key: false, organization_id: "org_zzt13" } });
{
  const r = await rodarS(rotas(() => jsonResp(200, { data: { total_credits: 190, total_usage: 147.5 } }), keyOk));
  const c = r.db.saldo.find((l) => l.fonte === "credits"), k = r.db.saldo.find((l) => l.fonte === "key");
  ok(r.status === 200 && c?.codigo === "ok" && c.total_credits === 190 && c.total_usage === 147.5 && c.chave === "inferencia" && r.json.saldo === 42.5,
     "saldo: /credits 200 -> linha credits com os numeros, saldo 42,5");
  ok(k?.codigo === "ok" && k.usage === 21.7 && k.organizacao === true && k.chave_de_gestao === false && !("key_limit" in k),
     "saldo: /key 200 -> linha key (organizacao, sem limite proprio)");
  ok(!JSON.stringify(r.db.saldo).includes("org_zzt13") && !JSON.stringify(r.db.saldo).includes("sk-or") && !r.corpo.includes("sk-or") && !r.corpo.includes("org_zzt13"),
     "saldo: nem o label da chave nem o id da organizacao vao para a tabela ou a resposta");
  ok(r.pedidos.every((p) => p.auth === "Bearer sk-or-falsa-zzt13"), "saldo: sem OPENROUTER_MANAGEMENT_KEY, as duas com a chave de inferencia");
}
{
  const r = await rodarS(rotas(() => jsonResp(403, { error: { code: 403, message: "Only management keys" } }), keyOk));
  ok(r.db.saldo.find((l) => l.fonte === "credits")?.codigo === "sem_permissao" && r.db.saldo.find((l) => l.fonte === "key")?.codigo === "ok",
     "saldo: /credits 403 -> sem_permissao; /key segue");
  const r2 = await rodarS(rotas(() => jsonResp(200, { data: { total_credits: 1, total_usage: 0 } }), keyOk), { env: { ...ENV_S, OPENROUTER_MANAGEMENT_KEY: "sk-or-gestao" } });
  ok(r2.pedidos.find((p) => p.url.endsWith("/credits"))?.auth === "Bearer sk-or-gestao" && r2.pedidos.find((p) => p.url.endsWith("/key"))?.auth === "Bearer sk-or-falsa-zzt13"
     && r2.db.saldo.find((l) => l.fonte === "credits")?.chave === "gestao", "saldo: com chave de gestao, /credits usa ela e /key a de inferencia");
  const r3 = await rodarS(rotas(timeout, semRede));
  ok(r3.db.saldo.find((l) => l.fonte === "credits")?.codigo === "tempo_esgotado" && r3.db.saldo.find((l) => l.fonte === "key")?.codigo === "falha_de_rede",
     "saldo: timeout e falha de rede distintos");
  const r4 = await rodarS(rotas(() => jsonResp(200, { nada: 1 }), () => jsonResp(401, {})));
  ok(r4.db.saldo.find((l) => l.fonte === "credits")?.codigo === "resposta_inesperada" && r4.db.saldo.find((l) => l.fonte === "key")?.codigo === "chave_recusada",
     "saldo: 200 sem data -> resposta_inesperada; 401 -> chave_recusada");
  const r5 = await rodarS(rotas(() => jsonResp(200, { data: { total_credits: 1, total_usage: 0 } }), keyOk), { corpo: { dry_run: true } });
  ok(r5.status === 200 && r5.db.saldo.length === 0 && r5.json.dry_run === true, "saldo: dry_run consulta e nao grava");
  const r6 = await rodarS(keyOk, { segredo: "errado" });
  ok(r6.status === 401 && r6.pedidos.length === 0, "saldo: header errado -> 401, sem consulta");
  const r7 = await rodarS(keyOk, { env: { ...ENV_S, LI_PUSH_SECRET: undefined } });
  ok(r7.status === 500 && r7.json.codigo === "secret_ausente" && r7.pedidos.length === 0, "saldo: sem LI_PUSH_SECRET -> 500 secret_ausente (falha fechada)");
  const r8 = await rodarS(keyOk, { env: { ...ENV_S, OPENROUTER_API_KEY: undefined } });
  ok(r8.status === 500 && r8.db.saldo.length === 1 && r8.db.saldo[0].fonte === "edge" && r8.db.saldo[0].codigo === "secret_ausente", "saldo: sem OPENROUTER_API_KEY -> linha edge/secret_ausente");
  const r9 = await rodarS(rotas(() => jsonResp(200, { data: { total_credits: 1, total_usage: 0 } }), keyOk), { db: novoDb({}, { rpcErro: { ob_ia_saldo_gravar: "42501" } }) });
  ok(r9.status === 500 && r9.json.ok === false && r9.logs.some((l) => l === "ob-ia-saldo passo=gravar fonte=credits codigo=ok erro=42501"), "saldo: erro ao gravar -> 500 e log so com codigos");
}

rmSync(TMP, { recursive: true, force: true });
orig.log(`\nPLACAR openrouter-falhas.harness: ${total - falhas}/${total} ok`);
process.exit(falhas ? 1 : 0);
