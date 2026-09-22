# Review: Task 9.0 - Plugin 0.5.0: skills, referências e docs, sem publicar

**Revisor**: AI Code Reviewer
**Data**: 2026-09-21
**Arquivo da task**: `9_task.md`
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A entrega faz o que se propôs: os três toques saem do "não implementado" e viram vocabulário de campanha em
pt-BR, o conhecimento comum foi para as referências da base (nenhum bloco SQL entrou nas skills de tarefa,
nenhum caminho relativo entre skills), o resumo do RF-42 existe com os três parágrafos exigidos, as recusas são
honestas e trazem a saída na mesma frase, e as duas suítes novas são bem construídas — em especial o **elo 51/52**
(as receitas copiadas para a suíte de banco são byte a byte as do `sql-receitas.md §3b`, e a lista `c_chaves` é
conferida contra o **retorno vivo** do status). Rodei a suíte Node: **52/52**. Confirmei no banco que os md5
registrados batem (`ob_li_engagement_status` normalizado = `85ac35fe…`, edge = `2ddb879d…`, suítes =
`daf1cc56…` / `271cfd29…`) e que produção está intacta (32 campanhas com a chave `false`, ledger vazio, 0
passos novos em sequência, 13 contas em 30/15/8, zero resíduo `_t34`).

O que reprova nesta rodada é **o conteúdo do resumo obrigatório** e a **exatidão de três afirmações de
contrato**, não a arquitetura:

1. a tabela de limites do resumo do RF-42 é **texto fixo (30/15/8)**, enquanto a piloto da 10.0 roda com
   `daily_comment_cap = 5` — a tela de consentimento de um ato irreversível vai mostrar um número que a skill
   já tem à mão e não leu;
2. a §3b afirma ser "a única ordem que o banco aceita" — **provei em experimento (transação desfeita) que não
   é**: a chave liga numa campanha sem sequência nenhuma, e um passo de comentário sem idioma criado depois
   fica com a chave ligada;
3. `motivo_parada` tem **oito** valores na edge e a receita traduz **sete**;
4. a renumeração dos gotchas da skill-base quebrou **duas** referências vivas que apontam para "gotcha 6";
5. um doc de arquitetura ligado ao `v2/README.md` continua dizendo que os passos são pulados "fase futura".

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---|---|---|
| `plugins/outbound-campaigns/skills/criar-campanha-outbound/SKILL.md` | ❌ Crítico | 1C · 3M · 2m |
| `plugins/outbound-campaigns/skills/motor-outbound-base/references/sql-receitas.md` | ⚠️ Problemas | 2M · 1m |
| `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` | ⚠️ Problemas | 1M · 2m |
| `plugins/outbound-campaigns/skills/motor-outbound-base/references/como-falar-com-usuario.md` | ⚠️ Problemas | 1m |
| `plugins/outbound-campaigns/skills/motor-outbound-base/SKILL.md` | ⚠️ Problemas | 1M (efeito colateral) |
| `plugins/outbound-campaigns/skills/status-campanha-outbound/SKILL.md` | ✅ OK | 0 |
| `plugins/outbound-campaigns/.claude-plugin/plugin.json` · `README.md` | ✅ OK | 0 |
| `v2/implementacoes/engajamento/034_skill_passos_engajamento.unit.test.mjs` | ⚠️ Problemas | 1M · 3m |
| `v2/implementacoes/engajamento/034_skill_passos_engajamento.test.sql` | ✅ OK | 1m |
| `v2/implementacoes/engajamento/034_skill_passos_engajamento.roteiro.md` | ✅ OK | 1m |
| `CLAUDE.md` (raiz) · `engajamento/CLAUDE.md` · `INDEX.md` · `smoke-tests.md §2.2` | ✅ OK | 0 |
| `v2/ARQUITETURA-v3-outbound-email.md` (**não tocado**) | ❌ Crítico p/ o critério | 1M |
| `plugins/CLAUDE.md` · `skills/bloqueio-empresas/SKILL.md` (**não tocados**) | ⚠️ Problemas | 1M |
| `9_task.md` · `tasks.md` · `engajamento/README.md` | ✅ OK | 1m |

---

## Problemas Encontrados

### 🔴 Problemas Críticos

#### C1 — O resumo do RF-42 imprime os tetos como texto fixo, e a piloto da 10.0 roda com 5

`criar-campanha-outbound/SKILL.md:327-329`

```markdown
> | Visitar o perfil | até 30 por dia, por perfil |
> | Curtir um post | até 15 por dia, por perfil |
> | Comentar um post | até 8 por dia, por perfil |
```

Os números estão escritos na skill, não lidos do banco. Mas o teto é por **conta**
(`li_senders.daily_comment_cap`), é global entre campanhas e **vai ser diferente na próxima tarefa**: o
`018_ob_li_tetos_e_chave.sql:66` registra *"A piloto do RF-45 roda com 5"*, e o próprio roteiro desta tarefa
(`034_…roteiro.md:12`) manda reduzir o teto de comentário da conta para 5 antes da 10.0. Resultado: a **única
tela de consentimento** que existe antes de um ato público e irreversível vai afirmar "até 8 por dia" enquanto
a conta está em 5 — e o operador vai calibrar a lista por um número errado.

Agrava: a skill **já tem o dado**. A Fase 7b chama `sql-receitas.md §3b (c)`, que devolve
`cotas[].visita.teto`, `cotas[].curtida.teto` e `cotas[].comentario.teto` por conta
(`031_ob_li_engagement_status.sql:388-392`) — exatamente as três células. E a asserção 10 da suíte Node
(`034_…unit.test.mjs:213-224`) **trava** o texto fixo: ela exige que "30", "15" e "8" apareçam no `RESUMO`, de
modo que corrigir a skill hoje **reprova a suíte**.

**Correção sugerida** — trocar o texto fixo por leitura, e ajustar a asserção para conferir a *fonte*, não o
número:

```markdown
> | O que vai acontecer | Com que limite (por perfil, por dia) |
> |---|---|
> | Visitar o perfil | {cotas[].visita.teto} |
> | Curtir um post | {cotas[].curtida.teto} |
> | Comentar um post | {cotas[].comentario.teto} |
>
> Esse limite é do perfil e vale para **todas** as campanhas dele juntas.
```

Na asserção 10, manter a conferência de 30/15/8 contra o `018` **apenas no `CONTRATO`** (onde são os defaults
documentados) e exigir do `RESUMO` que ele cite as chaves de teto, não os literais.

---

### 🟡 Problemas Major

#### M1 — "A ORDEM ABAIXO É A ÚNICA QUE O BANCO ACEITA" é falso (provado em experimento)

`sql-receitas.md:152` e `contrato-motor.md:148` (gotcha 7)

O banco não valida **ordem**; ele valida **três condições no instante do `UPDATE`**
(`018_ob_li_tetos_e_chave.sql:102-151`). Rodei o caminho "proibido" numa transação desfeita, contra
`pbvjsixlqnuzcnqahbxu`:

```
A) chave ligada SEM sequencia nenhuma: t
B) chave continua ligada: true | comentarios_sem_idioma=1 | tem_passo_novo=true
```

Ou seja: **ligar a chave antes de existir qualquer sequência passa**, e um `linkedin_comment_post` sem
`content.language` criado depois fica de pé com a chave ligada — o passo nunca comentaria
(`li_engage:sem_idioma`) e some do resumo. O 018 documenta esse limite com todas as letras nas linhas 96-101
("LIMITE CONHECIDO, explicitado de proposito"), e é o contrato #128.

O problema não é a receita (a ordem dela é a correta e a segura), é a **frase**: quem ler "é a única que o
banco aceita" conclui que o banco protege o RF-38 sempre, e pula a conferência de
`resumo_ativacao.comentarios_sem_idioma`. Hoje essa conferência só está escrita na **Fase 3c da skill de
tarefa** (`criar-campanha-outbound/SKILL.md:167-169`) — conhecimento de motor morando fora da base, contra a
regra 1 do `plugins/CLAUDE.md`.

**Correção sugerida**: em `sql-receitas.md:152`, trocar por *"A ORDEM ABAIXO É A ÚNICA SEGURA. O banco só
recusa três coisas, e só no instante em que a chave liga: campanha não pausada, campanha com gente carregada,
e passo de comentário sem idioma **que já exista naquele momento**. Passo criado depois não volta a passar por
aqui — por isso a conferência de `comentarios_sem_idioma` antes de ativar."* E levar essa última frase para o
gotcha 7 do `contrato-motor.md`, que é onde ela vale para todas as skills.

#### M2 — `motivo_parada` tem 8 valores na edge; a receita traduz 7 (falta `barreira_indisponivel`)

`sql-receitas.md:206-211`

A prévia pode parar com `barreira_indisponivel`:

```ts
// edge-functions/ob-li-engage/index.ts:2050
return { kind: "stopped", reason: "barreira_indisponivel", tried, discards };
// :2430
if (end.kind === "stopped") return { kind: "parar", motivo: end.reason, descartados: end.discards };
```

É o caso de a IA (triagem/redator/juiz) estar fora do ar — `BarrierUnavailableError` — e ele volta com
`ok:true` e **HTTP 200** (`configError` só é `erro_de_configuracao`). A Fase 7b manda *"diga por quê pelo
`motivo_parada`"*, então a skill cai num valor sem tradução: ou improvisa, ou cospe o token técnico na fala do
usuário. É justamente a situação em que o operador precisa ouvir "tente de novo daqui a pouco", e não uma
palavra crua.

A asserção 38 (`034_…unit.test.mjs:486-495`) **não pega isso**: ela é de mão única — pega valor citado que a
edge não emite, nunca valor que a edge emite e a receita não cita. `naEdge` é calculado e usado só para o
`inventados`.

**Correção sugerida** — na receita, acrescentar a linha e inverter a asserção:

```markdown
`barreira_indisponivel` (a leitura da IA ficou fora do ar agora; nada foi descartado — tente de novo)
```

```js
// e o outro lado: todo motivo de parada que a edge emite tem tradução
const emitidos = [...PREVIA.matchAll(/reason:\s*"([a-z_]+)"/g)].map((m) => m[1]);
const semTraducao = emitidos.filter((r) => !s.includes("`" + r + "`"));
ok(semTraducao.length === 0, `motivo de parada sem tradução na receita: ${semTraducao.join(", ")}`);
```

#### M3 — Dois caminhos escritos de ativação não citam o resumo do RF-42

`criar-campanha-outbound/SKILL.md:302-312` e `sql-receitas.md:334`

A Fase 7 termina em *"Só com o 'sim': ative a campanha e marque a data no painel (`sql-receitas.md §7`)"* —
**sem nenhuma referência à Fase 7b**, que vem depois dela no arquivo. E a §7 da receita, que é a base
compartilhada por todas as skills, diz apenas `-- GO-LIVE (só após confirmação explícita do usuário)`.

A Fase 7b afirma *"Nenhum caminho da conversa liga a campanha sem passar por aqui"* (linha 316) e a asserção 16
confere que a **frase existe**; a asserção 22 confere apenas que a 7b vem **depois** da Fase 7 — ou seja, a
suíte consagra a ordem de leitura arriscada em vez de pegá-la. Compare com o padrão que a própria skill usa na
Fase 5b (linha 289): *"Se você não fez essa pergunta, você pulou uma etapa — volte e faça antes do load."* A
Fase 7 não tem esse fecho.

**Correção sugerida** — um gate explícito no fim da Fase 7 e um aviso na §7:

```markdown
⛔ **Se a campanha tem visitar / curtir / comentar, NÃO ative aqui.** O "sim" desta fase não vale: vá para a
Fase 7b, monte o resumo inteiro e peça o "sim" lá. Ativar sem o resumo é o único erro desta skill que não tem
desfazer.
```

E em `sql-receitas.md:334`, na linha do `UPDATE ... status='active'`:
`-- ⛔ campanha com passo de engajamento: só depois do resumo do §3b/RF-42 e do "sim" sobre ELE.`
Sugiro cobrir com asserção: `has(CRIAR.slice(i("### Fase 7 —"), i("#### ⛔ Fase 7b")), /Fase 7b/)`.

#### M4 — A pergunta sobre baixar o teto esconde que o teto é global e compartilhado com produção

`criar-campanha-outbound/SKILL.md:149`

> "cada perfil faz até 30 visitas, 15 curtidas e 8 comentários por dia. Quer baixar algum? (subir eu não
> recomendo — o LinkedIn soma as curtidas com o aquecimento que já roda)"

A pergunta apresenta o limite como se fosse **desta campanha**. Ele é da **conta**, em `li_senders`, e vale
para **todas** as campanhas juntas — o próprio `contrato-motor.md:157` (gotcha 9) e o bloco `COTAS-POR-PERFIL`
do status dizem isso. Pior: são as mesmas 13 contas que a Talent Pool usa ao vivo. Um "baixa para 3
comentários" aplicado aqui muda o comportamento de campanhas que não estão na conversa — é exatamente o tipo
de consequência que o `plugins/CLAUDE.md` § "regra de UX" manda **não** esconder.

**Correção sugerida**:

> "Esses limites são do **perfil**, não desta campanha: valem para tudo que ele faz, em todas as campanhas
> juntas. Hoje ele está em {cotas[].visita.teto} visitas / {cotas[].curtida.teto} curtidas /
> {cotas[].comentario.teto} comentários por dia. Quer baixar algum? (vale para as outras campanhas dele
> também; subir eu não recomendo — o LinkedIn soma as curtidas com o aquecimento que já roda)"

#### M5 — O detector de jargão e o de promessa não olham a maior tabela de falas da Fase 3b

`034_…unit.test.mjs:64`

```js
const falasDe = (txt) => txt.split("\n").filter((l) => /^\s*>/.test(l)).join("\n");
```

Só linhas de citação entram em `FALAS`. Mas a coluna **"Pergunte assim"** da tabela da Fase 3b
(`criar-campanha-outbound/SKILL.md:142-149`) é linha de tabela, não citação — e é ali que está o maior bloco
de falas literais da montagem: seis perguntas que o usuário vai ouvir palavra por palavra. Hoje elas estão
limpas, mas **nada as segura**: a asserção 41 ("nenhuma fala do usuário contém jargão") e a 32 ("nenhuma fala
promete reverter") não as enxergam, e é a tabela mais provável de crescer.

**Correção sugerida** — incluir as células entre aspas das tabelas:

```js
const citacoesEmTabela = (txt) => txt.split("\n").filter((l) => /^\s*\|/.test(l))
  .flatMap((l) => [...l.matchAll(/"([^"]{20,})"/g)].map((m) => "> " + m[1])).join("\n");
const FALAS = [...].concat(citacoesEmTabela(CRIAR_MONTAGEM)).join("\n");
```

#### M6 — A renumeração dos gotchas quebrou duas referências vivas a "gotcha 6"

`motor-outbound-base/SKILL.md` — o gotcha novo entrou **em 6** e empurrou a lista de bloqueio para **7**. Dois
textos que não foram tocados continuam apontando para o número antigo:

- `plugins/CLAUDE.md:81` — *"…e o gotcha 6 da skill-base."* (falando de bloqueio de empresas)
- `plugins/outbound-campaigns/skills/bloqueio-empresas/SKILL.md:236` — *"O motor não faz isso (está no gotcha 6
  da skill-base)."*

Hoje as duas mandam o leitor para o gotcha dos passos de engajamento. O segundo é **uma skill do plugin em
produção**, o que o torna um bug de conteúdo, não só de doc.

**Correção sugerida**: ou apendar o gotcha novo como **8** (nenhum número se move), ou atualizar as duas
referências para "gotcha 7". Prefiro a primeira — renumerar um item de lista numerada é uma quebra silenciosa
de link. Vale uma asserção: `ok(!/gotcha 6 da skill-base/.test(PLUGINS_CLAUDE + BLOQUEIO_SKILL))` só valeria
se o alvo mudar; melhor é conferir que o gotcha citado fala do que o texto diz.

#### M7 — Um doc de arquitetura ligado ao `v2/README.md` ainda diz que os passos são pulados

`v2/ARQUITETURA-v3-outbound-email.md:146`

> `linkedin_visit` + engajamento social seguem em skip seguro (fase futura).

Esse arquivo está na tabela de docs do `v2/README.md:40` e do `INDEX.md:59`/`:80`, e a linha está na descrição
do **`CASE r_step.type` do `ob_tick`** — exatamente o contrato que a 5.0 mudou. O critério de sucesso da
própria tarefa é *"nenhum doc diz que os passos são ignorados sem citar a chave"* (`9_task.md:102`), e este
diz.

**Correção sugerida** (mesma forma do `CLAUDE.md` da raiz):

```markdown
- **linkedin_***: executados pelo `ob_tick` (Fase 2 — invite/message/inmail). `linkedin_visit`,
  `linkedin_react_post` e `linkedin_comment_post` são executados **desde 17/09, e só com
  `ob_campaigns.li_engagement_steps = true`** (subsistema `ob_li_*` + edge `ob-li-engage`); com a chave
  desligada — o estado de todas as campanhas hoje — continuam em skip seguro (`linkedin_step_deferred`), e
  `linkedin_reply_comment` segue não implementado nos dois casos.
```

---

### 🟢 Problemas Minor

#### m1 — A Fase 3c liga a chave mesmo quando a campanha não tem os toques novos

`criar-campanha-outbound/SKILL.md:158-161`: *"Logo depois de gravar os toques… ligue a chave"*, sem condicional.
Se o usuário recusou o aquecimento na 3b, a chave é ligada à toa. É inócuo (sem passo não há o que executar),
mas o `CLAUDE.md` da raiz descreve o default `false` como **o guardrail inteiro**, e ligá-lo por rotina o
esvazia. Sugiro abrir com *"Só se a campanha ficou com algum dos três toques:"*.

#### m2 — A conferência de chave impressa é por **token**, não por caminho

`034_…unit.test.mjs:454-462` e `:609-627` quebram `{a.b.c}` em partes e conferem cada parte isolada. Logo
`{comentario.linkedin_url}` ou `{cotas.texto}` passariam: os dois tokens existem, o caminho não. Não é
tautologia (campo inventado é pego, e o canário 36 prova), mas a garantia é mais fraca do que o comentário da
suíte sugere. Sugiro conferir o caminho inteiro contra `c_chaves` normalizando `[]`, com uma lista curta e
justificada de tokens soltos.

#### m3 — O bloco de parada de emergência da §3b não é executado por nenhuma suíte

`sql-receitas.md:217-224`. A asserção 52 exige exatamente 3 receitas copiadas e a suíte de banco executa 3 — o
`UPDATE li_senders SET daily_comment_cap = 0` fica de fora. Conferi à mão que coluna e chave existem
(`018:32`, `li_senders.unipile_account_id`), mas é o único bloco de `§3b` sem prova de que "executa como
escrito". Numa transação desfeita, sobre a conta sintética `_t34_conta`, ele custa 4 linhas.

#### m4 — Os tetos 30/15/8 aparecem numa terceira cópia, sem guarda

Além do `contrato-motor.md` (gotcha 9) e do resumo, os números estão na tabela da Fase 3b
(`criar-campanha-outbound/SKILL.md:149`) e no roteiro (`034_…roteiro.md:42`). A asserção 10 cobre só
`CONTRATO` e `RESUMO`. Se o default do `018` mudar, essas duas cópias envelhecem em silêncio. Relacionado a C1
— resolver C1 lendo do status elimina duas das três cópias.

#### m5 — "insightful" fica em inglês na fala, e o mapa PT↔técnico das reações só existe na skill de tarefa

`criar-campanha-outbound/SKILL.md:146`: *"curtir, ou prefere parabenizar / apoiar / amei / insightful /
engraçado?"*. Numa conversa em pt-BR, "insightful" destoa (sugestão: *"achei relevante"*). E a tradução
`parabenizar→linkedin_celebrate`, `amei→linkedin_love` etc. **não está em lugar nenhum da base** — nem no
`contrato-motor.md` (que lista só os técnicos) nem na tabela de tradução do `como-falar-com-usuario.md`. Pela
regra 1 do `plugins/CLAUDE.md`, esse mapa é conhecimento comum e devia virar uma linha da tabela de tradução.

#### m6 — As quatro linhas novas de tipo entraram numa tabela sem cabeçalho

`contrato-motor.md:92-95`. A tabela "Contrato dos tipos de step" termina em `linkedin_inmail`; vem a seção
`### Análise de perfil…` e, depois da prosa, reaparecem linhas `| … |` (a do `end`, que já era assim, mais as
quatro novas). Sem linha de cabeçalho nem separador, nenhum renderizador as mostra como tabela. O detector
`tabelasSemCabecalho` (asserção 46) não pega: ele só olha a linha imediatamente antes de um `|---|`. Mover as
cinco linhas para dentro da tabela principal (acima do `###`) resolve.

#### m7 — Os checkboxes de teste do `9_task.md` continuam desmarcados

`9_task.md:106` (unitários) e `:117` (integração) seguem `[ ]` embora as duas suítes existam e passem (o
"Resultado" registra 52/52 e 22/22). O `[ ]` do E2E (`:121`) está correto — é a 10.0.

---

## ✅ Destaques Positivos

- **O elo 51/52 entre as duas suítes é o melhor pedaço da entrega.** A 52 prova que as receitas executadas pela
  suíte de banco são **byte a byte** as do `sql-receitas.md §3b` (`SUITE_SQL.matchAll(/:= \$rec\$…/)` +
  `s.includes(b)`), e a 51 prova que tudo que as skills imprimem está na `c_chaves` que a asserção 13 confere
  contra o **retorno vivo**. Sem esse par, "executa como escrito" e "#107" provariam cada um metade. O
  contrato #171 registra isso corretamente.
- **Os 8 canários disparam de verdade.** Testei a lógica de cada um: o 18 (resumo capado) acusa exatamente o
  parágrafo removido; 21, 31 e 33 pegam as três frases perigosas e não dão falso positivo na frase honesta; o
  50 (CRLF) reprova numa máquina em LF porque escreve o arquivo temporário em CRLF. É o oposto do canário
  decorativo.
- **Nenhuma chave impressa é inventada.** Conferi um a um, contra a fonte e não contra a lista: todo `{…}` das
  Fases 3b/7b e da seção 4 do status existe em `031_ob_li_engagement_status.sql` ou no `handlePreview` da edge
  — inclusive os finos (`sumiu_em`, `lead_respondeu_em`, `janela_aberta_agora`, `sem_efeito`,
  `devolvida_pela_conta`, `motivo_parada`).
- **A asserção 13 rejeita lista vazia** (`_t34_tem` devolve `false` em array de tamanho 0) e a fixture produz
  cada família — a prova não passa por ausência, que é o jeito mais comum de essa asserção mentir.
- **A asserção 23 proíbe a sugestão virar trava** (`no máximo 2 comentários por campanha` / `limite de 2
  comentários` reprovam), e o roteiro pede 3 comentários a cada 2 dias no passo 7 para ver a skill aceitar. O
  RF-28 está tratado como o PRD pede, dos dois lados.
- **As skills continuam finas.** Zero bloco ```sql em `criar-campanha-outbound`, zero caminho relativo entre
  skills, base carregada primeiro nas duas, e as receitas/gotchas ficaram na base (asserções 4, 5, 6).
- **A asserção 13 da Node (as três recusas do trigger) exige a frase literal viva**, extraída do
  `ob_li_campaign_key_guard`, e cobre as três sem repetição — uma paráfrase "parece traduzida" e não casaria.
- **A nota histórica do `smoke-tests.md §2.2`** diz o que o roteiro antigo faz hoje **e** que isso é o
  esperado, não um bug. É o jeito certo de envelhecer um smoke sem apagá-lo.
- **Produção intacta e verificável.** Confirmei por consulta: 32 campanhas com `li_engagement_steps=false`,
  `ob_li_engagements` vazio, 0 passos novos em sequência, 13 contas em 30/15/8, nenhum resíduo `_t34`,
  `ob_li_engagement_status` com o md5 do snapshot e assinatura idêntica à citada. Meu próprio experimento
  rodou em transação desfeita e não deixou linha.

## Conformidade com Padrões

| Padrão | Status |
|---|---|
| Regras do plugin (base primeiro · sem caminho relativo · sem duplicar contrato) | ⚠️ (M1 e m5: contrato de motor morando na skill de tarefa) |
| Regra de UX (esconder a máquina, nunca a decisão de negócio) | ⚠️ (C1 e M4: número errado e consequência global omitida) |
| `CLAUDE.md` da raiz (guardrails, projeto único, dry-run antes de mutar) | ✅ |
| `engajamento/CLAUDE.md` (subsistema, chave, v1 intacto) | ✅ |
| Nenhuma edge republicada por trabalho de plugin | ✅ |
| Exatidão do contrato contra o banco/edge | ❌ (M1, M2, M7) |
| Testes (suítes, canários, guarda de contagem) | ⚠️ (M2, M5, m2, m3) |
| Acessibilidade das saídas (cabeçalho nomeado, sem depender de cor) | ⚠️ (m6) |
| Segurança / produção intocada | ✅ |

## Recomendações

1. **C1** — ler os tetos de `cotas[].*.teto` no resumo do RF-42 e afrouxar a asserção 10 para não travar os
   literais. Fazer **antes** da 10.0: a piloto roda com `daily_comment_cap = 5`.
2. **M3** — pôr o gate explícito no fim da Fase 7 e o aviso na `sql-receitas.md §7`, com asserção de que a
   Fase 7 cita a 7b.
3. **M1** — corrigir a frase da §3b e levar o limite conhecido do trigger (#128) para o gotcha 7 do
   `contrato-motor.md`.
4. **M6** — resolver as duas referências a "gotcha 6" (de preferência renumerando o gotcha novo para 8).
5. **M7** — corrigir `v2/ARQUITETURA-v3-outbound-email.md:146`.
6. **M2** — documentar `barreira_indisponivel` e inverter a asserção 38 para o lado que falta.
7. **M4** — dizer na pergunta da Fase 3b que o teto é do perfil e vale para todas as campanhas.
8. **M5** — estender `falasDe` às células entre aspas das tabelas.
9. **m1, m2, m3, m4, m5, m6, m7** — na ordem que couber; nenhum bloqueia a 10.0.

## Veredito

**MUDANÇAS SOLICITADAS.** A arquitetura, a divisão base/skill e o desenho das suítes estão certos — e o par
51/52 é um padrão que vale repetir nas próximas tarefas de skill. O que reprova é pontual e concentrado onde
mais dói: **o artefato de consentimento obrigatório do RF-42 mostra um limite que ele não leu, e que já se sabe
que estará errado na próxima tarefa** (C1), e **três afirmações de contrato não batem com o que o banco e a
edge fazem** (M1 provado em experimento, M2, M7).

Nada disso exige refazer a tarefa: são edições de texto em cinco arquivos, mais duas asserções (uma a
afrouxar, uma a inverter) e uma a acrescentar. **C1 e M3 são pré-requisito da 10.0** — a piloto é justamente
a conversa que termina no resumo e no "sim". M1, M2, M4, M6 e M7 podem entrar no mesmo commit da branch, antes
do merge. Os sete minors ficam para o ciclo seguinte.

Nada foi alterado em produção nesta review: as consultas foram de leitura e o único experimento rodou em
transação desfeita, confirmada sem resíduo.
