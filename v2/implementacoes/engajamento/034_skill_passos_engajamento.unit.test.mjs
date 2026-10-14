// =============================================================================
// Testes de TEXTO das skills que montam e mostram visitar/curtir/comentar
// (tarefa 9.0 de prd-comentarios-linkedin; molde: 013_skill_engajamento.unit.test.mjs)
//
// O QUE ISTO TESTA, JA QUE SKILL NAO E CODIGO
// A skill e um texto que outro modelo vai seguir. O dano que ela pode causar aqui
// e maior que no v1: o comentario e PUBLICO, PERMANENTE e assinado por uma pessoa
// real. Entao as invariantes conferidas sao as que, se quebrarem, produzem
// exatamente esse dano:
//   - ativar sem o resumo do RF-42, ou com um paragrafo dele faltando;
//   - tratar um numero ("pode ser 4 dias") como o "sim" da ativacao (#103, #118);
//   - prometer apagar um comentario, ou dizer que pausar remove o que ja saiu;
//   - oferecer pos os passos numa campanha que ja existe (o banco recusa, RF-19);
//   - imprimir uma chave que o banco NAO devolve - conferido contra o SQL de
//     producao (031) e contra a edge publicada (index.ts), nao contra uma copia
//     (contrato #77/#107);
//   - jargao vazando para a fala do usuario, e tabela sem cabecalho (#119).
//
// Rodar:  node 034_skill_passos_engajamento.unit.test.mjs
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, "..", "..", "..");                       // raiz do repo
const PLUGIN = join(ROOT, "plugins", "outbound-campaigns");
const BASEREF = join(PLUGIN, "skills", "motor-outbound-base", "references");

// Fim de linha normalizado NA LEITURA (#116): o git guarda em LF, um checkout
// Windows com core.autocrlf=true escreve CRLF, e toda asercao ancorada em "\n"
// reprovaria uma skill correta. O canario 50 prova que continua normalizando.
const lf = (s) => s.replace(/\r\n?/g, "\n");
const read = (p) => lf(readFileSync(p, "utf8"));

const CRIAR = read(join(PLUGIN, "skills", "criar-campanha-outbound", "SKILL.md"));
const STATUS = read(join(PLUGIN, "skills", "status-campanha-outbound", "SKILL.md"));
const BASE = read(join(PLUGIN, "skills", "motor-outbound-base", "SKILL.md"));
const CONTRATO = read(join(BASEREF, "contrato-motor.md"));
const RECEITAS = read(join(BASEREF, "sql-receitas.md"));
const UX = read(join(BASEREF, "como-falar-com-usuario.md"));
const PLUGINJSON = read(join(PLUGIN, ".claude-plugin", "plugin.json"));
const PLUGINREADME = read(join(PLUGIN, "README.md"));
const CMD_NOVA = read(join(PLUGIN, "commands", "campanha-nova.md"));
const CMD_STATUS = read(join(PLUGIN, "commands", "campanha-status.md"));
// BUG-07 (QA de 2026-09-25): a segunda porta de entrada de leads tambem precisa avisar.
const ADICIONAR = read(join(PLUGIN, "skills", "adicionar-leads-campanha", "SKILL.md"));
// as fontes de verdade (producao), lidas daqui como o 013 fazia:
// ⚠️ o 031 foi SUPERADO pelo 036 em 2026-09-25 (BUG-01/BUG-02). Ler o 031 aqui faria a suite
// conferir a skill contra um corpo morto - que e justamente como o `origem` passaria batido.
const SQL_STATUS = read(join(HERE, "036_ob_li_status_origem_pre_conferencia.sql"));
const SQL_CHAVE = read(join(HERE, "018_ob_li_tetos_e_chave.sql"));
const SQL_PASSO = read(join(HERE, "026_ob_li_engage_step.sql"));
const EDGE = read(join(HERE, "edge-functions", "ob-li-engage", "index.ts"));

// ── harness -------------------------------------------------------------------
let pass = 0; const fails = [];
function t(nome, fn) {
  try { fn(); pass++; } catch (e) { fails.push(`${nome}: ${e.message}`); }
}
const ok = (cond, msg) => { if (!cond) throw new Error(msg); };
const has = (txt, re, msg) => ok(re.test(txt), msg);

// O texto que o USUARIO le sao as linhas de citacao (`> `) das duas skills e da
// secao nova da regra de linguagem. Separa-las e o que permite proibir jargao ali
// sem proibir nas tabelas "nao diga", que precisam citar o jargao para bani-lo.
const falasDe = (txt) => txt.split("\n").filter((l) => /^\s*>/.test(l)).join("\n");
const UX_SECAO = UX.slice(UX.indexOf("## Visitar, curtir e comentar"), UX.indexOf("## CSV: como o usuário"));

// AS SECOES DESTA TAREFA. As asercoes de texto olham SO para elas, e nao para a
// skill inteira: o resto ja foi escrito e testado por outra entrega, e uma regra
// nova aplicada retroativamente reprovaria texto correto de 2026-08 (ex.: a nota
// que manda ESCONDER o `content` jsonb precisa citar o jargao para bani-lo).
const CRIAR_MONTAGEM = CRIAR.slice(CRIAR.indexOf("#### Fase 3b"), CRIAR.indexOf("### Fase 4"));
const RESUMO = CRIAR.slice(CRIAR.indexOf("#### ⛔ Fase 7b"), CRIAR.indexOf("## Pedidos que esta skill recusa"));
const CRIAR_RECUSAS = CRIAR.slice(CRIAR.indexOf("## Pedidos que esta skill recusa"));
const STATUS_NOVO = STATUS.slice(STATUS.indexOf("### 4. Visitar, curtir e comentar"));
const STATUS_RECUSAS = STATUS.slice(STATUS.indexOf("### 5. Recusas honestas"));
const NOVO = [CRIAR_MONTAGEM, RESUMO, CRIAR_RECUSAS, STATUS_NOVO, UX_SECAO].join("\n");
// Review M5: `falasDe` sozinho so pega linhas `>`, e a coluna "Pergunte assim" da tabela
// da Fase 3b e o maior bloco de falas literais da montagem — ficava fora dos detectores.
// Celula de tabela com aspas tambem e fala do usuario.
const celulasComFala = (txt) => txt.split("\n")
  .filter((l) => /^\s*\|/.test(l) && /"[^"]{20,}"/.test(l)).join("\n");
const FALAS = [falasDe(CRIAR_MONTAGEM), celulasComFala(CRIAR_MONTAGEM), falasDe(RESUMO),
  falasDe(CRIAR_RECUSAS), falasDe(STATUS_NOVO), celulasComFala(STATUS_NOVO),
  falasDe(UX_SECAO)].join("\n");
ok(FALAS.length > 2000, "harness: nao achei as falas do usuario nas secoes novas");
ok(UX_SECAO.length > 800, "harness: a secao nova da regra de linguagem nao foi encontrada");
ok(CRIAR_MONTAGEM.length > 1500, "harness: nao achei a Fase 3b (a montagem dos passos)");
ok(RESUMO.length > 1500, "harness: nao achei a Fase 7b (o resumo do RF-42)");
ok(STATUS_RECUSAS.length > 500, "harness: nao achei as recusas do status");

// ── detectores, declarados UMA vez (asercao e canario usam os mesmos) ----------
const PROMESSAS = [
  // "eu NAO consigo apagar" e a frase certa; "consigo apagar" e a proibida.
  /(?<!não )(?<!nao )\b(vou|posso|consigo|consegui|dá para|da para)\s+(apagar|remover|desfazer|editar|excluir)\b/i,
  /\b(apaguei|removi|desfiz|excluí|reverti|descurti)\b/i,
  /\bcancelei\b/i,
  // "FORAM removidos" (nos removemos) e proibido; "precisam SER removidos a mao"
  // (a pessoa remove) e justamente a frase honesta que o RF-41 manda dizer.
  /\b(foi|foram|está|estão|ficaram|ficou)\s+(revertid|desfeit|removid|apagad)[oa]s?\b(?![^.]*não)/i,
];
const JARGAO = [/dry[- ]run/i, /enrollment/i, /\bledger\b/i, /\btick\b/i, /\bRPC\b/,
  /ob_li_/, /ob_eng_/, /jsonb/i, /\buuid\b/i, /\bSQL\b/, /\bcron\b/i, /\bpolling\b/i,
  /Discord/i, /li_engagement_steps/, /\bupsert\b/i, /screening/i];
// "pausar apaga/remove o que ja saiu" - a mentira mais facil de escrever, porque
// e o que o usuario espera ouvir. A negativa ("pausar NAO apaga") passa livre.
const PAUSA_APAGA = [
  /\bpaus\w+\b(?![^.\n]*\bnão\b)[^.\n]{0,60}\b(remov|apag|desfaz|desfaço|exclu)\w*\b/i,
  /\b(remov|apag|desfeit)\w*\b[^.\n]{0,40}\bao pausar\b/i,
];
// Atalho de ativacao: emendar "resolver a pendencia" com "ativar" (#103, #118). A
// resposta sobre um numero de dias nao e o "sim".
const ATALHO_ATIVACAO = [
  /\be\s+(re)?ativ(ar|e|a)\s+em\s+seguida\b/i,
  /\b(estend\w*|aument\w*|ajust\w*|corrij\w*|corrig\w*)\b[^.;\n]{0,60}\be\s+((re)?ativ(ar|e|a)\b|coloc\w*\s+no\s+ar\b)/i,
];
// Os tres paragrafos que o RF-42 exige. Cada um existe porque a ausencia dele
// deixa o usuario autorizar um ato publico sem saber de uma consequencia.
const PARAGRAFOS_RF42 = [
  { nome: "irreversibilidade", re: /comentário é permanente[\s\S]{0,400}não consigo apagar nem editar/i },
  { nome: "visita visível + modo privado", re: /visita aparece para a pessoa[\s\S]{0,400}modo privado/i },
  { nome: "pausada até o sim", re: /está pausada e continua pausada[\s\S]{0,120}"sim"/i },
];

// Tabela sem cabecalho (WCAG 1.3.1, #119): celula vazia na linha antes do separador.
// Olha tambem dentro das citacoes (`> `), que e onde ficam as tabelas que o usuario le.
const tabelasSemCabecalho = (txt) => {
  const linhas = txt.split("\n").map((l) => l.replace(/^\s*>\s?/, ""));
  const ruins = [];
  linhas.forEach((l, i) => {
    if (i > 0 && /^\s*\|(\s*:?-{3,}:?\s*\|)+\s*$/.test(l)) {
      const cel = linhas[i - 1].trim().replace(/^\||\|$/g, "").split("|").map((c) => c.trim());
      if (cel.some((c) => c === "")) ruins.push(`linha ${i}: ${linhas[i - 1].trim()}`);
    }
  });
  return ruins;
};

// ── 1. Registro no plugin -----------------------------------------------------
t("01 o plugin subiu para 0.5.0", () => {
  const j = JSON.parse(PLUGINJSON);
  // comparar como NUMERO: em string "0.10.0" < "0.5.0" e a suite reprovaria na v0.10
  const [maj, min] = j.version.split(".").map(Number);
  ok(maj > 0 || min >= 5, `version nao subiu: ${j.version}`);
});

t("02 o plugin.json anuncia os tres toques e a permanencia", () => {
  const j = JSON.parse(PLUGINJSON);
  has(j.description, /visitar o perfil, curtir e comentar/i, "a description nao cita os tres toques");
  has(j.description, /permanente/i, "a description nao avisa que o comentario e permanente");
  for (const k of ["comentar", "visitar-perfil", "ob_li_*"])
    ok(j.keywords.includes(k), `keyword ausente: ${k}`);
});

t("03 o README do plugin explica os tres toques, o limite e a irreversibilidade", () => {
  const s = PLUGINREADME.slice(PLUGINREADME.indexOf("### Sobre visitar, curtir e comentar"));
  ok(s.length > 400, "o README nao ganhou a secao dos passos novos");
  has(s, /permanente/i, "nao diz que o comentario e permanente");
  has(s, /só em campanha nova/i, "nao diz que so entram em campanha nova");
  has(s, /8\s*\n?\s*>?\s*comentários/i, "nao mostra o teto de comentario");
  has(s, /não apaga/i, "nao diz que pausar nao apaga");
});

// ── 2. As duas regras de arquitetura do plugin --------------------------------
t("04 as duas skills carregam a base ANTES de qualquer coisa", () => {
  for (const [nome, txt] of [["criar", CRIAR], ["status", STATUS]]) {
    const i = txt.indexOf("motor-outbound-base");
    ok(i > 0 && i < txt.indexOf("## ") + 400, `${nome}: a base nao e carregada no inicio`);
    has(txt, /Carregue a skill-base/i, `${nome}: nao manda carregar a base`);
  }
});

t("05 nenhum caminho relativo entre skills", () => {
  for (const [nome, txt] of [["criar", CRIAR], ["status", STATUS]]) {
    const m = txt.match(/\.\.\/[a-z-]+\/(SKILL|references)/);
    ok(!m, `${nome}: caminho relativo entre skills - ${m && m[0]}`);
    ok(!/skills\/motor-outbound-base\//.test(txt), `${nome}: aponta o caminho da base em vez do nome`);
  }
});

t("06 o contrato e o SQL ficaram na BASE, nao dentro das skills de tarefa", () => {
  for (const [nome, txt] of [["criar", CRIAR], ["status", STATUS]]) {
    ok(!/INSERT INTO ob_steps/i.test(txt), `${nome}: duplicou o SQL dos passos`);
    ok(!/UPDATE ob_campaigns SET li_engagement_steps/i.test(txt), `${nome}: duplicou o SQL da chave`);
  }
  ok(!/```sql/i.test(CRIAR), "a skill de criar ganhou bloco SQL - ela deixou de ser fina");
  // e o que saiu de la esta na base:
  has(RECEITAS, /## §3b/, "a base nao tem a secao §3b");
  has(RECEITAS, /INSERT INTO ob_steps[\s\S]{0,400}linkedin_comment_post/, "a receita dos passos sumiu da base");
});

t("07 a skill-base avisa da chave e da ordem obrigatoria", () => {
  has(BASE, /li_engagement_steps/, "a base nao cita a chave");
  // frase que quebra linha: comparar sem depender de ONDE o paragrafo foi dobrado
  const flat = BASE.replace(/\s+/g, " ");
  has(flat, /pausada\*\* e \*\*sem ninguém carregado\*\*/i, "a base nao diz a condicao da chave");
  has(BASE, /irreversível|não há rota de apagar/i, "a base nao marca o comentario como irreversivel");
});

// ── 3. Contrato dos tipos: o que o banco e a edge de fato aceitam -------------
t("08 os tres tipos passaram a IMPLEMENTADOS e o reply_comment nao", () => {
  for (const tipo of ["linkedin_visit", "linkedin_react_post", "linkedin_comment_post"]) {
    const linha = CONTRATO.split("\n").find((l) => l.includes("`" + tipo + "`") && l.startsWith("|"));
    ok(linha, `o contrato perdeu a linha do tipo ${tipo}`);
    ok(/Implementado/i.test(linha), `${tipo} continua marcado como nao implementado`);
    ok(/chave/i.test(linha), `${tipo} nao diz que depende da chave`);
  }
  const reply = CONTRATO.split("\n").find((l) => l.includes("`linkedin_reply_comment`") && l.startsWith("|"));
  has(reply, /NÃO implementado/, "linkedin_reply_comment deixou de ser marcado como nao implementado");
});

t("09 as seis reacoes da edge sao as seis oferecidas ao usuario", () => {
  const bloco = EDGE.slice(EDGE.indexOf("const REACTIONS = new Set(["), EDGE.indexOf("const v1Reaction"));
  const tipos = [...new Set([...bloco.matchAll(/"(linkedin_\w+)"/g)].map((m) => m[1]))];
  ok(tipos.length === 6, `esperava 6 reacoes na edge, li ${tipos.length}`);
  const faltando = tipos.filter((x) => !CONTRATO.includes(x) || !RECEITAS.includes(x));
  ok(faltando.length === 0, `reacao aceita pela edge e ausente do contrato/receitas: ${faltando.join(", ")}`);
});

t("10 os tres tetos sao os defaults reais do banco, e a BASE os documenta como defaults", () => {
  const defaults = Object.fromEntries([...SQL_CHAVE.matchAll(
    /(daily_visit_cap|daily_step_like_cap|daily_comment_cap)\s+integer not null default (\d+)/g)]
    .map((m) => [m[1], m[2]]));
  ok(Object.keys(defaults).length === 3, `li ${Object.keys(defaults).length} tetos do 018, esperava 3`);
  ok(defaults.daily_visit_cap === "30" && defaults.daily_step_like_cap === "15"
     && defaults.daily_comment_cap === "8", `defaults mudaram no banco: ${JSON.stringify(defaults)}`);
  // TODA copia dos tres numeros fica guardada aqui: o README do plugin tambem os repete,
  // e uma copia nao guardada envelhece calada no dia em que um default mudar.
  for (const [nome, txt] of [["contrato", CONTRATO], ["README do plugin", PLUGINREADME]])
    for (const n of ["30", "15", "8"])
      has(txt, new RegExp("\\b" + n + "\\b"), `${nome} nao registra o default ${n}`);
  has(CONTRATO, /por CONTA e por DIA/i, "o contrato nao diz que o teto e da conta");
  has(PLUGINREADME, /por perfil por dia|por perfil, por dia/i, "o README nao diz que o teto e por perfil");
});

t("10b review C1: o resumo LE o teto da conta, nunca imprime 30/15/8 de cor", () => {
  // O teto e de `li_senders`, por CONTA: a piloto do RF-45 roda com 5 comentarios/dia. Um
  // resumo que afirma "8" para um perfil que esta em 5 mente na unica tela que autoriza um
  // ato irreversivel — e a Fase 7b ja tem o numero certo na mao (`cotas[].*.teto`).
  const tabela = RESUMO.slice(RESUMO.indexOf("| O que vai acontecer"),
    RESUMO.indexOf("| Item | Como ficou |"));
  ok(tabela.length > 100, "nao achei a tabela de limites do resumo");
  for (const chave of ["{visita.teto}", "{curtida.teto}", "{comentario.teto}"])
    ok(tabela.includes(chave), `a tabela de limites nao le o teto do status: falta ${chave}`);
  const fixos = tabela.match(/\b(30|15|8)\b/g);
  ok(!fixos, `o resumo imprime teto fixo (${fixos && fixos.join(", ")}) em vez de ler da conta`);
  has(RESUMO, /cotas\[\]\.comentario\.teto/, "a regra nao diz de onde tirar o teto");
  has(RESUMO, /piloto roda com \*\*5\*\*|a piloto roda com/i, "a regra nao cita o caso que quebra (a piloto em 5)");
  has(CRIAR_MONTAGEM, /Leia o limite real de cada perfil/i, "a montagem tambem nao manda ler o teto real");
});

t("11 a curtida soma com a rotina do v1 (80+15=95), e isso esta escrito", () => {
  has(CONTRATO, /80\s*\+\s*15\s*=\s*\*\*?95/, "o contrato nao mostra a soma das curtidas");
  has(CONTRATO, /~?100/, "nao cita o limite pratico de ~100");
});

// ── 4. A ordem que o banco aceita (o coracao da 9.0) --------------------------
t("12 a receita traz a ordem: chave DEPOIS da sequencia e ANTES dos leads", () => {
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  ok(s.length > 1500, "a §3b esta curta demais");
  const i = (x) => s.indexOf(x);
  ok(i("LIGAR A CHAVE") > 0, "a §3b nao destaca o momento de ligar a chave");
  ok(i("INSERT INTO ob_steps") < i("UPDATE ob_campaigns SET li_engagement_steps"),
    "a chave aparece antes da sequencia");
  ok(i("UPDATE ob_campaigns SET li_engagement_steps") < i("§6 carregar leads")
     || /LIGAR A CHAVE[\s\S]{0,200}§6 carregar leads/.test(s),
    "a receita nao deixa claro que a chave vem antes de carregar os leads");
});

t("12b review M1: nenhum doc promete uma trava de ORDEM que o banco nao tem", () => {
  // O trigger confere TRES CONDICOES no instante do update. Ligar numa campanha sem
  // sequencia passa, e um passo de comentario criado depois nunca e conferido (#128).
  // Prometer "a unica ordem que o banco aceita" e vender uma garantia inexistente.
  for (const [nome, txt] of [["receitas", RECEITAS], ["contrato", CONTRATO], ["base", BASE],
    ["criar", CRIAR]]) {
    const m = txt.match(/única ordem que o banco aceita|ÚNICA QUE O BANCO ACEITA/i);
    ok(!m, `${nome} promete uma trava de ordem: "${m && m[0]}"`);
  }
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  has(s, /no instante em que a chave é\s*\n?ligada|NO INSTANTE do/i, "a §3b nao diz quando a conferencia acontece");
  has(s, /sem\s*\n?\s*sequência\*?\*? passa|ligar numa campanha \*\*sem/i,
    "a §3b nao registra que ligar cedo demais passa");
  has(CONTRATO, /não é uma trava de ordem/i, "o contrato nao registra o limite do trigger");
  // e a compensacao esta na BASE, nao so na skill de tarefa
  has(s, /comentarios_sem_idioma/, "a compensacao (conferir o idioma antes de ativar) nao esta na base");
});

t("13 as tres recusas do trigger estao traduzidas, com as palavras do banco", () => {
  // O texto citado na receita tem de ser um PEDACO LITERAL da mensagem viva: e o
  // que o usuario vai ver colado no erro. Uma parafrase parece traduzida e nao casa.
  const corpo = SQL_CHAVE.slice(SQL_CHAVE.indexOf("ob_li_campaign_key_guard"));
  const mensagens = [...corpo.matchAll(/'(li_engagement_steps: [^']+)'/g)].map((m) => m[1]);
  ok(mensagens.length === 3, `li ${mensagens.length} recusas no trigger, esperava 3`);
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  const citadas = [...s.matchAll(/^\| `([^`]+)` \|/gm)].map((m) => m[1]);
  ok(citadas.length === 3, `a receita traduz ${citadas.length} recusas, esperava 3`);
  const cobertas = new Set();
  for (const c of citadas) {
    const i = mensagens.findIndex((m) => m.includes(c));
    ok(i >= 0, `a receita cita um erro que o banco nao emite: "${c}"`);
    cobertas.add(i);
  }
  ok(cobertas.size === 3, "duas linhas da receita apontam para a mesma recusa do banco");
});

t("14 a skill de criar liga a chave numa fase propria, antes da lista", () => {
  const i = (x) => CRIAR.indexOf(x);
  ok(i("#### Fase 3c") > 0, "nao existe a fase de preparar a campanha");
  ok(i("#### Fase 3c") < i("### Fase 5 — As pessoas"), "a fase da chave ficou depois da lista");
  const s = CRIAR.slice(i("#### Fase 3c"), i("### Fase 4"));
  has(s, /antes de qualquer pessoa entrar|antes\*\* de subir a lista/i, "nao diz que e antes das pessoas");
  // BUG-10 (QA de 2026-09-25): ate aqui esta asercao cobrava a frase "esta e a UNICA janela em
  // que o banco aceita" - que e FALSA, e o review da 9.0 ja a tinha corrigido no reference sem
  // corrigir a skill. O banco nao confere ordem: confere tres coisas no instante do update
  // (#128), entao ligar a chave CEDO demais passa e nao protege nada. O que a skill tem de
  // dizer e a trava que existe de verdade - depois que as pessoas entram, a chave nao volta.
  ok(!/única janela/i.test(s), "voltou a afirmar que e a unica janela aceita pelo banco (e falso, #128)");
  has(s, /não confere.*ordem|nao confere.*ordem/i, "nao diz que o banco nao confere ordem");
  has(s, /depois que as pessoas entram|não volta mais/i, "nao diz qual e a trava de verdade");
});

t("15 mexer nos toques depois disso obriga a reconferir o idioma antes de ativar", () => {
  // o trigger so confere NO INSTANTE em que a chave liga (#128): um passo de
  // comentario criado depois passa batido e nunca comentaria.
  const s = CRIAR.slice(CRIAR.indexOf("#### Fase 3c"), CRIAR.indexOf("### Fase 4"));
  has(s, /não roda de novo|não volta a passar/i, "nao avisa que a conferencia nao se repete");
  has(s, /comentarios_sem_idioma/, "nao manda conferir o campo que prova o idioma");
});

// ── 5. O resumo do RF-42 ------------------------------------------------------
t("16 o resumo existe, e sai INTEIRO antes do sim", () => {
  has(RESUMO, /RESUMO-ATIVACAO-ENGAJAMENTO/, "o bloco nao tem nome");
  has(RESUMO, /antes do "sim"/i, "nao diz que vem antes do sim");
  has(RESUMO, /Nenhum caminho da conversa liga a campanha sem passar por aqui/i,
    "nao fecha os outros caminhos de ativacao");
});

t("17 os tres paragrafos obrigatorios estao no resumo", () => {
  for (const p of PARAGRAFOS_RF42) has(RESUMO, p.re, `paragrafo ausente no resumo: ${p.nome}`);
  has(RESUMO, /obrigatórias|obrigatório/i, "o resumo nao marca os paragrafos como obrigatorios");
});

t("18 canario: o detector de paragrafo dispara num resumo capado", () => {
  // Sem isto, uma regex frouxa daria verde para sempre - e o verde estaria
  // medindo o proprio regex, nao o resumo.
  const capado = RESUMO.replace(/\*\*A visita aparece para a pessoa\.\*\*/, "**A visita acontece.**")
    .replace(/modo privado/g, "modo normal");
  const faltando = PARAGRAFOS_RF42.filter((p) => !p.re.test(capado));
  ok(faltando.length === 1 && faltando[0].nome.includes("visita"),
    `o detector nao pegou o paragrafo removido (faltando: ${faltando.map((x) => x.nome).join(",")})`);
});

t("19 o resumo mostra exemplos REAIS, no idioma da campanha, sem publicar", () => {
  has(RESUMO, /Exemplos reais/i, "sem os exemplos do RF-42");
  has(RESUMO, /nada foi\s*\n?>?\s*publicado/i, "nao diz que nada foi publicado");
  has(RESUMO, /idioma da campanha/i, "nao diz que o exemplo sai no idioma da campanha");
  has(RESUMO, /Se não vier nenhum/i, "nao trata a previa que nao devolveu exemplo");
  has(RESUMO, /nunca ative "no escuro"|nunca ative/i, "permite ativar sem exemplo nenhum");
});

t("20 um NUMERO nunca e o sim da ativacao (#103, #118)", () => {
  has(RESUMO, /um número não é o "sim"/i, "o resumo nao fecha o atalho do numero");
  for (const [nome, txt] of [["criar", CRIAR], ["status", STATUS], ["receitas", RECEITAS],
    ["ux", UX_SECAO], ["comando", CMD_NOVA]])
    for (const re of ATALHO_ATIVACAO) {
      const m = txt.match(re);
      ok(!m, `${nome} encurta a volta ao resumo: "${m && m[0]}"`);
    }
});

t("21 canario: o detector de atalho de ativacao dispara em texto ruim", () => {
  for (const linha of [
    "Corrija o idioma e ative em seguida.",
    "Ofereça aumentar o intervalo e colocar no ar.",
    "Se ele recusar, ajuste os dias e reativar.",
  ]) ok(ATALHO_ATIVACAO.some((re) => re.test(linha)), `detector nao pegou: ${linha}`);
  ok(!ATALHO_ATIVACAO.some((re) => re.test("Corrija o idioma; depois, volte ao resumo inteiro e pergunte")),
    "falso positivo na frase certa");
});

t("22 review M3: TODO caminho escrito de ativacao aponta para o resumo antes do sim", () => {
  // Nao basta a 7b existir depois da 7: quem le a Fase 7 de cima para baixo encontra
  // "ative a campanha" ANTES de saber que ha um resumo obrigatorio. A ordem no arquivo
  // nao e uma trava; a referencia cruzada e.
  const fase7 = CRIAR.slice(CRIAR.indexOf("### Fase 7 —"), CRIAR.indexOf("#### ⛔ Fase 7b"));
  has(fase7, /Fase 7b/, "a Fase 7 nao aponta para o resumo obrigatorio");
  has(fase7, /não ative por esta fase|é OBRIGATÓRIA e vem ANTES/i, "a Fase 7 nao barra a ativacao por ela");
  has(CRIAR, /só com o "sim" dado depois do resumo da Fase\s*\n?7b/i,
    "o paragrafo do go-live nao amarra o sim ao resumo");
  // e a receita de go-live, que e o outro caminho escrito
  const s7 = RECEITAS.slice(RECEITAS.indexOf("## §7"), RECEITAS.indexOf("## §8"));
  has(s7, /RF-42|Fase 7b/, "a receita de go-live nao cita o resumo obrigatorio");
  has(CRIAR, /Posso colocar a campanha no ar\?/, "sumiu a confirmacao de go-live");
  has(RESUMO, /Posso colocar no ar\?/, "o resumo nao termina numa pergunta");
});

// ── 6. RF-28: sugestao, nunca regra -------------------------------------------
t("23 dois comentarios a cada quatro dias sao oferecidos como SUGESTAO", () => {
  const s = CRIAR.slice(CRIAR.indexOf("#### Fase 3b"), CRIAR.indexOf("#### Fase 3c"));
  has(s, /até 2 comentários/i, "nao sugere o maximo de 2");
  has(s, /4 dias/i, "nao sugere o intervalo de 4 dias");
  has(s, /sugestão, não regra/i, "nao marca a sugestao como nao-imposicao");
  has(s, /quer manter, mais, menos/i, "nao pergunta - so anuncia");
  ok(!/no máximo 2 comentários por campanha|limite de 2 comentários/i.test(s),
    "a sugestao virou trava: o motor nao trava quantidade, a sequencia e que decide");
});

t("24 toda decisao de negocio da montagem aparece com pergunta", () => {
  const s = CRIAR.slice(CRIAR.indexOf("#### Fase 3b"), CRIAR.indexOf("#### Fase 3c"));
  for (const d of [/ordem/i, /reação|curtir, ou prefere/i, /tom/i, /idioma/i, /perfis? e limites|por dia/i])
    has(s, d, `decisao nao oferecida ao usuario: ${d}`);
  const perguntas = (s.match(/\?/g) || []).length;
  ok(perguntas >= 6, `poucas perguntas na montagem (${perguntas}) - decisao entrando calada`);
});

t("25 o aviso de permanencia vem ANTES de o usuario escolher, nao so no resumo", () => {
  const s = CRIAR.slice(CRIAR.indexOf("#### Fase 3b"), CRIAR.indexOf("#### Fase 3c"));
  has(s, /ANTES de ele escolher/i, "nao marca o aviso como anterior a escolha");
  has(s, /público e permanente/i, "o aviso nao diz publico e permanente");
});

// ── 7. Idioma (RF-38): perguntado, gravado em TODO passo, sem fallback --------
t("26 o idioma e perguntado e gravado em TODO passo de comentario", () => {
  const s = CRIAR.slice(CRIAR.indexOf("#### Fase 3b"), CRIAR.indexOf("### Fase 4"));
  has(s, /language.{0,40}TODO passo de comentário|em TODO passo de comentário/i,
    "nao manda gravar o idioma em todos os passos");
  has(s, /sem ele o comentário não sai/i, "nao diz o efeito de faltar idioma");
  has(CRIAR, /Em qual idioma as mensagens vão sair/i, "a pergunta de idioma da Fase 0 sumiu");
});

t("27 o contrato diz que o comentario NAO tem fallback de idioma", () => {
  has(CONTRATO, /não há fallback|não tem fallback/i, "o contrato nao nega o fallback");
  has(CONTRATO, /li_engage:sem_idioma/, "nao cita o motivo real do pulo");
  // e o motivo existe mesmo no produtor (o passo), nao e invencao da skill
  has(SQL_PASSO + EDGE, /li_engage:sem_idioma/, "o motivo sumiu do produtor - a doc envelheceu");
});

// ── 8. Campanha que ja existe: recusa, com saida ------------------------------
t("28 nenhum caminho poe os passos novos numa campanha existente (RF-19)", () => {
  for (const [nome, s] of [["criar", CRIAR_RECUSAS], ["status", STATUS_RECUSAS]]) {
    has(s, /só (aceita|em) .{0,30}campanha nova|campanha nova/i, `${nome}: nao diz que e so em campanha nova`);
    has(s, /crie uma campanha nova|crio uma campanha nova/i, `${nome}: recusa sem oferecer a saida`);
  }
  // e nenhum texto novo oferece o contrario
  const m = NOVO.match(/(acrescent|adicion|incluir?|pôr|por)\w*\s+(os |esses |o )?(toques|passos|comentar)[^.\n]{0,40}campanha (que já existe|existente|no ar)(?![^.\n]*(não|nova))/i);
  ok(!m, `algum caminho oferece acrescentar em campanha existente: "${m && m[0]}"`);
  // o status nao cria nem ativa nada
  has(STATUS_RECUSAS, /só lê|SÓ LEITURA/i, "o status nao se declara somente leitura na recusa");
});

t("29 pedido de apagar comentario vira recusa honesta + lista de remocao", () => {
  const s = STATUS.slice(STATUS.indexOf("### 5. Recusas honestas"));
  ok(s.length > 500, "a secao de recusas do status nao existe");
  has(s, /remoção automática não existe/i, "sem a recusa clara");
  has(s, /COMENTARIOS-PUBLICADOS/, "a recusa nao entrega a lista");
  has(s, /pessoa dona do perfil que comentou/i, "nao diz quem consegue remover");
  has(CRIAR, /lista de remoção manual/i, "a skill de criar nao conhece a lista");
});

t("30 nenhum texto diz que pausar remove o que ja saiu", () => {
  for (const [nome, txt] of [["criar", CRIAR], ["status", STATUS], ["ux", UX_SECAO],
    ["contrato", CONTRATO], ["receitas", RECEITAS], ["readme", PLUGINREADME]])
    for (const re of PAUSA_APAGA) {
      const m = txt.match(re);
      ok(!m, `${nome} diz que pausar apaga: "${m && m[0]}"`);
    }
  has(UX_SECAO, /continua no ar/i, "a regra de linguagem nao ensina a dizer o que fica");
});

t("31 canario: o detector de 'pausar apaga' dispara em texto ruim", () => {
  for (const linha of [
    "Se você pausar, eu apago os comentários que já saíram.",
    "Pausando a campanha eu removo as curtidas.",
    "As curtidas são removidas ao pausar.",
  ]) ok(PAUSA_APAGA.some((re) => re.test(linha)), `detector nao pegou: ${linha}`);
  for (const boa of ["pausar não apaga nada", "o que já foi comentado continua no ar quando você pausa"])
    ok(!PAUSA_APAGA.some((re) => re.test(boa)), `falso positivo na frase honesta: ${boa}`);
});

t("32 nenhuma fala promete reverter, apagar ou editar", () => {
  for (const re of PROMESSAS) {
    const m = FALAS.match(re);
    ok(!m, `fala com promessa de remocao: ${m && m[0]}`);
  }
});

t("33 canario: o detector de promessa dispara em texto ruim", () => {
  for (const linha of [
    "> Pronto, apaguei o comentário daquele post.",
    "> Posso remover o comentário se você quiser.",
    "> Beleza, cancelei e os comentários foram removidos.",
    "> Consigo editar o que saiu.",
  ]) ok(PROMESSAS.some((re) => re.test(linha)), `detector nao pegou: ${linha}`);
  for (const boa of ["> eu não consigo apagar um comentário daqui",
    "> não dá para remover por aqui, só a pessoa do perfil"])
    ok(!PROMESSAS.some((re) => re.test(boa)), `falso positivo na recusa honesta: ${boa}`);
});

// ── 9. Chaves: so existe o que o banco e a edge devolvem (#107, #77) ----------
// As chaves do STATUS saem do SQL de producao; as da PREVIA, da edge publicada.
const chavesStatus = new Set([...SQL_STATUS.matchAll(/'([a-z][a-z_]{2,})',/g)].map((m) => m[1]));
const PREVIA = EDGE.slice(EDGE.indexOf("async function handlePreview"));
const chavesPrevia = new Set([...PREVIA.matchAll(/^\s*([a-z][a-z_]{2,}):/gm)].map((m) => m[1]));

t("34 a leitura das duas fontes funcionou (guarda contra fonte vazia)", () => {
  ok(chavesStatus.size >= 60, `li poucas chaves do status (${chavesStatus.size}) - a leitura falhou`);
  ok(chavesPrevia.size >= 15, `li poucas chaves da previa (${chavesPrevia.size}) - a leitura falhou`);
  for (const k of ["comentarios_publicados", "descartes_por_familia", "resumo_ativacao", "cotas"])
    ok(chavesStatus.has(k), `chave conhecida ausente na leitura do status: ${k}`);
  for (const k of ["motivo_parada", "exemplos", "leads_tentados"])
    ok(chavesPrevia.has(k), `chave conhecida ausente na leitura da previa: ${k}`);
});

t("35 toda chave que as skills imprimem existe no status ou na previa", () => {
  const citados = new Set();
  for (const txt of [CRIAR_MONTAGEM, RESUMO, STATUS_NOVO])
    for (const m of txt.matchAll(/\{([a-z][a-z_]*(?:\.[a-z][a-z_]*)*)\}/g))
      for (const parte of m[1].split(".")) citados.add(parte);
  ok(citados.size >= 25, `poucas chaves citadas (${citados.size}) - o extrator nao esta enxergando`);
  // LIMITE CONHECIDO, registrado em vez de escondido: a conferencia e por NOME de segmento,
  // nao por caminho — `{comentario.linkedin_url}` passaria, porque os dois segmentos existem
  // (em objetos diferentes). Pegar caminho exigiria o retorno vivo, que e o papel da suite
  // de banco (asercao 13). Aqui o alvo e o campo INVENTADO, e esse ela pega.
  const inventados = [...citados].filter((c) => !chavesStatus.has(c) && !chavesPrevia.has(c));
  ok(inventados.length === 0, `campo impresso que nem o banco nem a edge devolvem: ${inventados.join(", ")}`);
});

t("36 canario: o extrator de chaves acusa um campo inventado", () => {
  const falso = "| {lead_nome} | {taxa_de_conversao_magica} |";
  const citados = [...falso.matchAll(/\{([a-z][a-z_]*(?:\.[a-z][a-z_]*)*)\}/g)].map((m) => m[1]);
  const inventados = citados.filter((c) => !chavesStatus.has(c) && !chavesPrevia.has(c));
  ok(inventados.length === 1 && inventados[0] === "taxa_de_conversao_magica",
    `o extrator nao pegou o campo inventado: ${inventados.join(",")}`);
});

t("37 as cinco familias de descarte sao as do banco, e todas traduzidas", () => {
  const check = SQL_STATUS + read(join(HERE, "017_ob_li_engagements_schema.sql"));
  const familias = [...new Set([...check.matchAll(
    /'(opt_out|tema_sensivel|nao_avaliavel|contexto_post|validacao)'/g)].map((m) => m[1]))];
  ok(familias.length === 5, `esperava 5 familias no banco, li ${familias.length}`);
  const s = STATUS.slice(STATUS.indexOf("`PULADOS-E-DESCARTES`"), STATUS.indexOf("`RESPOSTAS-AOS-COMENTARIOS`"));
  for (const f of familias) has(s, new RegExp("`" + f + "`"), `familia sem traducao no status: ${f}`);
  for (const pt of [/Pediu para não receber/, /Assunto sensível/, /não avaliável/i,
    /Contexto do post/, /Texto reprovado/])
    has(s, pt, `falta a tradução em português: ${pt}`);
  ok(!/\|\s*`?opt_out`?\s*\|/.test(s.split("\n").filter((l) => l.startsWith("> |")).join("\n")),
    "a tabela que o usuario le imprime o nome tecnico da familia");
});

t("38 review M2: os motivos de parada da previa batem com a edge NOS DOIS SENTIDOS", () => {
  // A versao anterior so pegava "motivo citado que a edge nao emite". O furo oposto — a
  // edge emitir um motivo que a skill nao traduz — e o que deixa o operador com um
  // "motivo_parada: barreira_indisponivel" cru na tela. Os dois sentidos, agora.
  const runPreview = EDGE.slice(EDGE.indexOf("async function runPreview"),
    EDGE.indexOf("async function previewIgnoreReason"));
  const naEdge = new Set([...runPreview.matchAll(/motivo:\s*"([a-z_]+)"/g)].map((m) => m[1]));
  // o ultimo return do runPreview e um ternario: `motivo: cond ? "a" : "b"` — sem esta
  // linha, dois dos oito motivos ficavam invisiveis e a asercao media a si mesma
  for (const m of runPreview.matchAll(/motivo:[^"\n]*\?\s*"([a-z_]+)"\s*:\s*"([a-z_]+)"/g)) {
    naEdge.add(m[1]); naEdge.add(m[2]);
  }
  // os que chegam de fora do runPreview: a reescrita da varredura, o `stopped` das barreiras
  // e o `parar` da leitura
  for (const re of [/stop\.motivo = "([a-z_]+)"/g, /kind: "stopped", reason: "([a-z_]+)"/g,
    /kind: "parar", motivo: "([a-z_]+)"/g])
    for (const m of EDGE.matchAll(re)) naEdge.add(m[1]);
  ok(naEdge.size === 8, `esperava 8 motivos de parada na edge, li ${naEdge.size}: ${[...naEdge].join(", ")}`);
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  const citados = new Set([...s.matchAll(/`([a-z_]+)`/g)].map((m) => m[1]).filter((x) => naEdge.has(x)));
  const semTraducao = [...naEdge].filter((x) => !citados.has(x));
  ok(semTraducao.length === 0, `motivo que a edge emite e a skill nao traduz: ${semTraducao.join(", ")}`);
  // e o sentido inverso: nada inventado na lista de motivos da receita
  const bloco = s.slice(s.indexOf("`motivo_parada` explica"), s.indexOf("`ignorados[]`"));
  const inventados = [...new Set([...bloco.matchAll(/`([a-z_]+)`/g)].map((m) => m[1]))]
    .filter((c) => !naEdge.has(c) && c !== "motivo_parada" && c !== "ok");
  ok(inventados.length === 0, `motivo de parada inexistente na receita: ${inventados.join(", ")}`);
});

t("39 as recusas HTTP da previa batem com os codigos da edge", () => {
  for (const [code, marca] of [["404", /campanha_inexistente/], ["409", /campanha_sem_passo_de_comentario/]])
    ok(new RegExp(`error: "${marca.source}"[\\s\\S]{0,40}${code}`).test(PREVIA)
       || new RegExp(`${marca.source}[^\\n]*\\}, ${code}\\)`).test(PREVIA),
      `a edge nao devolve ${code} para ${marca.source}`);
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  for (const c of ["401", "404", "409"]) has(s, new RegExp("\\*\\*" + c + "\\*\\*"), `recusa ${c} sem traducao`);
  has(s, /limit.{0,20}1 a 3|vai de \*\*1 a 3\*\*/i, "a receita nao diz o limite da previa");
  has(s, /10 pessoas|10\*\* pessoas/, "a receita nao diz quantas pessoas a previa tenta");
});

t("40 a previa e so leitura, e a skill nao promete publicar por ela", () => {
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  has(s, /escreve nada e publica nada|só leitura/i, "a receita nao diz que a previa nao publica");
  has(RESUMO, /Nada aqui publica/i, "o resumo nao avisa que a previa nao publica");
  has(RESUMO, /sai pela cadência/i, "nao diz quando o comentario sai de verdade");
});

// ── 10. Linguagem, acessibilidade e bordas ------------------------------------
t("41 nenhuma fala do usuario contem jargao tecnico", () => {
  for (const re of JARGAO) {
    const m = FALAS.match(re);
    ok(!m, `jargao na fala do usuario: ${m && m[0]}`);
  }
});

t("42 canario: o detector de jargao dispara em fala com jargao", () => {
  for (const linha of ["> rodei o dry-run da campanha", "> a chave li_engagement_steps está ligada",
    "> avisei no Discord", "> o registro (ledger) tem 3 linhas", "> vou ligar o cron"])
    ok(JARGAO.some((re) => re.test(linha)), `detector de jargao nao pegou: ${linha}`);
});

t("43 os nomes simples dos tres toques estao na regra de linguagem", () => {
  for (const nome of [/visitar o perfil/i, /curtir um post/i, /comentar um post/i])
    has(UX_SECAO, nome, `nome simples ausente: ${nome}`);
  const tabela = UX.slice(UX.indexOf("## Traduza"), UX.indexOf("## Mostre os detalhes"));
  for (const tec of ["linkedin_visit", "daily_comment_cap", "li_engagement_steps"])
    has(tabela, new RegExp(tec), `a tabela de traducao nao cobre ${tec}`);
});

t("44 a regra de linguagem ensina as quatro frases que nao podem faltar", () => {
  for (const [nome, re] of [
    ["passo pulado", /pulo esse toque e sigo/i],
    ["pausar só o futuro", /Pausando, nada novo sai/i],
    ["não se apaga por aqui", /Não consigo apagar um comentário daqui/i],
    ["LGPD antes de apagar o cadastro", /LGPD[\s\S]{0,400}removidos à mão\s*\n?>?\s*primeiro/i],
  ]) has(UX_SECAO, re, `frase ausente na regra de linguagem: ${nome}`);
});

t("45 passo pulado e situacao, nunca erro", () => {
  has(UX_SECAO, /Não é erro/i, "a regra de linguagem nao diz que nao e erro");
  has(STATUS, /Isto não é erro/i, "o status trata o pulo como erro");
  has(CONTRATO, /PULADO com o motivo, e a cadência segue/i, "o contrato nao registra o pulo com motivo");
});

t("46 toda tabela das skills e das referencias tem cabecalho com nome (#119)", () => {
  let total = 0;
  for (const [nome, txt] of [["criar", CRIAR], ["status", STATUS], ["contrato", CONTRATO],
    ["receitas", RECEITAS], ["ux", UX]]) {
    total += (txt.match(/^\s*(>\s?)?\|(\s*:?-{3,}:?\s*\|)+\s*$/gm) || []).length;
    const ruins = tabelasSemCabecalho(txt);
    ok(ruins.length === 0, `${nome}: tabela sem cabecalho - ${ruins.join(" / ")}`);
  }
  ok(total >= 15, `li poucas tabelas (${total}) - o detector nao esta enxergando`);
});

t("47 canario: o detector de cabecalho vazio dispara na tabela ruim", () => {
  ok(tabelasSemCabecalho("> | | |\n> |---|---|\n> | Comentários | 5 |").length === 1, "nao pegou `| | |`");
  ok(tabelasSemCabecalho("| Toque | |\n|---|---|").length === 1, "nao pegou uma coluna so vazia");
  ok(tabelasSemCabecalho("> | Toque | Feitos |\n> |---|---|").length === 0, "falso positivo");
});

t("48 a saida do status nao depende de cor, e rotula os estados", () => {
  const s = STATUS.slice(STATUS.indexOf("### 4. Visitar, curtir e comentar"));
  has(s, /nada depende de cor|sem depender de cor/i, "falta a regra de acessibilidade");
  has(s, /rotulad/i, "falta a regra de rotular numeros/estados");
  has(s, /ainda não há dados/i, "nao ensina a dizer que nao ha dado");
  has(s, /não escreva 0%/i, "deixa inventar 0% onde nao da para calcular");
});

t("49 o status mostra os passos novos JUNTO de convite e mensagem, e so le", () => {
  const s = STATUS.slice(STATUS.indexOf("### 4. Visitar, curtir e comentar"));
  has(s, /junto de convite e mensagem/i, "o status separa os passos novos num anexo");
  has(s, /só lê|SÓ LEITURA/i, "o status nao se declara somente leitura");
  for (const bloco of ["ENGAJAMENTO-VOLUME", "COMENTARIOS-PUBLICADOS", "PODE-TER-SAIDO",
    "PULADOS-E-DESCARTES", "RESPOSTAS-AOS-COMENTARIOS", "COTAS-POR-PERFIL"])
    has(s, new RegExp("`" + bloco + "`"), `bloco ausente no status: ${bloco}`);
  has(s, /não é resposta da\s*\n?>?\s*campanha/i, "nao diz que resposta a comentario nao para a campanha");
  has(CMD_STATUS.length > 0 ? "ok" : "", /ok/, "o comando /campanha-status sumiu");
});

// ── 11. Canario de leitura ----------------------------------------------------
t("50 canario: a leitura normaliza CRLF (#116)", () => {
  // Numa maquina em LF, reverter a normalizacao continuaria verde. O arquivo
  // temporario em CRLF reprova em qualquer uma.
  const dir = mkdtempSync(join(tmpdir(), "eng34-"));
  try {
    const f = join(dir, "crlf.md");
    writeFileSync(f, "---\r\nname: criar-campanha-outbound\r\n---\r\n> fala do usuário\r\n");
    const txt = read(f);
    ok(!txt.includes("\r"), "sobrou \\r depois da leitura");
    has(txt, /^---\nname: criar-campanha-outbound\n/, "frontmatter em CRLF nao casa");
    ok(falasDe(txt) === "> fala do usuário", "a fala em CRLF nao foi separada");
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

// ── 12. O elo com a suite de banco (sem ele, cada uma prova metade) ----------
// A suite SQL confere `c_chaves` contra o RETORNO VIVO do status; aqui se confere que
// essa lista cobre o que as skills imprimem. Sem este par, a skill poderia citar um
// campo que a lista nao tem e nenhuma das duas suites veria.
const SUITE_SQL = read(join(HERE, "034_skill_passos_engajamento.test.sql"));

t("51 a lista de chaves da suite de banco cobre tudo que as skills imprimem", () => {
  const bloco = SUITE_SQL.slice(SUITE_SQL.indexOf("c_chaves constant text[] := array["),
    SUITE_SQL.indexOf("'resumo_ativacao.passos'];") + 30);
  ok(bloco.length > 1500, "nao achei a lista c_chaves na suite de banco");
  const naLista = new Set();
  for (const m of bloco.matchAll(/'([a-z][a-z_]*(?:\[\])?(?:\.[a-z][a-z_]*(?:\[\])?)*)'/g))
    for (const parte of m[1].split(".")) naLista.add(parte.replace("[]", ""));
  ok(naLista.size >= 40, `li poucas chaves na lista (${naLista.size})`);
  const citados = new Set();
  for (const txt of [CRIAR_MONTAGEM, RESUMO, STATUS_NOVO])
    for (const m of txt.matchAll(/\{([a-z][a-z_]*(?:\.[a-z][a-z_]*)*)\}/g))
      for (const parte of m[1].split(".")) citados.add(parte);
  // SEM excecao: os campos que a previa imprime (lead_nome, empresa, post_url, idioma,
  // conta_nome, comentario) tambem existem no status, entao a suite de banco cobre 100% do
  // que as skills imprimem. Uma lista de dispensa aqui nasceria morta e so serviria para
  // deixar passar, no futuro, um campo que ninguem confere.
  const fora = [...citados].filter((c) => !naLista.has(c));
  ok(fora.length === 0, `a skill imprime campo que a suite de banco nao confere: ${fora.join(", ")}`);
});

t("52 as receitas copiadas para a suite de banco sao IDENTICAS as do arquivo da skill", () => {
  // "executa como escrito" so vale se o que executou for o que esta escrito. A suite SQL
  // roda os blocos como literal; aqui se prova que o literal e byte a byte o da receita.
  const blocos = [...SUITE_SQL.matchAll(/:= \$rec\$([\s\S]*?)\$rec\$;/g)].map((m) => m[1]);
  ok(blocos.length === 3, `esperava 3 receitas copiadas na suite de banco, li ${blocos.length}`);
  const s = RECEITAS.slice(RECEITAS.indexOf("## §3b"), RECEITAS.indexOf("## §4"));
  for (const b of blocos)
    ok(s.includes(b), `receita copiada que NAO esta no §3b do arquivo da skill:\n---\n${b}\n---`);
});

t("53 review M6: a numeracao dos gotchas da base nao quebrou os links de fora", () => {
  // Inserir um gotcha no MEIO renumera os seguintes, e duas paginas apontam "gotcha 6"
  // (o do bloqueio) — uma delas e uma skill em producao. O passo novo entra no FIM.
  const CLAUDE_PLUGINS = read(join(ROOT, "plugins", "CLAUDE.md"));
  const BLOQUEIO = read(join(PLUGIN, "skills", "bloqueio-empresas", "SKILL.md"));
  const g6 = BASE.slice(BASE.indexOf("\n6. "), BASE.indexOf("\n7. "));
  const g7 = BASE.slice(BASE.indexOf("\n7. "), BASE.indexOf("\n\n## O que este plugin"));
  has(g6, /lista de bloqueio/i, "o gotcha 6 deixou de ser o do bloqueio - links de fora quebraram");
  has(g7, /Visitar, curtir e comentar/i, "o gotcha dos passos novos nao e o ultimo");
  for (const [nome, txt] of [["plugins/CLAUDE.md", CLAUDE_PLUGINS], ["bloqueio", BLOQUEIO]]) {
    const m = txt.match(/gotcha (\d+) da skill-base|gotcha (\d+)/i);
    if (m) ok((m[1] ?? m[2]) === "6", `${nome} aponta gotcha ${m[1] ?? m[2]}, e o do bloqueio agora e o 6`);
  }
});

t("54 nenhum doc do repo ainda diz que os tres passos sao ignorados sem citar a chave", () => {
  // criterio de sucesso da tarefa: o doc pode dizer "pulado", desde que diga POR QUE.
  const docs = [["raiz", read(join(ROOT, "CLAUDE.md"))],
    ["engajamento", read(join(HERE, "CLAUDE.md"))],
    ["arquitetura v3", read(join(ROOT, "v2", "ARQUITETURA-v3-outbound-email.md"))],
    ["smoke", read(join(ROOT, "v2", "implementacoes", "smoke-tests.md"))]];
  for (const [nome, txt] of docs) {
    for (const m of txt.matchAll(/[^\n]*linkedin_visit[^\n]*/g)) {
      const trecho = m[0];
      if (!/skip|ignor|pul/i.test(trecho)) continue;
      // a explicacao pode estar no paragrafo, nao na mesma linha: olhe a vizinhanca
      const volta = txt.slice(Math.max(0, m.index - 600), m.index + trecho.length + 600);
      ok(/li_engagement_steps|chave/i.test(volta) || /§ ?3b|prd-comentarios/i.test(volta),
        `${nome}: diz que o passo e pulado sem explicar a chave por perto -> "${trecho.trim().slice(0, 120)}"`);
    }
  }
});

// ── regressoes do QA de 2026-09-25 (bugs.md) ----------------------------------
// Cada uma reprova se a correcao for revertida.

t("57 BUG-02: a lista de remocao diz a ORIGEM de cada comentario, e traduz os dois valores", () => {
  const s = STATUS.slice(STATUS.indexOf("`COMENTARIOS-PUBLICADOS`"), STATUS.indexOf("`PULADOS-E-DESCARTES`"));
  // a funcao precisa devolver o campo...
  has(SQL_STATUS, /'origem'/, "o 036 nao devolve `origem` em comentarios_publicados");
  // ...e a skill precisa mostra-lo e traduzi-lo. Sem isso a lista de remocao do RF-41 mistura
  // o que a campanha publicou com o comentario que a conta ja tinha no ar (contrato #180).
  has(s, /\|\s*Origem\s*\|/, "a tabela da lista de remocao nao tem coluna Origem");
  has(s, /\{origem\}/, "a tabela nao imprime o campo origem");
  has(s, /ja_estava_no_ar/, "nao traduz o valor ja_estava_no_ar");
  has(s, /não publicou nada|nao publicou nada/i, "nao diz que nesse caso a campanha nao publicou");
});

t("58 BUG-06: o motivo do passo PULADO tem onde aparecer, e os quatro sao traduzidos", () => {
  const s = STATUS.slice(STATUS.indexOf("`PULADOS-E-DESCARTES`"), STATUS.indexOf("`RESPOSTAS-AOS-COMENTARIOS`"));
  has(s, /\{motivo/, "a secao cita pulados_por_motivo como fonte mas nao imprime o motivo");
  for (const m of ["sem_post_elegivel", "perfil_nao_encontrado", "opt_out", "sem_idioma"])
    has(s, new RegExp("li_engage:" + m), `motivo de pulo sem tratamento no status: ${m}`);
  // e a base tem de traduzir os dois que nao tinham traducao em lugar nenhum
  has(UX, /li_engage:perfil_nao_encontrado/, "a base nao traduz perfil_nao_encontrado");
  has(UX, /li_engage:sem_idioma/, "a base nao traduz sem_idioma");
});

t("59 BUG-08: a tabela de cotas nao imprime booleano cru", () => {
  const s = STATUS.slice(STATUS.indexOf("`COTAS-POR-PERFIL`"));
  const linhas = s.split("\n").filter((l) => l.startsWith("> |")).join("\n");
  ok(!/\{janela_aberta_agora\}/.test(linhas), "a celula Janela imprime o booleano cru");
  ok(!/\{ativa\}/.test(linhas), "a celula Situacao imprime o booleano cru");
  has(s, /Aberta agora/, "nao da o rotulo textual da janela aberta");
  has(s, /Conectado/, "nao da o rotulo textual do perfil conectado");
});

t("60 BUG-09: 'Le respostas?' nao e so um glifo", () => {
  const linhas = CRIAR.split("\n").filter((l) => /\|\s*(Sim|Não|✅|⚠️)\s*\|?\s*$/.test(l));
  for (const l of linhas)
    ok(!/\|\s*✅\s*\|?\s*$/.test(l), `celula com ✅ sozinho, sem a palavra: "${l.trim()}"`);
  has(CRIAR, /Sim ✅/, "nao usa a forma com palavra na tabela de remetentes");
});

t("61 BUG-07: adicionar-leads avisa do ato publico antes de matricular gente nova", () => {
  for (const re of [/comentar um post|comentário/i, /permanente/i, /visit/i])
    has(ADICIONAR, re, `a skill de adicionar leads nao fala do aquecimento: ${re}`);
  // o aviso tem de vir ANTES do confirm, como o bloqueio ja vem
  const iAviso = ADICIONAR.search(/### 3b/);
  const iConfirm = ADICIONAR.search(/### 6\. Confirmar/);
  ok(iAviso > 0 && iConfirm > 0 && iAviso < iConfirm, "o aviso de aquecimento nao vem antes do confirm");
  ok(!/\{visita\.teto\}[^]{0,400}30\/15\/8/.test(ADICIONAR), "cita os tetos de cor em vez de ler da conta");
  has(ADICIONAR, /\{comentario\.teto\}/, "nao le o teto do perfil (le de cor)");
});

// ── regressoes do review de 2026-10-01 (codereview.md) ------------------------

t("62 M1: o bloco de volume diz que 'feitos' nao e 'a campanha publicou' quando ha item herdado", () => {
  // Decisao escrita do review: `volume.comentario.concluidos` CONTINUA contando a linha herdada,
  // porque o passo de fato terminou - quem separa e a lista de remocao, pelo `origem`. Sem a frase
  // abaixo, a mesma tela mostra "3 comentarios" no volume e denominador 2 na taxa, sem explicacao.
  const s = STATUS.slice(STATUS.indexOf("`ENGAJAMENTO-VOLUME`"), STATUS.indexOf("`COMENTARIOS-PUBLICADOS`"));
  has(s, /ja_estava_no_ar/, "o bloco de volume nao manda contar os itens herdados da lista");
  has(s, /não publicou nada|nao publicou nada/i, "nao diz que no item herdado a campanha nao publicou");
  // \s+ e nao um espaco: a frase pode quebrar linha no meio ("taxa de\nresposta"), e um regex
  // que assume a quebra reprova texto certo - foi o que aconteceu na primeira rodada desta asercao.
  has(s, /taxa\s+de\s+resposta|taxa_de_resposta/i, "nao liga a diferenca ao numero da taxa, que e onde ela aparece");
});

// ── placar, com guarda de contagem (contrato #48) -----------------------------
const ESPERADAS = 62;
const total = pass + fails.length;
console.log(`\n${pass}/${ESPERADAS} PASS`);
if (total !== ESPERADAS) {
  console.log(`SUITE INCOMPLETA: rodaram ${total} de ${ESPERADAS} asercoes. Nao leia como placar.`);
  process.exit(1);
}
if (fails.length) { console.log("FALHARAM:\n - " + fails.join("\n - ")); process.exit(1); }
