# FASE 2d — `gen-email-copy` (IA de copy do e-mail) — CONSTRUÍDO + VALIDADO E2E · DESLIGADO

> Sessão de build: 03/07/2026. Projeto Supabase **nearsmart** (`pbvjsixlqnuzcnqahbxu`).
> Objetivo: simetria de IA nos 2 canais — e-mail com copy personalizada por lead (como o LinkedIn já tem via `gen-li-copy`).
> **Nada dispara** (sem cron; secrets fail-closed). `li_*` e Fase 1/Fase 2 intactos.

## O que é
Um step de e-mail agora pode ser **AI** (copy gerada por IA, personalizada por lead) ou **template** (Liquid, Fase 1).
O modo é decidido pelo `ob_steps.content`:
- `{"template_id":"em-offer-tpl-v1"}` → Liquid, caminho da Fase 1 **inalterado**.
- `{"prompt_id":"em-offer-ai-v1"}` → IA (novo). Opcional: `{"prompt_id":"...","language":"pt-BR"}`.

## Arquitetura (fire-and-confirm de 2 fases, espelha o `gen_copy`→envio do LinkedIn)
1. `ob_tick` (ramo `email`, modo AI): cria a linha `email_outbox` em **`awaiting_copy`** (sem template, sem copy) e dispara o **`gen-email-copy`**. **Não** reserva cap ainda.
2. `gen-email-copy` (Edge nova, `verify_jwt=false`, `x-ob-secret`): lê `prompts`+`prompt_configs`, contexto do lead (`ob_leads` +`people`/`targets` via `people_id`), chama OpenRouter, grava `subject_rendered`/`body_rendered` + `prompt_version` e vira o status para **`queued`**. **A função é dona do contrato de saída** (força JSON `{subject, body}` via system message) → funciona mesmo com prompts que não especificam formato. Idempotente (só age em `awaiting_copy`). Em falha, mantém `awaiting_copy` (o `ob_tick` faz o retry/backoff, até 3×).
3. `ob_tick` (próximo tick): vê `queued`+copy pronta → **reserva cap** (`ob_email_try_reserve`) → marca `sending` → dispara `email-push`.
4. `email-push` **v12**: se `prompt_version` está setado (AI) → envia `subject_rendered`/`body_rendered` **como está** (não re-renderiza Liquid). Senão → renderiza o template (Fase 1). Resto igual (idempotency-key Resend, status sem-downgrade, `x-ob-secret`).

**Discriminador AI vs template = `email_outbox.prompt_version IS NOT NULL`.**

## Artefatos (todos aplicados no nearsmart)
| Artefato | Detalhe |
|---|---|
| Migration `ob_fase2d_001_email_outbox_ai_copy` | `email_outbox` += `prompt_version` (FK→`prompts.id`, `ON DELETE RESTRICT` — protege a proveniência) + índice parcial; `template_id` vira **nullable**; status **`awaiting_copy`** no CHECK. (`ob_fase2d_001_email_outbox_ai_copy.sql`) |
| Migration `ob_fase2d_002_ob_tick_email_ai_branch` | `ob_tick`: +constante `c_gen_email_url`; ramo `email` ramifica **AI (2 fases)** vs **template (ELSE, byte-a-byte a Fase 1)**. Seção LinkedIn (Fase 2) intocada. |
| **`gen-email-copy`** Edge (v1) | Nova. `edge-functions/gen-email-copy/index.ts`. |
| **`email-push`** Edge (v12) | AI vs template. `edge-functions/email-push/index.ts`. |

> ⚠️ **Nota de build (lição):** ao aplicar a `ob_fase2d_002` retypei o `ob_tick` inteiro e corrompi 1 char do JWT `c_anon` (um `F`→`Ф` cirílico). Corrigido no ato com `replace(pg_get_functiondef(...), Ф, F)` + re-`EXECUTE` (fix sem re-typar). **Lição: preferir editar a partir do `pg_get_functiondef` deployado, não re-digitar a função gigante.** Literais críticos re-verificados (JWT anon completo, 4 URLs, `x-li-secret`/`x-ob-secret`, âncoras LinkedIn) — íntegros.

## Config usada (decisão Karime 03/07)
- **Modelo:** `openai/gpt-4o-mini` (o gemini de todos os `em-*` legados está 404 no OpenRouter).
- **Prompt para o build/smoke:** reusar **`em-test-ai-v2`** (já `active`, `channel=email`, `mode=ai`, `gpt-4o-mini`).
  - ⚠️ **É um placeholder** — o corpo dele é *"escreva um poema curto sobre tecnologia…"*. Ótimo p/ testar o encanamento; **NÃO é a oferta offer-first.**
  - **Produção:** escrever um `em-offer-ai-v1` (copy real de oferta: candidato/CV/vaga) + `prompt_configs` (`channel=email`, `mode=ai`, `llm_model=openai/gpt-4o-mini`, `msg_char_limit` maior — o 500 do teste é curto p/ corpo de e-mail; `note_char_limit` = limite do subject) e trocar o `prompt_id` do step. **O encanamento não muda.**

## Smoke E2E (03/07) — ✅ PASSOU
Campanha sintética só-e-mail `[email(AI: em-test-ai-v2) → end]`, 1 lead real (Karime `marketing@luby.com.br`), sender Wagner (`wagner@lubysoftware.com`, domínio verificado):
1. `ob_tick(true, skip_window)` → `would_send=1` (projeta, não muta).
2. `ob_tick(false, skip_window)` → cria `awaiting_copy` + dispara `gen-email-copy` → em ~3s virou **`queued`** com subject+body reais (`prompt_version=em-test-ai-v2`, `template_id=null`).
3. `ob_tick(false, skip_window)` → reserva cap + `email-push` → **Resend `delivered`** (`ai=true`), `ob_activities`: `email_sent`(ai=true, pv=em-test-ai-v2)→`email_delivered`. Cap do Wagner=1.
4. Avançou `email(delivered)→end→completed`.
5. Teardown por delete; Wagner restaurado a 0; sem `li_outbox` órfão. **DB no baseline.**

**Caminho template NÃO re-smokado** nesta sessão — preservado byte-a-byte (`ob_tick` no `ELSE`; `email-push` só tornou o fetch do template condicional) e já validado E2E na Fase 1. Belt-and-suspenders: rodar 1 envio template se quiser certeza extra.

## O que falta (não-blocker, próximas sessões)
- **Copy real:** `em-offer-ai-v1` (copy de oferta da Karime) + `prompt_configs` com `msg_char_limit` maior; trocar `prompt_id` do step. Swap de 1 linha.
- **2e (opcional):** `ob_accept_fallback_poll` + Blocos B/C no `unipile-push` + crons de manutenção.
- **2f:** hardening do modelo de lead (`ob_leads` snapshot; supressão só na `ob_suppression`).
- **Go-live:** cron **escalonado** (`li_tick` min 0,10,20…; `ob_tick` min 5,15,25…) — só após alinhar copy real + campanha real.

## Como ligar um step de e-mail AI numa campanha (mão na massa)
```sql
-- step de e-mail com IA (em vez de template):
insert into public.ob_steps(sequence_id, type, content, sort_order, is_active)
values ('<sequence_id>', 'email', '{"prompt_id":"em-offer-ai-v1"}'::jsonb, <n>, true);
-- o resto (enrollment, sender, ob_tick) é idêntico ao e-mail template.
```
