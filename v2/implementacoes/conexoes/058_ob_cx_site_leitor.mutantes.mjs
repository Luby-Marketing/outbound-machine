// Rodada de mutantes do LEITOR LOCAL (tarefa 9.0 de prd-site-empresa-e-ofertas): cada mutante sabota UMA garantia de um
// arquivo do leitor (destino, rede, adaptador, cliente da edge fina, leitor) numa COPIA da pasta do leitor, e a suite
// 058_ob_cx_site_leitor.unit.test.mjs (apontada para a copia por OB_CX_LEITOR_DIR) tem de reprovar. M0 primeiro.
// Uso, de dentro de v2/implementacoes/conexoes:   node 058_ob_cx_site_leitor.mutantes.mjs
import { readFileSync, writeFileSync, mkdtempSync, cpSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const LEITOR = "../../../plugins/outbound-campaigns/skills/campanha-conexoes/leitor";
const SUITE = "058_ob_cx_site_leitor.unit.test.mjs";

const MUTANTS = [
  // destino.mjs
  ["destino: 10/8 sai da lista", "destino.mjs", '"0.0.0.0/8", "10.0.0.0/8", ', '"0.0.0.0/8", '],
  ["destino: o IPv4 do NAT64 nao e conferido", "destino.mjs", "  if (dentro(n, NAT64)) return ipInterno(v4Texto(n & 0xffffffffn));\n", ""],
  ["destino: o que nao e IP e publico (falha aberta)", "destino.mjs", "  if (isIP(t) !== 6) return true;", "  if (isIP(t) !== 6) return false;"],
  ["destino: so o 1o endereco do DNS e conferido", "destino.mjs", "if (ips.some((ip) => !publico(ip, porta))) throw", "if (!publico(ips[0], porta)) throw"],
  ["destino: qualquer porta", "destino.mjs", 'if (!PORTAS_PERMITIDAS.has(porta) && ![...ok].some((x) => x.endsWith(`|${porta}`))) throw new Recusa("porta_nao_permitida");', ""],
  // rede.mjs
  ["rede: o socket NAO e preso no IP conferido (resolve de novo: rebinding)", "rede.mjs", "      lookup: (_h, opts, cb) => (opts && opts.all ? cb(null, [{ address: ip, family: familia }]) : cb(null, ip, familia)),\n", ""],
  ["rede: a recusa do destino vira falha de rede comum", "rede.mjs", '      if (e instanceof Recusa && e.motivo !== "dns") throw e;\n', ""],
  ["rede: a pagina pedida direto vai sem a conferencia", "rede.mjs", "    return fetchSeguro(u.href, init);", "    return fetchBase(u.href, init);"],
  ["rede: a chave da nuvem vai ao servidor local", "rede.mjs", '    for (const k of Object.keys(h)) if (k.toLowerCase() === "authorization") delete h[k];\n', ""],
  ["rede: sem o cabecalho do leitor", "rede.mjs", '    h[CABECALHO_SERVIDOR] = "1";\n', ""],
  ["rede: o servidor fora vira falha de rede (passageiro, nao configuracao)", "rede.mjs", 'if (!init.signal?.aborted && ["ECONNREFUSED"', 'if (false && ["ECONNREFUSED"'],
  ["rede: qualquer rota da nuvem vai ao servidor", "rede.mjs", '    if (!ROTAS_DO_SERVIDOR.has(u.pathname) || String(init.method ?? "GET").toUpperCase() !== "POST") throw new TypeError("fetch failed");\n', ""],
  // adaptador-claude.mjs
  ["adaptador: sem --safe-mode (CLAUDE.md, hooks e plugins da pessoa entram)", "adaptador-claude.mjs", '"--setting-sources", "user", "--safe-mode",', '"--setting-sources", "user",'],
  ["adaptador: com ferramentas", "adaptador-claude.mjs", '"--tools", "",\n', ""],
  ["adaptador: o texto da pagina vai na linha de comando", "adaptador-claude.mjs", "    const r = await executar(executavel, flags(modelo, esquema), conteudo,", "    const r = await executar(executavel, [...flags(modelo, esquema), conteudo], conteudo,"],
  ["adaptador: a cota esgotada vira erro da API (passageiro: o disjuntor nao para)", "adaptador-claude.mjs", "    if (COTA.test(texto)) return erro(402, \"claude_cota_esgotada\");\n", ""],
  ["adaptador: sem login vira erro da API", "adaptador-claude.mjs", "    if (LOGIN.test(texto)) return erro(401, \"claude_sem_login\");\n", ""],
  ["adaptador: o modelo e o 1o do modelUsage (o Haiku de dentro do claude)", "adaptador-claude.mjs", "  const lista = daFamilia.length ? daFamilia : mu;", "  const lista = mu.slice(0, 1);"],
  ["adaptador: a IA local custa o equivalente em dinheiro", "adaptador-claude.mjs", "    usage: { cost: 0, prompt_tokens:", "    usage: { cost: Number.isFinite(eq) ? eq : 0, prompt_tokens:"],
  ["adaptador: o processo filho herda o segredo", "adaptador-claude.mjs", "env: semSegredos(process.env) });", "env: process.env });"],
  ["adaptador: o prazo nao mata o processo", "adaptador-claude.mjs", '    signal?.addEventListener("abort", aoAbortar, { once: true });\n', ""],
  ["adaptador: o claude.cmd do npm serve", "adaptador-claude.mjs", 'const nome = win ? "claude.exe" : "claude";', 'const nome = win ? "claude.cmd" : "claude";'],
  // cliente-fino.mjs
  ["cliente: a claim aceita varias rodadas", "cliente-fino.mjs", "!Array.isArray(a.p_rounds) || a.p_rounds.length !== 1 ||", "!Array.isArray(a.p_rounds) ||"],
  ["cliente: a claim aceita dry_run", "cliente-fino.mjs", "if (a.p_dry_run !== false || ", "if ("],
  ["cliente: RPC fora do contrato vai a edge fina", "cliente-fino.mjs", '    return recusa("PGRST202", "rpc_fora_do_leitor");', "    return chamar({ action: nome, ...a });"],
  ["cliente: o modelo do prompt_configs (o id do OpenRouter) vai ao adaptador", "cliente-fino.mjs", "{ llm_model: modelo, temperature:", "{ llm_model: p.llm_model, temperature:"],
  ["cliente: o Storage aceita o upload", "cliente-fino.mjs", 'upload: async () => ({ data: null, error: { message: "upload_recusado_no_leitor" } }),', 'upload: async () => ({ data: { path: "x" }, error: null }),'],
  ["cliente: o segredo recusado vira passageiro", "cliente-fino.mjs", 'if (r.status === 401) return { data: null, error: { code: "PGRST301", message: motivo } };', 'if (r.status === 401) return { data: null, error: { code: "PGRST000", message: motivo } };'],
  // leitor.mjs
  ["leitor: sem a 1a conferencia do segredo", "leitor.mjs", '    if (p0.error) return parar(4, p0.error.code === "PGRST301"', '    if (false) return parar(4, p0.error.code === "PGRST301"'],
  ["leitor: sem a trava da analise", "leitor.mjs", '  if (!travar(trava)) { log({ erro: "outro_leitor_nesta_analise" }); return 3; }', "  travar(trava);"],
  ["leitor: o navegador quebrado nao para", "leitor.mjs", '  if (s.ok !== true) return { erro: s.motivo || "leitor_navegador_quebrado" };\n', ""],
  ["leitor: a parada por configuracao e ignorada (segue o laco)", "leitor.mjs", "      if (b.parou_por) {", "      if (false) {"],
  ["leitor: a pasta temporaria fica", "leitor.mjs", "    rmSync(tmp, { recursive: true, force: true });\n    rmSync(trava, { force: true });", "    rmSync(trava, { force: true });"],
  ["leitor: sem a purga a cada volta", "leitor.mjs", "      const pg = await fino.purga();", "      const pg = { error: true };"],
  ["leitor: o estado ecoa a resposta do poll (chave fora da lista)", "leitor.mjs", "      for (const k of CONTADORES) if (Number.isFinite(poll?.[k])) e[k] += poll[k];", "      for (const k of CONTADORES) if (Number.isFinite(poll?.[k])) e[k] += poll[k];\n      e.eco = JSON.stringify(poll);"],
  ["leitor: o fetch global nao e devolvido", "leitor.mjs", "    rotas?.desfazer();\n", ""],
];

const m0 = spawnSync(process.execPath, [SUITE], { env: { ...process.env, OB_CX_LEITOR_DIR: LEITOR }, encoding: "utf8", timeout: 300000 });
if (m0.status !== 0) { console.log("M0 FALHOU: a suite nao passa no original\n" + m0.stdout.slice(-2500)); process.exit(1); }
console.log("M0 ok (a suite passa no original)");
let caught = 0;
const problems = [];
for (const [name, arq, from, to] of MUTANTS) {
  const original = readFileSync(join(LEITOR, arq), "utf8");
  if (!original.includes(from)) { problems.push(`NAO APLICOU: ${name}`); console.log(`NAO APLICOU  ${name}`); continue; }
  const dir = mkdtempSync(join(tmpdir(), "ob-cx-leitor-mutante-"));
  cpSync(LEITOR, dir, { recursive: true });
  writeFileSync(join(dir, arq), original.replace(from, to));
  const res = spawnSync(process.execPath, [SUITE], { env: { ...process.env, OB_CX_LEITOR_DIR: dir }, encoding: "utf8", timeout: 300000 });
  const failed = (res.stdout.match(/^ {2}FAIL .*$/gm) ?? []).map((l) => l.slice(7, 60));
  const quebrou = res.status !== 0 && failed.length === 0;
  if (failed.length || quebrou) caught++;
  else problems.push(`ESCAPOU: ${name}`);
  console.log(`${failed.length || quebrou ? "PEGO   " : "ESCAPOU"}  ${name}  ->  ${quebrou ? "(nao carregou / estourou)" : failed.slice(0, 3).join(" | ")}`);
  rmSync(dir, { recursive: true, force: true });
}
console.log(`\n${caught} de ${MUTANTS.length} mutantes pegos`);
if (problems.length) { console.log(problems.join("\n")); process.exit(1); }
