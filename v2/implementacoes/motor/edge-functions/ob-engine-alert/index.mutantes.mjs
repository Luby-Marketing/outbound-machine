// Mutantes da edge ob-engine-alert v19: cada um troca UM trecho do index.ts (que tem de aparecer
// exatamente uma vez), roda o harness contra a cópia mutada e confere que algum teste cai.
// M0 = sem mutação, tem de passar. Rodar: node index.mutantes.mjs
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = readFileSync(join(HERE, "index.ts"), "utf8");
const HARNESS = join(HERE, "index.unit.test.mjs");
const DIR = mkdtempSync(join(tmpdir(), "ob-alert-mut-"));

const MUTANTES = [
  ["M1 fechamento sem classe vira resolvido", 'const resolvido = t.motivo_classe === "resolvido";', 'const resolvido = t.motivo_classe !== "encerrado";'],
  ["M2 só a abertura vai para o desfazer", "const recusadas = pendentes.map(", 'const recusadas = pendentes.filter((t) => t.transition === "open").map('],
  ["M3 desfaz tudo, inclusive o que já saiu", "const d = await desfazer(notificar.slice(r.sent));", "const d = await desfazer(notificar);"],
  ["M4 erro de uma fonte derruba a outra", "if (error) {\n    return { ok: false, transitions: 0, notified: 0, posted: 0, discord_status: 0, error: msg(error) };", "if (error) {\n    throw new Error(msg(error));"],
  ["M5 erro do desfazer engolido", "const { data, error } = await sb.rpc(\"ob_alert_desfazer\", { p_recusadas: recusadas });\n  if (error) {", "const { data, error } = await sb.rpc(\"ob_alert_desfazer\", { p_recusadas: recusadas });\n  if (false) {"],
  ["M18 falha parcial do desfazer engolida", "...(falhas.length ? { undo_error:", "...(false ? { undo_error:"],
  ["M6 resumo cortado sem +N", "if (cortados > 0) partes.push(", "if (false) partes.push("],
  ["M7 resumo ignora o limite de 4.096", "if (usados + soma + reserva > LIMITE_DESCRICAO) break;", "if (false) break;"],
  ["M8 resumo vazio posta", "if (!alertas.length && !atrasadas.length) {", "if (false) {"],
  ["M9 disparo único chama a claim antiga (só eng_lifecycle)", 'sb.rpc("ob_alert_oneshot_claim")', 'sb.rpc("ob_eng_lifecycle_claim")'],
  ["M10 escalada sai como abertura", 'if (t.transition === "escalate") {', 'if (t.transition === "escalate_x") {'],
  ["M11 defeito nosso sai como 502", "const status = defeitoNosso ? 500 :", "const status = defeitoNosso ? 502 :"],
  ["M12 disparo único roda com o Discord fora", "const oneshot: OneshotResultado = discordFalhou", "const oneshot: OneshotResultado = false"],
  ["M13 severidade só pela cor (sempre Ação)", 'return nivel(sev) >= 2 ? "🔴 Ação" : "🟡 Atenção";', 'return "🔴 Ação";'],
  ["M14 modo desconhecido roda o cron", "if (body.mode !== undefined && body.mode !== null) {", "if (false) {"],
  ["M15 motivo fora da 1ª linha", 'const desc = motivo + (t.detail ? `\\nÚltimo aviso: ${t.detail}` : "");', 'const desc = (t.detail ? `Último aviso: ${t.detail}\\n` : "") + motivo;'],
  ["M16 erro da claim ignorado", "if (error) return { ok: false, claimed: 0, posted: 0, discord_status: 0, error: msg(error) };", "if (false) return { ok: false, claimed: 0, posted: 0, discord_status: 0, error: msg(error) };"],
  ["M17 resumo sem o aviso de fonte atrasada", 'const avisos = fontes.filter((f) => f.severity === "warn")', 'const avisos = fontes.filter((f) => f.severity === "warn_x")'],
  // v19 (review M2 da 3.0): posted_at no que o Discord aceitou
  ["M19 não marca o que saiu", "const m = await marcarPostado(nome, postadas);", "const m: Marca = { marked: 0 };"],
  ["M20 marca também o que não saiu", "const postadas = notificar.slice(0, r.sent);", "const postadas = notificar;"],
  ["M21 erro da marcação engolido", "if (error) return { marked: 0, mark_error:", "if (false) return { marked: 0, mark_error:"],
  ["M22 transitório lido como configuração", "mark_transitorio: transitorio(error) };", "mark_transitorio: false };"],
  ["M23 falha da marcação desfaz o que já saiu", "if (r.ok) return { ok: !m.mark_error, ...base };", "if (r.ok && !m.mark_error) return { ok: true, ...base };"],
  ["M24 falhas da RPC ignoradas", "if (falhas.length) {", "if (false) {"],
  ["M25 marcação transitória sai como 200", "marcaTransitoria ? 503 :", "marcaTransitoria ? 200 :"],
  ["M26 rede sem código vira configuração", "if (!code) return /fetch failed", "if (false) return /fetch failed"],
];

function rodar(src) {
  const f = join(DIR, `m${Math.random().toString(36).slice(2)}.ts`);
  writeFileSync(f, src);
  const r = spawnSync(process.execPath, [HARNESS], { env: { ...process.env, OB_ENGINE_ALERT_SRC: f }, encoding: "utf8" });
  const caidos = [...(r.stdout ?? "").matchAll(/^ {2}FAIL (\S+)/gm)].map((m) => m[1]);
  return { code: r.status, caidos, placar: ((r.stdout ?? "").match(/(\d+\/\d+) PASS/) ?? [])[1] ?? "?" };
}

let ruins = 0;
const m0 = rodar(SRC);
console.log(`M0 sem mutação: exit ${m0.code}, ${m0.placar}`);
if (m0.code !== 0) { console.log("M0 tem de passar"); process.exit(1); }
for (const [nome, de, para] of MUTANTES) {
  const n = SRC.split(de).length - 1;
  if (n !== 1) { console.log(`${nome}: âncora aparece ${n} vez(es) — mutante inválido`); ruins++; continue; }
  const r = rodar(SRC.replace(de, para));
  const morto = r.code !== 0 && r.caidos.length > 0;
  if (!morto) ruins++;
  console.log(`${morto ? "morto " : "VIVO  "} ${nome}: ${r.placar} · caíram ${r.caidos.join(", ") || "(nenhum)"}`);
}
console.log(`\n${MUTANTES.length - ruins}/${MUTANTES.length} mutantes mortos`);
process.exit(ruins ? 1 : 0);
