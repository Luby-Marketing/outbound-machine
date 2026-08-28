# T10 — `motor-outbound-base/SKILL.md`: citar o reference novo + gotcha

**Bloco:** B (plugin) · **Depende de:** T09 · **Bloqueia:** T11, T12, T13
**Arquivo:** `plugins/outbound-campaigns/skills/motor-outbound-base/SKILL.md` (55 linhas hoje)

**Status:** ✅ **concluída em 2026-08-28** · duas adições no SKILL.md · 5/5 critérios verificados

## Objetivo

Fazer o reference novo existir para as skills de tarefa (elas descobrem os references pela lista da base) e
registrar, entre os gotchas do motor, o limite que mais confunde: **a lista de bloqueio não é aplicada no envio**.

## Passos

1. Na seção **"Referências desta base"**, acrescentar uma linha no mesmo formato das outras:
   - **`bloqueio-empresas.md`** — a lista de empresas que não devem ser prospectadas (`block_company`): os 6
     motivos, os dois níveis de casamento, e as receitas das RPCs de bloqueio. **Leia sempre que entrar lead**
     (criar campanha / adicionar leads) e na skill `/bloqueio`.
2. Na seção **"Gotchas do motor que TODA skill precisa respeitar"**, acrescentar um item numerado (vai como o 6):
   > **A lista de bloqueio não é aplicada pelo motor no envio.** Ela é conferida em **dois momentos**: na
   > **entrada de leads** (criar campanha / adicionar leads) e ao **bloquear uma empresa** (varredura de quem já
   > está matriculado). Quem já estava dentro antes de a empresa ser bloqueada **continua recebendo** até alguém
   > rodar a varredura. O gerador offline `scripts/csv_to_ob_leads.py` **não confere nada disso**.
3. Não mexer em mais nada do arquivo. Manter o tom e a formatação existentes.

## Critérios de aceite

- [x] A lista de references tem a linha nova, no mesmo formato das demais, com o nome de arquivo exato criado na T09.
- [x] O gotcha novo está na lista numerada, sem renumerar errado os existentes (1–5 intactos).
- [x] O frontmatter (`name`, `description`) **não** mudou.
- [x] Nenhuma outra seção do arquivo foi alterada (`git diff` mostra só as duas adições).
- [x] Texto em pt-BR, sem jargão de SQL no que é visível ao usuário.

## Requisitos de segurança

- ⛔ **Não altere o `description` do frontmatter** — é o que faz a skill-base ser encontrada; mexer nele pode
  quebrar o carregamento das três skills de tarefa.
- ⛔ Não remova nem reescreva os 5 gotchas existentes (`paused` é a trava, nota no convite, cobertura, idioma,
  `connection_sent_at`) — cada um é uma lição paga em produção.
- Nenhum segredo, nenhum dado de prospect no arquivo.
- Sem caminho relativo para outra skill.

## Rollback

`git checkout -- plugins/outbound-campaigns/skills/motor-outbound-base/SKILL.md`
