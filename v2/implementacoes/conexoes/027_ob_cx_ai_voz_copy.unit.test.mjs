// =============================================================================
// 027_ob_cx_ai_voz_copy.unit.test.mjs - suite da edge ob-cx-ai, acoes voice e copy (tarefa 6.0 de prd-campanha-conexoes)
//
// Mesmo harness da 020: o PROPRIO edge-functions/ob-cx-ai/index.ts no Node 24 (type-stripping nativo), com o import
// remoto trocado por um stub, um `Deno` global e `fetch` (OpenRouter + Unipile) + supabase-js FALSOS. O banco falso so
// roteia RPC e as 4 leituras de tabela da voz: a fila, as tentativas, as fases, o snapshot e a regra de formato no
// banco sao provados na suite de banco 025. Aqui: falha fechada, dry_run padrao, o cartao (com post, sem post, sem
// material, reuso sem pagar, leitura reservada, erros nomeados da Unipile), o copy (o nome NUNCA vai ao modelo, a
// barreira caso a caso, o juiz, o custo, a parada) e a regra de formato com OS MESMOS casos da funcao do banco. Sem rede.
//
// Rodar:  node 027_ob_cx_ai_voz_copy.unit.test.mjs        (OB_CX_AI_SRC=<arquivo> roda contra um mutante)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = process.env.OB_CX_AI_SRC ?? join(HERE, "edge-functions", "ob-cx-ai", "index.ts");

// ── 1. Deno global ------------------------------------------------------------
const ENV_PADRAO = {
  OPENROUTER_API_KEY: "or-key-SEGREDO",
  LI_PUSH_SECRET: "s3cr3t",
  SUPABASE_URL: "https://example.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "k-service",
  UNIPILE_DSN: "api9.unipile.test:13999",
  UNIPILE_API_KEY: "uni-key-SEGREDO",
};
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

// ── 2. carregar a edge --------------------------------------------------------
let clientsCriados = 0;
globalThis.__createClient = () => { clientsCriados++; return globalThis.__sb; };
const shimmed = readFileSync(SRC, "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-ai-027-")), "index.ts");
writeFileSync(tmp, shimmed);
const edge = await import(pathToFileURL(tmp).href);

// ── 3. mini-runner ------------------------------------------------------------
let pass = 0;
const fails = [];
const logs = [];
const t = async (name, fn) => {
  ENV = new Map(Object.entries(ENV_PADRAO));
  clientsCriados = 0;
  logs.length = 0;
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };
for (const k of ["log", "warn", "error"]) {
  const orig = console[k];
  console[k] = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-ai:") ? logs.push(a.join(" ")) : orig(...a));
}

// ── 4. dados ------------------------------------------------------------------
const ROUND = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const CONTA = "conta-UNIPILE-1";
const PROVIDER = "ACoAAprovider";
const CLAIM = "cccccccc-0000-4000-8000-000000000027";
const I1 = "11111111-0000-4000-8000-000000000001";
const I2 = "11111111-0000-4000-8000-000000000002";
const VOICE = "99999999-0000-4000-8000-000000000001";
const SENT = "TEXTO-PRIVADO-DO-PERFIL";
const NOME = "Zuleica";                    // o primeiro nome: NUNCA pode aparecer num pedido ao modelo
const POST_PROPRIO = "POST-PROPRIO-DA-DONA: modernizar sem parar a operação é o que me move.";
const POST_REPOST = "REPOST-DE-TERCEIRO-NAO-PODE-IR";
const PESSOA = {
  headline: `CTO na Zzt Sistemas ${SENT}`,
  cargo: "Chief Technology Officer",
  empresa_atual: "Zzt Sistemas",
  localidade: "Curitiba, Paraná, Brasil",
  experiencia: [{ cargo: "Chief Technology Officer", empresa: "Zzt Sistemas", inicio: "2020", fim: "Present" }],
  formacao: [{ instituicao: "UFPR", grau: "Bacharelado", area: "Ciência da Computação" }],
  competencias: ["Java", "COBOL"],
  empresa: { nome: "Zzt Sistemas", industria: "Banking", porte: "501-1000 funcionários", sede: "Curitiba, BR" },
};
const OFERTA = {
  id: "modernizacao-de-legado", name: "Modernização de legado", resolve: "sistema antigo e crítico que não pode sair do ar",
  para_quem: "liderança de tecnologia em serviços financeiros", sinais: ["COBOL ou mainframe"], contraindicacoes: ["startup"], version: 2,
};
const UNIVERSO = ["Zzt Sistemas", "Bradescard", "Consultoria Xpto"];
const VOZ = { tom: "direto e caloroso", tratamento: "você, primeiro nome", abertura: "Oi, tudo bem?", fechamento: "pergunta curta",
              tamanho: "frases curtas", vocabulario: ["bora"], evita: ["jargão"], exemplos_de_frase: ["bora conversar?"] };
const P_VOZ = "Descreva.\nPOSTS:\n{{posts}}\nEXEMPLOS:\n{{exemplos}}";
const P_COPY = "Escreva.\nVOZ {{voz}}\nOFERTA {{oferta}}\nPESSOA {{pessoa}}\nDESDE {{conectados_desde}}\n{{toques}} em {{idioma}} ate {{limite}}.\nUse {{nome}}.\nNOME: {{tem_nome}}";
const P_JUIZ = "Confira.\nPESSOA {{pessoa}}\nOFERTA {{oferta}}\nIDIOMA {{idioma}}\nMENSAGENS ({{nome}} e o nome) {{mensagens}}";
const M1 = "Oi {{nome}}, tudo bem? Como Chief Technology Officer da Zzt Sistemas, fiquei pensando: vocês ainda convivem com sistema antigo e crítico que não pode sair do ar? Topa uma conversa de 15 minutos?";
const M2 = "Oi {{nome}}, voltando aqui rapidinho: se fizer sentido, a gente conversa sem compromisso.";
const BOA = { mensagens: [{ toque: 1, texto: M1 }, { toque: 2, texto: M2 }] };
const CARTAO = { tom: "direta", tratamento: "você", abertura: "Oi, tudo bem?", fechamento: "pergunta", tamanho: "curto",
                 vocabulario: ["bora"], evita: ["jargão"], exemplos_de_frase: ["bora conversar?"] };

// ── 5. banco falso ------------------------------------------------------------
function makeDb({ rpc = {}, round = { id: ROUND, unipile_account_id: CONTA, phase: "revisao1" }, vozes = [],
                  sender = { provider_id: PROVIDER, active: true }, reserva = "ok", itens = [I1, I2], nome = NOME,
                  configs = {} } = {}) {
  const db = { calls: [], selects: [] };
  let fila = [...itens];
  const prompts = { ob_cx_voice_v1: P_VOZ, ob_cx_copy_v1: P_COPY, ob_cx_copy_juiz_v1: P_JUIZ };
  const cfg = (id) => configs[id] ?? { llm_model: id === "ob_cx_copy_juiz_v1" ? "anthropic/claude-haiku-5.5" : "anthropic/claude-sonnet-5.5", temperature: 0.7, active: true };
  const padrao = {
    ob_li_reserve_read: () => ({ data: reserva }),
    ob_cx_voice_save: (a) => ({ data: { voice_id: VOICE, status: "rascunho", conta: CONTA } }),
    ob_cx_ai_cost_record: (a) => ({ data: { cobrado_usd: a.p_cost_usd } }),
    ob_cx_copy_start: (a) => ({ data: { acao: "iniciado", fase: "copy", toques: a.p_toques, limite_caracteres: a.p_char_limit } }),
    ob_cx_score_universo: () => ({ data: UNIVERSO }),
    ob_cx_copy_claim: (a) => {
      if (a.p_dry_run) return { data: { fase: "voz", a_escrever: fila.length, em_voo: 0, historico: { chamadas: 0, custo_medio_usd: null }, itens: [], claim_id: null, toques: null, limite_caracteres: null } };
      const lote = fila.slice(0, a.p_limit);
      return { data: { fase: "copy", claim_id: lote.length ? CLAIM : null, a_escrever: fila.length, em_voo: 0, oferta: OFERTA, voz: VOZ,
                       idioma: "pt-BR", toques: 2, limite_caracteres: 600,
                       itens: lote.map((id) => ({ item_id: id, pessoa: PESSOA, primeiro_nome: nome, conectados_desde: "2021-10", tentativas: 0 })) } };
    },
    ob_cx_copy_apply: (a) => {
      const pagos = a.p_results.filter((r) => r.resultado !== "liberado");
      const tirar = new Set(pagos.map((r) => r.item_id));
      fila = fila.filter((id) => !tirar.has(id));
      const n = (k) => a.p_results.filter((r) => r.resultado === k).length;
      return { data: { escritos: n("ok"), reprovados: n("reprovado"), sem_saida_util: n("sem_saida_util"), liberados: n("liberado"),
                       esgotados: 0, recusados_no_banco: 0, chamadas_pagas: pagos.length,
                       custo_usd: pagos.reduce((s, r) => s + Math.ceil(r.cost_usd * 1e4) / 1e4, 0), motivos: {},
                       restantes: fila.length, em_voo: 0, concluiu: fila.length === 0 } };
    },
  };
  const sb = {
    from(table) {
      const q = { table, filtros: [] };
      const api = {
        select() { return api; },
        eq(c, val) { q.filtros.push([c, val]); return api; },
        in(c, vals) { q.filtros.push([c, vals]); db.selects.push(q);
          if (table === "ob_cx_voices") return Promise.resolve({ data: vozes, error: null });
          throw new Error("edge leu tabela inesperada (in): " + table); },
        async maybeSingle() {
          db.selects.push(q);
          const id = q.filtros.find(([c]) => c === "id" || c === "prompt_id")?.[1];
          if (table === "prompts") return { data: prompts[id] === undefined ? null : { prompt: prompts[id] }, error: null };
          if (table === "prompt_configs") return { data: cfg(id), error: null };
          if (table === "ob_cx_rounds") return { data: round, error: null };
          if (table === "li_senders") return { data: sender, error: null };
          throw new Error("edge leu tabela inesperada: " + table);
        },
      };
      return api;
    },
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args) });
      const f = rpc[name] ?? padrao[name];
      if (!f) throw new Error("rpc inesperada: " + name);
      const r = f(args, db);
      return { data: r.data ?? null, error: r.error ?? null };
    },
  };
  globalThis.__sb = sb;
  return db;
}
const calls = (db, name) => db.calls.filter((c) => c.name === name);

// ── 6. OpenRouter + Unipile falsos ------------------------------------------------
const CAPS = { status: 200, body: { data: { endpoints: [{ supported_parameters: ["max_tokens", "reasoning", "response_format", "structured_outputs"], pricing: { prompt: "0.000002", completion: "0.00001" } }] } } };
const POSTS_OK = { status: 200, body: { object: "PostList", items: [
  { text: POST_PROPRIO, is_repost: false, author: { id: PROVIDER } },
  { text: POST_REPOST, is_repost: true, author: { id: "outra" } },
  { text: "POST-DE-OUTRO-AUTOR", is_repost: false, author: { id: "outra" } },
  { text: "  ", is_repost: false },
], cursor: null } };
const JUIZ_OK = () => chat({ sem_lastro: [], trata_como_estranho: false, historia_inventada: false, folheto: false, idioma_certo: true }, { prompt_tokens: 800, completion_tokens: 30, cost: 0.0001 });
function makeNet({ escrever = () => chat(BOA), juiz = JUIZ_OK, voz = () => chat(CARTAO, { prompt_tokens: 3000, completion_tokens: 400, cost: 0.011 }),
                   posts = () => POSTS_OK, caps = CAPS } = {}) {
  const seen = { escrever: [], juiz: [], voz: [], posts: [], caps: [] };
  globalThis.fetch = async (url, init = {}) => {
    const u = new URL(String(url));
    if (u.hostname === "api9.unipile.test") {
      seen.posts.push({ path: u.pathname, qs: Object.fromEntries(u.searchParams), key: init.headers?.["X-API-KEY"] ?? null });
      const r = posts(u);
      if (r instanceof Error) throw r;
      return new Response(typeof r.body === "string" ? r.body : JSON.stringify(r.body ?? {}), { status: r.status ?? 200 });
    }
    if (u.hostname !== "openrouter.ai") throw new Error("edge chamou host inesperado: " + u.hostname);
    if (u.pathname.startsWith("/api/v1/models/")) {
      seen.caps.push(u.pathname);
      return new Response(JSON.stringify(caps.body ?? {}), { status: caps.status ?? 200 });
    }
    const body = JSON.parse(init.body);
    const nome = body.response_format?.json_schema?.name;
    const lista = nome === "conferencia_das_mensagens" ? seen.juiz : nome === "cartao_de_voz" ? seen.voz : seen.escrever;
    lista.push({ body, raw: init.body });
    const f = nome === "conferencia_das_mensagens" ? juiz : nome === "cartao_de_voz" ? voz : escrever;
    const r = f(body, lista.length - 1);
    if (r instanceof Error) throw r;
    if (typeof r === "string") return new Response(r, { status: 200 });
    return new Response(JSON.stringify(r.body ?? {}), { status: r.status ?? 200 });
  };
  return seen;
}
const chat = (conteudo, usage = { prompt_tokens: 3000, completion_tokens: 300, cost: 0.009 }) => ({
  status: 200, body: { model: "anthropic/claude-sonnet-5.5", choices: [{ message: { content: typeof conteudo === "string" ? conteudo : JSON.stringify(conteudo) } }], usage },
});
const timeoutErr = () => Object.assign(new Error("timeout"), { name: "TimeoutError" });
const req = (body, headers = { "x-li-secret": "s3cr3t" }) =>
  new Request("http://x/ob-cx-ai", { method: "POST", headers: { "Content-Type": "application/json", ...headers }, body: JSON.stringify(body) });
const call = async (body, headers, now) => {
  const r = await edge.handler(req(body, headers), now);
  return { status: r.status, body: await r.json() };
};
const VOICE_REAL = { action: "voice", round_id: ROUND, dry_run: false, exemplos: ["Oi, tudo bem? Bora conversar rapidinho?"] };
const COPY_REAL = { action: "copy", round_id: ROUND, dry_run: false, toques: 2, limite_caracteres: 600 };
const CTX = { pessoa: PESSOA, oferta: OFERTA, universo: UNIVERSO, toques: 2, limite: 600, idioma: "pt-BR", nome: NOME, conectados_desde: "2021-10" };
const bc = (msgs, ctx = {}) => edge.barreiraCopy(JSON.stringify({ mensagens: msgs.map((texto, i) => ({ toque: i + 1, texto })) }), { ...CTX, ...ctx });

console.log("ob-cx-ai (voice e copy)");

// ============================ falha fechada e pedido ============================
await t("01 voice e copy sem header / segredo errado: recusa ANTES de banco, Unipile e OpenRouter", async () => {
  makeDb(); const seen = makeNet();
  for (const b of [VOICE_REAL, COPY_REAL]) {
    eq((await call(b, {})).status, 401);
    eq((await call(b, { "x-li-secret": "errado" })).body.motivo, "nao_autorizado");
  }
  eq([clientsCriados, seen.posts.length, seen.escrever.length, seen.voz.length], [0, 0, 0, 0]);
});

await t("02 pedido invalido: exemplos (tipo, quantidade, vazio, tamanho, total), refazer, toques e limite_caracteres", async () => {
  makeDb(); const seen = makeNet();
  const v = async (extra) => (await call({ ...VOICE_REAL, ...extra })).body.motivo;
  eq(await v({ exemplos: "texto" }), "exemplos_invalidos");
  eq(await v({ exemplos: Array(11).fill("oi") }), "exemplos_invalidos");
  eq(await v({ exemplos: ["  "] }), "exemplos_invalidos");
  eq(await v({ exemplos: ["x".repeat(2001)] }), "exemplos_invalidos");
  eq(await v({ exemplos: Array(7).fill("x".repeat(2000)) }), "exemplos_invalidos", "mais de 12 mil no total");
  eq(await v({ refazer: "sim" }), "refazer_invalido");
  const c = async (extra) => (await call({ action: "copy", round_id: ROUND, dry_run: false, ...extra })).body.motivo;
  eq(await c({ toques: 2 }), "limite_de_caracteres_invalido", "toques sem limite");
  eq(await c({ limite_caracteres: 600 }), "toques_invalidos", "limite sem toques");
  for (const tq of [0, 4, 1.5, "2"]) eq(await c({ toques: tq, limite_caracteres: 600 }), "toques_invalidos", `toques ${tq}`);
  for (const l of [99, 1001, "600"]) eq(await c({ toques: 2, limite_caracteres: l }), "limite_de_caracteres_invalido", `limite ${l}`);
  eq([clientsCriados, seen.posts.length, seen.escrever.length], [0, 0, 0], "nada tocado");
});

// ============================ voice ============================
await t("03 voice sem dry_run SIMULA: nao reserva leitura, nao le posts, nao chama modelo, nao grava", async () => {
  const db = makeDb(); const seen = makeNet();
  const r = await call({ action: "voice", round_id: ROUND, exemplos: ["oi"] });
  eq([r.status, r.body.dry_run, r.body.reuso, r.body.exemplos], [200, true, false, 1]);
  eq(r.body.vai_ler.leituras_da_conta, 1);
  eq([calls(db, "ob_li_reserve_read").length, calls(db, "ob_cx_voice_save").length, calls(db, "ob_cx_ai_cost_record").length], [0, 0, 0]);
  eq([seen.posts.length, seen.voz.length], [0, 0]);
});

await t("04 cartao APROVADO e REUSADO: nada lido, nada pago (mesmo com dry_run:false e exemplos novos); refazer constroi outro", async () => {
  const aprovado = { id: VOICE, status: "aprovado", card: CARTAO, source: { posts_usados: 3 }, approved_at: "2026-10-15T12:00:00Z", approved_by: "dona" };
  let db = makeDb({ vozes: [aprovado] }); let seen = makeNet();
  const r = await call(VOICE_REAL);
  eq([r.status, r.body.reuso, r.body.status, r.body.voice_id, r.body.custo.usd], [200, true, "aprovado", VOICE, 0]);
  eq(r.body.cartao, CARTAO);
  eq([calls(db, "ob_li_reserve_read").length, seen.posts.length, seen.voz.length, calls(db, "ob_cx_ai_cost_record").length], [0, 0, 0, 0]);
  // review m4a: os exemplos colados sem refazer NAO somem em silencio
  eq(r.body.exemplos_ignorados, 1, "exemplos ignorados sao contados");
  ok(/refazer:true/.test(r.body.aviso ?? ""), "o aviso diz como usar os exemplos");
  db = makeDb({ vozes: [aprovado] }); makeNet();
  const r0 = await call({ action: "voice", round_id: ROUND, dry_run: false });
  eq([r0.body.reuso, "exemplos_ignorados" in r0.body, "aviso" in r0.body], [true, false, false], "sem exemplo, sem aviso");
  db = makeDb({ vozes: [aprovado] }); seen = makeNet();
  const r2 = await call({ ...VOICE_REAL, refazer: true });
  eq([r2.status, r2.body.reuso, r2.body.status], [200, false, "rascunho"]);
  eq([calls(db, "ob_li_reserve_read").length, seen.voz.length, calls(db, "ob_cx_voice_save").length], [1, 1, 1]);
});

await t("05 rascunho existente e reusado sem exemplo novo (cache); com exemplo novo, constroi outro", async () => {
  const rasc = { id: VOICE, status: "rascunho", card: CARTAO, source: {} };
  let db = makeDb({ vozes: [rasc] }); let seen = makeNet();
  const r = await call({ action: "voice", round_id: ROUND, dry_run: false });
  eq([r.body.reuso, r.body.status, seen.voz.length, calls(db, "ob_li_reserve_read").length], [true, "rascunho", 0, 0]);
  db = makeDb({ vozes: [rasc] }); seen = makeNet();
  const r2 = await call(VOICE_REAL);
  eq([r2.body.reuso, seen.voz.length], [false, 1]);
});

await t("06 cartao COM post: le os posts da PROPRIA conta (provider_id, account_id, limit), so o texto proprio vai ao modelo", async () => {
  const db = makeDb(); const seen = makeNet();
  const r = await call(VOICE_REAL);
  eq([r.status, r.body.ok, r.body.status, r.body.voice_id], [200, true, "rascunho", VOICE]);
  eq(seen.posts.length, 1, "uma leitura");
  eq([seen.posts[0].path, seen.posts[0].qs.account_id, seen.posts[0].qs.limit, seen.posts[0].key], [`/api/v1/users/${PROVIDER}/posts`, CONTA, "20", "uni-key-SEGREDO"]);
  eq(calls(db, "ob_li_reserve_read").map((c) => c.args), [{ p_account_id: CONTA }], "uma ficha do balde de leitura da conta");
  const pedido = seen.voz[0].body.messages[0].content;
  ok(pedido.includes("POST-PROPRIO-DA-DONA") && pedido.includes("Bora conversar"), "post proprio + exemplo no pedido");
  ok(!pedido.includes("REPOST-DE-TERCEIRO") && !pedido.includes("POST-DE-OUTRO-AUTOR"), "repost e post de outro autor NAO vao");
  eq(seen.voz[0].body.model, "anthropic/claude-sonnet-5.5", "modelo do banco");
  eq(seen.voz[0].body.provider.data_collection, "deny");
  eq(seen.voz[0].body.reasoning, { effort: "low", exclude: true });
  ok(!("temperature" in seen.voz[0].body), "Sonnet 5.5 nao aceita temperature");
  const sv = calls(db, "ob_cx_voice_save")[0].args;
  eq([sv.p_card, sv.p_dry_run], [CARTAO, false]);
  eq([sv.p_source.posts_lidos, sv.p_source.posts_usados, sv.p_source.repost_ou_outro_autor, sv.p_source.posts_sem_texto, sv.p_source.exemplos_colados], [4, 1, 2, 1, 1]);
  ok(!JSON.stringify(sv.p_source).includes("POST-PROPRIO"), "a origem guarda contagens, nunca o texto");
  const cr = calls(db, "ob_cx_ai_cost_record")[0].args;
  eq([cr.p_purpose, cr.p_cost_usd, cr.p_dry_run], ["voice", 0.011, false]);
  ok(db.calls.findIndex((c) => c.name === "ob_cx_ai_cost_record") < db.calls.findIndex((c) => c.name === "ob_cx_voice_save"), "custo registrado antes de gravar");
  eq(r.body.cartao, CARTAO);
  ok(!JSON.stringify(r.body).includes("POST-PROPRIO") && !logs.join(" ").includes("POST-PROPRIO"), "post nunca na resposta nem no log");
});

await t("07 cartao SEM post: so com os exemplos colados - nao e erro (origem diz sem_post)", async () => {
  const db = makeDb(); const seen = makeNet({ posts: () => ({ status: 200, body: { items: [], cursor: null } }) });
  const r = await call(VOICE_REAL);
  eq([r.status, r.body.ok, r.body.origem.posts_lidos, r.body.origem.exemplos_colados], [200, true, 0, 1]);
  ok(typeof r.body.origem.sem_post === "string", "sem_post registrado");
  ok(seen.voz[0].body.messages[0].content.includes("POSTS:\n[]"), "posts vazios no pedido");
  eq(calls(db, "ob_cx_voice_save").length, 1);
});

await t("08 sem post E sem exemplo: sem_material_de_voz (422) - a voz nunca e inventada; nenhum modelo, nada gravado", async () => {
  const db = makeDb(); const seen = makeNet({ posts: () => ({ status: 200, body: { items: [{ text: POST_REPOST, is_repost: true }] } }) });
  const r = await call({ action: "voice", round_id: ROUND, dry_run: false });
  eq([r.status, r.body.motivo, r.body.natureza, r.body.detalhe.repost_ou_outro], [422, "sem_material_de_voz", "dado", 1]);
  eq([seen.voz.length, calls(db, "ob_cx_voice_save").length, calls(db, "ob_cx_ai_cost_record").length], [0, 0, 0]);
});

await t("09 balde de leitura: interval = leitura_sem_cota (transitorio), inactive = conta_inativa; Unipile nao e chamada", async () => {
  for (const [res, motivo, nat] of [["interval", "leitura_sem_cota", "transitorio"], ["inactive", "conta_inativa", "configuracao"], ["not_found", "conta_inexistente", "configuracao"]]) {
    makeDb({ reserva: res }); const seen = makeNet();
    const r = await call(VOICE_REAL);
    eq([r.body.motivo, r.body.natureza, seen.posts.length, seen.voz.length], [motivo, nat, 0, 0], res);
  }
});

await t("10 conta sem provider_id: conta_sem_provider_id (configuracao), sem gastar ficha de leitura", async () => {
  const db = makeDb({ sender: { provider_id: null, active: true } }); const seen = makeNet();
  const r = await call(VOICE_REAL);
  eq([r.status, r.body.motivo, r.body.natureza], [500, "conta_sem_provider_id", "configuracao"]);
  eq([calls(db, "ob_li_reserve_read").length, seen.posts.length], [0, 0]);
});

await t("11 erros da Unipile nomeados pela natureza (o tipo do erro vai no detalhe, o corpo nao)", async () => {
  const casos = [
    [() => ({ status: 401, body: { type: "errors/invalid_api_key" } }), "unipile_chave_recusada", "configuracao"],
    [() => ({ status: 403, body: { type: "errors/disconnected_account", detail: "PRIVADO" } }), "conta_recusada_pela_unipile", "configuracao"],
    [() => ({ status: 404, body: {} }), "perfil_proprio_nao_encontrado", "configuracao"],
    [() => ({ status: 429, body: {} }), "unipile_http_429", "transitorio"],
    [() => ({ status: 503, body: {} }), "unipile_http_5xx", "transitorio"],
    [() => timeoutErr(), "unipile_sem_resposta", "transitorio"],
    [() => new Error("ECONNRESET"), "falha_de_rede_unipile", "transitorio"],
    [() => ({ status: 200, body: { object: "PostList" } }), "resposta_inesperada_unipile", "provedor"],
  ];
  for (const [posts, motivo, nat] of casos) {
    makeDb(); const seen = makeNet({ posts });
    const r = await call(VOICE_REAL);
    eq([r.body.motivo, r.body.natureza, seen.voz.length], [motivo, nat, 0], motivo);
    ok(!JSON.stringify(r.body).includes("PRIVADO"), "corpo do erro nao volta");
  }
  makeDb(); makeNet({ posts: () => ({ status: 403, body: { type: "errors/disconnected_account" } }) });
  eq((await call(VOICE_REAL)).body.detalhe, { http: 403, tipo: "errors/disconnected_account" });
});

await t("12 UNIPILE_DSN/UNIPILE_API_KEY ausente: secret_ausente (configuracao), nenhuma chamada", async () => {
  for (const k of ["UNIPILE_DSN", "UNIPILE_API_KEY"]) {
    ENV = new Map(Object.entries(ENV_PADRAO)); makeDb(); const seen = makeNet(); ENV.delete(k);
    const r = await call(VOICE_REAL);
    eq([r.body.motivo, r.body.detalhe.segredo, seen.posts.length, seen.voz.length], ["secret_ausente", k, 0, 0], k);
  }
});

await t("13 cartao fora da regra: cartao_reprovado (chave faltando, emoji, link, lista longa, colchete), custo REGISTRADO, nada gravado", async () => {
  const ruins = [
    [{ ...CARTAO, tom: undefined }, "campos_faltando"],
    [{ ...CARTAO, extra: "x" }, "campos_faltando"],
    [{ ...CARTAO, tom: "alegre \u{1F600}" }, "emoji"],
    [{ ...CARTAO, abertura: "veja https://luby.com.br" }, "link"],
    [{ ...CARTAO, vocabulario: Array(9).fill("a") }, "lista_invalida"],
    [{ ...CARTAO, exemplos_de_frase: ["Oi [Nome]"] }, "placeholder_ou_hashtag"],
    [{ ...CARTAO, tom: "" }, "campo_invalido"],
    ["nao e json", "json_invalido"],
  ];
  for (const [card, motivo] of ruins) {
    const db = makeDb(); makeNet({ voz: () => chat(typeof card === "string" ? card : JSON.parse(JSON.stringify(card))) });
    const r = await call(VOICE_REAL);
    eq([r.body.motivo, r.body.detalhe?.motivo], ["cartao_reprovado", motivo], motivo);
    eq([calls(db, "ob_cx_ai_cost_record").length, calls(db, "ob_cx_voice_save").length], [1, 0], motivo + ": custo registrado, nada gravado");
  }
});

await t("14 OpenRouter: 402 nao pago (sem registro); silencio PAGO (registrado, estimado para cima) e nomeado", async () => {
  let db = makeDb(); makeNet({ voz: () => ({ status: 402, body: { error: { message: "Insufficient credits" } } }) });
  let r = await call(VOICE_REAL);
  eq([r.body.motivo, calls(db, "ob_cx_ai_cost_record").length], ["sem_credito", 0]);
  db = makeDb(); makeNet({ voz: () => timeoutErr() });
  r = await call(VOICE_REAL);
  eq([r.body.motivo, r.body.natureza], ["openrouter_sem_resposta", "transitorio"]);
  const cr = calls(db, "ob_cx_ai_cost_record");
  eq(cr.length, 1); ok(cr[0].args.p_cost_usd > 0, "silencio pago nunca custa zero");
});

await t("15 voice: rodada inexistente (404) e rodada terminal (fase_invalida), sem Unipile", async () => {
  makeDb({ round: null }); let seen = makeNet();
  eq([(await call(VOICE_REAL)).body.motivo, seen.posts.length], ["rodada_inexistente", 0]);
  makeDb({ round: { id: ROUND, unipile_account_id: CONTA, phase: "abortada" } }); seen = makeNet();
  eq([(await call(VOICE_REAL)).body.motivo, seen.posts.length], ["fase_invalida", 0]);
});

// ============================ copy ============================
await t("16 copy sem dry_run SIMULA: projecao com estimativa de partida; start e claim so em dry_run; nenhum modelo", async () => {
  const db = makeDb(); const seen = makeNet();
  const r = await call({ action: "copy", round_id: ROUND, toques: 2, limite_caracteres: 600 });
  eq([r.status, r.body.dry_run, r.body.restantes, r.body.toques, r.body.limite_caracteres], [200, true, 2, 2, 600]);
  eq(r.body.custo.projetado_usd, Math.round(2 * 0.02 * 1.3 * 1e4) / 1e4);
  ok(r.body.custo.base_da_projecao.startsWith("estimativa de partida"));
  eq(db.calls.map((c) => [c.name, c.args.p_dry_run]), [["ob_cx_copy_start", true], ["ob_cx_copy_claim", true]]);
  eq([seen.escrever.length, seen.juiz.length, seen.caps.length], [0, 0, 0]);
});

await t("17 copy de verdade: start com os parametros, 1 redator + 1 juiz por pessoa, {{nome}} trocado so DEPOIS - o nome NUNCA vai ao modelo", async () => {
  const db = makeDb(); const seen = makeNet();
  const r = await call(COPY_REAL);
  eq([r.status, r.body.ok, r.body.escritos, r.body.processados, r.body.concluiu], [200, true, 2, 2, true]);
  eq(calls(db, "ob_cx_copy_start")[0].args, { p_round_id: ROUND, p_toques: 2, p_char_limit: 600, p_actor: "ob-cx-ai", p_dry_run: false });
  eq([seen.escrever.length, seen.juiz.length], [2, 2]);
  for (const s of [...seen.escrever, ...seen.juiz]) ok(!s.raw.includes(NOME), "o primeiro nome NAO pode ir ao OpenRouter");
  const pedido = seen.escrever[0].body.messages[0].content;
  ok(pedido.includes("Use {{nome}}.") && pedido.includes("NOME: disponível"), "o redator recebe o TOKEN e a disponibilidade, nao o nome");
  ok(pedido.includes("2 em pt-BR ate 600"), "toques, idioma e teto da rodada");
  ok(pedido.includes("direto e caloroso") && pedido.includes("Zzt Sistemas") && pedido.includes("DESDE 2021-10"), "voz congelada + pessoa + desde quando");
  eq(seen.escrever[0].body.model, "anthropic/claude-sonnet-5.5"); eq(seen.juiz[0].body.model, "anthropic/claude-haiku-5.5");
  ok(seen.juiz[0].raw.includes("{{nome}}"), "o juiz ve o token, nao o nome");
  const ap = calls(db, "ob_cx_copy_apply")[0].args.p_results;
  eq(ap.map((x) => x.resultado), ["ok", "ok"]);
  eq(ap[0].copy, { t1: M1.split("{{nome}}").join(NOME), t2: M2.split("{{nome}}").join(NOME) });
  ok(ap[0].cost_usd > 0.009, "custo do redator + juiz");
  ok(!JSON.stringify(r.body).includes(NOME) && !JSON.stringify(r.body).includes("Topa uma conversa"), "nem nome nem texto na resposta");
  ok(!logs.join(" ").includes("Topa"), "nem no log");
});

await t("18 copy sem toques/limite_caracteres: NAO chama start (vale o fixado na rodada)", async () => {
  const db = makeDb(); makeNet();
  const r = await call({ action: "copy", round_id: ROUND, dry_run: false });
  eq([r.body.ok, calls(db, "ob_cx_copy_start").length], [true, 0]);
});

await t("19 pessoa sem nome utilizavel: redator recebe 'sem nome'; {{nome}} nesse caso reprova (nome_sem_dado)", async () => {
  const db = makeDb({ nome: null, itens: [I1] }); const seen = makeNet();
  await call(COPY_REAL);
  ok(seen.escrever[0].body.messages[0].content.includes("NOME: sem nome"));
  eq(calls(db, "ob_cx_copy_apply")[0].args.p_results[0].motivo, "nome_sem_dado");
  eq(seen.juiz.length, 0, "barreira deterministica reprova antes do juiz");
});

await t("20 barreira deterministica: o texto bom passa, com acento, aspas, ponto e virgula, virgula e 'uns 15 minutos'", async () => {
  const v = bc([M1 + ' "Sem pressa"; ok?', M2]);
  eq(v.resultado, "ok", JSON.stringify(v));
  eq(v.finais[0].startsWith("Oi Zuleica,"), true);
});

await t("21 barreira: formato (emoji, hashtag, placeholder chave/colchete, teto COM o nome, simbolo de formula, CR, controle)", async () => {
  const casos = [
    [["Oi {{nome}}, tudo bem? \u{1F642}", M2], "emoji"], [["Oi {{nome}}, olha o #legado aqui", M2], "hashtag"],
    [["Oi {{nome}}, a {empresa} vai bem?", M2], "placeholder"], [["Oi [Nome], tudo bem com você?", M2], "placeholder"],
    [["Oi {{ nome }}, tudo bem com você?", M2], "placeholder"], [["- Oi, tudo bem com você?", M2], "comeca_com_simbolo"],
    [["Oi {{nome}}, tudo bem?\r\nAbraço da gente", M2], "formato_invalido"], [["Oi\u{0007} tudo", M2], "caractere_invalido"],
    [[M1, "   "], "mensagem_vazia"],
  ];
  for (const [msgs, motivo] of casos) { const v = bc(msgs); eq([v.resultado, v.motivo], ["reprovado", motivo], motivo); }
  // o teto conta o NOME: 594 + "Zuleica" (7) - "{{nome}}" (8) = 593 passa; com nome de 14 letras passa do teto
  const base = "Oi {{nome}}, " + "a".repeat(600 - 4 - 8);
  eq(bc([base, M2], { limite: 600 }).resultado, "ok");
  eq(bc([base, M2], { limite: 600, nome: "Maximilianuuus" }).motivo, "mensagem_longa");
  eq(bc([M1, M2], { limite: 100 }).toque, 1, "o toque que reprovou vem junto");
});

await t("22 barreira: estranho, historia inventada, link, folheto, idioma trocado, toques errados", async () => {
  const casos = [
    [["Oi {{nome}}, prazer em conhecer! Vi seu perfil e queria conversar.", M2], "trata_como_estranho"],
    [["Oi {{nome}}, obrigada por aceitar a conexão. Bora conversar?", M2], "trata_como_estranho"],
    [["Oi {{nome}}, como conversamos da última vez, vamos marcar?", M2], "historia_inventada"],
    [["Oi {{nome}}, dá uma olhada em luby.com.br e me diz o que acha", M2], "link"],
    [["Oi {{nome}}, a gente faz:\n- discovery\n- migração", M2], "folheto"],
    [["Hi {{nome}}, hope you are doing well. Would you be open to a quick chat about your systems?", M2], "idioma_trocado"],
  ];
  for (const [msgs, motivo] of casos) { const v = bc(msgs); eq([v.resultado, v.motivo], ["reprovado", motivo], motivo); }
  eq(bc([M1]).motivo, "toques_errados", "1 mensagem quando a rodada pede 2");
  eq(edge.barreiraCopy(JSON.stringify({ mensagens: [{ toque: 2, texto: M1 }, { toque: 1, texto: M2 }] }), CTX).motivo, "toques_errados", "fora de ordem");
  const en = bc(["Hi {{nome}}, hope you are well. As Chief Technology Officer at Zzt Sistemas, would a quick chat about legacy systems make sense?", "Hi {{nome}}, just checking back in on this if it makes sense for you."], { idioma: "en-US" });
  eq(en.resultado, "ok", "ingles numa rodada en-US: " + JSON.stringify(en));
});

await t("22b link (review M3): ASP.NET/VB.NET do PERFIL e lastro; encurtador, dominio com caminho e o site da empresa reprovam", async () => {
  const DOTNET = { ...PESSOA, competencias: ["ASP.NET", "VB.NET", "COBOL"], empresa: { ...PESSOA.empresa, site: "zzt.com.br" } };
  const ctx = { pessoa: DOTNET };
  for (const txt of ["Oi {{nome}}, vi que você trabalha com ASP.NET na Zzt Sistemas. Faz sentido conversar sobre o legado?",
                     "Oi {{nome}}, com a sua estrada em VB.NET na Zzt Sistemas, faz sentido a gente conversar?"]) {
    const v = bc([txt, M2], ctx); eq(v.resultado, "ok", txt.slice(0, 40) + " " + JSON.stringify(v));
  }
  for (const txt of ["Oi {{nome}}, se preferir, marca um horário aqui: bit.ly/conversa-legado",
                     "Oi {{nome}}, deixei um resumo aqui: lnkd.in/legado e me diz o que acha",
                     "Oi {{nome}}, vi o site zzt.com.br e fiquei com uma dúvida, bora conversar?",
                     "Oi {{nome}}, olha https://exemplo.dev rapidinho"]) {
    const v = bc([txt, M2], ctx); eq([v.resultado, v.motivo], ["reprovado", "link"], txt.slice(0, 50));
  }
  // .NET fora do perfil continua link (sem lastro, e o que o padrao de dominio diz)
  eq(bc(["Oi {{nome}}, vi que você trabalha com ASP.NET na Zzt Sistemas. Faz sentido conversar?", M2]).motivo, "link");
  eq(edge.temLink("ASP.NET/C# na Zzt", { ...DOTNET, competencias: ["ASP.NET/C#"] }), true, "com caminho e endereco, mesmo com o token no perfil");
});

await t("23 barreira de LASTRO: empresa/cargo inventado, numero sem dado, empresa de outro perfil; termo da oferta e mes passam", async () => {
  const casos = [
    [["Oi {{nome}}, vi que a Zzt Sistemas usa a Oracle há anos, faz sentido conversar?", M2], "termo_sem_lastro"],
    [["Oi {{nome}}, com seus 20 anos de carreira, faz sentido conversar?", M2], "termo_sem_lastro"],
    // no INICIO de frase a maiuscula nao e conferida como termo: quem pega e a regra da empresa de outro perfil
    [["Oi {{nome}}, tudo bem? Bradescard me lembrou de você, faz sentido conversar?", M2], "empresa_de_outro_perfil"],
  ];
  for (const [msgs, motivo] of casos) { const v = bc(msgs); eq([v.resultado, v.motivo], ["reprovado", motivo], motivo); }
  eq(bc(["Oi {{nome}}, a gente vem ajudando times com COBOL a modernizar sem parar a operação. Desde outubro penso em você para isso, faz sentido?", M2]).resultado, "ok",
     "COBOL esta na oferta e na pessoa; mes e permitido");
});

await t("24 regra de formato = ob_cx_copy_formato do banco: os MESMOS 27 casos dao os MESMOS motivos", async () => {
  const casos = [
    ["Oi Ana, tudo bem?\nVi que você está na Zzt; faz sentido \"conversar\", rápido?", 600, null],
    [" \n\t ", 600, "mensagem_vazia"], ["a\u{0007}b", 600, "caractere_invalido"], ["oi \u{1F600}", 600, "emoji"],
    ["oi \u{2705}", 600, "emoji"], ["a\u{200D}b", 600, "emoji"], ["a".repeat(601), 600, "mensagem_longa"], ["a".repeat(600), 600, null],
    ["oi {first_name}", 600, "placeholder"], ["oi [Nome], tudo", 600, "placeholder"], ["oi [" + "x".repeat(41) + "]", 600, null],
    ["veja #legado", 600, "hashtag"], ["#legado", 600, "hashtag"], ["item #, ok", 600, null], ["C#9 e F#", 600, null],
    ["=SOMA(A1)", 600, "comeca_com_simbolo"], ["- oi", 600, "comeca_com_simbolo"], ["@ana oi", 600, "comeca_com_simbolo"],
    ["\toi", 600, "comeca_com_simbolo"], ["a → b – c — d “e” ‘f’ … ©", 600, null],
    // review m1 (025d): emoji de apresentacao padrao do plano basico e invisiveis
    ["Oi, tudo bem? \u{23F0} bora", 600, "emoji"], ["oi \u{231A}", 600, "emoji"], ["oi \u{25FD}", 600, "emoji"],
    ["oi \u{23E9}", 600, "emoji"], ["a\u{200B}b", 600, "caractere_invalido"], ["a\u{202E}b", 600, "caractere_invalido"],
    ["a\u{FEFF}b", 600, "caractere_invalido"],
  ];
  for (const [txt, lim, esperado] of casos) eq(edge.formatoCopy(txt, lim), esperado, JSON.stringify(txt).slice(0, 40));
});

await t("25 juiz do copy: lista sem lastro, estranho, historia, folheto e idioma reprovam; ilegivel = juiz_indisponivel", async () => {
  const marca = (o) => () => chat({ sem_lastro: [], trata_como_estranho: false, historia_inventada: false, folheto: false, idioma_certo: true, ...o }, { prompt_tokens: 1, completion_tokens: 1, cost: 0.0001 });
  for (const [o, motivo] of [[{ sem_lastro: ["usa Oracle"] }, "juiz_sem_lastro"], [{ trata_como_estranho: true }, "juiz_trata_como_estranho"],
                             [{ historia_inventada: true }, "juiz_historia_inventada"], [{ folheto: true }, "juiz_folheto"], [{ idioma_certo: false }, "juiz_idioma"]]) {
    const db = makeDb({ itens: [I1] }); makeNet({ juiz: marca(o) });
    await call(COPY_REAL);
    const r = calls(db, "ob_cx_copy_apply")[0].args.p_results[0];
    eq([r.resultado, r.motivo, r.copy], ["reprovado", motivo, undefined], motivo);
  }
  let db = makeDb({ itens: [I1] }); makeNet({ juiz: () => chat("nada de json") });
  let r = await call(COPY_REAL);
  eq(calls(db, "ob_cx_copy_apply")[0].args.p_results[0].motivo, "juiz_indisponivel");
  eq(r.body.ok, true, "ilegivel nao para a chamada (o teto e do banco: 3 -> ia_indisponivel/copy_juiz)");
  // review M1: 403 de moderacao do JUIZ e do texto da pessoa - reprovacao CONTADA, com o custo do redator
  db = makeDb({ itens: [I1] }); makeNet({ juiz: () => ({ status: 403, body: { error: { message: "Input flagged by moderation" } } }) });
  r = await call(COPY_REAL);
  const m = calls(db, "ob_cx_copy_apply")[0].args.p_results[0];
  eq([m.resultado, m.motivo, m.cost_usd, r.body.ok], ["reprovado", "moderacao", 0.009, true]);
  // review M1: juiz CORTADO (raciocinio comeu o max_tokens) e configuracao: para tudo, nao pede reinvocar
  db = makeDb({ itens: [I1] }); makeNet({ juiz: () => chat("", { prompt_tokens: 800, completion_tokens: 1200, cost: 0.0002 }) });
  r = await call(COPY_REAL);
  const k = calls(db, "ob_cx_copy_apply")[0].args.p_results[0];
  eq([k.resultado, k.motivo], ["sem_saida_util", "saida_cortada"], "registrado sem contar para a pessoa");
  eq([r.body.motivo, r.body.natureza, r.body.reinvocar, r.body.detalhe.passo], ["saida_cortada", "configuracao", false, "juiz"]);
});

await t("26 copy: 401 do OpenRouter para tudo (configuracao); lote inteiro em 429 para e pede reinvocar", async () => {
  let db = makeDb(); makeNet({ escrever: () => ({ status: 401, body: { error: { message: "bad key" } } }) });
  let r = await call(COPY_REAL);
  eq([r.body.motivo, r.body.natureza, r.body.reinvocar], ["chave_recusada", "configuracao", false]);
  eq(calls(db, "ob_cx_copy_claim").length, 1, "parou no primeiro lote");
  db = makeDb(); makeNet({ escrever: () => ({ status: 429, body: {} }) });
  r = await call(COPY_REAL);
  eq([r.body.motivo, r.body.reinvocar, r.body.action], ["http_429", true, "copy"]);
  eq(calls(db, "ob_cx_copy_apply")[0].args.p_results.map((x) => x.resultado), ["liberado", "liberado"]);
});

await t("27 copy: falha do apply nao perde o dinheiro (custo pelo caminho da rodada, purpose copy)", async () => {
  const db = makeDb({ rpc: { ob_cx_copy_apply: () => ({ error: { code: "PGRST001", message: "x" } }) } }); makeNet();
  const r = await call(COPY_REAL);
  eq(r.body.motivo, "db_indisponivel");
  const cr = calls(db, "ob_cx_ai_cost_record");
  eq([cr.length, cr[0].args.p_purpose], [2, "copy"]);
  ok(r.body.detalhe.custo_registrado_fora_do_lote_usd > 0);
});

await t("28 copy: teto de tempo - nenhum lote novo depois de 25 s", async () => {
  const db = makeDb({ itens: Array.from({ length: 12 }, (_, i) => `11111111-0000-4000-8000-0000000001${String(i).padStart(2, "0")}`) }); makeNet();
  let n = 0;   // t0 e a 1a checagem leem 1000; da 2a checagem em diante, 26 s depois
  const r = await call(COPY_REAL, undefined, () => (n++ < 2 ? 1000 : 1000 + 26_000));
  eq(calls(db, "ob_cx_copy_claim").length, 1, "um lote so: parou pelo tempo");
  eq(r.body.reinvocar, true);
});

await t("29 preencher e de UMA passada: marcador dentro do perfil nao e expandido; {{nome}} sem valor fica", async () => {
  eq(edge.preencher("A {{pessoa}} B {{nome}}", { pessoa: "tem {{oferta}} dentro", oferta: "X" }), "A tem {{oferta}} dentro B {{nome}}");
});

await t("30 limparNome: 1a palavra so de letras; emoji, titulo com ponto e vazio viram 'sem nome'", async () => {
  eq([edge.limparNome("Ana Maria"), edge.limparNome("João-Pedro"), edge.limparNome("D'Ávila"), edge.limparNome(" \u{1F600}"),
      edge.limparNome("Dr."), edge.limparNome(""), edge.limparNome(null)], ["Ana", "João-Pedro", "D'Ávila", null, null, null, null]);
});

await t("31 a acao invalida lista as tres; score continua com a falha propria (action no corpo da resposta)", async () => {
  makeDb(); makeNet();
  const r = await call({ action: "x", round_id: ROUND });
  eq([r.body.motivo, r.body.detalhe.acoes], ["acao_invalida", ["score", "voice", "copy"]]);
  eq((await call({ action: "copy", round_id: "x" })).body.action, "copy");
});

console.log(`\n${pass} ok, ${fails.length} falhas`);
if (fails.length) process.exit(1);
