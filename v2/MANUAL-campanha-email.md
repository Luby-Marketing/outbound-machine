# 📧 Manual — Como criar uma campanha de E-MAIL (Outbound Machine `ob_*`)

> Par deste doc: **`ARQUITETURA-v3-outbound-email.md`** (como funciona por dentro). Hoje tudo é por **SQL** (a UI é futuro). Projeto Supabase: **nearsmart** `pbvjsixlqnuzcnqahbxu`.

## Em 1 minuto: como funciona
Você cria uma **campanha** com uma **sequência de toques** (ex.: e-mail → espera 2 dias → e-mail → fim), aponta **quais caixas** enviam e **quais leads** entram. O motor (`ob_tick`, roda no cron) manda os e-mails pelo Resend na **janela** e no **ritmo** que você definiu, **avança sozinho** os passos, e **para a sequência** quando o lead **responde** (detectado por IMAP) ou dá **bounce**.

## O que você precisa (pré-requisitos)
1. **Pelo menos 1 caixa ativa** (`email_senders.status='active'`) — ver Passo 1.
2. Um **template** de e-mail (`ob_email_templates`) — já existe o `em-offer-tpl-v1` de exemplo; crie os seus.
3. **Leads** com e-mail.

---

## Passo 1 — Ter caixas de envio ativas
Já existem **21 caixas** cadastradas (Alon, Daniel, Maise, Marine, Samuel, Wagner, Marketing). Ver quais estão ativas:
```sql
select from_email, owner, resend_domain, status, daily_limit
from public.email_senders order by owner, from_email;
```
**Ativar / desativar** uma caixa (o motor só envia de quem está `active`):
```sql
update public.email_senders set status='active' where from_email='maise.mandel@nearsmarter.com';
update public.email_senders set status='paused' where from_email='maise.mandel@nearsmarter.com';
```
> Caixa nova nasce `paused` (segurança). Warm-up: comece com `daily_limit` baixo (ex. 20–30) e suba com o tempo.

---

## Passo 2 — Criar a campanha ⭐
```sql
insert into public.ob_campaigns (name, status, timezone, active_days, start_hour, end_hour, stop_on_reply, stop_on_bounce)
values ('Talent Pool US — Oferta (email)', 'active', 'America/Sao_Paulo', '{1,2,3,4,5}', 9, 18, true, true)
returning id;   -- anote como <CAMPAIGN_ID>
```
- `timezone`/`active_days`/`start_hour`/`end_hour` = **janela**: só envia seg–sex, 9h–18h nesse fuso.
- `stop_on_reply`/`stop_on_bounce` = para a sequência do lead ao responder / dar bounce.

**Vincular as caixas** que vão enviar nessa campanha (rotação round-robin entre elas):
```sql
insert into public.ob_campaign_senders (campaign_id, email_sender_id)
select '<CAMPAIGN_ID>', id from public.email_senders
where status='active' and from_email in ('maise.mandel@nearsmarter.com','wagner.lopes@lubysoftware.com');
```

---

## Passo 2 e meio — A sequência de toques (steps) 🆕
Crie a sequência e os passos. **Autoria plana**: todos com `parent_step_id NULL` e `sort_order` 0,1,2… (o motor encadeia na ordem).
```sql
-- 1) a sequência
insert into public.ob_sequences (campaign_id, name, version) values ('<CAMPAIGN_ID>','Seq A','A') returning id; -- <SEQ_ID>

-- 2) os passos: email → espera 2d → email → espera 3d → email → fim
insert into public.ob_steps (sequence_id, sort_order, type, content) values
 ('<SEQ_ID>', 0, 'email', '{"template_id":"em-offer-tpl-v1"}'),
 ('<SEQ_ID>', 1, 'wait',  '{"days":2}'),
 ('<SEQ_ID>', 2, 'email', '{"template_id":"em-followup-tpl-v1"}'),
 ('<SEQ_ID>', 3, 'wait',  '{"days":3}'),
 ('<SEQ_ID>', 4, 'email', '{"template_id":"em-breakup-tpl-v1"}'),
 ('<SEQ_ID>', 5, 'end',   '{}');
```
Tipos de step: **`email`** — template Liquid `{"template_id":"…"}` **ou IA** `{"prompt_id":"…"}` (Fase 2d; ver a seção "Step de e-mail com IA" no fim) · **`wait`** (`{"days":N}` — dias ÚTEIS na janela) · **`condition`** (`{"type":"has_email|has_linkedin_url|custom_variable",...}`) · **`end`**. (Passos `linkedin_*` já rodam no motor unificado — Fase 2.)

---

## Passo 3 — Carregar os leads
1. **Criar/ter os leads** em `ob_leads` (o `variables` é merge extra pra copy):
```sql
insert into public.ob_leads (first_name, last_name, email, company, title, variables)
values ('Ana','Silva','ana@empresa.com','Empresa X','CTO','{"city":"São Paulo"}')
returning id;
```
> Vindos de `people`? Dá pra popular `ob_leads` com `people_id` + os campos. (Peça ajuda pro robô.)

2. **Dry-run** do loader (não cria nada, só projeta):
```sql
select public.ob_load_campaign('<CAMPAIGN_ID>', array(select id from public.ob_leads where email like '%@empresa.com'), true);
```
3. **Carregar de verdade** (cria os enrollments):
```sql
select public.ob_load_campaign('<CAMPAIGN_ID>', array(select id from public.ob_leads where email like '%@empresa.com'), false);
```
O `ob_tick` (cron) começa a processar sozinho. Pra **testar sem esperar a janela**: `select public.ob_tick(false, 50, true);` (o `true` ignora a janela — use só pra teste).

---

## Passo 4 — Acompanhar
```sql
-- Funil da campanha
select * from public.ob_campaign_funnel where campaign_name = 'Talent Pool US — Oferta (email)';

-- Estado por lead
select * from public.ob_enrollment_detail where campaign_name = 'Talent Pool US — Oferta (email)';

-- Outbox (o que saiu)
select lead_email, status, sent_at, resend_email_id, error_message
from public.email_outbox order by created_at desc limit 50;

-- Timeline de eventos
select event_type, count(*) from public.ob_activities
where campaign_id='<CAMPAIGN_ID>' group by 1 order by 2 desc;
```
- **Pausar** a campanha: `update public.ob_campaigns set status='paused' where id='<CAMPAIGN_ID>';` (o tick ignora paused).
- **Parada por resposta** é automática (poller IMAP). Manual, se precisar: `select public.ob_stop_on_reply('<ENROLLMENT_ID>', 'reply manual', 'manual');`

---

## (Avançado) Criar um template de copy novo
Copy é **Liquid** (variáveis + condicionais). Slug imutável `em-{propósito}-{modo}-v{n}`:
```sql
insert into public.ob_email_templates (id, name, subject, body_html, variables) values (
 'em-followup-tpl-v1', 'Follow-up 1',
 'Re: {{ company | default: "sua empresa" }}',
 '<p>Oi {{ firstName | default: "" }}, só retomando…</p>{% if title contains "CTO" %}<p>…</p>{% endif %}',
 array['firstName','company','title']
);
```
Variáveis disponíveis: `firstName`, `lastName`, `company`, `title`, `senderName` + qualquer chave de `ob_leads.variables`. **Mudou a copy → crie um slug novo** (o template é imutável). *(Prefere copy personalizada por lead em vez de template fixo? Ver "Step de e-mail com IA" abaixo.)*

---

## (Avançado) Step de e-mail com IA (Fase 2d) 🆕
Em vez de um template Liquid fixo, um step de e-mail pode gerar **copy personalizada por lead** (via `gen-email-copy`), igual o LinkedIn. **O modo é por step**: no `ob_steps.content`, use `{"prompt_id":"…"}` no lugar de `{"template_id":"…"}`.

**1) Criar o prompt** (a copy = dado, versionada em `prompts` + `prompt_configs`):
```sql
-- o texto/intenção da copy (o gen-email-copy força o formato de saída {subject, body})
insert into public.prompts (id, prompt) values
 ('em-offer-ai-v1', 'Você escreve e-mails de oferta B2B curtos e diretos. Use nome/empresa/cargo do lead. Ofereça o candidato do Talent Pool para a vaga em aberto e peça uma conversa rápida.');

-- config de execução (modelo, limites, canal)
insert into public.prompt_configs (prompt_id, channel, mode, llm_model, note_char_limit, msg_char_limit, temperature, active)
values ('em-offer-ai-v1', 'email', 'ai', 'openai/gpt-4o-mini', 120, 1200, 0.7, true);
```
> `note_char_limit` = limite do **subject**; `msg_char_limit` = limite do **corpo**. Modelo testado: `openai/gpt-4o-mini` (≈US$0,0003/e-mail). **Mudou a copy → novo slug** (imutável, como o template).

**2) Usar no step** — troque `template_id` por `prompt_id`:
```sql
insert into public.ob_steps (sequence_id, sort_order, type, content) values
 ('<SEQ_ID>', 0, 'email', '{"prompt_id":"em-offer-ai-v1"}');   -- opcional: {"prompt_id":"…","language":"pt-BR"}
```

**3) Revisar a copy antes do envio** (o motor gera em 2 fases): no 1º tick a linha do `email_outbox` fica `awaiting_copy` → vira `queued` já com a copy. Dá pra ler antes de sair:
```sql
select status, subject_rendered, left(body_rendered, 300) as corpo
from public.email_outbox where ob_enrollment_id = '<ENROLLMENT_ID>';
```
O resto (janela, cap, envio, stop-on-reply) é **idêntico** ao template. Detalhe técnico: `implementacoes/fase2d/HANDOFF-2d.md`.

---

## Adicionar uma caixa de e-mail nova
1. No **Zoho** da caixa: habilite **IMAP** (Settings → Mail Accounts → IMAP → Enable) e gere uma **App Password**.
2. Confirme o **domínio verificado no Resend**.
3. Guarde a senha no **Vault** e cadastre as 2 linhas (peça pro robô, ou):
```sql
select vault.create_secret('<APP_PASSWORD>', 'imappw-nova@dominio.com');

insert into public.email_senders (display_name, from_email, reply_to_email, resend_domain, owner, daily_limit, min_interval_min, status)
values ('Fulano', 'nova@dominio.com', 'nova@dominio.com', 'dominio.com', 'Fulano', 25, 10, 'paused'); -- ative quando quiser

insert into public.ob_reply_mailboxes (email, imap_user, imap_secret_name, owner)
values ('nova@dominio.com', 'nova@dominio.com', 'imappw-nova@dominio.com', 'Fulano');
```
4. Valide a conexão: `select ... email-reply-check` (o robô roda um debug e confirma que conecta).

---

## Ligar de vez (go-live) — agendar o cron
Só quando a 1ª campanha estiver validada:
```sql
select cron.schedule('ob_tick','*/10 * * * 1-5', $$ select public.ob_tick(false, 50, false) $$);
select cron.schedule('email_reply_check','*/10 * * * 1-5', $$
  select net.http_post(
    url := 'https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/email-reply-check',
    headers := jsonb_build_object('Content-Type','application/json','x-ob-secret',
               (select decrypted_secret from vault.decrypted_secrets where name='OB_PUSH_SECRET')),
    body := '{}'::jsonb, timeout_milliseconds := 90000) $$);
```
> Com muitas caixas, use `*/10` (não `*/5`) no reply-check. Conferir jobs: `select jobname, schedule, active from cron.job;`

---

## Perguntas frequentes
- **Onde ativo/desativo uma caixa?** Envio: `email_senders.status` (`active`/`paused`). Leitura de resposta: `ob_reply_mailboxes.active`.
- **Como o e-mail é personalizado?** Duas opções, **por step**: **template Liquid** (nome/empresa/cargo + `variables`, renderizado no envio) **ou IA** (`gen-email-copy` gera subject+body por lead — ver "Step de e-mail com IA").
- **A resposta para a sequência?** Sim — o poller IMAP detecta e marca `replied` (para os próximos toques).
- **Por que 3 "opened" se só abri 1?** Scanners/proxies inflam "open" — métrica não-confiável; o motor decide por delivered/reply/bounce.
- **Posso ter A/B?** A estrutura suporta (`ob_sequences.version`), mas o A/B automático é Fase 4.
- **Bounce/descadastro?** Hard bounce e complaint suprimem o lead globalmente (`ob_suppression`) e param a sequência.
