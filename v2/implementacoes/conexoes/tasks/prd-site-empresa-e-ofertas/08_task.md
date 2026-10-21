# Tarefa 8.0: Skill e plugin 0.7.1, documentação e credenciais

## Visão geral

A superfície que o time usa. A skill `campanha-conexoes` passa a perguntar os campos novos da oferta, mostra a linha do
site no quadro de custo e tempo da Etapa 5, traduz o motivo "empresa concorrente" na triagem e apresenta as colunas
novas da planilha. O plugin sobe para **0.7.1** (incremento numa feature existente: patch). Documentação e
credenciais atualizadas.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (`como-falar-com-usuario.md`: esconder a máquina, nunca uma decisão).
- `writing-skills`, `verification-before-completion`.
</skills>

<requirements>
- Etapa 2 (`OFERTA-CAMPOS`, `OFERTA-CONFIRMA`): os campos do formato 2, setores mostrados como lista para escolher,
  contraindicação pedida como "algo que se vê"; receitas §1/§2 com a assinatura nova.
- Etapa 5 (`CUSTO-E-TEMPO-PERFIS`): linha própria do site, **todo número de `{chave}`** (suíte `036`, caso 07); fala
  "o site da empresa", nunca "crawl", "Markdown" ou provedor (caso 17).
- `TETO-E-CORTE`: o teto cobre perfis, site e IA.
- Etapa 6 (`TRIAGEM`) e receitas §5: `empresa_concorrente` traduzido.
- `PLANILHA-1`: as colunas novas explicadas; continuam só de leitura.
- Plugin 0.7.1 (`plugin.json`, `README.md` do plugin, `v2/README.md`); `CREDENCIAIS.md` §3 com `CRAWL4AI_API_KEY`
  (Edge Function Secret, contrata plano e compra crédito); `INDEX.md`, `conexoes/README.md` (contratos `CX-NN` novos e
  dívidas), `conexoes/CLAUDE.md`.
- Suítes `035`/`036` atualizadas e verdes, com os mutantes.
</requirements>

## Subtarefas

- [ ] 8.1 Receitas (`receitas-conexoes.md` §1, §2, §4, §5, §7) e a tabela §0 com a assinatura nova. ✅ **Adiantado no
  review da 1.0 (21/10):** §0 (assinatura v2 do upsert), §1 (o catálogo com as colunas do formato 2) e §2 (o bloco do
  upsert e o texto dos obrigatórios e das recusas) — só o SQL da receita, igual byte a byte ao `c_rec` da `035`; a `036`
  voltou a 24/24 (27/27 mutantes). Falta aqui: §4, §5 e §7, e a conversa (`OFERTA-CAMPOS`, `OFERTA-CONFIRMA`, a
  `SKILL.md`, que ainda diz "os seis campos").
- [ ] 8.2 Mensagens (`OFERTA-CAMPOS`, `OFERTA-CONFIRMA`, `CUSTO-E-TEMPO-PERFIS`, `TETO-E-CORTE`, `TRIAGEM`,
  `PLANILHA-1`) e a `SKILL.md`.
- [ ] 8.3 Suítes `035`/`036` e mutantes.
- [ ] 8.4 Plugin 0.7.1 e documentação; `CREDENCIAIS.md`.
- [ ] 8.5 A skill numa sessão de verdade (`claude -p --plugin-dir`) até a Etapa 6, numa rodada de teste.

## Detalhes de implementação

`techspec.md` § "Visão dos componentes" (linha da skill) e o mapa de pontos de mudança levantado para a techspec
(Etapas 2, 5, 6 e 8; asserções da `035`/`036`).

## Critérios de sucesso

- `035` e `036` verdes com os mutantes; nenhum termo técnico na fala.
- A conversa cadastra uma oferta no formato 2 sem SQL e mostra a linha do site com os números lidos.

## Testes da tarefa

- [ ] Testes unitários — `036` (texto da skill) e mutantes.
- [ ] Testes de integração — `035` (receita × banco) e a sessão real do 8.5.
- [ ] Testes E2E — coberto pela 9.0.

## Arquivos relevantes

- `plugins/outbound-campaigns/skills/campanha-conexoes/{SKILL.md, references/receitas-conexoes.md, references/mensagens-conexoes.md}`
- `plugins/outbound-campaigns/.claude-plugin/plugin.json`, `plugins/outbound-campaigns/README.md`
- `035_ob_cx_receitas.test.sql`, `036_ob_cx_skill.unit.test.mjs`, `036_ob_cx_skill.mutantes.mjs`
- `CREDENCIAIS.md`, `v2/README.md`, `v2/implementacoes/INDEX.md`, `conexoes/README.md`, `conexoes/CLAUDE.md`
