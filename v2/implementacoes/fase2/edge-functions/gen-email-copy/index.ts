// gen-email-copy — gera a copy (subject + body) de UM step de e-mail por IA e grava no email_outbox.
// Espelho do gen-li-copy, adaptado ao motor ob_* (enrollment-based). Entrada: { enrollment_id, step_id, lead_id }.
// Auth: x-ob-secret fail-closed (mesmo secret do email-push). Idempotente (so age em status='awaiting_copy').
// Contrato de saida: a FUNCAO forca JSON {subject, body} via system message. Contexto por lead: ob_leads
// (+ people/targets via people_id quando houver). Modelo/limites/temperature vem de prompt_configs.
// NAO envia — so gera a copy.
//
// v3 (fix 2+3): contrato de contexto sem nomes colidentes (company_name escalar vs company_profile objeto);
//   a IA NAO assina (o email-push anexa a assinatura do remetente).
// v10 (fix 4): o texto cru nunca mais vira e-mail (parse estrito -> extracao tolerante -> falha alta 422).
// v11 (Talent offer / Fase 2A): {cv} ganha highlights = offer_candidates.cv_notes (ANONIMIZADO — so os
//   highlights, nunca o nome real). Sem isso o {cv} tinha so o rotulo e o modelo preenchia o perfil do
//   candidato com o stack da EMPRESA (ma-atribuicao, medida em teste E2E). ADITIVO/BACKWARD-COMPAT: so busca
//   quando o lead tem candidato de oferta (offer_candidate_id ou offer_cv_url); senao null -> {cv} igual v10.
// v12 (21/12/2026) — TAREFA 13.0 de prd-alertas-acionaveis (aviso de falha do OpenRouter), etapa A.
//   (1) a chamada confere resp.ok E o campo error do corpo; a falha do OpenRouter grava a causa real em
//   email_outbox.error_message ("gen_copy: openrouter sem_credito (402)") em vez de "LLM sem corpo util";
//   (2) max_tokens explicito (MAX_TOKENS: a copy mais longa dos ultimos 60 dias tem 1.132 caracteres ~ 300-400 tokens;
//   o e-mail nao guarda usage, entao o numero sai do texto gravado - o registro novo passa a medir); (3) cada chamada vai
//   para ob_ia_chamadas (so codigos e contadores); (4) K13.2: a tentativa do e-mail e somada pelo ob_tick
//   (email_outbox.attempts += 1 a cada novo disparo; >= 3 -> matricula em error 'gen_email_copy_failed'); numa falha da
//   CONTA (sem credito, limite da chave, orcamento, chave recusada, modelo indisponivel, segredo ausente) a edge DESCONTA
//   essa tentativa (attempts - 1, com guarda pelo valor lido), e o freio (ob_ia_freio) evita martelar o OpenRouter;
//   (5) a resposta de falha nao devolve mais trecho da saida do modelo ("sample").
//   Rollback: gen-email-copy.v24.rollback.ts (o publicado ate 21/12).
// v13 (21/12/2026) — ajustes da review da etapa A (13_task_review.md): M1 403 de conteudo/sem sinal = pedido_recusado;
//   M2 choices[0].error e finish_reason "error"/"length" nao sao sucesso - o looseExtract nunca ve conteudo parcial, entao
//   um corpo cortado nao vira e-mail; MI2 400/404 de parametro/politica e 503 de roteamento = modelo_indisponivel;
//   o motivo diz quando foi corte no max_tokens. O freio por conta/edge (MI1) mora no banco (ob_ia_freio).
//   Corrida conhecida (MI3): se o ob_tick redisparar antes de esta chamada terminar (fila do pg_net + 60 s de timeout >
//   3 min), a guarda por valor nao desconta e a falha da conta "vaza" 1 tentativa; 3 vazamentos = gen_email_copy_failed.
//   Rollback: gen-email-copy.v25.rollback.ts (a v12) ou gen-email-copy.v24.rollback.ts (antes da tarefa 13.0).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const EDGE = "gen-email-copy";
const MAX_TOKENS = 1500;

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

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

const SIG_PLACEHOLDER =
  /(?:\s|<br\s*\/?>|<p[^>]*>|<div[^>]*>)*(?:\[[^\]\n]{0,60}\](?:\s|<br\s*\/?>|<\/?p[^>]*>|<\/?div[^>]*>)*){1,6}$/i;

function rebalance(s: string): string {
  let out = s.replace(/<[^>]*$/, "").trim();
  for (const tag of ["div", "p"]) {
    const open = (out.match(new RegExp(`<${tag}\\b[^>]*>`, "gi")) || []).length;
    const close = (out.match(new RegExp(`</\\s*${tag}\\s*>`, "gi")) || []).length;
    if (open > close) out += `</${tag}>`.repeat(open - close);
  }
  return out;
}

function looksLikeContractJson(s: string): boolean {
  return /^\s*\{/.test(s) && /"(?:subject|body|html)"\s*:/.test(s);
}

function unescapeJsonString(s: string): string {
  return s
    .replace(/\\n/g, "\n").replace(/\\r/g, "\r").replace(/\\t/g, "\t")
    .replace(/\\"/g, '"').replace(/\\\//g, "/").replace(/\\\\/g, "\\");
}

function looseExtract(s: string): { subject: string; body: string } | null {
  const grab = (key: string): string | null => {
    const m = new RegExp(`"${key}"\\s*:\\s*"((?:[^"\\\\]|\\\\[\\s\\S])*)"`).exec(s);
    return m ? unescapeJsonString(m[1]) : null;
  };
  let body = grab("body") ?? grab("html");
  if (!body) {
    const m = /"(?:body|html)"\s*:\s*"([\s\S]*)$/.exec(s);
    if (m) body = unescapeJsonString(m[1].replace(/"\s*\}?\s*$/, ""));
  }
  if (!body || !body.trim()) return null;
  return { subject: (grab("subject") ?? "").trim(), body: body.trim() };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);

  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return j({ error: "copy desabilitada: configure OB_PUSH_SECRET" }, 403);
  if (req.headers.get("x-ob-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const body = await req.json().catch(() => null);
  if (!body?.enrollment_id || !body?.step_id) return j({ error: "missing fields" }, 400);
  const { enrollment_id, step_id } = body;

  const { data: outbox } = await sb.from("email_outbox").select("*")
    .eq("ob_enrollment_id", enrollment_id).eq("ob_step_id", step_id)
    .order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (!outbox) return j({ ok: true, note: "no_outbox_row" });
  if (outbox.status !== "awaiting_copy") return j({ ok: true, note: "already_generated", status: outbox.status });

  try {
    const { data: step } = await sb.from("ob_steps").select("content,type").eq("id", step_id).single();
    const version = String((step?.content as any)?.prompt_id ?? "").trim();
    if (!version) throw new Error("step sem content.prompt_id");
    const { data: pr } = await sb.from("prompts").select("id,prompt").eq("id", version).maybeSingle();
    if (!pr) return j({ error: `prompt ${version} nao encontrado` }, 404);
    const { data: cfg } = await sb.from("prompt_configs").select("*").eq("prompt_id", version).maybeSingle();
    if (!cfg) return j({ error: `config do prompt ${version} nao encontrada (prompt_configs)` }, 404);

    const { data: lead } = await sb.from("ob_leads").select("*").eq("id", outbox.lead_id ?? body.lead_id).single();
    let person: any = null, company: any = null;
    if (lead?.people_id) {
      const { data: p } = await sb.from("people").select("*").eq("id", lead.people_id).maybeSingle();
      if (p) {
        const { apollo_raw: _ignore, ...noRaw } = p as any;
        person = noRaw;
        if (p.company_id) {
          const { data: t } = await sb.from("targets")
            .select("name,industry,description,website_summary,target_audience,country,city")
            .eq("id", p.company_id).maybeSingle();
          company = t ?? null;
        }
      }
    }

    const language = String((step?.content as any)?.language ?? (lead?.variables as any)?.language ?? "en-US");
    const subjectLimit = Number(cfg.note_char_limit ?? 120);
    const bodyLimit = Number(cfg.msg_char_limit ?? 1200);
    const temperature = Number(cfg.temperature ?? 0.7);

    const companyName = lead?.company ?? company?.name ?? null;
    const leadTitle = lead?.title ?? person?.role ?? null;

    const leadCtx: Record<string, unknown> = {
      ...((lead?.variables as any) ?? {}),
      first_name: lead?.first_name, last_name: lead?.last_name, email: lead?.email,
      company_name: companyName, title: leadTitle,
    };
    const personCtx = { ...leadCtx, profile: person, company_profile: company };
    const vagaCtx = { title: person?.offer_job_title ?? leadTitle, company_name: companyName,
      industry: company?.industry, description: company?.description };

    // v11: highlights ANONIMIZADOS do candidato (offer_candidates.cv_notes). So os highlights — NUNCA o
    // nome real. Aditivo: so busca quando ha candidato de oferta; senao null (== comportamento v10).
    let cvHighlights: string | null = null;
    if (person?.offer_candidate_id || person?.offer_cv_url) {
      const { data: cand } = person?.offer_candidate_id
        ? await sb.from("offer_candidates").select("cv_notes").eq("id", person.offer_candidate_id).maybeSingle()
        : await sb.from("offer_candidates").select("cv_notes").eq("cv_url", person.offer_cv_url).maybeSingle();
      cvHighlights = (cand?.cv_notes ?? null) as string | null;
    }
    const cvCtx = { candidate: person?.offer_candidate_label, cv_url: person?.offer_cv_url, highlights: cvHighlights };

    const filled = String(pr.prompt ?? "")
      .replaceAll("{person}", JSON.stringify(personCtx))
      .replaceAll("{lead}", JSON.stringify(personCtx))
      .replaceAll("{vaga}", JSON.stringify(vagaCtx))
      .replaceAll("{cv}", JSON.stringify(cvCtx))
      .replaceAll("{company_profile}", JSON.stringify(company ?? {}))
      .replaceAll("{company_name}", String(companyName ?? ""))
      .replaceAll("{company}", String(companyName ?? ""))
      .replaceAll("{title}", String(leadTitle ?? ""))
      .replaceAll("{first_name}", String(lead?.first_name ?? ""))
      .replaceAll("{language}", language)
      .replaceAll("{subject_limit}", String(subjectLimit))
      .replaceAll("{body_limit}", String(bodyLimit))
      .replaceAll("{char_limit}", String(bodyLimit));

    let subject = "", html = "";
    let recovered = false;

    if (cfg.mode === "template") {
      const fill = (t: string | null) => (t ?? "").replace(/\{(\w+)\}/g, (_m, k) => String((leadCtx as any)[k] ?? ""));
      subject = fill(cfg.template_note);
      html = fill(cfg.template_message);
    } else {
      // tarefa 13.0 (K13.2): o ob_tick soma email_outbox.attempts a cada novo disparo; numa falha da CONTA a edge desconta
      // essa tentativa (guarda pelo valor lido: se o tick ja somou de novo, nao mexe).
      const gravarFalha = async (motivo: string, conta: boolean) => {
        logErroDb(EDGE, "falha_outbox", await sb.from("email_outbox").update({ error_message: motivo, updated_at: new Date().toISOString() })
          .eq("id", outbox.id).eq("status", "awaiting_copy"));
        const lidas = Number(outbox.attempts ?? 0);
        if (conta && lidas > 0) {
          logErroDb(EDGE, "desconto_tentativa", await sb.from("email_outbox").update({ attempts: lidas - 1 })
            .eq("id", outbox.id).eq("status", "awaiting_copy").eq("attempts", lidas));
        }
      };
      const freio = await freioIA(sb, EDGE, cfg.llm_model);
      if (freio.frear) {
        await gravarFalha(`gen_copy: adiado, openrouter ${freio.codigo} (freio de 15 min)`, true);
        return j({ ok: false, adiado: true, codigo: freio.codigo, natureza: "configuracao", ate: freio.ate ?? null, conta_tentativa: false }, 503);
      }
      const falharIA = async (r: ResultadoIA): Promise<Response> => {
        const conta = CODIGOS_CONTA.has(r.codigo);
        const motivo = motivoIA(r);
        await gravarFalha(motivo, conta);
        return j({ ok: false, error: motivo, codigo: r.codigo, natureza: naturezaIA(r.codigo), conta_tentativa: !conta }, conta ? 503 : 422);
      };
      const okey = Deno.env.get("OPENROUTER_API_KEY");
      if (!okey) {
        const r: ResultadoIA = { codigo: "secret_ausente", http: null, limit_source: null, retry_after_s: null, corpo: null, content: "", tokens_in: null, tokens_out: null, custo: null };
        await registrarIA(sb, EDGE, version, cfg.llm_model, r, null, outbox.id);
        return await falharIA(r);
      }
      const sys = [
        `You write B2B cold outreach emails. Return ONLY strict JSON: {"subject": string, "body": string}.`,
        `Language: ${language}. Subject <= ${subjectLimit} chars, plain text, no emoji.`,
        `Body <= ${bodyLimit} chars; short paragraphs; plain text with line breaks OR simple HTML (<p>, <br>, <a>).`,
        `No markdown, no code fences. Personalize with the provided context.`,
        `Inside the JSON strings, escape every line break as \\n or use <br> — never emit a raw newline.`,
        `Do NOT write any sign-off, closing salutation or signature, and never emit placeholders such as`,
        `"[Your Name]", "[Your Position]", "[Your Contact Information]" or "[Your LinkedIn Profile]".`,
        `End the body with the last sentence of the message itself — the sending system appends the`,
        `sender's real signature automatically.`,
        `Then follow the instruction below.`,
      ].join(" ");
      const r = await chamarOpenRouter(okey, { model: cfg.llm_model, temperature, max_tokens: MAX_TOKENS,
        messages: [{ role: "system", content: sys }, { role: "user", content: filled }] });
      if (r.codigo !== "ok") {
        await registrarIA(sb, EDGE, version, cfg.llm_model, r, MAX_TOKENS, outbox.id);
        return await falharIA(r);
      }
      const content = r.content;
      const cleaned = String(content).replace(/```json|```/g, "").trim();

      let parsed: any = null;
      try { parsed = JSON.parse(cleaned); } catch { parsed = null; }

      if (!parsed && looksLikeContractJson(cleaned)) {
        const rec = looseExtract(cleaned);
        if (rec) { parsed = rec; recovered = true; }
      }

      subject = String(parsed?.subject ?? "").trim();
      html = String(parsed?.body ?? parsed?.html ?? "").trim();

      if (!html && content && !looksLikeContractJson(cleaned)) html = cleaned;

      if (!html || looksLikeContractJson(html) || looksLikeContractJson(subject)) {
        const motivo = !html
          ? "LLM sem corpo util"
          : "saida do LLM nao parseavel: JSON cru vazaria para assunto/corpo (bloqueado)";
        await registrarIA(sb, EDGE, version, cfg.llm_model, { ...r, codigo: "resposta_sem_campo" }, MAX_TOKENS, outbox.id);
        await gravarFalha(motivo, false);
        return j({ ok: false, error: motivo, codigo: "resposta_sem_campo", natureza: "transitorio", conta_tentativa: true }, 422);
      }
      await registrarIA(sb, EDGE, version, cfg.llm_model, r, MAX_TOKENS, outbox.id);

      if (!subject) {
        subject = html.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().split(/(?<=[.!?])\s/)[0].slice(0, subjectLimit);
      }
      html = html.replace(SIG_PLACEHOLDER, "").trim();
    }

    subject = subject.slice(0, subjectLimit);
    html = rebalance(html.slice(0, bodyLimit));

    const { data: upd } = await sb.from("email_outbox").update({
      subject_rendered: subject, body_rendered: html,
      prompt_version: version, status: "queued", error_message: null,
      updated_at: new Date().toISOString(),
    }).eq("id", outbox.id).eq("status", "awaiting_copy").select("id").maybeSingle();

    return j({ ok: true, generated: !!upd, version, mode: cfg.mode, subject, char_count: html.length,
      recovered,
      ctx: { company_name: companyName, title: leadTitle, has_company_profile: !!company,
             has_cv_highlights: !!cvHighlights } });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error("gen-email-copy error:", msg);
    await sb.from("email_outbox").update({ error_message: msg, updated_at: new Date().toISOString() })
      .eq("id", outbox.id).eq("status", "awaiting_copy");
    return j({ ok: false, error: msg }, 500);
  }
});
