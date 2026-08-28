# T16 — `plugin.json` 0.3.0 e `README.md` do plugin

**Bloco:** B (plugin) · **Depende de:** T13, T14 · **Bloqueia:** T17 (instalação para o teste)
**Arquivos:** `plugins/outbound-campaigns/.claude-plugin/plugin.json`, `plugins/outbound-campaigns/README.md`

**Status:** ✅ **concluída em 2026-08-28** · versão 0.3.0 · README com `/bloqueio` e o limite · 5/5 critérios verificados (o de runtime fechou na T17)

## Objetivo

Publicar a capacidade nova: subir a versão menor e descrever a skill `/bloqueio` no README, no mesmo tom das
outras três.

## Passos

1. `plugin.json`: `"version": "0.2.0"` → `"0.3.0"`. Acrescentar à `description` a menção à manutenção da lista
   de empresas bloqueadas (uma oração, sem inchar o texto). Acrescentar `"bloqueio"` e `"block_company"` aos
   `keywords`.
2. `README.md`: acrescentar a skill/comando `/bloqueio` na lista, com 2–3 linhas: o que faz (bloquear · liberar ·
   consultar), que a conferência acontece **sozinha** na entrada de leads, e o limite: **o motor não checa
   bloqueio no envio** — quem já estava dentro só sai pela varredura.
3. ⛔ **`marketplace.json` não muda** (o PRD é explícito).
4. Conferir que `author` e `name` continuam idênticos.

## Critérios de aceite

- [x] `plugin.json` é JSON válido, `version` = `0.3.0`, `name` e `author` inalterados.
- [x] `plugins/.claude-plugin/marketplace.json` **não** aparece no `git diff`.
- [x] README lista `/bloqueio` junto de `/campanha-nova`, `/campanha-leads`, `/campanha-status`.
- [x] O README diz o limite (motor não checa no envio) — sem esconder.
- [x] `claude --plugin-dir "C:/dev/Tasks/outbound_machine/plugins/outbound-campaigns"` carrega o plugin sem erro e as **4** skills aparecem. → ✅ **feito na T17 (28/08/2026)**: `claude --plugin-dir <caminho> plugin details outbound-campaigns` carregou o plugin em **0.3.0** sem erro, com as **5 skills** (4 de tarefa + a base) e os **4 comandos**, `/bloqueio` entre eles. Aqui foi conferida a ESTRUTURA: `plugin.json` é JSON válido, os 5 `SKILL.md` (4 de tarefa + a base) têm frontmatter com `name` e `description`, e os 4 comandos têm frontmatter + `$ARGUMENTS`.

## Requisitos de segurança

- ⛔ Não altere `name` do plugin nem os `name` das skills — quebra instalação existente do time.
- ⛔ Não publique no README nenhum segredo, nome de secret com valor, id de campanha de cliente ou dado de prospect.
- ⛔ Não descreva a Talent Pool nem sugira usar o plugin nela.
- O README **não** pode prometer que o motor bloqueia no envio: promessa falsa de proteção é pior que a falta
  dela.

## Rollback

`git checkout -- plugins/outbound-campaigns/.claude-plugin/plugin.json plugins/outbound-campaigns/README.md`
