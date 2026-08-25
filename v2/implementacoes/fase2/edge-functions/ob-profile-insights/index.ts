// ob-profile-insights — coletor + destilador (v2 LinkedIn). READ-ONLY no LinkedIn.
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
// nao existe para o modelo, e a regra que JA funciona ("sem post -> omite o fecho") assume.
// Default: somente posts do ANO VIGENTE. Override por chamada com body.posts_since (ISO date).
//
// Observabilidade (licao do projeto: catch vazio + fallback silencioso = diagnostico errado):
// posts_fetched / posts_dropped_stale / posts_error saem na resposta e no debug. Sem isso,
// "0 posts" seria ambiguo entre "nao posta", "so tem post velho" e "a API falhou".
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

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
  if (!identifier || !account) return j({ error: "sem identifier/account", identifier, account }, 400);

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
    postsError = e instanceof Error ? e.message : String(e);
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
    const { data: pr } = await sb.from("prompts").select("prompt").eq("id", "li-profile-digest-v1").maybeSingle();
    const { data: cfg } = await sb.from("prompt_configs").select("llm_model,temperature").eq("prompt_id", "li-profile-digest-v1").maybeSingle();
    const okey = Deno.env.get("OPENROUTER_API_KEY");
    if (!pr || !cfg) throw new Error("prompt/config li-profile-digest-v1 ausente");
    if (!okey) throw new Error("OPENROUTER_API_KEY ausente");
    const filled = String(pr.prompt ?? "").replaceAll("{dossier}", JSON.stringify(dossier)).replaceAll("{language}", language);
    const resp = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: { Authorization: `Bearer ${okey}`, "Content-Type": "application/json" },
      body: JSON.stringify({ model: cfg.llm_model, temperature: Number(cfg.temperature ?? 0.3), messages: [{ role: "user", content: filled }] }),
    });
    const raw = await resp.json().catch(() => null);
    const content = raw?.choices?.[0]?.message?.content ?? "";
    const parsed = parseLoose(content);
    if (parsed && typeof parsed === "object" && parsed.tone) digest = parsed;
    else throw new Error("destilador sem saída útil");
  } catch (e) {
    distillError = e instanceof Error ? e.message : String(e);
  }

  // v3 (24/08/2026): SEM POST ELEGIVEL -> o digest nao pode carregar narrativa de atividade.
  // Medido: mesmo com o filtro de recencia (v2), o destilador continuava produzindo
  // hooks/themes/recent_activity_summary a partir do headline, da cidade e do follower_count
  // ("414 followers indicating influence"). O modelo de copy entao inventava um fecho
  // ("I noticed your insights on Operations Management") mesmo instruido a omiti-lo - pedir
  // que ele inspecione digest.evidence e' sutil demais para um LLM pequeno.
  // Solucao: a decisao sai do modelo. Sem post, os campos que alimentam o fecho nao existem,
  // e has_recent_post da ao prompt um gate binario em vez de um julgamento.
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
