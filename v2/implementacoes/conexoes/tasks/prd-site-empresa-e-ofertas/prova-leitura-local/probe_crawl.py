"""Sonda de viabilidade do crawl4ai local (v0.9.5).

Mede so FORMA (tempo, status, tamanho do Markdown, contagem de links/paginas) -
nunca imprime texto de pagina (LGPD). O Markdown vai para a pasta de saida
(scratchpad, temporaria) para a sonda do LLM ler depois.
"""
import asyncio, json, sys, time, hashlib, pathlib

sys.stdout.reconfigure(encoding="utf-8")
OUT = pathlib.Path(sys.argv[1])
OUT.mkdir(parents=True, exist_ok=True)

from crawl4ai import AsyncWebCrawler, BrowserConfig, CrawlerRunConfig, CacheMode
from crawl4ai.deep_crawling import BFSDeepCrawlStrategy

HOMES = ["https://luby.com.br/", "https://www.pipefy.com/", "https://www.softplan.com.br/"]
DEEP = "https://luby.com.br/"
UA = "LubyOutboundSiteReader/0.1 (+https://luby.com.br)"


def slug(u):
    return hashlib.md5(u.encode()).hexdigest()[:8]


async def main():
    browser = BrowserConfig(headless=True, text_mode=True, verbose=False)
    res = {"homes": [], "deep": None}
    async with AsyncWebCrawler(config=browser) as crawler:
        run = CrawlerRunConfig(check_robots_txt=True, user_agent=UA, cache_mode=CacheMode.BYPASS,
                               page_timeout=30000, verbose=False)
        for u in HOMES:
            t0 = time.perf_counter()
            r = await crawler.arun(u, config=run)
            dt = time.perf_counter() - t0
            md = (r.markdown.raw_markdown if r.markdown else "") or ""
            links = r.links or {}
            (OUT / f"home_{slug(u)}.md").write_text(md, encoding="utf-8")
            res["homes"].append({
                "url": u, "ok": r.success, "status": r.status_code, "seg": round(dt, 1),
                "url_final": r.redirected_url or r.url, "md_chars": len(md),
                "links_internos": len(links.get("internal", [])), "links_externos": len(links.get("external", [])),
                "erro": (r.error_message or "")[:160] if not r.success else None,
            })
        deep_run = CrawlerRunConfig(
            check_robots_txt=True, user_agent=UA, cache_mode=CacheMode.BYPASS, page_timeout=30000, verbose=False,
            deep_crawl_strategy=BFSDeepCrawlStrategy(max_depth=3, max_pages=20, include_external=False),
        )
        t0 = time.perf_counter()
        pages = await crawler.arun(DEEP, config=deep_run)
        dt = time.perf_counter() - t0
        pages = pages if isinstance(pages, list) else [pages]
        prof = {}
        tot = 0
        for i, p in enumerate(pages):
            d = (p.metadata or {}).get("depth", 0)
            prof[d] = prof.get(d, 0) + 1
            md = (p.markdown.raw_markdown if p.markdown else "") or ""
            tot += len(md)
            (OUT / f"deep_{i:02d}.md").write_text(md, encoding="utf-8")
        res["deep"] = {"url": DEEP, "paginas": len(pages), "ok": sum(1 for p in pages if p.success),
                       "por_nivel": prof, "seg": round(dt, 1), "md_chars_total": tot}
    print(json.dumps(res, ensure_ascii=False, indent=1))


asyncio.run(main())
