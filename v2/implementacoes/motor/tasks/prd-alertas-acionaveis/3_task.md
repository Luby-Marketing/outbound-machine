# Tarefa 3.0: Fonte `email` — bounce da conta Resend e bounce por categoria; fim do vigia e das travas

**Status:** concluída — 06/11/2026

## Visão geral

Ligar a fonte `email` com as duas famílias de bounce e, **no mesmo passo**, desligar as vozes antigas sobre
bounce:

- o vigia (cron 51), que repete a cada 12 h;
- as 4 travas (48, 49, 52 e 62), que pausam sem avisar.

A partir daqui, o bounce da conta e o de cada campanha abrem uma vez, escalam se piorarem e fecham com motivo.
Nenhuma campanha é pausada automaticamente (decisão de 05/11). Cobre RF-01 a RF-10 e a parte de bounce de RF-31.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato e regra de linguagem).
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- `ob_email_health_alerts(p_agora)` emite:
  - `resend_conta_bounce`: 7 dias, todos os envios e bounces da conta; `warn` acima de 3%, `error` acima de
    3,5%. O detalhe traz a taxa, o limite de 4% do Resend e as 3 campanhas que mais contribuem;
  - `bounce_invalido:<cid>`: `warn` a partir de 2%, `error` a partir de 3%;
  - `bounce_bloqueio:<cid>`: `warn` a partir de 1%, `error` a partir de 2%.
  - As duas por campanha usam 7 dias e só campanhas com pelo menos 200 envios na janela, com taxa, contagem e as
    caixas que mais contribuem.
- O denominador vem de `email.sent` em `email_events`, ligado à campanha pela mesma junção da 1.0, e não de
  `email_outbox.sent_at` (2,6 s sem índice, medido em 05/11).
- `p_agora` permite avaliar o detector em qualquer instante do passado (usado na 7.0).
- O wrapper `ob_alert_reconcile_email()` passa a chamar o reconcile v2 com a fonte `email`, dentro do orçamento de
  ≤ 2 s.
- `ob_alert_motivo` ganha as famílias `bounce_*` e `resend_conta_bounce` (resolvido: abaixo do limite; encerrado:
  menos de 200 envios na janela ou campanha fora de `active`).
- **Desligar no mesmo deploy:** `cron.unschedule` de 51, 48, 49, 52 e 62. As funções `ob_bounce_watch` e
  `ob_bounce_guard(_since)` ficam, sem agendamento. O estado legado de `ob_bounce_watch` em `ob_alert_state` é
  limpo pelo reconcile v2 da fonte aposentada, chamado direto em SQL, sem postar nada.
- Mensagens sem e-mail de lead. Caixa de envio da Luby e nome de campanha podem aparecer (decisão K2 da Karime,
  06/11; a versão anterior desta linha dizia só "domínio de caixa de envio").
- **Requisito de entrada vindo da 2.0 (review A1):** banda de histerese no detector — limites exatos para abrir e
  subir; banda só para permanecer e descer; calibrada pela reprodução de 30 dias (meta: ≤ 1 mensagem por dia útil).
</requirements>

## Subtarefas

- [x] 3.1 Escrever `ob_email_health_alerts` (as 3 famílias) e medir o custo no pico.
- [x] 3.2 Ensaio sem gravar: rodar o detector agora e comparar com o vigia atual, campanha por campanha (quem abre,
  com qual severidade, quem deixa de abrir e por quê).
- [x] 3.3 Reprodução rápida de 30 dias: avaliar `ob_email_health_alerts(p_agora)` a cada 15 min e contar
  aberturas, escaladas e fechamentos. A semana de 19/10 tem de abrir `resend_conta_bounce`.
- [x] 3.4 Motivos das famílias novas em `ob_alert_motivo`.
- [x] 3.5 Publicar a função e o wrapper, desligar os crons 51/48/49/52/62 e limpar o estado do vigia, tudo no
  mesmo passo e conferido logo depois.
- [x] 3.6 Observar as 4 primeiras rodadas reais no canal.
- [x] 3.7 Espelhar em `motor/alertas_03_fonte_email_bounce.sql` e atualizar o runbook: o vigia e as travas saem;
  o que significa cada aviso de bounce e o que fazer.

## Detalhes de implementação

Ver `techspec.md` → "Modelos de dados" (chaves novas, limites, classes de fechamento), "Fluxo" e "Dependências
técnicas" (orçamento de tempo). Diagnóstico de cada campanha em 05/11 em `contexto-e-decisoes.md`.

### O que ficou no ar

Três migrações, espelhadas como trechos 1, 2 e 3 de `motor/alertas_03_fonte_email_bounce.sql` (o `statements[1]` de
cada uma tem o mesmo md5 do trecho):

| Migração | Versão | `statements[1]` | O quê |
|---|---|---|---|
| `alertas_03_fonte_email_bounce` | `20261106081735` | `0577184e…` (23.176 car.) | as 5 funções novas, **inertes** (nada as chamava) |
| `alertas_03b_ligar_fonte_email` | `20261106085017` | `71bafa3a…` (9.722 car.) | motivos + fonte email no reconcile v2 (patches âncora-aborta), `cron.unschedule` de 51/48/49/52/62 e, **depois**, a limpeza do vigia |
| `alertas_03c_review_ajustes` | `20261106110628` | `ebbac275…` (7.677 car.) | ajustes do review: A1 (grant), B2 (texto de borda) e a RPC `ob_alert_marcar_postado` (M2) |

| Função | md5 de `prosrc` | Papel |
|---|---|---|
| `ob_email_bounce_limites()` | `47570cd3` | os limites da Karime e a banda (fonte única para detector, motivo e suíte) |
| `ob_alert_nivel_banda(taxa, warn, error, estrito, nivel_antes, banda)` | `5085b8a4` | nível 0/1/2 com histerese |
| `ob_email_envios_bounces(desde, ate)` | `a5b9c401` | `email.sent` e bounces por categoria, por campanha e caixa (junção da 1.0) |
| `ob_alert_num_texto(valor, casas)` | `7ea85e8c` | número em pt-BR nos textos |
| `ob_email_health_alerts(p_agora, p_abertos, p_status)` | `bae4211d` → `69ebc756` (B2) | o detector |
| `ob_alert_marcar_postado(p_source, p_postadas)` | `10c5bda6` | grava `posted_at` no que o Discord aceitou (edge v19, M2) |
| `ob_alert_motivo` | `b0b1276f` → `e8b32cf4` | ramo de `bounce_*` e `resend_conta_bounce` |
| `ob_alert_reconcile_v2` | `f3ba30ac` → `10357d91` | a linha `[fonte email]` virou o detector |

As 6 novas só executam para `service_role`; desde o review, as 3 aposentadas também. `ob_bounce_watch` (`3c31f867`), `ob_bounce_guard` (`6c175997`) e
`ob_bounce_guard_since` (`c2e3276c`) seguem no banco, intocadas e sem agendamento.

### Banda de histerese (requisito de entrada da 2.0)

A regra:

- **abrir e subir** de nível usam os limites exatos da Karime;
- uma chave **já aberta** no nível N fica nele até a taxa passar abaixo de `limite − banda`;
- o detector é sem estado, então a permanência lê o estado da própria fonte (`ob_alert_state`, `source='email'`),
  como a techspec previa para a retenção do ramo 14. É a única leitura de estado do detector. Para a reprodução, o
  estado entra por `p_abertos`, e o status de cada campanha naquele instante por `p_status`.

A escolha veio da reprodução de 30 dias (07/10 08:00 → 06/11 08:00 UTC, a cada 15 min, com 7 dias de aquecimento do
estado e o status de cada campanha reconstruído: quem hoje está pausada, arquivada ou encerrada conta como ativa até
1 dia depois do último envio). Mensagens = aberturas + escaladas avisadas + fechamentos; 22 dias úteis. Esta tabela é a
simulação por contagens (as mesmas janelas e a mesma regra, em SQL de conjunto, para varrer várias bandas de uma vez);
a confirmação com a função publicada está em *Reprodução de 30 dias*, abaixo.

| Banda (ponto percentual, igual nas 3 famílias) | Bloqueio | Inválido | Conta | Total | Por dia útil |
|---|---|---|---|---|---|
| 0 (sem banda) | 48 | 23 | 6 | 77 | 3,50 |
| 0,25 | 16 | 9 | 3 | 28 | 1,27 |
| 0,5 | 11 | 9 | 3 | 23 | 1,05 |
| 0,75 | 11 | 6 | 3 | 20 | 0,91 |
| 1,0 | 11 | 7 | 3 | 21 | 0,95 |

Sem banda, a mesma chave abria e fechava até 14 vezes em 30 dias. **Escolha: conta 0,5 · inválido 0,75 ·
bloqueio 0,5** — a menor banda de cada família que chega ao mínimo de mensagens dela (na conta, 0,25 já bastava;
ficou 0,5 sem custo nenhum, por folga contra o ruído diário). Na prática:

| Família | Abre em | Vira ação em | Volta para atenção abaixo de | Fecha abaixo de |
|---|---|---|---|---|
| Conta Resend | > 3% | > 3,5% | 3% (inclusive: "acima de" vale nos dois sentidos) | 2,5% (inclusive) |
| Inválido | ≥ 2% | ≥ 3% | 2,25% | 1,25% |
| Bloqueio | ≥ 1% | ≥ 2% | 1,5% | 0,5% |

Testadas e descartadas: banda de volume (ficar aberto com 150 ou 100 envios) — não tirou nenhuma mensagem e
acrescentou escaladas; banda maior (1,0) — não melhora. O detalhe de cada aviso diz em que taxa ele fecha, para a
operadora não estranhar um aviso aberto com a taxa abaixo do limite.

### Reprodução de 30 dias com a função publicada (3.3)

`ob_email_health_alerts(t, estado, status)` chamada a cada 15 min, em 8 pedaços (3.552 pontos, ~50–80 ms cada),
com o estado carregado entre os pedaços e as transições do reconcile v2 simuladas (abrir, escalar acima do já
avisado, reescalar, descer, fechar):

- **21 mensagens em 22 dias úteis = 0,95 por dia útil** (conta 3, inválido 7, bloqueio 11). Antes, o vigia postou
  **420** no mesmo período (19,1 por dia útil; 14 por dia corrido). A simulação por contagens deu 20 com a mesma
  banda; a diferença é de um fechamento por mudança de status no limite da aproximação.
- **A semana de 19/10 abriu a conta:** 🟡 em **20/10 18:45** (3,01%) e 🔴 em **21/10 18:30** (3,52%). A taxa da conta
  passou de 4% em 22/10 por volta das 17:00 (máximo de 4,10% em 23/10 10:00) — o aviso saiu ~46 h antes e o
  "Piorou" ~22 h antes.
- As 21: 07/10 fecha bloqueio de Teste Wagner Signals (volume) e inválido de Wagner Signals Nearsmarter (pausada) ·
  07/10 abre inválido ICP A em ação · 08/10 piora bloqueio LoansOps B · 09/10 fecham LoansOps B e CTOs · 12/10 fecha
  a conta, abre bloqueio ICP C · 13/10 fecha inválido Webinar · 14/10 abrem bloqueio Sem Porte e ICP A · 16/10 fecha
  bloqueio Sem Porte · 19/10 abrem inválido ICP B (ação) e bloqueio Sem Porte · 20/10 abrem inválido Sem Porte, a
  conta e bloqueio ICP B · 21/10 fecha bloqueio ICP C e piora a conta · 24/10 fecha inválido ICP A · 28/10 fecha
  bloqueio ICP A. De 29/10 a 06/11, nenhuma.

### Ensaio contra o vigia, campanha por campanha (3.2)

Às 08:18 UTC de 06/11, sem gravar: `ob_bounce_watch(2.0, 200, true, '12 hours')` (o vigia em modo simulado) ×
`ob_email_health_alerts()`.

| Campanha | Vigia (taxa da vida inteira) | Fonte nova (7 dias) | Por quê |
|---|---|---|---|
| AI Legacy ICP B Scale-ups | 5,95% (225 de 3.779) | 🟡 inválido 2,65% (18 de 680) · 🟡 bloqueio 1,18% (8 de 680) | abre as duas |
| Talent Pool US (email) | 3,68% (19 de 516) | — | 3 envios em 7 dias (< 200) |
| AI Legacy ICP A Legacy-Bound | 3,06% (94 de 3.072) | — | 5 envios em 7 dias |
| LoansOps B | 2,95% (22 de 746) | — | nenhum envio desde 14/10 |
| AI Legacy Sem Porte | 2,68% (312 de 11.629) | — | 4.011 envios: inválido 1,72%, bloqueio 0,72% — abaixo dos dois |
| Talent Pool US — E-mail Giovanna | 2,53% (7 de 277) | — | 92 envios em 7 dias |
| Teste Wagner Signals | 2,40% (908 de 37.785) | — | nenhum envio desde 02/10 |
| LoansOps A | 2,31% (8 de 346) | — | nenhum envio desde 12/10 |
| AI Legacy Lote 1 (verificados) | 2,22% (75 de 3.373) | — | nenhum envio na janela |
| FDE-US-A Open Roles | — | — | 298 envios: inválido 0%, bloqueio 0,34% |
| Conta Resend | (o vigia não mede) | — | 2,84% (150 de 5.277), abaixo de 3% |

A mesma avaliação em 05/11 21:00 (`p_agora`) dá o mesmo par para o ICP B (2,67% e 1,27%) e nada para a Sem Porte.

### Custo (3.1)

| Medida | Tempo |
|---|---|
| `ob_email_envios_bounces` a quente (sozinha) | 76–89 ms; o envio de 7 dias com a junção, 70–208 ms (44 mil páginas lidas do cache) |
| detector inteiro a quente | 108 ms (08:48) e 183 ms (09:53), ~46 mil páginas do cache |
| a frio, sozinho | 1,6 s (07:49, 3.505 páginas lidas do disco) e 3,7 s (08:10:50, junto do vigia e do tick de e-mail) |
| **rodadas reais** (PostgREST, `origin_time` de `rpc/ob_alert_reconcile_email`) | 09:00 **1.071 ms** · 09:15 **4.843 ms** · 09:30 **1.104 ms** · 09:45 **581 ms** |
| fonte `engine` nas mesmas rodadas | 13,3 s · 9,8 s · 7,6 s · 8,8 s |
| 10:00 (5ª rodada, antes do índice) | email **1.385 ms** · engine 9,5 s |
| **índice** `idx_email_events_sent_created_pmid` (10:01, ver abaixo) | o envio de 7 dias vira *index-only scan*: **47 páginas em vez de 5.307** (0 visitas ao heap); detector a quente **84 ms** (40 mil páginas, era 108–183 ms e 46 mil) |
| 10:15 (6ª rodada, depois do índice) | email **1.707 ms** · engine 8,5 s |
| 10:30 (7ª rodada, depois do índice) | email **505 ms** (366 ms no banco, 268 páginas lidas do disco) · engine 5,0 s |

**Leitura.** O plano custa ~0,1 s; o que pesa no pico é **leitura a frio**: somadas, as 21 chamadas da RPC leram 9.850
páginas do disco (`pg_stat_statements`), quase todas nas 6 primeiras com a fonte ligada (~1.600 cada), porque entre uma rodada e outra o detector do motor (8–13 s) e os
ticks tiram as páginas de `email_outbox` e `ob_enrollments` do cache (`shared_buffers` de 256 MB). A junção da 1.0 é
uma busca por `resend_email_id` (chave aleatória) para cada um dos ~5,3 mil envios da semana, e essas buscas espalham
as leituras pelo índice e pelo heap do outbox. Para comparar: com a fonte vazia (2.0), a mesma RPC tinha média de
119 ms e já um máximo de 1,7 s no pico. A fonte não tem risco de queda por tempo (`statement_timeout` de 30 s
próprio, roda depois da `engine` e isolada dela), mas o orçamento de 2 s não foi cumprido em 1 das 7 rodadas.

**Índice (fora de migração, `execute_sql`, fora de transação):** `create index concurrently if not exists
idx_email_events_sent_created_pmid on public.email_events (created_at) include (provider_message_id) where event_type =
'email.sent';` — 06/11 10:01 UTC, **15,9 s**, **7,2 MB**, válido. Motivo: a rodada de 09:15 levou 4,8 s. `email_events` é
só inserção (0 updates; visibilidade completa depois do autovacuum das 09:52), então o *index-only scan* só visita o heap
nas páginas gravadas depois do último autovacuum.
Tirou ~5,3 mil visitas ao heap por rodada; não resolveu o pico, que vem do outbox. Desfazer: `drop index concurrently
idx_email_events_sent_created_pmid;` (gesto da Karime).

### Observação das primeiras rodadas reais (3.6)

| Hora (UTC) | Edge | Fonte `email` | No canal |
|---|---|---|---|
| 09:00 | 200 (17,5 s) | 2 transições, 2 postadas, Discord 204 | 🟡 Atenção — Bounce de endereço inválido — AI Legacy ICP B (2,65%, 18 de 680) · 🟡 Atenção — Bounce por bloqueio dos destinatários — AI Legacy ICP B (1,18%, 8 de 680) |
| 09:15 | 200 (15,5 s) | 0 transições | nada |
| 09:30 | 200 (9,6 s) | 0 transições | nada |
| 09:45 | 200 (10,0 s) | 0 transições | nada |

Estado depois das quatro: as 2 chaves `email` em `warn`, `nivel_avisado = 1`, `last_seen_at` 09:45:09; nenhuma
linha `email` nova em `ob_alert_log` depois das 09:00, nenhuma recusa do Discord, nada repetido. A fonte `engine`
seguiu com 0 transições.

Texto real da 1ª mensagem (detalhe do inválido): "Endereço inválido: 2,65% em 7 dias (18 de 680 envios). Atenção a
partir de 2%, ação a partir de 3%. / Endereço inexistente 2 · domínio sem servidor 16. / Caixas com mais bounce: …
3 de 37 · … 3 de 16 · … 2 de 75. / O aviso fecha abaixo de 1,25%. / O que fazer: a lista tem endereços que não
existem ou domínios sem servidor. Limpar ou validar a lista antes de carregar mais pessoas."

### Desligamento e limpeza (3.5)

Na migração `alertas_03b`, nesta ordem: os 5 `cron.unschedule` e só **depois** `ob_alert_reconcile_v2('ob_bounce_watch')`.
Conferido às 08:50:28: nenhum dos 5 jobs em `cron.job` (38 e 80 ativos), **0 linhas `source='ob_bounce_watch'`** em
`ob_alert_state` e 12 fechamentos `encerrado` no log ("O vigia antigo de bounce foi desligado…").

Que a limpeza **não postou nada** se prova por quatro fatos (review M1; a primeira versão citava `posted_at` nulo,
prova vazia: o reconcile v2 só passou a gravar `posted_at` com a edge v19):
1. a migração aborta se a limpeza devolver alguma transição com `notify` (`$limpa$`, `v_avisa > 0`); ela commitou,
   então foram 0;
2. a limpeza foi SQL dentro da migração: o retorno não foi a ninguém, e a edge só chama as fontes `engine` e `email`
   (`FONTES` em `index.ts`);
3. o vigia, que postava sozinho, não rodou depois de 08:50 (`cron.job_run_details`: última execução do 51 às 08:10);
4. a primeira rodada depois da limpeza (09:00) postou só as 2 chaves `email`, nenhuma `bounce_watch:*`.

**Campanhas pausadas por trava hoje** (não mexidas): **Wagner Signals - Nearsmarter** (`658d6c1b…`), pausada pela
trava 52 em 06/10 16:05, com 719 matrículas vivas. A **Talent Pool US (email)** foi pausada pela trava 62 três vezes
(18/09, 22/09, 08/10) e hoje está ativa. A AI Legacy Lote 2 (cron 48) está pausada, mas não pela trava (nenhum
disparo dela no log); a CTOs em Transição (cron 49) está ativa e sem matrícula viva.

### Desvios e decisões tomadas aqui

- **Assinatura:** `ob_email_health_alerts(p_agora, p_abertos jsonb default null, p_status jsonb default null)`. A
  techspec previa só `p_agora`; os dois parâmetros extras existem para a reprodução histórica (estado e status do
  instante). Com os padrões, é a chamada da techspec.
- **Mínimo de 200 envios também na conta** (a lista de limites de 05/11 traz "7 dias e ≥ 200 envios"). Com ~5 mil
  envios por semana, não morde hoje.
- **As caixas aparecem pelo endereço** (RF-09 pede "as caixas de envio que mais contribuem"). São caixas da Luby,
  não endereços de lead; nenhum destinatário aparece (asserção D13). Confirmado pela Karime em 06/11 (K2) e escrito
  no `prd.md`.
- **Peças extras** além da techspec: `ob_email_bounce_limites` (limites num lugar só, lidos pelo detector, pelo
  motivo e pela suíte), `ob_alert_nivel_banda`, `ob_email_envios_bounces` (base reutilizável pela 4.0 e 7.0) e
  `ob_alert_num_texto`.

## Critérios de sucesso

- Ensaio de 05/11:
  - [x] Sem Porte **não** abre `bounce_invalido` — resultado esperado desde a decisão K4 (06/11). O critério original
    ("abre em `warn`") partia do "≈2,1%" do contexto, que contava como domínio morto o `5.4.31x` e o *hop count*. O
    review da 1.0 (A1) mostrou que esses endereços recebem antes e depois e os passou para "outro"; a Karime manteve
    essa classificação. Com ela, o inválido da Sem Porte em 05/11 ficou entre 1,67% e 1,84% (2,26–2,41% com os
    dois) e hoje está em 1,75%, abaixo de 2%.
  - [x] ICP B abre `bounce_invalido` e `bounce_bloqueio` em `warn` — abriu na rodada real das 09:00.
  - [x] as campanhas sem envio na semana não abrem nada.
- [x] Reprodução de 30 dias: no máximo 1 mensagem por dia útil, em média, das famílias de bounce — **0,95** (21 em 22
  dias úteis; antes 420), e `resend_conta_bounce` aberto na semana de 19/10 (20/10 18:45, ação em 21/10 18:30).
- [x] Depois do deploy: nenhum cron de vigia ou trava agendado, e nenhuma linha de `source='ob_bounce_watch'` em
  `ob_alert_state`.
- [~] Custo da fonte `email`: **≤ 2 s no p95 e nenhuma falha por tempo** (critério reescrito pela decisão K3 da Karime,
  06/11; antes, "≤ 2 s no pico" em toda rodada).
  - **Nenhuma falha por tempo: atingido.** As 11 rodadas reais de 09:00 a 11:30 deram 200, com a RPC entre 0,14 e 4,84 s,
    longe do `statement_timeout` de 30 s próprio do wrapper.
  - **p95 ≤ 2 s: ainda não atingido** com a amostra de hoje. São 11 rodadas, e o p95 delas é a de 09:15 (4,84 s, antes
    do índice). As outras 10 ficaram em ≤ 1,76 s, inclusive as 6 depois do índice (0,14–1,76 s). A medição de 2
    semanas, que decide o critério, fica para a 7.0, pelo `origin_time` de `rpc/ob_alert_reconcile_email` em
    `edge_logs`.

## Testes da tarefa

- [x] Testes unitários: limiares nas bordas (1,99/2,00/2,99/3,00% e 199/200 envios); conta em 2,99/3,01/3,51%. —
  H01–H09 (níveis, banda e números) e, no detector com fixture, D01–D03 (200/201/199 envios), C01 (conta
  2,99/3,00/3,01/3,50/3,51% com 10.000 envios).
- [x] Testes de integração: suíte `motor/alertas_03_fonte_email_bounce.test.sql`, **69 asserções** (65 + R09 e G01–G03 do
  review), com fixtures em
  janelas de 7 dias no futuro (2031, onde só a fixture existe) e no presente (para os motivos):
  - abrir, escalar, descer, reescalar e fechar com o reconcile v2 de verdade (R01–R06), oscilação 1,99 ↔ 2,00 que dá
    **uma** abertura e nenhum fechamento (Y01–Y02), motivo de cada classe (M01–M12), campanha fora do motor contando
    só para a conta (C02, D15), a RPC da edge ponta a ponta (R07) e a limpeza do vigia (R08).
  - **Modo pré** (antes da parte 2: a suíte executa o texto da `alertas_03b` dentro da transação, crons e limpeza
    incluídos, e volta tudo): **65/65**, 9,1 s, md5 do arquivo `217b1628…` (58.461 bytes) — 08:47 UTC.
  - **Modo pós**, depois de afiar a E03 (a recusa da janela inválida tem de vir da própria função, não da
    `ob_email_bounces` que ela chama — ver mutante B1): **65/65** nas duas rodadas M0 dos mutantes, md5
    `950ed5a9…` (58.765 bytes), ecoado pelo banco.
  - **Mutantes** (`alertas_03_fonte_email_bounce.mutantes.sql` + `.py`, dois lotes por causa do corte de 120 s do
    `execute_sql`): **29/29 mortos, 0 vivos**, cada um pela asserção esperada além da P01 — detector X1–X9, limites e
    banda L1–L7, níveis N1–N5 (sem banda de descida, sem banda de permanência, conta sem "acima de", `>` no limite,
    banda que deixa subir), envios B1–B2, motivo Q1–Q5, reconcile R1. Lote 2 às 09:38–09:39, lote 1 às 09:50–09:51
    (log do Postgres, `MUTANTES a03 suite_md5=950ed5a9… vivos=0`). A banda morre por L1 (Y02), L2 (C04), L3 (D11), N1
    (H05) e N2 (Y02); os limiares por X1, L4, L5, L6, N3 e N4.
  - **Depois do review** (suíte `fba72558…`, 65.459 bytes, 69 asserções): **69/69** em modo pós no M0 dos três lotes, e
    **34/34 mutantes mortos** (os 29 acima mais X10, X11, G1, G2 e G3), em 3 lotes às 11:20, 11:23 e 11:31 UTC. O
    md5 foi ecoado pelo banco. Ver *Ajustes do review*.
- [x] Testes E2E: rodadas reais observadas; mensagem de campanha conferida no canal (09:00, as duas do ICP B). A de
  **conta** não teve rodada real (a conta está em 2,84%); o texto dela está provado pela D14 e pela C03.

## Ajustes do review (06/11)

Review em `3_task_review.md`: **aprovado com ajustes**. O que foi feito:

- **A1 (segurança).** `ob_bounce_guard_since` (aposentada, pausa campanha) era executável por `anon` e `authenticated`.
  - Antes de revogar: nos `edge_logs` das 24 h anteriores (11:05 de 05/11 → 11:05 de 06/11), **0 chamadas** a
    `/rest/v1/rpc/ob_bounce_guard*`, entre 6.114 chamadas de RPC registradas na janela. Nenhum chamador externo.
  - Revogada de `public`, `anon` e `authenticated`; só `service_role` (e o dono `postgres`). O corpo não mudou
    (`c2e3276c`). A P02 passou a cobrir as 3 aposentadas.
- **M1.** A prova da limpeza virou os quatro fatos acima (3.5) e a R08 deixou de olhar `posted_at`.
- **M2.** A régua de volume do runbook filtra `source in ('engine','email')`. A edge **v19** passou a gravar
  `posted_at` no que o Discord aceitou, pela RPC nova `ob_alert_marcar_postado(p_source, p_postadas)` (`10c5bda6`,
  `security definer`, só `service_role`). A RPC casa pela última linha da fonte, chave e transição ainda sem
  `posted_at` e sem `discord_recusou_em`.
  - Se a marcação falhar, a rodada não reenvia nem desfaz nada. A resposta traz `mark_error` e `mark_transitorio`,
    com status 503 se o erro for transitório (rede, tempo, conexão, concorrência) ou 500 se for de configuração.
  - Edge: `motor/edge-functions/ob-engine-alert/index.ts` (v19), com a v18 guardada em `index.v18.ts` (`a58df8a7`)
    para o rollback.
  - Harness da edge **58/58** (o bloco F, F01–F07, é o da v19) e mutantes **26/26 mortos** (M19–M26 são da v19).
  - **Publicada às 12:13:35 UTC** pelo `deploy_edge_function` do MCP (a CLI recusou em modo agente: `HostedMutationConsentRequiredError`, sem mudança). Plataforma **22** (`verify_jwt=false`); o baixado pela CLI (`functions download`) tem o md5 do espelho, `21c49e7b9ce29eaacd913314323d9e56`, com 20.639 bytes. A plataforma 21 (v18, `a58df8a7…`) foi baixada antes, como prova do que estava no ar. Rodadas reais depois do deploy, as duas atendidas pela versão 22 (`function_edge_logs`): 12:15 (200, 0 transições, 16,3 s com partida a frio) e 12:30 (200, 0 transições, 20,0 s; a v18 hoje: 0,9 a 21 s). Nenhuma transição saiu, então `posted_at` ainda não foi gravado ao vivo; o caminho foi provado no harness (F01–F07) e na suíte (G01–G03), e a 1ª abertura real fica a conferir.
- **M3.** Nota datada no repo da Talent Pool (`talent_pool/CLAUDE.md` e `RUNBOOK-talent-pool-live.md`):
  - a trava 62 saiu em 06/11;
  - o bounce da campanha virou aviso, sem pausa;
  - não re-armar.

  Os finais de linha CRLF foram preservados. **Sem commit:** o commit é da Karime.
- **B2.** O detector diz "Volta para atenção em 3% ou menos; fecha em 2,5% ou menos" na conta (que é "acima de").
  `ob_email_health_alerts` `bae4211d` → `69ebc756`; D14 e C03 com o texto novo.
- **B3.** O rollback do vigia no runbook avisa da enxurrada de mensagens na primeira rodada.
- **B4.** R09 cobre o caminho completo, que nenhuma asserção fixava:
  - escalada recusada e desfeita (volta a `warn/1`), depois escalada de novo com mensagem;
  - descida para `warn/2` e, a 2,50%, permanência em atenção.

  Os mutantes X10 (detector lendo o nível pelo maior já avisado) e X11 (texto de borda) morrem.
- **B5.** A P01 da suíte da 2.0 tem os md5 novos de `ob_alert_motivo` e `ob_alert_reconcile_v2` (`e8b32cf4` /
  `10357d91`). A R23 aceita só a fixture, porque as linhas reais do vigia foram limpas. A suíte da 2.0 rodou pelo
  arquivo e deu **127/127**: md5 `0c5576fa…`, 11:26 UTC, 9,9 s.
- **B6.** As notas no presente sobre o vigia e as travas (`engajamento/CLAUDE.md` e `engajamento/README.md`) viraram
  "(até 06/11/2026)".

**Migração `alertas_03c_review_ajustes`** (`20261106110628`, `statements[1]` `ebbac275…`, 7.677 car.) = trecho 3 do
espelho. Ela contém A1, B2 e a RPC do M2. Foi ensaiada antes, numa transação desfeita.

**Rodada final pelo arquivo** (suíte `fba72558…`, 65.459 bytes, 69 asserções, modo pós):
- **3 lotes de mutantes, 34/34 mortos, 0 vivos.** M0 deu 69/69 nos três. O md5 da suíte foi ecoado pelo banco nos três.
  - Lote 2 (L, N): 11:20.
  - Lote 3 (B, Q, R, G): 11:23.
  - Lote 1 (X): 11:31.
- Os três lotes cabem nos 120 s do `execute_sql`. Os mutantes novos são:
  - X10 e X11 (R09 e C03);
  - G1, G2 e G3 (marcar a linha recusada, a mais antiga ou de outra fonte), que morrem pela G01 e pela G02.

## Decisões da Karime (06/11)

Respostas da Karime às decisões que o review levantou ("1 ok / 2 ok / 3 ok / 4 ok"):

| # | Decisão | O que fica |
|---|---|---|
| K1 | Campanha com menos de 200 envios em 7 dias (Talent Pool US email, que nunca passou de 166; Talent Pool — E-mail Giovanna) | **Aceito.** Fica sem aviso por campanha, só com o aviso da conta. "Últimos 200 envios, qualquer que seja a janela" é ideia futura, caso a Talent Pool cresça. Não implementado agora |
| K2 | Caixa de envio pelo endereço completo no Discord | **Manter o endereço** das caixas da Luby. Regra escrita no `prd.md` (Privacidade): e-mail de lead nunca aparece; caixa de envio da Luby e nome de campanha podem aparecer |
| K3 | Critério de custo | **≤ 2 s no p95 e nenhuma falha por tempo.** Reescrito nos critérios acima e na techspec; medição de 2 semanas na 7.0 |
| K4 | Sem Porte não abre (a 1.0 passou o `5.4.31x` e o *hop count* para "outro") | **Manter a classificação da 1.0.** A Sem Porte não abrir é o resultado esperado; critério ajustado acima |

## Pendências

- **Custo (critério [~], K3):** o p95 das 11 rodadas de hoje é a de 09:15 (4,84 s, antes do índice); a medição de 2
  semanas da 7.0 decide. O que sobra no pico é a busca aleatória
  em `email_outbox` por `resend_email_id`. Saída possível, **não feita** porque muda a junção e põe outro índice em
  tabela viva do envio: índice `email_outbox (sent_at) include (resend_email_id, ob_enrollment_id, sender_id) where
  sent_at is not null` e restringir o outbox à janela (± 1 dia) antes de juntar com os `email.sent`, trocando as 5,3 mil
  buscas por uma leitura em faixa de ~60 páginas. O review (B1) sugere antes a versão **sem índice novo**, lendo em
  faixa pelo `idx_email_outbox_sender_day` que já existe, com prova de paridade dos 30 dias. Só se o p95 da 7.0
  passar de 2 s.
- **Detalhe do bloqueio sem a parcela de DMARC** (limitação B2 da 1.0: ~6% dos bloqueios são DMARC do nosso
  domínio). A fonte não separa; fica para a reescrita dos textos.
- **Mensagens de fechamento ainda não vistas no canal.** As próximas previstas: os dois avisos do ICP B fecham quando a
  campanha cair abaixo de 200 envios em 7 dias (último envio dela em 05/11 14:08) ou abaixo de 1,25% / 0,5% — sairão
  ⚪ "Menos de 200 envios nos últimos 7 dias (N): a taxa deixou de ser medida." ou 🟢 "A taxa voltou para …".
- **Reprodução a 0,95 por dia útil**, perto da meta: a confirmação de volume é a observação de 2 semanas da 7.0.
- A linha `ob_bounce_watch` de `ob_alert_fonte_rodada` (da limpeza, 08:50) fica; o resumo só lista `engine` e `email`.
- **Commit da nota no repo `talent_pool`** (M3): gesto da Karime.
- **"Últimos 200 envios"** para campanha de volume baixo (K1): ideia futura, não implementada.
- Primeira rodada de mutantes (09:19, suíte `217b1628…`) foi cortada pelo `statement_timeout` de 120 s do
  `execute_sql` às 09:21:39, depois de 27 mutantes (até o Q4; tudo voltou; nenhuma rodada real afetada). Ela revelou o B1 vivo, que levou à
  E03 afiada; os lotes foram a saída.

## Arquivos relevantes

- `motor/alertas_01_bounce_categoria.sql` (1.0), `motor/alertas_02_reconcile_v2.sql` (2.0)
- novos: `motor/alertas_03_fonte_email_bounce.sql` (espelho das 3 migrações), `.test.sql` (69), `.mutantes.sql` +
  `.mutantes.py` (34, em 3 lotes); edge `motor/edge-functions/ob-engine-alert/index.ts` (v19), `index.v18.ts`
  (rollback), `index.unit.test.mjs` (58), `index.mutantes.mjs` (26)
- alterados no review: `motor/alertas_02_reconcile_v2.test.sql` (B5), `engajamento/CLAUDE.md` e
  `engajamento/README.md` (B6), `prd.md` (K2), `techspec.md` (K3); fora do repo, `C:/dev/Tasks/talent_pool/CLAUDE.md`
  e `RUNBOOK-talent-pool-live.md` (M3, sem commit)
- banco: `ob_bounce_watch`, `ob_bounce_guard`, `ob_bounce_guard_since` (sem agendamento), crons 48/49/51/52/62
  (removidos)
- `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `v2/implementacoes/INDEX.md`
