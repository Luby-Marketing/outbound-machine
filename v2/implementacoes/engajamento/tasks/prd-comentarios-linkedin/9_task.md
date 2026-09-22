# Tarefa 9.0: Plugin 0.5.0: skills, referências e docs, sem publicar

## Visão geral

Levar os passos novos para a superfície do time, em pt-BR e sem SQL:
- `/campanha-nova` monta visita, curtida e comentário na sequência e mostra o resumo do RF-42 antes do "sim";
- `/campanha-status` mostra os passos novos junto de convite e mensagem, a lista de remoção e os descartes por família.

O conhecimento comum vai para as referências da `motor-outbound-base`, e o plugin sobe para 0.5.0. O `/engajamento`
não muda.

**Não publica** (decisão de 2026-09-14): o trabalho fica numa branch sem merge em `main` até a piloto da 10.0 passar.
Publicar é o momento em que o time consegue criar campanha com comentário em qualquer conta (#113).

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`outbound-campaigns:motor-outbound-base`** — base obrigatória, com `como-falar-com-usuario.md`.
- **`outbound-campaigns:criar-campanha-outbound`** e **`outbound-campaigns:status-campanha-outbound`** — as skills que
  mudam.
- **`outbound-campaigns:engajamento`** — referência de texto sobre irreversibilidade e lista de remoção.
- **`writing-skills`** — skill fina, que carrega a base e não duplica contrato.
</skills>

<requirements>
**Regras do plugin** (`plugins/CLAUDE.md`)
- A base carrega primeiro, as skills de tarefa ficam finas e não há caminho relativo entre skills.
- Nenhuma edge é republicada por trabalho de plugin.

**Referências da base**
- `contrato-motor.md`:
  - os três tipos passam de "não implementados" para implementados com a chave, e `linkedin_reply_comment` segue não
    implementado;
  - contrato de `content` de cada tipo;
  - pegadinhas: a chave só liga em campanha pausada e sem matrícula; desligar a chave em campanha no ar pula os passos;
    o teto é por tipo e global entre campanhas; o LinkedIn soma as curtidas de rotina e de campanha (80 + 15 = 95, perto
    do limite prático de ~100); o comentário é irreversível.
- `sql-receitas.md`, na única ordem que o banco aceita: criar pausada → sequência com os passos e o idioma → ligar a
  chave → carregar leads → status e prévia → resumo → "sim" → ativar.
- `como-falar-com-usuario.md`:
  - nomes simples: "visitar o perfil", "curtir um post", "comentar um post";
  - como dizer que o passo sem post elegível é pulado;
  - que pausar só interrompe o futuro;
  - que o comentário não se apaga pela integração;
  - que o comentário deve ser removido à mão antes de apagar o cadastro do lead (LGPD).

**Montagem (`criar-campanha-outbound`)**
- Toda decisão de negócio aparece com padrão sugerido e pergunta explícita:
  - quais passos e em que ordem;
  - quantos comentários e com que intervalo: sugestão de até 2, com 4 dias entre eles, sem impor (RF-28);
  - tipo de reação, com padrão like;
  - orientação de tom, opcional;
  - idioma: é o da campanha, perguntado como hoje e gravado em todo passo de comentário (RF-38);
  - contas e tetos por tipo.
- Resumo do RF-42 obrigatório antes do "sim", com:
  - passos novos e tetos;
  - aviso de que a visita é visível, mas não identifica a conta em modo privado;
  - aviso de que o comentário é irreversível e só sai à mão, pela conta que comentou;
  - exemplos reais pela prévia, no idioma da campanha;
  - a campanha continua pausada até o "sim".

**Status (`status-campanha-outbound`)**
- Volume por tipo junto de convite e mensagem, comentários com texto, pulados e descartes por família, respostas a
  comentários, cota por conta e tipo, e `uncertain` pendente.
- Saída textual e estruturada, tabelas com cabeçalho nomeado e nada que dependa de cor.

**Recusas honestas**
- Pedido de apagar comentário: explicar que não há remoção pela integração e entregar a lista de remoção.
- Pedido de pôr passos novos em campanha existente: recusar e oferecer criar uma campanha nova (RF-19, fora do escopo).

**Versão e docs**
- `plugin.json` em 0.5.0 (hoje 0.4.2) e README do plugin.
- Docs que hoje dizem que esses passos são ignorados: o `CLAUDE.md` da raiz (seção "Engine model"),
  `v2/implementacoes/engajamento/CLAUDE.md` (a decisão do v1 que este PRD reverte) e o `INDEX.md`.
- Revisar o smoke histórico com `linkedin_visit` em `v2/implementacoes/smoke-tests.md` § 2.2.
</requirements>

## Subtarefas

- [x] 9.1 Criar a branch da tarefa e registrar que ela só vai para `main` na 10.0.
- [x] 9.2 Referências da base: `contrato-motor.md`, `sql-receitas.md` e `como-falar-com-usuario.md`.
- [x] 9.3 `criar-campanha-outbound`: montagem dos passos, perguntas e resumo do RF-42.
- [x] 9.4 `status-campanha-outbound`: blocos novos e recusas.
- [x] 9.5 `plugin.json`, README do plugin e docs.
- [x] 9.6 Suíte de texto e suíte de banco.
- [x] 9.7 Roteiro conversacional escrito, parando antes do "sim".

## Detalhes de implementação

Ver `techspec.md` § "Visão dos componentes" (Plugin), § "Conformidade com skills" e § "Conformidade com rules", e o
PRD § "Experiência do usuário". O molde de suítes de skill é o da 9.0 do v1: texto em
`../../013_skill_engajamento.unit.test.mjs` e contrato com as RPCs em `../../013_skill_engajamento.test.sql` (#99).
**Não reproduzir a implementação aqui.**

## Critérios de sucesso

- Um operador não-técnico monta uma campanha com os passos novos e chega ao resumo sem ver SQL nem jargão.
- Nenhum caminho da conversa liga a campanha sem o resumo do RF-42 e um "sim".
- As receitas executam como escritas, na única ordem que o banco aceita.
- Plugin em 0.5.0 numa branch sem merge, e nenhum doc diz que os passos são ignorados sem citar a chave.

## Testes da tarefa

- [x] **Testes unitários** (Node) — **56/56** — suíte de texto no molde de `../../013_skill_engajamento.unit.test.mjs`, lendo com
  fim de linha normalizado (#116) e com guarda de contagem. Cobre:
  - jargão proibido nas falas do usuário, com canário (#100, #101);
  - parágrafos obrigatórios do resumo (irreversível, visita visível e modo privado, exemplos, pausada até o "sim"),
    com canário;
  - 2 comentários a cada 4 dias oferecidos como sugestão, não como regra;
  - pergunta de idioma e gravação em todo passo de comentário;
  - nenhum caminho que adicione passo em campanha existente e nenhum texto dizendo que pausar remove comentário;
  - tabelas com cabeçalho nomeado (#119);
  - "sim" antes de ativar em todo caminho (#103, #118);
  - nenhum caminho relativo entre skills.
- [x] **Testes de integração** (banco) — **23/23** — no molde de `../../013_skill_engajamento.test.sql`: toda chave que a skill
  imprime existe no retorno do status e da prévia (#107); todo `p_*` usado existe na assinatura; a ordem das receitas é
  a única aceita (chave depois de carregar leads e passo de comentário sem idioma são recusados); os blocos SQL de
  `sql-receitas.md` executam como escritos, em transação desfeita.
- [x] **Testes E2E** — roteiro **escrito** em `../../034_skill_passos_engajamento.roteiro.md` (20 passos, com a
  verificação do registro e as 8 regras de reprovação). **Executá-lo é a 10.0.**

> ⚠️ **Correção de premissa deste arquivo, achada pelo review:** onde os requisitos e o critério de sucesso
> dizem *"a única ordem que o banco aceita"*, o certo é **"a ordem de montagem"**. O trigger confere **três
> condições no instante em que a chave é ligada** (campanha `paused`, zero matrícula, idioma em todo passo de
> comentário **que já exista**) — não uma ordem. Ligar a chave cedo demais **passa**, e um passo de comentário
> criado depois escapa dele (#128): a segunda camada é conferir `resumo_ativacao.comentarios_sem_idioma = 0`
> antes de ativar. O que é de mão única é o outro lado: **depois de carregar os leads, a chave não volta mais**
> naquela campanha.

## Arquivos relevantes

- `techspec.md` § "Visão dos componentes", § "Conformidade com skills" e § "Conformidade com rules"; `prd.md`
  § "Experiência do usuário".
- `../../../../../plugins/CLAUDE.md` — regras do plugin.
- `../../../../../plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md`, `sql-receitas.md`
  e `como-falar-com-usuario.md`.
- `../../../../../plugins/outbound-campaigns/skills/criar-campanha-outbound/SKILL.md` e
  `../../../../../plugins/outbound-campaigns/skills/status-campanha-outbound/SKILL.md`.
- `../../../../../plugins/outbound-campaigns/.claude-plugin/plugin.json` e `../../../../../plugins/outbound-campaigns/README.md`.
- `../../../../../plugins/outbound-campaigns/skills/engajamento/references/mensagens-engajamento.md` — texto de
  irreversibilidade do v1.
- `../../013_skill_engajamento.unit.test.mjs`, `.test.sql` e `.roteiro.md` — moldes das suítes e do roteiro.
- Docs: `../../../../../CLAUDE.md`, `../../CLAUDE.md`, `../../../INDEX.md` e `../../../smoke-tests.md`.
- **A criar:** `../../0NN_skill_passos_engajamento.unit.test.mjs`, `.test.sql` e `.roteiro.md`.

## Resultado (2026-09-21)

**Entregue na branch `feat/passos-engajamento-plugin-0.5.0`, sem merge em `main`** (decisão 1: publicar é a
10.0). Plugin em **0.5.0**.

| Onde | O que mudou |
|---|---|
| `motor-outbound-base/SKILL.md` | gotcha 6: os três passos, a chave, a ordem obrigatória e a irreversibilidade |
| `references/contrato-motor.md` | os três tipos viram **implementados com a chave** (e `linkedin_reply_comment` segue não implementado), com o `content` de cada um; 6 gotchas novos (7 a 12): a janela única da chave, "desligar é pular, não parar", os tetos 30/15/8 e a soma 80+15=95, a irreversibilidade + LGPD, o passo pulado com motivo, e o idioma sem fallback |
| `references/sql-receitas.md` | **§3b**: a ordem de montagem (com o que o banco confere **e o que não confere** ao ligar a chave), os passos, as 3 recusas do trigger traduzidas **pela frase literal**, o status com as duas leituras obrigatórias antes de ativar, a prévia (limites, os 8 `motivo_parada`, 401/404/409) e a parada de emergência |
| `references/como-falar-com-usuario.md` | os nomes simples, 8 linhas novas na tabela de tradução, as decisões de negócio da montagem, o preset "LinkedIn com aquecimento" e as **quatro frases** (passo pulado · pausar só o futuro · não se apaga daqui · LGPD antes de apagar o cadastro) |
| `criar-campanha-outbound/SKILL.md` | **Fase 3b** (montagem: 6 decisões com pergunta, aviso de permanência **antes** da escolha, 2/4 dias como sugestão), **Fase 3c** (ligar antes das pessoas, com o limite do trigger explicado) e **Fase 7b** (o resumo do RF-42) + a seção de recusas |
| `status-campanha-outbound/SKILL.md` | seção 4 com 6 blocos (`ENGAJAMENTO-VOLUME`, `COMENTARIOS-PUBLICADOS`, `PODE-TER-SAIDO`, `PULADOS-E-DESCARTES`, `RESPOSTAS-AOS-COMENTARIOS`, `COTAS-POR-PERFIL`) e seção 5 com as recusas honestas |
| docs | raiz `CLAUDE.md` (§ Engine model), `engajamento/CLAUDE.md` (a decisão do v1 que este PRD reverte), `INDEX.md` e `smoke-tests.md § 2.2` |

**Suítes, rodadas do arquivo salvo:** Node **56/56** (`a3fbccd8…`, 8 canários) e banco **23/23**
(`b4e58495…`, md5 provado pelo envelope). Zero resíduo `_t34`; depois da rodada, chave `false` nas 32
campanhas, ledger vazio, os 13 tetos em 30/15/8 e nenhuma sequência com passo novo (RF-44 segue limpo).
Contratos **#169–#173**.

**Review tratado no mesmo dia** (`9_task_review.md`; detalhe em `../../README.md` § "Tratamento do review da
9.0"): **C1** o resumo imprimia os tetos de cor e agora os lê da conta (a piloto roda com 5, não 8); **M1** a
promessa de "única ordem que o banco aceita" era falsa — o trigger confere três condições no instante do
`update`, e a compensação virou regra na base; **M2** faltava traduzir `barreira_indisponivel` e a asserção era
de mão única; **M3** dois caminhos escritos de ativação não citavam o resumo; **M4** a **M7** e os 7 minors
também tratados. A suíte cresceu de 52 para 56 e de 22 para 23 asserções, e duas delas (**10b** e **12b**)
reprovam exatamente o texto de antes do review.

**O que ficou para a 10.0:** executar o roteiro (`../../034_skill_passos_engajamento.roteiro.md`), chamar a
prévia de verdade por HTTP com leads reais, e o merge/publicação do plugin.
