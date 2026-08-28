# T08 — M3c: RPCs `ob_block_undo` e `ob_block_reactivate_enrollments`

**Bloco:** A (banco) · **Depende de:** T04, T07 · **Bloqueia:** T09, T13, T17
**Migração:** 6c de 6 (M3, parte 3) · **Espelho:** `v2/implementacoes/fase2/ob_block_undo.sql`

**Status:** ✅ **concluída em 2026-08-28** · migração aplicada · 9/9 critérios verificados · espelho criado · **fecha o Bloco A**

## Objetivo

Desfazer **só o que o bloqueio criou** quando a empresa sai da lista — e nunca mais que isso. Quem pediu opt-out
por conta própria continua fora.

> **Adição ao PRD (decidida aqui, registre no reference da T09):** o PRD define o `ob_block_undo` como
> "lista as matrículas e não reativa sozinha", mas não define **como** reativar quando o usuário diz sim. Sem
> isso a skill teria que rodar `UPDATE` solto em produção. Por isso esta tarefa entrega **duas** funções: o
> `undo` (libera leads + lista matrículas) e uma `reactivate` explícita, escopada pelo marcador.

## Contrato 1 — `ob_block_undo(p_block_id uuid) returns jsonb`

```json
{"block_company_id":"…","leads_liberados":8,
 "matriculas_paradas":[{"campaign_id":"…","campaign_name":"…","status_campanha":"active","pessoas":9}]}
```

1. Libera **apenas** os leads marcados por **este** bloqueio:
   ```sql
   update ob_leads set do_not_contact = false,
          variables = (variables - '_dnc_origem') - '_dnc_block_id'
   where variables->>'_dnc_origem' = 'block_company'
     and variables->>'_dnc_block_id' = p_block_id::text;
   ```
   ⚠️ **As duas condições juntas.** Só `_dnc_origem='block_company'` liberaria gente marcada por outro bloqueio.
2. **Lista** (não altera) as matrículas com `error_reason = 'bloqueio:' || p_block_id` e `status='do_not_contact'`,
   agrupadas por campanha, com o `status` da campanha.
3. ⛔ **Não reativa nada.** Quem decide é o usuário, por campanha.
4. `p_block_id` inexistente → `raise exception`.

## Contrato 2 — `ob_block_reactivate_enrollments(p_block_id uuid, p_campaign_ids uuid[], p_por text) returns jsonb`

1. Valida os 3 parâmetros como na T07 (`p_por` obrigatório, `p_campaign_ids` não vazio).
2. Reativa **só** o que este bloqueio parou:
   ```sql
   update ob_enrollments set status='active', error_reason = null, error_at = null,
          next_run_at = now()
   where campaign_id = any(p_campaign_ids)
     and campaign_id <> '5edf6958-02a2-42b0-b51e-7165678b57bc'
     and status = 'do_not_contact'
     and error_reason = 'bloqueio:' || p_block_id::text;
   ```
3. Retorno: `{"total_reativadas":n,"campanhas":[…],"aviso":"campanhas no ar voltam a enviar no próximo ciclo"}`.
   A skill **precisa** dizer isso em português antes de chamar.

## Critérios de aceite

- [x] Ambas as funções `security definer` **com** `set search_path to 'public'`.
- [x] Lead marcado pelo bloqueio A **não** é liberado por `ob_block_undo(B)`.
- [x] **Lead com `do_not_contact=true` sem `_dnc_origem` (opt-out pessoal) continua `do_not_contact=true`** depois do undo. Este é o critério que não pode falhar.
- [x] `ob_block_undo` **não** altera nenhuma linha de `ob_enrollments` (compare `status`/`error_reason` antes e depois).
- [x] A lista de matrículas paradas bate com o que a T07 parou.
- [x] `reactivate` só toca linhas com `error_reason='bloqueio:<id>'`: uma matrícula parada por outro motivo (bounce, reply) na mesma campanha continua intacta.
- [x] `reactivate` com `p_por` vazio → exceção.
- [x] Talent Pool passada em `p_campaign_ids` → 0 alterações.
- [x] `grant execute` não inclui `anon`.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`. Autorização explícita antes de aplicar.
- ⛔ **Liberar quem pediu opt-out é violação de consentimento.** O filtro duplo (`_dnc_origem` **e**
  `_dnc_block_id`) é o que impede isso — não simplifique.
- ⛔ `reactivate` faz gente **voltar a receber e-mail em produção**. Só depois de: (a) mostrar quantas pessoas e
  em que campanhas, (b) avisar que campanha no ar dispara nos próximos minutos, (c) "sim" explícito por campanha.
- ⛔ Talent Pool barrada dentro da função.
- ⛔ Nenhuma das duas altera `ob_campaigns.status`.
- `security definer` + `set search_path`; zero SQL dinâmico.

## Rollback

`drop function public.ob_block_undo(uuid);` e
`drop function public.ob_block_reactivate_enrollments(uuid,uuid[],text);`
