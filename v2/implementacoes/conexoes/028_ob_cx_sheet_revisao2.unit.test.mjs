// =============================================================================
// 028_ob_cx_sheet_revisao2.unit.test.mjs - suite da edge ob-cx-sheet, fase revisao2 (tarefa 6.0 de prd-campanha-conexoes)
//
// Mesmo harness da 021: o PROPRIO edge-functions/ob-cx-sheet/index.ts no Node 24, com o import remoto trocado por um
// stub, `Deno` global e supabase-js FALSO (RPC + Storage). A regra da volta (o que vira igual/editada/removida, a regra
// de formato no texto do dono, o md5 gravado) e da suite de banco 025; aqui se prova o ADAPTADOR e, sobretudo, que o
// TEXTO VOLTA BYTE A BYTE (RF-21): o que sai na planilha e o que o parser devolve ao banco sao os mesmos bytes UTF-8 -
// acento, aspas, ponto e virgula, virgula, quebra de linha (LF e CRLF dentro da celula), espaco nas pontas -, tambem
// quando o arquivo volta com ";" (Excel pt-BR) e em windows-1252. Sem rede.
// 7.0 de prd-site-empresa-e-ofertas (edge v5): o cabecalho com as seis colunas do site (caso 01) e a volta que nao as manda
// ao banco (caso 12); review M1 da 7.0 (edge v6): nem o Porte (caso 13).
// 8.0 de prd-site-empresa-e-ofertas (edge v7, com a 055): a coluna dos trechos do site AO LADO das mensagens, so de leitura (14), e a
// regra do nome de pessoa no trecho igual nos dois lados - os casos da suite de banco 055 contra o temPessoa da ob-cx-ai publicada (15).
//
// Rodar:  node 028_ob_cx_sheet_revisao2.unit.test.mjs        (OB_CX_SHEET_SRC=<arquivo> roda contra um mutante)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { createHash } from "node:crypto";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = process.env.OB_CX_SHEET_SRC ?? join(HERE, "edge-functions", "ob-cx-sheet", "index.ts");

const ENV_PADRAO = { LI_PUSH_SECRET: "s3cr3t", SUPABASE_URL: "https://example.supabase.co", SUPABASE_SERVICE_ROLE_KEY: "k-service" };
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

let clientsCriados = 0;
globalThis.__createClient = () => { clientsCriados++; return globalThis.__sb; };
const shimmed = readFileSync(SRC, "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-sheet-028-")), "index.ts");
writeFileSync(tmp, shimmed);
const edge = await import(pathToFileURL(tmp).href);

let pass = 0;
const fails = [];
const logs = [];
const t = async (name, fn) => {
  ENV = new Map(Object.entries(ENV_PADRAO));
  clientsCriados = 0;
  logs.length = 0;
  try { await fn(); pass++; console.log(`  ok   ${name}`); }
  catch (e) { fails.push(name); console.log(`  FAIL ${name}\n       ${e.message}`); }
};
const eq = (a, b, m) => {
  const [x, y] = [JSON.stringify(a), JSON.stringify(b)];
  if (x !== y) throw new Error(`${m ?? "esperado"}: ${y}, recebido: ${x}`);
};
const ok = (c, m) => { if (!c) throw new Error(m ?? "esperava verdadeiro"); };
for (const k of ["log", "warn", "error"]) {
  const orig = console[k];
  console[k] = (...a) => (typeof a[0] === "string" && a[0].startsWith("ob-cx-sheet:") ? logs.push(a.join(" ")) : orig(...a));
}
const md5 = (s) => createHash("md5").update(Buffer.from(s, "utf8")).digest("hex");

const ROUND = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const UP = "dddddddd-0000-4000-8000-000000000002";
const ID1 = "11111111-0000-4000-8000-000000000001";
const ID2 = "11111111-0000-4000-8000-000000000002";
// Os textos dificeis: acento, aspas (retas e curvas), ponto e virgula, virgula, quebra de linha LF, paragrafo, travessao,
// espaco no fim, CRLF dentro da celula (so o dono escreveria assim, mas tem de voltar igual).
const T1 = "Oi Zuleica, tudo bem? Como \"Chief Technology Officer\" da Ação; Ltda, fiquei pensando:\nvocês ainda convivem com sistema antigo?\n\nTopa 15 minutos — sem compromisso “de verdade”? ";
const T2 = "Oi Zuleica, voltando aqui, rapidinho: faz sentido?";
const T3 = "Linha 1\r\nLinha 2, com vírgula; e ponto e vírgula";
const LINHA = (o = {}) => ({
  id: ID1, nome: "Sentinela Da Silva", cargo: "Diretor de TI", empresa: "Ação, \"Ltda\"", industria: "Serviços", porte: "11-50 funcionários",
  // 7.0 de prd-site-empresa-e-ofertas: as seis colunas do site (so de leitura)
  setor_site: "Serviços de TI", potencial_cliente: "Não", concorrente: "Sim (confiança baixa)",
  bom_alvo: "Não - A empresa vende o mesmo que a Luby (concorrente). Confiança baixa.", paises_site: "Brasil, Estados Unidos",
  ofertas_site: null,
  // 8.0 de prd-site-empresa-e-ofertas: os trechos do site que a mensagem pode citar (so de leitura, ao lado das mensagens)
  trechos_site: "Do site da empresa, lido em 21/10/2026:\n• \"Somos uma seguradora\" (https://www.x.com.br/)",
  oferta: "Modernização de legado", nota: "88", justificativa: "Diretor de TI da Ação.", idioma: "pt-BR",
  em_campanha: null, ja_respondeu: null, perfil: "https://www.linkedin.com/in/x", mensagem_1: T1, mensagem_2: T2, ...o,
});
const enc = (s) => new TextEncoder().encode(s);
const UPATH = `conexoes/${ROUND}/volta-revisao2-x.csv`;

function makeDb({ rpc = {}, arquivo = null, linhas = [LINHA(), LINHA({ id: ID2, mensagem_1: T3, mensagem_2: T2 })], toques = 2 } = {}) {
  const db = { calls: [], storage: [], objetos: new Map() };
  if (arquivo !== null) db.objetos.set(UPATH, arquivo);
  const padrao = {
    ob_cx_copy_review_rows: () => ({ data: { fase_rodada: "copy", toques, limite_caracteres: 600, total: linhas.length, linhas } }),
    ob_cx_review_rows: () => ({ data: { fase_rodada: "pontuada", linhas: [LINHA()] } }),
    ob_cx_sheet_file_register: (a) => ({ data: { id: a.p_kind === "upload" ? UP : "eeeeeeee-0000-4000-8000-000000000009", storage_path: a.p_path } }),
    ob_cx_sheet_file_get: () => ({ data: { id: UP, kind: "upload", fase: "revisao2", storage_path: UPATH, purged_at: null } }),
    ob_cx_sheet_file_done: () => ({ data: 1 }),
    ob_cx_sheet_files_to_purge: (a) => ({ data: a.p_apos_import ? [UPATH] : [] }),
    ob_cx_apply_copy_review: (a) => ({ data: { dry_run: a.p_dry_run, aprovadas: a.p_rows.length, iguais: 1, editadas: 1, removidas: 0, rejeitadas: [], pendentes: 0, fase_rodada: "revisao2" } }),
  };
  const sb = {
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args) });
      const f = rpc[name] ?? padrao[name];
      if (!f) throw new Error("rpc inesperada: " + name);
      const r = f(args, db);
      return { data: r.data ?? null, error: r.error ?? null };
    },
    storage: {
      from(bucket) {
        const reg = (op, x) => db.storage.push({ op, bucket, ...x });
        return {
          async upload(path, blob, opts) {
            const bytes = new Uint8Array(await blob.arrayBuffer());
            reg("upload", { path, opts, bytes }); db.objetos.set(path, bytes); return { data: { path }, error: null };
          },
          async createSignedUrl(path, ttl, opts) { reg("signed", { path, ttl, opts }); return { data: { signedUrl: `https://st/sign/${path}?token=t` }, error: null }; },
          async createSignedUploadUrl(path) { reg("signedUpload", { path }); return { data: { signedUrl: `https://st/upload/sign/${path}?token=u`, token: "u", path }, error: null }; },
          async download(path) {
            reg("download", { path });
            if (!db.objetos.has(path)) return { data: null, error: Object.assign(new Error("Object not found"), { statusCode: "400" }) };
            return { data: new Blob([db.objetos.get(path)]), error: null };
          },
          async remove(paths) { reg("remove", { paths }); return { data: paths.map((p) => ({ name: p })), error: null }; },
        };
      },
    },
  };
  globalThis.__sb = sb;
  return db;
}
const calls = (db, name) => db.calls.filter((c) => c.name === name);
const sto = (db, op) => db.storage.filter((s) => s.op === op);
const req = (body, headers = { "x-li-secret": "s3cr3t" }) =>
  new Request("http://x/ob-cx-sheet", { method: "POST", headers: { "Content-Type": "application/json", ...headers }, body: JSON.stringify(body) });
const call = async (body, headers) => { const r = await edge.handler(req(body, headers)); return { status: r.status, body: await r.json() }; };
const EXP2 = { action: "export", round_id: ROUND, fase: "revisao2" };
const IMP2 = { action: "import", round_id: ROUND, fase: "revisao2", upload_id: UP };

// exporta pela edge e devolve os bytes que subiram ao Storage
async function exportar(opts) {
  const db = makeDb(opts);
  const r = await call(EXP2);
  eq([r.status, r.body.ok], [200, true], JSON.stringify(r.body));
  return { db, r, bytes: sto(db, "upload")[0].bytes };
}
// windows-1252 a partir de texto (so os caracteres que esta suite usa)
const CP = { "ç": 0xE7, "ã": 0xE3, "õ": 0xF5, "é": 0xE9, "í": 0xED, "ú": 0xFA, "á": 0xE1, "ê": 0xEA, "â": 0xE2, "ó": 0xF3, "à": 0xE0,
             "Ç": 0xC7, "Ã": 0xC3, "É": 0xC9, "—": 0x97, "“": 0x93, "”": 0x94, "‘": 0x91, "’": 0x92, "…": 0x85 };
const cp1252 = (s) => Uint8Array.from([...s].map((ch) => { const c = ch.codePointAt(0); if (c < 128) return c; if (CP[ch] === undefined) throw new Error("cp1252 de teste sem " + ch); return CP[ch]; }));

console.log("ob-cx-sheet (revisao2)");

await t("01 export revisao2: le ob_cx_copy_review_rows (nao a da revisao 1), colunas da revisao + Mensagem 1..N, BOM e CRLF", async () => {
  const { db, r, bytes } = await exportar();
  eq(calls(db, "ob_cx_copy_review_rows").map((c) => c.args), [{ p_round_id: ROUND }]);
  eq(calls(db, "ob_cx_review_rows").length, 0);
  eq([...bytes.slice(0, 3)], [0xEF, 0xBB, 0xBF], "BOM nos bytes (o TextDecoder o engole)");
  const txt = new TextDecoder().decode(bytes);
  // 7.0 de prd-site-empresa-e-ofertas: as 19 colunas da revisao 1 (as seis do site depois de Porte) e as mensagens no fim
  ok(txt.startsWith("#id,Nome,Cargo,Empresa,Indústria,Porte,Setor (pelo site),Potencial cliente (pelo site),Concorrente (pelo site),"
                    + "Bom alvo (pelo site),Países (pelo site),Ofertas que encaixam (pelo site),"
                    + "Oferta,Nota,Justificativa,Idioma,Em outra campanha,Já respondeu,Perfil,"
                    + "Trechos do site (para conferir a mensagem),Mensagem 1,Mensagem 2\r\n"), "cabecalho");
  ok(txt.includes(',"Brasil, Estados Unidos",') && txt.includes(",Sim (confiança baixa),"), "celulas do site na revisao 2");
  eq([r.body.arquivo, r.body.linhas, r.body.fase], ["revisao2-mensagens.csv", 2, "revisao2"]);
  const reg = calls(db, "ob_cx_sheet_file_register")[0].args;
  eq([reg.p_fase, reg.p_kind, reg.p_lista], ["revisao2", "export", "revisao"]);
  ok(/^conexoes\/[0-9a-f-]+\/revisao2-revisao-\d{8}-\d{6}-[0-9a-f]{8}\.csv$/.test(reg.p_path), reg.p_path);
});

await t("02 os toques da rodada decidem as colunas (1 toque = so Mensagem 1; 3 = ate Mensagem 3)", async () => {
  for (const [n, fim] of [[1, "Perfil,Trechos do site (para conferir a mensagem),Mensagem 1\r\n"], [3, "Mensagem 1,Mensagem 2,Mensagem 3\r\n"]]) {
    const { bytes } = await exportar({ toques: n, linhas: [LINHA({ mensagem_3: n === 3 ? "três" : undefined })] });
    const cab = new TextDecoder().decode(bytes).split("\r\n")[0];
    ok((cab + "\r\n").endsWith(fim), `${n} toque(s): ${cab}`);
  }
});

await t("03 revisao2 so tem a lista da revisao: lista fora e recusada antes do banco", async () => {
  const db = makeDb();
  const r = await call({ ...EXP2, lista: "fora" });
  eq([r.status, r.body.motivo], [400, "lista_invalida"]);
  eq(db.calls.length, 0);
});

await t("04 BYTE A BYTE: o que sai na planilha volta ao banco com os MESMOS bytes (acento, aspas, ; , LF, CRLF, espaco no fim)", async () => {
  const { bytes } = await exportar();
  const lida = edge.lerPlanilha(bytes);
  eq([lida.ok, lida.separador, lida.codificacao], [true, ",", "utf-8"]);
  const [l1, l2] = lida.linhas;
  for (const [got, orig] of [[l1.campos.mensagem_1, T1], [l1.campos.mensagem_2, T2], [l2.campos.mensagem_1, T3]]) {
    ok(Buffer.from(got, "utf8").equals(Buffer.from(orig, "utf8")), "bytes iguais: " + JSON.stringify(got).slice(0, 60));
    eq(md5(got), md5(orig), "md5 de ida e de volta");
  }
  eq([l1.id, l2.id], [ID1, ID2]);
});

await t("05 o dono REESCREVE um texto (acento, aspas, quebra) e salva com ';' - o import entrega o texto novo EXATO ao banco", async () => {
  const { bytes } = await exportar();
  const NOVO = "Oi Zu, é a Karime: lembrei de você por causa da \"modernização\"; topa um café?\nAbraço";
  // o "dono" no Excel pt-BR: troca a Mensagem 1 da 1a linha e salva com ";" (UTF-8 com BOM), como o Excel faz
  const lida0 = edge.lerPlanilha(bytes);
  const cab = ["#id", "Nome", "Cargo", "Empresa", "Indústria", "Porte", "Oferta", "Nota", "Justificativa", "Idioma", "Em outra campanha", "Já respondeu", "Perfil", "Mensagem 1", "Mensagem 2"];
  const chaves = ["id", "nome", "cargo", "empresa", "industria", "porte", "oferta", "nota", "justificativa", "idioma", "em_campanha", "ja_respondeu", "perfil", "mensagem_1", "mensagem_2"];
  const q = (v) => (/[";\r\n]/.test(v) || /^\s|\s$/.test(v) ? `"${v.replace(/"/g, '""')}"` : v);
  const linhas = lida0.linhas.map((l, i) => chaves.map((k) => q(k === "id" ? l.id : (i === 0 && k === "mensagem_1" ? NOVO : (l.campos[k] ?? "")))).join(";"));
  const volta = enc("\u{FEFF}" + [cab.join(";"), ...linhas].join("\r\n") + "\r\n");
  const db = makeDb({ arquivo: volta });
  const r = await call(IMP2);
  eq([r.status, r.body.ok, r.body.dry_run, r.body.separador, r.body.codificacao], [200, true, true, ";", "utf-8"]);
  const ap = calls(db, "ob_cx_apply_copy_review")[0].args;
  eq([ap.p_round_id, ap.p_dry_run, ap.p_opcoes.codificacao], [ROUND, true, "utf-8"]);
  eq(ap.p_rows[0].campos.mensagem_1, NOVO, "o texto reescrito, exato");
  eq(md5(ap.p_rows[0].campos.mensagem_1), md5(NOVO));
  eq(ap.p_rows[0].campos.mensagem_2, T2, "o que nao mudou, exato");
  eq(ap.p_rows[1].campos.mensagem_1, T3, "CRLF dentro da celula sobrevive");
  eq(calls(db, "ob_cx_apply_review").length, 0, "a RPC da revisao 1 nao e chamada");
  eq(sto(db, "remove").length, 0, "dry_run nao purga");
});

await t("06 volta em windows-1252 (Excel 'CSV'): os acentos decodificam certo, a codificacao vai ao banco, e a recusa dele chega nomeada", async () => {
  const TXT = "Oi, ação já é “nossa” — topa?";
  const cab = "#id;Nome;Mensagem 1;Mensagem 2";
  const volta = cp1252([cab, `${ID1};Fulano;${TXT};${T2}`].join("\r\n") + "\r\n");
  let db = makeDb({ arquivo: volta });
  let r = await call({ ...IMP2, dry_run: false });
  eq([r.status, r.body.codificacao], [200, "windows-1252"]);
  const ap = calls(db, "ob_cx_apply_copy_review")[0].args;
  eq([ap.p_rows[0].campos.mensagem_1, ap.p_opcoes.codificacao, ap.p_dry_run], [TXT, "windows-1252", false]);
  // review m2 da 6.0: o banco recusa windows-1252 na revisao 2 - e a skill recebe o que fazer, como dado (nao configuracao)
  db = makeDb({ arquivo: volta, rpc: { ob_cx_apply_copy_review: () => ({ error: { code: "22023", message: "codificacao_nao_suportada: a planilha das mensagens voltou em windows-1252" } }) } });
  r = await call(IMP2);
  eq([r.status, r.body.motivo, r.body.natureza, r.body.codificacao], [422, "codificacao_nao_suportada", "dado", "windows-1252"]);
  ok(/UTF-8/.test(r.body.o_que_fazer ?? ""), "diz como salvar");
});

await t("11 review M2 da 6.0: 57014 na RPC da planilha (ida e volta) e planilha_grande_demais_para_o_banco, nao 'chamar de novo'", async () => {
  const lento = () => ({ error: { code: "57014", message: "canceling statement due to statement timeout" } });
  let db = makeDb({ rpc: { ob_cx_copy_review_rows: lento } });
  let r = await call(EXP2);
  eq([r.status, r.body.motivo, r.body.natureza], [500, "planilha_grande_demais_para_o_banco", "configuracao"]);
  eq(sto(db, "upload").length, 0);
  const { bytes } = await exportar();
  db = makeDb({ arquivo: bytes, rpc: { ob_cx_apply_copy_review: lento } });
  r = await call(IMP2);
  eq([r.body.motivo, r.body.natureza], ["planilha_grande_demais_para_o_banco", "configuracao"]);
  // o mesmo 57014 numa RPC que NAO monta planilha continua passageiro
  db = makeDb({ rpc: { ob_cx_sheet_file_register: lento } });
  r = await call(EXP2);
  eq([r.body.motivo, r.body.natureza], ["db_indisponivel", "transitorio"]);
  // e a planilha acima de 60 mil linhas tem nome proprio (nao recusa_do_banco)
  db = makeDb({ arquivo: bytes, rpc: { ob_cx_apply_copy_review: () => ({ error: { code: "22023", message: "planilha_grande_demais: ate 60 mil linhas" } }) } });
  r = await call(IMP2);
  eq([r.status, r.body.motivo], [413, "planilha_grande_demais"]);
});

await t("07 import gravando: aplica pela RPC da revisao 2, registra e purga o cru e as planilhas da fase revisao2", async () => {
  const { bytes } = await exportar();
  const db = makeDb({ arquivo: bytes });
  const r = await call({ ...IMP2, dry_run: false, confirmo_remocao_em_massa: true });
  eq([r.status, r.body.fase_rodada, r.body.avisos], [200, "revisao2", []]);
  eq(calls(db, "ob_cx_apply_copy_review")[0].args.p_opcoes.confirmo_remocao_em_massa, true);
  eq(calls(db, "ob_cx_sheet_files_to_purge").map((c) => [c.args.p_fase, c.args.p_apos_import]), [["revisao2", true]]);
  eq(sto(db, "remove")[0].paths, [UPATH]);
});

await t("08 a recusa do banco chega nomeada (copy_incompleto na ida e na volta); nada de texto no log nem na resposta", async () => {
  const recusa = () => ({ error: { code: "22023", message: "copy_incompleto: ainda faltam 2 pessoa(s)" } });
  let db = makeDb({ rpc: { ob_cx_copy_review_rows: recusa } });
  let r = await call(EXP2);
  eq([r.status, r.body.motivo, r.body.natureza], [409, "copy_incompleto", "dado"]);
  eq(sto(db, "upload").length, 0);
  const { bytes } = await exportar();
  db = makeDb({ arquivo: bytes, rpc: { ob_cx_apply_copy_review: recusa } });
  r = await call(IMP2);
  eq([r.status, r.body.motivo], [409, "copy_incompleto"]);
  ok(!logs.join(" ").includes("Zuleica") && !JSON.stringify(r.body).includes("Zuleica"), "nenhum texto de mensagem em log/resposta");
});

await t("10 revisao 2 sem ninguem com mensagem: ninguem_com_mensagem (nao 'ninguem_passou', que fala de corte); nada sobe", async () => {
  const db = makeDb({ linhas: [] });
  const r = await call(EXP2);
  eq([r.status, r.body.motivo, r.body.natureza], [409, "ninguem_com_mensagem", "dado"]);
  eq(sto(db, "upload").length, 0);
});

await t("12 7.0: na volta da revisao 2 as colunas do site sao so de leitura - mexidas, nao vao ao banco; as mensagens voltam byte a byte", async () => {
  const { bytes } = await exportar();
  // o dono troca "Concorrente" e apaga "Bom alvo" na 1a linha (Google Sheets: sem BOM, LF dentro da celula - a mesma coisa)
  const lida0 = edge.lerPlanilha(bytes);
  const cab = new TextDecoder().decode(bytes).replace(/^\u{FEFF}/u, "").split("\r\n")[0];
  const titulos = edge.parseCsv(cab, ",").linhas[0].cels;
  const chaves = titulos.map((tt) => edge.colunasRevisao2(2).find(([, x]) => x === tt)[0]);
  const orig = edge.parseCsv(new TextDecoder().decode(bytes).replace(/^\u{FEFF}/u, ""), ",").linhas.slice(1, 3);
  const linhas = orig.map((reg, i) => chaves.map((k, j) => edge.celula(i === 0 && k === "concorrente" ? "Não"
    : i === 0 && k === "bom_alvo" ? "" : reg.cels[j])).join(","));
  const db = makeDb({ arquivo: enc([cab, ...linhas].join("\r\n") + "\r\n") });
  const r = await call(IMP2);
  eq([r.status, r.body.ok, r.body.colunas_so_leitura], [200, true, ["porte", "setor_site", "potencial_cliente", "concorrente", "bom_alvo", "paises_site", "ofertas_site", "trechos_site"]]);
  const rows = calls(db, "ob_cx_apply_copy_review")[0].args.p_rows;
  eq(rows.map((x) => Object.keys(x.campos).filter((k) => edge.CHAVES_SITE.has(k)).length), [0, 0], "coluna do site foi ao banco");
  eq([md5(rows[0].campos.mensagem_1), md5(rows[1].campos.mensagem_1)], [md5(T1), md5(T3)], "mensagens byte a byte");
  eq(lida0.linhas[0].campos.mensagem_2, T2);
});

await t("13 review M1 da 7.0: na volta da revisao 2 o PORTE tambem nao vai ao banco (texto de outra epoca nao vira ajuste); as mensagens voltam iguais", async () => {
  const antigo = edge.toCsv(edge.colunasRevisao2(2), [LINHA({ porte: "11-50 funcionários" }), LINHA({ id: ID2, mensagem_1: T3, porte: "" })]);
  const db = makeDb({ arquivo: enc(antigo) });
  const r = await call(IMP2);
  eq([r.status, r.body.ok, r.body.colunas_so_leitura.includes("porte")], [200, true, true]);
  const rows = calls(db, "ob_cx_apply_copy_review")[0].args.p_rows;
  eq(rows.map((x) => "porte" in x.campos), [false, false], "porte foi ao banco");
  eq([md5(rows[0].campos.mensagem_1), md5(rows[1].campos.mensagem_1)], [md5(T1), md5(T3)]);
});

await t("14 8.0: os TRECHOS do site vao na revisao 2 ao lado das mensagens (com a quebra de linha da celula) e voltam so de leitura; a revisao 1 nao os tem", async () => {
  const { bytes } = await exportar();
  const txt = new TextDecoder().decode(bytes);
  const cab = txt.replace(/^\u{FEFF}/u, "").split("\r\n")[0];
  ok(cab.endsWith(",Perfil,Trechos do site (para conferir a mensagem),Mensagem 1,Mensagem 2"), cab);
  // a celula sai com aspas (tem quebra de linha e aspas) e e reconhecida na leitura, sem ir ao p_rows
  const lida = edge.lerPlanilha(bytes);
  eq(lida.ok, true);
  ok(lida.colunas_so_leitura.includes("trechos_site"), "trechos nao reconhecidos como so de leitura");
  eq(lida.linhas.map((l) => "trechos_site" in l.campos), [false, false], "trechos no p_rows");
  eq(lida.colunas_ignoradas, [], "a coluna dos trechos virou coluna desconhecida");
  // mexida pelo dono: nao vai ao banco, nao quebra o import, a mensagem segue byte a byte
  const titulos = edge.parseCsv(cab, ",").linhas[0].cels;
  const chaves = titulos.map((tt) => edge.colunasRevisao2(2).find(([, x]) => x === tt)[0]);
  const orig = edge.parseCsv(txt.replace(/^\u{FEFF}/u, ""), ",").linhas.slice(1, 3);
  const linhas = orig.map((reg, i) => chaves.map((k, j) => edge.celula(i === 0 && k === "trechos_site" ? "apaguei e escrevi outra coisa" : reg.cels[j])).join(","));
  const db = makeDb({ arquivo: enc([cab, ...linhas].join("\r\n") + "\r\n") });
  const r = await call(IMP2);
  eq([r.status, r.body.ok, r.body.colunas_so_leitura.includes("trechos_site")], [200, true, true]);
  const rows = calls(db, "ob_cx_apply_copy_review")[0].args.p_rows;
  eq(rows.map((x) => "trechos_site" in x.campos), [false, false], "trechos foram ao banco");
  eq(md5(rows[0].campos.mensagem_1), md5(T1));
  // a revisao 1 nao tem a coluna, nem na lista de quem saiu
  for (const lista of ["revisao", "fora"]) {
    const db1 = makeDb();
    await call({ ...EXP2, fase: "revisao1", lista });
    ok(!new TextDecoder().decode(sto(db1, "upload")[0].bytes).split("\r\n")[0].includes("Trechos do site"), "revisao 1 com trechos (" + lista + ")");
  }
});

await t("15 8.0: a regra do nome de pessoa no trecho e a MESMA nos dois lados - os casos da suite 055 contra o temPessoa da ob-cx-ai publicada", async () => {
  const ai = readFileSync(join(HERE, "edge-functions", "ob-cx-ai", "index.ts"), "utf8");
  const m1 = ai.match(/^const CARGO_PESSOA = (\/.*\/[a-z]*);$/m);
  const m2 = ai.match(/^export const temPessoa = \(s: unknown\) => typeof s === "string" && CARGO_PESSOA\.test\(s\) && (\/.*\/[a-z]*)\.test\(s\);$/m);
  ok(m1 && m2, "nao achei a regra no index.ts da ob-cx-ai");
  const CARGO = eval(m1[1]), NOME = eval(m2[1]);
  const sql = readFileSync(join(HERE, "055_ob_cx_revisao2_trechos.test.sql"), "utf8");
  const mc = sql.match(/c_casos constant jsonb := '(\[.*\])';/);
  ok(mc, "nao achei c_casos na 055");
  const casos = JSON.parse(mc[1]);
  ok(casos.length >= 20 && casos.some(([, b]) => b) && casos.some(([, b]) => !b), "casos de um lado so");
  const divergem = casos.filter(([txt, esp]) => (CARGO.test(txt) && NOME.test(txt)) !== esp).map(([txt]) => txt);
  eq(divergem, [], "o temPessoa publicado diverge da 055");
  // prova reversa do detector: com a regra do nome trocada por uma que nunca casa, os casos verdadeiros divergem
  ok(casos.filter(([txt, esp]) => (CARGO.test(txt) && /$^/.test(txt)) !== esp).length > 0, "o detector nao pega a regra errada");
});

await t("09 a revisao 1 segue igual: sem colunas de mensagem e pela RPC da 5.0", async () => {
  const db = makeDb();
  const r = await call({ ...EXP2, fase: "revisao1" });
  eq(r.status, 200);
  const cab = new TextDecoder().decode(sto(db, "upload")[0].bytes).split("\r\n")[0];
  ok(cab.endsWith(",Perfil") && !cab.includes("Mensagem"), cab);
  eq(calls(db, "ob_cx_copy_review_rows").length, 0);
});

console.log(`\n${pass} ok, ${fails.length} falhas`);
if (fails.length) process.exit(1);
