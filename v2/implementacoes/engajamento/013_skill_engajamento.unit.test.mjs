// =============================================================================
// Testes da skill /engajamento (tarefa 9.0)
//
// O QUE ISTO TESTA, JA QUE SKILL NAO E CODIGO
// A skill e um texto que outro modelo vai seguir. Nao da para "executa-la" aqui,
// mas da para testar as INVARIANTES que, se quebrarem, produzem exatamente os
// danos que esta feature nao pode ter:
//   - uma promessa de desfazer (o RF-11 saiu do escopo: a reacao e PERMANENTE);
//   - um resumo de ativacao sem o aviso de irreversibilidade (RF-16);
//   - um "parar" que nao diz quantas reacoes ficam no ar (RF-10);
//   - jargao tecnico vazando no texto do usuario (RF-17);
//   - um bloco de mensagem citado na SKILL.md que nao existe no reference;
//   - e a que mais dou valor: um `motivo`/`aviso` inventado, ou um aviso que o
//     BANCO emite e a skill nao ensina a traduzir. Estes dois sao verificados
//     contra o SQL de producao (008/011), nao contra uma copia - e a licao do
//     contrato #77: quando a asercao e sobre o que OUTRO componente produz, o
//     fixture tem de vir de la.
//
// Rodar:  node 013_skill_engajamento.unit.test.mjs
// =============================================================================
import { readFileSync, readdirSync, existsSync, writeFileSync, mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, "..", "..", "..");                       // raiz do repo
const SKILLDIR = join(ROOT, "plugins", "outbound-campaigns", "skills", "engajamento");
const PLUGIN = join(ROOT, "plugins", "outbound-campaigns");

// Normaliza o fim de linha NA LEITURA. O git guarda estes arquivos em LF, mas um
// checkout Windows com core.autocrlf=true os escreve em CRLF - e toda asercao
// ancorada em "\n" (frontmatter, falas do usuario) reprovava uma skill correta.
// Normalizar aqui vale para qualquer checkout; o canario 41 prova que continua.
const lf = (s) => s.replace(/\r\n?/g, "\n");
const read = (p) => lf(readFileSync(p, "utf8"));
const SKILL = read(join(SKILLDIR, "SKILL.md"));
const RECEITAS = read(join(SKILLDIR, "references", "receitas-engajamento.md"));
const MSG = read(join(SKILLDIR, "references", "mensagens-engajamento.md"));
const CMD = read(join(PLUGIN, "commands", "engajamento.md"));
const PLUGINJSON = read(join(PLUGIN, ".claude-plugin", "plugin.json"));
const PLUGINREADME = read(join(PLUGIN, "README.md"));
const BASE = read(join(PLUGIN, "skills", "motor-outbound-base", "SKILL.md"));
// as duas fontes de verdade do contrato (SQL de producao):
const SQL_OPS = read(join(HERE, "011_ob_eng_ops.sql"));
const SQL_LOAD = read(join(HERE, "008_ob_eng_load_targets.sql"));
// a view alimenta o bloco de saude do status: left_today, used_today, sender_active...
const SQL_VIEW = read(join(HERE, "002_ob_eng_health_view.sql"));

// ── harness -------------------------------------------------------------------
let pass = 0; const fails = [];
function t(nome, fn) {
  try { fn(); pass++; } catch (e) { fails.push(`${nome}: ${e.message}`); }
}
const ok = (cond, msg) => { if (!cond) throw new Error(msg); };
const has = (txt, re, msg) => ok(re.test(txt), msg);

// O texto que o USUARIO le sao as linhas de citacao (`> `) do reference de
// mensagens. Separa-las e o que permite proibir jargao ali sem proibir na
// tabela "Nunca diga", que precisa citar o jargao para bani-lo.
const FALAS = MSG.split("\n").filter((l) => /^\s*>/.test(l)).join("\n");
ok(FALAS.length > 800, "harness: nao achei as falas do usuario no reference de mensagens");

// Os detectores ficam declarados UMA vez e sao usados pela asercao e pelo canario
// (39/40): duas copias divergiriam, e a que ficasse frouxa seria justamente a que
// olha o texto de verdade.
const PROMESSAS = [
  // "eu NAO consigo descurtir daqui" e a frase certa; "consigo descurtir" e a proibida.
  /(?<!não )(?<!nao )\b(vou|posso|consigo|consegui)\s+(desfazer|descurtir|remover a (curtida|reação))/i,
  /\b(revertid|desfeit|removid)a?s?\b(?![^.]*não)/i,
  /\b(removi|desfiz|descurti|reverti)\b/i,
  /\bcancelei\b/i,
];
const JARGAO = [/dry[- ]run/i, /enrollment/i, /\bledger\b/i, /\btick\b/i, /\bRPC\b/,
  /ob_eng_/, /jsonb/i, /\buuid\b/i, /\bSQL\b/, /\bcron\b/i, /\bpolling\b/i, /Discord/i];

// ── 1. Arquivos, gatilhos e registro no plugin --------------------------------
t("01 SKILL.md tem frontmatter com name: engajamento", () => {
  has(SKILL, /^---\nname: engajamento\n/, "frontmatter ausente ou com outro nome");
  has(SKILL, /description: >-/, "description ausente");
});

t("02 a description dispara TAMBEM na operacao, nao so na criacao", () => {
  const d = SKILL.split("---")[1];
  for (const g of [/status\s+do engajamento/i, /parar o engajamento/i, /curtir/i, /reagir/i])
    has(d, g, `gatilho ausente na description: ${g}`);
});

t("03 a description delimita a fronteira (nao e campanha, nao e comentario)", () => {
  const d = SKILL.split("---")[1];
  has(d, /criar-campanha-outbound/, "nao aponta a skill de campanha");
  has(d, /comentar/i, "nao diz que comentario e a v2");
});

t("04 o comando /engajamento existe, com frontmatter completo", () => {
  has(CMD, /^---\ndescription: .+/m, "sem description");
  has(CMD, /argument-hint:/, "sem argument-hint");
  has(CMD, /skill \*\*engajamento\*\*/, "o comando nao invoca a skill");
});

t("05 o plugin registra a skill (version, keywords, README)", () => {
  const j = JSON.parse(PLUGINJSON);
  // comparar como NUMERO: em string, "0.10.0" < "0.4.0" e a suite reprovaria na v0.10
  const [maj, min] = j.version.split(".").map(Number);
  ok(maj > 0 || min >= 4, `version nao subiu: ${j.version}`);
  ok(j.keywords.includes("engajamento"), "keyword engajamento ausente");
  has(PLUGINREADME, /`\/engajamento`/, "README do plugin nao lista o comando");
});

t("06 a skill-base cita TODAS as skills de tarefa que existem no disco", () => {
  // NAO ancorar na frase colada: a lista cresce. O `lista-cold-call` (plugin
  // 0.6.0) entrou entre "engajamento" e "carregam", e a regex antiga
  // (/engajamento carregam ELA PRIMEIRO/) reprovou uma base CORRETA - acusando
  // "a base nao cita a skill nova" justamente quando ela passou a citar.
  // Cobrar o que a asercao quer dizer: cada skill de tarefa do disco esta
  // nomeada na base, e a base ainda manda carrega-la primeiro.
  const tarefas = readdirSync(join(PLUGIN, "skills"), { withFileTypes: true })
    .filter((d) => d.isDirectory() && d.name !== "motor-outbound-base")
    .map((d) => d.name);
  ok(tarefas.length >= 6, `so achei ${tarefas.length} skills de tarefa no disco (esperado >= 6)`);
  for (const nome of tarefas) ok(BASE.includes(nome), `a base nao cita a skill ${nome}`);
  has(BASE, /carregam ELA PRIMEIRO/, "a base nao manda as skills de tarefa carrega-la primeiro");
});

// ── 2. Skill fina: carrega a base, nao duplica contrato -----------------------
t("07 manda carregar motor-outbound-base ANTES de tudo", () => {
  const antes = SKILL.indexOf("motor-outbound-base");
  ok(antes > 0 && antes < SKILL.indexOf("# Fluxo de criação"), "a base nao e carregada no inicio");
});

t("08 aponta a regra de linguagem (como-falar-com-usuario.md)", () => {
  has(SKILL, /como-falar-com-usuario\.md/, "nao referencia a UX obrigatoria");
});

t("09 a SKILL.md nao carrega SQL: o bastidor vive no reference", () => {
  ok(!/```sql/i.test(SKILL), "ha bloco SQL na SKILL.md - ela deixou de ser fina");
  ok(/```sql/i.test(RECEITAS), "o reference de receitas perdeu o SQL");
});

// ── 3. A regra que nao se negocia: a reacao e permanente ----------------------
t("10 a SKILL.md declara que NAO existe desfazer", () => {
  has(SKILL, /não existe desfazer|Não desfaz reação/i, "a regra de irreversibilidade sumiu");
  has(SKILL, /permanente/i, "nao diz que a reacao e permanente");
});

t("11 exige o aviso de irreversibilidade no resumo de ativacao (RF-16)", () => {
  has(SKILL, /não poderão ser desfeitas|aviso_irreversibilidade/, "o resumo pode sair sem o aviso");
  has(MSG, /⛔ \*\*obrigatório:\*\* o parágrafo de irreversibilidade/, "o bloco nao marca o paragrafo como obrigatorio");
});

t("12 exige dizer quantas reacoes ficam no ar ao parar (RF-10)", () => {
  has(SKILL, /continuam no ar|reações \*\*continuam/i, "a SKILL.md nao exige o numero");
  has(MSG, /reacoes_no_ar\}? reações já feitas continuam no ar|\{reacoes_no_ar\}/, "o bloco PARAR nao traz o numero");
});

t("13 o pedido de desfazer devolve recusa clara + lista (9.3b)", () => {
  const bloco = MSG.slice(MSG.indexOf("`PEDIDO-DESFAZER`"));
  has(bloco, /remoção automática não está disponível/i, "sem a recusa clara");
  has(bloco, /post_url\}/, "sem a lista de publicacoes");
  has(bloco, /conta_nome\}/, "sem o perfil que curtiu - so ele consegue descurtir");
  has(bloco, /LGPD/, "sem o aviso de LGPD (remover antes de apagar o cadastro)");
});

t("14 nenhuma fala promete reversao", () => {
  for (const re of PROMESSAS) {
    const m = FALAS.match(re);
    ok(!m, `fala com promessa de reversao: ${m && m[0]}`);
  }
});

t("15 todo bloco citado na SKILL.md existe no reference de mensagens", () => {
  const SQLKW = new Set(["UPDATE", "INSERT", "DELETE", "SELECT", "NULL", "JSON", "CSV", "LGPD", "SQL"]);
  const citados = new Set([...SKILL.matchAll(/`([A-Z][A-Z-]{3,})`/g)]
    .map((m) => m[1]).filter((x) => !SQLKW.has(x)));
  const faltando = [...citados].filter((b) => !MSG.includes("`" + b + "`"));
  ok(faltando.length === 0, `bloco citado e inexistente: ${faltando.join(", ")}`);
  ok(citados.size >= 10, `poucos blocos citados (${citados.size}) - a SKILL.md perdeu referencias`);
});

// ── 4. Sequencia e RPCs -------------------------------------------------------
const RPCS = ["ob_eng_create_routine", "ob_eng_load_targets", "ob_eng_activate",
  "ob_eng_status", "ob_eng_stop", "ob_eng_edit_routine", "ob_eng_edit_accounts", "ob_eng_edit_leads"];

t("16 o reference cobre as oito RPCs de operacao", () => {
  const faltando = RPCS.filter((r) => !RECEITAS.includes(r));
  ok(faltando.length === 0, `RPC nao documentada: ${faltando.join(", ")}`);
});

t("17 nao ha vestigio da RPC de desfazer (ela nao existe e nao pode existir)", () => {
  for (const txt of [SKILL, RECEITAS, MSG, CMD])
    ok(!/ob_eng_undo/.test(txt), "ob_eng_undo citada - RF-11 esta fora do escopo");
});

t("18 a ordem criar -> carregar -> ativar esta explicita NO CORPO do fluxo", () => {
  // medir do "# Fluxo de criacao" para baixo: no topo ha a tabela-resumo das fases, que
  // ja lista as tres em ordem — a asercao passaria mesmo com o corpo embaralhado.
  const corpo = SKILL.slice(SKILL.indexOf("# Fluxo de criação"));
  const i = (s) => corpo.indexOf(s);
  ok(i("ob_eng_create_routine") > 0 && i("ob_eng_create_routine") < i("ob_eng_load_targets"),
    "no corpo do fluxo, a carga aparece antes da criacao");
  ok(i("ob_eng_load_targets") < i("ob_eng_activate"), "no corpo do fluxo, ativar aparece antes de carregar");
  ok(corpo.indexOf("## Fase 5") < corpo.indexOf("## Fase 6"), "as fases sairam de ordem");
});

t("19 os tres significados de p_lead_ids estao documentados", () => {
  const s = RECEITAS.slice(RECEITAS.indexOf("## §4"));
  has(s, /NULL::uuid\[\]/, "falta o caso da campanha inteira");
  has(s, /'\{\}'::uuid\[\]/, "falta o caso inerte (so redistribuir)");
  has(s, /uma lista de ids/i, "falta o caso da lista");
});

t("20 TODA escrita e documentada com simulacao antes, nao so duas", () => {
  // as sete que escrevem; ob_eng_status e leitura e nao entra
  for (const fn of RPCS.filter((r) => r !== "ob_eng_status")) {
    const i = RECEITAS.indexOf(fn);
    ok(i > 0, `${fn} nao esta no reference`);
    const trecho = RECEITAS.slice(i, i + 1400);
    ok(/true/.test(trecho), `${fn} documentada sem a chamada de simulacao`);
  }
  has(SKILL, /Simule → mostre → confirme → aplique/, "a regra do par simular/aplicar sumiu");
  has(RECEITAS, /`p_dry_run => true` simula e \*\*não escreve\*\*/, "sumiu a regra do par no topo");
});

t("21 escrita direta em ob_eng_* e proibida, com uma excecao rotulada", () => {
  has(RECEITAS, /Nunca\*\* dê `INSERT`\/`UPDATE`\/`DELETE`/, "falta a proibicao");
  const upd = [...RECEITAS.matchAll(/UPDATE public\.ob_eng_\w+/g)];
  ok(upd.length === 1, `UPDATE direto em ${upd.length} lugares - so a emergencia pode ter um`);
  has(RECEITAS, /Parada de emergência[\s\S]{0,400}UPDATE public\.ob_eng_routines/,
    "o unico UPDATE nao esta na secao de emergencia");
});

t("22 o projeto alvo e o nearsmart, e so ele", () => {
  has(RECEITAS, /pbvjsixlqnuzcnqahbxu/, "projeto nao declarado");
  ok(!/[a-z]{20}\.supabase\.co/.test(RECEITAS.replace(/pbvjsixlqnuzcnqahbxu/g, "")),
    "ha outro projeto citado");
});

// ── 5. Supressao (RF-09) ------------------------------------------------------
t("23 supressao e incondicional: nao existe 'mandar mesmo assim'", () => {
  has(SKILL, /não existe "mandar mesmo assim"/, "a SKILL.md abre brecha na supressao");
  has(MSG, /nunca ofereça "mandar mesmo assim"/, "o bloco de carga abre brecha");
  has(RECEITAS, /incondicionais.*RF-09|RF-09.*incondicionai?s/s, "o reference nao marca como incondicional");
});

t("24 o resumo de carga lista os cinco motivos de exclusao", () => {
  const b = MSG.slice(MSG.indexOf("`RESUMO-CARGA`"), MSG.indexOf("`ROTINA-NO-AR`"));
  for (const m of [/Empresa bloqueada/, /Pediu para não receber/, /Já respondeu/,
    /Sem LinkedIn/, /repetida/])
    has(b, m, `motivo ausente no resumo: ${m}`);
});

// ── 6. CSV: server-side, sem matricula ---------------------------------------
t("25 o CSV entra pelo endpoint, com campanha nula e canal linkedin", () => {
  const s = RECEITAS.slice(RECEITAS.indexOf("## §2"), RECEITAS.indexOf("## §3"));
  has(s, /"campaign_id":null/, "create-upload sem campaign_id nulo (matricularia numa campanha)");
  has(s, /"channels":"linkedin"/, "canal errado - o CSV precisa exigir LinkedIn");
  has(s, /Nunca leia o CSV/i, "falta a proibicao de ler o arquivo");
});

t("26 o CSV NAO chama confirm (quem coloca na rotina e a carga)", () => {
  const s = RECEITAS.slice(RECEITAS.indexOf("## §2"), RECEITAS.indexOf("## §3"));
  has(s, /Não\*\* chame `confirm`|não chame `confirm`/i, "sem a proibicao de matricular");
});

t("27 a skill reproduz o bloco canonico de CSV em vez de inventar um", () => {
  has(SKILL, /bloco canônico de `csv-leads\.md`/, "nao reusa o formato canonico de CSV");
  has(SKILL, /`sql-receitas\.md §0b`/, "nao reusa o picker canonico de campanha");
});

// ── 7. Linguagem: sem jargao, sem cor, com rotulo -----------------------------
t("28 nenhuma fala do usuario contem jargao tecnico", () => {
  for (const re of JARGAO) {
    const m = FALAS.match(re);
    ok(!m, `jargao na fala do usuario: ${m && m[0]}`);
  }
});

t("29 a saida nao depende de cor e rotula os estados por escrito", () => {
  has(MSG, /sem depender de cor/i, "falta a regra de acessibilidade");
  has(MSG, /rotulad/i, "falta a regra de rotular numeros/estados");
});

t("30 os blocos de borda da 9.4 existem", () => {
  for (const b of ["SEM-POST", "TETO-ATINGIDO", "CONTA-INDISPONIVEL", "AVISO-MERCADO",
    "FORA-DA-JANELA", "SEM-PESSOA-VALIDA"])
    has(MSG, new RegExp("## `" + b + "`"), `bloco de borda ausente: ${b}`);
});

t("31 'sem acao' e situacao, nunca erro (RF-15)", () => {
  has(SKILL, /"Sem ação" não é erro/, "a SKILL.md nao traz o RF-15");
  has(MSG, /Não é erro/i, "as bordas nao dizem que nao e erro");
});

t("32 o relatorio de status tem os quatro blocos do RF-14", () => {
  const b = MSG.slice(MSG.indexOf("`RELATORIO-STATUS`"), MSG.indexOf("`POR-QUE-PARADA`"));
  for (const n of [/\*\*1\. Andamento/, /\*\*2\. Volume/, /\*\*3\. O que foi curtido/, /\*\*4\. Saúde/])
    has(b, n, `bloco do status ausente: ${n}`);
  has(b, /lista para remoção manual/i, "o detalhe por pessoa nao e apresentado como lista de remocao");
  has(b, /detalhe_truncado/, "nao trata lista cortada - cortar em silencio deixa curtida invisivel");
});

// ── 8. Parar em dois gestos, e a rotina que ja esta no ar ---------------------
t("33 parar tem dois gestos e o default e o reversivel", () => {
  has(SKILL, /pausar/, "sem o gesto reversivel");
  has(SKILL, /encerrar/, "sem o gesto definitivo");
  has(RECEITAS, /'pausar'\)\);.*simula \(default: pausar\)|default: pausar/, "o default nao esta declarado");
  has(SKILL, /pergunt\w+ qual/i, "a skill nao pergunta qual dos dois");
});

t("34 mexer em rotina no ar exige confirmacao explicita", () => {
  has(RECEITAS, /rotina_no_ar_dispara_no_proximo_ciclo[\s\S]{0,400}confirmação explícita/i,
    "o reference nao exige confirmacao");
  has(MSG, /## `ROTINA-NO-AR`/, "sem o bloco de aviso");
});

// ── 9. Contrato contra o SQL DE PRODUCAO (o que mais importa) -----------------
const nomesNoSql = (re, ...fontes) => {
  const s = new Set();
  for (const f of fontes) for (const m of f.matchAll(re)) s.add(m[1]);
  return s;
};
const MOTIVOS_SQL = nomesNoSql(/'motivo',\s*'([a-z_]+)'/g, SQL_OPS, SQL_LOAD);
const AVISOS_SQL = nomesNoSql(/to_jsonb\('([a-z_]+)'::text\)/g, SQL_OPS, SQL_LOAD);
// Avisos DINAMICOS: `to_jsonb(('carga_recusada:' || motivo)::text)`. Eles nao casam no
// padrao de literal fixo acima, e sao justamente os que dizem "sua edicao nao fez nada".
const AVISOS_PREFIXO = nomesNoSql(/to_jsonb\(\('([a-z_]+):'/g, SQL_OPS, SQL_LOAD);

t("35 todo campo citado no reference e uma CHAVE que o SQL de producao devolve", () => {
  ok(MOTIVOS_SQL.size >= 15, `li poucos motivos do SQL (${MOTIVOS_SQL.size}) - a leitura falhou`);
  // CHAVES, nao literais quaisquer. A versao anterior pegava qualquer string minuscula
  // do plpgsql ('pausar', 'active', trechos de sugestao...), entao um campo INEXISTENTE
  // passava so por coincidir com uma palavra solta - foi assim que `conta_nome` dentro
  // de publicacoes[] (que nao existia) passou no review. Chave e o que vem seguido de
  // virgula dentro de um jsonb_build_object.
  const CHAVES = nomesNoSql(/'([a-z][a-z_]{3,})',/g, SQL_OPS, SQL_LOAD, SQL_VIEW);
  ok(CHAVES.size >= 60, `li poucas chaves do SQL (${CHAVES.size}) - a leitura falhou`);
  const citados = [...new Set([...RECEITAS.matchAll(/`([a-z][a-z_]{5,})`/g)].map((m) => m[1]))];
  // nomes de ferramenta/endpoint, que nao saem de retorno de RPC
  const FERRAMENTA = new Set(["execute_sql", "pbvjsixlqnuzcnqahbxu", "upload_url", "process",
    "confirm", "create-upload", "batch_label", "storage_path"]);
  const inventados = citados.filter((c) => !CHAVES.has(c) && !MOTIVOS_SQL.has(c)
    && !AVISOS_SQL.has(c) && !AVISOS_PREFIXO.has(c) && !FERRAMENTA.has(c)
    && !c.startsWith("ob_") && !c.startsWith("p_") && !c.startsWith("li_")
    && !c.startsWith("block_") && !c.startsWith("email_") && !c.startsWith("linkedin_"));
  ok(inventados.length === 0, `campo citado que o banco nao devolve: ${inventados.join(", ")}`);
});

t("35b todo parametro `p_*` citado no reference existe na assinatura da funcao", () => {
  // o filtro do teste 35 dispensa `p_*` para nao acusar o proprio nome do argumento;
  // sem esta asercao, nenhum parametro seria conferido contra o banco.
  const PARAMS = new Set([...(SQL_OPS + SQL_LOAD).matchAll(/^\s{2}(p_[a-z_]+)\s+\w/gm)].map((m) => m[1]));
  ok(PARAMS.size >= 15, `li poucos parametros do SQL (${PARAMS.size}) - a leitura falhou`);
  const citados = [...new Set([...RECEITAS.matchAll(/\b(p_[a-z_]+)\b/g)].map((m) => m[1]))];
  ok(citados.length >= 10, `poucos parametros citados no reference (${citados.length})`);
  const inventados = citados.filter((c) => !PARAMS.has(c));
  ok(inventados.length === 0, `parametro inexistente citado: ${inventados.join(", ")}`);
});

t("36 as recusas que a skill PRECISA traduzir estao todas cobertas", () => {
  for (const m of ["sem_conta_disponivel", "sem_alvo", "duracao_vencida", "rotina_encerrada",
    "sem_origem", "nome_duplicado", "sem_conta_restante", "rotina_encerrada_com_orfaos"]) {
    ok(MOTIVOS_SQL.has(m), `o SQL nao tem mais o motivo ${m} - o reference esta desatualizado`);
    ok(RECEITAS.includes(m), `recusa sem traducao na skill: ${m}`);
  }
});

t("37b os avisos DINAMICOS (prefixo + motivo colado) tambem tem traducao", () => {
  // `carga_recusada:<motivo>` e `redistribuicao_recusada:<motivo>` sao os dois que
  // significam "a edicao devolveu ok:true e nao fez nada". Uma lista de nomes fixos
  // nunca os encontra - e era exatamente o caso deles.
  ok(AVISOS_PREFIXO.size >= 2, `li poucos avisos dinamicos (${AVISOS_PREFIXO.size})`);
  const semTraducao = [...AVISOS_PREFIXO].filter((a) => !RECEITAS.includes(a));
  ok(semTraducao.length === 0, `aviso dinamico sem traducao: ${semTraducao.join(", ")}`);
  has(RECEITAS, /são \*\*prefixos\*\*/, "o reference nao diz que sao prefixos (comparar o nome inteiro falha)");
});

t("37 TODO aviso que o banco emite tem traducao na skill (nao engolir aviso)", () => {
  ok(AVISOS_SQL.size >= 18, `li poucos avisos do SQL (${AVISOS_SQL.size}) - a leitura falhou`);
  const semTraducao = [...AVISOS_SQL].filter((a) => !RECEITAS.includes(a));
  ok(semTraducao.length === 0, `aviso do banco sem traducao no §8b: ${semTraducao.join(", ")}`);
});

t("38 os seis tipos de reacao do CHECK do banco estao na tabela da skill", () => {
  const check = SQL_OPS + read(join(HERE, "001_ob_eng_schema.sql"));
  const tipos = [...new Set([...check.matchAll(/'(linkedin_(?:like|celebrate|support|love|insightful|funny))'/g)]
    .map((m) => m[1]))];
  ok(tipos.length === 6, `esperava 6 tipos de reacao no SQL, li ${tipos.length}`);
  const faltando = tipos.filter((x) => !RECEITAS.includes(x));
  ok(faltando.length === 0, `reacao suportada e nao oferecida ao usuario: ${faltando.join(", ")}`);
});

// ── 9b. Um por achado do review da 9.0 (cada um foi um caminho real) ----------
t("39b uma RECUSA nunca autoriza ativar: resolver o motivo nao substitui o resumo", () => {
  // C1 do review: "prazo vencido -> aumento para 14 dias?" -> "14" e resposta sobre
  // duracao, nao "sim" de ativacao. Sem esta regra a skill ativa com um numero.
  has(SKILL, /Uma recusa nunca substitui o resumo/i, "a SKILL.md nao fecha o atalho da recusa");
  has(SKILL, /simule de novo[\s\S]{0,90}RESUMO-ATIVACAO[\s\S]{0,60}"sim"/i,
    "nao manda voltar ao resumo depois de resolver a recusa");
  has(MSG, /não\*\* é autorização para colocar no ar|não\*\* é autorizacao/i,
    "o bloco RECUSAS nao avisa que o numero de dias nao autoriza");
});

t("39c RELIGAR e um gesto proprio, e passa pela Fase 6 inteira", () => {
  // C2: religar recomeca atos publicos e nao existia como fase - a obrigacao do
  // resumo so estava escrita dentro do fluxo de criacao.
  has(SKILL, /## Religar uma rotina parada/, "nao ha secao de religar");
  const s = SKILL.slice(SKILL.indexOf("## Religar uma rotina parada"));
  has(s, /RESUMO-ATIVACAO/, "religar nao exige o resumo");
  has(s, /Nunca religue direto/i, "religar nao proibe o atalho");
});

t("39d o perfil que curtiu sai da PUBLICACAO, nunca da conta atribuida hoje", () => {
  // C3: `conta_atribuida_nome` muda numa redistribuicao; mandar descurtir por ele
  // nao funciona, e so quem curtiu consegue descurtir.
  has(RECEITAS, /conta_atribuida_nome/, "o reference nao distingue as duas contas");
  for (const bloco of ["RELATORIO-STATUS", "PEDIDO-DESFAZER"]) {
    const b = MSG.slice(MSG.indexOf("`" + bloco + "`"), MSG.indexOf("`" + bloco + "`") + 2500);
    has(b, /publicacoes\[\]\.conta_nome/, `${bloco} nao usa o nome de quem curtiu`);
    ok(!/\{conta_nome\}/.test(b), `${bloco} ainda imprime o conta_nome do lead`);
  }
});

t("39e o horario do resumo vem do mercado de CADA conta, nao da rotina", () => {
  // M1: o `resumo` nao traz janela nenhuma, e `configuracao.fuso` e o mercado da
  // ROTINA - um rotulo. Preenchido com ele, o resumo mente sobre quando o ato sai.
  has(RECEITAS, /O horário NÃO vem no resumo/i, "o reference nao avisa que o resumo nao traz janela");
  has(RECEITAS, /mercado de \*\*cada conta\*\*|`market` de cada item/i, "nao manda buscar por conta");
  has(MSG, /o horário é de quem reage, não do público/i, "o bloco nao marca o horario como do perfil");
});

t("39f o CSV cru sai do Storage mesmo sem `confirm` (LGPD)", () => {
  // M2: e o confirm que apaga o arquivo; nesta skill ele nao roda.
  const s = RECEITAS.slice(RECEITAS.indexOf("## §2"), RECEITAS.indexOf("## §3"));
  has(s, /action[^\n]{0,4}:[^\n]{0,4}cleanup/, "nao manda apagar o arquivo cru");
  has(s, /LGPD/, "nao diz por que apagar");
});

t("39g DESLIGAR o filtro numa rotina no ar exige um sim a parte", () => {
  // M4: e a unica barreira antes de um ato publico e permanente.
  const s = SKILL.slice(SKILL.indexOf("## Editar em andamento"));
  has(s, /DESLIGAR o filtro/i, "editar nao trata o desligamento do filtro");
  has(s, /"sim" à parte|exige um "sim"/i, "desligar o filtro nao exige confirmacao propria");
});

t("39h publicacoes antigas e decisao do usuario, nao default silencioso", () => {
  // M5: com backfill >= 1 a primeira curtida pode cair num post de meses atras.
  has(SKILL, /Publicações antigas/, "a Fase 3 nao pergunta sobre publicacoes antigas");
  has(SKILL, /primeira curtida pode cair\s*\n?\s*num post de meses atrás/i,
    "nao explica o que o valor decide");
});

t("39i trava de ano vigente: a skill diz que post de ano anterior nunca e curtido", () => {
  // 2026-09-11: a edge e o tick recusam post de antes de 1o de janeiro
  // (ob_eng_post_min_posted_at). Sem este texto a skill prometeria "1 publicacao antiga"
  // a quem so publicou em anos anteriores, e a rotina ficaria parada sem explicacao.
  has(SKILL, /ano corrente/i, "a Fase 3 nao diz que o limite e o ano corrente");
  has(SKILL, /antes de 1º de janeiro[^\n]*nunca/i, "nao diz que post de ano anterior nunca e curtido");
});

// ── 10. Canarios: os dois detectores TEM de disparar em texto ruim ------------
// Sem isto, um regex quebrado (ou um lookbehind bom demais) daria verde para
// sempre - e o verde estaria medindo o proprio regex, nao a skill.
t("39 canario: o detector de promessa de reversao dispara em texto ruim", () => {
  for (const linha of [
    "> Pronto, eu removi a curtida daquele post.",
    "> Posso desfazer as reações se você quiser.",
    "> Beleza, cancelei e as curtidas foram revertidas.",
    "> Desfiz as três curtidas.",
  ]) ok(PROMESSAS.some((re) => re.test(linha)), `detector nao pegou: ${linha}`);
  // e a frase CERTA (negada) nao pode ser acusada
  ok(!PROMESSAS.some((re) => re.test("> eu não consigo descurtir daqui")),
    "falso positivo na frase honesta de recusa");
});

t("40 canario: o detector de jargao dispara em fala com jargao", () => {
  for (const linha of ["> rodei o dry-run da carga", "> o ledger tem 3 linhas",
    "> avisei no Discord", "> o tick roda a cada 10 minutos"])
    ok(JARGAO.some((re) => re.test(linha)), `detector de jargao nao pegou: ${linha}`);
});

// ── 11. Um por achado do QA de 2026-09-11 (bugs.md) ---------------------------
t("41 canario: a leitura normaliza CRLF, e o frontmatter casa (BUG-01)", () => {
  // Sem isto a suite so reprova num checkout Windows: numa maquina em LF, reverter a
  // normalizacao continuaria verde. O arquivo temporario em CRLF reprova em qualquer uma.
  const dir = mkdtempSync(join(tmpdir(), "eng13-"));
  try {
    const f = join(dir, "crlf.md");
    writeFileSync(f, "---\r\nname: engajamento\r\ndescription: >-\r\n  x\r\n---\r\n> fala\r\n");
    const txt = read(f);
    ok(!txt.includes("\r"), "sobrou \\r depois da leitura");
    has(txt, /^---\nname: engajamento\n/, "frontmatter em CRLF nao casa - a asercao 01 reprovaria no Windows");
    ok(txt.split("\n").filter((l) => /^\s*>/.test(l)).join("") === "> fala", "a fala em CRLF nao foi separada");
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

// Atalho de ativacao: frase que emenda "estender o prazo" com "ativar". A resposta
// sobre os dias nao e o "sim" (#103); o caminho e voltar ao RESUMO-ATIVACAO inteiro.
const ATALHO_ATIVACAO = [
  /\be\s+(re)?ativar\s+em\s+seguida\b/i,
  /\b(estend\w*|aument\w*)\b[^.;\n]{0,60}\be\s+((re)?ativar\b|coloc\w*\s+no\s+ar\b)/i,
];

t("42 nenhum texto da skill emenda 'estender o prazo' com 'ativar' (BUG-03, #103)", () => {
  for (const [nome, txt] of [["SKILL.md", SKILL], ["receitas", RECEITAS], ["mensagens", MSG], ["comando", CMD]])
    for (const re of ATALHO_ATIVACAO) {
      const m = txt.match(re);
      ok(!m, `${nome} encurta a volta a ativacao: "${m && m[0]}"`);
    }
  // e o lado positivo: as duas recusas mandam de volta ao resumo inteiro
  const s4 = RECEITAS.slice(RECEITAS.indexOf("## §4"), RECEITAS.indexOf("## §5"));
  const s5 = RECEITAS.slice(RECEITAS.indexOf("## §5"), RECEITAS.indexOf("## §6"));
  has(s4, /rotina_encerrada[\s\S]{0,400}RESUMO-ATIVACAO/, "a recusa rotina_encerrada nao manda ao resumo");
  has(s5, /duracao_vencida[\s\S]{0,300}RESUMO-ATIVACAO/, "a recusa duracao_vencida nao manda ao resumo");
});

t("42b canario: o detector de atalho de ativacao dispara em texto ruim", () => {
  for (const linha of [
    "Recusas: `rotina_encerrada` (ofereça estender a duração e reativar)",
    "`duracao_vencida` (o prazo já passou — ofereça aumentar a duração no `§8` e ativar em seguida).",
    "Posso aumentar a duração e colocar no ar — quantos dias?",
  ]) ok(ATALHO_ATIVACAO.some((re) => re.test(linha)), `detector nao pegou: ${linha}`);
  ok(!ATALHO_ATIVACAO.some((re) => re.test("ofereça aumentar a duração no `§8`; depois, volte ao `§5`")),
    "falso positivo na frase certa");
});

// Tabela sem cabecalho (WCAG 1.3.1): celula vazia na linha antes do separador.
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

t("43 toda tabela da skill tem cabecalho com nome (BUG-04, WCAG 1.3.1)", () => {
  let total = 0;
  for (const [nome, txt] of [["SKILL.md", SKILL], ["receitas", RECEITAS], ["mensagens", MSG]]) {
    total += (txt.match(/^\s*(>\s?)?\|(\s*:?-{3,}:?\s*\|)+\s*$/gm) || []).length;
    const ruins = tabelasSemCabecalho(txt);
    ok(ruins.length === 0, `${nome}: tabela sem cabecalho - ${ruins.join(" / ")}`);
  }
  ok(total >= 10, `li poucas tabelas (${total}) - o detector nao esta enxergando`);
});

t("43b canario: o detector de cabecalho vazio dispara na tabela do BUG-04", () => {
  ok(tabelasSemCabecalho("> | | |\n> |---|---|\n> | Pessoas | 5 |").length === 1, "nao pegou `| | |`");
  ok(tabelasSemCabecalho("| Motivo | |\n|---|---|").length === 1, "nao pegou uma coluna so vazia");
  ok(tabelasSemCabecalho("> | Item | Como vai ficar |\n> |---|---|").length === 0, "falso positivo");
});

t("44 o limite do dia do status sai uma linha por perfil (BUG-05, RF-06)", () => {
  const b = MSG.slice(MSG.indexOf("`RELATORIO-STATUS`"), MSG.indexOf("`POR-QUE-PARADA`"));
  const saude = b.slice(b.indexOf("**4. Saúde"), b.indexOf("**Leitura:**"));
  ok(saude.length > 0, "nao achei o bloco 4 do status");
  has(saude, /\{used_today\}[\s\S]{0,120}uma linha por perfil/i, "o limite do dia preve um perfil so");
  has(b, /uma linha por perfil\*\* de `saude\.contas\[\]`/, "a regra nao aponta a lista de perfis do status");
});

// ── placar, com guarda de contagem (contrato #48) -----------------------------
const ESPERADAS = 56;
const total = pass + fails.length;
console.log(`\n${pass}/${ESPERADAS} PASS`);
if (total !== ESPERADAS) {
  console.log(`SUITE INCOMPLETA: rodaram ${total} de ${ESPERADAS} asercoes. Nao leia como placar.`);
  process.exit(1);
}
if (fails.length) { console.log("FALHARAM:\n - " + fails.join("\n - ")); process.exit(1); }
