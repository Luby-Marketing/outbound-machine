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
`action_tokens_max` · `action_refill_per_hour` (o token bucket de convite e mensagem — **sem default**) ·
`burst_per_tick`(3: a reserva desse bucket e o teto por execução da rotina v1; não ritma o `ob_tick`).
⚠️ `weekly_invite_cap` TRAVA o diário (regra: weekly ≥ daily×5). `warmup` é decorativo.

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
| `end` | `{}` | — | Fecha o enrollment (`completed`). Sempre o último. |
| `linkedin_visit` | `{}` | LinkedIn | **Implementado (17/09), só com a chave ligada.** Abre o perfil de forma visível ao lead e não faz mais nada. |
| `linkedin_react_post` | `{"reaction_type":"linkedin_like"}` | LinkedIn | **Implementado, só com a chave ligada.** Reações aceitas: `linkedin_like` = curtir (default), `linkedin_celebrate` = parabenizar, `linkedin_support` = apoiar, `linkedin_love` = amei, `linkedin_insightful` = "isso é esclarecedor", `linkedin_funny` = engraçado. Outro valor = passo pulado (`li_engage:reacao_invalida`). |
| `linkedin_comment_post` | `{"language":"pt-BR","tone_hint":"…"}` | LinkedIn | **Implementado, só com a chave ligada.** `language` é **OBRIGATÓRIO** e não tem fallback; `tone_hint` é opcional (até 280 caracteres) e nunca revoga as regras do texto. |
| `linkedin_reply_comment` | — | LinkedIn | **NÃO implementado** — o motor faz skip seguro (`linkedin_step_deferred`), com a chave ligada ou desligada. Não use. |

### Copy pré-aprovada ("copy fixa") — texto revisado por humano que sai sem nada reescrever

Serve quando o texto de **cada pessoa** foi escrito e aprovado antes (planilha, revisão a quatro olhos) e
precisa sair **exatamente** como aprovado. Não existe modo "fixo" no motor: o caminho é o modo `template`.

Por toque de texto fixo são **três linhas** — e a terceira é a que ninguém lembra:

```sql
-- 1) o prompt: OBRIGATÓRIO mesmo em template (o gerador busca `prompts` antes de olhar o modo e dá 404 sem ele)
insert into prompts (id, prompt) values ('<chave>', 'copy fixa: o texto vem de ob_leads.variables');
-- 2) a config de template cujo corpo é SÓ o token, com o limite explícito
insert into prompt_configs (prompt_id, channel, mode, template_message, msg_char_limit, active)
values ('<chave>', 'linkedin', 'template', '{<chave>}', <ceil(maior_texto × 1,1)>, true);
-- 3) o toque aponta para a chave: é daqui que o ob_tick copia li_outbox.prompt_version
--    content = {"prompt_id": "<chave>", "language": "pt-BR", "days": 0}
-- e o texto aprovado, por pessoa, na mesma chave:
update ob_leads set variables = variables || jsonb_build_object('<chave>', '<texto exato>') where id = ...;
-- CONFERIR depois de carregar e antes de ativar - TRÊS números:
select ob_copy_fixa_status('<CAMPAIGN_ID>');
```

**Provado em produção** (campanha "Webinar Legacy to AI-Ready - Alon - US - Out/26", conferido 2026-10-14):
283 de 283 toques com `li_outbox_steps.body_text` **idêntico** ao texto gravado, zero chamada de LLM. Funciona.

⚠️ **As cinco regras — quatro delas falham em silêncio** (ver gotcha 6):

1. **`msg_char_limit` ≥ o maior texto do lote.** O default é **500** e o gerador corta nele sem avisar. Na
   campanha do Alon o maior texto tinha 549 e o limite estava em 600 — no default, **42 mensagens** teriam saído
   cortadas. Regra da casa: `ceil(maior_texto × 1,1)`.
2. **Todo lead carregado com `people_id IS NULL`.** Com `people_id`, a chave não é lida e a mensagem sai
   **vazia**. Isso proíbe usar `ob-enrich-leads` (Apollo) neste lote, e exige atenção ao `ob-ingest-leads`,
   cujo dedup pode **reaproveitar uma linha antiga que já tem `people_id`**.
3. **`ob_steps.content.prompt_id` = a chave.** Sem ele, o `ob_tick` não sabe qual config usar e o gerador cai no
   prompt padrão `li-offer-ai-v1`, que está em **modo IA**: o modelo **reescreve** a mensagem aprovada.
4. **A chave só com letra sem acento, número e `_`** (`[A-Za-z0-9_]`). O gerador troca o token com
   `/\{(\w+)\}/g` (o `\w` do JavaScript): **hífen ou acento na chave** e o token sai **literal** para o
   prospect — `{cx-3f2a9b1c_t1}` nunca é substituído.
5. **Chave com nome próprio por campanha**, nunca `{gancho}` genérico: `ob_leads.variables` é **pool
   compartilhado**, e a chave genérica é sobrescrita pela próxima campanha que fizer o mesmo. Pior: em passo
   de **IA**, `variables` inteiro entra no JSON `{person}` que vai ao modelo — um texto pronto de outra
   campanha ali dentro vira material de alucinação.

**`ob_copy_fixa_status(campaign_id)`** (migração `conexoes/001`) espelha o `gen-li-copy` v38 e devolve
`passos_template`, `bloqueia`, `leads_em_voo`, `resumo` e, por passo (`passos[]`): `copy_fixa`, `prompt_id`,
`tokens`, `msg_char_limit`, `maior_texto`, `texto_vazio`, `texto_cortado`, `token_sem_valor` e exemplos de
`lead_id`. ⛔ **Confira TRÊS números, não um:** `passos_template` = número de toques de texto fixo,
**`bloqueia = 0`** e **`tokens` não vazio** em cada passo (igual a `[prompt_id]`). `bloqueia = 0` **sozinho não
prova nada**: sem `prompt_id` no toque a função não acha passo nenhum (`passos_template = 0`) e, com hífen na
chave, não acha token (`tokens = []`) — nos dois casos ela diz `bloqueia = 0` e a mensagem sai errada.

> O gatilho que recusaria a ativação (`conexoes/002`, `trg_ob_campaigns_copy_fixa`) está **escrito mas NÃO
> instalado** — a aplicação foi recusada em 14/10. Enquanto não existir, a conferência é **conselho, não
> trava**: quem ativa tem de rodar a função. E mesmo com ele, há um buraco conhecido, igual ao do RF-38: a
> conferência acontece no instante da ativação, então **ativar vazia e carregar depois** passa por fora.
> Suíte: `conexoes/003_ob_copy_fixa.test.sql` (11 OK; os 2 casos do gatilho ficam pulados sem ele).
> **Campanha de conexões (skill `campanha-conexoes`):** a montagem e a ativação já fazem as três conferências
> **dentro do banco** (`ob_cx_build_campaign` e `ob_cx_activate`), e recusam com a campanha pausada.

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

### Passos de engajamento: visitar, curtir e comentar (desde 17/09)
Os três entram na cadência ao lado de convite e mensagem, **na ordem que o usuário montar**, e valem as regras
dos demais toques de LinkedIn (janela da conta, conta fixa na inscrição, parar ao responder, pausa). É permitida
de propósito a **campanha só de engajamento**, sem convite nem mensagem. Quantos passos de cada tipo e o
intervalo entre eles vêm da sequência — não há trava por lead.

⚠️ **A chave `ob_campaigns.li_engagement_steps` liga os três NESTA campanha.** Nasce `false` em toda campanha.
Sem ela, o motor pula os três em silêncio (`linkedin_step_deferred`) — exatamente como antes de 17/09.

Ver `sql-receitas.md §3b` para **a ordem de montagem** e para o que o banco confere (e o que ele **não**
confere) ao ligar a chave.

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
   > 🔴 **Quando o período do cron é igual ao ritmo do remetente, o remetente rende cerca de METADE**: o saldo
   > que reabre logo depois do tick espera o ciclo inteiro. Foi por isso que o e-mail ganhou cron próprio.
   > **Hoje (conferido em 2026-10-21) os dois crons rodam a cada 2 min, em minutos alternados:** `ob_tick_email`
   > em `*/2 * * * 1-5` (minutos pares, lote 200) e `ob_tick_linkedin` em `1-59/2 * * * 1-5` (minutos ímpares,
   > lote 100) desde **2026-10-21 17:33 UTC**. O do LinkedIn rodava `5,15,25,35,45,55` até **2026-09-18 20:32 UTC**
   > e `*/2` de então até 21/10.
   > ⛔ **Não volte os dois para o mesmo minuto.** Os dois pegam os passos neutros (`wait`/`condition`/`end`) e, no
   > mesmo segundo, um processava a espera e o outro enviava o passo seguinte na hora — a corrida de 21/10, que
   > `v2/implementacoes/motor/ob_tick_trava_confere_selecao.sql` também fecha no código.
   > ⚠️ **Mudar a cadência de um tick global muda o ritmo de TODAS as campanhas daquele canal.** Convite e
   > mensagem saem por um **token bucket por conta, baseado em tempo** (`ob_li_reserve_action`: capacidade
   > `action_tokens_max`, recarga `action_refill_per_hour` — em 21/10, 2–3 fichas e 18/h em todas as contas
   > ativas): a cadência muda o quanto os envios se concentram, não o ritmo por hora. `li_senders.burst_per_tick`
   > **não ritma mais o `ob_tick` diretamente**: é a reserva desse bucket quando as duas colunas estão nulas — e
   > elas não têm default, então conta nova roda nessa reserva (com o `burst_per_tick` padrão 3: 3 fichas, 18/h)
   > até alguém preenchê-las — e continua sendo o teto **POR EXECUÇÃO** da rotina v1 de curtidas (`ob_eng_tick`).
   > Já o espaçamento por conta dos passos de engajamento é contado **POR EXECUÇÃO**: o teto de ritmo é
   > `max(espaçamento, período do cron)`, então com o cron a cada 2 min a **visita** (3 min) e a **curtida**
   > (5 min) chegam ao próprio limite, e só o **comentário** (15 min) segue preso ao espaçamento. O **volume diário
   > não muda** em nenhum dos três — quem limita são os tetos 30/15/8.
   > O filtro por canal existe exatamente para separar os dois ritmos; use-o em vez de acelerar o tick global.
3. **Janela tem 2 regimes.** Step de e-mail usa a janela da CAMPANHA (`ob_in_window`). Step de LinkedIn usa
   a janela do MERCADO do sender (`ob_li_in_window` → `li_market_config`; só `us` e `br` existem). Fora da
   janela = no-op reagendado (esperado, não é bug).
   ⚠️ **Existem contas `br`, mas quase todas inativas** (registro datado em `conexoes/README.md`, CX-76: na manhã de
   16/10, ativas 9 `us` e 1 `br`; à tarde, 8 `us` — o número muda, **conte na hora**). As janelas de hoje, em `li_market_config`: **`us` = seg–sex, 9h–19h
   de `America/New_York`**; **`br` = seg–sex, 9h–18h de `America/Sao_Paulo`**. Uma campanha **BR** que use
   LinkedIn numa conta `us` envia no **horário US** (a copy sai em PT-BR via `content.language`); para horário
   BR, o sender tem de ser uma conta `market='br'` ativa. A skill de criar avisa o usuário disso na Fase 0.
   Conferir na hora: `select market, active, count(*) from li_senders group by 1,2;` e
   `select market, business_tz, hour_start, hour_end, days_mon_fri from li_market_config where market in ('us','br');`.
   ⚠️ **Mensagem de LinkedIn só olha a janela do mercado.** O horário da campanha (`ob_campaigns.start_hour`/
   `end_hour`/`timezone`) não é conferido no ramo de mensagem do `ob_tick`; ele governa o passo **`wait`**
   (onde a espera termina). Por isso a campanha de conexões grava a janela do mercado da conta na campanha.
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
   throttled). A verdade de envio LinkedIn: **convite** em `li_outbox.connection_sent_at`; **mensagem/InMail** em
   `li_outbox_steps.sent_at` (`status='sent'`) — o `unipile-push` só escreve `connection_sent_at` na ação `invite`.
6. **Copy de lead sem `people`:** desde `gen-li-copy` v25 e `gen-email-copy`, os dois canais leem `ob_leads`
   direto (campos + `variables`) quando `people_id` é NULL. Template e IA funcionam no caminho CSV.
   ⚠️ **O inverso também é verdade, e morde:** com `people_id` preenchido o `gen-li-copy` lê `people`+`targets`
   e **não olha `ob_leads.variables`**. Token que vem de `variables` (um `{gancho}`, um `{copy_t1}`) renderiza
   **string vazia** — e a mensagem sai vazia, sem erro. `li_outbox.person_id` é copiado de `ob_leads.people_id`
   pelo próprio `ob_tick`, então basta enriquecer o lote no Apollo para quebrar a copy de template.
   ⚠️ **E o corte é SILENCIOSO:** `bodyText = String(bodyText).slice(0, limit)` roda nos **dois** modos, com
   `limit = prompt_configs.msg_char_limit` (**NOT NULL, default 500**). Texto maior que o limite sai cortado no
   meio da frase, sem erro, sem log e sem aparecer em lugar nenhum. Ver **Copy pré-aprovada** abaixo.
7. **A chave dos passos de engajamento só liga em campanha PAUSADA e SEM NINGUÉM CARREGADO.** O banco recusa
   (erro `22023`) ligar `li_engagement_steps` em campanha que não está `paused`, em campanha que já tem gente
   carregada, ou com algum passo de comentário **que já exista** sem `content.language`. Por isso a ordem é
   **criar pausada → montar a sequência com o idioma → ligar a chave → só então carregar os leads**
   (`sql-receitas.md §3b`). Carregar antes obriga a começar uma campanha nova: os passos novos entram **só em
   campanhas novas** (RF-19).
   ⚠️ **As três condições são conferidas NO INSTANTE do `update` — não é uma trava de ordem.** Ligar a chave
   numa campanha ainda **sem sequência** passa, e um passo de comentário criado **depois** nunca volta a passar
   pelo trigger: ele seria pulado para sempre (`li_engage:sem_idioma`) e sumiria do resumo. A segunda camada é
   conferir `resumo_ativacao.comentarios_sem_idioma = 0` antes de ativar — as duas são previstas pelo RF-38, e
   nenhuma sozinha basta.
8. **Desligar a chave numa campanha no ar NÃO é parar — é PULAR.** Com a chave desligada o motor pula cada passo
   de engajamento e **avança a matrícula** para o próximo toque, sem refazer o que foi pulado. Para parar de
   verdade: pausar a campanha, ou zerar o teto daquela ação na conta (`daily_comment_cap = 0`), que é a alavanca
   manual e não expira.
9. **Os tetos são por CONTA e por DIA, globais entre campanhas, e separados de tudo que já existia:** visita
   **30**, curtida **15**, comentário **8** (`li_senders.daily_visit_cap` / `daily_step_like_cap` /
   `daily_comment_cap`). Nenhum deles gasta convite, mensagem ou a cota de reação da rotina de engajamento.
   No teto o passo **espera** e **nunca troca de conta**.
   ⚠️ **O LinkedIn soma as curtidas da conta**, as da rotina e as da campanha: 80 + 15 = **95/dia**, logo abaixo
   do limite prático de ~100 registrado no v1. Subir qualquer um dos dois consome essa margem.
10. **O comentário é IRREVERSÍVEL.** A API v1 da Unipile, nesta instância, não apaga nem edita comentário. Só a
   pessoa dona da conta que comentou consegue remover, à mão, pelo LinkedIn. A lista do que foi publicado
   (publicação, texto exato, conta e data) é a **lista de remoção manual** e sai no status
   (`ob_li_engagement_status` → `comentarios_publicados`). **LGPD:** a remoção manual acontece **antes** de
   apagar o cadastro do lead — depois disso o registro some e o comentário continua público.
   ⚠️ **Uma linha `done` não significa que aquela campanha publicou** (contrato #180, achado pela piloto).
   Quando a pré-conferência do RF-27 encontra um comentário que **a conta já tinha feito naquele post**, a
   linha nasce `done` apontando para o comentário existente, com **`payload.achado_por`**, e **nada é
   publicado**; se o texto diferir, `comment_text` passa a ser **o que está de fato no ar**. Desde 25/09 cada
   item da lista traz **`origem`** (`campanha` | `ja_estava_no_ar`) — use-a, e nunca conte essas linhas como
   comentário desta campanha. Elas **ficam** na lista de remoção (para apagar à mão os dois contam), mas
   **não** entram na taxa de resposta e **não** ganham acompanhamento de 14 dias.
   ⛔ O discriminador é `payload.achado_por`. A linha **não** tem `payload.posted` — esse campo existe só no
   corpo da resposta HTTP da edge. Nessas linhas `comment_language` ainda descreve o idioma do **passo**,
   enquanto `comment_text` é o texto que está no ar: os dois podem estar em línguas diferentes.
11. **Passo que não pode acontecer é PULADO com o motivo, e a cadência segue** — sem post elegível, perfil não
   encontrado, lead que pediu para parar, passo de comentário sem idioma. Não é erro, e convite e mensagem
   daquele lead seguem normalmente.
12. **O idioma do comentário vem do passo, nunca do post nem do mercado da conta.** Diferente da mensagem de
   LinkedIn, **não há fallback**: sem `content.language` o comentário não sai (`li_engage:sem_idioma`). O post
   pode estar em outra língua — o comentário sai no idioma da campanha assim mesmo.
13. **Supressão de e-mail pode ser por DOMÍNIO inteiro, e quem faz isso é a higiene de 10 min** (desde 06/11, cron
   `ob_email_higiene`, `motor/alertas_04_higiene_email.sql`). `ob_is_suppressed(email,'email')` é verdadeiro se o
   endereço **ou o domínio** está em `ob_suppression`. No envio, o `ob_tick` **pula** o passo de e-mail com
   `no_email_or_suppressed` (`ob_skip_step`) e a cadência segue (LinkedIn não muda); a matrícula não é parada.
   - O domínio inteiro só sai quando o bounce de domínio morto (`invalido_dominio`) veio **também pela us-east-1**
     (caixa `nearsmarter.com`). Bounce só pela sa-east-1 (caixas `lubysoftware.*`/`luby.*`) suprime **só o
     endereço**: muitos domínios dos EUA não respondem a DNS vindo de São Paulo.
   - Nunca suprime inteiro: provedor público, domínio da Luby e os domínios "revisado à mão" (`ob_dominios_publicos`);
     nem domínio que recebeu e-mail nos 30 dias antes do bounce ou depois dele. Nesse último caso (exceção
     `entrega_recente`), **desde 09/11 (tarefa 9.0, decisão K4) o endereço só é suprimido no 2º envio com bounce de
     domínio morto dele em 30 dias** (`ob_email_endereco_limites()`, `ob_email_endereco_decisao`): um bounce isolado
     não tira mais o endereço de todas as campanhas. Nas outras exceções o endereço segue suprimido no 1º. Quem está
     aguardando o 2º bounce **não fica gravado em lugar nenhum** (nem no cron, nem no cursor): para saber, a consulta
     *quem aguarda o 2º bounce* do runbook de alertas (seção da higiene), que recalcula pelo `email_events`, por domínio.
   - Linhas da higiene têm `ob_suppression.origem` (`dominio_morto` / `dominio_morto_endereco`) e `detalhe` sem
     endereço. Desfazer = `ob_desfazer_supressao_dominio('dominio.com')`: só remove o que a higiene gravou e põe o
     domínio em "revisado", para não voltar no próximo bounce.
   - ⚠️ **Não existe mais trava automática por bounce** (as `ob_bounce_guard_*` foram desligadas em 06/11):
     bounce alto **avisa** no canal (fonte `email` do `ob_engine_alert`), nunca pausa campanha. Reclamação de spam
     vira um aviso 🔴 único por evento (`ob_alert_log`, `spam_complaint:<event_id>`, `source='ob_email_higiene'`).
   - ⚠️ A higiene lê os bounces e as reclamações do `email_events`, que é alimentado por um **cliente externo** (o
     sistema da Karime, não o `resend-webhook` do motor). Se ele parar, domínio morto novo deixa de ser suprimido e
     reclamação deixa de avisar; o mesmo vale para os avisos de bounce. Desde 09/11 (tarefa 8.0) isso **avisa**: a chave
     `email_events_parado` (🟡 "Eventos de e-mail pararam de chegar aos avisos de bounce") abre quando 3 ou mais eventos
     que o nosso webhook do Resend recebeu nas últimas 24 h ficam mais de 30 min sem o par no `email_events` (a mesma
     chave do evento; regra de 09/11, tarefa 8.0b), em qualquer dia e hora, e fecha 🟢 quando os pares que faltavam
     voltam a ser gravados. O nosso webhook atrasado não abre o aviso. Os números moram em
     `ob_email_events_parado_limites()`. Para a skill:
     com esse aviso aberto, o **relatório de status da campanha continua certo** — ele lê os envios e os bounces que o
     próprio motor grava (`email_outbox`, `ob_enrollments`, pelo nosso webhook), não esse sistema. O que fica cego são
     os **avisos** de bounce no canal, a supressão automática de domínio morto e o aviso de reclamação de spam.
   - ⚠️ **O contrário também avisa desde 11/11 (tarefa 10.0): o NOSSO webhook do Resend parado.** A chave
     `resend_webhook_parado` (🟡 "O nosso webhook do Resend parou de registrar os eventos de e-mail") abre quando 3 ou
     mais eventos que o sistema externo gravou no `email_events` nas últimas 24 h ficam mais de 30 min sem chegar ao
     nosso webhook (mesma chave; os do warm-up não contam), **ou** quando 3 ou mais e-mails que o motor enviou na
     mesma janela estão sem nenhum evento nosso — isso pega também os dois canos mortos ao mesmo tempo —, **ou**
     (desde 12/11, tarefa 11.0) quando 3 ou mais eventos de entrega, bounce ou reclamação que o nosso webhook registrou
     não chegaram ao e-mail do motor (`email_outbox`) depois de 30 min; só com esse lado, o título é "O nosso webhook do
     Resend registrou eventos de e-mail sem aplicá-los às campanhas" (na reprodução, 10 vezes em ago/set e 0 desde
     01/10 — mas a causa daquela época, o evento chegando antes de o motor registrar o envio, ainda acontece com ~1 s de
     folga: 18 `email.sent` adiantados desde 01/10; desde 12/11 19:03, tarefa 12.0, o webhook espera até 5 s pelo
     e-mail do motor antes de desistir, o que cobre tudo o que se viu desde setembro; desde 12/11 19:56, quem reclama de
     um e-mail do motor fica suprimido e descadastrado mesmo se a matrícula já tinha terminado). Fecha 🟢 só quando **tudo** o que faltou chegou;
     com parte de volta fecha ⚪ dizendo "N de M chegaram" — ⚪ quer dizer que o resto se perdeu de vez. Números em
     `ob_resend_webhook_parado_limites()`. (Na reprodução abriu em 24/07 — quando o registro ainda vinha do worker do
     n8n — e em 14/08.) Para a skill: **com esse aviso aberto, o relatório de status da campanha pode estar
     DESATUALIZADO** (se o webhook parou por inteiro, entregas, aberturas, cliques e bounces param de entrar no
     `email_outbox`; se só o registro do evento falhou, o relatório segue certo), e quem der bounce definitivo ou
     reclamar pode receber o próximo toque. Diga isso ao usuário antes de ler números da campanha; os envios em si
     continuam saindo.
14. **Os avisos de saúde do motor saem num canal só e nenhum deles mexe em campanha** (estado final de 06/11/2026,
   `motor/tasks/prd-alertas-acionaveis/`; runbook `fase2/ALERTAS-MOTOR-RUNBOOK.md`). A cada 15 min (cron 38):
   - **bounce da conta Resend inteira** em 7 dias: 🟡 acima de 3%, 🔴 acima de 3,5% (o Resend pode pausar a conta a
     partir de 4%); **bounce por campanha** em 7 dias, só com 200+ envios: endereço inválido 🟡 2% / 🔴 3%, bloqueio
     do destinatário 🟡 1% / 🔴 2%. Abrem uma vez, avisam de novo só se piorarem e fecham sozinhos;
   - **campanha sem envio** só conta as horas da janela da própria campanha (no fuso dela; no LinkedIn, a janela do
     mercado da conta) nos dias em que o motor envia (segunda a sexta UTC), e só com envio pendente de verdade; **respostas de e-mail pararam de chegar** (24 h sem resposta com 400+
     envios nas 48 h anteriores, dia útil);
   - todo fechamento diz o motivo: 🟢 **Resolvido** só com prova (um envio **do tipo que estava parado**, uma resposta,
     a taxa abaixo do limite);
     ⚪ **Encerrado** quando o alerta perdeu o objeto (campanha pausada, cadência terminou, prazo venceu);
   - resumo diário nos dias úteis às 9h05 de Brasília com o que está aberto há mais de 3 dias.
   Para a skill: **nunca diga à usuária que o motor pausou uma campanha por bounce** — desde 06/11 ele só avisa;
   pausar é decisão dela. E-mail de lead nunca aparece nesses avisos (nome de campanha e caixa de envio, sim).
15. **Por que um lead saiu da cadência do LinkedIn: o `error_reason` da matrícula** (o status da campanha mostra o
   valor cru, `SELECT status, error_reason, count(*)` — traduza sempre, nunca imprima o nome técnico):
   | `status` / `error_reason` | o que dizer |
   |---|---|
   | `error` / `li_lookup_422_profile_unreachable` · `li_invite_…` · `li_message_…` · `li_inmail_…` (`_422_profile_unreachable`) | "o LinkedIn não deixa essa conta alcançar o perfil dessa pessoa (perfil inexistente ou bloqueado), e o motor parou de tentar" — a palavra do meio diz em que etapa: abrir o perfil, convite, mensagem, InMail |
   | `error` / `li_max_attempts` | "o envio falhou 6 vezes e o motor desistiu desse lead" |
   | `expired` / `invite_not_accepted_30d` | "o convite ficou 30 dias sem aceite e foi retirado" |
   | `paused_sender` / `linkedin_sender_inactive` | "a conta de envio dessa pessoa foi desligada; ela volta sozinha quando a conta religar" |
   O primeiro grupo existe desde o bugfix #189 da edge `unipile-push` (em vigor quando ela for publicada; até lá esses
   leads saem como `li_max_attempts`). Não é erro da conta: só aquele lead é encerrado; os outros da mesma conta seguem.
