// =============================================================================
// ob-li-engage — Edge Function (tarefa 4.0 de prd-comentarios-linkedin)
// Projeto: nearsmart (pbvjsixlqnuzcnqahbxu)
//
// A UNICA ponte dos passos de cadencia visitar/curtir/comentar com a Unipile e o
// OpenRouter. Acoes desta versao:
//   visit      GET /users/{id}?notify=true  (a UNICA chamada com notify=true)
//   prepare    escolhe a publicacao, tria, redige, valida e julga: ready|discarded|skipped
//   like       POST /posts/reaction
//   comment    pre-conferencia PROVADA e POST /posts/{social_id}/comments
//   reconcile  procura o comentario de um POST cujo resultado ninguem sabe
//   watch      (6.0) le a thread dos comentarios publicados e avisa UMA vez no Discord
//              quando o LEAD responde. So leitura na Unipile. A leitura PROVADA sem resposta
//              grava watch_read: e ela que encerra a ultima checagem (review M1 da 6.0).
//   preview    (7.0) exemplos reais de comentario sobre os leads carregados de uma campanha
//              (RF-42), pelo MESMO caminho do prepare, sem publicar e sem gravar: a unica
//              escrita e a reserva de leitura da conta (ob_li_reserve_read).
//
// Chamada por: ob_li_engage_step (tarefa 5.0) e ob_li_comment_watch (tarefa 6.0, so
// `watch`), via pg_net; `preview`, pela skill de criar campanha (9.0), por HTTP direto: a
// resposta traz o texto do comentario e o resumo do post, e nao deve ficar guardada em
// net._http_response. verify_jwt=false e gate x-li-secret com falha fechada, como as outras
// edges do motor.
//
// >>> A REGRA QUE MANDA EM TODO ESTE ARQUIVO
// Comentario e PUBLICO, PERMANENTE (a API v1 desta instancia nao apaga nem edita,
// #123) e sai assinado por uma pessoa real. Toda duvida se resolve para o lado de NAO
// publicar. Tres garantias, nesta ordem de forca:
//   1. a VAGA no ledger (indice unico parcial, #129), reservada pela 5.0 antes do
//      disparo. E ela, e nao a pre-conferencia, que impede o segundo comentario;
//   2. a pre-conferencia PROVADA: so autoriza o POST depois de ler todas as paginas
//      ate cursor nulo, cada uma com 200 e items em array (#126);
//   3. resultado incerto vira `uncertain` e so sai por `reconcile`, nunca por um
//      segundo POST.
//
// >>> ESCRITOR UNICO (#16)
// Toda escrita em ob_li_engagements passa por ob_li_record_engagement. Esta edge
// escreve direto so em li_outbox (provider_id e network_distance, que o ob_tick le
// para priorizar) e em ob_li_post_screenings (cache de veredito, sem texto de post).
//
// >>> LGPD
// O texto da publicacao vive so em memoria e vai ao OpenRouter com
// data_collection="deny", FIXO no codigo. Nunca e gravado: nem no ledger, nem no
// cache, nem em payload, nem em log.
//
// >>> FALHOU x ADIA (decisoes 4 e 5 de tasks.md, 2026-09-16)
// A ORIGEM do erro decide a transicao, nas tres acoes:
//   post (invalid_post, resource_not_found, fora da data)   -> failed com noop
//   lead (422 invalid_recipient: perfil invalido/bloqueado)  -> visita: skipped perfil_nao_encontrado,
//                                                              sem evento; curtida/comentario: failed
//                                                              com noop (li_engage_failed fora da taxa
//                                                              do alerta), e o preparo seguinte pula o
//                                                              passo. Nas tres: SEM trava do dia, sem
//                                                              li_engage_deferred, sem grito (2026-12-21:
//                                                              era 422_desconhecido e parava as visitas
//                                                              da conta no dia, #188)
//   conta indisponivel (account_unavailable)                -> requeue + trava do dia
//   conta recusou (429, 401/403, 4xx de type desconhecido)  -> requeue + trava do dia
//   nao se sabe se saiu (timeout, rede, 5xx depois do POST)  -> uncertain (so comentario)
// O requeue por erro de conta leva `adiamento` no patch, e e o ob_li_record_engagement
// que grava o evento li_engage_deferred e esgota a cota do dia NA MESMA transacao.
// =============================================================================
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

// v22 (21/12/2026) — tarefa 13.0 de prd-alertas-acionaveis, etapa B2 (13.4): callLlm passa a REGISTRAR cada chamada ao
// OpenRouter em ob_ia_chamadas (bloco "IA registro" abaixo). Barreira, erros e decisoes nao mudam (toda falha continua
// BarrierUnavailableError). ref_id = a matricula do prepare; o preview (somente leitura, RF-42) nao registra nada.
// Rollback: index.v21.rollback.ts (o publicado ate 21/12).
const EDGE_IA = "ob-li-engage";


// --- limites ------------------------------------------------------------------
const HTTP_TIMEOUT_MS = 20000;
const LLM_TIMEOUT_MS = 30000;
// A spec fixa 110 s para o preparo. O pg_net nao espera a resposta, mas a edge tem
// teto de parede; passar dele no meio de uma gravacao deixaria o passo pela metade.
const PREPARE_BUDGET_MS = 110000;
const MAX_POSTS_TRIED_PER_STEP = 3;
const POSTS_PAGE_LIMIT = 10;
const MAX_POST_PAGES = 3;
const COMMENTS_PAGE_LIMIT = 100;
// Post com mais de 500 comentarios nao tem pre-conferencia provavel em tempo util:
// ele e descartado ANTES do POST, nunca comentado "no escuro" (#126).
const MAX_COMMENT_PAGES = 5;
// Acima disso a pre-conferencia nunca prova "nao achei": o post sai de graca no preparo, antes
// da IA e da reserva. O `failed` por paginas esgotadas continua como rede.
const MAX_COMMENTS_FOR_PRECHECK = MAX_COMMENT_PAGES * COMMENTS_PAGE_LIMIT;
// RF-27: no maximo 60 dias, medidos em horas (nada de calendario, #122).
const COMMENT_MAX_AGE_MS = 60 * 24 * 3600 * 1000;
// RF-31: triagem sem decisao confiante vale como impedimento leve.
const COMMENT_SCREEN_MIN_CONFIDENCE = 0.8;
// Decisao 5: 4xx de type desconhecido tenta o mesmo post no maximo duas vezes.
const MAX_UNKNOWN_4XX_PER_ROW = 2;
// reconcile: tres buscas sem achar, espalhadas por pelo menos 1 h, gravam failed.
const RECONCILE_MIN_SEARCHES = 3;
const RECONCILE_MIN_WINDOW_MS = 3600 * 1000;
const TONE_HINT_MAX = 280;
const ERROR_BODY_MAX = 300;
const COMMENT_MIN_CHARS = 30;
const COMMENT_MAX_CHARS = 300;
const COMMENT_MAX_SENTENCES = 2;
const SCREEN_MAX_TOKENS = 300;
const WRITER_MAX_TOKENS = 400;
const JUDGE_MAX_TOKENS = 200;
// watch (6.0): o cron manda os comentarios de UMA conta por chamada, e as leituras saem em
// sequencia dentro da edge, e nao num estouro do pg_net.
const WATCH_MAX_IDS = 10;
// Tres tetos (review m3 da 6.0), todos abaixo dos 150 s de parede do plano Free: item novo so
// comeca ate 100 s; pagina de leitura so comeca se couber inteira ate 120 s; aviso so e
// reivindicado se o POST couber ate 140 s. Morrer entre o claim e o POST perde o aviso (#82).
const WATCH_BUDGET_MS = 100000;
const WATCH_READ_WALL_MS = 120000;
const WATCH_WALL_MS = 140000;
const REPLY_PAGES_MAX = 5;
// Mesmo teto de 15 s da ob-engine-alert e da unipile-push (#92).
const DISCORD_TIMEOUT_MS = 15000;
// As chamadas de todas as contas drenam no mesmo segundo e postam no mesmo webhook do mercado
// (review m1 da 6.0): 1 s entre POSTs e UMA nova tentativa num 429 que pede ate 5 s.
const DISCORD_GAP_MS = 1000;
const DISCORD_RETRY_AFTER_MAX_MS = 5000;
// O Discord recusa `content` acima de 2000; o padrao das respostas corta em 1990.
const DISCORD_CONTENT_MAX = 1990;
const NOTICE_REPLY_MAX = 1000;
const NOTICE_COMMENT_MAX = 500;
// preview (7.0): no maximo 3 exemplos, tentando no maximo 10 leads. "Tentado" e o lead cuja
// leitura foi reservada; opt-out, URL suprimida, conta inativa ou sem leitura ficam de fora sem
// contar, e por isso a previa le ate 100 matriculas para achar os 10.
const PREVIEW_MAX_LIMIT = 3;
const PREVIEW_MAX_LEADS = 10;
const PREVIEW_SCAN_ENROLLMENTS = 100;
// Review M2: o PREPARE_BUDGET_MS foi dimensionado para UM lead por invocacao; a previa empilha ate
// 10. Um lead custa, no pior caso, 1 lookup + MAX_POST_PAGES paginas de 20 s = 80 s de leitura, e
// sem um teto de PAGINA a previa morreria na parede de 150 s sem devolver o parcial que promete.
// No molde dos tres tetos da watch: pagina de posts so comeca se couber inteira ate aqui.
const PREVIEW_READ_WALL_MS = 120000;

const COMMENT_SCREEN_PROMPT_ID = "eng-screen-comment-v1";
const COMMENT_WRITER_PROMPT_ID = "eng-write-comment-v1";
const COMMENT_JUDGE_PROMPT_ID = "eng-judge-comment-v1";
const DEFER_EVENT = "li_engage_deferred";

const DISPATCHABLE_ENROLLMENT_STATUSES = ["active", "waiting"];
// A vaga de cada acao (017), mais o `ready` de outro passo: dois preparos da mesma
// conta no mesmo post colidiriam na reserva de qualquer jeito.
const LIKE_TAKEN_STATUSES = ["ready", "queued", "in_flight", "done"];
const COMMENT_TAKEN_STATUSES = ["ready", "queued", "in_flight", "done", "uncertain", "failed"];
const STEP_OPEN_STATUSES = ["ready", "skipped", "queued", "in_flight", "done", "uncertain"];

const STEP_ACTIONS: Record<string, "visit" | "like" | "comment"> = {
  linkedin_visit: "visit",
  linkedin_react_post: "like",
  linkedin_comment_post: "comment",
};

// LGPD (contrato #9): o texto do post nao e persistido em lugar nenhum nosso, e
// vai para o OpenRouter com data_collection:"deny" (ver screenPost) — "morre na
// edge" so vale se o processador tambem nao guardar. So o rotulo curto e gravado,
// e o CHECK do banco corta em 280.
const POST_TEXT_MAX = 2000;
const SUMMARY_MAX   = 280;
const REASON_MAX    = 120;

// =============================================================================
// COPIAS PRESAS POR TESTE DE EQUIVALENCIA
// Os blocos abaixo sao copias da ob-eng-scan-posts (v7) e da unipile-push (v31).
// A suite ob-li-engage.unit.test.mjs passa as mesmas fixtures pelas duas copias e
// exige resultado identico. Nao "melhore" aqui: mude la, publique la, e copie.
// =============================================================================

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

const REACTIONS = new Set([
  "linkedin_like", "linkedin_celebrate", "linkedin_support",
  "linkedin_love", "linkedin_insightful", "linkedin_funny",
]);
const v1Reaction = (t: string) => t.replace(/^linkedin_/, "");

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

// v22/v23: classifica o erro de envio do LinkedIn. data.type vem como "errors/<tipo>".
export function classifyLiError(status: number, data: any): "transient" | "permanent" | "unknown" {
  const type = String(data?.type ?? "").toLowerCase();
  if (type.includes("cannot_invite_attendee") || type.includes("already_invited")
      || type.includes("no_connection") || type.includes("not_first_degree")) return "permanent";
  if (type.includes("cannot_resend_yet") || type.includes("disconnected")
      || status === 429 || status >= 500) return "transient";
  return "unknown";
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

// =============================================================================
// FIM DAS COPIAS. Daqui para baixo, codigo proprio da ob-li-engage.
// =============================================================================

// -----------------------------------------------------------------------------
// Classificacao de erro: falhou x adia (decisoes 4 e 5)
// -----------------------------------------------------------------------------
export type DeferClass = "indisponivel" | "recusou" | "422_desconhecido";
export type ErrorOrigin = "post" | "lead" | "conta_indisponivel" | "conta_recusou" | "incerto";
export type EngageError = {
  origin: ErrorOrigin;
  deferClass: DeferClass | null;
  motive: string;
  shout: boolean;
  klass: "transient" | "permanent" | "unknown";
};

// FORA do classifyLiError de proposito (#125): a copia dele tem de continuar identica
// a da unipile-push. O 422 se classifica pelo `type`, nunca so pelo status.
export function classifyPostFailure(status: number, data: any): string | null {
  const type = String(data?.type ?? "").toLowerCase();
  if (status === 422 && type === "errors/invalid_post") return "invalid_post";
  if (status === 404 && type === "errors/resource_not_found") return "resource_not_found";
  return null;
}

// O DESTINATARIO nao e alcancavel: id invalido ou perfil bloqueado. E propriedade do LEAD, e nao
// da conta nem do post: nao adia, nao trava o dia, nao grita, e tentar de novo da o mesmo 422.
// Visto na visita (2026-12-11 e 12-15): {"type":"errors/invalid_recipient","title":"Recipient
// cannot be reached"}. Fora do classifyPostFailure de proposito: reconcile e watch leem o post
// por ele, e um "destinatario" ali nao prova que o post sumiu. Fora do classifyLiError (#125).
export function classifyLeadFailure(status: number, data: any): string | null {
  const type = String(data?.type ?? "").toLowerCase();
  if (status === 422 && type === "errors/invalid_recipient") return "invalid_recipient";
  return null;
}

// 404 de ROTA (armadilha do #15): {message:"Cannot GET ..."} e sem `type`. E erro de
// configuracao nosso, nao do post. Grita.
export function isRouteNotFound(status: number, data: any): boolean {
  if (status !== 404 || data?.type) return false;
  return /^cannot (get|post|put|patch|delete)\b/i.test(String(data?.message ?? ""));
}

// So e "conta indisponivel" o que o PROVEDOR atribui a conta. Mesma lista da
// reactionNoop da unipile-push e da scanSentinel da ob-eng-scan-posts.
export function isAccountUnavailable(data: any): boolean {
  const s = (String(data?.type ?? "") + " " +
             String(data?.message ?? data?.detail ?? data?.title ?? "")).toLowerCase();
  return s.includes("disconnected") || s.includes("credentials_expired")
      || s.includes("unauthorized_account") || s.includes("account_mismatch");
}

export function isAlreadyReacted(data: any): boolean {
  const s = (String(data?.type ?? "") + " " +
             String(data?.message ?? data?.detail ?? data?.title ?? "")).toLowerCase();
  return s.includes("already_reacted") || s.includes("already reacted");
}

// status 0 = o fetch LANCOU (timeout, rede). Depois de um POST, e "nao se sabe".
export function classifyEngageError(status: number, data: any): EngageError {
  const klass = classifyLiError(status, data);
  const base = { deferClass: null, shout: false, klass };
  const postFailure = classifyPostFailure(status, data);
  if (status === 0) return { ...base, origin: "incerto", motive: "rede_ou_timeout" };
  if (postFailure) return { ...base, origin: "post", motive: postFailure };
  const leadFailure = classifyLeadFailure(status, data);
  if (leadFailure) return { ...base, origin: "lead", motive: leadFailure };
  if (isAccountUnavailable(data)) {
    return { ...base, origin: "conta_indisponivel", deferClass: "indisponivel", motive: "account_unavailable" };
  }
  if (isRouteNotFound(status, data)) {
    return { ...base, origin: "conta_recusou", deferClass: "recusou", motive: "rota_inexistente", shout: true };
  }
  if (status === 401 || status === 403) {
    return { ...base, origin: "conta_recusou", deferClass: "recusou", motive: `http_${status}`, shout: true };
  }
  if (status === 429) return { ...base, origin: "conta_recusou", deferClass: "recusou", motive: "limite_429" };
  if (status >= 500) return { ...base, origin: "incerto", motive: `http_${status}` };
  if (status >= 400) {
    return { ...base, origin: "conta_recusou", deferClass: "422_desconhecido", motive: `${status}_type_desconhecido` };
  }
  return { ...base, origin: "incerto", motive: `http_${status}` };
}

function isSuccess(status: number): boolean {
  return status >= 200 && status < 300;
}

function errorBody(data: any): string | null {
  if (data == null) return null;
  return clip(typeof data === "string" ? data : JSON.stringify(data), ERROR_BODY_MAX);
}

// -----------------------------------------------------------------------------
// Validador deterministico do texto (RF-36, RF-37). Cada regra tem canario (#100).
// -----------------------------------------------------------------------------
function foldText(t: string): string {
  return t.normalize("NFD").replace(/\p{Mn}/gu, "").toLowerCase();
}

export function countSentences(text: string): number {
  return text.trim().split(/(?<=[.!?\u{2026}])\s+/u).filter((s) => s.trim().length > 0).length;
}

const URL_PATTERN =
  /(https?:\/\/|www\.)|\b(bit\.ly|lnkd\.in|t\.co)\b|\b[a-z0-9][a-z0-9-]*\.(com|org|net|io|dev|ai|co|app|me|tech|info|biz|us|uk|pt|es|mx|br|ly|gl)(\.br)?\b/i;
const BRAND_PATTERN = /\b(luby|nearsmart|nearsmarter)\b/;
const SERVICE_PATTERNS = [
  /\bnearshore\b/, /\boutsourcing\b/, /\bterceiriza/, /\bfabrica de software\b/, /\bstaff augmentation\b/,
  /\bbody ?shop\b/, /\baloca(cao|r) de (profissionais|devs|desenvolvedores|talentos)\b/,
  /\bnoss[oa]s? (servicos?|solucao|solucoes|produtos?|clientes|empresa|consultoria|time|equipe)\b/,
  /\bour (services?|solutions?|company|clients|product|team)\b/, /\bwe (help|offer|provide)\b/,
  /\boferecemos\b/, /\bajudamos (empresas|times|clientes)\b/, /\bpodemos ajudar\b/, /\bposso ajudar\b/,
  /\b(can|could|happy to) help\b/,
];
const CALL_TO_ACTION_PATTERNS = [
  /\bvamos conversar\b/, /\bbora conversar\b/, /\bme chama\b/, /\bfale comigo\b/, /\bentre em contato\b/,
  /\btrocar (uma )?ideia\b/, /\b(marcar|agendar) (uma )?(reuniao|call|conversa)\b/, /\bdm\b/, /\binbox\b/,
  /\blet'?s (talk|chat|connect)\b/, /\bget in touch\b/, /\breach out\b/, /\bcontact (me|us)\b/,
  /\b(book|schedule) a (call|demo|meeting)\b/, /\b(would|i'?d) love to (chat|connect|talk|swap|exchange)\b/,
  /\b(message|connect with) me\b/, /\bsend me a (message|dm)\b/,
];

export const COMMENT_RULES: ReadonlyArray<{ id: string; violates: (text: string) => boolean }> = [
  { id: "curto_demais", violates: (t) => [...t.trim()].length < COMMENT_MIN_CHARS },
  { id: "longo_demais", violates: (t) => [...t.trim()].length > COMMENT_MAX_CHARS },
  { id: "quebra_de_linha", violates: (t) => /[\r\n\u{2028}\u{2029}]/u.test(t) },
  { id: "mais_de_duas_frases", violates: (t) => countSentences(t) > COMMENT_MAX_SENTENCES },
  { id: "url", violates: (t) => URL_PATTERN.test(t) },
  { id: "arroba", violates: (t) => /[@\u{FF20}]/u.test(t) },
  { id: "hashtag", violates: (t) => /[#\u{FF03}]/u.test(t) },
  { id: "emoji", violates: (t) => /[\p{Extended_Pictographic}\p{Regional_Indicator}\u{FE0F}\u{20E3}]/u.test(t) },
  {
    id: "travessao",
    violates: (t) => /[\u{2012}-\u{2015}\u{2E3A}\u{2E3B}\u{FE58}\u{FE63}\u{FF0D}]/u.test(t) || /\s[-\u{2010}\u{2011}]\s|--/u.test(t),
  },
  { id: "marca", violates: (t) => BRAND_PATTERN.test(foldText(t)) },
  { id: "servico", violates: (t) => SERVICE_PATTERNS.some((p) => p.test(foldText(t))) },
  { id: "chamada", violates: (t) => CALL_TO_ACTION_PATTERNS.some((p) => p.test(foldText(t))) },
  { id: "placeholder", violates: (t) => /[\[\]{}<>]/.test(t) },
];

export function validateCommentText(text: string): string[] {
  return COMMENT_RULES.filter((rule) => rule.violates(String(text ?? ""))).map((rule) => rule.id);
}

// -----------------------------------------------------------------------------
// Idioma do passo (RF-38): sem idioma, nenhum texto e redigido. Sem fallback.
// -----------------------------------------------------------------------------
const LANGUAGE_NAMES: Record<string, string> = {
  "pt-BR": "português do Brasil",
  "pt-PT": "português de Portugal",
  pt: "português",
  "en-US": "inglês dos Estados Unidos",
  "en-GB": "inglês britânico",
  en: "inglês",
  "es-ES": "espanhol da Espanha",
  "es-MX": "espanhol do México",
  es: "espanhol",
};

export function normalizeStepLanguage(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const m = raw.trim().match(/^([A-Za-z]{2,3})(?:[-_]([A-Za-z]{2}|\d{3}))?$/);
  if (!m) return null;
  return m[2] ? `${m[1].toLowerCase()}-${m[2].toUpperCase()}` : m[1].toLowerCase();
}

export function languageName(code: string): string {
  return LANGUAGE_NAMES[code] ?? LANGUAGE_NAMES[code.split("-")[0]] ?? code;
}

export function normalizeToneHint(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  return clip(raw.replace(/[\r\n\u{2028}\u{2029}]+/gu, " "), TONE_HINT_MAX);
}

// Uma passada so: o texto do post nunca e reinterpretado como placeholder, e `$` no
// texto nao vira padrao de substituicao.
export function renderPrompt(template: string, vars: Record<string, string>): string {
  return template.replace(/\{\{(\w+)\}\}/g, (whole, key) => (key in vars ? vars[key] : whole));
}

// Os tres prompts novos delimitam o DADO com <<<PUBLICACAO>>>/<<<COMENTARIO>>> e
// <<<FIM>>>. Um post que escreva "<<<FIM>>>" fecharia o bloco e o resto dele leria
// como instrucao. Tres ou mais sinais seguidos viram dois: a marca nao se forma
// mais, e o texto continua legivel para a triagem. So vale para os prompts novos;
// a triagem de curtida manda o texto como o v1 manda (RF-34).
export function neutralizePromptData(text: string): string {
  return text.replace(/<{3,}/g, "<<").replace(/>{3,}/g, ">>");
}

// -----------------------------------------------------------------------------
// Selecao de publicacao (techspec, "Selecao de publicacao")
// -----------------------------------------------------------------------------
export type EngagePost = ScanPost & { can_comment: boolean; already_reacted: boolean; comment_count: number | null };

// `user_reacted` falta quando a conta nao reagiu (#126): ausente ou nulo e "vazio".
// `can_post_comments` so libera com `true` explicito: comentario e o ato de maior risco.
// `comment_counter` ausente nao descarta nada: sem o numero, quem decide e a pre-conferencia.
export function normalizeEngagePost(raw: any): EngagePost {
  const post = normalizePost(raw);
  return {
    ...post,
    post_url: post.post_url ?? (post.post_id ? `https://www.linkedin.com/feed/update/${post.post_id}/` : null),
    can_comment: raw?.permissions?.can_post_comments === true,
    already_reacted: raw?.user_reacted != null,
    comment_count: typeof raw?.comment_counter === "number" ? raw.comment_counter : null,
  };
}

export type SelectionOpts = {
  action: "like" | "comment";
  providerId: string;
  minPostedAt: string;
  nowMs: number;
  triedPostIds: Set<string>;
};

// Descartes GRATUITOS, antes da IA e sem linha no ledger: sao propriedades do post.
// pickPosts (copia presa) cuida de social_id, repost, can_react, outro autor e ano; aqui
// entram as regras da acao. Autoria e ESTRITA: post sem author.id nao prova de quem e.
export function filterEngageCandidates(posts: EngagePost[], opts: SelectionOpts) {
  const picked = pickPosts(posts, { since: null, backfillRecent: 0, providerId: opts.providerId, minPostedAt: opts.minPostedAt });
  const skipped: Record<string, number> = {
    ...picked.skipped, sem_autor: 0, ja_tentado: 0, sem_texto: 0, ja_reagido: 0,
    sem_permissao_comentario: 0, comentarios_demais: 0, mais_de_60_dias: 0,
  };
  const candidates: EngagePost[] = [];
  for (const post of picked.chosen as EngagePost[]) {
    const reason = candidateSkipReason(post, opts);
    if (reason) { skipped[reason]++; continue; }
    candidates.push(post);
  }
  return { candidates, skipped };
}

function candidateSkipReason(post: EngagePost, opts: SelectionOpts): string | null {
  if (post.author_id !== opts.providerId) return "sem_autor";
  if (opts.triedPostIds.has(post.post_id!)) return "ja_tentado";
  if (!post.text) return "sem_texto";
  if (opts.action === "like") return post.already_reacted ? "ja_reagido" : null;
  if (!post.can_comment) return "sem_permissao_comentario";
  if (post.comment_count != null && post.comment_count > MAX_COMMENTS_FOR_PRECHECK) return "comentarios_demais";
  const age = opts.nowMs - Date.parse(post.posted_at!);
  return age > COMMENT_MAX_AGE_MS ? "mais_de_60_dias" : null;
}

export function isWithinCommentWindow(postedAt: string | null, minPostedAt: string, nowMs: number): boolean {
  const t = postedAt ? Date.parse(postedAt) : NaN;
  if (!Number.isFinite(t)) return false;
  return t >= Date.parse(minPostedAt) && nowMs - t <= COMMENT_MAX_AGE_MS;
}

export function isWithinLikeWindow(postedAt: string | null, minPostedAt: string): boolean {
  const t = postedAt ? Date.parse(postedAt) : NaN;
  return Number.isFinite(t) && t >= Date.parse(minPostedAt);
}

// -----------------------------------------------------------------------------
// Triagem de comentario e juiz: parse ESTRITO. Resposta ilegivel e erro, nunca
// veredito (#25).
// -----------------------------------------------------------------------------
const SCREEN_FAMILIES = ["tema_sensivel", "nao_avaliavel", "contexto_post"];

// verdict x family incoerentes resolvem para o lado MAIS restritivo, e nunca viram erro: erro
// seria "barreira indisponivel", e com temperatura 0 a mesma resposta voltaria em toda nova
// tentativa, prendendo o passo. Tema sensivel e sempre duro (RF-32), e duro barra tambem a
// curtida (RF-33); impedimento nomeado junto de "ok" continua sendo impedimento.
export function coherentScreening(verdict: "ok" | "duro" | "leve", namedFamily: string | null): { verdict: "ok" | "duro" | "leve"; family: string | null } {
  if (verdict === "duro" || namedFamily === "tema_sensivel") return { verdict: "duro", family: "tema_sensivel" };
  if (verdict === "leve" || namedFamily) return { verdict: "leve", family: namedFamily ?? "nao_avaliavel" };
  return { verdict: "ok", family: null };
}

function extractJsonObject(raw: string): any {
  const t = String(raw ?? "").trim().replace(/^```(?:json)?/i, "").replace(/```$/, "").trim();
  const start = t.indexOf("{");
  const end = t.lastIndexOf("}");
  if (start < 0 || end <= start) throw new Error("resposta do LLM sem JSON");
  return JSON.parse(t.slice(start, end + 1));
}

export type CommentScreening = {
  verdict: "ok" | "duro" | "leve";
  family: string | null;
  reason: string | null;
  confidence: number | null;
  language: string | null;
  summary: string | null;
};

export function parseCommentScreening(raw: string): CommentScreening {
  const o = extractJsonObject(raw);
  const rawVerdict = o?.verdict;
  if (rawVerdict !== "ok" && rawVerdict !== "duro" && rawVerdict !== "leve") throw new Error("triagem sem verdict valido");
  const { verdict, family } = coherentScreening(rawVerdict, SCREEN_FAMILIES.includes(o.family) ? o.family : null);
  const confidence = typeof o.confidence === "number" && o.confidence >= 0 && o.confidence <= 1 ? o.confidence : null;
  const language = typeof o.language === "string" && /^[a-z]{2,3}$/i.test(o.language.trim())
    ? o.language.trim().toLowerCase() : null;
  return { verdict, family, reason: clip(o.reason, REASON_MAX), confidence, language, summary: clip(o.summary, SUMMARY_MAX) };
}

// RF-31 e RF-32 aplicados na DECISAO, nao no cache: o cache guarda o que o modelo disse,
// e o limiar pode ser recalibrado sem reescrever vereditos.
export function decideCommentScreening(s: CommentScreening): { allowed: boolean; family: string | null; motive: string | null } {
  if (s.verdict !== "ok") return { allowed: false, family: s.family, motive: s.verdict };
  if (s.confidence == null || s.confidence < COMMENT_SCREEN_MIN_CONFIDENCE) {
    return { allowed: false, family: "nao_avaliavel", motive: "sem_confianca" };
  }
  if (!s.language) return { allowed: false, family: "nao_avaliavel", motive: "idioma_nao_identificado" };
  return { allowed: true, family: null, motive: null };
}

export function parseWrittenComment(raw: string): string {
  const o = extractJsonObject(raw);
  if (typeof o?.comment !== "string" || !o.comment.trim()) throw new Error("redator sem campo comment");
  return o.comment.trim();
}

export type Judgement = { approved: boolean; specific: boolean; no_pitch: boolean; language_ok: boolean; reason: string | null };

// Aprova so com os QUATRO booleanos verdadeiros. `approved` true com um criterio falso
// (ou o contrario) e contradicao do modelo, e contradicao reprova.
// Prompt v5 (023): o juiz lista o que a publicacao nao sustenta ANTES dos booleanos. Lista com
// algum trecho e `specific` true tambem e contradicao. Sem a chave (prompt anterior), nada muda.
export function parseJudgement(raw: string): Judgement {
  const o = extractJsonObject(raw);
  const keys = ["specific", "no_pitch", "language_ok", "approved"];
  if (keys.some((k) => typeof o?.[k] !== "boolean")) throw new Error("juiz sem os quatro booleanos");
  const listed = Array.isArray(o.afirmacoes_fora_da_publicacao)
    && o.afirmacoes_fora_da_publicacao.some((s: unknown) => !(s == null || (typeof s === "string" && s.trim() === "")));
  const specific = o.specific && !listed;
  const approved = o.approved && specific && o.no_pitch && o.language_ok;
  return { approved, specific, no_pitch: o.no_pitch, language_ok: o.language_ok, reason: clip(o.reason, REASON_MAX) };
}

// -----------------------------------------------------------------------------
// Contexto de execucao
// -----------------------------------------------------------------------------
// `readAt` e o instante ANTES de ler prompt e config: e ele que carimba o cache (#30). Carimbar
// depois do LLM deixaria uma recalibracao aplicada durante a chamada com o veredito velho valendo.
type LlmConfig = { promptId: string; prompt: string; model: string; temperature: number; updatedAt: string | null; readAt: string };

// `readOnly` (preview, 7.0) trava as escritas no proprio ponto de I/O, e nao so no fluxo: nenhum
// metodo alem de GET na Unipile, nenhuma chamada ao escritor do registro, nenhum veredito no
// cache e nenhum provider_id gravado no li_outbox.
type RunContext = {
  sb: any;
  unipileKey: string;
  startedAt: number;
  calls: { unipile: number; llm: number };
  prompts: Map<string, LlmConfig>;
  action: string;
  readOnly: boolean;
  iaRef?: string | null;   // v22: ref_id do registro de IA (a matricula do prepare)
};

type StepContext = {
  enrollment: any;
  step: any;
  campaign: any;
  lead: any;
  sender: any | null;
  outbox: any | null;
  action: "visit" | "like" | "comment";
};

type ProviderResult = { status: number; data: any };

class LedgerError extends Error {
  code: string | null;
  constructor(what: string, error: any) {
    super(`ob_li_record_engagement(${what}): ${error?.message ?? error}`);
    this.code = error?.code ?? null;
  }
}

class BarrierUnavailableError extends Error {}

function must<T>(r: { data: T; error: any }, what: string): T {
  if (r.error) throw new Error(`${what}: ${r.error.message}`);
  return r.data;
}

function reply(ctx: RunContext, body: Record<string, unknown>, status = 200): Response {
  return j({ ...body, chamadas_externas: { ...ctx.calls } }, status);
}

function noop(ctx: RunContext, action: string, reason: string, extra: Record<string, unknown> = {}): Response {
  console.warn(`ob-li-engage: ${action} sem efeito (${reason})`, JSON.stringify(extra));
  return reply(ctx, { ok: true, action, noop: reason, ...extra });
}

function elapsedMs(ctx: RunContext): number {
  return Date.now() - ctx.startedAt;
}

function hasBudgetFor(ctx: RunContext, ms: number): boolean {
  return elapsedMs(ctx) + ms <= PREPARE_BUDGET_MS;
}

// -----------------------------------------------------------------------------
// I/O: Unipile, OpenRouter, banco
// -----------------------------------------------------------------------------
async function unipileRequest(
  ctx: RunContext, method: string, path: string,
  init: { query?: Record<string, string>; json?: unknown; form?: FormData } = {},
): Promise<ProviderResult> {
  if (ctx.readOnly && method !== "GET") throw new Error(`somente leitura: ${method} ${path} recusado antes de sair`);
  const qs = init.query ? `?${new URLSearchParams(init.query)}` : "";
  const headers: Record<string, string> = { "X-API-KEY": ctx.unipileKey, accept: "application/json" };
  let body: string | FormData | undefined;
  if (init.json !== undefined) {
    headers["Content-Type"] = "application/json";
    body = JSON.stringify(init.json);
  }
  if (init.form) body = init.form;
  ctx.calls.unipile++;
  try {
    const r = await fetch(`${apiBase()}${path}${qs}`, { method, headers, body, signal: AbortSignal.timeout(HTTP_TIMEOUT_MS) });
    const data = await r.json().catch(() => null);
    return { status: r.status, data };
  } catch (e) {
    return { status: 0, data: { error: String(e) } };
  }
}

async function callLlm(ctx: RunContext, cfg: LlmConfig, vars: Record<string, string>, maxTokens: number): Promise<string> {
  const key = Deno.env.get("OPENROUTER_API_KEY");
  if (!key) {
    if (!ctx.readOnly) registrarChamadaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, registroSemChamadaIA("secret_ausente"), null, ctx.iaRef ?? null);
    throw new BarrierUnavailableError("OPENROUTER_API_KEY ausente");
  }
  ctx.calls.llm++;
  let r: Response;
  try {
    r = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${key}`,
        "Content-Type": "application/json",
        "HTTP-Referer": "https://outboundmachine.luby.com.br",
        "X-Title": "Luby Outbound Machine",
      },
      body: JSON.stringify({
        model: cfg.model,
        temperature: cfg.temperature,
        max_tokens: maxTokens,
        response_format: { type: "json_object" },
        // LGPD: FIXO, nunca configuravel. O texto do post e dado pessoal de terceiro.
        provider: { data_collection: "deny" },
        messages: [{ role: "user", content: renderPrompt(cfg.prompt, vars) }],
      }),
      signal: AbortSignal.timeout(LLM_TIMEOUT_MS),
    });
  } catch (e) {
    // Timeout e rede sao transitorios: barreira indisponivel, nada gravado, e a 5.0
    // prepara de novo. So o NOME do erro sai.
    if (!ctx.readOnly) registrarChamadaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, registroDaExcecaoIA(e), maxTokens, ctx.iaRef ?? null);
    throw new BarrierUnavailableError(`OpenRouter sem resposta (${cfg.promptId}): ${(e as Error)?.name ?? "erro"}`);
  }
  if (!r.ok) {
    // v22: le o corpo de erro (ja chegou; o timeout acima ainda vale) so para o registro, e lanca o MESMO erro de antes
    if (!ctx.readOnly) {
      let erroTexto = "";
      try { erroTexto = await r.text(); } catch { erroTexto = ""; }
      registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, erroTexto, r, maxTokens, ctx.iaRef ?? null);
    }
    throw new BarrierUnavailableError(`OpenRouter ${r.status} (${cfg.promptId})`);
  }
  // v22: r.text() + JSON.parse no lugar de r.json() (a mesma falha, se o corpo nao for JSON), para o registro ler o corpo
  let data: any;
  let texto = "";
  try {
    texto = await r.text();
    data = JSON.parse(texto);
  } catch {
    if (!ctx.readOnly) registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, texto, r, maxTokens, ctx.iaRef ?? null);
    throw new BarrierUnavailableError(`OpenRouter ${r.status} com corpo que nao e JSON (${cfg.promptId})`);
  }
  if (!ctx.readOnly) registrarRespostaIA(ctx.sb, EDGE_IA, cfg.promptId, cfg.model, r.status, texto, r, maxTokens, ctx.iaRef ?? null);
  const choice = data?.choices?.[0];
  const content = String(choice?.message?.content ?? "");
  if (!content) {
    throw new BarrierUnavailableError(`resposta vazia de ${cfg.promptId} [finish=${choice?.finish_reason ?? "?"} provider=${data?.provider ?? "?"}]`);
  }
  return content;
}

// Diagnostico SEM o conteudo (LGPD): so a forma da resposta.
async function callLlmJson<T>(
  ctx: RunContext, cfg: LlmConfig, vars: Record<string, string>, maxTokens: number, parse: (raw: string) => T,
): Promise<T> {
  const content = await callLlm(ctx, cfg, vars, maxTokens);
  try {
    return parse(content);
  } catch (e) {
    // O SyntaxError do JSON.parse (V8) cita um TRECHO da resposta, e a resposta pode
    // citar o post. Os erros dos parsers daqui sao frases fixas e podem sair.
    const why = e instanceof SyntaxError ? "json_invalido" : String((e as Error)?.message ?? e);
    throw new BarrierUnavailableError(`${cfg.promptId} ilegivel [chars=${content.length}]: ${why}`);
  }
}

function latestIso(...dates: (string | null | undefined)[]): string | null {
  const valid = dates.filter(Boolean).map((d) => Date.parse(d!)).filter(Number.isFinite);
  return valid.length ? new Date(Math.max(...valid)).toISOString() : null;
}

// Os tres prompts novos NAO tem fallback: ausente ou inativo, nenhum texto sai.
async function loadCommentPrompt(ctx: RunContext, promptId: string): Promise<LlmConfig> {
  const cached = ctx.prompts.get(promptId);
  if (cached) return cached;
  const readAt = new Date().toISOString();
  const p: any = must(await ctx.sb.from("prompts").select("prompt, updated_at").eq("id", promptId).maybeSingle(), "prompts");
  const c: any = must(await ctx.sb.from("prompt_configs")
    .select("llm_model, temperature, active, updated_at").eq("prompt_id", promptId).maybeSingle(), "prompt_configs");
  if (!p?.prompt || !c?.llm_model || c.active !== true) {
    throw new BarrierUnavailableError(`prompt ${promptId} ausente ou inativo`);
  }
  const cfg = { promptId, prompt: p.prompt, model: c.llm_model, temperature: Number(c.temperature ?? 0), updatedAt: latestIso(p.updated_at, c.updated_at), readAt };
  ctx.prompts.set(promptId, cfg);
  return cfg;
}

// A triagem de CURTIDA e a do v1 sem mudanca (RF-34): mesmo prompt, mesmo fallback e o
// mesmo modelo padrao da ob-eng-scan-posts. A unica diferenca e conferir o `error` do
// supabase-js: um soluco do PostgREST nao pode trocar o prompt calibrado pelo embutido.
async function loadReactionScreenPrompt(ctx: RunContext): Promise<LlmConfig> {
  const cached = ctx.prompts.get(SCREEN_PROMPT_ID);
  if (cached) return cached;
  const readAt = new Date().toISOString();
  const p: any = must(await ctx.sb.from("prompts").select("prompt, updated_at").eq("id", SCREEN_PROMPT_ID).maybeSingle(), "prompts");
  const c: any = must(await ctx.sb.from("prompt_configs")
    .select("llm_model, temperature, active, updated_at").eq("prompt_id", SCREEN_PROMPT_ID).maybeSingle(), "prompt_configs");
  const usable = c?.active === false ? null : c;
  if (!p?.prompt) console.warn(`ob-li-engage: prompt ${SCREEN_PROMPT_ID} ausente; usando fallback embutido`);
  if (!usable) console.warn(`ob-li-engage: config ${SCREEN_PROMPT_ID} ausente/inativa; usando modelo padrao`);
  const cfg = {
    promptId: SCREEN_PROMPT_ID,
    prompt: p?.prompt ?? SCREEN_PROMPT_FALLBACK,
    model: usable?.llm_model ?? SCREEN_MODEL_FALLBACK,
    temperature: Number(usable?.temperature ?? 0),
    updatedAt: latestIso(p?.updated_at, usable?.updated_at),
    readAt,
  };
  ctx.prompts.set(SCREEN_PROMPT_ID, cfg);
  return cfg;
}

async function recordEngagement(ctx: RunContext, id: string | null, transition: string, patch: Record<string, unknown>): Promise<any> {
  if (ctx.readOnly) throw new Error(`somente leitura: ob_li_record_engagement(${transition}) recusado`);
  const { data, error } = await ctx.sb.rpc("ob_li_record_engagement", {
    p_engagement_id: id, p_transition: transition, p_patch: patch,
  });
  if (error) throw new LedgerError(transition, error);
  return data;
}

const ENGAGEMENT_COLUMNS =
  "id, action, campaign_id, enrollment_id, step_id, lead_id, unipile_account_id, post_id, post_url, posted_at, " +
  "reaction_type, comment_text, comment_language, status, attempts, payload";

async function loadEngagement(ctx: RunContext, id: string): Promise<any | null> {
  return must(await ctx.sb.from("ob_li_engagements").select(ENGAGEMENT_COLUMNS).eq("id", id).maybeSingle(), "ob_li_engagements");
}

async function loadOutbox(ctx: RunContext, enrollment: any): Promise<any | null> {
  const columns = "id, provider_id, public_identifier, network_distance";
  if (enrollment.active_li_outbox_id) {
    const byId = must(await ctx.sb.from("li_outbox").select(columns).eq("id", enrollment.active_li_outbox_id).maybeSingle(), "li_outbox");
    if (byId) return byId;
  }
  return must(await ctx.sb.from("li_outbox").select(columns).eq("ob_enrollment_id", enrollment.id).maybeSingle(), "li_outbox");
}

// Tudo o que a reconferencia (#69) e a execucao precisam, lido do banco. Nenhuma conta,
// perfil ou post vem do corpo da chamada.
async function loadStepContext(ctx: RunContext, enrollmentId: string, stepId: string): Promise<StepContext | { httpStatus: number; error: string }> {
  const enrollment: any = must(await ctx.sb.from("ob_enrollments")
    .select("id, lead_id, campaign_id, sequence_id, status, assigned_linkedin_account, active_li_outbox_id")
    .eq("id", enrollmentId).maybeSingle(), "ob_enrollments");
  if (!enrollment) return { httpStatus: 404, error: "matricula_inexistente" };
  const step: any = must(await ctx.sb.from("ob_steps").select("id, sequence_id, type, content")
    .eq("id", stepId).maybeSingle(), "ob_steps");
  if (!step) return { httpStatus: 404, error: "passo_inexistente" };
  if (step.sequence_id !== enrollment.sequence_id) return { httpStatus: 409, error: "passo_fora_da_sequencia_da_matricula" };
  const action = STEP_ACTIONS[step.type];
  if (!action) return { httpStatus: 409, error: "passo_nao_e_de_engajamento" };
  const campaign: any = must(await ctx.sb.from("ob_campaigns").select("id, status, li_engagement_steps")
    .eq("id", enrollment.campaign_id).maybeSingle(), "ob_campaigns");
  const lead: any = must(await ctx.sb.from("ob_leads").select("id, linkedin_url")
    .eq("id", enrollment.lead_id).maybeSingle(), "ob_leads");
  if (!campaign || !lead) return { httpStatus: 404, error: "campanha_ou_lead_inexistente" };
  const sender = enrollment.assigned_linkedin_account
    ? must(await ctx.sb.from("li_senders").select("unipile_account_id, provider_id, active")
        .eq("unipile_account_id", enrollment.assigned_linkedin_account).maybeSingle(), "li_senders")
    : null;
  const outbox = await loadOutbox(ctx, enrollment);
  return { enrollment, step, campaign, lead, sender, outbox, action };
}

// RF-20 e #69: o pg_net drena DEPOIS da pausa, entao a campanha pausada no intervalo
// entre o tick e a chegada da chamada tem de parar AQUI, antes de qualquer provedor.
export function dispatchBlockReason(sc: Pick<StepContext, "campaign" | "enrollment" | "sender">, rowAccount: string | null): string | null {
  if (sc.campaign.status !== "active") return "campanha_nao_ativa";
  if (sc.campaign.li_engagement_steps !== true) return "chave_desligada";
  if (!DISPATCHABLE_ENROLLMENT_STATUSES.includes(sc.enrollment.status)) return "matricula_inativa";
  if (!sc.enrollment.assigned_linkedin_account) return "matricula_sem_conta";
  if (rowAccount && rowAccount !== sc.enrollment.assigned_linkedin_account) return "conta_diferente_da_matricula";
  if (!sc.sender) return "conta_inexistente";
  if (sc.sender.active !== true) return "conta_inativa";
  return null;
}

async function fetchYearCutoff(ctx: RunContext, accountId: string): Promise<string> {
  const cutoff = must(await ctx.sb.rpc("ob_eng_post_min_posted_at", { p_account_id: accountId }), "ob_eng_post_min_posted_at");
  if (typeof cutoff !== "string" || !Number.isFinite(Date.parse(cutoff))) {
    throw new Error(`ob_eng_post_min_posted_at: corte de ano ilegivel (${cutoff})`);
  }
  return cutoff;
}

async function saveProfileIdentity(ctx: RunContext, outboxId: string, data: any): Promise<void> {
  // A quarta escrita da edge, com a trava no proprio sink como as outras tres (review m6).
  if (ctx.readOnly) return;
  const patch: Record<string, unknown> = { updated_at: new Date().toISOString() };
  if (data?.provider_id) patch.provider_id = data.provider_id;
  if (data?.public_identifier) patch.public_identifier = data.public_identifier;
  if (data?.network_distance) patch.network_distance = data.network_distance;
  const { error } = await ctx.sb.from("li_outbox").update(patch).eq("id", outboxId);
  if (error) throw new Error(`li_outbox update: ${error.message}`);
}

// -----------------------------------------------------------------------------
// Handler
// -----------------------------------------------------------------------------
const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ACTIONS = ["visit", "prepare", "like", "comment", "reconcile", "watch", "preview"];

function invalidBodyReason(body: any): string | null {
  if (!body || typeof body !== "object" || Array.isArray(body)) return "corpo_invalido";
  if (!ACTIONS.includes(body.action)) return "acao_invalida";
  if (body.action === "preview") {
    const limit = body.limit ?? PREVIEW_MAX_LIMIT;
    return UUID_PATTERN.test(String(body.campaign_id ?? "")) && Number.isInteger(limit) && limit >= 1 && limit <= PREVIEW_MAX_LIMIT
      ? null : "preview_exige_campaign_id_e_limit_de_1_a_3";
  }
  if (body.action === "watch") {
    const ids = body.engagement_ids;
    return Array.isArray(ids) && ids.length >= 1 && ids.length <= WATCH_MAX_IDS
      && ids.every((id: unknown) => UUID_PATTERN.test(String(id))) && new Set(ids).size === ids.length
      ? null : "watch_exige_engagement_ids";
  }
  if (body.action === "prepare") {
    return UUID_PATTERN.test(String(body.enrollment_id ?? "")) && UUID_PATTERN.test(String(body.step_id ?? ""))
      ? null : "prepare_exige_enrollment_id_e_step_id";
  }
  return UUID_PATTERN.test(String(body.engagement_id ?? "")) ? null : "exige_engagement_id";
}

export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return j({ error: "method not allowed" }, 405);
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return j({ error: "engajamento desabilitado: configure LI_PUSH_SECRET" }, 403);
  if (req.headers.get("x-li-secret") !== secret) return j({ error: "unauthorized" }, 401);
  const unipileKey = Deno.env.get("UNIPILE_API_KEY");
  if (!unipileKey || !dsnRoot()) return j({ error: "UNIPILE_API_KEY ou UNIPILE_DSN ausente" }, 500);
  const body = await req.json().catch(() => null);
  const invalid = invalidBodyReason(body);
  if (invalid) return j({ error: invalid, actions: ACTIONS }, 400);
  const ctx: RunContext = {
    sb: createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!),
    unipileKey,
    startedAt: Date.now(),
    calls: { unipile: 0, llm: 0 },
    prompts: new Map(),
    action: body.action,
    readOnly: body.action === "preview",
  };
  try {
    return await dispatchAction(ctx, body);
  } catch (e) {
    console.error(`ob-li-engage: ${body.action} falhou`, JSON.stringify({ body, error: String(e) }));
    return reply(ctx, { ok: false, action: body.action, error: String(e) }, 500);
  }
}

function dispatchAction(ctx: RunContext, body: any): Promise<Response> {
  if (body.action === "prepare") return handlePrepare(ctx, body.enrollment_id, body.step_id);
  if (body.action === "reconcile") return handleReconcile(ctx, body.engagement_id);
  if (body.action === "watch") return handleWatch(ctx, body.engagement_ids.map(String));
  if (body.action === "preview") return handlePreview(ctx, body.campaign_id, body.limit ?? PREVIEW_MAX_LIMIT);
  return handleExecution(ctx, body.action, body.engagement_id);
}

// -----------------------------------------------------------------------------
// Execucao (visit, like, comment): carregar, reconferir, reivindicar, agir
// -----------------------------------------------------------------------------
type ClaimState = { providerWriteStarted: boolean; settled: boolean };
type Execution = { ctx: RunContext; row: any; sc: StepContext; state: ClaimState };

async function handleExecution(ctx: RunContext, action: "visit" | "like" | "comment", engagementId: string): Promise<Response> {
  const row = await loadEngagement(ctx, engagementId);
  if (!row) return reply(ctx, { ok: false, action, error: "engajamento_inexistente" }, 404);
  if (row.action !== action) return reply(ctx, { ok: false, action, error: `linha_e_de_${row.action}` }, 409);
  if (row.status !== "queued") return noop(ctx, action, `linha_${row.status}`, { engagement_id: row.id });
  const loaded = await loadStepContext(ctx, row.enrollment_id, row.step_id);
  if ("httpStatus" in loaded) return reply(ctx, { ok: false, action, error: loaded.error }, loaded.httpStatus);
  if (loaded.action !== action) return reply(ctx, { ok: false, action, error: "passo_de_outra_acao" }, 409);
  const blocked = dispatchBlockReason(loaded, row.unipile_account_id);
  if (blocked) return noop(ctx, action, blocked, { engagement_id: row.id });
  const claimed = await claimRow(ctx, row);
  if (claimed instanceof Response) return claimed;
  const exec: Execution = { ctx, row, sc: loaded, state: { providerWriteStarted: false, settled: false } };
  try {
    if (action === "visit") return await executeVisit(exec);
    if (action === "like") return await executeLike(exec);
    return await executeComment(exec);
  } catch (e) {
    return await releaseAfterCrash(exec, e);
  }
}

// queued -> in_flight e o update condicional: duas entregas da mesma linha se
// enfileiram no FOR UPDATE da funcao, e a segunda recebe no-op.
async function claimRow(ctx: RunContext, row: any): Promise<true | Response> {
  let res: any;
  try {
    res = await recordEngagement(ctx, row.id, "in_flight", {});
  } catch (e) {
    return reply(ctx, { ok: false, action: row.action, error: "reivindicacao_recusada", detail: String(e) }, 409);
  }
  if (res?.noop || res?.previous !== "queued") {
    return noop(ctx, row.action, "nao_reivindicada", { engagement_id: row.id, status: res?.status ?? null });
  }
  return true;
}

// Erro inesperado DEPOIS da reivindicacao. Antes de o provedor ser chamado, a linha
// volta para a fila (nada saiu). Depois, o comentario vira uncertain (pode ter saido);
// visita e curtida ficam em in_flight para a 5.0 recolocar depois de 15 min.
async function releaseAfterCrash(exec: Execution, e: unknown): Promise<Response> {
  const { ctx, row, state } = exec;
  console.error(`ob-li-engage: ${row.action} falhou depois da reivindicacao`, JSON.stringify({
    engagement_id: row.id, account: row.unipile_account_id, post_id: row.post_id,
    provider_write_started: state.providerWriteStarted, error: String(e),
  }));
  if (!state.settled && !state.providerWriteStarted) {
    await safeRecord(ctx, row, "requeue", { reason: "li_engage:erro_interno_antes_do_provedor" });
  } else if (!state.settled && row.action === "comment") {
    await safeRecord(ctx, row, "uncertain", { reason: "li_engage:erro_interno_depois_do_envio" });
  }
  return reply(ctx, { ok: false, action: row.action, engagement_id: row.id, error: String(e) }, 500);
}

async function safeRecord(ctx: RunContext, row: any, transition: string, patch: Record<string, unknown>): Promise<void> {
  try {
    await recordEngagement(ctx, row.id, transition, patch);
  } catch (e) {
    console.error(`ob-li-engage: ledger falhou ao gravar ${transition}`, JSON.stringify({
      engagement_id: row.id, account: row.unipile_account_id, post_id: row.post_id, error: String(e),
    }));
  }
}

// Grava o resultado de um ato que o PROVEDOR JA ACEITOU. Se o ledger falhar aqui, o
// console.error e o ultimo rastro de um ato publico (licao da unipile-push v25).
async function recordAccepted(exec: Execution, transition: string, patch: Record<string, unknown>): Promise<any> {
  try {
    const res = await recordEngagement(exec.ctx, exec.row.id, transition, patch);
    exec.state.settled = true;
    return res;
  } catch (e) {
    console.error("ob-li-engage: LEDGER FALHOU DEPOIS DE O PROVEDOR ACEITAR", JSON.stringify({
      action: exec.row.action, engagement_id: exec.row.id, account: exec.row.unipile_account_id,
      lead_id: exec.row.lead_id, post_id: exec.row.post_id, comment_id: patch.comment_id ?? null, error: String(e),
    }));
    throw e;
  }
}

async function settle(exec: Execution, transition: string, patch: Record<string, unknown>): Promise<Response> {
  const res = await recordEngagement(exec.ctx, exec.row.id, transition, patch);
  exec.state.settled = true;
  return reply(exec.ctx, {
    ok: true, action: exec.row.action, engagement_id: exec.row.id, status: res?.status ?? null,
    event_type: res?.event_type ?? null, reason: patch.reason ?? null,
  });
}

function postFailurePatch(motive: string, status: number | null, data: any): Record<string, unknown> {
  return {
    family: "contexto_post",
    reason: motive === "post_fora_da_data" ? "li_engage:post_fora_da_data" : "li_engage:post_indisponivel",
    payload: { noop: motive, http: status, type: data?.type ?? null },
  };
}

// O coracao da decisao 4: a origem do erro decide a transicao. `phase` diz se o erro
// veio de uma LEITURA (nada saiu) ou da ESCRITA no LinkedIn (pode ter saido).
async function settleProviderError(exec: Execution, result: ProviderResult, phase: "read" | "write"): Promise<Response> {
  const { row } = exec;
  const err = classifyEngageError(result.status, result.data);
  if (err.origin === "post") {
    if (row.action === "visit") return settle(exec, "skipped", profileNotFoundPatch(result));
    return settle(exec, "failed", postFailurePatch(err.motive, result.status, result.data));
  }
  if (err.origin === "lead") {
    // Perfil inalcancavel: a visita e pulada como perfil inexistente; na curtida/comentario o post
    // conta como tentado, com noop (fora da taxa do alerta), e o preparo seguinte pula o passo pelo
    // `noop` desta linha (stepHasUnreachableLead), sem depender de a leitura dar o 422 de novo.
    if (row.action === "visit") return settle(exec, "skipped", profileNotFoundPatch(result));
    return settle(exec, "failed", {
      ...profileNotFoundPatch(result),
      payload: { noop: err.motive, http: result.status, type: result.data?.type ?? null },
    });
  }
  if (err.origin === "incerto") {
    if (phase === "write" && row.action === "comment") {
      return settle(exec, "uncertain", { reason: `li_engage:incerto:${err.motive}`, payload: { http: result.status, type: result.data?.type ?? null } });
    }
    return settle(exec, "requeue", { reason: `li_engage:transitorio:${err.motive}`, payload: { http: result.status, klass: err.klass } });
  }
  return deferForAccount(exec, err, result);
}

async function deferForAccount(exec: Execution, err: EngageError, result: ProviderResult): Promise<Response> {
  const { ctx, row } = exec;
  if (err.deferClass === "422_desconhecido") {
    const previous = await countUnknown4xx(ctx, row);
    if (previous + 1 >= MAX_UNKNOWN_4XX_PER_ROW) {
      return settle(exec, "failed", {
        reason: "li_engage:422_desconhecido",
        payload: { http: result.status, type: result.data?.type ?? null, ocorrencias: previous + 1, corpo: errorBody(result.data) },
      });
    }
  }
  if (err.shout) {
    console.error(`ob-li-engage: ${err.motive} - erro de CONFIGURACAO ou de chave, nao deste lead`, JSON.stringify({
      action: row.action, engagement_id: row.id, account: row.unipile_account_id, http: result.status,
    }));
  }
  const res = await recordEngagement(ctx, row.id, "requeue", {
    reason: `li_engage:${err.motive}`,
    adiamento: {
      classe: err.deferClass, status: result.status, type: result.data?.type ?? null,
      motivo: err.motive, grita: err.shout, corpo: errorBody(result.data),
    },
  });
  exec.state.settled = true;
  const body = {
    ok: !err.shout, action: row.action, engagement_id: row.id, status: res?.status ?? null,
    adiado: err.deferClass, motivo: err.motive, event_type: res?.event_type ?? null,
  };
  return reply(ctx, err.shout ? { ...body, error: shoutLabel(err.motive) } : body, err.shout ? 502 : 200);
}

// 401/403 cru e a NOSSA chave (#29); rota inexistente e configuracao (#15).
function shoutLabel(motive: string): string {
  return motive.startsWith("http_") ? "unipile_auth" : motive;
}

async function countUnknown4xx(ctx: RunContext, row: any): Promise<number> {
  const rows: any[] = must(await ctx.sb.from("ob_activities").select("id")
    .eq("enrollment_id", row.enrollment_id).eq("event_type", DEFER_EVENT)
    .eq("payload->>engagement_id", row.id).eq("payload->>classe", "422_desconhecido"), "ob_activities") ?? [];
  return rows.length;
}

// --- visit -------------------------------------------------------------------
function profileNotFoundPatch(result: ProviderResult | null): Record<string, unknown> {
  return {
    family: "nao_avaliavel",
    reason: "li_engage:perfil_nao_encontrado",
    payload: result ? { http: result.status, type: result.data?.type ?? null } : { motivo: "sem_identificador" },
  };
}

async function executeVisit(exec: Execution): Promise<Response> {
  const { ctx, row, sc } = exec;
  const identifier = sc.outbox?.public_identifier ?? identFromUrl(sc.lead.linkedin_url) ?? sc.outbox?.provider_id ?? null;
  if (!identifier) return settle(exec, "skipped", profileNotFoundPatch(null));
  exec.state.providerWriteStarted = true;
  const result = await unipileRequest(ctx, "GET", `/users/${encodeURIComponent(identifier)}`, {
    query: { account_id: row.unipile_account_id, notify: "true" },
  });
  if (!isSuccess(result.status)) return settleProviderError(exec, result, "write");
  await saveVisitIdentity(ctx, sc, row, result.data);
  const res = await recordAccepted(exec, "done", { payload: { http: result.status } });
  console.info(`ob-li-engage: visit done engagement=${row.id} account=${row.unipile_account_id}`);
  return reply(ctx, { ok: true, action: "visit", engagement_id: row.id, status: res?.status ?? null, event_type: res?.event_type ?? null });
}

// A visita ja devolve provider_id e network_distance (#123): grava no li_outbox sem um
// lookup a parte. A prioridade do ob_tick depende de network_distance.
async function saveVisitIdentity(ctx: RunContext, sc: StepContext, row: any, data: any): Promise<void> {
  if (!sc.outbox) {
    console.warn(`ob-li-engage: visita sem li_outbox para gravar a identidade (engagement=${row.id})`);
    return;
  }
  try {
    await saveProfileIdentity(ctx, sc.outbox.id, data);
  } catch (e) {
    console.error("ob-li-engage: falha ao gravar a identidade da visita no li_outbox", JSON.stringify({ engagement_id: row.id, error: String(e) }));
  }
}

// --- like --------------------------------------------------------------------
async function executeLike(exec: Execution): Promise<Response> {
  const { ctx, row } = exec;
  const cutoff = await fetchYearCutoff(ctx, row.unipile_account_id);
  if (!isWithinLikeWindow(row.posted_at, cutoff)) {
    return settle(exec, "failed", postFailurePatch("post_fora_da_data", null, null));
  }
  const reaction = String(row.reaction_type ?? "linkedin_like");
  if (!REACTIONS.has(reaction)) {
    return settle(exec, "failed", { family: "validacao", reason: "li_engage:reacao_invalida", payload: { noop: "reacao_invalida" } });
  }
  exec.state.providerWriteStarted = true;
  const result = await unipileRequest(ctx, "POST", "/posts/reaction", {
    json: { account_id: row.unipile_account_id, post_id: row.post_id, reaction_type: v1Reaction(reaction) },
  });
  if (isSuccess(result.status) || isAlreadyReacted(result.data)) {
    const payload = isSuccess(result.status)
      ? { http: result.status }
      : { http: result.status, noop: "already_reacted", origem: "pre_existente" };
    const res = await recordAccepted(exec, "done", { reaction_type: reaction, payload });
    console.info(`ob-li-engage: like done engagement=${row.id} account=${row.unipile_account_id} post=${row.post_id}`);
    return reply(ctx, { ok: true, action: "like", engagement_id: row.id, status: res?.status ?? null, event_type: res?.event_type ?? null });
  }
  return settleProviderError(exec, result, "write");
}

// --- comment -----------------------------------------------------------------
// RF-37 na ULTIMA barreira: a execucao nao confia que a linha na fila traz texto validado. Sem
// texto, sem idioma, ou com texto que o validador reprova, e bug de quem enfileirou.
export function commentRowProblem(row: any): string | null {
  if (!normalizeStepLanguage(row?.comment_language)) return "sem_idioma_na_linha";
  if (typeof row?.comment_text !== "string" || !row.comment_text.trim()) return "sem_texto_na_linha";
  const violations = validateCommentText(row.comment_text);
  return violations.length ? `validacao:${violations[0]}` : null;
}

async function executeComment(exec: Execution): Promise<Response> {
  const { ctx, row, sc } = exec;
  const cutoff = await fetchYearCutoff(ctx, row.unipile_account_id);
  if (!isWithinCommentWindow(row.posted_at, cutoff, Date.now())) {
    return settle(exec, "failed", postFailurePatch("post_fora_da_data", null, null));
  }
  const problem = commentRowProblem(row);
  if (problem) {
    // failed SEM noop, de proposito: conta no alerta, porque e defeito de quem enfileirou.
    console.error("ob-li-engage: comentario na fila sem texto publicavel", JSON.stringify({
      engagement_id: row.id, account: row.unipile_account_id, post_id: row.post_id, problema: problem,
    }));
    return settle(exec, "failed", { family: "validacao", reason: `li_engage:${problem}`, payload: { problema: problem } });
  }
  if (!sc.sender.provider_id) {
    return deferForAccount(exec, { origin: "conta_recusou", deferClass: "recusou", motive: "conta_sem_provider_id", shout: true, klass: "unknown" },
      { status: 0, data: null });
  }
  const search = await findOwnComment(ctx, row.unipile_account_id, row.post_id, sc.sender.provider_id, row.comment_text);
  if (!search.proven) return settleUnprovenPrecheck(exec, search);
  if (search.found) return recordFoundComment(exec, search.found, "pre_conferencia");
  const lateBlock = await recheckBeforePost(exec);
  if (lateBlock) return lateBlock;
  return postComment(exec);
}

// #69 de novo, colado no POST: a pre-conferencia pode levar ate 100 s, e uma pausa nesse
// intervalo tem de impedir o ato publico. Nada saiu ainda, entao a linha volta para a fila.
async function recheckBeforePost(exec: Execution): Promise<Response | null> {
  const { ctx, row } = exec;
  const fresh = await loadStepContext(ctx, row.enrollment_id, row.step_id);
  const blocked = "httpStatus" in fresh ? fresh.error : dispatchBlockReason(fresh, row.unipile_account_id);
  if (!blocked) return null;
  console.warn(`ob-li-engage: comment barrado na reconferencia antes do POST (${blocked})`, JSON.stringify({ engagement_id: row.id }));
  return settle(exec, "requeue", { reason: `li_engage:reconferencia_antes_do_post:${blocked}` });
}

// Pre-conferencia NAO provada NAO publica. Nada saiu, entao nunca e uncertain.
async function settleUnprovenPrecheck(exec: Execution, search: UnprovenSearch): Promise<Response> {
  if (search.reason === "paginas_esgotadas") {
    return settle(exec, "failed", {
      family: "contexto_post", reason: "li_engage:pre_conferencia_excedeu_paginas",
      payload: { noop: "pre_conferencia_excedeu_paginas", paginas: search.pages },
    });
  }
  if (search.reason === "sem_items") {
    return settle(exec, "requeue", { reason: "li_engage:pre_conferencia_sem_items", payload: { http: search.status, paginas: search.pages } });
  }
  return settleProviderError(exec, { status: search.status, data: search.data }, "read");
}

async function recordFoundComment(exec: Execution, found: CommentItem, origin: string): Promise<Response> {
  const { ctx, row } = exec;
  const divergent = found.text != null && found.text !== row.comment_text;
  const patch: Record<string, unknown> = {
    comment_id: found.id,
    payload: { achado_por: origin, texto_divergente: divergent },
  };
  if (divergent) {
    // BUG-02 / #180: `comment_text` passa a ser o que esta DE FATO no ar, para a lista de
    // remocao do RF-41 nao mentir. Mas o texto que a campanha tinha escrito e aprovado
    // (validador + juiz) se perdia aqui: ele nao existia em nenhum outro lugar, e com ele ia
    // embora a rastreabilidade do que a maquina produziu. Guardamos o original no payload.
    // Decisao da Karime, 2026-09-25.
    // ATENCAO: `comment_language` continua descrevendo o texto DA CAMPANHA (o idioma do passo),
    // e nao o texto encontrado - por isso os dois podem divergir numa linha herdada. Quem le a
    // lista usa `origem` (do ob_li_engagement_status) para saber qual e qual.
    // ⛔ 400, nao 1250. O payload tem CHECK de 2 KB e o escritor TRUNCA em vez de falhar -
    // e a truncagem reconstroi o payload preservando so os carimbos da propria funcao, entre
    // os quais `achado_por` NAO esta. Como `achado_por` hoje e o discriminador de tres
    // leitores (a taxa de resposta, a `origem` da lista de remocao e a agenda do
    // acompanhamento), perde-lo silenciosamente reintroduziria BUG-01 e BUG-02. Nosso texto e
    // limitado pelo validador do RF-36 a 300 caracteres, entao 400 cabe com folga e o payload
    // fica em ~500 bytes, longe do teto. Nunca aumente este numero sem antes tornar
    // `achado_por` sobrevivente da truncagem (ver BUG-12 em bugs.md).
    const anterior = typeof row.comment_text === "string" ? row.comment_text.trim() : "";
    if (anterior) {
      (patch.payload as Record<string, unknown>).texto_que_sairia = clip(anterior, 400);
    }
    patch.comment_text = clip(found.text, 1250);
  }
  const res = await recordAccepted(exec, "done", patch);
  console.info(`ob-li-engage: ${row.action} achou o comentario (${origin}) engagement=${row.id} comment=${found.id}`);
  return reply(ctx, {
    ok: true, action: row.action, engagement_id: row.id, status: res?.status ?? null,
    comment_id: found.id, achado_por: origin, posted: false,
  });
}

async function postComment(exec: Execution): Promise<Response> {
  const { ctx, row } = exec;
  const form = new FormData();
  form.append("account_id", row.unipile_account_id);
  form.append("text", row.comment_text);
  exec.state.providerWriteStarted = true;
  const result = await unipileRequest(ctx, "POST", `/posts/${encodeURIComponent(row.post_id)}/comments`, { form });
  if (isSuccess(result.status)) {
    const commentId = result.data?.comment_id != null ? String(result.data.comment_id) : null;
    if (!commentId) {
      return settle(exec, "uncertain", { reason: "li_engage:incerto:resposta_sem_comment_id", payload: { http: result.status } });
    }
    const res = await recordAccepted(exec, "done", { comment_id: commentId, payload: { http: result.status } });
    console.info(`ob-li-engage: comment done engagement=${row.id} account=${row.unipile_account_id} post=${row.post_id} comment=${commentId}`);
    return reply(ctx, { ok: true, action: "comment", engagement_id: row.id, status: res?.status ?? null, comment_id: commentId, posted: true });
  }
  return settleProviderError(exec, result, "write");
}

// --- busca do nosso comentario (pre-conferencia e reconcile) -----------------
export type CommentItem = { id: string; author_id: string | null; text: string | null };
type UnprovenSearch = { proven: false; reason: "http" | "sem_items" | "paginas_esgotadas" | "orcamento_de_tempo"; status: number; data: any; pages: number };
type CommentSearch = { proven: true; found: CommentItem | null; pages: number } | UnprovenSearch;

// A ordem da Unipile NAO e confiavel (#126): varre TODOS os itens de TODAS as paginas.
// "Nao achei" so vale lido ate cursor nulo, com 200 e items em array em cada pagina.
export async function findOwnComment(
  ctx: RunContext, accountId: string, socialId: string, ownProviderId: string, expectedText: string | null,
): Promise<CommentSearch> {
  let cursor: string | null = null;
  for (let page = 1; page <= MAX_COMMENT_PAGES; page++) {
    const query: Record<string, string> = { account_id: accountId, limit: String(COMMENTS_PAGE_LIMIT) };
    if (cursor) query.cursor = cursor;
    const result = await unipileRequest(ctx, "GET", `/posts/${encodeURIComponent(socialId)}/comments`, { query });
    if (result.status !== 200) return { proven: false, reason: "http", status: result.status, data: result.data, pages: page };
    if (!Array.isArray(result.data?.items)) return { proven: false, reason: "sem_items", status: result.status, data: null, pages: page };
    const own = pickOwnComment(result.data.items, ownProviderId, expectedText);
    if (own) return { proven: true, found: own, pages: page };
    cursor = result.data?.cursor ?? null;
    if (!cursor) return { proven: true, found: null, pages: page };
  }
  return { proven: false, reason: "paginas_esgotadas", status: 200, data: null, pages: MAX_COMMENT_PAGES };
}

export function pickOwnComment(items: any[], ownProviderId: string, expectedText: string | null): CommentItem | null {
  const own = items
    .filter((item) => item?.author_details?.id === ownProviderId && item?.id != null)
    .map((item) => ({ id: String(item.id), author_id: item.author_details.id, text: item.text ?? null }));
  return own.find((item) => expectedText != null && item.text === expectedText) ?? own[0] ?? null;
}

// -----------------------------------------------------------------------------
// reconcile: so leitura. Tres buscas sem achar, espalhadas por 1 h, gravam failed; a
// vaga do comentario segue queimada (#129).
// -----------------------------------------------------------------------------
async function handleReconcile(ctx: RunContext, engagementId: string): Promise<Response> {
  const row = await loadEngagement(ctx, engagementId);
  if (!row) return reply(ctx, { ok: false, action: "reconcile", error: "engajamento_inexistente" }, 404);
  if (row.action !== "comment") return reply(ctx, { ok: false, action: "reconcile", error: "reconcile_so_de_comentario" }, 409);
  if (row.status !== "uncertain") return noop(ctx, "reconcile", `linha_${row.status}`, { engagement_id: row.id });
  const sender: any = must(await ctx.sb.from("li_senders").select("unipile_account_id, provider_id")
    .eq("unipile_account_id", row.unipile_account_id).maybeSingle(), "li_senders");
  if (!sender?.provider_id) {
    console.error(`ob-li-engage: reconcile sem provider_id da conta ${row.unipile_account_id}`);
    return reply(ctx, { ok: false, action: "reconcile", engagement_id: row.id, error: "conta_sem_provider_id" }, 409);
  }
  const search = await findOwnComment(ctx, row.unipile_account_id, row.post_id, sender.provider_id, row.comment_text);
  const exec: Execution = { ctx, row, sc: null as any, state: { providerWriteStarted: true, settled: false } };
  if (!search.proven && search.reason === "http" && classifyPostFailure(search.status, search.data)) {
    // O post sumiu: o nosso comentario, se saiu, sumiu junto. A vaga segue queimada.
    return settle(exec, "failed", postFailurePatch("post_indisponivel", search.status, search.data));
  }
  if (!search.proven) {
    // 401/403 cru e rota inexistente sao a NOSSA chave ou configuracao (#29, #15): gritam, como
    // nas outras acoes. Senao uma chave rotacionada prenderia todo uncertain em silencio.
    const err = search.reason === "http" ? classifyEngageError(search.status, search.data) : null;
    if (err?.shout) {
      console.error(`ob-li-engage: reconcile ${search.status} (${err.motive}) - erro de CONFIGURACAO ou de chave, nao deste lead`, JSON.stringify({
        engagement_id: row.id, account: row.unipile_account_id,
      }));
      return reply(ctx, { ok: false, action: "reconcile", engagement_id: row.id, error: shoutLabel(err.motive), http: search.status }, 502);
    }
    return noop(ctx, "reconcile", "busca_nao_provada", { engagement_id: row.id, motivo: search.reason, http: search.status });
  }
  if (search.found) return recordFoundComment(exec, search.found, "reconcile");
  return recordReconcileMiss(exec);
}

async function recordReconcileMiss(exec: Execution): Promise<Response> {
  const { ctx, row } = exec;
  const miss = await recordEngagement(ctx, row.id, "reconcile_miss", {});
  const searches = Number(miss?.reconcile_buscas ?? 0);
  const since = Date.parse(String(miss?.incerto_desde ?? miss?.reconcile_primeira ?? ""));
  const windowDone = Number.isFinite(since) && Date.now() - since >= RECONCILE_MIN_WINDOW_MS;
  if (searches >= RECONCILE_MIN_SEARCHES && windowDone) {
    return settle(exec, "failed", {
      reason: "li_engage:reconcile_nao_achou",
      payload: { noop: "reconcile_nao_achou", buscas: searches },
    });
  }
  return reply(ctx, { ok: true, action: "reconcile", engagement_id: row.id, status: "uncertain", buscas: searches, achou: false });
}

// -----------------------------------------------------------------------------
// watch (tarefa 6.0): le a thread de cada comentario publicado e avisa UMA vez no
// Discord quando o LEAD responde (RF-39, RF-40). So leitura na Unipile.
//
// Quem chama e o cron ob_li_comment_watch, com os comentarios de UMA conta por chamada
// (`engagement_ids`, ate 10). Antes de enfileirar, o cron ja reservou uma leitura por
// item (ob_li_reserve_read, #61) e ja avancou a agenda (watch_dispatched): esta acao nao
// agenda nada, so registra o que leu - watch_read (leitura provada sem resposta),
// reply_received ou comment_gone. Leitura NAO provada nao grava nada: se era a ultima
// checagem, o despacho ja a deixou devida de novo em 1 h (review M1 da 6.0).
//
// >>> NAO E RESPOSTA DA CAMPANHA (RF-40, #35). Nada de ob_stop_on_reply, messages_received
// ou evento lido pela supressao. O unico evento e li_comment_reply_received, que o escritor
// unico grava e que nenhum leitor de ob_activities conta como resposta.
//
// >>> LGPD. O texto da resposta so existe em memoria e no POST ao Discord. Nao vai ao
// ledger, a payload, a log nem ao corpo desta resposta (o pg_net guarda o corpo em
// net._http_response). Por isso a retentativa do aviso RELE a thread.
//
// >>> ENTREGA UNICA, mais forte que o padrao best-effort das respostas (#82, #92, #95):
// reply_claim antes do POST; fetch com try/catch e timeout; falhou, reply_unclaim so do
// que nao saiu, e os avisos seguintes do lote nem sao reivindicados.
// -----------------------------------------------------------------------------
const DEFAULT_COMMENT_NOTICE_TEMPLATE = `🔔 Resposta a comentário no LinkedIn

Campanha: {campaign}
Sender: {sender}

Name: {who}
Company: {company}
Linkedin: {linkedinUrl}
Post: {postUrl}

💬 Resposta do lead:
{text}

📤 Comentário que publicamos:
{senderText}

Resposta a comentário não para a cadência: a campanha segue.`;
const REPLY_TEXT_UNAVAILABLE = "(não foi possível reler a resposta: ela, o comentário ou a publicação saiu do ar)";
const REPLY_TEXT_ACCOUNT_INACTIVE = "(não foi possível reler a resposta: a conta que comentou está inativa; abra a publicação)";
const REPLY_TEXT_NO_PROVIDER_ID = "(não foi possível reler a resposta: o lead ficou sem provider_id; abra a publicação)";
const REPLY_WITHOUT_TEXT = "(resposta sem texto)";

const WATCH_COLUMNS =
  "id, action, campaign_id, enrollment_id, lead_id, unipile_account_id, post_id, post_url, comment_id, comment_text, " +
  "status, done_at, watch_until, next_watch_at, lead_replied_at, reply_comment_id, reply_notified_at, comment_gone_at, payload";

export type ReplyItem = { id: string; author_name: string | null; text: string | null; date: string | null };
type RepliesRead = { proven: true; items: any[]; pages: number } | UnprovenSearch;
type WatchContext = {
  sender: any | null;
  leadProviderId: string | null;
  lead: any | null;
  campaign: any | null;
  market: string | null;
  webhook: string | null;
  template: string;
};
type WatchNotice = { row: any; wc: WatchContext; reply: ReplyItem | null; missingText?: string; result: Record<string, unknown> };
type WatchOutcome = { result: Record<string, unknown>; notice?: WatchNotice; shout?: string };
// Estado de UMA chamada: o grito de configuracao para o lote todo; o 429 para so a conta.
type WatchRun = { shout: string | null; limited: Set<string> };

// detect: comentario no ar sem resposta registrada. notify: resposta registrada e aviso que
// nao saiu (a retentativa). O resto encerrou.
export function watchMode(row: any): { mode: "detect" | "notify" | null; reason: string | null } {
  if (row?.status !== "done") return { mode: null, reason: `linha_${row?.status}` };
  if (!row.comment_id) return { mode: null, reason: "sem_comment_id" };
  if (!row.lead_replied_at) {
    return row.comment_gone_at ? { mode: null, reason: "comentario_sumido" } : { mode: "detect", reason: null };
  }
  if (row.reply_notified_at) return { mode: null, reason: "aviso_ja_reivindicado" };
  // O cron abandonou o aviso (prazo ou opt-out): nem le, nem posta (decisao 12).
  if (row.payload?.aviso_abandonado) return { mode: null, reason: "aviso_abandonado" };
  return { mode: "notify", reason: null };
}

// A mesma regra da pre-conferencia (#126): "o lead nao respondeu" so vale lido ate cursor
// nulo, com 200 e items em array em cada pagina. Com `comment_id`, a Unipile lista as
// RESPOSTAS daquele comentario (#123).
export async function readReplies(ctx: RunContext, accountId: string, socialId: string, commentId: string): Promise<RepliesRead> {
  const items: any[] = [];
  let cursor: string | null = null;
  for (let page = 1; page <= REPLY_PAGES_MAX; page++) {
    // Pagina que nao cabe inteira no orcamento nem comeca: a leitura fica nao provada (review m3).
    if (elapsedMs(ctx) + HTTP_TIMEOUT_MS > WATCH_READ_WALL_MS) {
      return { proven: false, reason: "orcamento_de_tempo", status: 0, data: null, pages: page - 1 };
    }
    const query: Record<string, string> = { account_id: accountId, comment_id: commentId, limit: String(COMMENTS_PAGE_LIMIT) };
    if (cursor) query.cursor = cursor;
    const result = await unipileRequest(ctx, "GET", `/posts/${encodeURIComponent(socialId)}/comments`, { query });
    if (result.status !== 200) return { proven: false, reason: "http", status: result.status, data: result.data, pages: page };
    if (!Array.isArray(result.data?.items)) return { proven: false, reason: "sem_items", status: result.status, data: null, pages: page };
    items.push(...result.data.items);
    cursor = result.data?.cursor ?? null;
    if (!cursor) return { proven: true, items, pages: page };
  }
  return { proven: false, reason: "paginas_esgotadas", status: 200, data: null, pages: REPLY_PAGES_MAX };
}

function isoOrNull(value: unknown): string | null {
  const t = typeof value === "string" ? Date.parse(value) : NaN;
  return Number.isFinite(t) ? new Date(t).toISOString() : null;
}

function compareNumericIds(a: string, b: string): number {
  if (/^\d+$/.test(a) && /^\d+$/.test(b)) {
    const x = BigInt(a);
    const y = BigInt(b);
    return x < y ? -1 : x > y ? 1 : 0;
  }
  return a < b ? -1 : a > b ? 1 : 0;
}

// A resposta do LEAD e o item cujo autor e o provider_id do lead (#123). Resposta de
// terceiro ou da propria conta nao conta; se o lead e a conta forem a mesma pessoa, nada
// conta. Com varias respostas do lead vale a ja registrada e, sem ela, a PRIMEIRA: so ela
// gera aviso. A ordem da Unipile nao e confiavel (#126), entao a edge ordena.
export function pickLeadReply(items: any[], leadProviderId: string, ownProviderId: string | null, registeredId: string | null = null): ReplyItem | null {
  if (!leadProviderId || leadProviderId === ownProviderId) return null;
  const replies: ReplyItem[] = items
    .filter((item) => item?.author_details?.id === leadProviderId && item?.id != null)
    .map((item) => ({
      id: String(item.id),
      author_name: typeof item.author === "string" ? item.author : null,
      text: typeof item.text === "string" ? item.text : null,
      date: isoOrNull(item.date),
    }));
  if (!replies.length) return null;
  const registered = registeredId ? replies.find((r) => r.id === registeredId) : undefined;
  if (registered) return registered;
  const at = (r: ReplyItem) => (r.date ? Date.parse(r.date) : NaN);
  return replies.sort((a, b) => {
    const [ta, tb] = [at(a), at(b)];
    if (Number.isFinite(ta) && Number.isFinite(tb) && ta !== tb) return ta - tb;
    return compareNumericIds(a.id, b.id);
  })[0];
}

// Corta sem partir um par substituto (emoji no fim do corte).
export function clipText(text: string, max: number): string {
  if (text.length <= max) return text;
  const cut = text.slice(0, max);
  const last = cut.charCodeAt(cut.length - 1);
  return last >= 0xd800 && last <= 0xdbff ? cut.slice(0, -1) : cut;
}

// Uma passada so, como o padrao das respostas: um "{campaign}" escrito pelo lead nao vira
// placeholder. Placeholder desconhecido sai cru.
export function renderCommentNotice(template: string, values: Record<string, string>): string {
  const filled = template.replace(/\{\s*(\w+)\s*\}/g, (whole, key) =>
    (Object.prototype.hasOwnProperty.call(values, key) ? values[key] : whole));
  return clipText(filled, DISCORD_CONTENT_MAX);
}

// Os placeholders do discord_template das respostas de LinkedIn ({who}, {text}, {sender},
// {campaign}, {market}, {company}, {linkedinUrl}, {senderText}), mais {postUrl}. {text} e a
// resposta do lead; {senderText}, o nosso comentario. Sem resposta relida, {text} diz por que.
export function commentNoticeValues(row: any, wc: WatchContext, reply: ReplyItem | null, missingText: string = REPLY_TEXT_UNAVAILABLE): Record<string, string> {
  const leadName = [wc.lead?.first_name, wc.lead?.last_name]
    .filter((s) => typeof s === "string" && s.trim()).map((s) => s.trim()).join(" ");
  const replyText = reply ? (reply.text?.trim() || REPLY_WITHOUT_TEXT) : missingText;
  return {
    who: reply?.author_name?.trim() || leadName || "Lead",
    text: clipText(replyText, NOTICE_REPLY_MAX),
    sender: wc.sender?.display_name || row.unipile_account_id || "?",
    campaign: wc.campaign?.name || "—",
    market: wc.market || "—",
    company: wc.lead?.company || "—",
    linkedinUrl: wc.lead?.linkedin_url || "—",
    senderText: clipText(row.comment_text || "—", NOTICE_COMMENT_MAX),
    postUrl: row.post_url || "—",
  };
}

// #92: o fetch LANCA em rede, DNS, TLS e timeout, e e assim que "o Discord caiu" aparece de
// dentro da edge. O throw vira falha e passa pelo desfazer. `allowed_mentions` vazio: um
// "@everyone" escrito pelo lead nao chama o canal inteiro. No 429, devolve quanto o Discord
// mandou esperar.
export async function postDiscordContent(webhook: string, content: string): Promise<{ ok: boolean; status: number; retryAfterMs: number | null }> {
  try {
    const res = await fetch(webhook, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ content, allowed_mentions: { parse: [] } }),
      signal: AbortSignal.timeout(DISCORD_TIMEOUT_MS),
    });
    let retryAfterMs: number | null = null;
    if (res.status === 429) {
      const body: any = await res.json().catch(() => null);
      const seconds = Number(body?.retry_after ?? res.headers.get("retry-after"));
      retryAfterMs = Number.isFinite(seconds) && seconds >= 0 ? Math.ceil(seconds * 1000) : null;
    }
    return { ok: res.ok, status: res.status, retryAfterMs };
  } catch {
    return { ok: false, status: 0, retryAfterMs: null };
  }
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

function nonEmpty(value: unknown): string | null {
  return typeof value === "string" && value.trim() ? value : null;
}

async function loadWatchContext(ctx: RunContext, row: any): Promise<WatchContext> {
  const sender: any = must(await ctx.sb.from("li_senders").select("unipile_account_id, provider_id, active, display_name, market")
    .eq("unipile_account_id", row.unipile_account_id).maybeSingle(), "li_senders");
  const enrollment: any = must(await ctx.sb.from("ob_enrollments").select("id, active_li_outbox_id")
    .eq("id", row.enrollment_id).maybeSingle(), "ob_enrollments");
  const outbox = enrollment ? await loadOutbox(ctx, enrollment) : null;
  const lead: any = must(await ctx.sb.from("ob_leads").select("id, first_name, last_name, company, linkedin_url")
    .eq("id", row.lead_id).maybeSingle(), "ob_leads");
  const campaign: any = must(await ctx.sb.from("ob_campaigns").select("id, name").eq("id", row.campaign_id).maybeSingle(), "ob_campaigns");
  // RF-40: o canal e o do MERCADO DA CONTA, o mesmo das respostas de LinkedIn; br e us sao canais diferentes.
  const market = sender?.market ? String(sender.market).toLowerCase() : null;
  const cfg: any = market
    ? must(await ctx.sb.from("li_market_config").select("discord_webhook_url, discord_template_comment")
        .eq("market", market).maybeSingle(), "li_market_config")
    : null;
  return {
    sender, lead, campaign, market,
    leadProviderId: outbox?.provider_id ?? null,
    webhook: nonEmpty(cfg?.discord_webhook_url),
    template: nonEmpty(cfg?.discord_template_comment) ?? DEFAULT_COMMENT_NOTICE_TEMPLATE,
  };
}

// O que impede ler para DETECTAR a resposta.
function watchBlockReason(wc: WatchContext): string | null {
  if (!wc.sender) return "conta_inexistente";
  if (wc.sender.active !== true) return "conta_inativa";
  if (!wc.leadProviderId) return "lead_sem_provider_id";
  return null;
}

// Na retentativa do AVISO, o que impede reler NAO impede avisar (review m1 da 6.0): a resposta ja
// esta registrada, e o aviso sai sem o texto, dizendo por que. O cron nem reserva leitura para
// comentario sumido ou conta inativa.
export function notifyTextUnavailable(row: any, wc: Pick<WatchContext, "sender" | "leadProviderId">): string | null {
  if (row.comment_gone_at) return REPLY_TEXT_UNAVAILABLE;
  if (!wc.sender || wc.sender.active !== true) return REPLY_TEXT_ACCOUNT_INACTIVE;
  if (!wc.leadProviderId) return REPLY_TEXT_NO_PROVIDER_ID;
  return null;
}

async function handleWatch(ctx: RunContext, ids: string[]): Promise<Response> {
  const results: Record<string, unknown>[] = [];
  const notices: WatchNotice[] = [];
  const run: WatchRun = { shout: null, limited: new Set() };
  for (const id of ids) {
    // 401/403 cru e rota inexistente sao da nossa chave (#29, #15): o resto do lote falharia igual.
    if (run.shout) { results.push({ engagement_id: id, resultado: "nao_lido_erro_global" }); continue; }
    if (elapsedMs(ctx) > WATCH_BUDGET_MS) { results.push({ engagement_id: id, resultado: "orcamento_de_tempo" }); continue; }
    try {
      const out = await watchOne(ctx, id, run);
      results.push(out.result);
      if (out.notice) notices.push(out.notice);
      if (out.shout) run.shout = out.shout;
    } catch (e) {
      console.error("ob-li-engage: watch falhou num item", JSON.stringify({ engagement_id: id, error: String(e) }));
      results.push({ engagement_id: id, resultado: "erro" });
    }
  }
  const delivery = await deliverNotices(ctx, notices);
  const failed = !delivery.ok || run.shout !== null;
  return reply(ctx, {
    ok: !failed, action: "watch", resultados: results,
    avisos: { pendentes: notices.length, enviados: delivery.sent, discord_status: delivery.status },
    ...(run.shout ? { error: run.shout } : {}),
  }, failed ? 502 : 200);
}

async function watchOne(ctx: RunContext, id: string, run: WatchRun): Promise<WatchOutcome> {
  const row: any = must(await ctx.sb.from("ob_li_engagements").select(WATCH_COLUMNS).eq("id", id).maybeSingle(), "ob_li_engagements");
  if (!row) return { result: { engagement_id: id, resultado: "engajamento_inexistente" } };
  if (row.action !== "comment") return { result: { engagement_id: id, resultado: "watch_so_de_comentario" } };
  const { mode, reason } = watchMode(row);
  if (!mode) return { result: { engagement_id: id, resultado: reason } };
  // Um 429 da Unipile nesta chamada: o resto do lote DESTA conta fica para a proxima execucao (review m3).
  if (run.limited.has(row.unipile_account_id)) return { result: { engagement_id: id, resultado: "nao_lido_limite_429" } };
  const wc = await loadWatchContext(ctx, row);
  if (mode === "notify") {
    if (!wc.webhook) {
      console.error("ob-li-engage: watch sem leitura (mercado_sem_webhook)", JSON.stringify({ engagement_id: row.id, account: row.unipile_account_id, market: wc.market }));
      return { result: { engagement_id: id, resultado: "mercado_sem_webhook" } };
    }
    const missingText = notifyTextUnavailable(row, wc);
    if (missingText) {
      if (missingText === REPLY_TEXT_NO_PROVIDER_ID) {
        console.error("ob-li-engage: watch sem leitura (lead_sem_provider_id)", JSON.stringify({ engagement_id: row.id, account: row.unipile_account_id }));
      }
      const result = { engagement_id: id, resultado: "aviso_pendente_sem_leitura" };
      return { result, notice: { row, wc, reply: null, missingText, result } };
    }
  } else {
    const blocked = watchBlockReason(wc);
    if (blocked) {
      if (blocked !== "conta_inativa") {
        console.error(`ob-li-engage: watch sem leitura (${blocked})`, JSON.stringify({ engagement_id: row.id, account: row.unipile_account_id, market: wc.market }));
      }
      return { result: { engagement_id: id, resultado: blocked } };
    }
  }
  const read = await readReplies(ctx, row.unipile_account_id, row.post_id, row.comment_id);
  if (!read.proven) return settleUnreadThread(ctx, row, wc, mode, read, run);
  const leadReply = pickLeadReply(read.items, wc.leadProviderId!, wc.sender.provider_id ?? null, row.reply_comment_id);
  if (mode === "notify") {
    const result = { engagement_id: id, resultado: "aviso_pendente", paginas: read.pages };
    return { result, notice: { row, wc, reply: leadReply, result } };
  }
  if (!leadReply) {
    // Leitura PROVADA sem resposta do lead: e ela, e nao o despacho, que encerra a ultima checagem (review M1).
    await recordEngagement(ctx, row.id, "watch_read", {});
    return { result: { engagement_id: id, resultado: "sem_resposta_do_lead", paginas: read.pages } };
  }
  const res = await recordEngagement(ctx, row.id, "reply_received", { reply_comment_id: leadReply.id, lead_replied_at: leadReply.date });
  if (res?.noop) return { result: { engagement_id: id, resultado: `resposta_nao_registrada:${res.motivo}` } };
  console.info(`ob-li-engage: watch registrou resposta do lead engagement=${row.id} reply=${leadReply.id}`);
  const result = { engagement_id: id, resultado: "resposta_do_lead", reply_comment_id: leadReply.id, paginas: read.pages };
  return { result, notice: { row, wc, reply: leadReply, result } };
}

async function settleUnreadThread(ctx: RunContext, row: any, wc: WatchContext, mode: "detect" | "notify", read: UnprovenSearch, run: WatchRun): Promise<WatchOutcome> {
  if (read.reason === "http" && classifyPostFailure(read.status, read.data)) {
    // O comentario, ou o post inteiro, saiu do ar: o acompanhamento termina (#125). Com
    // resposta ja registrada, o aviso sai mesmo assim, sem o texto que nao da mais para reler.
    await recordEngagement(ctx, row.id, "comment_gone", {});
    const result = { engagement_id: row.id, resultado: "comentario_sumido", http: read.status };
    return mode === "notify" ? { result, notice: { row, wc, reply: null, missingText: REPLY_TEXT_UNAVAILABLE, result } } : { result };
  }
  // Leitura nao provada: a edge NAO escreve. O cron ja avancou a agenda; a checagem do meio e
  // coberta pela seguinte, que rele a thread inteira, e a ULTIMA ja ficou devida de novo em 1 h.
  const err = read.reason === "http" ? classifyEngageError(read.status, read.data) : null;
  if (err?.shout) {
    console.error(`ob-li-engage: watch ${read.status} (${err.motive}) - erro de CONFIGURACAO ou de chave, nao deste lead`, JSON.stringify({
      engagement_id: row.id, account: row.unipile_account_id,
    }));
    return { result: { engagement_id: row.id, resultado: shoutLabel(err.motive), http: read.status }, shout: shoutLabel(err.motive) };
  }
  if (err?.motive === "limite_429") {
    run.limited.add(row.unipile_account_id);
    console.warn("ob-li-engage: watch 429 da Unipile; o resto do lote desta conta fica para a proxima execucao", JSON.stringify({
      engagement_id: row.id, account: row.unipile_account_id,
    }));
    return { result: { engagement_id: row.id, resultado: "limite_429", http: read.status } };
  }
  console.warn(`ob-li-engage: watch sem leitura provada (${read.reason})`, JSON.stringify({ engagement_id: row.id, http: read.status, paginas: read.pages }));
  return { result: { engagement_id: row.id, resultado: "leitura_nao_provada", motivo: read.reason, http: read.status } };
}

async function deliverNotices(ctx: RunContext, notices: WatchNotice[]): Promise<{ ok: boolean; sent: number; status: number | null }> {
  let sent = 0;
  let posts = 0;
  for (let i = 0; i < notices.length; i++) {
    const n = notices[i];
    if (!n.wc.webhook) {
      console.error("ob-li-engage: watch sem webhook de Discord no mercado da conta; aviso fica pendente", JSON.stringify({ engagement_id: n.row.id, market: n.wc.market }));
      n.result.aviso = "mercado_sem_webhook";
      continue;
    }
    // So reivindica com tempo para o POST inteiro: a execucao que morre entre o claim e o POST
    // perde o aviso (#82). Sem folga, este e os seguintes ficam pendentes para o proximo ciclo.
    if (elapsedMs(ctx) + (posts ? DISCORD_GAP_MS : 0) + DISCORD_TIMEOUT_MS > WATCH_WALL_MS) {
      notices.slice(i).forEach((rest) => { rest.result.aviso = "sem_tempo"; });
      console.warn("ob-li-engage: sem tempo para postar; avisos ficam pendentes", JSON.stringify({ pendentes: notices.length - i, elapsed_ms: elapsedMs(ctx) }));
      return { ok: true, sent, status: sent ? 204 : null };
    }
    let claim: any;
    try {
      claim = await recordEngagement(ctx, n.row.id, "reply_claim", {});
    } catch (e) {
      console.error("ob-li-engage: reivindicacao do aviso falhou; nada foi postado", JSON.stringify({ engagement_id: n.row.id, error: String(e) }));
      notices.slice(i).forEach((rest) => { rest.result.aviso = "nao_tentado"; });
      return { ok: false, sent, status: null };
    }
    if (claim?.noop) { n.result.aviso = claim.motivo === "aviso_abandonado" ? "abandonado" : "ja_reivindicado"; continue; }
    const content = renderCommentNotice(n.wc.template, commentNoticeValues(n.row, n.wc, n.reply, n.missingText));
    if (posts) await sleep(DISCORD_GAP_MS);
    let posted = await postDiscordContent(n.wc.webhook, content);
    posts++;
    // 429 nao entregou nada: tentar de novo nao duplica. Uma vez, se a espera e curta e cabe.
    if (posted.status === 429 && posted.retryAfterMs !== null && posted.retryAfterMs <= DISCORD_RETRY_AFTER_MAX_MS
        && elapsedMs(ctx) + posted.retryAfterMs + DISCORD_TIMEOUT_MS <= WATCH_WALL_MS) {
      await sleep(posted.retryAfterMs);
      posted = await postDiscordContent(n.wc.webhook, content);
    }
    if (posted.ok) {
      sent++;
      n.result.aviso = "enviado";
      console.info(`ob-li-engage: aviso de resposta ao comentario enviado engagement=${n.row.id}`);
      continue;
    }
    // #95: so o que NAO saiu volta. Os ja enviados ficam reivindicados, e os seguintes nem
    // foram reivindicados: o proximo ciclo do cron rele a thread e tenta de novo.
    await unclaimNotice(ctx, n, posted.status);
    notices.slice(i + 1).forEach((rest) => { rest.result.aviso = "nao_tentado"; });
    return { ok: false, sent, status: posted.status };
  }
  return { ok: true, sent, status: sent ? 204 : null };
}

async function unclaimNotice(ctx: RunContext, n: WatchNotice, discordStatus: number): Promise<void> {
  try {
    await recordEngagement(ctx, n.row.id, "reply_unclaim", {});
    n.result.aviso = "falhou";
    console.warn("ob-li-engage: aviso de resposta nao saiu; reivindicacao desfeita", JSON.stringify({ engagement_id: n.row.id, discord_status: discordStatus }));
  } catch (e) {
    n.result.aviso = "falhou_sem_desfazer";
    console.error("ob-li-engage: AVISO NAO SAIU E O DESFAZER FALHOU - a resposta fica sem aviso", JSON.stringify({
      engagement_id: n.row.id, discord_status: discordStatus, error: String(e),
    }));
  }
}

// -----------------------------------------------------------------------------
// prepare: escolhe, tria, redige, valida e julga. Nenhum ato publico.
// -----------------------------------------------------------------------------
// `summary` do ready e o resumo que a triagem de comentario escreveu sobre o post. NUNCA entra
// no `patch`, que vai ao registro (#140): so a previa o devolve, e ela nao grava nada.
type Outcome =
  | { kind: "ready"; patch: Record<string, unknown>; summary?: string | null }
  | { kind: "discard"; family: string; reason: string; payload: Record<string, unknown> }
  | { kind: "time_up" };

type PrepareRun = {
  ctx: RunContext;
  sc: StepContext;
  base: Record<string, unknown>;
  language: string | null;
  toneHint: string | null;
  reaction: string | null;
  providerId: string;
};

async function handlePrepare(ctx: RunContext, enrollmentId: string, stepId: string): Promise<Response> {
  ctx.iaRef = enrollmentId;
  const loaded = await loadStepContext(ctx, enrollmentId, stepId);
  if ("httpStatus" in loaded) return reply(ctx, { ok: false, action: "prepare", error: loaded.error }, loaded.httpStatus);
  if (loaded.action === "visit") return reply(ctx, { ok: false, action: "prepare", error: "visita_nao_tem_preparo" }, 409);
  const blocked = dispatchBlockReason(loaded, null);
  if (blocked) return noop(ctx, "prepare", blocked, { enrollment_id: enrollmentId, step_id: stepId });
  const stepRows: any[] = must(await ctx.sb.from("ob_li_engagements").select("id, status, post_id")
    .eq("enrollment_id", enrollmentId).eq("step_id", stepId), "ob_li_engagements") ?? [];
  if (stepRows.some((r) => STEP_OPEN_STATUSES.includes(r.status))) {
    return noop(ctx, "prepare", "passo_ja_preparado", { enrollment_id: enrollmentId, step_id: stepId });
  }
  const base = {
    action: loaded.action, campaign_id: loaded.campaign.id, enrollment_id: enrollmentId, step_id: stepId,
    lead_id: loaded.lead.id, unipile_account_id: loaded.enrollment.assigned_linkedin_account,
  };
  const configError = stepConfigError(loaded);
  if (configError) return recordStepSkip(ctx, base, "validacao", configError, {});
  const tried = stepRows.filter((r) => r.status === "discarded" || r.status === "failed");
  // #188 (review M1): uma curtida/comentario DESTE passo ja levou 422 invalid_recipient. O perfil e
  // inalcancavel, e a leitura dos posts pode continuar em 200: sem esta parada o passo escolheria
  // outro post, pagaria triagem/redator/juiz e reservaria outra acao do dia ate o teto de 3. Pula
  // como a visita. So consulta quando o passo tem `failed`.
  if (tried.some((r) => r.status === "failed") && await stepHasUnreachableLead(ctx, enrollmentId, stepId)) {
    return recordStepSkip(ctx, base, "nao_avaliavel", "li_engage:perfil_nao_encontrado", { origem: "invalid_recipient" });
  }
  if (tried.length >= MAX_POSTS_TRIED_PER_STEP) {
    return recordStepSkip(ctx, base, "contexto_post", "li_engage:sem_post_elegivel", { tentados: tried.length });
  }
  return prepareWithPosts(ctx, loaded, base, tried);
}

async function stepHasUnreachableLead(ctx: RunContext, enrollmentId: string, stepId: string): Promise<boolean> {
  const rows: any[] = must(await ctx.sb.from("ob_li_engagements").select("id")
    .eq("enrollment_id", enrollmentId).eq("step_id", stepId).eq("status", "failed")
    .eq("payload->>noop", "invalid_recipient").limit(1), "ob_li_engagements") ?? [];
  return rows.length > 0;
}

// RF-38: sem idioma, nenhum texto e redigido e o passo e pulado. Sem fallback.
function stepConfigError(sc: StepContext): string | null {
  const content = sc.step.content ?? {};
  if (sc.action === "comment") return normalizeStepLanguage(content.language) ? null : "li_engage:sem_idioma";
  return REACTIONS.has(String(content.reaction_type ?? "linkedin_like")) ? null : "li_engage:reacao_invalida";
}

async function recordStepSkip(ctx: RunContext, base: Record<string, unknown>, family: string, reason: string, payload: Record<string, unknown>): Promise<Response> {
  try {
    const res = await recordEngagement(ctx, null, "skipped", { ...base, family, reason, payload });
    console.info(`ob-li-engage: prepare pulou o passo (${reason}) enrollment=${base.enrollment_id} step=${base.step_id}`);
    return reply(ctx, { ok: true, action: "prepare", status: "skipped", reason, engagement_id: res?.engagement_id ?? null, ...payload });
  } catch (e) {
    if (e instanceof LedgerError && e.code === "23505") return noop(ctx, "prepare", "passo_ja_preparado", { enrollment_id: base.enrollment_id });
    throw e;
  }
}

async function prepareWithPosts(ctx: RunContext, sc: StepContext, base: Record<string, unknown>, tried: any[]): Promise<Response> {
  const accountId = sc.enrollment.assigned_linkedin_account;
  const cutoff = await fetchYearCutoff(ctx, accountId);
  const identity = await resolveProviderId(ctx, sc);
  if (identity instanceof Response) return identity;
  if (identity === null) return recordStepSkip(ctx, base, "nao_avaliavel", "li_engage:perfil_nao_encontrado", {});
  const listing = await listAuthorPosts(ctx, sc, identity, cutoff);
  if (listing instanceof Response) return listing;
  if (listing === null) return recordStepSkip(ctx, base, "nao_avaliavel", "li_engage:perfil_nao_encontrado", {});
  if (listing.length === 0) return recordStepSkip(ctx, base, "contexto_post", "li_engage:sem_publicacao", {});
  const selection = filterEngageCandidates(listing.map(normalizeEngagePost), {
    action: sc.action as "like" | "comment", providerId: identity, minPostedAt: cutoff, nowMs: Date.now(),
    triedPostIds: new Set(tried.map((r) => r.post_id).filter(Boolean)),
  });
  const candidates = await dropTakenPosts(ctx, sc, accountId, selection);
  const content = sc.step.content ?? {};
  const run: PrepareRun = {
    ctx, sc, base, providerId: identity,
    language: normalizeStepLanguage(content.language),
    toneHint: normalizeToneHint(content.tone_hint),
    reaction: sc.action === "like" ? String(content.reaction_type ?? "linkedin_like") : null,
  };
  return runPreparePipeline(run, candidates, tried.length, { posts_listados: listing.length, descartes_gratuitos: selection.skipped });
}

// Perfil: o provider_id do li_outbox, ou um lookup SEM notificacao (notify=false). So a
// visita notifica. null = perfil nao encontrado; Response = parar sem gravar ledger.
async function resolveProviderId(ctx: RunContext, sc: StepContext): Promise<string | null | Response> {
  if (sc.outbox?.provider_id) return sc.outbox.provider_id;
  const identifier = sc.outbox?.public_identifier ?? identFromUrl(sc.lead.linkedin_url);
  if (!identifier) return null;
  const result = await unipileRequest(ctx, "GET", `/users/${encodeURIComponent(identifier)}`, {
    query: { account_id: sc.enrollment.assigned_linkedin_account, notify: "false" },
  });
  if (isSuccess(result.status) && result.data?.provider_id) {
    // A previa (7.0) nao grava nada alem da reserva de leitura: o saveProfileIdentity recusa.
    if (sc.outbox) await saveProfileIdentity(ctx, sc.outbox.id, result.data);
    return String(result.data.provider_id);
  }
  return readFailure(ctx, result, "lookup");
}

// Erro numa LEITURA do preparo (ou da previa): nao ha linha para adiar. Perfil inexistente ou
// inalcancavel (invalid_recipient) vira pulo; chave global grita; o resto e no-op, e a 5.0
// dispara o preparo de novo mais tarde.
function readFailure(ctx: RunContext, result: ProviderResult, what: string): null | Response {
  const err = classifyEngageError(result.status, result.data);
  if (err.origin === "conta_indisponivel") return noop(ctx, ctx.action, `${what}_conta_indisponivel`, { http: result.status });
  if (err.origin === "post" || err.origin === "lead"
      || (result.status === 404 && !isRouteNotFound(result.status, result.data))) return null;
  if (err.shout) {
    console.error(`ob-li-engage: ${ctx.action} ${what} ${result.status} (${err.motive}) - erro de CONFIGURACAO, nao deste lead`);
    return reply(ctx, { ok: false, action: ctx.action, error: shoutLabel(err.motive), http: result.status }, 502);
  }
  return noop(ctx, ctx.action, `${what}_indisponivel`, { http: result.status, motivo: err.motive });
}

// Lista posts do PROPRIO perfil. Para de paginar quando aparece um autoral mais velho
// que o piso da acao (repost nao conta: a data dele e a do post original, #126).
async function listAuthorPosts(ctx: RunContext, sc: StepContext, providerId: string, cutoff: string): Promise<any[] | null | Response> {
  const floorMs = sc.action === "comment" ? Math.max(Date.parse(cutoff), Date.now() - COMMENT_MAX_AGE_MS) : Date.parse(cutoff);
  const raw: any[] = [];
  let cursor: string | null = null;
  for (let page = 1; page <= MAX_POST_PAGES; page++) {
    // Previa (review M2): pagina que nao cabe inteira no teto de leitura nem comeca. O que ja veio
    // vale, e o laco das barreiras decide com menos candidatos. O prepare nao passa por aqui.
    if (ctx.readOnly && elapsedMs(ctx) + HTTP_TIMEOUT_MS > PREVIEW_READ_WALL_MS) break;
    const query: Record<string, string> = { account_id: sc.enrollment.assigned_linkedin_account, limit: String(POSTS_PAGE_LIMIT) };
    if (cursor) query.cursor = cursor;
    const result = await unipileRequest(ctx, "GET", `/users/${encodeURIComponent(providerId)}/posts`, { query });
    if (!isSuccess(result.status)) return readFailure(ctx, result, "posts");
    if (!Array.isArray(result.data?.items)) return noop(ctx, ctx.action, "posts_sem_items", { http: result.status });
    raw.push(...result.data.items);
    cursor = result.data?.cursor ?? null;
    const sawOlder = result.data.items.some((item: any) => item?.is_repost !== true
      && !(Date.parse(item?.parsed_datetime) >= floorMs));
    if (!cursor || result.data.items.length === 0 || sawOlder) break;
  }
  return raw;
}

// Posts que a CONTA ja usou para esta acao, em qualquer campanha ou rotina (RF-26, RF-27).
async function dropTakenPosts(ctx: RunContext, sc: StepContext, accountId: string, selection: { candidates: EngagePost[]; skipped: Record<string, number> }): Promise<EngagePost[]> {
  const ids = selection.candidates.map((p) => p.post_id!);
  if (!ids.length) return [];
  const taken = new Set<string>();
  const statuses = sc.action === "like" ? LIKE_TAKEN_STATUSES : COMMENT_TAKEN_STATUSES;
  const ledger: any[] = must(await ctx.sb.from("ob_li_engagements").select("post_id")
    .eq("unipile_account_id", accountId).eq("action", sc.action).in("post_id", ids).in("status", statuses), "ob_li_engagements") ?? [];
  ledger.forEach((r) => taken.add(r.post_id));
  if (sc.action === "like") {
    const routine: any[] = must(await ctx.sb.from("ob_eng_actions").select("post_id")
      .eq("unipile_account_id", accountId).in("post_id", ids).eq("status", "reacted"), "ob_eng_actions") ?? [];
    routine.forEach((r) => taken.add(r.post_id));
  }
  selection.skipped.ja_usado_pela_conta = taken.size;
  return selection.candidates.filter((p) => !taken.has(p.post_id!));
}

type PipelineEnd =
  | { kind: "ready"; post: EngagePost; outcome: Extract<Outcome, { kind: "ready" }>; tried: number; discards: string[] }
  | { kind: "stopped"; reason: "barreira_indisponivel" | "orcamento_de_tempo"; tried: number; discards: string[] }
  | { kind: "exhausted"; tried: number; discards: string[] };

// O laco das barreiras, UM so para o prepare e para a previa (7.0): mesma ordem de posts, mesmo
// teto de 3 tentados, mesmas triagens, redator, validador e juiz. Quem chama decide o que fazer
// com o descarte: o prepare grava no registro; a previa so conta.
async function evaluateCandidates(
  run: PrepareRun, candidates: EngagePost[], alreadyTried: number,
  onDiscard: (post: EngagePost, outcome: Extract<Outcome, { kind: "discard" }>) => Promise<void>,
): Promise<PipelineEnd> {
  const { ctx } = run;
  const screens = await loadScreeningCache(ctx, candidates.map((p) => p.post_id!));
  let tried = alreadyTried;
  const discards: string[] = [];
  for (const post of candidates) {
    if (tried >= MAX_POSTS_TRIED_PER_STEP) break;
    let outcome: Outcome;
    try {
      outcome = run.sc.action === "like" ? await evaluateLike(run, post, screens) : await evaluateComment(run, post, screens);
    } catch (e) {
      if (!(e instanceof BarrierUnavailableError)) throw e;
      console.warn("ob-li-engage: barreira indisponivel (transitoria), nada gravado", JSON.stringify({ post_id: post.post_id, error: String(e) }));
      return { kind: "stopped", reason: "barreira_indisponivel", tried, discards };
    }
    if (outcome.kind === "time_up") return { kind: "stopped", reason: "orcamento_de_tempo", tried, discards };
    tried++;
    if (outcome.kind === "ready") return { kind: "ready", post, outcome, tried, discards };
    await onDiscard(post, outcome);
    discards.push(outcome.reason);
  }
  return { kind: "exhausted", tried, discards };
}

async function runPreparePipeline(run: PrepareRun, candidates: EngagePost[], alreadyTried: number, stats: Record<string, unknown>): Promise<Response> {
  const { ctx, base } = run;
  const end = await evaluateCandidates(run, candidates, alreadyTried, async (post, outcome) => {
    await recordEngagement(ctx, null, "discarded", {
      ...base, post_id: post.post_id, post_url: post.post_url, posted_at: post.posted_at,
      family: outcome.family, reason: outcome.reason, payload: outcome.payload,
    });
  });
  const summary = { ...stats, tentados: end.tried, descartados: end.discards };
  if (end.kind === "stopped") return noop(ctx, "prepare", end.reason, summary);
  if (end.kind === "ready") return recordReady(run, end.outcome.patch, summary);
  return recordStepSkip(ctx, base, "contexto_post", "li_engage:sem_post_elegivel", summary);
}

async function recordReady(run: PrepareRun, patch: Record<string, unknown>, stats: Record<string, unknown>): Promise<Response> {
  const { ctx, base } = run;
  try {
    const res = await recordEngagement(ctx, null, "ready", { ...base, ...patch });
    console.info(`ob-li-engage: prepare ready ${base.action} enrollment=${base.enrollment_id} post=${patch.post_id}`);
    return reply(ctx, { ok: true, action: "prepare", status: "ready", engagement_id: res?.engagement_id ?? null, post_id: patch.post_id, ...stats });
  } catch (e) {
    if (e instanceof LedgerError && e.code === "23505") return noop(ctx, "prepare", "passo_ja_preparado", { enrollment_id: base.enrollment_id });
    throw e;
  }
}

// --- vereditos: cache e triagens ---------------------------------------------
type ScreeningCache = { rejectedByRoutine: Set<string>; rows: Map<string, any> };

async function loadScreeningCache(ctx: RunContext, postIds: string[]): Promise<ScreeningCache> {
  const cache: ScreeningCache = { rejectedByRoutine: new Set(), rows: new Map() };
  if (!postIds.length) return cache;
  const routine: any[] = must(await ctx.sb.from("ob_eng_post_candidates").select("post_id")
    .in("post_id", postIds).eq("screen_safe", false), "ob_eng_post_candidates") ?? [];
  routine.forEach((r) => cache.rejectedByRoutine.add(r.post_id));
  const rows: any[] = must(await ctx.sb.from("ob_li_post_screenings")
    .select("post_id, prompt_id, screen_model, screened_at, verdict, family, reason, confidence, language, summary")
    .in("post_id", postIds).in("prompt_id", [SCREEN_PROMPT_ID, COMMENT_SCREEN_PROMPT_ID]), "ob_li_post_screenings") ?? [];
  rows.forEach((r) => cache.rows.set(`${r.prompt_id}|${r.post_id}`, r));
  return cache;
}

async function storeScreening(ctx: RunContext, row: Record<string, unknown>): Promise<void> {
  // A previa nao grava veredito (7.0): o cache so guarda o que o prepare decidiu.
  if (ctx.readOnly) return;
  const { error } = await ctx.sb.from("ob_li_post_screenings").upsert(row, { onConflict: "post_id,prompt_id" });
  if (error) console.error("ob-li-engage: falha ao gravar o cache de triagem (o veredito vale para esta chamada)", error.message, row.post_id);
}

// LGPD (#140): o que o MODELO escreve sobre o post (motivo, resumo) nunca e gravado. A triagem
// existe para achar posts sensiveis, entao esse texto descreve justamente o dado sensivel do
// lead ("relata um cancer"). O cache guarda so a decisao; o ledger, so codigos fixos.
// Triagem de CURTIDA do v1, intacta na decisao (RF-34). Reprovacao ja gravada vale sempre,
// venha da rotina (ob_eng_post_candidates) ou deste cache; aprovacao so vale com cache valido.
async function screenForReaction(run: PrepareRun, post: EngagePost, cache: ScreeningCache): Promise<{ safe: boolean; reason: string | null } | "time_up"> {
  const { ctx } = run;
  const postId = post.post_id!;
  if (cache.rejectedByRoutine.has(postId)) return { safe: false, reason: "reprovado_pela_rotina" };
  const cfg = await loadReactionScreenPrompt(ctx);
  const hit = cache.rows.get(`${SCREEN_PROMPT_ID}|${postId}`);
  if (hit?.verdict === "duro") return { safe: false, reason: "reprovado_no_cache" };
  if (hit?.verdict === "ok" && cacheStillValid(hit, cfg.model, cfg.updatedAt)) return { safe: true, reason: null };
  if (!hasBudgetFor(ctx, LLM_TIMEOUT_MS)) return "time_up";
  const verdict = await callLlmJson(ctx, cfg, { post_text: post.text! }, SCREEN_MAX_TOKENS, parseScreening);
  await storeScreening(ctx, {
    post_id: postId, prompt_id: SCREEN_PROMPT_ID, screen_model: cfg.model, screened_at: cfg.readAt,
    verdict: verdict.safe ? "ok" : "duro", family: verdict.safe ? null : "tema_sensivel",
    reason: null, confidence: null, language: null, summary: null, source: "llm",
  });
  return { safe: verdict.safe, reason: verdict.safe ? null : "reprovado_pela_triagem" };
}

async function screenForComment(run: PrepareRun, post: EngagePost, cache: ScreeningCache): Promise<CommentScreening | "time_up"> {
  const { ctx } = run;
  const postId = post.post_id!;
  const cfg = await loadCommentPrompt(ctx, COMMENT_SCREEN_PROMPT_ID);
  const hit = cache.rows.get(`${COMMENT_SCREEN_PROMPT_ID}|${postId}`);
  if (hit && cacheStillValid(hit, cfg.model, cfg.updatedAt)) {
    const cached: CommentScreening = { verdict: hit.verdict, family: hit.family, reason: null, confidence: hit.confidence == null ? null : Number(hit.confidence), language: hit.language, summary: null };
    // Previa (7.0): o cache guarda so a decisao, sem o resumo do post (#140). Reprovacao do cache
    // vale como no prepare; APROVACAO do cache faz a previa triar de novo, sem gravar, para ter o
    // resumo, e o exemplo so sai se a triagem nova tambem aprovar. So aperta, nunca afrouxa.
    if (!ctx.readOnly || !decideCommentScreening(cached).allowed) return cached;
  }
  if (!hasBudgetFor(ctx, LLM_TIMEOUT_MS)) return "time_up";
  const screening = await callLlmJson(ctx, cfg, { post_text: neutralizePromptData(post.text!) }, SCREEN_MAX_TOKENS, parseCommentScreening);
  await storeScreening(ctx, {
    post_id: postId, prompt_id: COMMENT_SCREEN_PROMPT_ID, screen_model: cfg.model, screened_at: cfg.readAt,
    verdict: screening.verdict, family: screening.family, confidence: screening.confidence, language: screening.language,
    reason: null, summary: null, source: "llm",
  });
  return screening;
}

function readyPostFields(post: EngagePost): Record<string, unknown> {
  return { post_id: post.post_id, post_url: post.post_url, posted_at: post.posted_at };
}

// Decisao 7 de tasks.md (2026-09-16): a curtida da CADENCIA roda as duas triagens. A do v1
// vem primeiro e segue intacta (RF-34); a de comentario so APERTA, e so o veredito DURO barra
// a curtida (RF-33: leve impede so o comentario). Sem ela, o v1 sozinho aprovava post fora do
// B2B (maratona, receita), que o RF-32 classifica como tema sensivel, duro no post.
async function evaluateLike(run: PrepareRun, post: EngagePost, cache: ScreeningCache): Promise<Outcome> {
  const commentHit = cache.rows.get(`${COMMENT_SCREEN_PROMPT_ID}|${post.post_id}`);
  if (commentHit?.verdict === "duro") {
    return { kind: "discard", family: commentHit.family ?? "tema_sensivel", reason: "li_engage:triagem_comentario_dura", payload: { motivo: "duro_no_cache_de_comentario" } };
  }
  const screen = await screenForReaction(run, post, cache);
  if (screen === "time_up") return { kind: "time_up" };
  if (!screen.safe) return { kind: "discard", family: "tema_sensivel", reason: "li_engage:triagem_curtida", payload: { motivo: screen.reason } };
  const screening = await screenForComment(run, post, cache);
  if (screening === "time_up") return { kind: "time_up" };
  if (screening.verdict === "duro") {
    return { kind: "discard", family: screening.family ?? "tema_sensivel", reason: "li_engage:triagem_comentario_dura", payload: { motivo: "duro_na_triagem_de_comentario" } };
  }
  return { kind: "ready", patch: { ...readyPostFields(post), reaction_type: run.reaction, payload: { triagem_curtida: "ok", triagem_comentario: screening.verdict } } };
}

// A ordem e a do custo: v1 (barata, com cache) -> triagem de comentario (barata, com
// cache) -> redator -> validador (de graca) -> juiz. Cada barreira so roda se a
// anterior aprovou.
async function evaluateComment(run: PrepareRun, post: EngagePost, cache: ScreeningCache): Promise<Outcome> {
  const reaction = await screenForReaction(run, post, cache);
  if (reaction === "time_up") return { kind: "time_up" };
  if (!reaction.safe) return { kind: "discard", family: "tema_sensivel", reason: "li_engage:triagem_curtida", payload: { motivo: reaction.reason } };
  const screening = await screenForComment(run, post, cache);
  if (screening === "time_up") return { kind: "time_up" };
  const decision = decideCommentScreening(screening);
  if (!decision.allowed) {
    return { kind: "discard", family: decision.family!, reason: `li_engage:triagem_comentario:${decision.motive}`, payload: { confianca: screening.confidence } };
  }
  return writeAndJudge(run, post, screening);
}

async function writeAndJudge(run: PrepareRun, post: EngagePost, screening: CommentScreening): Promise<Outcome> {
  const { ctx } = run;
  const language = run.language!;
  const vars = {
    post_text: neutralizePromptData(post.text!), language, language_name: languageName(language),
    tone_hint: neutralizePromptData(run.toneHint ?? "(nenhuma)"),
  };
  const writer = await loadCommentPrompt(ctx, COMMENT_WRITER_PROMPT_ID);
  const judge = await loadCommentPrompt(ctx, COMMENT_JUDGE_PROMPT_ID);
  if (!hasBudgetFor(ctx, 2 * LLM_TIMEOUT_MS)) return { kind: "time_up" };
  const text = await callLlmJson(ctx, writer, vars, WRITER_MAX_TOKENS, parseWrittenComment);
  const violations = validateCommentText(text);
  if (violations.length) {
    return { kind: "discard", family: "validacao", reason: `li_engage:validacao:${violations[0]}`, payload: { regras: violations } };
  }
  const verdict = await callLlmJson(ctx, judge, { ...vars, comment: neutralizePromptData(text) }, JUDGE_MAX_TOKENS, parseJudgement);
  if (!verdict.approved) {
    return {
      kind: "discard", family: "validacao", reason: "li_engage:juiz",
      payload: { specific: verdict.specific, no_pitch: verdict.no_pitch, language_ok: verdict.language_ok },
    };
  }
  return {
    kind: "ready",
    patch: {
      ...readyPostFields(post), post_language: screening.language, comment_language: language, comment_text: text,
      payload: { triagem_comentario: "ok", confianca: screening.confidence, validador: "ok", juiz: "ok" },
    },
    summary: screening.summary,
  };
}

// -----------------------------------------------------------------------------
// preview (7.0): exemplos reais de comentario sobre os leads carregados (RF-42).
// NUNCA publica e NUNCA grava: nem registro, nem veredito, nem li_outbox (ctx.readOnly trava os
// tres no ponto de I/O). A unica escrita e a reserva de UMA leitura por lead tentado, a mesma
// que o tick faz antes de disparar o prepare (#61): a conta e a mesma dos convites no ar, entao
// balde vazio devolve o que ja saiu e diz por que, em vez de esperar.
// Funciona com a campanha pausada e com a chave em qualquer estado: nada aqui age no LinkedIn.
// -----------------------------------------------------------------------------
type PreviewLead = { enrollment: any; lead: any | null; sender: any | null; outbox: any | null; step: any | null };

type PreviewState = {
  exemplos: Record<string, unknown>[];
  tentativas: Record<string, unknown>[];
  ignorados: Record<string, unknown>[];
  semLeitura: Set<string>;
  contaIndisponivel: Set<string>;
  tentados: number;
  reservas: number;
};

type PreviewLeadEnd =
  | { kind: "exemplo"; exemplo: Record<string, unknown>; descartados: string[] }
  | { kind: "sem_exemplo"; motivo: string; descartados?: string[] }
  | { kind: "parar"; motivo: string; http?: number | null; erro?: string | null; descartados?: string[] };

type PreviewStop = { motivo: string; http?: number | null; erro?: string | null };

async function handlePreview(ctx: RunContext, campaignId: string, limit: number): Promise<Response> {
  const campaign: any = must(await ctx.sb.from("ob_campaigns").select("id, name, status")
    .eq("id", campaignId).maybeSingle(), "ob_campaigns");
  if (!campaign) return reply(ctx, { ok: false, action: "preview", error: "campanha_inexistente" }, 404);
  const steps = await loadPreviewSteps(ctx, campaignId);
  if (!steps.all.length) return reply(ctx, { ok: false, action: "preview", error: "campanha_sem_passo_de_comentario" }, 409);
  // RF-38: um passo de comentario sem idioma nunca redige; a previa acusa antes de ativar.
  const semIdioma = steps.all.filter((s) => !normalizeStepLanguage(s.content?.language)).map((s) => s.id);
  if (semIdioma.length) {
    return reply(ctx, { ok: false, action: "preview", error: "passo_de_comentario_sem_idioma", step_ids: semIdioma }, 409);
  }
  const enrollments: any[] = must(await ctx.sb.from("ob_enrollments")
    .select("id, lead_id, campaign_id, sequence_id, status, assigned_linkedin_account, active_li_outbox_id")
    .eq("campaign_id", campaignId).in("status", DISPATCHABLE_ENROLLMENT_STATUSES)
    .order("enrolled_at", { ascending: true }).order("id", { ascending: true })
    .limit(PREVIEW_SCAN_ENROLLMENTS), "ob_enrollments") ?? [];
  const { leads, optOut, senders } = await loadPreviewLeads(ctx, enrollments, steps.bySequence);
  const st: PreviewState = {
    exemplos: [], tentativas: [], ignorados: [], semLeitura: new Set(), contaIndisponivel: new Set(), tentados: 0, reservas: 0,
  };
  const stop = await runPreview(ctx, leads, optOut, limit, st);
  // review m4: "leads_esgotados" so vale se a campanha acabou. Com a janela de varredura cheia,
  // pode haver lead nao olhado, e o operador precisa saber que e a janela, e nao a campanha.
  if (stop.motivo === "leads_esgotados" && leads.length >= PREVIEW_SCAN_ENROLLMENTS) stop.motivo = "matriculas_varridas";
  const configError = stop.motivo === "erro_de_configuracao";
  console.info(`ob-li-engage: preview campanha=${campaignId} exemplos=${st.exemplos.length}/${limit} tentados=${st.tentados} reservas=${st.reservas} parada=${stop.motivo}`);
  return reply(ctx, {
    ok: !configError,
    action: "preview",
    campaign_id: campaign.id,
    campanha: campaign.name,
    status_campanha: campaign.status,
    limite: limit,
    exemplos: st.exemplos,
    completo: st.exemplos.length >= limit,
    motivo_parada: stop.motivo,
    erro: configError ? { error: stop.erro ?? null, http: stop.http ?? null } : null,
    leads_tentados: st.tentados,
    matriculas_varridas: leads.length,
    reservas_de_leitura: st.reservas,
    tentativas: st.tentativas,
    ignorados: st.ignorados,
    contas_sem_leitura: [...st.semLeitura].map((conta) => ({ conta, conta_nome: senders.get(conta)?.display_name ?? null })),
    passos: [...steps.bySequence.values()].map((s) => ({
      step_id: s.id, idioma: normalizeStepLanguage(s.content?.language), orientacao_de_tom: normalizeToneHint(s.content?.tone_hint),
    })),
  }, configError ? 502 : 200);
}

// Os passos de comentario ativos das sequencias ativas. Cada matricula usa o PRIMEIRO passo de
// comentario da sua propria sequencia, como o prepare usaria (A/B tem passos diferentes).
async function loadPreviewSteps(ctx: RunContext, campaignId: string): Promise<{ all: any[]; bySequence: Map<string, any> }> {
  const seqs: any[] = must(await ctx.sb.from("ob_sequences").select("id")
    .eq("campaign_id", campaignId).eq("is_active", true), "ob_sequences") ?? [];
  if (!seqs.length) return { all: [], bySequence: new Map() };
  const all: any[] = must(await ctx.sb.from("ob_steps").select("id, sequence_id, type, content, sort_order")
    .in("sequence_id", seqs.map((s) => s.id)).eq("type", "linkedin_comment_post").eq("is_active", true), "ob_steps") ?? [];
  all.sort((a, b) => (Number(a.sort_order) || 0) - (Number(b.sort_order) || 0) || String(a.id).localeCompare(String(b.id)));
  const bySequence = new Map<string, any>();
  for (const s of all) if (!bySequence.has(s.sequence_id)) bySequence.set(s.sequence_id, s);
  return { all, bySequence };
}

// Um select por tabela para as ate 100 matriculas, e o opt-out pelo dono unico (#131).
async function loadPreviewLeads(ctx: RunContext, enrollments: any[], stepBySequence: Map<string, any>) {
  const leadIds = [...new Set(enrollments.map((e) => e.lead_id))];
  const accounts = [...new Set(enrollments.map((e) => e.assigned_linkedin_account).filter(Boolean))];
  const leadRows: any[] = leadIds.length
    ? must(await ctx.sb.from("ob_leads").select("id, first_name, last_name, company, linkedin_url").in("id", leadIds), "ob_leads") ?? []
    : [];
  const senderRows: any[] = accounts.length
    ? must(await ctx.sb.from("li_senders").select("unipile_account_id, provider_id, active, display_name")
        .in("unipile_account_id", accounts), "li_senders") ?? []
    : [];
  const outboxRows: any[] = enrollments.length
    ? must(await ctx.sb.from("li_outbox").select("id, ob_enrollment_id, provider_id, public_identifier, network_distance")
        .in("ob_enrollment_id", enrollments.map((e) => e.id)), "li_outbox") ?? []
    : [];
  const optOutRows: any[] = leadIds.length
    ? must(await ctx.sb.rpc("ob_lead_opt_out", { p_lead_ids: leadIds }), "ob_lead_opt_out") ?? []
    : [];
  // setof uuid chega como lista de uuids. Forma desconhecida falha fechada: sem saber quem pediu
  // para parar, a previa nao le ninguem.
  const optOut = new Set(optOutRows.map((x) => {
    const id = typeof x === "string" ? x : x?.ob_lead_opt_out;
    if (typeof id !== "string") throw new Error("ob_lead_opt_out: resposta em formato desconhecido");
    return id;
  }));
  const leadById = new Map(leadRows.map((l) => [l.id, l]));
  const senders = new Map<string, any>(senderRows.map((s) => [s.unipile_account_id, s]));
  const outboxByEnrollment = new Map(outboxRows.map((o) => [o.ob_enrollment_id, o]));
  const leads: PreviewLead[] = enrollments.map((e) => ({
    enrollment: e,
    lead: leadById.get(e.lead_id) ?? null,
    sender: e.assigned_linkedin_account ? senders.get(e.assigned_linkedin_account) ?? null : null,
    outbox: outboxByEnrollment.get(e.id) ?? null,
    step: stepBySequence.get(e.sequence_id) ?? null,
  }));
  return { leads, optOut, senders };
}

async function runPreview(ctx: RunContext, leads: PreviewLead[], optOut: Set<string>, limit: number, st: PreviewState): Promise<PreviewStop> {
  for (const cand of leads) {
    if (st.exemplos.length >= limit) return { motivo: "limite_atingido" };
    if (st.tentados >= PREVIEW_MAX_LEADS) return { motivo: "maximo_de_leads_tentados" };
    const leadId = cand.enrollment.lead_id;
    const account = cand.enrollment.assigned_linkedin_account ?? null;
    const ignore = await previewIgnoreReason(ctx, cand, optOut, st);
    if (ignore) {
      st.ignorados.push({ lead_id: leadId, conta: account, motivo: ignore });
      continue;
    }
    if (!hasBudgetFor(ctx, 2 * HTTP_TIMEOUT_MS)) return { motivo: "orcamento_de_tempo" };
    const read = must(await ctx.sb.rpc("ob_li_reserve_read", { p_account_id: account }), "ob_li_reserve_read");
    if (read !== "ok") {
      if (read === "interval") st.semLeitura.add(account);
      st.ignorados.push({ lead_id: leadId, conta: account, motivo: read === "interval" ? "sem_leitura_disponivel" : `leitura_${read}` });
      continue;
    }
    st.reservas++;
    st.tentados++;
    const end = await previewLead(ctx, cand);
    st.tentativas.push({
      lead_id: leadId, conta: account, resultado: end.kind,
      motivo: end.kind === "exemplo" ? null : end.motivo, descartados: end.descartados ?? [],
    });
    if (end.kind === "exemplo") st.exemplos.push(end.exemplo);
    if (end.kind === "parar") return { motivo: end.motivo, http: end.http ?? null, erro: end.erro ?? null };
    if (end.kind === "sem_exemplo" && end.motivo.endsWith("_conta_indisponivel")) st.contaIndisponivel.add(account);
  }
  if (st.exemplos.length >= limit) return { motivo: "limite_atingido" };
  return { motivo: st.semLeitura.size ? "balde_de_leitura_vazio" : "leads_esgotados" };
}

// O que o preludio do tick e o passo 1 da maquina de estados barrariam, sem gastar leitura.
async function previewIgnoreReason(ctx: RunContext, cand: PreviewLead, optOut: Set<string>, st: PreviewState): Promise<string | null> {
  const account = cand.enrollment.assigned_linkedin_account;
  if (!cand.step) return "sequencia_sem_passo_de_comentario";
  if (!account) return "matricula_sem_conta";
  if (!cand.sender) return "conta_inexistente";
  if (cand.sender.active !== true) return "conta_inativa";
  if (st.semLeitura.has(account)) return "sem_leitura_disponivel";
  if (st.contaIndisponivel.has(account)) return "conta_indisponivel";
  if (optOut.has(cand.enrollment.lead_id)) return "opt_out";
  const url = String(cand.lead?.linkedin_url ?? "").trim();
  if (!url) return "sem_linkedin_url";
  const suppressed = must(await ctx.sb.rpc("ob_is_suppressed", { p_value: url, p_type: "linkedin_url" }), "ob_is_suppressed");
  return suppressed === false ? null : "url_suprimida";
}

// O mesmo caminho do prepare de comentario: perfil (lookup sem notificacao), posts do autor,
// descartes gratuitos, posts ja usados pela conta, e o laco das barreiras (evaluateCandidates).
async function previewLead(ctx: RunContext, cand: PreviewLead): Promise<PreviewLeadEnd> {
  const sc: StepContext = {
    enrollment: cand.enrollment, step: cand.step, campaign: null, lead: cand.lead ?? {}, sender: cand.sender,
    outbox: cand.outbox, action: "comment",
  };
  const accountId = sc.enrollment.assigned_linkedin_account;
  const cutoff = await fetchYearCutoff(ctx, accountId);
  const identity = await resolveProviderId(ctx, sc);
  if (identity instanceof Response) return previewReadEnd(identity);
  if (identity === null) return { kind: "sem_exemplo", motivo: "perfil_nao_encontrado" };
  const listing = await listAuthorPosts(ctx, sc, identity, cutoff);
  if (listing instanceof Response) return previewReadEnd(listing);
  if (listing === null) return { kind: "sem_exemplo", motivo: "perfil_nao_encontrado" };
  if (listing.length === 0) return { kind: "sem_exemplo", motivo: "sem_publicacao" };
  const selection = filterEngageCandidates(listing.map(normalizeEngagePost), {
    action: "comment", providerId: identity, minPostedAt: cutoff, nowMs: Date.now(), triedPostIds: new Set(),
  });
  const candidates = await dropTakenPosts(ctx, sc, accountId, selection);
  const content = sc.step.content ?? {};
  const run: PrepareRun = {
    ctx, sc, base: {}, providerId: identity, reaction: null,
    language: normalizeStepLanguage(content.language), toneHint: normalizeToneHint(content.tone_hint),
  };
  const end = await evaluateCandidates(run, candidates, 0, async () => {});
  if (end.kind === "stopped") return { kind: "parar", motivo: end.reason, descartados: end.discards };
  if (end.kind === "exhausted") return { kind: "sem_exemplo", motivo: "sem_post_elegivel", descartados: end.discards };
  const patch = end.outcome.patch;
  // A ultima barreira da execucao (#138) tambem vale para o exemplo: texto que ela reprovaria
  // nunca e mostrado como "o que vai sair".
  const problem = commentRowProblem(patch);
  if (problem) {
    console.error("ob-li-engage: preview recebeu texto que a ultima barreira reprova; exemplo descartado", JSON.stringify({ problema: problem }));
    return { kind: "sem_exemplo", motivo: `texto_reprovado:${problem}`, descartados: end.discards };
  }
  return {
    kind: "exemplo",
    descartados: end.discards,
    exemplo: {
      lead_id: sc.enrollment.lead_id,
      lead_nome: [cand.lead?.first_name, cand.lead?.last_name].filter(Boolean).join(" ").trim() || null,
      empresa: cand.lead?.company ?? null,
      conta: accountId,
      conta_nome: cand.sender?.display_name ?? null,
      step_id: sc.step.id,
      idioma: patch.comment_language,
      post_url: patch.post_url,
      publicado_em: patch.posted_at,
      resumo_do_post: end.outcome.summary ?? null,
      comentario: patch.comment_text,
    },
  };
}

// As leituras do prepare devolvem Response (no-op ou grito). Na previa, grito (502: chave global,
// rota inexistente) para tudo; o resto so tira este lead.
async function previewReadEnd(res: Response): Promise<PreviewLeadEnd> {
  const body: any = await res.clone().json().catch(() => ({}));
  if (res.status >= 500) return { kind: "parar", motivo: "erro_de_configuracao", http: body.http ?? null, erro: body.error ?? null };
  return { kind: "sem_exemplo", motivo: String(body.noop ?? body.error ?? "leitura_indisponivel") };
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
