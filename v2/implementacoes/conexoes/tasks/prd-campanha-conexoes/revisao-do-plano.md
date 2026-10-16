# Revisão crítica do plano — `prd-campanha-conexoes`

> Revisor: Claude (sessão de review), **2026-10-14**. Alvo: `prd.md` (RF-01…RF-34), `techspec.md`,
> `tasks.md` + `01_task.md`…`09_task.md`.
> Tudo que afirmo sobre o banco foi conferido **ao vivo** em `pbvjsixlqnuzcnqahbxu` por `execute_sql`
> **somente leitura** (nenhum INSERT/UPDATE/DELETE/DDL, nenhuma migration, nenhum deploy). Onde não
> consegui provar, está escrito "não conferi".
> Nada neste repositório foi alterado além deste arquivo.

---

## 1. Veredito em 5 linhas

O desenho está certo no essencial — pipeline de preparação em `ob_cx_*` que termina entregando uma campanha
LinkedIn comum ao motor — e a prova de premissa do RF-33 blindou a parte caríssima de errar (listar e
enriquecer). **Mas o plano, como está escrito, não entrega o resultado prometido:** a chave de copy
(`'cx-' || …`) **não é substituída** pelo `gen-li-copy` (o regex é `\{(\w+)\}`, e `-` não é `\w`), e a
guarda `ob_copy_fixa_status` devolve `bloqueia = 0` nesse caso — ou seja, sairia para o prospect o texto
literal `{cx-3f2a9b1c_t1}`, com a conferência dizendo "confere" (achado **C1**, provado no banco).
Somando: o plano nunca menciona `ob_steps.content.prompt_id`, que é o que liga o passo ao modo `template`
(sem ele a copy volta a ser escrita por IA e a guarda diz "nada a conferir" — **C2**); o lead novo nasce
sem o histórico de supressão da pessoa, e a última rede do motor contra "quem pediu para não ser
contatado" está vazia (**C3**); e a prova byte a byte da 9.3 é **impossível** como está escrita, porque
`ob_tick` em `dry_run` nunca cria `li_outbox` (**C4**).
Os quatro são corrigíveis antes da 1.0 e nenhum exige mexer em função viva. O que mais ameaça o projeto
não é a Apify nem a Unipile: é o caminho da copy fixa, que é o único trecho onde "funcionou" e "saiu certo"
não são a mesma coisa.

---

## 2. Achados

Ordem: gravidade (`C` crítico · `M` médio · `m` menor). Cada um: onde, o que está errado, **como provei**,
e o ajuste.

---

### C1 — A chave de copy com hífen não é substituída, e a guarda não vê isso

**Onde:** `techspec.md:106-110` · `01_task.md:42-43` · `07_task.md:36-39`
(`copy_slug_prefix = 'cx-' || left(round_id::text, 8)`, token `{<prefix>_t<n>}`).

**O que está errado:** o `gen-li-copy` v38 substitui variáveis com

```ts
const fill = (t: string | null) => (t ?? "").replace(/\{(\w+)\}/g, (_m, k) => vars[k] ?? "");
```

`\w` é `[A-Za-z0-9_]`. O token do plano é `{cx-3f2a9b1c_t1}` — tem **hífen**, logo **não casa**, logo
`bodyText` fica com o token literal, passa pelo `slice(0, limit)` e é gravado em
`li_outbox_steps.body_text`. A pessoa recebe `{cx-3f2a9b1c_t1}`.

Pior: `ob_copy_fixa_status` (migração `conexoes/001`, no banco) **espelha o mesmo regex** —
`v_copy_fixa := template_message ~ '^\s*\{\w+\}\s*$'` (linha 97) e
`regexp_matches(template_message, '\{(\w+)\}', 'g')` (linha 100). Com hífen: `copy_fixa = false`,
`tokens = []`, nenhum token "vazio", `length('{cx-…_t1}') < msg_char_limit` ⇒ **`bloqueia = 0`** e resumo
*"Copy fixa confere: todo mundo em voo recebe o texto inteiro"*. A conferência que o plano eleva a camada
real (decisão 7 da spec, 8.0) **passa**.

**Como provei** (no banco vivo, leitura):

```sql
select ('{cx-3f2a9b1c_t1}' ~ '\{(\w+)\}')       as regex_do_gerador_acha,      -- false
       ('{cx-3f2a9b1c_t1}' ~ '^\s*\{\w+\}\s*$') as guarda_ve_como_copy_fixa,   -- false
       ('{cx_3f2a9b1c_t1}' ~ '\{(\w+)\}')       as com_underscore_acha;        -- true
```

Mais o corpo publicado do `gen-li-copy` (v38, `get_edge_function`) e o corpo de
`ob_copy_fixa_status` em `pg_proc` (md5 `6dd89c83f7c7e73a58886f6a344df667`).

**Ajuste:** `copy_slug_prefix = 'cx' || left(round_id::text, 8)` ou `'cx_' || left(…, 8)` — os 8 primeiros
caracteres de um uuid são hexadecimais, sem hífen, então o token fica `\w`-puro. **E** acrescentar duas
asserções que travam o literal: (a) `template_message ~ '^\{\w+\}$'` na suíte da 7.0; (b)
`ob_cx_build_campaign` recusa gravar `prompt_configs` cujo `template_message` não case esse regex — é a
única trava que não depende de ninguém lembrar.

---

### C2 — O plano nunca menciona `ob_steps.content.prompt_id`; sem ele a copy volta a ser de IA e a guarda diz "nada a conferir"

**Onde:** `techspec.md:106-110` · `07_task.md:30-32` e `07_task.md:59-60` (subtarefa 7.2) — todos falam de
`prompt_configs(... mode='template', template_message=…)`, nenhum diz **como o passo encontra essa config**.

**O que está errado:** quem escolhe a config é o `ob_tick`, a partir de `ob_steps.content->>'prompt_id'`:

```
588:  NULLIF(r_step.content->>'prompt_id',''), COALESCE(r_step.content->>'language', v_li_lang),   -- insert do li_outbox
779:  VALUES(r_lo.id, v_li_step_no, v_li_action, NULLIF(r_step.content->>'prompt_id',''), 'pending') -- li_outbox_steps
```

e o `gen-li-copy` resolve `const version = stepPv ?? campPv ?? row.prompt_version ?? "li-offer-ai-v1"`.
Sem `content.prompt_id`, `version` cai em **`li-offer-ai-v1`**, que em `prompt_configs` é
`mode='ai'` — e o gerador **não filtra `active`** (essa config está `active=false` e seria usada mesmo
assim). Resultado: o texto aprovado pela dona fica em `variables`, sem ninguém ler, e o modelo escreve
outra coisa. RF-21 morto em silêncio.

E a guarda não acusa: `ob_copy_fixa_status` só enxerga passos por
`join prompt_configs pc on pc.prompt_id = s.content->>'prompt_id'`. Sem a chave, **nenhum passo entra no
laço** ⇒ `passos_template = 0`, `bloqueia = 0`, resumo *"Nenhum passo de LinkedIn em modo template: nada a
conferir."* A skill (8.0) manda conferir só `bloqueia = 0` (`08_task.md:38`), então ela **oferece ativar**.

**Como provei:** `prosrc` do `ob_tick` (linhas 588 e 779), corpo publicado do `gen-li-copy`, corpo de
`ob_copy_fixa_status` (linhas 80-94), e o precedente que a própria spec cita como validado — a campanha do
Alon, cujo passo é exatamente:

```json
{"days": 0, "language": "en-US", "prompt_id": "li-webinar-legacy-alon-gancho-tpl-v1"}
```

(`select s.content from ob_steps s join ob_sequences q … where c.name ilike '%Webinar Legacy%'`).

**Ajuste:** escrever em `07_task.md` que cada toque grava `content = {prompt_id, language, days}` e que a
linha em **`prompts`** (id = `prompt_id`) também é obrigatória — o `gen-li-copy` devolve **404** se
`prompts` não tiver o id, mesmo em modo `template`, onde o corpo do prompt nunca é usado. E trocar o
critério da skill/8.0 de `bloqueia = 0` para **três** números: `passos_template = <nº de toques de
mensagem>`, `copy_fixa = true` em cada passo e `bloqueia = 0`. Hoje dois cenários distintos de desastre
devolvem `bloqueia = 0`.

---

### C3 — Lead novo nasce sem o histórico de supressão da pessoa, e a rede de segurança do motor está vazia

**Onde:** `07_task.md:33-35` ("Lead próprio, `people_id` nulo") · `techspec.md:248-254`.

**O que está errado:** criar lead próprio é a decisão certa para o `people_id` (C2 do risco da spec), mas
tem um efeito que o plano não registra: **as marcas de supressão moram na linha de `ob_leads`**
(`do_not_contact`, `unsubscribed`, `hard_bounced`). Um lead novo nasce com as três em `false`, mesmo que a
mesma pessoa tenha pedido para não ser contatada numa campanha anterior. As duas redes que o motor tem
depois do corte deixam de pegar:

- `ob_load_campaign` só olha a linha nova: `IF EXISTS (… WHERE id=v_lead_id AND (do_not_contact OR
  hard_bounced OR unsubscribed))`, e o dedup por pessoa é **dentro da mesma campanha**;
- o `ob_tick` tem uma trava por **valor**, independente de lead — `ob_is_suppressed(v_li_url,
  'linkedin_url')` (linha 566) — mas `ob_suppression` **não tem nenhuma linha de tipo `linkedin_url`**:
  são 509 linhas, **todas** `type='email'` (`bounce` 482, `unsubscribe` 23, `manual` 2, `complaint` 2).

Logo a meta "0 mensagens para quem pediu para não ser contatado" (`prd.md:37`) passa a depender
**exclusivamente** do casamento por URL da 4.0, sem segunda camada. E `ob_leads` não tem gatilho nenhum
(`pg_trigger` em `ob_leads` = zero linhas) que propague isso.

**Como provei:** `prosrc` de `ob_load_campaign` e de `ob_tick`; `select type, reason, count(*) from
ob_suppression group by 1,2`; `pg_trigger` de `ob_leads`; ausência de unique em `linkedin_url`
(`pg_indexes` de `ob_leads` — só índices não-únicos).

**Ajuste (dois, baratos):** (a) na 7.0, ao criar o lead, **copiar do lead casado** (quando existe)
`do_not_contact`, `unsubscribed`, `hard_bounced` e o `email`, com asserção na suíte de que os três são
iguais; (b) na 4.0/7.0, quando alguém pedir para parar por LinkedIn, gravar
`ob_suppression(type='linkedin_url', value=<url normalizada>)` — isso acende a trava do tick para **todas**
as campanhas e é o que torna o "não me procure mais" durável quando a pessoa não tem e-mail.

---

### C4 — A prova byte a byte da 9.3 não é executável como está escrita

**Onde:** `09_task.md:24-26` e `09_task.md:52-53` · `techspec.md:161-162`
("com `ob_tick` **fora da janela** ou em `dry_run`, fazer nascer o `li_outbox`/`li_outbox_steps`").

**O que está errado:** em `dry_run` o `ob_tick` **nunca cria** `li_outbox` nem chama o gerador:

```
579:  IF r_lo.id IS NULL THEN
580:    IF p_dry_run THEN v_would_send := v_would_send + 1; CONTINUE; END IF;
…
776:  IF COALESCE(v_li_step_status,'') <> 'copy_ready' AND COALESCE(v_li_body,'') = '' THEN
777:    IF p_dry_run THEN v_would_send := v_would_send + 1; CONTINUE; END IF;
```

"Fora da janela" é pior: as duas portas de janela (linha 212, janela da **campanha**; linha 553,
`ob_li_in_window` do **mercado do sender**) dão `CONTINUE` antes disso. E campanha `paused` o tick nem
olha. Ou seja: **não existe `body_text` para comparar** sem um tick real, em janela, com a campanha
`active`. E aí o relógio começa: o tick que gera a copy adia a matrícula 3 minutos, e o **tick seguinte**
envia (linha 787 em diante) se houver `messages_left` e token de ritmo. A "prova antes de qualquer envio"
viraria uma corrida de 3 minutos contra o cron `*/2`.

**Como provei:** `prosrc` do `ob_tick` (linhas 212, 553, 576-592, 745-785); `cron.job` mostra
`ob_tick_linkedin` em `*/2 * * * 1-5`.

**Ajuste:** escrever o procedimento com o freio explícito. Duas opções que funcionam:
1. **Cota fechada:** ativar a campanha com `li_senders.daily_message_cap = 0` na conta da rodada (ela não
   tem campanha ativa — conferido), deixar o tick gerar a copy (`messages_left <= 0` adia 3h em vez de
   enviar, linha 789), comparar os md5, e só então repor o teto. É uma escrita em tabela viva: precisa do
   "sim" e de registro, e a conta tem de ser a da rodada.
2. **Fixture sem campanha:** criar à mão uma linha de `li_outbox` apontando para a matrícula e chamar
   `gen-li-copy` direto com `{outbox_id, step_no}`, campanha **paused** o tempo todo. Não toca em nada
   vivo e prova exatamente o mesmo (é o que o gerador faz no fluxo).

Em ambos, acrescentar à 9.3 o que o md5 compara: `ob_cx_round_items.copy->>'t<n>'` ×
`li_outbox_steps.body_text`, por pessoa **e por toque**.

---

### M5 — Os minutos do cron novo colidem com o `ob_tick` em **todas** as execuções

**Onde:** `techspec.md:48-50` e `03_task.md:40-41`: "`6,16,26,36,46,56 * * * *` … Minutos escolhidos para
não coincidir com `ob_tick_*` (`*/2`)".

**O que está errado:** `*/2` dispara em **todo minuto par** (0,2,4,6,…). Os seis minutos propostos são
todos pares ⇒ o `ob_cx_enrich_poll` coincide com `ob_tick_email` **e** `ob_tick_linkedin` em 100% das suas
execuções. A frase do plano afirma o contrário do que faz. O próprio projeto já mediu que o pg_net drena em
rajada (~2 min depois, 17 chamadas num segundo), então a colisão é exatamente o risco que a decisão
tentava evitar.

**Como provei:** `select jobname, schedule from cron.job` — `ob_tick_email` e `ob_tick_linkedin` em
`*/2 * * * 1-5`; `ob_drain_email` em `3,13,23,33,43,53`; `ob_eng_tick` em `9,19,29,39,49,59`;
`warmup_tick` em `1,11,21,31,41,51`; `ob_bounce_guard_*` em `5`; `ob_reply_mailboxes_sync` em `7`;
`ob_li_comment_watch` em `37`.

**Ajuste:** minutos **ímpares** e livres: `17,27,47,57` (ou `*/10` começando em 17). Evitam `*/2`, o dreno
de e-mail (`3,…`), o tick de engajamento (`9,…`), o warm-up (`1,…`), e os horários de hora cheia 5/7/37.

---

### M6 — `ob_cx_screen` não pode cortar por nota: a nota ainda não existe

**Onde:** `04_task.md:6` ("e o corte por nota pedido pela dona"), `04_task.md:55-56`, e o teste unitário
`04_task.md:96` ("corte por `cut_score` na borda").

**O que está errado:** contradiz a decisão 3 da spec (`techspec.md:230-232`, "Regra determinística corta,
IA só pontua quem sobrou") e a própria ordem de fases: `enriquecendo → triada` (4.0) `→ pontuada` (5.0).
No momento em que `ob_cx_screen` roda, `ob_cx_round_items.score` é nulo para todo mundo. Um teste de
"corte por `cut_score` na borda" dentro da 4.0 só pode passar com fixture de nota inventada — isto é,
passando por motivo errado.

**Ajuste:** 4.0 faz **só** as exclusões determinísticas e a fase `triada`. O filtro por `cut_score` é da
5.0 (no `export`, que é quem decide "a planilha traz só quem passou") ou de uma segunda chamada idempotente
do screen **depois** de pontuar. Mover o teste junto.

---

### M7 — A suíte de paridade compara duas regras diferentes (nome × domínio) e vai passar/falhar pelo motivo errado

**Onde:** `04_task.md:21-22`, `04_task.md:67` (subtarefa 4.3), `04_task.md:84`.

**O que está errado:** o dono único casa empresa **por domínio quando há e-mail** e **por nome só quando
não há**:

```sql
select b.id from base b join bc on bc.domain_norm = b.email_dom where b.email_norm is not null
union
select b.id from base b join bc on bc.nome_norm   = b.comp_norm where b.email_norm is null
```

O caminho novo (item sem lead) casa **por nome**, sempre. Comparar "o veredito de empresa do caminho novo"
com "o do dono" sobre *"toda a população com lead"* compara nome × domínio: onde houver e-mail, divergir é
o **comportamento correto** dos dois lados, e a suíte vai falhar sem bug — ou vai ser escrita frouxa o
bastante para não testar nada.

**Como provei:** `prosrc` de `ob_eng_lead_suppression` (md5 `584b6d6756e4c3d97e78a7517699fc6d`). Tamanho da
população honesta, medido:

```
leads sem e-mail: 2.374  (todos com linkedin_url)
  …com company preenchida: 1.345
  …que casam empresa bloqueada por norm_name: 6
```

**Ajuste:** restringir a paridade a `email IS NULL` (as 2.374 linhas), declarar no arquivo que **com**
e-mail a divergência é esperada, e — como só há **6** positivos reais — acrescentar fixture de empresa
bloqueada, senão a suíte "passa" com zero positivos e não prova nada (exatamente o padrão `>= 1` virando
`= 1` que a 10.0 da `engajamento/` já pagou).

---

### M8 — `ja_respondeu` corta gente que o RF-16 não autoriza cortar — e é justamente a mais quente

**Onde:** `04_task.md:18-19` e `04_task.md:40` ("Toda a regra de opt-out, bounce, não-contatar e
**já-respondeu** continua com o dono único") × `prd.md:115-116` (RF-16 enumera: opt-out, descadastro,
não-contatar, bounce, a própria Luby e empresa bloqueada — **não** "já respondeu").

**O que está errado:** o dono devolve `ja_respondeu` por três fontes (`ob_activities` com
`enrollment_stopped_reply`/`reply_received_no_stop`, `ob_enrollments.status='replied'`,
`messages_received`). Chamá-lo "como está" significa **remover da rodada** quem já conversou com a Luby em
qualquer campanha — numa feature cuja premissa é "a rede é morna, não fria". É um motivo de corte que o PRD
não pede, aplicado silenciosamente, e que derruba exatamente o perfil de maior resposta.

**Ajuste:** decisão explícita na 4.1, com as duas saídas desenhadas: (a) acrescentar `ja_respondeu` ao
RF-16 (e dizer isso ao usuário na contagem por motivo), ou (b) tratá-lo como o RF-17 — **marca na linha**,
não remoção, decisão do usuário linha por linha. Não consegui quantificar quantas conexões cairiam nisso
(depende da rede listada, que ainda não existe no banco).

---

### M9 — A volta da planilha não tem caminho de subida (RF-19 fica pela metade)

**Onde:** `techspec.md:85-86` (contrato da `ob-cx-sheet`: só `export`|`import`) · `05_task.md:33-35` ·
`08_task.md:35-36`.

**O que está errado:** o `export` entrega URL assinada de **download**; o `import` "lê o arquivo **no
servidor**". Ninguém diz como o arquivo editado sai da máquina da dona e chega ao bucket. O bucket
`lead-imports` é **privado** (conferido em `storage.buckets`), e o padrão sancionado do motor para isso é
o do `ob-ingest-leads`: `create-upload` → `PUT` na URL assinada → `process`. Sem essa ação, a skill cai na
tentação proibida (pedir para colar o conteúdo, ou `Read` do arquivo).

**Ajuste:** acrescentar `action:"create-upload"` à `ob-cx-sheet`, devolvendo `upload_url` + o caminho
canônico `conexoes/<round>/<fase>.csv`, e escrever na 8.1 que a skill faz o `PUT` por `curl` (orquestra o
arquivo, nunca o lê). Um teste: `import` sem arquivo no caminho ⇒ erro nomeado, não "planilha vazia".

---

### M10 — A janela da campanha nunca é definida; a janela efetiva é a interseção com Nova York

**Onde:** `07_task.md:48-49` ("A conta de teste é `market='br'` ⇒ janela 9–18 `America/Sao_Paulo`") ·
`techspec.md:267`.

**O que está errado:** o `ob_tick` tem **duas** portas de janela para LinkedIn:

```
212:  IF NOT p_skip_window AND NOT public.ob_in_window(r_camp.timezone, r_camp.active_days, r_camp.start_hour, r_camp.end_hour)
553:  IF NOT p_skip_window AND NOT public.ob_li_in_window(v_li_account)
```

A primeira é da **campanha**, cujos defaults são `timezone='America/New_York'`, `start_hour=9`,
`end_hour=18`, `active_days={1,2,3,4,5}` (conferido em `information_schema.columns`). A segunda é do
mercado do sender (`li_market_config`: `br` = `America/Sao_Paulo` 9–18, ativa — conferido). Se
`ob_cx_build_campaign` não setar o fuso, a janela real da rodada br é a **interseção** (em outubro, ~10–18
de São Paulo), e não "9–18". O mesmo fuso de campanha governa o `wait` (linha 185-187,
`ob_next_sending_day(…, r_camp.timezone)`).

**Ajuste:** `ob_cx_build_campaign` grava `timezone`/`start_hour`/`end_hour`/`active_days` a partir do
`li_market_config` do mercado do sender, e a suíte da 7.0 assere isso. Corrigir a frase da 7.0.

---

### M11 — O intervalo da cadência tem dois mecanismos com referências diferentes, e o plano não escolhe

**Onde:** `07_task.md:28` ("Sequência plana (`linkedin_message` + `wait` + `end`)") · `tasks.md:104`
("2 toques, 4 dias úteis").

**O que está errado:** para um passo de mensagem, o `ob_tick` calcula o vencimento assim:

```
730:  v_basetime := COALESCE(r_lo.connection_accepted_at, r_lo.connection_sent_at, r_lo.created_at);
735:  + COALESCE((r_step.content->>'days')::int,0))   -- no fuso do MERCADO do sender
```

isto é, `content.days` conta a partir da criação do `li_outbox` (o 1º toque), **cumulativo**, no fuso do
mercado. O passo `wait` conta outra coisa: `ob_next_sending_day(days, active_days, start_hour, campaign
timezone)` — **incremental** e no fuso da **campanha**. O precedente validado (campanha do Alon) usa
`days: 0` no próprio passo de mensagem e **não** tem `wait`. Com os dois ao mesmo tempo e sem contrato, "4
dias úteis entre toques" pode virar 4 dias desde o primeiro toque, ou 8, dependendo de onde o número foi
escrito.

**Ajuste:** fixar na 7.1 qual carrega o intervalo (sugestão: `wait {days}` entre as mensagens e
`content.days = 0` em todas elas) e assertar o vencimento do 2º toque na suíte.

---

### M12 — Contrato da Apify: `profileScraperMode` não está fixado, e a URL da empresa não vem de `currentPosition`

**Onde:** `techspec.md:124` · `03_task.md:29-32` (que já registra, corretamente, a divergência
`queries` × `publicIdentifiers`).

**O que descobri na documentação do ator** (`apify.com/harvestapi/linkedin-profile-scraper`,
`/input-schema`):

1. A divergência `queries` × `publicIdentifiers` é **falso alarme**: o schema aceita `queries`, `urls`,
   `publicIdentifiers` **e** `profileIds` ("provide at least one of…"). Os dois documentos estão certos.
2. O que **não** está no plano e muda o preço: `profileScraperMode` tem dois valores —
   *"Profile details no email (**$4** per 1k)"* e *"Profile details + email search (**$10** per 1k)"* — e a
   página **não declara o default**. Um run sem o campo pode custar 2,5×.
3. O que **não** está no plano e muda o desenho: `currentPosition` traz **só `companyName`**. A URL da
   empresa existe apenas dentro de `experience[]`, como `companyLinkedinUrl` — e a própria página avisa que
   em alguns itens ela é **uma URL de busca** (não uma página `/company/`) e que `companyId` pode faltar.
   Como o ator de empresa recebe `companies` (**URLs**), o elo pessoa→empresa é frágio: URL de busca ⇒
   `201` com zero linha (a armadilha que o plano já conhece), e cair em `searches` por nome traz risco de
   casar a empresa errada — o que contamina indústria, porte, a nota **e** o casamento de bloqueio.

**Ajuste:** fixar `profileScraperMode` explicitamente no corpo do run; acrescentar à 3.1 (que já é a
subtarefa de contrato) a prova do elo: 1 perfil, imprimir as chaves de `experience[0]`, e escrever a regra
de escolha do emprego atual + a rejeição de URL que não case `^https?://(www\.)?linkedin\.com/company/`.
Item cuja URL não resolve é `sem_dado` com motivo (RF-10), não uma empresa adivinhada.

---

### M13 — Dois tetos de gasto para uma única meta de US$ 15

**Onde:** `prd.md:39` (meta) · `techspec.md:94-95` (`budget_usd`/`spent_usd`) · `03_task.md:28` ("o gasto
nunca passa do `budget_usd` da rodada") · `05_task.md:47` (um teto **separado** para a fase de IA) ·
`tasks.md:100-102`.

**O que está errado:** nada diz que o custo de OpenRouter (nota + justificativa + cartão de voz + copy ×
pessoas × toques) entra no mesmo `spent_usd`. Se não entrar, a view `ob_cx_cost_daily`/"gasto × teto"
mostra um número que não é o da meta, e a meta 8 deixa de ser mensurável por uma consulta. Além disso, a
folga é menor do que a registrada: a página do ator de empresa mostra **"from $3.00/1,000"** no topo e
**"$4 per 1k"** no README (não consegui resolver qual vale). No pior caso documentado, 1.500 conexões ×
($4 + $4)/1k = **US$ 12**, antes de qualquer token de LLM — e o `CLAUDE.md` da pasta diz "folga grande".

**Ajuste:** um `spent_usd` só, alimentado por Apify **e** OpenRouter, com `budget_usd` cobrindo os dois; e
projetar empresa por **URL distinta** (muitas conexões compartilham empregador), que é o que de fato se
paga.

---

### m14 — Versão do plugin divergente entre spec e tarefas

`techspec.md:179` ("Skill + comando no plugin (**v0.6.0**)") e `techspec.md:308` ("versão 0.6.0") ×
`tasks.md:68` e `08_task.md:25` (**0.7.0**). O `plugin.json` está em `0.6.0` hoje (conferido no arquivo), e
a decisão 8 é 0.7.0 ⇒ **a spec é que está errada**. Corrigir os dois pontos, porque a spec é o "como" que
as tarefas mandam seguir.

---

### m15 — A lista de fases da spec não tem `triada`

`techspec.md:93` lista `criada → listada → enriquecendo → pontuada → …`; a decisão 12
(`tasks.md:79-80`, `01_task.md:32`) acrescenta `triada`. As tarefas 4.0 e 5.0 já usam a fase nova. Como
oito arquivos apontam para a spec como fonte do modelo de dados, atualizar a linha 93 evita que a 1.0 crie
o CHECK sem `triada`.

---

### m16 — Números de `block_company` já derivaram

`04_task.md:44` ("`name_norm` … é `NULL` em 52 das 54 linhas") — hoje são **55 linhas, 53 com `name_norm`
nulo, 2 com `domain_norm` nulo, 55 `blocked`** (`select count(*) … from block_company`). A regra ("nunca
use `name_norm`") continua certa; o número, não. Trocar por "nulo em quase todas (hoje 53/55)" ou por uma
asserção que conte na hora — é tabela que muda toda semana pela skill `/bloqueio`.

---

### m17 — A metade conversacional do RF-14 não tem tarefa

`prd.md:107-109` (catálogo "mantido pelo próprio usuário, **pela conversa** — cadastrar, editar e
desativar") e `prd.md:187` ("Cadastrar oferta é conversa, não formulário nem SQL"). A 1.0 cria as RPCs
(`01_task.md:68`) e a 1.2 escreve a **primeira** oferta; a 8.0 — a única tarefa de superfície — não tem
nenhum requisito, subtarefa ou teste sobre cadastrar/editar/desativar/**listar** oferta. Hoje o RF-14 só
se cumpre se alguém chamar a RPC à mão.

**Ajuste:** acrescentar à 8.1/8.2 a fase "catálogo de ofertas" (listar · cadastrar · editar · desativar,
com os campos obrigatórios perguntados um a um) e um teste de presença, como os literais de consentimento.

---

### m18 — "A lista completa dos cortados, a pedido" não tem receita

`prd.md:115` (RF-15) promete a lista completa de quem ficou de fora **a pedido**. `04_task` entrega
contagem por motivo; `ob_cx_round_status` tem contadores; nenhuma tarefa entrega a lista. Acrescentar uma
receita de leitura (`ob_cx_round_items` por `motivo`) na 8.1 — e, se for para o Excel, reusar o `export`
com uma fase/escopo próprio, senão ela volta a ser SQL na tela.

---

### m19 — A campanha não é registrada em `ob_campaign_registry`

A receita do próprio motor (`sql-receitas.md §8`) manda gravar 1 linha em `ob_campaign_registry` depois do
load e marcar `went_live_at` no go-live; é convenção **viva** (40 linhas, a última de 2026-10-12, 25 com
`went_live_at` — conferido). Nem `07_task` nem `09_task` mencionam. É também o que atende a história
"líder precisa saber o que foi dito em nome de quem" (`prd.md:46-47`). Acrescentar o insert à 7.3 (com
`senders_snapshot`, `sequence_summary`, `lead_batch_label`, `lead_count`) e o `went_live_at` à 9.4.

---

### m20 — A normalização de `linkedin_url` proposta divergiria da do motor

`04_task.md:49-50` pede normalizar "barra final, `www`, **prefixo de idioma**, query string". O motor já
tem **uma** normalização canônica, usada no dedup por pessoa do `ob_load_campaign` e no índice
`ix_ob_leads_linkedin_norm`:

```sql
regexp_replace(lower(btrim(linkedin_url)), '^https?://(www\.)?|/+$|\?.*$', '', 'g')
```

(sem prefixo de idioma). Se a 4.0 usar outra expressão, (a) perde o índice — e são 12.819 leads com
`linkedin_url`, em 30.213 —, e (b) o corte e o dedup da carga podem discordar sobre a mesma pessoa.
**Ajuste:** reusar a expressão verbatim; se o prefixo de idioma importar, tratá-lo **antes**, no valor que
vem da Unipile (que entrega `public_identifier` limpo, aliás — então o problema quase não existe).

---

### m21 — O CSV com vírgula não abre separado no Excel pt-BR (furo num item já decidido)

`techspec.md:223-225` decide vírgula + BOM; `05_task.md:69` põe como critério de sucesso "A planilha abre
no Excel pt-BR **com acento correto**, e volta tanto salva com `,` quanto com `;`". O BOM resolve o acento,
mas o separador de lista do Excel pt-BR é `;`: um arquivo com vírgula abre com **tudo numa coluna**. O
critério como está vai ser declarado cumprido olhando o acento, com a planilha inutilizável. Não reabro a
decisão da vírgula; aponto o conserto que mantém a vírgula: escrever `sep=,` como **primeira linha** do
arquivo (o Excel honra) e incluir isso no teste — ou exportar `;` e manter o `import` tolerante como já
está.

---

### m22 — Não existe onde "registrar como contrato"

Sete subtarefas mandam "registrar como contrato" (1.2, 1.8, 2.6, 3.7, 4.6, 6.7, 7.7) e `04_task.md:40`
já cita um contrato por número (**#41**). Na feature-modelo isso tem endereço: os contratos da
`engajamento/` moram em `engajamento/README.md` ("Contratos acrescentados pela tarefa N.0", numerados, 2k+
linhas); a `cold-call/` também tem `README.md`. **`conexoes/` não tem `README.md`.** Criar o arquivo (ou
dizer explicitamente que o registro é o `conexoes/CLAUDE.md`) **antes** da 1.0 — senão a primeira tarefa já
não tem onde cumprir a própria subtarefa 1.8, e a numeração dos contratos novos vai colidir com a da
`engajamento/`.

---

### Preferências de estilo (não são furos)

- `techspec.md:38` lista `ob_cx_screen` e `ob_cx_apply_review` numa tabela de "objetos — banco" junto das
  tabelas; são funções. Não confunde ninguém, mas a 1.0 pode achar que cria tabela.
- A numeração proposta das migrations (004→024) não colide e é sequencial — conferido arquivo por arquivo.
- `06_task.md:48` ("Migration de `ob_cx_voices` … **se não coberta pela 1.0**") duplica a 1.3 com ressalva
  explícita; preferiria a 1.0 como dono único, mas está honesto.

---

## 3. As 8 metas do PRD, uma a uma

| # | Meta (`prd.md:32-39`) | Veredito | Razão |
|---|---|---|---|
| 1 | ≥ 20% de resposta à 1ª mensagem | **não mensurável no piloto** | 5 pessoas ⇒ cada resposta vale 20%; nenhuma tarefa define a fórmula (numerador = evento de resposta em `ob_activities`/`messages_received`? denominador = `connection_sent_at` não nulo?). `ob_campaign_funnel` existe e serve, mas a 9.5 só diz "medir". **Ajuste:** escrever a consulta da taxa na 7.4/9.5, e dizer que o piloto calibra, não valida. |
| 2 | 0 visitas de perfil e 0 contas restringidas | **em risco** | A análise está limpa (Apify, sem cookie — provado no RF-33). Mas o **envio** não: antes de qualquer mensagem o tick chama `unipile-push {action:'lookup'}` (linha 606-609), que faz `GET /users/{identifier}?account_id=…&notify=false` **pela sessão do dono** (`fase2/edge-functions/unipile-push/index.ts:214`) — 1 por pessoa, 811 na rede inteira, sem passar por `ob_li_reserve_read`. O `notify=false` é a mitigação, e é **premissa não provada** nesta instância. Além disso "0 visitas" não é observável do nosso lado. **Ajuste:** medir o que é medível (zero chamada de perfil na fase de análise) e provar o `notify=false` com o teste inverso da 1.0 da `engajamento/` (uma conta nossa faz lookup na outra; a dona confere "Quem viu seu perfil" na hora). |
| 3 | ≥ 60% das linhas aprovadas sem ajuste | **não mensurável** | Nada no plano registra **o que mudou** na volta da planilha: o `import` aplica, mas nenhuma tarefa pede o contador "linhas alteradas / removidas / intactas" por fase. Sem isso o número sai de impressão. **Ajuste:** `ob_cx_apply_review` devolve e grava em `ob_cx_events` os três contadores (e `05_task.md:66` passa a citá-los). Com 5 pessoas o número continua sem significado estatístico — registrar como calibração. |
| 4 | 100% das mensagens com o texto exatamente como aprovado | **em risco grave hoje, alcançável depois** | É a razão de ser da feature e hoje o plano entregaria **0%** (C1) com a guarda dizendo "confere" (C1/C2). Corrigidos C1+C2 e com o procedimento da 9.3 reescrito (C4), passa a ser provável por md5 — e é a meta mais bem instrumentada do conjunto (`li_outbox_steps.body_text` existe, `char_count` existe). |
| 5 | 100% de rastreabilidade (nota, justificativa, oferta, idioma, texto; e motivo do descarte) | **alcançável** | `ob_cx_round_items` + `ob_cx_events` + `offer_snapshot`/`voice_snapshot` cobrem; `06_task.md:42` já guarda o md5 do texto aprovado. Ressalva: `ob_cx_profiles` guarda "só o que decide" (LGPD) — então a justificativa tem de ser auditável contra o que **ficou**, não contra o payload cru, que é descartado. Vale uma asserção disso na 5.0. |
| 6 | 0 mensagens para quem pediu para não ser contatado | **em risco** | C3 (o lead novo nasce sem as marcas e `ob_suppression` não tem linha de `linkedin_url`) + M7 (a paridade não prova o que diz) + M8 (corta quem o RF-16 não manda cortar, o que é o erro oposto e também é um desvio). Com os três ajustes, volta a ser alcançável **e** provável caso a caso, como o critério da 4.0 pede. |
| 7 | Menos de um dia útil até a campanha pausada, em rede de até 2.000 | **em risco / não provado** | O tempo de 811 perfis é medição que ninguém fez (o plano diz isso, honestamente, em `03_task.md:83`). Três multiplicadores desconhecidos: o run assíncrono da Apify (ator de empresa "works on 6 companies at a time"), o cron de colheita a cada 10 min, e a fase de IA em lotes com retomada. Dá para encaixar num dia útil, mas é conta a fazer, não meta a declarar. **Ajuste:** medir com 50 perfis na 3.6 e projetar com o número real antes de prometer o dia útil. |
| 8 | Custo abaixo de US$ 15 por rodada de 1.500 | **alcançável, apertado** | Ver M13: no pior preço documentado dá US$ 12 só de Apify, sem LLM, e sem deduplicar empresa. Fica mensurável por uma consulta **se** `spent_usd` passar a somar Apify + OpenRouter. |

---

## 4. Ator da Apify: manter ou trocar?

Pesquisa feita em 2026-10-14 nas páginas dos atores (`apify.com/<ator>` e `/input-schema`). Preço é de
tabela, sem desconto de plano. **Nenhum dos listados pede cookie/sessão.**

| Ator | Preço /1k | Entrada | Campos que o RF-07 pede | Limites / observações |
|---|---|---|---|---|
| **`harvestapi/linkedin-profile-scraper`** (atual) | **$4** no modo *"Profile details no email"*; **$10** no modo com busca de e-mail | `queries` **ou** `urls` **ou** `publicIdentifiers` **ou** `profileIds` (lote) | cargo (`currentPosition`), **histórico** (`experience`), **formação** (`education`), **competências** (`skills`, `topSkills`), **localidade** (`location.parsed`), + `about`, certificações, idiomas | Sem teto de itens documentado. `profileScraperMode` **sem default declarado** (M12). Plano free trava em 50 runs no total. Empresa: só `companyName` em `currentPosition`; URL só em `experience[].companyLinkedinUrl`, às vezes URL de busca |
| **`harvestapi/linkedin-company`** (atual) | **$3** no topo da página, **$4** no README (ambíguo) | `companies` (URLs) **ou** `searches` (nomes) | **indústria** (`industries`), **porte** (`employeeCount` + `employeeCountRange`), **sede** (`locations[].headquarter`), + `description`, `specialities`, `foundedOn`, `website`, `phone`, `universalName` | "6 companies at a time". Campo errado ⇒ 201 com zero linha (já medido em 13/10) |
| `dev_fusion/Linkedin-Profile-Scraper` | **$10** | `profileUrls` (lote) | tudo do perfil (inclui `skills`, `educations`, `experiences`) **+ `companyIndustry`, `companySize`, `companyLinkedin`, `companyWebsite` do emprego atual, na mesma linha** | Free: 10 runs/dia, 10 perfis/run. Não traz sede/`specialities`/`foundedOn` da empresa; indústria/porte só do emprego **atual** |
| `apimaestro/linkedin-profile-detail` | **$5** | `username` **escalar** (1 perfil por run) | experiência, formação, idiomas, certificações, localidade; **`skills` não documentado** | 811 runs para a rede — inviável no padrão lote/orçamento/retomada |
| `apimaestro/linkedin-company-detail` | **$5** | `identifier` (array; aceita **nome**, URL ou id), até 1.000/lote | indústria, `specialties`, employee **count** (sem faixa), sede (país/cidade/estado) | Sem `employeeCountRange` nem `foundedOn`. Aceitar **nome** é a vantagem real sobre o `harvestapi` (que também aceita, via `searches`) |
| `up2data/linkedin-profile-scraper` | **$2,50** (e "from $1.75" na seção de preço) | `profileUrls` (lote), aceita `publicIdentifier` | cargo, `positions`, `education`, `location`, `current_company` **com `company_url`** | **Não documenta `skills`** ⇒ derrubaria "competências" do RF-07. Falhas não são cobradas |
| `themineworks`, `bovi`, `marketlabs`, `freshdata` | $3,78–$8 | — | — | **Não avaliei** (só vi o resultado de busca; não abri as páginas) |

**Recomendação: manter os dois atores do `harvestapi`**, com três condições — e registrar o plano B.

1. **Por que manter:** é o único par da lista que cobre **todos** os campos do RF-07 (incluindo
   competências, que o `up2data` não documenta, e sede/faixa de porte/fundação, que o `apimaestro` não
   tem), aceita lote nas duas pontas, tem o contrato de entrada **já provado** contra a instância real em
   13/10, e é o mais barato entre os completos: **$4 + $3–4 por mil**, contra $10 do `dev_fusion` e $5+$5
   do par `apimaestro`. Trocar agora custaria uma nova prova de premissa e não compraria campo nenhum.
2. **Condição 1 — fixar `profileScraperMode`** no corpo do run (`"Profile details no email ($4 per 1k)"`),
   porque a página não declara default e o outro modo custa $10/1k.
3. **Condição 2 — provar o elo pessoa→empresa** na 3.1 (M12): `currentPosition` **não** traz URL; ela vem
   de `experience[].companyLinkedinUrl`, que às vezes é URL de busca. Definir a regra de escolha + rejeição,
   e `searches` por nome só como fallback declarado.
4. **Condição 3 — resolver o preço do ator de empresa** ($3 × $4) com o custo real do primeiro run pago,
   gravado em `ob_cx_enrich_runs.cost_usd`, e recalcular a projeção de 1.500 (M13).
5. **Plano B a registrar, não a executar:** se a condição 2 falhar em taxa aceitável, `dev_fusion` a $10/1k
   resolve pessoa+empresa **numa chamada** (indústria e porte do emprego atual vêm na linha do perfil),
   eliminando o elo frágil por ~$2–3 a mais por mil e perdendo sede/`specialities`/`foundedOn`. Decidir
   isso com o número da 3.1 na mão, não antes.

---

## 5. Premissas sem prova, por risco — e a chamada que prova cada uma

| # | Premissa que o plano assume | Risco se for falsa | A prova (barata, antes de construir) |
|---|---|---|---|
| 1 | "O texto aprovado sai byte a byte pelo modo `template` com chave namespaced por rodada" | **É falsa hoje** (C1). Sai o token literal, com a guarda dizendo que confere | Já provei: `select ('{cx-3f2a9b1c_t1}' ~ '\{(\w+)\}')` ⇒ `false`. Depois do ajuste, repetir com o token real e rodar `ob_copy_fixa_status` numa campanha-fixture conferindo `copy_fixa=true` e `passos_template=<nº de toques>` |
| 2 | "Ler perfil nunca pela sessão" (a fronteira da feature) | O envio faz 1 `GET /users/{id}?notify=false` por pessoa **pela conta do dono**; se `notify=false` não impedir o registro da visita, a feature gera 811 visitas e contradiz a própria premissa e a meta 2 | Teste inverso, como na 1.0 da `engajamento/`: a conta A faz `unipile-push {action:'lookup'}` no perfil da conta B (interna), e B confere "Quem viu seu perfil" na hora. Custo zero, 5 minutos |
| 3 | "`maxTotalChargeUsd` + `maxItems` garantem o teto" e o preço de tabela vale | Estouro de gasto, ou projeção errada (M13) | 1 run de 1 item com `maxTotalChargeUsd` absurdamente baixo ⇒ o run tem de ser barrado/abortado pela Apify, não pela nossa conta; e ler o cobrado real do run de 5 |
| 4 | "A URL da empresa sai do perfil" (necessária para o ator de empresa) | Empresa errada ou ausente ⇒ nota sem base **e** bloqueio por nome sem casar (M12) | 1 chamada de 1 perfil; imprimir as chaves de `experience[0]`/`currentPosition` e quantos itens têm `companyLinkedinUrl` casando `/company/` |
| 5 | "Quem não tem lead não tem o que suprimir por opt-out" (`04_task.md:50`) | Mensagem para quem pediu para parar (meta 6) | Conferi o estado de hoje: `ob_lead_opt_out` tem 4 fontes, **todas alcançadas por `lead_id`**, e a 4ª usa `ob_suppression` **por e-mail**; `ob_suppression` tem 509 linhas, **todas `type='email'`**. ⇒ verdadeiro **hoje**, por acidente de dados. A asserção da suíte tem de incluir `select distinct type from ob_suppression` = `{email}`, senão ela cobre o código e não o dado |
| 6 | "`ob_tick` em `dry_run`/fora da janela faz nascer `li_outbox_steps`" | A prova do RF-21 não existe, e as 5 mensagens do piloto saem antes de alguém comparar um byte (C4) | Já provei o contrário no `prosrc` (linhas 580 e 777). A prova a desenhar é a do C4 (cota 0 ou fixture) |
| 7 | "811 perfis cabem no orçamento de tempo" | Meta 7 | Run de 50 perfis + 50 empresas medindo `started/finished` do run, e só então extrapolar (com a ressalva de que o ator de empresa processa 6 por vez) |
| 8 | "O Excel devolve o texto byte a byte" (RF-21 passa por um round-trip de planilha) | Acento, aspa curva, `;` dentro do campo e **quebra de linha dentro da célula** são exatamente o que o Excel reescreve; a mensagem de LinkedIn tem quebra de linha | Round-trip manual de 3 linhas com acento, aspas, vírgula, `;` e `\n` dentro da célula, comparando md5 — **antes** de escrever o parser (5.4/6.4). Se o Excel não preservar, a decisão da vírgula e do próprio CSV volta à mesa |
| 9 | "A rede é 811 e a listagem é estável" | Dimensiona custo e tempo | Relistar na hora da 2.5 e comparar; o plano já pede |
| 10 | "O modelo do OpenRouter escolhido entrega nota/copy úteis dentro do teto" | 5.1/6.x viram retrabalho | 10 itens reais com o prompt candidato, com as metas pré-registradas (a lição de calibração) — ver seção 6 |

---

## 6. O que a `engajamento/` tinha e este plano não tem

1. **A matriz RF → tarefa.** `engajamento/tasks.md:303-329` tem "Cobertura de requisitos (PRD → tarefa)",
   linha por linha. O `tasks.md` daqui não tem nenhuma — e é exatamente o artefato que responde "algum RF
   sem tarefa?". Montando-a, aparecem os dois furos reais: **RF-14** (manutenção do catálogo pela conversa,
   m17) e **RF-15** (a lista completa dos cortados, m18). Os outros 32 RF têm dono.
2. **A matriz metas → onde se medem.** `engajamento/tasks.md:331-340`. Sem ela, três das oito metas
   chegaram ao fim do plano sem instrumento (metas 1, 3 e 7 da seção 3).
3. **Um `README.md` da feature como registro de contratos numerados.** `engajamento/README.md` (e
   `cold-call/README.md`) é onde "#41" existe. `conexoes/` não tem README (m22).
4. **Um `*_task_review.md` por tarefa.** A `engajamento/` tem 9; a `cold-call/` tem o da 01. O
   `tasks.md` daqui não cita o passo de review (`execute_review.md` está na pasta, mas nenhuma tarefa diz
   que termina com um). Dado o histórico — a 6.0 da `engajamento/` teve furos corrigidos no mesmo dia pelo
   review —, vale fixar: nenhuma tarefa fecha sem review.
5. **Teste de mutantes nas funções críticas.** `026_ob_li_engage_step.mutantes.py`,
   `029_ob_li_comment_watch.mutantes.py`, `ob-li-engage.mutantes.mjs`. A função mais crítica daqui é
   `ob_cx_screen` (ela é a única coisa entre a rede e uma mensagem indevida) e `ob_cx_build_campaign`
   (a copy fixa). Nenhuma tarefa prevê mutante — e M7 mostra que a suíte de paridade, sozinha, pode passar
   com zero positivos.
6. **Avaliação de prompt como artefato.** `ob-li-engage.prompt-eval.json` + a lição registrada (juiz que
   **lista** o que o dado não sustenta; ler texto a texto; metas pré-registradas; 2 amostras por pedido).
   As tarefas 5.0 e 6.0 citam a lição (`05_task.md:60-61`, `06_task.md:62-63`) mas **não produzem o
   arquivo nem as métricas pré-registradas** — e a meta "≥ 60% sem ajuste" depende justamente disso.
7. **Captura de "antes" por md5, explícita, na tarefa que encosta no vivo.** A 4.5 pede md5 do `prosrc`
   (bom), mas não há o equivalente da "Captura de antes" com hora e nível de isolamento
   (`5_task.md:175`), nem a prova por `schema_migrations.statements` que a `engajamento/` passou a usar
   como prova de "produção inalterada" (melhor que o dry-run do tick, que depende de janela).
8. **`GO-LIVE-*.md` como documento próprio.** A 9.0 acumula piloto + E2E + go-live + publicação + LGPD +
   pendências em sete subtarefas. Na `engajamento/` o go-live tem documento separado
   (`GO-LIVE-comentarios-linkedin.md`), e isso é o que permite parar no meio sem perder o estado.
9. **Uma lista de pendências abertas pós-piloto** (`engajamento/tasks.md:232-243`, P1–P5). Aqui há
   dívidas já conhecidas (o gatilho `002` não instalado, a "segunda porta" do dono único, a trava limpa
   dentro do `gen-li-copy`) espalhadas pelos arquivos; vale a tabela única, porque são exatamente as que
   alguém vai esquecer.

---

## O que **não** consegui conferir

- Se `notify=false` impede de verdade o registro da visita de perfil nesta instância da Unipile (premissa 2).
- O default de `profileScraperMode` e qual preço do ator de empresa vale ($3 × $4) — a documentação se
  contradiz.
- Quanto tempo leva o run de 811 perfis (ninguém mediu; o plano também diz isso).
- Com que frequência `experience[].companyLinkedinUrl` vem como URL de busca.
- Quantas conexões da rede real cairiam em `ja_respondeu` (M8) — a rede ainda não existe no banco.
- Os atores `themineworks`, `bovi`, `marketlabs` e `freshdata`: só vi preço em resultado de busca, não abri
  as páginas.

## Conferências que rodei no banco (para você repetir)

```sql
-- C1 (a prova de um segundo)
select ('{cx-3f2a9b1c_t1}' ~ '\{(\w+)\}') , ('{cx_3f2a9b1c_t1}' ~ '\{(\w+)\}');
-- C2 (o precedente que funcionou carrega prompt_id)
select s.sort_order, s.type, s.content from ob_steps s join ob_sequences q on q.id=s.sequence_id
  join ob_campaigns c on c.id=q.campaign_id where c.name ilike '%Webinar Legacy%' order by 1;
-- C3 (a rede de segurança por valor está vazia)
select type, reason, count(*) from ob_suppression group by 1,2;
-- C4 / M5 / M10
select proname, md5(prosrc) from pg_proc where proname in ('ob_tick','ob_eng_lead_suppression','ob_load_campaign');
select jobname, schedule from cron.job where jobname like 'ob_%';
select column_name, column_default from information_schema.columns
 where table_name='ob_campaigns' and column_name in ('timezone','start_hour','end_hour','active_days','status');
select market, business_tz, hour_start, hour_end, active from li_market_config where market in ('br','us');
-- M7 (população honesta da paridade)
select count(*) from ob_leads where nullif(btrim(coalesce(email,'')),'') is null;             -- 2374
-- conta da rodada
select display_name, market, active, daily_message_cap from li_senders where active order by market;
```
