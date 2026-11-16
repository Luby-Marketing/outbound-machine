// Sonda: o resumo do aprofundamento pelo Claude Code local, com o prompt ob_cx_site_deep_v1 (044), o esquema e a
// conferencia da edge (corpoDeep + montarResumo). Imprime so FORMA e codigos (LGPD).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = "C:/dev/Tasks/outbound_machine/v2/implementacoes/conexoes";
const [DIR, MODELO, NOME] = [process.argv[2], process.argv[3] ?? "sonnet", process.argv[4] ?? ""];
globalThis.Deno = { env: { get: () => undefined }, serve: () => {} };
globalThis.__createClient = () => ({});
const src = readFileSync(join(REPO, "edge-functions/ob-cx-site/index.ts"), "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-")), "index.ts"); writeFileSync(tmp, src);
const edge = await import(pathToFileURL(tmp).href);
const sql = readFileSync(join(REPO, "044_ob_cx_site_prompt_deep.sql"), "utf8").replace(/\r\n/g, "\n");
const i = sql.indexOf("$prompt$") + 8; const prompt = sql.slice(i, sql.indexOf("$prompt$", i));
const md5 = createHash("md5").update(prompt).digest("hex");
if (md5 !== "4a3d14263df76124724316a05dcadeef") throw new Error("prompt != banco: " + md5);
const sinais = JSON.parse(readFileSync(join(HERE, "sinais.json"), "utf8"));
const ofertas = JSON.parse(readFileSync(join(HERE, "ofertas.json"), "utf8")).map((o) => ({ ...o, sinais_v2: sinais[o.id] }));
const man = JSON.parse(readFileSync(join(DIR, "manifesto.json"), "utf8"));
const lim = Math.min(edge.PAGINA_DEEP_MAX, Math.floor(edge.TEXTO_DEEP_MAX / man.length));
const txts = man.map((m) => ({ url: m.url, nivel: m.nivel, texto: edge.limparMarkdown(readFileSync(join(DIR, m.arq), "utf8")).slice(0, lim) }));
const cad = { name: NOME, industry: "Software Development", employee_count: 2022, employee_count_range: "1001-5000", hq_location: "Florianópolis, Brazil" };
const conteudo = edge.preencher(prompt, { ofertas: edge.textoOfertas(ofertas, true), cadastro: edge.textoCadastro(cad), url: man[0].url,
  paginas: txts.map((p) => `### URL: ${p.url}\n${p.texto}`).join("\n\n") });
const ids = ofertas.map((o) => o.id);
const schema = edge.corpoDeep({ model: "x", temperature: null, prompt }, conteudo, ids).response_format.json_schema.schema;
const args = ["-p", "--model", MODELO, "--output-format", "json", "--json-schema", JSON.stringify(schema), "--tools", "",
  "--strict-mcp-config", "--no-session-persistence", "--setting-sources", "user", "--system-prompt",
  "Você é um analista. Responda somente no formato JSON pedido, sem texto fora dele."];
const t0 = Date.now();
const r = spawnSync("C:/Users/karime-luby/.local/bin/claude.exe", args, { input: conteudo, encoding: "utf8", cwd: tmpdir(), maxBuffer: 64 << 20 });
const ms = Date.now() - t0;
let j = null; try { j = JSON.parse(r.stdout); } catch { /* */ }
const dados = j?.structured_output ?? null;
writeFileSync(join(HERE, "deep_saida.json"), JSON.stringify({ structured_output: dados, result_len: String(j?.result ?? "").length, stop: j?.stop_reason, subtype: j?.subtype }));
const urlsLidas = new Set(txts.map((p) => p.url));
const forma = (v) => Array.isArray(v) ? `array(${v.length})` : (v && typeof v === "object" ? `obj{${Object.keys(v).join(",")}}` : typeof v);
if (dados) console.log("FORMA", JSON.stringify(Object.fromEntries(Object.entries(dados).map(([k, v]) => [k, forma(v)]))));
if (dados) for (const [k, v] of Object.entries(dados)) if (Array.isArray(v)) console.log("ITENS", k, JSON.stringify(v.map((x) => x && typeof x === "object" ? Object.fromEntries(Object.entries(x).map(([kk, vv]) => [kk, kk === "url" ? (urlsLidas.has(vv) ? "url_lida" : "url_NAO_lida:" + String(vv).slice(0, 60)) : (typeof vv === "string" ? (vv.length > 25 ? `str(${vv.length})` : vv) : forma(vv))])) : x)));
const m = dados ? edge.montarResumo(dados, txts, ofertas, NOME) : { tipo: "sem_json" };
const ad = m.resumo?.aderencias ?? m.resumo?.ofertas ?? null;
console.log(JSON.stringify({ paginas: txts.length, entrada_chars: conteudo.length, ms, api_ms: j?.duration_api_ms ?? null, exit: r.status,
  erro: j?.is_error ? String(j?.result ?? "").slice(0, 160) : (r.status ? (r.stderr || "").slice(0, 160) : null),
  usage: j?.usage ? { in: j.usage.input_tokens, cache_w: j.usage.cache_creation_input_tokens, cache_r: j.usage.cache_read_input_tokens, out: j.usage.output_tokens } : null,
  usd_eq: j?.total_cost_usd ?? null, modelos: j?.modelUsage ? Object.keys(j.modelUsage) : null,
  montada: m.tipo, ganchos: m.ganchos ?? null, chaves_resumo: m.resumo ? Object.keys(m.resumo) : null,
  aderencias: Array.isArray(ad) ? ad.map((a) => ({ oferta: a?.oferta_id, nivel: a?.aderencia ?? a?.nivel ?? null })) : (ad && typeof ad === "object" ? Object.fromEntries(Object.entries(ad).map(([k, v]) => [k, v?.aderencia ?? v?.nivel ?? (v === null ? null : "?")])) : ad) }));
