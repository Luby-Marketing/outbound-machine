// A conferencia do destino (prd-site-empresa-e-ofertas, 9.3), o lado Node do leitor: o IP que nunca se le.
// A MESMA tabela de destino.py (o servidor local); a suite 058 roda os mesmos casos nos dois lados e compara.
// Quem confere e quem conecta e o MESMO codigo (rede.mjs): o endereco conferido e o usado no socket - o DNS que muda
// entre a conferencia e o pedido (rebinding) nao tem segunda resolucao para mudar.
import { isIP } from "node:net";
import { promises as dns } from "node:dns";

export const REDES_V4 = ["0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12",
  "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24", "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24",
  "203.0.113.0/24", "224.0.0.0/4", "240.0.0.0/4"];
export const REDES_V6 = ["::/96", "::ffff:0:0/96", "64:ff9b:1::/48", "100::/64", "2001::/32", "2001:db8::/32", "fc00::/7",
  "fe80::/10", "fec0::/10", "ff00::/8"];
export const PORTAS_PERMITIDAS = new Set([80, 443, 8080, 8443]);

function v4(t) {
  const p = t.split(".");
  if (p.length !== 4 || p.some((x) => !/^\d{1,3}$/.test(x) || Number(x) > 255)) return null;
  return p.reduce((a, x) => (a << 8n) + BigInt(Number(x)), 0n);
}
function v6(t) {
  let s = t.toLowerCase();
  const ult = s.lastIndexOf(":");
  // o IPv4 no fim (::ffff:10.0.0.1) vira os dois grupos de 16 bits
  if (s.slice(ult + 1).includes(".")) {
    const n = v4(s.slice(ult + 1));
    if (n === null) return null;
    s = s.slice(0, ult + 1) + (n >> 16n).toString(16) + ":" + (n & 0xffffn).toString(16);
  }
  const [a, b, ...resto] = s.split("::");
  if (resto.length) return null;
  const ga = a ? a.split(":") : [];
  const gb = b === undefined ? null : (b ? b.split(":") : []);
  const grupos = gb === null ? ga : [...ga, ...Array(8 - ga.length - gb.length).fill("0"), ...gb];
  if (grupos.length !== 8 || grupos.some((g) => !/^[0-9a-f]{1,4}$/.test(g))) return null;
  return grupos.reduce((x, g) => (x << 16n) + BigInt(parseInt(g, 16)), 0n);
}
const rede = (txt, bits, conv) => {
  const [ip, p] = txt.split("/");
  const pre = Number(p);
  const base = conv(ip);
  const mascara = ((1n << BigInt(bits)) - 1n) ^ ((1n << BigInt(bits - pre)) - 1n);
  return { base: base & mascara, mascara };
};
const R4 = REDES_V4.map((r) => rede(r, 32, v4));
const R6 = REDES_V6.map((r) => rede(r, 128, v6));
const NAT64 = rede("64:ff9b::/96", 128, v6);
const SEIS_PARA_QUATRO = rede("2002::/16", 128, v6);
const dentro = (n, r) => (n & r.mascara) === r.base;
const v4Texto = (n) => [24n, 16n, 8n, 0n].map((s) => String((n >> s) & 255n)).join(".");

// true = nao se le. Texto que nao e IP tambem e true (falha fechada).
export function ipInterno(texto) {
  const t = String(texto ?? "").trim().replace(/^\[|\]$/g, "").split("%")[0];
  if (isIP(t) === 4) return R4.some((r) => dentro(v4(t), r));
  if (isIP(t) !== 6) return true;
  const n = v6(t);
  if (n === null) return true;
  if (R6.some((r) => dentro(n, r))) return true;
  if (dentro(n, NAT64)) return ipInterno(v4Texto(n & 0xffffffffn));
  if (dentro(n, SEIS_PARA_QUATRO)) return ipInterno(v4Texto((n >> 80n) & 0xffffffffn));
  return false;
}

export class Recusa extends Error {
  constructor(motivo) {
    super(motivo);
    this.name = "DestinoInterno";
    this.motivo = motivo;
  }
}

export async function resolverSistema(host) {
  const r = await dns.lookup(host, { all: true, verbatim: true });
  return [...new Set(r.map((x) => x.address))];
}

// Resolve e confere. `permitidos` (so as suites passam; nunca a linha de comando) = "ip|porta" tratados como publicos.
export function criarDestino({ resolver = resolverSistema, permitidos = [] } = {}) {
  const ok = new Set(permitidos);
  const publico = (ip, porta) => ok.has(`${ip}|${porta}`) || !ipInterno(ip);
  return {
    // o IP a usar (o primeiro que o DNS devolveu), ou lanca Recusa (destino_interno, dns, porta_nao_permitida).
    // QUALQUER endereco interno na resposta recusa.
    async conferir(host, porta) {
      if (!PORTAS_PERMITIDAS.has(porta) && ![...ok].some((x) => x.endsWith(`|${porta}`))) throw new Recusa("porta_nao_permitida");
      const h = String(host ?? "").trim().replace(/^\[|\]$/g, "").toLowerCase().replace(/\.$/, "");
      if (!h) throw new Recusa("dns");
      let ips;
      if (isIP(h.split("%")[0])) ips = [h];
      else {
        try { ips = await resolver(h, porta); } catch { throw new Recusa("dns"); }
      }
      if (!Array.isArray(ips) || !ips.length) throw new Recusa("dns");
      if (ips.some((ip) => !publico(ip, porta))) throw new Recusa("destino_interno");
      return ips[0];
    },
  };
}
