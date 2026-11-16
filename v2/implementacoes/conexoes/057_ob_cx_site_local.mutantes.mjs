// Rodada de mutantes da edge fina ob-cx-site-local (tarefa 9.0 de prd-site-empresa-e-ofertas): cada mutante sabota UMA
// garantia do index.ts e a suite 057_ob_cx_site_local.unit.test.mjs tem de reprovar. Roda a suite SEM mutacao primeiro (M0).
// Uso, de dentro de v2/implementacoes/conexoes:   node 057_ob_cx_site_local.mutantes.mjs
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/ob-cx-site-local/index.ts";
const original = readFileSync(SRC, "utf8");
const SUITE = "057_ob_cx_site_local.unit.test.mjs";

const MUTANTS = [
  ["sem a trava do header (vai ao banco sem ele)", '  if (!segredo) return falhar(null, "nao_autorizado", t0);\n', ""],
  ["o confere do banco e ignorado", '  if (conf.data !== true) return falhar(null, "nao_autorizado", t0);', '  if (false) return falhar(null, "nao_autorizado", t0);'],
  ["o confere aceita qualquer verdadeiro (\"true\", 1)", "if (conf.data !== true) return", "if (!conf.data) return"],
  ["secret_ausente e secret_lookup_failed trocados (tudo vira configuracao)", 'm && conf.error.code === "22023" ? m[1] : "secret_lookup_failed"', '"secret_ausente"'],
  ["a mensagem forjada vira secret_ausente (sem o codigo 22023)", 'm && conf.error.code === "22023" ? m[1]', "m ? m[1]"],
  ["a service role ausente nao e conferida", '  if (!url || !chave) return falhar(null, "secret_ausente"', '  if (false) return falhar(null, "secret_ausente"'],
  ["a claim aceita varias rodadas do pedido", "p_rounds: [body.round_id], p_actor: ATOR, p_dry_run: false", "p_rounds: body.p_rounds ?? [body.round_id], p_actor: ATOR, p_dry_run: false"],
  ["a claim obedece o dry_run do pedido", "p_rounds: [body.round_id], p_actor: ATOR, p_dry_run: false", "p_rounds: [body.round_id], p_actor: ATOR, p_dry_run: body.p_dry_run === true"],
  ["a claim pega lote de varias empresas", "p_worker_id: body.worker_id, p_limit: 1,", "p_worker_id: body.worker_id, p_limit: 4,"],
  ["o autor do apply vem do pedido", "p_custo: body.custo, p_actor: ATOR, p_dry_run: false", "p_custo: body.custo, p_actor: String(body.p_actor ?? ATOR), p_dry_run: false"],
  ["o lease aceita qualquer duracao", "(lease as number) >= 30 && (lease as number) <= 900", "(lease as number) >= 0"],
  ["a purga apaga os nomes do pedido", "const nomes = (Array.isArray(l.data) ? l.data as unknown[] : [])", "const nomes = (Array.isArray(body.nomes) ? body.nomes as unknown[] : Array.isArray(l.data) ? l.data as unknown[] : [])"],
  ["os insumos leem a tabela de prompts inteira", '.select("id, prompt").in("id", PROMPTS);', '.select("id, prompt");'],
  ["o log ecoa a resposta do banco", "  log(action, 200, t0, extra);", "  log(action, 200, t0, { ...extra, data } as never);"],
  ["a recusa do banco (22023) vira erro de configuracao", '  if (code === "22023") return "recusa_do_banco";\n', ""],
  ["acao desconhecida e aceita (cai na purga)", "  if (!ACOES.includes(action)) return", "  if (false) return"],
  ["a pendencia aceita round_id que nao e uuid", '    if (!uuid(body.round_id)) return falhar(action, "parametro_invalido", t0, { esperado: "round_id (uuid)" });\n    const p = await', "    const p = await"],
];

const m0 = spawnSync(process.execPath, [SUITE], { env: { ...process.env, OB_CX_SITE_LOCAL_SRC: SRC }, encoding: "utf8", timeout: 120000 });
if (m0.status !== 0) { console.log("M0 FALHOU: a suite nao passa no original\n" + m0.stdout.slice(-2000)); process.exit(1); }
console.log("M0 ok (a suite passa no original)");
const dir = mkdtempSync(join(tmpdir(), "ob-cx-site-local-mutantes-"));
let caught = 0;
const problems = [];
MUTANTS.forEach(([name, from, to], i) => {
  if (!original.includes(from)) { problems.push(`NAO APLICOU: ${name}`); console.log(`NAO APLICOU  ${name}`); return; }
  const path = join(dir, `m${i}.ts`);
  writeFileSync(path, original.replace(from, to));
  const res = spawnSync(process.execPath, [SUITE], { env: { ...process.env, OB_CX_SITE_LOCAL_SRC: path }, encoding: "utf8", timeout: 120000 });
  const failed = (res.stdout.match(/^ {2}FAIL .*$/gm) ?? []).map((l) => l.slice(7, 70));
  const quebrou = res.status !== 0 && failed.length === 0;
  if (failed.length || quebrou) caught++;
  else problems.push(`ESCAPOU: ${name}`);
  console.log(`${failed.length || quebrou ? "PEGO   " : "ESCAPOU"}  ${name}  ->  ${quebrou ? "(nao carregou)" : failed.slice(0, 3).join(" | ")}`);
});
// 9.8: o STUB da nuvem desligada (edge-functions/ob-cx-site/stub-410.ts) - o caso 12 da suite tem de reprovar cada um
const STUB = "edge-functions/ob-cx-site/stub-410.ts";
const stubOriginal = readFileSync(STUB, "utf8");
const STUB_MUTANTS = [
  ["stub: responde 200 (a nuvem parece ligada)", "{ status: 410,", "{ status: 200,"],
  ["stub: le o segredo do ambiente", "Deno.serve(() =>", "const _s = Deno.env.get(\"LI_PUSH_SECRET\");\nDeno.serve(() =>"],
  ["stub: le o corpo do pedido", "Deno.serve(() =>\n  new Response(CORPO,", "Deno.serve(async (req) =>\n  new Response((await req.text(), CORPO),"],
  ["stub: o erro deixa de ser 'desligada'", 'erro: "desligada"', 'erro: "fora_do_ar"'],
];
let caughtStub = 0;
STUB_MUTANTS.forEach(([name, from, to], i) => {
  if (!stubOriginal.includes(from)) { problems.push(`NAO APLICOU: ${name}`); console.log(`NAO APLICOU  ${name}`); return; }
  const path = join(dir, `stub${i}.ts`);
  writeFileSync(path, stubOriginal.replace(from, to));
  const res = spawnSync(process.execPath, [SUITE], { env: { ...process.env, OB_CX_SITE_LOCAL_SRC: SRC, OB_CX_SITE_STUB_SRC: path }, encoding: "utf8", timeout: 120000 });
  const failed = (res.stdout.match(/^ {2}FAIL .*$/gm) ?? []).map((l) => l.slice(7, 70));
  const quebrou = res.status !== 0 && failed.length === 0;
  if (failed.length || quebrou) caughtStub++;
  else problems.push(`ESCAPOU: ${name}`);
  console.log(`${failed.length || quebrou ? "PEGO   " : "ESCAPOU"}  ${name}  ->  ${quebrou ? "(nao carregou)" : failed.slice(0, 3).join(" | ")}`);
});
caught += caughtStub;
MUTANTS.push(...STUB_MUTANTS);
console.log(`\n${caught} de ${MUTANTS.length} mutantes pegos`);
if (problems.length) { console.log(problems.join("\n")); process.exit(1); }
