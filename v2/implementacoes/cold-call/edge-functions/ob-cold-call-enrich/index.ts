// ob-cold-call-enrich — busca o telefone de quem esta na fila de cold call e ainda nao tem.
// Feature /cold-call, tarefa 4.0 (subtarefa 4.4). verify_jwt=false, falha fechada em x-ob-secret.
//
//   ob_cold_call_enrich_candidates (le)
//     -> (1) religa sem custo quem ja existe em people     ob_enrich_apply status 'reused'
//     -> (2) Apollo people/bulk_match com reveal_phone_number, ate 10 por chamada, EM SERIE
//     -> (3) ob_enrich_apply com o retorno sincrono         'matched' (so lead sem people) / 'no_match'
//     -> (4) abre a tentativa                              ob_cold_call_phone_apply evento 'tentativa'
//   o telefone chega depois, pelo webhook ob-cold-call-phone-webhook.
//
// DINHEIRO. Credito so e' gasto no passo 2, e so depois de:
//   1. dry_run:false explicito (o padrao e' true: projeta, nao chama o Apollo nem grava em pessoa
//      ou controle - so registra a execucao);
//   2. a religacao ter dado o telefone de graca a quem ja o tinha na base;
//   3. o teto max_credits ter espaco para o pior caso do bloco (9 por pessoa: 1 do casamento + 8
//      se vier celular). As chamadas sao em serie para o teto ser exato.
// EM VOO. Antes de cada chamada ao Apollo o bloco e' marcado como 'error'/'apollo_em_voo' (volta em
// 7 dias). A resposta troca a marca por pending/no_match; se ela nao vier (tempo, 5xx, rede, a edge
// morta), a pessoa espera 7 dias em vez de ser cobrada de novo amanha. A tentativa e' gravada ANTES
// de criar a pessoa (ob_enrich_apply): o webhook chega em segundos e precisa achar a linha.
// UMA EXECUCAO POR VEZ e TETO DIARIO. ob_cold_call_enrich_start abre a execucao, recusa (409) uma
// segunda real com outra em andamento e devolve os creditos de pior caso ja usados hoje; o teto da
// execucao e' o menor entre max_credits e o que sobra de teto_diario (450 por padrao).
// ERROS. Transitorio (rede, tempo, 429, 5xx) e configuracao (chave recusada) param a execucao; o
// bloco fica "em voo". Configuracao conhecida antes (chave ou token ausentes) para antes de gastar.
// Contrato (outro 4xx) troca a marca do bloco por apollo_<status>. Nenhum catch vazio. Texto de erro
// do banco vai so para o log; a resposta leva um codigo.
// LOGS. So contagens, ids de lead e motivo. Nunca telefone, e-mail ou payload do Apollo. Cada
// execucao (simulacao ou real) vira uma linha em ob_cold_call_enrich_runs, base do alerta do motor:
// a simulacao nao chama o Apollo nem grava em pessoa ou controle, mas registra que rodou.
// ob_enrich_apply e' reusada sem alteracao; ob-enrich-leads nao e' usada (decisao 4 da TechSpec).

export const FUNCTION_SLUG = "ob-cold-call-enrich";
export const WEBHOOK_SLUG = "ob-cold-call-phone-webhook";
export const APOLLO_PEOPLE = "https://api.apollo.io/api/v1/people/bulk_match";
export const CHUNK = 10;                  // teto do Apollo por chamada
export const CUSTO_PIOR_CASO = 9;         // 1 por pessoa casada + 8 se vier celular
export const RUN_BUDGET_MS = 115_000;     // < ~150 s da plataforma
export const CALL_TIMEOUT_MS = 25_000;
export const DEFAULT_LIMIT = 50;
export const MAX_LIMIT = 200;
export const DEFAULT_MAX_CREDITS = 450;
export const MAX_CREDITS_ABS = 2_000;     // trava contra digito a mais: acima disso, 400
export const DEFAULT_RETRY_DAYS = 90;
export const MIN_RETRY_DAYS = 7;          // abaixo disso, pendentes e nao-achados voltariam ao Apollo
export const DEFAULT_TETO_DIARIO = 450;   // soma de pior caso das execucoes reais do dia (Brasilia)
export const EM_VOO = "apollo_em_voo";

export type Log = {
  info: (msg: string, extra?: Record<string, unknown>) => void;
  warn: (msg: string, extra?: Record<string, unknown>) => void;
  error: (msg: string, extra?: Record<string, unknown>) => void;
};

export interface Deps {
  secret?: string;                       // OB_PUSH_SECRET
  apolloKey?: string;                    // APOLLO_API_KEY
  supabaseUrl: string;
  getToken: () => Promise<{ token: string | null; error: unknown }>;
  rpc: (fn: string, args: Record<string, unknown>) => Promise<{ data: any; error: any }>;
  fetch: typeof fetch;
  now: () => number;
  log: Log;
}

export type TipoErro = "transitorio" | "configuracao" | "contrato";

export class ApolloError extends Error {
  tipo: TipoErro;
  status: number | null;
  constructor(tipo: TipoErro, status: number | null, msg: string) {
    super(msg);
    this.tipo = tipo;
    this.status = status;
  }
}

export function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

// comparacao em tempo constante para o tamanho dado (mesma do webhook)
export function safeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const x = enc.encode(a);
  const y = enc.encode(b);
  let diff = x.length ^ y.length;
  const n = Math.max(x.length, y.length);
  for (let i = 0; i < n; i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

const msgDe = (e: any): string => String(e?.message ?? e);

// 401/403 = chave recusada (configuracao); 429 e 5xx = transitorio; outro 4xx = contrato
export function classificarStatus(status: number): TipoErro {
  if (status === 401 || status === 403) return "configuracao";
  if (status === 429 || status >= 500) return "transitorio";
  return "contrato";
}

export async function chamarApollo(
  deps: Pick<Deps, "fetch">, apiKey: string, details: Record<string, unknown>[], webhookUrl: string,
): Promise<any> {
  const url = `${APOLLO_PEOPLE}?reveal_phone_number=true&webhook_url=${encodeURIComponent(webhookUrl)}`;
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), CALL_TIMEOUT_MS);
  let res: Response;
  try {
    res = await deps.fetch(url, {
      method: "POST",
      signal: ctl.signal,
      headers: { "Content-Type": "application/json", "Cache-Control": "no-cache", "x-api-key": apiKey },
      body: JSON.stringify({ details }),
    });
  } catch (e) {
    throw new ApolloError("transitorio", null, `rede: ${String((e as Error)?.name ?? e)}`);
  } finally {
    clearTimeout(timer);
  }
  const txt = await res.text();
  if (!res.ok) throw new ApolloError(classificarStatus(res.status), res.status, `Apollo ${res.status}`);
  let body: any;
  try {
    body = JSON.parse(txt);
  } catch {
    throw new ApolloError("contrato", res.status, "resposta nao-JSON");
  }
  // request_id de nivel superior e' inteiro de 64 bits: JSON.parse o arredonda para double. O valor
  // exato e' lido do texto (o primeiro request_id NUMERICO; o de phone_enrichment vem como texto).
  const rid = /"request_id"\s*:\s*(-?\d+)/.exec(txt)?.[1] ?? null;
  if (body && typeof body === "object") {
    Object.defineProperty(body, "__request_id_exato", { value: rid, enumerable: false });
  }
  return body;
}

type Candidato = {
  pk: string; lead_id: string; people_id?: string; faixa: string; pts_30d: number;
  acao: "religar" | "religar_e_apollo" | "apollo"; reuse_people_id?: string;
  details?: Record<string, unknown>;
};

function parseBody(body: any): { ok: true; dryRun: boolean; limit: number; maxCredits: number; retryDays: number;
                                 tetoDiario: number } | { ok: false; erro: string } {
  if (body === null || typeof body !== "object" || Array.isArray(body)) return { ok: false, erro: "corpo deve ser um objeto JSON" };
  const dryRun = body.dry_run !== false;
  const num = (v: unknown, def: number) => (v === undefined || v === null ? def : Number(v));
  const limit = num(body.limit, DEFAULT_LIMIT);
  const maxCredits = num(body.max_credits, DEFAULT_MAX_CREDITS);
  const retryDays = num(body.retry_days, DEFAULT_RETRY_DAYS);
  const tetoDiario = num(body.teto_diario, DEFAULT_TETO_DIARIO);
  if (!Number.isInteger(limit) || limit < 1 || limit > MAX_LIMIT) return { ok: false, erro: `limit deve ser inteiro de 1 a ${MAX_LIMIT}` };
  if (!Number.isInteger(maxCredits) || maxCredits < 0 || maxCredits > MAX_CREDITS_ABS) {
    return { ok: false, erro: `max_credits deve ser inteiro de 0 a ${MAX_CREDITS_ABS}` };
  }
  if (!Number.isInteger(retryDays) || retryDays < MIN_RETRY_DAYS) {
    return { ok: false, erro: `retry_days deve ser inteiro >= ${MIN_RETRY_DAYS}` };
  }
  if (!Number.isInteger(tetoDiario) || tetoDiario < 0 || tetoDiario > MAX_CREDITS_ABS) {
    return { ok: false, erro: `teto_diario deve ser inteiro de 0 a ${MAX_CREDITS_ABS}` };
  }
  return { ok: true, dryRun, limit, maxCredits, retryDays, tetoDiario };
}

export function buildHandler(deps: Deps): (req: Request) => Promise<Response> {
  return async (req: Request): Promise<Response> => {
    if (req.method !== "POST") return json(405, { error: "method not allowed" });

    // falha fechada, mesmo padrao de ob-enrich-leads
    if (!deps.secret) {
      deps.log.error("secret_ausente", { segredo: "OB_PUSH_SECRET" });
      return json(403, { error: "OB_PUSH_SECRET não configurado" });
    }
    if (!safeEqual(req.headers.get("x-ob-secret") ?? "", deps.secret)) return json(401, { error: "unauthorized" });

    // corpo vazio = padroes (simulacao); corpo que nao e' JSON = 400, nunca "simulei e deu certo"
    let raw: unknown = {};
    const texto = await req.text();
    if (texto.trim() !== "") {
      try {
        raw = JSON.parse(texto);
      } catch {
        return json(400, { error: "corpo nao e' JSON valido" });
      }
    }
    const p = parseBody(raw);
    if (!p.ok) return json(400, { error: p.erro });

    const t0 = deps.now();

    // abre a execucao: trava contra execucao real simultanea e creditos ja usados hoje
    const ini = await deps.rpc("ob_cold_call_enrich_start", { p_dry_run: p.dryRun });
    if (ini.error) {
      deps.log.warn("execucao_nao_abriu", { erro: msgDe(ini.error) });
      return json(503, { error: "nao foi possivel abrir a execucao", tipo: "transitorio" });
    }
    if (ini.data?.ocupado) {
      deps.log.warn("execucao_em_andamento", {});
      return json(409, { error: "ja existe uma execucao real em andamento; tente em alguns minutos" });
    }
    const runId = ini.data?.id ?? null;
    const usadosHoje = Number(ini.data?.creditos_hoje ?? 0);
    // teto desta execucao: o pedido, limitado ao que sobra do teto diario (so vale para execucao real,
    // mas a simulacao mostra o mesmo calculo)
    const tetoExec = Math.max(0, Math.min(p.maxCredits, p.tetoDiario - usadosHoje));

    // registro da execucao (ob_cold_call_enrich_runs): so contagens e motivo. Falhar aqui nao muda a
    // resposta, mas fica no log como warn - sem ele, o alerta de "sem execucao" dispara.
    const registrar = async (http_status: number, r: Record<string, unknown>) => {
      const c = (r.creditos ?? {}) as Record<string, unknown>;
      const { error } = await deps.rpc("ob_cold_call_enrich_log_run", { p: {
        ...(runId === null ? {} : { id: runId }),
        dry_run: p.dryRun, http_status, parou_por: r.parou_por ?? null,
        candidatos: r.candidatos ?? 0, religados: r.religados_sem_custo ?? 0, enviados: r.enviados_apollo ?? 0,
        casados: r.casados ?? 0, sem_match: r.sem_match ?? 0, pendentes: r.pendentes ?? 0,
        creditos_max: c.estimativa_maxima ?? 0, erros: Array.isArray(r.erros) ? r.erros.length : 0,
        motivo: r.motivo ?? null,
      } });
      if (error) deps.log.warn("registro_execucao_falhou", { erro: msgDe(error) });
    };

    // ===== candidatos (leitura pura) =====
    const { data: cand, error: candErr } = await deps.rpc("ob_cold_call_enrich_candidates", {
      p_limit: p.limit, p_retry_days: p.retryDays,
    });
    if (candErr) {
      deps.log.warn("candidatos_falhou", { erro: msgDe(candErr) });
      await registrar(503, { parou_por: "erro_transitorio", motivo: "candidatos_falhou" });
      return json(503, { error: "ob_cold_call_enrich_candidates falhou", tipo: "transitorio" });
    }
    const lista: Candidato[] = Array.isArray(cand?.candidatos) ? cand.candidatos : [];
    const religar = lista.filter((c) => c.acao === "religar" || c.acao === "religar_e_apollo");
    const paraApollo = lista.filter((c) => c.acao === "religar_e_apollo" || c.acao === "apollo");
    const cabePeloTeto = Math.floor(tetoExec / CUSTO_PIOR_CASO);
    const enviaveis = paraApollo.slice(0, cabePeloTeto);
    const restantesApollo = Number(cand?.restantes_apollo ?? 0);
    const cortadoPeloTeto = paraApollo.length > enviaveis.length;

    const base = {
      sem_telefone: cand?.sem_telefone ?? 0,
      fora: cand?.fora ?? {},
      candidatos: lista.length,
    };

    // ===== dry_run: projeta; nao chama o Apollo nem grava em pessoa ou controle (so o registro) =====
    if (p.dryRun) {
      const r = {
        dry_run: true,
        ...base,
        religados_sem_custo: religar.length,
        telefone_sem_custo: lista.filter((c) => c.acao === "religar").length,
        enviados_apollo: enviaveis.length,
        sem_match: 0,
        creditos: {
          teto: tetoExec,
          teto_pedido: p.maxCredits,
          teto_diario: p.tetoDiario,
          usados_hoje: usadosHoje,
          por_pessoa_pior_caso: CUSTO_PIOR_CASO,
          estimativa_maxima: enviaveis.length * CUSTO_PIOR_CASO,
          nota: "Pior caso: 1 crédito por pessoa encontrada + 8 se vier celular. Quem o Apollo não encontra não custa.",
        },
        parou_por: cortadoPeloTeto ? "teto_de_creditos" : (restantesApollo > 0 ? "limite" : null),
        reinvocar: cortadoPeloTeto || restantesApollo > 0,
        restantes_apollo: restantesApollo + (paraApollo.length - enviaveis.length),
        por_faixa: contarPorFaixa(enviaveis),
      };
      deps.log.info("dry_run", { ...r, fora: undefined, creditos: r.creditos.estimativa_maxima });
      await registrar(200, r);
      return json(200, r);
    }

    // ===== configuracao: confere tudo ANTES de gravar ou gastar =====
    let webhookUrl = "";
    if (enviaveis.length > 0) {
      if (!deps.apolloKey) {
        deps.log.error("apollo_key_ausente", { segredo: "APOLLO_API_KEY" });
        await registrar(500, { parou_por: "erro_configuracao", motivo: "apollo_key_ausente", candidatos: lista.length });
        return json(500, { error: "APOLLO_API_KEY não configurada (Edge secret)", tipo: "configuracao" });
      }
      let token: string | null;
      try {
        const r = await deps.getToken();
        if (r.error) throw r.error;
        token = r.token;
      } catch (e) {
        deps.log.warn("token_lookup_failed", { erro: String((e as any)?.message ?? e) });
        await registrar(503, { parou_por: "erro_transitorio", motivo: "token_lookup_failed", candidatos: lista.length });
        return json(503, { error: "falha ao ler o token do webhook", tipo: "transitorio" });
      }
      if (!token) {
        deps.log.error("token_ausente", { segredo: "OB_COLD_CALL_WEBHOOK_TOKEN" });
        await registrar(500, { parou_por: "erro_configuracao", motivo: "token_ausente", candidatos: lista.length });
        return json(500, { error: "token do webhook não configurado (Vault OB_COLD_CALL_WEBHOOK_TOKEN)", tipo: "configuracao" });
      }
      webhookUrl = `${deps.supabaseUrl.replace(/\/+$/, "")}/functions/v1/${WEBHOOK_SLUG}/${token}`;
    }

    const erros: Record<string, unknown>[] = [];
    let religados = 0, telefoneSemCusto = 0;
    const ligadosAgora = new Set<string>();   // lead_id que ganhou people nesta execucao

    // ===== (1) religar sem custo =====
    if (religar.length > 0) {
      const rows = religar.map((c) => ({ lead_id: c.lead_id, people_id: c.reuse_people_id, status: "reused" }));
      const { data, error } = await deps.rpc("ob_enrich_apply", { p_rows: rows, p_dry_run: false });
      if (error) {
        deps.log.error("religar_falhou", { erro: msgDe(error), leads: rows.length });
        erros.push({ etapa: "religar", erro: "erro_rpc" });
      } else {
        const falhas = new Set<string>((data?.erros ?? []).map((x: any) => String(x?.lead_id)));
        for (const x of data?.erros ?? []) erros.push({ etapa: "religar", lead_id: x?.lead_id, erro: "erro_linha" });
        if ((data?.erros ?? []).length > 0) deps.log.error("religar_com_erros", { motivos: data.erros.map((x: any) => x?.erro) });
        const ok = religar.filter((c) => !falhas.has(c.lead_id));
        religados = ok.length;
        for (const c of ok) ligadosAgora.add(c.lead_id);
        // quem ja tinha telefone na pessoa religada: tentativa fechada como 'found', sem custo
        const fechar = ok.filter((c) => c.acao === "religar")
          .map((c) => ({ evento: "tentativa", lead_id: c.lead_id, status: "found", credits_est: 0 }));
        const marcarErro = religar.filter((c) => c.acao === "religar" && falhas.has(c.lead_id))
          .map((c) => ({ evento: "tentativa", lead_id: c.lead_id, status: "error", error_reason: "religar_falhou" }));
        if (fechar.length + marcarErro.length > 0) {
          const t = await deps.rpc("ob_cold_call_phone_apply", { p_rows: [...fechar, ...marcarErro], p_dry_run: false });
          if (t.error) {
            deps.log.error("tentativa_religar_falhou", { erro: msgDe(t.error) });
            erros.push({ etapa: "tentativa_religar", erro: "erro_rpc" });
          } else {
            telefoneSemCusto = fechar.length;
            for (const x of t.data?.erros ?? []) erros.push({ etapa: "tentativa_religar", erro: "erro_linha" });
            if ((t.data?.erros ?? []).length > 0) deps.log.error("tentativa_religar_com_erros", { motivos: t.data.erros.map((x: any) => x?.erro) });
          }
        }
      }
    }

    // ===== (2)-(4) Apollo em blocos de 10, em serie =====
    let enviados = 0, casados = 0, semMatch = 0, pendentes = 0, semTelefoneApollo = 0;
    let parouPor: string | null = null;

    for (let i = 0; i < enviaveis.length; i += CHUNK) {
      if (deps.now() - t0 > RUN_BUDGET_MS) { parouPor = "tempo"; break; }
      const bloco = enviaveis.slice(i, i + CHUNK);
      // teto: o pior caso do que ja foi + este bloco nao passa de max_credits
      if ((enviados + bloco.length) * CUSTO_PIOR_CASO > tetoExec) { parouPor = "teto_de_creditos"; break; }

      // EM VOO: marca o bloco antes de gastar. Sem a marca, nao chama o Apollo.
      const leadsBloco = bloco.map((c) => c.lead_id);
      const voo = await deps.rpc("ob_cold_call_phone_apply", {
        p_rows: bloco.map((c) => ({ evento: "tentativa", lead_id: c.lead_id, status: "error", error_reason: EM_VOO })),
        p_dry_run: false,
      });
      if (voo.error || (voo.data?.erros ?? []).length > 0) {
        deps.log.error("marca_em_voo_falhou", { erro: voo.error ? msgDe(voo.error) : "erros_por_linha", leads: leadsBloco });
        erros.push({ etapa: "marca_em_voo", bloco: i / CHUNK, erro: "erro_rpc", lead_ids: leadsBloco });
        parouPor = "erro_gravacao";
        break;
      }

      let resp: any;
      try {
        resp = await chamarApollo(deps, deps.apolloKey!, bloco.map((c) => c.details ?? {}), webhookUrl);
      } catch (e) {
        const ae = e instanceof ApolloError ? e : new ApolloError("transitorio", null, String(e));
        const leads = leadsBloco;
        // o bloco segue "em voo" (volta em 7 dias): sem resposta nao da para saber se o Apollo cobrou
        if (ae.tipo === "transitorio") {
          deps.log.warn("apollo_transitorio", { status: ae.status, erro: ae.message, bloco: i / CHUNK, em_voo: leads.length });
          erros.push({ etapa: "apollo", tipo: ae.tipo, status: ae.status, erro: ae.message });
          parouPor = "erro_transitorio";
        } else if (ae.tipo === "configuracao") {
          deps.log.error("apollo_configuracao", { status: ae.status, erro: ae.message, em_voo: leads.length });
          erros.push({ etapa: "apollo", tipo: ae.tipo, status: ae.status, erro: ae.message });
          parouPor = "erro_configuracao";
        } else {
          // contrato: o bloco nao foi cobrado (4xx). Marca as pessoas para nao repetir amanha.
          deps.log.error("apollo_contrato", { status: ae.status, erro: ae.message, leads });
          erros.push({ etapa: "apollo", tipo: ae.tipo, status: ae.status, erro: ae.message, lead_ids: leads });
          const t = await deps.rpc("ob_cold_call_phone_apply", {
            p_rows: bloco.map((c) => ({ evento: "tentativa", lead_id: c.lead_id, status: "error",
                                        error_reason: `apollo_${ae.status ?? "erro"}` })),
            p_dry_run: false,
          });
          if (t.error) {
            deps.log.error("tentativa_erro_falhou", { erro: msgDe(t.error), leads });
            erros.push({ etapa: "tentativa_erro", erro: "erro_rpc" });
          }
          parouPor = "erro_apollo";
        }
        break;
      }
      enviados += bloco.length;

      // o Apollo devolve `matches` na MESMA ORDEM de `details`, com null onde nao casou
      const matches: any[] = Array.isArray(resp?.matches) ? resp.matches : [];
      // a consulta GET webhook_result/{request_id} pede o request_id de NIVEL SUPERIOR (inteiro de 64
      // bits). O phone_enrichment.request_id (24 hex) foi o que veio no piloto e a consulta o recusa
      // como invalido: guarda-se o de nivel superior quando vier.
      const requestIdGeral = resp?.__request_id_exato
        ?? (typeof resp?.request_id === "string" ? resp.request_id : null);
      if (i === 0) {
        // formato da resposta, so os NOMES dos campos (nunca valores): fecha a pergunta do piloto
        const m0 = matches.find((x) => x) ?? {};
        deps.log.info("apollo_resposta_formato", {
          chaves: Object.keys(resp ?? {}),
          request_id_tipo: typeof resp?.request_id,
          phone_enrichment_chaves: Object.keys(resp?.phone_enrichment ?? {}),
          match_phone_enrichment_chaves: Object.keys((m0 as any)?.phone_enrichment ?? {}),
        });
      }
      const apply: Record<string, unknown>[] = [];
      const tentativas: Record<string, unknown>[] = [];

      for (let k = 0; k < bloco.length; k++) {
        const c = bloco[k];
        const m = matches[k] ?? null;
        const temPeople = !!c.people_id || ligadosAgora.has(c.lead_id);
        if (!m) {
          semMatch++;
          apply.push({ lead_id: c.lead_id, status: "no_match" });
          tentativas.push({ evento: "tentativa", lead_id: c.lead_id, status: "no_match", credits_est: 0 });
          continue;
        }
        casados++;
        // so cria/liga people para quem ainda nao tem: quem ja tem so precisa do telefone
        if (!temPeople) apply.push({ lead_id: c.lead_id, status: "matched", person: m, organization: m.organization ?? null });
        const apolloId = typeof m.id === "string" && m.id ? m.id : null;
        const pe = m.phone_enrichment ?? resp?.phone_enrichment ?? null;
        const requestId = requestIdGeral ?? pe?.request_id ?? null;
        if (!apolloId) {
          tentativas.push({ evento: "tentativa", lead_id: c.lead_id, status: "error", error_reason: "apollo_sem_id", credits_est: 1 });
        } else if (pe?.status === "skipped") {
          // o Apollo avisou que nao vai mandar webhook para esta pessoa
          semTelefoneApollo++;
          tentativas.push({ evento: "tentativa", lead_id: c.lead_id, status: "not_found",
                            apollo_person_id: apolloId, credits_est: 1 });
        } else {
          pendentes++;
          tentativas.push({ evento: "tentativa", lead_id: c.lead_id, status: "pending", apollo_person_id: apolloId,
                            apollo_request_id: requestId === null ? null : String(requestId), credits_est: 1 });
        }
      }

      // a tentativa ANTES de criar a pessoa: o webhook chega em segundos e procura pelo id do Apollo.
      // Se ele chegar antes de a pessoa existir, o numero vai para a reserva, que a view le.
      const t = await deps.rpc("ob_cold_call_phone_apply", { p_rows: tentativas, p_dry_run: false });
      if (t.error) {
        // o Apollo ja cobrou e a tentativa nao ficou registrada (o bloco segue "em voo"): parar
        deps.log.error("tentativa_falhou", { erro: msgDe(t.error), leads: leadsBloco });
        erros.push({ etapa: "tentativa", bloco: i / CHUNK, erro: "erro_rpc", lead_ids: leadsBloco });
        parouPor = "erro_gravacao";
        break;
      }
      for (const x of t.data?.erros ?? []) erros.push({ etapa: "tentativa", erro: "erro_linha" });
      if ((t.data?.erros ?? []).length > 0) deps.log.error("tentativa_com_erros", { motivos: t.data.erros.map((x: any) => x?.erro) });

      if (apply.length > 0) {
        const { data, error } = await deps.rpc("ob_enrich_apply", { p_rows: apply, p_dry_run: false });
        if (error) {
          // sem people o telefone vai para a reserva da tabela de controle: segue
          deps.log.error("enrich_apply_falhou", { erro: msgDe(error), bloco: i / CHUNK });
          erros.push({ etapa: "enrich_apply", bloco: i / CHUNK, erro: "erro_rpc" });
        } else {
          for (const x of data?.erros ?? []) erros.push({ etapa: "enrich_apply", lead_id: x?.lead_id, erro: "erro_linha" });
          if ((data?.erros ?? []).length > 0) deps.log.error("enrich_apply_com_erros", { motivos: data.erros.map((x: any) => x?.erro) });
        }
      }
    }

    if (parouPor === null && cortadoPeloTeto) parouPor = "teto_de_creditos";
    if (parouPor === null && restantesApollo > 0) parouPor = "limite";
    const restantes = restantesApollo + (paraApollo.length - enviados);

    const r = {
      dry_run: false,
      ...base,
      religados_sem_custo: religados,
      telefone_sem_custo: telefoneSemCusto,
      enviados_apollo: enviados,
      casados,
      sem_match: semMatch,
      pendentes,
      sem_telefone_apollo: semTelefoneApollo,
      creditos: {
        teto: tetoExec,
        teto_pedido: p.maxCredits,
        teto_diario: p.tetoDiario,
        usados_hoje: usadosHoje,
        por_pessoa_pior_caso: CUSTO_PIOR_CASO,
        estimativa_maxima: enviados * CUSTO_PIOR_CASO,
        estimados_ate_agora: casados,   // 1 por casamento; +8 por celular quando o webhook chegar
      },
      parou_por: parouPor,
      reinvocar: restantes > 0 && parouPor !== "erro_configuracao" && parouPor !== "erro_gravacao",
      restantes_apollo: restantes,
      elapsed_ms: deps.now() - t0,
      erros,
    };
    const status = parouPor === "erro_configuracao" || parouPor === "erro_gravacao" ? 500 : 200;
    await registrar(status, { ...r, motivo: erros.length ? String((erros[0] as any)?.etapa ?? "") : null });
    const resumoLog = { ...r, fora: undefined, erros: erros.length, creditos: r.creditos.estimativa_maxima };
    if (parouPor === "erro_configuracao" || parouPor === "erro_gravacao") deps.log.error("execucao_interrompida", resumoLog);
    else if (erros.length > 0) deps.log.warn("execucao_com_erros", resumoLog);
    else deps.log.info("execucao", resumoLog);
    return json(status, r);
  };
}

function contarPorFaixa(cs: Candidato[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const c of cs) out[c.faixa] = (out[c.faixa] ?? 0) + 1;
  return out;
}

function consoleLog(): Log {
  const out = (level: string) => (msg: string, extra?: Record<string, unknown>) =>
    console[level === "info" ? "log" : level as "warn" | "error"](
      JSON.stringify({ fn: FUNCTION_SLUG, level, msg, ...(extra ?? {}) }),
    );
  return { info: out("info"), warn: out("warn"), error: out("error") };
}

// So sobe o servidor quando e' o entrypoint (deploy). Nos testes (import), nao.
if (import.meta.main) {
  const { createClient } = await import("https://esm.sh/@supabase/supabase-js@2");
  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const sb = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const handler = buildHandler({
    secret: Deno.env.get("OB_PUSH_SECRET"),
    apolloKey: Deno.env.get("APOLLO_API_KEY"),
    supabaseUrl,
    getToken: async () => {
      const { data, error } = await sb.rpc("ob_cold_call_webhook_token");
      return { token: typeof data === "string" && data.length > 0 ? data : null, error };
    },
    rpc: async (fn, args) => {
      const { data, error } = await sb.rpc(fn, args);
      return { data, error };
    },
    fetch: (input, init) => fetch(input, init),
    now: () => Date.now(),
    log: consoleLog(),
  });
  Deno.serve(handler);
}
