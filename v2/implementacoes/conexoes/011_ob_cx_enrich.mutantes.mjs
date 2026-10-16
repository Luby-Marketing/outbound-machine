// Rodada de mutantes da ob-cx-enrich (tarefa 3.0): cada mutante sabota UMA garantia do index.ts de
// producao, e a suite 011_ob_cx_enrich.unit.test.mjs tem de reprovar.
//
// Uso, de dentro de v2/implementacoes/conexoes:   node 011_ob_cx_enrich.mutantes.mjs
// Sai com codigo 1 se algum mutante escapar ou nao se aplicar (o texto-alvo sumiu do codigo).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/ob-cx-enrich/index.ts";
const original = readFileSync(SRC, "utf8");

const MUTANTS = [
  ["sem a trava do header (falha fechada)",
    'if (req.headers.get("x-li-secret") !== secret) return',
    "if (false) return"],
  ["profileScraperMode some do input do run de perfil (default do ator nunca conferido)",
    "? { profileScraperMode: MODO_PERFIL, publicIdentifiers: chaves }",
    "? { publicIdentifiers: chaves }"],
  ["o modo com e-mail (US$ 10/mil) no lugar do 'no email'",
    'export const MODO_PERFIL = "Profile details no email ($4 per 1k)";',
    'export const MODO_PERFIL = "Profile details + email search ($10 per 1k)";'],
  ["o run sai SEM teto no proprio run (maxTotalChargeUsd)",
    "const qs = new URLSearchParams({ maxItems: String(res.itens), maxTotalChargeUsd: String(res.teto_do_run_usd) });",
    "const qs = new URLSearchParams({ maxItems: String(res.itens) });"],
  ["caminho SINCRONO (trava em 300 s, 408, e o run continua cobrando)",
    "`/v2/acts/${String(res.actor)}/runs?${qs}`",
    "`/v2/acts/${String(res.actor)}/run-sync-get-dataset-items?${qs}`"],
  ["token na URL em vez do header",
    "headers: { ...(init.headers ?? {}), Authorization: `Bearer ${token}`, \"Content-Type\": \"application/json\" },",
    "headers: { ...(init.headers ?? {}), \"Content-Type\": \"application/json\" },"],
  ["start sem dry_run passa a GASTAR (dry_run deixa de ser o padrao)",
    "const dryRun = body.dry_run !== false;",
    "const dryRun = body.dry_run === true;"],
  ["lancamento que falhou nao para o laco (paga o mesmo erro ate o tempo acabar)",
    'if (lancado.status !== "rodando") { parouPor = String(lancado.motivo ?? lancado.status); break; }',
    ""],
  ["POST sem resposta vira falha comum e LIBERA o teto (segundo run paga as mesmas pessoas)",
    '? { motivo: "inicio_incerto", detalhe: { causa: falhaDe(r).motivo } } : falhaDe(r);',
    "? falhaDe(r) : falhaDe(r);"],
  ["run orfao (o banco recusou) nao e abortado na Apify",
    "const ab = await apify(`/v2/actor-runs/${apifyId}/abort`, c.token, { method: \"POST\" });\n    return { ...base, status: \"orfao\", motivo: falha.motivo, abortado: ab.kind === \"ok\" };",
    "return { ...base, status: \"orfao\", motivo: falha.motivo, abortado: false };"],
  ["fecha o custo sem esperar a cobranca assentar",
    "if (!Number.isFinite(fim) || c.now() - fim < SETTLE_MS) {",
    "if (false) {"],
  ["dataset vazio vira 'nada a fazer' e o run nunca fecha (zero_linhas some)",
    "    if (linhas.length === 0) break;",
    "    if (linhas.length === 0) return { ...out, status: \"vazio\" };"],
  ["a linha CRUA do ator vai ao banco (LGPD)",
    'const pick = run.kind === "profile" ? pickProfile : pickCompany;',
    "const pick = (x: unknown) => x;"],
  ["o dataset e pedido sem `fields` (o cru inteiro atravessa a rede)",
    'limit: String(PAGINA), fields: FIELDS[String(run.kind)] });',
    'limit: String(PAGINA) });'],
  ["review m3: `clean` de volta (pagina curta com offset do dataset cru)",
    'limit: String(PAGINA), fields: FIELDS[String(run.kind)] });',
    'limit: String(PAGINA), clean: "true", fields: FIELDS[String(run.kind)] });'],
  ["review m3: pagina curta tratada como o fim do dataset",
    "    if (h.data?.pagina_repetida) continue;\n  }",
    "    if (h.data?.pagina_repetida) continue;\n    if (linhas.length < PAGINA) break;\n  }"],
  ["review M4: orcamento de tempo de volta a 80 s (pior caso 185 s, acima da parede)",
    "export const TIME_BUDGET_MS = 40_000;",
    "export const TIME_BUDGET_MS = 80_000;"],
  ["review M6: o start nao confere se o pior caso cabe no saldo",
    "  if (!cabe && !dryRun) {",
    "  if (false) {"],
  ["review M3: o cancelar do started e ignorado (run cancelado segue cobrando)",
    "  if (!falha && st?.cancelar) {",
    "  if (false) {"],
  ["review m7: o dataset nao e apagado depois de colhido (LGPD)",
    'const del = await apify(`/v2/datasets/${ds}`, c.token, { method: "DELETE" });',
    'const del = { kind: "ok" as const };'],
  ["review m10: o start que nao lancou nada responde 200",
    'return j(resposta, resposta.ok ? 200 : (FALHAS[parouPor ?? ""]?.http ?? 502));',
    "return j(resposta, 200);"],
  ["SETTLE_MS de 1 ms (fecha o custo antes de a cobranca assentar)",
    "export const SETTLE_MS = 60_000;",
    "export const SETTLE_MS = 1;"],
  ["INICIO_ORFAO_MS de 10 s (da inicio_incerto em run que so esta demorando)",
    "export const INICIO_ORFAO_MS = 5 * 60_000;",
    "export const INICIO_ORFAO_MS = 10_000;"],
  ["pagina repetida nao retoma do offset do banco",
    "offset = Number(h.data?.harvest_offset ?? offset + linhas.length);",
    "offset = offset + linhas.length;"],
  ["sem teto de tempo na colheita",
    'if (semTempo(c)) return { ...out, status: "colhendo", apify_status: st, harvest_offset: offset, paginas, reinvocar: true };\n    // Sem `clean`',
    "// Sem `clean`"],
  ["a colheita nao encadeia as empresas depois dos perfis",
    'p_round_id: rd.id, p_kind: "company", p_max_items: MAX_POR_RUN, p_auto: true,',
    'p_round_id: rd.id, p_kind: "company", p_max_items: MAX_POR_RUN, p_auto: false,'],
  ["cancel gravando nao aborta na Apify",
    "if (dryRun) { runs.push({ run_id: a.run_id, status: \"seria_abortado\" }); continue; }",
    "{ runs.push({ run_id: a.run_id, status: \"seria_abortado\" }); continue; }"],
  ["402 (sem credito) vira erro generico do provedor",
    'if (status === 402) return "apify_sem_saldo";',
    ""],
  ["o limite nao segura o start (piloto de 5 abre a rede inteira)",
    "      if (limite !== null) break;\n",
    ""],
  ["review m6: 2xx sem id vira falha que LIBERA o teto (resposta_inesperada em vez de inicio_incerto)",
    'p_run_id: runId, p_error_code: "inicio_incerto", p_detalhe: { http: r.status }',
    'p_run_id: runId, p_error_code: "resposta_inesperada", p_detalhe: { http: r.status }'],
  ["review m6: `abortado` sempre true no run orfao",
    'return { ...base, status: "orfao", motivo: falha.motivo, abortado: ab.kind === "ok" };',
    'return { ...base, status: "orfao", motivo: falha.motivo, abortado: true };'],
  ["review M4: o encadeamento de empresas nao checa o tempo antes de cada rodada",
    "      if (semTempo(c)) { reinvocar = true; break; }\n      const r = await rpc(c, \"ob_cx_enrich_reserve\", {\n        p_round_id: rd.id,",
    "      const r = await rpc(c, \"ob_cx_enrich_reserve\", {\n        p_round_id: rd.id,"],
  ["review m6: o cliente do banco sem o timeout de 15 s",
    "  const sb = createClient(sbUrl!, sbKey!, {\n    global: {",
    "  const sb = createClient(sbUrl!, sbKey!, {\n    nada: {"],
  ["review M4: sem a checagem de tempo antes do GET de custo (o fechamento passa da parede)",
    '  if (semTempo(c)) return { ...out, status: "colhendo", apify_status: st, harvest_offset: offset, paginas, reinvocar: true };\n  const g2 =',
    '  const g2 ='],
  ["lock_timeout do banco vira erro de configuracao",
    '"57014", "55P03", "40001"',
    '"57014", "40001"'],
];

const dir = mkdtempSync(join(tmpdir(), "ob-cx-enrich-mutantes-"));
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
  const res = spawnSync(process.execPath, ["011_ob_cx_enrich.unit.test.mjs"], {
    env: { ...process.env, OB_CX_ENRICH_SRC: path }, encoding: "utf8", timeout: 300000,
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
