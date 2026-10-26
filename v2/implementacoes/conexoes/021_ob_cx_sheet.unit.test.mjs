// =============================================================================
// 021_ob_cx_sheet.unit.test.mjs - suite da edge ob-cx-sheet (tarefa 5.0 de prd-campanha-conexoes)
//
// Mesmo harness da 008/011/020: o PROPRIO edge-functions/ob-cx-sheet/index.ts no Node 24, com o import remoto
// trocado por um stub, um `Deno` global e supabase-js FALSO (RPC + Storage). A regra da volta (carimbo,
// removida, rejeitadas, idempotencia) e provada na suite de banco 018; aqui se prova o ADAPTADOR: falha
// fechada, o formato da ida (BOM, virgula, CRLF, aspas, defesa contra formula), a leitura da volta (`,` ou `;`,
// com e sem BOM, windows-1252, aspas/virgula/quebra de linha no campo, coluna faltando, planilha errada ou
// vazia), o ciclo do Storage (URL assinada de ida e de volta, leitura no servidor, purga so depois de apagar)
// e LGPD. Sem rede.
// 7.0 de prd-site-empresa-e-ofertas (edge v5): o cabecalho de 19 colunas (as seis do site depois de Porte, Motivo a ultima
// da lista de quem saiu) e a volta que NAO manda as colunas do site ao banco (casos 20 e 21); review M1 da 7.0 (edge v6): nem o
// Porte (caso 22).
//
// Rodar:  node 021_ob_cx_sheet.unit.test.mjs          (OB_CX_SHEET_SRC=<arquivo> roda contra um mutante)
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const SRC = process.env.OB_CX_SHEET_SRC ?? join(HERE, "edge-functions", "ob-cx-sheet", "index.ts");

const ENV_PADRAO = { LI_PUSH_SECRET: "s3cr3t", SUPABASE_URL: "https://example.supabase.co", SUPABASE_SERVICE_ROLE_KEY: "k-service" };
let ENV = new Map(Object.entries(ENV_PADRAO));
globalThis.Deno = { env: { get: (k) => ENV.get(k) }, serve: () => {} };

let clientsCriados = 0;
globalThis.__createClient = () => { clientsCriados++; return globalThis.__sb; };
const shimmed = readFileSync(SRC, "utf8").replace(/^import \{ createClient \}.*$/m, "const createClient = globalThis.__createClient;");
if (shimmed.includes("esm.sh")) throw new Error("harness: import remoto nao foi substituido");
const tmp = join(mkdtempSync(join(tmpdir(), "cx-sheet-")), "index.ts");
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

const ROUND = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const UP = "dddddddd-0000-4000-8000-000000000001";
const ID1 = "11111111-0000-4000-8000-000000000001";
const ID2 = "11111111-0000-4000-8000-000000000002";
const SENT = "Sentinela Da Silva";
// 7.0 de prd-site-empresa-e-ofertas: as seis colunas do site (o texto vem pronto do banco - 053), com virgula, ponto e
// virgula, parenteses e acento, como o banco as escreve
const SITE = {
  setor_site: "Seguros (site lido em acao.example, outro domínio)", potencial_cliente: "Sim", concorrente: "Não",
  bom_alvo: "Sim - O setor da empresa é atendido por uma oferta da Luby. Confiança média.", paises_site: "Brasil, Estados Unidos",
  ofertas_site: "Modernização de legado: aderência alta; Agentes de IA: não encaixa",
};
const LINHA = (o = {}) => ({
  id: ID1, nome: SENT, cargo: "Diretor de TI", empresa: "Ação, \"Ltda\"", industria: "Serviços", porte: "11-50 funcionários",
  ...SITE,
  oferta: "Modernização de legado", nota: "88", justificativa: "Diretor de TI da Ação.\nSegunda linha", idioma: "pt-BR",
  em_campanha: null, ja_respondeu: "sim", perfil: "https://www.linkedin.com/in/x", ...o,
});
const enc = (s) => new TextEncoder().encode(s);
const UPATH = `conexoes/${ROUND}/volta-revisao1-x.csv`;

// ── banco + Storage falsos ------------------------------------------------------
function makeDb({ rpc = {}, arquivo = null, upload = null, signed = {}, remove = null } = {}) {
  const db = { calls: [], storage: [], objetos: new Map(), seq: [] };
  if (arquivo !== null) db.objetos.set(UPATH, arquivo);
  const padrao = {
    ob_cx_review_rows: (a) => ({ data: { fase_rodada: "pontuada", linhas: a.p_lista === "revisao" ? [LINHA(), LINHA({ id: ID2, nota: "71", justificativa: "=SOMA(A1)" })] : [{ ...LINHA(), motivo: "Nota 50, abaixo do corte de 70" }] } }),
    ob_cx_sheet_file_register: (a) => ({ data: { id: a.p_kind === "upload" ? UP : "eeeeeeee-0000-4000-8000-000000000009", storage_path: a.p_path } }),
    ob_cx_sheet_file_get: () => ({ data: { id: UP, kind: "upload", fase: "revisao1", storage_path: UPATH, purged_at: null } }),
    ob_cx_sheet_file_done: () => ({ data: 1 }),
    ob_cx_sheet_files_to_purge: (a) => ({ data: a.p_apos_import ? [UPATH, `conexoes/${ROUND}/revisao1-revisao-y.csv`] : [] }),
    ob_cx_apply_review: (a) => ({ data: { dry_run: a.p_dry_run, aprovadas: a.p_rows.length, iguais: 1, removidas: 0, rejeitadas: [{ linha: "9", motivo: "id_desconhecido" }], pendentes: 0, fase_rodada: "revisao1" } }),
  };
  const sb = {
    async rpc(name, args) {
      db.calls.push({ name, args: structuredClone(args) });
      db.seq.push(`rpc:${name}`);
      const f = rpc[name] ?? padrao[name];
      if (!f) throw new Error("rpc inesperada: " + name);
      const r = f(args, db);
      return { data: r.data ?? null, error: r.error ?? null };
    },
    storage: {
      from(bucket) {
        const reg = (op, x) => { db.storage.push({ op, bucket, ...x }); db.seq.push(`sto:${op}`); };
        return {
          async upload(path, blob, opts) {
            reg("upload", { path, opts, bytes: new Uint8Array(await blob.arrayBuffer()) });
            if (upload) return upload;
            db.objetos.set(path, new Uint8Array(await blob.arrayBuffer()));
            return { data: { path }, error: null };
          },
          async createSignedUrl(path, ttl, opts) { reg("signed", { path, ttl, opts }); return signed.down ?? { data: { signedUrl: `https://st/sign/${path}?token=t` }, error: null }; },
          async createSignedUploadUrl(path) { reg("signedUpload", { path }); return signed.up ?? { data: { signedUrl: `https://st/upload/sign/${path}?token=u`, token: "u", path }, error: null }; },
          async download(path) {
            reg("download", { path });
            if (db.objetos.get(path) instanceof Error) return { data: null, error: db.objetos.get(path) };
            if (!db.objetos.has(path)) return { data: null, error: Object.assign(new Error("Object not found"), { statusCode: "400" }) };
            return { data: new Blob([db.objetos.get(path)]), error: null };
          },
          async remove(paths) { reg("remove", { paths }); return remove ?? { data: paths.map((p) => ({ name: p })), error: null }; },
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
const EXP = { action: "export", round_id: ROUND, fase: "revisao1" };
const IMP = { action: "import", round_id: ROUND, fase: "revisao1", upload_id: UP };
// 19 colunas (7.0 de prd-site-empresa-e-ofertas): as seis do site depois de Porte
const CAB_SITE = "Setor (pelo site),Potencial cliente (pelo site),Concorrente (pelo site),Bom alvo (pelo site),Países (pelo site),Ofertas que encaixam (pelo site)";
const CAB = "#id,Nome,Cargo,Empresa,Indústria,Porte," + CAB_SITE + ",Oferta,Nota,Justificativa,Idioma,Em outra campanha,Já respondeu,Perfil";

console.log("ob-cx-sheet");

await t("01 sem header / segredo errado / LI_PUSH_SECRET ausente: recusa ANTES de banco e Storage", async () => {
  const db = makeDb();
  eq((await call(EXP, {})).status, 401);
  eq((await call(EXP, { "x-li-secret": "x" })).body.motivo, "nao_autorizado");
  ENV.delete("LI_PUSH_SECRET");
  const r = await call(EXP);
  eq([r.status, r.body.motivo, r.body.natureza], [500, "secret_ausente", "configuracao"]);
  eq([clientsCriados, db.calls.length, db.storage.length], [0, 0, 0]);
});

await t("02 pedido invalido: acao, round_id, fase desconhecida (revisao2 existe desde a 6.0 - suite 028), lista, dry_run, upload_id", async () => {
  makeDb();
  eq((await call({ ...EXP, action: "baixar" })).body.motivo, "acao_invalida");
  eq((await call({ ...EXP, round_id: "x" })).body.motivo, "round_id_invalido");
  eq((await call({ ...EXP, fase: "revisao3" })).body.motivo, "fase_nao_suportada");
  eq((await call({ ...EXP, lista: "tudo" })).body.motivo, "lista_invalida");
  eq((await call({ ...IMP, dry_run: "sim" })).body.motivo, "dry_run_invalido");
  eq((await call({ ...IMP, upload_id: "x" })).body.motivo, "upload_id_invalido");
  eq(clientsCriados, 0);
});

await t("03 export (revisao): UTF-8 COM BOM, virgula, CRLF, titulos legiveis, aspas e quebra de linha escapadas, formula neutralizada", async () => {
  const db = makeDb();
  const r = await call(EXP);
  eq([r.status, r.body.ok, r.body.linhas, r.body.lista, r.body.arquivo], [200, true, 2, "revisao", "revisao1-quem-passou.csv"]);
  const up = sto(db, "upload")[0];
  eq([up.bytes[0], up.bytes[1], up.bytes[2]], [0xef, 0xbb, 0xbf], "BOM");
  const txt = new TextDecoder("utf-8", { ignoreBOM: true }).decode(up.bytes).slice(1);
  const lin = txt.split("\r\n");
  eq(lin[0], CAB);
  eq(edge.parseCsv(lin[0], ",").linhas[0].cels.length, 19, "19 colunas");
  ok(txt.includes('"Ação, ""Ltda"""'), "virgula e aspas no campo");
  // as celulas do site saem como o banco as escreveu (virgula e ponto e virgula entre aspas)
  ok(txt.includes(',"Brasil, Estados Unidos",') && txt.includes(',Modernização de legado: aderência alta; Agentes de IA: não encaixa,'), "celulas do site");
  ok(txt.includes('"Diretor de TI da Ação.\nSegunda linha"'), "quebra de linha dentro de aspas");
  ok(txt.includes(",'=SOMA(A1),"), "celula que comeca com = sai com apostrofo");
  ok(txt.endsWith("\r\n") && !txt.includes("\r\n\r\n"), "CRLF, sem linha em branco");
  ok(new RegExp(`^conexoes/${ROUND}/revisao1-revisao-\\d{8}-\\d{6}-[0-9a-f]{8}\\.csv$`).test(up.path), up.path);
  eq(up.opts.upsert, false);
  const s = sto(db, "signed")[0];
  eq([s.path, s.ttl, s.opts.download], [up.path, 3600, "revisao1-quem-passou.csv"]);
  // registrado ANTES de subir: nenhum objeto no Storage sem linha que o enxergue para purgar
  ok(db.seq.indexOf("rpc:ob_cx_sheet_file_register") >= 0 && db.seq.indexOf("rpc:ob_cx_sheet_file_register") < db.seq.indexOf("sto:upload"), db.seq.join(" > "));
  eq(calls(db, "ob_cx_sheet_file_register")[0].args.p_path, up.path);
  eq(calls(db, "ob_cx_sheet_file_register")[0].args.p_linhas, 2);
});

await t("04 export (fora): a lista nominal de quem saiu com o Motivo NO FIM - as outras colunas sao as da revisao, e copiar a linha para a revisao funciona (review M4)", async () => {
  const db = makeDb();
  const r = await call({ ...EXP, lista: "fora" });
  eq([r.body.ok, r.body.arquivo], [true, "revisao1-quem-saiu.csv"]);
  const txt = new TextDecoder("utf-8", { ignoreBOM: true }).decode(sto(db, "upload")[0].bytes).slice(1);
  const [cab, linha] = txt.split("\r\n");
  eq(cab, CAB + ",Motivo");
  ok(txt.includes('"Nota 50, abaixo do corte de 70"'));
  // a linha de quem saiu colada na planilha da revisao (sem a ultima celula, o Motivo): as colunas batem
  const fora = edge.parseCsv(linha, ",").linhas[0].cels.slice(0, -1).map((x) => edge.celula(x)).join(",");
  const l = edge.lerPlanilha(enc(CAB + "\r\n" + fora + "\r\n"));
  eq([l.ok, l.linhas[0].id, l.linhas[0].campos.nota, l.linhas[0].campos.cargo], [true, ID1, "88", "Diretor de TI"]);
});

await t("05 export sem ninguem que passou: ninguem_passou com as faixas de nota e o corte (o que mostrar para decidir o recut), nada sobe ao Storage", async () => {
  const db = makeDb({ rpc: { ob_cx_review_rows: () => ({ data: { linhas: [], corte: 70, faixas: { "80_100": 0, "50_79": 0, "0_49": 5 }, por_motivo: { nota_abaixo_do_corte: 5 } } }) } });
  const r = await call(EXP);
  eq([r.status, r.body.motivo, r.body.detalhe.corte, r.body.detalhe.faixas["0_49"]], [409, "ninguem_passou", 70, 5]);
  ok(r.body.o_que_fazer.includes("ob_cx_score_recut"));
  eq(sto(db, "upload").length, 0);
});

await t("06 export com falha no Storage: storage_falhou (transitorio) e o registro fecha como purgado (nao fica arquivo fantasma)", async () => {
  const db = makeDb({ upload: { data: null, error: new Error("boom") } });
  const r = await call(EXP);
  eq([r.status, r.body.motivo, r.body.natureza], [503, "storage_falhou", "transitorio"]);
  const d = calls(db, "ob_cx_sheet_file_done")[0].args;
  eq([d.p_purged, d.p_paths], [true, [calls(db, "ob_cx_sheet_file_register")[0].args.p_path]]);
});

await t("06b registro recusado: o export falha nomeado e NADA sobe ao Storage", async () => {
  const db = makeDb({ rpc: { ob_cx_sheet_file_register: () => ({ error: { code: "22023", message: "arquivo_invalido: x" } }) } });
  const r = await call(EXP);
  eq([r.body.ok, r.body.motivo], [false, "recusa_do_banco"]);
  eq(sto(db, "upload").length, 0);
});

await t("07 export e create-upload apagam antes os arquivos da rodada com mais de 24 h", async () => {
  const db = makeDb({ rpc: { ob_cx_sheet_files_to_purge: (a) => ({ data: a.p_apos_import ? [] : [`conexoes/${ROUND}/velho.csv`] }) } });
  const r = await call(EXP);
  eq(calls(db, "ob_cx_sheet_files_to_purge")[0].args.p_apos_import, false);
  eq(sto(db, "remove")[0].paths, [`conexoes/${ROUND}/velho.csv`]);
  eq(r.body.purga_antigos, { apagados: 1, falhou: 0 });
});

await t("08 create-upload: registra o upload e devolve a URL assinada de PUT (o bucket e privado)", async () => {
  const db = makeDb();
  const r = await call({ action: "create-upload", round_id: ROUND, fase: "revisao1" });
  eq([r.status, r.body.ok, r.body.upload_id, r.body.metodo], [200, true, UP, "PUT"]);
  const reg = calls(db, "ob_cx_sheet_file_register")[0].args;
  eq([reg.p_kind, reg.p_lista], ["upload", null]);
  ok(new RegExp(`^conexoes/${ROUND}/volta-revisao1-`).test(reg.p_path));
  eq(sto(db, "signedUpload")[0].path, reg.p_path);
  ok(r.body.upload_url.startsWith("https://st/upload/sign/"));
});

// ============================ a leitura da volta ============================
await t("09 volta salva com VIRGULA e BOM (Google Sheets / a propria ida): linhas, numero da linha fisica, aspas e quebra no campo", async () => {
  const csv = edge.toCsv(edge.COLUNAS_REVISAO, [LINHA(), LINHA({ id: ID2, justificativa: "=SOMA(A1)" })]);
  const l = edge.lerPlanilha(enc(csv));
  eq([l.ok, l.separador, l.codificacao, l.linhas.length], [true, ",", "utf-8", 2]);
  eq(l.linhas[0].id, ID1);
  eq(l.linhas[0].campos.empresa, 'Ação, "Ltda"');
  eq(l.linhas[0].campos.justificativa, "Diretor de TI da Ação.\nSegunda linha");
  eq([l.linhas[0].linha, l.linhas[1].linha], [2, 4], "a 1a linha tem uma quebra dentro do campo");
  eq(l.linhas[1].campos.justificativa, "'=SOMA(A1)", "o apostrofo volta como veio (o banco o ignora ao comparar)");
});

await t("10 volta salva pelo Excel pt-BR: PONTO E VIRGULA, sem BOM, em windows-1252 - acentos certos", async () => {
  const csv = "#id;Nome;Nota;Justificativa;Indústria\r\n" + `${ID1};José Ação;77;Diretor de TI na Ação;Serviços\r\n`;
  const bytes = Uint8Array.from([...csv].map((ch) => ({ "ú": 0xfa, "é": 0xe9, "ç": 0xe7, "ã": 0xe3 })[ch] ?? ch.charCodeAt(0)));
  const l = edge.lerPlanilha(bytes);
  eq([l.ok, l.separador, l.codificacao], [true, ";", "windows-1252"]);
  eq(l.linhas[0].campos, { nome: "José Ação", nota: "77", justificativa: "Diretor de TI na Ação", industria: "Serviços" });
});

await t("11 volta com LF, linha em branco no meio e no fim, coluna desconhecida e titulo sem acento/caixa diferente", async () => {
  const csv = `\u{FEFF}ID,NOME,industria,Observação\n${ID1},Ana,Serviços,oi\n\n,,,\n${ID2},Bia,TI,\n\n`;
  const l = edge.lerPlanilha(enc(csv));
  eq([l.ok, l.linhas.length, l.linhas[1].linha], [true, 2, 5]);
  eq(l.colunas, ["id", "nome", "industria"]);
  eq(l.colunas_ignoradas, ["observacao"]);
});

await t("12 volta invalida: sem #id, lista de quem saiu, coluna repetida, so cabecalho, aspas sem fechar", async () => {
  eq(edge.lerPlanilha(enc("Nome,Nota\nAna,80\n")).falha.motivo, "coluna_faltando");
  eq(edge.lerPlanilha(enc(`#id,Nome,Motivo\n${ID1},Ana,x\n`)).falha.motivo, "planilha_errada");
  eq(edge.lerPlanilha(enc(`#id,Nota,Nota\n${ID1},1,2\n`)).falha.motivo, "coluna_repetida");
  eq(edge.lerPlanilha(enc(`${CAB}\r\n`)).falha.motivo, "planilha_vazia");
  eq(edge.lerPlanilha(enc(`#id,Nota\n${ID1},"80\n`)).falha.motivo, "csv_invalido");
});

await t("13 ida e volta preservam o texto: acento, aspas, virgula, ponto e virgula e quebra de linha", async () => {
  const linhas = [LINHA({ justificativa: 'Usa "aspas", vírgula; e\r\nquebra' }), LINHA({ id: ID2, nome: "Ângela Ção" })];
  const l = edge.lerPlanilha(enc(edge.toCsv(edge.COLUNAS_REVISAO, linhas)));
  eq(l.linhas[0].campos.justificativa, 'Usa "aspas", vírgula; e\r\nquebra');
  eq(l.linhas[1].campos.nome, "Ângela Ção");
  eq(l.linhas[0].campos.em_campanha, "", "nulo vira celula vazia");
});

// ============================ import ============================
await t("14 import: dry_run e o PADRAO - le no servidor, aplica SIMULANDO, nao marca nem apaga nada", async () => {
  const db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])) });
  const r = await call({ action: "import", round_id: ROUND, fase: "revisao1", upload_id: UP });
  eq([r.status, r.body.ok, r.body.dry_run, r.body.separador, r.body.purga], [200, true, true, ",", null]);
  const ap = calls(db, "ob_cx_apply_review")[0].args;
  eq([ap.p_dry_run, ap.p_fase, ap.p_rows.length, ap.p_rows[0].id, ap.p_rows[0].linha], [true, "revisao1", 1, ID1, 2]);
  eq([calls(db, "ob_cx_sheet_file_done").length, sto(db, "remove").length], [0, 0]);
  eq(sto(db, "download")[0].path, UPATH);
});

await t("15 import gravando: aplica, marca o upload como importado (sem a lista nominal), APAGA o cru e as planilhas da fase, e so entao marca purgado", async () => {
  const db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])) });
  const r = await call({ ...IMP, dry_run: false });
  eq([r.body.ok, r.body.dry_run, r.body.purga], [true, false, { apagados: 2, falhou: 0 }]);
  const done = calls(db, "ob_cx_sheet_file_done");
  eq([done[0].args.p_paths, done[0].args.p_purged, "rejeitadas" in done[0].args.p_result], [[UPATH], false, false]);
  eq(calls(db, "ob_cx_sheet_files_to_purge").at(-1).args.p_apos_import, true);
  eq(sto(db, "remove")[0].paths, [UPATH, `conexoes/${ROUND}/revisao1-revisao-y.csv`]);
  eq([done[1].args.p_purged, done[1].args.p_paths.length], [true, 2]);
  ok(db.storage.findIndex((s) => s.op === "remove") < db.calls.length);
});

await t("15b import repassa a codificacao e a confirmacao de remocao em massa ao banco; tipo errado e recusado", async () => {
  const bytes = Uint8Array.from([...("#id;Nota\r\n" + ID1 + ";77\r\n")].map((ch) => ch.charCodeAt(0)));
  const latin = Uint8Array.from([...bytes, 0xe9]);   // um 'e' agudo em latin-1 no fim: o arquivo nao e UTF-8
  let db = makeDb({ arquivo: latin });
  await call({ ...IMP, confirmo_remocao_em_massa: true });
  eq(calls(db, "ob_cx_apply_review")[0].args.p_opcoes, { codificacao: "windows-1252", confirmo_remocao_em_massa: true });
  db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])) });
  await call(IMP);
  eq(calls(db, "ob_cx_apply_review")[0].args.p_opcoes, { codificacao: "utf-8", confirmo_remocao_em_massa: false });
  eq((await call({ ...IMP, confirmo_remocao_em_massa: "sim" })).body.motivo, "opcoes_invalidas");
});

await t("15c o registro do import que falha NAO e silencioso (aviso) e o arquivo cru sai do Storage do mesmo jeito (review m1)", async () => {
  const db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])),
                      rpc: { ob_cx_sheet_file_done: (a) => (a.p_result ? { error: { code: "PGRST001", message: "x" } } : { data: 1 }),
                             ob_cx_sheet_files_to_purge: () => ({ data: [`conexoes/${ROUND}/revisao1-revisao-y.csv`] }) } });
  const r = await call({ ...IMP, dry_run: false });
  ok(r.body.avisos.includes("registro_do_import_falhou"), JSON.stringify(r.body.avisos));
  ok(sto(db, "remove")[0].paths.includes(UPATH), "o cru nao foi apagado");
});

await t("15d acao purge (o cron): sem round_id, todas as rodadas pela lista do banco, em lotes, e so marca o que o Storage apagou", async () => {
  const muitos = Array.from({ length: 150 }, (_, i) => `conexoes/${ROUND}/x-${i}.csv`);
  let db = makeDb({ rpc: { ob_cx_sheet_files_to_purge_all: () => ({ data: muitos }) } });
  let r = await call({ action: "purge" });
  eq([r.status, r.body.ok, r.body.arquivos, r.body.apagados, sto(db, "remove").length], [200, true, 150, 150, 2]);
  db = makeDb({ rpc: { ob_cx_sheet_files_to_purge_all: () => ({ data: muitos.slice(0, 3) }) }, remove: { data: null, error: new Error("x") } });
  r = await call({ action: "purge" });
  eq([r.status, r.body.ok, r.body.falhou], [503, false, 3]);
  eq(calls(db, "ob_cx_sheet_file_done").length, 0, "marcou purgado sem apagar");
  eq((await call({ action: "purge" }, {})).status, 401, "purge tambem fecha no header");
});

await t("16 purga que falha no Storage: o import vale, a resposta diz falhou e o registro NAO diz purgado", async () => {
  const db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])), remove: { data: null, error: new Error("x") } });
  const r = await call({ ...IMP, dry_run: false });
  eq([r.body.ok, r.body.purga], [true, { apagados: 0, falhou: 2 }]);
  eq(calls(db, "ob_cx_sheet_file_done").filter((c) => c.args.p_purged).length, 0);
});

await t("17 import de arquivo que nao e desta rodada/fase, ja apagado, nao enviado, grande demais ou com Storage fora", async () => {
  makeDb({ rpc: { ob_cx_sheet_file_get: () => ({ data: null }) } });
  eq((await call(IMP)).body.motivo, "arquivo_desconhecido");
  makeDb({ rpc: { ob_cx_sheet_file_get: () => ({ data: { kind: "export", fase: "revisao1", storage_path: UPATH } }) } });
  eq((await call(IMP)).body.motivo, "arquivo_desconhecido");
  makeDb({ rpc: { ob_cx_sheet_file_get: () => ({ data: { kind: "upload", fase: "revisao1", storage_path: UPATH, purged_at: "2026-10-15" } }) } });
  eq((await call(IMP)).status, 410);
  makeDb();
  eq((await call(IMP)).body.motivo, "arquivo_nao_enviado");
  makeDb({ arquivo: new Error("gateway") });
  eq((await call(IMP)).body.motivo, "storage_falhou");
  makeDb({ arquivo: new Uint8Array(5 * 1024 * 1024 + 1) });
  eq((await call(IMP)).body.motivo, "arquivo_grande_demais");
});

await t("18 import: a recusa da RPC chega nomeada (planilha_sem_ninguem, fase_invalida) e nada e purgado", async () => {
  for (const [msg, motivo, st] of [["planilha_sem_ninguem: x", "planilha_sem_ninguem", 422], ["fase_invalida: x", "fase_invalida", 409]]) {
    const db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])), rpc: { ob_cx_apply_review: () => ({ error: { code: "22023", message: msg } }) } });
    const r = await call({ ...IMP, dry_run: false });
    eq([r.status, r.body.motivo], [st, motivo]);
    eq(sto(db, "remove").length, 0);
  }
});

await t("19 LGPD: nenhum conteudo de planilha (nome, justificativa) em log nem na resposta", async () => {
  makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])) });
  const r1 = await call({ ...IMP, dry_run: false });
  makeDb({ rpc: { ob_cx_apply_review: () => ({ error: { code: "XX000", message: SENT } }) }, arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [LINHA()])) });
  const r2 = await call(IMP);
  const r3 = await call(EXP);
  const tudo = JSON.stringify([r1.body, r2.body, r3.body]) + logs.join("\n");
  ok(!tudo.includes("Sentinela") && !tudo.includes("Segunda linha"), "conteudo vazou");
});

// ============================ 7.0 de prd-site-empresa-e-ofertas: as colunas do site ============================
await t("20 os titulos: 19 colunas legiveis (nenhum codigo, nenhum '_'), as seis do site logo depois de Porte, Motivo a ULTIMA da lista de quem saiu", async () => {
  eq(edge.COLUNAS_REVISAO.length, 19);
  const titulos = edge.COLUNAS_REVISAO.map(([, tt]) => tt);
  ok(titulos.every((tt) => !tt.includes("_")), "titulo com codigo: " + titulos.filter((tt) => tt.includes("_")).join(" | "));
  eq(titulos.slice(5, 12), ["Porte", ...CAB_SITE.split(",")]);
  eq(edge.COLUNAS_SITE.map(([k]) => k), ["setor_site", "potencial_cliente", "concorrente", "bom_alvo", "paises_site", "ofertas_site"]);
  eq(edge.COLUNAS_FORA.at(-1), ["motivo", "Motivo"]);
  eq(edge.COLUNAS_FORA.length, 20);
  // a revisao 2 reaproveita as colunas da revisao 1 (as seis tambem aparecem la)
  eq(edge.colunasRevisao2(2).slice(0, 19), edge.COLUNAS_REVISAO);
});

await t("21 a VOLTA: as colunas do site sao so de leitura - mexidas, apagadas ou repetidas, nao vao ao banco, nao quebram o import e a resposta diz quais vieram", async () => {
  // o dono mexe nas seis (troca, apaga, repete uma) e na Nota e na Justificativa
  const csv = edge.toCsv(edge.COLUNAS_REVISAO, [LINHA({ concorrente: "Sim", bom_alvo: "", paises_site: "Japão", nota: "60", justificativa: "Reescrita." })]);
  const [cab, linha] = csv.replace(/^\u{FEFF}/u, "").split("\r\n");
  const repetida = enc(`${cab},Concorrente (pelo site)\r\n${linha},talvez\r\n`);
  for (const bytes of [enc(csv), repetida]) {
    const l = edge.lerPlanilha(bytes);
    eq(l.ok, true, JSON.stringify(l.falha ?? null));
    eq(Object.keys(l.linhas[0].campos).filter((k) => edge.CHAVES_SITE.has(k)), [], "coluna do site foi ao banco");
    // review M1 da 7.0 (edge v6): o Porte tambem nao vai ao banco
    eq([l.linhas[0].campos.nota, l.linhas[0].campos.justificativa, "porte" in l.linhas[0].campos], ["60", "Reescrita.", false]);
    eq(l.colunas_so_leitura, ["porte", "setor_site", "potencial_cliente", "concorrente", "bom_alvo", "paises_site", "ofertas_site"]);
    eq(l.colunas_ignoradas, [], "coluna do site nao e 'desconhecida'");
    ok(!l.colunas.some((k) => edge.CHAVES_SITE.has(k)), "colunas lidas incluem o site");
  }
  // sem as colunas do site (planilha antiga, ou o dono apagou as seis): import normal, lista vazia
  const semSite = edge.lerPlanilha(enc(`#id,Nota\r\n${ID1},77\r\n`));
  eq([semSite.ok, semSite.colunas_so_leitura, semSite.linhas[0].campos], [true, [], { nota: "77" }]);
  // pela edge: o p_rows da RPC sem as chaves do site, e a resposta com colunas_so_leitura
  const db = makeDb({ arquivo: repetida });
  const r = await call(IMP);
  eq([r.status, r.body.ok, r.body.colunas_so_leitura.length], [200, true, 7]);
  const campos = calls(db, "ob_cx_apply_review")[0].args.p_rows[0].campos;
  eq(Object.keys(campos).filter((k) => edge.CHAVES_SITE.has(k)), []);
  eq([campos.nota, campos.justificativa], ["60", "Reescrita."]);
});

await t("22 review M1 da 7.0: o PORTE e so de leitura na volta - o texto mudou (leitura do site refeita, migration de texto, planilha antiga) e nada vai ao banco; as outras colunas de leitura continuam indo", async () => {
  // 8.0 (edge v7): mais os trechos do site da revisao 2 (a revisao 1 nao tem a coluna: a 028 caso 14 prova os dois lados)
  eq([...edge.CHAVES_SO_LEITURA].sort(), [...edge.CHAVES_SITE, "porte", "trechos_site"].sort());
  // a mesma linha com o Porte de antes da 053 (so a faixa) e com o de hoje: o p_rows e IGUAL
  const hoje = LINHA({ porte: "11-50 funcionários (12 pessoas no LinkedIn) - abaixo do mínimo de 200 funcionários (Brasil)" });
  const antes = LINHA({ porte: "11-50 funcionários" });
  const rows = [];
  for (const l of [hoje, antes]) {
    const db = makeDb({ arquivo: enc(edge.toCsv(edge.COLUNAS_REVISAO, [l])) });
    const r = await call(IMP);
    eq([r.status, r.body.ok, r.body.colunas_so_leitura.includes("porte")], [200, true, true]);
    rows.push(calls(db, "ob_cx_apply_review")[0].args.p_rows[0].campos);
  }
  eq(rows[0], rows[1], "o texto do Porte chegou ao banco");
  ok(!("porte" in rows[0]), "porte nos campos");
  // as colunas de leitura de antes (cargo, empresa, industria...) seguem indo: o banco as compara como sempre
  eq([rows[0].cargo, rows[0].industria], ["Diretor de TI", "Serviços"]);
  // planilha sem a coluna Porte: importa igual
  const sem = edge.lerPlanilha(enc(`#id,Nota\r\n${ID1},77\r\n`));
  eq([sem.ok, sem.colunas_so_leitura], [true, []]);
});

console.log(`\n${pass} ok, ${fails.length} falhas`);
if (fails.length) process.exit(1);
