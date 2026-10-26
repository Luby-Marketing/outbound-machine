// Rodada de mutantes da fase revisao2 da ob-cx-sheet (tarefa 6.0): cada mutante sabota UMA garantia do index.ts de
// producao, e a suite 028_ob_cx_sheet_revisao2.unit.test.mjs tem de reprovar. (Os da revisao 1 estao na 021.)
//
// Uso, de dentro de v2/implementacoes/conexoes:   node 028_ob_cx_sheet_revisao2.mutantes.mjs
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/ob-cx-sheet/index.ts";
const original = readFileSync(SRC, "utf8");

const MUTANTS = [
  ["a fase revisao2 deixa de existir",
    'export const FASES = ["revisao1", "revisao2"];', 'export const FASES = ["revisao1"];'],
  ["a planilha da revisao 2 sai pela RPC da revisao 1 (sem as mensagens)",
    '  const r = fase === "revisao2"\n    ? await rpc(c, "ob_cx_copy_review_rows"', '  const r = false\n    ? await rpc(c, "ob_cx_copy_review_rows"'],
  ["a planilha da revisao 2 sai sem as colunas de mensagem",
    'fase === "revisao2" ? colunasRevisao2(Number(d.toques)) :', 'false ? colunasRevisao2(Number(d.toques)) :'],
  ["a volta nao reconhece as colunas de mensagem (o texto do dono some)",
    "[...[...COLUNAS_FORA, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM].map(", "[...[...COLUNAS_FORA, COLUNA_TRECHOS].map("],
  ["a volta APARA a celula (espaco no fim muda o texto)",
    'if (k === "id") id = v.trim(); else campos[k] = v;', 'if (k === "id") id = v.trim(); else campos[k] = v.trim();'],
  ["a volta normaliza a quebra de linha (CRLF vira LF)",
    'if (k === "id") id = v.trim(); else campos[k] = v;', 'if (k === "id") id = v.trim(); else campos[k] = v.replace(/\\r\\n/g, "\\n");'],
  ["a volta troca aspas curvas por retas",
    'if (k === "id") id = v.trim(); else campos[k] = v;', 'if (k === "id") id = v.trim(); else campos[k] = v.replace(/[\\u201C\\u201D]/g, "\\"");'],
  ["a volta da revisao 2 vai para a RPC da revisao 1",
    '  const ap = fase === "revisao2"\n    ? await rpc(c, "ob_cx_apply_copy_review"', '  const ap = false\n    ? await rpc(c, "ob_cx_apply_copy_review"'],
  ["a codificacao nao vai ao banco (a perda do windows-1252 seria aprovada)",
    "const opcoes = { codificacao: lida.codificacao, confirmo_remocao_em_massa: confirmo };", "const opcoes = { confirmo_remocao_em_massa: confirmo };"],
  ["a lista de quem saiu e aceita na revisao 2",
    '(fase === "revisao2" ? ["revisao"] : ["revisao", "fora"])', '["revisao", "fora"]'],
  ["review M2: 57014 da planilha volta a ser passageiro (a skill chamaria de novo para sempre)",
    'return f.motivo === "db_indisponivel" && f.detalhe?.codigo === "57014"', 'return false'],
  ["review M2: o export nao traduz o 57014",
    'if (r.falha) return falhar("export", roundId, falhaDePlanilha(r.falha));', 'if (r.falha) return falhar("export", roundId, r.falha);'],
  ["review M2: o import nao traduz o 57014",
    'return falhar("import", roundId, falhaDePlanilha(ap.falha),', 'return falhar("import", roundId, ap.falha,'],
  ["review m2: codificacao_nao_suportada vira recusa_do_banco (configuracao, sem o que fazer)",
    "  codificacao_nao_suportada: {", "  codificacao_nao_suportada_x: {"],
  // 7.0 de prd-site-empresa-e-ofertas (edge v5)
  ["7.0: a revisao 2 sai sem as colunas do site (a revisao 2 deixa de reaproveitar as da revisao 1)",
    "export const colunasRevisao2 = (toques: number): [string, string][] => [...COLUNAS_REVISAO, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM.slice(0, toques)];",
    "export const colunasRevisao2 = (toques: number): [string, string][] => [...COLUNAS_REVISAO.filter(([k]) => !CHAVES_SITE.has(k)), COLUNA_TRECHOS, ...COLUNAS_MENSAGEM.slice(0, toques)];"],
  ["7.0: na volta da revisao 2 as colunas do site vao ao banco",
    "const chaves: (string | null)[] = reconhecidas.map((k) => (k !== null && CHAVES_SO_LEITURA.has(k) ? null : k));",
    "const chaves: (string | null)[] = reconhecidas;"],
  ["7.0: a resposta do import da revisao 2 nao diz quais colunas do site vieram",
    "colunas_so_leitura: lida.colunas_so_leitura, purga,", "purga,"],
  ["review M1 da 7.0: na revisao 2 o Porte volta a ir ao banco",
    'export const CHAVES_SO_LEITURA: ReadonlySet<string> = new Set([...CHAVES_SITE, "porte", COLUNA_TRECHOS[0]]);',
    "export const CHAVES_SO_LEITURA: ReadonlySet<string> = new Set([...CHAVES_SITE, COLUNA_TRECHOS[0]]);"],
  // 8.0 de prd-site-empresa-e-ofertas (edge v7): os trechos do site ao lado das mensagens
  ["8.0: a revisao 2 sai sem os trechos do site",
    "[...COLUNAS_REVISAO, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM.slice(0, toques)]", "[...COLUNAS_REVISAO, ...COLUNAS_MENSAGEM.slice(0, toques)]"],
  ["8.0: os trechos vao para DEPOIS das mensagens (nao ao lado)",
    "[...COLUNAS_REVISAO, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM.slice(0, toques)]", "[...COLUNAS_REVISAO, ...COLUNAS_MENSAGEM.slice(0, toques), COLUNA_TRECHOS]"],
  ["8.0: na volta os trechos vao ao banco",
    'new Set([...CHAVES_SITE, "porte", COLUNA_TRECHOS[0]])', 'new Set([...CHAVES_SITE, "porte"])'],
  ["8.0: a volta nao reconhece o titulo dos trechos (vira coluna desconhecida)",
    "[...[...COLUNAS_FORA, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM].map(", "[...[...COLUNAS_FORA, ...COLUNAS_MENSAGEM].map("],
  ["8.0: os trechos tambem na revisao 1",
    '["porte", "Porte"], ...COLUNAS_SITE, ["oferta", "Oferta"]', '["porte", "Porte"], ...COLUNAS_SITE, COLUNA_TRECHOS, ["oferta", "Oferta"]'],
];

let mortos = 0;
const escaparam = [];
for (const [nome, de, para] of MUTANTS) {
  const n = original.split(de).length - 1;
  if (n !== 1) { escaparam.push(`${nome} (TEXTO-ALVO aparece ${n} vezes)`); continue; }
  const dir = mkdtempSync(join(tmpdir(), "cx-sheet-028-mut-"));
  const arq = join(dir, "index.ts");
  writeFileSync(arq, original.replace(de, para));
  const r = spawnSync(process.execPath, ["028_ob_cx_sheet_revisao2.unit.test.mjs"], { env: { ...process.env, OB_CX_SHEET_SRC: arq }, encoding: "utf8" });
  if (r.status === 0) escaparam.push(nome); else { mortos++; console.log(`  morto    ${nome}`); }
}
for (const e of escaparam) console.log(`  ESCAPOU  ${e}`);
console.log(`\n${mortos} de ${MUTANTS.length} mutantes pegos`);
if (escaparam.length) process.exit(1);
