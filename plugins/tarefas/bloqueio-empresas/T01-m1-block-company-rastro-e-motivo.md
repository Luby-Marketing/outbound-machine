# T01 — M1: rastro (`atualizado_por`, `nota`) e motivo fechado em `block_company`

**Bloco:** A (banco) · **Depende de:** nada · **Bloqueia:** T09, T13, T17
**Migração:** 1 de 6 · **Espelho:** `v2/implementacoes/fase2/block_company_rastro_motivo.sql`

**Status:** ✅ **concluída em 2026-08-27** · migração aplicada · 6/6 critérios verificados · espelho criado

## Objetivo

Dar à tabela `block_company` (54 linhas) as duas colunas de rastro que a skill vai preencher sempre, e fechar a
coluna `motivo` numa lista de 6 valores — depois de corrigir os 2 valores legados que não cabem nela.

## Contexto mínimo (não precisa ler mais nada)

`public.block_company` hoje: `id, company_name, industry, domain, linkedin_url, company_city, company_state,
company_country, motivo, market, blocked, last_update, created_at, domain_norm (GENERATED), client_id, origem,
name_norm (GENERATED)`.

Estado real de `motivo` × `origem` hoje (conferido):

| motivo | origem | linhas |
|---|---|---|
| `cliente` | `clients` | 43 |
| *null* | `manual` | 7 |
| `cliente` | `manual` | 2 |
| `produto` | `manual` | 1 (LoaNova) |
| `do not prospect` | `manual` | 1 (Praxent) |

`cliente` **tem** que continuar válido: é o valor que o trigger `tg_sync_client_to_block` grava sozinho quando
alguém entra em `clients`. `null` também continua válido — são as 7 linhas aguardando dados.

## Passos

1. `alter table public.block_company add column if not exists atualizado_por text;`
2. `alter table public.block_company add column if not exists nota text;`
3. **Antes da constraint**, corrigir os 2 legados (o `check` falha se isso não vier primeiro):
   - `Praxent`: `do not prospect` → `concorrente`
   - `LoaNova`: `produto` → `empresa do grupo`
   Nos dois: `atualizado_por='migração M1 (lista de bloqueio)'`, `nota` explicando a tradução do valor antigo,
   `last_update=now()`. Use o `id` da linha no `where` (não o nome).
4. Constraint:
   ```sql
   alter table public.block_company add constraint block_company_motivo_check
     check (motivo is null or motivo in
       ('cliente','empresa do grupo','parceiro','concorrente','ex-cliente','opt-out'));
   ```
5. `comment on column` nas 3 colunas (`motivo`, `atualizado_por`, `nota`) dizendo em uma linha para que servem.
6. Espelhar o SQL aplicado em `v2/implementacoes/fase2/block_company_rastro_motivo.sql`.

## Critérios de aceite

- [x] `select count(*) from information_schema.columns where table_name='block_company' and column_name in ('atualizado_por','nota')` → **2**.
- [x] `select motivo, count(*) from block_company group by 1` → só `cliente` (45), `null` (7), `concorrente` (1), `empresa do grupo` (1). **Nenhum** `produto` nem `do not prospect`.
- [x] As 2 linhas corrigidas têm `atualizado_por` e `nota` não-nulos.
- [x] `insert` de teste com `motivo='qualquer coisa'` **falha** com violação de check; com `motivo=null` passa; com `motivo='cliente'` passa. (Faça em transação com `rollback`, ou apague depois.)
- [x] Um `insert` em `clients` continua criando a linha de bloqueio pelo trigger sem erro de constraint — verificar com transação + `rollback`.
- [x] O arquivo `v2/implementacoes/fase2/block_company_rastro_motivo.sql` existe e é idêntico ao aplicado.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`. **Migração via `apply_migration`**, nunca `execute_sql` para DDL.
- Passo 3 é `UPDATE` em produção: **mostre as 2 linhas antes** (`select id, company_name, motivo`) e só rode com
  o "pode rodar" do usuário.
- `where` por `id`, nunca por `company_name` (nome não é único).
- ⛔ Não altere `blocked`, `client_id`, `origem` nem `market` de nenhuma linha nesta tarefa.
- ⛔ Não toque em `clients`.
- Os testes de constraint do aceite rodam em transação com `rollback` — não deixe linha de teste na tabela.

## Rollback

`alter table block_company drop constraint block_company_motivo_check;` e, se necessário, devolver os 2 motivos
antigos (guarde os valores originais na `nota` para poder desfazer).
