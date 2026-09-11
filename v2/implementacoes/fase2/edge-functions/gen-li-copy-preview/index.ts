// v3/Unipile — gen-li-copy-preview v1 (31/08/2026). BANCADA DE TESTE DE PROMPT. NAO ESCREVE NADA.
//
// Por que existe: testar a copy de um prompt novo exigia criar li_outbox e chamar gen-li-copy,
// que grava em li_outbox_steps + li_outbox e deixa a linha pronta para o unipile-push mandar.
// Testar prompt nao pode encostar na fila de envio.
//
// O que ela e': o MESMO caminho de geracao do gen-li-copy v29 (ramo ob_leads, action=message),
// copiado verbatim: mesmo personCtx, mesma substituicao de variaveis, mesma chamada ao
// OpenRouter com o llm_model e a temperature de prompt_configs, mesmo parseLoose, mesmo corte
// no char_limit. O que ela NAO faz: nenhum insert, update ou upsert em tabela nenhuma.
// Se o gen-li-copy mudar o caminho de geracao, esta funcao tem de ser atualizada junto.
//
// Fora de escopo de proposito: convite (action=invite), modo template, ramo people/li_campaigns,
// analise de perfil ({profile_insights} sai como {} e profile como null, que e' o que a
// Partner Network US usa hoje, com profile_analysis:false).
//
// POST, header x-li-secret == LI_PUSH_SECRET.
// body: { prompt_id, campaign_id?, lead_ids?[], limit?=10, offset?=0, language?="en-US",
//         temperature? (so para varrer temperatura; sem isso usa a de prompt_configs) }
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

// identico ao gen-li-copy v29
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

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const body = await req.json().catch(() => ({} as any));
  if (!body.prompt_id) return j({ error: "prompt_id obrigatorio" }, 400);
  if (!body.campaign_id && !Array.isArray(body.lead_ids)) return j({ error: "campaign_id ou lead_ids obrigatorio" }, 400);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  try {
    const { data: pr, error: prErr } = await sb.from("prompts").select("id,prompt").eq("id", body.prompt_id).maybeSingle();
    if (prErr) return j({ error: `falha lendo prompts: ${prErr.message}` }, 500);
    if (!pr) return j({ error: `prompt ${body.prompt_id} nao encontrado` }, 404);
    const { data: cfg, error: cfgErr } = await sb.from("prompt_configs").select("*").eq("prompt_id", body.prompt_id).maybeSingle();
    if (cfgErr) return j({ error: `falha lendo prompt_configs: ${cfgErr.message}` }, 500);
    if (!cfg) return j({ error: `config do prompt ${body.prompt_id} nao encontrada (prompt_configs)` }, 404);
    if (cfg.mode !== "ai") return j({ error: `prompt ${body.prompt_id} e' mode=${cfg.mode}; a bancada so testa mode=ai` }, 400);

    const okey = Deno.env.get("OPENROUTER_API_KEY");
    if (!okey) return j({ error: "OPENROUTER_API_KEY ausente" }, 500);

    const limit = Math.min(Number(body.limit ?? 10), 30);
    const offset = Number(body.offset ?? 0);

    // leitura dos leads. So select.
    let leads: any[] = [];
    if (Array.isArray(body.lead_ids) && body.lead_ids.length) {
      const { data, error } = await sb.from("ob_leads").select("*").in("id", body.lead_ids.slice(0, 30));
      if (error) return j({ error: `falha lendo ob_leads: ${error.message}` }, 500);
      leads = data ?? [];
    } else {
      const { data: enr, error: enrErr } = await sb.from("ob_enrollments").select("lead_id").eq("campaign_id", body.campaign_id).range(offset, offset + limit - 1);
      if (enrErr) return j({ error: `falha lendo ob_enrollments: ${enrErr.message}` }, 500);
      const ids = (enr ?? []).map((e: any) => e.lead_id).filter(Boolean);
      if (!ids.length) return j({ error: "nenhum lead encontrado para essa campanha/faixa" }, 404);
      const { data, error } = await sb.from("ob_leads").select("*").in("id", ids);
      if (error) return j({ error: `falha lendo ob_leads: ${error.message}` }, 500);
      leads = data ?? [];
    }
    if (!leads.length) return j({ error: "nenhum lead encontrado" }, 404);

    const language = body.language ?? "en-US";
    const charLimit = cfg.msg_char_limit ?? 500;
    const temperature = body.temperature != null ? Number(body.temperature) : (cfg.temperature ?? 0.7);

    // ── daqui para baixo, o caminho do gen-li-copy v29 (ramo ob_leads, action=message) ──
    const gerar = async (l: any) => {
      const flat: Record<string, unknown> = {
        first_name: l.first_name, last_name: l.last_name, email: l.email,
        company: l.company, title: l.title, linkedin_url: l.linkedin_url,
        ...(((l.variables as any) ?? {}) as Record<string, unknown>),
      };
      const company = l.company ? { name: l.company } : null;
      const personCtx = { ...flat, profile: null, company };
      const vagaCtx = { title: (flat as any).offer_job_title, company: company?.name, industry: undefined, description: undefined };
      const cvCtx = { candidate: (flat as any).offer_candidate_label, highlights: null, cv_url: (flat as any).offer_cv_url };

      const llmInput = String(pr.prompt ?? "")
        .replaceAll("{person}", JSON.stringify(personCtx))
        .replaceAll("{lead}", JSON.stringify(personCtx))
        .replaceAll("{vaga}", JSON.stringify(vagaCtx))
        .replaceAll("{cv}", JSON.stringify(cvCtx))
        .replaceAll("{company}", JSON.stringify(company ?? {}))
        .replaceAll("{profile_insights}", JSON.stringify({}))
        .replaceAll("{language}", language)
        .replaceAll("{note_limit}", String(cfg.note_char_limit))
        .replaceAll("{msg_limit}", String(cfg.msg_char_limit))
        .replaceAll("{char_limit}", String(charLimit));

      try {
        const resp = await fetch("https://openrouter.ai/api/v1/chat/completions", {
          method: "POST",
          headers: { Authorization: `Bearer ${okey}`, "Content-Type": "application/json" },
          body: JSON.stringify({ model: cfg.llm_model, temperature, messages: [{ role: "user", content: llmInput }] }),
        });
        const llmRaw = await resp.json().catch(() => null);
        const content = llmRaw?.choices?.[0]?.message?.content ?? "";
        const parsed: any = parseLoose(content);
        const raw = parsed.first_message ?? parsed.message ?? "";
        if (!raw) {
          return { lead_id: l.id, first_name: l.first_name, last_name: l.last_name, title: l.title, company: l.company,
                   ok: false, error: "LLM sem campo util", sample: String(content).slice(0, 200) };
        }
        const bodyText = String(raw).slice(0, charLimit);
        return { lead_id: l.id, first_name: l.first_name, last_name: l.last_name, title: l.title, company: l.company,
                 ok: true, body_text: bodyText, char_count: bodyText.length, truncated: String(raw).length > charLimit };
      } catch (e) {
        return { lead_id: l.id, first_name: l.first_name, last_name: l.last_name, title: l.title, company: l.company,
                 ok: false, error: String(e) };
      }
    };

    // lotes de 5 para nao estourar o rate limit do OpenRouter nem o tempo da edge
    const results: any[] = [];
    for (let i = 0; i < leads.length; i += 5) {
      results.push(...await Promise.all(leads.slice(i, i + 5).map(gerar)));
    }

    return j({
      ok: true, writes: "none",
      prompt_id: body.prompt_id, model: cfg.llm_model, temperature, char_limit: charLimit, language,
      count: results.length, generated: results.filter((r) => r.ok).length,
      results,
    });
  } catch (e) {
    return j({ error: String(e) }, 500);
  }
});
