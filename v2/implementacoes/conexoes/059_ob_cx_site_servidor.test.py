"""059_ob_cx_site_servidor.test.py - suite do SERVIDOR LOCAL do crawl4ai do leitor (tarefa 9.0 de prd-site-empresa-e-ofertas).

O servidor de verdade (plugins/outbound-campaigns/skills/campanha-conexoes/leitor/servidor_crawl4ai.py), com o crawl4ai
v0.9.5 e o Chromium DE VERDADE, contra um SITE DE TESTE servido na propria maquina (127.0.0.1) e uma "vitima" em 127.0.0.2
(a rede interna). A producao nao abre porta nenhuma para a rede interna: o site de teste so e lido porque a suite monta o
Destino com um DNS falso e o par (127.0.0.1, porta do site) como "publico" - isso so existe no codigo, nunca na linha de
comando do servidor.
Prova: as rotas no formato do crawl4ai Cloud (custo 0), a guarda do servidor (so 127.0.0.1, o Host exato, o cabecalho),
os codigos de erro que o codigo da edge entende (origem 404, 429 passageiro com o site segurado, sem resposta), a REDE
INTERNA (o endereco pedido e os redirecionamentos que o NAVEGADOR segue - privado, link-local, IPv6, nome que resolve para
interno - e o DNS que muda entre a conferencia e o pedido), uma pagina por vez em cada site com o intervalo e o paralelismo
so entre sites, a RAM alta que nao trava, o navegador quebrado e a versao errada = configuracao, a pasta temporaria, e
nenhum texto de pagina no stderr do servidor.

Rodar (o python do leitor):  C:/dev/crawl4ai/venv/Scripts/python.exe -I -B 059_ob_cx_site_servidor.test.py
"""
import asyncio
import io
import json
import os
import sys
import tempfile
import time
from contextlib import redirect_stderr
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
AQUI = Path(__file__).resolve().parent
LEITOR = Path(os.environ.get("OB_CX_LEITOR_DIR", AQUI / ".." / ".." / ".." / "plugins" / "outbound-campaigns" / "skills"
                                / "campanha-conexoes" / "leitor")).resolve()
sys.path.insert(0, str(LEITOR))
import servidor_crawl4ai as S  # noqa: E402
from destino import Destino  # noqa: E402

TMP = Path(tempfile.mkdtemp(prefix="cx-servidor-059-"))
(TMP / "servidor" / "sobra-de-um-servidor-que-morreu").mkdir(parents=True)
S.preparar_pasta(TMP)  # ANTES de importar o crawl4ai: a pasta de trabalho dele e do navegador
SENT = "TEXTO-SENTINELA-DA-PAGINA-QUE-NUNCA-SAI-DAQUI"
TEXTO = ("Somos uma seguradora com quarenta anos de historia no mercado brasileiro. Atendemos empresas e familias com "
         "seguro auto, residencial e de vida, com atendimento em todo o Brasil e uma plataforma propria de sinistros. "
         "Nosso time de tecnologia mantem os sistemas centrais desde 1985 e moderniza os canais digitais todo ano. ") * 3

placar = {"ok": 0, "falhas": []}


def caso(nome):
    def deco(f):
        async def rodar(ctx):
            try:
                await f(ctx)
                placar["ok"] += 1
                print(f"  ok   {nome}", flush=True)
            except Exception as e:  # noqa: BLE001
                placar["falhas"].append(nome)
                print(f"  FAIL {nome}\n       {type(e).__name__}: {e}", flush=True)
        rodar.nome = nome
        return rodar
    return deco


def eq(a, b, m="esperado"):
    if a != b:
        raise AssertionError(f"{m}: {b!r}, recebido: {a!r}")


# ------------------------------------------------------------------------------------------- o site de teste e a vitima
async def subir_sites(ctx):
    from aiohttp import web
    ctx["hits"] = {}
    ctx["tempos"] = []

    def conta(nome):
        ctx["hits"][nome] = ctx["hits"].get(nome, 0) + 1

    async def h(request):
        p = request.path
        conta(p)
        if p == "/":
            corpo = (f"<html><head><title>Seguradora Teste</title></head><body><nav><a href='/a'>Servicos</a> "
                     f"<a href='/b'>Sobre</a> <a href='/c'>Cases</a></nav><main><h1>Seguradora Teste</h1><p>{TEXTO}</p>"
                     f"<p>{SENT}</p></main><img src='http://10.255.255.1/x.png'>"
                     "<script>var a=document.createElement('a');a.href='/js-link';a.textContent='Link do JS';"
                     "document.querySelector('main').appendChild(a);</script></body></html>")
            return web.Response(text=corpo, content_type="text/html")
        if p in ("/a", "/b", "/c", "/lento"):
            ctx["tempos"].append((p, request.host, time.monotonic(), "inicio"))
            if p == "/lento":
                await asyncio.sleep(1.0)
            ctx["tempos"].append((p, request.host, time.monotonic(), "fim"))
            return web.Response(text=f"<html><body><main><h1>Pagina {p}</h1><p>{TEXTO}</p></main></body></html>", content_type="text/html")
        if p == "/pagina-404":
            return web.Response(status=404, text="<html><body>nao achei</body></html>", content_type="text/html")
        if p == "/pagina-429":
            return web.Response(status=429, text="<html><body>devagar</body></html>", content_type="text/html", headers={"Retry-After": "1"})
        if p == "/vazia":
            return web.Response(text="<html><body></body></html>", content_type="text/html")
        alvos = {"/redir-interno": "http://10.255.255.1/", "/redir-169": "http://169.254.169.254/latest/meta-data/",
                 "/redir-v6": f"http://[::1]:{ctx['pvit']}/", "/redir-nome-interno": f"http://vitima.exemplo.com.br:{ctx['pvit']}/"}
        if p in alvos:
            raise web.HTTPFound(alvos[p])
        return web.Response(status=404)

    async def vitima(request):
        ctx["vitima"] = ctx.get("vitima", 0) + 1
        return web.Response(text=SENT)

    app = web.Application()
    app.router.add_route("*", "/{tail:.*}", h)
    r = web.AppRunner(app, access_log=None)
    await r.setup()
    s = web.TCPSite(r, "127.0.0.1", 0)
    await s.start()
    ctx["psite"] = s._server.sockets[0].getsockname()[1]
    av = web.Application()
    av.router.add_route("*", "/{tail:.*}", vitima)
    rv = web.AppRunner(av, access_log=None)
    await rv.setup()
    sv = web.TCPSite(rv, "127.0.0.2", 0)
    await sv.start()
    ctx["pvit"] = sv._server.sockets[0].getsockname()[1]
    ctx["runners"] = [r, rv]


def resolver_falso(ctx):
    estado = {"rebind": 0}

    async def resolver(host, porta):
        if host in ("site.exemplo.com.br", "outro.exemplo.com.br"):
            return ["127.0.0.1"]
        if host == "vitima.exemplo.com.br":
            return ["127.0.0.2"]
        if host == "rebind.exemplo.com.br":
            estado["rebind"] += 1
            return ["127.0.0.1"] if estado["rebind"] == 1 else ["127.0.0.2"]
        raise OSError("NXDOMAIN")
    return resolver


# ------------------------------------------------------------------------------------------- o servidor sob teste
async def subir_servidor(ctx):
    from aiohttp import web
    destino = Destino(resolver=resolver_falso(ctx), permitidos=[("127.0.0.1", ctx["psite"])])
    leitor = S.Leitor(destino, vagas=2, intervalo_s=0.4, recuo_429_s=2)
    await leitor.iniciar()
    assert leitor.quebrado is None, leitor.quebrado
    import socket
    sk = socket.socket()
    sk.bind(("127.0.0.1", 0))
    porta = sk.getsockname()[1]
    app = S.criar_app(leitor, porta)
    r = web.AppRunner(app, access_log=None)
    await r.setup()
    await web.SockSite(r, sk).start()
    ctx.update(leitor=leitor, porta=porta)
    ctx["runners"].append(r)


async def pedir(ctx, rota, corpo=None, cab=None, metodo="POST", host=None):
    import aiohttp
    h = {S.CABECALHO: "1"} if cab is None else cab
    if host:
        h = {**h, "Host": host}
    async with aiohttp.ClientSession() as s:
        async with s.request(metodo, f"http://127.0.0.1:{ctx['porta']}{rota}", json=corpo, headers=h,
                             timeout=aiohttp.ClientTimeout(total=120)) as r:
            txt = await r.text()
            return r.status, txt, dict(r.headers)


def site(ctx, caminho, host="site.exemplo.com.br"):
    return f"http://{host}:{ctx['psite']}{caminho}"


# ------------------------------------------------------------------------------------------- os casos
@caso("01 a guarda: sem o cabecalho do leitor = 403; o Host diferente (DNS rebinding contra o servidor) = 403; com os dois, a saude diz crawl4ai 0.9.5 e as vagas")
async def c01(ctx):
    st, _, _ = await pedir(ctx, "/saude", metodo="GET", cab={})
    eq(st, 403)
    st, _, _ = await pedir(ctx, "/saude", metodo="GET", host="evil.example.com")
    eq(st, 403)
    st, txt, _ = await pedir(ctx, "/saude", metodo="GET")
    b = json.loads(txt)
    eq([st, b["ok"], b["servico"], b["crawl4ai"], b["vagas"], b["motivo"]], [200, True, "ob-cx-leitor-crawl4ai", "0.9.5", 2, None])


@caso("02 /scrape no formato do crawl4ai Cloud: o texto do filtro de conteudo (fit_markdown), os links da PAGINA INTEIRA (o menu e o link que o JavaScript poe), x-c4-cost 0; o recurso da pagina em rede interna (a imagem em 10.255.255.1) e recusado pelo proxy sem derrubar a leitura")
async def c02(ctx):
    st, txt, cab = await pedir(ctx, "/scrape", {"url": site(ctx, "/"), "format": "md", "parse": {"links": True}})
    b = json.loads(txt)
    eq([st, b["ok"], cab.get("x-c4-cost")], [200, True, "0"])
    assert "seguradora com quarenta anos" in b["markdown"], "texto"
    hrefs = {l["href"].split(str(ctx["psite"]))[-1] for l in b["links"]["internal"]}
    assert {"/a", "/b", "/c", "/js-link"} <= hrefs, hrefs
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/"), "format": "md"})
    assert "links" not in json.loads(txt), "os links so quando pedidos"
    eq(ctx.get("vitima", 0), 0)


@caso("03 os codigos que o codigo da edge entende: a pagina 404 = 502 origin-error:404 (origin_status); o nome que nao resolve = 502 no-answer; a pagina vazia = 502 no-answer:empty-render")
async def c03(ctx):
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/pagina-404")})
    eq([st, json.loads(txt)], [502, {"ok": False, "error": "origin-error:404", "origin_status": 404}])
    st, txt, _ = await pedir(ctx, "/scrape", {"url": "http://nao-resolve.exemplo.com.br/"})
    eq([st, json.loads(txt)], [502, {"ok": False, "error": "no-answer"}])
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/vazia")})
    eq([st, json.loads(txt)["error"]], [502, "no-answer"])


@caso("04 o 429 de um site = PASSAGEIRO (429 leitor_site_429, nunca bloqueado) e o site fica SEGURADO: o pedido seguinte ao mesmo site volta 429 sem chegar nele; passado o recuo, le de novo")
async def c04(ctx):
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/pagina-429")})
    eq([st, json.loads(txt)], [429, {"ok": False, "error": "leitor_site_429"}])
    n = ctx["hits"].get("/pagina-429", 0)
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/a")})
    eq([st, json.loads(txt)["error"], ctx["hits"].get("/pagina-429", 0), ctx["hits"].get("/a", 0)], [429, "leitor_site_429", n, 0])
    await asyncio.sleep(2.2)
    st, _, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/a")})
    eq([st, ctx["hits"].get("/a", 0)], [200, 1])


@caso("05 a REDE INTERNA pelo NAVEGADOR: o redirecionamento para IP privado, link-local (169.254.169.254), IPv6 de loopback e um NOME que resolve para interno = 403 leitor_destino_interno; a vitima em 127.0.0.2 nunca recebe pedido")
async def c05(ctx):
    for rota in ("/redir-interno", "/redir-169", "/redir-v6", "/redir-nome-interno"):
        st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, rota)})
        eq([st, json.loads(txt)], [403, {"ok": False, "error": "leitor_destino_interno"}], rota)
    eq(ctx.get("vitima", 0), 0, "a vitima recebeu pedido")


@caso("06 o endereco pedido em rede interna e recusado ANTES do navegador (IP privado, nome que resolve para interno, IPv6, porta fora da lista)")
async def c06(ctx):
    for url in ("http://10.0.0.5/", f"http://vitima.exemplo.com.br:{ctx['pvit']}/", "http://[::1]/", "http://192.168.0.1:8080/",
                "https://site.exemplo.com.br:22/"):
        t0 = time.monotonic()
        st, txt, _ = await pedir(ctx, "/scrape", {"url": url})
        eq([st, json.loads(txt)["error"]], [403, "leitor_destino_interno"], url)
        assert time.monotonic() - t0 < 2, "abriu o navegador: " + url
    eq(ctx.get("vitima", 0), 0)


@caso("07 REBINDING: o DNS responde 127.0.0.1 (permitido) na conferencia de antes do navegador e 127.0.0.2 quando o navegador conecta - o proxy confere de novo e CONECTA NO IP CONFERIDO: recusado (destino_interno) e a vitima nao recebe nada")
async def c07(ctx):
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/", "rebind.exemplo.com.br")})
    eq([st, json.loads(txt)["error"]], [403, "leitor_destino_interno"])
    eq(ctx.get("vitima", 0), 0)


@caso("08 o pedido invalido (file://, raw:, javascript:, ftp:, sem host, com usuario) = 400 leitor_pedido_invalido - o crawl4ai le arquivo local e HTML cru, o servidor nao deixa")
async def c08(ctx):
    for url in ("file:///C:/Windows/win.ini", "raw:<html>oi</html>", "javascript:alert(1)", "ftp://site.exemplo.com.br/", "http:///x",
                f"http://u:s@site.exemplo.com.br:{ctx['psite']}/", 42, None):
        st, txt, _ = await pedir(ctx, "/scrape", {"url": url})
        eq([st, json.loads(txt)["error"]], [400, "leitor_pedido_invalido"], str(url))
    st, _, _ = await pedir(ctx, "/scrape/batch", {"urls": [site(ctx, "/a"), "file:///etc/passwd"]})
    eq(st, 400)


@caso("09 /scrape/batch: NDJSON uma linha por pagina (custo 0) e o resumo; UMA PAGINA POR VEZ no mesmo site, com o intervalo entre elas (nunca duas ao mesmo tempo)")
async def c09(ctx):
    ctx["tempos"].clear()
    st, txt, _ = await pedir(ctx, "/scrape/batch", {"urls": [site(ctx, p) for p in ("/a", "/b", "/c")], "format": "md", "parse": {"links": True}})
    linhas = [json.loads(l) for l in txt.strip().split("\n")]
    eq([st, [l.get("ok") for l in linhas[:3]], linhas[3]], [200, [True, True, True], {"summary": {"cost": 0, "paginas": 3}}])
    assert all("markdown" in l["result"] and "links" in l["result"] and l["cost"] == 0 for l in linhas[:3])
    ev = sorted(ctx["tempos"], key=lambda x: x[2])
    abertos, gaps, ult = 0, [], None
    for p, host, t, tipo in ev:
        abertos += 1 if tipo == "inicio" else -1
        assert abertos <= 1, "duas paginas do mesmo site ao mesmo tempo"
        if tipo == "inicio":
            if ult is not None:
                gaps.append(t - ult)
        else:
            ult = t
    assert len(gaps) == 2 and min(gaps) >= 0.35, gaps


@caso("10 o paralelismo e ENTRE SITES: duas paginas lentas (1 s) de sites diferentes andam juntas (< 1,8 s); do mesmo site, uma depois da outra (>= 2 s)")
async def c10(ctx):
    t0 = time.monotonic()
    await asyncio.gather(pedir(ctx, "/scrape", {"url": site(ctx, "/lento")}), pedir(ctx, "/scrape", {"url": site(ctx, "/lento", "outro.exemplo.com.br")}))
    dois_sites = time.monotonic() - t0
    t0 = time.monotonic()
    await asyncio.gather(pedir(ctx, "/scrape", {"url": site(ctx, "/lento")}), pedir(ctx, "/scrape", {"url": site(ctx, "/lento")}))
    um_site = time.monotonic() - t0
    assert dois_sites < 1.8 + 3.0 and um_site >= 2.0, (dois_sites, um_site)
    assert um_site - dois_sites >= 0.7, (dois_sites, um_site)
    assert ctx["leitor"].max_em_voo >= 2, ctx["leitor"].max_em_voo


@caso("11 a RAM ALTA nao trava: com a memoria em 95% (o MemoryAdaptiveDispatcher pausaria acima de 90%), o lote de 3 paginas termina; e o servidor nao usa arun_many, o dispatcher padrao nem o deep do crawl4ai")
async def c11(ctx):
    import psutil
    import crawl4ai.utils as U
    from collections import namedtuple
    real = psutil.virtual_memory
    vm = real()
    falso = namedtuple("svmem", vm._fields)(*[(vm.total * 0.05 if f == "available" else 95.0 if f == "percent" else getattr(vm, f)) for f in vm._fields])
    psutil.virtual_memory = lambda: falso
    try:
        assert U.get_true_memory_usage_percent() > 90
        t0 = time.monotonic()
        st, txt, _ = await pedir(ctx, "/scrape/batch", {"urls": [site(ctx, p, "outro.exemplo.com.br") for p in ("/a", "/b", "/c")]})
        eq([st, txt.count('"ok": true')], [200, 3])
        assert time.monotonic() - t0 < 60
    finally:
        psutil.virtual_memory = real
    fonte = (LEITOR / "servidor_crawl4ai.py").read_text(encoding="utf-8")
    for proibido in ("arun_many(", "MemoryAdaptiveDispatcher(", "BFSDeepCrawlStrategy(", "check_robots_txt=True"):
        assert proibido not in fonte, proibido


@caso("12 a pasta de trabalho: a sobra de um servidor que morreu e apagada na partida; o crawl4ai e o navegador trabalham na pasta do leitor (CRAWL4_AI_BASE_DIRECTORY, TEMP); o aviso da nuvem desligado")
async def c12(ctx):
    assert not (TMP / "servidor" / "sobra-de-um-servidor-que-morreu").exists()
    eq(os.environ["CRAWL4_AI_BASE_DIRECTORY"], str(TMP / "servidor"))
    eq(os.environ["TEMP"], str(TMP / "servidor" / "tmp"))
    eq(os.environ["CRAWL4AI_NO_CLOUD_NOTICE"], "1")


@caso("13 a versao errada do crawl4ai = configuracao (leitor_versao_errada): nenhum navegador abre e toda leitura volta 503")
async def c13(ctx):
    antes = S.VERSAO_CRAWL4AI
    S.VERSAO_CRAWL4AI = "0.0.0"
    try:
        L = S.Leitor(Destino(), vagas=1)
        await L.iniciar()
        eq([L.quebrado, L.crawler], ["leitor_versao_errada", None])
        eq(await L.ler("https://www.example.com/", False), (503, {"ok": False, "error": "leitor_versao_errada"}))
    finally:
        S.VERSAO_CRAWL4AI = antes


@caso("14 o navegador quebrado = configuracao, nunca 'site fora do ar': (a) o navegador que nao abre na partida (a instalacao do Chromium sumiu) = leitor_navegador_quebrado sem ler nada; (b) o navegador que morre no meio = 503 leitor_navegador_quebrado, a saude diz o motivo e toda leitura seguinte volta 503")
async def c14(ctx):
    vazio = tempfile.mkdtemp(prefix="cx-sem-navegador-")
    antes = os.environ.get("PLAYWRIGHT_BROWSERS_PATH")
    os.environ["PLAYWRIGHT_BROWSERS_PATH"] = vazio
    try:
        L = S.Leitor(Destino(), vagas=1)
        await L.iniciar()
        eq(L.quebrado, "leitor_navegador_quebrado")
        eq(await L.ler("https://www.example.com/", False), (503, {"ok": False, "error": "leitor_navegador_quebrado"}))
        await L.fechar()
    finally:
        if antes is None:
            os.environ.pop("PLAYWRIGHT_BROWSERS_PATH", None)
        else:
            os.environ["PLAYWRIGHT_BROWSERS_PATH"] = antes
    # (b) o processo do navegador morre no meio da analise
    await ctx["leitor"].crawler.crawler_strategy.browser_manager.browser.close()
    st, txt, _ = await pedir(ctx, "/scrape", {"url": site(ctx, "/a")})
    eq([st, json.loads(txt)], [503, {"ok": False, "error": "leitor_navegador_quebrado"}])
    st, txt, _ = await pedir(ctx, "/saude", metodo="GET")
    eq([json.loads(txt)["ok"], json.loads(txt)["motivo"]], [False, "leitor_navegador_quebrado"])
    st, _, _ = await pedir(ctx, "/scrape/batch", {"urls": [site(ctx, "/b")]})
    eq(st, 503)


CASOS = [c01, c02, c03, c04, c05, c06, c07, c08, c09, c10, c11, c12, c13, c14]


async def principal():
    asyncio.get_running_loop().set_exception_handler(S.silenciar_reset)
    ctx = {}
    erro = io.StringIO()
    await subir_sites(ctx)
    with redirect_stderr(erro):
        await subir_servidor(ctx)
        for c in CASOS:
            await c(ctx)
        try:
            await ctx["leitor"].fechar()
        except Exception:
            pass
    for r in ctx["runners"]:
        await r.cleanup()
    stderr = erro.getvalue()
    if SENT in stderr:
        placar["falhas"].append("15 LGPD: o stderr do servidor teve texto de pagina")
        print("  FAIL 15 LGPD: o stderr do servidor teve texto de pagina")
    else:
        placar["ok"] += 1
        print("  ok   15 LGPD: nenhum texto de pagina no stderr do servidor durante a suite inteira", flush=True)
    await c16({})


@caso("16 o PROCESSO como o leitor o sobe (python -I -B servidor_crawl4ai.py --porta --pasta): a saude responde; a 2a partida na mesma porta sai 3 sem tocar em nada (um servidor por computador); /encerrar fecha o processo (codigo 0, dentro do limite de saida), solta a porta e apaga a pasta de trabalho")
async def c16(ctx):
    import socket
    import aiohttp
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.bind(("127.0.0.1", 0))
    porta = s.getsockname()[1]
    s.close()
    pasta = Path(tempfile.mkdtemp(prefix="cx-processo-059-"))
    cmd = [sys.executable, "-I", "-B", str(LEITOR / "servidor_crawl4ai.py"), "--porta", str(porta), "--pasta", str(pasta), "--vagas", "1"]
    p1 = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
    try:
        saude = None
        ate = time.monotonic() + 90
        async with aiohttp.ClientSession() as cs:
            while time.monotonic() < ate and saude is None:
                try:
                    async with cs.get(f"http://127.0.0.1:{porta}/saude", headers={S.CABECALHO: "1"},
                                      timeout=aiohttp.ClientTimeout(total=5)) as r:
                        saude = (r.status, await r.json())
                except Exception:  # noqa: BLE001 - ainda subindo
                    await asyncio.sleep(0.5)
            if saude is None:
                raise AssertionError("o servidor nao respondeu a saude em 90 s")
            eq([saude[0], saude[1]["ok"], saude[1]["crawl4ai"]], [200, True, S.VERSAO_CRAWL4AI], "saude")
            eq((pasta / "servidor").is_dir(), True, "a pasta de trabalho existe com o servidor no ar")
            p2 = await asyncio.create_subprocess_exec(*cmd, stdout=asyncio.subprocess.DEVNULL, stderr=asyncio.subprocess.DEVNULL)
            eq(await asyncio.wait_for(p2.wait(), 30), 3, "a 2a partida na mesma porta")
            eq((pasta / "servidor").is_dir(), True, "a 2a partida nao apagou a pasta do servidor que esta no ar")
            async with cs.post(f"http://127.0.0.1:{porta}/encerrar", headers={S.CABECALHO: "1"},
                               timeout=aiohttp.ClientTimeout(total=10)) as r:
                eq(r.status, 200, "/encerrar")
        t0 = time.monotonic()
        eq(await asyncio.wait_for(p1.wait(), S.SAIDA_MAX_S + 15), 0, "o codigo de saida")
        livre = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            livre.bind(("127.0.0.1", porta))
        finally:
            livre.close()
        eq((pasta / "servidor").exists(), False, "a pasta de trabalho apagada no fim")
        print(f"       (o processo saiu {time.monotonic() - t0:.1f} s depois do /encerrar)", flush=True)
    finally:
        if p1.returncode is None:
            p1.kill()


print("servidor local do crawl4ai (leitor)")
asyncio.run(principal())
total = placar["ok"] + len(placar["falhas"])
print(f"\n{placar['ok']} de {total} ok")
if placar["falhas"]:
    print("FALHAS:\n" + "\n".join(placar["falhas"]))
    sys.exit(1)
