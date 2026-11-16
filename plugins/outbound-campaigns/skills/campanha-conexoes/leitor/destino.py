"""A conferencia do destino (prd-site-empresa-e-ofertas, 9.3): o IP que o leitor nunca le.

Rede privada, loopback, link-local, CGNAT, documentacao, multicast e os enderecos IPv6 equivalentes (inclusive o
IPv4 escondido dentro de um IPv6: ::ffff:a.b.c.d, NAT64 64:ff9b::/96, 6to4 2002::/16). A MESMA tabela mora em
destino.mjs (o lado Node do leitor); a suite 058 roda os mesmos casos nos dois lados e compara.

Quem confere e quem conecta e o MESMO codigo: o endereco conferido e o endereco usado (o DNS que muda entre a
conferencia e o pedido - rebinding - nao tem segunda resolucao para mudar).
"""
from __future__ import annotations

import asyncio
import ipaddress
import socket
from typing import Awaitable, Callable, Iterable

# (rede, prefixo) - tudo o que esta aqui e INTERNO (nao se le)
REDES_V4 = [
    "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16", "172.16.0.0/12",
    "192.0.0.0/24", "192.0.2.0/24", "192.88.99.0/24", "192.168.0.0/16", "198.18.0.0/15", "198.51.100.0/24",
    "203.0.113.0/24", "224.0.0.0/4", "240.0.0.0/4",
]
REDES_V6 = [
    "::/96", "::ffff:0:0/96", "64:ff9b:1::/48", "100::/64", "2001::/32", "2001:db8::/32", "fc00::/7",
    "fe80::/10", "fec0::/10", "ff00::/8",
]
_V4 = [ipaddress.ip_network(r) for r in REDES_V4]
_V6 = [ipaddress.ip_network(r) for r in REDES_V6]
_NAT64 = ipaddress.ip_network("64:ff9b::/96")
_6TO4 = ipaddress.ip_network("2002::/16")

PORTAS_PERMITIDAS = frozenset({80, 443, 8080, 8443})


def ip_interno(texto: str) -> bool:
    """True = nao se le. Texto que nao e IP tambem e True (falha fechada)."""
    try:
        ip = ipaddress.ip_address(texto.strip().strip("[]").split("%")[0])
    except ValueError:
        return True
    if ip.version == 4:
        return any(ip in r for r in _V4)
    if any(ip in r for r in _V6):
        return True
    if ip in _NAT64:
        return ip_interno(str(ipaddress.IPv4Address(int(ip) & 0xFFFFFFFF)))
    if ip in _6TO4:
        return ip_interno(str(ipaddress.IPv4Address((int(ip) >> 80) & 0xFFFFFFFF)))
    return False


class Recusa(Exception):
    """O destino nao e lido: motivo e um codigo (destino_interno, dns, porta_nao_permitida)."""

    def __init__(self, motivo: str):
        super().__init__(motivo)
        self.motivo = motivo


Resolver = Callable[[str, int], Awaitable[list[str]]]


async def resolver_sistema(host: str, porta: int) -> list[str]:
    loop = asyncio.get_running_loop()
    infos = await loop.getaddrinfo(host, porta, type=socket.SOCK_STREAM)
    vistos: list[str] = []
    for info in infos:
        ip = info[4][0]
        if ip not in vistos:
            vistos.append(ip)
    return vistos


class Destino:
    """Resolve e confere. `permitidos` (so as suites o passam, nunca a linha de comando) = pares (ip, porta) tratados
    como publicos - o site de teste servido na propria maquina."""

    def __init__(self, resolver: Resolver | None = None, permitidos: Iterable[tuple[str, int]] = ()):
        self.resolver = resolver or resolver_sistema
        self.permitidos = frozenset(permitidos)

    def _ok(self, ip: str, porta: int) -> bool:
        return (ip, porta) in self.permitidos or not ip_interno(ip)

    async def conferir(self, host: str, porta: int) -> str:
        """O IP a usar (o primeiro que o DNS devolveu), ou Recusa. QUALQUER endereco interno na resposta recusa."""
        if porta not in PORTAS_PERMITIDAS and not any(p == porta for _, p in self.permitidos):
            raise Recusa("porta_nao_permitida")
        h = host.strip().strip("[]").lower().rstrip(".")
        if not h:
            raise Recusa("dns")
        try:
            ipaddress.ip_address(h.split("%")[0])
            ips = [h]
        except ValueError:
            try:
                ips = await self.resolver(h, porta)
            except Exception:
                raise Recusa("dns") from None
        if not ips:
            raise Recusa("dns")
        if any(not self._ok(ip, porta) for ip in ips):
            raise Recusa("destino_interno")
        return ips[0]
