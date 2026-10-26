// ob-cx-probe-site — SONDA TEMPORARIA da premissa (RF-25/26 de prd-site-empresa-e-ofertas, 20/10/2026).
// Le o site de uma empresa pelo crawl4ai Cloud e decide pela home com dois modelos do OpenRouter, para comparar.
// NAO grava nada no banco. O texto das paginas NAO sai na resposta: so metricas, decisoes e trechos curtos de evidencia,
// e a conferencia de que cada trecho citado existe na pagina e feita AQUI (meta S5), sem devolver a pagina.
// verify_jwt=false; fecha em x-li-secret ANTES de ler o corpo. Apagar pelo painel quando a sonda acabar.
//
// Acoes: balance | scrape_shape {url} | site_check {url} | site_status {job_id} | decide {url, cadastro} |
//        deep {url, links[], cadastro} | luby {urls[]}

const C4 = "https://api.crawl4ai.com";
const OR = "https://openrouter.ai/api/v1/chat/completions";
const JEV = "typesafe/jev-router";
const HAIKU = "anthropic/claude-haiku-5.5";
const SONNET = "anthropic/claude-sonnet-5.5";

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
const norm = (s: string) => s.toLowerCase().normalize("NFKC").replace(/\s+/g, " ").replace(/[*_`>#|]/g, "").trim();

// ---------------------------------------------------------------- crawl4ai
async function c4(path: string, key: string, init: RequestInit = {}, timeoutMs = 110000) {
  const t0 = Date.now();
  try {
    const r = await fetch(C4 + path, {
      ...init,
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json", ...(init.headers ?? {}) },
      signal: AbortSignal.timeout(timeoutMs),
    });
    const text = await r.text();
    let body: any = null;
    try { body = JSON.parse(text); } catch { body = null; }
    return {
      http: r.status, ms: Date.now() - t0, body, text,
      cost: r.headers.get("x-c4-cost"), balance: r.headers.get("x-c4-balance"),
      allowance_left: r.headers.get("x-c4-allowance-left"),
    };
  } catch (e) {
    return { http: 0, ms: Date.now() - t0, body: null, text: "", erro: String(e), cost: null, balance: null, allowance_left: null };
  }
}

// forma de um valor (chaves, tipos, tamanhos) — nunca o conteudo
function forma(v: any, prof = 0): any {
  if (v === null || v === undefined) return null;
  if (Array.isArray(v)) return { tipo: "array", n: v.length, item: v.length ? forma(v[0], prof + 1) : null };
  if (typeof v === "object") {
    if (prof > 2) return "object";
    const o: Record<string, unknown> = {};
    for (const [k, x] of Object.entries(v)) o[k] = forma(x, prof + 1);
    return o;
  }
  if (typeof v === "string") return `string(${v.length})`;
  return typeof v;
}

// ---------------------------------------------------------------- robots.txt (regras do grupo "*")
// v2 (sonda): curinga e curinga, "$" ancora o fim, a regra mais longa vence (empate: Allow), User-agent seguidos formam
// um grupo so. A v1 cortava o curinga e "/*?utm_*" virava "/", bloqueando o site inteiro (Pipefy, Vincit, VW).
type Regra = { allow: boolean; p: string };
async function robots(origin: string) {
  try {
    const r = await fetch(origin + "/robots.txt", { signal: AbortSignal.timeout(10000), redirect: "follow" });
    if (!r.ok) return { existe: false, http: r.status, regras: [] as Regra[] };
    const txt = await r.text();
    const regras: Regra[] = [];
    let agentes: string[] = [];
    let emRegras = false;
    for (const raw of txt.split(/\r?\n/)) {
      const l = raw.replace(/#.*/, "").trim();
      const m = l.match(/^([A-Za-z-]+)\s*:\s*(.*)$/);
      if (!m) continue;
      const k = m[1].toLowerCase(), val = m[2].trim();
      if (k === "user-agent") {
        if (emRegras) { agentes = []; emRegras = false; }
        agentes.push(val.toLowerCase());
      } else if (k === "allow" || k === "disallow") {
        emRegras = true;
        if (agentes.includes("*") && val) regras.push({ allow: k === "allow", p: val });
      }
    }
    return { existe: true, http: r.status, regras };
  } catch (e) {
    return { existe: false, http: 0, regras: [] as Regra[], erro: String(e).slice(0, 120) };
  }
}
const esc = (x: string) => x.replace(/[.+?^${}()|[\]\\]/g, "\\$&");
function permitido(caminho: string, regras: Regra[]): boolean {
  let melhor: Regra | null = null;
  for (const r of regras) {
    let p = r.p;
    const fim = p.endsWith("$");
    if (fim) p = p.slice(0, -1);
    const re = new RegExp("^" + p.split("*").map(esc).join(".*") + (fim ? "$" : ""));
    if (!re.test(caminho)) continue;
    if (!melhor || r.p.length > melhor.p.length || (r.p.length === melhor.p.length && r.allow)) melhor = r;
  }
  return !melhor || melhor.allow;
}
const caminhoDe = (u: string) => { const x = new URL(u); return (x.pathname || "/") + x.search; };

// destino final do link do cadastro (Linktree, rastreio, encurtador)
async function destino(url: string) {
  try {
    const r = await fetch(url, { redirect: "follow", signal: AbortSignal.timeout(15000), headers: { "User-Agent": "Mozilla/5.0" } });
    try { await r.body?.cancel(); } catch { /* corpo nao interessa */ }
    return { final: r.url, http: r.status };
  } catch (e) {
    return { final: null, http: 0, erro: String(e).slice(0, 120) };
  }
}

// ---------------------------------------------------------------- OpenRouter
async function llm(model: string, prompt: string, schemaName: string, schema: unknown, maxTokens: number) {
  const key = Deno.env.get("OPENROUTER_API_KEY");
  if (!key) return { ok: false, motivo: "secret_ausente:OPENROUTER_API_KEY" };
  const body: Record<string, unknown> = {
    model, max_tokens: maxTokens, usage: { include: true },
    messages: [{ role: "user", content: prompt }],
    response_format: { type: "json_schema", json_schema: { name: schemaName, strict: true, schema } },
  };
  if (model === HAIKU || model === SONNET) body.reasoning = { effort: "low" };
  const t0 = Date.now();
  try {
    const r = await fetch(OR, {
      method: "POST", body: JSON.stringify(body), signal: AbortSignal.timeout(90000),
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    });
    const d: any = await r.json().catch(() => null);
    const content = d?.choices?.[0]?.message?.content ?? "";
    let parsed: any = null;
    try { parsed = JSON.parse(String(content).replace(/```json|```/g, "").trim()); } catch { parsed = null; }
    return {
      ok: r.ok && parsed !== null, http: r.status, ms: Date.now() - t0,
      modelo_pedido: model, modelo_usado: d?.model ?? null, provedor: d?.provider ?? null,
      custo_usd: d?.usage?.cost ?? null, tokens_in: d?.usage?.prompt_tokens ?? null, tokens_out: d?.usage?.completion_tokens ?? null,
      finish: d?.choices?.[0]?.finish_reason ?? null,
      erro: r.ok ? (parsed === null ? `json_invalido(${String(content).length})` : null) : String(d?.error?.message ?? "").slice(0, 300),
      dados: parsed,
    };
  } catch (e) {
    return { ok: false, http: 0, ms: Date.now() - t0, modelo_pedido: model, erro: String(e).slice(0, 200), dados: null };
  }
}

// confere cada evidencia contra o texto da pagina (sem devolver o texto)
function conferir(dados: any, paginas: Record<string, string>) {
  const ev: any[] = Array.isArray(dados?.evidencias) ? dados.evidencias : [];
  const todas = Object.values(paginas).map(norm).join("\n");
  const res = ev.map((e) => {
    const t = norm(String(e?.trecho ?? ""));
    const alvo = e?.url && paginas[e.url] !== undefined ? norm(paginas[e.url]) : todas;
    return { campo: e?.campo ?? null, achado: t.length >= 8 && alvo.includes(t) };
  });
  return { total: res.length, achados: res.filter((x) => x.achado).length, nao_achados: res.filter((x) => !x.achado).map((x) => x.campo) };
}

// ---------------------------------------------------------------- prompts e esquemas
const SETORES = ["servicos_financeiros", "seguros", "saude", "automotivo", "agronegocio", "energia_utilities", "governo",
  "logistica", "telecomunicacoes", "varejo", "industria", "educacao", "software_produto", "servicos_de_ti", "consultoria",
  "outro"];

const LUBY = `A LUBY: empresa de tecnologia com operação no Brasil e nos EUA. Vende três ofertas:
(1) modernizacao-de-legado — moderniza sistemas antigos e críticos sem tirá-los do ar;
(2) agentes-de-ia — agentes de IA que automatizam processos do negócio;
(3) staff-augmentation — desenvolvedores e times alocados dentro do time de tecnologia do cliente.`;

const DEFS = `DEFINIÇÕES (valem sem exceção):
- concorrente: empresa que VENDE o mesmo que a Luby — desenvolvimento de software sob demanda, outsourcing de TI, staff augmentation, consultoria de TI, fábrica de software. Empresa de PRODUTO de software (SaaS, fintech, healthtech) NÃO é concorrente.
- potencial_cliente: empresa estabelecida que depende de software ou sistemas no negócio e poderia contratar ao menos uma das três ofertas. Concorrente nunca é potencial cliente.
- bom_alvo: potencial cliente com sinais claros de encaixe (setor, porte, operação, tecnologia). É geral, não por oferta.
- sinais_legado: só o que a página MOSTRA (ex.: "desde 1985", sistema ou core próprio, mainframe, ERP antigo, portal antigo). Lista vazia se não houver.
- falta de informação é "nao_da_para_saber" ou lista vazia — nunca palpite. A ausência de um sinal não é motivo de "não".`;

const DECISAO_SCHEMA = {
  type: "object", additionalProperties: false,
  required: ["situacao_leitura", "setor", "vende", "publico", "potencial_cliente", "concorrente", "setor_regulado", "ti_propria",
    "sinais_legado", "paises", "idioma_site", "bom_alvo", "motivo", "confianca", "evidencias"],
  properties: {
    situacao_leitura: { type: "string", enum: ["lido", "sem_conteudo", "so_login", "nao_e_o_site_da_empresa"] },
    setor: { type: "string", enum: SETORES },
    vende: { type: "string", enum: ["produto_proprio", "servico", "ambos", "nao_da_para_saber"] },
    publico: { type: "string", enum: ["empresas", "consumidor", "ambos", "nao_da_para_saber"] },
    potencial_cliente: { type: "boolean" },
    concorrente: { type: "boolean" },
    setor_regulado: { type: "boolean" },
    ti_propria: { type: "string", enum: ["sim", "nao", "nao_da_para_saber"] },
    sinais_legado: { type: "array", items: { type: "string" } },
    paises: { type: "array", items: { type: "string" } },
    idioma_site: { type: "string" },
    bom_alvo: { type: "boolean" },
    motivo: { type: "string" },
    confianca: { type: "string", enum: ["alta", "media", "baixa"] },
    evidencias: {
      type: "array",
      items: { type: "object", additionalProperties: false, required: ["campo", "trecho"],
        properties: { campo: { type: "string" }, trecho: { type: "string" } } },
    },
  },
};

function promptDecisao(cadastro: unknown, pagina: string) {
  return `Você decide, só pela página inicial do site de uma empresa, se ela é potencial cliente da Luby. Responda nos campos fixos do JSON.

${LUBY}

${DEFS}

REGRAS:
- só afirme o que está na PÁGINA ou no CADASTRO; não deduza;
- "situacao_leitura" = "nao_e_o_site_da_empresa" quando a página é de outra coisa (vagas, Linktree, rede social, outra empresa); "so_login" quando só há login; "sem_conteudo" quando quase não há texto;
- "motivo": uma frase em português, até 200 caracteres;
- "evidencias": para cada campo que você afirmar, um trecho COPIADO da página, palavra por palavra, de 8 a 200 caracteres;
- "confianca" = "baixa" quando a página diz pouco.

CADASTRO DA EMPRESA (LinkedIn): ${JSON.stringify(cadastro)}

PÁGINA (Markdown da página inicial, pode estar cortada):
<<<
${pagina}
>>>`;
}

const RESUMO_SCHEMA = {
  type: "object", additionalProperties: false, required: ["resumo", "ofertas", "ganchos"],
  properties: {
    resumo: { type: "string" },
    ofertas: {
      type: "array",
      items: { type: "object", additionalProperties: false, required: ["oferta_id", "aderencia", "motivo", "evidencias"],
        properties: {
          oferta_id: { type: "string", enum: ["modernizacao-de-legado", "agentes-de-ia", "staff-augmentation"] },
          aderencia: { type: "string", enum: ["alta", "media", "baixa", "nenhuma"] },
          motivo: { type: "string" },
          evidencias: { type: "array", items: { type: "object", additionalProperties: false, required: ["trecho", "url"],
            properties: { trecho: { type: "string" }, url: { type: "string" } } } },
        } },
    },
    ganchos: { type: "array", items: { type: "object", additionalProperties: false, required: ["fato", "trecho", "url"],
      properties: { fato: { type: "string" }, trecho: { type: "string" }, url: { type: "string" } } } },
  },
};

function promptResumo(cadastro: unknown, paginas: Record<string, string>) {
  const corpo = Object.entries(paginas).map(([u, m]) => `### URL: ${u}\n${m}`).join("\n\n");
  return `Você resume uma empresa a partir de páginas do site dela, para a Luby decidir o que oferecer e escrever uma mensagem.

${LUBY}

${DEFS}

DEVOLVA:
- "resumo": o que a empresa faz, para quem, onde atua e o porte aparente, em até 600 caracteres, só com o que as páginas dizem;
- "ofertas": uma linha para CADA uma das três ofertas, com aderência, motivo (uma frase) e evidências (trecho COPIADO da página + a URL dela);
- "ganchos": de 2 a 5 fatos verificáveis da empresa que uma mensagem poderia citar (lançamento, mercado, clientes, números, tecnologia), cada um com o trecho COPIADO e a URL.
Não afirme nada que não esteja nas páginas. Trechos de 8 a 200 caracteres, palavra por palavra.

CADASTRO (LinkedIn): ${JSON.stringify(cadastro)}

PÁGINAS:
${corpo}`;
}

const OFERTA_SCHEMA = {
  type: "object", additionalProperties: false, required: ["ofertas"],
  properties: {
    ofertas: { type: "array", items: { type: "object", additionalProperties: false,
      required: ["oferta_id", "o_que_resolve", "setores", "porte_minimo", "cargos_decidem", "cargos_influenciam", "sinais",
        "contraindicacoes", "mercados", "a_preencher", "evidencias"],
      properties: {
        oferta_id: { type: "string", enum: ["modernizacao-de-legado", "agentes-de-ia", "staff-augmentation"] },
        o_que_resolve: { type: "string" },
        setores: { type: "array", items: { type: "string", enum: SETORES } },
        porte_minimo: { type: "string" },
        cargos_decidem: { type: "array", items: { type: "string" } },
        cargos_influenciam: { type: "array", items: { type: "string" } },
        sinais: { type: "array", items: { type: "object", additionalProperties: false, required: ["texto", "onde", "peso"],
          properties: { texto: { type: "string" }, onde: { type: "string", enum: ["perfil", "empresa", "site"] },
            peso: { type: "string", enum: ["forte", "medio"] } } } },
        contraindicacoes: { type: "array", items: { type: "string" } },
        mercados: { type: "array", items: { type: "string" } },
        a_preencher: { type: "array", items: { type: "string" } },
        evidencias: { type: "array", items: { type: "object", additionalProperties: false, required: ["campo", "trecho", "url"],
          properties: { campo: { type: "string" }, trecho: { type: "string" }, url: { type: "string" } } } },
      } } },
  },
};

function promptLuby(paginas: Record<string, string>) {
  const corpo = Object.entries(paginas).map(([u, m]) => `### URL: ${u}\n${m}`).join("\n\n");
  return `Você estrutura o catálogo de ofertas da Luby a partir do site da própria Luby. Para CADA oferta
(modernizacao-de-legado, agentes-de-ia, staff-augmentation), proponha os campos, usando SÓ o que as páginas dizem.

REGRAS:
- "setores": da lista fechada do esquema; "porte_minimo": texto curto (ex.: "200+ funcionários") ou "" se o site não diz;
- "sinais": o que indica que uma empresa ou pessoa tem a ver com a oferta, com ONDE aparece (perfil da pessoa, cadastro da empresa ou site da empresa) e PESO (forte ou médio);
- "contraindicacoes": cada uma escrita como algo QUE SE VÊ numa empresa (ex.: "a empresa vende desenvolvimento de software sob demanda"), NUNCA como ausência de algo;
- "a_preencher": os campos que o site NÃO diz — não invente para preencher;
- "evidencias": para cada campo preenchido, um trecho COPIADO da página (8 a 200 caracteres) e a URL.

PÁGINAS DO SITE DA LUBY:
${corpo}`;
}

// ---------------------------------------------------------------- leitura de paginas
async function lerPagina(key: string, url: string, comLinks: boolean) {
  const r = await c4("/scrape", key, { method: "POST", body: JSON.stringify({ url, format: "md", ...(comLinks ? { parse: { links: true } } : {}) }) });
  const b = r.body ?? {};
  return {
    http: r.http, ms: r.ms, custo: r.cost ? Number(r.cost) : null, saldo: r.balance, erro_c4: b?.error ?? (r as any).erro ?? null,
    motivo_c4: b?.reason ?? b?.message ?? null, engine: b?.engine ?? null, exit: b?.exit ?? null,
    md: typeof b?.markdown === "string" ? b.markdown : "", links: b?.links ?? b?.parse?.links ?? null, url_final: b?.url ?? null,
    corpo_forma: forma(b),
  };
}

function linksInternos(raw: any, origin: string): string[] {
  const out = new Set<string>();
  const add = (u: unknown) => {
    const s = typeof u === "string" ? u : (u as any)?.href ?? (u as any)?.url ?? null;
    if (!s) return;
    try { const x = new URL(s, origin); if (x.origin === origin) out.add(x.origin + x.pathname); } catch { /* ignora */ }
  };
  if (Array.isArray(raw)) raw.forEach(add);
  else if (raw && typeof raw === "object") for (const v of Object.values(raw)) if (Array.isArray(v)) v.forEach(add);
  return [...out];
}

// ---------------------------------------------------------------- servidor
Deno.serve(async (req: Request) => {
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return j({ ok: false, motivo: "secret_ausente:LI_PUSH_SECRET" }, 500);
  if (req.headers.get("x-li-secret") !== secret) return j({ ok: false, motivo: "nao_autorizado" }, 401);
  const key = Deno.env.get("CRAWL4AI_API_KEY");
  if (!key) return j({ ok: false, motivo: "secret_ausente:CRAWL4AI_API_KEY" }, 500);
  const body: any = await req.json().catch(() => ({}));
  const action = String(body.action ?? "");

  if (action === "balance") {
    const r = await c4("/v1/billing/balance", key, { method: "GET" }, 20000);
    return j({ ok: r.http === 200, http: r.http, body: r.body });
  }

  if (action === "scrape_shape") {
    const p = await lerPagina(key, String(body.url), true);
    return j({ ok: p.http === 200, http: p.http, ms: p.ms, custo: p.custo, saldo: p.saldo, engine: p.engine, exit: p.exit,
      md_len: p.md.length, links_forma: forma(p.links), resposta_forma: p.corpo_forma, erro_c4: p.erro_c4, motivo_c4: p.motivo_c4,
      links_internos: linksInternos(p.links, new URL(String(body.url)).origin).slice(0, 60) });
  }

  if (action === "site_check") {
    const r = await c4("/site", key, { method: "POST", body: JSON.stringify({ url: String(body.url), depth: 1, max_pages: 3, content: "none" }) }, 30000);
    return j({ http: r.http, custo: r.cost, body: r.body });
  }
  if (action === "site_status") {
    const s = await c4(`/site/jobs/${encodeURIComponent(String(body.job_id))}`, key, { method: "GET" }, 20000);
    const res = await c4(`/site/jobs/${encodeURIComponent(String(body.job_id))}/results`, key, { method: "GET" }, 20000);
    const linhas = String(res.text ?? "").split("\n").filter(Boolean).map((l) => { try { const o = JSON.parse(l); return { url: o.url, level: o.level, status: o.status, links: o.links }; } catch { return null; } });
    return j({ status_http: s.http, status: s.body, linhas });
  }

  if (action === "decide") {
    const url = String(body.url);
    const t0 = Date.now();
    const dest = await destino(url);
    const alvo = dest.final ?? url;
    let origin = "";
    try { origin = new URL(alvo).origin; } catch { return j({ ok: false, motivo: "url_invalida", url }); }
    const rb = await robots(origin);
    if (rb.existe && !permitido(caminhoDe(alvo), rb.regras)) {
      return j({ ok: true, url, destino: dest, robots: { ...rb, regras: rb.regras.length }, bloqueado_robots: true, ms: Date.now() - t0 });
    }
    const p = await lerPagina(key, alvo, true);
    const scrape = { http: p.http, ms: p.ms, custo: p.custo, saldo: p.saldo, engine: p.engine, exit: p.exit, erro_c4: p.erro_c4,
      motivo_c4: p.motivo_c4, md_len: p.md.length, links_internos: linksInternos(p.links, origin).length };
    if (p.http !== 200 || p.md.length < 50) {
      return j({ ok: true, url, destino: dest, robots: { ...rb, regras: rb.regras.length }, scrape, decisoes: null, ms: Date.now() - t0 });
    }
    const pagina = p.md.slice(0, 15000);
    const prompt = promptDecisao(body.cadastro ?? {}, pagina);
    const [jev, haiku] = await Promise.all([
      llm(JEV, prompt, "decisao_home", DECISAO_SCHEMA, 3000),
      llm(HAIKU, prompt, "decisao_home", DECISAO_SCHEMA, 3000),
    ]);
    const pg = { [alvo]: pagina };
    return j({ ok: true, url, destino: dest, robots: { ...rb, regras: rb.regras.length }, scrape,
      links_amostra: linksInternos(p.links, origin).slice(0, 80),
      decisoes: {
        jev: { ...jev, evidencia: conferir(jev.dados, pg) },
        haiku: { ...haiku, evidencia: conferir(haiku.dados, pg) },
      }, ms: Date.now() - t0 });
  }

  if (action === "deep" || action === "luby") {
    const urls: string[] = (Array.isArray(body.links) ? body.links : body.urls ?? []).slice(0, 20).map(String);
    if (!urls.length) return j({ ok: false, motivo: "sem_urls" }, 400);
    const origin = new URL(urls[0]).origin;
    const rb = await robots(origin);
    const permitidas = urls.filter((u) => !rb.existe || permitido(caminhoDe(u), rb.regras));
    const t0 = Date.now();
    const r = await c4("/scrape/batch", key, { method: "POST", body: JSON.stringify({ urls: permitidas, format: "md" }) }, 140000);
    const paginas: Record<string, string> = {};
    const porPagina: any[] = [];
    let custo = 0;
    for (const l of String(r.text ?? "").split("\n").filter(Boolean)) {
      try {
        const o = JSON.parse(l);
        if (o.summary) { custo = Number(o.summary.cost ?? custo); continue; }
        const md = o?.result?.markdown ?? "";
        porPagina.push({ url: o.url, ok: o.ok, custo: o.cost, md_len: md.length, erro: o.ok ? null : (o.result?.error ?? o.error ?? null) });
        if (o.ok && md) paginas[o.url] = md.slice(0, action === "luby" ? 12000 : 6000);
      } catch { /* linha fora do formato */ }
    }
    const leitura = { http: r.http, ms: Date.now() - t0, custo_total: custo || r.cost, pedidas: urls.length, permitidas: permitidas.length,
      lidas: Object.keys(paginas).length, por_pagina: porPagina };
    if (!Object.keys(paginas).length) return j({ ok: false, motivo: "nada_lido", robots: { ...rb, regras: rb.regras.length }, leitura });
    if (action === "luby") {
      const s = await llm(SONNET, promptLuby(paginas), "ofertas_luby", OFERTA_SCHEMA, 8000);
      return j({ ok: true, leitura, proposta: { ...s, evidencia: conferir(s.dados, paginas) } });
    }
    const prompt = promptResumo(body.cadastro ?? {}, paginas);
    const [jev, sonnet] = await Promise.all([
      llm(JEV, prompt, "resumo_empresa", RESUMO_SCHEMA, 6000),
      llm(SONNET, prompt, "resumo_empresa", RESUMO_SCHEMA, 6000),
    ]);
    const evid = (d: any) => {
      const ev = [
        ...((d?.ofertas ?? []).flatMap((o: any) => (o.evidencias ?? []).map((e: any) => ({ campo: o.oferta_id, trecho: e.trecho, url: e.url })))),
        ...((d?.ganchos ?? []).map((g: any) => ({ campo: "gancho", trecho: g.trecho, url: g.url }))),
      ];
      return conferir({ evidencias: ev }, paginas);
    };
    return j({ ok: true, robots: { ...rb, regras: rb.regras.length }, leitura,
      resumos: { jev: { ...jev, evidencia: evid(jev.dados) }, sonnet: { ...sonnet, evidencia: evid(sonnet.dados) } } });
  }

  return j({ ok: false, motivo: "acao_desconhecida", acoes: ["balance", "scrape_shape", "site_check", "site_status", "decide", "deep", "luby"] }, 400);
});
