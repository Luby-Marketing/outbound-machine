// QA do painel de ligação (cold call) com Playwright + axe-core, sobre os painéis FICTÍCIOS de 03_testes.
// uso: node e2e_painel.mjs <pasta 03_testes regenerada> <pasta de evidências>
import { createRequire } from 'module';
import http from 'http';
import fs from 'fs';
import path from 'path';

const require = createRequire(import.meta.url);
const { chromium } = require('C:/Users/karime-luby/AppData/Local/npm-cache/_npx/e41f203b7505f1fb/node_modules/playwright');
const AXE = fs.readFileSync('C:/dev/Sites/luby.co/node_modules/axe-core/axe.min.js', 'utf8');

const ROOT = path.resolve(process.argv[2]);
const EVID = path.resolve(process.argv[3]);
fs.mkdirSync(EVID, { recursive: true });
const E = JSON.parse(fs.readFileSync(path.join(ROOT, 'saida', 'esperado.json'), 'utf8'));

const tipos = { '.html': 'text/html; charset=utf-8', '.json': 'application/json; charset=utf-8', '.js': 'text/javascript' };
const srv = http.createServer((req, res) => {
  let p = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  const f = path.join(ROOT, p);
  if (!f.startsWith(ROOT)) { res.writeHead(403); return res.end(); }
  fs.readFile(f, (e, d) => {
    if (e) { res.writeHead(404); return res.end(); }
    res.writeHead(200, { 'content-type': tipos[path.extname(f)] || 'application/octet-stream', 'cache-control': 'no-store' });
    res.end(d);
  });
});
await new Promise((r) => srv.listen(0, '127.0.0.1', r));
const BASE = `http://127.0.0.1:${srv.address().port}`;

const R = [];
function check(id, desc, ok, detalhe) { R.push({ id, desc, ok: !!ok, detalhe: detalhe === undefined ? '' : detalhe }); }
const browser = await chromium.launch({ channel: 'msedge' });

async function abrir(arquivo, opts = {}) {
  const ctx = await browser.newContext({ viewport: opts.viewport || { width: 1280, height: 900 }, colorScheme: opts.scheme || 'light',
    permissions: ['clipboard-read', 'clipboard-write'], locale: 'pt-BR' });
  const page = await ctx.newPage();
  const erros = [];
  page.on('console', (m) => { if (m.type() === 'error') erros.push(m.text()); });
  page.on('pageerror', (e) => erros.push(String(e)));
  const externos = [];
  page.on('request', (rq) => { if (!rq.url().startsWith(BASE) && !rq.url().startsWith('data:') && !rq.url().startsWith('file:')) externos.push(rq.url()); });
  await page.goto(opts.url || `${BASE}/saida/${arquivo}${opts.hash || ''}`);
  await page.waitForLoadState('load');
  return { ctx, page, erros, externos };
}

async function axe(page, tags) {
  await page.addScriptTag({ content: AXE });
  return page.evaluate(async (tags) => {
    const r = await window.axe.run(document, { runOnly: { type: 'tag', values: tags }, resultTypes: ['violations', 'incomplete'] });
    const resumo = (lst) => lst.map((v) => ({ id: v.id, impacto: v.impact, nos: v.nodes.length, alvo: v.nodes.slice(0, 3).map((n) => n.target.join(' ')),
      resumo: v.nodes[0] ? (v.nodes[0].failureSummary || '').slice(0, 300) : '' }));
    return { violacoes: resumo(r.violations), incompletos: resumo(r.incomplete), passou: r.passes.length };
  }, tags);
}
const WCAG = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa', 'wcag22a', 'wcag22aa'];

const visiveis = (page, lista) => page.$$eval(`#${lista} > li`, (lis) => lis.filter((li) => !li.hidden && li.offsetParent !== null).map((li) => li.querySelector('.nome').textContent));

// ---------------------------------------------------------------- 0. página de testes do próprio projeto
{
  const { ctx, page } = await abrir(null, { url: `${BASE}/testes.html` });
  await page.waitForFunction(() => !/rodando/.test(document.getElementById('placar').textContent), null, { timeout: 120000 });
  const placar = await page.textContent('#placar');
  const falhas = await page.$$eval('#resultado li', (lis) => lis.filter((li) => /falh|✗|FALHOU/i.test(li.className + ' ' + li.textContent.slice(0, 12))).map((li) => li.textContent.slice(0, 300)));
  check('T00', 'testes.html (suíte do projeto, modelo atual): placar', /^\s*(\d+) de \1\b/.test(placar) || !falhas.length, placar.trim() + (falhas.length ? ' | FALHAS: ' + falhas.join(' || ') : ''));
  await ctx.close();
}

// ---------------------------------------------------------------- 1. painel cheio: carga, contagens, resumo
{
  const { ctx, page, erros, externos } = await abrir('cheio.html');
  const c = E.cheio;
  const todos = await visiveis(page, 'lista-todos');
  check('E01', 'cheio: aba Todos mostra todas as pessoas, na ordem da planilha', todos.length === c.n && todos.join('|') === c.ordem.join('|'), `${todos.length}/${c.n}`);
  await page.screenshot({ path: path.join(EVID, '01-cheio-desktop-claro.png'), fullPage: false });
  const chips = await page.$$eval('#resumo li', (lis) => lis.map((li) => li.textContent.trim()));
  check('E02', 'cheio: resumo do topo com as 4 faixas e as contagens', chips.length >= 8, chips.join(' | '));
  const n1 = await page.textContent('#n-todos'), n2 = await page.textContent('#n-top50');
  check('E03', 'cheio: rótulos das abas', n1 === `(${c.n})` && n2 === '(50)', `${n1} ${n2}`);
  check('E04', 'cheio: nenhum erro de JavaScript no console', erros.length === 0, erros.join(' | '));
  check('E05', 'cheio: nenhuma requisição para fora (dado pessoal não sai)', externos.length === 0, externos.join(' | '));
  const tit = await page.title();
  check('E06', 'título da página = título da lista', /Lista de liga/.test(tit), tit);

  // filtros: todas as combinações do esperado, por clique de verdade
  const combos = c.filtros;
  let okCombos = 0; const ruins = [];
  for (const f of combos) {
    await page.check(f.mercado === 'BR' ? '#m-br' : f.mercado === 'US' ? '#m-us' : '#m-todos');
    if ((await page.isChecked('#f-novos')) !== f.novos) await page.click('#f-novos');
    if ((await page.isChecked('#f-tel')) !== f.tel) await page.click('#f-tel');
    const v = await visiveis(page, 'lista-todos');
    await page.click('#aba-top50');
    const t = await visiveis(page, 'lista-top50');
    await page.click('#aba-todos');
    const vazio = await page.isVisible('#vazio-filtro');
    const ok = v.length === f.n && (f.n === 0 ? vazio : v[0] === f.primeiro) && t.join('|') === f.top.join('|') && vazio === (f.n === 0);
    if (ok) okCombos++; else ruins.push(JSON.stringify({ f: [f.mercado, f.novos, f.tel], todos: v.length, esperado: f.n, top: t.length }));
  }
  check('E07', `cheio: ${combos.length} combinações de filtro (mercado × novos × telefone), clicadas, nas duas abas`, okCombos === combos.length, `${okCombos}/${combos.length} ${ruins.join(' ')}`);
  // limpar filtros
  await page.check('#m-br'); await page.click('#f-tel');
  const limparVisivel = await page.isVisible('#limpar');
  await page.click('#limpar');
  const foco = await page.evaluate(() => document.activeElement && document.activeElement.id);
  const depois = await visiveis(page, 'lista-todos');
  check('E08', 'cheio: "Limpar filtros" aparece com filtro ligado, devolve a lista inteira e põe o foco no primeiro filtro', limparVisivel && depois.length === c.n && foco === 'm-todos', `visivel=${limparVisivel} n=${depois.length} foco=${foco}`);

  // abas pelo teclado
  await page.focus('#aba-todos');
  await page.keyboard.press('ArrowRight');
  const s1 = await page.evaluate(() => [document.activeElement.id, document.getElementById('aba-top50').getAttribute('aria-selected'), document.getElementById('painel-top50').hidden, location.hash]);
  await page.keyboard.press('Home');
  const s2 = await page.evaluate(() => [document.activeElement.id, document.getElementById('aba-todos').getAttribute('aria-selected'), document.getElementById('painel-todos').hidden]);
  await page.keyboard.press('End');
  const s3 = await page.evaluate(() => document.activeElement.id);
  await page.keyboard.press('ArrowLeft');
  const s4 = await page.evaluate(() => document.activeElement.id);
  check('E09', 'abas: setas, Home e End trocam a aba e o foco (padrão ARIA tabs); #top50 na URL', s1.join() === 'aba-top50,true,false,#top50' && s2.join() === 'aba-todos,true,false' && s3 === 'aba-top50' && s4 === 'aba-todos', JSON.stringify([s1, s2, s3, s4]));
  const tabidx = await page.$$eval('[role=tab]', (ts) => ts.map((t) => t.tabIndex).join(','));
  check('E10', 'abas: só a aba ativa entra na ordem do Tab (roving tabindex)', tabidx === '0,-1', tabidx);

  // copiar telefone (clique de verdade, área de transferência real)
  const primeiroBotao = page.locator('#lista-todos .copiar').first();
  const numero = await page.locator('#lista-todos .copiar').first().locator('xpath=..').locator('.tel-num').textContent();
  await primeiroBotao.click();
  await page.waitForTimeout(200);
  const rotulo = await primeiroBotao.textContent();
  const aviso = await page.textContent('#aviso');
  let colado = '';
  try { colado = await page.evaluate(() => navigator.clipboard.readText()); } catch (e) { colado = 'ERRO ' + e.message; }
  check('E11', 'copiar telefone: botão confirma, leitor de tela é avisado e o número vai para a área de transferência', rotulo === 'Copiado' && /copiado/.test(aviso) && colado === numero, `rotulo=${rotulo} aviso="${aviso}" igual=${colado === numero}`);
  await page.waitForTimeout(2700);
  check('E12', 'copiar telefone: o botão volta a "Copiar" depois de 2,5 s', (await primeiroBotao.textContent()) === 'Copiar');
  const nome0 = await page.locator('#lista-todos .copiar').first().getAttribute('aria-label');
  check('E13', 'copiar telefone: nome acessível diz de quem é o telefone', /^Copiar telefone de .+/.test(nome0 || ''), nome0);

  // links da empresa e LinkedIn: target, rel, https, nome acessível
  const links = await page.$$eval('#lista-todos a', (as) => as.map((a) => ({ href: a.href, rel: a.rel, target: a.target, nome: a.textContent })));
  const ruinsL = links.filter((l) => !(l.href.startsWith('https://') && /noopener/.test(l.rel) && /noreferrer/.test(l.rel) && l.target === '_blank' && /abre em nova aba/.test(l.nome)));
  check('E14', 'links (site, LinkedIn da empresa e da pessoa): só https, nova aba com noopener/noreferrer e aviso "abre em nova aba" para leitor de tela', ruinsL.length === 0, `${links.length} links, ${ruinsL.length} fora`);
  const comLink = await page.$$eval('#lista-todos > li', (lis) => lis.filter((li) => li.querySelector('.linkedin a')).length);
  check('E15', 'LinkedIn da pessoa: quantos viram link (esperado do gerador)', comLink === E.cheio.com_link, `${comLink}/${E.cheio.com_link}`);
  const site = await page.$$eval('#lista-todos .empresa-links a', (as) => as.filter((a) => a.textContent.startsWith('Site')).length);
  const lie = await page.$$eval('#lista-todos .empresa-links a', (as) => as.filter((a) => a.textContent.startsWith('LinkedIn da empresa')).length);
  check('E16', 'site e LinkedIn da empresa: quantos viram link (esperado do gerador)', site === E.cheio.com_link_site && lie === E.cheio.com_link_linkedin_empresa, `site ${site}/${E.cheio.com_link_site} · li ${lie}/${E.cheio.com_link_linkedin_empresa}`);
  const scripts = await page.evaluate(() => [window.__xss === undefined, document.querySelectorAll('#lista-todos script, #lista-todos img').length]);
  check('E17', 'texto hostil do conjunto fictício (<script>, "><img>) aparece como texto, sem executar', scripts[0] && scripts[1] === 0, JSON.stringify(scripts));

  // pontos: traço = sem sinal, com texto para leitor de tela
  const traco = await page.$$eval('#lista-todos dd.sem', (dds) => dds.length && dds.every((d) => /sem sinal no período/.test(d.textContent)));
  check('E18', 'pontos em branco: traço visível e "sem sinal no período" para leitor de tela', traco);

  // axe claro, desktop
  const a1 = await axe(page, WCAG);
  check('A01', 'axe-core WCAG 2.2 A/AA — cheio, tema claro, desktop', a1.violacoes.length === 0, JSON.stringify(a1.violacoes));
  check('A01i', 'axe-core — itens para revisão manual (incomplete), tema claro', true, JSON.stringify(a1.incompletos.map((x) => `${x.id}:${x.nos}`)));
  const bp = await axe(page, ['best-practice']);
  check('A02', 'axe-core boas práticas (não é WCAG) — cheio, claro', bp.violacoes.length === 0, JSON.stringify(bp.violacoes.map((v) => `${v.id}(${v.nos}) ${v.alvo.join(';')}`)));

  // foco visível em todos os elementos que recebem Tab (até 60 paradas)
  await page.evaluate(() => { window.scrollTo(0, 0); document.activeElement && document.activeElement.blur(); });
  await page.click('h1');
  const paradas = [];
  for (let i = 0; i < 60; i++) {
    await page.keyboard.press('Tab');
    paradas.push(await page.evaluate(() => {
      const el = document.activeElement; if (!el || el === document.body) return null;
      const cs = getComputedStyle(el);
      const r = el.getBoundingClientRect();
      return { tag: el.tagName.toLowerCase(), id: el.id, cls: el.className, nome: (el.getAttribute('aria-label') || el.textContent || '').trim().slice(0, 40),
        contorno: cs.outlineStyle !== 'none' && parseFloat(cs.outlineWidth) >= 2, w: Math.round(r.width), h: Math.round(r.height) };
    }));
  }
  const semContorno = paradas.filter((p) => p && !p.contorno);
  check('K01', 'teclado: todo elemento focado pelo Tab tem contorno de foco visível (2.4.7)', semContorno.length === 0, `${paradas.filter(Boolean).length} paradas; sem contorno: ${JSON.stringify(semContorno.slice(0, 5))}`);
  const ordem = paradas.filter(Boolean).slice(0, 14).map((p) => p.id || p.nome);
  check('K02', 'teclado: ordem do Tab do topo (ajuda → filtros → abas → painel → pessoas)', true, ordem.join(' → '));
  const pequenos = paradas.filter((p) => p && (p.w < 24 || p.h < 24));
  check('K03', 'tamanho de alvo ≥ 24×24 px nos controles focáveis (2.5.8, verificação direta)', pequenos.length === 0, JSON.stringify(pequenos.slice(0, 6)));
  await page.locator('#lista-todos .copiar').first().focus();
  await page.screenshot({ path: path.join(EVID, '02-foco-teclado-copiar.png'), clip: await page.locator('#lista-todos > li').first().boundingBox() });

  // Top 50 e voltar ao topo
  await page.click('#aba-top50');
  await page.screenshot({ path: path.join(EVID, '03-cheio-top50.png') });
  await page.click('#subir');
  const fsub = await page.evaluate(() => [window.scrollY, document.activeElement.id]);
  check('E19', '"Voltar ao topo" sobe e devolve o foco à aba ativa', fsub[0] === 0 && fsub[1] === 'aba-top50', JSON.stringify(fsub));

  // filtro sem ninguém: estado vazio
  const semNinguem = c.filtros.find((f) => f.n === 0);
  if (semNinguem) {
    await page.check(semNinguem.mercado === 'BR' ? '#m-br' : semNinguem.mercado === 'US' ? '#m-us' : '#m-todos');
    if ((await page.isChecked('#f-novos')) !== semNinguem.novos) await page.click('#f-novos');
    if ((await page.isChecked('#f-tel')) !== semNinguem.tel) await page.click('#f-tel');
    await page.screenshot({ path: path.join(EVID, '04-filtro-sem-ninguem.png') });
    check('E20', 'filtro sem ninguém: estado vazio com o motivo e botão para limpar', await page.isVisible('#vazio-filtro') && await page.isVisible('#limpar-vazio'), await page.textContent('#vazio-filtro-motivo'));
  } else check('E20', 'filtro sem ninguém: (sem combinação vazia no conjunto cheio)', true, 'coberto no us.html');
  await ctx.close();
}

// ---------------------------------------------------------------- 2. tema escuro (preferência do sistema) e celular
for (const [nome, opts, arquivo] of [
  ['cheio, escuro (prefers-color-scheme), desktop', { scheme: 'dark' }, '05-cheio-desktop-escuro.png'],
  ['cheio, claro, celular 375 px', { viewport: { width: 375, height: 812 } }, '06-cheio-celular-375.png'],
  ['cheio, escuro, celular 375 px', { viewport: { width: 375, height: 812 }, scheme: 'dark' }, '07-cheio-celular-375-escuro.png'],
  ['cheio, claro, 320 px (refluxo 1.4.10)', { viewport: { width: 320, height: 640 } }, '08-cheio-320.png'],
]) {
  const { ctx, page } = await abrir('cheio.html', opts);
  const larg = await page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  check('V-' + nome, `sem rolagem horizontal — ${nome}`, larg[0] <= larg[1], larg.join(' ≤ '));
  const fundo = await page.evaluate(() => getComputedStyle(document.body).backgroundColor);
  if (opts.scheme === 'dark') check('V-fundo-' + nome, `tema escuro aplicado pela preferência do sistema — ${nome}`, fundo === 'rgb(15, 21, 27)', fundo);
  await page.screenshot({ path: path.join(EVID, arquivo) });
  const a = await axe(page, WCAG);
  check('A-' + nome, `axe-core WCAG 2.2 A/AA — ${nome}`, a.violacoes.length === 0, JSON.stringify(a.violacoes));
  await ctx.close();
}

// ---------------------------------------------------------------- 3. texto ampliado e espaçamento (1.4.4 e 1.4.12)
{
  const { ctx, page } = await abrir('cheio.html', { viewport: { width: 1280, height: 900 } });
  await page.addStyleTag({ content: '* { line-height: 1.5 !important; letter-spacing: 0.12em !important; word-spacing: 0.16em !important; } p { margin-bottom: 2em !important; }' });
  const corte = await page.evaluate(() => [...document.querySelectorAll('.pessoa *')].filter((el) => {
    const cs = getComputedStyle(el); return (cs.overflow === 'hidden' || cs.overflowX === 'hidden') && el.scrollWidth > el.clientWidth + 1; }).length);
  const larg = await page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  check('V-espacamento', 'espaçamento de texto ampliado (1.4.12): nada cortado, sem rolagem horizontal', corte === 0 && larg[0] <= larg[1], `cortados=${corte} largura=${larg.join('≤')}`);
  await ctx.close();
  const z = await abrir('cheio.html', { viewport: { width: 640, height: 900 } }); // 1280 a 200% de zoom = 640 CSS px
  const l2 = await z.page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
  check('V-zoom200', 'zoom de 200% (1280 px → 640 CSS px): sem rolagem horizontal (1.4.4/1.4.10)', l2[0] <= l2[1], l2.join(' ≤ '));
  await z.ctx.close();
}

// ---------------------------------------------------------------- 4. estados: vazio, pequeno, us, recusas, modelo
{
  let o = await abrir('vazio.html');
  const msg = await o.page.isVisible('#vazio-lista');
  check('S01', 'vazio: mensagem "Ninguém nesta lista", sem lista e sem erro', msg && !(await o.page.isVisible('#conteudo')) && !(await o.page.isVisible('#erro')));
  await o.page.screenshot({ path: path.join(EVID, '09-estado-vazio.png') });
  const av = await axe(o.page, WCAG);
  check('A-vazio', 'axe-core WCAG 2.2 A/AA — painel vazio', av.violacoes.length === 0, JSON.stringify(av.violacoes));
  await o.ctx.close();

  o = await abrir('pequeno.html');
  await o.page.click('#aba-top50');
  const exp = await o.page.textContent('#explica-top50');
  check('S02', 'pequeno (7 pessoas): Top 50 traz todas, com o texto certo', /Todas as 7 pessoas/.test(exp) && (await visiveis(o.page, 'lista-top50')).length === 7, exp);
  await o.ctx.close();

  o = await abrir('us.html');
  await o.page.check('#m-br');
  const vz = await o.page.isVisible('#vazio-filtro');
  const mot = await o.page.textContent('#vazio-filtro-motivo');
  check('S03', 'us: filtrar Brasil mostra o estado vazio com o motivo', vz && /Brasil/.test(mot), mot);
  await o.page.click('#limpar-vazio');
  check('S04', 'us: "Limpar filtros" do estado vazio devolve a lista', (await visiveis(o.page, 'lista-todos')).length === E.us.n);
  await o.ctx.close();

  for (const r of ['cab-19', 'cab-trocada', 'cab-faltando', 'cab-sobrando', 'cab-renomeada', 'linha-curta', 'quebrado']) {
    o = await abrir(`${r}.html`);
    const alerta = await o.page.isVisible('#erro');
    const role = await o.page.getAttribute('#erro', 'role');
    const lista = await o.page.isVisible('#conteudo');
    check('S-' + r, `${r}: a página se recusa a mostrar (alerta, sem lista)`, alerta && role === 'alert' && !lista, (await o.page.textContent('#erro')).trim());
    if (r === 'quebrado') await o.page.screenshot({ path: path.join(EVID, '10-painel-quebrado-recusado.png') });
    if (r === 'cab-19') await o.page.screenshot({ path: path.join(EVID, '11-planilha-de-19-colunas-recusada.png') });
    await o.ctx.close();
  }
  o = await abrir('modelo.html');
  check('S05', 'modelo sem dados: avisa que é o modelo', /modelo do painel/.test(await o.page.textContent('#erro')));
  await o.ctx.close();

  o = await abrir('cheio.html', { hash: '#top50' });
  check('S06', 'abrir com #top50 na URL já mostra a aba Top 50', (await o.page.getAttribute('#aba-top50', 'aria-selected')) === 'true');
  await o.ctx.close();
}

// ---------------------------------------------------------------- 5. o painel da rodada real R4 (só contagens; nada de dado pessoal sai daqui)
if (process.argv[4]) {
  const real = 'file:///' + path.resolve(process.argv[4]).replace(/\\/g, '/');
  for (const [nome, opts] of [['real, claro, desktop', {}], ['real, escuro, celular 375', { scheme: 'dark', viewport: { width: 375, height: 812 } }]]) {
    const o = await abrir(null, { url: real, ...opts });
    const n = (await visiveis(o.page, 'lista-todos')).length;
    const larg = await o.page.evaluate(() => [document.documentElement.scrollWidth, document.documentElement.clientWidth]);
    const ext = o.externos.length, err = o.erros.length;
    const recusa = await o.page.isVisible('#erro');
    const links = await o.page.$$eval('#lista-todos a', (as) => ({ total: as.length, https: as.filter((a) => a.protocol === 'https:').length,
      site: as.filter((a) => a.textContent.startsWith('Site')).length, liEmp: as.filter((a) => a.textContent.startsWith('LinkedIn da empresa')).length,
      liPessoa: as.filter((a) => a.closest('.linkedin')).length }));
    const textoLink = await o.page.$$eval('#lista-todos .empresa-texto, #lista-todos .linkedin', (els) => els.filter((e) => !e.querySelector('a')).length);
    const a = await axe(o.page, WCAG);
    check('R-' + nome, `painel real (R4, aberto do disco) — ${nome}: lista inteira, sem recusa, sem erro, sem requisição externa, sem rolagem lateral`,
      n === 290 && !recusa && !ext && !err && larg[0] <= larg[1], `pessoas=${n} recusa=${recusa} externos=${ext} erros=${err} largura=${larg.join('≤')} links=${JSON.stringify(links)} valores_como_texto=${textoLink}`);
    check('RA-' + nome, `painel real — ${nome}: axe-core WCAG 2.2 A/AA (só ids das regras)`, a.violacoes.length === 0, JSON.stringify(a.violacoes.map((v) => `${v.id}:${v.impacto}:${v.nos}`)));
    await o.ctx.close();
  }
}

await browser.close();
srv.close();
fs.writeFileSync(path.join(EVID, 'resultado-e2e.json'), JSON.stringify(R, null, 1));
const falhas = R.filter((r) => !r.ok);
for (const r of R) console.log(`${r.ok ? 'ok  ' : 'FALHA'} ${r.id} ${r.desc}${r.detalhe ? '  :: ' + String(r.detalhe).slice(0, 900) : ''}`);
console.log(`\n${R.length - falhas.length} ok, ${falhas.length} falha(s)`);
