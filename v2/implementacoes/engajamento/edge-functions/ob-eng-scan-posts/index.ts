// =============================================================================
// ob-eng-scan-posts — Edge Function (tarefa 4.0)
// Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
//
// Varredura + triagem dos posts de UM lead de uma rotina de engajamento:
//   1. resolve o provider_id do lead (cache em ob_eng_targets.provider_id)
//   2. lista os posts AUTORADOS pelo perfil          (Unipile v1, paginado)
//   3. descarta o que ja passou por aqui             (ledger + cache de triagem)
//   4. tria o que sobrou por IA                      (OpenRouter, se screen_enabled)
//   5. grava candidatos em ob_eng_post_candidates    (fila que o 6.0 vai consumir)
//   6. grava reprovados como screened_out no ledger  (via ob_eng_record_action)
//
// Chamada por: ob_eng_tick() (tarefa 6.0) via pg_net. Gate x-li-secret, igual a
// unipile-push — verify_jwt=false, falha fechada no header.
//
// v3/v4/v5 (09/09) — correcoes das DUAS rodadas de review da 4.0:
//   - locked_at e liberado TAMBEM nos erros e no catch-all. Antes, um
//     LI_PUSH_SECRET rotacionado (ou uma RPC fora do ar) travava todos os alvos
//     em silencio, e o contrato ainda dizia para a 6.0 nao compensar.
//   - o teto por lead passou a ser aplicado DEPOIS do dedup. Antes, 3 posts ja
//     triados consumiam a cota e os seguintes nunca eram avaliados — e como
//     screened_out nao mexe em reactions_done, o lead ficava assim para sempre.
//   - 401/403 do provedor grita (502 + console.error) em vez de virar no-op.
//   - o cache de triagem invalida quando o modelo muda ou o prompt e editado.
//   - post sem texto deixou de virar screened_out permanente.
//   - lead que so tem repost ganha sentinela propria (antes sumia no RF-14).
//   - resposta ilegivel do LLM agora diz a FORMA da resposta (v4).
//   - v5: candidato ja na fila passa a consumir o teto do lead (antes, um lead
//     com 3 candidatos de ontem ganhava mais 3 hoje: 6 para um teto de 3, e
//     triagem paga que nunca seria usada);
//   - v5: cache de triagem falha FECHADA quando o veredito nao tem modelo ou data.
//
// v6 (11/09) — trava de ANO VIGENTE, decidida depois do 1o dia da piloto:
//   - post publicado antes de 1o de janeiro do ano corrente (no fuso da conta), ou
//     sem data, nao e elegivel, nem como backfill. O corte vem da RPC
//     ob_eng_post_min_posted_at, o mesmo dono que o tick usa no lote de reacao;
//   - sem o corte a varredura nao roda (falha fechada, antes de chamar a Unipile).
//
// >>> A REGRA QUE MANDA EM TODO ESTE ARQUIVO
// O RF-11 saiu do escopo do v1 em 2026-09-09: esta instancia da Unipile NAO TEM
// rota de remocao de reacao (11 formas testadas na 3.6b, todas 404 de rota
// inexistente). Consequencia direta: esta triagem e a UNICA barreira antes de um
// ato publico e PERMANENTE. Nao existe "curte agora e a gente tira depois".
// Toda duvida aqui se resolve para o lado de NAO liberar — um screened_out custa
// nada, uma curtida errada custa uma ida manual ao LinkedIn (se alguem lembrar).
//
// >>> DUAS TABELAS, DOIS PAPEIS (nao troque)
//   ob_eng_actions         = o que ACONTECEU. Sagrado, irreversivel, e a lista de
//                            remocao manual do RF-14. So escrito por
//                            ob_eng_record_action (contrato #16).
//   ob_eng_post_candidates = o que foi VISTO e AVALIADO. Derivado, recomputavel
//                            por uma revarredura. Fila do tick + cache do LLM.
//
// >>> post_id E SEMPRE O social_id ("urn:li:activity:...")
// O LinkedIn expoe varios ids para o mesmo post e so o social_id vale em
// interacao (contrato #13). Gravar o `id` curto racharia o UNIQUE(target_id,
// post_id) e o MESMO post seria curtido duas vezes — sem rota de remocao para
// corrigir. Desde a migration 006 o banco tambem recusa (CHECK urn:li:%), mas o
// filtro comeca aqui: post sem social_id nao vira candidato.
// =============================================================================
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// v20 (21/12/2026) — tarefa 13.0 de prd-alertas-acionaveis, etapa B2 (13.4): a triagem passa a REGISTRAR cada chamada ao
// OpenRouter em ob_ia_chamadas (bloco "IA registro" abaixo). A decisao nao muda: toda falha do LLM continua transitoria
// (nada gravado, a proxima varredura tenta de novo). ref_id = ob_eng_targets.id; acao = eng-screen-post-v1.
// Rollback: ob-eng-scan-posts.v19.rollback.ts (o publicado ate 21/12).
// v21 (21/12/2026) — review B2, MI1: o log e o erro da triagem ilegivel nao citam mais a resposta do modelo (SyntaxError
// vira "json_invalido"). Rollback: ob-eng-scan-posts.v20.rollback.ts.
const EDGE_IA = "ob-eng-scan-posts";
const SCREEN_MAX_TOKENS = 300;


// --- limites de leitura -------------------------------------------------------
// Listar posts consome quota de LEITURA da conta Unipile — a mesma conta que
// manda convite de verdade em campanha ao vivo. O teto real e o next_poll_at
// (<=1 varredura por lead por dia); estes numeros so evitam que UMA varredura
// vare o historico inteiro de alguem que posta muito.
const POSTS_PAGE_LIMIT = 10;
const MAX_PAGES        = 3;
const HTTP_TIMEOUT_MS  = 20000;

// LGPD (contrato #9): o texto do post nao e persistido em lugar nenhum nosso, e
// vai para o OpenRouter com data_collection:"deny" (ver screenPost) — "morre na
// edge" so vale se o processador tambem nao guardar. So o rotulo curto e gravado,
// e o CHECK do banco corta em 280.
const POST_TEXT_MAX = 2000;
const SUMMARY_MAX   = 280;
const REASON_MAX    = 120;

// Ritmo da varredura. Sucesso: proxima em 20-24h (garante <=1/lead/dia e espalha
// os leads em vez de amontoar todos no mesmo minuto). Erro transitorio: 2h, o
// mesmo backoff que o unipile-push usa.
const NEXT_POLL_BASE_H    = 20;
const NEXT_POLL_JITTER_H  = 4;
const NEXT_POLL_RETRY_H   = 2;

const SCREEN_PROMPT_ID = "eng-screen-post-v1";

// Fallback do prompt de triagem. O texto de verdade vive em `prompts`
// (migration 007) para poder ser calibrado sem deploy — com o RF-11 fora, mexer
// na unica barreira nao pode depender de um deploy de edge. Este espelho existe
// para o caso da linha sumir: sem ele a triagem cairia, e triagem caida com
// screen_enabled ligado nao pode virar "libera tudo".
const SCREEN_PROMPT_FALLBACK = `
Você é um filtro de segurança de conteúdo para uma empresa de tecnologia B2B.
Analise a publicação do LinkedIn abaixo e decida se é seguro que nossa empresa
reaja publicamente a ela (curtir/reagir) a partir do perfil de um funcionário.

CONTEXTO QUE MUDA A SUA DECISÃO: a reação é IRREVERSÍVEL. Na dúvida, REPROVE.

Retorne SOMENTE JSON válido, sem markdown:
{"safe": true|false, "screen_reason": "string curta ou null", "post_summary": "1 frase neutra"}

safe=false para: política, guerra/geopolítica, religião, discriminação, morte ou
luto, doença, controvérsia trabalhista, saúde mental, crítica a empresas de
tecnologia, desabafo pessoal, pedido de vaga, polêmica pública, off-topic B2B, ou
qualquer post que você não entendeu bem o suficiente para julgar.

safe=true para: conquista profissional, carreira, liderança, inovação, tecnologia,
engenharia, case de negócio, produto, mercado, evento corporativo.

PUBLICAÇÃO:
{{post_text}}
`.trim();

// DOIS testes reais decidiram este valor, em 2026-09-09 — nao troque de memoria:
//   1) o google/gemini-2.0-flash-001 (default da coluna prompt_configs.llm_model
//      e modelo citado na li-screen-post) FOI RETIRADO do OpenRouter: 404.
//      Config no banco nao e prova de que o provedor ainda serve o modelo.
//   2) o google/gemini-3.8-flash existe e responde, mas COM data_collection:deny
//      devolve 200 com corpo sem JSON — triagem ilegivel, veredito nenhum. O
//      openai/gpt-4o-mini responde JSON valido na mesma chamada, e e o modelo que
//      este projeto ja usa para analise (li-profile-digest-v1).
// Antes de mudar: rode a varredura de verdade e confira llm_calls/llm_errors.
const SCREEN_MODEL_FALLBACK = "openai/gpt-4o-mini";

// =============================================================================
// Helpers puros (sem I/O) — sao eles que os testes unitarios exercitam
// =============================================================================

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
function clip(s: unknown, max: number): string | null {
  const t = s == null ? "" : String(s).trim();
  if (!t) return null;
  return t.length <= max ? t : t.slice(0, max);
}

// Mesma classificacao do unipile-push (contrato do motor: transiente x permanente).
export function classifyLiError(status: number, data: any): "transient" | "permanent" | "unknown" {
  const type = String(data?.type ?? "").toLowerCase();
  if (type.includes("cannot_invite_attendee") || type.includes("already_invited")
      || type.includes("no_connection") || type.includes("not_first_degree")) return "permanent";
  if (type.includes("cannot_resend_yet") || type.includes("disconnected")
      || status === 429 || status >= 500) return "transient";
  return "unknown";
}

// RF-15: "sem acao nao e erro". Traduz o erro do provedor para uma das sentinelas
// que ob_eng_targets.error_reason aceita (CHECK da 2.0, contrato #4).
//
// 401/403 CRU NAO ENTRA AQUI, pelo mesmo motivo documentado no unipile-push: seria
// a chave UNIPILE_API_KEY da edge errada/rotacionada — erro de configuracao GLOBAL,
// que tem de gritar. Quem faz o barulho e isGlobalAuthError, logo abaixo.
export function scanSentinel(status: number, data: any): string | null {
  const s = (String(data?.type ?? "") + " " +
             String(data?.message ?? data?.detail ?? data?.title ?? "")).toLowerCase();
  if (s.includes("disconnected") || s.includes("credentials_expired")
      || s.includes("unauthorized_account") || s.includes("account_mismatch")) {
    return "account_unavailable";
  }
  if (status === 404 || s.includes("not_found") || s.includes("user_not_found")) {
    return "profile_not_found";
  }
  return null;
}

// v3: 401/403 que o provedor NAO atribuiu a uma conta especifica e problema da
// NOSSA chave, nao do lead. Devolver 200 "no-op" nesse caso era o pior dos
// mundos: a rotina inteira parava de produzir candidato e o painel mostrava tudo
// verde, lead por lead, com +24h de adiamento. Agora vira 502 e console.error.
export function isGlobalAuthError(status: number, data: any): boolean {
  if (status !== 401 && status !== 403) return false;
  return scanSentinel(status, data) === null;
}

// v3: um veredito em cache so vale enquanto a barreira for A MESMA. Trocar o
// modelo ou editar o prompt (que e o motivo declarado de o prompt viver no banco)
// invalida o que a barreira antiga julgou — senao calibrar a triagem so afetaria
// posts ineditos, e o contrato #26 seria mentira na pratica.
export function cacheStillValid(hit: any, model: string, promptUpdatedAt: string | null): boolean {
  if (!hit) return false;
  // FALHA FECHADA (v5): veredito sem modelo ou sem data e veredito orfao — nao da
  // para afirmar que a barreira era a mesma. Revalidar custa uma chamada de LLM;
  // confiar num orfao custa uma curtida publica e permanente. A versao anterior
  // deixava passar quando os campos eram nulos, que e o pior default possivel
  // justamente na unica barreira do sistema.
  if (!hit.screen_model || hit.screen_model !== model) return false;
  if (!hit.screened_at) return false;
  if (promptUpdatedAt && Date.parse(hit.screened_at) < Date.parse(promptUpdatedAt)) return false;
  return true;
}

export type ScanPost = {
  post_id: string | null;     // social_id (urn:li:activity:...)
  short_id: string | null;    // id curto — SO para log/diagnostico, nunca gravado
  post_url: string | null;
  text: string | null;
  posted_at: string | null;   // ISO
  is_repost: boolean;
  can_react: boolean;
  author_id: string | null;
};

// Normaliza o objeto Post da Unipile v1. Campos conferidos na doc em 2026-09-09:
// social_id / id / share_url / text / parsed_datetime / is_repost /
// permissions.can_react / author.id.
export function normalizePost(raw: any): ScanPost {
  const social = raw?.social_id ?? null;
  return {
    post_id:   typeof social === "string" && social.startsWith("urn:li:") ? social : null,
    short_id:  raw?.id != null ? String(raw.id) : null,
    post_url:  raw?.share_url ?? null,
    text:      clip(raw?.text ?? raw?.description ?? "", POST_TEXT_MAX),
    posted_at: raw?.parsed_datetime ?? null,
    is_repost: raw?.is_repost === true,
    // ausencia de permissions nao e proibicao: so `false` explicito bloqueia.
    can_react: raw?.permissions?.can_react !== false,
    author_id: raw?.author?.id ?? null,
  };
}

export type PickOpts = {
  since: string | null;      // entrada do lead na rotina: daqui pra frente e "post novo"
  backfillRecent: number;    // Q3: quantos posts ANTERIORES a isso valem
  providerId: string | null;
  // v6: trava de ANO VIGENTE. Post publicado antes deste instante, ou sem data, nao e
  // elegivel, nem como backfill. Vem do banco (ob_eng_post_min_posted_at). Ausente =
  // sem trava, o que so os testes das outras regras usam: o handler NUNCA chama sem
  // ela e falha fechado se o banco nao responder.
  minPostedAt?: string | null;
};

// Escolhe o que vale a pena olhar. Descarta ANTES de gastar LLM e antes de gravar
// qualquer coisa — os quatro descartes abaixo sao de graca e nao merecem linha em
// tabela nenhuma: sao propriedades do post, reavaliadas a cada varredura.
//
// v3: NAO aplica mais o teto por lead. O corte agora e no handler, DEPOIS do
// dedup: cortar aqui fazia posts ja triados consumirem a cota e os seguintes
// nunca serem avaliados — e como screened_out nao mexe em reactions_done, o lead
// ficava travado nesse estado para sempre.
export function pickPosts(posts: ScanPost[], opts: PickOpts) {
  const skipped = { no_social_id: 0, repost: 0, cannot_react: 0, other_author: 0, before_year: 0 };
  const usable: ScanPost[] = [];
  const minMs = opts.minPostedAt != null ? Date.parse(opts.minPostedAt) : null;
  // Falha fechada: um corte ilegivel nao pode virar "sem trava".
  if (minMs !== null && !Number.isFinite(minMs)) throw new Error(`minPostedAt ilegivel: ${opts.minPostedAt}`);

  for (const p of posts) {
    // Sem social_id nao da para interagir com seguranca (contrato #13).
    if (!p.post_id) { skipped.no_social_id++; continue; }
    // ESCOLHA DELIBERADA, nao propriedade da plataforma: descartamos TODO repost.
    // No reshare puro, reagir manda a reacao para o post ORIGINAL — quem recebe a
    // notificacao e o autor original, nao o nosso lead, e ainda curtimos em
    // publico o conteudo de um terceiro que nunca foi triado. No repost COM
    // comentario o post e do lead e a notificacao chegaria nele; mesmo assim
    // ficamos de fora, porque o `is_repost` da Unipile nao distingue os dois e,
    // sem desfazer, errar para o lado errado e permanente.
    if (p.is_repost) { skipped.repost++; continue; }
    if (!p.can_react) { skipped.cannot_react++; continue; }
    // So exigimos autoria quando os DOIS ids existem (a doc mostra author.id null
    // em pagina de empresa). Sem isso, um id ausente derrubaria o lead inteiro.
    if (opts.providerId && p.author_id && p.author_id !== opts.providerId) {
      skipped.other_author++; continue;
    }
    // v6: trava de ANO VIGENTE, depois dos descartes que ja existiam (os contadores
    // antigos seguem contando o mesmo). Sem data nao da para provar o ano: fica fora.
    if (minMs !== null) {
      const t = p.posted_at ? Date.parse(p.posted_at) : NaN;
      if (!Number.isFinite(t) || t < minMs) { skipped.before_year++; continue; }
    }
    usable.push(p);
  }

  const ts = (p: ScanPost) => (p.posted_at ? Date.parse(p.posted_at) : NaN);
  usable.sort((a, b) => (ts(b) || 0) - (ts(a) || 0));

  const sinceMs = opts.since ? Date.parse(opts.since) : NaN;
  const isFresh = (p: ScanPost) => {
    const t = ts(p);
    if (!Number.isFinite(t)) return false;              // sem data => trata como antigo
    if (!Number.isFinite(sinceMs)) return true;
    return t >= sinceMs;
  };

  const fresh = usable.filter(isFresh);
  const old   = usable.filter((p) => !isFresh(p));

  // RF-05 + Q3: TODOS os posts novos desde a entrada do lead na rotina, mais os
  // N mais recentes que ja existiam (backfill). O backfill e uma janela fixa, nao
  // uma fila: se aquele post for reprovado, nao descemos para o proximo — cavar
  // historico atras de algo curtivel e exatamente o comportamento que a ausencia
  // de desfazer desaconselha.
  const chosen = [...fresh, ...old.slice(0, Math.max(0, opts.backfillRecent))];
  chosen.sort((a, b) => (ts(b) || 0) - (ts(a) || 0));

  return { chosen, skipped, usable: usable.length, sawOld: old.length > 0 };
}

export function parseScreening(raw: string): { safe: boolean; screen_reason: string | null; post_summary: string | null } {
  // O modelo as vezes devolve JSON dentro de cerca ```json apesar do
  // response_format. Extrai o primeiro objeto e falha alto se nao houver — quem
  // chama trata como erro transitorio e NAO grava veredito.
  const t = String(raw ?? "").trim().replace(/^```(?:json)?/i, "").replace(/```$/, "").trim();
  const start = t.indexOf("{");
  const end   = t.lastIndexOf("}");
  if (start < 0 || end <= start) throw new Error("resposta do LLM sem JSON");
  const o = JSON.parse(t.slice(start, end + 1));
  if (typeof o?.safe !== "boolean") throw new Error("resposta do LLM sem campo safe booleano");
  return {
    safe: o.safe,
    screen_reason: clip(o.screen_reason, REASON_MAX),
    post_summary:  clip(o.post_summary, SUMMARY_MAX),
  };
}

export function nextPollAt(kind: "ok" | "retry", now = Date.now()): string {
  const h = kind === "retry"
    ? NEXT_POLL_RETRY_H
    : NEXT_POLL_BASE_H + Math.random() * NEXT_POLL_JITTER_H;
  return new Date(now + h * 3600 * 1000).toISOString();
}

// =============================================================================
// Handler
// =============================================================================
export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);

  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return j({ error: "varredura desabilitada: configure LI_PUSH_SECRET" }, 403);
  if (req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);

  const key = Deno.env.get("UNIPILE_API_KEY");
  if (!key) return j({ error: "UNIPILE_API_KEY ausente" }, 500);

  const body = await req.json().catch(() => ({} as any));
  const { routine_id, target_id, lead_id } = body;
  if (!routine_id || !target_id || !lead_id) {
    return j({ error: "exige routine_id, target_id e lead_id" }, 400);
  }
  const dryRun = body.dry_run === true;

  const B = apiBase();
  const H: Record<string, string> = { "X-API-KEY": key, accept: "application/json" };
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // supabase-js NAO lanca em erro do PostgREST — devolve {data:null,error}.
  const must = <T,>(r: { data: T; error: any }, what: string): T => {
    if (r.error) throw new Error(`${what}: ${r.error.message}`);
    return r.data;
  };

  // >>> TODA saida COM ALVO CONHECIDO passa por aqui e libera o locked_at —
  // inclusive erro, 409, 502 e o catch-all. Quem trava o alvo e o ob_eng_tick
  // (6.0) antes de chamar; um caminho que esquecesse de destravar tiraria aquele
  // lead da rotina em silencio, para sempre.
  //
  // As guardas que rodam ANTES de ler o corpo (405, 403, 401, 500, 400) nao tem
  // target_id — nao podem destravar. Por isso a 6.0 TEM de manter um reclaim por
  // tempo (`locked_at < now() - interval '15 minutes'`), como o li_tick e o
  // claim_outbound_batch_v1 ja fazem. Ele cobre tambem a edge morrer no meio
  // (timeout, deploy, OOM), quando NENHUMA linha daqui roda.
  // Nao troque o reclaim por confianca nesta funcao.
  const unlock = async (patch: Record<string, unknown> = {}) => {
    if (dryRun) return;
    try { await touchTarget(sb, target_id, { locked_at: null, ...patch }); }
    catch (e) { console.error("ob-eng-scan-posts: falha ao destravar o alvo:", String(e)); }
  };

  try {
    // ── 1. Estado: rotina + alvo ─────────────────────────────────────────────
    const tgt: any = must(await sb.from("ob_eng_targets")
      .select("id, routine_id, lead_id, status, assigned_account_id, provider_id, reactions_done, error_reason, created_at")
      .eq("id", target_id).maybeSingle(), "ob_eng_targets");
    if (!tgt) return j({ error: "target_id nao encontrado" }, 404);   // nada a destravar
    if (tgt.routine_id !== routine_id || tgt.lead_id !== lead_id) {
      await unlock();
      return j({ error: "target nao pertence a essa rotina/lead" }, 409);
    }

    const rot: any = must(await sb.from("ob_eng_routines")
      .select("id, status, screen_enabled, max_per_lead, backfill_recent")
      .eq("id", routine_id).maybeSingle(), "ob_eng_routines");
    if (!rot) { await unlock(); return j({ error: "routine_id nao encontrado" }, 404); }

    // PARADA DE EMERGENCIA (RF-10). O pg_net drena em rajada DEPOIS do cron (~2min
    // medido), entao quando o usuario pausa ja existem chamadas na fila. Varrer nao
    // toca no prospect, mas GERA CANDIDATO — e candidato de rotina pausada e o
    // comeco de uma curtida que ninguem autorizou. Corta aqui.
    if (rot.status !== "active") { await unlock(); return j({ ok: true, noop: `routine_${rot.status}` }); }
    if (tgt.status !== "active") { await unlock(); return j({ ok: true, noop: `target_${tgt.status}` }); }

    // RF-06: a conta e a do lead, fixa. Nula = janela transitoria da
    // redistribuicao (RF-12) — nao e autorizacao para usar qualquer conta.
    // Reagenda junto: sem isso o next_poll_at fica no passado e o tick rechama
    // este lead a cada ciclo, indefinidamente.
    const accountId = tgt.assigned_account_id;
    if (!accountId) {
      await unlock({ next_poll_at: nextPollAt("retry") });
      return j({ ok: true, noop: "no_assigned_account" });
    }

    // RF-12: a conta pode ter saido da rotina entre a carga e agora. Ler posts por
    // uma conta que o usuario tirou queima quota de um perfil que ele removeu de
    // proposito. (Se a conta esta ativa em li_senders e assunto da HORA DE REAGIR
    // — quem checa e o unipile-push, o ultimo ponto de corte antes do LinkedIn.
    // Contrato #32: nao duplique essa checagem aqui.)
    const acct: any = must(await sb.from("ob_eng_accounts")
      .select("is_active").eq("routine_id", routine_id)
      .eq("unipile_account_id", accountId).maybeSingle(), "ob_eng_accounts");
    if (!acct || acct.is_active === false) {
      await unlock({ next_poll_at: nextPollAt("retry") });
      return j({ ok: true, noop: "account_not_in_routine" });
    }

    // Teto por lead (Q3). Aqui ele so decide SE vale varrer; QUANTOS posts triar e
    // decidido depois do dedup, mais abaixo.
    const remaining = Math.max(0, (rot.max_per_lead ?? 3) - (tgt.reactions_done ?? 0));
    if (remaining <= 0) {
      await unlock({ next_poll_at: nextPollAt("ok") });
      return j({ ok: true, noop: "lead_budget_exhausted", reactions_done: tgt.reactions_done });
    }

    // v6: trava de ANO VIGENTE. O corte vem do banco, no fuso da CONTA: um dono so
    // (ob_eng_post_min_posted_at), o mesmo que o tick aplica no lote de reacao. Pedido
    // ANTES de qualquer chamada a Unipile, e sem ele a varredura nao roda: must() estoura
    // e o catch-all destrava com retry. Corte ausente virando "sem trava" seria curtir
    // post de 2024 por causa de um soluco do PostgREST.
    const minPostedAt = must(
      await sb.rpc("ob_eng_post_min_posted_at", { p_account_id: accountId }),
      "ob_eng_post_min_posted_at") as string | null;
    if (!minPostedAt || !Number.isFinite(Date.parse(minPostedAt))) {
      throw new Error(`ob_eng_post_min_posted_at: corte de ano ilegivel (${minPostedAt})`);
    }

    // ── 2. provider_id (cache em ob_eng_targets) ─────────────────────────────
    // O linkedin_url vem SEMPRE de ob_leads, nunca do corpo da requisicao: o
    // provider_id resolvido fica em cache no alvo, e aceitar o url de quem chama
    // deixaria um chamador apontar o alvo para outro perfil. Mesma disciplina que
    // ja vale para o account_id (que vem de assigned_account_id, nao do corpo).
    let providerId: string | null = tgt.provider_id ?? null;
    if (!providerId) {
      const lead: any = must(await sb.from("ob_leads")
        .select("linkedin_url").eq("id", lead_id).maybeSingle(), "ob_leads");
      const linkedinUrl: string | null = lead?.linkedin_url ?? null;
      const ident = identFromUrl(linkedinUrl) ?? (linkedinUrl ? String(linkedinUrl) : null);
      if (!ident) {
        if (!dryRun) await noProfile(sb, target_id, "sem linkedin_url");
        return j({ ok: true, noop: "profile_not_found", reason: "sem linkedin_url" });
      }
      const r = await fetch(
        `${B}/users/${encodeURIComponent(ident)}?account_id=${encodeURIComponent(accountId)}&notify=false`,
        { headers: H, signal: AbortSignal.timeout(HTTP_TIMEOUT_MS) });
      const data: any = await r.json().catch(() => null);
      providerId = r.ok ? (data?.provider_id ?? data?.id ?? null) : null;

      if (!providerId) {
        if (isGlobalAuthError(r.status, data)) {
          console.error(`ob-eng-scan-posts: UNIPILE_API_KEY recusada (lookup ${r.status}) — erro GLOBAL de configuracao, nao deste lead`);
          await unlock({ next_poll_at: nextPollAt("retry") });
          return j({ ok: false, error: "unipile_auth", status: r.status }, 502);
        }
        const sentinel = scanSentinel(r.status, data);
        // Conta caida NAO e "perfil inexistente": marcar no_profile aqui tiraria
        // o lead da rotina por um problema que e da conta, e ninguem reverte isso
        // sozinho depois. Sentinela diferente, status preservado.
        if (sentinel === "account_unavailable") {
          await unlock({ error_reason: "account_unavailable", next_poll_at: nextPollAt("retry") });
          return j({ ok: true, noop: "account_unavailable", status: r.status });
        }
        const cls = classifyLiError(r.status, data);
        if (cls === "transient") {
          await unlock({ next_poll_at: nextPollAt("retry") });
          return j({ ok: true, noop: "lookup_transient", status: r.status, klass: cls });
        }
        if (!dryRun) await noProfile(sb, target_id, `lookup ${r.status}`);
        return j({ ok: true, noop: "profile_not_found", status: r.status });
      }
      if (!dryRun) await touchTarget(sb, target_id, { provider_id: providerId });
    }

    // ── 3. Listar posts (paginado) ───────────────────────────────────────────
    const raw: any[] = [];
    let cursor: string | null = null;
    let pages = 0;
    let sawOld = false;
    const since: string | null = tgt.created_at ?? null;

    while (pages < MAX_PAGES) {
      const qs = new URLSearchParams({ account_id: accountId, limit: String(POSTS_PAGE_LIMIT) });
      if (cursor) qs.set("cursor", cursor);
      const r = await fetch(`${B}/users/${encodeURIComponent(providerId)}/posts?${qs}`,
        { headers: H, signal: AbortSignal.timeout(HTTP_TIMEOUT_MS) });
      const data: any = await r.json().catch(() => null);
      pages++;

      if (!r.ok) {
        if (isGlobalAuthError(r.status, data)) {
          console.error(`ob-eng-scan-posts: UNIPILE_API_KEY recusada (posts ${r.status}) — erro GLOBAL de configuracao, nao deste lead`);
          await unlock({ next_poll_at: nextPollAt("retry") });
          return j({ ok: false, error: "unipile_auth", status: r.status }, 502);
        }
        const sentinel = scanSentinel(r.status, data);
        const kind = sentinel === "account_unavailable" || classifyLiError(r.status, data) === "transient"
          ? "retry" : "ok";
        await unlock({
          error_reason: sentinel ?? `err:posts ${r.status}`,
          next_poll_at: nextPollAt(kind as "ok" | "retry"),
        });
        // RF-15: nao e erro da rotina. 200 para o tick seguir com os outros leads.
        return j({ ok: true, noop: sentinel ?? "posts_fetch_failed", status: r.status, pages });
      }

      const items: any[] = data?.items ?? data?.data ?? (Array.isArray(data) ? data : []);
      raw.push(...items);
      cursor = data?.cursor ?? data?.paging?.cursor ?? data?.next_cursor ?? null;

      // Paramos assim que aparece um post ANTERIOR a entrada do lead — ou sem data,
      // que tratamos como antigo pelo mesmo motivo. Dali pra tras so existe
      // backfill, e o backfill e um post so; continuar paginando seria varrer o
      // historico da pessoa gastando quota de leitura de uma conta que tambem
      // manda convite em campanha ao vivo.
      const norm = items.map(normalizePost);
      const sinceMs = since ? Date.parse(since) : NaN;
      if (norm.some((p) => {
            const t = p.posted_at ? Date.parse(p.posted_at) : NaN;
            return !Number.isFinite(t) || (Number.isFinite(sinceMs) && t < sinceMs);
          })) { sawOld = true; }
      if (sawOld || !cursor || items.length === 0) break;
    }

    const posts = raw.map(normalizePost);
    const picked = pickPosts(posts, {
      since,
      backfillRecent: rot.backfill_recent ?? 1,
      providerId,
      minPostedAt,
    });

    if (posts.length === 0) {
      // RF-15: lead sem publicacao segue ATIVO — pode publicar amanha. So a
      // sentinela muda, e a view ob_eng_health le `no_posts` literalmente.
      await unlock({ error_reason: "no_posts", next_poll_at: nextPollAt("ok") });
      return j({ ok: true, noop: "no_posts", pages });
    }

    // Lead que so tem repost / post nao reagivel precisa de sentinela propria: sem
    // ela ele fica identico, no RF-14, a um lead saudavel que ainda nao teve post
    // triado — e os contadores de descarte morrem no corpo HTTP, que o pg_net
    // descarta. O CHECK de error_reason aceita o prefixo `err:`.
    // v6: vale tambem para quem so tem post de ANO ANTERIOR (skipped.before_year). Mesma
    // sentinela de proposito: para quem opera e o mesmo fato, nada curtivel agora.
    if (picked.usable === 0) {
      await unlock({ error_reason: "err:sem post elegivel", next_poll_at: nextPollAt("ok") });
      return j({ ok: true, noop: "no_eligible_posts", posts_seen: posts.length,
                 skipped: picked.skipped, pages, min_posted_at: minPostedAt });
    }

    // ── 4. O que ja passou por aqui ──────────────────────────────────────────
    // O dedup vem ANTES do corte pelo teto (v3): cortar antes fazia posts ja
    // triados consumirem a cota e os seguintes nunca serem avaliados.
    const allIds = picked.chosen.map((p) => p.post_id!) as string[];
    const known = new Map<string, string>();   // post_id -> status no ledger DESTE alvo
    const own = new Map<string, any>();        // veredito ja gravado por ESTE alvo
    const cached = new Map<string, any>();     // veredito de OUTRO alvo (cache cruzado)
    if (allIds.length) {
      const led: any[] = must(await sb.from("ob_eng_actions")
        .select("post_id, status").eq("target_id", target_id).in("post_id", allIds), "ob_eng_actions") ?? [];
      for (const a of led) known.set(a.post_id, a.status);

      const cnd: any[] = must(await sb.from("ob_eng_post_candidates")
        .select("post_id, target_id, screen_safe, screen_reason, post_summary, screen_model, screened_at")
        .in("post_id", allIds).not("screen_safe", "is", null), "ob_eng_post_candidates") ?? [];
      for (const c of cnd) {
        // O veredito DESTE alvo nao e "cache": e o registro original. Sem separar,
        // a revarredura reescrevia screen_source de `llm` para `cache` e avancava
        // screened_at — apagando quando e como a barreira decidiu, que e
        // justamente o que se quer saber ao auditar uma curtida.
        if (c.target_id === target_id) own.set(c.post_id, c);
        // Cache cruzado: o mesmo lead pode estar em duas rotinas e o post e o
        // mesmo objeto do LinkedIn — triar de novo seria pagar duas vezes.
        else if (!cached.has(c.post_id)) cached.set(c.post_id, c);
      }
    }

    const out = {
      candidates: [] as any[],
      screened_out: 0,
      already_known: 0,
      cache_hits: 0,
      llm_calls: 0,
      llm_errors: 0,
      no_text: 0,
      budget_deferred: 0,
    };

    const screen = rot.screen_enabled === true ? await loadScreenPrompt(sb) : null;

    // Separa o que ja esta resolvido do que precisa de decisao — e SO ENTAO aplica
    // o teto, sobre o que ainda pode consumir reacao.
    const pending: ScanPost[] = [];
    for (const p of picked.chosen) {
      const pid = p.post_id!;
      const ledStatus = known.get(pid);
      // Ja resolvido para ESTE alvo. `failed` NAO entra aqui de proposito — e
      // reacao que deu erro e vai ser retentada pelo tick: o candidato vale.
      if (ledStatus === "reacted" || ledStatus === "undone" || ledStatus === "screened_out") {
        out.already_known++; continue;
      }
      const mine = own.get(pid);
      if (mine && screen && cacheStillValid(mine, screen.model, screen.promptUpdatedAt)) {
        // Ja triado por nos e ainda valido: segue na fila, sem reescrever nada.
        if (mine.screen_safe === true) out.candidates.push({ post_id: pid, screen_safe: true, source: "stored" });
        continue;
      }
      pending.push(p);
    }

    // O teto vale sobre TUDO que pode virar reacao, nao so sobre o que ainda vai
    // ser triado: os candidatos `stored` que acabaram de entrar em out.candidates
    // ja ocupam vaga na fila. Sem descontar, um lead com 3 candidatos liberados de
    // ontem ganhava mais 3 hoje — 6 candidatos para um teto de 3, e 3 triagens
    // pagas que nunca seriam usadas, crescendo a cada varredura. E o mesmo erro do
    // M-1 espelhado: orcamento calculado sobre o conjunto errado.
    const budget = Math.max(0, remaining - out.candidates.length);
    if (pending.length > budget) {
      out.budget_deferred = pending.length - budget;
      pending.length = budget;
    }

    // ── 5. Triagem + gravacao ────────────────────────────────────────────────
    for (const p of pending) {
      const pid = p.post_id!;

      // Triagem desligada: o usuario abriu mao da barreira na criacao da rotina.
      if (!screen) {
        out.candidates.push({ post_id: pid, screen_safe: null, source: "disabled" });
        if (!dryRun) await upsertCandidate(sb, { routine_id, target_id, lead_id, p,
          safe: null, reason: null, summary: null, model: null, source: "disabled" });
        continue;
      }

      const hit = cached.get(pid);
      if (cacheStillValid(hit, screen.model, screen.promptUpdatedAt)) {
        out.cache_hits++;
        if (hit.screen_safe === false) {
          out.screened_out++;
          if (!dryRun) {
            await recordScreenedOut(sb, { routine_id, target_id, lead_id, accountId, p,
              reason: hit.screen_reason ?? "cache", summary: hit.post_summary ?? null });
            await upsertCandidate(sb, { routine_id, target_id, lead_id, p, safe: false,
              reason: hit.screen_reason ?? null, summary: hit.post_summary ?? null,
              model: hit.screen_model ?? null, source: "cache" });
          }
        } else {
          out.candidates.push({ post_id: pid, screen_safe: true, source: "cache" });
          if (!dryRun) await upsertCandidate(sb, { routine_id, target_id, lead_id, p, safe: true,
            reason: null, summary: hit.post_summary ?? null,
            model: hit.screen_model ?? null, source: "cache" });
        }
        continue;
      }

      // Post sem texto com triagem LIGADA: nao ha o que julgar, entao nao vira
      // candidato. Mas TAMBEM nao vira screened_out (v3): `screened_out` significa
      // "a barreira reprovou" e e praticamente permanente — a revarredura nunca
      // mais reavalia. Texto ausente pode ser soluco do provedor, o mesmo
      // transitorio que ja evitamos virar veredito na falha do LLM. Fica de fora
      // desta varredura, de graca, e a proxima reavalia.
      if (!p.text) { out.no_text++; continue; }

      if (dryRun) { out.candidates.push({ post_id: pid, screen_safe: "would_screen", source: "llm" }); continue; }

      let verdict: { safe: boolean; screen_reason: string | null; post_summary: string | null };
      try {
        verdict = await screenPost(screen, p.text, sb, target_id);
        out.llm_calls++;
      } catch (e) {
        // >>> A DISTINCAO QUE O CLAUDE.md MANDA FAZER
        // Falha do LLM e TRANSITORIA. Gravar screened_out aqui congelaria o post
        // para sempre (UNIQUE(target_id,post_id) + o filtro de ja-conhecidos la em
        // cima nunca mais o reavalia) — um timeout do OpenRouter viraria um
        // diagnostico permanente "conteudo reprovado", que e a mesma armadilha dos
        // dois bugs do poller IMAP. Nao grava nada: a proxima varredura tenta de
        // novo. E, ate la, o post nao vira candidato — falhar fechado.
        out.llm_errors++;
        // v21 (review B2, MI1): o SyntaxError do JSON.parse/r.json() (V8) cita um TRECHO da resposta, que pode citar o
        // post de um terceiro: sai so "json_invalido". As outras mensagens daqui sao frases fixas e podem sair.
        console.warn("ob-eng-scan-posts: triagem falhou (transitoria)", JSON.stringify({
          routine_id, target_id, post_id: pid, error: e instanceof SyntaxError ? "json_invalido" : String(e) }));
        continue;
      }

      if (verdict.safe) {
        out.candidates.push({ post_id: pid, screen_safe: true, source: "llm" });
        await upsertCandidate(sb, { routine_id, target_id, lead_id, p, safe: true,
          reason: null, summary: verdict.post_summary, model: screen.model, source: "llm" });
      } else {
        out.screened_out++;
        await recordScreenedOut(sb, { routine_id, target_id, lead_id, accountId, p,
          reason: verdict.screen_reason ?? "reprovado na triagem", summary: verdict.post_summary });
        await upsertCandidate(sb, { routine_id, target_id, lead_id, p, safe: false,
          reason: verdict.screen_reason, summary: verdict.post_summary,
          model: screen.model, source: "llm" });
      }
    }

    // ── 6. Fechar o alvo ─────────────────────────────────────────────────────
    // Contrato #4: sentinela e estado ATUAL, nao historico. O lead que nao tinha
    // post e publicou hoje ficaria contado em leads_no_post para sempre se ninguem
    // limpasse — e quem sabe que a situacao mudou e esta varredura. Limpa tambem
    // os `err:%`: a varredura de hoje deu certo.
    const stale = String(tgt.error_reason ?? "");
    const clear = ["no_posts", "profile_not_found", "account_unavailable"].includes(stale)
               || stale.startsWith("err:");
    await unlock({
      ...(clear ? { error_reason: null } : {}),
      next_poll_at: nextPollAt("ok"),
    });

    console.info(`ob-eng-scan-posts: rotina=${routine_id} lead=${lead_id} ` +
      `posts=${posts.length} candidatos=${out.candidates.length} reprovados=${out.screened_out} ` +
      `cache=${out.cache_hits} llm=${out.llm_calls} erros_llm=${out.llm_errors} adiados=${out.budget_deferred}`);

    return j({
      ok: true, dry_run: dryRun, provider_id: providerId,
      posts_seen: posts.length, pages, usable: picked.usable, min_posted_at: minPostedAt,
      skipped: picked.skipped, remaining, ...out,
    });
  } catch (e) {
    // Sem este destravamento, um erro inesperado (RPC fora do ar, PostgREST em
    // manutencao) deixaria o alvo travado ate o reclaim por tempo da 6.0.
    console.error("ob-eng-scan-posts:", String(e));
    await unlock({ next_poll_at: nextPollAt("retry") });
    return j({ error: String(e) }, 500);
  }
}

// =============================================================================
// I/O
// =============================================================================

async function touchTarget(sb: any, target_id: string, patch: Record<string, unknown>): Promise<void> {
  const { error } = await sb.from("ob_eng_targets").update(patch).eq("id", target_id);
  if (error) throw new Error(`ob_eng_targets update: ${error.message}`);
}

// Perfil que nao resolve: o lead sai do laco (RF-15, sem erro) mas fica com a
// sentinela que explica por que — e o RF-14 mostra isso ao usuario.
async function noProfile(sb: any, target_id: string, detail: string): Promise<void> {
  try {
    await touchTarget(sb, target_id, {
      status: "no_profile",
      error_reason: "profile_not_found",
      next_poll_at: nextPollAt("ok"),
      locked_at: null,
    });
  } catch (e) { console.error("ob-eng-scan-posts: falha ao marcar no_profile:", String(e)); }
  console.warn(`ob-eng-scan-posts: perfil nao resolvido (target=${target_id}): ${detail}`);
}

async function upsertCandidate(sb: any, a: {
  routine_id: string; target_id: string; lead_id: string; p: ScanPost;
  safe: boolean | null; reason: string | null; summary: string | null;
  model: string | null; source: "llm" | "cache" | "disabled";
}): Promise<void> {
  const { error } = await sb.from("ob_eng_post_candidates").upsert({
    routine_id: a.routine_id, target_id: a.target_id, lead_id: a.lead_id,
    post_id: a.p.post_id, post_url: a.p.post_url, posted_at: a.p.posted_at,
    post_summary: clip(a.summary, SUMMARY_MAX),
    screen_safe: a.safe, screen_reason: clip(a.reason, REASON_MAX),
    screened_at: a.safe === null ? null : new Date().toISOString(),
    screen_model: a.model, screen_source: a.source,
  }, { onConflict: "target_id,post_id" });
  // Candidato e derivado (da para reconstruir revarrendo), entao a falha nao
  // aborta a varredura dos outros posts — mas tem de aparecer no log.
  if (error) console.error("ob_eng_post_candidates upsert:", error.message, a.p.post_id);
}

// Contrato #16: TODA escrita do ledger passa pela RPC — ledger + contador do
// target + evento append-only na mesma transacao. Nunca gravar ob_eng_actions
// direto: pelo PostgREST cada tabela e um HTTP separado.
//
// E aqui que o "espelho do li_post_screened" acontece: a RPC emite o evento
// li_post_screened em ob_eng_events. NAO vai para ob_activities — contrato #20:
// enrollment_id e campaign_id sao NOT NULL la, e rotina standalone (RF-02) nao
// tem nenhum dos dois.
async function recordScreenedOut(sb: any, a: {
  routine_id: string; target_id: string; lead_id: string; accountId: string;
  p: ScanPost; reason: string | null; summary: string | null;
}): Promise<void> {
  const { error } = await sb.rpc("ob_eng_record_action", {
    p_routine_id:    a.routine_id,
    p_target_id:     a.target_id,
    p_lead_id:       a.lead_id,
    p_account_id:    a.accountId,
    p_post_id:       a.p.post_id,
    p_outcome:       "screened_out",
    p_reaction_type: null,               // nada foi reagido
    p_post_url:      a.p.post_url,
    p_post_summary:  clip(a.summary, SUMMARY_MAX),
    p_screen_safe:   false,
    p_screen_reason: clip(a.reason, REASON_MAX),
    p_payload:       { source: "ob-eng-scan-posts" },
  });
  if (error) throw new Error(`ob_eng_record_action(screened_out): ${error.message}`);
}

async function loadScreenPrompt(sb: any): Promise<{ prompt: string; model: string; temperature: number; promptUpdatedAt: string | null }> {
  const { data: p } = await sb.from("prompts")
    .select("prompt, updated_at").eq("id", SCREEN_PROMPT_ID).maybeSingle();
  const { data: c } = await sb.from("prompt_configs")
    .select("llm_model, temperature, active, updated_at").eq("prompt_id", SCREEN_PROMPT_ID).maybeSingle();
  // Prompt e config caem de forma INDEPENDENTE, e nenhum dos dois pode desligar a
  // triagem: o unico interruptor e ob_eng_routines.screen_enabled, decidido pelo
  // usuario na criacao. Config inativa volta ao modelo padrao; prompt ausente
  // volta ao texto embutido — em nenhum caso a barreira some.
  const usable = c?.active === false ? null : c;
  if (!p?.prompt) console.warn(`ob-eng-scan-posts: prompt ${SCREEN_PROMPT_ID} ausente; usando fallback embutido`);
  if (!usable)    console.warn(`ob-eng-scan-posts: config ${SCREEN_PROMPT_ID} ausente/inativa; usando modelo padrao`);
  // A data mais recente entre prompt e config e o que invalida o cache: as duas
  // mudam a barreira.
  const dates = [p?.updated_at, usable?.updated_at].filter(Boolean) as string[];
  const promptUpdatedAt = dates.length
    ? new Date(Math.max(...dates.map((d) => Date.parse(d)))).toISOString()
    : null;
  return {
    prompt: p?.prompt ?? SCREEN_PROMPT_FALLBACK,
    model: usable?.llm_model ?? SCREEN_MODEL_FALLBACK,
    temperature: Number(usable?.temperature ?? 0),
    promptUpdatedAt,
  };
}

async function screenPost(cfg: { prompt: string; model: string; temperature: number }, text: string, sb: any, refId: string) {
  const okey = Deno.env.get("OPENROUTER_API_KEY");
  if (!okey) {
    registrarChamadaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, registroSemChamadaIA("secret_ausente"), null, refId);
    throw new Error("OPENROUTER_API_KEY ausente");
  }
  let r: Response;
  try {
  r = await fetch("https://openrouter.ai/api/v1/chat/completions", {
    method: "POST",
    headers: {
      Authorization: `Bearer ${okey}`,
      "Content-Type": "application/json",
      "HTTP-Referer": "https://outboundmachine.luby.com.br",
      "X-Title": "Luby Outbound Machine",
    },
    body: JSON.stringify({
      model: cfg.model,
      temperature: cfg.temperature,
      max_tokens: SCREEN_MAX_TOKENS,
      response_format: { type: "json_object" },
      // LGPD: publicacao de LinkedIn e dado pessoal de terceiro. "morre na edge"
      // so vale se o processador tambem nao guardar — data_collection:"deny" faz
      // o OpenRouter rotear apenas por provedores que nao retem o payload.
      provider: { data_collection: "deny" },
      messages: [{ role: "user", content: cfg.prompt.replace("{{post_text}}", text) }],
    }),
    signal: AbortSignal.timeout(HTTP_TIMEOUT_MS),
  });
  } catch (e) {
    registrarChamadaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, registroDaExcecaoIA(e), SCREEN_MAX_TOKENS, refId);
    throw e;
  }
  if (!r.ok) {
    // v20: le o corpo de erro (ja chegou; o timeout acima ainda vale) so para o registro, e lanca o MESMO erro de antes
    let erroCorpo: unknown = null;
    try { erroCorpo = await r.json(); } catch (_e) { erroCorpo = null; }
    registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, erroCorpo, r, SCREEN_MAX_TOKENS, refId);
    throw new Error(`OpenRouter ${r.status}`);
  }
  let data: any;
  try {
    data = await r.json();
  } catch (e) {
    registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, null, r, SCREEN_MAX_TOKENS, refId);
    throw e;   // o MESMO erro de antes (r.json() sem o try)
  }
  registrarRespostaIA(sb, EDGE_IA, SCREEN_PROMPT_ID, cfg.model, r.status, data, r, SCREEN_MAX_TOKENS, refId);
  const choice = data?.choices?.[0];
  const content = String(choice?.message?.content ?? "");
  try {
    return parseScreening(content);
  } catch (e) {
    // v21 (review B2, MI1): o SyntaxError do JSON.parse cita um trecho da resposta (que pode citar o post): sai
    // "json_invalido", como no callLlmJson do ob-li-engage. Os erros do parseScreening sao frases fixas (saem como antes).
    const why = e instanceof SyntaxError ? "json_invalido" : String(e);
    // Diagnostico SEM o conteudo (LGPD): so a forma da resposta. Sem isso, um
    // "resposta do LLM sem JSON" nao diz se o modelo devolveu prosa, se estourou
    // o max_tokens em raciocinio, ou se o roteamento caiu num provedor que ignora
    // response_format. E o mesmo erro dos dois bugs do poller IMAP: falha sem
    // diagnostico vira dias de chute.
    throw new Error(`triagem ilegivel [finish=${choice?.finish_reason ?? "?"} chars=${content.length} `
      + `choices=${data?.choices?.length ?? 0} provider=${data?.provider ?? "?"}]: ${why}`);
  }
}

// ── IA registro: cada chamada ao OpenRouter em ob_ia_chamadas (tarefa 13.0 de prd-alertas-acionaveis, 13.4) ── inicio
// Bloco IDENTICO em ob-eng-scan-posts, ob-li-engage e ob-cx-ai. O harness (fase2/edge-functions/openrouter-falhas-b2.harness.mjs)
// recorta daqui ate "── IA registro: fim", confere que os tres batem e que classificarOpenRouter e os RE_* sao byte a byte
// os do bloco comum da gen-li-copy/gen-email-copy (uma regra so para os avisos openrouter_*, que leem este registro).
// SO REGISTRA: a classificacao e o comportamento da edge nao mudam. O codigo gravado e o da RPC ob_ia_chamada_registrar
// (ob_ia_natureza), tirado da resposta crua: o HTTP (o do corpo, se vier), error.code, metadata.limit_source, Retry-After,
// finish_reason e usage. message/metadata de texto sao lidos so para decidir e descartados; nada de prompt, post, perfil,
// resposta ou dado de pessoa vai ao registro nem ao log (LGPD). acao = id do prompt; ref_id = o id da pessoa na fila (uuid).
// Nao atrasa nem quebra a edge: a RPC sai sem await (EdgeRuntime.waitUntil segura o worker ate ela voltar); erro do supabase-js
// ({data, error}, ele nao lanca) ou excecao viram uma linha de log so com codigos.
const IA_TRANSITORIOS = new Set(["orcamento_em_voo", "limite_de_requisicoes", "provedor_fora", "tempo_esgotado", "falha_de_rede", "resposta_sem_campo"]);

export function naturezaIA(codigo: string): string {
  if (codigo === "ok") return "ok";
  return IA_TRANSITORIOS.has(codigo) ? "transitorio" : "configuracao";
}

const RE_TOKEN = /^[A-Za-z0-9_.:-]{1,60}$/;
function tokenOuNulo(v: unknown): string | null {
  return typeof v === "string" && RE_TOKEN.test(v) ? v : null;
}
function inteiroOuNulo(v: unknown): number | null {
  return typeof v === "number" && Number.isInteger(v) && v >= 0 ? v : null;
}

// Sinais lidos (so para decidir, nunca gravados): message, code/type em texto, e a presenca de reasons/flagged_input/patterns.
const RE_CONTEUDO = /moderat|flagged|guardrail|polic|refus|block|injection|content|safety|violat|\[reasons\]/i;
const RE_CONTA_403 = /api.?key|\bkey\b|credential|unauthori[sz]ed|permission|forbidden|revoked|disabled|deactivat|not allowed to use|management/i;
const RE_POLITICA = /data.?(policy|collection)|privacy|zdr/i;
const RE_PARAMETRO = /parameter|structured|response.?format|json.?schema|not a valid model|invalid model|model.{0,40}(not found|does not exist|not supported)|no endpoints found/i;

export function classificarOpenRouter(status: number, erro: any, temRetryAfter: boolean): string {
  const ls = typeof erro?.metadata?.limit_source === "string" ? erro.metadata.limit_source : null;
  const sinal = [erro?.message, erro?.code, erro?.type, erro?.metadata?.reason].filter((x) => typeof x === "string").join(" ");
  const meta = erro?.metadata && typeof erro.metadata === "object" ? erro.metadata : {};
  const deConteudo = "reasons" in meta || "flagged_input" in meta || "patterns" in meta || RE_CONTEUDO.test(sinal);
  if (status === 401) return "chave_recusada";
  if (status === 402) {
    if (ls === "openrouter_key_limit") return "limite_da_chave";
    if (ls === "openrouter_in_flight_budget" && temRetryAfter) return "orcamento_em_voo";
    return "sem_credito";
  }
  if (status === 403) {
    if (ls === "openrouter_key_limit") return "limite_da_chave";
    if (ls) return "orcamento";
    if (deConteudo) return "pedido_recusado";            // texto de UMA pessoa: soma, nao freia
    if (RE_CONTA_403.test(sinal)) return "chave_recusada";
    return "pedido_recusado";                            // 403 sem sinal: na duvida soma (review M1)
  }
  if ((status === 400 || status === 404) && (RE_POLITICA.test(sinal) || RE_PARAMETRO.test(sinal))) return "modelo_indisponivel";
  if (status === 404) return "modelo_indisponivel";
  if (status === 408) return "tempo_esgotado";
  if (status === 429) return "limite_de_requisicoes";
  if (status === 503 && /routing requirements|no available model provider/i.test(sinal)) return "modelo_indisponivel";
  if (status >= 500) return "provedor_fora";
  if (status >= 400) return "pedido_recusado";
  return "provedor_fora";
}

export type RegistroIA = {
  codigo: string; http: number | null; limit_source: string | null; retry_after_s: number | null;
  tokens_in: number | null; tokens_out: number | null; custo: number | null;
};

export function registroSemChamadaIA(codigo: string): RegistroIA {
  return { codigo, http: null, limit_source: null, retry_after_s: null, tokens_in: null, tokens_out: null, custo: null };
}

// fetch que lancou: timeout (o AbortSignal.timeout da edge) ou rede. So o NOME do erro e lido.
export function registroDaExcecaoIA(e: unknown): RegistroIA {
  const nome = (e as { name?: string })?.name ?? "";
  return registroSemChamadaIA(nome === "TimeoutError" || nome === "AbortError" ? "tempo_esgotado" : "falha_de_rede");
}

// A mesma leitura do chamarOpenRouter do bloco comum, sobre o corpo que a edge ja leu (o texto, ou o objeto se ela usou
// r.json()): erro no topo ou em choices[0].error (mesmo com HTTP 200), finish_reason error/length e conteudo vazio. Conteudo
// nao vazio = ok (o que a edge faz depois com ele - parse, barreira, juiz - e dela).
export function registroDaRespostaIA(status: number, corpoOuTexto: unknown, retryAfter: string | null): RegistroIA {
  const r = registroSemChamadaIA("ok");
  r.http = status;
  const ra = typeof retryAfter === "string" ? retryAfter.trim() : "";
  r.retry_after_s = /^\d{1,6}$/.test(ra) ? Number(ra) : null;
  let corpo: any = corpoOuTexto;
  if (typeof corpoOuTexto === "string") {
    try { corpo = JSON.parse(corpoOuTexto); } catch (_e) { corpo = null; } // nunca logar o erro do parse: o V8 cita a entrada
  }
  corpo = corpo && typeof corpo === "object" ? corpo : null;
  const escolha = Array.isArray(corpo?.choices) ? corpo.choices[0] : null;
  const fr = tokenOuNulo(escolha?.finish_reason);
  const u = corpo?.usage;
  r.tokens_in = inteiroOuNulo(u?.prompt_tokens);
  r.tokens_out = inteiroOuNulo(u?.completion_tokens);
  r.custo = typeof u?.cost === "number" && Number.isFinite(u.cost) && u.cost >= 0 ? u.cost : null;
  const erro = corpo?.error ?? (escolha?.error && typeof escolha.error === "object" ? escolha.error : null);
  if (status < 200 || status > 299 || erro) {
    const codigoNoCorpo = Number(erro?.code);
    const efetivo = Number.isInteger(codigoNoCorpo) && codigoNoCorpo >= 100 && codigoNoCorpo <= 599 ? codigoNoCorpo : status;
    r.http = efetivo;
    const ls = erro?.metadata?.limit_source;
    r.limit_source = typeof ls === "string" && /^[a-z][a-z0-9_]{0,59}$/.test(ls) ? ls : null;
    r.codigo = classificarOpenRouter(efetivo, erro, ra !== "");
    return r;
  }
  if (fr === "error") { r.codigo = "provedor_fora"; return r; }
  if (fr === "length") { r.codigo = "resposta_sem_campo"; return r; }
  const content = escolha?.message?.content;
  if (typeof content !== "string" || !content.trim()) r.codigo = "resposta_sem_campo";
  return r;
}

const RE_IA_ACAO = /^[A-Za-z0-9][A-Za-z0-9._:-]{0,119}$/;
const RE_IA_MODELO = /^[A-Za-z0-9][A-Za-z0-9._:/@~+-]{0,119}$/;
const RE_IA_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// Dispara e NAO espera: devolve a promessa (so para teste); quem chama ignora. Nunca lanca, nunca rejeita.
export function registrarChamadaIA(sb: any, edge: string, acao: unknown, modelo: unknown, reg: RegistroIA, maxTokens: number | null, refId: unknown): Promise<void> {
  const log = (erro: string) => console.error(`${edge} passo=registro_ia codigo=${reg.codigo} erro=${erro}`);
  let pendente: Promise<void>;
  try {
    const p: Record<string, unknown> = { edge, codigo: reg.codigo, natureza: naturezaIA(reg.codigo) };
    if (typeof acao === "string" && RE_IA_ACAO.test(acao)) p.acao = acao;
    if (typeof modelo === "string" && RE_IA_MODELO.test(modelo)) p.modelo = modelo;
    if (reg.http !== null) p.http = reg.http;
    if (reg.limit_source) p.limit_source = reg.limit_source;
    if (reg.retry_after_s !== null) p.retry_after_s = reg.retry_after_s;
    if (reg.tokens_in !== null) p.tokens_in = reg.tokens_in;
    if (reg.tokens_out !== null) p.tokens_out = reg.tokens_out;
    if (reg.custo !== null) p.custo = reg.custo;
    if (typeof maxTokens === "number" && Number.isInteger(maxTokens) && maxTokens > 0) p.max_tokens = maxTokens;
    if (typeof refId === "string" && RE_IA_UUID.test(refId)) p.ref_id = refId;
    pendente = Promise.resolve(sb.rpc("ob_ia_chamada_registrar", { p })).then(
      (res: any) => { if (res?.error) log(tokenOuNulo(res.error.code) ?? "?"); },
      () => log("excecao"),
    );
  } catch (_e) {
    log("excecao");
    pendente = Promise.resolve();
  }
  try {
    const rt = (globalThis as any).EdgeRuntime;
    if (rt && typeof rt.waitUntil === "function") rt.waitUntil(pendente);
  } catch (_e) { /* sem waitUntil a promessa segue sozinha */ }
  return pendente;
}
// Atalho que tambem nunca lanca: le a resposta que a edge ja leu (status, corpo/texto, Retry-After do Response) e registra.
export function registrarRespostaIA(sb: any, edge: string, acao: unknown, modelo: unknown, status: number, corpoOuTexto: unknown, resp: unknown, maxTokens: number | null, refId: unknown): Promise<void> {
  let reg: RegistroIA;
  try {
    let ra: string | null = null;
    try { const v = (resp as any)?.headers?.get?.("retry-after"); ra = typeof v === "string" ? v : null; } catch (_e) { ra = null; }
    reg = registroDaRespostaIA(status, corpoOuTexto, ra);
  } catch (_e) {
    reg = registroSemChamadaIA("resposta_sem_campo");
  }
  return registrarChamadaIA(sb, edge, acao, modelo, reg, maxTokens, refId);
}
// ── IA registro: fim

Deno.serve(handler);
