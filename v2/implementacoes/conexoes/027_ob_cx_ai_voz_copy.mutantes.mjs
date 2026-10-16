// Rodada de mutantes das acoes voice e copy da ob-cx-ai (tarefa 6.0): cada mutante sabota UMA garantia do index.ts de
// producao, e a suite 027_ob_cx_ai_voz_copy.unit.test.mjs tem de reprovar. (Os da nota estao em 020_ob_cx_ai.mutantes.mjs.)
//
// Uso, de dentro de v2/implementacoes/conexoes:   node 027_ob_cx_ai_voz_copy.mutantes.mjs
// Sai com codigo 1 se algum mutante escapar ou nao se aplicar (o texto-alvo sumiu do codigo, ou aparece mais de uma vez).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/ob-cx-ai/index.ts";
const original = readFileSync(SRC, "utf8");

const MUTANTS = [
  // ---- voz
  ["voice sem dry_run passa a LER e PAGAR (dry_run deixa de simular)",
    "  if (dryRun) {\n    return j({\n      ok: true, action: A, round_id: roundId, dry_run: true, reuso: false,",
    "  if (false) {\n    return j({\n      ok: true, action: A, round_id: roundId, dry_run: true, reuso: false,"],
  ["cartao aprovado deixa de ser reusado (a rodada seguinte paga de novo)",
    "  if (aprovado && !refazer) {\n    return devolver(aprovado,", "  if (false) {\n    return devolver(aprovado,"],
  ["review m4a: exemplos colados no cartao aprovado somem em silencio",
    "      exemplos_ignorados: exemplos.length,\n", ""],
  ["rascunho deixa de ser cache (cada chamada paga um cartao)",
    "  if (rascunho && !refazer && exemplos.length === 0) return devolver(rascunho);", ""],
  ["repost e post de outro autor viram voz do dono",
    'if (p.is_repost === true || (typeof autor === "string" && autor !== "" && autor !== providerId)) { repost++; continue; }', ""],
  ["sem post e sem exemplo, inventa voz assim mesmo",
    "  if (pp.usados.length === 0 && exemplos.length === 0) {", "  if (false) {"],
  ["le os posts sem reservar a ficha de leitura da conta",
    'const rs = await rpc(c, "ob_li_reserve_read", { p_account_id: conta });', 'const rs = { falha: null, data: "ok" };'],
  ["reserva negada e ignorada (le mesmo sem ficha)",
    '  if (reserva !== "ok") {', "  if (false) {"],
  ["conta sem provider_id segue (le o perfil de ninguem)",
    '  if (!providerId) return falhar(roundId, { motivo: "conta_sem_provider_id" }, {}, A);', ""],
  ["custo do cartao entra como se fosse da nota",
    'p_round_id: roundId, p_purpose: "voice",', 'p_round_id: roundId, p_purpose: "score",'],
  ["a origem do cartao guarda o TEXTO dos posts (LGPD)",
    "posts_lidos: lidos.items.length, posts_usados:", "textos: pp.usados.map((p) => p.texto), posts_lidos: lidos.items.length, posts_usados:"],
  ["cartao com emoji passa",
    String.raw`    if (/[\u{10000}-\u{10FFFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE00}-\u{FE0F}\u{200D}]/u.test(t)) return { ok: false, motivo: "emoji" };`, ""],
  ["cartao com link passa",
    '    if (/https?:\\/\\/|www\\./i.test(t)) return { ok: false, motivo: "link" };', ""],
  ["cartao com lista longa passa",
    "if (!Array.isArray(v) || v.length > max ||", "if (!Array.isArray(v) ||"],
  ["401 da Unipile vira passageiro (rotacionaria nada, tentaria para sempre)",
    'if (status === 401) return "unipile_chave_recusada";', 'if (status === 401) return "unipile_http_5xx";'],
  ["silencio da Unipile vira falha de rede (diagnostico errado)",
    '"unipile_sem_resposta" : "falha_de_rede_unipile"', '"falha_de_rede_unipile" : "falha_de_rede_unipile"'],
  ["o corpo do erro da Unipile vaza na resposta",
    "detalhe: { http: r.status, tipo } } };", "detalhe: { http: r.status, tipo, corpo: body } } };"],
  ["200 sem items vira 'conta sem post' (lista vazia como sem dados)",
    "  if (!Array.isArray(items)) return { falha: { motivo: \"resposta_inesperada_unipile\", detalhe: { http: r.status } } };\n  return { items };",
    "  return { items: Array.isArray(items) ? items : [] };"],
  ["exemplos sem teto total",
    "|| ex.reduce((a: number, x: string) => a + x.length, 0) > EXEMPLOS_TOTAL_MAX) {", ") {"],
  // ---- copy
  ["copy sem dry_run passa a GASTAR",
    "  if (dryRun) {\n    if (params) {", "  if (false) {\n    if (params) {"],
  ["o primeiro NOME vai ao modelo (LGPD)",
    'tem_nome: ctx.nome ? "disponível (use {{nome}} para chamar a pessoa pelo nome)" : "sem nome",',
    'tem_nome: ctx.nome ? String(ctx.nome) : "sem nome",'],
  ["o juiz recebe o texto JA com o nome",
    "mensagens: JSON.stringify(v.textos.map(", "mensagens: JSON.stringify(v.finais.map("],
  ["a regra de formato nao roda no copy",
    "    const f = formatoCopy(fim, ctx.limite);", "    const f = null;"],
  ["o teto conta o texto SEM o nome (o gen-li-copy cortaria a mensagem)",
    "    const f = formatoCopy(fim, ctx.limite);", "    const f = formatoCopy(t, ctx.limite);"],
  ["caractere astral deixa de ser emoji (e o tamanho deixa de bater com o banco)",
    String.raw`[\u{10000}-\u{10FFFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE00}-\u{FE0F}\u{200D}\u{20E3}\u{231A}`,
    String.raw`[\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE00}-\u{FE0F}\u{200D}\u{20E3}\u{231A}`],
  ["review m1: emoji de apresentacao padrao do plano basico (relogio, quadrado) passa",
    String.raw`\u{20E3}\u{231A}-\u{231B}\u{23E9}-\u{23F3}\u{23F8}-\u{23FA}\u{25AA}-\u{25AB}\u{25B6}\u{25C0}\u{25FB}-\u{25FE}]`,
    String.raw`\u{20E3}]`],
  ["review m1: invisiveis (ZWSP, inversao bidi, BOM) passam",
    String.raw`\u{7F}\u{200B}-\u{200C}\u{200E}-\u{200F}\u{202A}-\u{202E}\u{2060}-\u{2064}\u{FEFF}]/u`, String.raw`\u{7F}]/u`],
  ["hashtag passa",
    '  if (/(^|[ \\t\\r\\n(])#[^ \\t\\r\\n#.,;:!?)]/.test(t)) return "hashtag";', ""],
  ["placeholder de colchete passa ([Nome])",
    '  if (/[{}]/.test(t) || /\\[[^\\]\\n]{1,40}\\]/.test(t)) return "placeholder";', '  if (/[{}]/.test(t)) return "placeholder";'],
  ["texto que comeca com simbolo de formula passa (a planilha poria apostrofo e o texto nao voltaria igual)",
    '  if (/^[=+@\\t\\r-]/.test(t)) return "comeca_com_simbolo";', ""],
  ["frase de quem nao se conhece passa",
    "    if (ESTRANHO.some(", "    if (false && ESTRANHO.some("],
  ["historia em comum inventada passa",
    "    if (HISTORIA.some(", "    if (false && HISTORIA.some("],
  ["link passa",
    'return { resultado: "reprovado", motivo: "link", toque };', "{}"],
  ["review M3: ASP.NET do perfil volta a reprovar como link",
    "    if (m[1] || !lastro.includes(m[0].toLowerCase())) return true;", "    return true;"],
  ["review M3: encurtador (bit.ly, lnkd.in) passa",
    "com\\.br|com|net|org|io|dev|ai|app|ly|in|me|co|to|gl)", "com\\.br|com|net|org|io|dev|ai|app)"],
  ["review M3: o site da empresa vira lastro (endereco de verdade passa)",
    "{ ...pessoa.empresa, site: null }", "pessoa.empresa"],
  ["review M3: dominio com caminho passa quando o nome esta no perfil",
    "    if (m[1] || !lastro.includes(", "    if (!lastro.includes("],
  ["lista (folheto) passa",
    'return { resultado: "reprovado", motivo: "folheto", toque };', "{}"],
  ["idioma trocado passa",
    "    if (!idiomaCerto(fim, ctx.idioma)) return", "    if (false) return"],
  ["termo sem lastro (empresa, numero) passa",
    "    if (termosCopySemLastro(semNome, corpus).length > 0) return", "    if (false) return"],
  ["'uns 15 minutos' vira fato sem lastro (reprova texto bom)",
    'const frases = texto.replace(TEMPO, " ").split(', "const frases = texto.split("],
  ["empresa de outro perfil passa",
    "    if (empresaDeOutro(semNome, corpusPessoa, ctx.universo)) return", "    if (false) return"],
  ["o juiz e ignorado",
    '  if (veredito !== "") return { r: { ...tot, resultado: "reprovado", motivo: veredito }, erro: null };', ""],
  ["juiz ilegivel deixa o texto valer",
    "  const veredito = lerJuizCopy(jz.conteudo);", '  const veredito = lerJuizCopy(jz.conteudo) ?? "";'],
  ["review M1: 403 de moderacao do juiz volta a ser juiz_indisponivel (laco pago, nunca conta)",
    'if (jz.motivo === "moderacao") {', "if (false) {"],
  ["review M1: juiz cortado volta a ser juiz_indisponivel (laco pago, nao para)",
    "  if (jz.cortada) {", "  if (false) {"],
  ["o juiz so olha a lista (estranho passa)",
    '  if (o.trata_como_estranho) return "juiz_trata_como_estranho";', ""],
  ["os parametros da rodada nao sao fixados na 1a chamada",
    'p_toques: params.toques, p_char_limit: params.limite, p_actor: ACTOR, p_dry_run: false });', 'p_toques: params.toques, p_char_limit: params.limite, p_actor: ACTOR, p_dry_run: true });'],
  ["troca de marcadores em varias passadas (o perfil injeta marcador)",
    "  return prompt.replace(/\\{\\{(\\w+)\\}\\}/g, (m, k: string) => (Object.prototype.hasOwnProperty.call(vals, k) ? vals[k] : m));",
    '  let s = prompt; for (const [k, v] of Object.entries(vals)) s = s.split("{{" + k + "}}").join(v); return s;'],
  ["sem teto de tempo no copy (passa da parede)",
    "const semTempoCopy = (c: Ctx) => c.now() - c.t0 > COPY_TIME_BUDGET_MS;", "const semTempoCopy = (_c: Ctx) => false;"],
  ["falha do apply registra o custo como nota",
    'p_round_id: roundId, p_purpose: "copy",', 'p_round_id: roundId, p_purpose: "score",'],
  ["nome com emoji ou titulo entra no texto",
    "return /^\\p{L}[\\p{L}'\\u{2019}-]{0,29}$/u.test(n) ? n : null;", "return n || null;"],
];

let mortos = 0;
const escaparam = [];
for (const [nome, de, para] of MUTANTS) {
  const n = original.split(de).length - 1;
  if (n !== 1) { escaparam.push(`${nome} (TEXTO-ALVO aparece ${n} vezes)`); continue; }
  const dir = mkdtempSync(join(tmpdir(), "cx-ai-027-mut-"));
  const arq = join(dir, "index.ts");
  writeFileSync(arq, original.replace(de, para));
  const r = spawnSync(process.execPath, ["027_ob_cx_ai_voz_copy.unit.test.mjs"], { env: { ...process.env, OB_CX_AI_SRC: arq }, encoding: "utf8" });
  if (r.status === 0) escaparam.push(nome); else { mortos++; console.log(`  morto    ${nome}`); }
}
for (const e of escaparam) console.log(`  ESCAPOU  ${e}`);
console.log(`\n${mortos} de ${MUTANTS.length} mutantes pegos`);
if (escaparam.length) process.exit(1);
