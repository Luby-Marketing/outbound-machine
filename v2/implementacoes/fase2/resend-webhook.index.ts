// resend-webhook — eventos do Resend → email_outbox + ob_activities.
// verify SVIX HARD-FAIL (#2), complaint suprime (#10), status SEM downgrade (#11).
// v10: trata `email.failed` (o Resend desistiu) e `email.delivery_delayed`. Sem isso o outbox
//   ficava 'sent' para sempre e o ob_tick AVANÇAVA o enrollment como se o toque tivesse chegado.
// v11 (24/07): GRAVA `provider_message_id` — o Message-ID REAL que saiu no e-mail.
//   POR QUÊ: é por ele que a RESPOSTA é casada (o In-Reply-To do prospect aponta para ele).
//   O motor propõe um Message-ID com o token do enrollment, mas medimos que **o SES nem sempre
//   respeita**: em 23/07 substituiu por `<...@email.amazonses.com>`, em 24/07 preservou o nosso.
//   Comportamento inconsistente ⇒ o match por token falha de forma INTERMITENTE. Guardar o ID
//   que de fato saiu torna o match determinístico, independente desse capricho do provedor.
//   O valor já vinha de graça no payload — só não era salvo.
// v13 (27/07): FEED do outbound_events (FASE 2). Chama `ingest_outbound_event` para TODO evento
//   `email.*`, espelhando EXATAMENTE a normalização do worker n8n legado, então nosso lado e o
//   n8n COEXISTEM sem duplicar (mesmo `dedupe_key = 'resend:'+svix-id`; ON CONFLICT DO NOTHING).
//   `svix-id` é o `msg_...` da Svix, COMPARTILHADO entre endpoints do mesmo app ⇒ o mesmo evento
//   entregue ao endpoint do n8n e ao nosso carrega o MESMO svix-id ⇒ dedupe-safe.
//   Contrato copiado do n8n (medido em outbound_events): provider='resend', channel='email',
//   event_type = tipo sem `email.` (delivery_delayed→delayed), raw_event_type = tipo cru,
//   event_ts = created_at do TOPO, provider_event_id = svix-id, provider_message_id = data.email_id,
//   contact_email/email_to = data.to[0], campaign = null, payload = corpo inteiro.
//   BLINDADO em try/catch: falha no feed NUNCA pode regredir o status/bounce/complaint abaixo.
// v14 (28/07): ISOLAMENTO do WARM-UP. E-mails de warm-up (tag Resend `type=warmup` OU cujo
//   email_id está no warmup_log) são IGNORADOS aqui — não entram no outbound_events nem tocam o
//   email_outbox. Mantém as métricas das campanhas limpas do tráfego de aquecimento.
// v30 (12/11/2026, decisão K10.1 da Karime, tarefa 11.0 de prd-alertas-acionaveis): REGISTRA o `error` de cada chamada
//   ao banco. O supabase-js não lança quando o PostgREST devolve erro — devolve {data:null, error} —, e até a v29 esse
//   error era descartado em todos os passos: um timeout no select do email_outbox virava "not_found", e um update ou
//   ob_stop_* que falhava sumia sem rastro. Agora cada falha vira uma linha `resend-webhook passo=<passo>` no log da
//   função, com a natureza (transitorio / configuracao / dados / desconhecido), o código e a mensagem (endereço de
//   e-mail trocado por <email>), identificada pelo svix-id e pelo email_id do Resend — nunca endereço nem nome de lead.
//   O COMPORTAMENTO NÃO MUDA: a resposta continua 200 (responder 500 faria o Resend reenviar, e o ob_activities não tem
//   dedupe). Quem lê o efeito é o aviso resend_webhook_parado (lados A, B e C) na fonte email dos alertas.
// v31 (12/11/2026, decisão K11.1 da Karime, tarefa 12.0 de prd-alertas-acionaveis): ESPERA A CORRIDA DO ENVIO. O motor
//   (email-push / email-push-batch) só grava o resend_email_id e o sent_at quando a resposta do Resend volta — e no lote
//   grava as linhas uma a uma —, então um evento pode chegar antes e o select não acha o e-mail. Até a v30 isso virava
//   "not_found" em silêncio: em ago/set, 317 eventos de entrega/abertura/bounce chegaram antes do sent_at (até 68 s; em
//   setembro até 4,45 s) e nunca refletiram no email_outbox (2 bounces não pararam a cadência). Agora, se o 1º select não
//   acha o e-mail, não deu erro e o evento traz a marca do motor (tag enrollment_id, que só o motor põe), a edge tenta de
//   novo depois de 1 s, 2,5 s e 5 s (ESPERAS_MS). Sem a marca (warm-up já saiu antes; ops/outros sistemas: ~31 por dia
//   com tipo que atualiza o e-mail, nenhum com a marca em 30 dias) não espera nada; com erro no select também não (o
//   logErro já registrou). Achou numa nova tentativa: uma linha `resend-webhook passo=email_outbox_select_retry
//   achado=sim`; não achou em nenhuma: `achado=nao` (e-mail com a marca do motor que o motor não registrou). A resposta
//   continua 200; nenhum valor gravado mudou.
// v32 (12/11/2026, decisão K11.3 da Karime, "Sim, os dois" — o OB4 do review da 11.0, na tarefa 12.0): A RECLAMAÇÃO
//   SUPRIME O ENDEREÇO SEMPRE. O ob_stop_on_complaint só grava o ob_suppression quando consegue parar a matrícula (se
//   ela já está replied/completed/… ele devolve false antes do insert), então outra campanha podia prospectar de novo
//   quem reclamou. Agora, depois da chamada a ele (que segue igual e não foi alterada), a edge grava ela mesma a
//   supressão (type='email', value=lower(email_outbox.lead_email), reason='complaint', on conflict (type, value) do
//   nothing; origem='resend_webhook_reclamacao'). Erro vai para `passo=ob_suppression_complaint`; quando foi a edge que
//   gravou (o caso do furo), uma linha `passo=ob_suppression_complaint gravado=sim`. Resposta continua 200.
// v33 (12/11/2026, decisão K12.2 opção (a) da Karime, dentro da aprovação do OB4; review M1 da 12.0): A RECLAMAÇÃO TAMBÉM
//   DESCADASTRA O LEAD. A supressão sozinha não fechava o furo: o ob_load_campaign só pula lead com do_not_contact /
//   hard_bounced / unsubscribed (não lê ob_suppression), e os toques de LinkedIn do ob_tick só olham a supressão por
//   linkedin_url. Agora, depois da supressão, a edge marca o que o ob_stop_on_complaint marca no lead quando consegue
//   parar a matrícula — ob_leads.unsubscribed = true e unsubscribed_at — e só se ele ainda não estava descadastrado (não
//   reescreve o unsubscribed_at antigo). Erro vai para `passo=ob_leads_unsubscribe`; quando foi a edge que marcou, uma
//   linha `passo=ob_leads_unsubscribe gravado=sim`. Resposta continua 200.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { Webhook } from "https://esm.sh/svix@1";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const RANK: Record<string, number> = {
  queued: 0, sending: 1, failed: 1, sent: 2, delivered: 3, opened: 4, clicked: 5,
  bounced_soft: 6, bounced_hard: 7, complained: 8, replied: 9,
};
const EVENT_ACTIVITY: Record<string, string> = {
  "email.delivered": "email_delivered", "email.opened": "email_opened",
  "email.clicked": "email_clicked", "email.bounced": "email_bounced",
  "email.complained": "email_complained",
  "email.failed": "email_failed", "email.delivery_delayed": "email_delayed",
};
const EVENT_STATUS: Record<string, string> = {
  "email.delivered": "delivered", "email.opened": "opened", "email.clicked": "clicked",
};
const TS_FIELD: Record<string, string> = {
  "email.delivered": "delivered_at", "email.opened": "opened_at",
  "email.clicked": "clicked_at", "email.bounced": "bounced_at",
};
// v13: normalização IDÊNTICA ao n8n (fallback p/ o tipo cru, como o n8n fez com email.suppressed).
const OUTBOUND_EVENT_TYPE: Record<string, string> = {
  "email.sent": "sent", "email.delivered": "delivered", "email.delivery_delayed": "delayed",
  "email.opened": "opened", "email.clicked": "clicked", "email.bounced": "bounced",
  "email.received": "received", "email.complained": "complained", "email.failed": "failed",
};

// v30: natureza da falha pelo código do PostgreSQL / PostgREST (a lição do catch vazio: transitório ≠ configuração)
function natureza(code: string, msg: string): string {
  if (code === "PGRST116") return "dados";                         // .single() sem linha
  if (/^(08|40001|40P01|53|55P03|57014|57P0|PGRST00[0-3])/.test(code)) return "transitorio";
  if (/^(42|28|PGRST1|PGRST2|PGRST3)/.test(code)) return "configuracao";
  if (/^(22|23)/.test(code)) return "dados";
  if (!code && /fetch|network|timed? ?out|ECONN|socket/i.test(msg)) return "transitorio";
  return "desconhecido";
}

// v30: registra o `error` de uma chamada ao banco (null/undefined = deu certo, nada a registrar). Sem endereço: a
// mensagem passa por uma troca de qualquer coisa com @ por <email>; o contexto é só o svix-id, o email_id e o tipo.
function logErro(passo: string, ctx: { evento: string; emailId?: string | null; tipo?: string },
                 error: { code?: string; message?: string } | null | undefined): void {
  if (!error) return;
  const code = String(error.code ?? "");
  const msg = String(error.message ?? "").replace(/[^\s@"'<>(),;:]+@[^\s@"'<>(),;:]+/g, "<email>").slice(0, 300);
  console.error(`resend-webhook passo=${passo} natureza=${natureza(code, msg)} codigo=${code || "sem_codigo"} ` +
    `evento=${ctx.evento || "sem_svix_id"} email_id=${ctx.emailId ?? "-"} tipo=${String(ctx.tipo ?? "-").slice(0, 40)}: ${msg}`);
}

// v31: esperas (ms) antes de cada nova tentativa do select do email_outbox — acumulado 1 s, 2,5 s e 5 s. Medido (12/11):
// dos 317 eventos que chegaram antes do sent_at (ago/set), 218 em até 1 s, 242 em até 2,5 s e 248 em até 5 s; todos os
// 241 de setembro em até 4,45 s; desde 01/10 nenhum (só o email.sent, que não chega aqui, até 1,16 s). A cauda de agosto
// (até 68 s) não cabe numa espera dentro da requisição: o Resend (Svix) desiste de quem demora ~15 s e reenviaria.
const ESPERAS_MS = [1000, 1500, 2500];

// v31: a marca do motor — o email-push e o email-push-batch põem a tag enrollment_id em todo envio. O Resend a devolve
// como objeto ({enrollment_id: "…"}); a forma de lista [{name, value}] também é aceita.
function temMarcaDoMotor(tags: unknown): boolean {
  if (Array.isArray(tags)) return tags.some((t: any) => t?.name === "enrollment_id" && !!t?.value);
  return !!tags && typeof tags === "object" && !!(tags as Record<string, unknown>).enrollment_id;
}

// v31: o select do email_outbox com a espera da corrida do envio. Só espera quando o 1º select não achou, não deu erro e
// o evento é do motor; erro numa nova tentativa é registrado e encerra (não insiste). Sem endereço no log.
async function buscarOutboxComEspera(
  buscar: () => PromiseLike<{ data: any; error: { code?: string; message?: string } | null }>,
  ctx: { evento: string; emailId?: string | null; tipo?: string },
  doMotor: boolean,
  dormir: (ms: number) => Promise<unknown> = (ms) => new Promise((r) => setTimeout(r, ms)),
  relogio: () => number = Date.now,
): Promise<any> {
  const r0 = await buscar();
  logErro("email_outbox_select", ctx, r0.error);
  if (r0.data || r0.error || !doMotor) return r0.data ?? null;
  const t0 = relogio();
  const id = `evento=${ctx.evento || "sem_svix_id"} email_id=${ctx.emailId ?? "-"} tipo=${String(ctx.tipo ?? "-").slice(0, 40)}`;
  for (let i = 0; i < ESPERAS_MS.length; i++) {
    await dormir(ESPERAS_MS[i]);
    const r = await buscar();
    if (r.error) { logErro("email_outbox_select_retry", ctx, r.error); return null; }
    if (r.data) {
      console.log(`resend-webhook passo=email_outbox_select_retry achado=sim tentativa=${i + 2} espera_ms=${relogio() - t0} ${id}`);
      return r.data;
    }
  }
  console.warn(`resend-webhook passo=email_outbox_select_retry achado=nao tentativa=${ESPERAS_MS.length + 1} ` +
    `espera_ms=${relogio() - t0} ${id}`);
  return null;
}

// v32 (OB4): a supressão do endereço que reclamou, gravada pela própria edge, qualquer que seja o estado da matrícula. O
// ob_stop_on_complaint só suprime quando consegue parar a matrícula (sai antes do insert se ela já terminou ou respondeu).
// Mesmo formato que ele grava (type='email', value=lower(endereço), reason='complaint'), on conflict (type, value) do
// nothing; origem/detalhe dizem quem gravou, sem endereço. Só registra no log quando foi ela que gravou (gravado=sim), ou
// o erro (passo=ob_suppression_complaint), ou e-mail sem endereço — nunca o endereço.
async function suprimirReclamacao(
  gravar: (linha: Record<string, unknown>) => PromiseLike<{ data: any; error: { code?: string; message?: string } | null }>,
  ctx: { evento: string; emailId?: string | null; tipo?: string },
  leadEmail: unknown,
): Promise<void> {
  const id = `evento=${ctx.evento || "sem_svix_id"} email_id=${ctx.emailId ?? "-"} tipo=${String(ctx.tipo ?? "-").slice(0, 40)}`;
  const endereco = typeof leadEmail === "string" ? leadEmail.toLowerCase() : "";
  if (!endereco) { console.warn(`resend-webhook passo=ob_suppression_complaint gravado=sem_endereco ${id}`); return; }
  const { data, error } = await gravar({
    type: "email", value: endereco, reason: "complaint", origem: "resend_webhook_reclamacao",
    detalhe: { fonte: "resend-webhook", tarefa: "12.0", evento: ctx.evento || null, email_id: ctx.emailId ?? null },
  });
  if (error) { logErro("ob_suppression_complaint", ctx, error); return; }
  if (Array.isArray(data) && data.length > 0) console.log(`resend-webhook passo=ob_suppression_complaint gravado=sim ${id}`);
}

// v33 (K12.2 a): o descadastro do lead que reclamou — as duas colunas que o ob_stop_on_complaint marca (unsubscribed e
// unsubscribed_at), só em lead ainda não descadastrado. Só registra no log quando foi ela que marcou (gravado=sim), o erro
// (passo=ob_leads_unsubscribe) ou e-mail sem lead — nunca endereço nem nome.
async function descadastrarReclamacao(
  gravar: (leadId: string, quando: string) => PromiseLike<{ data: any; error: { code?: string; message?: string } | null }>,
  ctx: { evento: string; emailId?: string | null; tipo?: string },
  leadId: unknown,
  relogio: () => number = Date.now,
): Promise<void> {
  const id = `evento=${ctx.evento || "sem_svix_id"} email_id=${ctx.emailId ?? "-"} tipo=${String(ctx.tipo ?? "-").slice(0, 40)}`;
  if (typeof leadId !== "string" || !leadId) { console.warn(`resend-webhook passo=ob_leads_unsubscribe gravado=sem_lead ${id}`); return; }
  const { data, error } = await gravar(leadId, new Date(relogio()).toISOString());
  if (error) { logErro("ob_leads_unsubscribe", ctx, error); return; }
  if (Array.isArray(data) && data.length > 0) console.log(`resend-webhook passo=ob_leads_unsubscribe gravado=sim ${id}`);
}

function j(o: unknown, s = 200): Response {
  return new Response(typeof o === "string" ? o : JSON.stringify(o), {
    status: s, headers: { "Content-Type": "application/json" },
  });
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const raw = await req.text();

  const secret = Deno.env.get("RESEND_WEBHOOK_SECRET");
  if (!secret) return j({ error: "RESEND_WEBHOOK_SECRET não configurado" }, 500);
  const svixId = req.headers.get("svix-id") ?? "";
  try {
    new Webhook(secret).verify(raw, {
      "svix-id": svixId,
      "svix-timestamp": req.headers.get("svix-timestamp") ?? "",
      "svix-signature": req.headers.get("svix-signature") ?? "",
    });
  } catch {
    return j({ error: "invalid signature" }, 401);
  }

  const payload = JSON.parse(raw);
  const type: string = payload.type;
  const data = payload.data ?? {};
  const emailId: string | undefined = data.email_id;
  const ctx = { evento: svixId, emailId: emailId ?? null, tipo: type };

  // --- v14: ISOLAMENTO do WARM-UP — pula e-mail de aquecimento (tag type=warmup OU email_id no
  //   warmup_log). A tag pega o email.sent (sem race); o warmup_log pega delivered/opened (após o
  //   log commitar). Sem isso o warm-up poluiria o outbound_events das campanhas.
  try {
    const tags = data.tags;
    let isWarmup = Array.isArray(tags) && tags.some((t: any) => t?.value === "warmup");
    if (!isWarmup && emailId) {
      const { data: wl, error: eWl } = await sb.from("warmup_log").select("id").eq("resend_email_id", emailId).limit(1).maybeSingle();
      logErro("warmup_log", ctx, eWl);
      isWarmup = !!wl;
    }
    if (isWarmup) return j({ ok: true, note: "warmup_skipped" });
  } catch (e) { console.error("resend-webhook warmup-skip:", String(e)); }

  // --- v13: FEED do outbound_events (analytics), ANTES de qualquer early-return, p/ TODO email.* ---
  // Nunca lança pra fora: um erro aqui não pode afetar o status/bounce/complaint abaixo.
  try {
    if (svixId && typeof type === "string" && type.startsWith("email.")) {
      const toArr = Array.isArray(data.to) ? data.to : (data.to ? [data.to] : []);
      const to0 = toArr[0] ?? null;
      const { error: eIng } = await sb.rpc("ingest_outbound_event", {
        event: {
          provider: "resend", channel: "email",
          event_type: OUTBOUND_EVENT_TYPE[type] ?? type,
          raw_event_type: type,
          event_ts: payload.created_at ?? null,
          provider_event_id: svixId,
          provider_message_id: data.email_id ?? null,
          campaign: null,
          contact_email: to0, linkedin_url: null,
          email_from: data.from ?? null, email_to: to0,
          subject: data.subject ?? null,
          payload,
          dedupe_key: `resend:${svixId}`,
        },
      });
      logErro("ingest_outbound_event", ctx, eIng);
    }
  } catch (e) {
    console.error("ingest_outbound_event(resend) falhou (ignorado):", String(e));
  }

  if (!emailId || !(type in EVENT_ACTIVITY)) return j({ ok: true, note: "ignored" });

  // v31: com a espera da corrida do envio (só para evento do motor; ver buscarOutboxComEspera)
  const outbox = await buscarOutboxComEspera(
    () => sb.from("email_outbox").select("*").eq("resend_email_id", emailId).maybeSingle(),
    ctx, temMarcaDoMotor(data.tags));
  if (!outbox) return j({ ok: true, note: "not_found" });

  const { data: enr, error: eEnr } = await sb.from("ob_enrollments")
    .select("campaign_id, lead_id").eq("id", outbox.ob_enrollment_id).single();
  logErro("ob_enrollments_select", ctx, eEnr);

  const isBounce = type === "email.bounced";
  const isComplaint = type === "email.complained";
  const isFailed = type === "email.failed";
  const bounceRaw = String(payload.data?.bounce?.type ?? payload.data?.bounce?.subType ?? "");
  const softBounce = isBounce && /transient|soft/i.test(bounceRaw);

  const newStatus = isBounce ? (softBounce ? "bounced_soft" : "bounced_hard")
    : isComplaint ? "complained"
    : EVENT_STATUS[type];

  const upd: Record<string, unknown> = { updated_at: new Date().toISOString() };
  if (newStatus && (RANK[newStatus] ?? 0) > (RANK[outbox.status] ?? 0)) upd.status = newStatus;
  const tsField = TS_FIELD[type];
  if (tsField) upd[tsField] = new Date().toISOString();
  if (isBounce) upd.bounce_type = softBounce ? "soft" : "hard";
  // failed: não passa pelo RANK de propósito ('sent' tem rank maior e bloquearia a descida)
  if (isFailed) {
    upd.status = "failed";
    upd.error_message = String(payload.data?.failed?.reason ?? payload.data?.reason ?? "resend_failed").slice(0, 500);
  }
  // v11: o Message-ID que REALMENTE saiu — chave do match de resposta. Só grava se ainda
  // não tem (o 1º evento que chegar define; os seguintes trazem o mesmo valor).
  const providerMsgId = payload.data?.message_id ?? null;
  if (providerMsgId && !outbox.provider_message_id) upd.provider_message_id = providerMsgId;

  const { error: eUpd } = await sb.from("email_outbox").update(upd).eq("id", outbox.id);
  logErro("email_outbox_update", ctx, eUpd);

  const activityType = isBounce ? `email_bounced_${softBounce ? "soft" : "hard"}` : EVENT_ACTIVITY[type];
  const { error: eAct } = await sb.from("ob_activities").insert({
    enrollment_id: outbox.ob_enrollment_id,
    lead_id: outbox.lead_id ?? enr?.lead_id,
    campaign_id: enr?.campaign_id,
    step_id: outbox.ob_step_id,
    channel: "email", event_type: activityType, external_id: emailId,
    payload: payload.data ?? {},
  });
  logErro("ob_activities_insert", ctx, eAct);

  if (isBounce && !softBounce) {
    const { error: eSb } = await sb.rpc("ob_stop_on_bounce", {
      p_enrollment_id: outbox.ob_enrollment_id, p_bounce_type: "hard",
      p_bounce_code: payload.data?.bounce?.code ?? null,
    });
    logErro("ob_stop_on_bounce", ctx, eSb);
  }
  if (isComplaint) {
    const { error: eSc } = await sb.rpc("ob_stop_on_complaint", {
      p_enrollment_id: outbox.ob_enrollment_id, p_reason: "resend_complaint",
    });
    logErro("ob_stop_on_complaint", ctx, eSc);
    // v32 (OB4): suprime o endereço mesmo quando a matrícula já terminou (aí o ob_stop_on_complaint não suprime)
    await suprimirReclamacao(
      (linha) => sb.from("ob_suppression").upsert(linha, { onConflict: "type,value", ignoreDuplicates: true }).select("id"),
      ctx, outbox.lead_email);
    // v33 (K12.2 a): e descadastra o lead, para nenhuma carga nova nem toque de LinkedIn o alcançar
    await descadastrarReclamacao(
      (leadId, quando) => sb.from("ob_leads").update({ unsubscribed: true, unsubscribed_at: quando })
        .eq("id", leadId).eq("unsubscribed", false).select("id"),
      ctx, outbox.lead_id ?? enr?.lead_id);
  }

  return j({ ok: true, type, provider_message_id_gravado: !!upd.provider_message_id });
});
