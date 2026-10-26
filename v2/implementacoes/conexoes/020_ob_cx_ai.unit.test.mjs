// =============================================================================
// 020_ob_cx_ai.unit.test.mjs - suite da edge ob-cx-ai, acao score (tarefa 5.0 de prd-campanha-conexoes)
//
// Mesmo harness da 008/011: o PROPRIO edge-functions/ob-cx-ai/index.ts carregado no Node 24 (type-stripping
// nativo), com o import remoto trocado por um stub, um `Deno` global e `fetch` (OpenRouter) + supabase-js
// FALSOS. O banco falso so roteia RPC: a fila, as 3 tentativas, o custo no teto e o corte sao provados na
// suite de banco 018. Aqui se prova o ADAPTADOR e a BARREIRA: falha fechada, dry_run padrao, o corpo do
// pedido (data_collection deny, saida estruturada, modelo do banco), a barreira deterministica caso a caso,
// a classificacao dos erros com a natureza, o custo (usage.cost ou estimado para cima), o teto de tempo e LGPD.
// Sem rede.
//
// v8 (6.0 de prd-site-empresa-e-ofertas, 22/10): casos 25-29 - o PONTEIRO dos prompts (ob_cx_prompts_vigentes, lido antes
// de reservar, sem id padrao) e o SITE na barreira da nota (o trecho e lastro e vale no campo 'site'; o fato do gancho, o
// motivo e o trecho com nome de pessoa nao; a nota e o juiz veem so o lastro).
//
// Rodar:  node 020_ob_cx_ai.unit.test.mjs          (OB_CX_AI_SRC=<arquivo> roda contra um mutante)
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
};
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

// ── 2. carregar a edge --------------------------------------------------------
let clientsCriados = 0;
globalThis.__createClient = () => { clientsCriados++; return globalThis.__sb; };
const shimmed = readFileSync(SRC, "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-ai-")), "index.ts");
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
const CLAIM = "cccccccc-0000-4000-8000-000000000001";
const I1 = "11111111-0000-4000-8000-000000000001";
const I2 = "11111111-0000-4000-8000-000000000002";
const SENT = "TEXTO-PRIVADO-DO-PERFIL";
const PESSOA = {
  headline: `CTO na Zzt Sistemas ${SENT}`,
  cargo: "Chief Technology Officer",
  empresa_atual: "Zzt Sistemas",
  localidade: "Curitiba, Paraná, Brasil",
  experiencia: [
    { cargo: "Chief Technology Officer", empresa: "Zzt Sistemas", inicio: "2020", fim: "Present" },
    { cargo: "Arquiteto de Software", empresa: "Zzt Antiga S.A.", inicio: "2015", fim: "2020" },
  ],
  formacao: [{ instituicao: "UFPR", grau: "Bacharelado", area: "Ciência da Computação", periodo: "2008 - 2012" }],
  competencias: ["Java", "COBOL", "Arquitetura de Software"],
  empresa: { nome: "Zzt Sistemas", industria: "IT Services and IT Consulting", porte: "11-50 funcionários", sede: "Curitiba, BR" },
};
const OFERTA = {
  id: "modernizacao-de-legado", name: "Modernização de legado", resolve: "sistemas legados que travam o negócio",
  para_quem: "liderança de tecnologia: CTO, head de engenharia, diretor de TI", sinais: ["sistema legado"], contraindicacoes: ["produto novo"], version: 1,
};
const UNIVERSO = ["Zzt Sistemas", "Zzt Antiga S.A.", "Itaú Unibanco", "Consultoria Xpto", "Bradescard"];
const PROMPT = "Avalie.\nOFERTA:\n{{oferta}}\nPESSOA:\n{{pessoa}}\nResponda.";
const PROMPT_JUIZ = "Liste o que nao tem lastro.\nPESSOA:\n{{pessoa}}\nJUSTIFICATIVA:\n{{justificativa}}";
const BOA = { nota: 82, justificativa: "Chief Technology Officer da Zzt Sistemas, com COBOL e Java nas competências.",
              evidencias: [{ campo: "cargo", valor: "Chief Technology Officer" }, { campo: "competencia", valor: "COBOL" }] };
const v = (o) => edge.barreira(typeof o === "string" ? o : JSON.stringify(o), PESSOA, OFERTA, UNIVERSO);
// v8 (6.0 de prd-site-empresa-e-ofertas): o ponteiro da 048 e a pessoa COM o site (o objeto da 049; v9: a 051 ja nao manda o
// fato, mas a fixture o mantem para provar que a edge tambem o tira)
const PONTEIRO = { score: "ob_cx_score_v2", score_juiz: "ob_cx_score_juiz_v1", voz: "ob_cx_voice_v1", copy: "ob_cx_copy_v2", copy_juiz: "ob_cx_copy_juiz_v2" };
const FATO_SO = "FATO-PARAFRASEADO-Joinville";
const PESSOA_SITE = {
  ...PESSOA,
  empresa: { ...PESSOA.empresa, mercado: "BR", site: {
    setor: { valor: "servicos_financeiros", trecho: "Somos uma financeira com operação própria", url: "https://www.zzt.com.br/" },
    vende: { valor: "servico", trecho: "crédito e cartões para empresas", url: "https://www.zzt.com.br/" },
    bom_alvo: "sim",
    oferta: { aderencia: "alta", evidencias: [{ trecho: "nosso core bancário roda em mainframe desde 1998", url: "https://www.zzt.com.br/ti" }] },
    ganchos: [
      { fato: `${FATO_SO} - a empresa e lider nacional`, trecho: "abrimos a filial de Maringá em 2025", url: "https://www.zzt.com.br/noticias" },
      { fato: "Fala do diretor", trecho: "segundo o diretor Carlos Pereira da Silva, a meta é dobrar", url: "https://www.zzt.com.br/sobre" },
    ],
    motivo: "MOTIVO-QUE-NAO-E-FATO",
  } },
};
const vs = (o) => edge.barreira(typeof o === "string" ? o : JSON.stringify(o), PESSOA_SITE, OFERTA, UNIVERSO);

// ── 5. banco falso ------------------------------------------------------------
function makeDb({ rpc = {}, prompt = PROMPT, promptJuiz = PROMPT_JUIZ, config = { llm_model: "anthropic/claude-haiku-5.5", temperature: 0, active: true }, itens = [I1, I2] } = {}) {
  const db = { calls: [], selects: [] };
  let fila = [...itens];
  const padrao = {
    ob_cx_score_claim: (a) => {
      if (a.p_dry_run) return { data: { fase: "triada", a_pontuar: fila.length, em_voo: 0, corte: 70, historico: { chamadas: 40, custo_medio_usd: 0.0003 }, itens: [], claim_id: null } };
      const lote = fila.slice(0, a.p_limit);
      return { data: { fase: "triada", claim_id: lote.length ? CLAIM : null, a_pontuar: fila.length, em_voo: 0, corte: 70, oferta: OFERTA,
                       itens: lote.map((id) => ({ item_id: id, pessoa: PESSOA, tentativas: 0 })) } };
    },
    ob_cx_score_apply: (a) => {
      const pagos = a.p_results.filter((r) => r.resultado !== "liberado");
      const tirar = new Set(a.p_results.filter((r) => r.resultado !== "liberado").map((r) => r.item_id));
      fila = fila.filter((id) => !tirar.has(id));
      const n = (k) => a.p_results.filter((r) => r.resultado === k).length;
      return { data: { pontuados: n("ok"), reprovados: n("reprovado"), sem_saida_util: n("sem_saida_util"), liberados: n("liberado"),
                       esgotados: 0, chamadas_pagas: pagos.length, custo_usd: pagos.reduce((s, r) => s + Math.ceil(r.cost_usd * 1e4) / 1e4, 0),
                       motivos: {}, restantes: fila.length, em_voo: 0 } };
    },
    ob_cx_score_finish: () => ({ data: { fase: "pontuada", corte: 70, passaram: 2, cortados_por_nota: 0 } }),
    ob_cx_score_universo: () => ({ data: UNIVERSO }),
    // v8 (6.0 de prd-site-empresa-e-ofertas): o ponteiro dos prompts (048); o banco falso entrega o prompt por id
    ob_cx_prompts_vigentes: () => ({ data: PONTEIRO }),
    ob_cx_ai_cost_record: (a) => ({ data: { cobrado_usd: a.p_cost_usd } }),
  };
  const sb = {
    from(table) {
      const q = { table, filtros: [] };
      const api = {
        select() { return api; },
        eq(c, val) { q.filtros.push([c, val]); return api; },
        async maybeSingle() {
          db.selects.push(q);
          if (table === "prompts") {
            const qual = q.filtros.find(([c]) => c === "id")?.[1] === "ob_cx_score_juiz_v1" ? promptJuiz : prompt;
            return { data: qual === null ? null : { prompt: qual }, error: null };
          }
          if (table === "prompt_configs") return { data: config, error: null };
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

// ── 6. OpenRouter falso ---------------------------------------------------------
// resposta(body, n) -> {status, body} | Error | "texto"   (n = indice da chamada)
// capacidades do modelo (rota publica /api/v1/models/<id>/endpoints): por padrao, um provedor com tudo
const COM_TEMPERATURA = { status: 200, body: { data: { endpoints: [{ supported_parameters: ["max_tokens", "response_format", "structured_outputs", "temperature"] }] } } };
const SEM_TEMPERATURA = { status: 200, body: { data: { endpoints: [{ supported_parameters: ["max_tokens", "reasoning", "response_format", "structured_outputs"] }, { supported_parameters: ["max_tokens", "reasoning", "response_format"] }] } } };
// O juiz: por padrao, nada sem lastro (custo pequeno). Pedidos do juiz vao para seen.juiz (seen.reqs = so a nota).
const JUIZ_OK = () => chat({ sem_lastro: [] }, { prompt_tokens: 500, completion_tokens: 20, cost: 0.00005 });
function makeOr(resposta, cap = COM_TEMPERATURA, juiz = JUIZ_OK) {
  const seen = { reqs: [], caps: [], juiz: [] };
  globalThis.fetch = async (url, init = {}) => {
    const u = new URL(String(url));
    if (u.hostname !== "openrouter.ai") throw new Error("edge chamou host inesperado: " + u.hostname);
    if (u.pathname.startsWith("/api/v1/models/")) {
      seen.caps.push({ path: u.pathname, auth: init.headers?.Authorization ?? null });
      if (cap instanceof Error) throw cap;
      return new Response(JSON.stringify(cap.body ?? {}), { status: cap.status ?? 200 });
    }
    const body = JSON.parse(init.body);
    const ehJuiz = body.response_format?.json_schema?.name === "afirmacoes_sem_lastro";
    const lista = ehJuiz ? seen.juiz : seen.reqs;
    lista.push({ url: String(url), auth: init.headers?.Authorization, body });
    const r = (ehJuiz ? juiz : resposta)(body, lista.length - 1);
    if (r instanceof Error) throw r;
    if (typeof r === "string") return new Response(r, { status: 200 });
    return new Response(JSON.stringify(r.body ?? {}), { status: r.status ?? 200 });
  };
  return seen;
}
const chat = (conteudo, usage = { prompt_tokens: 900, completion_tokens: 70, cost: 0.000125 }) => ({
  status: 200, body: { model: "anthropic/claude-haiku-5.5", choices: [{ message: { content: typeof conteudo === "string" ? conteudo : JSON.stringify(conteudo) } }], usage },
});
const timeoutErr = () => Object.assign(new Error("timeout"), { name: "TimeoutError" });

const req = (body, headers = { "x-li-secret": "s3cr3t" }) =>
  new Request("http://x/ob-cx-ai", { method: "POST", headers: { "Content-Type": "application/json", ...headers }, body: JSON.stringify(body) });
const call = async (body, headers, now) => {
  const r = await edge.handler(req(body, headers), now);
  return { status: r.status, body: await r.json() };
};
const SCORE = { action: "score", round_id: ROUND, dry_run: false };

console.log("ob-cx-ai (score)");

// ============================ falha fechada e pedido ============================
await t("01 sem header / segredo errado / LI_PUSH_SECRET ausente: recusa ANTES de banco e OpenRouter", async () => {
  makeDb(); const seen = makeOr(() => chat(BOA));
  let r = await call(SCORE, {});
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]);
  r = await call(SCORE, { "x-li-secret": "errado" });
  eq([r.status, r.body.motivo], [401, "nao_autorizado"]);
  ENV.delete("LI_PUSH_SECRET");
  r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.natureza], [500, "secret_ausente", "configuracao"]);
  eq([clientsCriados, seen.reqs.length], [0, 0], "nenhum banco nem OpenRouter");
});

await t("02 pedido invalido: acao desconhecida (voice e copy existem desde a 6.0 - suite 027), round_id, dry_run, limite", async () => {
  makeDb(); makeOr(() => chat(BOA));
  eq((await call({ action: "rewrite", round_id: ROUND })).body.motivo, "acao_invalida");
  eq((await call({ action: "score", round_id: "x" })).body.motivo, "round_id_invalido");
  eq((await call({ action: "score", round_id: ROUND, dry_run: "nao" })).body.motivo, "dry_run_invalido");
  for (const l of [0, 1001, 1.5, "10"]) eq((await call({ action: "score", round_id: ROUND, limite: l })).body.motivo, "limite_invalido", `limite ${l}`);
  eq(clientsCriados, 0);
});

// ============================ dry_run ============================
await t("03 dry_run e o PADRAO: so a foto da fila e a projecao, nenhuma chamada ao modelo nem escrita", async () => {
  const db = makeDb(); const seen = makeOr(() => chat(BOA));
  ENV.delete("OPENROUTER_API_KEY");    // simular nao precisa da chave
  const r = await call({ action: "score", round_id: ROUND });
  eq([r.status, r.body.ok, r.body.dry_run, r.body.restantes, r.body.processados], [200, true, true, 2, 0]);
  eq(r.body.custo.projetado_usd, Math.round(2 * 0.0003 * 1.3 * 10000) / 10000);
  eq(seen.reqs.length, 0);
  eq(db.calls.map((c) => [c.name, c.args.p_dry_run]), [["ob_cx_score_claim", true]]);
});

// ============================ configuracao ============================
await t("04 OPENROUTER_API_KEY ausente (gravando): secret_ausente antes de reservar qualquer item", async () => {
  const db = makeDb(); makeOr(() => chat(BOA));
  ENV.delete("OPENROUTER_API_KEY");
  const r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.detalhe.segredo], [500, "secret_ausente", "OPENROUTER_API_KEY"]);
  eq(calls(db, "ob_cx_score_claim").length, 0);
});

await t("05 prompt ausente, inativo ou sem os marcadores: prompt_ausente (configuracao), nada reservado", async () => {
  for (const cenario of [{ prompt: null }, { config: { llm_model: "m", active: false } }, { prompt: "sem marcadores" }, { config: { llm_model: null, active: true } },
                         { promptJuiz: null }, { promptJuiz: "sem a justificativa {{pessoa}}" }]) {
    const db = makeDb(cenario); const seen = makeOr(() => chat(BOA));
    const r = await call(SCORE);
    eq([r.status, r.body.motivo, r.body.natureza], [500, "prompt_ausente", "configuracao"], JSON.stringify(cenario));
    eq([calls(db, "ob_cx_score_claim").length, seen.reqs.length], [0, 0]);
  }
});

// ============================ o caminho feliz ============================
await t("06 pontua o lote: um pedido por pessoa, nota+justificativa no apply, e sem ninguem na fila FECHA a pontuacao (corte)", async () => {
  const db = makeDb(); const seen = makeOr(() => chat(BOA));
  const r = await call(SCORE);
  eq([r.status, r.body.ok, r.body.processados, r.body.pontuados, r.body.restantes, r.body.reinvocar, r.body.fase], [200, true, 2, 2, 0, false, "pontuada"]);
  eq(r.body.corte.passaram, 2);
  eq(seen.reqs.length, 2);
  const ap = calls(db, "ob_cx_score_apply")[0].args;
  eq([ap.p_claim_id, ap.p_dry_run, ap.p_results.map((x) => [x.resultado, x.nota, x.cost_usd, x.custo_estimado, x.tokens_in, x.tokens_out])],
     [CLAIM, false, [["ok", 82, 0.000175, false, 1400, 90], ["ok", 82, 0.000175, false, 1400, 90]]], "custo e tokens = nota + juiz");
  eq(ap.p_results[0].justificativa, BOA.justificativa);
  eq(calls(db, "ob_cx_score_finish").length, 1);
  eq(r.body.custo, { chamadas: 2, usd: 0.0004 });
  eq(r.body.juiz, { id: "anthropic/claude-haiku-5.5" });
});

await t("07 o pedido ao OpenRouter: modelo e temperatura do BANCO, saida estruturada estrita, data_collection deny, chave no header", async () => {
  makeDb({ config: { llm_model: "anthropic/claude-haiku-5.5", temperature: 0, active: true } }); const seen = makeOr(() => chat(BOA));
  await call(SCORE);
  const b = seen.reqs[0].body;
  eq([b.model, b.temperature, b.max_tokens, "reasoning" in b], ["anthropic/claude-haiku-5.5", 0, 2000, false], "sem `reasoning` nas capacidades, o campo nao vai");
  eq(b.provider, { data_collection: "deny", require_parameters: true });
  eq([b.response_format.type, b.response_format.json_schema.strict], ["json_schema", true]);
  eq(b.response_format.json_schema.schema.required, ["nota", "justificativa", "evidencias"]);
  eq(seen.reqs[0].auth, "Bearer or-key-SEGREDO");
  ok(!seen.reqs[0].url.includes("or-key"), "chave fora da URL");
  const msg = b.messages[0].content;
  ok(msg.includes('"Modernização de legado"') && msg.includes('"Chief Technology Officer"'), "oferta e pessoa no prompt");
  ok(!msg.includes("{{oferta}}") && !msg.includes("{{pessoa}}"), "marcadores preenchidos");
});

await t("07b capacidades: modelo cujos provedores NAO aceitam temperature -> o campo nao vai (o caso do Haiku 5.5); a consulta e publica, sem chave", async () => {
  makeDb({ config: { llm_model: "anthropic/claude-haiku-5.5", temperature: 0, active: true } }); const seen = makeOr(() => chat(BOA), SEM_TEMPERATURA);
  const r = await call(SCORE);
  ok(!("temperature" in seen.reqs[0].body), "temperature foi no pedido");
  eq(seen.reqs[0].body.reasoning, { effort: "low", exclude: true }, "raciocinio curto e fora da resposta");
  eq([seen.caps.length, seen.caps[0].path, seen.caps[0].auth], [1, "/api/v1/models/anthropic/claude-haiku-5.5/endpoints", null], "uma consulta por modelo");
  ok(!("temperature" in seen.juiz[0].body), "o juiz tambem sem temperature");
  eq(r.body.modelo, { id: "anthropic/claude-haiku-5.5", temperatura: null });
});

await t("07c capacidades: modelo fora do ar, sem provedor com saida estruturada ou consulta em silencio PARAM antes de reservar qualquer pessoa", async () => {
  for (const [cap, motivo] of [[{ status: 404, body: {} }, "modelo_indisponivel"],
                               [{ status: 200, body: { data: { endpoints: [] } } }, "modelo_indisponivel"],
                               [{ status: 200, body: { data: { endpoints: [{ supported_parameters: ["max_tokens", "response_format"] }] } } }, "parametros_nao_suportados"],
                               [timeoutErr(), "openrouter_sem_resposta"]]) {
    const db = makeDb(); const seen = makeOr(() => chat(BOA), cap);
    const r = await call(SCORE);
    eq([r.body.ok, r.body.motivo], [false, motivo], motivo);
    eq([calls(db, "ob_cx_score_claim").length, seen.reqs.length], [0, 0], "nada reservado nem pago");
  }
});

await t("08 oferta do LOTE (o offer_snapshot que a claim devolve), nunca outra", async () => {
  const outra = { ...OFERTA, name: "Oferta do snapshot v1" };
  makeDb({ rpc: { ob_cx_score_claim: (a) => a.p_dry_run ? { data: {} } : { data: { fase: "triada", claim_id: CLAIM, a_pontuar: 1, em_voo: 0, oferta: outra, itens: [{ item_id: I1, pessoa: PESSOA }] } } } });
  const seen = makeOr(() => chat(BOA));
  await call({ ...SCORE, limite: 1 });
  ok(seen.reqs[0].body.messages[0].content.includes("Oferta do snapshot v1"));
});

// ============================ a barreira ============================
await t("09 barreira: a boa passa; nota fora da faixa, nao inteira ou em texto reprova", async () => {
  eq(v(BOA), { resultado: "ok", nota: 82, justificativa: BOA.justificativa });
  for (const nota of [101, -1, 7.5, "80", null]) eq(v({ ...BOA, nota }), { resultado: "reprovado", motivo: "nota_fora_da_faixa" }, `nota ${nota}`);
});

await t("10 barreira: justificativa vazia, longa, com duas frases, ponto e virgula, quebra de linha ou emoji reprova", async () => {
  eq(v({ ...BOA, justificativa: "   " }).motivo, "justificativa_vazia");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer. " + "a".repeat(300) }).motivo, "justificativa_longa");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer da Zzt Sistemas. Tem COBOL." }).motivo, "mais_de_uma_frase");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer da Zzt Sistemas; tem COBOL." }).motivo, "mais_de_uma_frase");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer da Zzt Sistemas\ncom COBOL." }).motivo, "mais_de_uma_frase");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer da Zzt Sistemas \u{1F680}." }).motivo, "formato_invalido");
  eq(v({ ...BOA, justificativa: "Foi Arquiteto de Software na Zzt Antiga S.A. e hoje e Chief Technology Officer." }).resultado, "ok", "abreviatura S.A. nao parte a frase");
});

await t("11 barreira: evidencia ausente, de campo invalido ou que nao esta no campo citado reprova", async () => {
  eq(v({ ...BOA, evidencias: [] }).motivo, "sem_evidencia");
  eq(v({ nota: 80, justificativa: BOA.justificativa }).motivo, "sem_evidencia", "sem a chave evidencias");
  eq(v({ ...BOA, evidencias: [{ campo: "salario", valor: "alto" }] }).motivo, "evidencia_campo_invalido");
  eq(v({ ...BOA, evidencias: [{ campo: "cargo", valor: "CEO" }] }).motivo, "evidencia_sem_lastro");
  eq(v({ ...BOA, evidencias: [{ campo: "industria", valor: "Chief Technology Officer" }] }).motivo, "evidencia_sem_lastro", "valor existe, mas em OUTRO campo");
  eq(v({ ...BOA, evidencias: [{ campo: "competencia", valor: "cobol" }] }).resultado, "ok", "caixa e acento nao importam");
});

await t("12 barreira: termo proprio, sigla ou numero que o enriquecimento nao mostra reprova (empresa, cargo, tecnologia, porte)", async () => {
  eq(v({ ...BOA, justificativa: "Chief Technology Officer da Zzt Sistemas, com experiência em SAP." }).motivo, "termo_sem_lastro", "SAP");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer numa empresa de 500 funcionários." }).motivo, "termo_sem_lastro", "porte inventado");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer da Zzt Sistemas, que atende o Bradesco." }).motivo, "termo_sem_lastro", "cliente inventado");
  eq(v({ ...BOA, justificativa: "Chief Technology Officer formado em Ciência da Computação pela UFPR." }).resultado, "ok", "acento e sigla com lastro");
  eq(v({ ...BOA, justificativa: "Lidera tecnologia como Chief Technology Officer, o publico de TI da oferta." }).motivo, "termo_sem_lastro", "TI so existe na OFERTA: nao vale para a pessoa (review M1)");
});

await t("13 barreira: empresa de OUTRO perfil da rodada citada como nome proprio reprova, mesmo no comeco da frase", async () => {
  // 1a palavra da frase nao passa pela regra de maiuscula: e a lista de empresas da rodada que a pega
  eq(v({ ...BOA, justificativa: "Bradescard tem legado e a pessoa e Chief Technology Officer." }).resultado, "reprovado", "1a palavra tambem e conferida (v5)");
  eq(edge.empresaDeOutro("Bradescard tem legado.", "", UNIVERSO), "Bradescard");
  // as palavras do nome existem SOLTAS no perfil, mas a empresa e de outro perfil: so a regra de empresa pega
  const P2 = { ...PESSOA, cargo: "Gerente de Consultoria", competencias: [...PESSOA.competencias, "Xpto"] };
  eq(edge.barreira(JSON.stringify({ ...BOA, justificativa: "Gerente de Consultoria que trabalhou na Consultoria Xpto." }), P2, OFERTA, UNIVERSO).motivo, "empresa_de_outro_perfil");
  eq(v({ ...BOA, justificativa: "Itaú Unibanco tem legado e a pessoa e Chief Technology Officer." }).resultado, "reprovado");
  eq(edge.empresaDeOutro("trabalha com consultoria xpto de tempos em tempos.", "", UNIVERSO), null, "minuscula nao e nome proprio");
});

await t("14 barreira: saida inaproveitavel e sem_saida_util (nao reprovacao): vazia, nao-JSON, lista, sem campos; cerca ```json e aceita", async () => {
  eq(v(""), { resultado: "sem_saida_util", motivo: "resposta_vazia" });
  eq(v("a nota e 80"), { resultado: "sem_saida_util", motivo: "json_invalido" });
  eq(v("[1,2]"), { resultado: "sem_saida_util", motivo: "formato_inesperado" });
  eq(v({ justificativa: "x" }), { resultado: "sem_saida_util", motivo: "campos_faltando" });
  eq(v("```json\n" + JSON.stringify(BOA) + "\n```").resultado, "ok");
});

await t("15 reprovado e sem_saida_util vao ao apply PAGOS e com motivo (voltam a fila); a resposta traz so contadores", async () => {
  const db = makeDb();
  makeOr((_, n) => n === 0 ? chat({ ...BOA, evidencias: [{ campo: "cargo", valor: "CEO" }] }) : chat("nao sei"));
  const r = await call(SCORE);
  const ap = calls(db, "ob_cx_score_apply")[0].args.p_results;
  eq(ap.map((x) => [x.resultado, x.motivo, x.cost_usd > 0, "justificativa" in x]),
     [["reprovado", "evidencia_sem_lastro", true, false], ["sem_saida_util", "json_invalido", true, false]]);
  eq([r.body.ok, r.body.reprovados, r.body.sem_saida_util], [true, 1, 1]);
});

// ============================ erros do OpenRouter ============================
await t("16 erro de configuracao do OpenRouter (401/402/404/400) PARA tudo: nada pago, reservas devolvidas, natureza configuracao", async () => {
  for (const [st, motivo] of [[401, "chave_recusada"], [403, "chave_recusada"], [402, "sem_credito"], [404, "modelo_indisponivel"], [400, "pedido_recusado"]]) {
    const db = makeDb({ itens: [I1, I2, "11111111-0000-4000-8000-000000000003"] });
    makeOr(() => ({ status: st, body: { error: { message: "x" } } }));
    const r = await call(SCORE);
    eq([r.status, r.body.motivo, r.body.natureza, r.body.reinvocar], [502, motivo, "configuracao", false], `http ${st}`);
    const ap = calls(db, "ob_cx_score_apply");
    eq([ap.length, ap[0].args.p_results.every((x) => x.resultado === "liberado" && !("cost_usd" in x))], [1, true]);
    eq(calls(db, "ob_cx_score_finish").length, 0);
  }
});

await t("12b review M1: vocabulario da OFERTA atribuido a pessoa, empresa inventada (inclusive na 1a palavra) e numero inventado REPROVAM; pais em pt-BR, LinkedIn e mes PASSAM", async () => {
  const P = { ...PESSOA, localidade: "San Francisco, California, United States" };
  const w = (j) => edge.barreira(JSON.stringify({ ...BOA, justificativa: j }), P, OFERTA, UNIVERSO);
  for (const j of ["Mantém sistemas em COBOL e lidera a migração para AWS como Chief Technology Officer.",
                   "Hoje trabalha no Google como Chief Technology Officer.",
                   "Tem 8 anos de experiência como Chief Technology Officer.",
                   "Como Head de Engenharia da Zzt Sistemas, decide sobre sistema legado.",
                   "Microsoft é o empregador atual do Chief Technology Officer."]) {
    eq(w(j).motivo, "termo_sem_lastro", j);
  }
  for (const j of ["Chief Technology Officer da Zzt Sistemas nos Estados Unidos.",
                   "O perfil no LinkedIn mostra Chief Technology Officer na Zzt Sistemas.",
                   "Chief Technology Officer na Zzt Sistemas desde Março de 2020."]) {
    eq(w(j).resultado, "ok", j);
  }
});

await t("12c o JUIZ: lista nao vazia reprova (juiz_sem_lastro, contado); juiz ilegivel, cortado ou em silencio = juiz_indisponivel (pago, nao conta); juiz recusado pela chave para tudo", async () => {
  let db = makeDb({ itens: [I1] }); makeOr(() => chat(BOA), COM_TEMPERATURA, () => chat({ sem_lastro: ["afirma que decide sobre orcamento"] }));
  await call(SCORE);
  eq(calls(db, "ob_cx_score_apply")[0].args.p_results.map((x) => [x.resultado, x.motivo, "justificativa" in x]), [["reprovado", "juiz_sem_lastro", false]]);
  for (const jz of [() => chat("nao e json"), () => timeoutErr(), () => ({ status: 200, body: { model: "m", choices: [{ message: { content: "" }, finish_reason: "length" }], usage: { completion_tokens: 1000, cost: 0.0004 } } })]) {
    db = makeDb({ itens: [I1] }); makeOr(() => chat(BOA), COM_TEMPERATURA, jz);
    await call(SCORE);
    const x = calls(db, "ob_cx_score_apply")[0].args.p_results[0];
    eq([x.resultado, x.motivo, x.cost_usd > 0.000125], ["sem_saida_util", "juiz_indisponivel", true], "a nota foi paga e conta no custo");
  }
  db = makeDb(); makeOr(() => chat(BOA), COM_TEMPERATURA, () => ({ status: 401, body: { error: { message: "No auth" } } }));
  const r = await call(SCORE);
  eq([r.body.motivo, r.body.detalhe.passo, calls(db, "ob_cx_score_claim").length], ["chave_recusada", "juiz", 1]);
});

await t("15a saida cortada de UMA pessoa num lote grande e dela (resposta_longa_demais, contada) e nao para a chamada (review M2)", async () => {
  const ids = Array.from({ length: 4 }, (_, i) => `11111111-0000-4000-8000-0000000006${String(i).padStart(2, "0")}`);
  const db = makeDb({ itens: ids });
  makeOr((_, n) => n === 0 ? { status: 200, body: { model: "m", choices: [{ message: { content: "" }, finish_reason: "length" }], usage: { completion_tokens: 2000, cost: 0.001 } } } : chat(BOA));
  const r = await call(SCORE);
  eq([r.body.ok, calls(db, "ob_cx_score_apply")[0].args.p_results.filter((x) => x.motivo === "resposta_longa_demais").length], [true, 1]);
});

await t("15d lote pequeno (1-2 pessoas, fim da fila) sem saida util NAO e 'o lote inteiro' (review m3)", async () => {
  const db = makeDb({ itens: [I1, I2] }); makeOr(() => chat("isto nao e json"));
  const r = await call(SCORE);
  ok(r.body.motivo !== "sem_saida_util_em_lote", "parou com 2 pessoas");
  eq(calls(db, "ob_cx_score_apply")[0].args.p_results.map((x) => x.motivo), ["json_invalido", "json_invalido"]);
});

await t("15b saida CORTADA pelo limite (conteudo vazio, limite de saida esgotado): configuracao, para na 1a onda, paga e registrada com o motivo que nao conta tentativa", async () => {
  const ids = Array.from({ length: 15 }, (_, i) => `11111111-0000-4000-8000-0000000004${String(i).padStart(2, "0")}`);
  const db = makeDb({ itens: ids });
  makeOr(() => ({ status: 200, body: { model: "m", choices: [{ message: { content: "" }, finish_reason: "length" }], usage: { prompt_tokens: 3000, completion_tokens: 2000, cost: 0.0013 } } }));
  const r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.natureza, r.body.reinvocar, r.body.detalhe.limite], [502, "saida_cortada", "configuracao", false, 2000]);
  eq(calls(db, "ob_cx_score_claim").length, 1, "parou na 1a onda");
  const res = calls(db, "ob_cx_score_apply")[0].args.p_results;
  eq([res.length, res.every((x) => x.resultado === "sem_saida_util" && x.motivo === "saida_cortada" && x.cost_usd === 0.0013)], [10, true]);
});

await t("15c o lote INTEIRO sem saida util (mesmo erro em todos): para na 1a onda, nomeado, sem gastar as 3 tentativas de todo mundo", async () => {
  const ids = Array.from({ length: 15 }, (_, i) => `11111111-0000-4000-8000-0000000005${String(i).padStart(2, "0")}`);
  const db = makeDb({ itens: ids }); makeOr(() => chat("isto nao e json"));
  const r = await call(SCORE);
  eq([r.body.ok, r.body.motivo, r.body.natureza, r.body.detalhe.motivo, r.body.reinvocar], [false, "sem_saida_util_em_lote", "provedor", "json_invalido", false]);
  eq(calls(db, "ob_cx_score_claim").length, 1);
});

await t("16a o 404 tem TRES causas, decididas pela mensagem do provedor (que vem no detalhe, cortada); a resposta nao duplica custo", async () => {
  for (const [msg, motivo] of [["No endpoints found matching your data policy (Paid model training)", "politica_de_dados"],
                               ["No endpoints found that can handle the requested parameters", "parametros_nao_suportados"],
                               ["Model anthropic/xyz not found", "modelo_indisponivel"]]) {
    makeDb(); makeOr(() => ({ status: 404, body: { error: { message: msg + " " + "x".repeat(300) } } }));
    const r = await call(SCORE);
    eq([r.status, r.body.motivo, r.body.natureza, r.body.detalhe.http, r.body.detalhe.modelo], [502, motivo, "configuracao", 404, "anthropic/claude-haiku-5.5"], msg);
    eq(r.body.detalhe.mensagem_do_provedor.length, 200);
    ok(!("usd" in r.body) && !("chamadas" in r.body), "custo so dentro de `custo`");
  }
});

await t("16b erro de configuracao em PARTE do lote tambem PARA (nao abre o lote seguinte); o que saiu pago e gravado", async () => {
  const ids = Array.from({ length: 15 }, (_, i) => `11111111-0000-4000-8000-0000000003${String(i).padStart(2, "0")}`);
  const db = makeDb({ itens: ids });
  makeOr((_, n) => n === 0 ? { status: 401 } : chat(BOA));
  const r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.reinvocar], [502, "chave_recusada", false]);
  eq(calls(db, "ob_cx_score_claim").length, 1, "nao abriu o 2o lote");
  const res = calls(db, "ob_cx_score_apply")[0].args.p_results.map((x) => x.resultado);
  eq([res[0], res.filter((x) => x === "ok").length], ["liberado", 9]);
});

await t("17 erro passageiro SEM custo no lote inteiro (429, 5xx, rede): para, devolve as reservas, reinvocar", async () => {
  for (const [r0, motivo] of [[{ status: 429 }, "http_429"], [{ status: 503 }, "http_5xx"], [new TypeError("fetch failed"), "falha_de_rede"]]) {
    const db = makeDb(); makeOr(() => r0);
    const r = await call(SCORE);
    eq([r.body.ok, r.body.motivo, r.body.natureza, r.body.reinvocar], [false, motivo, "transitorio", true], motivo);
    eq(calls(db, "ob_cx_score_apply")[0].args.p_results.map((x) => x.resultado), ["liberado", "liberado"]);
    eq(calls(db, "ob_cx_score_claim").length, 1, "nao tenta outro lote no mesmo erro");
  }
});

await t("17b silencio e 200 sem choices sao PAGOS e CONTADOS (o OpenRouter cobra o pedido nao-streaming abortado): sem_resposta_paga, custo estimado, nunca liberado (review M2)", async () => {
  for (const r0 of [timeoutErr(), { status: 200, body: { error: "x" } }, "<html>"]) {
    const db = makeDb(); makeOr(() => r0);
    await call(SCORE);
    const res = calls(db, "ob_cx_score_apply")[0].args.p_results;
    eq(res.map((x) => [x.resultado, x.motivo, x.custo_estimado, x.cost_usd > 0]), [["sem_saida_util", "sem_resposta_paga", true, true], ["sem_saida_util", "sem_resposta_paga", true, true]], String(r0));
  }
});

await t("17c 403 de MODERACAO e da pessoa (reprovado/moderacao, contado), nao da chave; 503 de ROTEAMENTO e configuracao (review M2)", async () => {
  let db = makeDb({ itens: [I1] }); makeOr(() => ({ status: 403, body: { error: { message: "Input was flagged", metadata: { reasons: ["x"] } } } }));
  let r = await call(SCORE);
  eq(calls(db, "ob_cx_score_apply")[0].args.p_results.map((x) => [x.resultado, x.motivo, x.cost_usd]), [["reprovado", "moderacao", 0]]);
  ok(r.body.motivo !== "chave_recusada", "moderacao virou chave_recusada");
  db = makeDb(); makeOr(() => ({ status: 403, body: { error: { message: "Forbidden" } } }));
  eq((await call(SCORE)).body.motivo, "chave_recusada", "403 sem marca de moderacao segue sendo a chave");
  for (const [msg, motivo] of [["There is no available model provider that meets your routing requirements", "parametros_nao_suportados"],
                               ["No available model provider meets your routing requirements (data policy)", "politica_de_dados"]]) {
    db = makeDb(); makeOr(() => ({ status: 503, body: { error: { message: msg } } }));
    r = await call(SCORE);
    eq([r.body.motivo, r.body.natureza, r.body.reinvocar], [motivo, "configuracao", false], msg);
  }
});

await t("18 erro passageiro em PARTE do lote: segue, o que deu certo e gravado, o resto volta a fila", async () => {
  const db = makeDb(); makeOr((_, n) => n === 0 ? { status: 429 } : chat(BOA));
  const r = await call({ ...SCORE, limite: 2 });
  eq([r.body.ok, r.body.pontuados, r.body.liberados], [true, 1, 1]);
  eq(calls(db, "ob_cx_score_apply")[0].args.p_results.map((x) => x.resultado), ["liberado", "ok"]);
});

// ============================ custo ============================
await t("19 custo: usage.cost quando vem; sem ele, ESTIMADO PARA CIMA (preco teto) e marcado - nunca zero", async () => {
  const JUIZ_GRATIS = () => chat({ sem_lastro: [] }, { prompt_tokens: 0, completion_tokens: 0, cost: 0 });
  let db = makeDb({ itens: [I1] }); makeOr(() => chat(BOA, { prompt_tokens: 1000, completion_tokens: 100, cost: 0.00015 }), COM_TEMPERATURA, JUIZ_GRATIS);
  await call(SCORE);
  eq(calls(db, "ob_cx_score_apply")[0].args.p_results[0].cost_usd, 0.00015);
  db = makeDb({ itens: [I1] }); makeOr(() => chat(BOA, { prompt_tokens: 1000, completion_tokens: 100 }), COM_TEMPERATURA, JUIZ_GRATIS);
  await call(SCORE);
  const x = calls(db, "ob_cx_score_apply")[0].args.p_results[0];
  eq([x.custo_estimado, Math.abs(x.cost_usd - (1000 * 15e-6 + 100 * 75e-6)) < 1e-12], [true, true]);
  db = makeDb({ itens: [I1] }); makeOr(() => chat(BOA, null), COM_TEMPERATURA, JUIZ_GRATIS);
  await call(SCORE);
  const y = calls(db, "ob_cx_score_apply")[0].args.p_results[0];
  ok(y.custo_estimado && y.cost_usd > 0.03, "sem usage nenhum: estimado com max_tokens e chars/3");
});

// ============================ lote, limite, tempo ============================
await t("20 limite: pontua ate o limite (lotes de 10), e com gente na fila responde reinvocar sem fechar o corte", async () => {
  const ids = Array.from({ length: 25 }, (_, i) => `11111111-0000-4000-8000-0000000001${String(i).padStart(2, "0")}`);
  const db = makeDb({ itens: ids }); makeOr(() => chat(BOA));
  const r = await call({ ...SCORE, limite: 12 });
  eq(calls(db, "ob_cx_score_claim").map((c) => c.args.p_limit), [10, 2]);
  eq([r.body.processados, r.body.restantes, r.body.reinvocar, r.body.corte], [12, 13, true, null]);
  eq(calls(db, "ob_cx_score_finish").length, 0);
});

await t("21 teto de tempo: passado o orcamento, nao abre lote novo e pede reinvocar", async () => {
  const ids = Array.from({ length: 30 }, (_, i) => `11111111-0000-4000-8000-0000000002${String(i).padStart(2, "0")}`);
  const db = makeDb({ itens: ids }); makeOr(() => chat(BOA));
  let agora = 0;
  const now = () => { const x = agora; agora += 40_000; return x; };   // cada leitura do relogio anda 40 s
  const r = await call(SCORE, undefined, now);
  ok(calls(db, "ob_cx_score_claim").length < 3, "parou pelo tempo");
  eq([r.body.ok, r.body.reinvocar], [true, true]);
});

// ============================ banco ============================
await t("22 erro do banco nomeado: recusa 22023 com codigo, PGRST001 transitorio, SQLSTATE de SQL e configuracao", async () => {
  makeDb({ rpc: { ob_cx_score_claim: () => ({ error: { code: "22023", message: "fase_invalida: a pontuacao roda com a rodada triada" } }) } }); makeOr(() => chat(BOA));
  let r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.natureza], [409, "fase_invalida", "dado"]);
  makeDb({ rpc: { ob_cx_score_universo: () => ({ error: { code: "PGRST001", message: "x" } }) } });
  r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.natureza], [503, "db_indisponivel", "transitorio"]);
  let db = makeDb({ rpc: { ob_cx_score_apply: () => ({ error: { code: "42883", message: "function does not exist" } }) } });
  r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.natureza], [500, "db_erro", "configuracao"]);
  eq(calls(db, "ob_cx_score_apply").length, 2, "uma repeticao");
  eq([calls(db, "ob_cx_ai_cost_record").length, r.body.detalhe.custo_registrado_fora_do_lote_usd, r.body.detalhe.custo_nao_registrado_usd],
     [2, 0.00035, 0], "as chamadas pagas do lote que nao entrou vao para a rodada (review M2)");
  makeDb({ rpc: { ob_cx_score_finish: () => ({ error: { code: "22023", message: "pontuacao_incompleta: 1 pessoa(s) ainda sem nota" } }) } });
  r = await call(SCORE);
  eq([r.status, r.body.motivo], [409, "pontuacao_incompleta"]);
});

// ============================ LGPD ============================
await t("23 LGPD: nada do perfil nem da justificativa em log ou na resposta; nome da pessoa nunca vai ao modelo", async () => {
  makeDb(); const seen = makeOr((_, n) => n === 0 ? { status: 429 } : chat(BOA));
  const r = await call(SCORE);
  const tudo = JSON.stringify(r.body) + logs.join("\n");
  ok(!tudo.includes(SENT) && !tudo.includes("Chief Technology Officer") && !tudo.includes("COBOL"), "texto de perfil vazou");
  ok(!seen.reqs.some((q) => /first_name|last_name|"nome_pessoa"/.test(q.body.messages[0].content)));
});

// ============================ funcoes puras ============================
await t("24 norm/contem: acento, caixa e pontuacao fora; so palavra inteira casa", async () => {
  eq(edge.norm("Ciência  da Computação!"), "ciencia da computacao");
  ok(edge.contem("chief technology officer", "technology officer"));
  ok(!edge.contem("javascript", "java"), "pedaco de palavra nao casa");
  ok(!edge.contem("x", ""), "agulha vazia nao casa");
});

// ============================ v8: o ponteiro e o site (6.0 de prd-site-empresa-e-ofertas) ============================
await t("25 ponteiro: os prompts da nota e do juiz vem de ob_cx_prompts_vigentes (lido uma vez, ANTES de reservar); a resposta diz quais", async () => {
  const db = makeDb(); makeOr(() => chat(BOA));
  const r = await call(SCORE);
  eq([r.status, r.body.ok, r.body.prompts], [200, true, { nota: "ob_cx_score_v2", juiz: "ob_cx_score_juiz_v1" }]);
  eq(calls(db, "ob_cx_prompts_vigentes").length, 1, "uma leitura do ponteiro por chamada");
  eq(db.calls.findIndex((c) => c.name === "ob_cx_prompts_vigentes") < db.calls.findIndex((c) => c.name === "ob_cx_score_claim"), true, "antes de reservar");
  eq(db.selects.filter((q) => q.table === "prompts").map((q) => q.filtros.find(([c]) => c === "id")[1]), ["ob_cx_score_v2", "ob_cx_score_juiz_v1"]);
});

await t("26 ponteiro sem o uso, com id fora do padrao ou ilegivel = prompt_ausente; ponteiro com erro de banco = nomeado - nada reservado, nenhum id padrao", async () => {
  for (const [ponteiro, uso] of [[{ ...PONTEIRO, score: undefined }, "score"], [{ ...PONTEIRO, score_juiz: "x; drop" }, "score_juiz"], [null, "score"], [[1, 2], "score"]]) {
    const db = makeDb({ rpc: { ob_cx_prompts_vigentes: () => ({ data: ponteiro }) } }); const seen = makeOr(() => chat(BOA));
    const r = await call(SCORE);
    eq([r.status, r.body.motivo, r.body.detalhe?.uso], [500, "prompt_ausente", uso], JSON.stringify(ponteiro));
    eq([calls(db, "ob_cx_score_claim").length, seen.reqs.length, db.selects.length], [0, 0, ponteiro?.score ? 2 : 0]);
  }
  const db = makeDb({ rpc: { ob_cx_prompts_vigentes: () => ({ error: { code: "42883", message: "function ob_cx_prompts_vigentes() does not exist" } }) } });
  const r = await call(SCORE);
  eq([r.status, r.body.motivo, r.body.natureza, calls(db, "ob_cx_score_claim").length], [500, "db_erro", "configuracao", 0]);
});

await t("27 site na barreira da nota: o TRECHO e lastro (campo 'site', e na frase); o FATO do gancho, o motivo e o trecho com nome de pessoa NAO", async () => {
  const BASE = { nota: 80, justificativa: "Chief Technology Officer da Zzt Sistemas.", evidencias: [{ campo: "cargo", valor: "Chief Technology Officer" }] };
  ok((edge.CAMPOS).includes("site"), "site entra em CAMPOS (e no enum do esquema)");
  ok(JSON.stringify(edge.esquema()).includes('"site"'));
  eq(vs({ ...BASE, evidencias: [{ campo: "site", valor: "core bancário roda em mainframe desde 1998" }] }).resultado, "ok", "evidencia da aderencia");
  eq(vs({ ...BASE, evidencias: [{ campo: "site", valor: "abrimos a filial de Maringá em 2025" }] }).resultado, "ok", "trecho de gancho");
  eq(vs({ ...BASE, evidencias: [{ campo: "site", valor: "Somos uma financeira" }] }).resultado, "ok", "trecho do setor");
  eq(vs({ ...BASE, evidencias: [{ campo: "site", valor: FATO_SO }] }).motivo, "evidencia_sem_lastro", "o fato do gancho nao prova nada");
  eq(vs({ ...BASE, evidencias: [{ campo: "site", valor: "MOTIVO-QUE-NAO-E-FATO" }] }).motivo, "evidencia_sem_lastro", "chave fora da lista (motivo) nao e lastro");
  eq(vs({ ...BASE, evidencias: [{ campo: "site", valor: "Carlos Pereira da Silva" }] }).motivo, "evidencia_sem_lastro", "trecho com cargo + nome de pessoa nao e lastro");
  eq(vs({ ...BASE, evidencias: [{ campo: "industria", valor: "core bancário" }] }).motivo, "evidencia_sem_lastro", "trecho do site nao vale como industria");
  eq(vs({ ...BASE, justificativa: "Chief Technology Officer da Zzt Sistemas, que abriu filial em Maringá em 2025." }).resultado, "ok", "Maringa e 2025 estao no trecho");
  eq(vs({ ...BASE, justificativa: "Chief Technology Officer da Zzt Sistemas, com mainframe desde 1998 pelo site." }).resultado, "ok", "trecho da aderencia");
  eq(vs({ ...BASE, justificativa: "Chief Technology Officer da Zzt Sistemas, empresa de Joinville." }).motivo, "termo_sem_lastro", "Joinville so no FATO");
  eq(v({ ...BASE, justificativa: "Chief Technology Officer da Zzt Sistemas, que abriu filial em Maringá em 2025." }).motivo, "termo_sem_lastro", "sem o site, nada disso tem lastro");
});

await t("28 a NOTA e o JUIZ recebem o LASTRO da pessoa: o site com os trechos, sem o fato do gancho, sem o motivo e sem o trecho com nome de pessoa", async () => {
  makeDb({ rpc: { ob_cx_score_claim: (a) => a.p_dry_run ? { data: {} } : { data: { fase: "triada", claim_id: CLAIM, a_pontuar: 1, em_voo: 0, oferta: OFERTA, itens: [{ item_id: I1, pessoa: PESSOA_SITE }] } } } });
  const seen = makeOr(() => chat(BOA));
  const r = await call({ ...SCORE, limite: 1 });
  eq([r.status, seen.reqs.length, seen.juiz.length], [200, 1, 1]);
  for (const q of [seen.reqs[0], seen.juiz[0]]) {
    const txt = q.body.messages[0].content;
    ok(txt.includes("abrimos a filial de Maringá em 2025") && txt.includes("mainframe desde 1998") && txt.includes("Somos uma financeira"), "o trecho vai");
    ok(!txt.includes(FATO_SO) && !txt.includes("MOTIVO-QUE-NAO-E-FATO") && !txt.includes("Carlos Pereira"), "fato, motivo e nome de pessoa nao vao");
    ok(!txt.includes("zzt.com.br"), "v9: nem a URL (o caminho dela virava lastro - X4 do review da 6.0)");
  }
});

await t("29 paraLastro: lista fechada de chaves, idempotente, nao mexe na pessoa sem site nem no objeto original", async () => {
  const l = edge.paraLastro(PESSOA_SITE);
  eq(Object.keys(l.empresa.site), ["setor", "vende", "bom_alvo", "oferta", "ganchos"]);
  eq(l.empresa.site.ganchos, [{ trecho: "abrimos a filial de Maringá em 2025" }], "v9: so o trecho (sem o fato e sem a URL)");
  eq(edge.paraLastro(l), l, "idempotente");
  eq(edge.paraLastro(PESSOA), PESSOA, "sem site, a mesma pessoa");
  ok(PESSOA_SITE.empresa.site.ganchos[0].fato.includes(FATO_SO), "o original nao muda");
  ok(edge.temPessoa("o CEO João Silva disse") && !edge.temPessoa("o CEO disse que a meta") && !edge.temPessoa("Banco Central do Brasil"));
  const doCampo = edge.textosDoCampo(PESSOA_SITE, "site").join(" | ");
  ok(doCampo.includes("Maringá") && !doCampo.includes(FATO_SO) && !doCampo.includes("MOTIVO") && !doCampo.includes("Carlos"), "o campo site, mesmo com a pessoa inteira, so tem o lastro");
});

// ============================ v9: o review da 6.0 (M2-X4, m6, m2) ============================
const PESSOA_URL = { ...PESSOA, empresa: { ...PESSOA.empresa, site: { ganchos: [
  { fato: "Lancou a Linha Quiosque Digital", trecho: "a nova linha traz melhorias nos modelos atuais", url: "https://www.zzt.com.br/2021-Linha-Quiosque-Digital" }] } } };
await t("30 X4 do review da 6.0: o caminho da URL do gancho NAO e lastro - nem como evidencia 'site', nem na frase; o trecho segue valendo", async () => {
  const vu = (o) => edge.barreira(JSON.stringify(o), PESSOA_URL, OFERTA, UNIVERSO);
  const BASE = { nota: 80, justificativa: "Chief Technology Officer da Zzt Sistemas.", evidencias: [{ campo: "cargo", valor: "Chief Technology Officer" }] };
  eq(vu({ ...BASE, evidencias: [{ campo: "site", valor: "2021 Linha Quiosque Digital" }] }).motivo, "evidencia_sem_lastro", "evidencia pela URL");
  eq(vu({ ...BASE, justificativa: "Chief Technology Officer da Zzt Sistemas, com a Linha Quiosque Digital de 2021." }).motivo, "termo_sem_lastro", "frase pela URL");
  eq(vu({ ...BASE, evidencias: [{ campo: "site", valor: "a nova linha traz melhorias" }] }).resultado, "ok", "o trecho");
  eq(JSON.stringify(edge.paraLastro(PESSOA_URL)).includes("zzt.com.br"), false, "nenhuma URL no lastro");
});

await t("31 m6 do review da 6.0: codigo interno na justificativa reprova (snake_case, campo do objeto, o 'nivel' da aderencia, bom alvo, gancho, aderencia)", async () => {
  for (const j of ["Chief Technology Officer da Zzt Sistemas, o site mostra o setor software_produto.",
                   "Chief Technology Officer da Zzt Sistemas, o site mostra oferta de nível médio.",
                   "Chief Technology Officer da Zzt Sistemas, pelo empresa.site encaixa.",
                   "Chief Technology Officer da Zzt Sistemas, bom alvo pelo site.",
                   "Chief Technology Officer da Zzt Sistemas, com um gancho do site.",
                   "Chief Technology Officer da Zzt Sistemas, com aderência alta à oferta."]) {
    eq(v({ ...BOA, justificativa: j }).motivo, "codigo_na_frase", j);
  }
  eq(v(BOA).resultado, "ok", "a frase comum passa");
});

await t("32 m2 do review da 6.0: o id do ponteiro tem o PREFIXO do uso - nota apontando para prompt de copy, de juiz ou com sufixo = prompt_ausente, nada reservado", async () => {
  for (const [ponteiro, uso] of [[{ ...PONTEIRO, score: "ob_cx_copy_v2" }, "score"], [{ ...PONTEIRO, score: "ob_cx_score_juiz_v1" }, "score"],
                                 [{ ...PONTEIRO, score_juiz: "ob_cx_score_v3" }, "score_juiz"], [{ ...PONTEIRO, score: "ob_cx_score_v3_rascunho" }, "score"]]) {
    const db = makeDb({ rpc: { ob_cx_prompts_vigentes: () => ({ data: ponteiro }) } }); const seen = makeOr(() => chat(BOA));
    const r = await call(SCORE);
    eq([r.status, r.body.motivo, r.body.detalhe?.uso, calls(db, "ob_cx_score_claim").length, seen.reqs.length], [500, "prompt_ausente", uso, 0, 0], JSON.stringify(ponteiro));
  }
});

await t("33 m2 do review da 6.0: cada resultado do lote leva os prompts usados (o apply da 052b os grava no evento pontuacao_lote)", async () => {
  const db = makeDb(); makeOr(() => chat(BOA));
  await call(SCORE);
  const rs = calls(db, "ob_cx_score_apply").flatMap((c) => c.args.p_results);
  eq([rs.length, [...new Set(rs.map((x) => JSON.stringify(x.prompts)))]], [2, [JSON.stringify({ score: "ob_cx_score_v2", score_juiz: "ob_cx_score_juiz_v1" })]]);
});

console.log(`\n${pass} ok, ${fails.length} falhas`);
if (fails.length) process.exit(1);
