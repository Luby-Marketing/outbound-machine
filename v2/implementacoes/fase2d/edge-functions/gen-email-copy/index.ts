// gen-email-copy — gera a copy (subject + body) de UM step de e-mail por IA e grava no email_outbox.
// Espelho do gen-li-copy, adaptado ao motor ob_* (enrollment-based). Entrada: { enrollment_id, step_id, lead_id }.
// Auth: x-ob-secret fail-closed (mesmo secret do email-push). Idempotente (só age em status='awaiting_copy').
// Contrato de saida: a FUNCAO forca JSON {subject, body} via system message → funciona mesmo p/ prompts sem
// instrucao de formato (o corpo do prompt e' pura intencao de copy). Contexto por lead: ob_leads (+ people/targets
// via people_id quando houver). Modelo/limites/temperature vem de prompt_configs. NAO envia — so gera a copy.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);

  const secret = Deno.env.get("OB_PUSH_SECRET");
  if (!secret) return j({ error: "copy desabilitada: configure OB_PUSH_SECRET" }, 403);
  if (req.headers.get("x-ob-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const body = await req.json().catch(() => null);
  if (!body?.enrollment_id || !body?.step_id) return j({ error: "missing fields" }, 400);
  const { enrollment_id, step_id } = body;

  // linha em geracao (a mais recente do par enrollment/step)
  const { data: outbox } = await sb.from("email_outbox").select("*")
    .eq("ob_enrollment_id", enrollment_id).eq("ob_step_id", step_id)
    .order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (!outbox) return j({ ok: true, note: "no_outbox_row" });
  // idempotencia: so gera enquanto awaiting_copy (ja gerou / ja enviou → no-op)
  if (outbox.status !== "awaiting_copy") return j({ ok: true, note: "already_generated", status: outbox.status });

  try {
    // step → prompt_id ; prompt (texto) ; config (modelo/limites)
    const { data: step } = await sb.from("ob_steps").select("content,type").eq("id", step_id).single();
    const version = String((step?.content as any)?.prompt_id ?? "").trim();
    if (!version) throw new Error("step sem content.prompt_id");
    const { data: pr } = await sb.from("prompts").select("id,prompt").eq("id", version).maybeSingle();
    if (!pr) return j({ error: `prompt ${version} nao encontrado` }, 404);
    const { data: cfg } = await sb.from("prompt_configs").select("*").eq("prompt_id", version).maybeSingle();
    if (!cfg) return j({ error: `config do prompt ${version} nao encontrada (prompt_configs)` }, 404);

    // lead (ob_leads) + people + empresa (contexto de copy)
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
    const subjectLimit = Number(cfg.note_char_limit ?? 120);   // subject ← note_char_limit
    const bodyLimit = Number(cfg.msg_char_limit ?? 1200);      // body    ← msg_char_limit
    const temperature = Number(cfg.temperature ?? 0.7);

    // placeholders (espelha o gen-li-copy): {person}/{lead}/{vaga}/{cv}/{company}/{language}/{subject_limit}/{body_limit}
    const leadCtx: Record<string, unknown> = {
      first_name: lead?.first_name, last_name: lead?.last_name, email: lead?.email,
      company: lead?.company ?? company?.name, title: lead?.title, ...((lead?.variables as any) ?? {}),
    };
    const personCtx = { ...leadCtx, profile: person, company };
    const vagaCtx = { title: person?.offer_job_title ?? leadCtx.title, company: leadCtx.company,
      industry: company?.industry, description: company?.description };
    const cvCtx = { candidate: person?.offer_candidate_label, cv_url: person?.offer_cv_url };

    const filled = String(pr.prompt ?? "")
      .replaceAll("{person}", JSON.stringify(personCtx))
      .replaceAll("{lead}", JSON.stringify(personCtx))
      .replaceAll("{vaga}", JSON.stringify(vagaCtx))
      .replaceAll("{cv}", JSON.stringify(cvCtx))
      .replaceAll("{company}", JSON.stringify(company ?? {}))
      .replaceAll("{language}", language)
      .replaceAll("{subject_limit}", String(subjectLimit))
      .replaceAll("{body_limit}", String(bodyLimit))
      .replaceAll("{char_limit}", String(bodyLimit));

    let subject = "", html = "";

    if (cfg.mode === "template") {
      // e-mail 100% template via prompt_configs (incomum; normalmente template mora em ob_email_templates)
      const fill = (t: string | null) => (t ?? "").replace(/\{(\w+)\}/g, (_m, k) => String((leadCtx as any)[k] ?? ""));
      subject = fill(cfg.template_note);
      html = fill(cfg.template_message);
    } else {
      const okey = Deno.env.get("OPENROUTER_API_KEY");
      if (!okey) return j({ error: "OPENROUTER_API_KEY ausente" }, 500);
      const sys = [
        `You write B2B cold outreach emails. Return ONLY strict JSON: {"subject": string, "body": string}.`,
        `Language: ${language}. Subject <= ${subjectLimit} chars, plain text, no emoji.`,
        `Body <= ${bodyLimit} chars; short paragraphs; plain text with line breaks OR simple HTML (<p>, <br>, <a>).`,
        `No markdown, no code fences. Personalize with the provided context. Then follow the instruction below.`,
      ].join(" ");
      const resp = await fetch("https://openrouter.ai/api/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${okey}`, "Content-Type": "application/json" },
        body: JSON.stringify({ model: cfg.llm_model, temperature,
          messages: [{ role: "system", content: sys }, { role: "user", content: filled }] }),
      });
      const raw = await resp.json().catch(() => null);
      const content = raw?.choices?.[0]?.message?.content ?? "";
      let parsed: any = {};
      try { parsed = JSON.parse(String(content).replace(/```json|```/g, "").trim()); } catch { parsed = {}; }
      subject = String(parsed.subject ?? "").trim();
      html = String(parsed.body ?? parsed.html ?? "").trim();
      // fallback leniente: sem JSON → usa o texto como corpo + subject sintetico da 1a frase
      if (!html && content) html = String(content).trim();
      if (!subject && html) {
        subject = html.replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().split(/(?<=[.!?])\s/)[0].slice(0, subjectLimit);
      }
      if (!html) {
        await sb.from("email_outbox").update({ error_message: "LLM sem corpo util", updated_at: new Date().toISOString() })
          .eq("id", outbox.id).eq("status", "awaiting_copy");
        return j({ error: "LLM sem saida util", sample: String(content).slice(0, 300) }, 422);
      }
    }

    subject = subject.slice(0, subjectLimit);
    html = html.slice(0, bodyLimit);

    // grava copy + proveniencia; awaiting_copy → queued (pronto p/ enviar). Guard no status = idempotente.
    const { data: upd } = await sb.from("email_outbox").update({
      subject_rendered: subject, body_rendered: html,
      prompt_version: version, status: "queued", error_message: null,
      updated_at: new Date().toISOString(),
    }).eq("id", outbox.id).eq("status", "awaiting_copy").select("id").maybeSingle();

    return j({ ok: true, generated: !!upd, version, mode: cfg.mode, subject, char_count: html.length });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    console.error("gen-email-copy error:", msg);
    // mantem awaiting_copy (o ob_tick faz o retry/backoff); so registra o erro
    await sb.from("email_outbox").update({ error_message: msg, updated_at: new Date().toISOString() })
      .eq("id", outbox.id).eq("status", "awaiting_copy");
    return j({ ok: false, error: msg }, 500);
  }
});
