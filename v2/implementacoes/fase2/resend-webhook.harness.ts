// resend-webhook.harness.ts — harness local do resend-webhook: v30 (tarefa 11.0, K10.1, o log dos erros), v31 (tarefa
// 12.0, K11.1, a espera da corrida do envio), v32 (K11.3/OB4, a reclamação suprime o endereço sempre) e v33 (K12.2 a, a
// reclamação também descadastra o lead) de prd-alertas-acionaveis.
// Não toca produção: não importa a edge (que sobe Deno.serve e o cliente do banco). Desde a v31 ele RECORTA do espelho
// (./resend-webhook.index.ts, o arquivo publicado) o trecho de `function natureza(` até `function j(` — natureza,
// logErro, ESPERAS_MS, temMarcaDoMotor, buscarOutboxComEspera, suprimirReclamacao, descadastrarReclamacao — e o importa
// como módulo: o que roda aqui são os bytes do
// espelho, não uma cópia (se a edge mudar, o teste muda junto ou falha).
//   1) classificação e limpeza de endereço do logErro em erros simulados do PostgREST/PostgreSQL (os 8 casos da v30);
//   2) a marca do motor (tag enrollment_id, objeto ou lista);
//   3) a espera: achado na 1ª, achado na 2ª, achado na última, não achado em nenhuma, erro no 1º select não espera, erro
//      numa nova tentativa encerra, evento sem a marca do motor não espera, e uma rodada com o relógio e o setTimeout de
//      verdade; o select é simulado e o relógio é falso (dormir avança o relógio), então espera_ms é exato;
//   5) (v32/v33) a supressão e o descadastro da reclamação, em unidade: matrícula ativa, matrícula terminada, supressão
//      já existente, erro no insert/update, e-mail sem endereço ou sem lead;
//   6) (desde a review da 12.0, MI1) PONTA A PONTA: o arquivo inteiro — Deno.serve, verificação, feed, espera, update,
//      atividade, ob_stop_*, supressão, descadastro — contra um banco falso, rodando cada cenário na versão atual e na v30
//      (resend-webhook.v30.rollback.ts) e comparando o estado final do banco, a resposta e o log. A ligação no handler é
//      provada por comportamento, não por ordem de texto.
// Uso (na pasta v2/implementacoes/fase2/):
//   deno check --no-config resend-webhook.index.ts
//   deno check --no-config resend-webhook.harness.ts
//   deno run --no-config --allow-read resend-webhook.harness.ts
// Mutantes do harness: python -I -X utf8 resend-webhook.mutantes.py . <pasta temporária>
// (--no-config: o v2/implementacoes/deno.json não é config do Deno e a busca para cima o acharia)
// Saída em 12/11/2026: resend-webhook.harness.saida.txt.

type Erro = { code?: string; message?: string } | null;
type Ctx = { evento: string; emailId?: string | null; tipo?: string };
type Mod = {
  natureza: (code: string, msg: string) => string;
  logErro: (passo: string, ctx: Ctx, error: Erro | undefined) => void;
  ESPERAS_MS: number[];
  temMarcaDoMotor: (tags: unknown) => boolean;
  buscarOutboxComEspera: (
    buscar: () => PromiseLike<{ data: any; error: Erro }>, ctx: Ctx, doMotor: boolean,
    dormir?: (ms: number) => Promise<unknown>, relogio?: () => number,
  ) => Promise<any>;
  suprimirReclamacao: (
    gravar: (linha: Record<string, unknown>) => PromiseLike<{ data: any; error: Erro }>, ctx: Ctx, leadEmail: unknown,
  ) => Promise<void>;
  descadastrarReclamacao: (
    gravar: (leadId: string, quando: string) => PromiseLike<{ data: any; error: Erro }>, ctx: Ctx, leadId: unknown,
    relogio?: () => number,
  ) => Promise<void>;
};

const fonte = await Deno.readTextFile(new URL("./resend-webhook.index.ts", import.meta.url));
const ini = fonte.indexOf("function natureza(");
const fim = fonte.indexOf("function j(");
if (ini < 0 || fim < 0) {
  console.log("FALHOU: o espelho não tem o trecho de natureza até j");
  Deno.exit(1);
}
const trecho = fonte.slice(ini, fim) +
  "\nexport { natureza, logErro, ESPERAS_MS, temMarcaDoMotor, buscarOutboxComEspera, suprimirReclamacao, descadastrarReclamacao };\n";
const m: Mod = await import("data:application/typescript;base64," + btoa(String.fromCharCode(...new TextEncoder().encode(trecho))));

// captura o que as funções escrevem no console (log, warn, error), sem deixar passar para a saída
const linhas: { nivel: string; texto: string }[] = [];
const orig = { log: console.log, warn: console.warn, error: console.error };
function capturar() {
  console.log = (...a: unknown[]) => linhas.push({ nivel: "log", texto: a.map(String).join(" ") });
  console.warn = (...a: unknown[]) => linhas.push({ nivel: "warn", texto: a.map(String).join(" ") });
  console.error = (...a: unknown[]) => linhas.push({ nivel: "error", texto: a.map(String).join(" ") });
}
function soltar() { Object.assign(console, orig); }

let total = 0, falhas = 0;
const todas: string[] = [];
function conferir(ok: boolean, nome: string, detalhe = "") {
  total++;
  if (!ok) falhas++;
  orig.log((ok ? "ok    " : "FALHA ") + nome + (detalhe ? ` — ${detalhe}` : ""));
}

// ---- 1) logErro / natureza (os casos da v30; endereço de teste em domínio reservado, RFC 2606) ----
const casos: [string, string, string][] = [
  ["57014", "canceling statement due to statement timeout", "transitorio"],
  ["PGRST116", "JSON object requested, multiple (or no) rows returned", "dados"],
  ["42883", "function x does not exist", "configuracao"],
  ["23505", 'duplicate key value violates unique constraint "k" Key (value)=(fulano@example.invalid) already exists', "dados"],
  ["", "TypeError: fetch failed", "transitorio"],
  ["PGRST002", "Could not query the database for the schema cache", "transitorio"],
  ["XX000", "algo", "desconhecido"],
];
for (const [c, msg, esperado] of casos) {
  linhas.length = 0; capturar();
  m.logErro("teste", { evento: "msg_1", emailId: "e-1", tipo: "email.delivered" }, { code: c, message: msg });
  soltar();
  const l = linhas[0]?.texto ?? "";
  todas.push(l);
  conferir(linhas.length === 1 && linhas[0].nivel === "error" && l.includes(`natureza=${esperado} `) && !l.includes("@"),
    `logErro ${c || "sem_codigo"} → ${esperado}`, l);
}
linhas.length = 0; capturar();
m.logErro("nada", { evento: "x" }, null);
soltar();
conferir(linhas.length === 0, "logErro: error nulo não registra nada");

// ---- 2) a marca do motor ----
const marcas: [unknown, boolean, string][] = [
  [{ enrollment_id: "11111111-1111-1111-1111-111111111111", step_id: "s", campaign_id: "c" }, true, "objeto com enrollment_id (forma real do Resend)"],
  [[{ name: "enrollment_id", value: "e" }, { name: "step_id", value: "s" }], true, "lista com enrollment_id"],
  [{ ebook: "x", kind: "y" }, false, "objeto de outro sistema (ebook/kind)"],
  [{ enrollment_id: "" }, false, "enrollment_id vazio"],
  [[{ name: "type", value: "warmup" }], false, "lista sem enrollment_id"],
  [null, false, "sem tags (null)"],
  [undefined, false, "sem tags (undefined)"],
  ["enrollment_id", false, "texto solto"],
];
for (const [t, esperado, nome] of marcas) conferir(m.temMarcaDoMotor(t) === esperado, `marca do motor: ${nome}`);

// ---- 3) a espera ----
conferir(JSON.stringify(m.ESPERAS_MS) === "[1000,1500,2500]", "ESPERAS_MS = 1000, 1500, 2500 (acumulado 1 s, 2,5 s, 5 s)");

const OUTBOX = { id: "ob-1", status: "sent" };
const CTX: Ctx = { evento: "msg_svix_1", emailId: "re-1", tipo: "email.delivered" };
// roteiro: o que cada chamada do select devolve, na ordem; dormir avança o relógio falso
async function rodar(roteiro: { data: any; error: Erro }[], doMotor: boolean) {
  let agora = 0, chamadas = 0;
  const esperas: number[] = [];
  linhas.length = 0; capturar();
  let r: any;
  try {
    r = await m.buscarOutboxComEspera(
      () => Promise.resolve(roteiro[Math.min(chamadas++, roteiro.length - 1)]),
      CTX, doMotor,
      (ms) => { esperas.push(ms); agora += ms; return Promise.resolve(); },
      () => agora,
    );
  } finally { soltar(); }
  for (const l of linhas) todas.push(l.texto);
  return { r, chamadas, esperas, linhas: [...linhas] };
}
const NADA = { data: null, error: null };
const ACHOU = { data: OUTBOX, error: null };
const TIMEOUT: { data: null; error: Erro } = { data: null, error: { code: "57014", message: "canceling statement due to statement timeout" } };

{
  const x = await rodar([ACHOU], true);
  conferir(x.r === OUTBOX && x.chamadas === 1 && x.esperas.length === 0 && x.linhas.length === 0,
    "achado na 1ª: 1 select, nenhuma espera, nenhuma linha");
}
{
  const x = await rodar([NADA, ACHOU], true);
  const l = x.linhas[0]?.texto ?? "";
  conferir(x.r === OUTBOX && x.chamadas === 2 && JSON.stringify(x.esperas) === "[1000]" && x.linhas.length === 1 &&
    x.linhas[0].nivel === "log" &&
    l === "resend-webhook passo=email_outbox_select_retry achado=sim tentativa=2 espera_ms=1000 evento=msg_svix_1 email_id=re-1 tipo=email.delivered",
    "achado na 2ª: espera 1 s, linha achado=sim tentativa=2 espera_ms=1000", l);
}
{
  const x = await rodar([NADA, NADA, NADA, ACHOU], true);
  const l = x.linhas[0]?.texto ?? "";
  conferir(x.r === OUTBOX && x.chamadas === 4 && JSON.stringify(x.esperas) === "[1000,1500,2500]" && x.linhas.length === 1 &&
    l.startsWith("resend-webhook passo=email_outbox_select_retry achado=sim tentativa=4 espera_ms=5000 "),
    "achado na 4ª (última): esperas 1 s + 1,5 s + 2,5 s, achado=sim tentativa=4 espera_ms=5000", l);
}
{
  const x = await rodar([NADA], true);
  const l = x.linhas[0]?.texto ?? "";
  conferir(x.r === null && x.chamadas === 4 && JSON.stringify(x.esperas) === "[1000,1500,2500]" && x.linhas.length === 1 &&
    x.linhas[0].nivel === "warn" &&
    l === "resend-webhook passo=email_outbox_select_retry achado=nao tentativa=4 espera_ms=5000 evento=msg_svix_1 email_id=re-1 tipo=email.delivered",
    "não achado em nenhuma: 4 selects, 5 s, linha achado=nao (warn), devolve null → not_found", l);
}
{
  const x = await rodar([TIMEOUT, ACHOU], true);
  const l = x.linhas[0]?.texto ?? "";
  conferir(x.r === null && x.chamadas === 1 && x.esperas.length === 0 && x.linhas.length === 1 && x.linhas[0].nivel === "error" &&
    l.startsWith("resend-webhook passo=email_outbox_select natureza=transitorio codigo=57014 "),
    "erro no 1º select: não espera, só a linha passo=email_outbox_select da v30", l);
}
{
  const x = await rodar([NADA, TIMEOUT, ACHOU], true);
  const l = x.linhas[0]?.texto ?? "";
  conferir(x.r === null && x.chamadas === 2 && JSON.stringify(x.esperas) === "[1000]" && x.linhas.length === 1 &&
    l.startsWith("resend-webhook passo=email_outbox_select_retry natureza=transitorio codigo=57014 "),
    "erro numa nova tentativa: registra passo=email_outbox_select_retry com a natureza e encerra", l);
}
{
  const x = await rodar([NADA, ACHOU], false);
  conferir(x.r === null && x.chamadas === 1 && x.esperas.length === 0 && x.linhas.length === 0,
    "sem a marca do motor e não achado: não espera, nenhuma linha (not_found como na v30)");
}
{
  const x = await rodar([ACHOU], false);
  conferir(x.r === OUTBOX && x.chamadas === 1 && x.esperas.length === 0, "sem a marca do motor e achado: devolve o e-mail");
}
{
  const x = await rodar([TIMEOUT], false);
  conferir(x.r === null && x.chamadas === 1 && x.linhas.length === 1 && x.linhas[0].texto.includes("passo=email_outbox_select "),
    "sem a marca do motor e erro: só a linha da v30");
}
{
  // relógio e setTimeout de verdade (o padrão da função): achado na 2ª depois de ~1 s
  let chamadas = 0;
  linhas.length = 0; capturar();
  const t = performance.now();
  const r = await m.buscarOutboxComEspera(() => Promise.resolve(chamadas++ === 0 ? NADA : ACHOU), CTX, true);
  const dt = performance.now() - t;
  soltar();
  for (const l of linhas) todas.push(l.texto);
  const ms = Number(/espera_ms=(\d+)/.exec(linhas[0]?.texto ?? "")?.[1] ?? -1);
  conferir(r === OUTBOX && chamadas === 2 && dt >= 990 && dt < 1500 && ms >= 990 && ms < 1500,
    "padrão real (setTimeout + Date.now): achado na 2ª", `${Math.round(dt)} ms, espera_ms=${ms}`);
}
conferir(todas.length > 0 && todas.every((l) => !l.includes("@")), `nenhuma das ${todas.length} linhas registradas tem endereço`);

// ---- 5) v32: a reclamação suprime o endereço qualquer que seja a matrícula ----
// banco falso: o ob_stop_on_complaint vivo (8c582b34…) só grava a supressão se consegue parar a matrícula; o upsert com
// ignoreDuplicates + select devolve só as linhas inseridas (duplicado = []).
function bancoFalso(supressoes: Set<string>, matriculaAtiva: boolean, falha: Erro = null) {
  const linhasGravadas: Record<string, unknown>[] = [];
  return {
    supressoes, linhasGravadas,
    obStopOnComplaint(email: string): boolean {
      if (!matriculaAtiva) return false;                        // "IF NOT FOUND THEN RETURN FALSE" antes do insert
      supressoes.add(`email:${email.toLowerCase()}`);
      return true;
    },
    gravar(linha: Record<string, unknown>) {
      linhasGravadas.push(linha);
      if (falha) return Promise.resolve({ data: null, error: falha });
      const k = `${linha.type}:${linha.value}`;
      if (supressoes.has(k)) return Promise.resolve({ data: [], error: null });
      supressoes.add(k);
      return Promise.resolve({ data: [{ id: "s-1" }], error: null });
    },
  };
}
const CTXR: Ctx = { evento: "msg_svix_2", emailId: "re-2", tipo: "email.complained" };
const END = "Fulano.Teste@Example.invalid";          // domínio reservado (RFC 2606), com maiúsculas de propósito
const ENDN = "fulano.teste@example.invalid";
async function reclamar(b: ReturnType<typeof bancoFalso>, leadEmail: unknown) {
  linhas.length = 0; capturar();
  try {
    b.obStopOnComplaint(String(leadEmail ?? ""));     // a ordem do handler: o rpc primeiro, a edge depois
    await m.suprimirReclamacao((l) => b.gravar(l), CTXR, leadEmail);
  } finally { soltar(); }
  for (const l of linhas) todas.push(l.texto);
  return [...linhas];
}
{
  const b = bancoFalso(new Set(), true);
  const ls = await reclamar(b, END);
  conferir(b.supressoes.size === 1 && b.supressoes.has(`email:${ENDN}`) && b.linhasGravadas.length === 1 && ls.length === 0,
    "reclamação com matrícula ativa: o ob_stop_on_complaint suprime, o upsert da edge é duplicado (nenhuma linha de log)");
}
{
  const b = bancoFalso(new Set(), false);
  const ls = await reclamar(b, END);
  const l = ls[0]?.texto ?? "";
  conferir(b.supressoes.has(`email:${ENDN}`) && ls.length === 1 && ls[0].nivel === "log" &&
    l === "resend-webhook passo=ob_suppression_complaint gravado=sim evento=msg_svix_2 email_id=re-2 tipo=email.complained",
    "reclamação com matrícula terminada (o furo OB4): a edge grava a supressão, linha gravado=sim", l);
}
{
  const b = bancoFalso(new Set([`email:${ENDN}`]), false);
  const ls = await reclamar(b, END);
  conferir(b.supressoes.size === 1 && b.linhasGravadas.length === 1 && ls.length === 0,
    "supressão já existente (ex.: descadastro antigo): nada muda, nenhuma linha de log");
}
{
  const b = bancoFalso(new Set(), false, { code: "57014", message: `canceling statement due to statement timeout (${ENDN})` });
  const ls = await reclamar(b, END);
  const l = ls[0]?.texto ?? "";
  conferir(b.supressoes.size === 0 && ls.length === 1 && ls[0].nivel === "error" &&
    l.startsWith("resend-webhook passo=ob_suppression_complaint natureza=transitorio codigo=57014 evento=msg_svix_2 ") &&
    !l.includes("@"),
    "erro no insert: passo=ob_suppression_complaint com a natureza, sem o endereço", l);
}
{
  const b = bancoFalso(new Set(), false);
  const ls = await reclamar(b, null);
  conferir(b.linhasGravadas.length === 0 && ls.length === 1 && ls[0].nivel === "warn" &&
    ls[0].texto.startsWith("resend-webhook passo=ob_suppression_complaint gravado=sem_endereco "),
    "e-mail sem endereço: não grava, linha gravado=sem_endereco");
}
{
  const b = bancoFalso(new Set(), false);
  await reclamar(b, END);
  const g = b.linhasGravadas[0] ?? {};
  conferir(g.type === "email" && g.value === ENDN && g.reason === "complaint" && g.origem === "resend_webhook_reclamacao" &&
    JSON.stringify(g.detalhe) === '{"fonte":"resend-webhook","tarefa":"12.0","evento":"msg_svix_2","email_id":"re-2"}',
    "a linha gravada: type=email, value em minúsculas (como o LOWER do ob_stop_on_complaint), reason=complaint, origem e detalhe sem endereço",
    JSON.stringify({ ...g, value: "<omitido>" }));
}
// ---- 5b) v33: o descadastro do lead que reclamou (unidade) ----
{
  const chamadas: [string, string][] = [];
  linhas.length = 0; capturar();
  try {
    await m.descadastrarReclamacao((id, q) => { chamadas.push([id, q]); return Promise.resolve({ data: [{ id }], error: null }); },
      CTXR, "lead-1", () => Date.UTC(2026, 10, 12, 20, 0, 0));
  } finally { soltar(); }
  for (const l of linhas) todas.push(l.texto);
  conferir(chamadas.length === 1 && chamadas[0][0] === "lead-1" && chamadas[0][1] === "2026-11-12T20:00:00.000Z" &&
    linhas.length === 1 && linhas[0].nivel === "log" &&
    linhas[0].texto === "resend-webhook passo=ob_leads_unsubscribe gravado=sim evento=msg_svix_2 email_id=re-2 tipo=email.complained",
    "descadastro: marca o lead com a hora do relógio, linha gravado=sim", linhas[0]?.texto ?? "");
}
{
  linhas.length = 0; capturar();
  try { await m.descadastrarReclamacao(() => Promise.resolve({ data: [], error: null }), CTXR, "lead-1"); } finally { soltar(); }
  conferir(linhas.length === 0, "descadastro: lead já descadastrado (nenhuma linha atualizada) não registra nada");
}
{
  linhas.length = 0; capturar();
  try {
    await m.descadastrarReclamacao(() => Promise.resolve({ data: null, error: { code: "42501", message: `permission denied (${ENDN})` } }),
      CTXR, "lead-1");
  } finally { soltar(); }
  for (const l of linhas) todas.push(l.texto);
  const l = linhas[0]?.texto ?? "";
  conferir(linhas.length === 1 && linhas[0].nivel === "error" && !l.includes("@") &&
    l.startsWith("resend-webhook passo=ob_leads_unsubscribe natureza=configuracao codigo=42501 evento=msg_svix_2 "),
    "descadastro: erro vai para passo=ob_leads_unsubscribe com a natureza, sem endereço", l);
}
{
  let n = 0;
  linhas.length = 0; capturar();
  try { await m.descadastrarReclamacao(() => { n++; return Promise.resolve({ data: [], error: null }); }, CTXR, null); } finally { soltar(); }
  conferir(n === 0 && linhas.length === 1 && linhas[0].texto.startsWith("resend-webhook passo=ob_leads_unsubscribe gravado=sem_lead "),
    "descadastro: e-mail sem lead não grava, linha gravado=sem_lead");
}

// ---- 6) PONTA A PONTA: o arquivo inteiro (Deno.serve e tudo) contra um banco falso, v30 × a versão atual ----
// O espelho e o arquivo de rollback da v30 são carregados com só 4 trocas mecânicas (os 2 imports da esm.sh, o
// Deno.serve e o Deno.env.get viram ganchos do harness; cada troca conferida pela contagem). O cliente do supabase é um
// falso que executa, sobre tabelas em memória, exatamente as chamadas que a edge faz (select/eq/limit/maybeSingle/single,
// update, insert, upsert com ignoreDuplicates, rpc); o ob_stop_on_complaint falso segue o corpo vivo (8c582b34…). Cada
// cenário roda nas duas versões, e o estado final do banco, a resposta e as linhas de log são comparados: iguais onde a
// 12.0 não muda nada, e com a diferença exata onde ela muda (a corrida, a reclamação com a matrícula encerrada).
type Lin = Record<string, any>;
type Res = { data: any; error: Erro };
class BancoFalso {
  outbox: Lin[] = []; warmup: string[] = []; matriculas: Lin[] = []; leads: Lin[] = [];
  supressoes: Lin[] = []; eventos: Lin[] = []; atividades: Lin[] = []; rpcs: { nome: string; args: any }[] = [];
  chamadas: Record<string, number> = {};
  erros: Record<string, (n: number) => Erro> = {};
  conta(k: string): number { return (this.chamadas[k] = (this.chamadas[k] ?? 0) + 1); }
  falhou(k: string, n: number): Erro { return this.erros[k]?.(n) ?? null; }
  tabela(t: string): Lin[] {
    const m: Record<string, Lin[]> = { email_outbox: this.outbox, ob_enrollments: this.matriculas, ob_leads: this.leads,
      ob_suppression: this.supressoes, ob_activities: this.atividades };
    if (t === "warmup_log") return this.warmup.map((r) => ({ id: "w-" + r, resend_email_id: r }));
    if (!m[t]) throw new Error("tabela inesperada no harness: " + t);
    return m[t];
  }
  executar(q: Consulta): Res {
    const k = `${q.tabela}.${q.tipo}`, n = this.conta(k), e = this.falhou(k, n);
    if (e) return { data: null, error: e };
    const casa = (r: Lin) => q.filtros.every(([c, v]) => r[c] === v);
    const limpa = (r: Lin) => { const { _visivel, ...x } = r; return structuredClone(x); };
    if (q.tipo === "select") {
      const visiveis = this.tabela(q.tabela).filter((r) => casa(r) && (r._visivel ?? 1) <= n);
      if (q.unico === "maybe") return visiveis.length > 1 ? { data: null, error: { code: "PGRST116", message: "várias" } }
        : { data: visiveis[0] ? limpa(visiveis[0]) : null, error: null };
      if (q.unico === "one") return visiveis.length === 1 ? { data: limpa(visiveis[0]), error: null }
        : { data: null, error: { code: "PGRST116", message: "JSON object requested, multiple (or no) rows returned" } };
      return { data: visiveis.map(limpa), error: null };
    }
    if (q.tipo === "update") {
      const alvo = this.tabela(q.tabela).filter(casa);
      for (const r of alvo) Object.assign(r, structuredClone(q.valores));
      return { data: q.retorno ? alvo.map((r) => ({ id: r.id })) : null, error: null };
    }
    if (q.tipo === "insert") { this.tabela(q.tabela).push(structuredClone(q.valores)); return { data: null, error: null }; }
    if (q.tipo === "upsert") {
      const t = this.tabela(q.tabela), v = q.valores, cols = String(q.opcoes?.onConflict ?? "").split(",");
      const existe = t.find((r) => cols.every((c) => r[c] === v[c]));
      if (existe && q.opcoes?.ignoreDuplicates) return { data: q.retorno ? [] : null, error: null };
      if (existe) { Object.assign(existe, structuredClone(v)); return { data: q.retorno ? [{ id: existe.id }] : null, error: null }; }
      const nova = { id: `s-${t.length + 1}`, ...structuredClone(v) };
      t.push(nova);
      return { data: q.retorno ? [{ id: nova.id }] : null, error: null };
    }
    throw new Error("operação inesperada: " + k);
  }
  rpc(nome: string, args: any): Res {
    const k = `rpc.${nome}`, n = this.conta(k), e = this.falhou(k, n);
    this.rpcs.push({ nome, args: structuredClone(args) });
    if (e) return { data: null, error: e };
    if (nome === "ingest_outbound_event") {
      if (!this.eventos.some((x) => x.dedupe_key === args.event.dedupe_key)) this.eventos.push(structuredClone(args.event));
      return { data: null, error: null };
    }
    if (nome === "ob_stop_on_bounce") return { data: true, error: null };
    if (nome === "ob_stop_on_complaint") {      // o corpo vivo, 8c582b34…
      const enr = this.matriculas.find((x) => x.id === args.p_enrollment_id &&
        !["replied", "bounced", "completed", "unsubscribed", "do_not_contact", "error"].includes(x.status));
      if (!enr) return { data: false, error: null };
      Object.assign(enr, { status: "unsubscribed", next_run_at: null, next_step_id: null });
      const lead = this.leads.find((l) => l.id === enr.lead_id);
      if (lead) {
        Object.assign(lead, { unsubscribed: true, unsubscribed_at: "<now() do banco>" });
        const v = String(lead.email).toLowerCase();
        if (lead.email && !this.supressoes.some((s) => s.type === "email" && s.value === v))
          this.supressoes.push({ id: `s-${this.supressoes.length + 1}`, type: "email", value: v, reason: "complaint" });
      }
      this.atividades.push({ enrollment_id: enr.id, lead_id: enr.lead_id, campaign_id: enr.campaign_id, channel: "email",
        event_type: "enrollment_stopped_complaint", payload: { reason: args.p_reason } });
      return { data: true, error: null };
    }
    throw new Error("rpc inesperado: " + nome);
  }
}
class Consulta implements PromiseLike<Res> {
  tipo = "select"; filtros: [string, unknown][] = []; unico: "" | "maybe" | "one" = ""; valores: any = null;
  opcoes: any = null; retorno = false;
  constructor(public banco: BancoFalso, public tabela: string) {}
  select(_c?: string) { if (this.tipo !== "select") this.retorno = true; return this; }
  eq(c: string, v: unknown) { this.filtros.push([c, v]); return this; }
  limit(_n: number) { return this; }
  maybeSingle() { this.unico = "maybe"; return this; }
  single() { this.unico = "one"; return this; }
  update(v: any) { this.tipo = "update"; this.valores = v; return this; }
  insert(v: any) { this.tipo = "insert"; this.valores = v; return this; }
  upsert(v: any, o: any) { this.tipo = "upsert"; this.valores = v; this.opcoes = o; return this; }
  then<A = Res, B = never>(ok?: ((r: Res) => A | PromiseLike<A>) | null, falha?: ((e: any) => B | PromiseLike<B>) | null) {
    return Promise.resolve().then(() => this.banco.executar(this)).then(ok, falha);
  }
}
const gancho: any = {
  banco: null as BancoFalso | null,
  handlers: [] as ((r: Request) => Promise<Response>)[],
  env: (_k: string) => "x",
  serve: (h: (r: Request) => Promise<Response>) => { gancho.handlers.push(h); },
  createClient: () => ({
    from: (t: string) => new Consulta(gancho.banco, t),
    rpc: (nome: string, args: any) => Promise.resolve().then(() => gancho.banco.rpc(nome, args)),
  }),
  Webhook: class { constructor(_s: string) {} verify(_raw: string, h: Record<string, string>) { if (h["svix-signature"] !== "ok") throw new Error("assinatura"); } },
};
(globalThis as any).__gancho = gancho;
async function carregarEdge(arquivo: string): Promise<(r: Request) => Promise<Response>> {
  let s = await Deno.readTextFile(new URL(arquivo, import.meta.url));
  const trocas: [string, string, number][] = [
    ['import { createClient } from "https://esm.sh/@supabase/supabase-js@2";', "const { createClient } = (globalThis as any).__gancho;", 1],
    ['import { Webhook } from "https://esm.sh/svix@1";', "const { Webhook } = (globalThis as any).__gancho;", 1],
    ["Deno.serve(", "(globalThis as any).__gancho.serve(", 1],
    ["Deno.env.get(", "(globalThis as any).__gancho.env(", 3],
  ];
  for (const [a, b, n] of trocas) {
    const c = s.split(a).length - 1;
    if (c !== n) throw new Error(`${arquivo}: "${a}" aparece ${c} vezes (esperado ${n})`);
    s = s.split(a).join(b);
  }
  const antes = gancho.handlers.length;
  await import("data:application/typescript;base64," + btoa(String.fromCharCode(...new TextEncoder().encode(s))));
  if (gancho.handlers.length !== antes + 1) throw new Error(arquivo + ": o Deno.serve não registrou o handler");
  return gancho.handlers[antes];
}
const edgeV30 = await carregarEdge("./resend-webhook.v30.rollback.ts");
const edgeAtual = await carregarEdge("./resend-webhook.index.ts");

const ENR = "e-1", LEAD = "l-1";
function bancoBase(): BancoFalso {
  const b = new BancoFalso();
  b.leads.push({ id: LEAD, email: ENDN, unsubscribed: false, unsubscribed_at: null });
  b.matriculas.push({ id: ENR, lead_id: LEAD, campaign_id: "c-1", status: "active" });
  b.outbox.push({ id: "o-1", resend_email_id: "re-1", status: "sent", ob_enrollment_id: ENR, lead_id: LEAD, ob_step_id: "st-1",
    lead_email: ENDN, provider_message_id: null });
  return b;
}
function evento(tipo: string, emailId: string | null, extra: Lin = {}, motor = true): Lin {
  return { type: tipo, created_at: "2026-11-12T00:00:00.000Z",
    data: { email_id: emailId, to: [ENDN], from: "remetente@example.invalid", subject: "s",
      ...(motor ? { tags: { enrollment_id: ENR, step_id: "st-1", campaign_id: "c-1" } } : {}), ...extra } };
}
const tsIso = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z$/;
function retrato(b: BancoFalso): string {
  return JSON.stringify({ outbox: b.outbox, matriculas: b.matriculas, leads: b.leads, supressoes: b.supressoes,
    eventos: b.eventos, atividades: b.atividades, rpcs: b.rpcs.map((r) => r.nome) },
    (_k, v) => (typeof v === "string" && tsIso.test(v) ? "<hora>" : v));
}
type Volta = { banco: BancoFalso; retrato: string; status: number; corpo: any; linhas: { nivel: string; texto: string }[]; ms: number };
async function rodar1(edge: (r: Request) => Promise<Response>, montar: (b: BancoFalso) => void, ev: Lin, assinatura = "ok"): Promise<Volta> {
  const b = bancoBase(); montar(b); gancho.banco = b;
  linhas.length = 0; capturar();
  const t = performance.now();
  let res: Response;
  try {
    res = await edge(new Request("http://edge.invalid/resend-webhook", { method: "POST",
      headers: { "svix-id": "msg_e2e", "svix-timestamp": "1", "svix-signature": assinatura }, body: JSON.stringify(ev) }));
  } finally { soltar(); }
  const ms = performance.now() - t;
  const ls = [...linhas];
  for (const l of ls) todas.push(l.texto);
  return { banco: b, retrato: retrato(b), status: res.status, corpo: await res.json(), linhas: ls, ms };
}
async function cenario(montar: (b: BancoFalso) => void, ev: Lin, assinatura = "ok") {
  return { v30: await rodar1(edgeV30, montar, ev, assinatura), atual: await rodar1(edgeAtual, montar, ev, assinatura) };
}
const textos = (v: Volta) => v.linhas.map((l) => `${l.nivel}:${l.texto}`).join("\n");
function igual(nome: string, r: { v30: Volta; atual: Volta }, extra = true, detalhe = "") {
  const ok = r.v30.retrato === r.atual.retrato && JSON.stringify(r.v30.corpo) === JSON.stringify(r.atual.corpo) &&
    r.v30.status === r.atual.status && textos(r.v30) === textos(r.atual) && extra;
  conferir(ok, `ponta a ponta, igual à v30: ${nome}`,
    detalhe || `${r.atual.status} ${JSON.stringify(r.atual.corpo)} ${Math.round(r.atual.ms)} ms`);
}
const nada = () => {};

// iguais à v30 (o que a 12.0 não muda)
{
  const r = await cenario(nada, evento("email.delivered", "re-1"));
  const o = r.atual.banco.outbox[0];
  igual("entrega do motor achada na 1ª (status, delivered_at, atividade, feed)", r,
    o.status === "delivered" && tsIso.test(o.delivered_at) && r.atual.banco.atividades.length === 1 && r.atual.banco.eventos.length === 1 &&
    r.atual.linhas.length === 0 && r.atual.ms < 500);
}
{
  const r = await cenario(nada, evento("email.opened", "re-1", { message_id: "<m-1@exemplo.invalid>" }));
  igual("abertura com o Message-ID real (provider_message_id gravado uma vez)", r,
    r.atual.banco.outbox[0].provider_message_id === "<m-1@exemplo.invalid>" && r.atual.corpo.provider_message_id_gravado === true);
}
{
  const r = await cenario(nada, evento("email.bounced", "re-1", { bounce: { type: "Transient", subType: "MailboxFull" } }));
  igual("bounce temporário (bounced_soft, sem ob_stop_on_bounce)", r,
    r.atual.banco.outbox[0].status === "bounced_soft" && !r.atual.banco.rpcs.some((x) => x.nome === "ob_stop_on_bounce"));
}
{
  const r = await cenario(nada, evento("email.bounced", "re-1", { bounce: { type: "Permanent", subType: "General", code: "550" } }));
  igual("bounce definitivo (bounced_hard e ob_stop_on_bounce)", r,
    r.atual.banco.outbox[0].status === "bounced_hard" && r.atual.banco.rpcs.some((x) => x.nome === "ob_stop_on_bounce"));
}
{
  const r = await cenario(nada, evento("email.failed", "re-1", { failed: { reason: "x" } }));
  igual("email.failed (status failed, error_message)", r, r.atual.banco.outbox[0].status === "failed");
}
{
  const r = await cenario(nada, evento("email.sent", "re-1"));
  igual("email.sent sai em ignored (só o feed)", r, r.atual.corpo.note === "ignored" && r.atual.banco.eventos.length === 1);
}
{
  const r = await cenario((b) => b.warmup.push("re-1"), evento("email.delivered", "re-1"));
  igual("warm-up sai em warmup_skipped, sem feed", r, r.atual.corpo.note === "warmup_skipped" && r.atual.banco.eventos.length === 0);
}
{
  const r = await cenario(nada, evento("email.delivered", "re-outro", {}, false));
  igual("sem a marca do motor e sem e-mail: not_found na hora, sem espera nem linha", r,
    r.atual.corpo.note === "not_found" && r.atual.linhas.length === 0 && r.atual.ms < 500 && r.atual.banco.chamadas["email_outbox.select"] === 1);
}
{
  const r = await cenario((b) => { b.erros["email_outbox.select"] = () => ({ code: "57014", message: "canceling statement due to statement timeout" }); },
    evento("email.delivered", "re-1"));
  igual("erro no 1º select: not_found, a mesma linha passo=email_outbox_select da v30, sem espera", r,
    r.atual.corpo.note === "not_found" && r.atual.banco.chamadas["email_outbox.select"] === 1 && r.atual.ms < 500);
}
{
  const r = await cenario((b) => { b.erros["rpc.ingest_outbound_event"] = () => ({ code: "42501", message: "permission denied" }); },
    evento("email.delivered", "re-1"));
  igual("erro no feed: registra e segue aplicando ao e-mail", r, r.atual.banco.outbox[0].status === "delivered");
}
{
  const r = await cenario(nada, evento("email.delivered", "re-1"), "errada");
  igual("assinatura inválida: 401, nada gravado", r, r.atual.status === 401 && r.atual.banco.eventos.length === 0);
}
{
  const r = await cenario(nada, evento("email.complained", "re-1"));
  const b = r.atual.banco;
  igual("reclamação com a matrícula ativa: o ob_stop_on_complaint faz tudo, e a edge não muda nada (nem a origem nem a hora)", r,
    b.matriculas[0].status === "unsubscribed" && b.leads[0].unsubscribed === true && b.leads[0].unsubscribed_at === "<now() do banco>" &&
    b.supressoes.length === 1 && b.supressoes[0].origem === undefined && r.atual.linhas.length === 0);
}
// diferentes da v30, de propósito
{
  const r = await cenario((b) => { b.outbox[0]._visivel = 2; }, evento("email.delivered", "re-1"));
  const a = r.atual, v = r.v30;
  conferir(v.corpo.note === "not_found" && v.banco.outbox[0].status === "sent" && v.banco.atividades.length === 0 &&
    a.banco.outbox[0].status === "delivered" && tsIso.test(a.banco.outbox[0].delivered_at) && a.banco.atividades.length === 1 &&
    a.linhas.length === 1 && /^resend-webhook passo=email_outbox_select_retry achado=sim tentativa=2 espera_ms=1\d{3} evento=msg_e2e email_id=re-1 tipo=email.delivered$/.test(a.linhas[0].texto) &&
    a.ms >= 990 && a.ms < 2000,
    "ponta a ponta, a corrida: o e-mail aparece no 2º select — a v30 perdia (not_found), a atual aplica depois de ~1 s",
    `${Math.round(a.ms)} ms; ${a.linhas[0]?.texto ?? ""}`);
}
{
  const r = await cenario((b) => { b.outbox[0]._visivel = 99; }, evento("email.bounced", "re-1", { bounce: { type: "Permanent" } }));
  const a = r.atual;
  conferir(r.v30.retrato === a.retrato && a.corpo.note === "not_found" && a.banco.chamadas["email_outbox.select"] === 4 &&
    a.linhas.length === 1 && a.linhas[0].nivel === "warn" && a.linhas[0].texto.includes("achado=nao tentativa=4") &&
    a.ms >= 4900 && a.ms < 6500,
    "ponta a ponta, e-mail do motor que não aparece: 4 selects, ~5 s, achado=nao, banco igual ao da v30", `${Math.round(a.ms)} ms`);
}
for (const fim of ["completed", "replied"]) {
  const r = await cenario((b) => { b.matriculas[0].status = fim; }, evento("email.complained", "re-1"));
  const a = r.atual.banco, v = r.v30.banco;
  conferir(v.supressoes.length === 0 && v.leads[0].unsubscribed === false &&
    a.supressoes.length === 1 && a.supressoes[0].value === ENDN && a.supressoes[0].reason === "complaint" &&
    a.supressoes[0].origem === "resend_webhook_reclamacao" &&
    a.leads[0].unsubscribed === true && tsIso.test(a.leads[0].unsubscribed_at) && a.matriculas[0].status === fim &&
    textos(r.atual) === "log:resend-webhook passo=ob_suppression_complaint gravado=sim evento=msg_e2e email_id=re-1 tipo=email.complained\n" +
      "log:resend-webhook passo=ob_leads_unsubscribe gravado=sim evento=msg_e2e email_id=re-1 tipo=email.complained",
    `ponta a ponta, reclamação com a matrícula ${fim} (o furo): a v30 não fazia nada; a atual suprime e descadastra o lead`,
    textos(r.atual).replace(/\n/g, " | "));
}
{
  const r = await cenario((b) => { b.matriculas[0].status = "completed"; b.erros["rpc.ob_stop_on_complaint"] = () => ({ code: "57014", message: "timeout" }); },
    evento("email.complained", "re-1"));
  const a = r.atual.banco;
  conferir(a.supressoes.length === 1 && a.leads[0].unsubscribed === true &&
    r.atual.linhas[0]?.texto.startsWith("resend-webhook passo=ob_stop_on_complaint natureza=transitorio") === true,
    "ponta a ponta, erro no ob_stop_on_complaint: registra e mesmo assim suprime e descadastra");
}
{
  const r = await cenario((b) => { b.matriculas[0].status = "completed"; b.erros["ob_suppression.upsert"] = () => ({ code: "57014", message: "timeout" }); },
    evento("email.complained", "re-1"));
  const a = r.atual.banco;
  conferir(a.supressoes.length === 0 && a.leads[0].unsubscribed === true &&
    textos(r.atual).includes("passo=ob_suppression_complaint natureza=transitorio") && textos(r.atual).includes("passo=ob_leads_unsubscribe gravado=sim"),
    "ponta a ponta, erro na supressão: registra e o descadastro roda mesmo assim");
}
{
  const r = await cenario((b) => { b.matriculas[0].status = "completed"; b.erros["ob_leads.update"] = () => ({ code: "42501", message: "permission denied" }); },
    evento("email.complained", "re-1"));
  const a = r.atual.banco;
  conferir(a.supressoes.length === 1 && a.leads[0].unsubscribed === false && textos(r.atual).includes("passo=ob_leads_unsubscribe natureza=configuracao") &&
    r.atual.status === 200,
    "ponta a ponta, erro no descadastro: registra, a supressão fica, a resposta segue 200");
}
{
  const r = await cenario((b) => {
    b.matriculas[0].status = "completed";
    Object.assign(b.leads[0], { unsubscribed: true, unsubscribed_at: "2026-01-01T00:00:00.000Z" });
    b.supressoes.push({ id: "s-antiga", type: "email", value: ENDN, reason: "unsubscribe" });
  }, evento("email.complained", "re-1"));
  const a = r.atual.banco;
  igual("reclamação de quem já tinha se descadastrado e saído da cadência: nada muda (nem a hora antiga do descadastro)", r,
    a.leads[0].unsubscribed_at === "2026-01-01T00:00:00.000Z" && a.supressoes.length === 1 && a.supressoes[0].reason === "unsubscribe" &&
    r.atual.linhas.length === 0, JSON.stringify(a.leads[0]).replace(ENDN, "<omitido>"));
}
conferir(todas.every((l) => !l.includes("@")), `nenhuma das ${todas.length} linhas registradas tem endereço (com a ponta a ponta)`);

orig.log(`PLACAR harness resend-webhook v33: ${total - falhas}/${total} (trecho e arquivo inteiro importados do espelho; v30 do arquivo de rollback)`);
if (falhas) Deno.exit(1);
