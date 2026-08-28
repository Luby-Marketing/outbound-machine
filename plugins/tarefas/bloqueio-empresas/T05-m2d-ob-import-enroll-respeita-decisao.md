# T05 — M2d: `ob_import_enroll` passa a respeitar a decisão de bloqueio

**Bloco:** A (banco) · **Depende de:** T02 (colunas), T04 (quem grava a decisão) · **Bloqueia:** T17
**Migração:** 5 de 6 · **Espelho:** `v2/implementacoes/fase2/ob_import_enroll_block_decision.sql`

**Status:** ✅ **concluída em 2026-08-28** · migração aplicada · 5/6 critérios verificados (o 6º, `confirm` ponta a ponta, é da T17) · espelho criado

## Objetivo

Fazer o `confirm` da ingestão **não matricular** quem o usuário mandou tirar. Uma linha a mais no `where`, **sem
mudar a assinatura** — a edge `ob-ingest-leads` continua chamando com os mesmos 3 parâmetros nomeados e **não é
republicada**.

## Definição atual (não invente, é esta)

```sql
create or replace function public.ob_import_enroll(p_job_id uuid, p_campaign_id uuid, p_dry_run boolean)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare v_ids uuid[]; v_res jsonb;
begin
  select coalesce(array_agg(distinct o.id), '{}') into v_ids
  from ob_import_staging s
  join ob_leads o on (
       (s.email_norm is not null and s.email_norm <> '' and lower(o.email) = s.email_norm)
    or (s.li_norm    is not null and s.li_norm    <> '' and o.linkedin_url  = s.li_norm)
  )
  where s.job_id = p_job_id and s.is_valid;

  v_res := ob_load_campaign(p_campaign_id, v_ids, p_dry_run);
  return jsonb_build_object('lead_ids_matched', coalesce(array_length(v_ids, 1), 0), 'load_result', v_res);
end $function$;
```

## A mudança (só isto)

Acrescentar ao `where`:

```sql
and coalesce(s.block_decision,'') not in ('excluir_campanha','nunca_contatar')
```

`null` (o caso normal, ninguém bloqueado) e `ignorar` continuam entrando. `ob_load_campaign` já pula
`do_not_contact`, então `nunca_contatar` fica coberto duas vezes — de propósito.

## Critérios de aceite

- [x] `pg_get_function_identity_arguments` de `ob_import_enroll` continua **exatamente** `p_job_id uuid, p_campaign_id uuid, p_dry_run boolean`.
- [x] Continua `security definer` com `set search_path to 'public'`.
- [x] Job **sem** nenhuma decisão gravada: `lead_ids_matched` idêntico ao de antes da migração (compare com o número anotado na T02).
- [x] Job com 1 empresa em `excluir_campanha`: `lead_ids_matched` cai exatamente o número de pessoas daquela empresa (dry-run).
- [x] Job com 1 empresa em `ignorar`: `lead_ids_matched` **não** muda.
- [ ] A edge `ob-ingest-leads` **não** foi republicada e o `confirm` funciona ponta a ponta (validado na T17).

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`. Autorização explícita antes de aplicar.
- ⛔ **Não mude a assinatura, o nome, o tipo de retorno nem as chaves do JSON de retorno.** A edge function em
  produção chama por parâmetro nomeado e lê `load_result`; qualquer mudança quebra a ingestão **de todas as
  campanhas ao vivo**, não só as novas.
- ⛔ Não republique `ob-ingest-leads`.
- Mantenha `security definer` + `set search_path` (um `create or replace` que esqueça isso é regressão de segurança).
- Toda verificação do aceite é **dry-run** (`p_dry_run := true`). Nenhum `confirm` real nesta tarefa.
- Antes de aplicar, salve a definição atual (`pg_get_functiondef`) num arquivo de scratch para rollback imediato.

## Rollback

Reaplicar a definição anterior salva (é a que está transcrita acima) via `apply_migration`.
