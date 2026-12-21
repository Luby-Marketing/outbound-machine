// Rodada de mutantes do bugfix invalid_recipient da unipile-push (v28, 2026-12-21; regra do 2o erro
// seguido, depois do review): cada mutante
// sabota UMA garantia do edge-functions/unipile-push/index.ts, e unipile-push.unit.test.mjs tem de
// reprovar. Nao toca o espelho: grava a copia mutada numa pasta temporaria e aponta a suite para ela
// (UNIPILE_PUSH_SRC).
//
// Uso, de dentro de v2/implementacoes/fase2:   node unipile-push.mutantes.mjs
// Sai com codigo 1 se algum mutante escapar ou nao se aplicar (o texto-alvo sumiu do codigo).
//
// A asercao 01 (copia byte a byte do classifyLeadFailure) reprova QUALQUER mutante do classificador;
// por isso os dois mutantes dele dizem tambem qual asercao de COMPORTAMENTO os pega (exigida abaixo).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/unipile-push/index.ts";
const original = readFileSync(SRC, "utf8");

// [nome, de, para, asercao de comportamento que tem de reprovar (opcional)]
const MUTANTS = [
  ["classificador aceita qualquer status com o type",
    'if (status === 422 && type === "errors/invalid_recipient") return "invalid_recipient";',
    'if (type === "errors/invalid_recipient") return "invalid_recipient";', "18 "],
  ["classificador aceita type parecido (includes)",
    'if (status === 422 && type === "errors/invalid_recipient") return "invalid_recipient";',
    'if (status === 422 && type.includes("recipient")) return "invalid_recipient";', "17 "],
  ["encerra ja na 1a ocorrencia (sem olhar a marca)",
    'if (leadFailure && String(row.error_reason ?? "").endsWith(`[${leadFailure}]`)) {',
    "if (leadFailure) {", "04 "],
  ["nunca encerra (a 2a seguida segue o caminho de hoje)",
    'if (leadFailure && String(row.error_reason ?? "").endsWith(`[${leadFailure}]`)) {',
    "if (false) {", "05 "],
  ["marca reconhecida por includes (o [unknown:errors/invalid_recipient] do 400 conta como 1a)",
    'String(row.error_reason ?? "").endsWith(`[${leadFailure}]`)',
    'String(row.error_reason ?? "").includes(leadFailure)', "10 "],
  ["1a ocorrencia sem a marca (rotulo volta a ser a classe)",
    "const label = leadFailure ?? (cls === \"unknown\" ? unknownLabel(data) : cls);",
    "const label = cls === \"unknown\" ? unknownLabel(data) : cls;", "04 "],
  ["sucesso nao apaga a marca (a contagem nao zera)",
    '(String(row?.error_reason ?? "").endsWith("[invalid_recipient]") ? { error_reason: null } : {});',
    "({});", "09 "],
  ["sucesso apaga QUALQUER motivo",
    '(String(row?.error_reason ?? "").endsWith("[invalid_recipient]") ? { error_reason: null } : {});',
    "({ error_reason: null });", "09 "],
  ["diagnostico: [unknown] sem o type",
    'return type ? `unknown:${type}` : "unknown";',
    'return "unknown";', "03 "],
  ["diagnostico: type sem limpeza de caracteres",
    '.toLowerCase().replace(/[^a-z0-9_/.-]/g, "").slice(0, 60);',
    ".toLowerCase().slice(0, 60);", "03 "],
  ["diagnostico: type sem o corte de 60",
    '.replace(/[^a-z0-9_/.-]/g, "").slice(0, 60);',
    '.replace(/[^a-z0-9_/.-]/g, "");', "03 "],
  ["ficha nao trava no encerramento: attempts+1 em vez de 6",
    "update({ error_reason: `${kind} ${status} [${motive}]`, attempts: 6, locked_at: null })",
    "update({ error_reason: `${kind} ${status} [${motive}]`, attempts: (row.attempts ?? 0) + 1, locked_at: null })", "13 "],
  ["matricula so pelo corpo (o lookup do ob_tick nao manda ob_enrollment_id)",
    "const enrId = body.ob_enrollment_id ?? row.ob_enrollment_id ?? null;",
    "const enrId = body.ob_enrollment_id ?? null;", "05 "],
  ["matricula encerrada sem a guarda de status (sobrescreve quem respondeu)",
    '.eq("id", enrId).in("status", ["active", "waiting"])',
    '.eq("id", enrId)', "11 "],
  ["guarda de status esquece o waiting",
    '.in("status", ["active", "waiting"])',
    '.in("status", ["active"])', "12 "],
  ["matricula com o motivo antigo li_max_attempts",
    "const reason = `li_${kind}_422_profile_unreachable`;",
    'const reason = "li_max_attempts";', "05 "],
  ["matricula sem zerar next_run_at",
    "error_reason: reason, next_run_at: null })",
    "error_reason: reason })", "05 "],
  ["sem enrollment_error do encerramento",
    '      event_type: "enrollment_error",\n      payload: { action: kind,',
    '      event_type: "enrollment_error_x",\n      payload: { action: kind,', "05 "],
  ["atividade sem o passo atual da matricula",
    "step_id: body.ob_step_id ?? e.current_step_id ?? null",
    "step_id: body.ob_step_id ?? null", "05 "],
  ["evento generico do logOb tambem no encerramento (m1: dois enrollment_error)",
    "    if (!body.ob_enrollment_id || leadEndLogged) return;",
    "    if (!body.ob_enrollment_id) return;", "07 "],
  ["logOb silenciado mesmo quando a atividade do encerramento falhou",
    "    else leadEndLogged = true;",
    "    leadEndLogged = true;", "14 "],
  ["erro do PostgREST ao encerrar a matricula engolido em silencio",
    "      console.error(`unipile-push ${kind} ${motive}: matricula nao encerrada",
    "      void (`unipile-push ${kind} ${motive}: matricula nao encerrada", "13 "],
  ["erro ao gravar a atividade engolido em silencio",
    "    if (actErr) console.error(",
    "    if (actErr) void (", "14 "],
];
// EQUIVALENTE REGISTRADO: trocar a ordem ficha -> matricula. O banco falso nao tem concorrencia, e a
// ordem so importa para o caso "o passo 2 falha", que a asercao 10 prova com a ordem atual.

const dir = mkdtempSync(join(tmpdir(), "unipile-push-mut-"));
let caught = 0;
const escaped = [];
for (const [name, from, to, mustFail] of MUTANTS) {
  const n = original.split(from).length - 1;
  if (n !== 1) { escaped.push(`${name} (texto-alvo aparece ${n}x)`); console.log(`NAO-APLICA ${name} (${n}x)`); continue; }
  const file = join(dir, `m${caught + escaped.length}.ts`);
  writeFileSync(file, original.replace(from, to));
  const r = spawnSync(process.execPath, ["unipile-push.unit.test.mjs"], { env: { ...process.env, UNIPILE_PUSH_SRC: file }, encoding: "utf8" });
  const failed = (r.stdout.match(/^ {2}FAIL (.+)$/gm) ?? []).map((l) => l.replace(/^ {2}FAIL /, ""));
  const behavioral = failed.filter((f) => !f.startsWith("01 "));
  const okMust = !mustFail || failed.some((f) => f.startsWith(mustFail));
  if (r.status !== 0 && okMust && behavioral.length) {
    caught++;
    console.log(`PEGO     ${name}  ->  ${failed.map((f) => f.slice(0, 60)).join(" | ")}`);
  } else {
    escaped.push(name);
    console.log(`ESCAPOU  ${name}  (status ${r.status}; reprovadas: ${failed.join(" | ") || "nenhuma"})`);
  }
}
console.log(`\n${caught} de ${MUTANTS.length} mutantes pegos`);
process.exit(escaped.length ? 1 : 0);
