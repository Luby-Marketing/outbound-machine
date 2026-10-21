// ob-probe-conexoes — SONDA TEMPORARIA. Prova da premissa RF-32 de prd-campanha-conexoes.
//
// ⚠️ NAO E PARTE DO MOTOR. Nao tem cron, ninguem a chama, e deve ser APAGADA pelo painel
//    (Edge Functions -> ob-probe-conexoes -> Delete) depois que a prova estiver registrada.
//
// O que ela responde, e so isso:
//   action:'relations'      -> a Unipile lista as conexoes de 1o grau da conta conectada? Com quais campos?
//   action:'apify_profile'  -> um provedor SEM SESSAO devolve perfil/experiencia/formacao/competencias?
//   action:'apify_company'  -> o mesmo para a pagina da empresa.
//
// LGPD: a sonda devolve FORMA, nunca conteudo — nome de chave, tipo, tamanho e contagem de
// preenchidos. Nenhum texto de perfil de ninguem atravessa a resposta.

const LI_SECRET = Deno.env.get("LI_PUSH_SECRET") ?? "";

function j(body: unknown, status = 200) {
  return new Response(JSON.stringify(body, null, 2), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

function dsnRoot(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d;
}

// ---------- forma, nunca conteudo ----------

type Stat = {
  chave: string;
  presente_em: number;
  tipos: string[];
  preenchidos: number;
  tam_min: number | null;
  tam_max: number | null;
  exemplo_de_forma?: unknown;
};

function sizeOf(v: unknown): number | null {
  if (typeof v === "string") return v.length;
  if (Array.isArray(v)) return v.length;
  if (v && typeof v === "object") return Object.keys(v as object).length;
  if (typeof v === "number" || typeof v === "boolean") return null;
  return null;
}

function typeOf(v: unknown): string {
  if (v === null) return "null";
  if (Array.isArray(v)) return "array";
  return typeof v;
}

function isEmpty(v: unknown): boolean {
  if (v === null || v === undefined) return true;
  if (typeof v === "string") return v.trim() === "";
  if (Array.isArray(v)) return v.length === 0;
  if (typeof v === "object") return Object.keys(v as object).length === 0;
  return false;
}

// forma de um valor aninhado: so chaves e tipos, sem valor nenhum
function shapeValue(v: unknown, depth = 0): unknown {
  if (depth > 2) return typeOf(v);
  if (Array.isArray(v)) {
    return v.length === 0 ? "array(0)" : { _array: v.length, _item: shapeValue(v[0], depth + 1) };
  }
  if (v && typeof v === "object") {
    const out: Record<string, unknown> = {};
    for (const [k, vv] of Object.entries(v as Record<string, unknown>)) out[k] = shapeValue(vv, depth + 1);
    return out;
  }
  const s = sizeOf(v);
  return s === null ? typeOf(v) : `${typeOf(v)}(${s})`;
}

function shapeOf(items: Record<string, unknown>[]): Stat[] {
  const acc = new Map<string, Stat>();
  for (const it of items) {
    for (const [k, v] of Object.entries(it ?? {})) {
      let s = acc.get(k);
      if (!s) {
        s = { chave: k, presente_em: 0, tipos: [], preenchidos: 0, tam_min: null, tam_max: null };
        acc.set(k, s);
      }
      s.presente_em++;
      const t = typeOf(v);
      if (!s.tipos.includes(t)) s.tipos.push(t);
      if (!isEmpty(v)) s.preenchidos++;
      const sz = sizeOf(v);
      if (sz !== null) {
        s.tam_min = s.tam_min === null ? sz : Math.min(s.tam_min, sz);
        s.tam_max = s.tam_max === null ? sz : Math.max(s.tam_max, sz);
      }
      if (s.exemplo_de_forma === undefined && !isEmpty(v) && (Array.isArray(v) || (v && typeof v === "object"))) {
        s.exemplo_de_forma = shapeValue(v);
      }
    }
  }
  return [...acc.values()].sort((a, b) => a.chave.localeCompare(b.chave));
}

const EMPRESA_RE = /company|organization|employer|occupation|current|experience|position/i;

// ---------- Unipile: listar conexoes de 1o grau ----------

async function relations(body: Record<string, unknown>) {
  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!key) return j({ probe: "relations", ok: false, motivo: "secret_ausente", detalhe: "UNIPILE_API_KEY" }, 200);
  const root = dsnRoot();
  if (!root) return j({ probe: "relations", ok: false, motivo: "secret_ausente", detalhe: "UNIPILE_DSN" }, 200);

  const accountId = String(body.account_id ?? "");
  if (!accountId) return j({ probe: "relations", ok: false, motivo: "account_id_ausente" }, 400);
  const limit = Math.min(Number(body.limit ?? 50) || 50, 1000);
  const pages = Math.min(Number(body.pages ?? 1) || 1, 10);

  const H = { "X-API-KEY": key, accept: "application/json" };
  let cursor: string | null = null;
  let total = 0;
  let paginas = 0;
  let rootKeys: string[] = [];
  let objectName: unknown = null;
  let primeiraPagina: Record<string, unknown>[] = [];
  let statusFinal = 0;
  const tempos: number[] = [];

  for (let p = 0; p < pages; p++) {
    const u = new URL(root + "/api/v1/users/relations");
    u.searchParams.set("account_id", accountId);
    u.searchParams.set("limit", String(limit));
    if (cursor) u.searchParams.set("cursor", cursor);

    const t0 = Date.now();
    const r = await fetch(u.toString(), { headers: H });
    tempos.push(Date.now() - t0);
    statusFinal = r.status;
    const txt = await r.text();

    if (!r.ok) {
      return j({
        probe: "relations",
        ok: false,
        motivo: r.status === 401 || r.status === 403 ? "chave_recusada" : "http_" + r.status,
        http_status: r.status,
        corpo_tam: txt.length,
        corpo_inicio: txt.slice(0, 180),
        pagina: p + 1,
      }, 200);
    }

    let data: Record<string, unknown>;
    try {
      data = JSON.parse(txt);
    } catch {
      return j({ probe: "relations", ok: false, motivo: "json_invalido", corpo_tam: txt.length }, 200);
    }

    const items = (Array.isArray(data.items) ? data.items : []) as Record<string, unknown>[];
    if (p === 0) {
      rootKeys = Object.keys(data);
      objectName = data.object ?? null;
      primeiraPagina = items;
    }
    total += items.length;
    paginas++;
    cursor = (data.cursor as string | null) ?? null;
    if (!cursor || items.length === 0) break;
  }

  const campos = shapeOf(primeiraPagina);
  const head = campos.find((c) => c.chave === "headline");
  return j({
    probe: "relations",
    ok: true,
    http_status: statusFinal,
    endpoint: "/api/v1/users/relations",
    paginas_lidas: paginas,
    limit_pedido: limit,
    itens_somados: total,
    cursor_ainda_tem_proxima: cursor !== null,
    ms_por_pagina: tempos,
    raiz_chaves: rootKeys,
    raiz_object: objectName,
    itens_na_1a_pagina: primeiraPagina.length,
    campos,
    headline_preenchida: head ? `${head.preenchidos}/${head.presente_em}` : "campo ausente",
    chaves_que_parecem_empresa: campos.map((c) => c.chave).filter((k) => EMPRESA_RE.test(k)),
  });
}

// ---------- Apify / HarvestAPI: enriquecer SEM sessao ----------

async function apify(actor: string, input: Record<string, unknown>, rotulo: string) {
  const token = Deno.env.get("APIFY_API_TOKEN");
  if (!token) {
    return j({
      probe: rotulo,
      ok: false,
      motivo: "secret_ausente",
      detalhe: "APIFY_API_TOKEN nao esta nos Edge Function Secrets deste projeto",
      como_resolver: "Dashboard -> Edge Functions -> Secrets -> APIFY_API_TOKEN, e chamar a sonda de novo (sem redeploy)",
    }, 200);
  }

  const url = `https://api.apify.com/v2/acts/${actor}/run-sync-get-dataset-items?token=${encodeURIComponent(token)}`;
  const t0 = Date.now();
  let r: Response;
  try {
    r = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(input),
    });
  } catch (e) {
    return j({ probe: rotulo, ok: false, motivo: "falha_de_rede", detalhe: String(e).slice(0, 200) }, 200);
  }
  const ms = Date.now() - t0;
  const txt = await r.text();

  if (!r.ok) {
    return j({
      probe: rotulo,
      ok: false,
      motivo: r.status === 401 || r.status === 403 ? "token_recusado" : "http_" + r.status,
      http_status: r.status,
      ms,
      corpo_inicio: txt.slice(0, 300),
      input_enviado: input,
    }, 200);
  }

  let arr: unknown;
  try {
    arr = JSON.parse(txt);
  } catch {
    return j({ probe: rotulo, ok: false, motivo: "json_invalido", ms, corpo_tam: txt.length }, 200);
  }
  const items = (Array.isArray(arr) ? arr : [arr]) as Record<string, unknown>[];
  const campos = shapeOf(items);
  const nomes = campos.map((c) => c.chave);
  return j({
    probe: rotulo,
    // 201 com zero linha NAO e sucesso: quase sempre e contrato de entrada errado.
    ok: items.length > 0,
    motivo: items.length > 0 ? null : "zero_linhas",
    http_status: r.status,
    ms,
    actor,
    input_enviado: input,
    itens: items.length,
    campos,
    tem_experiencia: nomes.filter((k) => /experien|position|employ/i.test(k)),
    tem_formacao: nomes.filter((k) => /educat|school|degree/i.test(k)),
    tem_competencias: nomes.filter((k) => /skill|endors/i.test(k)),
    tem_empresa: nomes.filter((k) => EMPRESA_RE.test(k)),
  });
}

// ---------- entrada ----------

Deno.serve(async (req) => {
  if (req.method !== "POST") return j({ error: "use POST" }, 405);
  if (!LI_SECRET || req.headers.get("x-li-secret") !== LI_SECRET) return j({ error: "unauthorized" }, 401);

  let body: Record<string, unknown> = {};
  try {
    body = await req.json();
  } catch { /* corpo vazio = {} */ }

  const action = String(body.action ?? "");
  const MODO_BARATO = "Profile details no email ($4 per 1k)";

  switch (action) {
    case "relations":
      return await relations(body);
    case "apify_profile":
      return await apify(
        "harvestapi~linkedin-profile-scraper",
        {
          profileScraperMode: String(body.mode ?? MODO_BARATO),
          queries: (body.queries as string[]) ?? [],
        },
        "apify_profile",
      );
    case "apify_company":
      // ⚠️ este ator NAO usa `queries` como o de perfil: o campo e `companies` (URLs) ou `searches` (nomes).
      return await apify(
        "harvestapi~linkedin-company",
        { companies: (body.queries as string[]) ?? [] },
        "apify_company",
      );
    case "apify_raw":
      // passagem direta: experimentar contrato de entrada sem republicar a sonda
      return await apify(String(body.actor ?? ""), (body.input as Record<string, unknown>) ?? {}, "apify_raw");
    default:
      return j({ error: "action deve ser relations | apify_profile | apify_company | apify_raw" }, 400);
  }
});
