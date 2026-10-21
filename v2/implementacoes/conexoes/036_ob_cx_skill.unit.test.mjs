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

const SKILL = read(join(SKILLDIR, "SKILL.md"));
const REC = read(join(SKILLDIR, "references", "receitas-conexoes.md"));
const MSG = read(join(SKILLDIR, "references", "mensagens-conexoes.md"));
const CMD = read(join(PLUGIN, "commands", "gerar-campanha-conexoes.md"));
const PJSON = JSON.parse(read(join(PLUGIN, ".claude-plugin", "plugin.json")));
const MKT = JSON.parse(read(join(ROOT, ".claude-plugin", "marketplace.json")));
const PREADME = read(join(PLUGIN, "README.md"));
const BASE = read(join(PLUGIN, "skills", "motor-outbound-base", "SKILL.md"));
const CONTRATO = read(join(BASEREF, "contrato-motor.md"));
const SQLREC = read(join(BASEREF, "sql-receitas.md"));
const UX = read(join(BASEREF, "como-falar-com-usuario.md"));
const COPYGUIA = read(join(BASEREF, "copy-guia.md"));
const CRIAR = read(join(PLUGIN, "skills", "criar-campanha-outbound", "SKILL.md"));
const SUITE035 = read(join(HERE, "035_ob_cx_receitas.test.sql"));
const EDGES = Object.fromEntries(["ob-cx-list", "ob-cx-enrich", "ob-cx-ai", "ob-cx-sheet"].map(
  (e) => [e, read(join(HERE, "edge-functions", e, "index.ts"))]));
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
t("01 plugin.json em 0.7.0, descricao e keywords da feature; marketplace citando o comando", () => {
  ok(PJSON.version === "0.7.0", `versao ${PJSON.version}`);
  ok(/v0\.7/.test(PJSON.description) && /CONEXÕES DE 1º GRAU/i.test(PJSON.description), "descricao nao fala da 0.7");
  for (const k of ["conexoes", "ob_cx_*", "ob_offers_luby"]) ok(PJSON.keywords.includes(k), `keyword ausente: ${k}`);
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
    6: ["TRIAGEM"], 7: ["CUSTO-NOTA", "CORTE", "quantas pessoas passam"], 8: ["EM-CAMPANHA", "PLANILHA-1", "RELATO-REVISAO", "APAGAR-COPIAS", "quem ficou de fora"],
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
  for (const nome of ["RESUMO-ATIVACAO", "CUSTO-E-TEMPO-PERFIS", "CUSTO-NOTA", "CORTE", "TETO-DIARIO", "REDE", "TRIAGEM", "RELATO-REVISAO"]) {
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
  const citados = new Set([...SKILL.matchAll(/`([A-Z][A-Z0-9]+(?:-[A-Z0-9]+)+|ABERTURA|RETOMAR|CONTA|JANELA|OFERTA|IDIOMA|REDE|TRIAGEM|CORTE|ATIVADA|ERRO)`/g)].map((m) => m[1]));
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
  ok(citadas.length >= 12, "a skill quase nao aponta para a receita");
  for (const c of citadas) ok(secoes.has(c), `receitas §${c} nao existe`);
});

// 11 — o elo com a suite de banco: assinaturas e blocos SQL, nos dois sentidos
t("11 a tabela de RPCs da receita e a c_rpcs da 035 sao o mesmo conjunto (dois sentidos)", () => {
  const tab = [...REC.matchAll(/^\| `(\w+)` \| `\(([^`]*)\)` \|$/gm)].map((m) => `${m[1]}(${m[2]})`);
  const c = SUITE035.slice(SUITE035.indexOf("c_rpcs constant"), SUITE035.indexOf("];", SUITE035.indexOf("c_rpcs constant")));
  const suite = [...c.matchAll(/'([^']+)'/g)].map((m) => m[1]);
  ok(tab.length === 15 && suite.length === 15, `receita ${tab.length}, suite ${suite.length}`);
  ok(tab.every((x) => suite.includes(x)), `na receita e fora da suite: ${tab.filter((x) => !suite.includes(x))}`);
  ok(suite.every((x) => tab.includes(x)), `na suite e fora da receita: ${suite.filter((x) => !tab.includes(x))}`);
});

t("12 todo bloco sql da receita (menos o do Vault) e literal da 035, e vice-versa, byte a byte", () => {
  const blocos = [...REC.matchAll(/```sql\n([\s\S]*?)\n```/g)].map((m) => m[1])
    .filter((b) => !b.includes("vault.decrypted_secrets"));
  // so a declaracao do c_rec: o cabecalho da 035 cita `$rec$…$rec$` num comentario
  const decl = SUITE035.slice(SUITE035.indexOf("c_rec text[] := array["), SUITE035.indexOf("$rec$];") + 7);
  const literais = [...decl.matchAll(/\$rec\$([\s\S]*?)\$rec\$/g)].map((m) => m[1]);
  ok(blocos.length === 17, `a receita tem ${blocos.length} blocos sql (sem o do Vault), esperava 17`);
  ok(literais.length === 17, `a 035 tem ${literais.length} literais`);
  for (const b of blocos) ok(literais.includes(b), `bloco da receita fora da 035: ${b.slice(0, 60)}`);
  for (const l of literais) ok(blocos.includes(l), `literal da 035 fora da receita: ${l.slice(0, 60)}`);
  // toda chamada de RPC que escreve, na receita, simula
  for (const b of blocos) {
    if (/ob_(cx_(screen|score_recut|voice_approve|voice_freeze|build_campaign|sync_supressao|activate|nao_contatar|round_create)|offers_luby_(upsert|disable))\(/.test(b)) {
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
    "ob_cx_status", "ob_cx_recheck", "ob_cx_sync_supressao", "ob_copy_fixa_status", "ob_cx_activate", "ob_cx_nao_contatar", "ja_ativada"]);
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
  const JARGAO = /\b(rodada|dry[-_ ]?run|enriquec\w*|token|matr[ií]cula|SQL|ob_\w+|prompt|edge|JSON|Storage|bucket|Apify|Unipile|OpenRouter|cron)\b/i;
  const ruins = falas.split("\n").filter((l) => JARGAO.test(l));
  ok(ruins.length === 0, `jargao na fala: ${ruins[0]}`);
  ok(JARGAO.test("> vou simular o dry-run da rodada"), "detector nao pega o caso ruim");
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
});

// ── placar ---------------------------------------------------------------------------------------------------
const total = pass + fails.length;
for (const f of fails) console.log("FALHOU", f);
console.log(`PLACAR 036 ${pass}/${total}`);
process.exit(fails.length ? 1 : 0);
