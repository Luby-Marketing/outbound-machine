// v3/Unipile — gen-li-copy (step-aware) v31.
//
// v31 (21/12/2026) — ajustes da review da etapa A (13_task_review.md): M1 um 403 de conteudo (moderacao,
// content_policy_violation, refusal, guardrail/prompt injection) ou sem sinal nenhum e pedido_recusado (soma), nunca
// chave_recusada; M2 choices[0].error e finish_reason "error"/"length" nao sao sucesso (conteudo parcial nunca vira copy,
// e o corte no max_tokens aparece no error_reason); MI2 400/404 de parametro/politica/modelo invalido e 503 de roteamento =
// modelo_indisponivel (nao soma); O1 na falha, llm_raw_output guarda so codigos (rawDeFalha), nunca o corpo de erro, que
// pode citar o prompt. O freio por conta/edge (MI1) mora no banco (ob_ia_freio, alertas_14b_openrouter_freio.sql).
// Rollback: gen-li-copy.v48.rollback.ts (a v30) ou gen-li-copy.v47.rollback.ts (antes da tarefa 13.0).
//
// v30 (21/12/2026) — TAREFA 13.0 de prd-alertas-acionaveis (aviso de falha do OpenRouter), etapa A.
// Por que: em 21/10 e 23/11 o OpenRouter respondeu 402 (sem credito) e a edge gravou "LLM sem campo util", somou
// tentativa e, na 6a (backstop do ob_tick, li_outbox.attempts >= 6), a matricula foi a error 'li_max_attempts' -
// 12 pessoas perderam a mensagem por um problema da NOSSA conta, e ninguem soube a causa.
// O que muda: (1) a chamada confere resp.ok E o campo error do corpo e grava a causa real
// ("gen_copy: openrouter sem_credito (402)"); (2) max_tokens explicito (MAX_TOKENS, medido: maximo real 520, p99 253 em
// 1.246 chamadas desde 10/07; o pedido sem max_tokens reservava 65.536 no orcamento em voo - o 402 de 21/10);
// (3) cada chamada vai para ob_ia_chamadas (so codigos e contadores); (4) K13.2: falha da CONTA (sem credito, limite da
// chave, orcamento, chave recusada, modelo indisponivel, segredo ausente) NAO soma li_outbox.attempts - o passo fica
// pendente e o ob_tick o retoma sozinho quando o credito voltar -, e o freio (ob_ia_freio) evita martelar o OpenRouter
// a cada 3 min; (5) a resposta de falha nao devolve mais trecho da saida do modelo ("sample", texto da pessoa).
// Transitorios (429, 5xx, timeout, 402 em voo com Retry-After, campo vazio) e pedido_recusado seguem como antes: somam.
// Rollback: gen-li-copy.v47.rollback.ts (o publicado ate 21/12).
//
// v29 (24/08/2026) — TRAVA ANTI-FABRICACAO DO FECHO.
// Problema medido na campanha Partner Network US: com profile_analysis ligado e SEM post
// recente do prospect, o modelo inventava um fecho ("I noticed your recent post about X")
// a partir do cargo e dos themes do digest, mesmo com o prompt proibindo explicitamente.
// Numeros (gpt-4o-mini @0.6, casos sem post recente): prompt v4 fabricou 12 de 14;
// prompt v5, com portao explicito e aviso de que themes nao sao posts, 6 de 17.
// Trocar para gpt-4o zerou (0 de 12), mas o time optou por seguir no mini.
// Nenhuma versao de PROMPT chegou a zero => o corte sai do modelo e vira regra de codigo.
// ESCOPO ESTREITO: so age quando o toque REALMENTE rodou a analise de perfil E ela
// AFIRMOU has_recent_post === false. Sem analise, ou com digest no formato antigo
// (sem o campo), e' NO-OP. Ver o comentario na condicao antes de mexer nela.
// NAO e' silencioso: o paragrafo descartado vai para li_outbox_steps.elementos_usados
// (closing_stripped) e para a resposta HTTP.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const EDGE = "gen-li-copy";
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

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

function parseLoose(raw: string): any {
  const s = String(raw ?? "").replace(/```json|```/g, "").trim();
  try { return JSON.parse(s); } catch (_e) { /* segue */ }
  const start = s.indexOf("{");
  if (start >= 0) {
    let depth = 0, inStr = false, esc = false;
    for (let k = start; k < s.length; k++) {
      const ch = s[k];
      if (inStr) {
        if (esc) { esc = false; }
        else if (ch.charCodeAt(0) === 92) { esc = true; }
        else if (ch === '"') { inStr = false; }
      } else if (ch === '"') { inStr = true; }
      else if (ch === "{") { depth++; }
      else if (ch === "}") { depth--; if (depth === 0) { try { return JSON.parse(s.slice(start, k + 1)); } catch (_e2) { break; } } }
    }
  }
  return {};
}

// v29: o ULTIMO paragrafo parece um comentario sobre algo que a pessoa teria publicado?
// Deliberadamente conservador: so casa quando o paragrafo ABRE com a forma tipica do fecho
// fabricado, e nunca quando ele e' a frase de convite.
const RE_COMENTARIO = /^(i\s+(noticed|saw|found|read|came across|enjoyed|loved)\b|your\s+(recent|post|insights?|article)\b|by the way\b|also,\s)/i;
const RE_CONVITE = /(trade|exchange|share)\s+(some|a few)?\s*thoughts/i;

function cortarFechoFabricado(texto: string): { corpo: string; cortado: string | null } {
  const raw = String(texto ?? "").trimEnd();
  const idx = Math.max(raw.lastIndexOf("\n\n"), raw.lastIndexOf("\n"));
  if (idx <= 0) return { corpo: raw, cortado: null };           // paragrafo unico: nao mexe
  const ultimo = raw.slice(idx).trim();
  if (!ultimo || !RE_COMENTARIO.test(ultimo) || RE_CONVITE.test(ultimo)) {
    return { corpo: raw, cortado: null };
  }
  const restante = raw.slice(0, idx).trimEnd();
  if (!restante) return { corpo: raw, cortado: null };          // nunca devolve vazio
  return { corpo: restante, cortado: ultimo };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const body = await req.json().catch(() => ({} as any));
  if (!body.outbox_id) return j({ error: "outbox_id obrigatorio" }, 400);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const { data: row } = await sb.from("li_outbox").select("*").eq("id", body.outbox_id).maybeSingle();
  if (!row) return j({ error: "outbox_id nao encontrado" }, 404);
  const stepNo = Number(body.step_no ?? row.current_step ?? 1);

  try {
    let market: string | null = null, campPv: string | null = null;
    let inviteNoteMode = "none", genericNote: string | null = null;
    if (row.campaign_id) {
      const { data: c } = await sb.from("li_campaigns").select("prompt_version,market,invite_note_mode,generic_connection_note").eq("id", row.campaign_id).maybeSingle();
      campPv = c?.prompt_version ?? null; market = c?.market ?? null;
      inviteNoteMode = c?.invite_note_mode ?? "none"; genericNote = c?.generic_connection_note ?? null;
    }
    let action = "message", stepPv: string | null = null;
    if (row.campaign_id) {
      const { data: stp } = await sb.from("li_sequence_steps").select("action,prompt_version").eq("campaign_id", row.campaign_id).eq("step_no", stepNo).maybeSingle();
      if (stp) { action = stp.action; stepPv = stp.prompt_version ?? null; }
    }
    if (!stepPv) {
      const { data: os } = await sb.from("li_outbox_steps").select("action,prompt_version").eq("outbox_id", row.id).eq("step_no", stepNo).maybeSingle();
      if (os) {
        if (!row.campaign_id && os.action) action = os.action;
        stepPv = os.prompt_version ?? stepPv;
      }
    }
    const isInvite = action === "invite";
    const version = stepPv ?? campPv ?? row.prompt_version ?? "li-offer-ai-v1";

    const { data: pr } = await sb.from("prompts").select("id,prompt").eq("id", version).maybeSingle();
    if (!pr) return j({ error: `prompt ${version} nao encontrado` }, 404);
    const { data: cfg } = await sb.from("prompt_configs").select("*").eq("prompt_id", version).maybeSingle();
    if (!cfg) return j({ error: `config do prompt ${version} nao encontrada (prompt_configs)` }, 404);

    const vars: Record<string, string> = {};
    let leadRow: any = {}, company: any = null;
    const unipileProfile = (row.prompt_inputs as any)?.person ?? null;
    const insights = (row.prompt_inputs as any)?.insights ?? null; // v28: digest da analise de perfil
    if (row.person_id) {
      const { data: p } = await sb.from("people").select("*").eq("id", row.person_id).maybeSingle();
      if (p) {
        if (p.company_id) {
          const { data: t } = await sb.from("targets").select("name,industry,description,website_summary,target_audience,country,city").eq("id", p.company_id).maybeSingle();
          company = t ?? null;
        }
        for (const [k, v] of Object.entries(p)) {
          if (v !== null && (typeof v === "string" || typeof v === "number" || typeof v === "boolean")) vars[k] = String(v);
        }
        vars["company"] = company?.name ?? "";
        if (vars["first_name"] != null) vars["firstName"] = vars["first_name"];
        if (vars["last_name"] != null) vars["lastName"] = vars["last_name"];
        if (vars["name"] != null) vars["fullName"] = vars["name"];
        const { apollo_raw: _ignore, ...leadNoRaw } = p as any;
        leadRow = leadNoRaw;
      }
    } else if (row.ob_enrollment_id) {
      const { data: enr } = await sb.from("ob_enrollments").select("lead_id").eq("id", row.ob_enrollment_id).maybeSingle();
      if (enr?.lead_id) {
        const { data: l } = await sb.from("ob_leads").select("*").eq("id", enr.lead_id).maybeSingle();
        if (l) {
          const flat: Record<string, unknown> = {
            first_name: l.first_name, last_name: l.last_name, email: l.email,
            company: l.company, title: l.title, linkedin_url: l.linkedin_url,
            ...(((l.variables as any) ?? {}) as Record<string, unknown>),
          };
          for (const [k, v] of Object.entries(flat)) {
            if (v !== null && v !== undefined && (typeof v === "string" || typeof v === "number" || typeof v === "boolean")) vars[k] = String(v);
          }
          if (vars["first_name"] != null) vars["firstName"] = vars["first_name"];
          if (vars["last_name"] != null) vars["lastName"] = vars["last_name"];
          const full = [l.first_name, l.last_name].filter(Boolean).join(" ");
          if (full) { vars["fullName"] = full; if (vars["name"] == null) vars["name"] = full; }
          company = l.company ? { name: l.company } : null;
          leadRow = flat;
        }
      }
    }
    const fill = (t: string | null) => (t ?? "").replace(/\{(\w+)\}/g, (_m, k) => vars[k] ?? "");
    const language = row.language ?? (String(market).toLowerCase() === "br" ? "pt-BR" : "en-US");
    const limit = isInvite ? (cfg.note_char_limit ?? 300) : (cfg.msg_char_limit ?? 500);
    const temperature = (cfg.temperature ?? 0.7);

    let bodyText = "", elementos: any = null, llmRaw: any = null, llmInput = "";

    if (isInvite && inviteNoteMode === "none") {
      bodyText = "";
    } else if (isInvite && inviteNoteMode === "generic") {
      bodyText = fill(genericNote);
    } else if (cfg.mode === "template") {
      bodyText = isInvite ? fill(cfg.template_note) : fill(cfg.template_message);
    } else {
      // tarefa 13.0: o freio (K13.2) vem antes de tudo - com a conta em falha ha < 15 min, nao chama nem registra
      const freio = await freioIA(sb, EDGE, cfg.llm_model);
      if (freio.frear) {
        const motivo = `gen_copy: adiado, openrouter ${freio.codigo} (freio de 15 min)`;
        logErroDb(EDGE, "adiar_passo", await sb.from("li_outbox_steps").update({ status: "failed", error_reason: motivo, updated_at: new Date().toISOString() }).eq("outbox_id", row.id).eq("step_no", stepNo));
        logErroDb(EDGE, "adiar_outbox", await sb.from("li_outbox").update({ error_reason: motivo, locked_at: null }).eq("id", row.id));
        return j({ ok: false, adiado: true, codigo: freio.codigo, natureza: "configuracao", ate: freio.ate ?? null, conta_tentativa: false }, 503);
      }
      // falha de configuracao: registra, grava a causa e NAO soma tentativa (K13.2) ou soma (o resto)
      const falharIA = async (r: ResultadoIA): Promise<Response> => {
        const conta = CODIGOS_CONTA.has(r.codigo);
        const motivo = motivoIA(r);
        logErroDb(EDGE, "falha_passo", await sb.from("li_outbox_steps").update({ status: "failed", error_reason: motivo, llm_model: cfg.llm_model, llm_raw_output: rawDeFalha(r), updated_at: new Date().toISOString() }).eq("outbox_id", row.id).eq("step_no", stepNo));
        logErroDb(EDGE, "falha_outbox", await sb.from("li_outbox").update({ ...(conta ? {} : { attempts: (row.attempts ?? 0) + 1 }), error_reason: motivo, locked_at: null }).eq("id", row.id));
        return j({ ok: false, error: motivo, codigo: r.codigo, natureza: naturezaIA(r.codigo), conta_tentativa: !conta }, conta ? 503 : 422);
      };
      const okey = Deno.env.get("OPENROUTER_API_KEY");
      if (!okey) {
        const r: ResultadoIA = { codigo: "secret_ausente", http: null, limit_source: null, retry_after_s: null, corpo: null, content: "", tokens_in: null, tokens_out: null, custo: null };
        await registrarIA(sb, EDGE, version, cfg.llm_model, r, null, row.id);
        return await falharIA(r);
      }
      let cvNotes: string | null = null;
      if (leadRow.offer_candidate_id) {
        const { data: oc } = await sb.from("offer_candidates").select("cv_notes").eq("id", leadRow.offer_candidate_id).maybeSingle();
        cvNotes = oc?.cv_notes ?? null;
      }
      const personCtx = { ...leadRow, profile: unipileProfile, company };
      const vagaCtx = { title: leadRow.offer_job_title, company: company?.name, industry: company?.industry, description: company?.description };
      const cvCtx = { candidate: leadRow.offer_candidate_label, highlights: cvNotes, cv_url: leadRow.offer_cv_url };
      llmInput = String(pr.prompt ?? "")
        .replaceAll("{person}", JSON.stringify(personCtx))
        .replaceAll("{lead}", JSON.stringify(personCtx))
        .replaceAll("{vaga}", JSON.stringify(vagaCtx))
        .replaceAll("{cv}", JSON.stringify(cvCtx))
        .replaceAll("{company}", JSON.stringify(company ?? {}))
        .replaceAll("{profile_insights}", JSON.stringify(insights ?? {})) // v28: digest da analise de perfil (no-op se o prompt nao citar)
        .replaceAll("{language}", language)
        .replaceAll("{note_limit}", String(cfg.note_char_limit))
        .replaceAll("{msg_limit}", String(cfg.msg_char_limit))
        .replaceAll("{char_limit}", String(limit));
      const r = await chamarOpenRouter(okey, { model: cfg.llm_model, temperature, max_tokens: MAX_TOKENS, messages: [{ role: "user", content: llmInput }] });
      llmRaw = r.corpo;
      if (r.codigo === "ok") {
        const parsed: any = parseLoose(r.content);
        bodyText = isInvite ? (parsed.connection_note ?? "") : (parsed.first_message ?? parsed.message ?? "");
        elementos = parsed.elementos_usados ?? null;
        if (!bodyText) r.codigo = "resposta_sem_campo";
      }
      await registrarIA(sb, EDGE, version, cfg.llm_model, r, MAX_TOKENS, row.id);
      if (r.codigo !== "ok") return await falharIA(r);
    }

    // ── v29: trava anti-fabricacao do fecho (ver cabecalho) ──
    // ATENCAO na condicao: tem de ser `=== false`, NAO `!== true`.
    // Digest no formato ANTIGO (anterior ao ob-profile-insights v3) nao tem has_recent_post.
    // Com `!== true`, undefined passaria e a trava cortaria o fecho de campanhas que nunca
    // pediram isso — havia 70 linhas assim na "IA Agentica - BR" e 1 na Talent Pool.
    // Com `=== false`, so age quando a analise AFIRMOU que nao ha post recente.
    let closingStripped: string | null = null;
    if (cfg.mode === "ai" && !isInvite && insights && (insights as any).has_recent_post === false) {
      const r = cortarFechoFabricado(bodyText);
      bodyText = r.corpo;
      closingStripped = r.cortado;
    }

    bodyText = String(bodyText).slice(0, limit);

    await sb.from("li_outbox_steps").upsert({
      outbox_id: row.id, step_no: stepNo, action, prompt_version: version,
      status: "copy_ready", body_text: bodyText, char_count: bodyText.length,
      llm_model: cfg.mode === "ai" ? cfg.llm_model : null,
      llm_raw_output: cfg.mode === "ai" ? llmRaw : null,
      elementos_usados: closingStripped ? { ...(elementos ?? {}), closing_stripped: closingStripped } : elementos,
      prompt_inputs: { lead: leadRow, company, language, invite_note_mode: inviteNoteMode, action },
      updated_at: new Date().toISOString(),
    }, { onConflict: "outbox_id,step_no" });

    const mirror = isInvite
      ? { connection_note: bodyText, char_count_note: bodyText.length }
      : { first_message: bodyText, char_count_msg: bodyText.length };
    await sb.from("li_outbox").update({ ...mirror, prompt_version: version, language, generated_at: new Date().toISOString(), locked_at: null }).eq("id", row.id);

    return j({ ok: true, step_no: stepNo, action, mode: cfg.mode, version, temperature, body_text: bodyText, char_count: bodyText.length, closing_stripped: closingStripped });
  } catch (e) {
    await sb.from("li_outbox_steps").update({ status: "failed", error_reason: String(e), updated_at: new Date().toISOString() }).eq("outbox_id", row.id).eq("step_no", stepNo);
    await sb.from("li_outbox").update({ error_reason: String(e), attempts: (row.attempts ?? 0) + 1, locked_at: null }).eq("id", row.id);
    return j({ error: String(e) }, 500);
  }
});
