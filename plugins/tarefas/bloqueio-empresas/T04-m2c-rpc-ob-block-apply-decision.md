# T04 — M2c: RPC `ob_block_apply_decision(p_job_id, p_block_id, p_decisao)`

**Bloco:** A (banco) · **Depende de:** T02, T03 · **Bloqueia:** T05, T09, T11, T12, T17
**Migração:** 4 de 6 · **Espelho:** `v2/implementacoes/fase2/ob_block_apply_decision.sql`

**Status:** ✅ **concluída em 2026-08-28** · migração aplicada · 8/8 critérios verificados · espelho criado

## Objetivo

Gravar a decisão do usuário para **uma empresa** do lote e, quando a decisão for "não contatar nunca", marcar os
leads dela com um marcador que permita desfazer depois sem ressuscitar quem pediu opt-out por conta própria.

## Contrato

```sql
create or replace function public.ob_block_apply_decision(
  p_job_id uuid, p_block_id uuid, p_decisao text) returns jsonb
language plpgsql security definer set search_path to 'public'
```

`p_decisao` ∈ `excluir_campanha` | `nunca_contatar` | `ignorar`.

Retorno: `{"decisao":"…","linhas":12,"leads_marcados":8}` (`leads_marcados` = 0 fora do `nunca_contatar`).

## Regras de implementação

1. **Validar `p_decisao` em plpgsql** e `raise exception` em valor fora da lista (mensagem em português).
   Validar também que `p_block_id` existe em `block_company` — senão `raise exception`.
2. `update ob_import_staging set block_decision = p_decisao where job_id = p_job_id and block_company_id = p_block_id;`
   (as linhas foram carimbadas pela T03 — **não refaça o join aqui**, senão os dois lados podem discordar).
3. Só se `p_decisao = 'nunca_contatar'`, marcar os leads correspondentes:
   ```sql
   update ob_leads o set
     do_not_contact = true,
     variables = coalesce(o.variables,'{}'::jsonb)
                 || jsonb_build_object('_dnc_origem','block_company','_dnc_block_id', p_block_id::text)
   where (o.do_not_contact = false
          or o.variables->>'_dnc_origem' = 'block_company')   -- nunca adota dnc de terceiro
     and exists (select 1 from ob_import_staging s
                 where s.job_id=p_job_id and s.block_company_id=p_block_id and s.is_valid
                   and ((s.email_norm <> '' and lower(o.email) = s.email_norm)
                     or (s.li_norm    <> '' and o.linkedin_url = s.li_norm)));
   ```
   O join lead↔staging é **o mesmo de `ob_import_enroll`** (email_norm ou li_norm). Se divergir, o enroll e a
   marcação passam a falar de conjuntos diferentes.
4. **Só marcar lead limpo ou já nosso.** A condição é `o.do_not_contact = false or o.variables->>'_dnc_origem' =
   'block_company'`: marca quem está livre, remarca quem este mecanismo já marcou (idempotência), e **nunca
   adota** quem já está `do_not_contact` por outra razão — nem com `_dnc_origem` de terceiro, nem **sem marcador
   nenhum**. Quem pediu opt-out não pode ser liberado depois pelo `ob_block_undo`.

   > ⚠️ **Não use `coalesce(o.variables->>'_dnc_origem','block_company') = 'block_company'`.** Esta era a
   > sugestão original desta tarefa e ela **contradiz o critério de aceite 6 logo abaixo**: o `coalesce`
   > transforma "sem marcador" em "block_company", então um lead já `do_not_contact` por opt-out registrado
   > sem marcador **seria adotado**, ganharia `_dnc_origem='block_company'` e o `ob_block_undo` (T08) o
   > **liberaria** depois — violação de consentimento. Corrigido em 2026-08-28, com o comportamento
   > verificado em produção pelo teste da T04 (caso "lead dnc SEM marcador não foi adotado" → 0).
5. `ignorar` **não** marca nada e **não** tira ninguém — só registra a escolha para o histórico do lote.
6. Idempotente: rodar 2× com a mesma decisão dá o mesmo estado final.

## Critérios de aceite

- [x] `p_decisao='outra_coisa'` → exceção com mensagem clara; nada gravado.
- [x] `p_block_id` inexistente → exceção; nada gravado.
- [x] `excluir_campanha`: staging da empresa fica com `block_decision='excluir_campanha'`; **nenhum** `ob_leads.do_not_contact` mudou.
- [x] `nunca_contatar`: staging marcado **e** os leads da empresa com `do_not_contact=true`, `variables->>'_dnc_origem'='block_company'` e `_dnc_block_id` = o id passado.
- [x] `ignorar`: staging marcado, zero leads tocados.
- [x] Lead que já estava `do_not_contact` com `_dnc_origem` diferente (ou ausente por opt-out) **não** ganha `_dnc_origem='block_company'`.
- [x] Rodar 2× a mesma chamada → mesmo estado, `leads_marcados` consistente.
- [x] `grant execute` não inclui `anon`.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`. Autorização explícita antes de aplicar.
- `security definer` **com** `set search_path to 'public'`; zero SQL dinâmico.
- ⛔ **Escopo restrito a `p_job_id`.** Nenhum `update` pode alcançar linha de outro lote. Um `where` sem
  `job_id` marcaria leads de campanhas alheias como "nunca contatar" — dano silencioso e difícil de achar.
- ⛔ Não escreve em `ob_enrollments` (parar matrícula é T07) nem em `ob_campaigns`.
- ⛔ Nunca marca `do_not_contact` fora do caso `nunca_contatar`.
- O marcador `_dnc_origem`/`_dnc_block_id` é **obrigatório**: sem ele, o `ob_block_undo` (T08) não distingue
  quem o bloqueio parou de quem pediu para sair — e liberar um opt-out é violação de consentimento.
- Antes do primeiro uso real, rode em um job de teste (T17) e confira os contadores.

## Rollback

`drop function public.ob_block_apply_decision(uuid,uuid,text);` — e, se já tiver marcado leads,
`ob_block_undo` (T08) desfaz pelo marcador.
