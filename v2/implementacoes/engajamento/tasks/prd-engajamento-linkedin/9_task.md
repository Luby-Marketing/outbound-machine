# Tarefa 9.0: Skill `/engajamento` (pt-BR, plugin `outbound-campaigns`)

## Visão geral

Criar a skill conversacional `/engajamento` (e o comando correspondente) no plugin `outbound-campaigns`, em **pt-BR e sem SQL**, que opera toda a rotina por baixo via as RPCs `ob_eng_*`. Cobre o fluxo **criar → resumo de segurança → confirmar → ativar → status → editar → parar** com **confirmação explícita** antes de gerar engajamento real (RF-16), seguindo a regra de ouro "esconder a máquina, nunca esconder decisão de negócio" (RF-01…RF-04, RF-16, RF-17).

> **Escopo alterado em 2026-09-09:** **não existe comando de desfazer** — o RF-11 saiu do v1 porque o
> provedor não tem rota de remoção de reação (`prd.md` § *Fora do escopo*). A skill tem de **tratar o
> pedido de desfazer**, e a única resposta honesta é dizer que a reversão automática não existe e
> entregar a lista de publicações curtidas para remoção manual. **Nunca** oferecer um "desfazer" que
> não reverte, e **nunca** deixar o usuário deduzir que parar reverte.

<skills>
### Conformidade com skills

- **`outbound-campaigns:motor-outbound-base`** — **base obrigatória**; `como-falar-com-usuario.md` (UX pt-BR, esconder a máquina), contrato do motor.
- **`outbound-campaigns:criar-campanha-outbound`** / **`adicionar-leads-campanha`** / **`status-campanha-outbound`** — padrões de picker de campanha, CSV, load dry-run→real e report pt-BR a reaproveitar.
- **`skill-best-practices`** / **`writing-skills`** — autoria da skill (estrutura, gatilhos, thin skill que carrega a base).
- **`testing-boss`** — roteiro de teste conversacional em dry-run.
</skills>

<requirements>
- Carregar **`motor-outbound-base` primeiro** (padrão do plugin); manter a skill **fina** (conhecimento comum fica na base, sem duplicar contrato).
- **Fluxo de criação (RF-01…RF-04):** disparo por comando/linguagem natural → escolher **alvo** (CSV e/ou campanha `ob_*`) → escolher **conta(s)** → escolher **reação** e **duração** → **resumo de segurança** (nº de leads-alvo, conta(s), reação, duração, janela, tetos, supressões aplicadas) → **confirmação explícita** → rotina ativa.
- **Rotina independente (RF-02):** permitir "campanha só de engajamento" sem exigir e-mail/convite.
- **Editar (RF-12):** alterar duração, reação, contas ou leads → confirmação; passa a valer para as próximas ações.
- **Parar (RF-10):** "parar o engajamento X" → nenhuma ação nova; dizer **quantas reações permanecem no ar** e que parar **não** as remove.
- **Pedido de desfazer (ex-RF-11, fora do escopo):** "desfazer o engajamento X" → responder que **a remoção automática não está disponível**, explicar em uma linha (o LinkedIn, via nosso provedor, não permite remover a reação por integração) e **entregar a lista** de publicações curtidas daquele lead/rotina, com link, para remoção manual. Sem jargão, sem "erro", sem promessa.
- **Status (RF-14):** "status do engajamento X" → relatório legível com os 4 blocos; o detalhe por lead é a lista de remoção manual.
- **UX/acessibilidade:** linguagem simples de marketing, **zero jargão técnico** (sem "dry-run", "enrollment", "tabela"); erros claros e acionáveis; saída **textual e estruturada**, legível em terminal, **sem depender de cor**; números e estados sempre rotulados.
- Avisar o usuário quando o mercado for BR mas as contas forem `market='us'` (reage em horário US) — Fase 0 da skill.
- Chamar as RPCs `ob_eng_*` por baixo (nunca expor SQL ao usuário — RF-17).
</requirements>

## Subtarefas

- [x] 9.1 Criar a skill `/engajamento` e o comando no plugin, carregando `motor-outbound-base` primeiro.
- [x] 9.2 Implementar o fluxo de criação (alvo → contas → reação → duração → resumo → confirmação).
- [x] 9.3 Implementar status (4 blocos), parar e editar.
- [x] 9.3b Implementar a resposta ao **pedido de desfazer**: recusa clara + lista de publicações curtidas para remoção manual.
- [x] 9.4 Escrever as mensagens pt-BR (padrões de `como-falar-com-usuario.md`) e os avisos de borda (sem post, mercado US, teto atingido).
- [x] 9.5 Roteiro de teste conversacional em dry-run e verificação do ledger.

## Detalhes de implementação

Ver `techspec.md` § "Componentes → Skill `/engajamento`", § "Conformidade com skills" e § "Abordagem de testes → E2E". Reaproveitar os padrões das skills de campanha existentes; seguir `.../motor-outbound-base/references/como-falar-com-usuario.md`. Skill nova em `outbound-campaigns/skills/`; comando novo em `outbound-campaigns/commands/`. **Não reproduzir a implementação** — referenciar os padrões.

## Critérios de sucesso

- Um operador não-técnico cria, ativa, consulta, edita e para uma rotina **sem ver SQL** (RF-17).
- O **resumo de segurança** aparece e exige **confirmação explícita** antes de qualquer engajamento real (RF-16).
- Ao pedir para desfazer, o usuário recebe uma **recusa clara** (não um erro) **com a lista** de publicações a remover à mão — e em nenhum momento a skill sugere que houve reversão.
- Como a reação é **irreversível pela API**, a confirmação de ativação diz isso: o resumo de segurança tem de deixar explícito que as reações não poderão ser desfeitas automaticamente.
- Casos de borda (lead sem post, mercado US, teto atingido) têm mensagens claras e acionáveis.
- Saída legível em terminal, sem depender de cor; números/estados rotulados.

## Testes da tarefa

- [x] **Testes unitários** — `013_skill_engajamento.unit.test.mjs`, **49/49 PASS**: as mensagens pt-BR e as ramificações de confirmação, mais os canários que provam que os detectores funcionam (sem eles, um regex quebrado dá verde para sempre).
- [x] **Testes de integração** — `013_skill_engajamento.test.sql`, **31/31 PASS** sem resíduo: cada campo que um bloco de mensagem imprime existe com aquele nome, e ativar antes de carregar é recusado (a ordem da skill é a única que o banco aceita).
- [x] **Testes E2E** — o roteiro está escrito (`013_skill_engajamento.roteiro.md`, 18 passos + verificação do ledger, parando **antes** do "sim" da ativação); **executá-lo é a 10.0**.

## Arquivos relevantes

- `outbound-campaigns/skills/engajamento/` — **nova** skill; `outbound-campaigns/commands/` — **novo** comando.
- `.../motor-outbound-base/references/como-falar-com-usuario.md` — UX pt-BR obrigatória.
- Depende de: RPCs `ob_eng_*` (5.0, 6.0, 7.0), alertas de ciclo de vida (8.0).
- `techspec.md` § "Conformidade com skills" / "Abordagem de testes".
