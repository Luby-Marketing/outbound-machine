// ob-cx-sheet — as planilhas da campanha de conexoes (prd-campanha-conexoes): a ida e a volta. Revisao 1 (tarefa 5.0) e
// revisao 2 (tarefa 6.0: a mesma planilha com uma coluna por mensagem - "Mensagem 1", "Mensagem 2"...).
//
// Contrato: POST + header x-li-secret, corpo {action, round_id, fase, ...}
//   export        {round_id, fase:"revisao1"|"revisao2", lista?: "revisao"|"fora"}   (revisao2: so "revisao")
//                 -> {ok, action, url, expira_em, arquivo, linhas, lista, fase_rodada}
//                 'revisao' = quem passou no corte, por nota (RF-15/18); 'fora' = a lista NOMINAL de quem saiu,
//                 com o motivo (RF-15, segunda metade). URL ASSINADA de download, 1 h.
//   create-upload {round_id, fase}  -> {ok, action, upload_id, upload_url, metodo:"PUT", expira_em}
//                 o bucket lead-imports e PRIVADO: a volta precisa de URL de upload assinada (revisao do plano, M9).
//   import        {round_id, fase, upload_id, dry_run?, confirmo_remocao_em_massa?}
//                 -> {ok, action, dry_run, separador, codificacao, colunas_ignoradas, colunas_so_leitura, ...contadores da RPC}
//                 dry_run TRUE por padrao (CX-23). O arquivo e lido NO SERVIDOR (RF-19): nada passa pela conversa.
//                 Gravando: aplica (ob_cx_apply_review; na revisao2, ob_cx_apply_copy_review) e PURGA o arquivo cru e
//                 as planilhas daquela fase.
// verify_jwt=false e FALHA FECHADA no header, antes de qualquer leitura de banco ou de Storage.
//
// O FORMATO (decisao 2 + 5.1 da dona, CX-50): CSV UTF-8 COM BOM, separador VIRGULA, CRLF - a planilha e aberta
// no Google Sheets, que le virgula direto do Drive e tambem baixa com virgula. A volta aceita `,` OU `;`
// (Excel pt-BR), com ou sem BOM, e cai para windows-1252 se o arquivo nao for UTF-8 valido (Excel "CSV").
// Celula que comeca com = + - @ sai com um apostrofo na frente (defesa contra formula); a comparacao da volta
// ignora esse apostrofo. A chave e a coluna opaca `#id` (o uuid do item): linha removida = pessoa removida.
//
// REVISAO 2 - O TEXTO VOLTA BYTE A BYTE (RF-21): a celula de mensagem vai ao banco EXATAMENTE como o arquivo
// decodificado a traz (o parser nao apara, nao troca aspa, nao mexe em quebra de linha dentro das aspas); quem compara,
// valida (a mesma regra de formato do texto da IA) e grava o md5 por texto e ob_cx_apply_copy_review. A ida nunca poe
// apostrofo numa mensagem: o texto que comeca com = + - @ ja e recusado pela regra (comeca_com_simbolo).
// v4 (review da 6.0, com a 025d): a revisao 2 so volta em UTF-8 (windows-1252 = codificacao_nao_suportada, do banco),
// e 57014 numa RPC de planilha e planilha_grande_demais_para_o_banco (configuracao), nao "chamar de novo".
// v5 (tarefa 7.0 de prd-site-empresa-e-ofertas, com a 053): seis colunas do SITE da empresa depois de Porte (RF-19), nas duas
// revisoes e na lista de quem saiu (o Motivo continua a ultima). Sao SO DE LEITURA: na volta, a edge as reconhece pelo titulo
// e NAO as manda ao banco - mudar, apagar ou repetir uma delas nao aplica nada, nao vira "editada" nem pendencia, e nao quebra
// o import (o valor vem de um cache com validade propria, que pode mudar entre a ida e a volta sem ninguem tocar na planilha).
// A resposta do import diz quais vieram (colunas_so_leitura), para a skill avisar que nao valem.
// v6 (review da 7.0, M1): o PORTE tambem e so de leitura na volta. Desde a 053 ele diz o que a nota viu ("... - alcanca o minimo de 200
// funcionarios (Brasil)"): o mercado vem do cache do site e a frase do SQL - comparado, qualquer mudanca dele (leitura vencida ou
// refeita, ajuste de texto numa migration, planilha exportada antes) marcava a linha "editada" para sempre e derrubava a meta de
// "aprovadas sem ajuste" sem ninguem tocar na planilha.
// v7 (tarefa 8.0 de prd-site-empresa-e-ofertas, com a 055): na revisao 2, AO LADO das mensagens (antes de "Mensagem 1"), a coluna
// "Trechos do site (para conferir a mensagem)" - os trechos do site da empresa que a mensagem pode citar, com o endereco da pagina
// e a data da leitura (o portao humano do lastro da copy, herdado do review da 6.0). So de leitura, como as do site: a volta a
// reconhece e nao a manda ao banco (aparece em colunas_so_leitura). A revisao 1 nao a tem.
//
// LGPD: nenhum conteudo de planilha em log nem na resposta - so contadores, motivos e numero de linha.
// A planilha nao e o lugar onde o dado mora: o upload importado e as exportacoes da fase sao apagados do
// Storage depois do import real, e qualquer arquivo da rodada com mais de 24 h e apagado na acao seguinte - e pelo
// cron diario ob_cx_sheet_purge, que chama a acao `purge` (todas as rodadas, inclusive objeto orfao) (review m1).
//   purge         {}                -> {ok, action, apagados, falhou}   (sem round_id: e o que o cron chama)

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

export const ACTOR = "ob-cx-sheet";
export const BUCKET = "lead-imports";
export const URL_TTL_S = 3600;
export const MAX_BYTES = 5 * 1024 * 1024;
export const DB_TIMEOUT_MS = 15_000;
export const FASES = ["revisao1", "revisao2"];

// As seis colunas do site da empresa (RF-19, tarefa 7.0 de prd-site-empresa-e-ofertas): o texto vem pronto do banco
// (ob_cx_review_row_values, 053) - motivo e confianca escritos, celula vazia quando nao da para saber. SO DE LEITURA.
export const COLUNAS_SITE: [string, string][] = [
  ["setor_site", "Setor (pelo site)"], ["potencial_cliente", "Potencial cliente (pelo site)"],
  ["concorrente", "Concorrente (pelo site)"], ["bom_alvo", "Bom alvo (pelo site)"], ["paises_site", "Países (pelo site)"],
  ["ofertas_site", "Ofertas que encaixam (pelo site)"],
];
export const CHAVES_SITE: ReadonlySet<string> = new Set(COLUNAS_SITE.map(([k]) => k));
// v7 (8.0): os trechos do site que a mensagem pode citar - so na revisao 2, ao lado das mensagens.
export const COLUNA_TRECHOS: [string, string] = ["trechos_site", "Trechos do site (para conferir a mensagem)"];
// O que a volta reconhece e NAO manda ao banco: as seis do site e o Porte (v6, review M1 da 7.0) e os trechos (v7) - valores que mudam
// sem o dono.
export const CHAVES_SO_LEITURA: ReadonlySet<string> = new Set([...CHAVES_SITE, "porte", COLUNA_TRECHOS[0]]);
// A ordem e o titulo de cada coluna (a edge e dona dos titulos; o banco usa as chaves). As do site vem depois de Porte:
// sao sobre a empresa, como Industria e Porte.
export const COLUNAS_REVISAO: [string, string][] = [
  ["id", "#id"], ["nome", "Nome"], ["cargo", "Cargo"], ["empresa", "Empresa"], ["industria", "Indústria"],
  ["porte", "Porte"], ...COLUNAS_SITE, ["oferta", "Oferta"], ["nota", "Nota"], ["justificativa", "Justificativa"], ["idioma", "Idioma"],
  ["em_campanha", "Em outra campanha"], ["ja_respondeu", "Já respondeu"], ["perfil", "Perfil"],
];
// Motivo no FIM (depois de Perfil): as colunas de antes sao as MESMAS da revisao, entao copiar uma linha de quem saiu
// para a planilha da revisao funciona (review M4 - no meio, deslocava Nota e Cargo e a linha era recusada).
export const COLUNAS_FORA: [string, string][] = [...COLUNAS_REVISAO, ["motivo", "Motivo"]];
// Revisao 2: as colunas da revisao 1, os trechos do site (v7) e, no fim, uma por mensagem (os toques da rodada: 1 a 3).
export const COLUNAS_MENSAGEM: [string, string][] = [["mensagem_1", "Mensagem 1"], ["mensagem_2", "Mensagem 2"], ["mensagem_3", "Mensagem 3"]];
export const colunasRevisao2 = (toques: number): [string, string][] => [...COLUNAS_REVISAO, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM.slice(0, toques)];

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

type Natureza = "configuracao" | "transitorio" | "provedor" | "dado" | "pedido";
type Regra = { natureza: Natureza; http: number; o_que_fazer: string };

export const FALHAS: Record<string, Regra> = {
  nao_autorizado:       { natureza: "pedido", http: 401, o_que_fazer: "Mandar o header x-li-secret com o LI_PUSH_SECRET do Vault." },
  corpo_invalido:       { natureza: "pedido", http: 400, o_que_fazer: "Mandar JSON {action, round_id, fase}." },
  acao_invalida:        { natureza: "pedido", http: 400, o_que_fazer: "As acoes sao export, create-upload e import." },
  round_id_invalido:    { natureza: "pedido", http: 400, o_que_fazer: "round_id tem de ser o uuid da rodada." },
  fase_nao_suportada:   { natureza: "pedido", http: 400, o_que_fazer: "As fases sao revisao1 e revisao2." },
  lista_invalida:       { natureza: "pedido", http: 400, o_que_fazer: "lista e revisao (quem passou) ou fora (quem saiu); na revisao2 so existe a revisao (a lista de quem saiu sai pela fase revisao1)." },
  dry_run_invalido:     { natureza: "pedido", http: 400, o_que_fazer: "dry_run e true (simular, o padrao) ou false (gravar)." },
  upload_id_invalido:   { natureza: "pedido", http: 400, o_que_fazer: "upload_id e o que o create-upload devolveu." },
  secret_ausente:       { natureza: "configuracao", http: 500, o_que_fazer: "Cadastrar o segredo nomeado em detalhe nos Edge Function Secrets do projeto; vale sem redeploy." },
  rodada_inexistente:   { natureza: "pedido", http: 404, o_que_fazer: "Conferir o round_id (ob_cx_round_status)." },
  arquivo_desconhecido: { natureza: "pedido", http: 404, o_que_fazer: "Esse upload_id nao e um arquivo devolvido desta rodada e fase: pedir um create-upload novo." },
  arquivo_purgado:      { natureza: "dado", http: 410, o_que_fazer: "Esse arquivo ja foi apagado do Storage (importado ou com mais de 24 h): subir de novo com um create-upload." },
  arquivo_nao_enviado:  { natureza: "dado", http: 409, o_que_fazer: "O arquivo ainda nao foi enviado: fazer o PUT na upload_url antes do import." },
  arquivo_grande_demais:{ natureza: "dado", http: 413, o_que_fazer: "A planilha passa de 5 MB: conferir se e o arquivo certo." },
  coluna_faltando:      { natureza: "dado", http: 422, o_que_fazer: "A coluna #id sumiu do arquivo: ela e a chave de cada linha. Exportar de novo e ajustar sem apagar a coluna." },
  coluna_repetida:      { natureza: "dado", http: 422, o_que_fazer: "Duas colunas com o mesmo titulo: deixar uma so." },
  planilha_errada:      { natureza: "dado", http: 422, o_que_fazer: "Este arquivo nao e a planilha da revisao (parece a lista de QUEM SAIU, ou e de outra rodada). Para trazer alguem de volta, copiar a linha para a planilha da revisao - as colunas sao as mesmas, o Motivo fica no fim - ou refazer o corte." },
  remocao_em_massa:     { natureza: "dado", http: 409, o_que_fazer: "O arquivo tira mais da metade das pessoas da revisao. Se e isso mesmo, confirmar com a dona e mandar o import com confirmo_remocao_em_massa: true." },
  opcoes_invalidas:     { natureza: "pedido", http: 400, o_que_fazer: "confirmo_remocao_em_massa e true ou false." },
  planilha_vazia:       { natureza: "dado", http: 422, o_que_fazer: "O arquivo nao tem nenhuma linha alem do cabecalho. Se ninguem serve, a rodada e abortada (decisao da dona)." },
  planilha_sem_ninguem: { natureza: "dado", http: 422, o_que_fazer: "Nenhuma linha e de quem esta na revisao desta rodada: arquivo de outra rodada, ou ninguem serve." },
  ninguem_passou:       { natureza: "dado", http: 409, o_que_fazer: "Ninguem passou no corte por nota (faixas de nota em detalhe): refazer o corte (ob_cx_score_recut, sem pagar a nota de novo) ou ver a lista de quem saiu (lista: fora) com a dona." },
  csv_invalido:         { natureza: "dado", http: 422, o_que_fazer: "O arquivo nao e um CSV legivel (aspas sem fechar): exportar de novo do Google Sheets como CSV." },
  fase_invalida:        { natureza: "dado", http: 409, o_que_fazer: "A planilha da revisao 1 so existe com a rodada pontuada (ou em revisao1); a da revisao 2, com o copy escrito (rodada em copy ou revisao2)." },
  copy_incompleto:      { natureza: "dado", http: 409, o_que_fazer: "Ainda ha gente sem mensagem escrita: chamar a acao copy da ob-cx-ai de novo antes da planilha da revisao 2." },
  ninguem_com_mensagem: { natureza: "dado", http: 409, o_que_fazer: "Ninguem tem mensagem para revisar (todos sairam no copy ou na revisao 2 - motivos em detalhe): ver a lista de quem saiu (fase revisao1, lista fora) com a dona." },
  storage_falhou:       { natureza: "transitorio", http: 503, o_que_fazer: "O Storage nao respondeu ao gravar/ler/assinar o arquivo: chamar de novo." },
  codificacao_nao_suportada: { natureza: "dado", http: 422, o_que_fazer: "A planilha das mensagens voltou em windows-1252 (Excel \"CSV\"), que troca o que nao cabe nele por \"?\". Baixar do Google Sheets (Arquivo > Fazer download > CSV) ou salvar no Excel como \"CSV UTF-8\" e subir de novo." },
  planilha_grande_demais: { natureza: "dado", http: 413, o_que_fazer: "A planilha passa de 60 mil linhas: conferir se e o arquivo certo." },
  planilha_grande_demais_para_o_banco: { natureza: "configuracao", http: 500, o_que_fazer: "O banco passou do tempo limite (statement_timeout) montando ou aplicando a planilha desta rodada - nao passa chamando de novo: e o tamanho da rodada contra a RPC. Levar o caso a quem mantem o motor (rodada e fase em detalhe)." },
  db_indisponivel:      { natureza: "transitorio", http: 503, o_que_fazer: "O banco nao respondeu: chamar de novo em alguns minutos." },
  db_erro:              { natureza: "configuracao", http: 500, o_que_fazer: "O banco recusou com erro de SQL ou do PostgREST: ver o codigo em detalhe e o log da edge." },
  recusa_do_banco:      { natureza: "configuracao", http: 500, o_que_fazer: "Uma RPC da feature recusou a chamada da edge (codigo em detalhe): edge e banco fora de contrato." },
};

export type Falha = { motivo: string; detalhe?: Record<string, unknown> };

function j(o: unknown, status = 200): Response {
  return new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });
}

// ---------------------------------------------------------------- CSV: ida
// Escapes com chaves (\u{...}): a forma de 4 digitos vira o proprio caractere no deploy (memoria do projeto).
export const BOM = "\u{FEFF}";
export function celula(v: unknown): string {
  let s = v === null || v === undefined ? "" : String(v);
  if (/^[=+\-@\t\r]/.test(s)) s = "'" + s;
  return /[",\r\n]/.test(s) || /^\s|\s$/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}
export function toCsv(colunas: [string, string][], linhas: Record<string, unknown>[]): string {
  const out = [colunas.map(([, t]) => celula(t)).join(",")];
  for (const l of linhas) out.push(colunas.map(([k]) => celula(l[k])).join(","));
  return BOM + out.join("\r\n") + "\r\n";
}

// ---------------------------------------------------------------- CSV: volta
// RFC 4180 com separador escolhido; aceita CRLF, LF e CR; aspas dobradas; quebra de linha dentro de aspas.
// Devolve cada registro com o numero da linha FISICA em que comeca (para o usuario achar a linha).
export function parseCsv(texto: string, sep: string): { linhas: { n: number; cels: string[] }[]; ok: boolean } {
  const linhas: { n: number; cels: string[] }[] = [];
  let cels: string[] = [];
  let cel = "";
  let aspas = false;
  let linhaFisica = 1;
  let inicio = 1;
  let i = 0;
  const fecha = () => { cels.push(cel); linhas.push({ n: inicio, cels }); cels = []; cel = ""; };
  while (i < texto.length) {
    const ch = texto[i];
    if (aspas) {
      if (ch === '"') {
        if (texto[i + 1] === '"') { cel += '"'; i += 2; continue; }
        aspas = false; i++; continue;
      }
      if (ch === "\n") linhaFisica++;
      cel += ch; i++; continue;
    }
    if (ch === '"' && cel === "") { aspas = true; i++; continue; }
    if (ch === sep) { cels.push(cel); cel = ""; i++; continue; }
    if (ch === "\r" || ch === "\n") {
      fecha();
      i += ch === "\r" && texto[i + 1] === "\n" ? 2 : 1;
      linhaFisica++;
      inicio = linhaFisica;
      continue;
    }
    cel += ch; i++;
  }
  if (aspas) return { linhas, ok: false };
  if (cel !== "" || cels.length > 0) fecha();
  return { linhas, ok: true };
}

export function decodificar(bytes: Uint8Array): { texto: string; codificacao: string } {
  try {
    return { texto: new TextDecoder("utf-8", { fatal: true }).decode(bytes), codificacao: "utf-8" };
  } catch {
    return { texto: new TextDecoder("windows-1252").decode(bytes), codificacao: "windows-1252" };
  }
}

const semAcento = (s: string) => s.normalize("NFD").replace(/[\u{0300}-\u{036f}]/gu, "");
export const tituloNorm = (t: string) => semAcento(t.replace(/^\u{FEFF}/u, "")).trim().toLowerCase().replace(/\s+/g, " ");
const TITULO_PARA_CHAVE = new Map<string, string>(
  [...[...COLUNAS_FORA, COLUNA_TRECHOS, ...COLUNAS_MENSAGEM].map(([k, t]) => [tituloNorm(t), k] as [string, string]), ["id", "id"]],
);

export type Lida = {
  ok: true; separador: string; codificacao: string; colunas: string[]; colunas_ignoradas: string[]; colunas_so_leitura: string[];
  linhas: { linha: number; id: string; campos: Record<string, string> }[];
} | { ok: false; falha: Falha };

// O arquivo inteiro -> linhas para a RPC. Separador decidido pelo CABECALHO: o que mostra a coluna #id.
export function lerPlanilha(bytes: Uint8Array): Lida {
  const { texto: bruto, codificacao } = decodificar(bytes);
  const texto = bruto.replace(/^\u{FEFF}/u, "");
  let escolhido: { sep: string; r: ReturnType<typeof parseCsv> } | null = null;
  for (const sep of [",", ";"]) {
    const r = parseCsv(texto, sep);
    const cab = (r.linhas[0]?.cels ?? []).map(tituloNorm);
    if (cab.includes("#id") || cab.includes("id")) {
      if (!escolhido || cab.length > (escolhido.r.linhas[0]?.cels.length ?? 0)) escolhido = { sep, r };
    }
  }
  if (!escolhido) return { ok: false, falha: { motivo: "coluna_faltando", detalhe: { coluna: "#id" } } };
  if (!escolhido.r.ok) return { ok: false, falha: { motivo: "csv_invalido" } };

  const cab = escolhido.r.linhas[0].cels.map(tituloNorm);
  // As colunas do site, o Porte e os trechos (v7) sao reconhecidos e deixados de fora: nunca chegam ao banco (nem repetidos, nem
  // mexidos).
  const reconhecidas = cab.map((t) => TITULO_PARA_CHAVE.get(t) ?? null);
  const soLeitura = [...new Set(reconhecidas.filter((k): k is string => k !== null && CHAVES_SO_LEITURA.has(k)))];
  const chaves: (string | null)[] = reconhecidas.map((k) => (k !== null && CHAVES_SO_LEITURA.has(k) ? null : k));
  const vistas = chaves.filter((k): k is string => k !== null);
  const repetida = vistas.find((k, i) => vistas.indexOf(k) !== i);
  if (repetida) return { ok: false, falha: { motivo: "coluna_repetida", detalhe: { coluna: repetida } } };
  if (vistas.includes("motivo")) return { ok: false, falha: { motivo: "planilha_errada" } };
  const ignoradas = cab.filter((_, i) => reconhecidas[i] === null && cab[i] !== "");

  const linhas = [];
  for (const reg of escolhido.r.linhas.slice(1)) {
    if (reg.cels.every((c) => c.trim() === "")) continue;
    const campos: Record<string, string> = {};
    let id = "";
    reg.cels.forEach((v, i) => {
      const k = chaves[i];
      if (k === null || k === undefined) return;
      if (k === "id") id = v.trim(); else campos[k] = v;
    });
    linhas.push({ linha: reg.n, id, campos });
  }
  if (linhas.length === 0) return { ok: false, falha: { motivo: "planilha_vazia" } };
  return { ok: true, separador: escolhido.sep, codificacao, colunas: vistas, colunas_ignoradas: ignoradas, colunas_so_leitura: soLeitura, linhas };
}

// ---------------------------------------------------------------- banco e Storage
export function rpcFailure(error: { code?: string; message?: string } | null | undefined): Falha {
  const code = String(error?.code ?? "");
  const msg = String(error?.message ?? "");
  const m = /^([a-z0-9_]+):/.exec(msg);
  if (code === "22023" && m) return { motivo: m[1] in FALHAS ? m[1] : "recusa_do_banco", detalhe: { codigo: m[1] } };
  if (/^PGRST00[0-3]$/.test(code)) return { motivo: "db_indisponivel", detalhe: { codigo: code } };
  if (/^PGRST/.test(code)) return { motivo: "db_erro", detalhe: { codigo: code } };
  if (/^[0-9A-Z]{5}$/.test(code) && !["57014", "55P03", "40001", "40P01", "53300", "57P01", "08000", "08003", "08006"].includes(code)) {
    return { motivo: "db_erro", detalhe: { sqlstate: code } };
  }
  return { motivo: "db_indisponivel", detalhe: { codigo: code || null } };
}

// Review M2 da 6.0: 57014 (statement_timeout) numa RPC que monta ou aplica a PLANILHA nao passa com o tempo - e o tamanho
// da rodada. Chamado de "transitorio", a skill chamaria de novo para sempre.
export function falhaDePlanilha(f: Falha): Falha {
  return f.motivo === "db_indisponivel" && f.detalhe?.codigo === "57014"
    ? { motivo: "planilha_grande_demais_para_o_banco", detalhe: { codigo: "57014" } }
    : f;
}

type Ctx = {
  // deno-lint-ignore no-explicit-any
  sb: any;
  now: () => number;
  t0: number;
};

async function rpc(c: Ctx, nome: string, args: Record<string, unknown>): Promise<{ data: unknown; falha: Falha | null }> {
  const { data, error } = await c.sb.rpc(nome, args);
  return error ? { data: null, falha: rpcFailure(error) } : { data: data ?? null, falha: null };
}

function falhar(action: string | null, roundId: string | null, f: Falha, extra: Record<string, unknown> = {}): Response {
  const regra = FALHAS[f.motivo] ?? FALHAS.db_erro;
  console.warn("ob-cx-sheet: falhou", JSON.stringify({ action, round_id: roundId, motivo: f.motivo, natureza: regra.natureza, detalhe: f.detalhe ?? null }));
  return j({ ok: false, action, round_id: roundId, motivo: f.motivo, natureza: regra.natureza, o_que_fazer: regra.o_que_fazer, detalhe: f.detalhe ?? null, ...extra }, regra.http);
}

const carimbo = (ms: number) => new Date(ms).toISOString().replace(/[-:]/g, "").replace("T", "-").slice(0, 15);
const sufixo = () => crypto.randomUUID().slice(0, 8);

// Apaga do Storage e SO DEPOIS marca purgado - o registro nunca diz "apagado" sem ter apagado.
async function purgar(c: Ctx, paths: string[]): Promise<{ apagados: number; falhou: number }> {
  if (paths.length === 0) return { apagados: 0, falhou: 0 };
  const { data, error } = await c.sb.storage.from(BUCKET).remove(paths);
  if (error) {
    console.warn("ob-cx-sheet: purga falhou", JSON.stringify({ arquivos: paths.length, erro: String(error?.message ?? "erro").slice(0, 120) }));
    return { apagados: 0, falhou: paths.length };
  }
  // remove() devolve os objetos que existiam e foram apagados; caminho ausente do retorno ja nao existia.
  const marcar = await rpc(c, "ob_cx_sheet_file_done", { p_paths: paths, p_result: null, p_purged: true });
  if (marcar.falha) return { apagados: Array.isArray(data) ? data.length : 0, falhou: paths.length };
  return { apagados: Array.isArray(data) ? data.length : 0, falhou: 0 };
}

async function purgarAntigos(c: Ctx, roundId: string, fase: string) {
  const r = await rpc(c, "ob_cx_sheet_files_to_purge", { p_round_id: roundId, p_fase: fase, p_apos_import: false });
  return r.falha ? { apagados: 0, falhou: 0, erro: r.falha.motivo } : purgar(c, (r.data as string[]) ?? []);
}

// ---------------------------------------------------------------- export
async function acaoExport(c: Ctx, roundId: string, fase: string, lista: string): Promise<Response> {
  const r = fase === "revisao2"
    ? await rpc(c, "ob_cx_copy_review_rows", { p_round_id: roundId })
    : await rpc(c, "ob_cx_review_rows", { p_round_id: roundId, p_fase: fase, p_lista: lista });
  if (r.falha) return falhar("export", roundId, falhaDePlanilha(r.falha));
  const d = r.data as Record<string, unknown>;
  const linhas = (d.linhas ?? []) as Record<string, unknown>[];
  if (fase === "revisao2" && linhas.length === 0) {
    return falhar("export", roundId, { motivo: "ninguem_com_mensagem", detalhe: { fora_por_motivo: d.por_motivo ?? null } });
  }
  if (lista === "revisao" && linhas.length === 0) {
    return falhar("export", roundId, { motivo: "ninguem_passou", detalhe: { corte: d.corte ?? null, faixas: d.faixas ?? null, fora_por_motivo: d.por_motivo ?? null } });
  }

  const purga = await purgarAntigos(c, roundId, fase);
  const csv = toCsv(fase === "revisao2" ? colunasRevisao2(Number(d.toques)) : lista === "revisao" ? COLUNAS_REVISAO : COLUNAS_FORA, linhas);
  const path = `conexoes/${roundId}/${fase}-${lista}-${carimbo(c.now())}-${sufixo()}.csv`;
  // registra ANTES de subir: nenhum objeto no Storage sem linha que o enxergue para purgar.
  const reg = await rpc(c, "ob_cx_sheet_file_register", {
    p_round_id: roundId, p_fase: fase, p_kind: "export", p_lista: lista, p_path: path, p_linhas: linhas.length, p_actor: ACTOR,
  });
  if (reg.falha) return falhar("export", roundId, reg.falha);
  const up = await c.sb.storage.from(BUCKET).upload(path, new Blob([csv], { type: "text/csv; charset=utf-8" }), {
    contentType: "text/csv; charset=utf-8", upsert: false,
  });
  if (up.error) {
    // o upload pode ter subido mesmo com erro (timeout do cliente): apaga e SO ENTAO marca - nunca "purgado" sem apagar
    // (review m1). Se nem isso der, o registro fica aberto e a purga (acao seguinte ou o cron) o leva.
    const rm = await purgar(c, [path]);
    return falhar("export", roundId, { motivo: "storage_falhou", detalhe: { passo: "upload", registro_fechado: rm.falhou === 0 } });
  }
  const nome = fase === "revisao2" ? "revisao2-mensagens.csv" : `${fase}-${lista === "revisao" ? "quem-passou" : "quem-saiu"}.csv`;
  const s = await c.sb.storage.from(BUCKET).createSignedUrl(path, URL_TTL_S, { download: nome });
  if (s.error || !s.data?.signedUrl) return falhar("export", roundId, { motivo: "storage_falhou", detalhe: { passo: "assinar" } });
  return j({
    ok: true, action: "export", round_id: roundId, fase, lista, fase_rodada: d.fase_rodada, linhas: linhas.length,
    arquivo: nome, url: s.data.signedUrl, expira_em: new Date(c.now() + URL_TTL_S * 1000).toISOString(),
    formato: { codificacao: "utf-8 com BOM", separador: ",", fim_de_linha: "CRLF" }, purga_antigos: purga,
  });
}

// ---------------------------------------------------------------- create-upload
async function acaoCreateUpload(c: Ctx, roundId: string, fase: string): Promise<Response> {
  const purga = await purgarAntigos(c, roundId, fase);
  const path = `conexoes/${roundId}/volta-${fase}-${carimbo(c.now())}-${sufixo()}.csv`;
  const reg = await rpc(c, "ob_cx_sheet_file_register", {
    p_round_id: roundId, p_fase: fase, p_kind: "upload", p_lista: null, p_path: path, p_linhas: null, p_actor: ACTOR,
  });
  if (reg.falha) return falhar("create-upload", roundId, reg.falha);
  const s = await c.sb.storage.from(BUCKET).createSignedUploadUrl(path);
  if (s.error || !s.data?.signedUrl) return falhar("create-upload", roundId, { motivo: "storage_falhou", detalhe: { passo: "assinar_upload" } });
  return j({
    ok: true, action: "create-upload", round_id: roundId, fase, upload_id: (reg.data as Record<string, unknown>).id,
    upload_url: s.data.signedUrl, metodo: "PUT", content_type: "text/csv",
    // a URL de upload assinada do Supabase vale 2 h
    expira_em: new Date(c.now() + 2 * 3600 * 1000).toISOString(), purga_antigos: purga,
  });
}

// ---------------------------------------------------------------- import
async function acaoImport(c: Ctx, roundId: string, fase: string, uploadId: string, dryRun: boolean, confirmo: boolean): Promise<Response> {
  const g = await rpc(c, "ob_cx_sheet_file_get", { p_round_id: roundId, p_id: uploadId });
  if (g.falha) return falhar("import", roundId, g.falha);
  const f = g.data as Record<string, unknown> | null;
  if (!f || f.kind !== "upload" || f.fase !== fase) return falhar("import", roundId, { motivo: "arquivo_desconhecido" });
  if (f.purged_at) return falhar("import", roundId, { motivo: "arquivo_purgado" });
  const path = String(f.storage_path);

  const dl = await c.sb.storage.from(BUCKET).download(path);
  if (dl.error || !dl.data) {
    // Objeto que nunca recebeu o PUT: o Storage responde 400/404 "Object not found".
    const e = dl.error as { statusCode?: string | number; status?: number; message?: string } | null;
    const st = Number(e?.statusCode ?? e?.status ?? 0);
    return falhar("import", roundId, st === 404 || st === 400 || /not.?found/i.test(String(e?.message ?? ""))
      ? { motivo: "arquivo_nao_enviado" }
      : { motivo: "storage_falhou", detalhe: { passo: "download" } });
  }
  const blob = dl.data as Blob;
  if (blob.size > MAX_BYTES) return falhar("import", roundId, { motivo: "arquivo_grande_demais", detalhe: { bytes: blob.size } });
  const lida = lerPlanilha(new Uint8Array(await blob.arrayBuffer()));
  if (!lida.ok) return falhar("import", roundId, lida.falha);

  // a codificacao vai ao banco: na revisao 1, em windows-1252 o esperado passa pela mesma perda antes de comparar (review
  // m4 da 5.0); na revisao 2 o banco RECUSA windows-1252 (codificacao_nao_suportada, review m2 da 6.0) - o "?" que o Excel
  // poe no lugar do que o dono digitou nao se distingue do texto
  const opcoes = { codificacao: lida.codificacao, confirmo_remocao_em_massa: confirmo };
  const ap = fase === "revisao2"
    ? await rpc(c, "ob_cx_apply_copy_review", { p_round_id: roundId, p_rows: lida.linhas, p_opcoes: opcoes, p_actor: ACTOR, p_dry_run: dryRun })
    : await rpc(c, "ob_cx_apply_review", { p_round_id: roundId, p_fase: fase, p_rows: lida.linhas, p_opcoes: opcoes, p_actor: ACTOR, p_dry_run: dryRun });
  if (ap.falha) return falhar("import", roundId, falhaDePlanilha(ap.falha), { separador: lida.separador, codificacao: lida.codificacao });
  const res = ap.data as Record<string, unknown>;

  let purga: Record<string, unknown> | null = null;
  const avisos: string[] = [];
  if (!dryRun) {
    const resumo = { ...res };
    delete resumo.rejeitadas;
    // o registro do import nao pode falhar em silencio: sem ele o cru nao entra na purga desta chamada (review m1)
    const dn = await rpc(c, "ob_cx_sheet_file_done", { p_paths: [path], p_result: resumo, p_purged: false });
    if (dn.falha || Number(dn.data) !== 1) avisos.push("registro_do_import_falhou");
    const lst = await rpc(c, "ob_cx_sheet_files_to_purge", { p_round_id: roundId, p_fase: fase, p_apos_import: true });
    const alvo = (lst.data as string[]) ?? [];
    if (!lst.falha && !alvo.includes(path)) alvo.push(path);   // o cru SEMPRE sai, com ou sem o registro
    purga = lst.falha ? { apagados: 0, falhou: null, erro: lst.falha.motivo } : await purgar(c, alvo);
    if (lst.falha || Number(purga.falhou) > 0) avisos.push("purga_incompleta");
  }
  return j({
    ok: true, action: "import", round_id: roundId, ...res, dry_run: dryRun,
    separador: lida.separador, codificacao: lida.codificacao, colunas: lida.colunas, colunas_ignoradas: lida.colunas_ignoradas,
    colunas_so_leitura: lida.colunas_so_leitura, purga, avisos, ms: c.now() - c.t0,
  });
}

// ---------------------------------------------------------------- purge (o cron)
async function acaoPurge(c: Ctx): Promise<Response> {
  const lst = await rpc(c, "ob_cx_sheet_files_to_purge_all", {});
  if (lst.falha) return falhar("purge", null, lst.falha);
  const paths = (lst.data as string[]) ?? [];
  let apagados = 0;
  let falhou = 0;
  for (let i = 0; i < paths.length; i += 100) {
    const r = await purgar(c, paths.slice(i, i + 100));
    apagados += r.apagados;
    falhou += r.falhou;
  }
  return j({ ok: falhou === 0, action: "purge", arquivos: paths.length, apagados, falhou, ms: c.now() - c.t0 }, falhou === 0 ? 200 : 503);
}

// ---------------------------------------------------------------- entrada
export async function handler(req: Request, now: () => number = Date.now): Promise<Response> {
  if (req.method !== "POST") return j({ ok: false, motivo: "metodo_invalido" }, 405);
  const t0 = now();

  // Falha fechada: nada de banco nem de Storage antes do header.
  const secret = Deno.env.get("LI_PUSH_SECRET");
  if (!secret) return falhar(null, null, { motivo: "secret_ausente", detalhe: { segredo: "LI_PUSH_SECRET" } });
  if (req.headers.get("x-li-secret") !== secret) return falhar(null, null, { motivo: "nao_autorizado" });

  const body = await req.json().catch(() => null);
  if (!body || typeof body !== "object" || Array.isArray(body)) return falhar(null, null, { motivo: "corpo_invalido" });
  const action = String(body.action ?? "");
  if (!["export", "create-upload", "import", "purge"].includes(action)) {
    return falhar(null, null, { motivo: "acao_invalida", detalhe: { acoes: ["export", "create-upload", "import", "purge"] } });
  }
  if (action === "purge") {
    const sbu = Deno.env.get("SUPABASE_URL");
    const sbk = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!sbu || !sbk) return falhar(action, null, { motivo: "secret_ausente", detalhe: { segredo: !sbu ? "SUPABASE_URL" : "SUPABASE_SERVICE_ROLE_KEY" } });
    return acaoPurge({ sb: createClient(sbu, sbk), now, t0 });
  }
  const roundId = typeof body.round_id === "string" ? body.round_id : "";
  if (!UUID_RE.test(roundId)) return falhar(action, null, { motivo: "round_id_invalido" });
  const fase = String(body.fase ?? "");
  if (!FASES.includes(fase)) return falhar(action, roundId, { motivo: "fase_nao_suportada", detalhe: { fases: FASES } });
  const lista = body.lista === undefined || body.lista === null ? "revisao" : String(body.lista);
  if (action === "export" && !(fase === "revisao2" ? ["revisao"] : ["revisao", "fora"]).includes(lista)) return falhar(action, roundId, { motivo: "lista_invalida" });
  if (body.dry_run !== undefined && typeof body.dry_run !== "boolean") return falhar(action, roundId, { motivo: "dry_run_invalido" });
  const uploadId = typeof body.upload_id === "string" ? body.upload_id : "";
  if (body.confirmo_remocao_em_massa !== undefined && typeof body.confirmo_remocao_em_massa !== "boolean") {
    return falhar(action, roundId, { motivo: "opcoes_invalidas" });
  }
  if (action === "import" && !UUID_RE.test(uploadId)) return falhar(action, roundId, { motivo: "upload_id_invalido" });

  const sbUrl = Deno.env.get("SUPABASE_URL");
  const sbKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  for (const [nome, v] of [["SUPABASE_URL", sbUrl], ["SUPABASE_SERVICE_ROLE_KEY", sbKey]]) {
    if (!v) return falhar(action, roundId, { motivo: "secret_ausente", detalhe: { segredo: nome } });
  }
  const sb = createClient(sbUrl!, sbKey!, {
    global: {
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const limite = AbortSignal.timeout(DB_TIMEOUT_MS);
        return fetch(input, { ...init, signal: init?.signal ? AbortSignal.any([init.signal, limite]) : limite });
      },
    },
  });
  const c: Ctx = { sb, now, t0 };
  if (action === "export") return acaoExport(c, roundId, fase, lista);
  if (action === "create-upload") return acaoCreateUpload(c, roundId, fase);
  return acaoImport(c, roundId, fase, uploadId, body.dry_run !== false, body.confirmo_remocao_em_massa === true);
}

Deno.serve((req) => handler(req));
