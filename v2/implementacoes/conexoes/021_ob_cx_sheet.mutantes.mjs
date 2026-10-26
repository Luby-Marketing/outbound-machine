// Rodada de mutantes da ob-cx-sheet (tarefa 5.0): cada mutante sabota UMA garantia do index.ts de producao,
// e a suite 021_ob_cx_sheet.unit.test.mjs tem de reprovar.
//
// Uso, de dentro de v2/implementacoes/conexoes:   node 021_ob_cx_sheet.mutantes.mjs
// Sai com codigo 1 se algum mutante escapar ou nao se aplicar (o texto-alvo sumiu do codigo).
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { spawnSync } from "node:child_process";

const SRC = "edge-functions/ob-cx-sheet/index.ts";
const original = readFileSync(SRC, "utf8");

const MUTANTS = [
  ["sem a trava do header (falha fechada)",
    'if (req.headers.get("x-li-secret") !== secret) return',
    "if (false) return"],
  ["import sem dry_run passa a GRAVAR (dry_run deixa de ser o padrao)",
    "return acaoImport(c, roundId, fase, uploadId, body.dry_run !== false, body.confirmo_remocao_em_massa === true);",
    "return acaoImport(c, roundId, fase, uploadId, body.dry_run === true, body.confirmo_remocao_em_massa === true);"],
  ["ida sem BOM (o acento quebra em quem abre como ANSI)",
    String.raw`return BOM + out.join("\r\n") + "\r\n";`,
    String.raw`return out.join("\r\n") + "\r\n";`],
  ["ida com ponto e virgula (contra a decisao da dona)",
    'const out = [colunas.map(([, t]) => celula(t)).join(",")];',
    'const out = [colunas.map(([, t]) => celula(t)).join(";")];'],
  ["celula com virgula/aspas/quebra sai sem aspas",
    String.raw`return /[",\r\n]/.test(s) || /^\s|\s$/.test(s) ?`,
    String.raw`return false ?`],
  ["formula nao e neutralizada (=, +, -, @)",
    String.raw`if (/^[=+\-@\t\r]/.test(s)) s = "'" + s;`,
    ""],
  ["volta so aceita virgula (o Excel pt-BR salva com ;)",
    'for (const sep of [",", ";"]) {',
    'for (const sep of [","]) {'],
  ["volta nao cai para windows-1252 (acento do Excel vira lixo)",
    'return { texto: new TextDecoder("windows-1252").decode(bytes), codificacao: "windows-1252" };',
    'return { texto: new TextDecoder("utf-8").decode(bytes), codificacao: "utf-8" };'],
  ["aspas duplas dentro do campo nao sao desfeitas",
    "if (texto[i + 1] === '\"') { cel += '\"'; i += 2; continue; }",
    ""],
  ["aspas sem fechar passam como CSV valido",
    "if (aspas) return { linhas, ok: false };",
    ""],
  ["lista de quem saiu aceita como volta da revisao (removeria todo mundo)",
    'if (vistas.includes("motivo")) return { ok: false, falha: { motivo: "planilha_errada" } };',
    ""],
  ["planilha so com cabecalho segue para o banco",
    'if (linhas.length === 0) return { ok: false, falha: { motivo: "planilha_vazia" } };',
    ""],
  ["coluna repetida aceita (a ultima sobrescreve em silencio)",
    'if (repetida) return { ok: false, falha: { motivo: "coluna_repetida", detalhe: { coluna: repetida } } };',
    ""],
  ["linha em branco vira linha sem #id",
    'if (reg.cels.every((c) => c.trim() === "")) continue;',
    ""],
  ["o import gravando NAO apaga o cru",
    "purga = lst.falha ? { apagados: 0, falhou: null, erro: lst.falha.motivo } : await purgar(c, alvo);",
    "purga = { apagados: 0, falhou: 0 };"],
  ["marca purgado mesmo quando o Storage falhou",
    "return { apagados: 0, falhou: paths.length };\n  }",
    "}"],
  ["falha do registro ignorada: sobe arquivo que nenhuma linha enxerga (nunca purgado)",
    "if (reg.falha) return falhar(\"export\", roundId, reg.falha);\n  const up = await",
    "const up = await"],
  ["upload de outra fase/tipo aceito no import",
    'if (!f || f.kind !== "upload" || f.fase !== fase) return',
    'if (!f) return'],
  ["arquivo ja purgado lido de novo",
    'if (f.purged_at) return falhar("import", roundId, { motivo: "arquivo_purgado" });',
    ""],
  ["review M4: Motivo volta para o meio da lista de quem saiu (copiar a linha desloca as colunas)",
    'export const COLUNAS_FORA: [string, string][] = [...COLUNAS_REVISAO, ["motivo", "Motivo"]];',
    'export const COLUNAS_FORA: [string, string][] = [COLUNAS_REVISAO[0], COLUNAS_REVISAO[1], ["motivo", "Motivo"], ...COLUNAS_REVISAO.slice(2)];'],
  ["review m4: a codificacao nao vai ao banco (o Excel em windows-1252 vira 'editada')",
    // 6.0: as opcoes viraram uma variavel so, usada pelas duas revisoes (a mesma sabotagem, no lugar novo)
    "const opcoes = { codificacao: lida.codificacao, confirmo_remocao_em_massa: confirmo };",
    "const opcoes = { confirmo_remocao_em_massa: confirmo };"],
  ["review M5: a confirmacao de remocao em massa nunca chega ao banco",
    "return acaoImport(c, roundId, fase, uploadId, body.dry_run !== false, body.confirmo_remocao_em_massa === true);",
    "return acaoImport(c, roundId, fase, uploadId, body.dry_run !== false, false);"],
  ["review m1: falha do registro do import fica em silencio",
    'if (dn.falha || Number(dn.data) !== 1) avisos.push("registro_do_import_falhou");',
    ""],
  ["review m1: o cru so sai se o registro deu certo",
    "if (!lst.falha && !alvo.includes(path)) alvo.push(path);",
    ""],
  ["review m1: a purga do cron marca tudo como purgado sem conferir o Storage",
    "const r = await purgar(c, paths.slice(i, i + 100));",
    "const r = { apagados: paths.slice(i, i + 100).length, falhou: 0 };"],
  ["review M4: ninguem_passou sem as faixas de nota",
    "detalhe: { corte: d.corte ?? null, faixas: d.faixas ?? null, fora_por_motivo: d.por_motivo ?? null }",
    "detalhe: {}"],
  ["sem limite de tamanho",
    "if (blob.size > MAX_BYTES) return",
    "if (false) return"],
  ["a lista nominal de rejeitadas vai para o registro do arquivo",
    "delete resumo.rejeitadas;",
    ""],
  // 7.0 de prd-site-empresa-e-ofertas (edge v5): as seis colunas do site
  ["7.0: a ida sai sem as seis colunas do site",
    '["porte", "Porte"], ...COLUNAS_SITE, ["oferta", "Oferta"]',
    '["porte", "Porte"], ["oferta", "Oferta"]'],
  ["7.0: as colunas do site vao para o FIM (depois de Perfil), longe de Industria e Porte",
    '["porte", "Porte"], ...COLUNAS_SITE, ["oferta", "Oferta"], ["nota", "Nota"], ["justificativa", "Justificativa"], ["idioma", "Idioma"],\n  ["em_campanha", "Em outra campanha"], ["ja_respondeu", "Já respondeu"], ["perfil", "Perfil"],',
    '["porte", "Porte"], ["oferta", "Oferta"], ["nota", "Nota"], ["justificativa", "Justificativa"], ["idioma", "Idioma"],\n  ["em_campanha", "Em outra campanha"], ["ja_respondeu", "Já respondeu"], ["perfil", "Perfil"], ...COLUNAS_SITE,'],
  ["7.0: um titulo do site sai como codigo",
    '["paises_site", "Países (pelo site)"]',
    '["paises_site", "paises_site"]'],
  ["7.0: as colunas do site VAO ao banco na volta (mexer nelas viraria 'editada'; repetir quebraria o import)",
    "const chaves: (string | null)[] = reconhecidas.map((k) => (k !== null && CHAVES_SO_LEITURA.has(k) ? null : k));",
    "const chaves: (string | null)[] = reconhecidas;"],
  ["7.0: as colunas do site viram 'desconhecidas' (colunas_ignoradas) em vez de so de leitura",
    "const ignoradas = cab.filter((_, i) => reconhecidas[i] === null && cab[i] !== \"\");",
    "const ignoradas = cab.filter((_, i) => chaves[i] === null && cab[i] !== \"\");"],
  ["7.0: a resposta do import nao diz quais colunas do site vieram",
    "colunas_so_leitura: lida.colunas_so_leitura, purga,",
    "purga,"],
  ["7.0: coluna do site repetida aparece duas vezes na lista",
    "const soLeitura = [...new Set(reconhecidas.filter((k): k is string => k !== null && CHAVES_SO_LEITURA.has(k)))];",
    "const soLeitura = reconhecidas.filter((k): k is string => k !== null && CHAVES_SO_LEITURA.has(k));"],
  // review M1 da 7.0 (edge v6)
  ["review M1 da 7.0: o Porte volta a ir ao banco (texto de outra epoca vira 'editada' para sempre)",
    'export const CHAVES_SO_LEITURA: ReadonlySet<string> = new Set([...CHAVES_SITE, "porte", COLUNA_TRECHOS[0]]);',
    "export const CHAVES_SO_LEITURA: ReadonlySet<string> = new Set([...CHAVES_SITE, COLUNA_TRECHOS[0]]);"],
];

let mortos = 0;
const escaparam = [];
for (const [nome, de, para] of MUTANTS) {
  if (!original.includes(de)) { escaparam.push(`${nome} (TEXTO-ALVO NAO ENCONTRADO)`); continue; }
  const dir = mkdtempSync(join(tmpdir(), "cx-sheet-mut-"));
  const arq = join(dir, "index.ts");
  writeFileSync(arq, original.replace(de, para));
  const r = spawnSync(process.execPath, ["021_ob_cx_sheet.unit.test.mjs"], { env: { ...process.env, OB_CX_SHEET_SRC: arq }, encoding: "utf8" });
  if (r.status === 0) escaparam.push(nome); else { mortos++; console.log(`  morto    ${nome}`); }
}
for (const e of escaparam) console.log(`  ESCAPOU  ${e}`);
console.log(`\n${mortos} de ${MUTANTS.length} mutantes pegos`);
if (escaparam.length) process.exit(1);
