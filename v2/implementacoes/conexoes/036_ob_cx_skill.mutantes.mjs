// =============================================================================
// 036_ob_cx_skill.mutantes.mjs - prova reversa da 036: cada mutante quebra o texto de UM jeito que ja produziu
// (ou produziria) dano, e a 036 tem de reprovar. Troca o arquivo no lugar, roda a suite, e devolve o original
// byte a byte (inclusive se a suite travar). Rodar: node 036_ob_cx_skill.mutantes.mjs
// =============================================================================
import { readFileSync, writeFileSync } from "node:fs";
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
};

const MUTANTES = [
  ["m01 tira 'bloqueia = 0 sozinho nao prova nada'", "skill", "**`bloqueia = 0` sozinho não prova nada**;", "e `bloqueia = 0`;"],
  ["m02 numero de cor no resumo de ativacao", "msg", "{teto_diario.mensagens_por_dia} — hoje", "40 — hoje"],
  ["m03 custo de cor na tela de custo e tempo", "msg", "US$ {total_pior_caso_usd}", "US$ 6,49"],
  ["m04 instrucao de colar a planilha", "skill", "### Etapa 8 — Revisão 1: quem serve\n", "### Etapa 8 — Revisão 1: quem serve\nPeça para ele colar as linhas da planilha aqui.\n"],
  ["m05 assinatura da receita diverge do banco", "rec", "| `ob_cx_activate` | `(p_round_id uuid, p_actor text, p_dry_run boolean)` |", "| `ob_cx_activate` | `(p_round_id uuid, p_dry_run boolean)` |"],
  ["m06 bloco sql da receita mexido", "rec", "select ob_cx_status('<ROUND_ID>');", "select ob_cx_status( '<ROUND_ID>');"],
  ["m07 campo inventado na receita", "rec", "`pior_caso_usd` e `cabe_no_teto`", "`pior_caso_usd` e `taxa_de_conversao_magica`"],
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
];

let mortos = 0; const vivos = [];
for (const [nome, alvo, de, para] of MUTANTES) {
  const orig = readFileSync(P[alvo]);
  const txt = orig.toString("utf8").replace(/\r\n/g, "\n");
  if (!txt.includes(de)) { vivos.push(`${nome}: ancora nao encontrada`); continue; }
  try {
    writeFileSync(P[alvo], txt.replace(de, para));
    const r = spawnSync(process.execPath, [join(HERE, "036_ob_cx_skill.unit.test.mjs")], { encoding: "utf8" });
    if (r.status !== 0) mortos++; else vivos.push(nome);
  } finally {
    writeFileSync(P[alvo], orig);
  }
}
for (const v of vivos) console.log("ESCAPOU", v);
console.log(`MUTANTES 036 ${mortos}/${MUTANTES.length} pegos`);
process.exit(vivos.length ? 1 : 0);
