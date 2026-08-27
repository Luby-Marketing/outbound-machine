# Contrato do motor `ob_*` (fonte da verdade)

Verificado no schema e no corpo do `ob_tick`/`ob_load_campaign` do nearsmart (`pbvjsixlqnuzcnqahbxu`).
Se o motor mudar, **reverifique** antes de confiar nisto.

## Grafo de objetos

```
ob_campaigns (1)
 ├── ob_campaign_senders (N)  → email_sender_id (→email_senders) e/ou linkedin_account_id (→li_senders)
 ├── ob_sequences (1 ativa)   → o loader pega ORDER BY version LIMIT 1 (SEM A/B)
 │    └── ob_steps (N)        → cadência; content jsonb por `type`
 └── enrollments  ← ob_load_campaign(campaign_id, lead_ids[], dry_run)  sobre ob_leads
```

Loader genérico = **`ob_load_campaign(p_campaign_id uuid, p_lead_ids uuid[], p_dry_run boolean)`**.
Opera puro sobre `ob_leads.id`; dedup (pula já-inscrito / do_not_contact / hard_bounced / unsubscribed);
monta pool de e-mail (só `email_senders.status='active'`) e de LinkedIn (só `li_senders.active`, round-robin
**ponderado por `weekly_invite_cap`**); cria enrollment `status='active'`, `next_run_at=now()`.
> `ob_load_from_people` é **Talent-only** (lê `people.offer_status`). NÃO use para campanha nova.

## Schema das tabelas de configuração (colunas que importam)

**ob_campaigns** — `name`(NOT NULL) · `description` · `status`(default `draft`; use **`paused`**) ·
`active_days` int[] (default `{1,2,3,4,5}`) · `start_hour`(9) · `end_hour`(18) · `timezone`(America/New_York) ·
`stop_on_reply`(true) · `stop_on_bounce`(true) · `invite_note_mode`(`none`) · `generic_connection_note` ·
`created_by`.

**ob_sequences** — `campaign_id`(NOT NULL) · `name` · `version`(default `A`) · `is_active`(true).

**ob_steps** — `sequence_id`(NOT NULL) · `parent_step_id` · `branch_direction` · `sort_order`(0) ·
`type`(NOT NULL) · `content` jsonb(NOT NULL, default `{}`) · `is_active`(true).
Autoria **plana** = todos `parent_step_id NULL`, `sort_order` 0,1,2…; o motor encadeia por ordem
(`ob_next_step`). `parent_step_id`/`branch_direction` só para `condition` (avançado, ver abaixo).

**ob_campaign_senders** — `campaign_id`(NOT NULL) · `email_sender_id`(→email_senders, nullable) ·
`linkedin_account_id`(text →li_senders.unipile_account_id, nullable) · `rotation_strategy`(`round_robin`) ·
`is_active`(true). Uma linha por sender. Multicanal = linhas de e-mail **e** de LinkedIn.

**ob_leads** — `people_id`(**nullable** — NULL no caminho CSV) · `first_name` · `last_name` · `email` ·
`linkedin_url` · `company` · `title` · `variables` jsonb(default `{}`) · `do_not_contact`(false) ·
`unsubscribed`(false) · `hard_bounced`(false).
⚠️ **`ob_leads` NÃO tem `campaign_id`.** É um pool de leads. A participação numa campanha é o **`ob_enrollments`**
(`lead_id → campaign_id`), criado pelo `ob_load_campaign`. Um mesmo lead pode ter enrollment em várias campanhas.
No fluxo CSV, marcamos `variables._src=<lote>` só para SELECIONAR o lote no load — não é vínculo de campanha.

**email_senders** — `display_name`,`from_email`,`reply_to_email`,`resend_domain`(NOT NULL) ·
`daily_limit` · `status`(default `paused`; só envia se `active`) · `owner`.
⚠️ **`daily_limit` é o ÚNICO botão de ritmo** (desde 27/08). Ao gravá-lo, o gatilho `trg_email_senders_pace`
deriva `send_refill_per_hour` = `daily_limit / horas_da_janela`, mais `send_tokens_max` e `min_interval_min`.
**Não edite esses três à mão** — o `ob_email_pace_recalc(false)` sobrescreve. A janela vem da **campanha**
(`ob_campaigns.start_hour/end_hour`); a caixa usa a mais larga entre as campanhas dela (9h se não tiver
nenhuma), e mudar o horário da campanha reajusta as caixas dela. Capacidade real:
`select * from ob_email_capacity;` (`limite_e_ficcao=true` ⇒ alguém driblou o gatilho).
`min_interval_min` é **legado**: o `ob_tick` não lê mais (só o token bucket manda).

**li_senders** — `unipile_account_id`(PK) · `display_name` · `market`(us/br → janela+idioma) ·
`daily_invite_cap`(20) · `daily_message_cap`(40) · `weekly_invite_cap`(100) · `active`(true) ·
`burst_per_tick`(3). ⚠️ `weekly_invite_cap` TRAVA o diário (regra: weekly ≥ daily×5). `warmup` é decorativo.

**prompts** — `id`(text PK) · `prompt`(o texto/intenção da copy IA).
**prompt_configs** — `prompt_id` · `channel`(`linkedin`|`email`) · `mode`(`ai`|`template`) ·
`template_note` · `template_message` · `note_char_limit`(300; no e-mail = limite do SUBJECT) ·
`msg_char_limit`(500; no e-mail = limite do CORPO) · `llm_model`(default gemini-2.0-flash) · `temperature`(0.7) ·
`active`.
**ob_email_templates** — `id`(text PK) · `name` · `subject` · `body_html`(Liquid) · `variables` text[].

## Contrato dos tipos de step (`ob_steps.type` → `content`)

Direto do `CASE r_step.type` do `ob_tick`. **Só estes funcionam:**

| `type` | `content` | Canal | Observação |
|---|---|---|---|
| `email` | `{"template_id":"..."}` (Liquid) **ou** `{"prompt_id":"...","language":"pt-BR"?}` (IA) | e-mail | Janela = da campanha. Precisa de `email` no lead + sender de e-mail atribuído. |
| `wait` | `{"days":N}` | — | N dias ÚTEIS na janela da campanha. |
| `condition` | `{"type":"has_email"\|"has_linkedin_url"\|"custom_variable", ...}` | — | Ramifica: precisa de steps-filho com `parent_step_id` + `branch_direction`. **Avançado — evite na v1**, prefira sequência plana. |
| `linkedin_invite` | `{"note_mode":"none"}` | LinkedIn | **SÓ `none`.** 1º grau pula sozinho. Nota personalizada NÃO suportada (vira skip silencioso). |
| `linkedin_message` | `{"days":N,"prompt_id":"...","skip_if_first_degree":true?,"stop_on_reply":false?,"language":"..."?,"profile_analysis":true?}` | LinkedIn | `days` conta do ACEITE. `skip_if_first_degree` pula p/ quem já é 1º grau. `stop_on_reply:false` = responder não interrompe. `profile_analysis:true` liga a **análise de perfil** (ver abaixo). |
| `linkedin_inmail` | igual a message | LinkedIn | Pula o gate de aceite. |

### Análise de perfil do prospect (`profile_analysis`) — só LinkedIn IA
Toque de IA com `"profile_analysis":true` no `content`: **antes** de gerar a copy, o `ob_tick` dispara a edge
`ob-profile-insights` (read-only), que lê o **perfil raso + Apollo `employment_history` + os 3 posts recentes** do
prospect, destila num **digest** (tom técnico/business/executivo, temas, ganchos — prompt `li-profile-digest-v1`) e
grava em cache (`ob_profile_insights`, chave=`provider_id`, 30 dias) + espelha em `li_outbox.prompt_inputs.insights`.
A copy consome o digest **só se o prompt citar `{profile_insights}`** (ver `copy-guia.md §1`). Roda **pós-aceite**
(o prospect já é 1º grau) e **sob demanda** (só quem chega no toque, uma vez por pessoa; pacing próprio via
`ob_li_reserve_read`, não canibaliza envios). **Opcional, default OFF** — sem a flag, nada muda. Fonte do spike:
`with_sections` (about/experiência/skills) foi IGNORADO no nosso `/api/v1` ⇒ o "histórico" vem do Apollo; deep
sections do Unipile = melhoria futura. **E-mail = task futura** (o token e o cache já ficam prontos p/ o `gen-email-copy`).
| `end` | `{}` | — | Fecha o enrollment (`completed`). Sempre o último. |
| `linkedin_visit` / `linkedin_react_post` / `linkedin_comment_post` / `linkedin_reply_comment` | — | LinkedIn | **NÃO implementados** — o motor faz skip seguro. Não use. |

## Gotchas do motor (o "porquê" dos princípios)

1. **`draft` não trava envio.** `ob_tick` só pula `status IN (paused,archived,completed)`. `draft` é
   processado. E `ob_load_campaign` cria enrollment `active`+`next_run_at=now()`. ⇒ **criar `paused`** e só
   ativar no fim é o único jeito de revisar antes de disparar.
2. **`ob_tick` é GLOBAL** — varre enrollments de TODAS as campanhas (`WHERE status IN (active,waiting) AND
   next_run_at<=now()`). Campanha nova não precisa de cron de tick próprio; o cron existente já a processa
   quando ela vira `active`. (Loaders e syncs é que são por-campanha.)
   > ⚙️ **Desde 24/07 o tick aceita filtro de canal:** `ob_tick(p_dry_run, p_batch_size, p_skip_window, p_channels text[])`.
   > `p_channels` NULL (default) = todos os canais — é o que o cron atual faz, e por isso **campanha nova
   > continua funcionando sem tocar em cron nenhum**.
   > 🔴 **MAS o cron atual roda a cada 10 min, e o ritmo de cada remetente de e-mail também é ~10 min
   > (token bucket, `send_refill_per_hour`).** Quando os dois períodos são iguais, o saldo que reabre logo
   > depois do tick espera o ciclo inteiro ⇒ **o remetente rende cerca de METADE**. Para campanha de e-mail
   > com VOLUME, criar um cron dedicado e mais frequente:
   > `SELECT cron.schedule('ob_tick_email','*/2 * * * 1-5', $$SELECT public.ob_tick(false,200,false,ARRAY['email'])$$);`
   > ⚠️ **Nunca só aumentar a frequência do cron global** para acelerar e-mail: `li_senders.burst_per_tick`
   > é contado **POR EXECUÇÃO**, então isso multiplica o ritmo de convites do LinkedIn ao vivo em silêncio.
   > O filtro por canal existe exatamente para separar os dois ritmos.
3. **Janela tem 2 regimes.** Step de e-mail usa a janela da CAMPANHA (`ob_in_window`). Step de LinkedIn usa
   a janela do MERCADO do sender (`ob_li_in_window` → `li_market_config`; só `us` e `br` existem). Fora da
   janela = no-op reagendado (esperado, não é bug).
   ⚠️ **Hoje só há contas LinkedIn `market='us'`** ⇒ uma campanha **BR** que use LinkedIn envia o LinkedIn no
   **horário US** (a copy sai em PT-BR via `content.language`). A skill de criar avisa o usuário disso na Fase 0.
   Para LinkedIn em horário BR, seria preciso uma conta `li_senders.market='br'`.
4. **Sender é fixo na inscrição** (`assigned_email_sender_id`/`assigned_linkedin_account`). Trocar caps depois
   vale; trocar sender não (só loads futuros). Nunca `active=false` num sender com enrollments → lead órfão.
   ⚠️ **Conta LinkedIn que caiu (`401` nos envios; `status='CREDENTIALS'` no Unipile): reconectar, não
   recriar.** O `unipile_account_id` é gravado como **texto** em `li_outbox`, `ob_enrollments.assigned_
   linkedin_account` e `ob_campaign_senders` — `li_gerar_link` (`type:"create"`) devolve um **id novo** e
   orfana a fila inteira da pessoa. Diagnóstico: `select * from li_contas_status();` (nome + account_id +
   status real no Unipile + fila parada). Reconexão: `select li_reconectar_link('<account_id EXATO>');`
   (edge `unipile-accounts` v18, `type:"reconnect"`) — **exige o id, nunca o nome**, senão com senders
   homônimos você reconecta a conta errada. **Preserva o id e o proxy**. Depois da reconexão o
   callback `notify` grava `active=false` → reativar à mão:
   `update li_senders set active=true where unipile_account_id='<ID>';` (não precisa `li_sync_senders()`).
5. **`dispatched` do tick conta LOOKUP, não envio** (LinkedIn é 2 fases: lookup do grau, depois envio
   throttled). A verdade de envio LinkedIn está em `li_outbox.connection_sent_at`.
6. **Copy de lead sem `people`:** desde `gen-li-copy` v25 e `gen-email-copy`, os dois canais leem `ob_leads`
   direto (campos + `variables`) quando `people_id` é NULL. Template e IA funcionam no caminho CSV.
