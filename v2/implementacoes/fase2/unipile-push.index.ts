// v3/Unipile — unipile-push (step-aware): lookup / invite / message / withdraw por PASSO.
// v22 (11/08): CLASSIFICA erro de envio em transiente x permanente (backstop de 6 do ob_tick nao mata lead em throttle).
// v23 (12/08): + no_connection_with_recipient / not_first_degree -> PERMANENTE (mensagem p/ nao-conexao / 2o grau nunca vai; falha rapido).
// v24 (09/09): acoes react / unreact do subsistema de engajamento (ob_eng_*, tarefa 3.0).
//   - react   -> POST {DSN}/api/v1/posts/reaction  {account_id, post_id, reaction_type}
//   - unreact -> ver REACAO: CONTRATO abaixo (rota inexistente; hoje so recusa).
//   - A escrita do ledger e ATOMICA, pela RPC ob_eng_record_action (ledger + contador +
//     evento append-only na mesma transacao). Nunca gravar ob_eng_actions direto daqui:
//     pelo PostgREST cada tabela e um HTTP separado, e uma linha perdida = curtida viva
//     no LinkedIn sem como desfazer.
//   - Invite/message/withdraw/lookup ficaram INTOCADOS.
// v25 (09/09): correcoes do review da 3.0 - guardas que falhavam ABERTAS:
//   - undo nunca mais devolve ok:true sem confirmacao do provedor (dizia "desfeito" com a
//     curtida viva); variante v2-shared removida (so sabia produzir 401);
//   - RF-06 deixou de ser fail-open quando assigned_account_id e nulo (janela do RF-12);
//   - react passa a respeitar ob_eng_routines.status / ob_eng_targets.status (parada de
//     emergencia: o pg_net drena DEPOIS do cron, esta edge e o ultimo ponto de corte);
//   - reactionNoop nao trata mais 401/403 cru como "conta indisponivel" (mascarava chave
//     da edge expirada como problema por lead);
//   - console.error quando o ledger falha depois do provedor aceitar (reacao orfa);
//   - AbortSignal.timeout nos fetches novos.
// v26 (09/09): unreact vira RECUSA SECA — o RF-11 saiu do escopo do v1.
//   O teste real (3.6b) provou que esta instancia nao tem rota de remocao: 11 formas,
//   todas 404 de rota inexistente. A varredura de variantes ficou entao sendo puro
//   trafego inutil contra a Unipile a partir de uma conta VIVA de outbound - varios 404
//   por tentativa, zero chance de sucesso. Agora devolve 501 sem tocar no provedor.
//   NAO grava 'failed' no ledger: recusa de escopo nao e falha de reacao, e poluiria a
//   taxa de erro do alerta eng_error (tarefa 8.0), que le ob_eng_events.
//   Se um dia a rota existir (migracao p/ v2 ou a Unipile habilitar aqui), a variante
//   v1 esta preservada no git e o vocabulario da v2 continua em v2Reaction().
// v27 (11/11): dois laços infinitos silenciosos (Talent Pool US, 81 + 11 travados):
//   - invite: step 'sent' com li_outbox.connection_sent_at NULO respondia already_invited
//     sem sincronizar; o ob_tick via "nao enviado" e chamava de novo PARA SEMPRE (e o
//     convite nunca expirava, pq o 30d conta de connection_sent_at). Agora a ficha e
//     sincronizada a partir do step (sent_at + unipile_invite_id) antes de responder.
//   - lookup: resposta !ok (ex.: 422 perfil inacessivel) nao contava tentativa e gravava
//     o corpo do ERRO em prompt_inputs.person. Agora so grava em sucesso e, em falha,
//     aplica applyFailurePolicy -> attempts sobe e o backstop de 6 do ob_tick encerra.
// v28 (21/12): 422 errors/invalid_recipient ("Recipient cannot be reached": id invalido ou perfil
//   bloqueado) e do LEAD, nao da conta nem do envio. O classifyLiError dava `unknown` e o lead so
//   saia pelo backstop de 6 do ob_tick, como li_max_attempts: 6 lookups seguidos em ~20 min
//   (conta Y8rp..., 16/12 e 18/12), e no convite/mensagem cada nova tentativa reservaria outra ficha
//   do balde da conta (ob_li_reserve_action). Agora, em lookup, invite e message/inmail:
//   - 1a ocorrencia: caminho de hoje (attempts+1, nova tentativa no proximo ciclo), com a MARCA
//     `<acao> 422 [invalid_recipient]` no error_reason da ficha;
//   - 2a SEGUIDA (a ficha ja termina com a marca): encerra - li_outbox attempts=6 e a matricula vai
//     a `error` com `li_<acao>_422_profile_unreachable` (o valor do lookup ja existia, gravado a mao
//     na limpeza da Talent Pool de 11/11). Ver endUnreachableLead.
//   - um SUCESSO entre as duas apaga a marca (clearLeadMark); outro erro a sobrescreve. Em ambos a
//     contagem volta a zero. Por que a 2a e nao a 1a: 1 dos 26 lookups 422 desde a v27 resolveu no
//     ciclo seguinte (Talent Pool, 24/11), com type desconhecido (#189).
//   - diagnostico: o `[unknown]` passa a levar o type da Unipile (`[unknown:errors/xyz]`, so
//     [a-z0-9_/.-], ate 60) - foi a falta dele que deixou o caso de 24/11 sem resposta.
//   O classifyLiError ficou INTOCADO (copia identica na ob-li-engage e na ob-eng-scan-posts, #125):
//   a regra mora no classifyLeadFailure, copia byte a byte do da ob-li-engage (#188).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// =============================================================================
// REACAO: CONTRATO DO PROVEDOR (conferido na doc em 09/09/2026 — NAO reescrever
// de memoria: a techspec errou os tres pontos abaixo)
//
// 1) ADICIONAR (v1, documentado):
//      POST {DSN}/api/v1/posts/reaction   body {account_id, post_id, reaction_type}
//    O reaction_type da v1 e o valor NU: like|celebrate|support|love|insightful|funny.
//    O prefixo linkedin_* e vocabulario da v2 — e la a doc grafa "linkedin_insighful"
//    (sem o T). Nosso banco guarda linkedin_* (CHECK da tarefa 2.0), entao este
//    arquivo TRADUZ nos dois sentidos. Nao "corrija" o typo da v2: e o valor real.
//
// 2) REMOVER: NAO EXISTE nesta instancia. PROVADO em 09/09/2026 (tarefa 3.6b) contra um
//    post que comprovadamente tinha a nossa curtida - 11 formas testadas:
//      DELETE {DSN}/api/v1/posts/{urn|id_curto}/reactions   -> 404 "Cannot DELETE ..."
//      DELETE {DSN}/api/v1/posts/reaction (body e query)    -> 404
//      DELETE {DSN}/api/v2/... e {DSN}/v2/...               -> 404
//    Esse 404 e do ROTEADOR (rota ausente), nao "reacao nao encontrada". A rota so existe
//    no host compartilhado, e la a chave da instancia dedicada nao autentica:
//      DELETE https://api.unipile.com/v2/{account_id}/posts/{post_id}/reactions -> 401.
//    E o POST de reacao NAO e toggle: sem reaction_type devolve 201 ReactionAdded (a
//    curtida continua) e com none/""/null devolve 400.
//    => O RF-11 saiu do escopo do v1. NAO reintroduza a varredura de variantes: eram
//    varios 404 por tentativa contra a Unipile, a partir de uma conta viva de outbound.
//
// 3) post_id TEM DE SER O social_id ("urn:li:activity:123..."), nunca o id curto.
//    A doc e explicita: o LinkedIn tem varios ids para o mesmo post e so o social_id
//    e confiavel em interacao. Se a 4.0 gravar o id curto, o dedup racha e o MESMO post
//    e curtido 2x - e, sem rota de remocao, nao ha como corrigir.
// =============================================================================
const REACTIONS = new Set([
  "linkedin_like", "linkedin_celebrate", "linkedin_support",
  "linkedin_love", "linkedin_insightful", "linkedin_funny",
]);
const v1Reaction = (t: string) => t.replace(/^linkedin_/, "");
// Sem uso enquanto o motor fala v1. Guardado de proposito: o "insighful" sem T e o valor
// REAL da v2 (nao e typo nosso) e essa e a unica anotacao disso no codigo. Vai ser preciso
// no dia de uma migracao para a v2 — que e justamente o que destravaria o RF-11.
const v2Reaction = (t: string) => (t === "linkedin_insightful" ? "linkedin_insighful" : t);

function dsnRoot(): string {
  let d = (Deno.env.get("UNIPILE_DSN") ?? "").trim().replace(/\/+$/, "");
  if (d && !/^https?:\/\//i.test(d)) d = "https://" + d;
  return d;
}
function apiBase(): string {
  return dsnRoot() + "/api/v1";
}
function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}
function identFromUrl(url?: string | null): string | null {
  if (!url) return null;
  const m = String(url).match(/\/in\/([^/?#]+)/i);
  return m ? decodeURIComponent(m[1]) : null;
}
// v22/v23: classifica o erro de envio do LinkedIn. data.type vem como "errors/<tipo>".
function classifyLiError(status: number, data: any): "transient" | "permanent" | "unknown" {
  const type = String(data?.type ?? "").toLowerCase();
  if (type.includes("cannot_invite_attendee") || type.includes("already_invited")
      || type.includes("no_connection") || type.includes("not_first_degree")) return "permanent";
  if (type.includes("cannot_resend_yet") || type.includes("disconnected")
      || status === 429 || status >= 500) return "transient";
  return "unknown";
}
// v28: o DESTINATARIO nao e alcancavel (id invalido ou perfil bloqueado). E do LEAD: tentar de novo
// da o mesmo 422. Copia BYTE A BYTE do classifyLeadFailure da ob-li-engage (#188) - o harness
// unipile-push.unit.test.mjs compara as duas. So o 422 com esse type exato, nada mais.
function classifyLeadFailure(status: number, data: any): string | null {
  const type = String(data?.type ?? "").toLowerCase();
  if (status === 422 && type === "errors/invalid_recipient") return "invalid_recipient";
  return null;
}
// v28: o rotulo do `[unknown]` leva o type da Unipile, para o proximo 422 desconhecido nao ficar sem
// diagnostico. E um codigo do provedor ("errors/<tipo>"), nao dado do lead; mesmo assim so passa
// [a-z0-9_/.-] e no maximo 60 caracteres. Sem type, fica `unknown` como antes.
function unknownLabel(data: any): string {
  const type = String(data?.type ?? "").toLowerCase().replace(/[^a-z0-9_/.-]/g, "").slice(0, 60);
  return type ? `unknown:${type}` : "unknown";
}
// v24: RF-15 — "sem acao nao e erro". Estas situacoes sao no-op REGISTRADO: entram no
// ledger/evento e devolvem 200, para o ob_eng_tick nao contar falha nem parar a rotina.
function reactionNoop(status: number, data: any): string | null {
  const s = (String(data?.type ?? "") + " " +
             String(data?.message ?? data?.detail ?? data?.title ?? "")).toLowerCase();
  if (s.includes("already_reacted") || s.includes("already reacted")) return "already_reacted";
  // So e no-op por lead o que o PROVEDOR identifica como problema DAQUELA CONTA.
  // 401/403 cru NAO entra aqui: seria a chave UNIPILE_API_KEY da edge errada/rotacionada,
  // que e erro de configuracao GLOBAL e tem de gritar. Tratar como "conta indisponivel"
  // marcaria lead por lead e mandaria alguem reconectar contas que estao sadias - a
  // licao dos dois bugs do poller IMAP registrada no CLAUDE.md.
  if (s.includes("disconnected") || s.includes("credentials_expired")
      || s.includes("unauthorized_account") || s.includes("account_mismatch")) {
    return "account_unavailable";
  }
  if (status === 404 || s.includes("not_found")) return "post_not_found";
  return null;
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);
  const B = apiBase();
  const H: Record<string, string> = { "X-API-KEY": key, accept: "application/json" };

  const body = await req.json().catch(() => ({} as any));
  const action = body.action as string | undefined;

  if (action === "invite" || action === "message" || action === "withdraw"
      || action === "react" || action === "unreact") {
    const secret = Deno.env.get("LI_PUSH_SECRET");
    if (!secret) return j({ error: "envios desabilitados: configure LI_PUSH_SECRET" }, 403);
    if (req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);
  }

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  let row: any = null;
  if (body.outbox_id) {
    const { data } = await sb.from("li_outbox").select("*").eq("id", body.outbox_id).maybeSingle();
    if (!data) return j({ error: "outbox_id nao encontrado" }, 404);
    row = data;
  }
  const accountId = body.account_id ?? row?.unipile_account_id;
  if (!accountId) return j({ error: "sem account_id" }, 400);
  const stepNo = Number(body.step_no ?? row?.current_step ?? 1);

  // v28 (review m1): o encerramento por lead inalcancavel ja gravou o seu enrollment_error, com o
  // motivo; o generico do logOb seria o segundo evento do mesmo fato.
  let leadEndLogged = false;
  async function logOb(act: string, ok: boolean, extId: string | null): Promise<void> {
    if (!body.ob_enrollment_id || leadEndLogged) return;
    try {
      const { data: enr } = await sb.from("ob_enrollments").select("campaign_id, lead_id").eq("id", body.ob_enrollment_id).maybeSingle();
      const map: Record<string, string> = { lookup: "li_lookup_done", invite: "li_invite_sent", message: "li_message_sent", withdraw: "li_invite_withdrawn" };
      await sb.from("ob_activities").insert({
        enrollment_id: body.ob_enrollment_id,
        lead_id: body.lead_id ?? enr?.lead_id ?? null,
        campaign_id: enr?.campaign_id ?? null,
        step_id: body.ob_step_id ?? null,
        channel: "linkedin",
        event_type: ok ? (map[act] ?? `li_${act}_done`) : (act === "withdraw" ? "li_withdraw_failed" : "enrollment_error"),
        external_id: extId,
        payload: { action: act, ok, account: accountId },
      });
    } catch (e) { console.error("logOb:", String(e)); }
  }

  // v24: escrita ATOMICA do resultado de engajamento (ledger + contador + evento).
  // supabase-js NAO lanca excecao em erro do PostgREST — devolve {data:null,error}.
  // Um erro aqui e grave (e a linha que permite desfazer a curtida), entao ele sobe.
  async function recordEng(outcome: string, extra: Record<string, unknown> = {}): Promise<any> {
    const { data, error } = await sb.rpc("ob_eng_record_action", {
      p_routine_id:    body.routine_id,
      p_target_id:     body.target_id,
      p_lead_id:       body.lead_id,
      p_account_id:    accountId,
      p_post_id:       body.post_id,
      p_outcome:       outcome,
      p_reaction_type: body.reaction_type ?? "linkedin_like",
      p_post_url:      body.post_url ?? null,
      p_post_summary:  body.post_summary ?? null,
      ...extra,
    });
    if (error) {
      // ULTIMO RASTRO POSSIVEL. Em react o `row` e sempre null, entao o catch global
      // nao grava em lugar nenhum: sem este log, uma reacao JA ACEITA pelo LinkedIn
      // cujo ledger falhou fica invisivel - curtida publica e permanente que nao entra
      // na lista de remocao manual (RF-14). Este console.error e a unica chance de
      // alguem descobrir que ela existe.
      console.error("ob_eng_record_action FALHOU:", JSON.stringify({
        outcome, routine_id: body.routine_id, target_id: body.target_id,
        lead_id: body.lead_id, account_id: accountId, post_id: body.post_id,
        reaction_type: body.reaction_type ?? "linkedin_like", error: error.message,
      }));
      throw new Error(`ob_eng_record_action(${outcome}): ${error.message}`);
    }
    return data;
  }

  async function getStep(): Promise<any> {
    if (!row) return null;
    const { data } = await sb.from("li_outbox_steps").select("*").eq("outbox_id", row.id).eq("step_no", stepNo).maybeSingle();
    return data ?? null;
  }

  // v28: um sucesso do provedor apaga a marca do 1o invalid_recipient: a regra e "2 SEGUIDOS".
  // So mexe no error_reason quando ele e a marca - os outros motivos ficam como sempre ficaram.
  const clearLeadMark = (): Record<string, null> =>
    (String(row?.error_reason ?? "").endsWith("[invalid_recipient]") ? { error_reason: null } : {});

  // v28: lead inalcancavel na 2a resposta seguida (classifyLeadFailure) -> encerra, sem esperar o
  // backstop de 6. Duas travas independentes, nesta ordem:
  //   1) a ficha: attempts=6 e error_reason proprio. Se o passo 2 falhar, o backstop do ob_tick
  //      encerra no proximo ciclo (como li_max_attempts) SEM chamar a Unipile de novo.
  //   2) a matricula: `error` com motivo proprio, so se ainda estiver active/waiting - quem ja saiu
  //      (respondeu, pausou, foi bloqueada) nao e sobrescrito - e um enrollment_error com o motivo.
  //      O lookup do ob_tick nao manda ob_enrollment_id no corpo: a matricula vem da ficha.
  // supabase-js NAO lanca em erro do PostgREST: cada passo confere `error` e loga so ids.
  async function endUnreachableLead(kind: string, status: number, data: any, motive: string): Promise<void> {
    const { error: loErr } = await sb.from("li_outbox")
      .update({ error_reason: `${kind} ${status} [${motive}]`, attempts: 6, locked_at: null }).eq("id", row.id);
    if (loErr) console.error(`unipile-push ${kind} ${motive}: li_outbox nao atualizada (outbox=${row.id}): ${loErr.message}`);
    const enrId = body.ob_enrollment_id ?? row.ob_enrollment_id ?? null;
    if (!enrId) return;
    const reason = `li_${kind}_422_profile_unreachable`;
    const { data: ended, error: enErr } = await sb.from("ob_enrollments")
      .update({ status: "error", error_at: new Date().toISOString(), error_reason: reason, next_run_at: null })
      .eq("id", enrId).in("status", ["active", "waiting"])
      .select("id, lead_id, campaign_id, current_step_id");
    if (enErr) {
      console.error(`unipile-push ${kind} ${motive}: matricula nao encerrada (enrollment=${enrId}); o backstop do ob_tick encerra: ${enErr.message}`);
      return;
    }
    const e = Array.isArray(ended) ? ended[0] : null;
    if (!e) return;
    const { error: actErr } = await sb.from("ob_activities").insert({
      enrollment_id: e.id, lead_id: e.lead_id ?? null, campaign_id: e.campaign_id ?? null,
      step_id: body.ob_step_id ?? e.current_step_id ?? null, channel: "linkedin",
      event_type: "enrollment_error",
      payload: { action: kind, ok: false, account: accountId, motivo: reason, http: status, type: String(data?.type ?? "") },
    });
    if (actErr) console.error(`unipile-push ${kind} ${motive}: atividade nao gravada (enrollment=${enrId}): ${actErr.message}`);
    else leadEndLogged = true;
  }

  async function applyFailurePolicy(kind: string, status: number, data: any): Promise<string> {
    const leadFailure = classifyLeadFailure(status, data);
    // 2a SEGUIDA: a ficha ainda tem a marca da 1a (um sucesso a apaga; outro erro a sobrescreve).
    if (leadFailure && String(row.error_reason ?? "").endsWith(`[${leadFailure}]`)) {
      await endUnreachableLead(kind, status, data, leadFailure);
      return leadFailure;
    }
    const cls = classifyLiError(status, data);
    // 1a ocorrencia: caminho de hoje (cls = unknown -> attempts+1), mas com a marca no rotulo.
    const label = leadFailure ?? (cls === "unknown" ? unknownLabel(data) : cls);
    const newAttempts = cls === "permanent" ? 6 : (row.attempts ?? 0) + 1;
    await sb.from("li_outbox").update({ error_reason: `${kind} ${status} [${label}]`, attempts: newAttempts, locked_at: null }).eq("id", row.id);
    if (cls === "transient" && body.ob_enrollment_id) {
      await sb.from("ob_enrollments").update({ next_run_at: new Date(Date.now() + 2 * 3600 * 1000).toISOString() }).eq("id", body.ob_enrollment_id);
    }
    return cls;
  }

  try {
    if (action === "lookup") {
      const identifier = body.identifier ?? row?.provider_id ?? row?.public_identifier ?? identFromUrl(row?.linkedin_url) ?? identFromUrl(body.linkedin_url);
      if (!identifier) return j({ error: "sem identifier p/ lookup" }, 400);
      const r = await fetch(`${B}/users/${encodeURIComponent(identifier)}?account_id=${encodeURIComponent(accountId)}&notify=false`, { headers: H });
      const data: any = await r.json().catch(() => null);
      if (row && r.ok && data) {
        await sb.from("li_outbox").update({
          provider_id: data.provider_id ?? row.provider_id,
          public_identifier: data.public_identifier ?? row.public_identifier,
          network_distance: data.network_distance ?? row.network_distance,
          prompt_inputs: { ...((row.prompt_inputs as any) ?? {}), person: data },
          locked_at: null, ...clearLeadMark(),
        }).eq("id", row.id);
      } else if (row && !r.ok) {
        // v27: falha de lookup conta tentativa (antes: laco infinito, attempts sempre 0).
        await applyFailurePolicy("lookup", r.status, data);
      }
      await logOb("lookup", r.ok, data?.provider_id ?? null);
      return j({ ok: r.ok, status: r.status, provider_id: data?.provider_id, network_distance: data?.network_distance, public_identifier: data?.public_identifier });
    }

    if (action === "invite") {
      const step = await getStep();
      if (step?.status === "sent" || row?.connection_sent_at) {
        // v27: step 'sent' mas ficha sem connection_sent_at -> sincroniza a ficha a partir do
        // step. Sem isto o ob_tick reenvia para sempre e o convite nunca expira (30d).
        if (row && !row.connection_sent_at && step?.status === "sent" && step?.sent_at) {
          await sb.from("li_outbox").update({
            status: "li_running", connection_sent_at: step.sent_at,
            unipile_invite_id: row.unipile_invite_id ?? step.unipile_invite_id ?? null,
            locked_at: null, updated_at: new Date().toISOString(),
          }).eq("id", row.id);
          return j({ ok: true, skipped: "already_invited", synced: true });
        }
        return j({ ok: true, skipped: "already_invited" });
      }
      const providerId = body.provider_id ?? row?.provider_id;
      const note = body.note ?? step?.body_text ?? row?.connection_note ?? "";
      if (!providerId) return j({ error: "sem provider_id p/ convite" }, 400);
      const r = await fetch(`${B}/users/invite`, { method: "POST", headers: { ...H, "Content-Type": "application/json" }, body: JSON.stringify({ account_id: accountId, provider_id: providerId, message: (note && note.length ? note : undefined) }) });
      const data: any = await r.json().catch(() => null);
      const nowIso = new Date().toISOString();
      if (row) {
        if (r.ok) {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: "invite", status: "sent", sent_at: nowIso, unipile_invite_id: data?.invitation_id ?? null, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await sb.from("li_outbox").update({ status: "li_running", connection_sent_at: nowIso, unipile_invite_id: data?.invitation_id ?? null, provider_id: providerId, current_step: stepNo + 1, locked_at: null, updated_at: nowIso, ...clearLeadMark() }).eq("id", row.id);
          try {
            await sb.rpc("ingest_outbound_event", { event: {
              provider: "unipile", channel: "linkedin",
              event_type: "linkedin_invite_sent", raw_event_type: "invite_sent",
              event_ts: nowIso,
              provider_event_id: data?.invitation_id ?? null,
              provider_message_id: data?.invitation_id ?? null,
              campaign: null, contact_email: "",
              linkedin_url: row.linkedin_url ?? null,
              email_from: null, email_to: null, subject: null,
              payload: { source: "unipile-push", event: "invite_sent", account_id: accountId, provider_id: providerId, invitation_id: data?.invitation_id ?? null, outbox_id: row.id },
              dedupe_key: "unipile:invite_sent:" + (data?.invitation_id ?? (accountId + ":" + providerId)),
            }});
          } catch (e) { console.error("ingest invite_sent:", String(e)); }
        } else {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: "invite", status: "failed", error_reason: `invite ${r.status}: ${JSON.stringify(data).slice(0, 300)}`, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await applyFailurePolicy("invite", r.status, data);
        }
      }
      await logOb("invite", r.ok, data?.invitation_id ?? null);
      return j({ ok: r.ok, status: r.status, invitation_id: data?.invitation_id ?? null, raw: data });
    }

    if (action === "message") {
      const step = await getStep();
      if (step?.status === "sent") return j({ ok: true, skipped: "already_sent_step" });
      const providerId = body.provider_id ?? row?.provider_id;
      const text = body.text ?? step?.body_text ?? row?.first_message;
      if (!providerId || !text) return j({ error: "sem provider_id/text" }, 400);
      const isInmail = body.inmail === true;
      let apiKind: string | null = null;
      if (isInmail) {
        const { data: snd } = await sb.from("li_senders").select("feature").eq("unipile_account_id", accountId).maybeSingle();
        apiKind = snd?.feature === "sales_navigator" ? "sales_navigator" : "recruiter";
      }
      const form = new FormData();
      form.append("account_id", accountId);
      form.append("attendees_ids", providerId);
      form.append("text", text);
      if (isInmail) { form.append("linkedin[inmail]", "true"); if (apiKind) form.append("linkedin[api]", apiKind); }
      const r = await fetch(`${B}/chats`, { method: "POST", headers: H, body: form });
      const data: any = await r.json().catch(() => null);
      const chatId = data?.chat_id ?? data?.id ?? null;
      const nowIso = new Date().toISOString();
      if (row) {
        if (r.ok) {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: isInmail ? "inmail" : "message", status: "sent", sent_at: nowIso, unipile_message_id: data?.message_id ?? null, unipile_chat_id: chatId, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await sb.from("li_outbox").update({ status: "li_running", unipile_chat_id: chatId ?? row.unipile_chat_id, msg1_sent_at: row.msg1_sent_at ?? nowIso, current_step: stepNo + 1, locked_at: null, updated_at: nowIso, ...clearLeadMark() }).eq("id", row.id);
        } else {
          await sb.from("li_outbox_steps").upsert({ outbox_id: row.id, step_no: stepNo, action: isInmail ? "inmail" : "message", status: "failed", error_reason: `message ${r.status}: ${JSON.stringify(data).slice(0, 300)}`, updated_at: nowIso }, { onConflict: "outbox_id,step_no" });
          await applyFailurePolicy(isInmail ? "inmail" : "message", r.status, data);
        }
      }
      await logOb("message", r.ok, (data?.message_id ?? chatId) ?? null);
      return j({ ok: r.ok, status: r.status, chat_id: chatId, raw: data });
    }

    if (action === "withdraw") {
      const invitationId = body.invitation_id ?? row?.unipile_invite_id;
      if (!invitationId) return j({ error: "sem invitation_id p/ withdraw" }, 400);
      const r = await fetch(`${B}/users/invite/sent/${encodeURIComponent(invitationId)}?account_id=${encodeURIComponent(accountId)}`, { method: "DELETE", headers: H });
      const data: any = await r.json().catch(() => null);
      const nowIso = new Date().toISOString();
      if (row) {
        await sb.from("li_outbox").update({ error_reason: r.ok ? "invite_withdrawn_stale_30d" : `withdraw ${r.status}`, locked_at: null, updated_at: nowIso }).eq("id", row.id);
      }
      await logOb("withdraw", r.ok, invitationId);
      return j({ ok: r.ok, status: r.status, raw: data });
    }

    // =========================================================================
    // v26 — unreact: FORA DO ESCOPO DO v1 (ex-RF-11)
    //
    // Recusa ANTES de ler o banco e ANTES de qualquer fetch. Nao existe rota de
    // remocao nesta instancia (ver "REACAO: CONTRATO", item 2) — insistir so gera
    // 404 contra a Unipile a partir de uma conta viva de outbound.
    //
    // 501 e nao 400: o pedido esta correto, quem nao implementa e o servidor. E
    // undone:false explicito, porque quem chama (skill 9.0) le esse campo — silencio
    // aqui vira "desfeito" na tela do usuario com a curtida viva no post do prospect.
    //
    // NAO grava no ledger: recusa de escopo nao e falha de reacao. Um 'failed' aqui
    // entraria na taxa de erro do alerta eng_error (8.0) e apagaria o error_reason
    // real da linha. O ledger continua 'reacted' — que e o certo: a curtida existe.
    // =========================================================================
    if (action === "unreact") {
      return j({
        ok: false,
        undone: false,
        reason: "unreact_out_of_scope_v1",
        detail: "A Unipile desta instancia (v1) nao expoe rota de remocao de reacao. " +
                "O RF-11 saiu do escopo do v1 em 2026-09-09. A remocao e MANUAL, no LinkedIn, " +
                "pela lista de post_url do ledger ob_eng_actions (RF-14).",
      }, 501);
    }

    // =========================================================================
    // v24 — ENGAJAMENTO (ob_eng_*): react
    // =========================================================================
    if (action === "react") {
      const { routine_id, target_id, lead_id, post_id } = body;
      if (!routine_id || !target_id || !lead_id || !post_id) {
        return j({ error: "react exige routine_id, target_id, lead_id e post_id" }, 400);
      }
      const reaction = String(body.reaction_type ?? "linkedin_like");
      if (!REACTIONS.has(reaction)) {
        return j({ error: `reaction_type invalido: ${reaction}`, supported: [...REACTIONS] }, 400);
      }

      // O executor NUNCA escolhe conta: a conta fixa do lead (RF-06) vem no body,
      // decidida pelo ob_eng_load_targets. Aqui so conferimos que ela e daquela rotina.
      const { data: tgt, error: tgtErr } = await sb.from("ob_eng_targets")
        .select("id, routine_id, lead_id, status, assigned_account_id")
        .eq("id", target_id).maybeSingle();
      if (tgtErr) throw new Error(`ob_eng_targets: ${tgtErr.message}`);
      if (!tgt) return j({ error: "target_id nao encontrado" }, 404);
      if (tgt.routine_id !== routine_id || tgt.lead_id !== lead_id) {
        return j({ error: "target nao pertence a essa rotina/lead" }, 409);
      }

      const { data: rot, error: rotErr } = await sb.from("ob_eng_routines")
        .select("id, status").eq("id", routine_id).maybeSingle();
      if (rotErr) throw new Error(`ob_eng_routines: ${rotErr.message}`);
      if (!rot) return j({ error: "routine_id nao encontrado" }, 404);

      // RF-06: sem conta fixa NAO ha reacao. Nulo e o estado transitorio da
      // redistribuicao (RF-12), nao autorizacao para usar qualquer conta - e a FK do
      // ledger aponta para li_senders, nao para ob_eng_accounts, entao uma reacao por
      // conta fora da rotina seria aceita e ficaria invisivel no ob_eng_health.
      if (!tgt.assigned_account_id) return j({ ok: true, noop: "no_assigned_account" });
      if (tgt.assigned_account_id !== accountId) {
        return j({ error: "account_id difere da conta fixa do lead (RF-06)", expected: tgt.assigned_account_id }, 409);
      }

      // PARADA DE EMERGENCIA (RF-10). O pg_net drena em rajada DEPOIS do cron (~2 min,
      // medido), entao quando o usuario pausa a rotina ja existem chamadas enfileiradas:
      // esta edge e o ultimo ponto onde ainda da para nao tocar o LinkedIn.
      // Vale ainda mais desde que o RF-11 caiu: sem desfazer, o que passar daqui e
      // permanente, e este if e a ultima chance de honrar o "parar" do usuario.
      if (rot.status !== "active") return j({ ok: true, noop: `routine_${rot.status}` });
      if (tgt.status !== "active") return j({ ok: true, noop: `target_${tgt.status}` });

      // Estado atual no ledger — o guarda de idempotencia. A consulta vem ANTES da
      // chamada ao provedor de proposito: o criterio da tarefa e "nem 2a linha nem
      // 2a chamada efetiva".
      const { data: prev, error: prevErr } = await sb.from("ob_eng_actions")
        .select("id, status, reaction_type, reacted_at, undone_at")
        .eq("target_id", target_id).eq("post_id", post_id).maybeSingle();
      if (prevErr) throw new Error(`ob_eng_actions: ${prevErr.message}`);

      if (prev?.status === "reacted") return j({ ok: true, skipped: "already_reacted", action_id: prev.id });
      // Inalcancavel no v1 (nada escreve 'undone'), mas mantido: se um dia a remocao
      // existir, reagir de novo num post desfeito seria a rotina brigando com o usuario.
      if (prev?.status === "undone") return j({ ok: true, skipped: "undone_by_user", action_id: prev.id });

      if (body.dry_run === true) {
        return j({ ok: true, dry_run: true, would: { method: "POST", url: `${B}/posts/reaction`,
          body: { account_id: accountId, post_id, reaction_type: v1Reaction(reaction) } } });
      }

      const r = await fetch(`${B}/posts/reaction`, {
        method: "POST", headers: { ...H, "Content-Type": "application/json" },
        body: JSON.stringify({ account_id: accountId, post_id, reaction_type: v1Reaction(reaction) }),
        signal: AbortSignal.timeout(15000),
      });
      const data: any = await r.json().catch(() => null);

      if (r.ok) {
        const rec = await recordEng("reacted", { p_payload: { api: "v1", http: r.status } });
        return j({ ok: true, status: r.status, action_id: rec?.action_id, counted: rec?.counted });
      }

      const noop = reactionNoop(r.status, data);
      // "Ja reagiu" NAO e falha: a curtida existe no LinkedIn. Tem de entrar no ledger
      // como reacted, senao fica viva e fora da lista de remocao manual (RF-14).
      if (noop === "already_reacted") {
        // origin=pre_existing: a curtida pode ser do proprio dono da conta, feita a mao.
        // Registramos assim mesmo (senao ficaria invisivel), mas o RF-14 precisa
        // diferenciar o que a rotina fez do que ja estava la - inclusive para nao
        // mandar alguem descurtir a mao uma reacao que a pessoa deu por conta propria.
        const rec = await recordEng("reacted", {
          p_payload: { api: "v1", http: r.status, noop, origin: "pre_existing" } });
        return j({ ok: true, noop, status: r.status, action_id: rec?.action_id });
      }
      const cls = classifyLiError(r.status, data);
      const rec = await recordEng("failed", {
        p_error_reason: `react ${r.status} [${noop ?? cls}]`,
        p_target_error: noop === "account_unavailable" ? "account_unavailable" : null,
        p_payload: { api: "v1", http: r.status, klass: cls, noop },
      });
      // RF-15: no-op registrado devolve 200 — a rotina segue. Erro de verdade
      // devolve 502 para o ob_eng_tick reagendar com backoff.
      return noop
        ? j({ ok: true, noop, status: r.status, action_id: rec?.action_id })
        : j({ ok: false, status: r.status, klass: cls, action_id: rec?.action_id, raw: data }, 502);

    }

    return j({ error: "unknown action", actions: ["lookup", "invite", "message", "withdraw", "react"] }, 400);
  } catch (e) {
    if (row) await sb.from("li_outbox").update({ error_reason: String(e), attempts: (row.attempts ?? 0) + 1, locked_at: null }).eq("id", row.id);
    return j({ error: String(e) }, 500);
  }
});
