// ob-ingest-leads — ingestão server-side de listas de leads (CSV).
//
// POR QUE EXISTE: o caminho antigo (o modelo gerando milhares de INSERT inline) estourava o
// "tamanho máximo da mensagem". Aqui o arquivo vai da máquina do usuário -> Storage -> esta
// função (parse/dedup/insert no SERVIDOR). O time não instala nada; auth pelo segredo já existente.
//
// ⚠️ SÓ CSV. XLSX/Excel é rejeitado no upload — o parser de planilha (SheetJS) carrega tudo na
// memória e estoura o limite do isolate (WORKER_RESOURCE_LIMIT) em arquivos grandes/largos.
// O time exporta a planilha como CSV (1 clique no Excel/Sheets). CSV é leve e escala.
//
// AÇÕES (POST, body JSON, header x-ob-secret == OB_PUSH_SECRET):
//   create-upload  {campaign_id, channels, batch_label, filename}
//                  -> cria job + signed upload URL do Storage. Cliente faz PUT do CSV cru na URL.
//   process        {job_id, dry_run=true}
//                  -> baixa, faz parse (CSV), valida + dedup-no-arquivo, sobe staging em lote,
//                     insere no ob_leads só o que não existe (RPC), e simula o enroll (RPC dry-run).
//                     status -> preview_ready. Devolve o resumo.
//   confirm        {job_id}
//                  -> enroll REAL (RPC dry_run=false). status -> done. (é aqui que pode começar a enviar)
//   cleanup        {job_id|storage_path} -> remove o arquivo cru do Storage.
//   status         {job_id} -> devolve a linha do job.
//
// Toda a lógica de CONJUNTO (dedup vs base, resolução do id set, matrícula) vive nas RPCs SQL —
// esta função só orquestra. Nada de dados em massa passa pelo modelo.

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { parse as parseCsv } from "jsr:@std/csv@1/parse";

const BUCKET = "lead-imports";
const MAX_ROWS = 60000; // teto por arquivo; acima disso, dividir em CSVs menores

const sb = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

// ── normalização de headers (espelha csv_to_ob_leads.py) ──
const HEADER_MAP: Record<string, string[]> = {
  first_name: ["first_name", "firstname", "first name", "nome", "primeiro_nome", "given_name"],
  last_name: ["last_name", "lastname", "last name", "sobrenome", "surname", "family_name"],
  email: ["email", "e-mail", "e_mail", "mail", "email_address"],
  linkedin_url: ["linkedin_url", "linkedin", "linkedin url", "linkedinurl", "linkedin_profile", "perfil_linkedin", "li_url", "profile_url"],
  company: ["company", "empresa", "company_name", "organization", "organização", "org"],
  title: ["title", "cargo", "job_title", "role", "position", "titulo", "título"],
};
const VAR_MAP: Record<string, string[]> = {
  domain: ["domain", "domínio", "dominio", "website", "web_site", "site", "company_domain", "url_empresa"],
};
const CANON: Record<string, string> = {};
for (const [canon, syns] of Object.entries(HEADER_MAP)) for (const s of syns) CANON[s] = canon;
const VAR_CANON: Record<string, string> = {};
for (const [canon, syns] of Object.entries(VAR_MAP)) for (const s of syns) VAR_CANON[s] = canon;
const CANON_COLS = new Set(Object.keys(HEADER_MAP));
const EMAIL_RE = /^[^@\s]+@[^@\s]+\.[^@\s]+$/;

function normHeader(h: string): string {
  const key = String(h ?? "").trim().toLowerCase();
  return CANON[key] ?? VAR_CANON[key] ?? key;
}
function normLinkedin(url: string): string {
  let u = String(url ?? "").trim();
  if (!u) return "";
  if (!u.toLowerCase().startsWith("http")) u = "https://" + u;
  u = u.split("?")[0].replace(/\/+$/, "");
  return u;
}
function validLinkedin(url: string): boolean {
  const low = url.toLowerCase();
  return low.includes("linkedin.com/in/") || low.includes("linkedin.com/company/") || low.includes("linkedin.com/sales/");
}

// ── parse do CSV cru -> matriz de strings (linha 0 = headers). SÓ CSV. ──
function parseFile(bytes: Uint8Array): string[][] {
  const text = new TextDecoder("utf-8").decode(bytes).replace(/^﻿/, "");
  return parseCsv(text) as string[][];
}

async function touch(jobId: string, patch: Record<string, unknown>) {
  await sb.from("ob_import_jobs").update({ ...patch, updated_at: new Date().toISOString() }).eq("id", jobId);
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  if ((req.headers.get("x-ob-secret") ?? "") !== (Deno.env.get("OB_PUSH_SECRET") ?? "___")) {
    return j({ error: "unauthorized" }, 401);
  }

  let body: any;
  try { body = await req.json(); } catch { return j({ error: "body JSON inválido" }, 400); }
  const action = String(body.action ?? "");

  try {
    // ────────────────────────────── create-upload ──────────────────────────────
    if (action === "create-upload") {
      const campaign_id = body.campaign_id ? String(body.campaign_id) : null;
      const channels = String(body.channels ?? "");
      const batch_label = String(body.batch_label ?? "").trim();
      const filename = String(body.filename ?? "leads.csv").trim();
      if (!["email", "linkedin", "both"].includes(channels)) return j({ error: "channels deve ser email|linkedin|both" }, 400);
      if (!batch_label) return j({ error: "batch_label obrigatório" }, 400);
      const ext = (filename.split(".").pop() ?? "").toLowerCase();
      if (!["csv", "txt"].includes(ext)) {
        return j({ error: `só aceitamos CSV. Seu arquivo (.${ext}) precisa ser exportado como CSV (Excel/Sheets: Salvar como / Baixar como → CSV) e enviado de novo.`, code: "not_csv" }, 400);
      }

      const { data: job, error: e1 } = await sb.from("ob_import_jobs")
        .insert({ campaign_id, channels, batch_label, filename, status: "awaiting_upload" })
        .select("id").single();
      if (e1 || !job) return j({ error: "falha ao criar job", detail: e1?.message }, 500);

      const safe = filename.replace(/[^a-zA-Z0-9._-]/g, "_");
      const storage_path = `imports/${job.id}/${safe}`;
      const { data: signed, error: e2 } = await sb.storage.from(BUCKET).createSignedUploadUrl(storage_path);
      if (e2 || !signed) return j({ error: "falha ao gerar upload URL", detail: e2?.message }, 500);
      await touch(job.id, { storage_path });

      return j({ job_id: job.id, upload_url: signed.signedUrl, token: signed.token, storage_path });
    }

    // ────────────────────────────── process ──────────────────────────────
    if (action === "process") {
      const jobId = String(body.job_id ?? "");
      const dryRun = body.dry_run !== false; // default true
      if (!jobId) return j({ error: "job_id obrigatório" }, 400);

      const { data: job } = await sb.from("ob_import_jobs").select("*").eq("id", jobId).maybeSingle();
      if (!job) return j({ error: "job não encontrado" }, 404);
      if (!job.storage_path) return j({ error: "job sem storage_path (upload não feito?)" }, 400);
      await touch(jobId, { status: "parsing", error: null });

      // baixa o arquivo cru
      const { data: blob, error: eDl } = await sb.storage.from(BUCKET).download(job.storage_path);
      if (eDl || !blob) { await touch(jobId, { status: "error", error: `download falhou: ${eDl?.message}` }); return j({ error: "download falhou", detail: eDl?.message }, 500); }
      const bytes = new Uint8Array(await blob.arrayBuffer());
      const ext = (job.filename?.split(".").pop() ?? "csv").toLowerCase();
      if (ext !== "csv" && ext !== "txt") {
        const msg = `só aceitamos CSV (recebido .${ext}). Exporte a planilha como CSV e suba de novo.`;
        await touch(jobId, { status: "error", error: msg });
        return j({ error: msg, code: "not_csv" }, 400);
      }

      let matrix: string[][];
      try { matrix = parseFile(bytes); }
      catch (e) { await touch(jobId, { status: "error", error: `parse falhou: ${String(e)}` }); return j({ error: "parse falhou", detail: String(e) }, 400); }

      if (!matrix.length) { await touch(jobId, { status: "error", error: "arquivo vazio" }); return j({ error: "arquivo vazio" }, 400); }
      const rawHeaders = matrix[0].map((h) => String(h ?? ""));
      const headers = rawHeaders.map(normHeader);
      const dataRows = matrix.slice(1).filter((r) => r.some((c) => String(c ?? "").trim() !== ""));
      if (dataRows.length > MAX_ROWS) {
        await touch(jobId, { status: "error", error: `arquivo com ${dataRows.length} linhas excede o limite de ${MAX_ROWS}. Divida em CSVs menores.` });
        return j({ error: `arquivo excede ${MAX_ROWS} linhas`, rows: dataRows.length }, 400);
      }

      const needEmail = job.channels === "email" || job.channels === "both";
      const needLi = job.channels === "linkedin" || job.channels === "both";
      // colunas extra viram variables da copy — mas CAPADAS: planilhas tipo Apollo têm 80+ colunas
      // e despejar tudo no jsonb incha ob_leads sem utilidade. Mantém no máx. 40 e trunca valores longos.
      const extraCols = headers.filter((h) => h && !CANON_COLS.has(h)).slice(0, 40);

      const seenEmail = new Set<string>(), seenLi = new Set<string>();
      const staging: any[] = [];
      const rejectedSample: any[] = [];
      let nValid = 0, nRejected = 0;

      for (let idx = 0; idx < dataRows.length; idx++) {
        const raw = dataRows[idx];
        const rec: Record<string, string> = {};
        for (let c = 0; c < headers.length; c++) rec[headers[c]] = String(raw[c] ?? "").trim();
        const email = rec["email"] ?? "";
        const emailNorm = email.toLowerCase();
        const li = normLinkedin(rec["linkedin_url"] ?? "");
        const liNorm = li.toLowerCase();

        const problems: string[] = [];
        if (needEmail) {
          if (!email) problems.push("sem email");
          else if (!EMAIL_RE.test(email)) problems.push("email inválido");
        }
        if (needLi) {
          if (!li) problems.push("sem linkedin_url");
          else if (!validLinkedin(li)) problems.push("linkedin_url inválido");
        }
        if (needEmail && emailNorm && seenEmail.has(emailNorm)) problems.push("email duplicado no arquivo");
        if (needLi && liNorm && seenLi.has(liNorm)) problems.push("linkedin duplicado no arquivo");

        const isValid = problems.length === 0;
        if (isValid) {
          if (emailNorm) seenEmail.add(emailNorm);
          if (liNorm) seenLi.add(liNorm);
          const variables: Record<string, string> = {};
          for (const k of extraCols) { const v = rec[k]; if (v) variables[k] = v.length > 500 ? v.slice(0, 500) : v; }
          variables["_src"] = job.batch_label;
          staging.push({
            job_id: jobId,
            first_name: rec["first_name"] || null,
            last_name: rec["last_name"] || null,
            email: email || null,
            email_norm: emailNorm || null,
            linkedin_url: li || null,
            li_norm: liNorm || null,
            company: rec["company"] || null,
            title: rec["title"] || null,
            variables,
            is_valid: true,
            reject_reason: null,
          });
          nValid++;
        } else {
          nRejected++;
          if (rejectedSample.length < 15) rejectedSample.push({ line: idx + 2, reason: problems.join("; "), key: email || li || "" });
        }
      }

      // limpa staging anterior (idempotente) e sobe em lote
      await sb.from("ob_import_staging").delete().eq("job_id", jobId);
      for (let i = 0; i < staging.length; i += 1000) {
        const chunk = staging.slice(i, i + 1000);
        const { error: eIns } = await sb.from("ob_import_staging").insert(chunk);
        if (eIns) { await touch(jobId, { status: "error", error: `staging falhou: ${eIns.message}` }); return j({ error: "staging falhou", detail: eIns.message }, 500); }
      }

      await touch(jobId, {
        status: "parsing",
        rows_total: dataRows.length, rows_valid: nValid, rows_rejected: nRejected,
        rejected_sample: rejectedSample,
      });

      // dedup + insert no ob_leads (só o que não existe)
      const { data: dedup, error: eD } = await sb.rpc("ob_import_dedup_insert", { p_job_id: jobId, p_batch_label: job.batch_label });
      if (eD) { await touch(jobId, { status: "error", error: `dedup_insert: ${eD.message}` }); return j({ error: "dedup_insert falhou", detail: eD.message }, 500); }

      // preview do enroll (dry-run) — se a campanha não tiver sequência ativa, a RPC lança; tratamos.
      let enrollPreview: any = null, enrollErr: string | null = null;
      if (job.campaign_id) {
        const { data: enr, error: eE } = await sb.rpc("ob_import_enroll", { p_job_id: jobId, p_campaign_id: job.campaign_id, p_dry_run: true });
        if (eE) enrollErr = eE.message; else enrollPreview = enr;
      }
      const lr = enrollPreview?.load_result ?? {};

      await touch(jobId, {
        status: "preview_ready",
        inserted_new: dedup?.inserted_new ?? 0,
        matched_existing: dedup?.matched_existing ?? 0,
        enroll_preview_new: lr?.enrolled ?? null,
        enroll_preview_skip: lr?.skipped ?? null,
        enroll_result: enrollPreview ?? (enrollErr ? { error: enrollErr } : null),
      });

      const { data: fresh } = await sb.from("ob_import_jobs").select("*").eq("id", jobId).maybeSingle();
      return j({ ok: true, dry_run: dryRun, job: fresh, enroll_error: enrollErr });
    }

    // ────────────────────────────── confirm ──────────────────────────────
    if (action === "confirm") {
      const jobId = String(body.job_id ?? "");
      if (!jobId) return j({ error: "job_id obrigatório" }, 400);
      const { data: job } = await sb.from("ob_import_jobs").select("*").eq("id", jobId).maybeSingle();
      if (!job) return j({ error: "job não encontrado" }, 404);
      if (!job.campaign_id) return j({ error: "job sem campaign_id — nada a matricular" }, 400);
      await touch(jobId, { status: "enrolling", error: null });

      const { data: enr, error: eE } = await sb.rpc("ob_import_enroll", { p_job_id: jobId, p_campaign_id: job.campaign_id, p_dry_run: false });
      if (eE) { await touch(jobId, { status: "error", error: `enroll: ${eE.message}` }); return j({ error: "enroll falhou", detail: eE.message }, 500); }
      const lr = enr?.load_result ?? {};
      await touch(jobId, { status: "done", enrolled: lr?.enrolled ?? 0, enroll_result: enr });

      // privacidade: os dados já estão em ob_leads/staging -> remove o arquivo cru (PII) do Storage (best-effort)
      try { if (job.storage_path) await sb.storage.from(BUCKET).remove([job.storage_path]); } catch (_e) { /* best-effort */ }

      const { data: fresh } = await sb.from("ob_import_jobs").select("*").eq("id", jobId).maybeSingle();
      return j({ ok: true, job: fresh });
    }

    // ────────────────────────────── cleanup (remove o arquivo cru do Storage) ──────────────────────────────
    if (action === "cleanup") {
      let path = body.storage_path ? String(body.storage_path) : "";
      const jobId = body.job_id ? String(body.job_id) : "";
      if (!path && jobId) {
        const { data: job } = await sb.from("ob_import_jobs").select("storage_path").eq("id", jobId).maybeSingle();
        path = job?.storage_path ?? "";
      }
      if (!path) return j({ error: "informe job_id ou storage_path" }, 400);
      const { error } = await sb.storage.from(BUCKET).remove([path]);
      if (error) return j({ error: "remove falhou", detail: error.message }, 500);
      return j({ ok: true, removed: path });
    }

    // ────────────────────────────── status ──────────────────────────────
    if (action === "status") {
      const jobId = String(body.job_id ?? "");
      const { data: job } = await sb.from("ob_import_jobs").select("*").eq("id", jobId).maybeSingle();
      return j({ job });
    }

    return j({ error: `ação desconhecida: ${action}` }, 400);
  } catch (e) {
    return j({ error: "erro inesperado", detail: String(e) }, 500);
  }
});
