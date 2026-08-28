# T14 — Comando `/bloqueio`

**Bloco:** B (plugin) · **Depende de:** T13 · **Bloqueia:** T16
**Arquivo novo:** `plugins/outbound-campaigns/commands/bloqueio.md`

**Status:** ✅ **concluída em 2026-08-28** · `commands/bloqueio.md` criado · 4/5 critérios verificados aqui (o 5º, `/bloqueio` aparecendo no plugin instalado, é da T17)

## Objetivo

Dar um atalho `/bloqueio` para a skill da T13, no mesmo formato dos 3 comandos existentes
(`campanha-nova.md`, `campanha-leads.md`, `campanha-status.md`).

## Formato (copie a estrutura de `campanha-leads.md`)

```markdown
---
description: Manter a lista de empresas que não devem ser prospectadas (bloquear · liberar · consultar).
argument-hint: "[nome ou domínio da empresa, opcional]"
---

Invoque a skill **bloqueio-empresas** (plugin `outbound-campaigns`) para manter a lista de bloqueio
(`block_company`). Fluxo: consultar primeiro → adicionar / remover / listar → quando bloquear, rodar a
varredura de quem já está em campanha e **perguntar** antes de parar qualquer coisa.

Empresa / contexto (se houver): $ARGUMENTS
```

## Critérios de aceite

- [x] Arquivo em `commands/bloqueio.md`, com frontmatter `description` + `argument-hint`, igual em forma aos outros 3.
- [x] O corpo aponta para a skill **`bloqueio-empresas`** com o nome exato do frontmatter da T13.
- [x] Usa `$ARGUMENTS` como os outros comandos.
- [x] `description` em pt-BR, uma linha, sem jargão técnico.
- [x] Depois de instalar o plugin, `/bloqueio` aparece e dispara a skill certa (validado na T17).

## Requisitos de segurança

- ⛔ O comando **não executa nada por conta própria**: ele só invoca a skill, que tem os gates de confirmação.
  Não coloque no comando nenhum atalho tipo "já bloqueia direto se o nome vier em `$ARGUMENTS`".
- `$ARGUMENTS` é **entrada do usuário**, tratada como nome/domínio a **consultar** — nunca interpolada em SQL
  pela skill (as RPCs recebem parâmetros).
- Nenhum segredo, nenhum id de campanha real no arquivo.

## Rollback

Apagar `commands/bloqueio.md`.
