import { createRequire } from 'module'; import path from 'path'; import { pathToFileURL } from 'url';
const require = createRequire(import.meta.url);
const { chromium } = require('C:/Users/karime-luby/AppData/Local/npm-cache/_npx/e41f203b7505f1fb/node_modules/playwright');
const [arq, evid] = process.argv.slice(2);
const b = await chromium.launch({ channel: 'msedge' });
for (const [w, h, nome] of [[1280, 900, 'desktop'], [375, 812, 'celular']]) {
  const p = await (await b.newContext({ viewport: { width: w, height: h } })).newPage();
  await p.goto(pathToFileURL(path.resolve(arq)).href);
  await p.addStyleTag({ content: '* { line-height: 1.5 !important; letter-spacing: 0.12em !important; word-spacing: 0.16em !important; } p { margin-bottom: 2em !important; }' });
  const r = await p.evaluate(() => {
    const els = [...document.querySelectorAll('.pagina *')].filter((el) => !el.closest('.sr') && el.offsetParent !== null);
    const cortado = els.filter((el) => { const cs = getComputedStyle(el); return /hidden|clip/.test(cs.overflow + cs.overflowX + cs.overflowY) && (el.scrollWidth > el.clientWidth + 1 || el.scrollHeight > el.clientHeight + 1); });
    // transbordo visível: filho que passa da borda da célula da grade da pessoa
    const transb = [];
    document.querySelectorAll('.pessoa').forEach((li) => { const lr = li.getBoundingClientRect(); li.querySelectorAll('*').forEach((el) => { if (el.closest('.sr')) return; const r = el.getBoundingClientRect(); if (r.width && (r.right > lr.right + 1 || r.left < lr.left - 1)) transb.push(el.className || el.tagName); }); });
    const faixas = [...document.querySelectorAll('.pessoa .z-faixa')].filter((z) => z.scrollWidth > z.clientWidth + 1).length;
    return { cortado: cortado.length, exemplos: cortado.slice(0, 5).map((e) => e.className || e.tagName), transbordo: transb.length, exTransb: [...new Set(transb)].slice(0, 6), zonaFaixaTransborda: faixas,
      larg: [document.documentElement.scrollWidth, document.documentElement.clientWidth] };
  });
  console.log(nome, JSON.stringify(r));
  if (evid) await p.screenshot({ path: path.join(evid, `12-espacamento-de-texto-${nome}.png`) });
}
await b.close();
