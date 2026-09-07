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
// v11 (Talent offer / Fase 2A): {cv} ganha `highlights` = offer_candidates.cv_notes (ANONIMIZADO — so os
//   highlights, nunca o nome real). Sem isso o {cv} tinha so o rotulo e o modelo preenchia o perfil do
//   candidato com o stack da EMPRESA (ma-atribuicao, medida num teste E2E: um QA de Python/JS descrito como
//   dev .NET porque a empresa precisava de .NET). ADITIVO/BACKWARD-COMPAT: so busca quando o lead tem
//   candidato de oferta (offer_candidate_id ou offer_cv_url); nas demais campanhas ambos sao null ->
//   highlights null -> {cv} identico ao de antes.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

// Rede de seguranca da assinatura (fix 2): corta placeholders no FIM do corpo.
const SIG_PLACEHOLDER =
  /(?:\s|<br\s*\/?>|<p[^>]*>|<div[^>]*>)*(?:\[[^\]\n]{0,60}\](?:\s|<br\s*\/?>|<\/?p[^>]*>|<\/?div[^>]*>)*){1,6}$/i;

// Fecha o que ficou aberto (corte acima ou slice do limite que caia no meio de uma tag).
function rebalance(s: string): string {
  let out = s.replace(/<[^>]*$/, "").trim();
  for (const tag of ["div", "p"]) {
    const open = (out.match(new RegExp(`<${tag}\\b[^>]*>`, "gi")) || []).length;
    const close = (out.match(new RegExp(`</\\s*${tag}\\s*>`, "gi")) || []).length;
    if (open > close) out += `</${tag}>`.repeat(open - close);
  }
  return out;
}

// v10 — "tem cara de JSON do nosso contrato": abre com `{` e declara subject/body/html.
function looksLikeContractJson(s: string): boolean {
  return /^\s*\{/.test(s) && /"(?:subject|body|html)"\s*:/.test(s);
}

// v10 — desfaz os escapes de string JSON num trecho recuperado a mao.
function unescapeJsonString(s: string): string {
  return s
    .replace(/\\n/g, "\n").replace(/\\r/g, "\r").replace(/\\t/g, "\t")
    .replace(/\\"/g, '"').replace(/\\\//g, "/").replace(/\\\\/g, "\\");
}

// v10 — extracao tolerante de {subject, body} quando o JSON.parse estrito falha.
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

    // Contrato de contexto (fix 3): precedencia CSV -> enriquecido, em chaves ESCALARES de nome proprio.
    const companyName = lead?.company ?? company?.name ?? null;
    const leadTitle = lead?.title ?? person?.role ?? null; // people.role = CARGO (nao existe people.title)

    const leadCtx: Record<string, unknown> = {
      ...((lead?.variables as any) ?? {}),
      first_name: lead?.first_name, last_name: lead?.last_name, email: lead?.email,
      company_name: companyName, title: leadTitle,
    };
    const personCtx = { ...leadCtx, profile: person, company_profile: company };
    const vagaCtx = { title: person?.offer_job_title ?? leadTitle, company_name: companyName,
      industry: company?.industry, description: company?.description };

    // v11: highlights ANONIMIZADOS do candidato (offer_candidates.cv_notes). So os highlights — NUNCA o
    // nome real. Aditivo: so busca quando ha candidato de oferta; senao highlights=null (== comportamento v10).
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
      const okey = Deno.env.get("OPENROUTER_API_KEY");
      if (!okey) return j({ error: "OPENROUTER_API_KEY ausente" }, 500);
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
      const resp = await fetch("https://openrouter.ai/api/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${okey}`, "Content-Type": "application/json" },
        body: JSON.stringify({ model: cfg.llm_model, temperature,
          messages: [{ role: "system", content: sys }, { role: "user", content: filled }] }),
      });
      const raw = await resp.json().catch(() => null);
      const content = raw?.choices?.[0]?.message?.content ?? "";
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
        await sb.from("email_outbox").update({ error_message: motivo, updated_at: new Date().toISOString() })
          .eq("id", outbox.id).eq("status", "awaiting_copy");
        return j({ ok: false, error: motivo, sample: cleaned.slice(0, 300) }, 422);
      }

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
