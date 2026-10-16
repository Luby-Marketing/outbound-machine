// ob-cx-list — a rede de 1o grau da conta, em ob_cx_network (tarefa 2.0 de prd-campanha-conexoes).
//
// Contrato: POST + header x-li-secret, corpo {action:"list", round_id, dry_run?}
//   -> {ok, dry_run, round_id, fase, paginas, itens, novos, cursor_esgotado, ...}
// verify_jwt=false e FALHA FECHADA no header, antes de qualquer leitura de banco ou chamada externa.
// dry_run DEFAULT TRUE (como as RPCs, CX-23): lista de verdade (e de graca e nao visita ninguem) e devolve
// o que aconteceria, sem gravar nada; `dry_run:false` grava.
//
// O QUE ELA FAZ, e so isso: GET {UNIPILE_DSN}/api/v1/users/relations da conta da rodada, pagina pelo
// `cursor` ate ele vir null (NUNCA por divisao de total: limit=500 devolveu 480, CX-01), e entrega cada
// pagina, com SO os campos que a lista devolve (CX-02), a public.ob_cx_network_apply. No fim,
// public.ob_cx_list_finish confere o conjunto inteiro no banco e anda a rodada criada -> listada.
// A regra (minusculas, tetos, data, idempotencia, fase) e do plpgsql (007_ob_cx_network_apply.sql);
// aqui e adaptador.
//
// FRONTEIRA DA FEATURE: listar pela sessao, ler perfil NUNCA pela sessao. Esta edge so chama
// /users/relations (a lista) e, para diagnosticar um 401/403, /accounts/{id} (metadado da conta na
// Unipile, nao toca o LinkedIn). Nenhuma rota de perfil — a suite 008 trava isso.
//
// RETOMADA (RF-03, CX-29): relista do ZERO a cada chamada. O cursor nao e guardado (opaco, da sessao do
// provedor); cada pagina e gravada assim que chega, e o upsert e idempotente — interromper no meio e
// chamar de novo termina a rodada sem item perdido nem duplicado. A rede de 811 sai em ~4 s.
//
// ERROS, sempre nomeados e com a NATUREZA separada (licao dos dois bugs do poller IMAP: transitorio
// reportado como configuracao vira diagnostico errado permanente):
//   configuracao: secret_ausente · chave_recusada (a UNIPILE_API_KEY desta edge) · db_erro · recusa_do_banco
//   transitorio:  http_429 · http_5xx · unipile_sem_resposta · falha_de_rede · tempo_esgotado ·
//                 db_indisponivel · contagem_divergente
//   conta:        conta_desconectada (conta em CREDENTIALS: RECONECTAR, nunca recriar) · conta_recusada ·
//                 conta_inexistente_na_unipile (reconectar NAO resolve)
//   dado:         rede_vazia (lista vazia e FALHA, nunca "essa conta nao tem conexoes") · fase_invalida
//   provedor:     json_invalido · resposta_inesperada · paginacao_travada · paginacao_sem_fim · http_4xx
// `secret_lookup_failed` nao existe AQUI: os segredos desta edge vem de Edge Function Secrets (Deno.env),
// que nao tem falha transitoria de leitura; o Vault so e lido por quem a chama por net.http_post.
//
// LGPD: nada de texto de perfil em log nem em resposta de erro. Do corpo de erro da Unipile so se
// aproveita o `type` ("errors/..."); a resposta de sucesso so traz contadores.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

export const ACTOR = "ob-cx-list";
// Pedido, nao promessa (CX-01). 500 foi o maior medido: 480 por pagina, ~1,2 s.
export const PAGE_LIMIT = 500;
// 80 x ~480 = ~38 mil: a contagem de paginas nunca e o que barra uma rede real (o teto do LinkedIn e 30
// mil, 63 paginas); quem barra antes e o TEMPO (abaixo). Passar disso e provedor andando em falso.
export const MAX_PAGES = 80;
// A parede da edge e ~150 s. O relogio comeca na ENTRADA do handler (inclui a leitura da rodada) e o
// orcamento e checado ANTES de cada pagina, descontando o pior caso do que vem depois da ultima checagem
// (re-verificacao do review, m3): pagina (20 s) + RPC da pagina (15 s) + finish (15 s) + trilha da falha
// (15 s) = 65 s. 80 + 65 = 145 < 150. No ritmo medido ao vivo (~1,6 s por pagina lida E gravada), 80 s
// cobrem ~50 paginas = ~24 mil conexoes. Rede maior que isso da tempo_esgotado SEMPRE (a retomada relista
// do zero) - fora do escopo do PRD (redes de ate ~5 mil); retomar pelo cursor fica registrado como divida.
export const TIME_BUDGET_MS = 80_000;
// 20 s de silencio = servico ou conta fora, nao credencial (licao do poller IMAP).
export const FETCH_TIMEOUT_MS = 20_000;
export const ACCOUNTS_TIMEOUT_MS = 10_000;
// supabase-js nao tem timeout proprio: sem isto uma RPC presa estoura a parede sem resposta nem trilha.
export const DB_TIMEOUT_MS = 15_000;
// Paginas vazias seguidas COM cursor: provedor andando em falso.
export const MAX_EMPTY_PAGES = 3;

// Os unicos campos que a lista devolve e que a feature guarda (CX-02). profile_picture_url e `object`
// ficam de fora: nao decidem nada.
export const LIST_FIELDS = [
  "first_name", "last_name", "headline", "public_identifier", "public_profile_url",
  "created_at", "member_id", "member_urn", "connection_urn",
] as const;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Natureza = "configuracao" | "transitorio" | "conta" | "dado" | "provedor" | "pedido";
type Regra = { natureza: Natureza; http: number; o_que_fazer: string };

// O que a skill diz em portugues sai daqui. http e o status desta edge, nao o da Unipile.
export const FALHAS: Record<string, Regra> = {
  nao_autorizado:       { natureza: "pedido", http: 401, o_que_fazer: "Mandar o header x-li-secret com o LI_PUSH_SECRET do Vault." },
  corpo_invalido:       { natureza: "pedido", http: 400, o_que_fazer: "Mandar JSON {action:\"list\", round_id}." },
  acao_invalida:        { natureza: "pedido", http: 400, o_que_fazer: "A unica acao e \"list\"." },
  round_id_invalido:    { natureza: "pedido", http: 400, o_que_fazer: "round_id tem de ser o uuid da rodada." },
  dry_run_invalido:     { natureza: "pedido", http: 400, o_que_fazer: "dry_run e true (simular, o padrao) ou false (gravar)." },
  secret_ausente:       { natureza: "configuracao", http: 500, o_que_fazer: "Cadastrar o segredo nomeado em detalhe nos Edge Function Secrets do projeto; vale sem redeploy." },
  rodada_inexistente:   { natureza: "pedido", http: 404, o_que_fazer: "Conferir o round_id (ob_cx_round_status)." },
  fase_invalida:        { natureza: "dado", http: 409, o_que_fazer: "A rede so e listada com a rodada em criada ou listada." },
  db_indisponivel:      { natureza: "transitorio", http: 503, o_que_fazer: "O banco nao respondeu: chamar de novo em alguns minutos (relistar e idempotente)." },
  db_erro:              { natureza: "configuracao", http: 500, o_que_fazer: "O banco recusou a escrita com erro de SQL ou do PostgREST: ver o codigo em detalhe e o log da edge." },
  recusa_do_banco:      { natureza: "configuracao", http: 500, o_que_fazer: "Uma RPC da feature recusou a chamada da edge (codigo em detalhe): edge e banco estao fora de contrato. Ver o log da edge." },
  contagem_divergente:  { natureza: "transitorio", http: 409, o_que_fazer: "Alguem gravou no meio: chamar de novo (relista do zero)." },
  chave_recusada:       { natureza: "configuracao", http: 502, o_que_fazer: "A Unipile recusou a UNIPILE_API_KEY desta edge (a conta do LinkedIn nao tem culpa): conferir a chave nos Edge Function Secrets." },
  conta_desconectada:   { natureza: "conta", http: 409, o_que_fazer: "A conta caiu na Unipile (CREDENTIALS): RECONECTAR a mesma conta (unipile-accounts action=reconnect) e reativar em li_senders. Nunca criar outra: o id e a chave da fila." },
  conta_recusada:       { natureza: "conta", http: 409, o_que_fazer: "A chave e a conta respondem, mas a Unipile recusou a listagem desta conta (permissao/plano): ver o tipo em detalhe." },
  conta_inexistente_na_unipile: { natureza: "conta", http: 409, o_que_fazer: "A Unipile nao conhece esta conta: o id gravado em li_senders nao existe mais la, e reconectar NAO resolve. Conferir com quem administra a Unipile; conta nova tem id novo e e decisao a parte." },
  http_429:             { natureza: "transitorio", http: 503, o_que_fazer: "Limite de requisicoes da Unipile: esperar e chamar de novo." },
  http_5xx:             { natureza: "transitorio", http: 503, o_que_fazer: "A Unipile ou o LinkedIn estao com erro: chamar de novo mais tarde." },
  http_4xx:             { natureza: "provedor", http: 502, o_que_fazer: "A Unipile recusou o pedido: ver http e tipo em detalhe." },
  unipile_sem_resposta: { natureza: "transitorio", http: 503, o_que_fazer: "A Unipile ficou em silencio: silencio longo costuma ser servico/conta fora, nao credencial. Tentar mais tarde." },
  falha_de_rede:        { natureza: "transitorio", http: 503, o_que_fazer: "Nao chegou na Unipile: chamar de novo." },
  tempo_esgotado:       { natureza: "transitorio", http: 503, o_que_fazer: "A listagem passou do tempo da edge; o lido ja esta gravado. Chamar de novo." },
  json_invalido:        { natureza: "provedor", http: 502, o_que_fazer: "A Unipile devolveu algo que nao e JSON: chamar de novo; se repetir, abrir chamado." },
  resposta_inesperada:  { natureza: "provedor", http: 502, o_que_fazer: "A lista veio sem `items`: o contrato da Unipile mudou? Nada foi dado como lido." },
  paginacao_travada:    { natureza: "provedor", http: 502, o_que_fazer: "A Unipile repetiu cursor ou devolveu paginas vazias seguidas: chamar de novo mais tarde." },
  paginacao_sem_fim:    { natureza: "provedor", http: 502, o_que_fazer: "Passou de MAX_PAGES sem o cursor esgotar: investigar antes de chamar de novo." },
  rede_vazia:           { natureza: "dado", http: 422, o_que_fazer: "A lista veio vazia: isso e FALHA, nao conta sem conexoes. Conferir se a conta esta conectada e chamar de novo." },
};

export type Falha = { motivo: string; detalhe?: Record<string, unknown> };

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

export function dsnRoot(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d;
}

// So os campos da lista, e so valores primitivos. A normalizacao (minusculas, tetos, data em ms) e da RPC.
export function pickListFields(item: unknown): Record<string, string | number | boolean | null> {
  const out: Record<string, string | number | boolean | null> = {};
  if (!item || typeof item !== "object" || Array.isArray(item)) return out;
  const src = item as Record<string, unknown>;
  for (const k of LIST_FIELDS) {
    const v = src[k];
    if (v === null || typeof v === "string" || typeof v === "number" || typeof v === "boolean") out[k] = v;
  }
  return out;
}

// O tipo do erro da Unipile ("errors/disconnected_account"), nunca o corpo (pode ter texto de perfil).
export function unipileType(body: unknown): string | null {
  const t = (body as Record<string, unknown> | null)?.type;
  return typeof t === "string" ? t.slice(0, 100) : null;
}

const DESCONECTADA_RE = /disconnect|credentials|expired|reconnect/i;

// Um 401/403 da lista tem duas causas opostas — a CHAVE da edge ou a CONTA do LinkedIn — e o remedio de
// uma estraga a outra (rotacionar chave sadia; reconectar conta sadia). Quem decide e /accounts/{id},
// que so fala com a Unipile: se ELA tambem recusa, e a chave; se responde, o problema e a conta.
export async function classifyAuthFailure(
  status: number,
  body: unknown,
  probeAccount: () => Promise<{ status: number; body: unknown } | "rede" | "silencio" | "json_invalido">,
): Promise<Falha> {
  const tipo = unipileType(body);
  const probe = await probeAccount();
  // O diagnostico so vale se o /accounts RESPONDEU de verdade. Falha passageira dele nao diz nada da
  // conta: e transitoria, nunca "conta recusada" (review da 2.0, M1).
  if (probe === "rede") return { motivo: "falha_de_rede", detalhe: { http: status, tipo, diagnostico: "accounts_sem_rede" } };
  if (probe === "silencio") return { motivo: "unipile_sem_resposta", detalhe: { http: status, tipo, diagnostico: "accounts_sem_resposta" } };
  if (probe === "json_invalido") return { motivo: "json_invalido", detalhe: { http: status, tipo, diagnostico: "accounts_json_invalido" } };
  if (probe.status === 401 || probe.status === 403) {
    return { motivo: "chave_recusada", detalhe: { http: status, tipo, http_accounts: probe.status } };
  }
  if (probe.status === 404) {
    // A Unipile nao conhece a conta: o id gravado em li_senders nao existe mais la. Reconectar
    // (que preserva o id) nao tem o que preservar.
    return { motivo: "conta_inexistente_na_unipile", detalhe: { http: status, tipo, http_accounts: 404 } };
  }
  if (probe.status < 200 || probe.status >= 300) {
    return { motivo: classifyHttp(probe.status), detalhe: { http: status, tipo, http_accounts: probe.status, diagnostico: "accounts_falhou" } };
  }
  const sources = (probe.body as Record<string, unknown> | null)?.sources;
  const estados = Array.isArray(sources)
    ? sources.map((s) => String((s as Record<string, unknown>)?.status ?? "")).filter(Boolean)
    : [];
  const caiu = estados.some((e) => e !== "OK" && e !== "CONNECTING");
  if (caiu || (tipo !== null && DESCONECTADA_RE.test(tipo))) {
    return { motivo: "conta_desconectada", detalhe: { http: status, tipo, http_accounts: probe.status, estado: estados.join(",") || null } };
  }
  return { motivo: "conta_recusada", detalhe: { http: status, tipo, http_accounts: probe.status, estado: estados.join(",") || null } };
}

export function classifyHttp(status: number): string {
  if (status === 429) return "http_429";
  if (status >= 500) return "http_5xx";
  return "http_4xx";
}

// supabase-js NAO lanca em erro de PostgREST: devolve {data:null, error}. A natureza sai do codigo
// (review da 2.0, m2):
//   22023 + "codigo:" -> a recusa nomeada, se a edge a conhece; senao recusa_do_banco (fora de contrato)
//   PGRST000..003     -> o PostgREST nao alcancou o banco (conexao, pool): transitorio
//   PGRST* (o resto)  -> funcao inexistente (202), JWT (301), linha a mais (116)...: configuracao
//   SQLSTATE de cancelamento/lock_timeout (55P03)/concorrencia/conexao -> transitorio; outro -> configuracao
//   sem codigo        -> rede, ou o timeout DB_TIMEOUT_MS desta edge: transitorio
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

type Fetched = { kind: "ok"; status: number; body: unknown } | { kind: "http"; status: number; body: unknown }
  | { kind: "json_invalido"; status: number } | { kind: "rede" } | { kind: "silencio" };

const falhaDeTransporte = (e: unknown): Fetched => {
  const name = (e as { name?: string })?.name ?? "";
  return name === "TimeoutError" || name === "AbortError" ? { kind: "silencio" } : { kind: "rede" };
};

async function getJson(url: string, key: string, timeoutMs: number): Promise<Fetched> {
  let r!: Response;
  let txt!: string;
  try {
    r = await fetch(url, {
      headers: { "X-API-KEY": key, accept: "application/json" },
      signal: AbortSignal.timeout(timeoutMs),
    });
    // O timeout vale tambem para o CORPO. Um corpo cortado no meio e falha de transporte, nunca
    // "a lista veio sem items" (review da 2.0, M2).
    txt = await r.text();
  } catch (e) {
    return falhaDeTransporte(e);
  }
  let body: unknown = null;
  try {
    body = txt ? JSON.parse(txt) : null;
  } catch {
    if (r.ok) return { kind: "json_invalido", status: r.status };
  }
  return r.ok ? { kind: "ok", status: r.status, body } : { kind: "http", status: r.status, body };
}

type Somas = {
  recebidos: number; validos: number; sem_identificador: number; repetidos: number; data_invalida: number;
  novos_na_rede: number; atualizados_na_rede: number; novos_na_rodada: number; voltaram_a_rede: number;
};

type Contexto = {
  // deno-lint-ignore no-explicit-any
  sb: any;
  roundId: string;
  dryRun: boolean;
  t0: number;
  paginas: number;
  identificadores: Set<string>;
  somas: Somas;
};

async function falhar(ctx: Contexto | null, f: Falha, roundId: string | null): Promise<Response> {
  const regra = FALHAS[f.motivo] ?? FALHAS.db_erro;
  let trilha: "gravada" | "nao_gravada" | "dry_run" | "sem_rodada" = "sem_rodada";
  if (ctx) {
    trilha = "dry_run";
    if (!ctx.dryRun) {
      const det = { ...(f.detalhe ?? {}), paginas_lidas: ctx.paginas, itens_lidos: ctx.identificadores.size, ms: Date.now() - ctx.t0 };
      const { error } = await ctx.sb.rpc("ob_cx_list_fail", {
        p_round_id: ctx.roundId, p_motivo: f.motivo, p_detalhe: det, p_actor: ACTOR, p_dry_run: false,
      });
      trilha = error ? "nao_gravada" : "gravada";
      if (error) {
        console.error("ob-cx-list: a falha nao foi para a trilha", JSON.stringify({
          round_id: ctx.roundId, motivo: f.motivo, rpc_code: error.code ?? null, rpc_msg: String(error.message ?? "").slice(0, 200),
        }));
      }
    }
  }
  console.warn("ob-cx-list: listagem nao fechou", JSON.stringify({
    round_id: roundId, motivo: f.motivo, natureza: regra.natureza, detalhe: f.detalhe ?? null,
    paginas: ctx?.paginas ?? 0, itens_lidos: ctx?.identificadores.size ?? 0,
  }));
  return j({
    ok: false,
    round_id: roundId,
    dry_run: ctx?.dryRun ?? null,
    motivo: f.motivo,
    natureza: regra.natureza,
    o_que_fazer: regra.o_que_fazer,
    detalhe: f.detalhe ?? null,
    paginas: ctx?.paginas ?? 0,
    // Mesma forma do sucesso (contrato da tarefa): itens/novos so existem quando a listagem fecha.
    itens: null,
    novos: null,
    itens_lidos: ctx?.identificadores.size ?? 0,
    cursor_esgotado: false,
    trilha,
  }, regra.http);
}

export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return j({ ok: false, motivo: "metodo_invalido" }, 405);
  // O relogio do orcamento comeca aqui, nao depois da leitura da rodada (re-verificacao, m3).
  const t0 = Date.now();

  // Falha fechada: nada de banco nem de Unipile antes do header.
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return falhar(null, { motivo: "secret_ausente", detalhe: { segredo: "LI_PUSH_SECRET" } }, null);
  if (req.headers.get("x-li-secret") !== secret) return falhar(null, { motivo: "nao_autorizado" }, null);

  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object" || Array.isArray(body)) return falhar(null, { motivo: "corpo_invalido" }, null);
  if (body.action !== "list") return falhar(null, { motivo: "acao_invalida", detalhe: { acoes: ["list"] } }, null);
  const roundId = String(body.round_id ?? "");
  if (!UUID_RE.test(roundId)) return falhar(null, { motivo: "round_id_invalido" }, null);
  if (body.dry_run !== undefined && typeof body.dry_run !== "boolean") return falhar(null, { motivo: "dry_run_invalido" }, roundId);
  const dryRun = body.dry_run !== false;

  const key = Deno.env.get("UNIPILE_API_KEY");
  const root = dsnRoot();
  const sbUrl = Deno.env.get("SUPABASE_URL");
  const sbKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  for (const [nome, v] of [["UNIPILE_API_KEY", key], ["UNIPILE_DSN", root], ["SUPABASE_URL", sbUrl], ["SUPABASE_SERVICE_ROLE_KEY", sbKey]]) {
    if (!v) return falhar(null, { motivo: "secret_ausente", detalhe: { segredo: nome } }, roundId);
  }

  const sb = createClient(sbUrl!, sbKey!, {
    global: {
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const limite = AbortSignal.timeout(DB_TIMEOUT_MS);
        return fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, limite]) : limite });
      },
    },
  });
  const { data: round, error: re } = await sb
    .from("ob_cx_rounds").select("id, unipile_account_id, phase").eq("id", roundId).maybeSingle();
  if (re) return falhar(null, rpcFailure(re), roundId);
  if (!round) return falhar(null, { motivo: "rodada_inexistente" }, roundId);
  if (round.phase !== "criada" && round.phase !== "listada") {
    return falhar(null, { motivo: "fase_invalida", detalhe: { fase: round.phase } }, roundId);
  }

  const ctx: Contexto = {
    sb, roundId, dryRun, t0, paginas: 0, identificadores: new Set(),
    somas: { recebidos: 0, validos: 0, sem_identificador: 0, repetidos: 0, data_invalida: 0,
             novos_na_rede: 0, atualizados_na_rede: 0, novos_na_rodada: 0, voltaram_a_rede: 0 },
  };
  const account = String(round.unipile_account_id);
  const relationsUrl = (cursor: string | null) => {
    const u = new URL(root + "/api/v1/users/relations");
    u.searchParams.set("account_id", account);
    u.searchParams.set("limit", String(PAGE_LIMIT));
    if (cursor) u.searchParams.set("cursor", cursor);
    return u.toString();
  };
  const probeAccount = async () => {
    const r = await getJson(root + "/api/v1/accounts/" + encodeURIComponent(account), key!, ACCOUNTS_TIMEOUT_MS);
    if (r.kind === "rede" || r.kind === "silencio" || r.kind === "json_invalido") return r.kind;
    return { status: r.status, body: r.body };
  };

  let cursor: string | null = null;
  const cursoresVistos = new Set<string>();
  let vaziasSeguidas = 0;

  for (;;) {
    if (ctx.paginas >= MAX_PAGES) return falhar(ctx, { motivo: "paginacao_sem_fim", detalhe: { paginas_lidas: ctx.paginas } }, roundId);
    if (Date.now() - ctx.t0 > TIME_BUDGET_MS) return falhar(ctx, { motivo: "tempo_esgotado", detalhe: { pagina: ctx.paginas + 1 } }, roundId);

    const r = await getJson(relationsUrl(cursor), key!, FETCH_TIMEOUT_MS);
    const pagina = ctx.paginas + 1;
    if (r.kind === "rede") return falhar(ctx, { motivo: "falha_de_rede", detalhe: { pagina } }, roundId);
    if (r.kind === "silencio") return falhar(ctx, { motivo: "unipile_sem_resposta", detalhe: { pagina, ms: FETCH_TIMEOUT_MS } }, roundId);
    if (r.kind === "json_invalido") return falhar(ctx, { motivo: "json_invalido", detalhe: { pagina, http: r.status } }, roundId);
    if (r.kind === "http") {
      const f = r.status === 401 || r.status === 403
        ? await classifyAuthFailure(r.status, r.body, probeAccount)
        : { motivo: classifyHttp(r.status), detalhe: { http: r.status, tipo: unipileType(r.body) } };
      f.detalhe = { ...(f.detalhe ?? {}), pagina };
      return falhar(ctx, f, roundId);
    }

    const data = r.body as Record<string, unknown> | null;
    if (!data || !Array.isArray(data.items)) {
      return falhar(ctx, { motivo: "resposta_inesperada", detalhe: { pagina } }, roundId);
    }
    ctx.paginas = pagina;
    const items = (data.items as unknown[]).map(pickListFields);

    if (items.length > 0) {
      for (const it of items) {
        const pid = it.public_identifier;
        if (typeof pid === "string" || typeof pid === "number") ctx.identificadores.add(String(pid));
      }
      // Grava a pagina assim que chega (RF-03): o que ja foi lido nao se perde se a listagem cair depois.
      const { data: res, error } = await ctx.sb.rpc("ob_cx_network_apply", {
        p_round_id: roundId, p_items: items, p_dry_run: dryRun,
      });
      if (error) {
        const f = rpcFailure(error);
        return falhar(ctx, { motivo: f.motivo, detalhe: { ...(f.detalhe ?? {}), pagina } }, roundId);
      }
      for (const k of Object.keys(ctx.somas) as (keyof Somas)[]) ctx.somas[k] += Number(res?.[k] ?? 0);
      vaziasSeguidas = 0;
    } else {
      vaziasSeguidas++;
    }

    const next = typeof data.cursor === "string" && data.cursor !== "" ? data.cursor : null;
    if (!next) break;
    if (cursoresVistos.has(next) || vaziasSeguidas >= MAX_EMPTY_PAGES) {
      return falhar(ctx, { motivo: "paginacao_travada", detalhe: { pagina } }, roundId);
    }
    cursoresVistos.add(next);
    cursor = next;
  }

  // Cursor esgotou. Lista vazia e FALHA (a RPC tambem recusa, mas sem pagina nao ha o que conferir).
  if (ctx.identificadores.size === 0) {
    return falhar(ctx, { motivo: "rede_vazia", detalhe: { paginas_lidas: ctx.paginas, recebidos: ctx.somas.recebidos } }, roundId);
  }

  const ms = Date.now() - ctx.t0;
  const { data: fim, error: fe } = await ctx.sb.rpc("ob_cx_list_finish", {
    p_round_id: roundId,
    p_identifiers: [...ctx.identificadores],
    p_paginas: ctx.paginas,
    p_contadores: { ...ctx.somas, ms },
    p_actor: ACTOR,
    p_dry_run: dryRun,
  });
  if (fe) return falhar(ctx, rpcFailure(fe), roundId);

  const itens = Number(fim?.itens ?? 0);
  // Em dry_run nada foi gravado entre as paginas, entao a soma por pagina contaria duas vezes quem aparece
  // em duas paginas; o finish conta contra o banco, por pessoa distinta. Gravando, a soma e exata (a 2a
  // ocorrencia ja e "atualizado").
  const novos = dryRun ? Number(fim?.faltam_na_rodada ?? 0) : ctx.somas.novos_na_rodada;
  const novosNaRede = dryRun ? Number(fim?.faltam_na_rede ?? 0) : ctx.somas.novos_na_rede;
  // Repetidos = dentro da pagina (a RPC conta) + entre paginas (validos somados - distintos no fim).
  const repetidos = ctx.somas.repetidos + Math.max(0, ctx.somas.validos - itens);
  const resposta = {
    ok: true,
    dry_run: dryRun,
    round_id: roundId,
    fase: fim?.fase ?? null,
    fase_anterior: fim?.fase_anterior ?? null,
    paginas: ctx.paginas,
    itens,
    novos,
    novos_na_rede: novosNaRede,
    atualizados_na_rede: ctx.somas.atualizados_na_rede,
    sem_identificador: ctx.somas.sem_identificador,
    repetidos,
    data_invalida: ctx.somas.data_invalida,
    fora_desta_listagem: fim?.fora_desta_listagem ?? null,
    // CX-33: quem estava listado e sumiu da lista saiu como sem_dado/fora_da_rede; quem voltou, voltou.
    marcados_fora_da_rede: fim?.marcados_fora_da_rede ?? null,
    // N2: a lista veio com muita gente a menos (> 20 e > 10%): ninguem foi marcado; relistar ou confirmar.
    queda_suspeita: fim?.queda_suspeita ?? null,
    voltaram_a_rede: ctx.somas.voltaram_a_rede,
    relistagem: fim?.relistagem ?? null,
    cursor_esgotado: true,
    ms,
  };
  console.log("ob-cx-list: listagem fechada", JSON.stringify(resposta));
  return j(resposta, 200);
}

Deno.serve(handler);
