// O roteador do leitor (prd-site-empresa-e-ofertas, 9.3 e 9.5): o `fetch` global que o codigo da edge chama, com as
// pontas trocadas.
//   https://api.crawl4ai.com/scrape[/batch]           -> o servidor local do crawl4ai (127.0.0.1, so essas rotas);
//                                                         servidor fora = 503 leitor_servidor_fora (configuracao)
//   https://openrouter.ai/api/v1/chat/completions      -> o adaptador do claude -p (adaptador-claude.mjs)
//   qualquer outro endereco (o robots.txt e os saltos do endereco que a edge confere sozinha) -> fetchSeguro: o host
//     resolvido, CONFERIDO (destino.mjs) e o socket preso no IP conferido. Destino interno = Recusa (name
//     DestinoInterno): o codigo da edge a reconhece e a empresa fica fora_do_ar/destino_interno.
import http from "node:http";
import https from "node:https";
import { isIP } from "node:net";
import { Readable } from "node:stream";
import { criarDestino, Recusa } from "./destino.mjs";

export const C4 = "https://api.crawl4ai.com";
export const OPENROUTER = "https://openrouter.ai/api/v1/chat/completions";
export const CABECALHO_SERVIDOR = "X-Ob-Cx-Leitor";
const ROTAS_DO_SERVIDOR = new Set(["/scrape", "/scrape/batch"]);
const SEM_CORPO = new Set([101, 103, 204, 205, 304]);

function cabecalhos(h) {
  if (!h) return {};
  if (h instanceof Headers) return Object.fromEntries(h.entries());
  if (Array.isArray(h)) return Object.fromEntries(h);
  return { ...h };
}

// O transporte de verdade: http(s).request com o socket PRESO no IP conferido (lookup devolve so ele), o nome do host no
// SNI e no Host - o DNS nao e consultado de novo entre a conferencia e o pedido (rebinding).
export function transporteNode(u, init, ip) {
  const porta = u.port ? Number(u.port) : u.protocol === "https:" ? 443 : 80;
  const host = u.hostname.replace(/^\[|\]$/g, "");
  const familia = isIP(ip);
  const metodo = String(init.method ?? "GET").toUpperCase();
  return new Promise((resolve, reject) => {
    const mod = u.protocol === "https:" ? https : http;
    const req = mod.request({
      protocol: u.protocol, hostname: host, port: porta, path: (u.pathname || "/") + u.search, method: metodo,
      headers: cabecalhos(init.headers), agent: false, signal: init.signal,
      ...(u.protocol === "https:" && !isIP(host) ? { servername: host } : {}),
      lookup: (_h, opts, cb) => (opts && opts.all ? cb(null, [{ address: ip, family: familia }]) : cb(null, ip, familia)),
    }, (res) => {
      const h = new Headers();
      for (const [k, v] of Object.entries(res.headers)) {
        if (Array.isArray(v)) v.forEach((x) => h.append(k, x));
        else if (v !== undefined) h.set(k, String(v));
      }
      const st = res.statusCode ?? 0;
      if (st < 200 || st > 599) { res.resume(); reject(new TypeError("fetch failed")); return; }
      resolve(new Response(SEM_CORPO.has(st) || metodo === "HEAD" ? (res.resume(), null) : Readable.toWeb(res), { status: st, headers: h }));
    });
    req.on("error", (e) => reject(e?.name === "AbortError" || e?.name === "TimeoutError" ? e : Object.assign(new TypeError("fetch failed"), { cause: { code: e?.code } })));
    if (init.body !== undefined && init.body !== null) req.end(init.body); else req.end();
  });
}

// O fetch das paginas que o codigo da edge pede direto (o robots.txt e os saltos do endereco, GET com redirect: "manual"):
// o host conferido ANTES (destino.mjs) e o transporte preso no IP conferido. O nome que nao resolve e falha de rede (como
// no fetch da edge); o destino interno e a porta fora da lista sao Recusa (name DestinoInterno), que o codigo da edge
// reconhece. `transporte` so as suites trocam (a 043 no modo leitor: a rede falsa no lugar do socket).
export function criarFetchSeguro({ destino = criarDestino(), transporte = transporteNode } = {}) {
  return async function fetchSeguro(url, init = {}) {
    const u = new URL(String(url));
    if ((u.protocol !== "http:" && u.protocol !== "https:") || u.username || u.password) throw new TypeError("fetch failed");
    if (init.signal?.aborted) throw init.signal.reason;
    const porta = u.port ? Number(u.port) : u.protocol === "https:" ? 443 : 80;
    let ip;
    try {
      ip = await destino.conferir(u.hostname.replace(/^\[|\]$/g, ""), porta);
    } catch (e) {
      if (e instanceof Recusa && e.motivo !== "dns") throw e;
      throw Object.assign(new TypeError("fetch failed"), { cause: { code: "ENOTFOUND" } });
    }
    return transporte(u, init, ip);
  };
}

// O pedido ao servidor local: so /scrape e /scrape/batch, com o cabecalho proprio (sem o Authorization da nuvem).
// Servidor que nao atende (porta fechada) = configuracao: a leitura inteira para (o leitor confere o servidor antes).
export function criarParaServidor({ servidor, fetchBase }) {
  return async function paraServidor(u, init = {}) {
    if (!ROTAS_DO_SERVIDOR.has(u.pathname) || String(init.method ?? "GET").toUpperCase() !== "POST") throw new TypeError("fetch failed");
    const h = cabecalhos(init.headers);
    for (const k of Object.keys(h)) if (k.toLowerCase() === "authorization") delete h[k];
    h[CABECALHO_SERVIDOR] = "1";
    try {
      return await fetchBase(servidor + u.pathname + u.search, { ...init, headers: h });
    } catch (e) {
      const cod = e?.cause?.code ?? e?.code;
      if (!init.signal?.aborted && ["ECONNREFUSED", "EADDRNOTAVAIL", "ECONNRESET", "UND_ERR_SOCKET"].includes(cod)) {
        return new Response(JSON.stringify({ ok: false, error: "leitor_servidor_fora" }), { status: 503, headers: { "Content-Type": "application/json" } });
      }
      throw e;
    }
  };
}

// Instala o roteador como o fetch global (o codigo da edge chama `fetch` direto). Devolve como desfazer.
export function instalarRotas({ servidor, adaptador, destino = criarDestino(), fetchBase = globalThis.fetch, transporte = transporteNode } = {}) {
  const fetchSeguro = criarFetchSeguro({ destino, transporte });
  const paraServidor = criarParaServidor({ servidor, fetchBase });
  const rotear = async (input, init = {}) => {
    const href = typeof input === "string" ? input : input instanceof URL ? input.href : String(input?.url ?? input);
    const u = new URL(href);
    if (u.origin === C4) return paraServidor(u, init);
    if (u.href === OPENROUTER) return adaptador(init);
    return fetchSeguro(u.href, init);
  };
  const anterior = globalThis.fetch;
  globalThis.fetch = rotear;
  return { rotear, desfazer: () => { globalThis.fetch = anterior; } };
}

export { Recusa };
