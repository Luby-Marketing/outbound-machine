# Feed do `outbound_events` — webhooks do nosso lado × desligamento do n8n

> **Escopo:** como o armazém de analytics `public.outbound_events` é alimentado depois da migração do feed para o lado Supabase-native (motor `ob_*`), e o plano de desligar os ramos legados do n8n. **Atualizado em 27–28/07/2026.**

---

## 1. Contexto

`outbound_events` (~52k linhas) é o **armazém de analytics** de todo o outbound (LinkedIn + e-mail). Toda inserção passa pela RPC `public.ingest_outbound_event(event jsonb)`, que faz o insert com **dedupe por `dedupe_key`** (`ON CONFLICT (dedupe_key) DO NOTHING`) e resolve `person_id`/`target_id` por `people.email`/`people.linkedin_page`.

**Historicamente** o `outbound_events` era alimentado 100% por um **worker n8n** (`Fluxo Outbound - Get Steps / outbound_events` — id `hVp0bAZL7GELHUrc`), que recebia webhooks crus, normalizava em JS e chamava a mesma RPC.

**Objetivo:** trazer o feed para o **nosso lado** (edge functions + trigger no Postgres) para poder **desligar os ramos legados do n8n**. **✅ Ramos Unipile + Resend do n8n RETIRADOS pelo time (28/07) — confirmação e desligamento do poller na §8.** A regra de ouro que torna isso seguro:

> ✅ **Nosso lado e o n8n produzem o MESMO `dedupe_key` para o mesmo evento** ⇒ coexistem **sem duplicar** (`ON CONFLICT DO NOTHING`). Por isso deu para **ligar o nosso lado ANTES de desligar o n8n**, sem janela de perda nem duplicação.

**⚠️ O lemlist FICA no n8n (legado, pendente)** — enquanto o time usar o lemlist, aquele ramo do worker permanece (ver §5).

---

## 2. Cobertura por canal (depois de 27/07)

### 2.1 LinkedIn — Talent Pool (`provider='unipile'`) — NOSSO lado cobre o funil INTEIRO

| Estágio | `event_type` | Fonte no NOSSO lado | `dedupe_key` |
|---|---|---|---|
| Convite **enviado** | `linkedin_invite_sent` | `unipile-push` **v20** (emit no envio do convite) | `unipile:invite_sent:<invitation_id>` |
| Convite **aceito** | `linkedin_invite_accepted` | webhook `v2 li new_relation` → `unipile-webhook` → trigger | `unipile:new_relation:<account>:<provider_id>` |
| Mensagem **enviada** | `linkedin_message_sent` | webhook `v2 li message_received` (echo, `is_sender`) → trigger | `unipile:<message_id>:message_received` |
| Mensagem **lida (aberta)** | `linkedin_opened` | webhook `v2 li message_read` **(NOVO 27/07)** → trigger | `unipile:<message_id>:message_read` |
| **Resposta** | `linkedin_replied` | webhook `v2 li message_received` → trigger | `unipile:<message_id>:message_received` |

**Mecânica:** o `unipile-webhook` grava **todo** evento cru em `public.li_webhook_raw`; o trigger `trg_li_webhook_raw_ingest` (função `li_webhook_raw_ingest`) normaliza e chama a `ingest_outbound_event`. O `linkedin_invite_sent` é o único que **nenhum webhook cobre** (a Unipile não avisa envio de convite) — por isso é o **motor** (`unipile-push`) que emite, direto na RPC.

**Semântica do `message_read` (verificada em 39/39 payloads reais):** dispara quando o **prospect lê a NOSSA mensagem** (`read_by` = prospect DISTANCE_1/2, `is_sender=true`, `sender` = nossa conta). **Zero** falso-positivo de "nós lendo a mensagem dele".

### 2.2 E-mail (`provider='resend'`) — NOSSO lado cobre o feed INTEIRO

Via `resend-webhook` **v13** (chama a `ingest_outbound_event` para todo `email.*`; `dedupe_key = 'resend:' + svix-id`). Em **27/07 a assinatura do nosso endpoint no Resend foi expandida** (webhook id `3a31217b-01ce-4c8a-ad6e-96cf6c642fd8`) para os 10 tipos que o `outbound_events` registra:

- ✅ `sent`, `delivered`, `delayed`, `opened`, `clicked`, `bounced`, `complained`, `failed`, `received`, `suppressed`
- `email.scheduled` fica de fora **de propósito** — a Resend não emite para os nossos envios (nunca gerou linha).
- `received` também é recebido pelo `email-inbound` (que trata a lógica de **resposta**); no `resend-webhook` entra só como analytics (ingest), sem conflito — são endpoints separados, dedupe-safe.

⇒ **O nosso lado agora é standalone para e-mail** — o feed resend do n8n virou redundante.

### 2.3 lemlist (`provider='lemlist'`) — LEGADO, FICA no n8n (PENDENTE)

Todo o `provider='lemlist'` (LinkedIn: `linkedin_invite_sent`/`_accepted`/`_visited`/`_opened`/`_replied`/`_withdrawn`… + e-mail: `sent`/`opened`/`clicked`/`replied`) vem do **lemlist**, que é um **sistema separado** do nosso motor `ob_*`. **Não** é coberto (nem deve ser) pelo nosso lado. **Enquanto o time usar o lemlist, esse ramo do n8n permanece — pendência conhecida.**

---

## 3. Os webhooks na conta Unipile

Listáveis via `unipile-admin?action=list-webhooks`.

| # | Nome | Source / events | Destino | ID |
|---|---|---|---|---|
| 1 | `v2 li message_received` | messaging / `[message_received]` | **nosso** `unipile-webhook` | `YzOpP7jfQlq2CA6g13HVAQ` |
| 2 | `v2 li message_read` **(NOVO 27/07)** | messaging / `[message_read]` | **nosso** `unipile-webhook` | `nOVX0_DWRVO5IkeCLpihzQ` |
| 3 | `v2 li new_relation` | users / `[new_relation]` | **nosso** `unipile-webhook` | `5S75IdKuQNa6Yvf1CrCC7Q` |
| 4 | `outbound_events` (n8n) | messaging / `[message_received, message_read]` | **n8n** `/unipile-activities` | `XrCdM7SfQvidRdsQrl3StQ` |
| 5 | `outbound_events` (n8n) | users / `[new_relation]` | **n8n** `/unipile-conection-accepted` | `r2ECYngHQnqr9RxIIFbX_A` |

> O webhook #2 foi criado **separado** de propósito (não mexeu no #1, que roda o pipeline de resposta). Menor raio de explosão + reversível.

---

## 4. Plano de desligamento do n8n (feed do `outbound_events`)

| Ramo n8n | Cobertura no nosso lado | Status | Como desligar |
|---|---|---|---|
| Unipile `/unipile-conection-accepted` (`r2ECYngHQnqr9RxIIFbX_A`) | `v2 li new_relation` (§2.1) | ✅ **RETIRADO (28/07)** | `unipile-admin?action=delete-webhook&id=r2ECYngHQnqr9RxIIFbX_A` |
| Unipile `/unipile-activities` (`XrCdM7SfQvidRdsQrl3StQ`) | `v2 li message_received` + `v2 li message_read` | ✅ **RETIRADO (28/07)** | `unipile-admin?action=delete-webhook&id=XrCdM7SfQvidRdsQrl3StQ` |
| Resend (webhooks n8n `resend-activities` id `dff7f017…` / `resend-events` id `1fff281f…`) | `resend-webhook` v13 — assinatura **expandida p/ 10 tipos** (§2.2) | ✅ **RETIRADO (28/07)** | desabilitar/remover os 2 webhooks resend do n8n |
| **lemlist** (worker n8n) | — (nosso motor não cobre lemlist) | 🔒 **FICA / LEGADO / PENDENTE — único legado que sobra no n8n** | manter enquanto o lemlist estiver em uso |

Como é **dedupe-safe**, o n8n podia ficar ligado em paralelo o tempo que fosse preciso — desligar foi só remover a duplicação, não abriu buraco (confirmado na §8).

---

## 5. Ressalvas / pendências

1. **`linkedin_invite_sent`** — o emit do `unipile-push` **v20** entrou em 27/07; confirmado no ar (§8: 116 linhas `unipile:` em 24h, que SÓ o nosso motor gera).
2. **E-mail 100% no nosso lado (27/07):** a assinatura do `resend-webhook` no Resend foi expandida p/ 10 tipos. O feed resend do n8n virou redundante e foi retirado (28/07).
3. **lemlist** — **legado, permanece no n8n** enquanto for usado. É o **único legado que sobra** no n8n depois de retirar os ramos Unipile + Resend. Pendência conhecida.

---

## 6. Operacional (`unipile-admin`)

Edge `unipile-admin` (travada: exige header `x-li-secret == LI_PUSH_SECRET`; o segredo está no Vault). Ações:

- `?action=list-webhooks` — lista os webhooks Unipile.
- `?action=add-message-read` — cria o webhook messaging `[message_read]` separado.
- `?action=delete-webhook&id=<id>` — remove um webhook (reversão).

Invocação sem expor o segredo (fica no servidor, vindo do Vault) via `pg_net`:

```sql
select net.http_post(
  url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/unipile-admin?action=list-webhooks',
  headers := jsonb_build_object(
    'x-li-secret', (select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET'),
    'Content-Type','application/json'),
  body := '{}'::jsonb);
-- depois: select content from net._http_response where id = <request_id>;
```

---

## 7. Fontes (edge functions)

- `resend-webhook` **v13** — feed e-mail (`v2/implementacoes/fase2/resend-webhook.index.ts`)
- `unipile-webhook` **v24** — grava `li_webhook_raw` cru + pipeline de resposta
- `unipile-push` **v20** — emite `linkedin_invite_sent`
- `unipile-admin` **v16** — admin dos webhooks Unipile (`v2/implementacoes/fase2/unipile-admin.index.ts`)
- trigger `li_webhook_raw_ingest` + RPC `ingest_outbound_event` — migration `v2/implementacoes/fase2/outbound_events_unipile_ourside.sql`

---

## 8. Confirmação da retirada + desligamento do poller (28/07/2026)

O time desligou os ramos redundantes do n8n (Unipile `/unipile-activities` + `/unipile-conection-accepted`; Resend `resend-activities` + `resend-events`). **Confirmado nosso lado autossuficiente** por prefixo de `dedupe_key` nas últimas 24h:

- **`unipile:`** — `linkedin_invite_sent` (116; SÓ o nosso `unipile-push` gera), `invite_accepted` (38), `message_sent` (35), `replied` (33), `opened`.
- **`resend:`** — `sent`/`delivered`/`opened`/`clicked`/`received`.
- **`lemlist:`** remanescente = **ESPERADO** — o ramo lemlist FICA no n8n (sistema separado que o time ainda usa). Prefixos distintos ⇒ sem duplicação.

**Poller de resposta DESLIGADO:** cron `email_reply_check` (jobid 31) `unscheduled`. Cobertura verificada antes: os 4 domínios em `ob_inbound_domains` têm `webhook_enabled=true`, e TODAS as caixas de resposta (`ob_reply_mailboxes`) e TODOS os domínios de sender caem nesses 4. O edge `email-reply-check` fica deployado (só não é invocado); `ob_reply_mailboxes_sync` (jobid 30) segue mantendo a tabela pronta p/ restore. A saúde do webhook (agora ponto único) é monitorada pelos alertas do motor: desde 06/11/2026 por a sonda `email_respostas_mudas` (fonte `email` dos alertas do motor, desde 06/11/2026), que abre 🔴 quando nenhuma resposta chega a `messages_received` (o que o `email-inbound` grava) por 24 h com volume de envio. O `webhook_silent:email_inbound`, que lia o warm-up, saiu do detector na mesma data.

> ⚠️ **06/11/2026 (review da tarefa 6.0 de `prd-alertas-acionaveis`): o `email_events` NÃO é alimentado por este > feed nem pelo `resend-webhook`.** Quem grava nele é um **cliente externo** (`axios/1.13.5`, fora do Supabase) > que chama `rpc/ingest_email_event_v1` — 683 chamadas entre 18:00 e 21:50 UTC de 06/11. Ele parou de ~03h a ~19h > UTC em 08/10 (0 linhas no `email_events` com 2.408 no `outbound_events` e 15 em `messages_received` de 04h a 18h). > De quem é e se fica é decisão pendente da Karime; a fonte `email` dos alertas (bounce) depende dele.

**Restaurar o poller:**
```sql
select cron.schedule('email_reply_check', '*/10 * * * 1-5', $$
  SELECT net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-reply-check',
    headers := jsonb_build_object('Content-Type','application/json','x-ob-secret',
               (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name='OB_PUSH_SECRET')),
    body := '{}'::jsonb, timeout_milliseconds := 240000);
$$);
```
