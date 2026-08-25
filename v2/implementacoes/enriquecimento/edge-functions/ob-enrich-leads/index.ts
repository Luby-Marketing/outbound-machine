// ob-enrich-leads — enriquece leads de um lote (ob_leads) via Apollo e liga em people/targets.
//
// ARQUITETURA (mesmo padrão do cto-apollo-pull): esta função faz APENAS I/O com a API do Apollo e
// orquestração. TODA a escrita no banco é da RPC `ob_enrich_apply` — assim o mapeamento é
// determinístico, testável por SQL, e cada lead vira UMA transação (nunca sobra `targets` órfão se
// esta função morrer no meio). A classificação prévia é da RPC `ob_enrich_candidates` (pura).
//
//   ob_enrich_candidates (lê)  ->  Apollo (gasta crédito)  ->  ob_enrich_apply (escreve)
//
// DINHEIRO: crédito só é gasto no passo do meio, e só depois de:
//   1. `dry_run:false` explícito (o default é true);
//   2. o reuso ter tirado da fila quem já existe enriquecido na base (~19k people) — custo ZERO;
//   3. o teto `max_credits` ter espaço para o bloco inteiro.
// Os blocos rodam em SÉRIE de propósito: em paralelo o contador de crédito viraria uma corrida e
// poderia estourar o teto que o usuário aprovou.
//
// TEMPO: a plataforma mata a Edge Function em ~150s (foi o que derrubou o email-reply-check).
// RUN_BUDGET_MS corta antes disso e devolve `restantes` para ser reinvocada — nunca assumir que um
// lote grande cabe num run só.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const APOLLO_PEOPLE = "https://api.apollo.io/api/v1/people/bulk_match";
const APOLLO_ORGS   = "https://api.apollo.io/api/v1/organizations/bulk_enrich";
const CHUNK          = 10;       // teto do Apollo por chamada (people e orgs)
const RUN_BUDGET_MS  = 115_000;  // < 150s da plataforma
const CALL_TIMEOUT_MS = 25_000;  // por chamada ao Apollo
const DEFAULT_MAX_CREDITS = 200;
const DEFAULT_LIMIT = 500;

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

/** POST no Apollo com timeout explícito e 1 retry só em falha transitória (429/5xx/rede). */
async function apollo(url: string, apiKey: string, body: unknown): Promise<any> {
  let lastErr = "";
  for (let attempt = 0; attempt < 2; attempt++) {
    const ctl = new AbortController();
    const timer = setTimeout(() => ctl.abort(), CALL_TIMEOUT_MS);
    try {
      const res = await fetch(url, {
        method: "POST", signal: ctl.signal,
        headers: { "Content-Type": "application/json", "x-api-key": apiKey },
        body: JSON.stringify(body),
      });
      const txt = await res.text();
      if (res.ok) { try { return JSON.parse(txt); } catch { throw new Error(`resposta não-JSON: ${txt.slice(0, 200)}`); } }
      // 4xx que não seja 429 é erro de contrato/credencial: repetir não adianta e ainda pode cobrar.
      if (res.status !== 429 && res.status < 500) throw new Error(`Apollo ${res.status}: ${txt.slice(0, 200)}`);
      lastErr = `Apollo ${res.status}: ${txt.slice(0, 200)}`;
    } catch (e) {
      const msg = String(e);
      if (msg.includes("Apollo 4")) throw e;      // erro permanente: sobe
      lastErr = msg;
    } finally { clearTimeout(timer); }
    if (attempt === 0) await new Promise((r) => setTimeout(r, 1200));
  }
  throw new Error(lastErr || "falha desconhecida no Apollo");
}

/** A organização veio pobre? Então vale 1 crédito de org enrich para a copy ter contexto. */
function orgPobre(org: any): boolean {
  if (!org) return true;
  const temIndustria = !!String(org.industry ?? "").trim();
  const temDescricao = !!String(org.short_description ?? org.seo_description ?? "").trim();
  return !temIndustria || !temDescricao;
}

function dominioDe(org: any, det: any): string | null {
  const d = String(org?.primary_domain ?? org?.website_url ?? det?.domain ?? "").trim();
  if (!d) return null;
  return d.toLowerCase().replace(/^[a-z]+:\/\//, "").replace(/^www\./, "").split("/")[0].split("?")[0] || null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);

  // fail-closed, mesmo padrão de email-push / gen-email-copy
  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return j({ error: "OB_PUSH_SECRET não configurado" }, 403);
  if (req.headers.get("x-ob-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const apiKey = Deno.env.get("APOLLO_API_KEY");
  if (!apiKey) return j({ error: "APOLLO_API_KEY não configurada (Edge secret)" }, 500);

  const body = await req.json().catch(() => ({} as any));
  const batchLabel: string | null = body?.batch_label ?? null;
  const leadIds: string[] | null = Array.isArray(body?.lead_ids) ? body.lead_ids : null;
  const dryRun: boolean = body?.dry_run !== false;              // default TRUE (não gasta)
  const maxCredits: number = Number(body?.max_credits ?? DEFAULT_MAX_CREDITS);
  const onlyMissing: boolean = body?.only_missing !== false;
  const limit: number = Number(body?.limit ?? DEFAULT_LIMIT);
  if (!batchLabel && !leadIds) return j({ error: "informe batch_label ou lead_ids" }, 400);

  const t0 = Date.now();

  // ===== 1) CLASSIFICAR (puro, sem gastar nada) =====
  const { data: cand, error: candErr } = await sb.rpc("ob_enrich_candidates", {
    p_batch_label: batchLabel, p_lead_ids: leadIds, p_only_missing: onlyMissing, p_limit: limit,
  });
  if (candErr) return j({ error: `ob_enrich_candidates: ${candErr.message}` }, 500);

  const reuse: any[]  = cand?.reuse ?? [];
  const enrich: any[] = cand?.enrich ?? [];
  const skip: any[]   = cand?.skip ?? [];

  // ===== 2) DRY-RUN: projeta o custo e NÃO chama o Apollo =====
  if (dryRun) {
    return j({
      dry_run: true,
      total: cand?.total ?? 0,
      reusados_sem_custo: reuse.length,
      a_enriquecer: enrich.length,
      ignorados: skip.length,
      motivos_ignorados: skip.reduce((acc: any, s: any) => {
        acc[s.motivo] = (acc[s.motivo] ?? 0) + 1; return acc;
      }, {}),
      creditos: {
        teto: maxCredits,
        estimativa_maxima: enrich.length,   // 1 por pessoa casada; orgs pobres somam por cima
        nota: "Estimativa do pior caso p/ PESSOAS (1 crédito por match). Empresa custa +1 por empresa " +
              "CASADA e só é chamada quando a organização vem sem indústria/descrição. Não há cobrança " +
              "por quem o Apollo não encontrar.",
      },
      amostra: enrich.slice(0, 3),
    });
  }

  // ===== 3) REUSO (custo zero) — resolve antes de qualquer chamada paga =====
  let aplicado = {
    targets_criados: 0, targets_atualizados: 0, people_criados: 0, people_atualizados: 0,
    leads_ligados: 0, reusados: 0, sem_match: 0, dnc_propagados: 0,
  };
  const erros: any[] = [];
  const somar = (r: any) => {
    if (!r) return;
    for (const k of Object.keys(aplicado)) (aplicado as any)[k] += Number(r[k] ?? 0);
    if (Array.isArray(r.erros) && r.erros.length) erros.push(...r.erros);
  };

  for (let i = 0; i < reuse.length; i += 50) {
    const rows = reuse.slice(i, i + 50).map((x: any) => ({ ...x, status: "reused" }));
    const { data, error } = await sb.rpc("ob_enrich_apply", { p_rows: rows, p_dry_run: false });
    if (error) erros.push({ etapa: "apply_reuse", erro: error.message }); else somar(data);
  }

  // ===== 4) APOLLO, em blocos de 10, em SÉRIE =====
  let creditosPessoas = 0, creditosEmpresas = 0, processados = 0;
  let parouPor: string | null = null;

  for (let i = 0; i < enrich.length; i += CHUNK) {
    const bloco = enrich.slice(i, i + CHUNK);

    if (Date.now() - t0 > RUN_BUDGET_MS) { parouPor = "tempo"; break; }
    if (creditosPessoas + creditosEmpresas + bloco.length > maxCredits) { parouPor = "teto_de_creditos"; break; }

    let matches: any[] = [];
    try {
      const resp = await apollo(APOLLO_PEOPLE, apiKey, {
        details: bloco.map(({ lead_id: _omit, ...det }: any) => det),
      });
      // O Apollo devolve `matches` na MESMA ORDEM do `details`, com null onde não casou.
      matches = Array.isArray(resp?.matches) ? resp.matches : [];
    } catch (e) {
      erros.push({ etapa: "people_bulk_match", bloco: i / CHUNK, erro: String(e) });
      continue;   // um bloco ruim não derruba o lote
    }

    const rows: any[] = [];
    const orgsPendentes = new Map<string, number[]>();   // domínio -> índices das rows

    for (let k = 0; k < bloco.length; k++) {
      const det = bloco[k];
      const m = matches[k] ?? null;
      if (!m) { rows.push({ lead_id: det.lead_id, status: "no_match" }); continue; }

      creditosPessoas += 1;
      const org = m.organization ?? null;
      const row: any = { lead_id: det.lead_id, status: "matched", person: m, organization: org };
      rows.push(row);

      const dom = dominioDe(org, det);
      if (dom && orgPobre(org)) {
        if (!orgsPendentes.has(dom)) orgsPendentes.set(dom, []);
        orgsPendentes.get(dom)!.push(rows.length - 1);
      }
    }

    // Enriquecimento de EMPRESA só p/ organização pobre, deduplicado por domínio, respeitando o teto.
    const dominios = [...orgsPendentes.keys()].slice(0, CHUNK);
    if (dominios.length && creditosPessoas + creditosEmpresas + dominios.length <= maxCredits) {
      try {
        const resp = await apollo(APOLLO_ORGS, apiKey, { domains: dominios });
        const orgs: any[] = resp?.organizations ?? [];
        for (const o of orgs) {
          if (!o) continue;
          creditosEmpresas += 1;   // 1 crédito por empresa CASADA (confirmado no contrato do Apollo)
          const dom = dominioDe(o, null);
          const alvos = dom ? (orgsPendentes.get(dom) ?? []) : [];
          for (const idx of alvos) {
            rows[idx].organization = { ...(rows[idx].organization ?? {}), ...o };
          }
        }
      } catch (e) {
        // falhar aqui NÃO invalida o match de pessoa — grava o que já temos
        erros.push({ etapa: "organizations_bulk_enrich", erro: String(e) });
      }
    }

    const { data, error } = await sb.rpc("ob_enrich_apply", { p_rows: rows, p_dry_run: false });
    if (error) erros.push({ etapa: "apply_matched", bloco: i / CHUNK, erro: error.message }); else somar(data);
    processados += bloco.length;
  }

  const restantes = Math.max(0, enrich.length - processados);
  return j({
    dry_run: false,
    total: cand?.total ?? 0,
    ignorados: skip.length,
    ...aplicado,
    creditos: { pessoas: creditosPessoas, empresas: creditosEmpresas,
                total: creditosPessoas + creditosEmpresas, teto: maxCredits },
    restantes,
    parou_por: parouPor,          // "tempo" | "teto_de_creditos" | null (terminou)
    reinvocar: restantes > 0,     // basta chamar de novo com o mesmo corpo: o que já foi não repete
    elapsed_ms: Date.now() - t0,
    erros,
  });
});
