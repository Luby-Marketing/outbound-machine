# T18 — Registrar as migrações no `INDEX.md` do motor

**Bloco:** C · **Depende de:** T01–T08 (aplicadas) e T17 (aprovadas) · **Bloqueia:** nada
**Arquivo:** `v2/implementacoes/INDEX.md`

**Status:** ✅ **concluída em 2026-08-28** · seção nova no INDEX.md · 5/5 critérios verificados

## Objetivo

`v2/implementacoes/INDEX.md` é **o ponto de entrada** de quem quer saber o estado do motor (migrações, edge
functions, crons, secrets). Seis migrações novas e sete RPCs que não estão lá = documentação que mente.

## Passos

1. Acrescentar, na seção de migrações da `fase2`, os 6 espelhos criados:
   `block_company_rastro_motivo.sql` · `ob_import_staging_block_decision.sql` · `ob_block_check_job.sql` ·
   `ob_block_apply_decision.sql` · `ob_import_enroll_block_decision.sql` · `ob_block_scan_enrollments.sql` ·
   `ob_block_stop_enrollments.sql` · `ob_block_undo.sql` — cada um com uma linha do que faz.
2. Registrar as RPCs novas onde o INDEX lista funções, marcando quais **escrevem** em produção.
3. Registrar em uma linha: **a lista de bloqueio é conferida na entrada de leads e ao bloquear empresa — o
   `ob_tick` não a consulta**. É o limite que o próximo a mexer no motor precisa ver.
4. Se o INDEX tiver seção de "o que mudou por último"/changelog, acrescentar a entrada com a data (2026-08-27+).
5. ⛔ Nenhuma edge function foi criada ou republicada — não invente linha de edge.

## Critérios de aceite

- [x] Os 8 arquivos `.sql` citados existem em `v2/implementacoes/fase2/` e estão listados no INDEX.
- [x] Cada RPC nova aparece com assinatura correta (confira contra `pg_get_function_identity_arguments`).
- [x] O limite "o motor não checa bloqueio no envio" está registrado.
- [x] Nenhuma menção a edge function nova.
- [x] `git diff` toca **só** o `INDEX.md`.

## Requisitos de segurança

- ⛔ Nenhum segredo, valor de secret, credencial ou id de campanha de cliente no INDEX.
- ⛔ Não descreva como "protegido no envio" o que só é conferido na entrada — documentação otimista vira
  confiança falsa e alguém deixa de rodar a varredura.
- Documento reflete **o que foi aplicado**: se alguma tarefa foi feita diferente do plano, registre a diferença,
  não o plano.

## Rollback

`git checkout -- v2/implementacoes/INDEX.md`
