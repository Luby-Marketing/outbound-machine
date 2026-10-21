# Tarefa 8.0: Plugin 0.7.0 — comando `/gerar-campanha-conexoes`, skill e docs

## Visão geral

A superfície que o time usa. Um comando novo, uma skill fina que carrega `motor-outbound-base` **primeiro** e conduz
a rodada em pt-BR, com **parada obrigatória** em cada porta, e os docs do repositório acertados.

Esta tarefa é também onde mora a **camada real** da conferência da copy fixa: a decisão 7 da spec registrou que a
trava limpa dentro do `gen-li-copy` é dívida e que, enquanto ela não existir, quem protege o RF-21 é a skill.

**Nada é publicado aqui** — merge e `marketplace update` são a 9.0.

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — base obrigatória; o conhecimento comum vai para
  `references/`, e a skill nova fica fina. Não duplicar o contrato do motor.
- **`outbound-campaigns:criar-campanha-outbound`** — o roteiro de fases a espelhar.
- **`outbound-campaigns:lista-cold-call`** — o padrão de skill de rodada com arquivo na máquina de quem opera.
- **`skill-best-practices`** / **`writing-agents-md`** — descrição que dispara certo e progressive disclosure.
</skills>

<requirements>
- **Versão `0.7.0`** (decisão 8): o `plugin.json` já está em **0.6.0**, levada pela `/cold-call`. Atualizar versão,
  descrição e `keywords` (`ob_cx_*`, conexões, 1º grau).
- **Nome do comando ≠ nome da skill.** Achado da `/cold-call`: skill e comando com o mesmo nome **se sombreiam**, e o
  gatilho em linguagem natural recebia o texto do comando no lugar do `SKILL.md`. Comando
  `/gerar-campanha-conexoes`, skill `campanha-conexoes`.
- **A skill carrega a base primeiro** e usa `references/receitas-conexoes.md` para o SQL; **nenhum caminho relativo
  entre skills**.
- **Regra de ouro de UX** (`como-falar-com-usuario.md`): esconder a máquina (SQL, tabela, "dry-run", "matrícula"),
  **nunca** esconder decisão de negócio. Cada uma com padrão sugerido e pergunta explícita: conta e remetente, oferta,
  idioma, corte de aderência, cadência, teto diário e o que fazer com quem já está em campanha.
- **Antes de varrer, dizer quanto tempo leva e quanto custa** (`plan` da 3.0), e esperar "sim".
- **`ob-cx-list` tem `dry_run` TRUE por padrão** (CX-30, review da 2.0): chamada só com `{action:"list", round_id}`
  **simula** — responde `ok:true` e os números, mas não grava e a rodada fica em `criada`. A skill chama primeiro sem
  `dry_run`, relata "sua rede tem N conexões" e, no "sim", chama com `dry_run:false`. Erro chega com `motivo`,
  `natureza` e `o_que_fazer`: a skill traduz pela natureza (`transitorio` ⇒ tentar de novo; `conta` ⇒ reconectar ou
  falar com quem administra a Unipile; `configuracao` ⇒ chamar quem mantém o motor). **Antes de dizer que a rodada não
  andou, reler a fase** em `ob_cx_round_status`: num `db_indisponivel` por timeout do cliente, o Postgres pode ter
  terminado o finish e a rodada já estar em `listada` (review da 2.0, N4). E `queda_suspeita: true` vira pergunta à
  dona: "a sua rede veio com N pessoas a menos — relistar, ou elas saíram mesmo?"
- **As duas revisões são paradas obrigatórias** (RF-22), e a planilha é lida **pelo servidor** — a skill nunca pede
  para colar o conteúdo no chat e nunca `Read` de arquivo de leads. A volta passa por **URL de upload assinada** (o
  bucket é privado), no caminho `create-upload` → `PUT` → `import`.
- **Dois RFs que só existem aqui, e estavam sem tarefa no plano:** o **RF-14** (cadastrar, editar e desativar oferta
  **pela conversa**, sem SQL, com os campos obrigatórios conferidos e o aviso de que a edição só vale da próxima
  rodada em diante) e a segunda metade do **RF-15** (a **lista completa** dos que ficaram de fora, nominal e com
  motivo, oferecida a pedido depois da contagem).
- **A janela da campanha é decisão de negócio exposta**, não default: sem ela o motor usa `America/New_York` 9–18, e a
  conta da rodada é `br`.
- **Contratos têm destino:** `v2/implementacoes/conexoes/README.md` (numeração `CX-NN`). "Registrar como contrato"
  sem lugar para registrar foi uma falha deste plano.
- **Passo obrigatório da copy fixa, com TRÊS números** (correção do plano, C1/C2): depois de carregar e **antes** do
  "sim" de ativação, rodar `ob_copy_fixa_status` e mostrar `passos_template`, `bloqueia` e `tokens`. `bloqueia = 0`
  **sozinho não prova nada**: sem `ob_steps.content.prompt_id` a guarda não acha passo nenhum (`passos_template = 0`)
  e, com token fora de `^\{\w+\}$`, ela não acha token (`tokens = []`) — nos dois casos ela diz "confere" e a
  mensagem sai errada. A skill só oferece ativar com os três certos.
- **Dizer o que não tem desfazer:** pausar interrompe **só o que não saiu**; mensagem enviada no LinkedIn **não
  volta**. Nada de insinuar desfazer.
- **Corrigir doc errado, não só acrescentar:** o `contrato-motor.md` ainda afirma que só existem contas `us` — a conta
  da rodada é `br` (9–18 `America/Sao_Paulo`). Conferir cada afirmação que a skill nova passa a depender.
- **Docs a atualizar:** `INDEX.md` (tabelas, RPCs, 4 edges, cron, suítes), `v2/README.md`, `CREDENCIAIS.md`
  (`APIFY_API_TOKEN` nos Edge Function Secrets), `README.md` do plugin, `conexoes/CLAUDE.md` (o estado deixa de ser
  "só o PRD existe") e `smoke-tests.md`.
- **LGPD na skill:** o pedido de não contatar vale nas rodadas seguintes; a planilha e o dado cru são purgados.
</requirements>

## Subtarefas

- [x] 8.1 `references/receitas-conexoes.md`: o SQL exato de cada fase, com os blocos de recusa traduzidos pela frase
  literal que o usuário vai ver.
- [x] 8.2 Skill `campanha-conexoes` (`SKILL.md`): fases, paradas, decisões com default, relato em português.
- [x] 8.3 Comando `commands/gerar-campanha-conexoes.md`.
- [x] 8.4 Acertos na base: `contrato-motor.md` (contas e mercados, as duas armadilhas do modo `template`),
  `sql-receitas.md` (a receita da rodada), `como-falar-com-usuario.md` (planilha, purga, "não volta").
- [x] 8.5 `plugin.json` 0.7.0 + `README.md` do plugin.
- [x] 8.6 Docs do repositório: `INDEX.md`, `v2/README.md`, `CREDENCIAIS.md`, `conexoes/CLAUDE.md`, `smoke-tests.md`.
- [x] 8.7 Suíte Node das asserções de texto + suíte de banco que confere que **cada RPC citada na receita existe com
  a assinatura citada**.
- [x] 8.8 Branch própria, sem merge; contratos registrados.

## Detalhes de implementação

Ver `techspec.md` § "Visão dos componentes → plugin", § "Conformidade com skills" e § "Arquivos relevantes". O modelo
a copiar é a tarefa 9.0 da `engajamento/` (plugin 0.5.0) e a 2.0 da `cold-call/`. Lições daquelas duas, a honrar aqui:

- **Número fixo em tela de consentimento precisa de asserção que trave o literal** — e precisa ser o número certo (lá,
  os tetos impressos eram da conta, não da campanha).
- **Asserção que só confere a ordem no arquivo passa por motivo errado.** Conferir também o conteúdo.
- **Renumerar gotcha quebra link:** se a numeração das armadilhas mudar, consertar quem aponta para ela.
- **Afirmação de doc tem de ser conferida no banco** antes de virar instrução de skill.

## Critérios de sucesso

- `/plugin` mostra **0.7.0** e `/gerar-campanha-conexoes` existe; o gatilho em linguagem natural cai na skill, não no
  texto do comando.
- A skill conduz a rodada inteira sem SQL na tela e **sem esconder** nenhuma das sete decisões de negócio.
- Nenhuma fase avança sem "sim" explícito; a ativação não é oferecida com `bloqueia > 0`.
- Nenhuma afirmação nova nos docs contradiz o banco (conferidas uma a uma).
- Nenhum caminho relativo entre skills; nenhum pedaço do contrato do motor duplicado na skill nova.
- Suítes verdes e **nada publicado**: branch própria, `main` intocada.

## Testes da tarefa

- [x] **Testes unitários** — Node, sobre os arquivos da skill: presença e ordem das fases, as paradas obrigatórias, os
  literais de consentimento, o passo da copy fixa antes do "sim", ausência de caminho relativo, ausência de
  instrução para colar planilha no chat, links internos resolvendo.
- [x] **Testes de integração** — suíte de banco conferindo RPC × assinatura citada na receita; `/plugin` carregando a
  skill numa sessão com `--plugin-dir`; `git status` limpo de arquivos não previstos.
- [x] **Testes E2E** — não se aplica nesta tarefa; a rodada guiada pela skill é a 9.0.

## Arquivos relevantes

- `techspec.md` § "Visão dos componentes" · § "Conformidade com skills" · § "Arquivos relevantes".
- `../../../engajamento/tasks/prd-comentarios-linkedin/9_task.md` — o modelo de tarefa de plugin.
- `../../../cold-call/tasks/prd-cold-call/02_task.md` — o achado do sombreamento de nome.
- `../../../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/` — as referências compartilhadas.
- **Criados:** `plugins/outbound-campaigns/commands/gerar-campanha-conexoes.md` ·
  `plugins/outbound-campaigns/skills/campanha-conexoes/SKILL.md` +
  `references/receitas-conexoes.md` · `../../022_ob_cx_skill.unit.test.mjs` · `../../023_ob_cx_receitas.test.sql`.

## Entrega (16/10/2026)

**Criados:** [`commands/gerar-campanha-conexoes.md`](../../../../../plugins/outbound-campaigns/commands/gerar-campanha-conexoes.md) ·
[`skills/campanha-conexoes/SKILL.md`](../../../../../plugins/outbound-campaigns/skills/campanha-conexoes/SKILL.md) +
`references/receitas-conexoes.md` (§0–§14) + `references/mensagens-conexoes.md` (os blocos que o usuário lê) ·
[`033_ob_cx_activate.sql`](../../033_ob_cx_activate.sql) · [`034_ob_cx_nao_contatar.sql`](../../034_ob_cx_nao_contatar.sql) ·
[`035_ob_cx_receitas.test.sql`](../../035_ob_cx_receitas.test.sql) · [`036_ob_cx_skill.unit.test.mjs`](../../036_ob_cx_skill.unit.test.mjs) +
`036_ob_cx_skill.mutantes.mjs`.

**Desvios conscientes desta tarefa, e por quê:**

- **Duas RPCs novas, que a lista de arquivos não previa.** (a) **`ob_cx_activate`** (CX-73): sem ela, ativar seria
  `UPDATE` solto na campanha + fase + evento na receita, contra "a skill não escreve SQL ad-hoc", e a conferência da
  decisão 6 ficaria só no texto. Agora os três números e a reconferência são conferidos **no banco** no instante de
  ativar. Não é gatilho (o `002` segue recusado). (b) **`ob_cx_nao_contatar`** (CX-74): o requisito "o pedido de não
  contatar vale nas rodadas seguintes" não tinha mecanismo — tirar a linha da planilha só tira desta rodada, e o
  `ob_unsubscribe_by_enrollment` do motor grava como e-mail e exige matrícula. Só funções novas, md5 = arquivo, nada
  vivo mudou (`035`/16).
- **Numeração das suítes: `035`/`036`, não `022`/`023`.** Esses números já são de migrations da 5.0 nesta pasta.
- **Um terceiro arquivo de referência (`mensagens-conexoes.md`)**, no padrão da `/cold-call` e do `/engajamento`: as
  falas ficam fora do `SKILL.md`, que fica fino, e a `036` confere bloco citado × bloco definido nos dois sentidos.
- **Corrigido fora da lista de docs da tarefa** (grep do repo, lição da 9.0 do engajamento): a Fase 0 e a Fase 7 da
  skill de criar campanha, o gotcha 4 da base e o `copy-guia.md §4` — todos diziam "só contas `us`" ou conferiam a
  copy fixa só por `bloqueia = 0`. E o `marketplace.json` ganhou o comando na descrição (o merge é da 9.0).
- **A janela `us` é 9–19 de Nova York**, não 9–18 (`li_market_config`, CX-76); o "9–18 de Nova York" é o default de
  `ob_campaigns`. Corrigido no contrato e na skill de criar.

**Placar:** `035` 16/16 (`484365cd…`), `036` 23/23 com 15/15 mutantes, `006` 12/12, `013` 56/56 e `034` 62/62 do
engajamento depois de 2 regressões corrigidas. Integração por `claude -p --plugin-dir`: plugin 0.7.0 carregado, comando
registrado, linguagem natural → `SKILL.md` da skill. **Não provado:** o comando com barra (limite semanal da conta).

**Review (16/10): APROVADO COM RESSALVAS — 0 crítico, 3 maiores, 10 menores, todos tratados no mesmo dia**
([`08_task_review.md`](08_task_review.md), seção "Tratamento"): delta [`037`](../../037_ob_cx_review_8_0.sql) (retomada depois de
uma pausa, conteúdo de cada lead contra o aprovado, o link `/in/ACoA…`, as outras campanhas) e mais um defeito achado no
tratamento (a ativação recusaria para sempre depois de um opt-out sincronizado com a campanha pausada). Placar depois:
`035` **20/20** (`48d24268…`), `036` **24/24** com **27/27** mutantes, `013` 56/56, `034` 62/62.

**Nada publicado:** branch própria `feat/conexoes-plugin-0.7.0`, commit local, sem push e sem merge (9.0).

