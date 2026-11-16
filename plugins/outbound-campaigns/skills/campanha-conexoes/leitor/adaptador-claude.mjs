// O adaptador do `claude -p` (prd-site-empresa-e-ofertas, 9.4): responde NO LUGAR do OpenRouter, na home e no deep.
// Recebe o pedido que o codigo da edge monta (corpoIA / corpoDeep: o MESMO prompt do banco no `messages[0].content` e o
// esquema da edge em `response_format.json_schema.schema`) e devolve a resposta no formato que `chamarIA` le:
//   200 {model: <o modelo real (modelUsage)>, choices: [{message: {content: <structured_output>}, finish_reason}],
//        usage: {cost: 0, prompt_tokens, completion_tokens, completion_tokens_details, equivalente_api_usd}}
//   erro {error: {code: "claude_<motivo>", message}} - o codigo e a natureza (CLAUDE_CONFIG para tudo; o resto passa)
// O preco e US$ 0 (a assinatura da pessoa); o `total_cost_usd` do claude -p e o EQUIVALENTE em API: nao e cobrado, mede a
// cota. O modelo vem do pedido (`model`), que o cliente da edge fina preenche com o modelo da CONFIGURACAO DO LEITOR
// (Sonnet - decisao B), nunca com o id do OpenRouter do prompt_configs.
//
// Modo restrito (as flags da prova de 26/10 + --safe-mode): sem ferramentas, sem MCP, sem sessao salva, sem CLAUDE.md,
// hooks, plugins nem skills da pessoa; o prompt de sistema curto; o cwd na pasta temporaria do leitor (fora do repo).
// Pela assinatura: SEM --bare (ele exige chave de API). LGPD: o texto da pagina vai so pelo stdin do processo; nada dele
// vai para log, erro ou resposta deste modulo - a mensagem de erro e um codigo fixo, nunca o stderr do claude.
import { spawn, spawnSync } from "node:child_process";
import { existsSync } from "node:fs";
import { join, delimiter } from "node:path";
import { homedir, tmpdir } from "node:os";

export const SISTEMA = "Você é um classificador. Responda somente no formato JSON pedido, sem texto fora dele.";
export const SAIDA_MAX = 16 << 20;
// a lista FECHADA dos motivos novos do adaptador (9.4): os de configuracao param a leitura inteira (o disjuntor), os
// outros sao passageiros. A falha de UMA empresa (fora do esquema, sem lastro) nao e motivo daqui: a resposta vem 200
// e o codigo da edge decide (a mesma nova tentativa com a nota de hoje).
export const CLAUDE_CONFIG = ["claude_cota_esgotada", "claude_sem_login", "claude_ausente", "claude_saida_ilegivel",
  "claude_pedido_invalido"];
export const CLAUDE_PASSAGEIRO = ["claude_sem_resposta", "claude_erro_api", "claude_falha_de_rede"];

export function flags(modelo, esquema) {
  return ["-p", "--model", modelo, "--output-format", "json", "--json-schema", JSON.stringify(esquema), "--tools", "",
    "--strict-mcp-config", "--no-session-persistence", "--setting-sources", "user", "--safe-mode",
    "--system-prompt", SISTEMA];
}

// O executavel nativo do Claude Code (Windows: claude.exe; Mac: claude). OB_CX_CLAUDE manda; senao o PATH e os lugares
// do instalador nativo. O `claude.cmd` do npm NAO serve (no Windows ele exige shell, e a linha de comando com o esquema
// em JSON nao passa pelo cmd sem mudar): `null` = claude_ausente.
export function acharClaude({ env = process.env, plataforma = process.platform, existe = existsSync } = {}) {
  if (env.OB_CX_CLAUDE) return existe(env.OB_CX_CLAUDE) ? env.OB_CX_CLAUDE : null;
  const win = plataforma === "win32";
  const nome = win ? "claude.exe" : "claude";
  const casa = (win ? env.USERPROFILE : env.HOME) || homedir();
  const dirs = String(env.PATH ?? env.Path ?? "").split(win ? ";" : ":").filter(Boolean);
  const extras = win ? [join(casa, ".local", "bin")]
    : [join(casa, ".local", "bin"), join(casa, ".claude", "local"), "/opt/homebrew/bin", "/usr/local/bin"];
  for (const d of [...dirs, ...extras]) {
    const p = join(d, nome);
    if (existe(p)) return p;
  }
  return null;
}

// O ambiente do processo filho SEM o segredo da edge fina nem a configuracao do leitor (o claude nao precisa deles).
export function semSegredos(env) {
  return Object.fromEntries(Object.entries(env).filter(([k]) => !/^(CX_SITE_LOCAL_SECRET|OB_CX_|LI_PUSH_SECRET|SUPABASE_)/i.test(k)));
}

// Roda o processo (sem shell): o texto pelo stdin, o JSON pelo stdout. Abortado = o processo (e os filhos) morto.
export function executarClaude(exe, args, entrada, { cwd = tmpdir(), signal } = {}) {
  return new Promise((resolve) => {
    if (signal?.aborted) { resolve({ tipo: "abortado" }); return; }
    let p;
    try {
      p = spawn(exe, args, { cwd, windowsHide: true, stdio: ["pipe", "pipe", "pipe"], env: semSegredos(process.env) });
    } catch (e) {
      resolve({ tipo: e?.code === "ENOENT" ? "ausente" : "falha" });
      return;
    }
    const out = [], err = [];
    let n = 0, fim = false;
    const matar = () => {
      if (process.platform === "win32" && p.pid) {
        try { spawnSync("taskkill", ["/pid", String(p.pid), "/T", "/F"], { windowsHide: true, stdio: "ignore" }); } catch { /* ok */ }
      }
      try { p.kill("SIGKILL"); } catch { /* ok */ }
    };
    const aoAbortar = () => { if (!fim) { fim = true; matar(); resolve({ tipo: "abortado" }); } };
    signal?.addEventListener("abort", aoAbortar, { once: true });
    p.stdout.on("data", (b) => { n += b.length; if (n <= SAIDA_MAX) out.push(b); else if (!fim) { fim = true; matar(); resolve({ tipo: "ok", codigo: 1, stdout: "", stderr: "" }); } });
    p.stderr.on("data", (b) => { if (err.length < 64) err.push(b); });
    p.on("error", (e) => { if (!fim) { fim = true; resolve({ tipo: e?.code === "ENOENT" ? "ausente" : "falha" }); } });
    p.on("close", (codigo) => {
      signal?.removeEventListener("abort", aoAbortar);
      if (!fim) { fim = true; resolve({ tipo: "ok", codigo, stdout: Buffer.concat(out).toString("utf8"), stderr: Buffer.concat(err).toString("utf8") }); }
    });
    p.stdin.on("error", () => { /* o processo saiu antes de ler tudo: o close decide */ });
    p.stdin.end(entrada);
  });
}

const LOGIN = /not logged in|please run \/login|\/login|invalid api key|oauth token (has )?expired|authentication_error|unauthorized|401/i;
const COTA = /usage limit|limit reached|hit your (\w+ )?limit|out of (extra )?usage|quota|limite de uso/i;
const API = /overloaded|api error|internal server error|rate.?limit|5\d\d|529|timeout|timed out|econnreset|network/i;

// A resposta do claude -p traduzida (pura: as suites a chamam com as saidas gravadas da v2.1.296).
export function traduzir(r, modeloPedido) {
  if (r.tipo === "ausente") return erro(503, "claude_ausente");
  if (r.tipo === "falha") return erro(503, "claude_falha_de_rede");
  let j = null;
  try { j = JSON.parse(String(r.stdout ?? "").trim()); } catch { j = null; }
  if (!j || typeof j !== "object" || Array.isArray(j) || j.type !== "result") {
    const e = String(r.stderr ?? "");
    if (LOGIN.test(e)) return erro(401, "claude_sem_login");
    if (COTA.test(e)) return erro(402, "claude_cota_esgotada");
    return erro(502, "claude_saida_ilegivel");
  }
  const texto = typeof j.result === "string" ? j.result : "";
  if (j.is_error === true) {
    if (LOGIN.test(texto)) return erro(401, "claude_sem_login");
    if (COTA.test(texto)) return erro(402, "claude_cota_esgotada");
    const st = Number(j.api_error_status);
    if (j.terminal_reason === "api_error" || API.test(texto) || (Number.isFinite(st) && st >= 400)) return erro(503, "claude_erro_api");
    // outro erro do proprio pedido (o esquema nao foi cumprido, por exemplo): a falha e DESTA empresa - a resposta vem
    // vazia e o codigo da edge a trata como ilegivel (a nova tentativa com a nota)
    return ok(j, "", modeloPedido);
  }
  const so = j.structured_output;
  const conteudo = so && typeof so === "object" ? JSON.stringify(so) : texto;
  return ok(j, conteudo, modeloPedido);
}

function modeloReal(j, pedido) {
  const mu = j.modelUsage && typeof j.modelUsage === "object" ? Object.entries(j.modelUsage) : [];
  if (!mu.length) return String(pedido || "").slice(0, 100);
  const familia = String(pedido || "").toLowerCase().replace(/^claude-/, "").split("-")[0];
  const daFamilia = mu.filter(([k]) => familia && k.toLowerCase().includes(familia));
  const lista = daFamilia.length ? daFamilia : mu;
  lista.sort((a, b) => (Number(b[1]?.costUSD) || 0) - (Number(a[1]?.costUSD) || 0));
  return lista[0][0].slice(0, 100);
}
const inteiro = (x) => (Number.isInteger(x) && x >= 0 ? x : 0);

function ok(j, conteudo, modeloPedido) {
  const u = j.usage && typeof j.usage === "object" ? j.usage : {};
  const entrada = inteiro(u.input_tokens) + inteiro(u.cache_creation_input_tokens) + inteiro(u.cache_read_input_tokens);
  const pensou = inteiro(u.output_tokens_details?.thinking_tokens);
  const eq = Number(j.total_cost_usd);
  const corpo = {
    model: modeloReal(j, modeloPedido),
    choices: [{ message: { content: conteudo }, finish_reason: j.stop_reason === "max_tokens" ? "length" : "stop" }],
    usage: { cost: 0, prompt_tokens: entrada, completion_tokens: inteiro(u.output_tokens),
      ...(pensou ? { completion_tokens_details: { reasoning_tokens: pensou } } : {}),
      ...(Number.isFinite(eq) && eq >= 0 ? { equivalente_api_usd: Math.round(eq * 1e6) / 1e6 } : {}) },
  };
  return new Response(JSON.stringify(corpo), { status: 200, headers: { "Content-Type": "application/json" } });
}
function erro(status, code) {
  return new Response(JSON.stringify({ error: { code, message: code } }), { status, headers: { "Content-Type": "application/json" } });
}

// O adaptador: a funcao que o roteador (rede.mjs) chama no lugar do fetch ao OpenRouter.
export function criarAdaptador({ executavel = acharClaude(), executar = executarClaude, cwd = tmpdir(), modeloPadrao = "sonnet" } = {}) {
  return async function responder(init = {}) {
    let corpo = null;
    try { corpo = JSON.parse(String(init.body ?? "")); } catch { corpo = null; }
    const conteudo = corpo?.messages?.[0]?.content;
    const esquema = corpo?.response_format?.json_schema?.schema;
    const modelo = typeof corpo?.model === "string" && /^[a-z0-9.-]{1,60}$/i.test(corpo.model) ? corpo.model : modeloPadrao;
    if (typeof conteudo !== "string" || !conteudo || !esquema || typeof esquema !== "object") return erro(400, "claude_pedido_invalido");
    if (!executavel) return erro(503, "claude_ausente");
    const r = await executar(executavel, flags(modelo, esquema), conteudo, { cwd, signal: init.signal });
    if (r.tipo === "abortado") {
      // o prazo da edge (IA_MS) venceu: o fetch rejeita como o do OpenRouter rejeitaria (TimeoutError)
      throw init.signal?.reason instanceof Error ? init.signal.reason : Object.assign(new Error("timeout"), { name: "TimeoutError" });
    }
    return traduzir(r, modelo);
  };
}
