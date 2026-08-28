# T02 — M2a: colunas de decisão em `ob_import_staging`

**Bloco:** A (banco) · **Depende de:** nada · **Bloqueia:** T03, T04, T05
**Migração:** 2 de 6 · **Espelho:** `v2/implementacoes/fase2/ob_import_staging_block_decision.sql`

**Status:** ✅ **concluída em 2026-08-27** · migração aplicada · 5/5 critérios verificados · espelho criado

## Objetivo

Dar à tabela de staging da ingestão as 3 colunas onde a decisão do usuário sobre cada empresa bloqueada fica
gravada, para que o enroll (T05) saiba quem não pode entrar na campanha.

## Contexto mínimo

`public.ob_import_staging` hoje: `id (bigint), job_id, first_name, last_name, email, email_norm, linkedin_url,
li_norm, company, title, variables, is_valid, reject_reason`. É preenchida pela edge `ob-ingest-leads` no
`process` e lida por `ob_import_enroll` no `confirm`. **Nenhuma coluna nova pode ser `not null`** — a edge não
vai ser republicada e não sabe preenchê-las.

## Passos

1. ```sql
   alter table public.ob_import_staging
     add column if not exists block_decision  text,
     add column if not exists block_company_id uuid,
     add column if not exists block_match      text;
   ```
2. Checks (permitindo `null`, que é o estado normal):
   ```sql
   alter table public.ob_import_staging add constraint ob_import_staging_block_decision_check
     check (block_decision is null or block_decision in ('excluir_campanha','nunca_contatar','ignorar'));
   alter table public.ob_import_staging add constraint ob_import_staging_block_match_check
     check (block_match is null or block_match in ('dominio','nome'));
   ```
3. Índice parcial para o `update` por empresa da T04:
   `create index if not exists ob_import_staging_block_idx on public.ob_import_staging (job_id, block_company_id) where block_company_id is not null;`
4. FK **não**: `block_company_id` fica sem foreign key para `block_company` — staging é tabela de lote
   descartável e uma FK impediria apagar/arquivar linha de bloqueio depois. Registre isso num `comment on column`.
5. Espelhar em `v2/implementacoes/fase2/ob_import_staging_block_decision.sql`.

## Critérios de aceite

- [x] As 3 colunas existem, todas **nullable**.
- [x] `insert` de teste com `block_decision='talvez'` falha; com `'ignorar'` passa; com `null` passa (em transação + `rollback`).
- [x] Uma ingestão existente continua funcionando: rode `ob_import_enroll(<job antigo>, <campanha>, true)` (**dry-run**) e confirme que devolve o mesmo `lead_ids_matched` de antes da migração.
- [x] `\d ob_import_staging` mostra o índice parcial novo.
- [x] Espelho `.sql` criado.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`.
- ⛔ **Nenhuma coluna nova pode ser `not null` ou ter default que mude comportamento** — a edge `ob-ingest-leads`
  **não será republicada** e faz `insert` sem conhecer essas colunas. Uma coluna obrigatória quebra a ingestão em
  produção na hora.
- ⛔ Não altere nem remova nenhuma coluna existente de `ob_import_staging`.
- O teste de check roda em transação com `rollback` — nenhuma linha de teste fica no staging.
- A verificação do enroll é **dry-run** (`p_dry_run := true`); nunca `false` aqui.

## Rollback

`alter table ob_import_staging drop column block_decision, drop column block_company_id, drop column block_match;`
(as constraints e o índice caem junto).
