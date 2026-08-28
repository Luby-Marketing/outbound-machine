# T06 — M3a: RPC `ob_block_scan_enrollments(p_block_id uuid)`

**Bloco:** A (banco) · **Depende de:** nada (T01 ajuda no relato) · **Bloqueia:** T07, T09, T13, T17
**Migração:** 6a de 6 (M3, parte 1) · **Espelho:** `v2/implementacoes/fase2/ob_block_scan_enrollments.sql`

**Status:** ✅ **concluída em 2026-08-28** · migração aplicada · 6/7 critérios verificados + 1 parcial · espelho criado · **a varredura encontrou 4 casos reais** (ver T07)

## Objetivo

Responder "quem dessa empresa já está dentro de alguma campanha em andamento?" — agrupado por campanha, com
quantas pessoas e quantas **já receberam** alguma coisa. Só leitura: não para ninguém.

## Contrato

```sql
create or replace function public.ob_block_scan_enrollments(p_block_id uuid) returns jsonb
language plpgsql security definer set search_path to 'public'
```

Retorno:

```json
{
  "block_company_id":"…","company_name":"Acme",
  "total_pessoas":14,"total_campanhas":2,
  "campanhas":[
    {"campaign_id":"…","campaign_name":"IA Agêntica BR","status":"active",
     "pessoas":9,"ja_receberam":5}
  ]
}
```

## Regras de implementação

1. **Pessoas da empresa** = leads que casam pelos mesmos dois níveis da T03:
   - `norm_domain(split_part(lower(o.email),'@',2)) = b.domain_norm` (certeza), ou
   - `norm_name(o.company) = norm_name(b.company_name)` (provável).
   ⚠️ De novo: `norm_name(b.company_name)` **calculado na hora**, nunca a coluna gerada `b.name_norm` (fica
   `NULL` quando a empresa tem domínio — 52 das 54).
2. **Campanhas não-encerradas**: `ob_campaigns.status not in ('archived','completed')`.
3. **Matrículas paráveis**: `ob_enrollments.status in ('enrolled','active','waiting','paused_sender','error')`.
   Quem já está `completed/replied/unsubscribed/do_not_contact/bounced/expired` não entra — não há o que parar.
4. ⛔ **Excluir a campanha Talent Pool `5edf6958-02a2-42b0-b51e-7165678b57bc`** no `where`, sempre. Ela não
   aparece no retorno e **não é mencionada** em lugar nenhum.
5. `ja_receberam` = pessoas com pelo menos um `ob_activities` de envio naquela campanha:
   `event_type in ('email_sent','li_invite_sent','li_message_sent','li_inmail_sent')`.
6. Ordenar por `pessoas desc`. `campanhas: []` quando não há nada — **nunca `null`**.
7. `p_block_id` inexistente → `raise exception` (não devolva vazio: some a diferença entre "não achei ninguém" e
   "id errado").

## Critérios de aceite

- [x] Função existe, `security definer` **com** `set search_path to 'public'`, e é **somente leitura** (nenhum `insert/update/delete` no corpo).
- [x] Empresa sem ninguém em campanha → `total_pessoas: 0`, `campanhas: []`.
- [~] Empresa com pessoas em 2 campanhas → 2 objetos, contagens conferem com um `select` manual de checagem. **Parcial:** as contagens conferem com o `select` manual nos 4 casos reais, mas nenhuma empresa tem gente em 2 campanhas hoje — o caso multi-campanha não pôde ser observado em dados reais.
- [x] `ja_receberam` ≤ `pessoas` em toda linha, e bate com a contagem de `ob_activities` de envio.
- [x] **Prova da exclusão da Talent Pool:** rodar para uma empresa cujos leads estejam na Talent Pool e conferir que ela **não** aparece no retorno.
- [x] `p_block_id` inexistente → exceção.
- [x] `grant execute` não inclui `anon`.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`.
- ⛔ **Função read-only.** Qualquer escrita aqui é bug: quem para matrícula é a T07, e só depois do "sim".
- ⛔ Talent Pool fora, por decisão explícita — nem altera, nem lista, nem avisa.
- Retorno **agregado**: nunca devolva nome/e-mail de prospect (a skill mostra números, não pessoas).
- `security definer` + `set search_path`; zero SQL dinâmico.

## Rollback

`drop function public.ob_block_scan_enrollments(uuid);`
