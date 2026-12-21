// ob-ia-saldo — sonda de saldo do OpenRouter (tarefa 13.0 de prd-alertas-acionaveis, subtarefa 13.5).
//
// O que faz: duas consultas de LEITURA ao OpenRouter, que nao chamam modelo nenhum (sem tokens, sem custo de inferencia):
//   * GET /api/v1/credits -> total_credits e total_usage da CONTA (saldo = um menos o outro). Em conta de organizacao a
//     doc exige chave de gestao (ou criada por admin); sem ela, 403 -> codigo sem_permissao. A chave usada e a
//     OPENROUTER_MANAGEMENT_KEY quando existe nos Edge Function Secrets (a da edge openrouter-credits-alert, 03/12), senao
//     a OPENROUTER_API_KEY;
//   * GET /api/v1/key -> limite, restante e uso (dia/semana/mes) da CHAVE de inferencia (OPENROUTER_API_KEY), e se a
//     conta e de organizacao / a chave e de gestao / free tier.
// Grava uma linha por consulta em ob_ia_saldo (rpc ob_ia_saldo_gravar), so numeros e codigos: nunca a chave, o label da
// chave, o id da organizacao ou o corpo de erro. Nada vai ao Discord: quem avisa e o detector (13.6).
//
// Contrato: POST + header x-li-secret (= LI_PUSH_SECRET dos Edge Function Secrets; o cron le o mesmo valor do Vault por
// ob_ia_saldo_kick, que e quem distingue secret_lookup_failed). Corpo opcional {"dry_run": true} = consulta e devolve
// sem gravar (ensaio). verify_jwt=false; falha FECHADA: sem LI_PUSH_SECRET -> 500 secret_ausente, header errado -> 401.
// Codigos: ok · sem_permissao (403) · chave_recusada (401) · limite_de_requisicoes (429) · provedor_fora (5xx e outros) ·
// tempo_esgotado · falha_de_rede · resposta_inesperada (200 sem data) · secret_ausente (OPENROUTER_API_KEY ausente).
// supabase-js nao lanca: o error do rpc e conferido e vira log + 500 (sem dado sensivel).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const BASE = "https://openrouter.ai/api/v1";
const TIMEOUT_MS = 10_000;

type Linha = Record<string, string | number | boolean | null>;

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

function num(v: unknown): number | null {
  return typeof v === "number" && Number.isFinite(v) ? v : null;
}

function bool(v: unknown): boolean | null {
  return typeof v === "boolean" ? v : null;
}

export function codigoHttp(status: number): string {
  if (status === 401) return "chave_recusada";
  if (status === 403) return "sem_permissao";
  if (status === 429) return "limite_de_requisicoes";
  return "provedor_fora";
}

// Uma consulta GET; nunca devolve o corpo de erro (pode citar a chave mascarada ou a organizacao).
export async function consultar(caminho: string, chave: string): Promise<{ http: number | null; codigo: string; data: Record<string, unknown> | null }> {
  let r: Response;
  try {
    r = await fetch(`${BASE}${caminho}`, { headers: { Authorization: `Bearer ${chave}` }, signal: AbortSignal.timeout(TIMEOUT_MS) });
  } catch (e) {
    const nome = (e as { name?: string })?.name ?? "";
    return { http: null, codigo: nome === "TimeoutError" || nome === "AbortError" ? "tempo_esgotado" : "falha_de_rede", data: null };
  }
  const texto = await r.text().catch(() => "");
  if (!r.ok) return { http: r.status, codigo: codigoHttp(r.status), data: null };
  let corpo: unknown = null;
  try { corpo = JSON.parse(texto); } catch { corpo = null; }
  const data = (corpo as { data?: unknown } | null)?.data;
  if (!data || typeof data !== "object" || Array.isArray(data)) return { http: r.status, codigo: "resposta_inesperada", data: null };
  return { http: r.status, codigo: "ok", data: data as Record<string, unknown> };
}

export function linhaCredits(res: { http: number | null; codigo: string; data: Record<string, unknown> | null }, chave: "inferencia" | "gestao"): Linha {
  const l: Linha = { fonte: "credits", chave, http: res.http, codigo: res.codigo };
  if (res.codigo === "ok") {
    const tc = num(res.data?.total_credits), tu = num(res.data?.total_usage);
    if (tc === null || tu === null) return { ...l, codigo: "resposta_inesperada" };
    l.total_credits = tc;
    l.total_usage = tu;
  }
  return l;
}

export function linhaKey(res: { http: number | null; codigo: string; data: Record<string, unknown> | null }): Linha {
  const l: Linha = { fonte: "key", chave: "inferencia", http: res.http, codigo: res.codigo };
  if (res.codigo === "ok") {
    const d = res.data ?? {};
    const usage = num(d.usage);
    if (usage === null) return { ...l, codigo: "resposta_inesperada" };
    const reset = typeof d.limit_reset === "string" && /^[a-z_]{1,20}$/.test(d.limit_reset) ? d.limit_reset : null;
    Object.assign(l, {
      usage, usage_daily: num(d.usage_daily), usage_weekly: num(d.usage_weekly), usage_monthly: num(d.usage_monthly),
      key_limit: num(d.limit), limit_remaining: num(d.limit_remaining), limit_reset: reset,
      organizacao: d.organization_id === undefined ? null : d.organization_id !== null,
      chave_de_gestao: bool(d.is_management_key), free_tier: bool(d.is_free_tier),
    });
  }
  return l;
}

function semNulos(l: Linha): Linha {
  return Object.fromEntries(Object.entries(l).filter(([, v]) => v !== null && v !== undefined)) as Linha;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ ok: false, codigo: "metodo_invalido" }, 405);
  const segredo = Deno.env.get("LI_PUSH_SECRET");
  if (!segredo) return j({ ok: false, codigo: "secret_ausente", segredo: "LI_PUSH_SECRET" }, 500);
  if (req.headers.get("x-li-secret") !== segredo) return j({ ok: false, codigo: "nao_autorizado" }, 401);

  const corpo = await req.json().catch(() => ({} as Record<string, unknown>));
  const dryRun = corpo?.dry_run === true;
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  const gravar = async (l: Linha): Promise<boolean> => {
    if (dryRun) return true;
    const { error } = await sb.rpc("ob_ia_saldo_gravar", { p: semNulos(l) });
    if (error) {
      console.error(`ob-ia-saldo passo=gravar fonte=${l.fonte} codigo=${l.codigo} erro=${error.code ?? "?"}`);
      return false;
    }
    return true;
  };

  const chaveInferencia = Deno.env.get("OPENROUTER_API_KEY");
  if (!chaveInferencia) {
    const l: Linha = { fonte: "edge", codigo: "secret_ausente" };
    const gravou = await gravar(l);
    return j({ ok: false, codigo: "secret_ausente", segredo: "OPENROUTER_API_KEY", gravou }, 500);
  }
  const chaveGestao = Deno.env.get("OPENROUTER_MANAGEMENT_KEY") || null;

  const [rc, rk] = await Promise.all([
    consultar("/credits", chaveGestao ?? chaveInferencia),
    consultar("/key", chaveInferencia),
  ]);
  const lc = linhaCredits(rc, chaveGestao ? "gestao" : "inferencia");
  const lk = linhaKey(rk);
  const gc = await gravar(lc);
  const gk = await gravar(lk);

  const saldo = lc.codigo === "ok" ? Number(lc.total_credits) - Number(lc.total_usage) : null;
  console.log(`ob-ia-saldo credits=${lc.codigo}(${lc.http ?? "-"}) key=${lk.codigo}(${lk.http ?? "-"}) dry_run=${dryRun}`);
  return j({ ok: gc && gk, dry_run: dryRun, credits: semNulos(lc), saldo, key: semNulos(lk) }, gc && gk ? 200 : 500);
});
