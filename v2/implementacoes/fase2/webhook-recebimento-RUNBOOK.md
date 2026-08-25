# Recebimento de resposta por WEBHOOK (substitui o poller IMAP) — RUNBOOK

## 🟢 STATUS: ATIVO E VALIDADO nos 4 domínios de outbound

> **ATUALIZAÇÃO 28/07/2026 — POLLER DESLIGADO.** O webhook é agora a **ÚNICA** fonte de detecção
> de resposta: o cron `email_reply_check` (jobid 31) foi **unscheduled**. Cobertura verificada antes:
> os 4 domínios em `ob_inbound_domains` têm `webhook_enabled=true` e TODAS as caixas de resposta
> (`ob_reply_mailboxes`) + domínios de sender (`email_senders`) caem nesses 4. O edge `email-reply-check`
> segue deployado (só não é invocado) e o `ob_reply_mailboxes_sync` (jobid 30) mantém a tabela pronta.
> **Restaurar** = re-agendar o cron (comando abaixo, na seção de desligamento). Saúde do webhook agora é
> monitorada pelos alertas do motor (`ob_engine_alerts` → Discord): "webhook de inbound (e-mail) mudo".
> 4º domínio = **`lubysoftware.co`** (sa-east-1, migrado 25/07).

**Migrados e com Receiving habilitado:** `lubysoftware.com.br` (sa-east-1), `lubysoftware.com` (sa-east-1)
e `nearsmarter.com` (us-east-1). Fonte de verdade do "domínio está no webhook" = tabela
**`public.ob_inbound_domains`** (a skill `outbound-campaigns` lê dela para dizer se a caixa detecta resposta).

**Validação E2E completa (24–25/07):**
- Recebimento + encaminhamento: ~7s do envio à caixa humana (MX prio 9 pega, o Zoho nem vê; webhook POST 200).
- **Parar a sequência (o que faltava): PROVADO** — resposta a um e-mail de campanha REAL (`UX - BR`) casou o
  enrollment e o levou a `replied` pela cadeia de References (`metodo=webhook_message_id`).

**⚠️ REGIÃO POR DOMÍNIO — não copiar o MX cego.** O valor do MX de recebimento depende da região do domínio no
Resend: `sa-east-1` → `inbound-smtp.sa-east-1.amazonaws.com`; `us-east-1` → `inbound-smtp.us-east-1.amazonaws.com`
(o `nearsmarter.com` é us-east-1). Use SEMPRE o valor que o Resend mostra ao habilitar o Receiving.

**✅ O POLLER IMAP foi DESLIGADO em 28/07** (cron `email_reply_check` unscheduled — ver banner no topo).
Até então convivia com o webhook sem duplicar (chaves de dedup distintas); o edge `email-reply-check` segue
deployado para eventual restore. O texto histórico abaixo o descreve como rede de segurança — pré-desligamento.

**Correções do `email-inbound` nesta rodada (v8→v11):**
- **v8** — `idempotencyKey` do encaminhamento passou a incluir a caixa de destino (`fwd:{msgId}:{box}`): o mesmo
  e-mail caindo em 2 caixas nossas gerava 2 forwards com corpos diferentes → o 2º era rejeitado pelo Resend.
- **v9** — o webhook `email.received` NÃO traz o corpo (só metadados); busca text/html na Received Emails API
  (`GET /emails/receiving/{email_id}`).
- **v10** — o webhook também não traz In-Reply-To/References; extrai do `headers` do mesmo fetch e religa o match
  determinístico por Message-ID (antes só o fallback por endereço casava).
- **v11** — grava `prompt_version` na `messages_received` (de `email_outbox.prompt_version`), consistente com o
  LinkedIn.
- **v12–v13** — `forward_to` aceita **múltiplos endereços** (split por `,`/`;`, 1 envio com vários `to`) + **fallback
  global** `OB_INBOUND_FALLBACK_TO` (default `karime.kumagai@luby.com.br`) p/ resposta sem `forward_to` mapeado.
- **v14** (28/07) — **ramo warm-up isolado**: e-mail de warm-up (header `X-Warmup` ou remetente ∈ `warmup_mailboxes`)
  curto-circuita a campanha e auto-responde ~80% (thread real). Não toca em match/stop/inbox/forward.
- **v16** (11/08) — **notificação Discord na 1ª resposta** (ver a seção "Notificação Discord de resposta" abaixo).

---

## Notificação Discord de resposta (v16, 11/08)

Espelha o que o LinkedIn já fazia no `unipile-webhook`: quando a **1ª resposta** de e-mail casa um enrollment, o
`email-inbound` **posta no Discord do mercado**. Vive dentro do bloco de match (só age quando `enrollmentId` casou).

- **Mercado por campanha** — resolvido pela `ob_campaigns.timezone`: `America/Sao_Paulo`→`br`, senão `us`
  (`email_senders`/`ob_campaigns` não têm coluna de mercado; o timezone é o sinal por campanha; o regex também
  cobre Fortaleza/Recife/Bahia/Manaus/Brazil por segurança).
- **Webhook + template por mercado** em **`li_market_config`**: reusa a coluna `discord_webhook_url` (⚠️ **br e us são
  canais DIFERENTES** — o mercado importa p/ roteamento) + **coluna nova `discord_template_email`** (o `discord_template`
  existente é LinkedIn-worded; template de e-mail é próprio). Fallback: env `DISCORD_WEBHOOK_URL_<MARKET>` → `_US`.
- **Só no match + 1ª resposta do enrollment** — antes do upsert, conta `messages_received` `channel='email'` desse
  enrollment; se já houver, **não** posta (evita spam a cada follow-up). Também exige que o upsert tenha inserido
  (`.select("id")`, dedup por `reply_key`).
- **Best-effort** — o POST ao Discord é `.catch()`ado; falha no Discord NÃO quebra o webhook nem o forward.
- **Placeholders do template**: `{who}`, `{email}`, `{subject}`, `{text}`, `{sender}`, `{campaign}`, `{company}`,
  `{linkedinUrl}`, `{senderText}`. `{text}`/`{senderText}` são truncados (1000/500) p/ caber no limite de 2000 do Discord.
- **Migration**: `li_market_config_discord_template_email.sql` (add coluna + seed PT br/us). **Editar o texto** = `UPDATE
  public.li_market_config SET discord_template_email = '…' WHERE market IN ('br','us')`.
- **E2E validado (11/08)**: render simulado por mercado + POST real retornou **HTTP 204** nos canais br e us.

---

### Histórico: como estava antes de ativar

---

## Por que trocar

O `email-reply-check` varre **todas** as caixas numa única invocação: 24 caixas em ~23s, com
orçamento de 115s. **Não escala por construção.** Com as 40–70 caixas que 2.000/dia exige, ele não
fecha — e quando não fecha, a resposta demora a ser detectada e **o motor continua mandando
follow-up para quem já respondeu**, que é o pior erro possível em outbound.

Webhook é *push*: custo por resposta constante, independente do número de caixas. De quebra elimina
a classe inteira de bug de caixa travada (UIDVALIDITY, quarentena, cursor) que já custou uma sessão.

## O fluxo, antes e depois

```
HOJE:    prospect responde → MX (Zoho) → Zoho encaminha → Gmail do account → account responde pelo Gmail
                                    ↑
                        poller IMAP lê as caixas (não escala)

DEPOIS:  prospect responde → MX (Resend) → webhook email-inbound
                                              ├─ casa o enrollment e PARA a sequência
                                              ├─ grava em messages_received
                                              └─ ENCAMINHA para o Gmail do account
                                                 (replyTo = prospect ⇒ responder vai direto pra ele)
```
O fluxo de quem vende **não muda**: continua lendo e respondendo no Gmail.

---

## O que já está pronto

| peça | estado |
|---|---|
| Edge `email-inbound` (v3) | ✅ deployada, guardas testadas (401 sem assinatura, 405 em GET) |
| Coluna `ob_reply_mailboxes.forward_to` | ✅ criada (NULL em todas — ver passo 2) |
| Receiving no domínio `lubysoftware.com.br` | ✅ habilitado no Resend |
| Webhook `email.received` → `email-inbound` | ✅ criado (ID `8d5c65cb-b532-453d-9701-a4c0253783f2`) |
| Registro MX de recebimento | ⏳ **pendente — passo 3** |

**Paridade com o poller** (os dois podem conviver na migração): mesmo match (token do enrollment no
`In-Reply-To`/`References` → fallback pelo `From`), mesmas ações (`ob_stop_on_reply` +
`messages_received`). As `reply_key` são distintas por natureza (`email:resend:<msg_id>` vs
`email:<caixa>:<uid>`), e o upsert é `ignoreDuplicates` ⇒ rodar os dois ao mesmo tempo não duplica.

---

## Os 3 passos que faltam

### 1. Signing secret (Supabase → Edge Functions → Secrets)
O webhook de **recebimento** tem secret PRÓPRIO, diferente do de envio:
```
RESEND_INBOUND_SECRET = whsec_o8u2IkPQaTURoX/fKXNZZQ/B7iSHa5YY
```
> ⚠️ O Resend **não mostra esse valor de novo**. Se perder, é preciso recriar o webhook.
> A edge aceita uma LISTA de secrets (`RESEND_INBOUND_SECRET` e `RESEND_WEBHOOK_SECRET`), o que
> também permite rotacionar sem downtime: configura o novo, o antigo segue aceito até ser removido.

### 2. Para onde encaminhar — ✅ FEITO
O mapa vive em **`email_senders.forward_to`** (26 remetentes preenchidos pela Karime), e o handler
busca por `reply_to_email` **ou** `from_email` — é o *reply-to* que o prospect responde (hoje igual
ao *from*, mas não obrigatoriamente).

Cascata: `email_senders.forward_to` → `OB_INBOUND_FALLBACK_TO` (env) → erro alto no log.
Sem nenhum dos dois a resposta fica registrada no banco mas **ninguém do time é avisado**.

> 🧹 A coluna `ob_reply_mailboxes.forward_to` (que eu havia criado antes) foi **DROPADA**: a mesma
> informação em duas tabelas é convite para o bug de "por que não encaminhou? — estava preenchido
> na outra". Uma fonte só, e ela fica junto do REMETENTE, que é onde o mapa é conhecido.

**Cobertura verificada nas 6 caixas do piloto** — inclusive as de senders `paused`, porque a caixa
recebe mesmo com o remetente parado:
| caixa | encaminha para |
|---|---|
| `comunicacao@` | `estela.teodoro@luby.com.br` |
| `daniel.schnaider@` | `daniel.schnaider@luby.com.br` |
| `juliana@` / `juliana.maruo@` | `juliana.maruo@luby.com.br` |
| `samuel.coelho@` / `samuel.silva@` | `samuel.silva@luby.com.br` |

### 3. Registro MX na Cloudflare — ✅ FEITO (propagado e funcionando)
```
Tipo: MX   Nome: @ (raiz)   Valor: inbound-smtp.sa-east-1.amazonaws.com   Prioridade: 9
```
🔑 **Prioridade 9 é MENOR que a do Zoho (10/20/50) ⇒ tem PRECEDÊNCIA.** Ou seja: **não é preciso
remover o Zoho.** Ele permanece como *fallback* — se o Resend ficar indisponível, o e-mail volta a
cair no Zoho e o fluxo antigo funciona. Isso torna a migração reversível: **basta apagar o registro
MX de prioridade 9 para voltar tudo ao estado anterior.**

⚠️ **O VALOR do MX muda com a REGIÃO do domínio** (`sa-east-1` × `us-east-1` — o `nearsmarter.com` é us-east-1):
use o que o Resend mostra ao habilitar o Receiving, NÃO copie o de outro domínio. O DNS também varia por domínio:
`lubysoftware.com.br` está na Cloudflare; `nearsmarter.com` é gerido pelo Gardin.

📌 **Ao migrar um domínio, registrar/atualizar a linha em `public.ob_inbound_domains`** (`domain`,
`webhook_enabled=true`, `region`, `migrated_at`). É a fonte de verdade que a skill lê para computar `le_respostas`
(se ficar de fora, a skill avisa "caixa não lê resposta" mesmo com o webhook funcionando). Também habilitar o
Receiving no Resend via API: `update-domain` com `capabilities.receiving=enabled` (passar `sending=enabled` junto).

---

## Como validar depois de ativar

1. Mandar um e-mail qualquer para uma caixa `@lubysoftware.com.br` e conferir se chega no destino
   do passo 2.
2. `select * from messages_received where reply_key like 'email:resend:%' order by reply_at desc;`
3. Responder a um e-mail de campanha e confirmar que o enrollment vai para `replied`.
4. Só então desligar o poller para esse domínio (`ob_reply_mailboxes.active = false` nas caixas
   `@lubysoftware.com.br`) — **e não antes**, para não ficar sem nenhum dos dois.

## Gotchas

- ⚠️ **Os 2 webhooks do n8n também escutam `email.received`** (`resend-activities` e
  `resend-events`). Quando o MX apontar, eles TAMBÉM receberão as respostas. Se algum deles age
  sobre isso, haverá ação duplicada — verificar antes de ativar.
- O encaminhamento sai pelo Resend e **consome cota de envio** do domínio (volume baixo: só
  respostas). Usa `idempotencyKey` para não duplicar se o Resend re-entregar o webhook.
- O `from` do encaminhamento é a própria caixa de outbound (domínio verificado); o `replyTo` é o
  **prospect**. Responder no Gmail vai direto para ele — igual a hoje.
