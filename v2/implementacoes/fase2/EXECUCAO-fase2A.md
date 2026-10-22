# Execução — Fase 2A (Máquina · hot path de reply/inbound de e-mail)

**Projeto:** nearsmart (`pbvjsixlqnuzcnqahbxu`) · **Data:** 2026-09-04 · **Origem:** campanha Talent Pool
(spec em `talent_pool/spec/spec-tech-fase2.md` PARTE A) — mas os objetos são **genéricos da Máquina** e
valem para **todas as ~13 campanhas de e-mail** (~2,2k envios/dia).

> ⚠️ Blast radius alto: `ob_stop_on_reply`, `ob_match_reply_by_message_id` e a edge `email-inbound` são
> compartilhadas. Aplicado com dry-run/teste e OK entre objetos; `ob_tick` **intocado**; sem go-live.

## Ordem aplicada (um objeto por vez, com teste)

| # | Objeto | Arquivo | Teste |
|---|---|---|---|
| 1 | Índices `ux_email_outbox_message_id_header` (UNIQUE) + `ix_email_outbox_lead_email_sent` (`CONCURRENTLY`) | `email_outbox_indexes_fase2A.sql` | 2 `VALID`, 0 duplicatas, 100% preenchido |
| 2 | `ob_classify_inbound` (IMMUTABLE) | `ob_classify_inbound.sql` | 12/12 header sintético · 62 históricos `38/26/3` · nenhum OOO em `human` |
| 3 | `ob_match_reply_by_message_id` v2 | `ob_match_reply_by_message_id.sql` | match exato + múltiplos tokens + **fallback legado** + sem-match→NULL |
| 4 | `ob_stop_on_reply` v2 | `ob_stop_on_reply.sql` | **regressão LinkedIn 🟢** (cordial não encerra) + `replied_at` + flag campanha + idempotência |
| 5 | `ob_register_inbound` (RPC) | `ob_register_inbound.sql` | 4 classes + idempotência `reply_key` + **invariante 🔴 auto_reply casado NÃO encerra** (enrollment real) |
| 6 | edge `email-inbound` **v22 → v23** | `email-inbound.index.ts` | ACTIVE, `verify_jwt=false`, 200 em produção |

## Migrations aplicadas (supabase)

`f2a_a2_..._indexes` (via execute_sql cru, CONCURRENTLY) · `f2a_a1_ob_classify_inbound` +
`f2a_a1_ob_classify_inbound_search_path` · `f2a_a2_ob_match_reply_by_message_id_v2` ·
`f2a_a4_ob_stop_on_reply_v2` · `f2a_a3_ob_register_inbound` (+ `_fix_unmatched` + `_fix_reason`).

## Bloqueadores §A.6 (verdes antes da edge)

- (a) `ob_classify_inbound` sobre os 62 inbounds históricos + 12 sintéticos de header → todos ok.
- (b) **Regressão LinkedIn**: fixture sintética (sequência real da oferta, step 1 = cordial
  `stop_on_reply:false`) em transação revertida → `ob_stop_on_reply` retorna FALSE, enrollment fica
  `active`, `next_step_id`/`next_run_at` preservados (oferta ainda agendada).

## 3 correções vs. spec original (feitas na aplicação)

1. **§A.3 `RECORD` → escalares.** `v_e`/`v_lead` como `RECORD` não são atribuídos quando o inbound **não
   casa** → `ERROR: record "v_e" is not assigned yet` no INSERT. Trocado por variáveis escalares (NULL
   quando não casa). Sem isso a RPC quebraria em **todo inbound não-casado**.
2. **§A.3 `reason`.** `ob_suppression.reason='inbound_unsubscribe'` viola o CHECK
   `ob_suppression_reason_check` (`unsubscribe|bounce|complaint|manual|concorrente`) → usa `'unsubscribe'`.
3. **§A.1 `search_path`.** Acrescentado `SET search_path TO 'public'` (molde do motor; zera o advisor de
   segurança `function_search_path_mutable`).

## Decisão de design na edge (v23)

Discord gated em `class==='human' && matched && **stopped**`. `ob_stop_on_reply` só retorna TRUE na
transição para `replied` (1ª resposta humana) e FALSE em replay do webhook → **idempotente** (herda o
papel do `mrInserted` da v22). Campanha com `stop_on_reply=false` não dispara Discord. Forward para caixa
humana permanece **SEMPRE**.

> 🔧 **22/10/2026 — `ob_stop_on_reply` v3** (Karime, SQL Editor; fora de `schema_migrations`; espelho
> `../motor/ob_stop_on_reply_resposta_apos_fim.sql`). A v2 protegia `completed`: quem respondia **depois do
> último toque** ficava só com `email_outbox.replied_at`, e a matrícula seguia `completed` com `replied_at`
> nulo (6 de 64 respostas de e-mail fora do status). A v3 tira `'completed'` da lista — `bounced`,
> `unsubscribed`, `do_not_contact` e `error` seguem protegidos — e as 6 foram corrigidas à mão
> (`replied_at = min(email_outbox.replied_at)`). Efeito na edge: a resposta depois do fim da cadência agora
> devolve `stopped=TRUE` e **passa a notificar no Discord** (antes ficava muda); o replay continua idempotente.
> Vale também para o LinkedIn (a função é a mesma).

## Validação ao vivo

`email_outbox.replied_at` saiu de 0 sozinho: resposta humana real (chris@keysoftwaresystems.com →
`wagner.l@lubysoftware.com`, campanha "Teste Wagner Signals") casou por message-id, encerrou o enrollment
e carimbou `replied_at` — §A.6 (2) validado em produção. Costura §A.6 1c (header_keys minúsculos): o
`console.log("email-inbound register:", …)` confirma no próximo inbound processado pela v23.

## Rollback

`_rollback_fase2A.sql` (pre-images de A.2/A.4 + DROP de A.1/A.3 + DROP INDEX) · edge = redeploy v22.
