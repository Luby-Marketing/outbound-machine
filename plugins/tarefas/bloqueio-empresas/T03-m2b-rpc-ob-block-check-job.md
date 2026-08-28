# T03 — M2b: RPC `ob_block_check_job(p_job_id uuid)`

**Bloco:** A (banco) · **Depende de:** T02 · **Bloqueia:** T04, T09, T11, T12, T17
**Migração:** 3 de 6 · **Espelho:** `v2/implementacoes/fase2/ob_block_check_job.sql`

**Status:** ✅ **concluída em 2026-08-28** · migração aplicada · 8/8 critérios verificados · espelho criado

## Objetivo

Cruzar o lote recém-processado (staging) contra a lista de bloqueio e devolver, **agregado por empresa**, quem
casou e em que nível de certeza. É a função que a skill roda em silêncio depois do `process`.

## Contexto mínimo

- Lote: `ob_import_staging` (`job_id`, `email_norm`, `li_norm`, `company`, `is_valid`).
- Lista: `block_company` (`blocked`, `domain_norm` GENERATED, `name_norm` GENERATED, `company_name`, `motivo`, `market`).
- Helpers existentes: `public.norm_domain(text)`, `public.norm_name(text)`.

⚠️ **Use `norm_name(b.company_name)` calculado na hora, NUNCA a coluna `b.name_norm`.** `name_norm` é gerada e
fica `NULL` sempre que a empresa tem domínio — 52 das 54 linhas hoje. Usar `name_norm` faria o nível "provável"
nunca casar, e a função devolveria zero **parecendo** que ninguém está bloqueado.

## Dois níveis de casamento

| nível | `block_match` | regra |
|---|---|---|
| certeza | `dominio` | `norm_domain(split_part(s.email_norm,'@',2)) = b.domain_norm` |
| provável | `nome` | `norm_name(s.company) = norm_name(b.company_name)` |

Lead que só tem LinkedIn não tem domínio — só casa por nome. Por isso o nível existe.

## Contrato

```sql
create or replace function public.ob_block_check_job(p_job_id uuid) returns jsonb
language plpgsql security definer set search_path to 'public'
```

Retorno:

```json
{
  "job_id": "…",
  "total_empresas": 3,
  "total_pessoas": 11,
  "empresas": [
    {"block_company_id":"…","company_name":"Sunwest Bank","motivo":"cliente",
     "market":"us","match":"dominio","pessoas":8}
  ]
}
```

## Regras de implementação

1. Considerar só linhas `s.is_valid` e `s.block_decision is null` (decisão já tomada não reaparece).
2. Só `b.blocked = true`. **Sem filtro de `market`** — bloqueio vale nas duas verticais (`market` é cadastro).
3. **Uma linha de staging casa com no máximo UMA empresa**: rankear por `dominio` (1) antes de `nome` (2),
   desempate por `b.company_name`; pegar a primeira.
4. **Carimbar o staging**: gravar `block_company_id` e `block_match` nas linhas que casaram (é o que permite a
   T04 aplicar a decisão por empresa sem refazer o join). O carimbo é idempotente — rodar duas vezes dá o mesmo
   resultado.
5. Agregar por empresa e ordenar por `pessoas desc`. Volume esperado: dezenas de linhas.
6. `motivo` nulo volta como `null` (a skill mostra "não informado" — não invente valor aqui).
7. `empresas: []` com `total_empresas: 0` quando não há achado. **Nunca devolva `null`** — a skill precisa
   distinguir "rodou e não achou" de "não rodou".

## Critérios de aceite

- [x] A função existe, é `security definer` **com** `set search_path to 'public'`.
- [x] Em um job sem nenhuma empresa bloqueada: devolve `total_empresas: 0` e `empresas: []`.
- [x] Em job com um lead `@sunwestbank.com`: devolve a empresa com `match: "dominio"`.
- [x] Em job com `company = "Praxent Inc"` **sem e-mail no domínio da Praxent**: devolve `match: "nome"`.
      ⚠️ Se este caso vier vazio, o join está errado — o teste **não passa** por "não achou nada".
- [x] Lead que casaria por domínio **e** por nome aparece uma vez só, com `match: "dominio"`.
- [x] Depois de rodar, as linhas de staging correspondentes têm `block_company_id` e `block_match` preenchidos.
- [x] Rodar a função 2× seguidas devolve exatamente o mesmo JSON.
- [x] `grant execute` não inclui `anon`.

## Requisitos de segurança

- Projeto `pbvjsixlqnuzcnqahbxu`, via `apply_migration`.
- `security definer` **sempre** com `set search_path to 'public'`.
- **Zero SQL dinâmico** — nome de empresa vem de CSV de terceiro; tudo por parâmetro e join, nunca `format()`.
- A função **só carimba staging**. ⛔ Não escreve em `ob_leads`, `ob_enrollments`, `ob_campaigns` nem
  `block_company`. Marcar lead é trabalho da T04.
- Não vaza PII no retorno: **só agregado por empresa**, nunca nome/e-mail de pessoa.
- Nenhum filtro por campanha aqui — mas também nenhuma leitura de `ob_enrollments` (Talent Pool não entra no
  raio desta função por construção).

## Rollback

`drop function public.ob_block_check_job(uuid);` (o carimbo em staging é inócuo sem a T05).
