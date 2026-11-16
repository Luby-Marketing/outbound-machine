"""O servidor local do crawl4ai do leitor do site (prd-site-empresa-e-ofertas, 9.2 e 9.3).

So em 127.0.0.1. Responde as rotas que o codigo da edge ob-cx-site ja chama no crawl4ai Cloud - /scrape e
/scrape/batch - no MESMO formato (o que c4Scrape, c4Lote e classificarC4 entendem) e com custo 0 (x-c4-cost: 0). O
leitor Node troca o host api.crawl4ai.com por este endereco; nada mais muda no codigo da edge.

O que este servidor garante (a prova de 26/10 mostrou que o comportamento padrao do crawl4ai falha em cada um):
- o paralelismo e DESTE servidor (vagas), nunca o MemoryAdaptiveDispatcher (que pausa com a RAM acima de 90%): so
  `crawler.arun`, uma pagina por chamada;
- UMA PAGINA POR VEZ EM CADA SITE, com INTERVALO_S entre as paginas do mesmo site (o Crawl-delay maior e o codigo da
  edge que impoe, pedindo uma pagina por lote); o 429 de um site segura aquele site por RECUO_429_S e volta como
  passageiro (leitor_site_429) - nunca como "bloqueado";
- o texto do filtro de conteudo principal (PruningContentFilter -> fit_markdown) e os links da pagina INTEIRA;
- CacheMode.BYPASS, a pasta de trabalho do crawl4ai e do navegador na pasta temporaria do leitor (limpa na partida e
  no fim), CRAWL4AI_NO_CLOUD_NOTICE=1, check_robots_txt DESLIGADO (o robots e o da edge: RFC 9309, falha fechada);
- NENHUM pedido a rede interna: cada vaga tem um proxy proprio (so em 127.0.0.1) por onde passa TODO pedido do
  navegador - a pagina, os redirecionamentos e os recursos -, e o proxy resolve, confere (destino.py) e conecta no IP
  conferido (sem segunda resolucao: o rebinding nao tem por onde entrar). Antes do navegador, o endereco pedido
  tambem e conferido;
- navegador quebrado ou versao errada = CONFIGURACAO (503 leitor_navegador_quebrado / leitor_versao_errada), nunca
  "site fora do ar".

LGPD: nada de texto de pagina em log. O servidor nao escreve log em arquivo; no stderr, so codigos e contadores.

Uso:  python servidor_crawl4ai.py --porta 18765 --pasta <pasta temporaria do leitor> [--vagas 4] [--ocioso-min 15]
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import shutil
import sys
import time
from pathlib import Path
from urllib.parse import urlsplit

# o modulo irmao, explicito (o leitor roda este arquivo com python -I, que nao poe a pasta do script no sys.path)
sys.path.insert(0, str(Path(__file__).resolve().parent))
from destino import Destino, Recusa  # noqa: E402

SERVICO = "ob-cx-leitor-crawl4ai"
VERSAO_SERVIDOR = "1"
VERSAO_CRAWL4AI = "0.9.5"
CABECALHO = "X-Ob-Cx-Leitor"
INTERVALO_S = 1.5
RECUO_429_S = 60.0
RECUO_429_MAX_S = 600.0
PAGINA_TIMEOUT_MS = 30_000
LINKS_MAX = 500
URL_MAX = 2000
LOTE_MAX = 20
# Calibrado na 9.2 em 11 homes reais (INTEGRACAO-site-9-0.md): JS ligado, o DOM pronto e 1 s para o JS desenhar. O "load"
# esperou ate 30 s e perdeu 2 de 11 (fontes e rastreadores que nunca terminam); o atraso de 0,1 s perdeu 1 e trouxe menos
# texto; sem JS, a SPA (coamo) nao tem texto. Com "domcontentloaded" + 1,0: 11 de 11 lidas, mediana 9,8 s.
ESPERA_ATE = "domcontentloaded"
ATRASO_HTML_S = 1.0
FIT_MIN = 300          # o fit_markdown com menos que isto cai para o raw (o filtro tirou tudo)
VAGAS_PADRAO = 4
VAGAS_MAX = 10
ESPERA_DE_CONEXAO_S = 10.0
FECHAR_MAX_S = 20.0    # o navegador tem isto para fechar no fim
SAIDA_MAX_S = 45.0     # e o processo sai a forca depois disto, de qualquer jeito
CABECALHO_MAX = 65536


def err(*a):
    print("ob-cx-leitor:", *a, file=sys.stderr, flush=True)


# ---------------------------------------------------------------------------------------------- o proxy de uma vaga
class Vaga:
    """Um proxy HTTP so em 127.0.0.1 para UMA leitura de cada vez: o que ele recusou durante a leitura e dela."""

    def __init__(self, destino: Destino, indice: int):
        self.destino = destino
        self.indice = indice
        self.porta = 0
        self.recusas: list[tuple[str, str]] = []
        self.conexoes: list[tuple[str, str, int]] = []   # (host pedido, ip usado, porta) - as suites conferem o pino
        self.servidor = None

    async def iniciar(self):
        self.servidor = await asyncio.start_server(self._cliente, "127.0.0.1", 0)
        self.porta = self.servidor.sockets[0].getsockname()[1]

    async def fechar(self):
        if self.servidor:
            self.servidor.close()
            try:
                await self.servidor.wait_closed()
            except Exception:
                pass

    def limpar(self):
        self.recusas = []
        self.conexoes = []

    async def _cliente(self, r: asyncio.StreamReader, w: asyncio.StreamWriter):
        try:
            cab = await asyncio.wait_for(r.readuntil(b"\r\n\r\n"), ESPERA_DE_CONEXAO_S)
        except Exception:
            w.close()
            return
        if len(cab) > CABECALHO_MAX:
            w.close()
            return
        linhas = cab.decode("latin-1").split("\r\n")
        partes = linhas[0].split(" ")
        if len(partes) != 3:
            await self._responder(w, 400)
            return
        metodo, alvo, versao = partes
        if metodo == "CONNECT":
            host, _, p = alvo.rpartition(":")
            porta = int(p) if p.isdigit() else 0
            caminho = None
        else:
            u = urlsplit(alvo)
            if u.scheme != "http" or not u.hostname:
                await self._responder(w, 400)
                return
            host = u.hostname
            porta = u.port or 80
            caminho = (u.path or "/") + (("?" + u.query) if u.query else "")
        try:
            ip = await self.destino.conferir(host, porta)
        except Recusa as e:
            self.recusas.append((host.strip("[]").lower(), e.motivo))
            await self._responder(w, 403 if e.motivo != "dns" else 502)
            return
        try:
            ur, uw = await asyncio.wait_for(asyncio.open_connection(ip, porta), ESPERA_DE_CONEXAO_S)
        except Exception:
            self.recusas.append((host.strip("[]").lower(), "conexao"))
            await self._responder(w, 502)
            return
        self.conexoes.append((host.strip("[]").lower(), ip, porta))
        if metodo == "CONNECT":
            w.write(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            await w.drain()
        else:
            fora = {"proxy-connection", "proxy-authorization", "connection", "keep-alive"}
            cabs = [l for l in linhas[1:] if l and l.split(":", 1)[0].strip().lower() not in fora]
            uw.write((f"{metodo} {caminho} {versao}\r\n" + "\r\n".join(cabs + ["Connection: close"]) + "\r\n\r\n")
                     .encode("latin-1"))
            await uw.drain()
        await asyncio.gather(self._tubo(r, uw), self._tubo(ur, w), return_exceptions=True)

    @staticmethod
    async def _tubo(de: asyncio.StreamReader, para: asyncio.StreamWriter):
        try:
            while True:
                b = await de.read(65536)
                if not b:
                    break
                para.write(b)
                await para.drain()
        except Exception:
            pass
        finally:
            try:
                para.close()
            except Exception:
                pass

    @staticmethod
    async def _responder(w: asyncio.StreamWriter, status: int):
        try:
            w.write(f"HTTP/1.1 {status} Recusado\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".encode())
            await w.drain()
        except Exception:
            pass
        finally:
            w.close()


# ---------------------------------------------------------------------------------------------- o ritmo por site
def chave_site(host: str) -> str:
    h = (host or "").lower().rstrip(".")
    return h[4:] if h.startswith("www.") else h


class Site:
    def __init__(self):
        self.trava = asyncio.Lock()
        self.ultimo = 0.0
        self.segurado_ate = 0.0


# ---------------------------------------------------------------------------------------------- a leitura
class Leitor:
    def __init__(self, destino: Destino, vagas: int = VAGAS_PADRAO, intervalo_s: float = INTERVALO_S,
                 recuo_429_s: float = RECUO_429_S, js: bool = True, espera_ate: str = ESPERA_ATE,
                 atraso_html_s: float = ATRASO_HTML_S, relogio=time.monotonic, dormir=asyncio.sleep):
        self.destino = destino
        self.n_vagas = max(1, min(VAGAS_MAX, vagas))
        self.intervalo_s = intervalo_s
        self.recuo_429_s = recuo_429_s
        self.js = js
        self.espera_ate = espera_ate
        self.atraso_html_s = atraso_html_s
        self.relogio = relogio
        self.dormir = dormir
        self.vagas: list[Vaga] = []
        self.livres: asyncio.Queue | None = None
        self.sites: dict[str, Site] = {}
        self.crawler = None
        self.quebrado: str | None = None          # o motivo de configuracao (leitor_versao_errada, leitor_navegador_quebrado)
        self.em_voo = 0
        self.max_em_voo = 0
        self.lidas = 0
        self.ultima_atividade = relogio()

    # ------------------------------------------------------------------ partida e fim
    async def iniciar(self):
        try:
            from crawl4ai.__version__ import __version__ as versao
        except Exception:
            versao = None
        if versao != VERSAO_CRAWL4AI:
            self.quebrado = "leitor_versao_errada"
            err("configuracao", json.dumps({"motivo": self.quebrado}))
            return
        from crawl4ai import AsyncWebCrawler, BrowserConfig
        self.livres = asyncio.Queue()
        for i in range(self.n_vagas):
            v = Vaga(self.destino, i)
            await v.iniciar()
            self.vagas.append(v)
            self.livres.put_nowait(v)
        try:
            self.crawler = AsyncWebCrawler(config=BrowserConfig(
                headless=True, verbose=False, java_script_enabled=self.js, text_mode=False,
                extra_args=["--disable-quic", "--force-webrtc-ip-handling-policy=disable_non_proxied_udp",
                            "--webrtc-ip-handling-policy=disable_non_proxied_udp", "--disable-background-networking",
                            "--dns-prefetch-disable"]))
            await self.crawler.start()
            await self._conferir_navegador()
        except Exception as e:
            self.quebrado = "leitor_navegador_quebrado"
            err("configuracao", json.dumps({"motivo": self.quebrado, "erro": type(e).__name__}))

    async def _conferir_navegador(self):
        # uma pagina em memoria (raw:), pela vaga 0: o navegador abre e devolve texto
        from crawl4ai import CacheMode, CrawlerRunConfig
        v = await self.livres.get()
        try:
            r = await self.crawler.arun("raw:<html><body><p>conferencia do navegador do leitor</p></body></html>",
                                        config=CrawlerRunConfig(cache_mode=CacheMode.BYPASS, verbose=False,
                                                                proxy_config={"server": f"http://127.0.0.1:{v.porta}"}))
        finally:
            v.limpar()
            self.livres.put_nowait(v)
        if not getattr(r, "success", False):
            raise RuntimeError("navegador")

    async def fechar(self):
        if self.crawler:
            try:
                await self.crawler.close()
            except Exception:
                pass
        for v in self.vagas:
            await v.fechar()

    # ------------------------------------------------------------------ uma pagina (o formato do crawl4ai Cloud)
    def _config(self, vaga: Vaga, com_links: bool):
        from crawl4ai import CacheMode, CrawlerRunConfig
        from crawl4ai.content_filter_strategy_lxml import PruningContentFilterLXML
        from crawl4ai.markdown_generation_strategy import DefaultMarkdownGenerator
        return CrawlerRunConfig(
            cache_mode=CacheMode.BYPASS, check_robots_txt=False, verbose=False, page_timeout=PAGINA_TIMEOUT_MS,
            wait_until=self.espera_ate, delay_before_return_html=self.atraso_html_s,
            remove_overlay_elements=True, exclude_external_links=False,
            markdown_generator=DefaultMarkdownGenerator(
                content_filter=PruningContentFilterLXML(threshold=0.45, threshold_type="dynamic")),
            proxy_config={"server": f"http://127.0.0.1:{vaga.porta}"})

    @staticmethod
    def validar(url: object) -> str | None:
        if not isinstance(url, str) or not url or len(url) > URL_MAX:
            return None
        try:
            u = urlsplit(url)
        except ValueError:
            return None
        if u.scheme not in ("http", "https") or not u.hostname or u.username or u.password:
            return None
        return url

    async def ler(self, url: str, com_links: bool) -> tuple[int, dict]:
        """(status HTTP, corpo) no formato do crawl4ai Cloud - so codigos, nunca texto de erro do navegador."""
        if self.quebrado:
            return 503, {"ok": False, "error": self.quebrado}
        if not self.validar(url):
            return 400, {"ok": False, "error": "leitor_pedido_invalido"}
        u = urlsplit(url)
        porta = u.port or (443 if u.scheme == "https" else 80)
        try:
            await self.destino.conferir(u.hostname, porta)
        except Recusa as e:
            if e.motivo == "dns":
                return 502, {"ok": False, "error": "no-answer"}
            return 403, {"ok": False, "error": "leitor_destino_interno"}
        site = self.sites.setdefault(chave_site(u.hostname), Site())
        async with site.trava:
            agora = self.relogio()
            if agora < site.segurado_ate:
                return 429, {"ok": False, "error": "leitor_site_429"}
            espera = site.ultimo + self.intervalo_s - agora
            if espera > 0:
                await self.dormir(espera)
            try:
                return await self._ler_na_vaga(url, com_links, site)
            finally:
                site.ultimo = self.relogio()
                self.ultima_atividade = site.ultimo

    async def _ler_na_vaga(self, url: str, com_links: bool, site: Site) -> tuple[int, dict]:
        vaga = await self.livres.get()
        vaga.limpar()
        self.em_voo += 1
        self.max_em_voo = max(self.max_em_voo, self.em_voo)
        try:
            r = await self.crawler.arun(url, config=self._config(vaga, com_links))
        except Exception as e:
            return self._quebra(type(e).__name__)
        finally:
            self.em_voo -= 1
            recusas = list(vaga.recusas)
            vaga.limpar()
            self.livres.put_nowait(vaga)
        self.lidas += 1
        return self._classificar(r, url, recusas, com_links, site)

    def _quebra(self, nome: str) -> tuple[int, dict]:
        self.quebrado = "leitor_navegador_quebrado"
        err("configuracao", json.dumps({"motivo": self.quebrado, "erro": nome[:40]}))
        return 503, {"ok": False, "error": self.quebrado}

    def _classificar(self, r, url: str, recusas: list[tuple[str, str]], com_links: bool, site: Site) -> tuple[int, dict]:
        sucesso = bool(getattr(r, "success", False))
        status = getattr(r, "status_code", None)
        erro = str(getattr(r, "error_message", "") or "")
        final = getattr(r, "redirected_url", None) or url
        host_final = (urlsplit(final).hostname or "").lower()
        internos = {h for h, m in recusas if m in ("destino_interno", "porta_nao_permitida")}
        # o documento principal (ou um salto dele) foi a um destino interno: o proxy recusou - a empresa fica fora do ar
        if internos and (not sucesso or host_final in internos):
            return 403, {"ok": False, "error": "leitor_destino_interno"}
        if re_navegador(erro):
            return self._quebra("navegador")
        if status == 429:
            espera = min(RECUO_429_MAX_S, max(self.recuo_429_s, retry_after(getattr(r, "response_headers", None))))
            site.segurado_ate = self.relogio() + espera
            return 429, {"ok": False, "error": "leitor_site_429"}
        # o status do site vem ANTES do palpite anti-robo do crawl4ai (ele marca "bloqueado" ate a pagina 404 curta): o 403
        # e o 503 de um WAF viram origem 403/503, que o codigo da edge ja trata (bloqueado / fora do ar)
        if isinstance(status, int) and status >= 400:
            return 502, {"ok": False, "error": f"origin-error:{status}", "origin_status": status}
        if not sucesso:
            if erro.startswith("Blocked by anti-bot protection"):
                motivo = erro.split(":", 1)[1].strip() if ":" in erro else ""
                # so a marca de um desafio conhecido (Cloudflare, Akamai, DataDome...) e "bloqueado"; o palpite
                # estrutural (pagina pequena, sem <body>) nao: o texto que veio segue para a IA, que diz se e o site
                if not motivo.startswith(("Structural:", "Near-empty")):
                    return 403, {"ok": False, "error": "blocked"}
            else:
                return 502, {"ok": False, "error": "no-answer"}
        md = getattr(r, "markdown", None)
        fit = (getattr(md, "fit_markdown", "") or "") if md is not None else ""
        bruto = (getattr(md, "raw_markdown", "") or "") if md is not None else ""
        texto = fit if len(fit.strip()) >= FIT_MIN else bruto
        if not texto.strip():
            return 502, {"ok": False, "error": "no-answer", "reason": "no-answer:empty-render"}
        corpo = {"ok": True, "markdown": texto, "status_code": status}
        if com_links:
            corpo["links"] = {"internal": links_internos(getattr(r, "links", None))}
        return 200, corpo


def re_navegador(erro: str) -> bool:
    e = erro.lower()
    return any(s in e for s in ("browser has been closed", "target page, context or browser has been closed",
                                "executable doesn't exist", "browsertype.launch", "browser closed",
                                "connection closed while reading from the driver"))


def retry_after(cabs) -> float:
    try:
        v = (cabs or {}).get("retry-after") or (cabs or {}).get("Retry-After")
        return float(v) if v is not None and str(v).strip().isdigit() else 0.0
    except Exception:
        return 0.0


def links_internos(links) -> list[dict]:
    out, vistos = [], set()
    for l in ((links or {}).get("internal") or []):
        href = l.get("href") if isinstance(l, dict) else (l if isinstance(l, str) else None)
        if not isinstance(href, str) or not href or href in vistos:
            continue
        vistos.add(href)
        texto = l.get("text") if isinstance(l, dict) else ""
        out.append({"href": href[:URL_MAX], "text": (texto or "")[:200]})
        if len(out) >= LINKS_MAX:
            break
    return out


# ---------------------------------------------------------------------------------------------- o HTTP (aiohttp)
def criar_app(leitor: Leitor, porta: int, ao_encerrar=None):
    from aiohttp import web

    @web.middleware
    async def guarda(request, handler):
        # so 127.0.0.1, o Host exato (nada de DNS rebinding contra este servidor) e o cabecalho proprio (um formulario
        # de uma pagina qualquer no navegador da pessoa nao consegue mandar - preflight sem CORS)
        if request.remote not in ("127.0.0.1", "::1") or request.host != f"127.0.0.1:{porta}" \
                or request.headers.get(CABECALHO) != "1":
            return web.json_response({"ok": False, "error": "leitor_pedido_invalido"}, status=403)
        leitor.ultima_atividade = leitor.relogio()
        return await handler(request)

    async def saude(_request):
        return web.json_response({"ok": leitor.quebrado is None, "servico": SERVICO, "versao": VERSAO_SERVIDOR,
                                  "crawl4ai": VERSAO_CRAWL4AI, "motivo": leitor.quebrado, "vagas": leitor.n_vagas,
                                  "em_voo": leitor.em_voo, "lidas": leitor.lidas, "pid": os.getpid()})

    async def corpo_json(request):
        try:
            b = await request.json()
            return b if isinstance(b, dict) else None
        except Exception:
            return None

    async def scrape(request):
        b = await corpo_json(request)
        if b is None:
            return web.json_response({"ok": False, "error": "leitor_pedido_invalido"}, status=400)
        com_links = bool(isinstance(b.get("parse"), dict) and b["parse"].get("links"))
        st, corpo = await leitor.ler(b.get("url"), com_links)
        return web.json_response(corpo, status=st, headers={"x-c4-cost": "0"})

    async def lote(request):
        b = await corpo_json(request)
        urls = b.get("urls") if b else None
        if not isinstance(urls, list) or not (1 <= len(urls) <= LOTE_MAX) or not all(leitor.validar(u) for u in urls):
            return web.json_response({"ok": False, "error": "leitor_pedido_invalido"}, status=400)
        if leitor.quebrado:
            return web.json_response({"ok": False, "error": leitor.quebrado}, status=503)
        com_links = bool(isinstance(b.get("parse"), dict) and b["parse"].get("links"))
        resp = web.StreamResponse(status=200, headers={"Content-Type": "application/x-ndjson"})
        await resp.prepare(request)
        n = 0
        try:
            for u in urls:
                st, corpo = await leitor.ler(u, com_links)
                if st == 200:
                    linha = {"url": u, "ok": True, "cost": 0,
                             "result": {k: v for k, v in corpo.items() if k in ("markdown", "links", "status_code")}}
                    n += 1
                else:
                    linha = {"url": u, "ok": False, "cost": 0, "error": corpo.get("error"),
                             **({"origin_status": corpo["origin_status"]} if "origin_status" in corpo else {})}
                await resp.write((json.dumps(linha, ensure_ascii=False) + "\n").encode("utf-8"))
                if leitor.quebrado:
                    break
            await resp.write((json.dumps({"summary": {"cost": 0, "paginas": n}}) + "\n").encode("utf-8"))
            await resp.write_eof()
        except (ConnectionResetError, asyncio.CancelledError):
            # o leitor cortou o lote no prazo (LOTE_MS): o que faltava nao e lido
            pass
        return resp

    async def encerrar(_request):
        if ao_encerrar:
            asyncio.get_running_loop().call_soon(ao_encerrar)
        return web.json_response({"ok": True})

    app = web.Application(middlewares=[guarda], client_max_size=1 << 20)
    app.add_routes([web.get("/saude", saude), web.post("/scrape", scrape), web.post("/scrape/batch", lote),
                    web.post("/encerrar", encerrar)])
    return app


# ---------------------------------------------------------------------------------------------- a partida
def preparar_pasta(pasta: Path) -> Path:
    """A pasta de trabalho do crawl4ai e do navegador (a sobra de um servidor que morreu e apagada)."""
    trabalho = pasta / "servidor"
    shutil.rmtree(trabalho, ignore_errors=True)
    (trabalho / "tmp").mkdir(parents=True, exist_ok=True)
    os.environ["CRAWL4_AI_BASE_DIRECTORY"] = str(trabalho)
    for k in ("TMP", "TEMP", "TMPDIR"):
        os.environ[k] = str(trabalho / "tmp")
    os.environ["CRAWL4AI_NO_CLOUD_NOTICE"] = "1"
    return trabalho


def silenciar_reset(loop, ctx):
    # o Windows avisa no loop quando um lado do tubo do proxy fecha a conexao (WinError 10054): ruido, nao erro
    if isinstance(ctx.get("exception"), (ConnectionResetError, BrokenPipeError, ConnectionAbortedError)):
        return
    loop.default_exception_handler(ctx)


async def principal(args) -> int:
    from aiohttp import web
    asyncio.get_running_loop().set_exception_handler(silenciar_reset)
    # a porta primeiro: um servidor por computador (a segunda partida acha a porta ocupada e sai sem tocar em nada)
    import socket
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    try:
        s.bind(("127.0.0.1", args.porta))
    except OSError:
        err("porta_ocupada", json.dumps({"porta": args.porta}))
        return 3
    trabalho = preparar_pasta(Path(args.pasta))
    leitor = Leitor(Destino(), vagas=args.vagas, js=not args.sem_js)
    await leitor.iniciar()
    fim = asyncio.Event()
    app = criar_app(leitor, args.porta, ao_encerrar=fim.set)
    runner = web.AppRunner(app, access_log=None)
    await runner.setup()
    site = web.SockSite(runner, s)
    await site.start()
    err("pronto", json.dumps({"porta": args.porta, "vagas": leitor.n_vagas, "motivo": leitor.quebrado}))
    try:
        while not fim.is_set():
            try:
                await asyncio.wait_for(fim.wait(), 30)
            except asyncio.TimeoutError:
                pass
            if leitor.em_voo == 0 and leitor.relogio() - leitor.ultima_atividade > args.ocioso_min * 60:
                break
    finally:
        # a trava de saida: nada segura o processo depois do fim (na calibracao da 9.2, um navegador que nao fechou deixou
        # o processo de teste vivo). Linha de execucao "daemon": a saida normal nao espera por ela.
        import threading
        vigia = threading.Timer(SAIDA_MAX_S, lambda: os._exit(0))
        vigia.daemon = True
        vigia.start()
        await runner.cleanup()
        try:
            await asyncio.wait_for(leitor.fechar(), FECHAR_MAX_S)
        except Exception:  # noqa: BLE001 - o fim segue: a pasta e apagada e o processo sai
            err("fechar_demorou", json.dumps({"limite_s": FECHAR_MAX_S}))
        shutil.rmtree(trabalho, ignore_errors=True)
        err("fim", json.dumps({"lidas": leitor.lidas}))
    return 0


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--porta", type=int, default=18765)
    p.add_argument("--pasta", required=True)
    p.add_argument("--vagas", type=int, default=VAGAS_PADRAO)
    p.add_argument("--ocioso-min", type=float, default=15.0)
    p.add_argument("--sem-js", action="store_true")
    args = p.parse_args()
    sys.exit(asyncio.run(principal(args)))


if __name__ == "__main__":
    main()
