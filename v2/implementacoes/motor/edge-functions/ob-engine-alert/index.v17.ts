// ob-engine-alert — saúde do MOTOR ob_* (não warm-up) E ciclo de vida das rotinas de
// engajamento. Duas faixas no MESMO endpoint, porque a tarefa 8.0 não cria edge nem
// cron: ela reusa este e o jobid 38.
//
//   {}              ← cron ob_engine_alert (jobid 38, */15): chama
//                     ob_engine_alert_reconcile() e posta SÓ as transições
//                     notify=true (abrir/recuperar), modelo "caiu -> voltou", sem
//                     spam por ciclo. Em seguida varre os eventos de ciclo de vida
//                     que ainda não chegaram ao Discord — é a RETENTATIVA da faixa 2.
//   {mode:'event'}  ← disparo imediato, vindo de ob_eng_lifecycle_log por pg_net no
//                     ato do gesto (ativar/pausar/parar/encerrar-por-duração). NÃO
//                     roda reconcile: ciclo de vida não é condição aberta/fechada.
//   {test:true}     ← embed de teste; valida o canal sem depender de haver problema.
//
// O corpo do modo de evento NÃO carrega o evento. Quem sabe o que postar é o banco:
// a edge chama ob_eng_lifecycle_claim(), que reivindica (posted_at=now()) as linhas
// pendentes de ob_alert_log e as devolve. Três consequências de projeto:
//   1. o embed é SEMPRE igual à auditoria — não existe caminho em que o Discord diga
//      uma coisa e a tabela outra;
//   2. disparo imediato e varredura de retentativa são a MESMA operação;
//   3. a idempotência fica num lugar só (a claim, com `for update skip locked`), então
//      duas invocações simultâneas não postam o mesmo embed duas vezes.
//
// Falhas de envio individuais (do motor) seguem registradas com notify=false e NÃO
// postadas; falha individual de REAÇÃO também não posta — só o agregado por limiar
// (eng_error), que é condição da faixa 1. Notificação por reação está fora do escopo.
//
// Gate x-li-secret == LI_PUSH_SECRET. Canal: OB_ENGINE_ALERT_DISCORD_WEBHOOK
// (default DISCORD_WEBHOOK_URL).
//
// Robustez, nas duas faixas: se o Discord falhar, desfaz o que não foi postado — as
// ABERTURAS saem de ob_alert_state (a condição reabre no próximo ciclo) e os eventos
// voltam para a fila por ob_eng_lifecycle_unclaim (o próximo ciclo reenvia). Nenhum
// alerta é perdido por um 502 do Discord — nem por um reset de conexão, que é como o
// Discord costuma "cair" visto daqui: o fetch LANÇA, e por isso ele está dentro de um
// try/catch que devolve falha em vez de deixar o throw matar a request antes do
// desfazer. E o desfazer é PARCIAL por lote: o que o Discord já aceitou fica postado,
// senão o ciclo seguinte duplicaria esses embeds.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
function j(o: unknown, s = 200): Response {
  return new Response(JSON.stringify(o), { status: s, headers: { "Content-Type": "application/json" } });
}

// Devolve também `sent`: QUANTOS embeds o Discord aceitou antes de falhar. Sem esse
// número, uma falha no 2º lote de 10 fazia o chamador desfazer TUDO — e o ciclo
// seguinte repostava os 10 que o Discord já tinha aceito (duplicado no canal, que é o
// oposto exato do "caiu -> voltou"). Quem desfaz só desfaz o que não saiu.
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
        // sem timeout, um Discord que aceita a conexão e não responde prende a edge
        // até o limite da plataforma. 15s é o mesmo teto que a unipile-push usa.
        signal: AbortSignal.timeout(15000),
      });
    } catch (_e) {
      // O `fetch` LANÇA em falha de rede (reset, DNS, TLS, timeout) — e "o Discord
      // caiu", visto de dentro de uma edge, é quase sempre este caminho, não um 5xx.
      // Sem este catch o throw subia, matava a request em 500 e o chamador nunca
      // executava o desfazer: a abertura ficava em ob_alert_state sem ter sido
      // postada (e não reabria) e o evento de ciclo de vida ficava com posted_at
      // carimbado sem embed nenhum — a auditoria afirmando uma entrega que não houve.
      return { ok: false, status: 0, sent };
    }
    if (!res.ok) return { ok: false, status: res.status, sent };
    sent += chunk.length;
  }
  return { ok: true, status: 204, sent };
}

function embedFor(t: any) {
  if (t.transition === "recover") {
    return { title: `🟢 Recuperado — ${t.title}`, description: t.detail ?? "", color: 0x2ecc71, timestamp: new Date().toISOString() };
  }
  const isErr = t.severity === "error";
  return {
    title: `${isErr ? "🔴" : "🟡"} ${t.title}`,
    description: t.detail ?? "",
    color: isErr ? 0xe74c3c : 0xf1c40f,
    timestamp: new Date().toISOString(),
  };
}

// ── faixa 2: ciclo de vida (one-shot) ────────────────────────────────────────
type Claimed = {
  log_id: number; evento: string; routine_id: string | null;
  alert_key: string; title: string; detail: string | null; ts: string;
};

// Um ícone por gesto. A cor é sempre azul/info: começar, pausar e encerrar uma rotina
// não são problemas — são decisões. Vermelho e amarelo são da faixa 1.
const LIFECYCLE_ICON: Record<string, string> = {
  activated: "▶️",
  paused: "⏸️",
  stopped: "⏹️",
  completed: "🏁",
};

function embedForEvent(e: Claimed) {
  return {
    title: `${LIFECYCLE_ICON[e.evento] ?? "🔵"} ${e.title}`,
    description: e.detail ?? "",
    color: 0x3498db,
    // a rotina no rodapé é o que torna o embed acionável: é por ela que se pede o
    // status — e, sem desfazer automático, a lista do que já foi curtido.
    footer: { text: `rotina ${e.routine_id ?? "?"}` },
    // quando o gesto ACONTECEU, não quando o embed saiu: um evento entregue na
    // retentativa tem de contar a hora verdadeira.
    timestamp: e.ts ?? new Date().toISOString(),
  };
}

type LifecycleResult = {
  ok: boolean; claimed: number; posted: number;
  discord_status: number; unclaimed?: number; error?: string;
};

async function flushLifecycle(webhook: string): Promise<LifecycleResult> {
  // supabase-js NÃO lança em erro de PostgREST — devolve {data:null,error}. Conferir.
  const { data, error } = await sb.rpc("ob_eng_lifecycle_claim");
  if (error) {
    return { ok: false, claimed: 0, posted: 0, discord_status: 0, error: String(error.message ?? error) };
  }
  const events: Claimed[] = data ?? [];
  if (!events.length) return { ok: true, claimed: 0, posted: 0, discord_status: 204 };

  const r = await postDiscord(webhook, events.map(embedForEvent));
  if (!r.ok) {
    // só o que NÃO saiu volta para a fila; o que o Discord aceitou fica postado.
    const ids = events.slice(r.sent).map((e) => e.log_id);
    const { data: n, error: uerr } = await sb.rpc("ob_eng_lifecycle_unclaim", { p_log_ids: ids });
    return {
      ok: false, claimed: events.length, posted: r.sent, discord_status: r.status,
      unclaimed: uerr ? 0 : (n ?? 0),
      ...(uerr ? { error: `unclaim falhou: ${String(uerr.message ?? uerr)}` } : {}),
    };
  }
  return { ok: true, claimed: events.length, posted: r.sent, discord_status: r.status };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret || req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const webhook = Deno.env.get("OB_ENGINE_ALERT_DISCORD_WEBHOOK") ?? Deno.env.get("DISCORD_WEBHOOK_URL") ?? "";
  if (!webhook) return j({ error: "nenhum webhook de Discord configurado" }, 500);

  const body = await req.json().catch(() => ({} as any));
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

  // ── modo de evento: só a faixa 2, chamado no ato do gesto ──────────────────
  if (body.mode === "event") {
    const lc = await flushLifecycle(webhook);
    // erro de RPC (nada reivindicado) é 500: é defeito nosso, não do Discord.
    if (lc.error && lc.claimed === 0) return j({ ok: false, mode: "event", ...lc }, 500);
    return j({ ok: lc.ok, mode: "event", ...lc }, lc.ok ? 200 : 502);
  }

  // ── ciclo do cron: reconcile + varredura de retentativa do ciclo de vida ───
  const { data: transitions, error } = await sb.rpc("ob_engine_alert_reconcile");
  if (error) return j({ error: String(error.message ?? error) }, 500);
  const all: any[] = transitions ?? [];
  const notifiable = all.filter((t) => t.notify);

  let discordStatus = 204;
  if (notifiable.length) {
    const r = await postDiscord(webhook, notifiable.map(embedFor));
    discordStatus = r.status;
    if (!r.ok) {
      // rollback das aberturas NÃO POSTADAS -> reabrem no próximo ciclo (não perde
      // alerta). `slice(r.sent)` é o que impede desfazer uma abertura cujo embed o
      // Discord já aceitou — isso a reabriria e ela seria postada DUAS vezes.
      const openedKeys = notifiable.slice(r.sent)
        .filter((t) => t.transition === "open").map((t) => t.alert_key);
      if (openedKeys.length) await sb.from("ob_alert_state").delete().in("alert_key", openedKeys);
      // e NÃO tenta a faixa 2: o Discord acabou de recusar, então reivindicar evento
      // para devolver em seguida seria churn puro. A fila espera o próximo ciclo.
      return j({
        ok: false, posted: r.sent, discord_status: r.status,
        rolled_back_open: openedKeys.length,
        lifecycle_skipped: "discord_indisponivel",
      }, 502);
    }
  }

  const lc = await flushLifecycle(webhook);
  return j({
    ok: lc.ok,
    transitions: all.length,
    notified: notifiable.length,
    discord_status: discordStatus,
    lifecycle: lc,
    ...(notifiable.length ? { transitions_posted: notifiable } : {}),
  }, lc.ok ? 200 : 502);
});
