// ob-cold-call-phone-webhook — recebe do Apollo os telefones pedidos pela ob-cold-call-enrich.
// Feature /cold-call, tarefa 4.0 (subtarefa 4.2). verify_jwt=false.
//
// O Apollo nao manda header proprio: o segredo vai no CAMINHO
//   POST /functions/v1/ob-cold-call-phone-webhook/<token>
// e e' comparado ao Vault OB_COLD_CALL_WEBHOOK_TOKEN (lido pela RPC ob_cold_call_webhook_token).
// Falha fechada: sem token configurado, nada entra.
//
// Esta funcao NAO escreve no banco por conta propria: entrega as pessoas do payload a
// ob_cold_call_phone_apply, que escolhe o melhor numero, grava em people.phones so quando o campo
// esta vazio e fecha a tentativa. Reentrega do Apollo (ele pode repetir) nao muda nada.
//
// Contrato: 202 gravado (inclusive pessoa desconhecida, para o Apollo nao insistir)
//           400 payload invalido · 401 token invalido · 405 metodo
//           503 falha transitoria ao ler o token (o Apollo tenta de novo)
//           500 falha ao gravar (o Apollo tenta de novo; a gravacao e' idempotente)
// Logs: so contagens. Nunca telefone, e-mail ou o payload.

export const FUNCTION_SLUG = "ob-cold-call-phone-webhook";

// campos de cada numero que a RPC usa; o resto do payload nao segue adiante
const CAMPOS_NUMERO = [
  "sanitized_number", "raw_number", "type_cd", "status_cd", "confidence_cd", "dnc_status_cd", "position",
] as const;

export type PessoaWebhook = {
  evento: "webhook";
  apollo_person_id: string;
  status: string | null;
  phone_numbers: Record<string, unknown>[];
};

export type Log = {
  info: (msg: string, extra?: Record<string, unknown>) => void;
  warn: (msg: string, extra?: Record<string, unknown>) => void;
  error: (msg: string, extra?: Record<string, unknown>) => void;
};

export interface Deps {
  // { token: null, error: null } = nao configurado; error preenchido = falha ao ler (transitoria)
  getToken: () => Promise<{ token: string | null; error: unknown }>;
  apply: (rows: PessoaWebhook[]) => Promise<{ data: any; error: unknown }>;
  log: Log;
}

export function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
}

// ultimo segmento do caminho; aceita /ob-cold-call-phone-webhook/<t> e /functions/v1/.../<t>
export function tokenFromPath(rawUrl: string): string | null {
  let pathname: string;
  try {
    pathname = new URL(rawUrl).pathname;
  } catch {
    pathname = rawUrl.split("?")[0];
  }
  const segs = pathname.split("/").filter((s) => s.length > 0);
  const last = segs.at(-1) ?? null;
  if (last === null || last === FUNCTION_SLUG) return null;
  return last;
}

// comparacao em tempo constante para o tamanho dado
export function safeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const x = enc.encode(a);
  const y = enc.encode(b);
  let diff = x.length ^ y.length;
  const n = Math.max(x.length, y.length);
  for (let i = 0; i < n; i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

// Formato nativo do Apollo (reveal_phone_number): { status, credits_consumed, people: [{ id, status,
// phone_numbers: [{ sanitized_number, raw_number, type_cd, status_cd, confidence_cd, dnc_status_cd,
// position, ... }] }] }. Devolve null se o corpo nao tem a forma minima; pessoa sem id e' descartada.
export function parsePayload(body: unknown): { pessoas: PessoaWebhook[]; descartadas: number } | null {
  if (body === null || typeof body !== "object" || Array.isArray(body)) return null;
  const people = (body as Record<string, unknown>).people;
  if (!Array.isArray(people)) return null;
  const pessoas: PessoaWebhook[] = [];
  let descartadas = 0;
  for (const p of people) {
    if (p === null || typeof p !== "object" || Array.isArray(p)) { descartadas++; continue; }
    const rec = p as Record<string, unknown>;
    const id = typeof rec.id === "string" ? rec.id.trim() : "";
    if (!id) { descartadas++; continue; }
    const nums = Array.isArray(rec.phone_numbers) ? rec.phone_numbers : [];
    const phone_numbers: Record<string, unknown>[] = [];
    for (const n of nums) {
      if (n === null || typeof n !== "object" || Array.isArray(n)) continue;
      const src = n as Record<string, unknown>;
      const out: Record<string, unknown> = {};
      for (const k of CAMPOS_NUMERO) if (src[k] !== undefined && src[k] !== null) out[k] = src[k];
      phone_numbers.push(out);
    }
    pessoas.push({
      evento: "webhook",
      apollo_person_id: id,
      status: typeof rec.status === "string" ? rec.status : null,
      phone_numbers,
    });
  }
  return { pessoas, descartadas };
}

export function buildHandler(deps: Deps): (req: Request) => Promise<Response> {
  return async (req: Request): Promise<Response> => {
    if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

    const recebido = tokenFromPath(req.url);
    if (!recebido) return json(401, { error: "unauthorized" });

    let esperado: string | null;
    try {
      const { token, error } = await deps.getToken();
      if (error) throw error;
      esperado = token;
    } catch (e) {
      // transitorio: nao e' "token ausente". O Apollo repete a entrega.
      deps.log.warn("token_lookup_failed", { erro: String(e) });
      return json(503, { error: "token_lookup_failed" });
    }
    if (!esperado) {
      deps.log.error("token_ausente", { segredo: "OB_COLD_CALL_WEBHOOK_TOKEN" });
      return json(401, { error: "unauthorized" });
    }
    if (!safeEqual(recebido, esperado)) return json(401, { error: "unauthorized" });

    let body: unknown;
    try {
      body = await req.json();
    } catch {
      return json(400, { error: "invalid_json" });
    }
    const parsed = parsePayload(body);
    if (!parsed) return json(400, { error: "invalid_payload" });

    if (parsed.pessoas.length === 0) {
      deps.log.info("webhook_vazio", { descartadas: parsed.descartadas });
      return json(202, { ok: true, recebidos: 0, descartadas: parsed.descartadas });
    }

    const { data, error } = await deps.apply(parsed.pessoas);
    if (error) {
      deps.log.error("apply_falhou", { erro: String((error as any)?.message ?? error), pessoas: parsed.pessoas.length });
      return json(500, { error: "apply_failed" });
    }

    const erros = Array.isArray(data?.erros) ? data.erros.length : 0;
    const resumo = {
      recebidos: parsed.pessoas.length,
      descartadas: parsed.descartadas,
      gravados_people: data?.gravados_people ?? 0,
      people_ja_tinha: data?.people_ja_tinha ?? 0,
      reservas: data?.reservas ?? 0,
      sem_telefone: data?.sem_telefone ?? 0,
      ja_resolvidos: data?.ja_resolvidos ?? 0,
      desconhecidos: data?.desconhecidos ?? 0,
      erros,
    };
    if (erros > 0) deps.log.warn("webhook_com_erros", { ...resumo, motivos: data.erros.map((x: any) => x?.erro) });
    else deps.log.info("webhook_aplicado", resumo);
    return json(202, { ok: true, ...resumo });
  };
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
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const handler = buildHandler({
    getToken: async () => {
      const { data, error } = await sb.rpc("ob_cold_call_webhook_token");
      return { token: typeof data === "string" && data.length > 0 ? data : null, error };
    },
    apply: async (rows) => {
      const { data, error } = await sb.rpc("ob_cold_call_phone_apply", { p_rows: rows, p_dry_run: false });
      return { data, error };
    },
    log: consoleLog(),
  });
  Deno.serve(handler);
}
