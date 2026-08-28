# T11 — `criar-campanha-outbound`: Fase 5a (conferência de bloqueio)

**Bloco:** B (plugin) · **Depende de:** T03, T04, T09, T10 · **Bloqueia:** T17
**Arquivo:** `plugins/outbound-campaigns/skills/criar-campanha-outbound/SKILL.md` (237 linhas hoje)

**Status:** ✅ **concluída em 2026-08-28** · Fase 5a inserida (25 linhas, só inserção) · 8/8 critérios verificados

> **Correção fora do escopo original, autorizada pelo usuário em 2026-08-28:** a Fase 5 dizia que o `confirm`
> era a "Fase 7" — é a **Fase 6**. Erro anterior a esta tarefa, encontrado ao conferir a ordem 5 → 5a → 5b → 6.
> Uma palavra, aplicada junto com a T12.

## Objetivo

Inserir um passo **5a — conferência contra a lista de bloqueio** entre a **Fase 5** (`process` do CSV) e a
**Fase 5b** (pergunta de enriquecimento), sem tocar em nada mais do fluxo.

## Onde exatamente

Hoje o arquivo tem: `### Fase 5 — As pessoas (CSV)` → `#### ⛔ Fase 5b — PERGUNTA OBRIGATÓRIA: enriquecer?`.
O passo novo entra **entre os dois**, como `#### Fase 5a — conferência contra a lista de bloqueio`.

## O que o passo tem que dizer

1. **Rode sempre, em silêncio**, logo depois do `process`: `ob_block_check_job(<job_id>)`.
2. **Zero achados → não fale nada.** Siga direto para a 5b. Não anuncie que conferiu.
3. **Com achados**, reproduza o bloco canônico do reference `bloqueio-empresas.md` (⛔ não escreva um do seu
   jeito):
   - a frase de abertura com o número de empresas;
   - a tabela **Empresa · Motivo · Pessoas · Como identifiquei** (`domínio (certeza)` / `nome parecido (pode ser
     homônimo)`), motivo vazio como *não informado* — e diga que isso enfraquece a decisão;
   - as 3 opções por empresa: **tirar só desta campanha** (sugerida) · **não contatar nunca** · **ignorar e
     mandar mesmo assim**;
   - o atalho: *"quer aplicar 'tirar só desta campanha' em todas, ou decidir uma a uma?"*.
4. **Decisão por empresa** → `ob_block_apply_decision(job, block_id, decisao)` para cada uma.
5. No relato final da fase, a frase exigida pelo PRD: *"as pessoas dessas empresas ficaram guardadas no banco,
   mas fora desta campanha"*.
6. Uma linha de aviso: se por algum motivo a lista tiver entrado pelo gerador offline
   (`scripts/csv_to_ob_leads.py`), **a conferência não aconteceu** — avise o usuário.

## Critérios de aceite

- [x] O passo 5a existe entre a Fase 5 e a 5b, no formato de heading do arquivo.
- [x] O texto manda **carregar o reference** `bloqueio-empresas.md` e **reproduzir o bloco canônico**, em vez de
      redigir a tabela de novo (nenhuma duplicação da regra dentro da skill).
- [x] "Silêncio quando não há achado" está explícito.
- [x] A sugerida é **tirar só desta campanha** e "ignorar" **não** aparece como sugestão.
- [x] A ordem 5 → 5a → 5b → 6 (`confirm`) está clara e a decisão de bloqueio vem **antes** do `confirm`.
- [x] A Fase 5b (enriquecimento) continua intacta, incluindo o "⛔ PERGUNTA OBRIGATÓRIA" e o gate de custo do Apollo.
- [x] `git diff` mostra **só** a inserção do 5a (nenhuma outra fase alterada).
- [x] Frontmatter inalterado.

## Requisitos de segurança

- ⛔ **A conferência vem antes do `confirm` (Fase 6).** Depois do `confirm` a matrícula já existe e a campanha
  pode disparar — a decisão do usuário chegaria tarde.
- ⛔ **Nunca aplique uma decisão sem o usuário escolher.** "Tirar só desta campanha" é *sugestão*, não default
  automático; "ignorar" nunca é sugerido.
- ⛔ Não altere o gate de custo do Apollo na 5b (só roda o real com "sim" explícito).
- ⛔ Não introduza nenhuma instrução de ler o CSV para o contexto ou gerar `INSERT` — a ingestão continua 100%
  server-side.
- Nenhum dado de prospect real nos exemplos do texto (use empresas fictícias).
- Nenhum segredo no arquivo.

## Rollback

`git checkout -- plugins/outbound-campaigns/skills/criar-campanha-outbound/SKILL.md`
