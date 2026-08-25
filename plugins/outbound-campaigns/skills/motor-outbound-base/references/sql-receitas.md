# Receitas SQL — por fase

Tudo via `execute_sql` no projeto `pbvjsixlqnuzcnqahbxu`. Troque os `<...>`. Rode leituras/dry-runs à vontade;
para inserts, confirme com o usuário antes. **A campanha vive `paused` até a Fase 7.**

---

## §0 — Pré-flight: inventário

```sql
-- Caixas de e-mail ativas, AGRUPADAS POR PESSOA + DOMÍNIO.
-- ⚠️ Agrupar só por pessoa ESCONDE a informação mais importante: a MESMA pessoa costuma ter caixas
-- em domínios diferentes (ex.: Wagner em lubysoftware.com E em nearsmarter.com) — que são MARCAS
-- diferentes para quem recebe. O usuário precisa escolher a identidade, não só o nome.
-- 📥 `le_respostas` = a resposta À sequência é detectada (stop-on-reply). Há DOIS caminhos e basta UM:
--    (1) WEBHOOK (email-inbound) se o domínio tem Receiving → ob_inbound_domains.webhook_enabled (o normal hoje);
--    (2) POLLER (email-reply-check) de fallback, se a caixa está ativa e fora de quarentena → ob_reply_mailboxes.
SELECT es.owner,
       split_part(es.from_email,'@',2)              AS dominio,
       count(*)                                     AS caixas,
       min(es.daily_limit)                          AS limite_dia_cada,
       count(*) * min(es.daily_limit)               AS capacidade_dia,
       bool_and(
         coalesce(idom.webhook_enabled,false)                                                               -- webhook cobre o domínio
         OR (coalesce(rm.active,false) AND coalesce(rm.quarantined_until,'-infinity'::timestamptz) < now())  -- poller lê a caixa
       )                                            AS le_respostas,
       string_agg(es.from_email, ', ' ORDER BY es.from_email) AS enderecos
FROM public.email_senders es
LEFT JOIN public.ob_reply_mailboxes rm   ON rm.email    = es.from_email
LEFT JOIN public.ob_inbound_domains  idom ON idom.domain = split_part(es.from_email,'@',2)
WHERE es.status='active'
GROUP BY es.owner, split_part(es.from_email,'@',2)
ORDER BY es.owner, dominio;

-- Capacidade total disponível
SELECT count(*) AS caixas_ativas, coalesce(sum(daily_limit),0) AS envio_dia_total
FROM email_senders WHERE status='active';

-- Contas LinkedIn ativas (todas hoje são market='us' e dividem budget com a Talent Pool)
SELECT display_name, unipile_account_id, market, daily_invite_cap, weekly_invite_cap, active
FROM li_senders WHERE active ORDER BY display_name;

-- Mercado LinkedIn tem janela configurada? (sem isto, step LinkedIn nunca entra na janela)
SELECT market, business_tz, hour_start, hour_end, active FROM li_market_config ORDER BY market;
```

---

## §0b — ESCOLHER A CAMPANHA (picker) — use em `adicionar-leads` e `status`

⚠️ **NÃO liste a partir de `ob_campaign_overview`.** Aquela view só mostra campanhas que estão no
**registro de governança**, e campanha criada fora do plugin não está lá — a **Talent Pool US, que está NO AR,
não aparece nela**. Listar por ali faz a skill dizer que uma campanha real "não existe".
A fonte da lista é o **`ob_campaigns`**; o registro entra só como enfeite (LEFT JOIN).

```sql
SELECT c.id, c.name,
       CASE c.status WHEN 'active' THEN 'no ar' WHEN 'paused' THEN 'pausada' ELSE c.status END AS situacao,
       (SELECT count(*) FROM public.ob_enrollments e WHERE e.campaign_id = c.id)                AS pessoas,
       (SELECT string_agg(DISTINCT CASE WHEN s.type LIKE 'linkedin%' THEN 'LinkedIn'
                                        WHEN s.type = 'email'        THEN 'e-mail' END, ' + ')
          FROM public.ob_sequences q JOIN public.ob_steps s ON s.sequence_id = q.id
         WHERE q.campaign_id = c.id)                                                            AS canais,
       r.created_by, c.created_at
FROM public.ob_campaigns c
LEFT JOIN public.ob_campaign_registry r ON r.campaign_id = c.id
WHERE c.status <> 'archived'
ORDER BY (c.status='active') DESC, c.created_at DESC;
```

**Como MOSTRAR (bloco canônico — as duas skills usam o mesmo):**

> Qual campanha?
>
> | Campanha | Situação | Canais | Pessoas |
> |---|---|---|---|
> | Talent Pool US (offer) | 🟢 no ar | LinkedIn | 1.352 |
> | Legacy Modernization - US - Jul/26 | ⏸ pausada | e-mail | 0 |

- **Nunca peça o id** — o usuário escolhe pelo nome.
- Se ele já disse o nome, case por aproximação e **confirme** ("é a *Legacy Modernization - US - Jul/26*?").
- Se não houver nenhuma campanha, diga isso e ofereça criar (`/campanha-nova`).

---

## §1 — Campanha (`paused`)

```sql
INSERT INTO ob_campaigns (name, description, status, timezone, active_days, start_hour, end_hour,
                          stop_on_reply, stop_on_bounce, created_by)
VALUES ('<nome>', '<descricao>', 'paused', '<America/New_York|America/Sao_Paulo>',
        '{1,2,3,4,5}', 9, 18, true, true, '<seu-nome>')
RETURNING id;   -- <CAMPAIGN_ID>
```

---

## §2 — Senders (vincular ao pool da campanha)

```sql
-- E-mail (escolha as caixas)
INSERT INTO ob_campaign_senders (campaign_id, email_sender_id)
SELECT '<CAMPAIGN_ID>', id FROM email_senders
WHERE status='active' AND from_email IN ('<caixa1@dominio>','<caixa2@dominio>');

-- LinkedIn (escolha as contas por unipile_account_id)
INSERT INTO ob_campaign_senders (campaign_id, linkedin_account_id)
VALUES ('<CAMPAIGN_ID>', '<unipile_account_id>');   -- repita por conta
```

---

## §3 — Sequência + steps

```sql
INSERT INTO ob_sequences (campaign_id, name, version) VALUES ('<CAMPAIGN_ID>','Seq A','A')
RETURNING id;   -- <SEQ_ID>

-- Exemplo E-MAIL (preencha os slugs de copy da Fase 4):
INSERT INTO ob_steps (sequence_id, sort_order, type, content) VALUES
 ('<SEQ_ID>', 0, 'email', '{"template_id":"<slug>"}'),
 ('<SEQ_ID>', 1, 'wait',  '{"days":2}'),
 ('<SEQ_ID>', 2, 'email', '{"prompt_id":"<slug-ia>"}'),
 ('<SEQ_ID>', 3, 'end',   '{}');

-- Exemplo LINKEDIN:
INSERT INTO ob_steps (sequence_id, sort_order, type, content) VALUES
 ('<SEQ_ID>', 0, 'linkedin_invite',  '{"note_mode":"none"}'),
 ('<SEQ_ID>', 1, 'linkedin_message', '{"days":1,"prompt_id":"<slug-cordial>","skip_if_first_degree":true,"stop_on_reply":false}'),
 ('<SEQ_ID>', 2, 'linkedin_message', '{"days":2,"prompt_id":"<slug-oferta>"}'),
 ('<SEQ_ID>', 3, 'end',   '{}');
-- Opcional (Fase 4, passo 3c) — ANÁLISE DE PERFIL no toque de IA: adicione "profile_analysis":true
-- e use um prompt que cite {profile_insights}. Ex. do toque de oferta:
--   '{"days":2,"prompt_id":"<slug-oferta>","profile_analysis":true}'
-- (read-only, pós-aceite, 1x por pessoa; ver contrato-motor.md → "Análise de perfil do prospect").

-- Exemplo MULTICANAL (intercalado):
INSERT INTO ob_steps (sequence_id, sort_order, type, content) VALUES
 ('<SEQ_ID>', 0, 'linkedin_invite',  '{"note_mode":"none"}'),
 ('<SEQ_ID>', 1, 'linkedin_message', '{"days":1,"prompt_id":"<slug>","skip_if_first_degree":true}'),
 ('<SEQ_ID>', 2, 'wait',  '{"days":2}'),
 ('<SEQ_ID>', 3, 'email', '{"prompt_id":"<slug-ia>"}'),
 ('<SEQ_ID>', 4, 'end',   '{}');
```
> Se precisar corrigir um step depois: `UPDATE ob_steps SET content='{...}'::jsonb WHERE id='<step_id>';`
> (vale no próximo tick, sem deploy). Aumentar `days` é risco zero.

---

## §4 — Copy

### §4a — Reusar: listar o que existe e está ativo
```sql
-- Prompts IA/template (LinkedIn e e-mail)
SELECT prompt_id, channel, mode, llm_model, active FROM prompt_configs WHERE active ORDER BY channel, prompt_id;
-- Templates Liquid de e-mail
SELECT id, name, subject FROM ob_email_templates ORDER BY id;
```

### §4b — Criar nova (slug imutável: `em|li-<proposito>-<tpl|ai>-v<n>`)

**LinkedIn ou E-mail, modo IA** (personaliza por lead; lê `ob_leads` + `variables`):
```sql
INSERT INTO prompts (id, prompt) VALUES
 ('<slug>', '<intenção da copy. Placeholders: {person}/{lead} (JSON do lead), {company}, {language}, {char_limit}. A função força o formato de saída.>');
INSERT INTO prompt_configs (prompt_id, channel, mode, llm_model, note_char_limit, msg_char_limit, temperature, active)
VALUES ('<slug>', '<linkedin|email>', 'ai', 'openai/gpt-4o-mini', <subject/nota:120>, <corpo:1200>, 0.7, true);
```

**LinkedIn, modo template** (texto fixo com tokens):
```sql
INSERT INTO prompts (id, prompt) VALUES ('<slug>','placeholder (template usa prompt_configs)');
INSERT INTO prompt_configs (prompt_id, channel, mode, template_note, template_message, note_char_limit, msg_char_limit, active)
VALUES ('<slug>','linkedin','template','<nota, se convite>','Oi {firstName}, ... {company} ...', 300, 500, true);
```

**E-mail, modo template** (Liquid):
```sql
INSERT INTO ob_email_templates (id, name, subject, body_html, variables) VALUES
 ('<slug>', '<nome>', 'Assunto {{ company | default: "sua empresa" }}',
  '<p>Oi {{ firstName }}, ...</p>', array['firstName','company','title']);
```
> Tokens disponíveis: `{firstName}`,`{lastName}`,`{company}`,`{title}`,`{email}` + chaves de `variables`.
> No modo IA o texto vai via `{person}`/`{lead}` (JSON). Depois **grave o slug no `content` do step** (§3).

### §4c — Landing page do e-mail (catálogo de captura) — SÓ CANAL E-MAIL

O catálogo das nossas LPs de captura é a tabela `landing_pages` (**não** confunda com `targets` = empresas-prospect,
nem com `contacts_landings` = leads já capturados). Para **SUGERIR** uma LP, o modelo cruza a OFERTA da campanha
com as descrições (que já dizem a oferta de cada página); para **LISTAR TODAS** do mercado, mostre a lista ao usuário.

```sql
-- LPs do mercado da campanha (só e-mail). Traz url + descrição.
SELECT url, description
FROM public.landing_pages
WHERE channel='email' AND market='<us|br>'
ORDER BY description;
```

- **Filtre SEMPRE por `market`** = o mercado da campanha (US → páginas `landing.luby.co`; BR → `landing.luby.com.br`).
  Nunca ofereça LP de outro mercado — link em outro idioma queima o clique.
- A URL escolhida entra na copy do e-mail (ver `copy-guia.md §5`) e no registro da campanha (`§8`, coluna `landing_page_url`).

---

## §6 — Load (dry-run → real). Campanha ainda `paused`.

```sql
-- DRY (não escreve): projeta enrolled/skipped/pool
SELECT ob_load_campaign('<CAMPAIGN_ID>',
  array(SELECT id FROM ob_leads WHERE variables->>'_src'='<rotulo-do-lote>'), true);

-- REAL (cria enrollments; nada dispara pois status=paused):
SELECT ob_load_campaign('<CAMPAIGN_ID>',
  array(SELECT id FROM ob_leads WHERE variables->>'_src'='<rotulo-do-lote>'), false);
```

### Como RELATAR o load (bloco canônico — `criar` e `adicionar-leads` usam o mesmo)

O retorno tem 3 números que importam ao usuário. **Traduza os três; não relate só o `enrolled`:**

| Campo do retorno | Como dizer |
|---|---|
| `enrolled` | "X pessoas entram na campanha" |
| `skipped_pessoa_duplicada` | **"Y já estavam nesta campanha (mesma pessoa em outra planilha) — não entram de novo para ninguém receber duas vezes"** |
| `skipped` − duplicadas | "Z ficaram de fora (descadastro, e-mail inválido ou pediram para não ser contatadas)" |

> ⚠️ **Só mencione a linha das duplicadas quando `skipped_pessoa_duplicada > 0`** — e nesse caso mencione
> SEMPRE. É a prova de que o motor protegeu o usuário de mandar a mesma sequência duas vezes para a mesma
> pessoa; calar isso faz parecer que os leads "sumiram".

Exemplo do que ele deve ouvir:
> "Simulei: **48 pessoas entram**. **2 já estavam na campanha** (vieram repetidas nesta planilha) e por isso não
> entram de novo — assim ninguém recebe a sequência duas vezes. Nenhuma ficou de fora por outro motivo.
> Posso adicionar de verdade?"

---

## §7 — Revisão + Go-live

```sql
-- Funil e enrollments
SELECT * FROM ob_campaign_funnel WHERE campaign_name='<nome>';
SELECT status, count(*) FROM ob_enrollments WHERE campaign_id='<CAMPAIGN_ID>' GROUP BY status;

-- Dry-run do motor: o que ele projeta (sem enviar)
SELECT ob_tick(true, 50, false);

-- Amostra de copy renderizada de verdade:
--  * E-mail: rode o tick real 1x (com a campanha ainda paused NADA sai; o outbox de e-mail só é criado
--    quando active). Para pré-ver copy IA de e-mail, prefira gerar via gen-email-copy num lead de teste.
--  * LinkedIn: a copy é gerada no fluxo; para pré-ver, use um lead de teste (ver o método de validação
--    do gen-li-copy no histórico do projeto). NÃO gere copy contra leads reais fora do fluxo.

-- GO-LIVE (só após confirmação explícita do usuário):
UPDATE ob_campaigns SET status='active' WHERE id='<CAMPAIGN_ID>';

-- Pausa de emergência a qualquer momento:
-- UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';
```
> Depois de `active`, o `ob_tick` global (cron existente) processa sozinho na janela. **Não crie cron de tick
> novo** — vale para qualquer campanha, e é o caso da esmagadora maioria.
> ⚙️ **A ÚNICA exceção: campanha de E-MAIL com volume alto.** O cron global roda a cada 10 min e o ritmo de
> cada remetente também é ~10 min ⇒ períodos iguais dessincronizam e o remetente rende ~metade. Aí sim vale
> um cron dedicado, e **só do canal e-mail** (ver `contrato-motor.md §2`):
> `SELECT cron.schedule('ob_tick_email','*/2 * * * 1-5', $$SELECT public.ob_tick(false,200,false,ARRAY['email'])$$);`
> ⚠️ Não acelere o cron GLOBAL para isso: multiplicaria o ritmo de convites do LinkedIn ao vivo.

---

## §8 — Registro da campanha (governança: `ob_campaign_registry`)

Grave 1 linha **depois do load** (Fase 6), quando já sabe senders, cadência e nº de leads. O `status` NÃO vai
aqui (vem ao vivo do `ob_campaigns` via a view).

```sql
INSERT INTO public.ob_campaign_registry
 (campaign_id, created_by, channels, market, objective,
  senders_snapshot, sequence_summary, lead_batch_label, lead_count, enrichment, landing_page_url, profile_analysis)
VALUES ('<CAMPAIGN_ID>', '<criador>', ARRAY['<email>','<linkedin>'], '<us|br>', '<objetivo em 1 linha>',
  '[{"tipo":"linkedin","nome":"Wagner Lopes","daily":30,"weekly":150}]'::jsonb,        -- snapshot dos senders
  '[{"ordem":0,"tipo":"linkedin_invite"},
    {"ordem":1,"tipo":"linkedin_message","days":1,"modo":"template","slug":"<slug>"},
    {"ordem":2,"tipo":"linkedin_message","days":2,"modo":"ai","slug":"<slug>"}]'::jsonb, -- snapshot da cadência
  '<rotulo-do-lote>', <lead_count>, <false|true>, <'<url-da-lp>'|NULL>, <false|true>);
```
> `landing_page_url` = a landing page anexada ao e-mail (Fase 4c). Se a campanha não usa LP, deixe `NULL`.
> `profile_analysis` = `true` se algum toque de LinkedIn usa a **análise de perfil** (Fase 4, passo 3c); senão `false`.

No **go-live** (Fase 7), marque quando foi ao ar:
```sql
UPDATE public.ob_campaign_registry SET went_live_at=now() WHERE campaign_id='<CAMPAIGN_ID>';
```

Painel (status AO VIVO + snapshot da criação):
```sql
SELECT * FROM public.ob_campaign_overview ORDER BY created_at DESC;
```
