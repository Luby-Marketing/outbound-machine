"""Sonda do aprofundamento local: BFS ate 3 saltos (4 niveis com a home), max 20 paginas. So FORMA (LGPD)."""
import asyncio, json, sys, time, pathlib
sys.stdout.reconfigure(encoding="utf-8")
from crawl4ai import AsyncWebCrawler, BrowserConfig, CrawlerRunConfig, CacheMode
from crawl4ai.deep_crawling import BFSDeepCrawlStrategy
OUT = pathlib.Path(sys.argv[1]); OUT.mkdir(parents=True, exist_ok=True)
URL = sys.argv[2]
UA = "LubyOutboundSiteReader/0.1 (+https://luby.com.br)"
async def main():
    async with AsyncWebCrawler(config=BrowserConfig(headless=True, text_mode=True, verbose=False)) as cr:
        run = CrawlerRunConfig(user_agent=UA, cache_mode=CacheMode.BYPASS, page_timeout=20000, verbose=False,
                               semaphore_count=4, stream=True,
                               deep_crawl_strategy=BFSDeepCrawlStrategy(max_depth=3, max_pages=20, include_external=False))
        t0 = time.perf_counter(); n = ok = tot = 0; prof = {}; tempos = []
        async for p in await cr.arun(URL, config=run):
            d = (p.metadata or {}).get("depth", 0); prof[d] = prof.get(d, 0) + 1; n += 1
            ok += 1 if p.success else 0
            md = (p.markdown.raw_markdown if p.markdown else "") or ""; tot += len(md)
            (OUT / f"deep_{n:02d}.md").write_text(md, encoding="utf-8")
            tempos.append(round(time.perf_counter() - t0, 1))
        print(json.dumps({"url": URL, "paginas": n, "ok": ok, "por_nivel": prof, "seg_total": round(time.perf_counter() - t0, 1),
                          "chegadas_s": tempos, "md_chars_total": tot}, ensure_ascii=False))
asyncio.run(asyncio.wait_for(main(), 300))
