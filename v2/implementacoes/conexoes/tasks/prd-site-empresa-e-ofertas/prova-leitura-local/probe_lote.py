"""Sonda do lote: a home com os links, depois ate 19 paginas internas por arun_many (como a escolha da edge faria).
So FORMA (LGPD)."""
import asyncio, json, sys, time, pathlib, re
from urllib.parse import urlparse
sys.stdout.reconfigure(encoding="utf-8")
from crawl4ai import AsyncWebCrawler, BrowserConfig, CrawlerRunConfig, CacheMode
from crawl4ai.async_dispatcher import SemaphoreDispatcher
from crawl4ai.markdown_generation_strategy import DefaultMarkdownGenerator
from crawl4ai.content_filter_strategy import PruningContentFilter
OUT = pathlib.Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
URL = sys.argv[2]
UA = "LubyOutboundSiteReader/0.1 (+https://luby.com.br)"
async def main():
    async with AsyncWebCrawler(config=BrowserConfig(headless=True, text_mode=False, verbose=False)) as cr:
        cfg = CrawlerRunConfig(user_agent=UA, cache_mode=CacheMode.BYPASS, page_timeout=20000, verbose=False, semaphore_count=4,
                               remove_overlay_elements=True,
                               markdown_generator=DefaultMarkdownGenerator(content_filter=PruningContentFilter(threshold=0.45, threshold_type='dynamic')))
        t0 = time.perf_counter()
        h = await cr.arun(URL, config=cfg)
        t_home = time.perf_counter() - t0
        host = urlparse(h.redirected_url or URL).netloc
        vistos, urls = set(), []
        for l in (h.links or {}).get("internal", []):
            u = (l.get("href") or "").split("#")[0]
            p = urlparse(u)
            if p.netloc != host or p.query or re.search(r"(blog|noticia|news|login|wp-|\.pdf$|\.jpg$|\.png$)", p.path, re.I):
                continue
            if p.path in ("", "/") or u in vistos:
                continue
            vistos.add(u); urls.append(u)
        urls = urls[:19]
        t1 = time.perf_counter()
        async def seq():
            out = []
            for u in urls:
                out.append(await cr.arun(u, config=cfg))
                await asyncio.sleep(float(sys.argv[3]) if len(sys.argv) > 3 else 1.5)
            return out
        rs = await asyncio.wait_for(seq(), 280)
        t_lote = time.perf_counter() - t1
        ok = [r for r in rs if r.success]
        tot = 0
        man = [{"url": h.redirected_url or URL, "arq": "lote_home.md", "nivel": 1}]
        (OUT / "lote_home.md").write_text(((h.markdown.fit_markdown or h.markdown.raw_markdown) if h.markdown else "") or "", encoding="utf-8")
        for i, r in enumerate(ok):
            md = ((r.markdown.fit_markdown or r.markdown.raw_markdown) if r.markdown else "") or ""; tot += len(md)
            (OUT / f"lote_{i:02d}.md").write_text(md, encoding="utf-8")
            man.append({"url": r.url, "arq": f"lote_{i:02d}.md", "nivel": 2})
        (OUT / "manifesto.json").write_text(json.dumps(man), encoding="utf-8")
        print(json.dumps({"home_ok": h.success, "home_status": h.status_code, "home_seg": round(t_home, 1), "links_internos": len((h.links or {}).get("internal", [])),
                          "pedidas": len(urls), "ok": len(ok), "falhas": [ (r.status_code, (r.error_message or "")[:60]) for r in rs if not r.success ][:5],
                          "lote_seg": round(t_lote, 1), "md_chars_total": tot}, ensure_ascii=False))
asyncio.run(main())
