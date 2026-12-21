// ob-profile-insights — coletor + destilador (v4 LinkedIn). READ-ONLY no LinkedIn.
//
// v4 (21/12/2026) — TAREFA 13.0 de prd-alertas-acionaveis (aviso de falha do OpenRouter), etapa B2 (13.4).
// Por que: a chamada ao destilador nao conferia resp.ok nem o campo error do corpo (o OpenRouter responde erro ate com
// HTTP 200), nao tinha max_tokens (o pedido reservava o teto do modelo no orcamento em voo - o 402 de 21/10 na gen-li-copy)
// e toda falha virava "destilador sem saida util", sem a causa e sem registro.
// O que muda: (1) a chamada passa pelo bloco comum da gen-li-copy/gen-email-copy (copiado byte a byte; o harness confere):
// classifica a falha pelo codigo da RPC (sem_credito, chave_recusada, modelo_indisponivel, ...) e distill_error leva so o
// codigo e o HTTP ("ob-profile-insights: openrouter sem_credito (402)"); (2) max_tokens = MAX_TOKENS (1024: o maior digest
// guardado tem 1.291 caracteres, ~350 tokens, em 178 analises de 12/08 a 01/10 - a edge nao guardava usage; ~3x de folga);
// (3) cada chamada vai para ob_ia_chamadas (so codigos e contadores; ref_id = li_outbox.id) e e o que os avisos
// openrouter_* leem; (4) nenhum texto de pessoa em erro: posts_error leva so o NOME do erro (a mensagem do fetch do Deno
// cita a URL, que tem o identificador do perfil) e o 400 "sem identifier/account" nao devolve mais o identificador.
// O que NAO muda (K13.2 nao se aplica aqui): numa falha do destilador a pessoa NAO vai a erro - o espelho grava insights={}
// como antes, o ob_tick segue para a gen-li-copy no ciclo seguinte e a copy sai SEM a analise de perfil (a gen-li-copy, que
// usa a mesma chave, e quem espera se a conta estiver sem credito). Sem freio: a edge roda uma vez por pessoa (cache-miss).
// Rollback: ob-profile-insights.v23.rollback.ts (o publicado ate 21/12, v3.1).
//
// v2 (24/08/2026) — FILTRO DE RECENCIA DOS POSTS.
// Por que existe: o endpoint /posts do LinkedIn devolve os ultimos posts do perfil SEM piso de
// data. Em contas que nao postam ha anos isso trazia posts de 2020-2022, e o destilador os
// rotulava como "recent activity" -> a copy saia dizendo "your recent post about X" sobre algo
// de 4 a 6 anos atras. Medido em 3 perfis reais da campanha Partner Network US (24/08/2026):
// posts de 2021, 2022 e nenhum.
// Por que o corte e' AQUI e nao no prompt: tentamos primeiro por prompt (regra "so post de
// 2025-08 em diante"). O modelo NAO obedeceu em 2 de 3 casos - LLM pequeno nao faz comparacao
// de data confiavel no meio de um prompt longo. Filtrando na origem, o post velho simplesmente
// nao existe para o modelo.
// Default: somente posts do ANO VIGENTE. Override por chamada com body.posts_since (ISO date).
//
// v3.1 (24/08/2026) — CORTE MINIMO quando nao ha post elegivel: saem apenas `hooks` e
// `recent_activity_summary` (os dois que se disfarcam de post). themes/tone/summary FICAM,
// para nao prejudicar outras campanhas que dependem deles para calibrar tom.
//
// Observabilidade (licao do projeto: catch vazio + fallback silencioso = diagnostico errado):
// posts_fetched / posts_dropped_stale / posts_error saem na resposta e no debug. Sem isso,
// "0 posts" seria ambiguo entre "nao posta", "so tem post velho" e "a API falhou".
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const EDGE = "ob-profile-insights";
const PROMPT_ID = "li-profile-digest-v1";
// Medido em 21/12: maior digest guardado 1.291 caracteres (~350 tokens), mediana 993, em 178 analises (gpt-4o-mini).
// Modelo com raciocinio conta o raciocinio aqui: apontar o prompt para um deles exige rever este teto.
const MAX_TOKENS = 1024;

// ── IA: chamada ao OpenRouter, classificador e registro (tarefa 13.0 de prd-alertas-acionaveis) ── inicio
// Bloco IDENTICO em gen-li-copy e gen-email-copy (o harness recorta daqui ate "── IA: fim" e confere que os dois batem).
// O erro do OpenRouter vem como {error:{code,message,metadata?}} e PODE vir com HTTP 200 sem choices: confere-se resp.ok
// E o campo error. Codigos e natureza (fonte unica no banco: ob_ia_natureza / ob_ia_codigo_conta):
//   configuracao: sem_credito (402) · limite_da_chave (402/403 com limit_source openrouter_key_limit) · orcamento (403 com
//     outro limit_source: guardrail/workspace) · chave_recusada (401; 403 SEM limit_source so com sinal de chave/permissao
//     na mensagem) · modelo_indisponivel (404; 400/404 de parametro nao suportado, politica de dados ou modelo invalido;
//     503 de roteamento - "o modelo nao atende o pedido", remedio = trocar o modelo, como no ob-cx-ai) ·
//     pedido_recusado (400/422 e todo 403 de conteudo: moderacao, content_policy_violation, refusal, guardrail/prompt
//     injection, ou 403 sem sinal nenhum - na duvida soma: preso para sempre e pior) · secret_ausente (chave ausente);
//   transitorio: orcamento_em_voo (402 openrouter_in_flight_budget COM Retry-After; sem o header e sem_credito) ·
//     limite_de_requisicoes (429) · provedor_fora (5xx; 200 com error sem codigo; choices[0].error; finish_reason
//     "error") · tempo_esgotado (408, timeout) · falha_de_rede · resposta_sem_campo (200 sem choices/content, corpo
//     ilegivel, finish_reason "length" = cortada no MAX_TOKENS - conteudo parcial NUNCA e aproveitado -, ou o campo da
//     copy vazio).
// Na falha so se guarda o que nao vem do prompt (rawDeFalha: http, code, limit_source, finish_reason e o nosso codigo):
// o corpo de erro pode citar o texto enviado (metadata.flagged_input, message livre) - LGPD (review O1).
// FALHA DA CONTA (K13.2, aprovada em 21/12): as configuracoes menos pedido_recusado (que pode ser do texto de UMA pessoa)
// nao somam tentativa da pessoa e acionam o freio (ob_ia_freio, alertas_14b): com uma delas registrada ha menos de 15 min
// para a mesma edge (qualquer modelo; modelo_indisponivel so o mesmo modelo), sem sucesso depois, a edge nem chama o
// OpenRouter - o passo continua pendente e volta sozinho; vencida a janela, passa UMA chamada de prova por vez.
// O registro (ob_ia_chamadas) leva so codigos e contadores: nunca prompt, resposta ou dado da pessoa. supabase-js nao
// lanca ({data, error}): todo error e conferido e vira uma linha de log sem dado de lead.
export const CODIGOS_CONTA = new Set(["sem_credito", "limite_da_chave", "orcamento", "chave_recusada", "modelo_indisponivel", "secret_ausente"]);
const CODIGOS_TRANSITORIOS = new Set(["orcamento_em_voo", "limite_de_requisicoes", "provedor_fora", "tempo_esgotado", "falha_de_rede", "resposta_sem_campo"]);
export const OPENROUTER_TIMEOUT_MS = 60_000;

export type ResultadoIA = {
  codigo: string; http: number | null; limit_source: string | null; retry_after_s: number | null;
  corpo: any; content: string; tokens_in: number | null; tokens_out: number | null; custo: number | null;
  erro_code?: number | string | null; finish_reason?: string | null;
};

const RE_TOKEN = /^[A-Za-z0-9_.:-]{1,60}$/;
function tokenOuNulo(v: unknown): string | null {
  return typeof v === "string" && RE_TOKEN.test(v) ? v : null;
}

// O que vai para llm_raw_output numa falha: so codigos (nunca message, metadata.flagged_input, reasons ou conteudo).
export function rawDeFalha(r: ResultadoIA): Record<string, unknown> {
  return { openrouter_falha: { codigo: r.codigo, http: r.http, code: r.erro_code ?? null, limit_source: r.limit_source, finish_reason: r.finish_reason ?? null } };
}

// Motivo gravado em error_reason / error_message: so o nosso codigo, o HTTP e, no corte por MAX_TOKENS, o porque.
export function motivoIA(r: ResultadoIA): string {
  const extra = r.finish_reason === "length" ? ", cortada no max_tokens" : r.finish_reason === "error" ? ", erro no meio da geracao" : "";
  return `gen_copy: openrouter ${r.codigo} (${r.http ?? "sem_http"}${extra})`;
}

export function naturezaIA(codigo: string): string {
  if (codigo === "ok") return "ok";
  return CODIGOS_TRANSITORIOS.has(codigo) ? "transitorio" : "configuracao";
}

function inteiroOuNulo(v: unknown): number | null {
  return typeof v === "number" && Number.isInteger(v) && v >= 0 ? v : null;
}

// Sinais lidos (so para decidir, nunca gravados): message, code/type em texto, e a presenca de reasons/flagged_input/patterns.
const RE_CONTEUDO = /moderat|flagged|guardrail|polic|refus|block|injection|content|safety|violat|\[reasons\]/i;
const RE_CONTA_403 = /api.?key|\bkey\b|credential|unauthori[sz]ed|permission|forbidden|revoked|disabled|deactivat|not allowed to use|management/i;
const RE_POLITICA = /data.?(policy|collection)|privacy|zdr/i;
const RE_PARAMETRO = /parameter|structured|response.?format|json.?schema|not a valid model|invalid model|model.{0,40}(not found|does not exist|not supported)|no endpoints found/i;

export function classificarOpenRouter(status: number, erro: any, temRetryAfter: boolean): string {
  const ls = typeof erro?.metadata?.limit_source === "string" ? erro.metadata.limit_source : null;
  const sinal = [erro?.message, erro?.code, erro?.type, erro?.metadata?.reason].filter((x) => typeof x === "string").join(" ");
  const meta = erro?.metadata && typeof erro.metadata === "object" ? erro.metadata : {};
  const deConteudo = "reasons" in meta || "flagged_input" in meta || "patterns" in meta || RE_CONTEUDO.test(sinal);
  if (status === 401) return "chave_recusada";
  if (status === 402) {
    if (ls === "openrouter_key_limit") return "limite_da_chave";
    if (ls === "openrouter_in_flight_budget" && temRetryAfter) return "orcamento_em_voo";
    return "sem_credito";
  }
  if (status === 403) {
    if (ls === "openrouter_key_limit") return "limite_da_chave";
    if (ls) return "orcamento";
    if (deConteudo) return "pedido_recusado";            // texto de UMA pessoa: soma, nao freia
    if (RE_CONTA_403.test(sinal)) return "chave_recusada";
    return "pedido_recusado";                            // 403 sem sinal: na duvida soma (review M1)
  }
  if ((status === 400 || status === 404) && (RE_POLITICA.test(sinal) || RE_PARAMETRO.test(sinal))) return "modelo_indisponivel";
  if (status === 404) return "modelo_indisponivel";
  if (status === 408) return "tempo_esgotado";
  if (status === 429) return "limite_de_requisicoes";
  if (status === 503 && /routing requirements|no available model provider/i.test(sinal)) return "modelo_indisponivel";
  if (status >= 500) return "provedor_fora";
  if (status >= 400) return "pedido_recusado";
  return "provedor_fora";
}

export async function chamarOpenRouter(chave: string, pedido: Record<string, unknown>, timeoutMs = OPENROUTER_TIMEOUT_MS): Promise<ResultadoIA> {
  const r: ResultadoIA = { codigo: "ok", http: null, limit_source: null, retry_after_s: null, corpo: null, content: "", tokens_in: null, tokens_out: null, custo: null };
  let resp: Response;
  try {
    resp = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: { Authorization: `Bearer ${chave}`, "Content-Type": "application/json" },
      body: JSON.stringify(pedido),
      signal: AbortSignal.timeout(timeoutMs),
    });
  } catch (e) {
    const nome = (e as { name?: string })?.name ?? "";
    r.codigo = nome === "TimeoutError" || nome === "AbortError" ? "tempo_esgotado" : "falha_de_rede";
    return r;
  }
  r.http = resp.status;
  const ra = resp.headers.get("retry-after");
  r.retry_after_s = ra && /^\d{1,6}$/.test(ra.trim()) ? Number(ra.trim()) : null;
  let texto = "";
  try { texto = await resp.text(); } catch (_e) { texto = ""; }
  try { r.corpo = JSON.parse(texto); } catch (_e) { r.corpo = null; } // nunca logar o erro do parse: o V8 cita a entrada
  const corpo = r.corpo && typeof r.corpo === "object" ? (r.corpo as any) : null;
  const escolha = Array.isArray(corpo?.choices) ? corpo.choices[0] : null;
  const fr = tokenOuNulo(escolha?.finish_reason);
  r.finish_reason = fr;
  const u = corpo?.usage;
  r.tokens_in = inteiroOuNulo(u?.prompt_tokens);
  r.tokens_out = inteiroOuNulo(u?.completion_tokens);
  r.custo = typeof u?.cost === "number" && Number.isFinite(u.cost) && u.cost >= 0 ? u.cost : null;
  // o erro pode vir no topo ou em choices[0].error (falha no meio da geracao, com conteudo parcial e finish_reason "error")
  const erro = corpo?.error ?? (escolha?.error && typeof escolha.error === "object" ? escolha.error : null);
  if (!resp.ok || erro) {
    const codigoNoCorpo = Number(erro?.code);
    const efetivo = Number.isInteger(codigoNoCorpo) && codigoNoCorpo >= 100 && codigoNoCorpo <= 599 ? codigoNoCorpo : resp.status;
    r.http = efetivo;
    r.erro_code = typeof erro?.code === "number" && Number.isInteger(erro.code) ? erro.code : tokenOuNulo(erro?.code);
    const ls = erro?.metadata?.limit_source;
    r.limit_source = typeof ls === "string" && /^[a-z][a-z0-9_]{0,59}$/.test(ls) ? ls : null;
    r.codigo = classificarOpenRouter(efetivo, erro, ra !== null && ra.trim() !== "");
    return r;
  }
  if (fr === "error") { r.codigo = "provedor_fora"; return r; }        // conteudo parcial: nunca vira copy
  if (fr === "length") { r.codigo = "resposta_sem_campo"; return r; }  // cortada no MAX_TOKENS (modelo com raciocinio: rever o teto)
  const content = escolha?.message?.content;
  if (typeof content !== "string" || !content.trim()) { r.codigo = "resposta_sem_campo"; return r; }
  r.content = content;
  return r;
}

const RE_ACAO = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,119}$/;
const RE_MODELO = /^[A-Za-z0-9][A-Za-z0-9._:/@~+-]{0,119}$/;

export async function registrarIA(sb: any, edge: string, acao: unknown, modelo: unknown, r: ResultadoIA, maxTokens: number | null, refId: string | null): Promise<void> {
  const p: Record<string, unknown> = { edge, codigo: r.codigo, natureza: naturezaIA(r.codigo) };
  if (typeof acao === "string" && RE_ACAO.test(acao)) p.acao = acao;
  if (typeof modelo === "string" && RE_MODELO.test(modelo)) p.modelo = modelo;
  if (r.http !== null) p.http = r.http;
  if (r.limit_source) p.limit_source = r.limit_source;
  if (r.retry_after_s !== null) p.retry_after_s = r.retry_after_s;
  if (r.tokens_in !== null) p.tokens_in = r.tokens_in;
  if (r.tokens_out !== null) p.tokens_out = r.tokens_out;
  if (r.custo !== null) p.custo = r.custo;
  if (maxTokens !== null) p.max_tokens = maxTokens;
  if (refId) p.ref_id = refId;
  const { error } = await sb.rpc("ob_ia_chamada_registrar", { p });
  if (error) console.error(`${edge} passo=registro_ia codigo=${r.codigo} erro=${error.code ?? "?"}`);
}

// O freio falha ABERTO: se a consulta der erro, a edge chama o OpenRouter (perder o freio custa chamadas de 402 sem custo;
// travar o envio por um erro do banco custaria mensagens).
export async function freioIA(sb: any, edge: string, modelo: unknown): Promise<{ frear: boolean; codigo?: string; ate?: string }> {
  const { data, error } = await sb.rpc("ob_ia_freio", { p_edge: edge, p_modelo: typeof modelo === "string" ? modelo : null });
  if (error) {
    console.error(`${edge} passo=freio_ia erro=${error.code ?? "?"}`);
    return { frear: false };
  }
  return data && data.frear === true ? { frear: true, codigo: String(data.codigo ?? ""), ate: data.ate } : { frear: false };
}

export function logErroDb(edge: string, passo: string, res: { error?: { code?: string } | null }): void {
  if (res?.error) console.error(`${edge} passo=${passo} erro=${res.error.code ?? "?"}`);
}
// ── IA: fim

// Erro com mensagem NOSSA (frase fixa + codigos): so ele sai em distill_error. Qualquer outra excecao sai pelo nome.
class FalhaDistilador extends Error {}

// O registro nunca derruba o destilador: o registrarIA do bloco comum espera a RPC, e uma excecao dela (o supabase-js
// devolve {error} e nao lanca, mas o fetch dele pode) viraria "excecao" e jogaria fora um digest bom.
async function registrarSemQuebrar(sb: any, r: ResultadoIA, modelo: unknown, maxTokens: number | null, refId: string | null): Promise<void> {
  try { await registrarIA(sb, EDGE, PROMPT_ID, modelo, r, maxTokens, refId); }
  catch (_e) { console.error(`${EDGE} passo=registro_ia codigo=${r.codigo} erro=excecao`); }
}

function apiBase(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d + "/api/v1";
}
function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
function identFromUrl(url?: string | null): string | null {
  if (!url) return null;
  const m = String(url).match(/\/in\/([^/?#]+)/i);
  return m ? decodeURIComponent(m[1]) : null;
}
function trim(s: unknown, n = 600): string {
  return String(s ?? "").replace(/\s+/g, " ").trim().slice(0, n);
}
function parseLoose(raw: string): any {
  const s = String(raw ?? "").replace(/```json|```/g, "").trim();
  try { return JSON.parse(s); } catch (_e) {}
  const start = s.indexOf("{");
  if (start >= 0) {
    let depth = 0, inStr = false, esc = false;
    for (let k = start; k < s.length; k++) {
      const ch = s[k];
      if (inStr) {
        if (esc) esc = false;
        else if (ch.charCodeAt(0) === 92) esc = true;
        else if (ch === '"') inStr = false;
      } else if (ch === '"') inStr = true;
      else if (ch === "{") depth++;
      else if (ch === "}") { depth--; if (depth === 0) { try { return JSON.parse(s.slice(start, k + 1)); } catch (_e2) { break; } } }
    }
  }
  return {};
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return j({ error: "desabilitado: configure LI_PUSH_SECRET" }, 403);
  if (req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);
  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
  const B = apiBase();
  const H: Record<string, string> = { "X-API-KEY": key, accept: "application/json" };

  const body = await req.json().catch(() => ({} as any));
  if (!body?.outbox_id && !body?.identifier) return j({ error: "outbox_id ou identifier obrigatório" }, 400);
  const debug = !!body.debug;
  const postsLimit = Number(body.posts_limit ?? 3);
  // v2: piso de recencia. Default = 1o de janeiro do ano vigente (UTC).
  const postsSince: Date = body.posts_since
    ? new Date(String(body.posts_since))
    : new Date(Date.UTC(new Date().getUTCFullYear(), 0, 1));
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  let row: any = null;
  if (body.outbox_id) {
    const { data } = await sb.from("li_outbox").select("*").eq("id", body.outbox_id).maybeSingle();
    if (!data) return j({ error: "outbox_id não encontrado" }, 404);
    row = data;
  }
  const identifier: string | null = body.identifier ?? row?.provider_id ?? row?.public_identifier ?? identFromUrl(row?.linkedin_url);
  const account: string | null = body.account_id ?? row?.unipile_account_id ?? null;
  // v4: sem devolver o identificador (dado da pessoa) na resposta de erro
  if (!identifier || !account) return j({ error: "sem identifier/account", tem_identifier: !!identifier, tem_account: !!account }, 400);

  if (!debug) {
    const { data: cached } = await sb.from("ob_profile_insights").select("digest,expires_at").eq("provider_id", identifier).gt("expires_at", new Date().toISOString()).maybeSingle();
    if (cached?.digest) {
      if (row) await mirrorInsights(sb, row, cached.digest);
      return j({ ok: true, cached: true, digest: cached.digest });
    }
  }

  if (!debug) {
    const { data: reserve } = await sb.rpc("ob_li_reserve_read", { p_account_id: account });
    if (reserve !== "ok") return j({ ok: false, throttled: true, reserve });
  }

  let profile: any = (row?.prompt_inputs as any)?.person ?? null;
  if (!profile) {
    try {
      const r = await fetch(`${B}/users/${encodeURIComponent(identifier)}?account_id=${encodeURIComponent(account)}&notify=false`, { headers: H });
      profile = await r.json().catch(() => null);
    } catch (_e) { profile = null; }
  }
  const shallow = profile ? {
    headline: profile.headline ?? null, location: profile.location ?? null,
    follower_count: profile.follower_count ?? null, is_open_to_work: profile.is_open_to_work ?? null,
    is_hiring: profile.is_hiring ?? null, is_creator: profile.is_creator ?? null,
    hashtags: Array.isArray(profile.hashtags) ? profile.hashtags.slice(0, 10) : null,
  } : null;

  let apollo: any = null, personId: string | null = row?.person_id ?? null, leadId: string | null = null;
  if (personId) {
    const { data: p } = await sb.from("people").select("role,seniority,department,apollo_headline,apollo_raw").eq("id", personId).maybeSingle();
    if (p) {
      const eh = (p.apollo_raw as any)?.employment_history;
      apollo = {
        headline: p.apollo_headline ?? null, role: p.role ?? null,
        seniority: p.seniority ?? null, department: p.department ?? null,
        employment_history: Array.isArray(eh) ? eh.slice(0, 6).map((e: any) => ({
          title: e.title ?? null, company: e.organization_name ?? e.company ?? null,
          start: e.start_date ?? null, end: e.end_date ?? (e.current ? "present" : null),
        })) : null,
      };
    }
  }
  if (row?.ob_enrollment_id) {
    const { data: enr } = await sb.from("ob_enrollments").select("lead_id").eq("id", row.ob_enrollment_id).maybeSingle();
    leadId = enr?.lead_id ?? null;
  }

  let posts: any[] = [];
  let postsStatus: number | null = null;
  let postsFetched = 0;
  let postsDroppedStale = 0;
  let postsError: string | null = null;
  try {
    const pu = `${B}/users/${encodeURIComponent(identifier)}/posts?account_id=${encodeURIComponent(account)}&limit=${postsLimit}`;
    const rp = await fetch(pu, { headers: H });
    postsStatus = rp.status;
    const dp: any = await rp.json().catch(() => null);
    const items: any[] = Array.isArray(dp?.items) ? dp.items : (Array.isArray(dp) ? dp : []);
    const mapped = items.slice(0, postsLimit).map((it: any) => ({
      date: it.parsed_datetime ?? it.date ?? null,
      text: trim(it.text, 600),
      reactions: it.reaction_counter ?? null, comments: it.comment_counter ?? null,
    }));
    postsFetched = mapped.length;
    // v2: so entra post com data confiavel E dentro da janela (default: ano vigente).
    // Post sem data e' descartado de proposito: sem data nao da para afirmar que e' recente.
    posts = mapped.filter((p: any) => {
      const d = p.date ? new Date(p.date) : null;
      return !!d && !isNaN(d.getTime()) && d.getTime() >= postsSince.getTime();
    });
    postsDroppedStale = postsFetched - posts.length;
  } catch (e) {
    // NAO silenciar: sem isto, falha de rede vira "essa pessoa nao posta".
    posts = [];
    // v4: so o NOME do erro - a mensagem do fetch do Deno cita a URL, que leva o identificador do perfil
    postsError = (e as { name?: string })?.name ?? "erro";
  }

  const dossier = { profile: shallow, apollo, posts };
  if (debug) {
    return j({
      ok: true, debug: true, identifier, account, posts_status: postsStatus,
      posts_fetched: postsFetched, posts_dropped_stale: postsDroppedStale,
      posts_since: postsSince.toISOString(), posts_error: postsError, dossier,
    });
  }

  const language = row?.language ?? body.language ?? "en-US";
  let digest: any = null, distillError: string | null = null;
  try {
    const { data: pr } = await sb.from("prompts").select("prompt").eq("id", PROMPT_ID).maybeSingle();
    const { data: cfg } = await sb.from("prompt_configs").select("llm_model,temperature").eq("prompt_id", PROMPT_ID).maybeSingle();
    const okey = Deno.env.get("OPENROUTER_API_KEY");
    if (!pr || !cfg) throw new FalhaDistilador("prompt/config li-profile-digest-v1 ausente");
    if (!okey) {
      const r: ResultadoIA = { codigo: "secret_ausente", http: null, limit_source: null, retry_after_s: null, corpo: null, content: "", tokens_in: null, tokens_out: null, custo: null };
      await registrarSemQuebrar(sb, r, cfg.llm_model, null, row?.id ?? null);
      throw new FalhaDistilador("OPENROUTER_API_KEY ausente");
    }
    const filled = String(pr.prompt ?? "").replaceAll("{dossier}", JSON.stringify(dossier)).replaceAll("{language}", language);
    const r = await chamarOpenRouter(okey, { model: cfg.llm_model, temperature: Number(cfg.temperature ?? 0.3), max_tokens: MAX_TOKENS, messages: [{ role: "user", content: filled }] });
    let parsed: any = null;
    if (r.codigo === "ok") {
      parsed = parseLoose(r.content);
      if (!(parsed && typeof parsed === "object" && parsed.tone)) r.codigo = "resposta_sem_campo";
    }
    await registrarSemQuebrar(sb, r, cfg.llm_model, MAX_TOKENS, row?.id ?? null);
    if (r.codigo !== "ok") {
      const extra = r.finish_reason === "length" ? ", cortada no max_tokens" : r.finish_reason === "error" ? ", erro no meio da geracao" : "";
      throw new FalhaDistilador(`${EDGE}: openrouter ${r.codigo} (${r.http ?? "sem_http"}${extra})`);
    }
    digest = parsed;
  } catch (e) {
    distillError = e instanceof FalhaDistilador ? e.message : `${EDGE}: excecao ${(e as { name?: string })?.name ?? "erro"}`;
  }

  // v3.1: corte MINIMO. Sem post elegivel, saem apenas os dois campos que se disfarcam de post
  // (hooks e recent_activity_summary). tone/tone_reason/seniority_signal/themes/summary/evidence
  // FICAM - themes calibra o tom e nao induz fecho, e outras campanhas dependem deles.
  if (digest && typeof digest === "object") {
    if (posts.length > 0) {
      digest = { ...digest, has_recent_post: true };
    } else {
      const { hooks: _h, recent_activity_summary: _r, ...rest } = digest as any;
      digest = { ...rest, has_recent_post: false };
    }
  }

  const source = [profile ? "unipile" : null, apollo ? "apollo" : null, posts.length ? "posts" : null].filter(Boolean).join("+") || "shallow";
  if (digest) {
    await sb.from("ob_profile_insights").upsert({
      provider_id: identifier, public_identifier: row?.public_identifier ?? profile?.public_identifier ?? null,
      linkedin_url_norm: row?.linkedin_url ?? null, person_id: personId, lead_id: leadId,
      raw_profile: shallow, raw_posts: posts, digest, source,
      fetched_at: new Date().toISOString(),
      expires_at: new Date(Date.now() + 30 * 24 * 3600 * 1000).toISOString(),
      updated_at: new Date().toISOString(),
    }, { onConflict: "provider_id" });
  }

  if (row) await mirrorInsights(sb, row, digest ?? {});
  return j({
    ok: true, cached: false, digest, source,
    posts_fetched: postsFetched, posts_dropped_stale: postsDroppedStale,
    posts_since: postsSince.toISOString(), posts_error: postsError,
    distill_error: distillError,
  });
});

async function mirrorInsights(sb: any, row: any, insights: any) {
  await sb.from("li_outbox").update({
    prompt_inputs: { ...((row.prompt_inputs as any) ?? {}), insights },
    updated_at: new Date().toISOString(),
  }).eq("id", row.id);
}
