# T07 — M3b: RPC `ob_block_stop_enrollments(p_block_id, p_campaign_ids, p_por)`

**Bloco:** A (banco) · **Depende de:** T06 · **Bloqueia:** T08, T09, T13, T17
**Migração:** 6b de 6 (M3, parte 2) · **Espelho:** `v2/implementacoes/fase2/ob_block_stop_enrollments.sql`

**Status:** ✅ **concluída em 2026-08-28** · migração aplicada · 8/8 critérios verificados · espelho criado · **nenhuma matrícula real foi parada** (as 4 achadas na T06 aguardam decisão do usuário)

## Objetivo

Parar, **só nas campanhas que o usuário escolheu**, as matrículas das pessoas de uma empresa bloqueada —
deixando um marcador que permita desfazer.

## Contrato

```sql
create or replace function public.ob_block_stop_enrollments(
  p_block_id uuid, p_campaign_ids uuid[], p_por text) returns jsonb
language plpgsql security definer set search_path to 'public'
```

Retorno: `{"block_company_id":"…","total_paradas":9,"campanhas":[{"campaign_id":"…","campaign_name":"…","paradas":9}]}`

## Regras de implementação

1. **Validar antes de escrever**: `p_block_id` existe; `p_campaign_ids` não é `null` nem vazio; `p_por` não é
   `null`/vazio. Qualquer um → `raise exception` em português. **`p_por` é obrigatório** — é o rastro de quem
   pediu, mesma regra do responsável da campanha (nunca preenchido pela IA).
2. O conjunto de pessoas é **exatamente o mesmo da T06** (mesmos dois níveis, mesma exclusão da Talent Pool,
   mesmos status paráveis). Se as duas divergirem, o usuário decide sobre uma lista e outra é executada.
3. Update:
   ```sql
   update ob_enrollments set
     status = 'do_not_contact',
     error_reason = 'bloqueio:' || p_block_id::text,
     error_at = now()
   where campaign_id = any(p_campaign_ids)
     and campaign_id <> '5edf6958-02a2-42b0-b51e-7165678b57bc'
     and status in ('enrolled','active','waiting','paused_sender','error')
     and lead_id in (<pessoas da empresa>);
   ```
   `error_reason` fica **exatamente** `bloqueio:<uuid>` — é a chave de reversão da T08. Não concatene mais nada.
   `status='do_not_contact'` é valor válido do check de `ob_enrollments.status` (conferido).
4. ⛔ **Não mexe em `ob_leads.do_not_contact`.** Marcar o lead pararia a pessoa também nas campanhas que o
   usuário mandou seguir — o oposto do que ele pediu.
5. Registrar o rastro em `block_company`: `atualizado_por = p_por`, `last_update = now()`. (A nota em texto quem
   escreve é a skill.)
6. Idempotente: rodar 2× não muda nada na segunda vez (as linhas já saíram dos status paráveis).

## Critérios de aceite

- [x] `p_por` vazio/nulo → exceção, **nada** alterado.
- [x] `p_campaign_ids` vazio → exceção, **nada** alterado.
- [x] Campanha escolhida: matrículas viram `status='do_not_contact'` com `error_reason='bloqueio:<id>'` exato.
- [x] **Campanha NÃO escolhida da mesma empresa: intacta** (mesmo `status`, `error_reason` nulo).
- [x] `ob_leads.do_not_contact` **não** mudou para ninguém.
- [x] Passar o id da Talent Pool em `p_campaign_ids` **não altera nada** (o `where` barra) e o retorno mostra 0.
- [x] `block_company.atualizado_por` = o valor de `p_por`.
- [x] Segunda execução idêntica → `total_paradas: 0`.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`. Autorização explícita antes de aplicar.
- ⛔ **Só as campanhas em `p_campaign_ids`.** Nunca "todas as campanhas" por default, nunca `p_campaign_ids is null`
  significando "todas" — isso transformaria um engano de digitação em parada em massa de produção.
- ⛔ **Talent Pool barrada no `where` da própria função**, não só na camada da skill.
- ⛔ Não escreve em `ob_leads`, `ob_campaigns`, `ob_steps` nem `li_outbox`.
- `p_por` obrigatório: ação que para envio em produção precisa de dono.
- `security definer` + `set search_path to 'public'`; zero SQL dinâmico.
- Antes do primeiro uso real: rodar o `ob_block_scan_enrollments` e **mostrar os números ao usuário**; a função
  só é chamada depois do "sim" dele, por campanha.

## Rollback

`drop function public.ob_block_stop_enrollments(uuid,uuid[],text);` — as matrículas já paradas voltam pelo
caminho da T08 (`ob_block_reactivate_enrollments`), nunca por `update` manual.
