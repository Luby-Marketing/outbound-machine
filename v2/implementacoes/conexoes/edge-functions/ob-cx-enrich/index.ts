// ob-cx-enrich — enriquecimento SEM SESSAO da rede, pela Apify (tarefa 3.0 de prd-campanha-conexoes).
//
// Contrato: POST + header x-li-secret, corpo {action, round_id?, dry_run?}
//   plan   {round_id}                -> READ-ONLY: {reuso, a_buscar, custo_projetado, runs:[], plano}
//   start  {round_id, dry_run?, limite?} -> dry_run TRUE por padrao (CX-23): sem `dry_run:false` so diz o que
//                                    lancaria; `limite` = quantas pessoas este start pede (um run so)
//   poll   {round_id?}               -> colhe os runs abertos (de uma rodada, ou de todas: e o que o cron chama)
//   cancel {round_id, dry_run?}      -> aborta os runs da rodada na Apify (dry_run TRUE por padrao)
// Toda resposta tem {ok, action, reuso, a_buscar, custo_projetado, runs}.
// verify_jwt=false e FALHA FECHADA no header, antes de qualquer leitura de banco ou chamada externa.
//
// O QUE ELA FAZ, e so isso: adaptador. Quem decide o que pedir, quanto pode gastar, como casar a linha com
// quem a pediu, o que se guarda e quem sai da rodada sao as RPCs da 009 (ob_cx_enrich_*). Aqui: POST do
// run, GET do status, leitura do dataset em paginas e REDUCAO de cada linha aos campos que decidem
// (pickProfile/pickCompany) antes de ela sair desta funcao — o payload cru do ator nunca chega ao banco.
//
// DINHEIRO (a unica etapa da feature que gasta):
//   - o run sai SEMPRE com maxTotalChargeUsd (teto duro no proprio run) e maxItems, calculados pela RPC de
//     reserva, que so cria o run se couber no saldo do teto unico da rodada (decisao 24);
//   - profileScraperMode e FIXADO no corpo do run de perfil ("no email", US$ 4/mil; o outro modo custa 10);
//   - caminho ASSINCRONO sempre (CX-04): o sincrono trava em 300 s, devolve 408 e o run continua cobrando;
//   - o custo real so e fechado SETTLE_MS depois do fim do run: a cobranca assenta depois do SUCCEEDED
//     (prova 3.1 — na resposta do start ela veio 0; segundos depois, 0,004).
// O `poll` nao tem dry_run: colher nao gasta, e o run de EMPRESA que ele encadeia depois dos perfis foi
// autorizado pelo `start` (evento enriquecimento_autorizado), cabe no mesmo teto e para se a rodada cancelou.
//
// ERROS, sempre nomeados e com a NATUREZA separada (licao do poller IMAP):
//   configuracao: secret_ausente · token_recusado · apify_sem_saldo · db_erro · recusa_do_banco
//   transitorio:  http_429 · http_5xx · apify_sem_resposta · falha_de_rede · db_indisponivel ·
//                 inicio_incerto (o POST de inicio nao respondeu: teto e chaves ficam presos ate a conciliacao,
//                 ob_cx_enrich_resolve_incerto - o run pode existir e estar cobrando)
//   provedor:     apify_recusou · json_invalido · resposta_inesperada · http_4xx
//   dado:         fase_invalida · relistar_antes · teto_insuficiente
// Os do proprio run (apify_run_failed, apify_run_timed_out, apify_run_aborted, zero_linhas, teto_do_run)
// sao gravados pela colheita no run e na trilha — `201 com zero linha` e FALHA, nunca "nao tem dados".
// `secret_lookup_failed` nao existe AQUI (segredos de Edge Function Secrets); existe no cron, que le o
// LI_PUSH_SECRET do Vault (010).
//
// LGPD: nada de texto de perfil em log nem em resposta. O dataset e pedido so com os campos que decidem
// (`fields`), reduzido aqui e cortado de novo no banco. A resposta e a trilha so levam contadores e custos.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

export const ACTOR = "ob-cx-enrich";
export const APIFY = "https://api.apify.com";
// Prova 3.1: com este modo o evento cobrado e `profile`, US$ 0,004. Sem o campo, o default do ator nunca
// foi conferido — e o modo com e-mail custa 2,5x.
export const MODO_PERFIL = "Profile details no email ($4 per 1k)";
// Itens por run. A reserva tambem recusa acima de 1000.
export const MAX_POR_RUN = 500;
// Pagina do dataset na colheita (a RPC aceita ate 500).
export const PAGINA = 100;
// A parede da edge e ~150 s. O orcamento e checado ANTES de cada passo que chama alguem; o pior caso depois
// da ultima checagem que passou e lancar um run (reserva 15 s + POST 30 s + started 15 s + abort 30 s = 90 s)
// mais o plano do fim (15 s): 40 + 90 + 15 = 145 < 150 (review M4 - os 80 s de antes davam 185 s).
export const TIME_BUDGET_MS = 40_000;
export const APIFY_TIMEOUT_MS = 30_000;
export const DB_TIMEOUT_MS = 15_000;
// A cobranca assenta depois do fim do run (prova 3.1): fechar antes disso registraria o custo errado.
export const SETTLE_MS = 60_000;
// Run reservado que nunca recebeu runId (a edge morreu entre a reserva e a resposta da Apify).
export const INICIO_ORFAO_MS = 5 * 60_000;

// So os campos que decidem saem da Apify (parametro `fields` do dataset).
export const FIELDS: Record<string, string> = {
  profile: "originalQuery,publicIdentifier,location,currentPosition,experience,education,skills",
  company: "originalQuery,linkedinUrl,universalName,name,industries,employeeCount,employeeCountRange,locations,website",
};

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TERMINAIS = new Set(["SUCCEEDED", "FAILED", "TIMED-OUT", "ABORTED"]);

type Natureza = "configuracao" | "transitorio" | "provedor" | "dado" | "pedido";
type Regra = { natureza: Natureza; http: number; o_que_fazer: string };

export const FALHAS: Record<string, Regra> = {
  nao_autorizado:      { natureza: "pedido", http: 401, o_que_fazer: "Mandar o header x-li-secret com o LI_PUSH_SECRET do Vault." },
  corpo_invalido:      { natureza: "pedido", http: 400, o_que_fazer: "Mandar JSON {action, round_id}." },
  acao_invalida:       { natureza: "pedido", http: 400, o_que_fazer: "As acoes sao plan, start, poll e cancel." },
  round_id_invalido:   { natureza: "pedido", http: 400, o_que_fazer: "round_id tem de ser o uuid da rodada (so o poll dispensa)." },
  dry_run_invalido:    { natureza: "pedido", http: 400, o_que_fazer: "dry_run e true (simular, o padrao) ou false (gravar)." },
  limite_invalido:     { natureza: "pedido", http: 400, o_que_fazer: "limite e um inteiro de 1 a 1000 (quantas pessoas este start pede)." },
  secret_ausente:      { natureza: "configuracao", http: 500, o_que_fazer: "Cadastrar o segredo nomeado em detalhe nos Edge Function Secrets do projeto; vale sem redeploy." },
  rodada_inexistente:  { natureza: "pedido", http: 404, o_que_fazer: "Conferir o round_id (ob_cx_round_status)." },
  fase_invalida:       { natureza: "dado", http: 409, o_que_fazer: "O enriquecimento roda com a rodada em listada ou enriquecendo." },
  relistar_antes:      { natureza: "dado", http: 409, o_que_fazer: "A ultima listagem teve queda suspeita: relistar a rede (ob-cx-list) antes de pagar o enriquecimento." },
  teto_insuficiente:   { natureza: "dado", http: 409, o_que_fazer: "O saldo do teto da rodada nao cobre o run: subir o teto (decisao da dona) ou enriquecer menos." },
  db_indisponivel:     { natureza: "transitorio", http: 503, o_que_fazer: "O banco nao respondeu: chamar de novo em alguns minutos." },
  db_erro:             { natureza: "configuracao", http: 500, o_que_fazer: "O banco recusou com erro de SQL ou do PostgREST: ver o codigo em detalhe e o log da edge." },
  recusa_do_banco:     { natureza: "configuracao", http: 500, o_que_fazer: "Uma RPC da feature recusou a chamada da edge (codigo em detalhe): edge e banco fora de contrato." },
  token_recusado:      { natureza: "configuracao", http: 502, o_que_fazer: "A Apify recusou o APIFY_API_TOKEN dos Edge Function Secrets: conferir o token." },
  apify_sem_saldo:     { natureza: "configuracao", http: 502, o_que_fazer: "A conta da Apify nao tem credito ou plano para o run: resolver na Apify." },
  apify_recusou:       { natureza: "provedor", http: 502, o_que_fazer: "A Apify recusou o pedido do run (tipo em detalhe)." },
  http_429:            { natureza: "transitorio", http: 503, o_que_fazer: "Limite de requisicoes da Apify: chamar de novo mais tarde." },
  http_5xx:            { natureza: "transitorio", http: 503, o_que_fazer: "A Apify esta com erro: chamar de novo mais tarde." },
  http_4xx:            { natureza: "provedor", http: 502, o_que_fazer: "A Apify recusou o pedido: ver http e tipo em detalhe." },
  apify_sem_resposta:  { natureza: "transitorio", http: 503, o_que_fazer: "A Apify ficou em silencio: tentar mais tarde." },
  falha_de_rede:       { natureza: "transitorio", http: 503, o_que_fazer: "Nao chegou na Apify: chamar de novo." },
  inicio_incerto:      { natureza: "transitorio", http: 503, o_que_fazer: "O POST de inicio nao respondeu: o teto e as chaves ficam presos ate conferir o run no console da Apify e chamar ob_cx_enrich_resolve_incerto (ligar ou liberar)." },
  json_invalido:       { natureza: "provedor", http: 502, o_que_fazer: "A Apify devolveu algo que nao e JSON: chamar de novo; se repetir, abrir chamado." },
  resposta_inesperada: { natureza: "provedor", http: 502, o_que_fazer: "A resposta da Apify veio sem os campos do contrato (id, defaultDatasetId, status)." },
};

export type Falha = { motivo: string; detalhe?: Record<string, unknown> };

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

// ---------------------------------------------------------------- reducao (LGPD)
const txt = (v: unknown, n = 300): string | null => (typeof v === "string" && v.trim() !== "" ? v.trim().slice(0, n) : null);
const arr = (v: unknown): Record<string, unknown>[] =>
  Array.isArray(v) ? v.filter((x) => x && typeof x === "object" && !Array.isArray(x)) as Record<string, unknown>[] : [];
const obj = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? v as Record<string, unknown> : null;

// Uma linha do ator de perfil -> SO o que decide. Nada de about, e-mail, foto, descricao de cargo.
// Formas provadas na 3.1: originalQuery = {publicIdentifier}; currentPosition/experience com companyName e
// companyLinkedinUrl; startDate/endDate = {text}; skills = [{name}]; location = {linkedinText, parsed:{text}}.
export function pickProfile(it: unknown) {
  const o = obj(it) ?? {};
  const oq = o.originalQuery;
  const loc = obj(o.location);
  return {
    consulta: typeof oq === "string" ? txt(oq, 200) : txt(obj(oq)?.publicIdentifier, 200),
    retornado: txt(o.publicIdentifier, 200),
    location: txt(loc?.linkedinText, 200) ?? txt(obj(loc?.parsed)?.text, 200),
    atual: arr(o.currentPosition).slice(0, 3).map((p) => ({
      position: txt(p.position), companyName: txt(p.companyName), companyLinkedinUrl: txt(p.companyLinkedinUrl),
    })),
    experiencia: arr(o.experience).slice(0, 10).map((e) => ({
      position: txt(e.position), companyName: txt(e.companyName), companyLinkedinUrl: txt(e.companyLinkedinUrl),
      inicio: txt(obj(e.startDate)?.text, 20), fim: txt(obj(e.endDate)?.text, 20),
    })),
    formacao: arr(o.education).slice(0, 5).map((e) => ({
      schoolName: txt(e.schoolName), degree: txt(e.degree), fieldOfStudy: txt(e.fieldOfStudy), period: txt(e.period, 40),
    })),
    competencias: (Array.isArray(o.skills) ? o.skills : []).slice(0, 30)
      .map((s) => typeof s === "string" ? txt(s, 60) : txt(obj(s)?.name, 60))
      .filter((s): s is string => s !== null),
  };
}

// Uma linha do ator de empresa -> SO o que decide. originalQuery = {search: <a URL pedida>} (prova 3.1).
export function pickCompany(it: unknown) {
  const o = obj(it) ?? {};
  const oq = o.originalQuery;
  const ind = arr(o.industries)[0];
  const locs = arr(o.locations);
  const sede = locs.find((l) => l.headquarter === true) ?? locs[0];
  const faixa = obj(o.employeeCountRange);
  const num = (v: unknown) => (typeof v === "number" && Number.isFinite(v) ? v : null);
  return {
    consulta: typeof oq === "string" ? txt(oq) : txt(obj(oq)?.search),
    retornado: txt(o.linkedinUrl),
    universalName: txt(o.universalName, 200),
    name: txt(o.name),
    industry: txt(ind?.name, 200) ?? txt(ind?.title, 200),
    employeeCount: num(o.employeeCount),
    employeeCountRange: faixa ? { start: num(faixa.start), end: num(faixa.end) } : null,
    hq: sede ? (txt(obj(sede.parsed)?.text) ?? txt(sede.city)) : null,
    website: txt(o.website),
  };
}

// O input do run: perfil por publicIdentifiers com o modo FIXADO; empresa por URL da pagina.
export function runInput(kind: string, chaves: string[]): Record<string, unknown> {
  return kind === "profile"
    ? { profileScraperMode: MODO_PERFIL, publicIdentifiers: chaves }
    : { companies: chaves.map((s) => `https://www.linkedin.com/company/${s}/`) };
}

// O custo do run lido da Apify: usageTotalUsd e a soma dos eventos (contagem x preco). A RPC usa o MAIOR
// entre os dois e o piso itens x preco.
export function custoDoRun(run: Record<string, unknown>) {
  const ev = obj(run.chargedEventCounts) ?? {};
  const precos = obj(obj(obj(run.pricingInfo)?.pricingPerEvent)?.actorChargeEvents) ?? {};
  let eventos = 0;
  for (const [k, n] of Object.entries(ev)) {
    const p = Number(obj(precos[k])?.eventPriceUsd ?? 0);
    if (typeof n === "number" && Number.isFinite(p)) eventos += n * p;
  }
  return {
    usage_total_usd: typeof run.usageTotalUsd === "number" ? run.usageTotalUsd : null,
    eventos_usd: Math.round(eventos * 1e6) / 1e6,
    started_at: typeof run.startedAt === "string" ? run.startedAt : null,
    finished_at: typeof run.finishedAt === "string" ? run.finishedAt : null,
  };
}

// ---------------------------------------------------------------- erros
export function classifyApify(status: number, tipo: string | null): string {
  if (status === 401 || status === 403) return "token_recusado";
  if (status === 402) return "apify_sem_saldo";
  if (status === 429) return "http_429";
  if (status >= 500) return "http_5xx";
  if (status === 400 && tipo) return "apify_recusou";
  return "http_4xx";
}

// supabase-js NAO lanca em erro de PostgREST: devolve {data:null, error}. Mesma regra da ob-cx-list.
export function rpcFailure(error: { code?: string; message?: string } | null | undefined): Falha {
  const code = String(error?.code ?? "");
  const msg = String(error?.message ?? "");
  const m = /^([a-z0-9_]+):/.exec(msg);
  if (code === "22023" && m) {
    return { motivo: m[1] in FALHAS ? m[1] : "recusa_do_banco", detalhe: { codigo: m[1] } };
  }
  if (/^PGRST00[0-3]$/.test(code)) return { motivo: "db_indisponivel", detalhe: { codigo: code } };
  if (/^PGRST/.test(code)) return { motivo: "db_erro", detalhe: { codigo: code } };
  if (/^[0-9A-Z]{5}$/.test(code) && !["57014", "55P03", "40001", "40P01", "53300", "57P01", "08000", "08003", "08006"].includes(code)) {
    return { motivo: "db_erro", detalhe: { sqlstate: code } };
  }
  return { motivo: "db_indisponivel", detalhe: { codigo: code || null } };
}

type Resp = { kind: "ok"; status: number; body: unknown; headers: Headers } | { kind: "http"; status: number; body: unknown }
  | { kind: "json_invalido"; status: number } | { kind: "rede" } | { kind: "silencio" };

// Toda chamada a Apify passa aqui: token no HEADER (nunca na URL, que aparece em log), timeout no corpo.
async function apify(path: string, token: string, init: RequestInit = {}): Promise<Resp> {
  let r!: Response;
  let t!: string;
  try {
    r = await fetch(APIFY + path, {
      ...init,
      headers: { ...(init.headers ?? {}), Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      signal: AbortSignal.timeout(APIFY_TIMEOUT_MS),
    });
    t = await r.text();
  } catch (e) {
    const name = (e as { name?: string })?.name ?? "";
    return name === "TimeoutError" || name === "AbortError" ? { kind: "silencio" } : { kind: "rede" };
  }
  let body: unknown = null;
  try {
    body = t ? JSON.parse(t) : null;
  } catch {
    if (r.ok) return { kind: "json_invalido", status: r.status };
  }
  return r.ok ? { kind: "ok", status: r.status, body, headers: r.headers } : { kind: "http", status: r.status, body };
}

const tipoApify = (body: unknown): string | null => {
  const t = obj(obj(body)?.error)?.type;
  return typeof t === "string" ? t.slice(0, 100) : null;
};
const falhaDe = (r: Resp): Falha => {
  if (r.kind === "rede") return { motivo: "falha_de_rede" };
  if (r.kind === "silencio") return { motivo: "apify_sem_resposta" };
  if (r.kind === "json_invalido") return { motivo: "json_invalido", detalhe: { http: r.status } };
  if (r.kind === "http") { const tipo = tipoApify(r.body); return { motivo: classifyApify(r.status, tipo), detalhe: { http: r.status, tipo } }; }
  return { motivo: "resposta_inesperada" };
};

// ---------------------------------------------------------------- contexto
type Ctx = {
  // deno-lint-ignore no-explicit-any
  sb: any;
  token: string;
  t0: number;
  now: () => number;
};
const semTempo = (c: Ctx) => c.now() - c.t0 > TIME_BUDGET_MS;

async function rpc(c: Ctx, nome: string, args: Record<string, unknown>): Promise<{ data: Record<string, unknown> | null; falha: Falha | null }> {
  const { data, error } = await c.sb.rpc(nome, args);
  return error ? { data: null, falha: rpcFailure(error) } : { data: data ?? null, falha: null };
}

function falhar(action: string | null, roundId: string | null, f: Falha, extra: Record<string, unknown> = {}): Response {
  const regra = FALHAS[f.motivo] ?? FALHAS.db_erro;
  console.warn("ob-cx-enrich: falhou", JSON.stringify({ action, round_id: roundId, motivo: f.motivo, natureza: regra.natureza, detalhe: f.detalhe ?? null }));
  return j({
    ok: false, action, round_id: roundId, motivo: f.motivo, natureza: regra.natureza, o_que_fazer: regra.o_que_fazer,
    detalhe: f.detalhe ?? null, reuso: null, a_buscar: null, custo_projetado: null, runs: [], ...extra,
  }, regra.http);
}

// ---------------------------------------------------------------- lancar um run reservado
type RunOut = Record<string, unknown>;

async function lancar(c: Ctx, res: Record<string, unknown>): Promise<RunOut> {
  const runId = String(res.run_id);
  const kind = String(res.kind);
  const chaves = (res.chaves as string[]) ?? [];
  const qs = new URLSearchParams({ maxItems: String(res.itens), maxTotalChargeUsd: String(res.teto_do_run_usd) });
  const r = await apify(`/v2/acts/${String(res.actor)}/runs?${qs}`, c.token, {
    method: "POST", body: JSON.stringify(runInput(kind, chaves)),
  });
  const base = { run_id: runId, kind, itens: res.itens, teto_do_run_usd: res.teto_do_run_usd, auto: res.auto ?? false };
  if (r.kind !== "ok") {
    // Rede ou silencio no POST de inicio: a Apify PODE ter criado o run. O teto fica preso (inicio_incerto)
    // em vez de liberado — liberar faria um segundo run pagar pelas mesmas pessoas.
    const f = r.kind === "rede" || r.kind === "silencio" ? { motivo: "inicio_incerto", detalhe: { causa: falhaDe(r).motivo } } : falhaDe(r);
    const { falha } = await rpc(c, "ob_cx_enrich_run_fail", {
      p_run_id: runId, p_error_code: f.motivo, p_detalhe: f.detalhe ?? {}, p_actor: ACTOR, p_dry_run: false,
    });
    return { ...base, status: "falhou", motivo: f.motivo, detalhe: f.detalhe ?? null, trilha: falha ? "nao_gravada" : "gravada" };
  }
  const run = obj(obj(r.body)?.data);
  const apifyId = txt(run?.id, 40);
  const ds = txt(run?.defaultDatasetId, 40);
  if (!apifyId || !ds) {
    // 2xx sem id: nao ha o que colher nem abortar. O teto fica preso (nao se sabe o que a Apify fez).
    await rpc(c, "ob_cx_enrich_run_fail", {
      p_run_id: runId, p_error_code: "inicio_incerto", p_detalhe: { http: r.status }, p_actor: ACTOR, p_dry_run: false,
    });
    return { ...base, status: "falhou", motivo: "inicio_incerto", detalhe: { causa: "resposta_inesperada" } };
  }
  const { data: st, falha } = await rpc(c, "ob_cx_enrich_started", {
    p_run_id: runId, p_apify_run_id: apifyId, p_dataset_id: ds, p_apify_status: String(run?.status ?? "READY"),
    p_actor: ACTOR, p_dry_run: false,
  });
  if (!falha && st?.cancelar) {
    // A rodada cancelou enquanto o POST estava em andamento (review M3): o run ja esta registrado - aborta
    // agora, e a colheita fecha como cancelado com o custo REAL.
    const ab = await apify(`/v2/actor-runs/${apifyId}/abort`, c.token, { method: "POST" });
    return { ...base, status: "cancelado_no_inicio", abortado: ab.kind === "ok" };
  }
  if (falha) {
    // O run existe na Apify e o banco nao o aceitou (cancelado no meio, por exemplo): run orfao gastando.
    // Aborta na hora, para nao pagar por um resultado que ninguem vai colher.
    const ab = await apify(`/v2/actor-runs/${apifyId}/abort`, c.token, { method: "POST" });
    return { ...base, status: "orfao", motivo: falha.motivo, abortado: ab.kind === "ok" };
  }
  return { ...base, status: "rodando", apify_status: run?.status ?? null };
}

// ---------------------------------------------------------------- acoes
async function plano(c: Ctx, roundId: string) {
  return rpc(c, "ob_cx_enrich_plan", { p_round_id: roundId });
}

function resumo(p: Record<string, unknown> | null) {
  return { reuso: p?.reuso ?? null, a_buscar: p?.a_buscar ?? null, custo_projetado: p?.custo_projetado ?? null };
}

async function acaoPlan(c: Ctx, roundId: string): Promise<Response> {
  const { data, falha } = await plano(c, roundId);
  if (falha) return falhar("plan", roundId, falha);
  return j({ ok: true, action: "plan", round_id: roundId, dry_run: true, ...resumo(data), runs: [], plano: data });
}

// `limite` (opcional): quantas pessoas ESTE start pode pedir — um run so, desse tamanho. E o que contem um
// piloto (5 conexoes) sem abrir a rede inteira; sem ele, o start pede tudo o que falta, em runs de MAX_POR_RUN.
async function acaoStart(c: Ctx, roundId: string, dryRun: boolean, limite: number | null): Promise<Response> {
  const p = await plano(c, roundId);
  if (p.falha) return falhar("start", roundId, p.falha);
  const porRun = limite ?? MAX_POR_RUN;
  // Review M6: o pior caso (perfis + uma empresa nova por perfil) tem de caber no saldo ANTES de gastar - senao
  // os perfis saem e as empresas param no meio, com a rodada em 'enriquecendo' sem aviso.
  const orc = (p.data?.orcamento ?? {}) as Record<string, unknown>;
  const cp = (p.data?.custo_projetado ?? {}) as Record<string, unknown>;
  const precoPar = Number(cp.preco_perfil_usd ?? 0) + Number(cp.preco_empresa_usd ?? 0);
  const piorCaso = limite !== null
    ? Math.min(Number(cp.total_pior_caso_usd ?? 0), limite * precoPar + Number(cp.preco_run_empresa_usd ?? 0))
    : Number(cp.total_pior_caso_usd ?? 0);
  const cabe = piorCaso <= Number(orc.saldo_usd ?? 0);
  if (!cabe && !dryRun) {
    return falhar("start", roundId, { motivo: "teto_insuficiente",
      detalhe: { pior_caso_usd: piorCaso, saldo_usd: orc.saldo_usd ?? null } }, { dry_run: false, plano: p.data });
  }
  if (dryRun) {
    const runs: RunOut[] = [];
    for (const kind of ["profile", "company"]) {
      const r = await rpc(c, "ob_cx_enrich_reserve", {
        p_round_id: roundId, p_kind: kind, p_max_items: porRun, p_auto: false, p_actor: ACTOR, p_dry_run: true,
      });
      if (r.falha) return falhar("start", roundId, r.falha, { dry_run: true, plano: p.data });
      runs.push({ kind, ...(r.data ?? {}) });
    }
    return j({ ok: true, action: "start", round_id: roundId, dry_run: true, ...resumo(p.data), runs, plano: p.data,
               pior_caso_usd: piorCaso, cabe_no_teto: cabe });
  }
  const runs: RunOut[] = [];
  let parouPor: string | null = null;
  for (const kind of ["profile", "company"]) {
    for (;;) {
      if (semTempo(c)) { parouPor = "tempo"; break; }
      const r = await rpc(c, "ob_cx_enrich_reserve", {
        p_round_id: roundId, p_kind: kind, p_max_items: porRun, p_auto: false, p_actor: ACTOR, p_dry_run: false,
      });
      if (r.falha) {
        if (runs.length === 0) return falhar("start", roundId, r.falha, { dry_run: false, plano: p.data });
        parouPor = r.falha.motivo;
        break;
      }
      if (r.data?.nada_a_fazer) {
        if (r.data?.bloqueio) runs.push({ kind, status: "aguardando", bloqueio: r.data.bloqueio });
        break;
      }
      const lancado = await lancar(c, r.data!);
      runs.push(lancado);
      // Lancamento que nao rodou devolve as chaves a fila: reservar de novo aqui pagaria o mesmo erro
      // em laco ate o tempo acabar. Para no primeiro.
      if (lancado.status !== "rodando") { parouPor = String(lancado.motivo ?? lancado.status); break; }
      if (limite !== null) break;
    }
    if (parouPor) break;
  }
  const lancou = runs.some((r) => r.status === "rodando");
  const resposta = { ok: lancou || !parouPor || parouPor === "tempo", action: "start", round_id: roundId, dry_run: false, ...resumo(p.data), runs,
                     parou_por: parouPor, reinvocar: parouPor === "tempo", ms: c.now() - c.t0 };
  console.log("ob-cx-enrich: start", JSON.stringify({ ...resposta, runs: runs.map((r) => ({ kind: r.kind, status: r.status, itens: r.itens, motivo: r.motivo ?? null })) }));
  // Review m10: nada saiu por um erro nomeado -> o HTTP e o do erro, nao 200.
  return j(resposta, resposta.ok ? 200 : (FALHAS[parouPor ?? ""]?.http ?? 502));
}

// Colhe UM run: status -> paginas do dataset -> fechamento (so depois de a cobranca assentar).
async function colher(c: Ctx, run: Record<string, unknown>): Promise<RunOut> {
  const id = String(run.id);
  const out: RunOut = { run_id: id, kind: run.kind, round_id: run.round_id };
  if (run.status === "iniciado") {
    // Reservado e nunca registrado: a edge morreu entre a reserva e a Apify. Depois de INICIO_ORFAO_MS,
    // inicio_incerto (o teto fica preso: nao se sabe se o POST chegou).
    if (c.now() - Date.parse(String(run.created_at)) > INICIO_ORFAO_MS) {
      const { falha } = await rpc(c, "ob_cx_enrich_run_fail", {
        p_run_id: id, p_error_code: "inicio_incerto", p_detalhe: {}, p_actor: ACTOR, p_dry_run: false,
      });
      return { ...out, status: "falhou", motivo: "inicio_incerto", trilha: falha ? "nao_gravada" : "gravada" };
    }
    return { ...out, status: "iniciado" };
  }
  const g = await apify(`/v2/actor-runs/${String(run.apify_run_id)}`, c.token);
  if (g.kind !== "ok") return { ...out, status: "erro", ...falhaDe(g) };
  const ar = obj(obj(g.body)?.data);
  const st = String(ar?.status ?? "");
  if (!st) return { ...out, status: "erro", motivo: "resposta_inesperada" };
  if (!TERMINAIS.has(st)) {
    const { falha } = await rpc(c, "ob_cx_enrich_harvest", {
      p_run_id: id, p_apify_status: st, p_offset: 0, p_items: [], p_final: false, p_custo: {}, p_actor: ACTOR, p_dry_run: false,
    });
    return falha ? { ...out, status: "erro", ...falha } : { ...out, status: "rodando", apify_status: st };
  }

  let offset = Number(run.harvest_offset ?? 0);
  let paginas = 0;
  const ds = String(run.dataset_id);
  const pick = run.kind === "profile" ? pickProfile : pickCompany;
  for (;;) {
    if (semTempo(c)) return { ...out, status: "colhendo", apify_status: st, harvest_offset: offset, paginas, reinvocar: true };
    // Sem `clean`: com ele a Apify pula item vazio e a pagina volta mais curta que o offset avancado (review
    // m3). O fim e a pagina VAZIA, nunca a pagina curta.
    const qs = new URLSearchParams({ offset: String(offset), limit: String(PAGINA), fields: FIELDS[String(run.kind)] });
    const d = await apify(`/v2/datasets/${ds}/items?${qs}`, c.token);
    if (d.kind !== "ok") return { ...out, status: "erro", ...falhaDe(d), harvest_offset: offset };
    if (!Array.isArray(d.body)) return { ...out, status: "erro", motivo: "resposta_inesperada", harvest_offset: offset };
    const linhas = (d.body as unknown[]).map(pick);
    if (linhas.length === 0) break;
    const h = await rpc(c, "ob_cx_enrich_harvest", {
      p_run_id: id, p_apify_status: st, p_offset: offset, p_items: linhas, p_final: false, p_custo: {}, p_actor: ACTOR, p_dry_run: false,
    });
    if (h.falha) return { ...out, status: "erro", ...h.falha, harvest_offset: offset };
    if (h.data?.ja_fechado) return { ...out, status: String(h.data.status) };
    offset = Number(h.data?.harvest_offset ?? offset + linhas.length);
    paginas++;
    if (h.data?.pagina_repetida) continue;
  }

  // A cobranca assenta depois do fim (prova 3.1). Antes de SETTLE_MS, o run fica para a proxima colheita.
  const fim = Date.parse(String(ar?.finishedAt ?? ""));
  if (!Number.isFinite(fim) || c.now() - fim < SETTLE_MS) {
    return { ...out, status: "aguardando_cobranca", apify_status: st, harvest_offset: offset, paginas };
  }
  if (semTempo(c)) return { ...out, status: "colhendo", apify_status: st, harvest_offset: offset, paginas, reinvocar: true };
  const g2 = await apify(`/v2/actor-runs/${String(run.apify_run_id)}`, c.token);
  if (g2.kind !== "ok") return { ...out, status: "erro", ...falhaDe(g2), harvest_offset: offset };
  const custo = custoDoRun(obj(obj(g2.body)?.data) ?? {});
  const f = await rpc(c, "ob_cx_enrich_harvest", {
    p_run_id: id, p_apify_status: st, p_offset: offset, p_items: [], p_final: true, p_custo: custo, p_actor: ACTOR, p_dry_run: false,
  });
  if (f.falha) return { ...out, status: "erro", ...f.falha, harvest_offset: offset };
  const r = f.data ?? {};
  // LGPD (review m7): colhido e fechado, o dataset com o payload cru nao precisa ficar na Apify. Melhor esforco:
  // se o DELETE falhar, a retencao da propria Apify apaga depois - e a resposta diz que ficou.
  const del = await apify(`/v2/datasets/${ds}`, c.token, { method: "DELETE" });
  return { ...out, status: r.status ?? null, motivo: r.motivo ?? null, apify_status: st, paginas,
           dataset_apagado: del.kind === "ok",
           recebidos: r.recebidos ?? null, sem_retorno: r.sem_retorno ?? null, marcados_sem_dado: r.marcados_sem_dado ?? null,
           custo_usd: r.custo_usd ?? null, teto_do_run_usd: r.teto_do_run_usd ?? null, completo: r.completo ?? null };
}

async function acaoPoll(c: Ctx, roundId: string | null): Promise<Response> {
  let q = c.sb.from("ob_cx_enrich_runs")
    .select("id, round_id, kind, status, apify_run_id, dataset_id, harvest_offset, created_at")
    .in("status", ["iniciado", "rodando", "sucedido"]).order("created_at", { ascending: true }).limit(20);
  if (roundId) q = q.eq("round_id", roundId);
  const { data: abertos, error } = await q;
  if (error) return falhar("poll", roundId, rpcFailure(error));

  const runs: RunOut[] = [];
  let reinvocar = false;
  for (const run of (abertos ?? []) as Record<string, unknown>[]) {
    if (semTempo(c)) { reinvocar = true; break; }
    const r = await colher(c, run);
    runs.push(r);
    if (r.reinvocar) { reinvocar = true; break; }
  }

  // Empresas depois dos perfis: a reserva so lanca se a rodada autorizou, nao cancelou, nao tem perfil
  // aberto e cabe no teto (p_auto). Rodadas em 'enriquecendo' sao poucas.
  if (!reinvocar && !semTempo(c)) {
    let qr = c.sb.from("ob_cx_rounds").select("id").eq("phase", "enriquecendo").limit(20);
    if (roundId) qr = qr.eq("id", roundId);
    const { data: rodadas, error: er } = await qr;
    if (er) runs.push({ status: "erro", ...rpcFailure(er), etapa: "encadear_empresas" });
    for (const rd of (rodadas ?? []) as Record<string, unknown>[]) {
      if (semTempo(c)) { reinvocar = true; break; }
      const r = await rpc(c, "ob_cx_enrich_reserve", {
        p_round_id: rd.id, p_kind: "company", p_max_items: MAX_POR_RUN, p_auto: true, p_actor: ACTOR, p_dry_run: false,
      });
      if (r.falha) { runs.push({ round_id: rd.id, kind: "company", status: "erro", ...r.falha }); continue; }
      if (r.data?.nada_a_fazer) {
        if (r.data.bloqueio === "teto_insuficiente") runs.push({ round_id: rd.id, kind: "company", status: "aguardando", bloqueio: "teto_insuficiente" });
        continue;
      }
      runs.push({ round_id: rd.id, ...(await lancar(c, r.data!)) });
    }
  }

  let p: Record<string, unknown> | null = null;
  if (roundId) p = (await plano(c, roundId)).data;
  const resposta = { ok: true, action: "poll", round_id: roundId, dry_run: false, ...resumo(p), runs, reinvocar, ms: c.now() - c.t0 };
  console.log("ob-cx-enrich: poll", JSON.stringify({ round_id: roundId, runs: runs.map((r) => ({ kind: r.kind, status: r.status, motivo: r.motivo ?? null, custo_usd: r.custo_usd ?? null })), reinvocar }));
  return j(resposta, 200);
}

async function acaoCancel(c: Ctx, roundId: string, dryRun: boolean): Promise<Response> {
  const r = await rpc(c, "ob_cx_enrich_cancel", { p_round_id: roundId, p_actor: ACTOR, p_dry_run: dryRun });
  if (r.falha) return falhar("cancel", roundId, r.falha, { dry_run: dryRun });
  const runs: RunOut[] = [];
  for (const a of (r.data?.abortar as Record<string, unknown>[]) ?? []) {
    if (dryRun) { runs.push({ run_id: a.run_id, status: "seria_abortado" }); continue; }
    const ab = await apify(`/v2/actor-runs/${String(a.apify_run_id)}/abort`, c.token, { method: "POST" });
    runs.push({ run_id: a.run_id, status: ab.kind === "ok" ? "abortado" : "erro", ...(ab.kind === "ok" ? {} : falhaDe(ab)) });
  }
  const p = (await plano(c, roundId)).data;
  return j({ ok: true, action: "cancel", round_id: roundId, dry_run: dryRun, ...resumo(p), runs,
             runs_nao_iniciados: r.data?.runs_nao_iniciados ?? 0 });
}

// ---------------------------------------------------------------- entrada
export async function handler(req: Request, now: () => number = Date.now): Promise<Response> {
  if (req.method !== "POST") return j({ ok: false, motivo: "metodo_invalido" }, 405);
  const t0 = now();

  // Falha fechada: nada de banco nem de Apify antes do header.
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return falhar(null, null, { motivo: "secret_ausente", detalhe: { segredo: "LI_PUSH_SECRET" } });
  if (req.headers.get("x-li-secret") !== secret) return falhar(null, null, { motivo: "nao_autorizado" });

  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object" || Array.isArray(body)) return falhar(null, null, { motivo: "corpo_invalido" });
  const action = String(body.action ?? "");
  if (!["plan", "start", "poll", "cancel"].includes(action)) {
    return falhar(null, null, { motivo: "acao_invalida", detalhe: { acoes: ["plan", "start", "poll", "cancel"] } });
  }
  const roundId = body.round_id === undefined || body.round_id === null ? null : String(body.round_id);
  if (roundId !== null && !UUID_RE.test(roundId)) return falhar(action, null, { motivo: "round_id_invalido" });
  if (roundId === null && action !== "poll") return falhar(action, null, { motivo: "round_id_invalido" });
  if (body.dry_run !== undefined && typeof body.dry_run !== "boolean") return falhar(action, roundId, { motivo: "dry_run_invalido" });
  const dryRun = body.dry_run !== false;
  const limite = body.limite === undefined || body.limite === null ? null : body.limite;
  if (limite !== null && !(Number.isInteger(limite) && limite >= 1 && limite <= 1000)) {
    return falhar(action, roundId, { motivo: "limite_invalido" });
  }

  const token = Deno.env.get("APIFY_API_TOKEN");
  const sbUrl = Deno.env.get("SUPABASE_URL");
  const sbKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  for (const [nome, v] of [["APIFY_API_TOKEN", token], ["SUPABASE_URL", sbUrl], ["SUPABASE_SERVICE_ROLE_KEY", sbKey]]) {
    if (!v) return falhar(action, roundId, { motivo: "secret_ausente", detalhe: { segredo: nome } });
  }
  const sb = createClient(sbUrl!, sbKey!, {
    global: {
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const limite = AbortSignal.timeout(DB_TIMEOUT_MS);
        return fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, limite]) : limite });
      },
    },
  });
  const c: Ctx = { sb, token: token!, t0, now };

  if (action === "plan") return acaoPlan(c, roundId!);
  if (action === "start") return acaoStart(c, roundId!, dryRun, limite as number | null);
  if (action === "cancel") return acaoCancel(c, roundId!, dryRun);
  return acaoPoll(c, roundId);
}

Deno.serve((req) => handler(req));
