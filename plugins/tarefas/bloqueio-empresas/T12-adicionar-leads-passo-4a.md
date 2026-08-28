# T12 — `adicionar-leads-campanha`: passo 4a (conferência de bloqueio)

**Bloco:** B (plugin) · **Depende de:** T03, T04, T09, T10 · **Bloqueia:** T17
**Arquivo:** `plugins/outbound-campaigns/skills/adicionar-leads-campanha/SKILL.md` (79 linhas hoje)

**Status:** ✅ **concluída em 2026-08-28** · passo 4a inserido (35 linhas, só inserção) · 7/7 critérios verificados

## Objetivo

O mesmo passo da T11, agora na skill de adicionar leads — **entre o passo 4** (`process` do CSV) **e o passo 5**
(enriquecimento), e **antes do passo 6** (`confirm`).

## A ordem, que aqui é o ponto delicado

O fluxo hoje é: 1 escolher campanha · 2 descobrir canais · **3 aviso de "campanha no ar"** · 4 CSV/`process` ·
5 enriquecer · 6 `confirm` · 7 recapitular.

São **duas confirmações separadas e nenhuma engole a outra**:

| # | confirmação | sobre o quê |
|---|---|---|
| 3 | "essa campanha já está enviando — as pessoas novas começam a receber em minutos. Confirma?" | o **estado da campanha** |
| 4a | destino de cada empresa bloqueada | **quem** entra |

O "sim" do passo 3 **não** vale como decisão de bloqueio, e vice-versa. Ambas acontecem **antes do `confirm`**.

## O que o passo 4a tem que dizer

Igual à Fase 5a da skill de criar (T11):
1. Rodar `ob_block_check_job(<job_id>)` sempre, em silêncio, logo após o `process`.
2. Zero achados → **não fala nada**, segue para o 5.
3. Com achados → reproduzir o **bloco canônico** do reference `bloqueio-empresas.md` (tabela + 3 opções +
   atalho "todas"), sugerida = **tirar só desta campanha**, "ignorar" nunca sugerida, motivo vazio como
   *não informado*.
4. `ob_block_apply_decision` por empresa, depois da escolha.
5. Relato: *"as pessoas dessas empresas ficaram guardadas no banco, mas fora desta campanha"*.
6. **Reforço específico desta skill:** se a campanha está **no ar**, diga que sem a decisão as pessoas dessas
   empresas começariam a receber em minutos — é o cenário de dano imediato.

## Critérios de aceite

- [x] O passo 4a existe entre o 4 e o 5, no formato de heading do arquivo.
- [x] O texto manda carregar o reference e **reproduzir o bloco canônico** (sem duplicar a regra).
- [x] Está escrito que o "sim" do passo 3 **não substitui** a decisão de bloqueio e vice-versa.
- [x] A conferência acontece **antes do `confirm`** (passo 6) — explícito no texto.
- [x] "Silêncio quando não há achado" está explícito.
- [x] O passo 3 (aviso de campanha no ar) e o passo 6 (`confirm` só com "sim") continuam intactos.
- [x] `git diff` mostra só a inserção. Frontmatter inalterado.

## Requisitos de segurança

- ⛔ **Nesta skill a campanha pode estar no ar**: uma decisão aplicada depois do `confirm` chega **depois do
  primeiro e-mail**. A conferência é obrigatoriamente pré-`confirm`.
- ⛔ **Não colapse as duas confirmações numa só pergunta.** Perguntar "confirma tudo?" faz o usuário aprovar
  envio e destino de bloqueados no mesmo "sim".
- ⛔ Nunca aplique decisão sem escolha do usuário; "ignorar" nunca é sugerida.
- ⛔ Nenhuma instrução de ler CSV para o contexto ou gerar `INSERT` inline.
- Exemplos com empresas fictícias; nenhum segredo no arquivo.

## Rollback

`git checkout -- plugins/outbound-campaigns/skills/adicionar-leads-campanha/SKILL.md`
