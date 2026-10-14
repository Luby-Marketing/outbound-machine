# Tarefa 6.0: Leitura das respostas aos comentários

## Visão geral

Acompanhar por 14 dias a thread de cada comentário publicado e registrar quando o lead responde (RF-39). A resposta
avisa no Discord uma única vez e aparece no status, mas nunca é respondida e não conta como resposta para a campanha
(RF-40). É daqui que sai a métrica principal do PRD: a taxa de resposta ao comentário.

Entregas:
- a ação `watch` na edge `ob-li-engage`;
- as transições de resposta no `ob_li_record_engagement`;
- a função `ob_li_comment_watch` e o cron de mesmo nome;
- o template `discord_template_comment` em `li_market_config`.

<skills>
### Conformidade com skills

Não há `.claude/skills` no repositório. Aplicáveis, entre as skills disponíveis:

- **`supabase`** — `pg_cron`, `pg_net`, `deploy_edge_function` e logs.
- **`supabase-postgres-best-practices`** — função de agendamento e índice parcial para as checagens devidas.
- **`context7`** — listagem de comentários da Unipile v1 com `comment_id`.
- **`outbound-campaigns:motor-outbound-base`** — padrão de aviso no Discord do motor.
</skills>

<requirements>
**Detecção e registro**
- Resposta do lead é o item listado pelo `comment_id` cujo autor é o `provider_id` do lead. Resposta de terceiro, ou da
  própria conta, é ignorada.
- O ledger guarda só ids e horários da resposta. O texto da resposta não é gravado em tabela nenhuma (LGPD, decisão
  da spec): ele só existe no aviso do Discord.
- `ob_li_record_engagement` ganha as transições de resposta: resposta recebida, aviso reivindicado, aviso desfeito e
  comentário sumido. Na transição `done` de comentário, passa a agendar a primeira leitura. Continua o único escritor
  (#16).

**Agenda**
- Leituras em +2 h, 6 h, 1, 2, 4, 7, 10 e 14 dias depois do `done`, só com a janela da conta aberta.
- Uma leitura reservada por checagem (`ob_li_reserve_read`). Falta de token mantém a checagem devida (#61).
- O acompanhamento termina com a resposta do lead, com o fim do `watch_until` ou com o comentário sumido.
- Dry-run sem escrita (#55).

**Discord**
- **Canal:** o `discord_webhook_url` do mercado da conta (`li_senders.market`), o mesmo que as respostas de LinkedIn já
  usam (RF-40). Conferido na `unipile-webhook` v30 em 2026-09-15. `br` e `us` são canais diferentes.
- **Conteúdo (decisão de 2026-09-15):** segue o padrão das notificações de resposta que já existem (`discord_template`
  do LinkedIn e `discord_template_email` do e-mail). O aviso leva o **texto do nosso comentário** e o **texto da
  resposta do lead**, além de campanha, conta, lead, empresa, perfil e link do post.
- **Template:** o novo `discord_template_comment` usa os placeholders do `discord_template` (`{who}`, `{text}`,
  `{sender}`, `{campaign}`, `{market}`, `{company}`, `{linkedinUrl}`, `{senderText}`), com `{text}` = resposta do lead e
  `{senderText}` = nosso comentário, mais um placeholder para o link do post. A mensagem é cortada no limite do Discord,
  como no padrão.
- Como no padrão, só a primeira resposta do lead gera aviso.
- O texto da resposta vem da leitura da thread no momento do aviso. Se o POST falhar, a retentativa relê a thread em vez
  de guardar o texto.
- **Entrega única**, mais forte que o padrão, que é só best-effort: reivindicar `reply_notified_at` antes do POST e
  desfazer só o que não saiu (#82, #95); `fetch` com `try/catch` e timeout (#92).

**Não é resposta da campanha**
- Nada de `ob_stop_on_reply`, `messages_received` ou evento lido pela supressão (#35).
- O evento `li_comment_reply_received` em `ob_activities` não é lido como resposta por ninguém.

**Cron**
- `ob_li_comment_watch` em `37 * * * *`, livre em 2026-09-14 (conferido em `cron.job`).
- Antes de fixar o minuto, medir quando o `pg_net` drena essas chamadas em relação às do `ob_tick_linkedin` (minutos 35
  e 45) e às do `ob_eng_tick` (minuto 39), nas mesmas contas. Minutos diferentes no cron não garantem tráfego
  escalonado.
- Blindagem (#117). A parada de emergência `cron.unschedule('ob_li_comment_watch')` fica documentada.
</requirements>

## Subtarefas

- [x] 6.1 Escrever o `discord_template_comment` de `br` e `us` no padrão dos templates de resposta existentes. *(Semeado
  igual nos dois mercados; o padrão da edge é o mesmo texto, conferido pela Node e pela `029`.)*
- [x] 6.2 Migration: template por mercado, transições de resposta, agendamento na transição `done` e
  `ob_li_comment_watch`. *(`029`, aplicada como `ob_li_comment_watch_v1` e, com o review, como
  `ob_li_comment_watch_v2_review`; `statements` = arquivo `ca0474e0…`.)*
- [x] 6.3 Ação `watch` na edge, com testes; publicar a nova versão e atualizar o snapshot. *(v5 e, com o review, v6;
  publicado = arquivo `04cf3aa0…`; Node 166/166 e 65/65 mutantes.)*
- [x] 6.4 Medir a drenagem do `pg_net` e agendar o cron. *(Medição nos logs das edges; `030`, cron em `37 * * * *`.)*
- [x] 6.5 Suítes e prova real da detecção. *(`029` 47/47 com 13/13 mutantes, `019` 50/50, `020` 14/14, `024` 53/53,
  `027` 25/25; detecção real pela conta da Karime.)*
- [x] 6.6 `INDEX.md` com o cron novo, parada de emergência no runbook e contratos. *(`INDEX.md`, `ALERTAS-MOTOR-RUNBOOK.md`,
  contratos #151–#157 e a tabela de testes no `README.md`.)*

## Detalhes de implementação

Ver `techspec.md` § "Endpoints da API" (`watch`), § "Pontos de integração" (Discord), § "Ordem de construção" (item 6)
e § "Monitoramento e observabilidade". O formato do aviso segue o da `unipile-webhook` publicada e o de
`../../../fase2/li_market_config_discord_template_email.sql` (template por mercado e placeholders). O molde de entrega
única, com reivindicação e desfazer, é a `../../../fase2/ob-engine-alert.index.ts` (#82, #92, #95). **Não reproduzir a
implementação aqui.**

## Critérios de sucesso

- Resposta do lead registrada e avisada exatamente uma vez, mesmo com retentativa e falha parcial do Discord.
- Resposta de terceiro nunca registra nem avisa.
- Nenhuma matrícula para, é suprimida ou muda de status por causa de resposta a comentário.
- O aviso traz o texto do nosso comentário e o da resposta, e nenhum texto de resposta fica gravado em tabela.
- A leitura não disputa o limite por segundo com o tick de LinkedIn, e a medição fica registrada.

## Testes da tarefa

- [x] **Testes unitários** (Node, suíte da `ob-li-engage`) — resposta do lead detectada pelo autor; resposta de terceiro
  e da própria conta ignoradas; comentário sumido; aviso renderizado com o texto do comentário e o da resposta, cada
  placeholder preenchido e dentro do limite do Discord; texto da resposta fora de qualquer escrita de banco e de log;
  retentativa relê a thread; reivindicação antes do POST; `fetch` que lança desfaz a reivindicação; lote parcial desfaz
  só o que não saiu; timeout; 401/403 global grita. *Review:* leitura provada sem resposta grava `watch_read`; falha fora
  da leitura (grito de outro item, orçamento, exceção) não escreve nada na última checagem; aviso de comentário sumido,
  conta inativa ou lead sem `provider_id` sai sem reler; 429 da Unipile para só a conta; tetos de 120 s (página) e 140 s
  (reivindicação); 1 s entre POSTs e uma nova tentativa no 429 do Discord; aviso abandonado não sai.
- [x] **Testes unitários** (banco) — agenda de checagens com horários explícitos (o `now()` fica congelado na transação,
  #91); janela pelo fuso da conta; leitura reservada por checagem e checagem que continua devida sem token; fim por
  resposta, prazo ou comentário sumido; transição repetida sem segundo aviso; dry-run sem escrita. *Review:* a última
  checagem volta em 1 h até 2 vezes e só a leitura provada a encerra; opt-out encerra a checagem e abandona o aviso;
  aviso vencido fica carimbado; o lote conta só o que sai (55 checagens de mercado fechado na frente); segredo ausente
  nos dois modos; recarga do balde no dry-run; runner de mutantes da `029`.
- [x] **Testes de integração**
  - o corpo que `ob_li_comment_watch` enfileira alimenta `ob_li_record_engagement` com o mapeamento da edge (#108);
  - inventário provando que nenhum leitor de `ob_activities`, de `messages_received` ou da supressão trata
    `li_comment_reply_received` como resposta;
  - matrícula sintética segue `active` depois de uma resposta ao comentário;
  - cron agendado, com execuções `succeeded` (a primeira às 14:37:00, 55 ms, conferida pelo review; a das 15:37:00, 22 ms,
    já com a função do review), e medição da drenagem registrada. Com o ledger vazio, elas provam que a função roda pelo
    cron, não o caminho com leitura;
  - detecção real sobre a resposta da Karime ao comentário da conta do Rodrigo, no teste inverso da 1.0
    (post `urn:li:ugcPost:7429868623978020864`, comentário `7505725928765984768`, resposta `7505726583668842496`; o
    comentário da Karime no post do Rodrigo não tinha resposta em 2026-09-15), por sonda temporária e sem ledger. A
    leitura sai pela conta da Karime (`active=false`); ler pela conta do Rodrigo, que é viva, é desvio e exige autorização;
  - aviso de teste com os dois textos postado nos canais `br` e `us`, só com autorização (resposta 204 esperada).
- [ ] **Testes E2E** — a resposta a um comentário real entra no acompanhamento da piloto (10.0).

## Arquivos relevantes

- `techspec.md` § "Endpoints da API", § "Pontos de integração" e § "Monitoramento e observabilidade".
- `1_task.md` — ids do comentário e da resposta de teste.
- `../../../fase2/webhook-recebimento-RUNBOOK.md` § "Notificação Discord de resposta" e
  `../../../fase2/li_market_config_discord_template_email.sql` — o padrão de aviso de resposta.
- Edge `unipile-webhook` publicada (v30 em 2026-09-15) — template e placeholders do aviso de resposta de LinkedIn.
- `../../../fase2/ob-engine-alert.index.ts` e `../../ob-engine-alert.unit.test.mjs` — entrega única no Discord.
- `../../../fase2/ALERTAS-MOTOR-RUNBOOK.md` — onde documentar a parada.
- `../../README.md` — contratos #35, #55, #61, #82, #91, #92, #95 e #108.
- **A criar:** `../../0NN_ob_li_comment_watch.sql` e `.test.sql`; nova versão de
  `../../edge-functions/ob-li-engage/index.ts` e da suíte Node.
- **Criados:** `../../029_ob_li_comment_watch.sql` + `.test.sql` + `.mutantes.py` (review) ·
  `../../030_ob_li_comment_watch_cron.sql` · `../../ob-li-engage.watch-bodies.json`. **Alterados:**
  `../../edge-functions/ob-li-engage/index.ts` (v5, v6) · `../../ob-li-engage.unit.test.mjs` (119–144, 116a, 116b, 117b) ·
  `../../ob-li-engage.mutantes.mjs` (25 da `watch`) · `../../019_ob_li_engagement_funcoes.test.sql` (asserção 23) ·
  `../../024_ob_li_engage_adiamento.test.sql` (27) e `.sql` (nota do cabeçalho) ·
  `../../020_ob_li_funcoes_blindagem.test.sql` (14) · `../../027_ob_tick_ramo_engajamento.test.sql` (24) ·
  `../../README.md` (#151–#157) · `techspec.md` (linha da `watch` e nota do review) · `tasks.md` (decisão 12) ·
  `8_task.md` (m7) · `../../../INDEX.md` · `../../../fase2/ALERTAS-MOTOR-RUNBOOK.md` (parada e consultas).

---

## Resultado (2026-09-17)

**Status: concluída, com o review tratado.** O acompanhamento das respostas está no banco, na edge e no cron, igual aos
arquivos, e todas as suítes passam a partir deles. **Inerte na prática:** o ledger está vazio e a chave
`li_engagement_steps` segue `false` em toda campanha, então o cron roda e não acha comentário para ler.

### O que está no ar

| Peça | Espelho | Estado |
|---|---|---|
| Migration `ob_li_comment_watch_v1` (`20260917133238`) | `029_ob_li_comment_watch.sql` (primeira versão) | Aplicada; substituída pela de baixo |
| Migration `ob_li_comment_watch_v2_review` (`20260917152046`) | `029_ob_li_comment_watch.sql` | **Aplicada**, `statements` = arquivo (`ca0474e0…`). Escritor v4 `5b6e81ff…`, `ob_li_comment_watch` `1fe63368…` (normalizados), template igual em `br` e `us` (`7a9b51ae…`), índice `idx_ob_li_eng_reply_unnotified` |
| Migration `ob_li_comment_watch_cron_v1` | `030_ob_li_comment_watch_cron.sql` | **Aplicada**. Cron `ob_li_comment_watch` (jobid 64) em `37 * * * *`: 14:37:00 `succeeded` (55 ms) e 15:37:00 `succeeded` (22 ms, já com a função do review). O arquivo difere dos `statements` só em dois comentários do cabeçalho (review m5) |
| Edge `ob-li-engage` **v6** | `edge-functions/ob-li-engage/index.ts` | publicado = arquivo (`04cf3aa0…`, 117.815 bytes). Smoke: 401, `400 watch_exige_engagement_ids`, `watch` de id inexistente sem chamada externa |
| Sonda `ob-li-engage-probe` | — (scratchpad) | recriada duas vezes e de volta a **lápide v7 (410)**. **Apagar pelo painel** |

A primeira aplicação da `029` abortou sem mudar nada: `unknown || "char"` na guarda (o mesmo tropeço da `027`). Corrigido
com `::text` no arquivo e reaplicado.

### Decisões desta tarefa

1. **A agenda é do escritor único, e avança no disparo; a última checagem só termina com leitura provada** (#151). O
   cron reserva a leitura e grava `watch_dispatched`, que leva `next_watch_at` ao próximo horário da agenda depois de
   agora; checagens vencidas juntas (fim de semana) viram uma leitura só. Leitura que falha no meio da agenda não volta:
   a próxima lê a thread inteira. **A última** fica devida de novo em 1 h, até 2 vezes, a cada despacho, e só o
   `watch_read` da edge (leitura provada sem resposta) a encerra (review M1).
2. **Uma chamada por conta, com `engagement_ids`** (#152, #153). A spec escrevia `engagement_id`. O lote por conta faz
   as leituras da mesma conta saírem em sequência dentro da edge, e dá o "desfazer só o que não saiu" do #95 ao pé da
   letra. **No máximo 10 por conta por execução** (eram 5; review m2).
3. **O cron não olha status de campanha nem a chave** (#152). O comentário já é público, e ler a thread não é ato no
   LinkedIn. Uma campanha pausada continua avisando resposta, e desligar a chave não para a leitura. Para parar o
   acompanhamento, `cron.unschedule`.
4. **Retentativa do aviso por até 3 dias, só em mercado com webhook, relendo a thread** (#152, #154). Sem texto guardado,
   cada retentativa custa uma leitura; o prazo e o filtro de webhook limitam esse custo. **Passado o prazo, o aviso fica
   carimbado** (`reply_abandoned prazo`), e **comentário sumido ou conta inativa avisam sem reler** (review m1).
5. **Sem o fallback de env para o webhook** (#154). O cron decide pelo banco se há canal antes de gastar leitura; um
   canal só em env seria invisível para ele.
6. **Prazo de desistência: 3 dias depois do `watch_until`** (`watch_expired prazo`). Cobre um fim de semana inteiro para
   a leitura dos 14 dias.
7. **`allowed_mentions` vazio no aviso** (#154). Um "@everyone" escrito pelo lead não chama o canal inteiro. É mais que
   o padrão das respostas, que não protege.
8. **Minuto 37 confirmado pela medição** (#152). O dreno do `pg_net` 0.19.5 sai em segundos: o tráfego de cron de
   LinkedIn das edges termina até :x5:12 e recomeça em :x9:00.
9. **O lote do cron conta só o que sai** (review m2, #152), com varredura de até 1000 linhas por fila.
10. **Tetos de tempo na `watch` abaixo dos 150 s do plano Free** (review m3, #153): item até 100 s, página até 120 s,
    reivindicação do aviso só com o POST cabendo até 140 s. **429 da Unipile para só a conta**; **1 s entre POSTs** e uma
    nova tentativa num 429 curto do Discord (review m1).
11. **O dry-run também confere o segredo** (review m5, #152): `ok:false` quando o real não sairia.
12. **Opt-out encerra o acompanhamento e o aviso pendente** — **decisão da Karime** no review (m6; decisão 12 de
    `tasks.md`, #157).

### Review (`6_task_review.md`): aprovado com observações, e o que foi feito

| Achado | Tratamento |
|---|---|
| **M1** a última checagem só se repetia quando a edge viva lia e falhava; `pg_net`, edge fora do ar, orçamento, grito de outro item e exceção perdiam a resposta dos últimos dias, e o ledger não separava "lido" de "nunca lido" | **Corrigido (correção completa)** na `_v2_review` e na v6. O despacho da última checagem a deixa devida em 1 h, até 2 vezes, e encerra como `sem_leitura_provada` no terceiro; a edge grava `watch_read` na leitura provada sem resposta, que encerra como `agenda_cumprida`; `watch_retry` saiu do escritor e da edge; `watch_leituras` virou `watch_despachos`. Asserções 05–10 e 30 da `029` (E1 do review reproduzido e corrigido), cenários G `watch_ultima_leitura_nao_provada` e `watch_ultima_leitura_provada`, Node 130, 137 e 138, mutantes M1 e M2 da `029` e o da edge |
| **m1** aviso de conta inativa sumia em silêncio; comentário sumido relia a cada retentativa; rajada no webhook | **Corrigido:** `notify` com comentário sumido, conta inativa ou lead sem `provider_id` posta sem reler, dizendo por quê, e o cron não reserva leitura nem olha a janela para esses; aviso vencido vira `reply_abandoned prazo`; 1 s entre POSTs e uma nova tentativa num 429 do Discord com `retry_after` ≤ 5 s. Asserções 17, 20, 27, 28 e 31; Node 139, 140, 143 e 144; mutantes M10 e M13 da `029` e cinco da edge |
| **m2** `LIMIT` antes dos filtros (cabeça de fila) e capacidade abaixo da agenda com 5 por conta | **Corrigido:** o lote conta só o que sai, com varredura própria, e 10 por conta. Asserção 21 (55 checagens de mercado fechado na frente não seguram as 18 que saem) e mutantes M8 e M11. **Capacidade registrada no #152** (simulação: 8 comentários por dia útil dão 7,5 leituras por comentário e 7,9 h de atraso médio com 10 por conta; eram 5,7 e 29,6 h com 5). A piloto mede |
| **m3** orçamento sem folga para o Discord; 429 da Unipile não parava a conta | **Corrigido:** três tetos (100/120/140 s), claim só com folga, 429 para o lote da conta sem grito. Node 141 e 142, três mutantes da edge. O plano Supabase não foi conferido: os tetos cabem no Free |
| **m4** asserção 30 estreita; cenário G `so_terceiros` vazio; recarga sem teste; 19 com contadores globais; cabeçalho só com o :37; lacunas; sem runner da `029` | **Corrigido:** inventário invertido em todos os schemas, com canários e exceção nomeada (36); `so_terceiros` agora grava `watch_read`; recarga do balde (20, 24, mutante M7); cabeçalho com :x5, :x9 e :37 e a instabilidade da 24 com linha travada registrada; segredo ausente (23, mutante M6); Node do orçamento, do grito e da exceção com a última checagem (138) e do `notify` com comentário sumido e Discord falhando (139); **runner `029_ob_li_comment_watch.mutantes.py`**, 13/13. **Fora, registrado:** trava consultiva (exige duas sessões), `secret_lookup_failed` e `nao_devida` (inalcançável com a linha travada) |
| **m5** docs que afirmavam mais que o banco | **Corrigido:** execuções do cron registradas (14:37:00, 55 ms; 15:37:00, 22 ms); `INDEX.md` (linha 78, bloco da 6.0 e linha da edge: a `watch` não olha a chave); #151 com `watch_despachos`; #152 com as diferenças do dry-run; `030` com "de cron" |
| **m6** o acompanhamento ignorava opt-out | **Decidido pela Karime: parar no opt-out.** Checagem vira `watch_expired opt_out` e aviso pendente, `reply_abandoned opt_out`, sem leitura. Decisão 12 de `tasks.md`, #157, asserções 20 e 27, mutante M9 |
| **m7** falhas do acompanhamento não chegam a ninguém | **Levado à 8.0** (`8_task.md`): condição `li_comment_watch` com os quatro sinais (502 da `watch`, segredo ausente, aviso pendente > 1 h, `sem_leitura_provada`). O runbook ganhou as consultas manuais |

### Medição da drenagem (6.4)

Logs de `function_edge_logs` das 24 h anteriores a 13:10 UTC (início = fim do log − `execution_time_ms`) e
`cron.job_run_details` no mesmo período.

| Fonte | Cron termina | Chamadas chegam à edge | Terminam |
|---|---|---|---|
| `ob_tick_linkedin` (:x5; `unipile-push`, `gen-li-copy`) | até +2,3 s | +0,4 s a +5,5 s | até +11,8 s |
| `ob_eng_tick` (:x9; `ob-eng-scan-posts`, `unipile-push` react) | até +0,6 s | +0,33 s a +0,44 s | até +9,6 s |

Nenhuma chamada **de cron** a edge de LinkedIn entre :x5:12 e :x9:00 (as 4 de `gen-li-copy` às 20:36 de 16/09 foram
`curl` manual). O smoke da v5 confirmou: pedidos enfileirados às 13:48:31 responderam no mesmo segundo.

### Prova real (6.5)

- **Detecção** (sonda v1, pela conta da Karime, `active=false`, 2 leituras GET):
  - a resposta `7505726583668842496` ao comentário `7505725928765984768` foi achada como do lead, com `date`
    `2026-09-15T20:37:47.204Z` e `thread_id` igual ao comentário;
  - os três controles negativos deram nulo: quem comentou no lugar do lead, lead igual à conta e id inexistente;
  - o comentário da Karime no post do Rodrigo (`7505719191321317378`) segue sem resposta, com leitura provada;
  - o aviso renderizou com os dois textos, 386 caracteres e nenhum placeholder cru.
- **Aviso de teste nos canais** (sonda v2, **autorizado pela Karime antes do disparo das 14:10 UTC**, com os textos reais relidos e a
  campanha "TESTE da tarefa 6.0 - ignorar"): **204 em `br` e em `us`**, template lido do banco, 539 caracteres, os dois
  textos presentes.
- **As sondas eram trechos verbatim da produção:** 13 blocos na v1 e 19 na v2, cada um provado como substring exata do
  `index.ts` v5. A guarda só deixava GET na Unipile e no PostgREST e POST nos dois webhooks. Nada foi gravado.
- **As 4 leituras passaram fora do balde de leitura:** a conta da Karime está inativa e não reserva.
- **A v6 não refez a prova real:** o caminho de leitura e de aviso é o mesmo da v5 (`readReplies`, `pickLeadReply`,
  render e POST), e as mudanças são de agenda, de quando ler e de tempo, cobertas pelas suítes.

### Suítes

Todas do arquivo, pelo envelope com md5 (#90, #110); no review, o envelope confere também o md5 de cada bloco de 25
linhas antes de executar. **Placar final, depois do review e da `_v2_review`:**

| Suíte | Placar | md5 |
|---|---|---|
| `029_ob_li_comment_watch.test.sql` | **47/47** (40 numeradas + 7 cenários de corpos da edge) | `1346d8c4…` |
| `029_ob_li_comment_watch.mutantes.py` | **13/13 pegos**, M0 47/47 | suíte `1346d8c4…` |
| `019_ob_li_engagement_funcoes.test.sql` | **50/50** | `3fe3c860…` |
| `020_ob_li_funcoes_blindagem.test.sql` | **14/14** | `eeaad87c…` |
| `024_ob_li_engage_adiamento.test.sql` | **53/53** | `5d3a6e94…` |
| `027_ob_tick_ramo_engajamento.test.sql` | **25/25** | `8bc26536…` |
| `ob-li-engage.unit.test.mjs` | **166/166** | — |
| `ob-li-engage.mutantes.mjs` | **65/65** | — |

- **A `026` não foi reexecutada:** ela não faz `done` de comentário, não passa chave de acompanhamento nem trunca
  payload, que são os caminhos que o escritor v3 e o v4 mudaram.
- **Um mutante escapou na primeira rodada** ("aviso sem o corte final em 1990"). O teste 122 ganhou o caso que só o corte
  final segura, e o mutante passou a ser pego.
- **No review, a primeira rodada da `029` deu 47/47 com md5 diferente do arquivo.** O envelope por blocos achou o trecho:
  uma edição tinha tirado um espaço do arquivo. O arquivo voltou a ser o texto que passou, e o runner de mutantes rodou
  com o md5 conferido.

**Depois da aplicação do review:**
- resíduo sintético zero, ledger vazio e fila do `pg_net` vazia;
- `LI_PUSH_SECRET` presente no Vault (a asserção 23 o apaga numa subtransação desfeita);
- nenhum evento `li_comment_reply_received`;
- chave `false` em toda campanha;
- nenhum cron com falha nas 3 horas anteriores a 16:02 UTC;
- o Security Advisor não aponta nenhum objeto da 6.0.

### Limites conhecidos (registrados, não corrigidos)

- **Comentário apagado à mão com o post no ar:** o formato da listagem não foi provado. Se vier vazia, o acompanhamento só
  termina no fim da agenda.
- **Entrega única herda os limites do #82:**
  - edge que morre entre o claim e o POST perde aquele aviso (a folga de tempo antes do claim torna isso mais raro);
  - Discord que aceita e cuja resposta se perde pode duplicar na retentativa.
- **Leitura que falha no meio da agenda não é repetida.** A resposta não se perde, porque a checagem seguinte lê a thread
  inteira; só atrasa.
- **A última checagem que falha três vezes termina `sem_leitura_provada`.** Fica visível no ledger, mas sem alerta até
  a 8.0 (m7).
- **Opt-out entre o cron e a edge** (segundos) não é visto, e checagens futuras de lead com opt-out só encerram quando
  vencem (#157).
- **Capacidade:** o balde de leitura é compartilhado com o `ob_tick` e o preparo, e duas contas ativas estavam com ele
  perto de zero em 2026-09-17. A simulação do #152 não modela falta de token; a piloto mede.

### Contratos

#151 a #157 no `README.md` desta pasta; a tabela "Rodar os testes da 6.0" vem logo depois.
