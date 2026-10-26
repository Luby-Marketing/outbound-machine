// =============================================================================
// 036_ob_cx_skill.unit.test.mjs - Tarefa 8.0 (prd-campanha-conexoes): o TEXTO da skill `campanha-conexoes`,
// do comando `/gerar-campanha-conexoes` e dos acertos na base do plugin.
// Molde: engajamento/034_skill_passos_engajamento.unit.test.mjs.
//
// O QUE ISTO TESTA, JA QUE SKILL NAO E CODIGO
// A skill e um texto que outro modelo segue, e o dano que ela pode causar aqui e mandar mensagem no nome de
// uma pessoa real, que NAO VOLTA. As invariantes conferidas sao as que, se quebrarem, produzem esse dano:
//   - etapa fora de ordem, parada obrigatoria sem "sim", ou a ativacao oferecida sem os TRES numeros;
//   - numero de cor numa tela de consentimento (custo, tempo, limite) - tem de vir da leitura;
//   - instrucao para colar a planilha no chat;
//   - comando e skill com o mesmo nome (sombreiam - achado da /cold-call), caminho relativo entre skills;
//   - a receita citando RPC, campo, motivo ou natureza que o banco ou a edge NAO tem - conferido contra os
//     arquivos de producao (as SQL da pasta e o index.ts de cada edge), nos dois sentidos quando e lista;
//   - os blocos SQL da receita e a lista de assinaturas sendo os mesmos da suite de banco 035 (o elo 51/52);
//   - jargao vazando para a fala, e promessa de desfazer;
//   - doc que ainda afirma o que o banco desmente ("so contas us", "bloqueia = 0" sozinho).
//
// 26/10/2026 (tarefa 8.0 de prd-site-empresa-e-ofertas, plugin 0.7.1): a skill passa a ler o site da empresa no mesmo "sim" dos
// perfis. Casos novos 24-29: o "sim" sempre pedido e o start sempre chamado (nunca "pule para a triagem"), o kick depois do start,
// religar/desistir da leitura parada, a linha do site no quadro de custo (estimativa x custo maximo), a triagem com o concorrente,
// (review da 8.0, 26/10: o 26 deixou de exigir "o teto cobre a IA" - a dona decidiu sem teto para a IA, CX-49 - e passou a exigir o
// contrario; 30 o concorrente nas saidas do teto e o padrao sugerido; 31 devolver a vez e acordar a fila a cada volta; 32 o
// SITE-PAROU generico e o teto sugerido do SITE-TETO; 33 "triagem" fora do nome da etapa, do bloco e do comando)
// as colunas do site e o Porte so de leitura, os trechos do site ao lado da mensagem, os campos do formato 2 na conversa e a
// ressalva da entrega. O jargao do site (provedor, crawl, Markdown) entrou no detector do caso 17.
// Mutantes (036_ob_cx_skill.mutantes.mjs): o texto mutado vai por um arquivo temporario em OB036_<ARQUIVO> - nenhum arquivo do
// repositorio e reescrito (o contrato-motor.md e de outra frente).
//
// Rodar:  node 036_ob_cx_skill.unit.test.mjs
// =============================================================================
import { readFileSync, existsSync, readdirSync } from "node:fs";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, "..", "..", "..");
const PLUGIN = join(ROOT, "plugins", "outbound-campaigns");
const SKILLDIR = join(PLUGIN, "skills", "campanha-conexoes");
const BASEREF = join(PLUGIN, "skills", "motor-outbound-base", "references");

// fim de linha normalizado NA LEITURA (o checkout no Windows reconverte para CRLF)
const lf = (s) => s.replace(/\r\n?/g, "\n");
const read = (p) => lf(readFileSync(p, "utf8"));
// o mutante troca o CONTEUDO por um arquivo temporario (OB036_SKILL, OB036_REC...), nunca o arquivo do repositorio
const src = (nome, p) => read(process.env["OB036_" + nome] || p);

const SKILL = src("SKILL", join(SKILLDIR, "SKILL.md"));
const REC = src("REC", join(SKILLDIR, "references", "receitas-conexoes.md"));
const MSG = src("MSG", join(SKILLDIR, "references", "mensagens-conexoes.md"));
const CMD = src("CMD", join(PLUGIN, "commands", "gerar-campanha-conexoes.md"));
const PJSON = JSON.parse(read(join(PLUGIN, ".claude-plugin", "plugin.json")));
const MKT = JSON.parse(read(join(ROOT, ".claude-plugin", "marketplace.json")));
const PREADME = src("PREADME", join(PLUGIN, "README.md"));
const BASE = read(join(PLUGIN, "skills", "motor-outbound-base", "SKILL.md"));
const CONTRATO = src("CONTRATO", join(BASEREF, "contrato-motor.md"));
const SQLREC = src("SQLREC", join(BASEREF, "sql-receitas.md"));
const UX = read(join(BASEREF, "como-falar-com-usuario.md"));
const COPYGUIA = read(join(BASEREF, "copy-guia.md"));
const CRIAR = read(join(PLUGIN, "skills", "criar-campanha-outbound", "SKILL.md"));
const SUITE035 = read(join(HERE, "035_ob_cx_receitas.test.sql"));
const EDGES = Object.fromEntries(["ob-cx-list", "ob-cx-enrich", "ob-cx-ai", "ob-cx-sheet"].map(
  (e) => [e, read(join(HERE, "edge-functions", e, "index.ts"))]));
const TASK08 = read(join(HERE, "tasks", "prd-site-empresa-e-ofertas", "08_task.md"));
const SQLS = readdirSync(HERE).filter((f) => /^0\d\d[a-e]?_.*\.sql$/.test(f) && !f.includes(".test."))
  .map((f) => read(join(HERE, f))).join("\n");
const CORPUS = SQLS + "\n" + Object.values(EDGES).join("\n");
const INDEX = read(join(ROOT, "v2", "implementacoes", "INDEX.md"));
const V2README = read(join(ROOT, "v2", "README.md"));
const CRED = read(join(ROOT, "CREDENCIAIS.md"));
const CXCLAUDE = read(join(HERE, "CLAUDE.md"));
const CXREADME = read(join(HERE, "README.md"));
const SMOKE = read(join(ROOT, "v2", "implementacoes", "smoke-tests.md"));

// ── harness ----------------------------------------------------------------------------------------------------
let pass = 0; const fails = [];
function t(nome, fn) { try { fn(); pass++; } catch (e) { fails.push(`${nome}: ${e.message}`); } }
const ok = (c, m) => { if (!c) throw new Error(m); };

// as falas: linhas de citacao (inclui as celulas de tabela dentro da citacao - licao do review da 0.5.0)
const falasDe = (txt) => txt.split("\n").filter((l) => /^\s*>/.test(l)).join("\n");
const bloco = (nome) => {
  const i = MSG.indexOf("## `" + nome + "`");
  if (i < 0) return "";
  const j = MSG.indexOf("\n## ", i + 3);
  return MSG.slice(i, j < 0 ? undefined : j);
};
const etapas = [...SKILL.matchAll(/^### Etapa (\d+) — (.+)$/gm)].map((m) => ({ n: Number(m[1]), titulo: m[2], i: m.index }));
const etapa = (n) => {
  const k = etapas.findIndex((e) => e.n === n);
  if (k < 0) return "";
  const fim = k + 1 < etapas.length ? etapas[k + 1].i : SKILL.indexOf("\n---\n", etapas[k].i);
  return SKILL.slice(etapas[k].i, fim < 0 ? undefined : fim);
};

ok(etapas.length >= 10, "harness: nao achei as etapas da skill");
ok(MSG.length > 4000 && REC.length > 8000, "harness: referencias curtas demais");

// 00 — canario: a leitura normaliza CRLF
t("00 canario: CRLF vira LF na leitura", () => {
  ok(lf("a\r\nb\rc") === "a\nb\nc", "normalizacao quebrada");
});

// 01 — versao e manifesto
t("01 plugin.json em 0.7.1, descricao e keywords da feature (o site da empresa); marketplace citando o comando", () => {
  ok(PJSON.version === "0.7.1", `versao ${PJSON.version}`);
  ok(/v0\.7/.test(PJSON.description) && /CONEXÕES DE 1º GRAU/i.test(PJSON.description), "descricao nao fala da 0.7");
  ok(/v0\.7\.1/.test(PJSON.description) && /SITE DA EMPRESA/i.test(PJSON.description), "descricao nao fala do site da empresa (0.7.1)");
  for (const k of ["conexoes", "ob_cx_*", "ob_offers_luby", "site-da-empresa"]) ok(PJSON.keywords.includes(k), `keyword ausente: ${k}`);
  ok(new Set(PJSON.keywords).size === PJSON.keywords.length, "keyword repetida");
  ok(MKT.plugins[0].description.includes("/gerar-campanha-conexoes"), "marketplace nao cita o comando");
});

// 02 — nome do comando != nome da skill (o sombreamento da /cold-call)
t("02 comando /gerar-campanha-conexoes invoca a skill campanha-conexoes, de nome DIFERENTE", () => {
  ok(/^---\nname: campanha-conexoes\n/.test(SKILL), "frontmatter da skill sem name: campanha-conexoes");
  ok(/skill \*\*campanha-conexoes\*\*/.test(CMD), "o comando nao invoca a skill pelo nome");
  ok(!existsSync(join(PLUGIN, "commands", "campanha-conexoes.md")), "existe comando com o nome da skill");
  ok(!existsSync(join(PLUGIN, "skills", "gerar-campanha-conexoes")), "existe skill com o nome do comando");
  const desc = SKILL.slice(0, SKILL.indexOf("\n---", 4)).replace(/\s+/g, " ");
  for (const g of ["minhas conexões", "minha rede", "1º grau", "cadastrar uma oferta"]) ok(desc.includes(g), `gatilho ausente: ${g}`);
  for (const outra of ["criar-campanha-outbound", "adicionar-leads-campanha", "status-campanha-outbound", "lista-cold-call"]) {
    ok(desc.includes(outra), `a descricao nao desvia para ${outra}`);
  }
});

// 03 — a base primeiro, e a skill fina
t("03 carrega motor-outbound-base PRIMEIRO; sem bloco SQL na skill; sem caminho relativo entre skills", () => {
  const antes = SKILL.slice(SKILL.indexOf("## Antes de começar"), SKILL.indexOf("## As travas"));
  ok(/1\. \*\*Carregue a skill-base `motor-outbound-base`\*\*/.test(antes), "a base nao e o passo 1");
  ok(!/```sql/.test(SKILL), "a skill ganhou bloco SQL - deixou de ser fina");
  for (const [nome, txt] of [["SKILL", SKILL], ["receitas", REC], ["mensagens", MSG], ["comando", CMD]]) {
    const m = txt.match(/\.\.\/[\w-]+|skills\/[\w-]+\//);
    ok(!m, `${nome}: caminho relativo entre skills - ${m && m[0]}`);
  }
  // nao duplicar o contrato do motor: as tabelas do motor nao sao reexplicadas na skill
  ok(!/ob_steps\.content|prompt_configs|template_message/.test(SKILL), "a skill reexplica a copy fixa do motor");
});

// 04 — as etapas, na ordem, com o conteudo certo (ordem sozinha passa por motivo errado)
t("04 as 15 etapas existem em ordem e cada uma faz o que diz", () => {
  const ns = etapas.map((e) => e.n);
  ok(JSON.stringify(ns) === JSON.stringify([...Array(15).keys()]), `etapas: ${ns}`);
  const exige = {
    0: ["ABERTURA", "RETOMAR"], 1: ["CONTA", "JANELA"], 2: ["OFERTA", "OFERTA-CAMPOS", "OFERTA-CONFIRMA", "OFERTA-DESATIVAR"],
    3: ["IDIOMA", "TETO-E-CORTE"], 4: ["REDE", "QUEDA-SUSPEITA", "releia a fase"], 5: ["CUSTO-E-TEMPO-PERFIS", "antes de qualquer gasto"],
    6: ["QUEM-NAO-ENTRA"], 7: ["CUSTO-NOTA", "CORTE", "quantas pessoas passam"], 8: ["EM-CAMPANHA", "PLANILHA-1", "RELATO-REVISAO", "APAGAR-COPIAS", "quem ficou de fora"],
    9: ["VOZ-EXEMPLOS", "VOZ-CARTAO", "não posts"], 10: ["COPY-PARAMETROS"], 11: ["PLANILHA-2", "msg_char_limit_sugerido"],
    12: ["CADENCIA-E-NOME", "TETO-DIARIO", "pausada"], 13: ["RESUMO-ATIVACAO", "passos_template", "bloqueia = 0", "tokens", "a_parar = 0"],
    14: ["ATIVADA", "receitas §13"],
  };
  for (const [n, palavras] of Object.entries(exige)) {
    const e = etapa(Number(n));
    for (const p of palavras) ok(e.includes(p), `etapa ${n} nao tem "${p}"`);
  }
});

// 05 — parada obrigatoria em cada etapa que grava, paga ou envia
t("05 toda etapa que grava, paga ou ativa pede um \"sim\" explicito", () => {
  for (const n of [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14]) ok(/"sim"/.test(etapa(n)), `etapa ${n} sem "sim"`);
  const travas = SKILL.slice(SKILL.indexOf("## As travas"), SKILL.indexOf("## As decisões"));
  ok(/Um número não é um\s+"sim"/.test(travas), "falta a trava de que um numero nao e o sim");
  ok(/Simule antes de gravar, sempre/.test(travas), "falta a trava da simulacao");
  ok(/O nome de quem diz "sim" é perguntado, nunca deduzido/.test(travas), "falta a trava 6 (o nome perguntado)");
  ok(/O limite diário do perfil não sobe/.test(travas), "falta a trava 7 (o limite diario)");
});

// 06 — o passo da copy fixa ANTES do "sim", com os tres numeros, e a recusa de oferecer ativar
t("06 conferencia da copy fixa com os TRES numeros antes do sim; com falha a ativacao nao e oferecida", () => {
  const e13 = etapa(13);
  const iConf = e13.indexOf("passos_template"), iFalha = e13.indexOf("Se qualquer um falhar");
  ok(iConf > 0 && iFalha > iConf, "etapa 13 sem a conferencia antes da regra de falha");
  ok(/`bloqueia = 0` sozinho não prova nada/.test(e13), "falta 'bloqueia = 0 sozinho nao prova nada'");
  ok(/Se qualquer um falhar, não pergunte "posso colocar no ar\?"/.test(e13), "falta a recusa de oferecer ativar");
  ok(/você pulou uma etapa/.test(e13), "falta o 'voce pulou uma etapa'");
  const r = bloco("RESUMO-ATIVACAO");
  for (const k of ["{passos_template}", "{bloqueia}", "{tokens_em_quantidade}", "{reconferencia.a_parar}", "{maior_texto}", "{msg_char_limit}",
                   "{em_outra_campanha.agora.pessoas}", "{suprimidos.pessoas}"]) {
    ok(r.includes(k), `o resumo nao mostra ${k}`);
  }
  ok(/\| Ficaram de fora \|/.test(r), "o resumo perdeu a linha 'Ficaram de fora'");
  // M3: a ORDEM de verdade, no bloco que o usuario le - a pergunta vem DEPOIS da conferencia e dos avisos
  const iTab = r.indexOf("**Conferência das mensagens**"), iVolta = r.indexOf("**Mensagem enviada no LinkedIn não volta**");
  const iPausa = r.indexOf("**Pausar interrompe"), iPerg = r.indexOf("Posso colocar no ar?");
  ok(iTab > 0 && iVolta > iTab && iPausa > iVolta && iPerg > iPausa, `ordem do resumo: tabela=${iTab} volta=${iVolta} pausa=${iPausa} pergunta=${iPerg}`);
  ok(r.split("Posso colocar no ar?").length === 2, "a pergunta de ativar aparece mais de uma vez no resumo");
  // so ativa pela RPC que confere de novo
  ok(/ob_cx_activate/.test(SKILL) && !/UPDATE ob_campaigns SET status\s*=\s*'active'/i.test(SKILL + REC), "ativacao por UPDATE em algum lugar");
  const trava4 = SKILL.slice(SKILL.indexOf("4. ⛔"), SKILL.indexOf("5. ⛔"));
  ok(/depois do bloco `RESUMO-ATIVACAO` inteiro/.test(trava4) && /Nunca por `UPDATE`\s+na campanha/.test(trava4)
     && /pelo mesmo caminho/.test(trava4), "a trava 4 perdeu 'depois do resumo inteiro', 'nunca por UPDATE' ou a retomada");
  ok(/simule a ativação e grave/.test(etapa(14)), "a etapa 14 grava sem simular");
});

// 07 — os literais de consentimento (fixos) e nenhum numero de cor nas telas de "sim"
t("07 telas de consentimento: os paragrafos fixos estao la e nenhum numero e escrito de cor", () => {
  const r = bloco("RESUMO-ATIVACAO");
  ok(r.includes("**Mensagem enviada no LinkedIn não volta**"), "resumo sem 'nao volta'");
  ok(r.includes("**Pausar interrompe só o que ainda não saiu.**"), "resumo sem o paragrafo da pausa");
  ok(r.includes("**A campanha está pausada e continua pausada** até você dizer \"sim\""), "resumo sem 'continua pausada'");
  for (const nome of ["RESUMO-ATIVACAO", "CUSTO-E-TEMPO-PERFIS", "CUSTO-NOTA", "CORTE", "TETO-DIARIO", "REDE", "QUEM-NAO-ENTRA", "RELATO-REVISAO",
                      "TETO-NAO-CABE", "SITE-PAROU", "SITE-TETO", "SEM-MENSAGEM"]) {
    const b = bloco(nome);
    ok(b.length > 50, `bloco ${nome} nao existe`);
    const semChaves = falasDe(b).replace(/\{[^{}]*\}/g, "");
    const m = semChaves.match(/\d/);
    ok(!m, `${nome}: numero escrito de cor ("${semChaves.slice(Math.max(0, semChaves.indexOf(m && m[0]) - 30), semChaves.indexOf(m && m[0]) + 10)}")`);
  }
  // os numeros vem da leitura: cada chave lida da receita tem de existir no retorno (ver 13)
  ok(bloco("CUSTO-E-TEMPO-PERFIS").includes("{total_pior_caso_usd}") && bloco("CUSTO-E-TEMPO-PERFIS").includes("{mais_espera_do_cron_ate_min}"),
    "custo e tempo nao sao lidos do plano");
  // telas que SUGEREM um padrao: so os numeros da tabela de decisoes do SKILL.md (M3: o 600 virando 6000)
  const linhaCad = SKILL.split("\n").find((l) => l.startsWith("| Quantas mensagens")) || "";
  const padroes = new Set(linhaCad.match(/\d+/g) || []);
  ok(padroes.size >= 3, `nao achei os padroes da cadencia na tabela de decisoes: ${[...padroes]}`);
  for (const nome of ["COPY-PARAMETROS", "CADENCIA-E-NOME"]) {
    const nums = falasDe(bloco(nome)).replace(/\{[^{}]*\}/g, "").match(/\d+/g) || [];
    for (const n of nums) ok(padroes.has(n), `${nome}: o numero ${n} nao e o padrao da tabela de decisoes`);
  }
  // o detector pega um numero de cor (prova reversa)
  ok(/\d/.test(falasDe("> | Custo máximo | US$ 6,49 |").replace(/\{[^{}]*\}/g, "")), "detector de numero nao pega o caso ruim");
});

// 08 — a planilha nunca passa pela conversa
t("08 nenhuma instrucao de colar a planilha no chat; ida e volta por arquivo", () => {
  const todos = [SKILL, REC, MSG, CMD].join("\n").split("\n");
  const ruins = todos.filter((l) => /\bcol(e|ar|ou)\b/i.test(l) && /(planilha|linhas|conteúdo|CSV)/i.test(l)
    && !/(não|nunca|Se ele colar|Se o usuário colar|Se ele colar)/i.test(l));
  ok(ruins.length === 0, `instrucao de colar: ${ruins[0]}`);
  ok(/A planilha nunca passa pela conversa/.test(SKILL), "falta a trava 3");
  ok(/curl -s -o/.test(REC) && /--data-binary @/.test(REC), "a receita nao mostra a ida e a volta por arquivo");
  ok(!/\bRead\b.*planilha/i.test(SKILL.replace(/nunca `?Read`?/gi, "")), "a skill manda ler a planilha");
  // M3: o mesmo na receita e nas mensagens - abrir, ler, resumir o arquivo, ou usar a ferramenta Read
  const LER = /(\bRead\b|\b(abra|abrir|leia|ler|resuma|resumir|mostre)\b[^.\n]{0,25}\b(arquivo|planilha|linhas|conteúdo)\b)/i;
  const lerRuins = [REC, MSG, SKILL].join("\n").split("\n")
    // quem abre e o USUARIO ("ate voce abrir a planilha", "Abra no Google Sheets") nao e instrucao para a skill
    .filter((l) => LER.test(l) && !/(não|nunca|sem ler|Abra no \*\*Google Sheets\*\*|quem lê é o servidor|você abrir)/i.test(l));
  ok(lerRuins.length === 0, `instrucao de ler a planilha: ${lerRuins[0]}`);
  ok(LER.test("Abra o arquivo com Read e resuma as linhas ao usuario"), "detector de leitura nao pega o caso ruim");
  ok(/Você nunca abre, lê nem cola a planilha/.test(REC) && /sem ler o conteúdo/.test(REC), "a receita perdeu 'nunca abre, le nem cola'");
  // prova reversa do detector
  ok(/\bcol(e|ar|ou)\b/i.test("Cole aqui as linhas da planilha") && !/(não|nunca)/i.test("Cole aqui as linhas da planilha"),
    "detector nao pega o caso ruim");
});

// 09 — blocos citados <-> blocos existentes (nos dois sentidos)
t("09 todo bloco citado pela skill existe nas mensagens e todo bloco das mensagens e usado", () => {
  const definidos = new Set([...MSG.matchAll(/^## `([A-Z0-9-]+)`$/gm)].map((m) => m[1]));
  const citados = new Set([...SKILL.matchAll(/`([A-Z][A-Z0-9]+(?:-[A-Z0-9]+)+|ABERTURA|RETOMAR|CONTA|JANELA|OFERTA|IDIOMA|REDE|CORTE|ATIVADA|ERRO)`/g)].map((m) => m[1]));
  ok(definidos.size >= 25, `poucos blocos definidos: ${definidos.size}`);
  const faltam = [...citados].filter((c) => !definidos.has(c));
  ok(faltam.length === 0, `citados e inexistentes: ${faltam}`);
  const orfaos = [...definidos].filter((d) => !citados.has(d));
  ok(orfaos.length === 0, `definidos e nunca usados: ${orfaos}`);
});

// 10 — secoes da receita citadas existem
t("10 toda 'receitas §N' citada existe na receita", () => {
  const secoes = new Set([...REC.matchAll(/^## §(\d+)/gm)].map((m) => m[1]));
  ok(secoes.size === 15, `a receita tem ${secoes.size} secoes, esperava 15 (§0-§14)`);
  const citadas = [...SKILL.matchAll(/receitas §(\d+)/g)].map((m) => m[1]);
  ok(citadas.length >= 14, "a skill quase nao aponta para a receita");
  for (const c of citadas) ok(secoes.has(c), `receitas §${c} nao existe`);
});

// 11 — o elo com a suite de banco: assinaturas e blocos SQL, nos dois sentidos
t("11 a tabela de RPCs da receita e a c_rpcs da 035 sao o mesmo conjunto (dois sentidos)", () => {
  const tab = [...REC.matchAll(/^\| `(\w+)` \| `\(([^`]*)\)` \|$/gm)].map((m) => `${m[1]}(${m[2]})`);
  const c = SUITE035.slice(SUITE035.indexOf("c_rpcs constant"), SUITE035.indexOf("];", SUITE035.indexOf("c_rpcs constant")));
  const suite = [...c.matchAll(/'([^']+)'/g)].map((m) => m[1]);
  ok(tab.length === 20 && suite.length === 20, `receita ${tab.length}, suite ${suite.length}`);
  ok(tab.every((x) => suite.includes(x)), `na receita e fora da suite: ${tab.filter((x) => !suite.includes(x))}`);
  ok(suite.every((x) => tab.includes(x)), `na suite e fora da receita: ${suite.filter((x) => !tab.includes(x))}`);
});

t("12 todo bloco sql da receita (menos o do Vault) e literal da 035, e vice-versa, byte a byte", () => {
  const blocos = [...REC.matchAll(/```sql\n([\s\S]*?)\n```/g)].map((m) => m[1])
    .filter((b) => !b.includes("vault.decrypted_secrets"));
  // so a declaracao do c_rec: o cabecalho da 035 cita `$rec$…$rec$` num comentario
  const decl = SUITE035.slice(SUITE035.indexOf("c_rec text[] := array["), SUITE035.indexOf("$rec$];") + 7);
  const literais = [...decl.matchAll(/\$rec\$([\s\S]*?)\$rec\$/g)].map((m) => m[1]);
  ok(blocos.length === 21, `a receita tem ${blocos.length} blocos sql (sem o do Vault), esperava 21`);
  ok(literais.length === 21, `a 035 tem ${literais.length} literais`);
  for (const b of blocos) ok(literais.includes(b), `bloco da receita fora da 035: ${b.slice(0, 60)}`);
  for (const l of literais) ok(blocos.includes(l), `literal da 035 fora da receita: ${l.slice(0, 60)}`);
  // toda chamada de RPC que escreve, na receita, simula
  for (const b of blocos) {
    if (/ob_(cx_(screen|score_recut|voice_approve|voice_freeze|build_campaign|sync_supressao|activate|nao_contatar|round_create|site_retomar|site_cancel)|offers_luby_(upsert|disable))\(/.test(b)) {
      ok(/p_dry_run => true/.test(b), `bloco que escreve sem simular: ${b.slice(0, 60)}`);
    }
  }
});

// 13 — nada inventado: cada nome entre crases da receita existe no banco ou nas edges
const PERMITIDOS = new Set([
  // valores e termos que nao sao nome de campo/funcao
  "true", "false", "null", "dry_run", "pt-BR", "en-US", "x-li-secret", "curl", "action", "round_id", "fase", "lista",
  "upload_id", "revisao", "fora", "revisao1", "revisao2", "toques", "limite_caracteres", "limite", "exemplos", "refazer",
  "confirmo_remocao_em_massa", "transitorio", "conta", "configuracao", "dado", "provedor", "pedido", "natureza",
  "motivo", "o_que_fazer", "ok", "detalhe", "LI_PUSH_SECRET", "p_dry_run", "phase",
]);
t("13 todo identificador entre crases da receita existe no SQL da pasta ou nas edges (nenhum campo inventado)", () => {
  const ids = new Set([...REC.matchAll(/`([a-z_][a-z0-9_]*(?:\.[a-z_][a-z0-9_]*)*)`/g)].map((m) => m[1]));
  ok(ids.size >= 120, `poucos identificadores (${ids.size}) - o extrator nao esta enxergando`);
  const inventados = [];
  for (const id of ids) {
    if (PERMITIDOS.has(id)) continue;
    for (const parte of id.split(".")) {
      if (PERMITIDOS.has(parte)) continue;
      if (!new RegExp(`\\b${parte}\\b`).test(CORPUS)) { inventados.push(id); break; }
    }
  }
  ok(inventados.length === 0, `identificadores que nem o banco nem as edges conhecem: ${inventados.join(", ")}`);
  // prova reversa
  ok(!/\btaxa_de_conversao_magica\b/.test(CORPUS), "o corpus aceitaria qualquer coisa");
});

// 14 — naturezas: a tabela da receita cobre exatamente o que as edges emitem
t("14 as naturezas da receita sao exatamente as que as quatro edges emitem (dois sentidos)", () => {
  const emitidas = new Set();
  for (const src of Object.values(EDGES)) for (const m of src.matchAll(/natureza: "([a-z]+)"/g)) emitidas.add(m[1]);
  const sec = REC.slice(REC.indexOf("### Erro de edge"), REC.indexOf("\n---\n", REC.indexOf("### Erro de edge")));
  const tabela = new Set([...sec.matchAll(/^\| `([a-z]+)` \|/gm)].map((m) => m[1]).filter((n) => n !== "natureza")); // o cabecalho
  ok(emitidas.size === 6, `as edges emitem ${emitidas.size} naturezas`);
  ok([...emitidas].every((n) => tabela.has(n)), `natureza sem traducao: ${[...emitidas].filter((n) => !tabela.has(n))}`);
  ok([...tabela].every((n) => emitidas.has(n)), `natureza que nenhuma edge emite: ${[...tabela].filter((n) => !emitidas.has(n))}`);
  const erro = bloco("ERRO");
  for (const n of ["transitorio", "conta", "configuracao", "dado", "provedor"]) ok(erro.includes("`" + n + "`"), `bloco ERRO sem ${n}`);
});

// 15 — as acoes da receita existem nas edges, e os motivos citados tambem
t("15 cada corpo {action} da receita existe na edge certa; cada motivo de recusa citado existe", () => {
  const acoes = {
    "ob-cx-list": ["list"], "ob-cx-enrich": ["plan", "start", "cancel"], "ob-cx-ai": ["score", "voice", "copy"],
    "ob-cx-sheet": ["export", "create-upload", "import"],
  };
  for (const [edge, lista] of Object.entries(acoes)) {
    for (const a of lista) {
      ok(REC.includes(`"action":"${a}"`), `a receita nao chama ${edge} ${a}`);
      ok(EDGES[edge].includes(`"${a}"`), `${edge} nao conhece a acao ${a}`);
    }
  }
  const recusas = new Set([...REC.matchAll(/^\| `([a-z_]+)` \|/gm)].map((m) => m[1]));
  const naoSaoRecusa = new Set(["transitorio", "conta", "configuracao", "dado", "provedor", "pedido", "phase", "por_motivo",
    "empresa_bloqueada", "opt_out", "ja_abordado_nesta_oferta", "sem_empresa", "fora_da_rede", "passos_template", "bloqueia", "tokens",
    "criada", "listada", "enriquecendo", "triada", "pontuada", "revisao1", "voz", "copy", "revisao2", "campanha_pausada", "ativada", "abortada",
    "ob-cx-list", "ob-cx-enrich", "ob-cx-ai", "ob-cx-sheet", "ob_offers_luby_upsert", "ob_offers_luby_disable", "ob_cx_round_create",
    "ob_cx_enrich_plan", "ob_cx_screen", "ob_cx_score_recut", "ob_cx_voice_approve", "ob_cx_voice_freeze", "ob_cx_build_campaign",
    "ob_cx_status", "ob_cx_recheck", "ob_cx_sync_supressao", "ob_copy_fixa_status", "ob_cx_activate", "ob_cx_nao_contatar", "ja_ativada",
    "ob_cx_setores", "ob_cx_mercados", "ob_cx_site_kick", "ob_cx_site_retomar", "ob_cx_site_cancel", "empresa_concorrente",
    "enriquecimento_cancelado", "nada_a_retomar"]);
  const falta = [...recusas].filter((r) => !naoSaoRecusa.has(r) && !new RegExp(`\\b${r}\\b`).test(CORPUS));
  ok(recusas.size > 40, `poucas linhas de tabela lidas (${recusas.size})`);
  ok(falta.length === 0, `recusa citada que nao existe: ${falta}`);
});

// 16 — as decisoes de negocio: as sete (e mais) aparecem com padrao e pergunta
t("16 as decisoes de negocio aparecem na tabela, cada uma ligada a uma etapa que pergunta", () => {
  const tab = SKILL.slice(SKILL.indexOf("## As decisões de negócio"), SKILL.indexOf("## O fluxo"));
  const linhas = tab.split("\n").filter((l) => /^\| [^-D]/.test(l));
  for (const d of ["Perfil", "Oferta", "Idioma", "nota mínima", "outra campanha", "mensagens", "limite diário", "Horário", "Nome"]) {
    ok(linhas.some((l) => l.includes(d)), `decisao ausente da tabela: ${d}`);
  }
  for (const l of linhas) {
    const m = l.match(/Etapas? ([\d e]+) \|$/);
    ok(m, `decisao sem etapa: ${l}`);
    for (const n of m[1].split(" e ").map(Number)) {
      const e = etapa(n);
      const blocos = [...e.matchAll(/`([A-Z][A-Z0-9-]+)`/g)].map((x) => bloco(x[1])).join("\n");
      ok(/\?/.test(falasDe(blocos)), `a etapa ${n} nao tem bloco que pergunta`);
    }
  }
});

// 17 — jargao nas falas
t("17 nenhuma fala ao usuario usa o jargao da maquina", () => {
  const falas = falasDe(MSG);
  ok(falas.length > 5000, "harness: falas curtas demais");
  // 8.0 de prd-site-empresa-e-ofertas: o site e "o site da empresa" - nunca o servico que o le, crawl, Markdown, provedor
  const JARGAO = /\b(rodada|dry[-_ ]?run|enriquec\w*|token|matr[ií]cula|SQL|ob_\w+|prompt|edge|JSON|Storage|bucket|Apify|Unipile|OpenRouter|cron|crawl\w*|markdown|provedor(es)?|jev|sonnet|haiku|kick|worker|scrap\w*|triagem)\b/i;
  // o rotulo da natureza no bloco ERRO (`provedor`, `dado`...) e a chave que a skill usa para escolher a frase, nao fala
  const ruins = falas.split("\n").map((l) => l.replace(/`(transitorio|conta|configuracao|dado|provedor)`/g, "")).filter((l) => JARGAO.test(l));
  ok(ruins.length === 0, `jargao na fala: ${ruins[0]}`);
  ok(JARGAO.test("> vou simular o dry-run da rodada"), "detector nao pega o caso ruim");
  ok(JARGAO.test("> o crawl4ai leu o Markdown do provedor"), "detector nao pega o jargao do site");
});

// 18 — nenhuma promessa de desfazer
t("18 nenhuma fala promete desfazer ou apagar mensagem enviada", () => {
  const linhas = (falasDe(MSG) + "\n" + SKILL).split("\n");
  const PROMESSA = /\b(desfiz|desfeit[oa]|cancelei o envio|apaguei a mensagem|removi a mensagem|retirei a mensagem)\b/i;
  // o que esta entre aspas e citado como proibido (nunca diga "desfiz"), nao e fala
  const ruins = linhas.map((l) => l.replace(/"[^"]*"/g, "")).filter((l) => PROMESSA.test(l) && !/([Nn]unca diga|⛔)/.test(l)); // so a proibicao explicita absolve (m14)
  ok(ruins.length === 0, `promessa de desfazer: ${ruins[0]}`);
  ok(PROMESSA.test("> Pronto, desfiz o envio."), "detector nao pega o caso ruim");
  ok(/mensagem enviada no LinkedIn não volta/i.test(SKILL), "a skill nao diz que a mensagem nao volta");
  ok(/Pausar interrompe só o que ainda não saiu/.test(SKILL), "a skill nao diz o que pausar faz");
});

// 19 — LGPD na skill
t("19 LGPD: o nao-contatar vale nas proximas, a planilha e purgada e a copia do usuario e dele", () => {
  ok(/Vale para as próximas análises também/.test(SKILL), "skill nao diz que o pedido vale nas proximas");
  const nc = bloco("NAO-CONTATAR");
  ok(/próximas análises da sua rede/.test(nc), "bloco NAO-CONTATAR sem as proximas");
  // M2: so o que a linha garante - "desta campanha", e as outras campanhas ditas pelo nome
  ok(/não recebe mais nada desta campanha/.test(nc) && !/não recebe mais nada\*\* —/.test(nc), "NAO-CONTATAR promete mais do que grava");
  ok(/`outras_campanhas`/.test(nc) && /\*\*não\*\* a tira de lá/.test(nc), "NAO-CONTATAR nao avisa das outras campanhas");
  ok(bloco("PESSOA-NAO-ENCONTRADA").includes("{link}"), "falta o bloco de confirmar o link");
  const a = bloco("APAGAR-COPIAS");
  ok(/apaguei o arquivo do nosso servidor/i.test(a) && /Google Drive/.test(a) && /apague os dois/.test(a), "APAGAR-COPIAS incompleto");
  ok(/limpeza automática/.test(a) && /purga_incompleta/.test(REC), "APAGAR-COPIAS sem o caso da purga que falhou");
  ok(/peça o \*\*link do perfil\*\*/i.test(REC) && /nunca procure por nome na planilha/.test(REC), "a receita do nao-contatar nao pede o link");
  const s14 = REC.slice(REC.indexOf("## §14"));
  for (const k of ["ob_cx_sync_supressao", "rodadas_a_sincronizar", "outras_campanhas", "pessoa_nao_encontrada", "PESSOA-NAO-ENCONTRADA", "url_de_membro"]) {
    ok(s14.includes(k), `a §14 perdeu ${k}`);
  }
  ok(/Apaguem os dados de Fulano/.test(SKILL), "a skill nao tem rota para o pedido de apagar dados");
  ok(/## Planilha de revisão, o arquivo e o que não volta/.test(UX), "a regra de linguagem nao ganhou a secao da planilha");
});

// 20 — os acertos na base contra o que o banco diz (16/10)
t("20 a base nao afirma mais 'so contas us' e a copy fixa pede TRES numeros em todo lugar", () => {
  const plugin = [BASE, CONTRATO, SQLREC, UX, COPYGUIA, CRIAR].join("\n");
  const m = plugin.match(/só há contas|as 6 contas são|Hoje só há contas|perfis de LinkedIn são dos EUA/i);
  ok(!m, `afirmacao desatualizada: ${m && m[0]}`);
  ok(/`us` = seg–sex, 9h–19h\s+de `America\/New_York`/.test(CONTRATO) && /`br` = seg–sex, 9h–18h de `America\/Sao_Paulo`/.test(CONTRATO),
    "o contrato nao traz as janelas reais");
  for (const [nome, txt] of [["contrato", CONTRATO], ["sql-receitas", SQLREC], ["criar", CRIAR], ["base", BASE]]) {
    ok(/passos_template/.test(txt) && /tokens/.test(txt), `${nome}: a conferencia da copy fixa nao tem os tres numeros`);
  }
  ok(/`ob_steps\.content\.prompt_id` = a chave/.test(CONTRATO), "o contrato nao exige o prompt_id no toque");
  ok(/hífen ou acento na chave/.test(CONTRATO), "o contrato nao proibe o hifen");
  // os gotchas da base nao foram renumerados (quem aponta para eles continua certo)
  const g = [...BASE.matchAll(/^(\d+)\. \*\*/gm)].map((x) => Number(x[1]));
  ok(JSON.stringify(g) === JSON.stringify([1, 2, 3, 4, 5, 6, 7, 8]), `gotchas da base: ${g}`);
  ok(/^6\. \*\*A lista de bloqueio/m.test(BASE), "o gotcha 6 da base deixou de ser o do bloqueio");
  ok(/campanha-conexoes/.test(BASE.slice(0, 600)), "a base nao lista a skill nova entre as que a carregam");
});

// 23 — M1: a retomada depois de uma pausa tem caminho, e o caminho e o que confere
t("23 a campanha pausada volta pelo resumo + ob_cx_activate, nunca pelo UPDATE da base", () => {
  ok(/Volta \/ reativa a campanha/.test(SKILL) && /Etapa 13 inteira de novo/.test(SKILL), "a skill nao tem rota para voltar a campanha");
  ok(/retomada/.test(REC.slice(REC.indexOf("## §13"), REC.indexOf("## §14"))), "a §13 nao trata a retomada");
  ok(/`ja_ativada` \| não é recusa: a campanha \*\*está\*\* no ar/.test(REC), "ja_ativada traduzido como 'ja estava no ar'");
  ok(/NÃO volta pelo `UPDATE … 'active'` do §7/.test(SQLREC), "o sql-receitas §9 nao proibe a volta pelo UPDATE");
  ok(/or \(s\.phase = 'ativada' and c\.status = 'paused'\)/.test(REC), "a retomada da Etapa 0 nao acha a campanha pausada");
  ok(/campanha_retomada/.test(SQLS) && /'retomada'/.test(SQLS), "a funcao nao tem a retomada");
});

// 21 — links internos resolvem
t("21 todo link markdown relativo dos arquivos tocados aponta para arquivo que existe", () => {
  const alvos = [
    [join(SKILLDIR, "SKILL.md"), SKILL], [join(PLUGIN, "README.md"), PREADME],
    [join(BASEREF, "contrato-motor.md"), CONTRATO], [join(BASEREF, "sql-receitas.md"), SQLREC],
    [join(BASEREF, "como-falar-com-usuario.md"), UX], [join(HERE, "CLAUDE.md"), CXCLAUDE], [join(HERE, "README.md"), CXREADME],
  ];
  let n = 0;
  for (const [arq, txt] of alvos) {
    for (const m of txt.matchAll(/\]\(([^)#\s]+)(#[^)]*)?\)/g)) {
      const href = m[1];
      if (/^(https?:|mailto:)/.test(href)) continue;
      n++;
      ok(existsSync(resolve(dirname(arq), href)), `${arq.split(/[\\/]/).slice(-2).join("/")}: link quebrado ${href}`);
    }
  }
  ok(n >= 20, `poucos links conferidos (${n})`);
});

// 22 — os docs do repositorio
t("22 os docs do repositorio falam da 8.0", () => {
  ok(/ob_cx_activate/.test(INDEX) && /ob_cx_nao_contatar/.test(INDEX) && /`ob_cx_sync_supressao`\*\* \(opt-out/.test(INDEX), "INDEX incompleto");
  ok(/`ob-cx-enrich` \(v2\)/.test(INDEX), "INDEX com a versao errada da ob-cx-enrich");
  ok(/0\.7\.0/.test(V2README), "v2/README sem a 0.7.0");
  ok(/`APIFY_API_TOKEN`/.test(CRED) && /`LI_PUSH_SECRET` \| interno \|[^\n]*ob-cx-sheet/.test(CRED), "CREDENCIAIS sem o APIFY ou o LI_PUSH das ob-cx");
  ok(/Tarefa 8\.0 entregue em 16\/10/.test(CXCLAUDE), "conexoes/CLAUDE.md sem a 8.0");
  ok(/\*\*CX-73\*\*/.test(CXREADME) && /\*\*CX-76\*\*/.test(CXREADME), "README sem os contratos CX-73..76");
  ok(/## Fase Conexões/.test(SMOKE), "smoke-tests sem a fase das conexoes");
  ok(/0\.7\.0/.test(PREADME) && /\/gerar-campanha-conexoes/.test(PREADME) && /nomes diferentes de propósito/.test(PREADME), "README do plugin incompleto");
  // 8.0 de prd-site-empresa-e-ofertas (0.7.1)
  ok(/0\.7\.1/.test(V2README) && /0\.7\.1/.test(PREADME), "v2/README ou README do plugin sem a 0.7.1");
  ok(/`CRAWL4AI_API_KEY`/.test(CRED) && /teto de gasto mensal/i.test(CRED.slice(CRED.indexOf("CRAWL4AI_API_KEY"))) && /contrata plano e compra crédito/.test(CRED), "CREDENCIAIS sem o CRAWL4AI_API_KEY e o teto mensal");
  ok(/ob_cx_site_retomar/.test(INDEX) && /ob_cx_site_retomar/.test(CXREADME) && /ob_cx_site_retomar/.test(CXCLAUDE), "docs sem a RPC de religar");
  ok(/trechos_site|Trechos do site/.test(CXREADME), "README da pasta sem os trechos do site");
});

// 24 — o "sim" sempre, o start sempre, o kick depois (herdado do review da 5.0: M1 e CX-134)
t("24 o \"sim\" e sempre pedido e o start sempre chamado - nunca 'pule para a triagem'; o kick logo depois do start", () => {
  const e5 = etapa(5);
  ok(!/pule para a 6/i.test(SKILL) && !/§5 direto/.test(REC), "a skill/receita ainda manda pular o \"sim\" numa rede ja lida");
  ok(/O "sim" é sempre pedido e o `start` é sempre chamado/.test(e5) && /Nunca pule para a Etapa 6/.test(e5), "a etapa 5 nao trava o start");
  ok(/acorde a leitura dos sites/.test(e5), "a etapa 5 nao acorda a leitura dos sites");
  const s4 = REC.slice(REC.indexOf("## §4"), REC.indexOf("## §5"));
  const iStart = s4.indexOf('"dry_run":false}'), iKick = s4.indexOf("select public.ob_cx_site_kick();");
  ok(iStart > 0 && iKick > iStart, `o kick nao vem depois do start gravado (${iStart}, ${iKick})`);
  ok(/Nunca pule o `start`/.test(s4) && /leitura_do_site_nao_autorizada/.test(s4), "a §4 nao diz por que o start e obrigatorio");
  ok(/`listada` \| §4 o plano e o "sim" — \*\*sempre\*\*/.test(REC), "a tabela de fases ainda deixa pular o start");
  // o completo junto do autorizado e da pendencia
  ok(/leia os três juntos/i.test(s4) && /`autorizado`/.test(s4) && /site\.pendencia/.test(s4), "a §4 nao manda ler completo + autorizado + pendencia");
  // a recusa nova da triagem traduzida
  const s5 = REC.slice(REC.indexOf("## §5"), REC.indexOf("## §6"));
  ok(/\| `leitura_do_site_nao_autorizada` \| "falta autorizar a leitura dos sites"/.test(s5), "a §5 nao traduz leitura_do_site_nao_autorizada");
  ok(/falta autorizar a leitura dos sites/.test(etapa(6)), "a etapa 6 nao manda de volta ao \"sim\"");
});

// 25 — a leitura parada: religar so com o "sim" (054) e as duas saidas do teto (M2 do review da 5.0)
t("25 a leitura dos sites parada: SITE-PAROU religa pela RPC com o sim; SITE-TETO com as duas saidas; religar nao serve ao teto", () => {
  const s4 = REC.slice(REC.indexOf("## §4"), REC.indexOf("## §5"));
  ok(/select ob_cx_site_retomar\(p_round_id => '<ROUND_ID>', p_actor => '<quem disse sim>', p_dry_run => true\);/.test(s4), "a §4 nao simula o religar");
  ok(/SITE-PAROU/.test(s4) && /SITE-TETO/.test(s4) && /parada_pelo_teto/.test(s4), "a §4 nao separa a parada pelo teto");
  ok(/select ob_cx_site_cancel\(/.test(s4), "a §4 nao tem o cancelamento do resto do site");
  ok(/ob_cx_site_retomar/.test(SQLS) && /'site_retomado'/.test(SQLS), "a RPC 054 nao existe no SQL da pasta");
  const parou = bloco("SITE-PAROU"), teto = bloco("SITE-TETO");
  ok(/Posso religar\?/.test(parou) && /\{motivo\}/.test(parou) && /\{pendentes\}/.test(parou), "SITE-PAROU sem a pergunta, o codigo ou os pendentes");
  ok(/Seguir sem esses sites/.test(teto) && /análise nova com teto maior/.test(teto) && /Qual prefere\?/.test(teto), "SITE-TETO sem as duas saidas");
  ok(/\{sem_saldo\}/.test(teto) && /\{teto_sugerido\}/.test(teto), "SITE-TETO sem os numeros lidos");
  const naoCabe = bloco("TETO-NAO-CABE");
  ok(/teto maior/.test(naoCabe) && /Começar com este teto/.test(naoCabe) && /\{total_pior_caso_usd\}/.test(naoCabe), "TETO-NAO-CABE incompleto");
  // o limite nao soma o site (CX-129): a receita diz o custo do site a parte
  ok(/não soma o site/.test(s4) && /Diga o custo dos sites à parte/.test(s4), "a §4 nao diz que o limite nao soma o site");
  ok(/só religue\s+com o "sim"/.test(etapa(5)), "a etapa 5 religa sem o sim");
});

// 26 — a linha do site no quadro de custo: estimativa x custo maximo (m4 do review da 5.0), todo numero lido
t("26 CUSTO-E-TEMPO-PERFIS: linha propria do site, a estimativa nunca chamada de custo maximo, o total com a folga, todo numero de {chave}", () => {
  const b = bloco("CUSTO-E-TEMPO-PERFIS");
  for (const k of ["{site.a_ler}", "{site.reuso}", "{site_usd}", "{site_margem_reserva_usd}", "{total_pior_caso_usd}", "{custo_maximo_perfis}",
                   "{tempo_sites}", "{mais_espera_do_cron_ate_min}", "{gasto_usd}", "{teto_usd}"]) ok(b.includes(k), `o quadro nao mostra ${k}`);
  const linhas = falasDe(b).split("\n");
  const max = linhas.filter((l) => /Custo máximo/i.test(l));
  ok(max.length >= 1 && max.every((l) => !/site/i.test(l)), "\"Custo maximo\" encostado na linha do site");
  ok(linhas.some((l) => /Estimativa/.test(l) && l.includes("{site_usd}")), "a linha do site nao e dita estimativa");
  ok(/o site da empresa/.test(falasDe(b)), "o quadro nao fala \"o site da empresa\"");
  ok(/se o teto acabar no meio eu paro e pergunto/.test(falasDe(b)), "o quadro nao diz que para e pergunta");
  ok(/começa logo depois do seu "sim"/.test(falasDe(b)), "o quadro nao diz quando a leitura dos sites comeca");
  // as chaves de custo saem do plano (o mapa esta no cabecalho das mensagens e as chaves existem no SQL)
  for (const k of ["perfis_usd", "empresas_pior_caso_usd", "site_usd", "site_margem_reserva_usd", "total_pior_caso_usd"]) {
    ok(new RegExp(`'${k}'`).test(SQLS), `a chave ${k} nao existe no plano`);
  }
  // M1 do review da 8.0: o teto limita a leitura dos perfis e dos sites; a nota e as mensagens NAO param nele (CX-49)
  const s2 = REC.slice(REC.indexOf("## §2"), REC.indexOf("## §3"));
  ok(/O teto limita a leitura dos perfis e a dos sites das empresas/.test(s2) && /não param no teto/.test(s2), "a §2 nao diz o que o teto limita");
  ok(/a nota e as mensagens não param no teto/i.test(etapa(3)), "a etapa 3 nao diz que a nota e as mensagens nao param no teto");
  const tc = falasDe(bloco("TETO-E-CORTE"));
  ok(/ler os perfis e o site das empresas/.test(tc) && /A nota e as mensagens não param no teto/.test(tc), "TETO-E-CORTE nao diz o que o teto limita");
  const FALSO = [/teto é um só para a análise inteira/, /sites e IA juntos/, /e a IA, tudo/, /e a IA\*\* \(nota e mensagens\)/,
                 /saem do mesmo teto/];
  for (const [nome, txt] of [["SKILL", SKILL], ["receitas", REC], ["mensagens", MSG], ["README do plugin", PREADME]]) {
    for (const f of FALSO) ok(!f.test(txt), `${nome} ainda diz que o teto cobre a IA (${f})`);
    const sobra = txt.split("\n").filter((l) => /sobra para a IA/.test(l) && !/(Nunca|nenhuma conta|nem faça conta)/i.test(l));
    ok(sobra.length === 0, `${nome} faz conta do que sobra para a IA: ${sobra[0]}`);
  }
});

// 27 — a triagem e as colunas da planilha (herdado da 7.0 e do review da 7.0)
t("27 triagem com o concorrente e o 'nao e bom alvo' que so marca; PLANILHA-1 explica as colunas do site e o Porte, so de leitura, vazia = nao da para saber", () => {
  const s5 = REC.slice(REC.indexOf("## §5"), REC.indexOf("## §6"));
  ok(/\| `empresa_concorrente` \| "o site da empresa mostra que ela vende o mesmo que a Luby/.test(s5), "a §5 nao traduz empresa_concorrente");
  ok(/`site\.nao_e_bom_alvo` \*\*não tira ninguém\*\*/.test(s5), "a §5 nao diz que o nao-bom-alvo so marca");
  const tri = bloco("QUEM-NAO-ENTRA");
  ok(/concorrente da Luby/.test(tri) && /\{nao_e_bom_alvo\}/.test(tri) && /sem tirar/.test(tri), "QUEM-NAO-ENTRA sem o concorrente ou a marca do site");
  // m3 do review da 8.0: o corte de concorrente nao volta pela planilha - dito na fala e na receita
  ok(/Esse corte não volta pela planilha/.test(falasDe(tri)) && /O corte de concorrente não volta pela planilha/.test(s5), "o corte de concorrente sem o 'nao volta'");
  const p1 = bloco("PLANILHA-1");
  const titulos = [...EDGES["ob-cx-sheet"].matchAll(/\["[a-z_]+", "([^"]+) \(pelo site\)"\]/g)].map((m) => m[1]);
  ok(titulos.length === 6, `a edge tem ${titulos.length} colunas do site`);
  for (const tt of titulos) ok(p1.includes(`**${tt}**`), `PLANILHA-1 nao explica a coluna ${tt}`);
  ok(/Célula vazia quer dizer "não dá para saber"/.test(p1) && /nunca "não"/.test(p1), "PLANILHA-1 sem a celula vazia");
  ok(/são só para ler: mudar nelas não muda nada/.test(p1) && /\*\*Porte\*\*/.test(p1), "PLANILHA-1 sem o so de leitura (com o Porte)");
  ok(/oferta desta análise/.test(p1), "PLANILHA-1 sem a oferta desta analise primeiro");
  const s7 = REC.slice(REC.indexOf("## §7"), REC.indexOf("## §8"));
  ok(/`colunas_so_leitura`/.test(s7) && /\*\*não é\s+erro\*\*/.test(s7) && /`nao_aplicadas`/.test(s7) && /não foi ajuste do dono/.test(s7), "a §7 nao trata colunas_so_leitura/nao_aplicadas");
  ok(/colunas_so_leitura/.test(EDGES["ob-cx-sheet"]), "a edge nao devolve colunas_so_leitura");
  ok(/só para ler/.test(bloco("RELATO-REVISAO")), "RELATO-REVISAO nao avisa das colunas so de leitura");
});

// 28 — a revisao 2: os trechos do site ao lado da mensagem (herdado do review da 6.0) e quem ficou sem mensagem
t("28 PLANILHA-2 explica os trechos do site ao lado da mensagem (titulo = o da edge), a conferencia contra o trecho E a data; SEM-MENSAGEM", () => {
  const m = EDGES["ob-cx-sheet"].match(/COLUNA_TRECHOS: \[string, string\] = \["trechos_site", "([^"]+)"\]/);
  ok(m, "a edge nao tem a coluna dos trechos");
  const p2 = bloco("PLANILHA-2");
  ok(p2.includes(`**"${m[1]}"**`), "PLANILHA-2 nao cita a coluna pelo titulo da edge");
  ok(/contra esses trechos — e contra a data/.test(p2) && /só para ler/.test(p2), "PLANILHA-2 sem a conferencia ou o so de leitura");
  ok(/trechos do site da empresa\*\* que ela pode citar/.test(etapa(11)), "a etapa 11 nao fala dos trechos");
  const s10 = REC.slice(REC.indexOf("## §10"), REC.indexOf("## §11"));
  ok(/`trechos_site`/.test(s10) && /colunas_so_leitura/.test(s10), "a §10 nao trata os trechos");
  ok(/'trechos_site'/.test(SQLS) && /ob_cx_site_trechos_celula/.test(SQLS), "o banco nao tem trechos_site");
  const sm = bloco("SEM-MENSAGEM");
  ok(/ficam fora\s+desta campanha/.test(falasDe(sm).replace(/\n> /g, " ")) && /Sigo sem elas\?/.test(sm), "SEM-MENSAGEM sem o fora da campanha ou a pergunta");
  ok(/`fora_da_rodada`/.test(REC) && /SEM-MENSAGEM/.test(etapa(10)), "a §9/etapa 10 nao tratam quem ficou sem mensagem");
});

// 29 — o catalogo no formato 2 pela conversa (RF-05) e a ressalva da entrega
t("29 OFERTA-CAMPOS/OFERTA-CONFIRMA no formato 2 (setores da lista, paises, porte, cargos, sinais com onde e peso, o que se ve); a ressalva da 0.7.1 no README do plugin", () => {
  ok(!/seis campos/i.test(SKILL), "a skill ainda fala em seis campos");
  const c = bloco("OFERTA-CAMPOS");
  for (const k of ["**os setores**", "**os países**", "**o tamanho mínimo da empresa**", "**os cargos que decidem**", "**os que influenciam**",
                   "**onde ele aparece**", "**forte**", "**médio**", "**algo que se vê**"]) ok(c.includes(k), `OFERTA-CAMPOS sem ${k}`);
  ok(!/para quem/i.test(c), "OFERTA-CAMPOS ainda pede o 'para quem' do formato 1");
  const cf = bloco("OFERTA-CONFIRMA");
  for (const k of ["Setores", "Países", "Tamanho mínimo da empresa", "Cargos que decidem", "Cargos que influenciam", "Sinais (onde aparece, peso)", "Quando não serve"]) {
    ok(cf.includes(`| ${k} |`), `OFERTA-CONFIRMA sem a linha ${k}`);
  }
  ok(!/\{para_quem\}/.test(MSG), "as mensagens ainda mostram {para_quem}");
  ok(/escrito como \*\*algo que se vê\*\*/.test(etapa(2)) && /receitas §1/.test(etapa(2)), "a etapa 2 nao traz o formato 2");
  ok(/select s\.ordem, s\.codigo, public\.ob_cx_setor_legivel/.test(REC), "a §1 nao traduz os setores");
  // a ressalva: ninguem roda em rede real ate o 0.7.1 chegar ao time
  ok(/0\.7\.1/.test(PREADME) && /não rodem? `\/gerar-campanha-conexoes` em rede real/i.test(PREADME), "README do plugin sem a ressalva da entrega");
  ok(/até o plugin 0\.7\.1 chegar ao time/i.test(PREADME), "a ressalva nao diz ate quando");
});

// 30 — M2 do review da 8.0: sem o site lido, ninguem e cortado como concorrente; o padrao sugerido e a analise nova
t("30 TETO-NAO-CABE e SITE-TETO dizem que sem o site a empresa nao e conferida como concorrente e sugerem a analise nova com teto maior", () => {
  const col = (EDGES["ob-cx-sheet"].match(/\["concorrente", "([^"]+)"\]/) || [])[1];
  ok(col, "a edge nao tem a coluna do concorrente");
  for (const nome of ["TETO-NAO-CABE", "SITE-TETO"]) {
    const f = falasDe(bloco(nome)).replace(/\n> ?/g, " ");
    ok(/sem o site lido, \*\*eu não consigo ver se a empresa é concorrente da Luby\*\*/.test(f), `${nome} sem o concorrente`);
    ok(f.includes(`"${col}"`), `${nome} nao cita a coluna do concorrente pelo titulo da edge`);
    ok(/(análise nova|de novo) com (um )?teto maior\*\* — sugiro \*\*US\$ \{teto_sugerido\}\*\*, e é o que eu recomendo/.test(f), `${nome} sem o padrao sugerido`);
  }
  const s4 = REC.slice(REC.indexOf("## §4"), REC.indexOf("## §5"));
  ok(/O padrão sugerido é a análise nova com teto maior/.test(s4) && /sem o site lido, a empresa não é conferida como\s+concorrente/.test(s4), "a §4 sem o padrao e o porque");
  ok(/sugerindo a análise nova com teto maior/.test(etapa(5)), "a etapa 5 nao sugere a analise nova");
  const dec = SKILL.split("\n").find((l) => l.startsWith("| Teto que não cabe")) || "";
  ok(/\| \*\*análise nova com teto maior\*\* — sem o site lido, a empresa não é conferida como concorrente/.test(dec), "a tabela de decisoes sem o padrao do teto");
});

// 31 — M3 do review da 8.0: a fila do site para entre tentativas; a skill devolve a vez e acorda a fila a cada volta
t("31 relate e devolva a vez; a cada volta, com pendentes, sem parada e nada em voo, o kick; o tempo dos sites com a ressalva", () => {
  const e5 = etapa(5);
  ok(!/A leitura termina sozinha/.test(SKILL), "a skill ainda diz que a leitura termina sozinha");
  ok(/Relate o andamento e devolva a vez — nunca espere dentro da conversa/.test(e5) && /acorde a leitura de novo/.test(e5), "a etapa 5 prende o usuario ou nao acorda a fila");
  const s4 = REC.slice(REC.indexOf("## §4"), REC.indexOf("## §5"));
  const p6 = s4.slice(s4.indexOf("6. **Acompanhar"), s4.indexOf("7. **A leitura dos sites parou"));
  ok(/nunca\s+espere dentro da conversa/.test(p6), "o passo 6 nao manda devolver a vez");
  const iVolta = p6.indexOf("ao voltar, com `site.pendencia.pendentes > 0`"), iKick = p6.indexOf("select public.ob_cx_site_kick();");
  ok(iVolta > 0 && iKick > iVolta, `o passo 6 nao acorda a fila ao voltar (${iVolta}, ${iKick})`);
  ok(/`site\.pendencia\.parada = false`/.test(p6) && /nada `em_voo` em `site\.fila`/.test(p6), "o kick da volta sem as condicoes");
  ok(/`sem_trabalho` com\s+pendentes/.test(p6), "o passo 6 nao traduz o sem_trabalho com pendentes");
  ok(/não\s+consulte tabelas fora destas receitas/.test(p6), "o passo 6 deixa improvisar leitura fora da receita");
  const q = bloco("CUSTO-E-TEMPO-PERFIS");
  ok(/\{site_mais_espera_ate_min\}/.test(falasDe(q)) && /se outra análise estiver lendo, depois dela/.test(q), "o tempo dos sites sem a ressalva");
  ok(/`\{site_mais_espera_ate_min\}` de `site\.mais_espera_do_cron_ate_min`/.test(MSG), "a chave nova nao e lida do plano");
  ok(/'mais_espera_do_cron_ate_min'/.test(SQLS), "o plano nao tem mais_espera_do_cron_ate_min");
});

// 32 — m2 e m1 do review da 8.0: SITE-PAROU com a frase generica; a conta do teto sugerido e o cancelamento da velha
t("32 SITE-PAROU tem a frase do motivo generico; o teto sugerido tem conta nos dois blocos; a saida (b) encerra a leitura da velha", () => {
  const sp = bloco("SITE-PAROU");
  ok(/\{o_que_parou\}/.test(falasDe(sp)) && /um serviço que a leitura usa parou de atender/.test(sp), "SITE-PAROU sem a frase generica");
  const s4 = REC.slice(REC.indexOf("## §4"), REC.indexOf("## §5"));
  ok(/`\{teto_sugerido\}` = `orcamento\.gasto_usd` \+\s+`custo_projetado\.total_pior_caso_usd`/.test(s4), "o TETO-NAO-CABE sem a conta do teto sugerido");
  ok(/`\{teto_sugerido\}` do `SITE-TETO` = releia o `plan` agora/.test(s4), "o SITE-TETO sem a conta do teto sugerido");
  ok(/o mesmo "sim" encerra a leitura que falta desta análise pelo mesmo `ob_cx_site_cancel`/.test(s4), "a saida (b) deixa a leitura da velha na fila");
  ok(/a conta está na receita §4/.test(MSG), "as mensagens nao apontam a conta do teto sugerido");
});

// 33 — m5 do review da 8.0: "triagem" nao e nome de etapa, de bloco nem do comando (a sessao real a deixou escapar pelo titulo)
t("33 'triagem' fora do nome da etapa, do bloco e do comando; o comando fala do site", () => {
  ok(!/^## `TRIAGEM`$/m.test(MSG) && /^## `QUEM-NAO-ENTRA`$/m.test(MSG), "o bloco ainda se chama TRIAGEM");
  ok(etapas.find((e) => e.n === 6).titulo === "Quem não pode entrar", "a etapa 6 ainda se chama triagem");
  const skillSemAspas = SKILL.replace(/"triagem"/g, "");
  ok(!/triagem/i.test(skillSemAspas), `a skill ainda usa "triagem": ${(skillSemAspas.match(/.{0,40}triagem.{0,20}/i) || [""])[0]}`);
  const cmd = CMD.replace(/\s+/g, " ");
  ok(!/triagem/i.test(cmd), "o comando ainda fala em triagem");
  ok(/ler os perfis e o site das empresas \(custo e tempo antes\) → quem não pode entrar → nota/.test(cmd), "o comando sem o site ou a etapa nova");
});

// ── placar ---------------------------------------------------------------------------------------------------
const total = pass + fails.length;
for (const f of fails) console.log("FALHOU", f);
console.log(`PLACAR 036 ${pass}/${total}`);
process.exit(fails.length ? 1 : 0);
