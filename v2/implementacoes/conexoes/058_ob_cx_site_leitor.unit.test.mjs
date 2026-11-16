// =============================================================================
// 058_ob_cx_site_leitor.unit.test.mjs - suite do LEITOR LOCAL do site (tarefa 9.0 de prd-site-empresa-e-ofertas)
//
// As pontas trocadas do leitor (plugins/outbound-campaigns/skills/campanha-conexoes/leitor/), cada uma por si e depois
// juntas:
//   A. destino.mjs - o IP que nunca se le (IPv4 e IPv6, o IPv4 escondido no IPv6) - e a PARIDADE com destino.py (o
//      servidor local): os mesmos casos rodam nos dois lados e o resultado tem de ser igual;
//   B. rede.mjs, o fetch das paginas - sockets DE VERDADE em 127.0.0.1 (o site de teste e uma "vitima" em 127.0.0.2): o
//      destino interno nunca recebe pedido, o DNS que muda entre a conferencia e o pedido (rebinding) nao muda o socket
//      (o lookup e preso no IP conferido), o redirecionamento nao e seguido sozinho;
//   C. rede.mjs, o roteador - o crawl4ai pelo servidor local (o cabecalho proprio, sem a chave da nuvem; servidor fora =
//      configuracao), a IA pelo adaptador, o resto pela conferencia;
//   D. adaptador-claude.mjs - as saidas GRAVADAS do claude -p v2.1.296 (sem login de verdade; uma chamada real pequena)
//      traduzidas; os codigos de configuracao e os passageiros; as flags do modo restrito; o texto so pelo stdin; o
//      processo morto no prazo; o ambiente sem segredo; o executavel achado no Windows e no Mac;
//   E. cliente-fino.mjs - o createClient do leitor: so as RPCs da leitura, UMA rodada na claim, o modelo da configuracao
//      do leitor, o Storage que recusa, os erros no formato do supabase-js;
//   F. carregar.mjs - o codigo da edge carregado sem o import remoto e sem abrir servidor;
//   G. leitor.mjs - a COMPOSICAO de ponta a ponta no modo local (o codigo de verdade da edge, o roteador, o adaptador, o
//      cliente; o servidor local e a edge fina falsos; o site de teste de verdade em 127.0.0.1): as fontes locais no
//      apply, US$ 0 com o equivalente, o estado so com contadores, a pasta temporaria vazia, a trava; e as paradas por
//      configuracao (cota, navegador, segredo) ANTES de ler.
// Nenhuma chamada ao claude de verdade nem a rede de fora (so 127.0.0.x).
//
// Rodar:  node 058_ob_cx_site_leitor.unit.test.mjs
// =============================================================================
import http from "node:http";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, writeFileSync, readdirSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const LEITOR = process.env.OB_CX_LEITOR_DIR ?? join(HERE, "..", "..", "..", "plugins", "outbound-campaigns", "skills", "campanha-conexoes", "leitor");
const imp = (f) => import(pathToFileURL(join(LEITOR, f)).href);
const destino = await imp("destino.mjs");
const rede = await imp("rede.mjs");
const adap = await imp("adaptador-claude.mjs");
const fino = await imp("cliente-fino.mjs");
const carregar = await imp("carregar.mjs");
const leitor = await imp("leitor.mjs");
const PYTHON = process.env.OB_CX_LEITOR_PYTHON ?? "C:/dev/crawl4ai/venv/Scripts/python.exe";

let pass = 0;
const fails = [];
// o resumo de cada poll que o codigo da edge escreve (so contadores) fica guardado, nao na tela
const logsEdge = [];
const logOrig = console.log;
console.log = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-site:") ? logsEdge.push(a.join(" ")) : logOrig(...a));
const t = async (name, fn) => {
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => { const [x, y] = [JSON.stringify(a), JSON.stringify(b)]; if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`); };
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };
const rejeita = async (p) => { try { await p; } catch (e) { return e; } throw new Error("esperava rejeitar"); };
const SENT = "TEXTO-SENTINELA-DA-PAGINA-QUE-NUNCA-SAI-DAQUI";

// um servidor HTTP de teste: grava os pedidos (metodo, caminho, host)
function servidor(host, rotas) {
  const pedidos = [];
  const s = http.createServer((req, res) => {
    pedidos.push({ method: req.method, path: req.url, host: req.headers.host });
    const r = rotas(req) ?? { status: 404 };
    if (r.nunca) return;
    res.writeHead(r.status, r.headers ?? { "Content-Type": "text/plain" });
    res.end(r.body ?? "");
  });
  return new Promise((ok) => s.listen(0, host, () => ok({ s, porta: s.address().port, pedidos, fechar: () => new Promise((f) => { s.closeAllConnections?.(); s.close(() => f()); }) })));
}

console.log("ob-cx-site leitor local");

// ============================================================================ A. destino
const VETORES = ["8.8.8.8", "10.1.2.3", "172.16.0.1", "172.31.255.255", "172.32.0.1", "192.168.1.1", "127.0.0.1", "127.255.0.9",
  "169.254.169.254", "100.64.0.1", "100.127.255.255", "100.128.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "198.18.0.1",
  "192.0.2.10", "203.0.113.5", "93.184.216.34", "::1", "::", "fe80::1", "fc00::1", "fd12:3456::1", "::ffff:10.0.0.1",
  "::ffff:8.8.8.8", "::ffff:a00:1", "64:ff9b::a00:1", "64:ff9b::808:808", "64:ff9b:1::1", "2002:a00:1::1", "2002:808:808::1",
  "2001:db8::1", "2606:4700:4700::1111", "ff02::1", "2001:0:4136:e378::1", "fec0::1", "100::1", "nao-e-ip", "300.1.1.1",
  "[::1]", "fe80::1%eth0", "", "1.2.3", "::ffff:169.254.169.254", "0:0:0:0:0:ffff:7f00:1"];

await t("A1 o IP interno (IPv4, IPv6 e o IPv4 escondido no IPv6) e a falha fechada (o que nao e IP e interno)", async () => {
  const internos = VETORES.filter((v) => destino.ipInterno(v));
  const publicos = VETORES.filter((v) => !destino.ipInterno(v));
  eq(publicos, ["8.8.8.8", "172.32.0.1", "100.128.0.1", "93.184.216.34", "64:ff9b::808:808", "2002:808:808::1", "2606:4700:4700::1111"]);
  ok(internos.includes("::ffff:169.254.169.254") && internos.includes("0:0:0:0:0:ffff:7f00:1") && internos.includes("fe80::1%eth0"));
});

await t("A2 PARIDADE Node x Python: os mesmos casos em destino.mjs e destino.py (o servidor local) - o mesmo veredito em todos", async () => {
  ok(existsSync(PYTHON), "o python do leitor (OB_CX_LEITOR_PYTHON) nao existe: " + PYTHON);
  const arq = join(mkdtempSync(join(tmpdir(), "cx-paridade-")), "v.json");
  writeFileSync(arq, JSON.stringify(VETORES));
  const r = spawnSync(PYTHON, ["-I", "-B", "-c", "import sys,json; sys.path.insert(0, sys.argv[1]); from destino import ip_interno; v=json.load(open(sys.argv[2])); print(json.dumps([ip_interno(x) for x in v]))", LEITOR, arq], { encoding: "utf8" });
  eq(r.status, 0, "python: " + r.stderr);
  const py = JSON.parse(r.stdout);
  const node = VETORES.map((v) => destino.ipInterno(v));
  const dif = VETORES.filter((v, i) => py[i] !== node[i]);
  eq(dif, [], "divergem");
  // e as duas tabelas sao as mesmas, linha a linha
  const tab = spawnSync(PYTHON, ["-I", "-B", "-c", "import sys,json; sys.path.insert(0, sys.argv[1]); import destino as d; print(json.dumps([d.REDES_V4, d.REDES_V6, sorted(d.PORTAS_PERMITIDAS)]))", LEITOR], { encoding: "utf8" });
  eq(JSON.parse(tab.stdout), [destino.REDES_V4, destino.REDES_V6, [...destino.PORTAS_PERMITIDAS].sort((a, b) => a - b)]);
});

await t("A3 conferir: QUALQUER endereco interno na resposta do DNS recusa; o nome que nao resolve = dns; porta fora de 80/443/8080/8443 recusa; os permitidos (so as suites) valem para aquele ip|porta", async () => {
  const d = destino.criarDestino({ resolver: async (h) => ({ "misto.com.br": ["93.184.216.34", "10.0.0.5"], "ok.com.br": ["93.184.216.34"], "vazio.com.br": [] })[h] ?? (() => { throw new Error("NXDOMAIN"); })() });
  eq(await d.conferir("ok.com.br", 443), "93.184.216.34");
  eq((await rejeita(d.conferir("misto.com.br", 443))).motivo, "destino_interno");
  eq((await rejeita(d.conferir("nao-existe.com.br", 443))).motivo, "dns");
  eq((await rejeita(d.conferir("vazio.com.br", 443))).motivo, "dns");
  eq((await rejeita(d.conferir("ok.com.br", 22))).motivo, "porta_nao_permitida");
  eq((await rejeita(d.conferir("169.254.169.254", 80))).motivo, "destino_interno");
  eq((await rejeita(d.conferir("[::1]", 80))).motivo, "destino_interno");
  const t2 = destino.criarDestino({ resolver: async () => ["127.0.0.1"], permitidos: ["127.0.0.1|5555"] });
  eq(await t2.conferir("site.com.br", 5555), "127.0.0.1");
  eq((await rejeita(t2.conferir("site.com.br", 80))).motivo, "destino_interno");
  ok((await rejeita(d.conferir("misto.com.br", 443))).name === "DestinoInterno", "o nome que o codigo da edge reconhece");
});

// ============================================================================ B. o fetch das paginas, com sockets de verdade
await t("B1 o fetch das paginas: o site de teste em 127.0.0.1 (permitido) responde; o redirecionamento NAO e seguido (manual); o corpo e um stream; o lookup e PRESO no IP conferido (o nome nao existe no DNS de verdade)", async () => {
  const site = await servidor("127.0.0.1", (req) => req.url === "/robots.txt" ? { status: 200, body: "User-agent: *\nDisallow: /x\n" }
    : req.url === "/salto" ? { status: 302, headers: { location: "https://outro.com.br/" } } : { status: 200, body: "ok" });
  try {
    let chamadas = 0;
    const f = rede.criarFetchSeguro({ destino: destino.criarDestino({ resolver: async () => { chamadas++; return ["127.0.0.1"]; }, permitidos: [`127.0.0.1|${site.porta}`] }) });
    const r = await f(`http://www.empresa-que-nao-existe-no-dns.com.br:${site.porta}/robots.txt`, { method: "GET", redirect: "manual", headers: { "User-Agent": "ua-teste" } });
    eq([r.status, await r.text()], [200, "User-agent: *\nDisallow: /x\n"]);
    const s = await f(`http://www.empresa-que-nao-existe-no-dns.com.br:${site.porta}/salto`, { method: "GET", redirect: "manual" });
    eq([s.status, s.headers.get("location")], [302, "https://outro.com.br/"]);
    try { await s.body?.cancel(); } catch { /* ok */ }
    eq([chamadas, site.pedidos.map((p) => [p.path, p.host])], [2, [["/robots.txt", `www.empresa-que-nao-existe-no-dns.com.br:${site.porta}`], ["/salto", `www.empresa-que-nao-existe-no-dns.com.br:${site.porta}`]]]);
  } finally { await site.fechar(); }
});

await t("B2 o destino INTERNO nunca recebe pedido: o nome que resolve para 127.0.0.2 (nao permitido) = Recusa DestinoInterno; o nome que nao resolve = falha de rede comum (nao destino interno)", async () => {
  const vitima = await servidor("127.0.0.2", () => ({ status: 200, body: SENT }));
  try {
    const f = rede.criarFetchSeguro({ destino: destino.criarDestino({ resolver: async (h) => h === "interno.com.br" ? ["127.0.0.2"] : (() => { throw new Error("NX"); })() }) });
    const e = await rejeita(f(`http://interno.com.br:${vitima.porta}/`, {}));
    eq([e.name, e.motivo], ["DestinoInterno", "porta_nao_permitida"]);
    const e2 = await rejeita(f("http://interno.com.br/", {}));
    eq([e2.name, e2.motivo], ["DestinoInterno", "destino_interno"]);
    const e3 = await rejeita(f("http://nao-resolve.com.br/", {}));
    eq([e3.name, e3.cause?.code], ["TypeError", "ENOTFOUND"]);
    eq(vitima.pedidos.length, 0, "a vitima recebeu pedido");
  } finally { await vitima.fechar(); }
});

await t("B3 REBINDING: o DNS responde publico na conferencia e interno depois - o socket usa o IP CONFERIDO (uma resolucao por pedido; a vitima em 127.0.0.2 nunca recebe nada); no pedido seguinte a conferencia ve o interno e recusa", async () => {
  const site = await servidor("127.0.0.1", () => ({ status: 200, body: "publico" }));
  const vitima = await servidor("127.0.0.2", () => ({ status: 200, body: SENT }));
  try {
    const respostas = [["127.0.0.1"], ["127.0.0.2"], ["127.0.0.2"]];
    let n = 0;
    const permitidos = [`127.0.0.1|${site.porta}`];
    const d = destino.criarDestino({ resolver: async () => respostas[Math.min(n++, respostas.length - 1)], permitidos });
    const f = rede.criarFetchSeguro({ destino: d });
    const r = await f(`http://rebind.com.br:${site.porta}/`, {});
    eq([r.status, await r.text(), n], [200, "publico", 1]);
    const e = await rejeita(f(`http://rebind.com.br:${site.porta}/`, {}));
    eq([e.name, n], ["DestinoInterno", 2]);
    eq([site.pedidos.length, vitima.pedidos.length], [1, 0]);
  } finally { await site.fechar(); await vitima.fechar(); }
});

await t("B4 o prazo: o site que nao responde e abortado pelo sinal da edge (o erro tem o nome do aborto, que o codigo da edge le como silencio/rede)", async () => {
  const site = await servidor("127.0.0.1", () => ({ nunca: true }));
  try {
    const f = rede.criarFetchSeguro({ destino: destino.criarDestino({ resolver: async () => ["127.0.0.1"], permitidos: [`127.0.0.1|${site.porta}`] }) });
    const e = await rejeita(f(`http://lento.com.br:${site.porta}/`, { signal: AbortSignal.timeout(150) }));
    ok(["AbortError", "TimeoutError"].includes(e.name), "nome: " + e.name);
  } finally { await site.fechar(); }
});

// ============================================================================ C. o roteador
await t("C1 o roteador: api.crawl4ai.com/scrape e /scrape/batch vao ao servidor LOCAL (127.0.0.1:porta) com o cabecalho do leitor e SEM a chave da nuvem; outra rota ou GET da nuvem = recusa; openrouter.ai vai ao adaptador; desfazer devolve o fetch", async () => {
  const vistos = [];
  const base = async (url, init) => { vistos.push({ url: String(url), init }); return new Response('{"ok":true}', { status: 200 }); };
  const antes = globalThis.fetch;
  let pedidoIA = null;
  const r = rede.instalarRotas({ servidor: "http://127.0.0.1:18765", fetchBase: base, adaptador: async (init) => { pedidoIA = init; return new Response("{}"); },
    destino: destino.criarDestino({ resolver: async () => ["10.0.0.1"] }) });
  try {
    ok(globalThis.fetch === r.rotear);
    await fetch("https://api.crawl4ai.com/scrape", { method: "POST", headers: { Authorization: "Bearer c4-SEGREDO", "Content-Type": "application/json" }, body: '{"url":"https://x.com.br/"}' });
    await fetch("https://api.crawl4ai.com/scrape/batch", { method: "POST", headers: new Headers({ authorization: "Bearer y" }), body: "{}" });
    eq(vistos.map((v) => [v.url, v.init.headers["X-Ob-Cx-Leitor"], Object.keys(v.init.headers).some((k) => k.toLowerCase() === "authorization"), v.init.body]),
       [["http://127.0.0.1:18765/scrape", "1", false, '{"url":"https://x.com.br/"}'], ["http://127.0.0.1:18765/scrape/batch", "1", false, "{}"]]);
    await rejeita(fetch("https://api.crawl4ai.com/v1/account", { method: "POST" }));
    await rejeita(fetch("https://api.crawl4ai.com/scrape", { method: "GET" }));
    await fetch("https://openrouter.ai/api/v1/chat/completions", { method: "POST", body: '{"model":"sonnet"}' });
    eq(pedidoIA.body, '{"model":"sonnet"}');
    const e = await rejeita(fetch("https://www.empresa.com.br/robots.txt"));
    eq([e.name, e.motivo, vistos.length], ["DestinoInterno", "destino_interno", 2], "a pagina foi conferida e recusada antes de qualquer rede");
  } finally { r.desfazer(); }
  ok(globalThis.fetch === antes, "o fetch voltou");
});

await t("C2 o servidor local fora (porta fechada) = 503 leitor_servidor_fora (configuracao); o aborto pelo prazo NAO vira servidor fora (propaga)", async () => {
  const para = rede.criarParaServidor({ servidor: "http://127.0.0.1:1", fetchBase: async () => { throw Object.assign(new TypeError("fetch failed"), { cause: { code: "ECONNREFUSED" } }); } });
  const r = await para(new URL("https://api.crawl4ai.com/scrape"), { method: "POST", body: "{}" });
  eq([r.status, await r.json()], [503, { ok: false, error: "leitor_servidor_fora" }]);
  const ac = new AbortController(); ac.abort();
  const para2 = rede.criarParaServidor({ servidor: "http://127.0.0.1:1", fetchBase: async () => { throw Object.assign(new Error("abortado"), { name: "AbortError", cause: { code: "ECONNREFUSED" } }); } });
  eq((await rejeita(para2(new URL("https://api.crawl4ai.com/scrape"), { method: "POST", body: "{}", signal: ac.signal }))).name, "AbortError");
});

// ============================================================================ D. o adaptador do claude -p
// as saidas GRAVADAS do claude -p v2.1.296 nesta maquina (26/10): sem login (CLAUDE_CONFIG_DIR vazio) e uma chamada real
// pequena com --json-schema e --safe-mode (os ids zerados)
const SAIDA_SEM_LOGIN = { duration_api_ms: 0, stop_reason: "stop_sequence", session_id: "00000000-0000-4000-8000-000000000000", total_cost_usd: 0,
  usage: { output_tokens_details: { thinking_tokens: 0 }, input_tokens: 0, cache_creation_input_tokens: 0, cache_read_input_tokens: 0, output_tokens: 0 },
  modelUsage: {}, permission_denials: [], terminal_reason: "api_error", is_error: true, num_turns: 1, subtype: "success", api_error_status: null,
  result: "Not logged in · Please run /login", type: "result", duration_ms: 823 };
const SAIDA_OK = { duration_api_ms: 3075, stop_reason: "tool_use", total_cost_usd: 0.0062558,
  usage: { input_tokens: 2, cache_creation_input_tokens: 1404, cache_read_input_tokens: 0, output_tokens: 51, output_tokens_details: { thinking_tokens: 0 } },
  modelUsage: { "claude-haiku-5-5": { inputTokens: 1173, outputTokens: 17, costUSD: 0.0001258, canonicalModel: "claude-haiku-5-5" },
    "claude-sonnet-5-5": { inputTokens: 2, outputTokens: 51, cacheCreationInputTokens: 1404, costUSD: 0.00613, canonicalModel: "claude-sonnet-5-5" } },
  terminal_reason: "completed", is_error: false, num_turns: 2, subtype: "success", api_error_status: null, result: '{"x":1}', structured_output: { x: 1 }, type: "result", duration_ms: 2399 };
const sai = (o, extra = {}) => ({ tipo: "ok", codigo: o.is_error ? 1 : 0, stdout: JSON.stringify(o), stderr: "", ...extra });
const corpo = async (r) => [r.status, await r.json()];

await t("D1 a saida de verdade traduzida: o sucesso vira a resposta do OpenRouter (o structured_output no content, o modelo REAL do modelUsage - o Sonnet, nao o Haiku que o claude usa por dentro -, US$ 0, os tokens e o equivalente em API); sem login = claude_sem_login", async () => {
  eq(await corpo(adap.traduzir(sai(SAIDA_OK), "sonnet")), [200, { model: "claude-sonnet-5-5", choices: [{ message: { content: '{"x":1}' }, finish_reason: "stop" }],
    usage: { cost: 0, prompt_tokens: 1406, completion_tokens: 51, equivalente_api_usd: 0.006256 } }]);
  eq(await corpo(adap.traduzir(sai(SAIDA_SEM_LOGIN), "sonnet")), [401, { error: { code: "claude_sem_login", message: "claude_sem_login" } }]);
});

await t("D2 os codigos: cota esgotada (as frases do limite) = claude_cota_esgotada; erro da API (529, 5xx, rate limit) = claude_erro_api; saida que nao e o JSON do claude = claude_saida_ilegivel (o stderr de login = sem_login); executavel ausente = claude_ausente; a falha de UMA empresa (is_error sem ser API) = 200 vazio (a nova tentativa da edge)", async () => {
  for (const frase of ["Claude AI usage limit reached|1761500000", "You've hit your limit · resets 7pm (America/Sao_Paulo)", "You've hit your session limit", "Out of extra usage"]) {
    eq((await corpo(adap.traduzir(sai({ ...SAIDA_SEM_LOGIN, result: frase }), "sonnet")))[1].error.code, "claude_cota_esgotada", frase);
  }
  for (const [frase, st] of [["API Error: 529 {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\"}}", 529], ["API Error: 500 Internal server error", 500], ["Request timed out", null]]) {
    eq((await corpo(adap.traduzir(sai({ ...SAIDA_SEM_LOGIN, result: frase, api_error_status: st }), "sonnet")))[1].error.code, "claude_erro_api", frase);
  }
  eq((await corpo(adap.traduzir({ tipo: "ok", codigo: 1, stdout: "isto nao e json", stderr: "" }, "sonnet")))[1].error.code, "claude_saida_ilegivel");
  eq((await corpo(adap.traduzir({ tipo: "ok", codigo: 1, stdout: "", stderr: "Invalid API key · Please run /login" }, "sonnet")))[1].error.code, "claude_sem_login");
  eq((await corpo(adap.traduzir({ tipo: "ok", codigo: 0, stdout: JSON.stringify({ type: "outra_coisa" }), stderr: "" }, "sonnet")))[1].error.code, "claude_saida_ilegivel");
  eq((await corpo(adap.traduzir({ tipo: "ausente" }, "sonnet")))[1].error.code, "claude_ausente");
  eq((await corpo(adap.traduzir({ tipo: "falha" }, "sonnet")))[1].error.code, "claude_falha_de_rede");
  const [st, b] = await corpo(adap.traduzir(sai({ ...SAIDA_SEM_LOGIN, terminal_reason: "error_max_structured_output_retries", result: "nao consegui seguir o esquema" }), "sonnet"));
  eq([st, b.choices[0].message.content], [200, ""]);
  // a lista fechada do adaptador e a mesma que o codigo do leitor conhece
  const codigo = readFileSync(join(LEITOR, "ob-cx-site.ts"), "utf8");
  eq(JSON.stringify(adap.CLAUDE_CONFIG), /export const CLAUDE_CONFIG = (\[[^\]]*\]);/.exec(codigo)[1].replace(/\s+/g, "").replace(/"/g, '"'));
  ok(codigo.includes(`export const CLAUDE_PASSAGEIRO = ${JSON.stringify(adap.CLAUDE_PASSAGEIRO).replace(/,/g, ", ")};`), "CLAUDE_PASSAGEIRO igual");
});

await t("D3 saida cortada (stop_reason max_tokens) = finish_reason length; sem structured_output o content e o texto do result; o equivalente arredonda em 6 casas e o modelo cai no pedido sem modelUsage", async () => {
  eq((await corpo(adap.traduzir(sai({ ...SAIDA_OK, stop_reason: "max_tokens" }), "sonnet")))[1].choices[0].finish_reason, "length");
  const { structured_output: _x, ...semSO } = SAIDA_OK;
  eq((await corpo(adap.traduzir(sai({ ...semSO, result: "```json\n{\"x\":2}\n```" }), "sonnet")))[1].choices[0].message.content, "```json\n{\"x\":2}\n```");
  eq((await corpo(adap.traduzir(sai({ ...SAIDA_OK, modelUsage: {}, total_cost_usd: 0.123456789 }), "sonnet")))[1], { model: "sonnet", choices: [{ message: { content: '{"x":1}' }, finish_reason: "stop" }], usage: { cost: 0, prompt_tokens: 1406, completion_tokens: 51, equivalente_api_usd: 0.123457 } });
});

await t("D4 o adaptador: as flags do modo restrito (sem --bare; --tools \"\"; --safe-mode; sem MCP; sem sessao salva; --json-schema = o esquema do pedido), o modelo do PEDIDO, o texto SO pelo stdin (nunca nos argumentos); pedido invalido = claude_pedido_invalido; sem executavel = claude_ausente", async () => {
  const visto = {};
  const responder = adap.criarAdaptador({ executavel: "C:/fake/claude.exe", cwd: "C:/tmp/leitor", executar: async (exe, args, entrada, o) => { Object.assign(visto, { exe, args, entrada, cwd: o.cwd }); return sai(SAIDA_OK); } });
  const esquema = { type: "object", properties: { x: { type: "integer" } } };
  const r = await responder({ body: JSON.stringify({ model: "sonnet", max_tokens: 5000, messages: [{ role: "user", content: "PROMPT " + SENT }], response_format: { type: "json_schema", json_schema: { strict: true, schema: esquema } } }) });
  eq(r.status, 200);
  eq(visto.args, ["-p", "--model", "sonnet", "--output-format", "json", "--json-schema", JSON.stringify(esquema), "--tools", "", "--strict-mcp-config",
    "--no-session-persistence", "--setting-sources", "user", "--safe-mode", "--system-prompt", adap.SISTEMA]);
  ok(!visto.args.includes("--bare"), "sem --bare (exige chave de API)");
  eq([visto.entrada, visto.cwd], ["PROMPT " + SENT, "C:/tmp/leitor"]);
  ok(!JSON.stringify(visto.args).includes(SENT), "o texto da pagina foi para a linha de comando");
  eq((await corpo(await responder({ body: "{}" })))[1].error.code, "claude_pedido_invalido");
  eq((await corpo(await responder({ body: JSON.stringify({ model: "sonnet; rm -rf", messages: [{ content: "x" }], response_format: { json_schema: { schema: {} } } }) })))[0], 200, "modelo estranho cai no padrao");
  eq(visto.args[2], "sonnet");
  const sem = adap.criarAdaptador({ executavel: null, executar: async () => { throw new Error("nao devia rodar"); } });
  eq((await corpo(await sem({ body: JSON.stringify({ model: "sonnet", messages: [{ content: "x" }], response_format: { json_schema: { schema: {} } } }) })))[1].error.code, "claude_ausente");
});

await t("D5 o processo de verdade: o texto entra pelo stdin e o JSON sai pelo stdout; o ambiente do filho NAO tem o segredo da edge fina; no prazo o processo e morto e o fetch rejeita como o do OpenRouter (TimeoutError)", async () => {
  const dir = mkdtempSync(join(tmpdir(), "cx-claude-falso-"));
  const eco = join(dir, "eco.mjs");
  writeFileSync(eco, "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>{process.stdout.write(JSON.stringify({type:'result',is_error:false,structured_output:{n:s.length,tem_segredo:Object.keys(process.env).some(k=>/CX_SITE_LOCAL_SECRET|OB_CX_/.test(k)),args:process.argv.length},usage:{input_tokens:1,output_tokens:1},total_cost_usd:0.001,modelUsage:{}}))})");
  process.env.CX_SITE_LOCAL_SECRET = "segredo-que-nao-pode-vazar";
  try {
    const r = await adap.executarClaude(process.execPath, [eco, "--flag"], "x".repeat(70000), { cwd: dir });
    eq([r.tipo, r.codigo], ["ok", 0]);
    eq(JSON.parse(r.stdout).structured_output, { n: 70000, tem_segredo: false, args: 3 });
  } finally { delete process.env.CX_SITE_LOCAL_SECRET; }
  const dorme = join(dir, "dorme.mjs");
  writeFileSync(dorme, "process.stdin.resume(); setTimeout(()=>{}, 20000);");
  const responder = adap.criarAdaptador({ executavel: process.execPath, executar: (exe, args, entrada, o) => adap.executarClaude(exe, [dorme], entrada, o) });
  const t0 = Date.now();
  const e = await rejeita(responder({ body: JSON.stringify({ model: "sonnet", messages: [{ content: "x" }], response_format: { json_schema: { schema: {} } } }), signal: AbortSignal.timeout(300) }));
  ok(e.name === "TimeoutError" && Date.now() - t0 < 10_000, "nome " + e.name);
  // o executavel que nao existe
  eq((await adap.executarClaude(join(dir, "nao-existe.exe"), [], "x", { cwd: dir })).tipo, "ausente");
});

await t("D6 o executavel: OB_CX_CLAUDE manda; no Windows o claude.exe do PATH ou do instalador nativo (%USERPROFILE%\\.local\\bin) - o claude.cmd do npm NAO; no Mac o claude do PATH, ~/.local/bin, ~/.claude/local, /opt/homebrew/bin", async () => {
  const ex = (lista) => (p) => lista.includes(p.replace(/\\/g, "/"));
  eq(adap.acharClaude({ env: { OB_CX_CLAUDE: "D:/x/claude.exe" }, plataforma: "win32", existe: ex(["D:/x/claude.exe"]) }), "D:/x/claude.exe");
  eq(adap.acharClaude({ env: { OB_CX_CLAUDE: "D:/x/claude.exe" }, plataforma: "win32", existe: ex([]) }), null);
  eq(adap.acharClaude({ env: { PATH: "C:/a;C:/npm", USERPROFILE: "C:/Users/p" }, plataforma: "win32", existe: ex(["C:/npm/claude.cmd", "C:/Users/p/.local/bin/claude.exe"]) })?.replace(/\\/g, "/"), "C:/Users/p/.local/bin/claude.exe");
  eq(adap.acharClaude({ env: { PATH: "C:/npm", USERPROFILE: "C:/Users/p" }, plataforma: "win32", existe: ex(["C:/npm/claude.cmd"]) }), null);
  eq(adap.acharClaude({ env: { PATH: "/usr/bin", HOME: "/Users/p" }, plataforma: "darwin", existe: ex(["/opt/homebrew/bin/claude"]) })?.replace(/\\/g, "/"), "/opt/homebrew/bin/claude");
  eq(adap.acharClaude({ env: { PATH: "/usr/bin", HOME: "/Users/p" }, plataforma: "darwin", existe: ex(["/Users/p/.claude/local/claude"]) })?.replace(/\\/g, "/"), "/Users/p/.claude/local/claude");
});

// ============================================================================ E. o cliente da edge fina
function edgeFinaFalsa(respostas = {}) {
  const pedidos = [];
  const f = async (url, init) => {
    const b = JSON.parse(init.body);
    pedidos.push({ url: String(url), segredo: init.headers["x-cx-site-local"], body: b });
    const r = (respostas[b.action] ?? (() => ({ status: 200, body: { ok: true, data: {} } })))(b);
    if (r instanceof Error) throw r;
    return new Response(JSON.stringify(r.body), { status: r.status ?? 200 });
  };
  return { f, pedidos };
}
const INSUMOS = { prompts: { ob_cx_site_home_v2: { prompt: "HOME {{ofertas}} {{cadastro}} {{url}} {{pagina}}", llm_model: "typesafe/jev-router", temperature: 0, active: true },
  ob_cx_site_deep_v1: { prompt: "DEEP {{ofertas}} {{cadastro}} {{url}} {{paginas}}", llm_model: "anthropic/claude-sonnet-5.5", temperature: null, active: true } },
  ofertas: [{ id: "agentes-de-ia", name: "Agentes de IA", resolve: "Agentes", setores: ["seguros"], porte_minimo: {}, mercados: ["BR"], contraindicacoes: [], sinais_v2: [], version: 1 }] };

await t("E1 o cliente: claim de UMA rodada (gravando) -> a acao claim; apply e release; qualquer outra RPC (o kick, a purga_lista, o cancel) = recusa SEM rede; o segredo vai no header, nunca na URL", async () => {
  const e = edgeFinaFalsa({ claim: () => ({ body: { ok: true, data: { entregues: 0, itens: [] } } }) });
  const c = fino.criarClienteFino({ url: "https://p.supabase.co", segredo: "S".repeat(64), fetchBase: e.f });
  const R = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee", W = "11111111-2222-4333-8444-555555555555";
  eq((await c.rpc("ob_cx_site_claim", { p_worker_id: W, p_limit: 1, p_lease_s: 420, p_rounds: [R], p_actor: "ob-cx-site", p_dry_run: false })).data, { entregues: 0, itens: [] });
  eq(e.pedidos[0], { url: "https://p.supabase.co/functions/v1/ob-cx-site-local", segredo: "S".repeat(64), body: { action: "claim", worker_id: W, round_id: R, lease_s: 420 } });
  for (const a of [{ p_rounds: null, p_dry_run: false }, { p_rounds: [], p_dry_run: false }, { p_rounds: [R, R], p_dry_run: false }, { p_rounds: [R], p_dry_run: true }, { p_rounds: ["x"], p_dry_run: false }]) {
    const r = await c.rpc("ob_cx_site_claim", { p_worker_id: W, ...a });
    eq([r.error.code, r.error.message.split(":")[0]], ["22023", "rodada_obrigatoria"], JSON.stringify(a));
  }
  await c.rpc("ob_cx_site_apply", { p_job_id: "j", p_claim_id: "c", p_resultado: { desfecho: "concluido" }, p_custo: [], p_actor: "x", p_dry_run: false });
  await c.rpc("ob_cx_site_worker_release", { p_worker_id: W, p_actor: "x", p_dry_run: false });
  eq(e.pedidos.slice(1).map((p) => p.body), [{ action: "apply", job_id: "j", claim_id: "c", resultado: { desfecho: "concluido" }, custo: [] }, { action: "release", worker_id: W }]);
  for (const n of ["ob_cx_site_kick", "ob_cx_site_purga_lista", "ob_cx_site_cancel", "ob_cx_site_reler"]) eq((await c.rpc(n, {})).error.code, "PGRST202", n);
  eq(e.pedidos.length, 3);
  ok(!e.pedidos.some((p) => p.url.includes("S".repeat(64))));
});

await t("E2 os insumos: uma vez por cliente; o prompt do banco; o MODELO DA CONFIGURACAO DO LEITOR no lugar do id do OpenRouter; as ofertas; tabela fora = recusa", async () => {
  const e = edgeFinaFalsa({ insumos: () => ({ body: { ok: true, data: INSUMOS } }) });
  const c = fino.criarClienteFino({ url: "https://p.supabase.co", segredo: "S", fetchBase: e.f, modelo: "sonnet" });
  eq((await c.from("prompts").select("prompt").eq("id", "ob_cx_site_home_v2").maybeSingle()).data, { prompt: INSUMOS.prompts.ob_cx_site_home_v2.prompt });
  eq((await c.from("prompt_configs").select("llm_model, temperature, active").eq("prompt_id", "ob_cx_site_deep_v1").maybeSingle()).data, { llm_model: "sonnet", temperature: null, active: true });
  eq((await c.from("prompts").select("prompt").eq("id", "outro").maybeSingle()).data, null);
  eq((await c.from("ob_offers_luby").select("x").eq("active", true).not("setores", "is", null).order("id")).data, INSUMOS.ofertas);
  eq((await c.from("ob_cx_sites").select("x").eq("a", 1).maybeSingle()).error.code, "PGRST205");
  eq(e.pedidos.length, 1, "os insumos uma vez");
});

await t("E3 o Storage RECUSA (nada sobe ao bucket a partir do computador; nada e apagado por ele) sem rede; os erros no formato do supabase-js: 401 = PGRST301 (configuracao), 503 e rede = PGRST000 (passageiro), a recusa do banco com o codigo dele", async () => {
  const e = edgeFinaFalsa({ apply: (b) => b.job_id === "401" ? { status: 401, body: { ok: false, motivo: "nao_autorizado" } }
    : b.job_id === "503" ? { status: 503, body: { ok: false, motivo: "secret_lookup_failed" } }
    : b.job_id === "rede" ? new TypeError("fetch failed")
    : { status: 409, body: { ok: false, motivo: "recusa_do_banco", erro_banco: { code: "22023", message: "resultado_invalido: x" } } } });
  const c = fino.criarClienteFino({ url: "https://p.supabase.co", segredo: "S", fetchBase: e.f });
  const st = c.storage.from("cx-sites");
  eq([(await st.upload("a/b.md", SENT)).error.message, (await st.remove(["a/b.md"])).error.message], ["upload_recusado_no_leitor", "remove_recusado_no_leitor"]);
  eq(e.pedidos.length, 0);
  const err = async (j) => (await c.rpc("ob_cx_site_apply", { p_job_id: j })).error;
  eq([await err("401"), await err("503"), await err("rede"), await err("409")], [{ code: "PGRST301", message: "nao_autorizado" }, { code: "PGRST000", message: "secret_lookup_failed" },
    { code: "PGRST000", message: "edge_fina_inalcancavel" }, { code: "22023", message: "resultado_invalido: x" }]);
});

// ============================================================================ F. o carregador
await t("F1 o carregador: o codigo da edge sem o import remoto, o Deno.env do leitor e o Deno.serve MUDO (nenhum servidor aberto); arquivo sem o import = erro", async () => {
  const pasta = mkdtempSync(join(tmpdir(), "cx-carregar-"));
  let criado = null;
  const edge = await carregar.carregarEdge({ env: (k) => ({ OB_CX_SITE_LOCAL: "1" })[k], criarCliente: (...a) => (criado = a), pasta });
  ok(typeof edge.handler === "function" && typeof edge.localizar === "function" && edge.ACTOR === "ob-cx-site");
  eq(globalThis.Deno.env.get("OB_CX_SITE_LOCAL"), "1");
  ok(readdirSync(pasta).length === 1, "a copia do codigo na pasta do leitor");
  const sem = join(pasta, "sem-import.ts");
  writeFileSync(sem, "export const x = 1;\n");
  ok((await rejeita(carregar.carregarEdge({ src: sem, env: () => undefined, criarCliente: () => null, pasta }))).message.includes("import"));
  void criado;
});

// ============================================================================ G. o leitor de ponta a ponta (modo local)
const PAGINA = ["# Seguradora Exemplo", "Somos uma seguradora com 40 anos de historia, desde 1985 no mercado, presente em todo o Brasil.",
  "Seguro auto e residencial para você e sua empresa.", "Autorizada pela SUSEP.", `Equipe: ${SENT}`].join("\n\n");
const DADOS = { situacao_leitura: "lido", setor: { valor: "seguros", trecho: "Somos uma seguradora" }, vende: { valor: "servico", trecho: "Seguro auto e residencial" },
  publico: { valor: "ambos", trecho: "para você e sua empresa" }, potencial_cliente: { valor: "sim", trecho: "Somos uma seguradora com 40 anos" },
  concorrente: { valor: "nao", trecho: "Seguro auto e residencial para você" }, setor_regulado: { valor: "sim", trecho: "Autorizada pela SUSEP." },
  ti_propria: { valor: "nao_da_para_saber", trecho: "" }, sinais_legado: [{ valor: "desde 1985", trecho: "desde 1985 no mercado" }],
  paises: [{ valor: "BR", trecho: "presente em todo o Brasil" }], idioma_site: "pt",
  bom_alvo: { valor: "sim", motivo: "setor_da_oferta", confianca: "media", trecho: "Somos uma seguradora com 40 anos" } };
const R0 = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";

async function cenario({ claude = () => sai({ ...SAIDA_OK, structured_output: DADOS, result: JSON.stringify(DADOS) }), saudeOk = true, fino401 = false, travado = false } = {}) {
  const site = await servidor("127.0.0.1", (req) => req.url === "/robots.txt" ? { status: 404 } : { status: 200, body: "<html>ok</html>" });
  const base = mkdtempSync(join(tmpdir(), "cx-leitor-base-"));
  const exe = join(base, "claude.exe"); writeFileSync(exe, "");
  const URL_SITE = `http://www.empresa-teste.com.br:${site.porta}/`;
  const reg = { edge: [], servidor: [], claude: [], logs: [] };
  let entregou = false;
  const fetchBase = async (url, init = {}) => {
    const u = new URL(String(url));
    if (u.host === "127.0.0.1:18799") {
      reg.servidor.push({ path: u.pathname, cab: init.headers?.[rede.CABECALHO_SERVIDOR] ?? init.headers?.["X-Ob-Cx-Leitor"] });
      if (u.pathname === "/saude") return new Response(JSON.stringify(saudeOk ? { ok: true, servico: "ob-cx-leitor-crawl4ai", crawl4ai: "0.9.5" } : { ok: false, servico: "ob-cx-leitor-crawl4ai", motivo: "leitor_navegador_quebrado" }));
      if (u.pathname === "/scrape") return new Response(JSON.stringify({ ok: true, markdown: PAGINA }), { status: 200, headers: { "x-c4-cost": "0" } });
      throw new Error("servidor local fora do contrato: " + u.pathname);
    }
    if (u.host === "fake.supabase.co" && u.pathname === "/functions/v1/ob-cx-site-local") {
      const b = JSON.parse(init.body);
      reg.edge.push({ action: b.action, segredo: init.headers["x-cx-site-local"], body: b });
      if (fino401) return new Response(JSON.stringify({ ok: false, motivo: "nao_autorizado" }), { status: 401 });
      const d = {
        pendencia: () => ({ autorizada: true, ativa: true, pendentes: entregou ? 0 : 1, has_work: !entregou, parada: false }),
        insumos: () => INSUMOS,
        claim: () => {
          if (entregou) return { worker_ocupado: false, entregues: 0, itens: [] };
          entregou = true;
          return { worker_ocupado: false, entregues: 1, itens: [{ job_id: "99999999-8888-4777-8666-555555555555", claim_id: "12345678-1234-4234-8234-123456789012",
            round_id: R0, company_slug: "empresa-teste", etapa: "home", tentativas: 0, reserva_usd: 0.032, url_cadastro: URL_SITE,
            cadastro: { name: "Seguradora Exemplo", industry: "Insurance", employee_count: 500, hq_location: "Brazil", website: URL_SITE }, site: null }] };
        },
        apply: () => ({ status: "feito", chamadas: b.custo.length }),
        release: () => ({ liberado: true }),
        purga: () => ({ listados: 0, apagados: 0, falhou: 0 }),
      }[b.action];
      if (!d) throw new Error("edge fina fora do contrato: " + b.action);
      return new Response(JSON.stringify({ ok: true, action: b.action, data: d() }));
    }
    throw new Error("o leitor chamou fora do contrato: " + u.href);
  };
  if (travado) { mkdirSync(join(base, "estado"), { recursive: true }); writeFileSync(join(base, "estado", R0 + ".lock"), String(process.ppid)); }
  const antes = globalThis.fetch;
  const codigo = await leitor.rodar({
    argv: ["--round", R0, "--simultaneas", "2"],
    env: { CX_SITE_LOCAL_SECRET: "segredo-local-de-teste", OB_CX_SUPABASE_URL: "https://fake.supabase.co", OB_CX_LEITOR_BASE: base,
      OB_CX_LEITOR_PORTA: "18799", OB_CX_CLAUDE: exe, OB_CX_LEITOR_PYTHON: join(base, "python-que-nao-existe") },
    fetchBase, dormir: async () => {}, log: (o) => reg.logs.push(JSON.stringify(o)), sinais: {},
    executar: async (e, args, entrada, o) => { reg.claude.push({ args, entrada, cwd: o.cwd }); return claude(); },
    destino: destino.criarDestino({ resolver: async () => ["127.0.0.1"], permitidos: [`127.0.0.1|${site.porta}`] }),
  });
  const fetchVoltou = globalThis.fetch === antes;
  await site.fechar();
  const est = existsSync(join(base, "estado", R0 + ".json")) ? readFileSync(join(base, "estado", R0 + ".json"), "utf8") : "";
  return { codigo, reg, base, est: est ? JSON.parse(est) : null, estTexto: est, site, fetchVoltou,
    tmpVazio: !existsSync(join(base, "tmp", "leitor-" + R0)), travaSaiu: !existsSync(join(base, "estado", R0 + ".lock")) };
}

await t("G1 de ponta a ponta no modo local: a 1a conversa confere o segredo; o servidor reaproveitado (saude); a claim de UMA rodada; o robots e a home pelo site de teste e pelo servidor local; a IA pelo claude (o texto no stdin); o apply com local_scrape e claude_code_site_home (US$ 0, sem creditos, com o equivalente e o modelo real); a purga a cada volta; sai 0 sem trabalho, com o estado so de contadores, a pasta temporaria vazia, a trava solta e o fetch devolvido", async () => {
  const x = await cenario();
  eq(x.codigo, 0, "saida; logs: " + x.reg.logs.join(" | "));
  // duas faixas (--simultaneas 2): cada volta = insumos, as claims das faixas, o apply da empresa entregue, o release e a purga
  const acoes = x.reg.edge.map((e) => e.action);
  eq([acoes[0], acoes.at(-1), acoes.filter((a) => a === "apply").length, acoes.filter((a) => a === "release").length,
      acoes.filter((a) => a === "purga").length, acoes.filter((a) => a === "insumos").length], ["pendencia", "pendencia", 1, 2, 2, 2]);
  ok(acoes.indexOf("insumos") < acoes.indexOf("claim") && acoes.indexOf("claim") < acoes.indexOf("apply") && acoes.indexOf("apply") < acoes.indexOf("release"), "a ordem de uma volta: " + acoes);
  ok(x.reg.edge.every((e) => e.segredo === "segredo-local-de-teste"), "o segredo da edge fina em todo pedido");
  ok(x.reg.edge.filter((e) => e.action === "claim").every((e) => e.body.round_id === R0 && e.body.lease_s === 420), "toda claim e da rodada do leitor");
  const ap = x.reg.edge.find((e) => e.action === "apply").body;
  eq([ap.resultado.desfecho, ap.resultado.situacao, ap.resultado.modelo, ap.resultado.decisao.bom_alvo.valor], ["concluido", "lido", "claude-sonnet-5-5", "sim"]);
  eq(ap.custo.map((c) => [c.fonte, "creditos" in c, c.cost_usd ?? null, c.equivalente_api_usd ?? null, c.modelo ?? null]),
     [["local_scrape", false, null, null, null], ["claude_code_site_home", false, 0, 0.006256, "claude-sonnet-5-5"]]);
  eq(x.site.pedidos.map((p) => p.path), ["/robots.txt", "/"]);
  eq(x.reg.servidor.map((s) => [s.path, s.cab]), [["/saude", "1"], ["/scrape", "1"]]);
  eq(x.reg.claude.length, 1);
  ok(x.reg.claude[0].entrada.includes("Somos uma seguradora") && x.reg.claude[0].args[2] === "sonnet", "a pagina no stdin, o Sonnet da configuracao");
  ok(!JSON.stringify(x.reg.claude[0].args).includes(SENT), "texto nos argumentos");
  eq([x.est.situacao, x.est.saiu_por, x.est.polls, x.est.lidos, x.est.processados, x.est.parou_por], ["terminou", "sem_trabalho", 2, 1, 1, null]);
  ok(!x.estTexto.includes(SENT) && !x.estTexto.includes("segredo-local-de-teste") && !x.estTexto.includes("empresa-teste"), "o estado so com contadores");
  // a lista fechada das chaves do estado: nada alem dos contadores, dos codigos e dos carimbos (um eco da resposta do poll
  // ou do item entregue entraria como chave nova)
  eq(Object.keys(x.est).sort(), ["round_id", "pid", "inicio", "atualizado", "polls", ...leitor.CONTADORES, "purgados", "situacao",
    "parou_por", "o_que_fazer", "saiu_por"].sort(), "as chaves do estado");
  ok(Object.entries(x.est).every(([k, v]) => v === null || typeof v === "number" || (typeof v === "string" && v.length <= 200)), "valores curtos");
  ok(!x.reg.logs.join("\n").includes(SENT) && !logsEdge.join("\n").includes(SENT) && logsEdge.length >= 2, "log com texto de pagina");
  ok(x.tmpVazio && x.travaSaiu && x.fetchVoltou, "pasta temporaria, trava e fetch");
});

await t("G2 a cota do Claude esgotada na 1a empresa = o disjuntor: sai 4 com parou_por claude_cota_esgotada e o que fazer no estado; o apply devolve a empresa como configuracao (nada perdido); sem 2a chamada ao claude", async () => {
  const x = await cenario({ claude: () => sai({ ...SAIDA_SEM_LOGIN, result: "You've hit your limit · resets 7pm" }) });
  eq([x.codigo, x.est.situacao, x.est.parou_por], [4, "parado", "claude_cota_esgotada"]);
  ok(x.est.o_que_fazer && /cota/i.test(x.est.o_que_fazer), "o que fazer: " + x.est.o_que_fazer);
  const ap = x.reg.edge.find((e) => e.action === "apply").body;
  eq([ap.resultado, ap.custo.map((c) => [c.fonte, c.motivo])], [{ desfecho: "configuracao", motivo: "claude_cota_esgotada" }, [["local_scrape", undefined], ["claude_code_site_home", "claude_cota_esgotada"]]]);
  eq(x.reg.claude.length, 1);
  ok(x.tmpVazio && x.travaSaiu);
});

await t("G3 paradas ANTES de ler: navegador quebrado (a saude do servidor) = 4 leitor_navegador_quebrado sem nenhuma claim; segredo recusado pela edge fina = 4 edge_fina_nao_autorizada sem tocar no servidor; outro leitor vivo nesta analise (a trava com um pid vivo) = 3", async () => {
  let x = await cenario({ saudeOk: false });
  eq([x.codigo, x.est.parou_por, x.reg.edge.map((e) => e.action), x.site.pedidos.length], [4, "leitor_navegador_quebrado", ["pendencia"], 0]);
  ok(/navegador/i.test(x.est.o_que_fazer ?? ""), "o que fazer");
  x = await cenario({ fino401: true });
  eq([x.codigo, x.est.parou_por, x.reg.servidor.length], [4, "edge_fina_nao_autorizada", 0]);
  x = await cenario({ travado: true });
  eq([x.codigo, x.reg.edge.length], [3, 0]);
});

await t("G4 a linha de comando: sem o segredo = 2 (nada e criado); rodada que nao e uuid = 2", async () => {
  const base = mkdtempSync(join(tmpdir(), "cx-leitor-cli-"));
  const logs = [];
  eq(await leitor.rodar({ argv: ["--round", R0], env: { OB_CX_LEITOR_BASE: base }, log: (o) => logs.push(o), sinais: {} }), 2);
  eq(await leitor.rodar({ argv: ["--round", "x"], env: { CX_SITE_LOCAL_SECRET: "s", OB_CX_LEITOR_BASE: base }, log: (o) => logs.push(o), sinais: {} }), 2);
  eq([logs.map((l) => l.erro), readdirSync(base)], [["segredo_ausente", "round_invalido"], []]);
});

console.log(`\n${pass} de ${pass + fails.length} ok`);
if (fails.length) { console.log("FALHAS:\n" + fails.join("\n")); process.exit(1); }
