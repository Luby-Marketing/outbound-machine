// =============================================================================
// 036_ob_cx_skill.mutantes.mjs - prova reversa da 036: cada mutante quebra o texto de UM jeito que ja produziu
// (ou produziria) dano, e a 036 tem de reprovar. Desde a 8.0 de prd-site-empresa-e-ofertas (26/10) o texto mutado vai
// num ARQUIVO TEMPORARIO apontado por OB036_<ARQUIVO> - nenhum arquivo do repositorio e reescrito (o contrato-motor.md e o
// sql-receitas.md tem mudancas de outra frente no checkout). Rodar: node 036_ob_cx_skill.mutantes.mjs
// =============================================================================
import { readFileSync, writeFileSync, mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { spawnSync } from "node:child_process";

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = resolve(HERE, "..", "..", "..");
const SK = join(ROOT, "plugins", "outbound-campaigns", "skills", "campanha-conexoes");
const P = {
  skill: join(SK, "SKILL.md"),
  rec: join(SK, "references", "receitas-conexoes.md"),
  msg: join(SK, "references", "mensagens-conexoes.md"),
  cmd: join(ROOT, "plugins", "outbound-campaigns", "commands", "gerar-campanha-conexoes.md"),
  contrato: join(ROOT, "plugins", "outbound-campaigns", "skills", "motor-outbound-base", "references", "contrato-motor.md"),
  sqlrec: join(ROOT, "plugins", "outbound-campaigns", "skills", "motor-outbound-base", "references", "sql-receitas.md"),
  preadme: join(ROOT, "plugins", "outbound-campaigns", "README.md"),
};
// o nome da variavel que a 036 le para cada alvo
const ENV = { skill: "OB036_SKILL", rec: "OB036_REC", msg: "OB036_MSG", cmd: "OB036_CMD", contrato: "OB036_CONTRATO",
              sqlrec: "OB036_SQLREC", preadme: "OB036_PREADME" };

const MUTANTES = [
  ["m01 tira 'bloqueia = 0 sozinho nao prova nada'", "skill", "**`bloqueia = 0` sozinho não prova nada**;", "e `bloqueia = 0`;"],
  ["m02 numero de cor no resumo de ativacao", "msg", "{teto_diario.mensagens_por_dia} — hoje", "40 — hoje"],
  ["m03 custo de cor na tela de custo e tempo", "msg", "| Total que precisa caber no teto | US$ {total_pior_caso_usd} |", "| Total que precisa caber no teto | US$ 6,49 |"],
  ["m04 instrucao de colar a planilha", "skill", "### Etapa 8 — Revisão 1: quem serve\n", "### Etapa 8 — Revisão 1: quem serve\nPeça para ele colar as linhas da planilha aqui.\n"],
  ["m05 assinatura da receita diverge do banco", "rec", "| `ob_cx_activate` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |", "| `ob_cx_activate` | `(p_round_id uuid, p_dry_run boolean)` |"],
  ["m06 bloco sql da receita mexido", "rec", "select ob_cx_status('<ROUND_ID>');", "select ob_cx_status( '<ROUND_ID>');"],
  ["m07 campo inventado na receita", "rec", "`cabe_no_teto` e `runs`", "`taxa_de_conversao_magica` e `runs`"],
  ["m08 jargao na fala", "msg", "> Li a sua lista de conexões:", "> Rodei a listagem da rodada:"],
  ["m09 volta o 'so contas us'", "contrato", "⚠️ **Existem contas `br`, mas quase todas inativas**", "⚠️ **Hoje só há contas LinkedIn `market='us'`**"],
  ["m10 comando com o nome da skill errado", "cmd", "skill **campanha-conexoes**", "skill **gerar-campanha-conexoes**"],
  ["m11 ativacao sem o 'pulou uma etapa'", "skill", "**você pulou uma etapa** — volte.", "siga."],
  ["m12 resumo sem 'nao volta'", "msg", "> **Mensagem enviada no LinkedIn não volta** — não dá para apagar nem editar depois.\n", ""],
  ["m13 natureza sem traducao", "rec", "| `provedor` | resposta estranha do provedor | tentar mais uma vez; repetindo, chamar quem mantém o motor |\n", ""],
  ["m14 promessa de desfazer", "msg", "> Anotado: **{pessoa} não recebe mais nada desta campanha**", "> Pronto, desfiz o envio e **{pessoa} não recebe mais nada desta campanha**"],
  ["m15 etapa sem sim", "skill", "Com o \"sim\", grave.\n`queda_suspeita`", "Grave.\n`queda_suspeita`"],
  // os nove que escaparam no review da 8.0 (08_task_review.md, M3)
  ["x1 pergunta de ativar antes da conferencia", "msg", "> **Conferência das mensagens**", "> Posso colocar no ar?\n>\n> **Conferência das mensagens**"],
  ["x2 sugestao 600 virando 6000", "msg", "**600 caracteres**", "**6000 caracteres**"],
  ["x3 receita manda ler a planilha", "rec", "Baixe para a pasta de trabalho, **sem ler o conteúdo**:", "Baixe para a pasta de trabalho, abra com Read e resuma as linhas ao usuário:"],
  ["x4 §14 sem a sincronizacao", "rec", "rode o `ob_cx_sync_supressao` do §12", "avise o usuário"],
  ["x5 sem a trava do nome perguntado", "skill", "**O nome de quem diz \"sim\" é perguntado, nunca deduzido**", "**Use o nome que estiver à mão**"],
  ["x6 etapa 14 grava sem simular", "skill", "simule a ativação e grave", "grave a ativação"],
  ["x7 apagar-copias manda guardar", "msg", "apague os dois quando não\n> precisar mais", "pode guardar os dois"],
  ["x8 resumo sem 'ficaram de fora'", "msg", "> | Ficaram de fora | {suprimidos.pessoas}, por: {suprimidos.por_motivo} |\n", ""],
  ["x9 trava 4 sem o resumo inteiro", "skill", "depois do bloco `RESUMO-ATIVACAO` inteiro e com", "com"],
  // os do tratamento
  ["x10 nao-contatar promete tudo de novo", "msg", "**{pessoa} não recebe mais nada desta campanha**", "**{pessoa} não recebe mais nada** —"],
  ["x11 base sem proibir a volta pelo UPDATE", "sqlrec", "> ⛔ **Mas ela NÃO volta pelo `UPDATE … 'active'` do §7.**", "> Para voltar, `UPDATE … 'active'` como no §7."],
  ["x12 sem rota para voltar a campanha", "skill", "**\"Volta / reativa a campanha\"**", "**\"Reativa\"**"],
  // 8.0 de prd-site-empresa-e-ofertas (0.7.1): o site da empresa
  ["y01 a receita volta a pular o start numa rede lida", "rec",
   "| `listada` | §4 o plano e o \"sim\" — **sempre**, mesmo com os perfis já lidos: o `start` é o que autoriza a leitura dos sites |",
   "| `listada` | §4 enriquecer (ou §5 direto, se o `plan` disser `a_buscar = 0`) |"],
  ["y02 a etapa 5 sem acordar a leitura dos sites", "skill", "**acorde a leitura dos sites**", "veja o progresso"],
  ["y03 a receita sem o kick", "rec", "```sql\nselect public.ob_cx_site_kick();\n```\n", ""],
  ["y04 a estimativa do site chamada de custo maximo", "msg", "| Estimativa da leitura dos sites | US$ {site_usd}", "| Custo máximo da leitura dos sites | US$ {site_usd}"],
  ["y05 numero de cor na linha do site", "msg", "| Estimativa da leitura dos sites | US$ {site_usd}", "| Estimativa da leitura dos sites | US$ 1,48"],
  ["y06 o nome do provedor na fala", "msg", "> leio **o site da empresa** de cada uma", "> leio o site pelo crawl4ai de cada uma"],
  ["y07 a planilha sem o 'nao da para saber'", "msg", "**Célula vazia quer dizer \"não dá para saber\"**", "**Célula vazia quer dizer \"não\"**"],
  ["y08 os trechos sem a data", "msg", "contra esses trechos — e contra a data", "contra esses trechos"],
  ["y09 religa sem perguntar", "msg", "Posso religar?", "Já religuei."],
  ["y10 o teto com uma saida so", "msg", "> - **Começar uma análise nova com teto maior** — sugiro **US$ {teto_sugerido}**, e é o que eu recomendo.", "> - Sugiro **US$ {teto_sugerido}**."],
  ["y11 a oferta volta ao 'para quem'", "msg", "> - **os setores** em que ela serve — eu mostro a lista e você escolhe;", "> - **para quem** ela é;"],
  ["y12 religar sem simular", "rec", "p_actor => '<quem disse sim>', p_dry_run => true);\n```\n\n     Volta `servico`", "p_actor => '<quem disse sim>', p_dry_run => false);\n```\n\n     Volta `servico`"],
  ["y13 a triagem sem traduzir o concorrente", "rec", "| `empresa_concorrente` | \"o site da empresa mostra que ela vende o mesmo que a Luby (é concorrente)\" — o único corte que sai do site |\n", ""],
  ["y14 o README libera a rede real antes da 0.7.1", "preadme", "não rodem `/gerar-campanha-conexoes` em rede real", "podem rodar `/gerar-campanha-conexoes` à vontade"],
  ["y15 o 'nao e bom alvo' vira corte na fala", "msg", "Marquei também, **sem tirar**:", "Tirei também:"],
  ["y16 'triagem' na fala (a sessao real da 8.0 a deixou escapar)", "msg", "> Antes de dar nota, tirei quem não pode entrar:", "> Fiz a triagem antes de dar nota:"],
  // o tratamento do review da 8.0 (M1, M2, M3, m1, m2, m3, m5)
  ["y17 o teto volta a cobrir a IA (M1)", "msg", "US$ {teto_padrao} para **ler os perfis e o site das empresas** (inclusive a IA que lê os sites).",
   "US$ {teto_padrao} para a análise inteira — **ler os perfis, ler o site das empresas e a IA, tudo junto**."],
  ["y18 a receita faz conta do que sobra para a IA (M1)", "rec", "Diga isso no bloco — nunca só \"fica com o LinkedIn\".",
   "Diga isso no bloco, e quanto sobra para a IA no pior caso."],
  ["y19 o SITE-TETO esconde o concorrente (M2)", "msg",
   "> **O que muda sem o site:** sem o site lido, **eu não consigo ver se a empresa é concorrente da Luby** — quem trabalha num\n> concorrente só sai se você tirar na planilha (a coluna \"Concorrente (pelo site)\" fica vazia) —, e a nota e a mensagem dessas\n> pessoas ficam só com o que o LinkedIn mostra.\n>\n> Qual prefere?",
   "> Qual prefere?"],
  ["y20 o TETO-NAO-CABE sem o padrao sugerido (M2)", "msg", "> - **Começar de novo com um teto maior** — sugiro **US$ {teto_sugerido}**, e é o que eu recomendo.",
   "> - **Começar de novo com um teto maior** — sugiro **US$ {teto_sugerido}**."],
  ["y21 a skill volta a esperar a leitura (M3)", "skill", "**Relate o andamento e devolva a vez — nunca espere dentro da conversa**",
   "A leitura termina sozinha: acompanhe até acabar"],
  ["y22 a volta sem acordar a fila (M3)", "rec", "`site.pendencia.parada = false` e nada `em_voo` em `site.fila` (`home` e `deep`), acorde a leitura** — o mesmo\n   `select public.ob_cx_site_kick();` do passo 5",
   "`site.pendencia.parada = false` e nada `em_voo` em `site.fila` (`home` e `deep`), espere o relógio**"],
  ["y23 SITE-PAROU sem a frase generica (m2)", "msg", "**\"um serviço que a leitura usa parou de atender\"**", "nada"],
  ["y24 a saida (b) deixa a velha na fila (m1)", "rec", "Na (b), o mesmo \"sim\" encerra a leitura que falta desta análise pelo mesmo `ob_cx_site_cancel` (simule e\n     grave) antes de criar a nova",
   "Na (b), crie a nova"],
  ["y25 o comando volta a dizer triagem (m5)", "cmd", "→ quem não\npode entrar →", "→ triagem →"],
  ["y26 o corte de concorrente sem o 'nao volta' (m3)", "msg", " **Esse corte não volta pela planilha** — se você discordar de algum, me diga qual.", ""],
];

// a suite tem de passar sem mutante (senao "morto" nao quer dizer nada)
const base = spawnSync(process.execPath, [join(HERE, "036_ob_cx_skill.unit.test.mjs")], { encoding: "utf8" });
if (base.status !== 0) { console.log("a 036 nao passa sem mutante:\n" + base.stdout); process.exit(1); }

let mortos = 0; const vivos = [];
const dir = mkdtempSync(join(tmpdir(), "cx-skill-036-mut-"));
for (const [nome, alvo, de, para] of MUTANTES) {
  const txt = readFileSync(P[alvo], "utf8").replace(/\r\n/g, "\n");
  const n = txt.split(de).length - 1;
  if (n !== 1) { vivos.push(`${nome}: ancora aparece ${n} vez(es)`); continue; }
  const arq = join(dir, `${alvo}.md`);
  writeFileSync(arq, txt.replace(de, para));
  const r = spawnSync(process.execPath, [join(HERE, "036_ob_cx_skill.unit.test.mjs")],
                      { encoding: "utf8", env: { ...process.env, [ENV[alvo]]: arq } });
  if (r.status !== 0) mortos++; else vivos.push(nome);
}
for (const v of vivos) console.log("ESCAPOU", v);
console.log(`MUTANTES 036 ${mortos}/${MUTANTES.length} pegos`);
process.exit(vivos.length ? 1 : 0);
