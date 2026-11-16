# Prova da leitura local (26/10/2026) — os scripts, como registro

Os scripts da prova descrita em [`../revisao-leitura-local.md`](../revisao-leitura-local.md) §3. **Imprimem só forma** (tempo,
tamanho, contagem, os códigos da decisão) — nunca texto de página (LGPD). O Markdown que eles gravaram foi apagado no fim
da prova. Caminhos absolutos da máquina da dona (Windows): crawl4ai em `C:\dev\crawl4ai\{repo,venv}` (tag v0.9.5),
`claude.exe` em `C:/Users/karime-luby/.local/bin/`.

| Arquivo | O que provou |
|---|---|
| `probe_crawl.py` | 3 homes (Luby, Pipefy, Softplan) pelo `AsyncWebCrawler` — ~1 min no total, em série |
| `probe_deep.py` | a `BFSDeepCrawlStrategy` do crawl4ai — **travou** (o `MemoryAdaptiveDispatcher` pausa com RAM > 90%) |
| `probe_lote.py` | home + até 19 páginas internas: com `SemaphoreDispatcher` (Luby 1,6 s + 6,2 s); 4 simultâneas no mesmo site → **429** (Pipefy); uma por vez com 1,5 s (Softplan 19/19 em 46 s); `PruningContentFilter` → `fit_markdown` (o texto sem o menu) |
| `probe_llm.mjs` | a decisão da home pelo `claude -p` com o prompt `ob_cx_site_home_v2` (md5 conferido), o `DECISAO_SCHEMA` e a conferência `montarDecisao`/`decisaoErro` **da própria edge** (carregada como no harness da `043`) |
| `probe_deep_llm.mjs` | o resumo do aprofundamento pelo `claude -p` (Sonnet) com o prompt `ob_cx_site_deep_v1`, o esquema de `corpoDeep` e `montarResumo` |
| `ofertas.json`, `sinais.json` | as 3 ofertas ativas do catálogo em 26/10 (dado público da Luby), entrada das sondas |
