// Rodada de mutantes da ob-cx-list (tarefa 2.0; review da 2.0, m7): cada mutante sabota UMA garantia do
// index.ts de producao, e a suite 008_ob_cx_list.unit.test.mjs tem de reprovar.
//
// Uso, de dentro de v2/implementacoes/conexoes:   node 008_ob_cx_list.mutantes.mjs
// Sai com codigo 1 se algum mutante escapar ou nao se aplicar (o texto-alvo sumiu do codigo).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/ob-cx-list/index.ts";
const original = readFileSync(SRC, "utf8");

const MUTANTS = [
  ["paginacao para pelo TAMANHO da pagina, nao pelo cursor (CX-01)",
    "if (!next) break;",
    "if (!next || items.length < PAGE_LIMIT) break;"],
  ["sem a trava do header (falha fechada)",
    'if (req.headers.get("x-li-secret") !== secret) return',
    "if (false) return"],
  ["todo 401/403 vira chave recusada, sem consultar /accounts (CX-31)",
    "? await classifyAuthFailure(r.status, r.body, probeAccount)",
    '? { motivo: "chave_recusada", detalhe: {} }'],
  ["lista vazia passa como 'conta sem conexoes'",
    "if (ctx.identificadores.size === 0) {",
    "if (false) {"],
  ["a foto do perfil passa para o banco (CX-02)",
    '"created_at", "member_id"',
    '"created_at", "profile_picture_url", "member_id"'],
  ["M1: falha passageira do /accounts vira diagnostico de conta",
    "if (probe.status < 200 || probe.status >= 300) {",
    "if (false) {"],
  ["M2: corpo cortado no meio vira lista vazia ('contrato mudou?')",
    "    txt = await r.text();",
    '    txt = await r.text().catch(() => "");'],
  ["m1: MAX_PAGES abaixo do teto de 30 mil conexoes",
    "export const MAX_PAGES = 80;",
    "export const MAX_PAGES = 60;"],
  ["m2: erro PGRST de configuracao vira transitorio",
    'if (/^PGRST/.test(code)) return { motivo: "db_erro"',
    'if (/^PGRST/.test(code)) return { motivo: "db_indisponivel"'],
  ["m3: o cliente do banco sem timeout proprio",
    "return fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, limite]) : limite });",
    "void limite; return fetch(input, init);"],
  ["M3: a resposta de falha perde a forma do contrato (itens/novos)",
    "    itens: null,\n    novos: null,\n",
    ""],
  ["dry_run deixa de ser o padrao (CX-30)",
    "const dryRun = body.dry_run !== false;",
    "const dryRun = body.dry_run === true;"],
  ["m3 (re-verificacao): o relogio comeca DEPOIS da leitura da rodada",
    "sb, roundId, dryRun, t0, paginas: 0,",
    "sb, roundId, dryRun, t0: Date.now(), paginas: 0,"],
  ["m4 (re-verificacao): lock_timeout do banco vira erro de configuracao",
    '"57014", "55P03", "40001"',
    '"57014", "40001"'],
  ["FRONTEIRA: o diagnostico do 401 le o PERFIL em vez do metadado da conta",
    '"/api/v1/accounts/" + encodeURIComponent(account)',
    '"/api/v1/users/" + encodeURIComponent(account)'],
];

const dir = mkdtempSync(join(tmpdir(), "ob-cx-list-mutantes-"));
let caught = 0;
const problems = [];
MUTANTS.forEach(([name, from, to], i) => {
  if (!original.includes(from)) {
    problems.push(`NAO APLICOU: ${name}`);
    console.log(`NAO APLICOU  ${name}`);
    return;
  }
  const path = join(dir, `m${i}.ts`);
  writeFileSync(path, original.replace(from, to));
  const res = spawnSync(process.execPath, ["008_ob_cx_list.unit.test.mjs"], {
    env: { ...process.env, OB_CX_LIST_SRC: path }, encoding: "utf8", timeout: 300000,
  });
  const failed = (res.stdout.match(/^ {2}FAIL .*$/gm) ?? []).map((l) => l.slice(7, 70));
  if (failed.length) caught++;
  else problems.push(`ESCAPOU: ${name}`);
  console.log(`${failed.length ? "PEGO   " : "ESCAPOU"}  ${name}  ->  ${failed.slice(0, 3).join(" | ")}`);
});
console.log(`\n${caught} de ${MUTANTS.length} mutantes pegos`);
if (problems.length) {
  console.log(problems.join("\n"));
  process.exit(1);
}
