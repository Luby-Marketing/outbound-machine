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

## §3b — Passos de engajamento: visitar, curtir e comentar

⛔ **SIGA ESTA ORDEM.** O banco não confere "ordem": ele confere **três coisas no instante em que a chave é
ligada** — campanha `paused`, **zero matrícula** e `language` em todo passo de comentário **que já existir**.
Duas consequências, e as duas doem:
1. **Carregar os leads antes fecha a porta para sempre.** A chave não volta mais nessa campanha, e a correção é
   montar outra do zero. Esta é a trava de verdade.
2. **Ligar a chave cedo demais não é barrado, e é aí que mora a armadilha:** ligar numa campanha **sem
   sequência** passa, e um passo de comentário criado **depois** nunca é conferido pelo trigger. Ele não
   comentaria nunca (`li_engage:sem_idioma`) e sumiria do resumo. Por isso a conferência do item (c) —
   `resumo_ativacao.comentarios_sem_idioma` **igual a zero** — é obrigatória antes de ativar, toda vez que a
   sequência mudar depois que a chave ligou.

```
§1 criar pausada → §2 remetentes → §3/§3b sequência com os passos e o idioma → §3b (b) LIGAR A CHAVE
  → §6 carregar leads → §3b (c) status e prévia → resumo do RF-42 → "sim" do usuário → §7 ativar
```

### (a) Os passos, na sequência do §3

```sql
INSERT INTO ob_steps (sequence_id, sort_order, type, content) VALUES
 ('<SEQ_ID>', 0, 'linkedin_visit',        '{}'),
 ('<SEQ_ID>', 1, 'wait',                  '{"days":2}'),
 ('<SEQ_ID>', 2, 'linkedin_react_post',   '{"reaction_type":"linkedin_like"}'),
 ('<SEQ_ID>', 3, 'wait',                  '{"days":4}'),
 ('<SEQ_ID>', 4, 'linkedin_comment_post', '{"language":"pt-BR","tone_hint":"<orientação de tom, opcional>"}'),
 ('<SEQ_ID>', 5, 'end',                   '{}');
```
> `language` é **obrigatório em TODO passo de comentário** e é o idioma da campanha (o mesmo que você grava nos
> demais toques). Sem ele a chave nem liga, e em execução o passo seria pulado. `tone_hint` é opcional.
> Reações aceitas: `linkedin_like` (default), `linkedin_celebrate`, `linkedin_support`, `linkedin_love`,
> `linkedin_insightful`, `linkedin_funny`.

### (b) Ligar a chave — **antes** de carregar os leads

```sql
UPDATE ob_campaigns SET li_engagement_steps = true WHERE id = '<CAMPAIGN_ID>';
```
As três recusas do banco (todas `22023`), e o que dizer ao usuário:

| Recusa do banco | O que aconteceu | O que fazer |
|---|---|---|
| `so pode ser ligada com a campanha pausada` | a campanha já está no ar | não ligue: os passos novos entram só em campanha nova |
| `so pode ser ligada em campanha sem leads carregados` | as pessoas já entraram | monte uma campanha nova e carregue nela |
| `passo(s) de comentario sem idioma definido` | faltou o idioma em algum passo | grave o idioma nos passos e tente de novo |

### (c) Status e prévia (só leitura; nada é publicado)

```sql
SELECT ob_li_engagement_status('<CAMPAIGN_ID>');
```
Devolve `volume`, `comentarios_publicados` (a lista de remoção manual), `pode_ter_sido_publicado`,
`pulados_por_motivo`, `descartes_por_familia`, `falhas_por_motivo`, `respostas`, `cotas`, `metricas` e
`resumo_ativacao`. O segundo argumento (opcional) filtra por lead.

⛔ **Duas leituras obrigatórias antes de ativar**, as duas em `resumo_ativacao`:
- **`comentarios_sem_idioma` = 0.** Diferente de zero, aquele passo nunca comenta — e o trigger não pega isso
  quando o passo nasceu depois da chave (limite conhecido, item 2 acima).
- **`chave_ligada` = true** e **`campanha_pausada` = true.** Chave desligada = os passos são **pulados** com a
  matrícula avançando; campanha já ativa = não havia por que passar por aqui.

E o teto de cada perfil sai de `cotas[]` (`visita.teto`, `curtida.teto`, `comentario.teto`): é **da conta**,
vale para **todas as campanhas** dela e pode ter sido baixado. Nunca repita os padrões de cor.

**Exemplos reais de comentário** para o resumo do RF-42 — escreve nada e publica nada:

```bash
# o segredo sai do Vault (via MCP):
#   select decrypted_secret from vault.decrypted_secrets where name='LI_PUSH_SECRET' limit 1;
curl -s -X POST https://pbvjsixlqnuzcnqahbxu.supabase.co/functions/v1/ob-li-engage \
  -H "x-li-secret: $SECRET" -H 'Content-Type: application/json' \
  -d '{"action":"preview","campaign_id":"<CAMPAIGN_ID>","limit":3}'
```
- `limit` vai de **1 a 3**; a prévia tenta no máximo **10 pessoas**, varrendo até 100 matrículas.
- Volta com `exemplos[]` (`lead_nome`, `empresa`, `conta_nome`, `post_url`, `publicado_em`, `idioma`,
  `comentario`), `completo`, `motivo_parada`, `leads_tentados`, `ignorados[]` e `contas_sem_leitura[]`.
- `motivo_parada` explica por que veio menos exemplo do que o pedido. São **oito**, e todos têm tradução:
  `limite_atingido` (veio tudo), `orcamento_de_tempo` (a prévia tem ~2 min; peça de novo),
  `balde_de_leitura_vazio` (a conta está lendo para os convites no ar; tente mais tarde),
  `barreira_indisponivel` (a IA que lê o post não respondeu agora — **nada foi decidido nem gravado**; tente de
  novo), `maximo_de_leads_tentados`, `leads_esgotados`, `matriculas_varridas` (a varredura de 100 matrículas
  acabou antes das pessoas), `erro_de_configuracao` (`ok:false`, HTTP 502 — é problema nosso, não do lead).
- `ignorados[]` diz, **por pessoa**, por que ela nem foi tentada (sem LinkedIn, pediu para parar, conta
  inativa, sem leitura disponível…). Some-os na fala em vez de listar um a um.
- Recusas: **401** segredo errado · **404** campanha inexistente · **409** campanha sem passo de comentário ou
  com passo sem idioma (`step_ids` diz quais).

### (d) Parada de emergência

```sql
-- para a campanha inteira (o gesto normal)
UPDATE ob_campaigns SET status='paused' WHERE id='<CAMPAIGN_ID>';
-- para só os comentários daquela conta, em TODAS as campanhas (não expira)
UPDATE li_senders SET daily_comment_cap = 0 WHERE unipile_account_id = '<unipile_account_id>';
```
⛔ **Não desligue a chave de uma campanha no ar** para parar: isso **pula** os passos e avança a matrícula.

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
VALUES ('<slug>','linkedin','template','<nota, se convite>','Oi {firstName}, ... {company} ...', 300, <SEMPRE EXPLÍCITO>, true);
```
> ⚠️ **Nunca omita `msg_char_limit`.** O default é **500** e o gerador corta nele **em silêncio** — sem erro,
> sem log, sem aparecer em lugar nenhum. Calcule do conteúdo real: **maior texto renderizado + ~10% de folga**.
> O LinkedIn aceita ~8.000 caracteres numa mensagem para conexão de 1º grau, então esse limite é nosso, não
> da plataforma. Lembre que o token encolhe ou cresce na substituição: template de 464 caracteres com
> `{company}` pode passar de 500 num nome de empresa longo.

**LinkedIn, copy PRÉ-APROVADA por pessoa** — texto revisado por humano antes do envio, um por lead
(contrato completo em `contrato-motor.md` › "Copy pré-aprovada"). **Três linhas por toque**, a chave só com
`[A-Za-z0-9_]` (hífen ou acento sai **literal** para o prospect) e com nome próprio da campanha (NUNCA `gancho`
genérico: `ob_leads.variables` é pool compartilhado e a próxima campanha sobrescreve):
```sql
INSERT INTO prompts (id, prompt) VALUES ('<chave>','copy fixa: o texto vem de ob_leads.variables');
INSERT INTO prompt_configs (prompt_id, channel, mode, template_message, msg_char_limit, active)
VALUES ('<chave>','linkedin','template','{<chave>}', <ceil(maior_texto × 1,1)>, true);
-- e no toque (§3): content = {"prompt_id":"<chave>","language":"<pt-BR|en-US>", ...}
UPDATE ob_leads SET variables = variables || jsonb_build_object('<chave>','<texto exato aprovado>')
 WHERE id='<lead_id>';
```
> As condições, todas silenciosas quando quebradas: `msg_char_limit` ≥ o maior texto do lote; **todo lead com
> `people_id IS NULL`** (com `people_id` o gerador lê `people`/`targets` e **não** olha `variables` ⇒ mensagem
> **vazia**); **`content.prompt_id` no toque** (sem ele o gerador usa um prompt de IA e **reescreve** o texto);
> chave sem hífen. Confira com `select ob_copy_fixa_status('<CAMPAIGN_ID>');` — **três números**:
> `passos_template` = toques de texto fixo, `bloqueia = 0` e `tokens` não vazio em cada passo. Nunca rode
> `ob-enrich-leads` num lote de copy pré-aprovada: ele preenche `people_id`.
> **Para campanha a partir das conexões de 1º grau, não monte isto à mão:** a skill `campanha-conexoes` faz
> tudo por RPC (§9).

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

-- ⛔ Campanha com QUALQUER toque de LinkedIn em modo template: confira a copy DEPOIS de carregar e ANTES de
--    ativar. TRÊS números: passos_template = toques de template, bloqueia = 0 e tokens não vazio em cada
--    passo. bloqueia = 0 sozinho não prova nada (sem content.prompt_id o passo nem é visto; chave com hífen
--    não vira token). Pega mensagem vazia (lead com people_id), cortada (maior_texto acima do msg_char_limit),
--    reescrita pela IA (sem prompt_id) e com a chave literal (hífen) — todas silenciosas no gen-li-copy. Hoje
--    isto é conferência, não trava: o gatilho existe escrito em v2/implementacoes/conexoes/002, e NÃO está
--    instalado.
SELECT ob_copy_fixa_status('<CAMPAIGN_ID>');

-- GO-LIVE (só após confirmação explícita do usuário):
-- ⛔ Campanha com visitar/curtir/comentar: o "sim" só vale DEPOIS do resumo do RF-42 (§3b (c) + a Fase 7b da
--    skill de criar). Ativar sem ele é publicar ato irreversível sem consentimento informado.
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

---

## §9 — Campanha a partir das conexões de 1º grau (skill `campanha-conexoes`)

A rodada que cruza a rede de um perfil com uma oferta **não usa as fases §1–§8 à mão**: ela é feita por RPCs e
edges próprias (`ob_cx_*`, `ob-cx-*`), que criam a campanha pausada com a copy pré-aprovada, a carga, a
supressão herdada e as três conferências **dentro do banco**, e ativam por `ob_cx_activate`. As receitas
dela moram com a skill (`references/receitas-conexoes.md` da `campanha-conexoes`). Daqui, só o que vale para
qualquer campanha:

```sql
-- o resumo da rodada (só leitura): conta, oferta, pessoas, idioma, cadência, janela, teto, quando acaba,
-- quem ficou de fora e por quê, quem está em outra campanha, a reconferência e a conferência da copy fixa
SELECT ob_cx_status('<ROUND_ID>');
-- a campanha de uma rodada
SELECT campaign_id FROM ob_cx_rounds WHERE id = '<ROUND_ID>';
```
> Depois de no ar, a campanha é uma campanha `ob_*` como outra qualquer: aparece no `/campanha-status` e para
> com o mesmo `UPDATE ob_campaigns SET status='paused'` do §7. Pausar segura **só o que não saiu**; mensagem
> enviada no LinkedIn **não volta**.
> ⛔ **Mas ela NÃO volta pelo `UPDATE … 'active'` do §7.** Voltar é a skill `campanha-conexoes`: o resumo inteiro e
> `ob_cx_activate`, que reconfere os três números, o texto de cada pessoa e quem pediu para parar no meio-tempo.
