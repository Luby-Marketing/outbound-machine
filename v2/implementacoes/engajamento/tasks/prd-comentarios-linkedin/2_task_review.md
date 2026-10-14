# Review: Task 2.0 - Esquema, tetos e funções base (inerte)

**Revisor**: AI Code Reviewer
**Data**: 2026-09-16
**Arquivo da task**: 2_task.md
**Status**: MUDANÇAS SOLICITADAS

## Resumo

A tarefa entrega o ledger `ob_li_engagements`, o cache `ob_li_post_screenings`, a reserva
`li_sender_engagement_usage`, os três tetos em `li_senders`, a chave `ob_campaigns.li_engagement_steps` com o trigger
`ob_li_campaign_key_guard`, e as duas funções `ob_li_reserve_engagement` e `ob_li_record_engagement`.

**As afirmações de fato do `2_task.md` se sustentam, e as três suítes reproduzem o placar a partir do byte exato do
arquivo salvo.** Rodei cada suíte dentro de um envelope que imprime o `md5` do texto que o Postgres executou, e os três
batem com o `md5` do arquivo em disco — o risco do #90/#110 está fechado, não por confiança, por hash. "Produção
inalterada", "inerte" e "sem resíduo" também se sustentam, e por prova mais forte do que a registrada: as quatro
migrations tocaram **só** objetos novos mais duas colunas aditivas, o `ob_tick` não foi tocado, e o banco está com as
três tabelas vazias e zero campanha com a chave ligada.

**O problema não está nos fatos; está nas garantias.** O critério de sucesso "a mesma conta não consegue curtir nem
comentar duas vezes a mesma publicação" **não se sustenta hoje**, e o caminho para quebrá-lo passa exatamente pelo
escritor único, que é a peça desenhada para impedi-lo:

- `action` é patchável num `UPDATE`. Uma linha de comentário já disparada vira `like` e **sai da vaga**; o comentário
  seguinte no mesmo `(conta, post)` entra. Provado (🔴 C1).
- `queued`/`in_flight` → `discarded`/`skipped` são aceitas para comentário, e também tiram a linha do conjunto da
  vaga. Provado (🟡 M1).
- E o mesmo escritor **descarta o patch em silêncio** numa transição repetida, o que deixa a 6.0 sem caminho para
  gravar `watch_until`/`next_watch_at` numa linha `done` — as duas colunas existem, estão em `c_patchable`, e nenhuma
  transição as alcança. Provado (🟡 M2).

Nada disso tem impacto em produção **hoje**: nenhuma peça é chamada, e a correção de C1 é de poucas linhas. Mas são
garantias que a 4.0, a 5.0 e a 6.0 vão herdar como se estivessem fechadas.

### Conferência dos fatos (leituras via MCP; toda escrita em transação desfeita por `raise`)

| Fato conferido | Como | Resultado |
|---|---|---|
| Suíte `017` rodada **do arquivo salvo** | `execute v_src` com `md5(v_src)` impresso | ✅ `md5=122d18490c2af54e384251f832179600` = md5 do arquivo · **55/55** |
| Suíte `019` rodada do arquivo salvo | idem | ✅ `md5=bf6df6db952f5d8c65f9698835f81c93` = md5 do arquivo · **44/44** |
| Suíte `020` rodada do arquivo salvo | idem | ✅ `md5=69ffe8c31d5be503b437adad1ebeed9a` = md5 do arquivo · **10/10** |
| "Espelho honesto": corpo vivo × bloco `$fn$` do arquivo | `md5(prosrc)` × md5 local | ✅ os **três** batem (`guard` 1543 · `reserve` 3768 · `record` 10265 caracteres) |
| Esquema vivo × `017`/`018` | `pg_constraint`, `pg_indexes` | ✅ as 4 vagas, os CHECKs e as 5 FKs idênticos ao arquivo |
| Produção inalterada (estrutural) | objetos citados nos `statements` das 4 migrations | ✅ só objetos novos + `li_senders` + `ob_campaigns`; **`ob_tick` não aparece** |
| Paridade do `ob_tick` | `ob_tick(true,50,false)` agora (02:30 UTC) | ✅ `processed 50, out_of_window 50`, resto zero — igual ao registrado (ver m6) |
| Sem resíduo | contagens diretas | ✅ ledger 0 · triagens 0 · uso 0 · eventos novos 0 · chave ligada 0 · conta/mercado/campanha/lead sintético 0 |
| Tetos das contas reais | `li_senders` | ✅ 13 contas, **todas** em 30/15/8 |
| RF-44 reconferido | `ob_steps.type` | ✅ 0 passos `linkedin_visit`/`react_post`/`comment_post`/`reply_comment` em qualquer sequência |
| `ob_activities` sem constraint nova | `pg_constraint` | ✅ só `ob_activities_channel_check` |
| Security Advisor | `get_advisors(security)` — 8 grupos, 264 apontamentos | ✅ **zero** citando objeto da 2.0 |
| Blindagem `ob_li_*` | `pg_proc` | ✅ 8 funções; as 5 pré-existentes já com `search_path` fixo e ACL fechada |
| Inventário dos leitores de `ob_activities` | varredura de `prosrc` + `pg_get_viewdef` | ✅ leitores reais = os 6 do contrato #130 (incluindo `ob_lead_history_v`); o resto só **escreve** |
| FKs pelo nome | `delete` em transação desfeita | ✅ campanha/matrícula/passo/conta barram cada uma pela sua constraint |
| Trigger no `INSERT` | `insert` com a chave já `true` | ✅ recusa `active` e `draft`; aceita `paused` (não coberto pela suíte) |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `../../019_ob_li_engagement_funcoes.sql` | ❌ Crítico | 4 (1 crítico, 3 major) |
| `../../017_ob_li_engagements_schema.sql` | ⚠️ Problemas | 2 (1 major, 1 minor) |
| `../../018_ob_li_tetos_e_chave.sql` | ⚠️ Problemas | 2 (1 major, 1 minor) |
| `../../017_ob_li_engagements_schema.test.sql` | ⚠️ Problemas | 4 (1 major, 3 minor) |
| `../../019_ob_li_engagement_funcoes.test.sql` | ⚠️ Problemas | 3 (3 minor) |
| `../../020_ob_li_funcoes_blindagem.test.sql` | ✅ OK | 0 |
| `2_task.md` | ⚠️ Problemas | 2 (2 minor) |
| `../../README.md` (contratos #127–#130) | ⚠️ Problemas | 2 (1 major, 1 minor) |
| `../../../INDEX.md` | ✅ OK | 0 |
| `tasks.md` | ⚠️ Problemas | 1 (minor, ordem do fechamento) |

## Problemas Encontrados

### 🔴 Problemas Críticos

**C1. `action` é patchável num `UPDATE`, e isso tira uma linha já disparada da vaga: RF-26 e RF-27 caem pelo próprio
escritor único.**

- **Onde:** `../../019_ob_li_engagement_funcoes.sql:190-193` (`'action'` em `c_patchable`) e `:331`
  (`action = v_new.action` na lista do `UPDATE`).
- **O que acontece.** As vagas são índices únicos parciais com `action` no predicado. Trocar `action` move a linha de
  um índice para outro sem passar por nenhuma guarda. Provado em transação desfeita:

  ```
  B1 patch action comment->like em in_flight ACEITO, action agora=like
  B2 TERCEIRO comentario no MESMO (conta,post) ACEITO -> id=3679984a-…
  ```

  A linha estava em `(conta, post1)` como comentário disparado; virou `like`; a vaga
  `uidx_ob_li_eng_comment_slot` ficou livre; um comentário novo no mesmo post pela mesma conta entrou.
- **Por que é crítico e não major.** O `2_task.md` lista como critério de sucesso "a mesma conta não consegue curtir
  nem comentar duas vezes a mesma publicação", o RF-27 diz "nova tentativa após falha **nunca** gera um segundo
  comentário na mesma publicação", e o contrato #129 afirma que a vaga queima. Os três são falsos hoje, e a rota é o
  `ob_li_record_engagement`, que o #16 declara ser o único caminho de escrita. Não existe uso legítimo para mudar a
  ação de uma linha existente: cada ação tem a sua linha.
- **Agravante da mesma família:** `unipile_account_id` e `post_id` também são patcháveis depois da reserva, e também
  movem a linha de vaga. Esses dois **precisam** ser graváveis no `ready → queued` e no preparo, então a correção não é
  tirá-los da lista, é congelá-los depois que a linha passa do ponto da reserva.
- **Correção sugerida** (duas guardas, antes de `v_new := jsonb_populate_record(v_row, v_patch)` na linha `:290`):

  ```sql
  -- A identidade da acao e definida na criacao. Depois disso, imutavel: `action`
  -- esta no predicado das vagas, e troca-lo move a linha de indice sem guarda nenhuma.
  select string_agg(k, ', ' order by k) into v_bad
    from jsonb_object_keys(v_patch) k
   where k = any (array['action','campaign_id','enrollment_id','step_id','lead_id']);
  if v_bad is not null then
    raise exception
      'ob_li_record_engagement: % so pode ser definido na criacao da linha (vaga RF-26/RF-27)', v_bad
      using errcode = '22023';
  end if;

  -- Depois da reserva, conta e post sao a CHAVE da vaga: mexer neles libera a vaga
  -- de um ato que ja pode ter saido.
  if v_prev in ('queued','in_flight','done','uncertain','failed')
     and (coalesce(v_patch->>'unipile_account_id', v_row.unipile_account_id)
            is distinct from v_row.unipile_account_id
       or coalesce(v_patch->>'post_id', v_row.post_id)
            is distinct from v_row.post_id) then
    raise exception
      'ob_li_record_engagement: conta e post sao imutaveis depois da reserva (vaga RF-26/RF-27)'
      using errcode = '22023';
  end if;
  ```

  E tirar `action = v_new.action,` da lista do `UPDATE` (`:331`). Isso também resolve o **m3** abaixo: hoje
  `campaign_id`, `enrollment_id`, `step_id` e `lead_id` são aceitos no patch de um `UPDATE` e **ignorados em silêncio**
  (estão em `c_patchable` mas fora da lista do `UPDATE`) — o oposto exato da decisão 4 da tarefa.
- **Asserções novas** (suíte `019`, subir `c_total`): patch de `action` num `UPDATE` levanta `22023`; patch de
  `post_id` numa linha `queued` levanta `22023`; e o caso de fim a fim — linha de comentário `queued`, tentar virá-la
  `like` e provar que o segundo comentário no mesmo `(conta, post)` continua colidindo com
  `uidx_ob_li_eng_comment_slot`.

### 🟡 Problemas Major

**M1. `queued`/`in_flight` → `discarded`/`skipped` liberam a vaga do comentário, e a tabela de transições não
distingue "nada saiu" de "talvez tenha saído".**

- **Onde:** `../../019_ob_li_engagement_funcoes.sql:278-284` (`v_allowed`), contra
  `../../017_ob_li_engagements_schema.sql:209-211` (a vaga só cobre `queued|in_flight|done|uncertain|failed`).
- **Prova:**

  ```
  A1 queued->discarded ACEITO, status=discarded
  A2 SEGUNDO comentario no MESMO (conta,post) ACEITO -> id=f75f43ad-…
  ```

- **Por que importa.** `queued` quer dizer "cota reservada e disparo enfileirado", e o disparo sai por `net.http_post`,
  que o `CLAUDE.md` da raiz descreve drenando **depois**, em rajada. Uma linha em `queued` ou `in_flight` é o caso em
  que ninguém sabe se o POST saiu — e é justamente esse o caso que a `techspec.md:88-89` manda virar `uncertain`, nunca
  descartar.
- **Não é para proibir e pronto.** A `techspec.md:214` prevê `422 errors/invalid_post` e `404 resource_not_found` como
  falha **do post** ("tenta o próximo"), e aí a linha precisa mesmo sair da vaga — não há post para comentar duas vezes.
  O problema é a transição ser genérica: qualquer chamador pode descartar uma linha ambígua.
- **Correção sugerida.** Fechar `discarded`/`skipped` para comentário depois do disparo, e dar nome próprio à única
  saída legítima:

  ```sql
  v_allowed := case v_prev
    when 'ready'     then v_target in ('queued','discarded','skipped')
    when 'queued'    then v_target in ('in_flight','done','failed','uncertain','queued')
                          or (v_row.action <> 'comment' and v_target in ('discarded','skipped'))
    when 'in_flight' then v_target in ('done','failed','uncertain','queued')
                          or (v_row.action <> 'comment' and v_target in ('discarded','skipped'))
    when 'uncertain' then v_target in ('done','failed')
    else false
  end;
  ```

  Se a 4.0 precisar do caminho "post sumiu depois do disparo", que ele entre como transição nomeada
  (`post_gone` → `discarded`, exigindo `reason` na lista fechada `invalid_post|resource_not_found`), para a fuga ser
  deliberada e encontrável por `grep`. **Decisão para a Karime antes da 4.0**, junto com a regra do 422 que já ficou
  pendente no review da 1.0 (M3 de lá).

**M2. Transição repetida descarta o patch em silêncio — e com isso a 6.0 não tem caminho para agendar a `watch`.**

- **Onde:** `../../019_ob_li_engagement_funcoes.sql:262-275` (os dois `return` de no-op, antes de qualquer escrita).
- **Prova:**

  ```
  D1 patch de watch_* numa linha done => noop=true ; watch_until gravado=(NULO) ; next_watch_at gravado=(NULO)
  D2 patch numa transicao repetida (queued->queued) => noop=true ; reason gravado=(NULO)
  D3 mesmo patch via requeue => reason gravado=via requeue
  ```

- **Por que importa.** `watch_until` e `next_watch_at` existem no ledger só para a 6.0 (comentário da coluna em
  `017:184-185`), estão em `c_patchable`, e **nenhuma transição consegue gravá-los**: a linha alvo está sempre em `done`,
  e `done → done` cai no no-op de transição repetida. Ou a 6.0 escreve direto na tabela — quebrando o #16, que é o
  contrato central desta tarefa — ou esta função muda. O `2_task.md:186-188` registra como pendência da 6.0 só as
  **quatro chaves de resposta**, que têm mensagem própria; o agendamento da thread não está registrado como pendência
  nenhuma, e é o que trava primeiro.
- **Segundo efeito, mais geral:** qualquer reentrega com dado novo perde o dado. A `techspec.md:177` diz que a edge
  reivindica a linha com update condicional e que o `pg_net` drena depois da pausa (#69) — ou seja, reentrega é o caso
  normal, não a exceção. Hoje o `noop:true` volta, então um chamador cuidadoso **consegue** perceber; mas nada no
  contrato diz que o patch foi jogado fora.
- **Correção sugerida:** no no-op, gravar o patch sem somar tentativa e sem recarimbar `done_at` —

  ```sql
  if v_prev = v_target and p_transition <> 'requeue' then
    if v_patch = '{}'::jsonb then
      return jsonb_build_object(... 'noop', true, 'motivo', 'transicao_repetida' ...);
    end if;
    -- mesma transicao com dado novo: grava o patch e segue pelo caminho normal.
    -- attempts e done_at continuam presos ao `case` abaixo, entao nada e inflado.
  end if;
  ```

  e abrir `done → done` para o patch restrito aos campos de acompanhamento, deixando o no-op de `done_e_terminal`
  valendo só para `v_target <> 'done'`. Registrar no comentário da função e no contrato #129 que patch em no-op
  **não** é descartado.

**M3. O que `failed` significa não está fechado — e num comentário ele é terminal E queima a vaga.**

- **Onde:** `../../019_ob_li_engagement_funcoes.sql:283` (`failed` terminal) × `../../017:209-211` (a vaga inclui
  `failed`) × `../../019:366` (`failed` grava `li_engage_failed`, que alimenta o alerta `li_engage_error` da 8.0,
  `techspec.md:332`).
- **Prova:** `D4 failed -> requeue RECUSADO (22023)`.
- **O aperto.** Se a 4.0/5.0 registrarem falha de **conta** (429, token, rede) como `failed` — que é a leitura natural
  de `li_engage_failed` e a única que alimenta o alerta —, aquele post fica **permanentemente** queimado para aquela
  conta, sem rota de volta, por um erro transitório. A `techspec.md:95` diz outra coisa: "Falha do post: tenta o
  próximo. **Falha da conta: adia**" — adiar é continuar em `queued`, não virar `failed`. As duas leituras convivem
  hoje porque nada roda.
- **Correção sugerida:** registrar como contrato, antes da 4.0, que **`failed` é desistência definitiva daquele post,
  nunca erro transitório de conta**, que falha de conta adia mantendo o estado, e que o alerta `li_engage_error` conta
  tentativa adiada (do `payload`/`attempts`), não só `failed`. Se a intenção for outra, o `failed` do comentário
  precisa deixar de ser terminal — e aí a vaga passa a depender de quem chama, o que contraria o #129.

**M4. As três recusas do trigger são provadas só pelo SQLSTATE, que é o mesmo para as três — a suíte `017` viola a
regra que ela própria estabelece no cabeçalho (#109).**

- **Onde:** `../../017_ob_li_engagements_schema.test.sql:50-59` (o helper `_t17_falha` devolve só
  `sqlstate/constraint`, e recusa de trigger não tem `constraint_name`) e as asserções `:452-469` (46, 47 e 48), que
  conferem apenas `like '22023/%'`.
- **O que acontece.** `ob_li_campaign_key_guard` levanta as três recusas — não pausada, com matrícula, sem idioma — com
  o mesmo `errcode = '22023'`. As asserções 46, 47 e 48 passariam se qualquer uma das três disparasse no lugar da outra.
  Hoje elas não se confundem por sorte do cenário (em cada momento só uma condição é violável), mas a suíte não prova
  isso, e é exatamente a armadilha que o cabeçalho da própria suíte descreve: "23514 sozinho não distingue o CHECK que
  se quer provar de um vizinho que disparou antes". A suíte `019` faz certo — o `_t19_erro:41-50` devolve
  `message_text`, e as asserções 21, 22, 23 e 25 conferem um trecho da mensagem.
- **Correção sugerida:** trazer o `message_text` para o `_t17_falha`, no molde do `_t19_erro`, e amarrar cada asserção
  a um trecho distintivo:

  ```sql
  get stacked diagnostics v_c = constraint_name, v_m = message_text;
  return sqlstate || '/' || coalesce(nullif(v_c, ''), '-') || ' :: ' || v_m;
  ```

  46 → `position('pausada' in v_txt) > 0` · 47 → `position('sem leads carregados' in v_txt) > 0` ·
  48 → `position('sem idioma' in v_txt) > 0`.
- **Na mesma correção**, a asserção 38 (`:396-397`) confere só `23503/%`. O nome existe e eu o conferi: é
  `ob_li_engagements_campaign_id_fkey` (e o da matrícula, do passo e da conta também disparam cada um pelo seu). Vale
  travar o nome, que é o padrão do resto do arquivo.

**M5. O contrato #128 apresenta "desligar passa livre" como alavanca, sem dizer que é porta de mão única.**

- **Onde:** `../../README.md:2126-2129`, espelhado em `../../018_ob_li_tetos_e_chave.sql:79` e `:93-94`.
- **Prova:** com a chave ligada e leads carregados, desligar funciona e **religar é recusado** pela guarda de matrícula:

  ```
  T9 alavanca de emergencia: desligar com leads carregados e RELIGAR => RECUSOU 22023
  ```

- **Por que importa.** O texto trata desligar como saída sempre disponível ("prender a saída seria prender quem está
  tentando parar"), e o comentário da coluna avisa que desligar **pula** os passos e avança a matrícula. Falta o
  terceiro fato, que é o que fecha o quadro: depois de desligar, **aquela campanha nunca mais volta a ter os passos
  novos**, porque a condição "sem matrícula" do RF-19 nunca mais será verdadeira. Quem puxar a alavanca perde a feature
  na campanha, em definitivo, e perde os passos das matrículas que avançarem no meio-tempo.
- **Correção sugerida:** acrescentar ao #128 e ao comentário da coluna: *"Desligar é **irreversível para aquela
  campanha**: a guarda de matrícula do RF-19 impede religar depois que os leads foram carregados. Por isso a parada de
  emergência é **pausar a campanha** ou **zerar o teto da conta**, nunca desligar a chave."* O `techspec.md:335-340` já
  lista as alavancas certas; o contrato é que ficou incompleto.

**M6. O RF-35 não é sustentado por nada no ledger, embora o cabeçalho da `017` diga que é.**

- **Onde:** `../../017_ob_li_engagements_schema.sql:27-29` — "(c) a auditoria do RF-35 (todo descarte com motivo e
  família)" — contra a ausência de qualquer CHECK ligando `status in ('discarded','skipped')` a `family`/`reason`.
- **Prova:**

  ```
  F3 skipped SEM family e SEM reason => ACEITO (status=skipped)
  F4 discarded SEM family e SEM reason => ACEITO (status=discarded)
  ```

- **A assimetria é o que chama atenção:** a `ob_li_post_screenings` **tem** o CHECK equivalente
  (`ob_li_post_screenings_family_verdict_check`, e a asserção 31 da suíte prova "reprovado exige família (RF-35)"). O
  ledger, que é onde o RF-35 é lido pelo status (RF-43), não tem. E a asserção 41 da `019` cria as linhas
  `skipped`/`discarded` **sempre com** `family` e `reason`, então o caso negativo nunca é exercido.
- **Correção sugerida:** ou o CHECK —

  ```sql
  constraint ob_li_engagements_descarte_motivo_check
    check (status not in ('discarded','skipped') or reason is not null)
  ```

  (`family` pode continuar opcional: nem todo pulo tem família, p.ex. "sem publicação elegível") — ou, se a decisão for
  deixar para o chamador, corrigir o cabeçalho da `017`, que hoje promete uma auditoria que o esquema não faz.

### 🟢 Problemas Minor

- **m1. "11 CHECKs" são 13.**
  - **Onde:** `2_task.md:123`.
  - **Conferido:** `ob_li_engagements` tem **13** CHECKs e 5 FKs (`ob_li_post_screenings` 7, `li_sender_engagement_usage` 2).
  - **Correção:** trocar por 13. Vale a pena porque o número é usado como conferência rápida.

- **m2. `uncertain` é "só comentário" no papel e livre no banco — e o evento errado vai para o alerta da 8.0.**
  - **Onde:** `../../017:161-165` (comentário da coluna) e `../../019:365` (`when v_target = 'uncertain' then
    'li_comment_uncertain'`, sem olhar `action`).
  - **Prova:**

    ```
    F1 VISITA -> uncertain => status=uncertain evento=li_comment_uncertain
    F2 curtida em uncertain NAO ocupa a vaga: segunda curtida no mesmo post ACEITA
    F5 linhas li_comment_uncertain gravadas nesta campanha SEM nenhum comentario = 2
    ```

  - **Impacto:** o alerta `li_comment_uncertain:<conta>` da 8.0 ("comentário sem reconciliar há mais de 1 h") passaria a
    ser disparado por visita e curtida; e a curtida em `uncertain` sai da vaga (a vaga da curtida cobre só
    `queued|in_flight|done`).
  - **Correção:** `check (status <> 'uncertain' or action = 'comment')` no ledger, ou pelo menos recusar a transição no
    escritor. É barato e alinha o banco ao que a coluna já promete.

- **m3. Chave conhecida ignorada em silêncio no `UPDATE`.**
  - **Onde:** `../../019:190-193` × `:330-352`.
  - **Prova:** `C1 patch de identidade no UPDATE: ACEITO SEM ERRO; lead_id continuou o original=true`.
  - **O ponto:** a decisão 4 da tarefa é "chave desconhecida levanta erro porque `jsonb_populate_record` ignoraria em
    silêncio". Aqui uma chave **conhecida** é ignorada em silêncio. Resolvido junto com C1.

- **m4. O cabeçalho da suíte `019` erra as asserções do inventário.**
  - **Onde:** `../../019_ob_li_engagement_funcoes.test.sql:9-12` — "As asercoes 41 a 43 sao o INVENTARIO" e "por isso 41
    prova que HOJE ela nao conta".
  - **O que é:** o bloco marcado no próprio arquivo como "INVENTARIO DOS LEITORES" é 42–44, e quem prova a
    `ob_campaign_health` é a **43** (a 41 é a das transições sem evento). O `2_task.md:189-190` acerta ("asserção 43"),
    então é o cabeçalho que ficou para trás.

- **m5. O comentário de código da `019` lista 5 leitores e o contrato #130 lista 6.**
  - **Onde:** `../../019_ob_li_engagement_funcoes.sql:356-358`, contra `../../README.md:2165-2172`.
  - **O que falta:** `ob_lead_history_v`, que lê `ob_activities` **sem filtro de `event_type`**. O contrato está
    completo e correto (eu varri o banco: os leitores reais são exatamente esses 6; todo o resto só insere). É o
    comentário dentro do código que é a versão incompleta — e é ele que a próxima pessoa vai ler ao mexer na função.

- **m6. A paridade do `ob_tick` foi medida três vezes fora da janela.**
  - **Onde:** `2_task.md:165-166`, `../../README.md:2099` e o bloco novo do `INDEX.md`.
  - **O que acontece:** 01:38, 02:12 e a minha reconferência às 02:30 UTC dão todas `processed 50, out_of_window 50`.
    Nesse horário **tudo** sai `out_of_window`, então a corrida exercita o portão de janela e mais nada — não toca fila,
    preparo nem despacho. Contadores idênticos ali são um teste fraco, não uma prova de não-regressão.
  - **A prova forte existe e é melhor:** nenhuma das quatro migrations toca o `ob_tick` (conferi os objetos citados nos
    `statements` de cada uma). Vale trocar a redação para citar isso, e deixar a paridade de dry-run **dentro da
    janela** como conferência da 5.0, que é quando o corpo muda de verdade.

- **m7. A asserção 43 da `017` promete mais do que confere.**
  - **Onde:** `../../017_…test.sql:430-438`, "nenhuma cota/balde existente mudou".
  - **O que ela faz:** confere o `column_default` de 4 colunas e a **existência** de 3 (`action_tokens`, `read_tokens`,
    `burst_per_tick`). Não vê tipo, `NOT NULL`, nem valor das linhas. Pega o que importa (mudança de default), mas o
    nome sugere uma varredura que não existe.

- **m8. Duas asserções da `019` passariam por caminho frouxo.**
  - **42** (`:357-358`) usa `v_n >= 5`: um evento repetido cobre a ausência de outro. Amarrar por `count(distinct
    event_type) = 5` fecha.
  - **44** (`:365-370`) confere `total_emailed/replied/opened = 0` numa campanha que **nunca** teve e-mail — passaria
    igual se o funil não enxergasse linha nenhuma. A 42 cobre o outro lado à parte, então o par funciona; amarrar a 44
    à contagem bruta de atividades da campanha (`> 0`) tornaria a asserção autossuficiente.

- **m9. O trigger confere presença de idioma, não validade.**
  - **Prova:** `T6 ligar com content.language = 42 (numero) => PASSOU`. (`"   "` e `null` são corretamente recusados —
    `T7`/`T8`.)
  - **Impacto:** baixo hoje, porque quem monta o passo é a skill. Mas o #128 diz "só sai numa língua que alguém
    escolheu", e `42` satisfaz a letra. Se valer a pena, `s.content->>'language' ~ '^[a-z]{2}(-[A-Z]{2})?$'`.

- **m10. `done` + transição inválida sai como no-op, não como erro.**
  - **Onde:** `../../019:262-267` — a guarda de `done` roda **antes** da tabela de transições, então `done → ready`
    volta `noop:true, motivo:'done_e_terminal'` em vez de levantar. É coerente com a decisão 3 (não transformar corrida
    benigna em incidente), mas engole também o caso que é bug puro de chamador. Se for de propósito, vale uma linha no
    comentário da função.

- **m11. O limite do #128 é mais largo do que o texto descreve.**
  - **Prova:** `T4 passo de comentario SEM idioma criado com a chave ja ligada => chave continua t` e
    `T5 idioma REMOVIDO de um passo com a chave ligada => chave continua t`.
  - **O que muda:** o contrato fala em passo "criado **depois**". Vale também para **editar** um passo existente
    tirando o idioma, e para uma **sequência nova inteira**. Mesma classe, mesma mitigação (a guarda da 5.0) — é só
    uma palavra no texto.

- **m12. A 2.0 já está marcada `[x]` antes deste review.**
  - **Onde:** `tasks.md:13-15`.
  - **O que a própria `tasks.md:60-62` manda:** "Ao concluir: rodar o agente `task-reviewer` e **tratar o review**,
    marcar a tarefa aqui". Formalmente, a marcação vem depois de tratar. Como há mudanças solicitadas, a linha precisa
    voltar a `[ ]` ou ganhar a ressalva até C1, M1 e M2 serem resolvidos.

## ✅ Destaques Positivos

- **O espelho é honesto e eu consegui provar isso por hash.** Os três corpos de função batem **byte a byte** com os
  blocos `$fn$` dos arquivos (`d52199bf…`, `518dba78…`, `6837d583…`). A divergência de dois comentários inline foi
  achada, corrigida com uma migration própria e registrada com o nome do que é — "Espelho honesto". É o padrão certo.
- **Os placares reproduzem a partir do byte exato do arquivo salvo.** Rodei cada suíte dentro de um envelope que
  imprime o `md5` do texto executado; os três coincidem com o `md5` do arquivo em disco. O risco que o #90/#110
  descreve está fechado por construção, não por confiança.
- **A separação da `018` foi a decisão certa e está justificada no arquivo.** Mudança de schema em duas tabelas vivas
  não enterrada no meio de um arquivo de objetos novos, com o aviso em caixa alta no topo. Barato de fazer, caro de
  não ter feito.
- **Os CHECKs `acted_account`/`acted_post` são reais, são load-bearing e a suíte os prova pelo nome.** O raciocínio
  está certo (`NULL` não colide com `NULL`) e ir além da spec aqui foi o julgamento correto — sem eles o RF-27 cairia
  justamente no caso em que alguém esqueceu de preencher. As asserções 21, 22 e 23 (com a visita como exceção rotulada)
  são exemplares.
- **A reserva é mesmo atômica, e o caminho do INSERT puro tem guarda equivalente.** O `on conflict … do update … where`
  reavalia as duas guardas contra o valor já gravado pela transação concorrente, e o `DO UPDATE` trava a linha mesmo
  quando o `WHERE` reprova — é isso que serializa. Conferi os dois ramos com linha de uso pré-existente:
  teto cheio → `cap`, reserva recente → `spacing`, `last_reserved_at` nulo → `ok`, teto baixado a quente abaixo do
  contador → `cap`.
- **A precedência de `cap` sobre `spacing` está certa, e teto zero sai como `cap`.** `greatest(ledger, reservas)` não
  subestima linha escrita por fora, e a classificação depois da recusa lê o contador fresco. Teto zero não passa nem
  pelo `WHERE` do INSERT nem pelo do `DO UPDATE`, e cai na classificação como `cap` — a parada de emergência nunca é
  confundida com "espere 3 minutos".
- **A leitura de `s.active` fora da escrita é aceitável, e por um motivo concreto:** a janela é de microssegundos
  dentro da mesma transação, e nem `active` nem o teto são a última barreira — a `techspec.md:177` manda a edge
  reconferir campanha, matrícula e chave imediatamente antes de tocar o LinkedIn, porque o `pg_net` drena depois (#69).
  Trazer `active` para dentro do `WHERE` só moveria a corrida de lugar.
- **O fuso da conta não tem buraco na prática:** as 13 contas reais resolvem `li_market_config` (10 `us` →
  `America/New_York`, 3 `br` → `America/Sao_Paulo`), e o `lower(s.market)` no join cobre variação de caixa (conferido
  com `market = 'BR'`).
- **O trigger cobre mais do que a suíte testa:** ele também barra `INSERT` de campanha nova já com a chave ligada em
  `active` **e** em `draft` — o que é justamente o gotcha do `CLAUDE.md` da raiz ("draft não para de enviar"). Vale
  virar asserção, porque hoje é comportamento não coberto.
- **A decisão de o trigger escutar só a coluna da chave está certa e bem argumentada:** pôr `status` na lista colocaria
  uma função nova no caminho de escrita de `UPDATE ob_campaigns SET status='paused'`, que é a parada de emergência do
  motor.
- **O inventário do contrato #130 está completo.** Varri o banco atrás de tudo que cita `ob_activities` (19 objetos) e
  separei leitura de escrita: os leitores reais são exatamente os 6 da tabela do contrato, incluindo o
  `ob_lead_history_v`, e nenhum dos outros 13 lê — só insere. Contrato conferido, não aceito.
- **A blindagem por prefixo (`020`) é o escopo certo:** as 8 funções `ob_li_*` estão cobertas, e a que a 4.0/5.0/6.0
  criarem já nasce dentro da guarda. Os canários (07–10) provam que o detector acusa, e a exceção de função de trigger
  é rotulada e tem canário próprio.
- **Sem resíduo, de verdade, e verificado por contagem:** três tabelas vazias, zero conta/mercado/campanha/lead
  sintético, zero evento novo, zero campanha com a chave ligada, 13 contas reais todas nos tetos padrão, e zero
  apontamento novo no Security Advisor.
- **Os três defeitos que as suítes pegaram foram registrados com o diagnóstico, não com a correção.** O
  `ob_sequences.version` que só aceita `A`/`B` ("a spec não dizia, o banco venceu"), a asserção que violava dois CHECKs
  no mesmo INSERT e o `limit 1` que leu o fixture anterior — os três com o porquê. É o registro que evita repetir.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (SQL em inglês nos identificadores, docs e comentários em pt-BR, `snake_case`) | ✅ |
| `supabase-postgres-best-practices` (índices únicos parciais, CHECKs nomeados, FKs indexadas, RLS, `security definer` com `search_path`) | ✅ |
| TypeScript/Node.js | N/A (a tarefa não tem edge) |
| REST/HTTP | N/A |
| Logging (`payload` truncado, nunca derruba a escrita) | ✅ |
| React | N/A |
| Testes | ⚠️ (109/109 reproduzidos do byte salvo; mas M4 — três recusas provadas pelo mesmo SQLSTATE — e casos negativos ausentes: M6, m2, m8) |
| `CLAUDE.md` raiz (banco como fonte da verdade, só `pbvjsixlqnuzcnqahbxu`, MCP, simulação antes de mutar, criar `paused`) | ✅ |
| `engajamento/CLAUDE.md` (Supabase-native, RPC como API, suíte que aborta com `raise`) | ✅ |
| Contratos do motor (#2, #13, #16, #18, #48, #54, #67, #117, #124) | ✅ |
| Contrato #109 (cada CHECK conferido pelo nome) | ⚠️ (respeitado nos CHECKs; **violado** nas recusas do trigger e na FK da 38 — M4) |
| Contratos #90/#110 (placar tem de ser do arquivo salvo) | ✅ (reproduzido com `md5` do texto executado) |

## Recomendações

1. **(Bloqueia o fechamento da 2.0)** Corrigir **C1**: congelar `action` e a identidade na criação, congelar
   `unipile_account_id`/`post_id` depois da reserva, e tirar `action` da lista do `UPDATE`. Três asserções novas na
   `019`, com `c_total` atualizado.
2. **(Bloqueia o fechamento da 2.0)** Fechar **M1**: `discarded`/`skipped` só a partir de `ready` quando
   `action = 'comment'`. Se a 4.0 precisar do caminho "post sumiu", que ele entre como transição nomeada — **decisão
   com a Karime**, na mesma conversa da regra do 422 que ficou pendente no review da 1.0.
3. **(Bloqueia o fechamento da 2.0)** Resolver **M2**: ou o patch passa a ser gravado no no-op, ou existe uma transição
   que alcance `watch_until`/`next_watch_at` numa linha `done`. Sem isso a 6.0 começa tendo de escolher entre quebrar o
   #16 e mudar esta função — e a segunda opção é mais barata agora do que lá.
4. **(Antes da 4.0, decisão registrada)** Fechar **M3**: `failed` é desistência daquele post, nunca erro transitório de
   conta; falha de conta **adia**. Virar contrato, porque é o que decide se um 429 queima um post para sempre.
5. **(Junto com 1–3)** Corrigir **M4**: trazer `message_text` para o `_t17_falha` e amarrar as asserções 46, 47 e 48 a
   um trecho distintivo da mensagem; travar o nome da constraint na 38.
6. **(Edição de texto)** Completar **M5** no contrato #128 e no comentário da coluna: desligar a chave é irreversível
   para aquela campanha.
7. **(Decidir e aplicar)** **M6**: ou o CHECK de motivo no descarte, ou tirar a promessa do cabeçalho da `017`.
   Qualquer um dos dois; o que não pode ficar é o texto afirmando uma auditoria que o esquema não faz.
8. **(Edições pontuais)** m1 (13 CHECKs), m4 (cabeçalho da `019`), m5 (comentário dos leitores), m6 (redação da
   paridade do `ob_tick`), m11 (largura do limite do #128).
9. **(Endurecer as suítes, sem pressa)** m2 (CHECK de `uncertain`), m8 (asserções 42 e 44), e virar asserção o que hoje
   só eu conferi: trigger no `INSERT` com `active` e com `draft`, e os dois ramos do `on conflict` da reserva.
10. **(Depois de tratar)** Remarcar a 2.0 em `tasks.md` (m12) e só então seguir para a 3.0.

## Veredito

**MUDANÇAS SOLICITADAS.** O trabalho de fato está sólido — o esquema é bem pensado, os dois CHECKs além da spec são o
julgamento certo, a reserva é genuinamente atômica nos dois ramos, a blindagem por prefixo é o escopo certo, e a
disciplina de espelho e de placar é exemplar (os três `md5` batem, os três placares reproduzem do byte salvo). Nada
disso está em produção e nada quebrou: "produção inalterada", "inerte" e "sem resíduo" se sustentam, e por prova mais
forte do que a registrada.

O que impede fechar é que **três garantias centrais da feature não existem ainda**, e as três moram na mesma função:

- **C1 e M1** — o critério de sucesso da própria tarefa ("a mesma conta não consegue curtir nem comentar duas vezes a
  mesma publicação"), o RF-27 e o contrato #129 são **falsos hoje**, e o caminho para quebrá-los é o escritor único,
  que é a peça desenhada para impedi-los. Provei os dois em transação desfeita: um `patch` de `action` e uma transição
  `queued → discarded` liberam a vaga do comentário.
- **M2** — o único escritor não tem como gravar o agendamento da `watch` numa linha `done`. A 6.0 começa travada, e o
  `2_task.md` não registra essa pendência.

Respondendo direto ao que você pediu:

- **As afirmações do `2_task.md` são verdadeiras**, com uma correção numérica (13 CHECKs, não 11) e uma ressalva de
  método (a paridade do `ob_tick` foi medida três vezes fora da janela; a prova que vale é que nenhuma migration tocou
  o `ob_tick`). Os três placares são reais e reproduzem do arquivo salvo — conferi por `md5` do texto executado, não
  por confiança.
- **As vagas não garantem o RF-26/RF-27**, e o buraco não é o `NULL` que você já fechou: é a **mutação**. Os CHECKs
  `acted_account`/`acted_post` impedem a linha de escapar por omissão, mas nada impede a linha de **sair do predicado
  do índice** — trocando `action`, ou indo para `discarded`/`skipped` depois do disparo. Você fechou a porta e deixou a
  janela.
- **A máquina de estados bate com a spec para a 4.0 e a 5.0**, e a recusa de `failed`/`discarded`/`skipped` como
  terminais está certa. Mas a **6.0** precisa de uma transição que você recusou sem perceber — e o que a recusa não é a
  tabela de transições, é o no-op de transição repetida, que joga o patch fora.
- **A reserva está correta.** A atomicidade se sustenta nos dois ramos, o caminho do INSERT puro tem guarda equivalente
  via reavaliação do `DO UPDATE`, `cap` antes de `spacing` está certo (e é o que faz teto zero ser parada de
  emergência), e ler `s.active` fora da escrita é aceitável porque não é a última barreira.
- **Duas classes de asserção fraca sobrevivem:** as três recusas do trigger provadas pelo mesmo SQLSTATE (o `_t17_falha`
  não devolve a mensagem, ao contrário do `_t19_erro`), e os casos negativos que nunca são exercidos (descarte sem
  motivo, `uncertain` fora do comentário).
- **Os contratos #127, #129 e #130 estão corretos** — o #130 eu reconferi varrendo o banco e ele está completo,
  inclusive com o `ob_lead_history_v` que o comentário dentro do código omite. O **#128 afirma de menos**, não de mais:
  falta que desligar a chave é porta de mão única.
- **O RF-19/RF-38: o trigger cobre o que promete e um pouco mais** (também barra `INSERT` com `active` e com `draft`).
  O limite que você registrou **não é mais grave** do que o texto diz — é só um pouco mais largo: vale também para
  idioma removido de um passo existente e para sequência nova inteira. E `content.language = 42` passa, porque a
  conferência é de presença, não de validade.

**Próximos passos:** tratar C1, M1, M2 e M4 (as três primeiras são o que impede fechar; M4 é a suíte que deveria ter
pego); levar M3 e a regra do 422 para a Karime como uma decisão só, antes da 4.0; aplicar as edições de texto (M5, M6,
m1, m4, m5, m6, m11); rodar as três suítes de novo com o `c_total` atualizado; e só então remarcar a 2.0 em `tasks.md`.
A 3.0 começa com nova autorização.
