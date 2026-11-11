// ob-engine-alert v19 — alertas do motor ob_* no Discord (tarefa 2.0 de prd-alertas-acionaveis; v19 = review M2 da 3.0).
// Rollback: reimplantar index.v18.ts (mesma pasta; a v19 só acrescenta a marcação de posted_at) ou index.v17.ts
// (a v17 usa só as funções antigas, que seguem no ar, e não chama a fonte email).
//
// v19: depois do 2xx do Discord, a edge marca ob_alert_log.posted_at nas transições que saíram
// (ob_alert_marcar_postado, por fonte, com a mesma lista de transitions_posted). É o registro positivo de
// "postado" que a régua de volume da 7.0 usa. Se a marcação falhar, NADA é reenviado nem desfeito (a mensagem já
// saiu): a resposta traz mark_error e mark_transitorio, com status 503 (transitório: rede, tempo, conexão,
// concorrência) ou 500 (configuração: função, permissão, parâmetro, linha não achada).
//
//   {}               ← cron ob_engine_alert (jobid 38, */15). Duas fontes, em sequência e ISOLADAS:
//                      ob_alert_reconcile_engine_v2() → posta → ob_alert_reconcile_email() → posta.
//                      Erro numa fonte não impede a outra; a resposta traz o status de cada uma.
//                      Depois, a faixa de disparo único (retentativa), se o Discord não recusou nada.
//   {mode:'event'}   ← disparo imediato por pg_net (ciclo de vida do engajamento; reclamação de spam
//                      a partir da 4.0). Só a faixa de disparo único (ob_alert_oneshot_claim).
//   {mode:'digest'}  ← cron ob_alert_digest (dias úteis, 12:05 UTC = 9h05 BRT). ob_alert_digest(3) → um
//                      embed só, descrição ≤ 4.096 caracteres, cortada com "+N alertas". Vazio não posta.
//   {test:true}      ← embed de teste, igual à v17.
//   outro modo / corpo que não é objeto JSON → 400 (a v17 tratava como rodada do cron).
//
// Formato (RF-29: a severidade nunca depende só da cor — ícone e palavra):
//   abertura  🟡 Atenção — título | 🔴 Ação — título
//   escalada  🔴 Piorou — título            (warn → error; a descida não posta nada)
//   fechamento 🟢 Resolvido — título | ⚪ Encerrado — título, com o MOTIVO na 1ª linha da descrição
//             (classe e motivo vêm do banco, ob_alert_motivo; sem classe nunca se diz "resolvido")
//
// Robustez (herdada da v17 e estendida):
//   * supabase-js NÃO lança em erro de PostgREST — devolve {data:null, error}. TODA chamada confere error.
//   * fetch do Discord dentro de try/catch e com timeout de 15 s (o Discord "cai" visto daqui como throw).
//   * Desfazer PARCIAL por lote de 10: o que o Discord aceitou fica postado. O que não saiu vai para
//     ob_alert_desfazer (no banco), que marca a linha do log (discord_recusou_em) e:
//       - abertura → remove o estado (reabre no ciclo seguinte);
//       - escalada → devolve severity, title e nivel_avisado de antes (escala de novo no ciclo seguinte);
//       - fechamento → só marca: o estado já saiu, e a mensagem perdida fica visível no log.
//     Disparo único recusado → ob_alert_oneshot_unclaim (volta para a fila).
//   * Status: 500 = defeito nosso (RPC, desfazer ou marcação por configuração); 503 = marcação de posted_at com falha
//     transitória; 502 = Discord recusou; 200 = tudo certo.
//
// Gate x-li-secret == LI_PUSH_SECRET. Canal: OB_ENGINE_ALERT_DISCORD_WEBHOOK (default DISCORD_WEBHOOK_URL).
// LGPD: os textos vêm do banco (título, detalhe, motivo) e nenhum deles traz e-mail ou nome de lead.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}
function msg(e: unknown): string {
  // deno-lint-ignore no-explicit-any
  const m = (e as any)?.message;
  return String(m ?? e);
}

const COR = { acao: 0xe74c3c, atencao: 0xf1c40f, resolvido: 0x2ecc71, encerrado: 0x95a5a6, info: 0x3498db };
const LIMITE_TITULO = 256;
const LIMITE_DESCRICAO = 4096;
const LIMITE_DETALHE_RESUMO = 300;

function corta(s: string, max: number): string {
  return s.length <= max ? s : s.slice(0, max - 1) + "…";
}
function nivel(sev: string | null | undefined): number {
  const s = String(sev ?? "").trim().toLowerCase();
  if (s === "error" || s === "critical") return 2;
  if (s === "warn" || s === "warning") return 1;
  return 0;
}
function rotuloSeveridade(sev: string | null | undefined): string {
  return nivel(sev) >= 2 ? "🔴 Ação" : "🟡 Atenção";
}

// Devolve também `sent`: QUANTOS embeds o Discord aceitou antes de falhar (desfazer parcial).
async function postDiscord(
  webhook: string,
  embeds: unknown[],
): Promise<{ ok: boolean; status: number; sent: number }> {
  let sent = 0;
  for (let i = 0; i < embeds.length; i += 10) {
    const chunk = embeds.slice(i, i + 10);
    let res: Response;
    try {
      res = await fetch(webhook, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ embeds: chunk }),
        signal: AbortSignal.timeout(15000),
      });
    } catch (_e) {
      // falha de rede (reset, DNS, TLS, timeout): status 0, e quem chamou desfaz o que não saiu
      return { ok: false, status: 0, sent };
    }
    if (!res.ok) return { ok: false, status: res.status, sent };
    sent += chunk.length;
  }
  return { ok: true, status: 204, sent };
}

// ── faixa 1: transições das fontes (reconcile v2) ────────────────────────────
type Transicao = {
  transition: string; alert_key: string; severity: string | null; severity_antes: string | null;
  title: string | null; detail: string | null; notify: boolean;
  motivo_classe: string | null; motivo: string | null;
};

function embedFor(t: Transicao) {
  const titulo = t.title ?? t.alert_key;
  const timestamp = new Date().toISOString();
  if (t.transition === "recover") {
    const resolvido = t.motivo_classe === "resolvido";
    const motivo = (t.motivo ?? "").trim() || "Motivo não informado.";
    const desc = motivo + (t.detail ? `\nÚltimo aviso: ${t.detail}` : "");
    return {
      title: corta(`${resolvido ? "🟢 Resolvido" : "⚪ Encerrado"} — ${titulo}`, LIMITE_TITULO),
      description: corta(desc, LIMITE_DESCRICAO),
      color: resolvido ? COR.resolvido : COR.encerrado,
      timestamp,
    };
  }
  if (t.transition === "escalate") {
    const desc = "Passou de atenção para ação." + (t.detail ? `\n${t.detail}` : "");
    return {
      title: corta(`🔴 Piorou — ${titulo}`, LIMITE_TITULO),
      description: corta(desc, LIMITE_DESCRICAO),
      color: COR.acao,
      timestamp,
    };
  }
  const acao = nivel(t.severity) >= 2;
  return {
    title: corta(`${rotuloSeveridade(t.severity)} — ${titulo}`, LIMITE_TITULO),
    description: corta(t.detail ?? "", LIMITE_DESCRICAO),
    color: acao ? COR.acao : COR.atencao,
    timestamp,
  };
}

type Desfazer = {
  rolled_back_open: number; rolled_back_escalate: number; recover_nao_postado: number; undo_error?: string;
};

// Desfaz o que o Discord NÃO aceitou, para sair no ciclo seguinte sem duplicar o que já saiu. Quem desfaz é o
// banco (ob_alert_desfazer): ele tem o estado de antes da escalada (ob_alert_log.antes) e marca cada linha
// recusada, para a contagem de mensagens não contar o que não saiu (review B3).
async function desfazer(pendentes: Transicao[]): Promise<Desfazer> {
  const recusadas = pendentes.map((t) => ({ transition: t.transition, alert_key: t.alert_key }));
  const { data, error } = await sb.rpc("ob_alert_desfazer", { p_recusadas: recusadas });
  if (error) {
    return { rolled_back_open: 0, rolled_back_escalate: 0, recover_nao_postado: 0, undo_error: `desfazer: ${msg(error)}` };
  }
  const falhas: unknown[] = data?.falhas ?? [];
  return {
    rolled_back_open: data?.abertas ?? 0,
    rolled_back_escalate: data?.escaladas ?? 0,
    recover_nao_postado: data?.fechamentos_nao_postados ?? 0,
    ...(falhas.length ? { undo_error: `desfazer: ${JSON.stringify(falhas).slice(0, 300)}` } : {}),
  };
}

type FonteResultado = {
  ok: boolean; transitions: number; notified: number; posted: number; discord_status: number;
  discord_failed?: boolean; error?: string; rolled_back_open?: number; rolled_back_escalate?: number;
  recover_nao_postado?: number; undo_error?: string; transitions_posted?: { transition: string; alert_key: string; motivo_classe: string | null }[];
  marked?: number; mark_error?: string; mark_transitorio?: boolean;
};

// Erro transitório (rede, tempo, conexão, concorrência) × de configuração (função ausente, permissão, parâmetro).
// Lição do CLAUDE.md: um transitório lido como configuração vira diagnóstico errado; os dois saem distintos.
const PG_TRANSITORIOS = new Set(["40001", "40P01", "55P03", "57014", "57P01", "57P02", "57P03", "53300", "53400"]);
function transitorio(e: unknown): boolean {
  // deno-lint-ignore no-explicit-any
  const code = String((e as any)?.code ?? "");
  if (PG_TRANSITORIOS.has(code) || code.startsWith("08")) return true;
  if (/^PGRST00[0-3]$/.test(code)) return true; // PostgREST: conexão, pool, cache de schema, tempo
  if (!code) return /fetch failed|network|timed? ?out|econnreset|connection|socket/i.test(msg(e));
  return false;
}

type Marca = { marked: number; mark_error?: string; mark_transitorio?: boolean };

// v19: marca posted_at no que o Discord aceitou. Nunca reenvia nem desfaz: a mensagem já saiu.
async function marcarPostado(fonte: string, postadas: Transicao[]): Promise<Marca> {
  if (!postadas.length) return { marked: 0 };
  const lista = postadas.map((t) => ({ transition: t.transition, alert_key: t.alert_key }));
  let res;
  try {
    res = await sb.rpc("ob_alert_marcar_postado", { p_source: fonte, p_postadas: lista });
  } catch (e) {
    // supabase-js devolve {error} em erro de PostgREST; um throw aqui é falha de rede do fetch → transitório
    return { marked: 0, mark_error: `marcar_postado: ${msg(e)}`, mark_transitorio: true };
  }
  const { data, error } = res;
  if (error) return { marked: 0, mark_error: `marcar_postado: ${msg(error)}`, mark_transitorio: transitorio(error) };
  const falhas: unknown[] = data?.falhas ?? [];
  const marked: number = data?.marcadas ?? 0;
  if (falhas.length) {
    return { marked, mark_error: `marcar_postado: ${JSON.stringify(falhas).slice(0, 300)}`, mark_transitorio: false };
  }
  return { marked };
}

const FONTES = [
  { nome: "engine", rpc: "ob_alert_reconcile_engine_v2" },
  { nome: "email", rpc: "ob_alert_reconcile_email" },
] as const;

async function rodarFonte(webhook: string, nome: string, rpc: string): Promise<FonteResultado> {
  const { data, error } = await sb.rpc(rpc);
  if (error) {
    return { ok: false, transitions: 0, notified: 0, posted: 0, discord_status: 0, error: msg(error) };
  }
  const todas: Transicao[] = data ?? [];
  const notificar = todas.filter((t) => t.notify);
  if (!notificar.length) {
    return { ok: true, transitions: todas.length, notified: 0, posted: 0, discord_status: 204 };
  }
  const r = await postDiscord(webhook, notificar.map(embedFor));
  const postadas = notificar.slice(0, r.sent);
  const m = await marcarPostado(nome, postadas);
  const base = {
    transitions: todas.length,
    notified: notificar.length,
    posted: r.sent,
    discord_status: r.status,
    transitions_posted: postadas.map((t) => ({
      transition: t.transition, alert_key: t.alert_key, motivo_classe: t.motivo_classe,
    })),
    marked: m.marked,
    ...(m.mark_error ? { mark_error: m.mark_error, mark_transitorio: m.mark_transitorio } : {}),
  };
  if (r.ok) return { ok: !m.mark_error, ...base };
  const d = await desfazer(notificar.slice(r.sent));
  return { ok: false, discord_failed: true, ...base, ...d };
}

// ── faixa 2: disparo único (eng_lifecycle:, spam_complaint:) ─────────────────
type Oneshot = {
  log_id: number; prefixo: string; evento: string | null; ref: string | null; alert_key: string;
  severity: string | null; title: string | null; detail: string | null; ts: string | null;
};

// Ciclo de vida: começar, pausar e encerrar uma rotina são decisões, não problemas → azul.
const LIFECYCLE_ICON: Record<string, string> = {
  activated: "▶️",
  paused: "⏸️",
  stopped: "⏹️",
  completed: "🏁",
};

function embedForOneshot(e: Oneshot) {
  const timestamp = e.ts ?? new Date().toISOString();
  const titulo = e.title ?? e.alert_key;
  if (e.prefixo === "eng_lifecycle") {
    return {
      title: corta(`${LIFECYCLE_ICON[e.evento ?? ""] ?? "🔵"} ${titulo}`, LIMITE_TITULO),
      description: corta(e.detail ?? "", LIMITE_DESCRICAO),
      color: COR.info,
      footer: { text: `rotina ${e.ref ?? "?"}` },
      timestamp,
    };
  }
  if (e.prefixo === "spam_complaint") {
    return {
      title: corta(`🔴 Ação — ${titulo}`, LIMITE_TITULO),
      description: corta(e.detail ?? "", LIMITE_DESCRICAO),
      color: COR.acao,
      timestamp,
    };
  }
  return {
    title: corta(`🔵 ${titulo}`, LIMITE_TITULO),
    description: corta(e.detail ?? "", LIMITE_DESCRICAO),
    color: COR.info,
    timestamp,
  };
}

type OneshotResultado = {
  ok: boolean; claimed: number; posted: number; discord_status: number;
  unclaimed?: number; error?: string; skipped?: string;
};

async function flushOneshot(webhook: string): Promise<OneshotResultado> {
  const { data, error } = await sb.rpc("ob_alert_oneshot_claim");
  if (error) return { ok: false, claimed: 0, posted: 0, discord_status: 0, error: msg(error) };
  const eventos: Oneshot[] = data ?? [];
  if (!eventos.length) return { ok: true, claimed: 0, posted: 0, discord_status: 204 };

  const r = await postDiscord(webhook, eventos.map(embedForOneshot));
  if (!r.ok) {
    const ids = eventos.slice(r.sent).map((e) => e.log_id);
    const { data: n, error: uerr } = await sb.rpc("ob_alert_oneshot_unclaim", { p_log_ids: ids });
    return {
      ok: false, claimed: eventos.length, posted: r.sent, discord_status: r.status,
      unclaimed: uerr ? 0 : (n ?? 0),
      ...(uerr ? { error: `unclaim falhou: ${msg(uerr)}` } : {}),
    };
  }
  return { ok: true, claimed: eventos.length, posted: r.sent, discord_status: r.status };
}

// ── resumo diário ────────────────────────────────────────────────────────────
type LinhaResumo = {
  alert_key: string; severity: string | null; title: string | null; detail: string | null;
  aberto_ha: string | null; source: string; tipo: string; idade_texto: string | null;
};

function montarResumo(alertas: LinhaResumo[], fontes: LinhaResumo[]) {
  const avisos = fontes.filter((f) => f.severity === "warn").map((f) =>
    `⚠️ ${f.title}: ${f.detail}. Os alertas podem estar desatualizados.`
  );
  const itens = alertas.map((a) => {
    const linha = `${rotuloSeveridade(a.severity)} · **${a.title ?? a.alert_key}** · aberto ${a.idade_texto ?? ""}`.trim();
    return a.detail ? `${linha}\n${corta(a.detail, LIMITE_DETALHE_RESUMO)}` : linha;
  });

  // corte: cabe o que couber em 4.096, e o resto vira "+N alertas não listados"
  const RESERVA = 40;
  const partes: string[] = [...avisos];
  let usados = partes.join("\n\n").length;
  let i = 0;
  for (; i < itens.length; i++) {
    const soma = (partes.length ? 2 : 0) + itens[i].length;
    const reserva = i < itens.length - 1 ? RESERVA : 0;
    if (usados + soma + reserva > LIMITE_DESCRICAO) break;
    partes.push(itens[i]);
    usados += soma;
  }
  const cortados = itens.length - i;
  if (cortados > 0) partes.push(`+${cortados} alerta${cortados === 1 ? "" : "s"} não listado${cortados === 1 ? "" : "s"}`);

  const n = alertas.length;
  const titulo = n > 0
    ? `📋 Resumo diário — ${n} alerta${n === 1 ? "" : "s"} aberto${n === 1 ? "" : "s"} há mais de 3 dias`
    : "📋 Resumo diário — a checagem dos alertas está atrasada";
  const rodape = "Última rodada boa · " + fontes.map((f) => `${f.title}: ${f.idade_texto ?? "?"}`).join(" · ");
  return {
    embed: {
      title: corta(titulo, LIMITE_TITULO),
      description: partes.join("\n\n"),
      color: COR.info,
      footer: { text: corta(rodape, 2048) },
      timestamp: new Date().toISOString(),
    },
    listados: i,
    cortados,
  };
}

async function resumo(webhook: string): Promise<Response> {
  const { data, error } = await sb.rpc("ob_alert_digest", { p_dias: 3 });
  if (error) return j({ ok: false, mode: "digest", error: msg(error) }, 500);
  const linhas: LinhaResumo[] = data ?? [];
  const alertas = linhas.filter((l) => l.tipo === "alerta");
  const fontes = linhas.filter((l) => l.tipo === "fonte");
  const atrasadas = fontes.filter((f) => f.severity === "warn").map((f) => f.source);
  if (!alertas.length && !atrasadas.length) {
    return j({ ok: true, mode: "digest", alertas: 0, posted: false, fontes_atrasadas: [] }, 200);
  }
  const { embed, listados, cortados } = montarResumo(alertas, fontes);
  const r = await postDiscord(webhook, [embed]);
  return j({
    ok: r.ok, mode: "digest", alertas: alertas.length, listados, cortados,
    fontes_atrasadas: atrasadas, posted: r.ok, discord_status: r.status,
  }, r.ok ? 200 : 502);
}

// ── portaria ─────────────────────────────────────────────────────────────────
Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const webhook = Deno.env.get("OB_ENGINE_ALERT_DISCORD_WEBHOOK") ?? Deno.env.get("DISCORD_WEBHOOK_URL") ?? "";
  if (!webhook) return j({ error: "nenhum webhook de Discord configurado" }, 500);

  // deno-lint-ignore no-explicit-any
  let body: any;
  try {
    body = await req.json();
  } catch (_e) {
    // a v17 tratava corpo inválido como rodada do cron; aqui ele é recusado (o cron manda sempre '{}')
    return j({ error: "corpo inválido: esperava um objeto JSON" }, 400);
  }
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return j({ error: "corpo inválido: esperava um objeto JSON" }, 400);
  }

  if (body.test === true) {
    const embed = {
      title: "🔔 Motor — teste de alerta",
      description: "Canal de alertas de saúde do MOTOR ob_* conectado. (mensagem de teste — edge ob-engine-alert)",
      color: 0x3498db,
      timestamp: new Date().toISOString(),
    };
    const r = await postDiscord(webhook, [embed]);
    return j({ ok: r.ok, test: true, posted: r.ok, discord_status: r.status });
  }

  if (body.mode === "event") {
    const os = await flushOneshot(webhook);
    // erro de RPC (claim ou unclaim) é defeito nosso; Discord recusando é 502
    const status = os.error ? 500 : os.ok ? 200 : 502;
    return j({ ok: os.ok, mode: "event", ...os }, status);
  }

  if (body.mode === "digest") return await resumo(webhook);

  if (body.mode !== undefined && body.mode !== null) {
    return j({ error: `modo desconhecido: ${String(body.mode).slice(0, 40)}` }, 400);
  }

  // ── rodada do cron: as duas fontes, isoladas, e depois a retentativa do disparo único ──
  const fontes: Record<string, FonteResultado> = {};
  for (const f of FONTES) fontes[f.nome] = await rodarFonte(webhook, f.nome, f.rpc);
  const lista = Object.values(fontes);
  const discordFalhou = lista.some((f) => f.discord_failed);
  // o Discord acabou de recusar: reivindicar evento para devolver em seguida seria churn puro
  const oneshot: OneshotResultado = discordFalhou
    ? { ok: false, claimed: 0, posted: 0, discord_status: 0, skipped: "discord_indisponivel" }
    : await flushOneshot(webhook);

  const marcaTransitoria = lista.some((f) => f.mark_error && f.mark_transitorio);
  const marcaConfig = lista.some((f) => f.mark_error && !f.mark_transitorio);
  const defeitoNosso = lista.some((f) => f.error || f.undo_error) || marcaConfig || !!oneshot.error;
  const status = defeitoNosso ? 500 : marcaTransitoria ? 503 : (discordFalhou || !oneshot.ok) ? 502 : 200;
  return j({
    ok: status === 200,
    transitions: lista.reduce((s, f) => s + f.transitions, 0),
    fontes,
    oneshot,
  }, status);
});
