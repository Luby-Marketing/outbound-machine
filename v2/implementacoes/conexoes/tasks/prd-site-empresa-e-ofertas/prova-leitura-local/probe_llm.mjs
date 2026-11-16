// Sonda: a decisao da home pelo Claude Code local (claude -p), com o MESMO prompt (ob_cx_site_home_v2), o MESMO
// esquema (DECISAO_SCHEMA) e a MESMA conferencia de evidencia (montarDecisao + decisaoErro) da edge ob-cx-site v12.
// Imprime so FORMA e os valores dos campos fixos (nunca texto de pagina - LGPD).
// Uso: node probe_llm.mjs <dir_md> <modelo> <ate_n>
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";

const HERE = dirname(fileURLToPath(import.meta.url));
const REPO = "C:/dev/Tasks/outbound_machine/v2/implementacoes/conexoes";
const DIR = process.argv[2];
const MODELO = process.argv[3] ?? "haiku";
const ATE = Number(process.argv[4] ?? 3);

// a edge, carregada como o harness da 043 (import remoto trocado por stub, Deno global)
globalThis.Deno = { env: { get: () => undefined }, serve: () => {} };
globalThis.__createClient = () => ({});
const src = readFileSync(join(REPO, "edge-functions/ob-cx-site/index.ts"), "utf8")
  .replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-")), "index.ts");
writeFileSync(tmp, src);
const edge = await import(pathToFileURL(tmp).href);

// o prompt da 042d, conferido contra o md5 do banco
const sql = readFileSync(join(REPO, "042d_ob_cx_site_prompt_v2.sql"), "utf8").replace(/\r\n/g, "\n");
const i = sql.indexOf("$prompt$") + "$prompt$".length;
const prompt = sql.slice(i, sql.indexOf("$prompt$", i));
const md5 = createHash("md5").update(prompt).digest("hex");
if (md5 !== "a319bdcd76c696a3a81740c76770d0e6") throw new Error("prompt != banco: " + md5);

const ofertas = edge.textoOfertas(JSON.parse(readFileSync(join(HERE, "ofertas.json"), "utf8")));
const ALVOS = [
  { url: "https://www.pipefy.com/", cad: { name: "Pipefy", industry: "Software Development", employee_count: 628, employee_count_range: "501-1000", hq_location: "San Francisco, CA, United States" },
    jev: { bom_alvo: "sim/alta", setor: "software_produto", concorrente: "nao", potencial: "sim" } },
  { url: "https://www.softplan.com.br/", cad: { name: "Softplan", industry: "Software Development", employee_count: 2022, employee_count_range: "1001-5000", hq_location: "Florianópolis, Brazil" },
    jev: { bom_alvo: "sim/alta", setor: "software_produto", concorrente: "nao", potencial: "sim" } },
  { url: "https://luby.com.br/", cad: { name: "Luby", industry: "IT Services and IT Consulting" },
    jev: { esperado: "concorrente (e a propria Luby)" } },
].slice(0, ATE);

const slug = (u) => createHash("md5").update(u).digest("hex").slice(0, 8);
const SISTEMA = "Você é um classificador. Responda somente no formato JSON pedido, sem texto fora dele.";
const saida = [];
for (const a of ALVOS) {
  const md = readFileSync(join(DIR, `home_${slug(a.url)}.md`), "utf8");
  const pagina = edge.limparMarkdown(md).slice(0, edge.PAGINA_MAX);
  const conteudo = edge.preencher(prompt, { ofertas, cadastro: edge.textoCadastro(a.cad), url: a.url, pagina });
  const args = ["-p", "--model", MODELO, "--output-format", "json", "--json-schema", JSON.stringify(edge.DECISAO_SCHEMA),
    "--tools", "", "--strict-mcp-config", "--no-session-persistence", "--setting-sources", "user", "--system-prompt", SISTEMA];
  const t0 = Date.now();
  const r = spawnSync("C:/Users/karime-luby/.local/bin/claude.exe", args, { input: conteudo, encoding: "utf8", cwd: tmpdir(), maxBuffer: 64 << 20 });
  const ms = Date.now() - t0;
  let j = null; try { j = JSON.parse(r.stdout); } catch { /* */ }
  const dados = j?.structured_output ?? (() => { try { return JSON.parse(j?.result ?? ""); } catch { return null; } })();
  const m = dados ? edge.montarDecisao(dados, pagina, a.url) : { tipo: "sem_json" };
  const d = m.decisao ?? {};
  const v = (k) => d[k] ? `${d[k].valor}${d[k].confianca ? "/" + d[k].confianca : ""}` : null;
  saida.push({
    url: a.url, modelo_pedido: MODELO, ms, api_ms: j?.duration_api_ms ?? null, exit: r.status,
    erro: j?.is_error ? String(j?.result ?? "").slice(0, 200) : (r.status ? (r.stderr || "").slice(0, 200) : null),
    pagina_chars: pagina.length, entrada_chars: conteudo.length,
    usage: j?.usage ? { in: j.usage.input_tokens, cache_w: j.usage.cache_creation_input_tokens, cache_r: j.usage.cache_read_input_tokens, out: j.usage.output_tokens } : null,
    custo_api_equivalente_usd: j?.total_cost_usd ?? null, modelos: j?.modelUsage ? Object.keys(j.modelUsage) : null,
    montada: m.tipo, descartados: m.descartados ?? null, decisao_erro: m.tipo === "decisao" ? edge.decisaoErro(d) : null,
    claude: { bom_alvo: v("bom_alvo"), motivo: d.bom_alvo?.motivo ?? null, setor: v("setor"), concorrente: v("concorrente"), potencial: v("potencial_cliente"), aprofundar: m.aprofundar ?? null },
    jev: a.jev,
  });
}
writeFileSync(join(HERE, `res_${MODELO}.json`), JSON.stringify(saida, null, 1));
for (const s of saida) console.log(JSON.stringify({ url: s.url, ms: s.ms, api_ms: s.api_ms, usage: s.usage, usd_eq: s.custo_api_equivalente_usd, montada: s.montada, desc: s.descartados, erro_banco: s.decisao_erro, claude: s.claude, jev: s.jev, erro: s.erro }));
