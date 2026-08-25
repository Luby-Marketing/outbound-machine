# Fase 1 (e-mail no motor `ob_*`) — HANDOFF + Plano de Smoke

**Projeto:** nearsmart (`pbvjsixlqnuzcnqahbxu`). **Estado:** motor CONSTRUÍDO e validado em dry-run, **100% DESLIGADO** (sem cron, sem campanha, sem envio). **Não tocou no `li_*`.**

---

## O que já está no ar (inerte / safe-by-default)

**Migrations aplicadas** (`ob_fase1_001..005` + `003b` + `005b`):
- Tabelas: `ob_email_templates`, `email_senders`, `email_outbox`, `ob_campaigns`, `ob_campaign_senders`, `ob_sequences`, `ob_steps`, `ob_leads`, `ob_enrollments`, `ob_activities`, `ob_suppression` (todas RLS on, team-read; escrita só service_role).
- Funções: `ob_tick`, `ob_load_campaign`, `ob_email_try_reserve` (cap atômico), `ob_in_window`, `ob_next_step` (plana+árvore), `ob_stop_on_reply/bounce/complaint`, helpers.
- Views: `ob_campaign_funnel`, `ob_enrollment_detail` (`security_invoker`).

**Edge Functions** (verify_jwt=false, **fail-closed**): `email-push` (403 sem `OB_PUSH_SECRET`), `resend-webhook` (500 sem `RESEND_WEBHOOK_SECRET`), `email-reply-check` (403 sem `OB_PUSH_SECRET`). Nada envia até os secrets existirem.

**`OB_PUSH_SECRET`** já está no **Vault** (o `ob_tick` lê dele). Falta espelhar no Edge (passo 1 abaixo).

---

## PASSO 1 — Secrets das Edge Functions (Dashboard → Edge Functions → Secrets)

| Secret | Valor | Onde obter |
|---|---|---|
| `OB_PUSH_SECRET` | **o MESMO que está no Vault** | rode: `select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET';` e cole |
| `RESEND_API_KEY` | key do Resend | dashboard Resend (usar a "Supabase Integration" ou criar "outbound-machine") |
| `RESEND_WEBHOOK_SECRET` | signing secret (Svix) | criado no PASSO 2 |
| `IMAP_REPLY_PASS` | **app password** Zoho da 1ª caixa de resposta | Zoho → Security → App Passwords |
| _(1 secret por caixa de resposta adicional)_ | app password daquela caixa | ex.: `IMAP_PW_MAISE`, `IMAP_PW_CAROL`… |

> **IMAP agora é multi-caixa (tabela `ob_reply_mailboxes`)** — ver PASSO 3.0. Cada caixa de resposta = 1 Edge secret (a app password) + 1 linha na tabela (que guarda só o NOME do secret). `IMAP_REPLY_HOST/PORT/USER` viram colunas da tabela, não secrets.

> ⚠️ `SUPABASE_URL` / `SUPABASE_SERVICE_ROLE_KEY` já são injetados automaticamente — não precisa setar.

## PASSO 2 — Registrar o webhook no Resend

- **URL:** `https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/resend-webhook`
- **Eventos:** `email.delivered`, `email.opened`, `email.clicked`, `email.bounced`, `email.complained`
- Copie o **Signing Secret** → é o `RESEND_WEBHOOK_SECRET` do passo 1.
- (Os webhooks do n8n continuam funcionando — este é adicional e só age nos e-mails do `email_outbox`.)
- Posso registrar via MCP do Resend se você preferir (me avise) — deixei manual porque o secret é seu.

---

## PASSO 3 — Smoke (rodar no SQL Editor, na ordem). Tudo reversível.

### 3.0 — Modelo de caixas (o que você perguntou) 📦
- **`email_senders`** = 1 linha por caixa de **ENVIO**. Cada linha tem seu `reply_to_email` (a caixa de resposta da pessoa dona) e `owner` (a pessoa). Ex.: as 5 caixas da Maise em nearsmarter → todas `owner='Maise'`, `reply_to_email='maise@nearsmarter.com'`.
- **`ob_reply_mailboxes`** = 1 linha por caixa de **RESPOSTA** (uma por pessoa). Guarda o IMAP (host/porta/user) + o **nome do Edge secret** com a app password daquela caixa (`imap_secret_name`). O poller lê todas as ativas.
- **Fluxo p/ cada caixa de resposta nova:** (1) crie um Edge secret com a app password (ex.: `IMAP_PW_MAISE`); (2) insira a linha:
```sql
insert into public.ob_reply_mailboxes (email, imap_user, imap_secret_name, owner)
values ('maise@nearsmarter.com','maise@nearsmarter.com','IMAP_PW_MAISE','Maise');
-- host=imap.zoho.com e port=993 são default. Repita p/ cada pessoa.
```
- **Checklist visual:** `select * from public.ob_reply_mailboxes_missing;` lista `reply_to_email` usados nos senders que ainda **não** têm caixa de resposta configurada (precisam de IMAP).

### 3.1 — Senders (10+ caixas, agrupadas por pessoa). ⚠️ `lubysoftware.com.br` está `partially_failed` no Resend — verifique o DNS antes de usar.
```sql
insert into public.email_senders (display_name, from_email, reply_to_email, resend_domain, owner, daily_limit, min_interval_min)
values
 ('Maise (near-1)', 'maise1@nearsmarter.com', 'maise@nearsmarter.com', 'nearsmarter.com', 'Maise', 80, 1),
 ('Maise (near-2)', 'maise2@nearsmarter.com', 'maise@nearsmarter.com', 'nearsmarter.com', 'Maise', 80, 1),
 ('Carol (co-1)',   'carol1@lubysoftware.co', 'carol@lubysoftware.co', 'lubysoftware.co',  'Carol', 80, 1)
 -- ... suas 10+ caixas ...
returning id, from_email, owner, reply_to_email;
```
> Cada `reply_to_email` precisa ter uma caixa em `ob_reply_mailboxes` (passo 3.0) senão o poller não lê as respostas dela. Rode `select * from ob_reply_mailboxes_missing;` pra conferir.

### 3.2 — Campanha + sequência `email → wait 2d → email → end` (autoria PLANA)
```sql
with c as (
  insert into public.ob_campaigns (name, status, timezone, active_days, start_hour, end_hour)
  values ('SMOKE — Email Fase 1','active','America/Sao_Paulo','{1,2,3,4,5}',9,18) returning id
), s as (
  insert into public.ob_sequences (campaign_id, name, version) select id,'Seq A','A' from c returning id, campaign_id
)
insert into public.ob_steps (sequence_id, sort_order, type, content)
select s.id, v.sort, v.type, v.content::jsonb from s, (values
  (0,'email','{"template_id":"em-offer-tpl-v1"}'),
  (1,'wait','{"days":2}'),
  (2,'email','{"template_id":"em-offer-tpl-v1"}'),
  (3,'end','{}')
) as v(sort,type,content);
-- guarde o campaign_id:
select id from public.ob_campaigns where name='SMOKE — Email Fase 1';
```

### 3.3 — Vincular senders à campanha (todos os ativos)
```sql
insert into public.ob_campaign_senders (campaign_id, email_sender_id)
select '<CAMPAIGN_ID>', id from public.email_senders where status='active';
```

### 3.4 — 10 leads reais (e-mails internos do time). Um template Liquid usa firstName/company/title.
```sql
insert into public.ob_leads (first_name, last_name, email, company, title)
values
 ('<Nome1>','<Sobren>','<email1@luby.com.br>','Luby','CTO'),
 -- ... 10 linhas ...
 ('<Nome10>','<Sobren>','<email10@luby.com.br>','Luby','Eng')
returning id, email;
```

### 3.5 — Carregar + disparar (dry primeiro)
```sql
-- dry-run do loader
select public.ob_load_campaign('<CAMPAIGN_ID>', array(select id from public.ob_leads where email like '%@luby.com.br'), true);
-- load real
select public.ob_load_campaign('<CAMPAIGN_ID>', array(select id from public.ob_leads where email like '%@luby.com.br'), false);
-- tick dry (classifica; espera would_send=10)
select public.ob_tick(true, 50, true);
-- TICK REAL (skip_window=true p/ enviar agora). Roda em lote; repita até o outbox confirmar.
select public.ob_tick(false, 50, true);
```

### 3.6 — Verificar envio + eventos
```sql
select status, count(*) from public.email_outbox group by status;   -- queued→sent→delivered/opened
select event_type, count(*) from public.ob_activities group by event_type order by 2 desc;
select * from public.ob_campaign_funnel where campaign_name='SMOKE — Email Fase 1';
```
Depois de ~5 min re-rode `ob_tick(false,50,true)` — os enrollments com e-mail `sent` avançam p/ o `wait` (retomam em 2 dias úteis).

### 3.7 — Testar stop-on-reply (responda 1 e-mail de verdade)
```sql
-- rode o poller (o cron fará isso a cada 5 min; aqui manual):
select net.http_post(
  url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-reply-check',
  headers := jsonb_build_object('Content-Type','application/json','x-ob-secret',
             (select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET')),
  body := '{}'::jsonb, timeout_milliseconds := 30000);
-- confira:
select status, replied_at from public.ob_enrollments where campaign_id='<CAMPAIGN_ID>' and status='replied';
select event_type, payload->>'detection_method' from public.ob_activities where event_type='enrollment_stopped_reply';
```
> Detecção casa por **Message-ID** (In-Reply-To/References) e, se o Resend reescrever o header, por **From do lead** (fallback). Se o poller retornar erro de IMAP (imapflow/TCP no Edge), me chame — tem plano B.

### 3.8 — Bounce/complaint: mande 1 lead p/ `bounced@resend.dev` (bounce forçado) e confirme `email_bounced_hard` + supressão em `ob_suppression`.

---

## PASSO 4 — GO-LIVE (só depois do smoke verde): agendar o cron
```sql
select cron.schedule('ob_tick','*/10 * * * 1-5', $$ select public.ob_tick(false, 50, false) $$);
select cron.schedule('email_reply_check','*/5 * * * 1-5', $$
  select net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-reply-check',
    headers := jsonb_build_object('Content-Type','application/json','x-ob-secret',
               (select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET')),
    body := '{}'::jsonb, timeout_milliseconds := 30000) $$);
```
> A partir daqui `ob_tick(false,…,false)` respeita a janela por campanha (`timezone/active_days/start_hour/end_hour`).

## Limpar o smoke (reversível)
```sql
delete from public.ob_campaigns where name='SMOKE — Email Fase 1';   -- cascata: sequence/steps/enrollments/activities/outbox
delete from public.email_senders where display_name like '%(nearsmarter)%' or display_name like '%(lubysoftware%';
delete from public.ob_leads where email like '%@luby.com.br';
```

---

## Riscos/notas
- **imapflow em Deno/Edge (#14):** o import carrega (403 no cold start), mas o `connect()` TCP só se prova com credencial real → validar no 3.7. Plano B se falhar: Zoho API / catch-all → webhook.
- **Message-ID reescrito pelo Resend (#13):** coberto pelo fallback de From.
- **`lubysoftware.com.br`:** `partially_failed` no Resend — não usar até verificar DNS.
- **Caps:** `daily_limit`/`min_interval_min` por sender; reserva atômica. Para o smoke deixei `min_interval_min=1`. Ajuste para produção (ex.: 10).
- **Fase 2 (LinkedIn no `ob_*`)** só depois desta estável — ramos LinkedIn e `ob_accept_fallback_poll` ficaram fora de propósito nesta fase (skip seguro no `ob_tick`).
