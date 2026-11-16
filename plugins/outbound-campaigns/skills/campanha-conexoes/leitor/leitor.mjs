#!/usr/bin/env node
// O leitor local do site (prd-site-empresa-e-ofertas, 9.5): a edge ob-cx-site v12 rodando no computador de quem roda a
// analise, com as tres pontas trocadas - o crawl4ai Cloud pelo servidor local (servidor_crawl4ai.py), o OpenRouter pelo
// adaptador do `claude -p` (adaptador-claude.mjs) e o banco pela edge fina ob-cx-site-local (cliente-fino.mjs).
//
//   node leitor.mjs --round <uuid> [--simultaneas 4] [--modelo sonnet]
//
// Ambiente (o segredo NUNCA em arquivo nem em log):
//   CX_SITE_LOCAL_SECRET   o segredo da edge fina (a skill o le do Vault e passa aqui)            obrigatorio
//   OB_CX_SUPABASE_URL     padrao https://pbvjsixlqnuzcnqahbxu.supabase.co
//   OB_CX_LEITOR_PYTHON    o python do ambiente do crawl4ai (padrao: o da instalacao do leitor)
//   OB_CX_LEITOR_PORTA     a porta do servidor local (padrao 18765; so 127.0.0.1)
//   OB_CX_LEITOR_BASE      a pasta do leitor (padrao: Windows %LOCALAPPDATA%\outbound-machine\leitor - fora de pasta
//                          sincronizada; Mac ~/Library/Caches/outbound-machine/leitor)
//   OB_CX_CLAUDE           o executavel do Claude Code (padrao: o PATH e o instalador nativo)
//
// O que ele faz: confere o Claude Code, o segredo (a 1a conversa com a edge fina) e o servidor local - um por computador,
// reaproveitado ou subido -, carrega o codigo da edge e chama `poll {round_id}` em laco ate a rodada nao ter trabalho ou
// parar por configuracao; no fim de cada poll, a purga (a de hoje, pela edge fina, ate a 10.0 esvaziar o bucket). Um
// leitor por analise: a trava local por rodada e o lease da rodada no banco. Estado local SO com contadores
// (<base>/estado/<round>.json). A pasta temporaria da rodada e limpa na partida (sobra de um leitor que morreu) e no fim.
// Saida: 0 = sem trabalho; 2 = pedido errado (sem segredo, rodada invalida); 3 = outro leitor nesta analise;
//        4 = parou por configuracao (parou_por no estado); 5 = interrompido; 6 = erro inesperado.
import { spawn } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync, openSync, closeSync } from "node:fs";
import { homedir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { carregarEdge } from "./carregar.mjs";
import { criarClienteFino } from "./cliente-fino.mjs";
import { instalarRotas, CABECALHO_SERVIDOR } from "./rede.mjs";
import { criarAdaptador, acharClaude, semSegredos, executarClaude } from "./adaptador-claude.mjs";
import { criarDestino } from "./destino.mjs";

const AQUI = dirname(fileURLToPath(import.meta.url));
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const PROJETO = "https://pbvjsixlqnuzcnqahbxu.supabase.co";
export const PORTA_PADRAO = 18765;
export const SIMULTANEAS_PADRAO = 4;
export const MODELO_PADRAO = "sonnet";
export const ESPERA_SERVIDOR_MS = 120_000;
export const ESPERA_VAZIA_MS = 60_000;
export const ESPERA_OCUPADO_MS = 30_000;
export const ESPERA_PASSAGEIRO_MS = 60_000;
export const PASSAGEIROS_MAX = 5;
export const OCUPADO_MAX = 4;
export const VAZIAS_MAX = 30;

export function pastaBase(env = process.env, plataforma = process.platform) {
  if (env.OB_CX_LEITOR_BASE) return env.OB_CX_LEITOR_BASE;
  if (plataforma === "win32") return join(env.LOCALAPPDATA || join(homedir(), "AppData", "Local"), "outbound-machine", "leitor");
  if (plataforma === "darwin") return join(homedir(), "Library", "Caches", "outbound-machine", "leitor");
  return join(env.XDG_CACHE_HOME || join(homedir(), ".cache"), "outbound-machine", "leitor");
}
export function pythonPadrao(base, env = process.env, plataforma = process.platform) {
  if (env.OB_CX_LEITOR_PYTHON) return env.OB_CX_LEITOR_PYTHON;
  return plataforma === "win32" ? join(base, "venv", "Scripts", "python.exe") : join(base, "venv", "bin", "python");
}

export function argumentos(argv) {
  const a = { round: null, simultaneas: SIMULTANEAS_PADRAO, modelo: MODELO_PADRAO };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--round") a.round = argv[++i] ?? null;
    else if (argv[i] === "--simultaneas") a.simultaneas = Number(argv[++i]);
    else if (argv[i] === "--modelo") a.modelo = argv[++i] ?? MODELO_PADRAO;
  }
  return a;
}

// O estado local: so contadores e codigos (nunca texto de pagina, URL, nome nem segredo). Escrita atomica.
export const CONTADORES = ["processados", "lidos", "sem_decisao", "sem_site", "bloqueados", "fora_do_ar", "sem_conteudo",
  "concorrentes", "aprofundar", "aprofundados", "paginas", "ganchos", "markdown_falhou", "retentar", "configuracao",
  "falhou", "apply_falhou"];
export function criarEstado(arquivo, roundId) {
  const e = { round_id: roundId, pid: process.pid, inicio: new Date().toISOString(), atualizado: null, polls: 0,
    ...Object.fromEntries(CONTADORES.map((k) => [k, 0])), purgados: 0, situacao: "lendo", parou_por: null, o_que_fazer: null,
    saiu_por: null };
  const gravar = () => {
    e.atualizado = new Date().toISOString();
    mkdirSync(dirname(arquivo), { recursive: true });
    writeFileSync(arquivo + ".tmp", JSON.stringify(e, null, 1));
    renameSync(arquivo + ".tmp", arquivo);
  };
  return {
    e, gravar,
    somar(poll) {
      e.polls++;
      for (const k of CONTADORES) if (Number.isFinite(poll?.[k])) e[k] += poll[k];
      gravar();
    },
  };
}

// Um leitor por analise NESTE computador (o lease da rodada no banco cobre os outros): a trava e o pid vivo.
export function travar(arquivo) {
  mkdirSync(dirname(arquivo), { recursive: true });
  if (existsSync(arquivo)) {
    const pid = Number(readFileSync(arquivo, "utf8"));
    let vivo = false;
    try { if (pid > 0) { process.kill(pid, 0); vivo = true; } } catch (e) { vivo = e?.code === "EPERM"; }
    if (vivo && pid !== process.pid) return false;
    rmSync(arquivo, { force: true });
  }
  try { const fd = openSync(arquivo, "wx"); writeFileSync(fd, String(process.pid)); closeSync(fd); } catch { return false; }
  return true;
}

// O servidor local: um por computador (a porta e a trava). Reaproveita o que responde como o nosso; senao, sobe um
// processo proprio (destacado: segue vivo para o proximo leitor e sai sozinho quando fica ocioso).
export async function saude(porta, fetchBase = globalThis.fetch) {
  try {
    const r = await fetchBase(`http://127.0.0.1:${porta}/saude`, { headers: { [CABECALHO_SERVIDOR]: "1" }, signal: AbortSignal.timeout(5_000) });
    const b = await r.json();
    return b && b.servico === "ob-cx-leitor-crawl4ai" ? b : { estranho: true };
  } catch {
    return null;
  }
}
export async function garantirServidor({ porta, python, base, fetchBase = globalThis.fetch, dormir, agora = Date.now }) {
  let s = await saude(porta, fetchBase);
  if (s?.estranho) return { erro: "leitor_porta_ocupada" };
  if (!s) {
    if (!existsSync(python)) return { erro: "leitor_python_ausente" };
    // -I: nada do diretorio atual nem do ambiente PYTHON* entra no import; -B: nenhum .pyc escrito na pasta do plugin
    const p = spawn(python, ["-I", "-B", join(AQUI, "servidor_crawl4ai.py"), "--porta", String(porta), "--pasta", join(base, "tmp")],
      { detached: true, stdio: "ignore", windowsHide: true, env: semSegredos(process.env) });
    p.unref();
    const ate = agora() + ESPERA_SERVIDOR_MS;
    while (!s && agora() < ate) { await dormir(1_000); s = await saude(porta, fetchBase); }
    if (!s) return { erro: "leitor_servidor_fora" };
    if (s.estranho) return { erro: "leitor_porta_ocupada" };
  }
  if (s.ok !== true) return { erro: s.motivo || "leitor_navegador_quebrado" };
  return { saude: s };
}

export const O_QUE_FAZER = {
  edge_fina_nao_autorizada: "A edge fina recusou o segredo (CX_SITE_LOCAL_SECRET): ler de novo o segredo do Vault e religar o leitor.",
  edge_fina_indisponivel: "A edge fina ou o banco nao responderam: religar o leitor em alguns minutos.",
  leitor_porta_ocupada: "Outro programa usa a porta do leitor (OB_CX_LEITOR_PORTA): fechar o programa ou mudar a porta.",
  leitor_python_ausente: "O ambiente Python do leitor nao esta instalado (OB_CX_LEITOR_PYTHON): instalar o leitor de novo.",
  leitor_servidor_fora: "O servidor local do crawl4ai nao subiu: conferir a instalacao do leitor e o navegador.",
  leitor_navegador_quebrado: "O navegador do leitor (Chromium do Playwright) nao abre: reinstalar o navegador (playwright install chromium, sem --force).",
  leitor_versao_errada: "A versao do crawl4ai nao e a 0.9.5: reinstalar o leitor.",
  claude_ausente: "O Claude Code nao foi achado (OB_CX_CLAUDE ou o instalador nativo): instalar o Claude Code.",
};

// As pontas injetaveis (executar, destino, fetchBase) so as suites trocam: a linha de comando usa as de verdade.
export async function rodar({ argv = process.argv.slice(2), env = process.env, fetchBase = globalThis.fetch,
  dormir = (ms) => new Promise((r) => setTimeout(r, ms)), log = (o) => process.stderr.write("ob-cx-leitor: " + JSON.stringify(o) + "\n"),
  sinais = process, executar = executarClaude, destino = criarDestino() } = {}) {
  const a = argumentos(argv);
  if (!a.round || !UUID.test(a.round)) { log({ erro: "round_invalido" }); return 2; }
  const round = a.round.toLowerCase();
  const segredo = env.CX_SITE_LOCAL_SECRET;
  if (!segredo) { log({ erro: "segredo_ausente", segredo: "CX_SITE_LOCAL_SECRET" }); return 2; }
  const simultaneas = Number.isInteger(a.simultaneas) && a.simultaneas >= 1 && a.simultaneas <= 10 ? a.simultaneas : SIMULTANEAS_PADRAO;
  const base = pastaBase(env);
  const porta = Number(env.OB_CX_LEITOR_PORTA) || PORTA_PADRAO;
  const tmp = join(base, "tmp", "leitor-" + round);
  const trava = join(base, "estado", round + ".lock");
  const estado = criarEstado(join(base, "estado", round + ".json"), round);
  const parar = (codigo, motivo, saiu) => {
    estado.e.situacao = codigo === 0 ? "terminou" : codigo === 4 ? "parado" : "saiu";
    estado.e.parou_por = motivo ?? estado.e.parou_por;
    estado.e.o_que_fazer = O_QUE_FAZER[motivo] ?? estado.e.o_que_fazer;
    estado.e.saiu_por = saiu;
    estado.gravar();
    log({ fim: saiu, parou_por: estado.e.parou_por });
    return codigo;
  };
  if (!travar(trava)) { log({ erro: "outro_leitor_nesta_analise" }); return 3; }
  let rotas = null;
  let interrompido = false;
  const aoSinal = () => { interrompido = true; };
  sinais.on?.("SIGINT", aoSinal);
  sinais.on?.("SIGTERM", aoSinal);
  try {
    rmSync(tmp, { recursive: true, force: true });
    mkdirSync(tmp, { recursive: true });
    estado.gravar();
    const exe = acharClaude({ env });
    if (!exe) return parar(4, "claude_ausente", "configuracao");
    const url = env.OB_CX_SUPABASE_URL || PROJETO;
    const fino = criarClienteFino({ url, segredo, fetchBase, modelo: a.modelo });
    // a 1a conversa com a edge fina confere o segredo (e o banco) antes de qualquer leitura
    const p0 = await fino.pendencia(round);
    if (p0.error) return parar(4, p0.error.code === "PGRST301" ? "edge_fina_nao_autorizada" : "edge_fina_indisponivel", "configuracao");
    const srv = await garantirServidor({ porta, python: pythonPadrao(base, env), base, fetchBase, dormir });
    if (srv.erro) return parar(4, srv.erro, "configuracao");
    const adaptador = criarAdaptador({ executavel: exe, executar, cwd: tmp, modeloPadrao: a.modelo });
    rotas = instalarRotas({ servidor: `http://127.0.0.1:${porta}`, adaptador, fetchBase, destino });
    const ENV = new Map([["OB_CX_SITE_LOCAL", "1"], ["CX_SITE_LOCAL_SECRET", segredo], ["SUPABASE_URL", url],
      ["CRAWL4AI_SIMULTANEAS", String(simultaneas)], ["CRAWL4AI_POR_MINUTO", "1000"]]);
    const edge = await carregarEdge({ env: (k) => ENV.get(k), pasta: tmp,
      criarCliente: (u, chave) => criarClienteFino({ url: u, segredo: chave, fetchBase, modelo: a.modelo }) });
    let passageiros = 0, ocupado = 0, vazias = 0;
    for (;;) {
      if (interrompido) return parar(5, null, "interrompido");
      const resp = await edge.handler(new Request("http://leitor.local/ob-cx-site", { method: "POST",
        headers: { "Content-Type": "application/json", "x-cx-site-local": segredo },
        body: JSON.stringify({ action: "poll", round_id: round }) }), Date.now, dormir);
      let b = null;
      try { b = await resp.json(); } catch { b = null; }
      if (resp.status === 200 && b) estado.somar(b);
      // a purga de hoje, pela edge fina (o bucket da nuvem, ate a 10.0 esvazia-lo) - so contadores
      const pg = await fino.purga();
      if (!pg.error && Number.isFinite(pg.data?.apagados)) { estado.e.purgados += pg.data.apagados; estado.gravar(); }
      if (resp.status !== 200 || !b) {
        // a falha do poll inteiro (prompt ausente, oferta, banco): passageira espera; configuracao para
        if (b?.natureza === "transitorio" && ++passageiros <= PASSAGEIROS_MAX) { await dormir(ESPERA_PASSAGEIRO_MS); continue; }
        return parar(4, b?.motivo ?? "poll_" + resp.status, "configuracao");
      }
      if (b.parou_por) {
        if (/^claim_db_indisponivel$|^erro_inesperado$/.test(b.parou_por) && ++passageiros <= PASSAGEIROS_MAX) { await dormir(ESPERA_PASSAGEIRO_MS); continue; }
        estado.e.o_que_fazer = b.o_que_fazer ?? null;
        return parar(4, b.parou_por, "configuracao");
      }
      passageiros = 0;
      if (b.worker_ocupado) {
        if (++ocupado > OCUPADO_MAX) return parar(3, null, "outro_leitor_nesta_analise");
        await dormir(ESPERA_OCUPADO_MS);
        continue;
      }
      ocupado = 0;
      if (b.processados > 0) { vazias = 0; continue; }
      // nada nesta volta: ha trabalho logo (has_work), trabalho mais tarde (recuo, a mesma empresa com outro leitor) ou nada
      const p = await fino.pendencia(round);
      if (p.error) { if (++passageiros <= PASSAGEIROS_MAX) { await dormir(ESPERA_PASSAGEIRO_MS); continue; } return parar(4, "edge_fina_indisponivel", "configuracao"); }
      if (p.data?.has_work) continue;
      if (p.data?.parada) return parar(4, p.data.parou_por ?? "rodada_parada", "configuracao");
      if (Number(p.data?.pendentes) > 0 && ++vazias <= VAZIAS_MAX) { await dormir(ESPERA_VAZIA_MS); continue; }
      return parar(0, null, Number(p.data?.pendentes) > 0 ? "pendentes_sem_vez" : "sem_trabalho");
    }
  } catch (e) {
    log({ erro: "erro_inesperado", nome: String(e?.name ?? "Error").replace(/[^A-Za-z0-9_]/g, "").slice(0, 40) });
    return parar(6, null, "erro_inesperado");
  } finally {
    sinais.off?.("SIGINT", aoSinal);
    sinais.off?.("SIGTERM", aoSinal);
    rotas?.desfazer();
    rmSync(tmp, { recursive: true, force: true });
    rmSync(trava, { force: true });
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  rodar().then((c) => process.exit(c));
}
