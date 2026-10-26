# Tarefa 2.0: Estrutura da leitura do site, inerte

**Status:** ✅ entregue em 21/10/2026 (UTC); **review (MUDANÇAS SOLICITADAS) tratado em 21/10** — ver a seção "Tratamento" de [`02_task_review.md`](02_task_review.md). Migrations `ob_cx_site_v1a_schema` (`040`, `b9fca181…`), `_v1b_funcoes` (`041`, `f13ed67d…`) e, do review, `_v2a_review_schema` (`041b`, `21e7f786…`), `_v2b_situacao` (`041c`, `aac4e45a…`) e `_v2c_review_funcoes` (`041d`, `8d4cf1b3…`) — md5 de `schema_migrations` = arquivo nas cinco; os 19 corpos `ob_cx_site_*` conferem por md5 de `prosrc`. ⚠️ **Desvios:** a tarefa previa dois arquivos; saíram **`041b`–`041d`** a mais (o tratamento; a `041c` sozinha porque é a única com `DROP CONSTRAINT`); a claim ganhou `p_worker_id` e `p_rounds` e a assinatura antiga virou `ob_cx_site_claim_v1_obsoleta` (o mesmo com o `has_work`); e a validade deixou de ser "leitura + 90 dias" para tudo: **7 dias** para `fora_do_ar`, `robots_inalcancavel`, `bloqueado` e `lido` sem decisão, 90 para o resto (decisão da sessão principal, 21/10). **Inerte:** nenhum cron, nenhuma edge, zero linha; nada vivo mudou (35 corpos `03d63f67…`, as outras funções `e550bafb…`, cron `37ffa93c…`, antes e depois — duas vezes). Suítes `040` **36/36** (`22fa735c…`), `006` **12/12**, `009` **29/29** (`query_logs`, 21/10 05:50–05:53 UTC). Contratos **CX-87…CX-99** no `../../README.md`. O que segue para outras tarefas está registrado nelas: o `worker_id`, o lease ≥ orçamento da edge e o validador de `decisao` (3.0); o `lido_em` do deep, a purga por prefixo de empresa e o validador do `resumo` (4.0); a reserva do site no enriquecimento, estimativa × limite na conversa, `completo` sem jobs e o cancelamento job → rodada (5.0). Gesto da dona: apagar `ob_cx_site_claim_v1_obsoleta`/`ob_cx_site_has_work_v1_obsoleta` pelo SQL Editor.

## Visão geral

Tudo o que a leitura do site precisa no banco, sem nada chamando: o cache por empresa (`ob_cx_sites`), a fila retomável
(`ob_cx_site_jobs`), o custo por chamada (`ob_cx_site_calls`), o bucket privado `cx-sites` e as funções de plano, lease,
gravação e despertar. Nenhum cron, nenhuma edge — as peças existem e são provadas por suíte.

<skills>
### Conformidade com skills

- `supabase`, `supabase-postgres-best-practices` — tabelas, índices, `FOR UPDATE SKIP LOCKED` no lease, Storage.
- `verification-before-completion`.
</skills>

<requirements>
- Tabelas, colunas e estados conforme `techspec.md` § "Modelos de dados"; `ob_cx_sites.valido_ate` = leitura + 90 dias.
- Bucket `cx-sites` **privado, sem policy** (só `service_role`), como o `lead-imports`.
- `ob_cx_site_plan(round)`: empresas a ler e reaproveitadas, custo pior caso (créditos × US$ 0,001 + IA estimada),
  tempo estimado pelo ritmo configurado; **só leitura**.
- `ob_cx_site_claim(limit, lease)`: lease idempotente com `SKIP LOCKED`; nunca entrega empresa com leitura válida
  (< 90 dias) nem job com 2 tentativas pagas.
- `ob_cx_site_apply(job, resultado, custo)`: **escritor único**, idempotente por job; grava cache, `ob_cx_site_calls`,
  soma em `spent_usd` e evento; reserva × saldo como na etapa 5 (o site respeita o teto, a IA da nota não).
- `ob_cx_site_has_work()` e `ob_cx_site_kick()` no molde do `ob_cx_enrich_poll_kick` (segredo do Vault,
  `secret_lookup_failed` × `secret_ausente`), **sem cron**.
- `ob_cx_cost_daily` com os ramos novos por fonte.
- Toda RPC que escreve com `p_dry_run default true` por último.
</requirements>

## Subtarefas

- [x] 2.1 Migração do esquema e do bucket (`040_ob_cx_site_schema.sql`). *(Do review: `041b` — situações em
  `ob_cx_site_situacoes()` com `bloqueado`, `aprofundar`, validade 7/90, `ob_cx_site_presumidos`, `ob_cx_site_worker` — e `041c`, o
  CHECK de situação.)*
- [x] 2.2 Funções `plan`, `claim`, `apply`, `has_work`, `kick` (`041_ob_cx_site_funcoes.sql`). *(Estado atual = `041` + `041d`,
  com `ob_cx_site_worker_release`, `_ocupada`, `_deeps_faltando` e `_reservado` somando os presumidos.)*
- [x] 2.3 Ramos novos em `ob_cx_cost_daily`. *(Na `041`; o tratamento não tocou a view — `3b1cc1d2…` antes e depois.)*
- [x] 2.4 Suíte `040_ob_cx_site.test.sql`. *(Reescrita no review: 36 asserções, escopada à fixture — roda com a fila viva em uso.)*
- [x] 2.5 Prova de "nada vivo mudou": md5 dos corpos que a etapa 5, a triagem e o `ob_tick` leem, antes e depois. *(35 corpos
  `03d63f67…` — na 2.0 e de novo no tratamento, 05:07:40 × 05:54:13 UTC —, as outras funções `e550bafb…`, `ob_cx_round_status`
  `96f2d250…`, cron `37ffa93c…`.)*

## Detalhes de implementação

`techspec.md` § "Modelos de dados", § "Principais interfaces" e decisões 2 e 6 (fila por empresa com lease;
encadeamento por `pg_net`).

## Critérios de sucesso

- [x] A suíte prova lease, idempotência, limite de tentativas, reaproveitamento por 90 dias e reserva × saldo. *(Casos 11–19, 21–25,
  32; e, depois do review, o que só valia no caminho feliz: o lease vencido mantendo a reserva como presumido (18–20, M2), o `deep`
  que faltou (27, M1), o job morto de rodada inativa (28, M4), a leitura trocada (29, m1), a rede nova (31, M3) e a validade 7/90 (08).)*
- [x] `dry_run` não escreve; `has_work` falso sem trabalho; o kick não chama nada sem trabalho. *(09, 11, 15, 01, 35 — e o inverso,
  que falhava antes do review: `has_work` verdadeiro ⇒ a claim entrega, fecha ou cria algo (27, 28).)*
- [x] Nenhum cron novo e nenhuma função viva alterada (provado por md5). *(Ver 2.5; e a `040`/36: nenhum cron cita `cx_site`.)*

## Testes da tarefa

- [x] Testes unitários — `040` (todas as funções, com fixture própria e `raise exception` no fim) — **36/36** (`22fa735c…`).
- [x] Testes de integração — `006` (blindagem) e o md5 dos corpos vivos — `006` **12/12**, `009` **29/29**, md5 iguais.
- [x] Testes E2E — não se aplica.

## Arquivos relevantes

- `009_ob_cx_enrich_apply.sql`, `010_ob_cx_enrich_cron.sql`, `012_ob_cx_enrich_review.sql` (o molde de reserva e kick)
- `023d_ob_cx_score_review_v4.sql` (purga e registro de arquivos no Storage)
- **Criados:** `040_ob_cx_site_schema.sql`, `041_ob_cx_site_funcoes.sql`, `040_ob_cx_site.test.sql`; do review,
  `041b_ob_cx_site_review_schema.sql`, `041c_ob_cx_site_review_situacao.sql`, `041d_ob_cx_site_review_funcoes.sql`
