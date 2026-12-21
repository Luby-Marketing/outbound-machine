# Alertas de saúde do MOTOR ob_* (heartbeat) — RUNBOOK

> **🟢 NO AR desde 28/07/2026.** Notifica no **Discord** quando o motor `ob_*` tem problema, no
> modelo **"caiu → voltou"**: só posta na **abertura** de uma condição e na **recuperação** dela
> (nunca repete a cada ciclo). Card Trello: **Luby outbound machine** (`6a4291269e0f9913ae714dea`).
> Supabase *nearsmart* `pbvjsixlqnuzcnqahbxu`. Canal: env `DISCORD_WEBHOOK_URL` (geral/BR).
> Não confundir com os alertas do **warm-up** (`warmup-alert`/`warmup_health_alerts`), que eram separados e estão
> **desagendados desde 06/11/2026** (cron 37, tarefa 6.0): a função e a edge ficam, sem uso.
>
> **Atualizado em 2026-09-10 (tarefa 8.0 do engajamento):** o mesmo pipeline passou a cobrir as
> **rotinas de engajamento** (`ob_eng_*`), em duas faixas — as 3 condições `eng_*` de saúde/erro
> (abaixo) e uma faixa nova de **ciclo de vida** (one-shot). Sem cron novo e sem edge nova.
>
> **Atualizado em 2026-09-14 (tarefa 4.0 de `prd-fila-justa-tick`):** entrou a 14ª condição,
> **`campaign_starved`** — a "parada silenciosa" do envio outbound: campanha ativa, DENTRO da
> janela, com fila vencida e caps livres que mesmo assim não envia nada há ≥3h. É o complemento
> **rápido e em-janela** do `campaign_stale` (>26h). Sem cron, edge ou segredo novos — pega carona
> no mesmo pipeline. Definição viva: `../motor/ob_engine_alerts_campanha_parada.sql`.
>
> **Atualizado em 2026-09-21 (tarefa 8.0 de `prd-comentarios-linkedin`):** entraram as condições
> **15 a 18**, que cobrem os **passos de engajamento da CADÊNCIA** (visitar, curtir e comentar) —
> `li_engage_error`, `li_comment_uncertain`, `li_comment_watch` e `li_engage_sem_progresso`.
> **São 18 condições.** Sem cron, edge ou segredo novos. As 14 anteriores ficaram **byte a byte
> iguais**: a migration lê o corpo vivo, confere o md5 e anexa os ramos novos; recortando os ramos
> 15-18 volta o md5 de antes (`b1671827…` → `b8a9f22c…`). Definição viva, agora com 18:
> `../motor/ob_engine_alerts_campanha_parada.sql`.
> ⚠️ **Enquanto nenhuma campanha tiver a chave `li_engagement_steps` ligada, as quatro são inertes**
> — não há o que medir. Elas passam a valer na piloto (tarefa 10.0).
>
> **No mesmo dia, o review da 8.0 corrigiu as condições 15 e 18** (migration `033`, corpo `b8a9f22c…`
> → `684c0890…`; as condições 1-14, 16 e 17 são **recortadas do corpo vivo** e não foram tocadas —
> a faixa 16+17 é conferida por md5 `651633b9…` antes de aplicar). O que mudou: a **18** abria no
> instante em que a matrícula *chegava* ao passo e passou a medir o relógio da **campanha**; a **15**
> era cega ao limite (a trava do dia impede um segundo 429 no mesmo dia) e diluía comentário em visita
> — agora a recusa abre na 1ª e a taxa é por ação. Ver as duas notas "Por que…" abaixo da tabela.

> **Atualizado em 2026-11-05 — o pipeline estava falhando calado.** A edge chama
> `ob_engine_alert_reconcile()` pelo PostgREST, que herda `statement_timeout=8s` do `authenticator`. No
> horário do cron o detector leva ~8 s (1,6 s com o banco calmo) e a chamada caía com `canceling statement
> due to statement timeout` → edge **500** → nada postado. Falhas por dia: 08/10 21% · 15/10 50% · 22/10 87%
> · 05/11 87%. Nada se perdia de vez (a transação volta inteira), mas abertura e recuperação saíam com horas
> de atraso, e o que abria e fechava entre duas rodadas boas nunca aparecia. Correção: **timeout próprio de
> 30 s só nessa função** (`ob_engine_alert_reconcile_statement_timeout.sql`); corpo do detector intocado
> (`e3d4dba6…`). Ver *Saúde do próprio pipeline* em Comandos.

> **Atualizado em 2026-11-06 — edge v18 e reconcile v2 (tarefa 2.0 de `motor/tasks/prd-alertas-acionaveis`).**
> Muda **como** os alertas abrem e fecham; **quais** alertas existem continua igual (detector `e3d4dba6…`
> intocado). O que mudou no canal: o **formato** (ícone + palavra: 🟡 Atenção, 🔴 Ação, 🔴 Piorou, 🟢 Resolvido,
> ⚪ Encerrado, com o **motivo** de cada fechamento) e o **resumo diário** dos abertos há mais de 3 dias (dias
> úteis, 12:05 UTC = 9h05 de Brasília). Por dentro: duas fontes (`engine` e `email` — esta, bounce desde a 3.0),
> escalada amarelo → vermelho, o status visto de cada campanha (relógio da tarefa 5.0) e a faixa de disparo
> único genérica (`eng_lifecycle:` e, a partir da 4.0, `spam_complaint:`). Nada foi apagado: o reconcile antigo,
> o wrapper de 05/11 e a v17 seguem no banco — o **rollback é reimplantar a v17** (ver *Rollback para a v17*).
> Espelhos: `../motor/alertas_02_reconcile_v2.sql` (migração) e `../motor/edge-functions/ob-engine-alert/`
> (`index.ts` = v18 publicada, `index.v17.ts` = cópia exata da v17).

> **Atualizado em 2026-11-06 08:50 UTC — fonte `email` no ar e fim do vigia e das travas (tarefa 3.0).** A fonte
> `email` passou a medir o **bounce da conta Resend** e o **bounce por campanha, separado em "endereço inválido" e
> "bloqueio do destinatário"**, em 7 dias, com histerese (ver *Avisos de bounce*). No mesmo passo saíram o vigia
> (`ob_bounce_watch`, cron 51, que repetia a taxa da vida inteira a cada 12 h) e as **4 travas** (crons 48, 49, 52 e
> 62, que pausavam campanha sem avisar): **nada mais pausa campanha sozinho** (decisão de 05/11). As funções ficaram no
> banco, sem agendamento. Espelho: `../motor/alertas_03_fonte_email_bounce.sql`.

> **Atualizado em 2026-11-06 19:17 UTC — calendário de envio nos alertas de campanha parada (tarefa 5.0).** Os
> ramos 5 (`sender_stuck`), 8 (`campaign_stale`, agora "Campanha sem envio") e 14 (`campaign_starved`) passaram a
> contar **horas de envio** (janela da campanha × dias UTC em que o tick roda, lidos do `cron.job`): nada abre no
> sábado e no domingo, nem na abertura da janela, nem logo depois de reativar; o 8 só abre com envio pendente de
> verdade e o 14 fica aberto quando a janela fecha (retenção). Detector `e3d4dba6…` → `640a430e…` → (20:19 UTC, ajustes
> do review: relógio e retenção por tipo de envio, janela do mercado no LinkedIn) `4274e8ef…`; os outros 16
> ramos provados iguais por md5. Ver *Calendário de envio (tarefa 5.0)* abaixo da tabela de condições. Espelho:
> `../motor/alertas_05_calendario_campanha_parada.sql`.

> **Atualizado em 2026-11-06 20:56 UTC — limite do ramo 8 = uma janela + 1 h (decisão K1 da Karime).** Migração
> `alertas_05c_limite_janela_mais_1h`: `ob_motor_limite_sem_envio` (`1cd86005…` → `ee20aee4…`) passa de "uma janela"
> para "uma janela + 1 h". Reprodução de 30 dias: 1,23–1,55 aberturas por dia útil (contra 1,27–1,86 com "uma
> janela"); a meta da 5.0 (≤ 1 por dia útil) fica **não atingida** e vai para a medição de 2 semanas da 7.0. A rodada
> das 21:00 (200, 0 transições) manteve aberto o `campaign_stale` da Talent Pool US (offer), com 30 h de janela sem
> convite e limite 11 h. Rollback: `../motor/alertas_05c_rollback.sql`.

> **Atualizado em 2026-11-06 21:08 UTC — sonda de respostas de e-mail e fim do warm-up (tarefa 6.0).** Migração
> `alertas_06_sonda_respostas`: a fonte `email` ganhou `email_respostas_mudas` (🔴 quando as respostas de e-mail param
> de chegar; ver *Respostas de e-mail pararam de chegar*), os ramos 6 (`webhook_silent:email_inbound`) e 9
> (`resend_down`) saíram do detector do motor (eles liam o `warmup_log`, parado desde 28/09), o cron 37
> (`warmup_health_alert`) foi desagendado e o estado da fonte `warmup` limpo (já estava vazio). Detector `4274e8ef…` →
> `85efb7fe…` (17 ramos, cada um com o md5 de antes), `ob_alert_motivo` `7a857716…` → `c0489bf4…` → (21:57, ajuste do
> review: a sonda e o 🟢 passam a ler `messages_received` e `email_outbox`, não o `email_events` do alimentador externo)
> `d7e585e9…`, `ob_email_respostas_mudas` `e322ef28…` → `7a813236…`, `ob_email_respostas_limites` `9da026db…` → `449fc410…`,
> `ob_email_health_alerts` `08bcde6d…` → `83fc5bdf…`. Rollback: `../motor/alertas_06_rollback.sql`. **Observação de
> uma semana pendente** (`../motor/tasks/prd-alertas-acionaveis/6_task.md`). Rollback do ajuste:
> `../motor/alertas_06b_rollback.sql` (antes do `alertas_06_rollback.sql`).

> **Atualizado em 2026-11-06 — ajustes do review da 3.0 e edge v19.** `ob_bounce_guard_since` deixou de ser
> executável por `anon`/`authenticated` (pausava campanha via RPC pública). A edge **v19** grava `posted_at` no que o
> Discord aceitou (`ob_alert_marcar_postado`): desde a v19, `posted_at` é o registro positivo de "postado" também nas
> transições do reconcile v2. Publicada em 06/11 às 12:13:35 UTC (plataforma 22, `verify_jwt=false`; baixado = espelho `21c49e7b…`); as rodadas das 12:15 e 12:30 deram 200. Rollback: `index.v18.ts`.

> **Estado final em 06/11/2026 (tarefa 7.0 de `prd-alertas-acionaveis`, fechamento; observação de 2 semanas pendente).**
> Um pipeline só: cron **38** `ob_engine_alert` (`*/15`) → edge **`ob-engine-alert` v19** (plataforma 22, publicada
> 06/11 12:13:35 UTC, espelho `21c49e7b…`) → duas fontes, **`engine`** (`ob_engine_alerts()` `85efb7fe…`, 17 ramos) e
> **`email`** (`ob_email_health_alerts()` `83fc5bdf…` até 09/11; **desde a 8.0 `561c2823…`**: conta Resend, bounce
> inválido/bloqueio por campanha, sonda de respostas, vigia da higiene e, desde a 8.0, o alimentador do `email_events`)
> → reconcile v2 (`ob_alert_motivo` `d7e585e9…` até 09/11; desde a 8.0 `87067e8b…`; **desde a 8.0b (18:49) `2fd40e72…`**); disparo único (`eng_lifecycle:`,
> `spam_complaint:`); resumo diário (cron **80**, `5 12 * * 1-5`); higiene de e-mail (cron **127**, `*/10`). Fora:
> crons 37, 48, 49, 51, 52 e 62 (warm-up, travas e vigia). **Nada pausa campanha sozinho.** Reprodução de 30 dias,
> placar das suítes e objetivos medidos em `../motor/tasks/prd-alertas-acionaveis/qa_report.md`; consultas de
> medição em *Medição dos objetivos* (abaixo) e em `../motor/alertas_07_medicao.sql`.
> **Resultado do fechamento:** a meta de volume (≤ 4 mensagens por dia útil) **ficou fora** na reprodução de 30 dias —
> **4,68–5,32 por dia útil** com o resumo diário (3,68–4,32 sem ele); a fonte `email` sozinha deu 1,00 (exata) e a
> semana de 19/10 avisou ~46 h antes dos 4%. Limites não mudaram; propostas P1–P4 com a Karime (`qa_report.md`, seção 2).
> ⚠️ O `email_events` que a fonte `email` **e a higiene** (`ob_email_higiene_eventos_v2`) leem é alimentado por um
> **cliente externo** (`axios`, `rpc/ingest_email_event_v1`), não pelo `resend-webhook`: se ele parar, os avisos de
> bounce ficam cegos, domínio morto novo deixa de ser suprimido e reclamação de spam deixa de avisar. O vigia
> `email_higiene_parada` só vê se a rotina rodou, não se chegou evento; **desde 09/11 (tarefa 8.0) o alimentador tem
> vigia própria**: a chave `email_events_parado` (🟡); desde a 8.0b (18:49) ela abre quando **3 ou mais** eventos do nosso `resend-webhook` (`outbound_events`, resend/e-mail), recebidos nas últimas 24 h e há mais de 30 min, não têm o par no `email_events` pela mesma chave (`dedupe_key`)
> (ver *Eventos de e-mail pararam de chegar aos avisos de bounce*).

> **Atualizado em 2026-11-09 13:50 UTC — vigia do alimentador do `email_events` (tarefa 8.0, decisão K3).**
> Migração `alertas_08_email_events_parado`: a fonte `email` ganhou `email_events_parado` (🟡: 60 min sem evento no
> `email_events` com ≥ 10 no `outbound_events` resend/e-mail, qualquer dia e hora; retém até voltar), funções novas
> `ob_email_events_parado_limites` `eab72f0c…` e `ob_email_events_parado` `5fa3d882…`, `ob_email_health_alerts`
> `83fc5bdf…` → **`561c2823…`**, `ob_alert_motivo` `d7e585e9…` → **`87067e8b…`** (🟢 "o alimentador voltou a gravar").
> Detector do motor, `ob_tick`, crons e a edge `ob-engine-alert` (v19) não mudaram. Reprodução de 60 dias: 1 abertura
> (08/10 11:15 → 19:45). Rollback: `../motor/alertas_08_rollback.sql`.

> **Atualizado em 2026-11-09 18:49 UTC — regra "evento sem par" (tarefa 8.0b, decisão K8.1 da Karime; review ME1,
> MI2, MI3 da 8.0).** Migração `alertas_08b_evento_sem_par` (`20261109184940`, `statements[1]` `860d1671…`): a chave
> passa a comparar evento a evento — 🟡 com **3+ eventos** do nosso cano, das **últimas 24 h** e com **mais de 30 min**,
> sem o par no `email_events`; retém enquanto restar 1. `ob_email_events_parado` `5fa3d882…` → **`252f5a92…`**,
> `ob_email_events_parado_limites` `eab72f0c…` (guardada como `…_limites_v08`) → **`1df3d105…`** (3, 30 min, 24 h),
> `ob_alert_motivo` `87067e8b…` → **`2fd40e72…`**; a fonte `email` segue `561c2823…`. Reprodução de 03/06 a 09/11: 3
> aberturas, as três falhas do alimentador (08/10 05:30, 16/10 16:30, 29/10 14:00). Rollback:
> `../motor/alertas_08b_rollback.sql` (volta à regra da 8.0; depois dele, `alertas_08_rollback.sql` tira a chave).

> **Atualizado em 2026-11-11 16:31 UTC — vigia do NOSSO `resend-webhook` (tarefa 10.0).** Migração
> `alertas_10_resend_webhook_parado` (`20261111163113`, `statements[1]` `2b4cebd7…`) e a correção do 🟢
> `alertas_10b_motivo_so_sem_registro` (`20261111165126`, `097b56b6…`): a fonte `email` ganhou `resend_webhook_parado`
> (🟡: 3+ eventos do `email_events` sem o par no `outbound_events`, ou 3+ e-mails do motor sem nenhum evento nosso, das
> últimas 24 h e há mais de 30 min; retém enquanto restar 1). Funções novas `ob_resend_webhook_parado_limites`
> `38601f19…` (3, 30 min, 24 h) e `ob_resend_webhook_parado` `d0bd532b…`; `ob_email_health_alerts` `561c2823…` →
> **`0ad45f1c…`**, `ob_alert_motivo` `2fd40e72…` → `8b143e3e…` (10) → **`30d968d5…`** (10b). Detector do motor, `ob_tick`,
> crons, a 8.0b e as edges não mudaram. Reprodução de 03/06 a 11/11: 2 aberturas (24/07 17:00 — o `outbound_events`
> ainda vinha do worker do n8n —, 14/08 12:00). Rollback:
> `../motor/alertas_10_rollback.sql`. Ver *O nosso webhook do Resend parou*.

> **Atualizado em 2026-12-21 — avisos do OpenRouter (tarefa 13.0).** A fonte `engine` ganhou a peça **20) OPENROUTER**
> (detector `95932fce…` → **`b6a79aac…`**, 18 peças), que chama `ob_openrouter_alerts()`: `openrouter_saldo`,
> `openrouter_config:<código>` e `openrouter_sonda_parada`. Registro de cada chamada em `ob_ia_chamadas`, sonda de saldo
> de hora em hora (cron 150 → edge `ob-ia-saldo` → `ob_ia_saldo`). Ver *OpenRouter: saldo, falha da conta e sonda*.

## Como funciona (v19, desde 06/11)
1. Cron **`ob_engine_alert`** (jobid 38, `*/15 * * * *`) chama a edge **`ob-engine-alert`** com `{}` (gate `x-li-secret`).
2. A edge chama, em sequência e **isoladas** (erro numa não impede a outra):
   - **`ob_alert_reconcile_engine_v2()`** — atualiza o status visto das campanhas (`ob_campaign_status_visto`),
     roda o detector **`ob_engine_alerts()`** e faz o diff contra `ob_alert_state` (fonte `engine`);
   - **`ob_alert_reconcile_email()`** — a fonte `email`: o detector **`ob_email_health_alerts()`** (bounce da conta
     Resend e por campanha, desde a 3.0; ver *Avisos de bounce*).
   Cada uma tem `statement_timeout=30s` próprio e devolve as transições **`open`**, **`escalate`** (o nível subiu,
   com `severity_antes`) e **`recover`** (com `motivo_classe` = `resolvido`/`encerrado` e `motivo`). Tudo vai para
   `ob_alert_log`, agora com `severity_antes`, `motivo_classe`, `motivo` e `antes` (severity, title e nível avisado
   de antes da transição, para o desfazer).
   **Histerese (review A1, 06/11):** `ob_alert_state.nivel_avisado` guarda o maior nível já avisado desde a
   abertura. "🔴 Piorou" só sai quando o nível passa **desse** máximo. A descida só atualiza o estado (log
   `deescalate`, sem mensagem) e a nova subida até um nível já avisado também (log `reescalate`, sem mensagem).
   Uma severidade que oscila `warn → error → warn → error` dá **um** "Piorou", não dois.
3. A edge posta as transições com **`notify=true`** de cada fonte (formato abaixo) e, **desde a v19**, marca
   `posted_at` no que o Discord aceitou (`ob_alert_marcar_postado(fonte, transitions_posted)`; se a marcação falhar,
   nada é reenviado nem desfeito, e a resposta traz `mark_error` e `mark_transitorio`, com 503 se transitório e 500
   se de configuração). Responde o status **por fonte**
   (`fontes.engine`, `fontes.email`).
4. Em seguida, se o Discord não recusou nada, varre a **faixa de disparo único** (`ob_alert_oneshot_claim()`):
   ciclo de vida do engajamento hoje e, a partir da 4.0, reclamação de spam. É a retentativa do `{mode:"event"}`.
5. Nos dias úteis às 12:05 UTC o cron **`ob_alert_digest`** chama a edge com `{"mode":"digest"}` → resumo diário.
6. **Se o Discord recusar** (status ≠ 2xx ou falha de rede), o que já saiu fica postado (lotes de 10) e o resto vai
   para **`ob_alert_desfazer(p_recusadas)`** (review B3): abertura recusada → o estado sai e reabre no ciclo
   seguinte; escalada recusada → `severity`, `title` e `nivel_avisado` voltam aos de antes e escala de novo no ciclo
   seguinte; fechamento recusado → o estado já saiu, então ele só é marcado. Nos três casos a linha do
   `ob_alert_log` ganha **`discord_recusou_em`**: é assim que a contagem de mensagens desconta o que não saiu e que
   um fechamento perdido aparece (ver *Comandos*). Disparo único recusado → `ob_alert_oneshot_unclaim`.

### Formato das mensagens (v18)
| Transição | Título | Cor | Descrição |
|---|---|---|---|
| abertura `warn` | 🟡 Atenção — *título* | amarelo | o detalhe |
| abertura `error` | 🔴 Ação — *título* | vermelho | o detalhe |
| escalada `warn` → `error` | 🔴 Piorou — *título* | vermelho | "Passou de atenção para ação." + o detalhe |
| fechamento `resolvido` | 🟢 Resolvido — *título* | verde | **1ª linha = o motivo**; depois "Último aviso: …" |
| fechamento `encerrado` | ⚪ Encerrado — *título* | cinza | **1ª linha = o motivo**; depois "Último aviso: …" |
| fechamento sem classe | ⚪ Encerrado — *título* | cinza | "Motivo não informado." (sem prova nunca se diz "resolvido") |
| ciclo de vida | ▶️ ⏸️ ⏹️ 🏁 *título* | azul | igual à v17 |
| reclamação de spam (4.0) | 🔴 Ação — *título* | vermelho | o detalhe |

**Classes de fechamento** (`ob_alert_motivo(alert_key, source, opened_at)`, calculada **antes** de remover o estado):

| Família | 🟢 resolvido | ⚪ encerrado |
|---|---|---|
| `campaign_stale` / `campaign_starved` | houve envio real (`ob_activities`: e-mail, convite, mensagem, visita, curtida, comentário) **depois** de `opened_at` | campanha pausada / arquivada / encerrada / removida / outro status; **fila suspensa à espera do remetente** ("N pessoa(s) paradas até ele voltar ou ser trocado", conferida **antes** de "cadência terminou"); cadência terminou (nenhuma matrícula viva); sem envio pendente (só `wait`/`end`/`condition` pela frente); janela da campanha fechou; e, se nada disso, "a fila deixou de atender às condições do alerta" |
| `sender_stuck` | remetente reativado | **fila suspensa à espera do remetente** (N pessoas em `paused_sender`, conferida antes de "a fila terminou"); fila do remetente terminou; as campanhas com fila nele estão fora de `active`; remetente removido |
| `cold_call_enrich:pedido_sem_retorno` (desde 16/11, `cold-call/022`, substitui a `pendente_48h`) | — (sem ramo próprio no `ob_alert_motivo`) | o genérico "A condição deixou de aparecer, sem prova de solução." Abre quando um pedido ao Apollo **inteiro** fica sem retorno há mais de 2 h (até 7 dias); quem o Apollo omitiu de um pedido que voltou não abre — o cron `ob_cold_call_enrich_omitidos` o fecha como `not_found` |
| `cold_call_enrich:fecho_omitidos_parado` (desde 16/11, `cold-call/024`) | — (sem ramo próprio no `ob_alert_motivo`) | o genérico "A condição deixou de aparecer, sem prova de solução." Abre quando uma linha fica `pending` há mais de 3 h num pedido ao Apollo que já voltou: o cron `ob_cold_call_enrich_omitidos` parou, falha ou a irmã resolvida não é prova de retorno (fecho à mão com motivo) |
| `cold_call_enrich:pendente_48h` (aposentada em 16/11; fechou 🟢 às 13:30 com o texto abaixo, impreciso: os pedidos saíram de `pending` pelo fecho dos omitidos, não por retorno) | os pedidos da janela saíram de `pending` (o retorno do Apollo chegou) | **"Encerrado sem solução"**: um pedido que esteve na janela passou de 7 dias ainda pendente (RF-22); **"Encerrado sem prova de solução"**: ainda há pedido pendente na janela (a checagem do cold call pode ter falhado) |
| `webhook_silent:*` | chegou evento novo depois de `opened_at` (`unipile`: `li_webhook_raw`; `email_inbound`: resposta no `warmup_log`) | "sem prova de solução": nenhum evento novo desde o aviso |
| `email_respostas_mudas` (6.0) | chegou resposta de e-mail em `messages_received` depois de `opened_at` ("As respostas de e-mail voltaram a chegar (a primeira em DD/MM às HH:MI UTC).") | "sem prova de solução": nenhuma resposta desde o aviso (aberta, a chave fica emitida até chegar resposta, então na prática fecha 🟢) |
| `email_events_parado` (8.0b) | o par chegou ao `email_events` **depois** de `opened_at` para um evento do nosso cano que já estava sem par na abertura ("Os eventos que faltavam voltaram a ser gravados no email_events (o primeiro par chegou em DD/MM às HH:MI UTC). Os avisos de bounce se atualizam sozinhos.") | "Encerrado sem prova de solução: os eventos sem par saíram da janela de 24 h sem o par chegar ao email_events." (as 24 h vêm dos limites; um par atrasado que chegou antes da abertura não prova nada) |
| `resend_webhook_parado` (10.0/10b) | um evento nosso (`outbound_events`) gravado **depois** de `opened_at` que é o par de um evento do `email_events` sem par na abertura, ou o evento de um e-mail do motor que estava **sem** evento nosso na abertura ("O nosso webhook voltou a registrar os eventos que faltavam (o primeiro chegou em DD/MM às HH:MI UTC). O andamento das campanhas se atualiza com os eventos que o Resend reenviar.") | "Encerrado sem prova de solução: os eventos e os e-mails sem registro saíram da janela de 24 h sem chegar ao nosso webhook." (um evento novo de um e-mail que já tinha registro, ou um evento nosso qualquer, não prova nada) |
| `li_account_down` | a conta está ativa e enviou (convite ou mensagem) depois de `opened_at` | "A conta foi desativada." · "A conta foi removida." · "sem prova de solução": a conta não enviou nada desde o aviso |
| `eng_error` | a rotina reagiu com sucesso (`li_post_reacted`) depois de `opened_at` | "sem prova de solução": nenhuma reação com sucesso desde o aviso |
| `li_engage_error` | visita, curtida ou comentário `done` depois de `opened_at` (fora a pré-conferência) | "sem prova de solução": nenhuma ação de engajamento deu certo desde o aviso |
| `bounce_invalido:*` / `bounce_bloqueio:*` / `resend_conta_bounce` (3.0) | a taxa medida **agora** está abaixo do limite de atenção, com 200+ envios em 7 dias ("A taxa voltou para X% em 7 dias (N de M envios), abaixo do limite de atenção de Y%.") | campanha pausada / arquivada / encerrada / outro status ("…o bounce dela deixou de ser acompanhado"); campanha removida; menos de 200 envios em 7 dias ("a taxa deixou de ser medida"); taxa ainda acima ("sem prova de solução") |
| fontes aposentadas (`ob_bounce_watch`, `warmup`) | — | sempre encerrado, **sem mensagem** (`notify=false`) |
| demais | — | "A condição deixou de aparecer, sem prova de solução." |
| erro ao conferir | — | "Não foi possível conferir o motivo do fechamento (erro SQLSTATE)." + `raise warning` |

O ramo `email_inbound` de `webhook_silent:*` ficou no motivo sem uso: a chave saiu do detector em 06/11 (6.0).
**Regra (review M3, 06/11):** 🟢 só com prova positiva lida no banco depois de `opened_at`. O alerta também some do
detector quando a condição deixa de ser medida (conta desligada, campanha sem fila, janela fechada), e isso não é
solução: sem prova, ⚪. Uma família nova entra como "demais" (⚪) até ganhar a linha dela aqui e em `ob_alert_motivo`.

### Resumo diário (`{mode:"digest"}`)
- Cron **`ob_alert_digest`** (jobid 80) `5 12 * * 1-5` (12:05 UTC = 9h05 de Brasília, BRT sem horário de verão).
  Era `0 12`; foi para o minuto 5 (review B4) para ler o estado **já reconciliado** pela rodada das 12:00 do jobid 38
  (que leva ~10 s para commitar) e não postar no mesmo segundo que ela no mesmo webhook (o Discord limita ~5 posts
  a cada 2 s, e o resumo recusado não tem retentativa).
- `ob_alert_digest(3)`: os alertas com `notify=true` abertos há **mais de 3 dias**, **só das fontes do reconcile**
  (`engine`, `email`, `warmup`), do mais antigo ao mais novo, mais uma linha por fonte com a idade da **última
  rodada boa** (`ob_alert_fonte_rodada`).
- Um embed só: "📋 Resumo diário — N alertas abertos há mais de 3 dias"; cada item com ícone e palavra, título,
  "aberto há N dias" e o detalhe (até 300 caracteres). Descrição até **4.096** caracteres; o que não couber vira
  "+N alertas não listados". Rodapé: "Última rodada boa · alertas do motor: há X min · alertas de e-mail: há X min".
- **Vazio não posta.** Se uma fonte passou de **1 h** sem rodada boa, o resumo sai mesmo sem alerta, com a linha
  "⚠️ alertas do motor: última rodada boa há 2 h. Os alertas podem estar desatualizados."
- O vigia antigo (`ob_bounce_watch`) **fica fora do resumo** (review M1, migração `alertas_02c_resumo_sem_vigia`,
  06/11 06:43 UTC). O estado dele é um cooldown que nunca fecha: com o filtro original de 25 h, o primeiro resumo
  teria saído com 9 de 10 itens dele, com a taxa da vida inteira e "aberto há 65 dias". Desde 06/11 08:50 (3.0) o
  vigia está desligado e as 12 linhas dele foram fechadas (encerrado, sem mensagem).

### Aposentar o vigia antigo (`ob_bounce_watch`) e o alerta do warm-up — a ORDEM importa (review B5)
✅ **Vigia: feito em 06/11 08:50 UTC** (migração `alertas_03b_ligar_fonte_email`, nesta ordem; conferido: 0 jobs, 0
linhas `ob_bounce_watch`, 12 fechamentos `encerrado`). Que a limpeza não postou nada se prova por quatro fatos, não por
`posted_at` (que o v2 só passou a gravar com a v19): a migração aborta se a limpeza devolver `notify` (e commitou);
a limpeza é SQL, e a edge só chama `engine` e `email`; o vigia não rodou depois de 08:50 (`cron.job_run_details`);
a 1ª rodada depois (09:00) postou só as 2 chaves `email`.
✅ **Warm-up: feito em 06/11 21:08 UTC** (migração `alertas_06_sonda_respostas`, na mesma ordem): `cron.unschedule`
do 37 e depois `ob_alert_reconcile_v2('warmup')`, que não tinha nada a fechar (a fonte `warmup` estava vazia em
`ob_alert_state` desde 20/08). A migração aborta se o cron continuar agendado, se a limpeza devolver `notify` ou se
sobrar linha `warmup`.
O `ob_bounce_watch` usa `ob_alert_state.last_seen_at > now() - cooldown` como trava de repetição, e o cron 37
(`warmup`) usa o reconcile v1 sobre o mesmo estado. Limpar o estado com o cron ainda ativo faz o vigia **repostar
tudo** no minuto seguinte (hoje ~9 campanhas acima de 2%) e recriar as linhas. Por isso, na mesma migração
(3.0 para o vigia, 6.0 para o warm-up):
1. **primeiro** `select cron.unschedule(51);` (vigia `ob_bounce_watch`) — ou `cron.unschedule(37)` para o warm-up;
2. **depois** a limpeza pelo reconcile v2: `select * from ob_alert_reconcile_v2('ob_bounce_watch');` (ou
   `('warmup')`). As duas fontes já estão aposentadas no v2: conjunto vazio, tudo fecha com `notify=false`, sem
   mensagem no canal.
Ao contrário (limpar e depois desligar), o canal recebe a enxurrada do vigia antes do `unschedule`.

## Avisos de bounce (fonte `email`, desde 06/11)

O detector `ob_email_health_alerts()` roda na fonte `email` a cada 15 min. Janela: **7 dias corridos até agora**.
Denominador: os `email.sent` do Resend (`email_events`). Categoria de cada bounce: `ob_bounce_categoria` (tarefa
1.0). Limites (Karime, 05/11) e banda num lugar só: `select * from ob_email_bounce_limites();`.

| Aviso (chave) | 🟡 Atenção | 🔴 Ação | Volta para atenção abaixo de | Fecha abaixo de | Mínimo |
|---|---|---|---|---|---|
| **Bounce da conta** (`resend_conta_bounce`) — todos os envios e bounces da conta, dentro e fora das campanhas | acima de 3% | acima de 3,5% | em 3% ou menos | em 2,5% ou menos | 200 envios |
| **Endereço inválido** (`bounce_invalido:<campanha>`) — endereço inexistente + domínio sem servidor | a partir de 2% | a partir de 3% | 2,25% | 1,25% | 200 envios na campanha |
| **Bloqueio dos destinatários** (`bounce_bloqueio:<campanha>`) — filtro ou política do destinatário | a partir de 1% | a partir de 2% | 1,5% | 0,5% | 200 envios na campanha |

**Histerese.** Abrir e subir usam os limites exatos. Quem já está aberto só desce ou fecha abaixo de `limite − banda`
(conta 0,5 · inválido 0,75 · bloqueio 0,5 ponto). Sem isso, a mesma chave abria e fechava até 14 vezes em 30 dias. A
banda saiu da reprodução de 30 dias (07/10 → 06/11): 77 mensagens sem banda, **21** com ela (0,95 por dia útil); o
vigia tinha postado 420. O detector lê o próprio estado (`ob_alert_state`, `source='email'`) para saber quem já está
aberto; o detalhe de cada aviso diz em que taxa ele fecha (na conta, que é "acima de", "em 3% ou menos" / "em 2,5% ou
menos"). Abaixo de 200 envios na janela nada é medido, e uma campanha fora de `active` não emite: o aviso fecha ⚪ com
o motivo. **Campanha de volume baixo** (menos de 200 envios em 7 dias, como a Talent Pool US email, que nunca passou de
166) fica sem aviso por campanha, só com o da conta — decisão da Karime de 06/11 (K1).

**O que cada aviso significa e o que fazer**

- **🟡 Bounce da conta acima de 3%.** A conta inteira do Resend está chegando ao limite dele (4%), acima do qual ele
  pode pausar **todos** os envios de e-mail da Luby. O detalhe traz a taxa, os bounces por tipo e as 3 campanhas que
  mais contribuem. Fazer: olhar os avisos dessas campanhas e limpar a lista delas antes de chegar a 4%.
- **🔴 Bounce da conta acima de 3,5%.** Decidir **no mesmo dia** se pausa as campanhas que mais contribuem (parada
  de emergência no `CLAUDE.md`). O sistema não pausa nada sozinho.
- **🟡 Endereço inválido (2%).** A lista da campanha tem endereços que não existem ou domínios sem servidor
  ("domínio sem servidor" = o Resend não achou o domínio ou não conseguiu conexão por 14 h). Fazer: limpar ou validar
  a lista antes de carregar mais gente. A 4.0 vai suprimir o domínio morto automaticamente.
- **🔴 Endereço inválido (3%).** Decidir se pausa a campanha até limpar a lista.
- **🟡 Bloqueio (1%).** Os servidores dos destinatários estão recusando as mensagens por filtro ou política (Mimecast,
  regra de transporte, conteúdo, link). É reputação ou conteúdo, não a lista. Fazer: rever texto e links da cadência
  e a saúde das caixas listadas no detalhe (um `5.7.509 … does not pass DMARC` no diagnóstico é do **nosso** DNS).
- **🔴 Bloqueio (2%).** Decidir se pausa a campanha e rever texto, links e caixas antes de retomar.
- **🔴 Piorou** — passou de atenção para ação (sai uma vez por nível; a oscilação perto do limite não repete).
- **🟢 Resolvido** — a taxa medida agora voltou para baixo do limite de atenção, com 200+ envios.
- **⚪ Encerrado** — a campanha foi pausada, arquivada ou encerrada, ou teve menos de 200 envios em 7 dias: a taxa
  deixou de ser medida, o que **não** quer dizer que a lista melhorou.

**Consultas**
```sql
-- o que a fonte diria agora (sem gravar nada; lê o estado para a histerese)
select alert_key, severity, title, detail from ob_email_health_alerts();
-- as taxas de 7 dias por campanha, sem limite nenhum
select b.campaign_id, c.name, sum(enviados) envios, sum(inexistente + dominio) invalido, sum(bloqueio) bloqueio, sum(outro) outro
  from ob_email_envios_bounces(now() - interval '7 days', now()) b left join ob_campaigns c on c.id = b.campaign_id
 group by 1, 2 order by 3 desc;
-- avaliar num instante do passado (reprodução): p_abertos = estado daquele instante, p_status = status das campanhas
select * from ob_email_health_alerts('2026-10-22 12:00+00', '{}'::jsonb);
```
**Custo** (06/11; critério da Karime: ≤ 2 s no p95 e nenhuma falha por tempo, medido em 2 semanas na 7.0): ~0,1 s a quente (84 ms com o índice `idx_email_events_sent_created_pmid`, parcial em `email.sent`, criado
com `CONCURRENTLY` às 10:01); nas 7 primeiras rodadas reais 0,51–1,71 s, com um pico de 4,84 s (09:15) por leitura a frio do
`email_outbox`. Medir: `origin_time` de `rpc/ob_alert_reconcile_email` em `edge_logs` (`query_logs`) ou a consulta de
`pg_stat_statements` em *Comandos*. Detalhes em `../motor/tasks/prd-alertas-acionaveis/3_task.md`.

### Respostas de e-mail pararam de chegar (`email_respostas_mudas`, fonte `email`, NO AR desde 06/11 21:08; fontes próprias desde 21:57)

Substitui as sondas do warm-up (ramos 6 e 9 do motor, mortas desde 28/09). Vigia o **cano que tira da cadência quem
respondeu**: o webhook `email-inbound` grava cada resposta em `messages_received` (canal e-mail) por
`ob_register_inbound`, com `reply_at = now()` na inserção (a hora de **chegada** ao motor) e chama o `ob_stop_on_reply`.
Desde 28/07 ele é ponto único (o poller IMAP está desligado). Os envios contados são os do próprio motor
(`email_outbox.sent_at`).

> ⚠️ **Correção de 06/11 21:57 (review A1/A2, migração `alertas_06b_sonda_cano_proprio`).** A 1ª versão (21:08) lia
> respostas e envios do `email_events`, que **não** é gravado pelo nosso `resend-webhook` (este grava o
> `outbound_events`): quem grava o `email_events` é um **cliente externo** (`axios`, fora do Supabase, via
> `rpc/ingest_email_event_v1`). O "silêncio" de 07–08/10 que a 1ª reprodução achou foi **esse alimentador parado**
> (~03h a ~19h UTC de 08/10: 0 linhas no `email_events`, 2.408 no `outbound_events` e 15 respostas em
> `messages_received` de 04h a 18h) — o recebimento e o stop-on-reply funcionaram. E com os envios lidos do mesmo
> alimentador, uma morte dele numa sexta à tarde nunca abriria (139 de 745 mortes simuladas). Agora nenhuma das duas
> leituras depende dele. O alimentador externo é da Karime e fica (K3, 09/11); desde a tarefa 8.0 ele tem vigia própria,
> a chave `email_events_parado` (ver *Eventos de e-mail pararam de chegar aos avisos de bounce*, abaixo).

| | Valor | Onde |
|---|---|---|
| Abre (🔴 ação) | **nenhuma resposta em `messages_received` (e-mail) nas últimas 24 h**, com **≥ 400 envios** do motor (`email_outbox.sent_at`) nas **48 h anteriores** a essas 24 h, em **dia útil (UTC) entre 14h00 e 23h59 UTC** | `ob_email_respostas_limites()` — o único lugar dos limites |
| Continua aberto | enquanto não chegar resposta — em qualquer dia e hora e com qualquer volume (retenção pelo estado da fonte) | `ob_email_respostas_mudas(p_agora, p_aberta)` |
| Fecha | 🟢 "As respostas de e-mail voltaram a chegar (a primeira em DD/MM às HH:MI UTC)." com resposta em `messages_received` depois da abertura; ⚪ sem prova de solução se o estado sumir sem resposta | `ob_alert_motivo` |

**Calibração (reprodução de 60 dias com as fontes próprias, 06/11).** A cada 15 min de 07/09 20:00 a 06/11 21:00 com a
função publicada e o estado simulado: **0 aberturas**. Taxa de resposta medida (29/09–05/11): **0,976%** dos envios.
O maior silêncio de resposta em dia útil, entre 14h00 e 23h59 UTC, foi de **12,8 h** (21/09, segunda), depois 10,2 h
(14/09), 9,4 h (26/10), 8,8 h (03/11). Grade (aberturas em 60 dias e chance de zero respostas por acaso, numa janela
de H horas com o mínimo exato de envios, pela taxa medida):

| H \ mínimo em 48 h | 400 | 1.000 | 1.200 |
|---|---|---|---|
| 12 h | 0 · P(0) 37,7% | 0 · P(0) 8,7% | 0 · P(0) 5,3% |
| 16 h | 0 · P(0) 27,2% | 0 · P(0) 3,9% | 0 · P(0) 2,0% |
| **24 h** | **0 · P(0) 14,2% (publicado)** | 0 · P(0) 0,76% | 0 · P(0) 0,29% |

P(0) = e^(−taxa × mínimo × H/48): é o pior caso, com o volume no mínimo. No volume real (dia útil com p10 de ~420
envios, ~840 em 48 h) ela é bem menor, e o histórico não abriu nenhuma vez. Subir o mínimo (1.000–1.200) ou baixar as
horas (12–16 h; o 12 h fica a 0,8 h do pior silêncio real) é decisão da Karime: trocar o corpo de
`ob_email_respostas_limites()`. Detalhes em `../motor/tasks/prd-alertas-acionaveis/6_task.md`.

**Morte do cano (simulação, 745 instantes de hora em hora de 29/09 a 30/10).** Se o `messages_received` parasse em T0 e
o motor seguisse enviando, com 24 h × 400: **745/745 avisados em até 7 dias**, atraso médio 32,9 h, máximo 101 h (morte
na sexta, avisada na terça). Na 1ª versão (envios lidos do alimentador), 139 de 745 ficavam sem aviso.

**O que fazer.** Conferir no Resend o recebimento de e-mails dos domínios de resposta (`ob_inbound_domains`) e se o motor
está registrando as respostas que chegam (`email-inbound`, `webhook-recebimento-RUNBOOK.md`). Enquanto o registro estiver
parado, quem responde não sai da cadência (`ob_stop_on_reply`) e pode receber o próximo e-mail.

**Fechar à mão (review B2).** A chave só fecha com uma resposta nova. Se o e-mail parar **de propósito** (sem campanha
de e-mail, ou o `email-inbound` trocado por outro cano), ela fica 🔴 no estado e no resumo diário. Para encerrar:
fechar pelo reconcile v2 com o conjunto vazio da fonte, sem mensagem, numa transação curta fora de :00/:15/:30/:45:
```sql
-- conferir antes que só ela muda (as outras chaves da fonte email voltam no ciclo seguinte se ainda valerem)
select * from ob_alert_reconcile_v2_aplicar('email',
  (select coalesce(jsonb_agg(to_jsonb(a)) filter (where a.alert_key <> 'email_respostas_mudas'), '[]'::jsonb)
     from ob_email_health_alerts(now()) a));
```
O fechamento sai ⚪ ("Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso.") no
`ob_alert_log`; como a chamada é manual e não passa pela edge, **nada é postado** no canal. Só funciona se a condição
de abertura não valer mais (menos de 400 envios do motor nas 48 h da janela, ou fora da faixa até lá): com envio de
e-mail em curso e sem resposta, a sonda **reabre** na rodada seguinte, como deve. Se o cano for trocado de vez, a sonda
também precisa trocar de fonte.

**Warm-up não mascara (review B3).** As respostas do warm-up não entram em `messages_received`: o `email-inbound` as
desvia antes (em 14–18/09, com 216–278 `email.received`/dia do warm-up no `email_events`, o `messages_received` teve
3–20 por dia). O cron 36 (`warmup_tick`) foi desagendado em 09/11/2026 (`motor/alertas_06c_desagendar_warmup_tick.sql`); se for religado e voltar a enviar, a sonda segue medindo só as respostas de verdade.

```sql
-- o que a sonda diria agora (sem gravar nada)
select * from ob_email_respostas_mudas(now(), exists (select 1 from ob_alert_state where alert_key = 'email_respostas_mudas'));
-- a última resposta registrada e os envios do motor na janela
select (select max(reply_at) from messages_received where channel = 'email') as ultima_resposta,
       (select count(*) from email_outbox where sent_at >= now() - interval '72 hours'
                                             and sent_at <  now() - interval '24 hours') as envios_48h_antes;
-- os limites
select * from ob_email_respostas_limites();
```
**Custo:** com resposta recente, 0,5 ms (leitura do índice `idx_messages_received_reply_at`, que já existia); no
silêncio, ~11 ms (conta ~2.000 envios em `email_outbox`). A fonte `email` ficou igual (md5 `83fc5bdf…`).

### Eventos de e-mail pararam de chegar aos avisos de bounce (`email_events_parado`, fonte `email`, NO AR desde 09/11 13:50 UTC; regra "evento sem par" desde 18:49)

Vigia do **alimentador externo** do `email_events` (decisão K3 da Karime, 09/11; tarefa 8.0,
`../motor/tasks/prd-alertas-acionaveis/8_task.md`). O `email_events` é gravado por um sistema da Karime (cliente
`axios`, `rpc/ingest_email_event_v1`), fora do Supabase; o nosso `resend-webhook` grava o `outbound_events`
(`provider='resend'`, `channel='email'`) com **os mesmos eventos do Resend**, com a mesma chave por evento
(`email_events.dedupe_key = 'resend:' || outbound_events.provider_event_id`; atraso entre eles logo abaixo; os mesmos 9 tipos — `sent`, `delivered`, `opened`, `delivery_delayed`, `bounced`,
`clicked`, `received`, `suppressed`, `complained` —, com contagens iguais desde que o warm-up parou; o `email_events`
tem a mais só os eventos do warm-up, que o `ingest_outbound_event` descarta). Quem lê o `email_events`: os avisos de
bounce da fonte `email` e a higiene (`ob_email_higiene_eventos_v2`, supressão de domínio morto e aviso de reclamação
de spam). Fora do motor, o gatilho `email_events_apply_v2_after_insert` → `apply_email_event_v2` grava
`people.do_not_contact = true` e `people.email_status` no bounce e na reclamação (e só `email_status` nos eventos
positivos); quem lê isso é o `ob_offer_email_eligible`, usado pelos carregadores de e-mail da Talent Pool
(`ob_load_tp_email` e `ob_load_tp_email_capped`). ⚠️ O `ob_load_tp_email_capped` **roda por cron**: jobid **63**
`ob_load_tp_email_daily` (`0 6 * * 1-5`, ativo em 09/11, última rodada 06:00 `succeeded`) — não é só manual. Com o
alimentador parado, uma carga da TP pode matricular quem deu bounce ou reclamou no buraco; o envio do motor ainda
passa pelo `ob_suppression`, que o `ob_stop_on_bounce` grava pelo **nosso** cano (só bounce definitivo). Os envios e o
stop-on-reply do motor `ob_*` e a sonda de respostas **não** dependem dele.

**Atraso entre os canos (review MI1 da 8.0, medido em 60 dias, 10/09 → 09/11, 126.119 pares pela mesma chave, nos dois sentidos).** Normalmente o mesmo evento chega aos dois no mesmo segundo: p50 0,6 s quando o `email_events` chega depois e 0,07 s quando o nosso chega depois. O **nosso** cano atrasou no máximo **1 min 56 s** (3 eventos acima de 60 s). O **`email_events`** atrasou mais de 30 min em 2.943 eventos, todos em três falhas do alimentador: **08/10** (parado de 03:36 a 19:36, até 20 h 06 min de atraso), **16/10** (vazio de 15:58 a 16:44, 157 eventos com mais de 1 min e até 3 h 01 min) e **29/10** (até 45 min, com o resto fluindo). Nenhum evento do nosso cano ficou sem par. Antes da janela, em **24/07**, quem atrasou foi sobretudo o **nosso** webhook (até **8 h 27 min**, retentativas do Svix depois de o `resend-webhook` falhar), e o alimentador até **2 h 46 min**. A medida antiga ("7 dias: p50 0,5 s, p99,9 4,9 s, máximo 9 s") vale só para 02–09/11; o cabeçalho da migração e o comentário de `ob_email_events_parado_limites()` publicados ainda a citam (corrigir na próxima migração da chave).

| | Valor | Onde |
|---|---|---|
| Abre (🟡 atenção) | **3 ou mais** eventos do nosso cano (`outbound_events`, resend/e-mail) recebidos em `[agora − 24 h, agora − 30 min)` **sem o par** no `email_events` (mesma chave: `dedupe_key = 'resend:' || provider_event_id`, índice único `uq_email_events_dedupe_key`), **em qualquer dia e hora** (8.0b) | `ob_email_events_parado_limites()` — o único lugar dos limites (3, 30 min, 24 h); o texto e o motivo leem daqui |
| Continua aberto | enquanto restar **1** evento sem par na janela (retenção pelo estado da fonte) | `ob_email_events_parado(p_agora, p_aberta)` |
| Fecha | quando não restar nenhum: 🟢 "Os eventos que faltavam voltaram a ser gravados no email_events (o primeiro par chegou em DD/MM às HH:MI UTC). Os avisos de bounce se atualizam sozinhos." com o par gravado depois da abertura; ⚪ "…os eventos sem par saíram da janela de 24 h sem o par chegar ao email_events." | `ob_alert_motivo` |

**O texto (8.0b, MI2/MI3).** "N evento(s) do Resend que o nosso webhook recebeu nas últimas 24 h não foram gravados na
tabela email_events pelo sistema externo depois de 30 min (o mais antigo é de DD/MM às HH:MI UTC)." + "Ele não grava nada
desde …: a parada é total." ou "Ele segue gravando outros eventos (o último em …): a falha é parcial, com eventos
perdidos ou atrasados." — os números vêm dos limites; não diz mais "normal fora do horário de envio". O nosso webhook
atrasado **não** acusa o alimentador: o par dele já existe (o caso de 24/07).

**Calibração da 8.0b (reprodução de 03/06 a 09/11 18:00, 15.337 pontos de 15 min, estado simulado, conferida com a
função publicada em 157 pontos sem diferença; `../motor/alertas_08b_evento_sem_par.reproducao.sql`):** **3 aberturas**,
as três falhas do alimentador, e nada mais — **08/10 05:30 → 09/10 07:30** (26 h, até 2.624 sem par; 🟢 primeiro par às
20:18), **16/10 16:30 → 19:15** (2,75 h, até 65; 🟢 18:19) e **29/10 14:00 → 14:30** (0,5 h, até 8; 🟢 14:01). 24/07 e
19/08 não abrem (no máximo 2 e 1 sem par ao mesmo tempo). **Janela de 24 h:** desde 10/08 todo intervalo de 24 h teve ≥ 4
eventos no nosso cano e o maior buraco entre dois foi de 16,3 h (domingo → segunda): uma parada que começa no fim de semana
abre e fica retida. **Custo:** uma busca no índice único por candidato — pior caso a frio 1,63 s (04/09 12:00, 6.485
candidatos) e 1,51 s com o alimentador parado (08/10 19:00); a quente, 12 ms com o volume de hoje. Nenhum índice novo.
Detalhes em `../motor/tasks/prd-alertas-acionaveis/8_task.md` (8.0b).

**Histórico — regra da 8.0 (09/11 13:50 → 18:49):** "60 min sem nada no `email_events` com ≥ 10 eventos no nosso cano".

**Calibração (reprodução de 60 dias, 09/09 → 09/11, a cada 15 min, com as funções publicadas):** **1 abertura**, a de
**08/10 às 11:15 UTC**, fechada 🟢 às **19:45** (8,5 h; o primeiro evento voltou às 19:36). O alimentador tinha
parado às 03:36. Pontos com o `email_events` vazio e o nosso cano recebendo, desde 03/06, por mínimo N: N = 1 abre
também 24/07 e 19/08; N = 2–3 abre 24/07; de N = 4 para cima, só o 08/10. Essas duas janelas de julho/agosto tinham 1 a 3
eventos e eram **atraso de um cano em relação ao outro**, não parada: em 24/07 o **nosso** webhook recebeu 4 dos 5
eventos dessas janelas de 12 min a 8 h 27 min depois do alimentador e o alimentador recebeu o 5º 14 min depois do nosso;
em 19/08 o alimentador gravou 36 min depois (review MI1). Com N = 10 a folga é de ~3× sobre o pior falso visto. O que N custa em atraso para avisar uma parada real
(simulação de 1.296 instantes de parada, de hora em hora, 09/09 → 01/11):

| N | 08/10 abriria às | atraso médio | atraso máximo | dia útil (médio / máx.) | fim de semana (médio / máx.) |
|---|---|---|---|---|---|
| 1 | 04:45 | 1,5 h | 16,3 h | 1,2 / 9,3 h | 2,3 / 16,3 h |
| 3 | 07:00 | 2,7 h | 23,3 h | 1,4 / 10,0 h | 5,7 / 23,3 h |
| 5 | 09:00 | 5,5 h | 46,3 h | 2,1 / 33,5 h | 13,5 / 46,3 h |
| **10 (publicado)** | **11:15** | **9,7 h** | **61,3 h** | **3,2 / 61,3 h** | **25,3 / 60,3 h** |
| 20 | 11:15 | 12,9 h | 63,8 h | 4,6 / 63,8 h | 32,8 / 61,3 h |

Leitura: nenhuma parada fica sem aviso; o atraso longo é o de parada na sexta à noite ou no fim de semana, avisada
quando o envio volta na segunda (é quando a cegueira importa: os bounces dos envios novos). Baixar N avisa mais cedo de
madrugada e no fim de semana, com o risco dos falsos de julho/agosto abaixo de 4. Mudar é decisão da Karime: trocar o
corpo de `ob_email_events_parado_limites()`.

**O que fazer.** Conferir se o sistema externo que grava o `email_events` está no ar e se o webhook do Resend para ele
está ativo. Quando ele volta, os eventos atrasados entram (em 08/10 entraram ~2.800 com `event_ts` do buraco) e os
avisos de bounce se recalculam sozinhos na rodada seguinte.

**Aposentar o alimentador — não há "fechar à mão" (review ME2 da 8.0; conferido de novo na 8.0b).** Com o alimentador
desligado de propósito, os eventos do nosso cano seguem sem par: a chave não fecha sozinha, e o reconcile manual da sonda
de respostas **não serve** aqui — ele apaga o estado, mas a condição de abertura continua valendo (3+ sem par a cada
hora de envio), e a chave **reabre e posta 🟡 de novo** na rodada seguinte. O caminho é rodar
`../motor/alertas_08b_rollback.sql` e depois `../motor/alertas_08_rollback.sql` (fora de :00/:15/:30/:45 ±2 min): eles tiram a chave da fonte `email`, e a rodada
seguinte do cron 38 fecha ⚪ "A condição deixou de aparecer, sem prova de solução." (essa mensagem é postada). O
rollback é repetível (renomeia as funções com sufixo do relógio). Junto, trocar a fonte dos avisos de bounce e da
higiene, que ficariam cegos.

```sql
-- o que o aviso diria agora (sem gravar nada)
select * from ob_email_events_parado(now(), exists (select 1 from ob_alert_state where alert_key = 'email_events_parado'));
-- os limites
select * from ob_email_events_parado_limites();
```
**O alimentador parou de fato? (review ME3 da 8.0)** Comparar evento a evento, pela chave comum — não `email.sent`
contra todos os tipos do nosso cano, que em 60 dias deu "parada" em 39 horas com o alimentador gravando:

```sql
-- os dois canos evento a evento, pela mesma chave (email_events.dedupe_key = 'resend:' || provider_event_id):
-- por hora, quantos eventos do nosso cano o alimentador não gravou em até 30 min. Vazio = ele gravou tudo a tempo.
-- Os últimos 30 min ficam de fora (o par ainda pode estar a caminho). ~3 s para 7 dias.
select date_trunc('hour', o.created_at) as hora, count(*) as nosso_webhook,
       count(*) filter (where e.id is null) as sem_par,
       count(*) filter (where e.id is null or e.created_at > o.created_at + interval '30 minutes') as faltou_30min
  from outbound_events o
  left join email_events e on e.dedupe_key = 'resend:' || o.provider_event_id
 where o.provider = 'resend' and o.channel = 'email'
   and o.created_at >= now() - interval '7 days' and o.created_at < now() - interval '30 minutes'
 group by 1
having count(*) filter (where e.id is null or e.created_at > o.created_at + interval '30 minutes') > 0
 order by 1;
```
Em 60 dias (10/09 → 09/11 13 h) ela marca só **08/10** (03–06 h e 08–19 h, todas as horas com evento no nosso cano), **16/10** (15 h e 16 h; 130 dos 212 eventos das
16 h) e **29/10** (13 h, 16 eventos) — as três falhas do alimentador — e **nenhuma** das 39 horas falsas da consulta
antiga (nas 39, o `email_events` estava gravando outros tipos). Das 47 horas da antiga, só as 8 de 08/10 (11 h a 18 h)
são falha de verdade, e a nova marca as 8.
**Custo (8.0b):** os candidatos das últimas 24 h pelo `idx_outbound_events_prov` e uma busca por candidato no índice único
`uq_email_events_dedupe_key`: 12 ms a quente com o volume de hoje; pior caso a frio 1,63 s (6.485 candidatos, 04/09) e
1,51 s com o alimentador parado (08/10 19:00). Só quando abre, mais 7,6 ms da varredura do último evento do
`email_events` (total × parcial). Longe dos 8 s do `authenticator`. Nenhum índice novo.

### O nosso webhook do Resend parou (`resend_webhook_parado`, fonte `email`, NO AR desde 11/11 16:31 UTC; 🟢 corrigido às 16:51; lado (C) e fechamento "N de M" desde 12/11 14:22; espera da corrida do envio na edge desde 12/11 19:03)

Vigia do **nosso** cano de eventos de e-mail (tarefa 10.0, `../motor/tasks/prd-alertas-acionaveis/10_task.md`; lado (C),
fechamento e textos novos na tarefa 11.0, `11_task.md`). O `resend-webhook` (edge, **v33** desde 12/11 19:56:03 UTC — a v29
mais o registro dos erros do banco, K10.1, na v30 de 14:24; a espera da corrida do envio, K11.1, na v31 de 19:03; a
supressão de quem reclamou, K11.3/OB4, na v32 de 19:21; e o descadastro de quem reclamou, K12.2 (a), na v33 — tarefa
12.0, `12_task.md`) recebe os eventos do Resend e, para cada `email.*`, grava o `outbound_events`
(`ingest_outbound_event`, `on conflict (dedupe_key) do nothing`; descarta o warm-up e a tag `ops-alert`); para
`delivered`/`opened`/`clicked`/`bounced`/`complained`/`failed`/`delivery_delayed` também atualiza o `email_outbox`
(status, `delivered_at`/`opened_at`/`clicked_at`/`bounced_at`, `bounce_type`, `provider_message_id`) e grava o
`ob_activities`; no bounce definitivo chama `ob_stop_on_bounce`, na reclamação `ob_stop_on_complaint` e, desde a v32,
grava ela mesma a supressão do endereço (`ob_suppression`, `reason='complaint'`, `origem='resend_webhook_reclamacao'`, `on
conflict do nothing`), porque o `ob_stop_on_complaint` só suprime quando ainda consegue parar a matrícula (OB4 da 11.0);
uma linha `resend-webhook passo=ob_suppression_complaint gravado=sim` quer dizer que foi a edge que suprimiu (a matrícula
já tinha terminado). Desde a v33 ela também marca o lead (`ob_leads.unsubscribed = true` e `unsubscribed_at`, só se ainda
não estava; linha `passo=ob_leads_unsubscribe gravado=sim`), porque a supressão sozinha bloqueia o e-mail no `ob_tick` e
as cargas do `ob_cx_*`/engajamento, mas **não** o `ob_load_campaign` (que só lê `do_not_contact`/`hard_bounced`/
`unsubscribed`) nem os toques de LinkedIn do `ob_tick` (que só olham a supressão por `linkedin_url`) — review M1 da 12.0.
Com o lead marcado, ele não entra em campanha nova. ⚠️ Ainda fica de fora uma matrícula **ativa** da mesma pessoa noutra
campanha com passos de LinkedIn: o `ob_tick` não lê `unsubscribed` nos toques de LinkedIn (igual no caminho ativo do
`ob_stop_on_complaint`, que só para a matrícula do e-mail reclamado).

**Quem pode chamar o `ingest_outbound_event` (OB5 da 11.0, K11.3, desde 12/11 19:08:41 UTC).** A migração
`alertas_12_ob5_revoke_ingest` (`20261112190841`; arquivo `../motor/alertas_12_ob5_revoke_ingest.sql`, rollback
`../motor/alertas_12_ob5_rollback.sql`) revogou o `EXECUTE` de `PUBLIC`, `anon` e `authenticated`: hoje só `postgres` e
`service_role` executam (`proacl {postgres=X/postgres,service_role=X/postgres}`). Os chamadores legítimos seguem: o
`resend-webhook` e o `unipile-push` (service_role) e o gatilho `li_webhook_raw_ingest` (`SECURITY DEFINER`, dono
`postgres`). ⚠️ O `pg_default_acl` do schema `public` dá `EXECUTE` a `anon`/`authenticated` em **toda função nova**: um
`create or replace` mantém a ACL, mas um `drop` + `create` da função (ou uma função `_v2` no lugar dela) **reabre o
furo sem aviso** — se isso acontecer, reaplicar o `revoke` do arquivo da migração. O `email.sent`
só vai para o `outbound_events` — e o `email.suppressed` também: o Resend recusou o envio para um endereço da lista dele,
mas o `email_outbox` fica `sent` e a cadência segue (145 desde 03/06, 28 do motor; proposta K12.1 em `12_task.md`, não
implementada). O que fica cego depende de **como** ele falha (review ME3 da 10.0):

- **A edge inteira parou** (fora do ar, 401 de assinatura, 500, timeout): o andamento das campanhas (o status-campanha
  lê `email_outbox` e `ob_enrollments`) congela, quem der bounce definitivo ou reclamar **pode** receber o próximo toque
  (o `ob_stop_on_bounce`/`ob_stop_on_complaint` não rodam), e a chave `email_events_parado` fica muda (ela compara a
  partir do nosso cano).
- **Só o passo do feed falhou** (o `rpc` do `ingest_outbound_event` com erro; a edge segue e responde 200): só o
  `outbound_events` fica sem o evento — o `email_outbox`, o `ob_activities` e os `ob_stop_*` continuam. A chave abre, mas
  o andamento **não** congela; o que fica mudo é a `email_events_parado`.
- **O contrário — grava o `outbound_events` e falha no resto** (o `select`/`update` do `email_outbox`, o `insert` em
  `ob_activities` e os `ob_stop_*`; a resposta é 200): (A) e (B) não abrem (o par existe). É o caso em que quem deu
  bounce definitivo continua recebendo. **Desde 12/11 14:22 é o lado (C) desta chave** (tarefa 11.0, K10.2), e a edge
  v30 registra o erro de cada um desses passos (`resend-webhook passo=…`, K10.1).

Os envios e o stop-on-reply (`email-inbound`) não dependem dele. Desde a 11.0 o texto diz as consequências no condicional
("pode deixar de saber…").

| | Valor | Onde |
|---|---|---|
| Abre (🟡 atenção) | **(A)** 3 ou mais eventos que o sistema externo gravou no `email_events` em `[agora − 24 h, agora − 30 min)` **sem o par** no `outbound_events` (mesma chave: `email_events.dedupe_key = outbound_events.dedupe_key`, índice único `outbound_events_dedupe_key_key`), fora o que o `ingest_outbound_event` descarta (tags `warmup`/`ops-alert`, e-mail do `warmup_log`, caixas do warm-up dos dois lados) e tipos fora de `email.*`; **ou (B)** 3 ou mais e-mails que o motor enviou (`email_outbox.sent_at`) na mesma janela **sem nenhum evento nosso** (`outbound_events` com o `provider_message_id` do e-mail); **ou (C)** (11.0) 3 ou mais eventos nossos de entrega, bounce ou reclamação (`outbound_events.event_type` `delivered`/`bounced`/`complained`) de um e-mail do motor, na mesma janela, **sem o reflexo no `email_outbox`** até agora — `delivered_at`, `bounced_at` ou status `complained` (ou `replied`: a reclamação não rebaixa `replied`, e o `email_outbox` não tem hora para provar o reflexo). Qualquer dia e hora | `ob_resend_webhook_parado_limites()` — o único lugar dos limites (3, 30 min, 24 h); o texto e o motivo leem daqui |
| Continua aberto | enquanto (A), (B) ou (C) ≥ 1 (retenção pelo estado da fonte) | `ob_resend_webhook_parado(p_agora, p_aberta)` |
| Fecha | (11.0, K10.3) 🟢 **só com tudo de volta**: "O nosso webhook voltou a registrar tudo o que faltava: M de M chegaram (o último em DD/MM às HH:MI UTC). O andamento das campanhas está atualizado com eles."; com parte de volta ⚪ "Encerrado sem prova de solução: N de M registro(s) que faltaram enquanto o aviso esteve aberto chegaram ao nosso webhook; os outros saíram da janela de 24 h sem chegar (K de bounce ou reclamação sem chegar). O que fazer: rodar a consulta por tipo do runbook dos alertas e reenviar pelo painel do Resend as mensagens do período, a começar por bounce e reclamação, antes do próximo toque." = **perda permanente** (ver abaixo); aberto mais de 7 dias, nunca 🟢 (ver *O M*) | `ob_alert_motivo` |

**O que o ⚪ desta chave quer dizer (review ME2).** Os eventos que faltavam **nunca** chegaram ao motor. Se entre eles
havia bounce definitivo ou reclamação, o `ob_stop_on_bounce` / `ob_stop_on_complaint` não rodou para eles e a cadência
daquelas pessoas **não parou**. Não feche o assunto com o ⚪: rode a consulta *por tipo* do *O que fazer* (com a janela
da abertura) e, se aparecer `email.bounced` ou `email.complained`, **reenvie esses eventos pelo painel do Resend** antes
de o lead receber o próximo toque.

**O M do "N de M" (11.0).** M é **tudo o que a chave contou enquanto esteve aberta** — o conjunto da abertura **e** o que
passou a faltar nas rodadas seguintes, nos três lados: um registro de `[abertura − 24 h, fechamento − 30 min)` conta se o
par (A) / o 1º evento nosso (B) / o reflexo (C) não existe ou chegou depois de `max(abertura, registro + 30 min)`; N são
os que chegaram antes do fechamento (a rodada que fecha). Só o conjunto da abertura daria **🟢 falso** quando o da
abertura volta inteiro e o que faltou depois se perde (asserção 26 da suíte 11; o mutante M12 cai nela). Até a 10b o 🟢
saía com o **primeiro** que chegasse. Reclamação já refletida não tem hora no `email_outbox` e não entra no M. **Teto de
7 dias:** a leitura cresce ~0,1 s por dia aberto (a quente) e um estouro de tempo derrubaria a rodada; aberto há mais de
7 dias, a conta cobre os 7 primeiros, nunca dá 🟢 e o texto diz "o aviso ficou aberto mais de 7 dias, e a conta cobre só
os 7 primeiros (o que faltou depois não foi conferido)". O 7 está fixo no corpo do motivo — exceção ao "único lugar dos
limites" (review MI1 da 11.0): deveria estar em `ob_resend_webhook_parado_limites()` e vai para lá na próxima mudança do
corpo. A Karime só é informada (sem decisão): aberta há mais de 7 dias, a chave nunca fecha 🟢.

**Pode ficar aberta até 24 h depois do conserto.** A retenção é 1: enquanto um evento perdido de vez estiver na janela de
24 h, a chave continua aberta, mesmo com o webhook já gravando de novo. Não é sinal de que o conserto falhou — confira
se o último evento do nosso webhook (linha 2 do texto, ou a consulta *agora*) é recente.

**Os dois vigias juntos (review MI1).** A `email_events_parado` (8.0b) e esta chave comparam os mesmos dois canos pela
mesma chave de pareamento (`dedupe_key`).

- **As duas abertas ao mesmo tempo, com os dois canos vivos** = a chave de pareamento mudou de um lado (o alimentador
  externo gravando outro formato ou `null` — a coluna aceita nulo —, o nosso webhook trocando o `resend:${svixId}`, ou
  um dos endpoints no Resend assinando um tipo `email.*` que o outro não assina): diagnósticos opostos, nenhum
  verdadeiro. Conferir primeiro a chave dos dois lados, sem endereço:
  `select left(dedupe_key, 12), created_at from email_events where event_type = 'email.delivered' order by created_at desc limit 5;`
  e no nosso cano `select left(dedupe_key, 12), created_at from outbound_events where provider = 'resend' and channel = 'email' order by created_at desc limit 5;`
  (os dois pelo índice; o `email_events` não tem índice só em `created_at`). Hoje são iguais (0 diferenças em 233.853 desde
  01/06; 0 nulos; os mesmos 8 tipos).
- **A `email_events_parado` aberta** (o externo parado): o lado (A) desta chave fica sem dados e o nosso cano passa a ser
  vigiado só pelo (B), que só vê enquanto o motor envia — **até ~62 h cego no fim de semana** (medido: sexta 21:50 →
  segunda 12:03; na simulação, máximo 62,8 h e média 33,2 h).
- **A `email_events_parado` fechando ⚪ com esta aberta** não quer dizer que o externo voltou: os eventos nossos que
  ela contava saíram da janela porque o nosso cano parou de gravar.

**Por que (A) e (B).** (A) é a 8.0b no sentido contrário: pega a falha parcial e o atraso do nosso cano com o externo
vivo, a qualquer hora em que haja eventos (aberturas e entregas chegam também à noite e no fim de semana). (B) não
depende do cano externo: pega os **dois canos mortos ao mesmo tempo** (por exemplo o Resend deixando de mandar eventos),
mas só quando o motor envia. Simulação de 1.416 instantes de morte do nosso cano (de hora em hora, 10/09 → 08/11, o
cano externo seguindo como foi): A sozinho avisa em 2,4 h em média (dia útil 1,4 h, máx. 16,3 h; fim de semana 4,8 h,
máx. 23,8 h); B sozinho 12,9 h (dia útil 3,9 h, máx. 17,8 h; fim de semana 33,2 h, máx. **62,8 h**); **A ou B: 2,4 h,
dia útil 1,3 h (máx. 9,8 h)**, fim de semana 4,8 h (máx. 23,8 h). Com os dois canos mortos, só B: dia útil 3,9 h em média,
até 62,8 h num fim de semana. Arquivo: `../motor/alertas_10_resend_webhook_parado.simulacao.sql` (md5 `34510f35…`;
rodado de novo do arquivo em 11/11, mesmos números).

**O texto.** Linha 1: "N evento(s) do Resend que o sistema externo gravou na tabela email_events nas últimas 24 h não
chegaram ao nosso webhook depois de 30 min (o mais antigo é de …)." e/ou "N e-mail(s) que o motor enviou nas últimas 24 h
estão há mais de 30 min sem nenhum evento do Resend no nosso webhook (o mais antigo saiu em …)" — com ", e o sistema
externo também não gravou evento nenhum deles." quando nenhum dos dois canos recebeu. Linha 2: o último evento que o
nosso webhook registrou (e, se só (B) abriu e o externo também não recebeu, "o problema pode estar no próprio Resend").
Desde a 11.0, o (C): "N evento(s) de entrega, bounce ou reclamação que o nosso webhook registrou nas últimas 24 h não
chegaram ao e-mail correspondente do motor depois de 30 min (o mais antigo é de …; K de bounce ou reclamação)." Título:
"O nosso webhook do Resend parou de registrar os eventos de e-mail" com (A) ou (B); só com (C), "O nosso webhook do
Resend registrou eventos de e-mail sem aplicá-los às campanhas" (o título não é transição: só a severidade muda o aviso).
Linha 3 (no condicional): com (A)/(B) "o motor pode deixar de saber de entrega, abertura, clique, bounce e reclamação…";
com (C) "Nos eventos registrados que não chegaram ao e-mail, o andamento da campanha não se atualizou e, se for bounce
definitivo ou reclamação, a pessoa pode não ter saído da cadência."; sempre "Os envios continuam saindo…". Linha 4: os
dois casos do painel (entregas falhando → o Resend reenvia sozinho; entregues → nada volta sozinho, procurar
`resend-webhook passo=` nos registros da função, corrigir e reenviar pelo painel, a começar por bounce e reclamação).
Linha 5: quando fecha e que o 🟢 só sai com tudo de volta. Sem endereço, sem nome de lead.

**Calibração (reprodução de 03/06 a 11/11 18:15, a cada 15 min, em 6 pedaços de ~1 mês, estado simulado, conferida com
a função publicada em 56 pontos sem diferença; `../motor/alertas_10_resend_webhook_parado.reproducao.sql`, md5
`89657fbb…`):** **2 aberturas, nada mais** — **sex 24/07 17:00 → 21:45** (4,75 h; até 3 eventos do `email_events` sem
o par; o `outbound_events` chegou até 8 h 27 min atrasado; 🟢 "o primeiro chegou em 24/07 às 18:01") e **sex 14/08 12:00
→ sáb 15/08 11:30** (23,5 h; 4 eventos — um `delivery_delayed` de campanha, um `received` e dois de um encaminhamento —
que nunca chegaram ao nosso cano; ⚪). Os outros candidatos não abrem: 21/09 (1 evento) e, em (B), 23/07 (2 e-mails, da
época em que o `outbound_events` ainda vinha do n8n) e uma fixture de teste de 15/09 (`example.invalid`). Desde que o
warm-up parou (29/09), **0** eventos do `email_events` sem par fora do que o ingest descarta (o único, em 26/10, é de caixa
do warm-up). ⚠️ Em 24/07 o `outbound_events` ainda era alimentado pelo worker do n8n (o `resend-webhook` só assumiu o
feed em 27/07); o `ob_activities`, que já vinha do `resend-webhook`, chegou na hora. É o mesmo cano que esta chave
vigia hoje.

**Calibração do (C) e do fechamento novo (11.0; reprodução de 03/06 a 12/11 15:45 em 3 pedaços, conferida com a
função publicada em 308 pontos sem diferença, fechamentos pelo motivo vivo com now() = a rodada que fecha;
`../motor/alertas_11_lado_c_fechamento.reproducao.sql`, md5 `2575c22e…`):** **12 aberturas** — as 2 do (A) (24/07 agora
🟢 "4 de 4 chegaram (o último em 24/07 às 21:43)"; 14/08 ⚪ "0 de 4") e **10 do (C), de 24/08 a 30/09**, todas ⚪ "0 de N"
(5 a 84 registros; a mais longa de 07/09 17:15 a 12/09 18:15). Os 249 eventos sem reflexo dessa época chegaram **antes**
de o motor gravar o envio: o webhook não achava o e-mail e respondia `not_found` — uma corrida no envio, não o webhook
parado —, mas o efeito é o que o (C) vigia: o andamento não soube da entrega e 2 bounces não pararam a cadência (um
definitivo, 29/09, com 3 envios do motor depois — 26/10, 02/11 e 05/11, que o próprio Resend bloqueou com
`email.suppressed`; o efeito do bounce foi aplicado à mão em 12/11, K11.2). **Desde 01/10, 0 eventos de entrega, bounce ou reclamação antes do envio desde 01/10 — mas o `email.sent` ainda chega antes (18 desde 01/10, até 1,16 s; a entrega mais rápida chega 0,94 s depois do `sent_at`): a corrida estreitou para ~1 s de folga, não acabou** (review ME1 da 11.0). A causa continua: a
edge procura o e-mail pelo `resend_email_id`, que o motor só grava quando a resposta do Resend volta; um destinatário
rápido, ou o motor mais lento num lote grande, repete ago/set. Nenhum reflexo chegou mais de 30 min depois do evento em 5
meses.

**A espera da corrida (v31, 12/11 19:03 UTC, decisão K11.1, tarefa 12.0).** Quando o 1º `select` do `email_outbox` não
acha o e-mail, não deu erro e o evento traz a **marca do motor** (a tag `enrollment_id`, que o `email-push` e o
`email-push-batch` põem em todo envio; o Resend a devolve como objeto em `data.tags`), a edge tenta de novo depois de
**1 s, 2,5 s e 5 s** (acumulado; `ESPERAS_MS` no código). Isso cobre todos os 241 eventos adiantados de setembro (máximo
4,45 s) e 248 dos 317 de ago/set; a cauda de agosto (24/08 e 28/08, de 10 a 68 s) fica de fora, porque uma espera dessas
passaria do prazo em que o Resend dá a entrega por falha (~15 s). Vale para os sete tipos que passam pelo `select`
(`delivered`, `opened`, `clicked`, `bounced`, `complained`, `failed`, `delivery_delayed`); o `email.sent` sai antes. Sem a
marca (outros sistemas: ~31 `not_found` por dia, nenhum com a marca em 30 dias) ou com erro no `select`, não espera. Cada
nova tentativa deixa, no fim, uma linha nos registros da função:

- `resend-webhook passo=email_outbox_select_retry achado=sim tentativa=<2..4> espera_ms=<ms> evento=<svix-id> email_id=<id> tipo=<tipo>`
  (nível `log`) — **uma corrida salva**: o evento chegou antes de o motor registrar o envio, e a v31 o aplicou ao e-mail
  (`delivered_at`/`bounced_at`/status, `ob_activities`, `ob_stop_*`) como se tivesse chegado depois. Nada a fazer.
  `espera_ms` alto (perto de 5.000) com frequência = a folga do motor está apertando.
- `resend-webhook passo=email_outbox_select_retry achado=nao tentativa=4 espera_ms=~5000 …` (nível `warn`) — um evento de
  e-mail com a marca do motor que **continuou sem o e-mail** depois de 5 s. São três casos, e o mais provável é o
  primeiro (review M2 da 12.0):
  1. **matrícula apagada** — o motor enviou e registrou, mas a matrícula da tag (e o `email_outbox` dela) não existe
     mais. Foi o caso de **todos** os 56 de 03/06 a 12/11 (19 e-mails, de 03/07 a 15/09; nenhum desde então). O e-mail
     nunca vai existir: **nada a fazer** (reenviar pelo painel não resolve). Apagar uma campanha grande faz cada abertura
     ou clique tardio dos e-mails dela deixar uma linha dessas, por semanas.
  2. **o motor gravou o envio mais de 5 s depois** (a cauda de agosto) — a matrícula existe e o e-mail aparece depois:
     reenviar o evento pelo painel do Resend (o webhook aplica e chama o `ob_stop_*`), a começar por `bounced`/`complained`.
  3. **o motor perdeu o envio** (o Resend aceitou, a gravação do `email-push`/`email-push-batch` falhou) — a matrícula
     existe e o e-mail não aparece: olhar os registros do `email-push-batch`/`email-push` na hora do `email.sent`; o
     evento fica só no `outbound_events`.

  Distinguir, sem endereço, pelo `email_id` da linha:
  `select o.raw_event_type, o.created_at, exists (select 1 from ob_enrollments e where e.id::text =
  o.payload->'data'->'tags'->>'enrollment_id') as matricula_existe, exists (select 1 from email_outbox x where
  x.resend_email_id = o.provider_message_id) as email_existe_agora from outbound_events o where o.provider = 'resend'
  and o.provider_message_id = '<email_id>' order by o.created_at;` — `matricula_existe = false` é o caso 1;
  `true` com `email_existe_agora = true` é o 2; `true` com `false` é o 3. Um `achado=nao` **com** o (C) aberto é a
  corrida (o (C) só conta e-mails que existem no `email_outbox`); **sem** (C), é quase sempre matrícula apagada.
- `resend-webhook passo=email_outbox_select_retry natureza=… codigo=…: <mensagem>` — erro do banco numa nova tentativa (o
  formato das linhas de erro da v30); a edge desiste e responde `not_found`.

Contar (janela de até 24 h): `select count(*) filter (where event_message like '%achado=sim%') as salvas, count(*)
filter (where event_message like '%achado=nao%') as sem_email from logs where source = 'function_logs' and event_message
like '%passo=email_outbox_select_retry%'`. A resposta continua 200 em todos os casos.

**Reconhecer um (C) aberto pela corrida.** O aviso tem o título "registrou eventos … sem aplicá-los" e a linha 4 manda
procurar `resend-webhook passo=` nos registros. **Até a v30 a corrida não deixava linha nenhuma** (o `not_found` não é
um `error` do supabase-js); desde a v31, um evento do motor que não acha o e-mail deixa a linha `achado=nao` acima. Um
(C) com linhas `achado=nao` (e nenhuma de erro) é a corrida com mais de 5 s (o caso 2 acima: o e-mail existe, porque o (C)
só conta e-mails do `email_outbox`). Sem linha `passo=` nenhuma no período, rode a consulta do
(C) abaixo: a coluna `antes_do_envio` conta os eventos sem reflexo que chegaram **antes** de o motor gravar o `sent_at` do
e-mail. Se ela for igual (ou quase) a `sem_reflexo`, é a corrida — o webhook está bom e o e-mail já existe, então
**reenviar esses eventos pelo painel do Resend resolve** (o webhook acha o e-mail, aplica o evento e chama o `ob_stop_*`),
a começar por bounce e reclamação. Para ver se a folga do envio está apertando (sem endereço):
`select date_trunc('week', o.created_at) as semana, count(*) filter (where o.created_at < x.sent_at) as antes_do_envio,
min(o.created_at - x.sent_at) as mais_adiantado from outbound_events o join email_outbox x on x.resend_email_id =
o.provider_message_id where o.provider = 'resend' and o.channel = 'email' and o.event_type in ('sent', 'delivered') and
o.created_at >= now() - interval '30 days' group by 1 order by 1;`
O texto do Discord ainda não diz "K chegaram antes do envio": entra na próxima mudança do corpo (ficha 11.0).

**Custo.** A chave leva **~0,7 s na 1ª chamada de cada conexão** (compilação do plpgsql e plano; o review mediu 720 ms
com 10.621 buffers em cache) e **14–25 ms nas seguintes**; a fonte `email` inteira 68–343 ms a quente (2,07 s na 1ª
chamada de uma sessão, no review). O `rpc/ob_alert_reconcile_email` do cron 38 levou p50 1,9 s e máx. 2,7 s nas 8
rodadas depois de publicar (p50 2,15 s e máx. 4,5 s nas 87 de antes). O teto por RPC é **30 s** (`statement_timeout`
próprio de `ob_alert_reconcile_email` e `ob_alert_reconcile_engine_v2`, desde 05/11); o `lock_timeout` de **8 s** do
`authenticator` continua valendo — é o que derruba a rodada se uma suíte segurar a trava da fonte num minuto do cron. Pior caso medido a frio, numa reprodução
histórica: 1,15 s por chamada (02/09 15:00); com o cache frio de vários meses, até ~5 s (o (A) lê os eventos das 24 h pelo
índice de tipo e hora e faz uma busca no índice único por candidato; o (B) lê os envios por caixa e os nossos eventos das
25 h pelo `idx_outbound_events_prov`). Ao vivo as 24 h estão quentes (a 8.0b lê as mesmas linhas a cada rodada). As
rodadas do cron 38 depois de publicar levaram 8,3–21,8 s na edge, todas 200, como antes. Nenhum índice novo. Se um dia o
custo apertar, a proposta (NÃO aplicada) é um índice em `outbound_events (provider_message_id)` — ver a 10_task.
Com a 11.0 (12/11): a chave 1,1 s na 1ª chamada e 16 ms na 2ª, a fonte `email` 2,8 s, o motivo de uma chave aberta há
1 dia 1,2 s (só roda na rodada que fecha; numa reprodução a frio, aberta há 5 dias, 7,0 s); o `rpc/ob_alert_reconcile_email`
0,96–6,53 s nas 8 rodadas de 14:30 a 16:15, contra 1,38–6,41 s nas 22 de 09:00 a 14:15, antes de publicar — sem aumento
mensurável (review MI2). O (C) usa o
`idx_outbound_events_type` e o único do `resend_email_id`: nenhum índice novo.

**O que fazer (review ME1: são dois casos, e só um se resolve sozinho).** Comece pelo painel do Resend → Webhooks → o
endpoint do `resend-webhook` → as entregas do período, e pelos registros da edge (Supabase → Edge Functions → Logs, ou
`query_logs` com `function_edge_logs` e `request.pathname` `%resend-webhook%`).

1. **A edge responde erro** (entregas falhando no painel: 401 = segredo do Svix trocado, `RESEND_WEBHOOK_SECRET`; 500;
   timeout; sem resposta): o Resend **reenvia sozinho** por algumas horas. Corrigir a causa; os eventos voltam e o
   andamento se atualiza. Os que passarem do prazo de reenvio dele ficam para o passo 3.
2. **A edge responde 200** (entregas "Succeeded" no painel) **mas não grava** (o `outbound_events` (A/B) ou o
   `email_outbox` (C)): o supabase-js não lança exceção (ver a lição no `CLAUDE.md`) e a edge responde 200 — o Resend
   **não reenvia nada**. As perdas de 14/08 (4 eventos) e 21/09 (1) têm essa cara. **Desde a v30 o erro fica nos
   registros da função**: `query_logs` com `source = 'function_logs'` e `event_message like '%resend-webhook passo=%'` —
   cada linha diz o passo (`ingest_outbound_event`, `email_outbox_select`, `email_outbox_update`, `ob_activities_insert`,
   `ob_stop_on_bounce`, `ob_stop_on_complaint`, `warmup_log`, `ob_enrollments_select`; v31: `email_outbox_select_retry`;
   v32: `ob_suppression_complaint`; v33: `ob_leads_unsubscribe`), a natureza (`transitorio` =
   timeout/trava/conexão; `configuracao` = função, coluna ou permissão; `dados` = constraint/valor), o código, o svix-id e
   o `email_id` (nunca endereço). Desde a v31 aparece também `passo=email_outbox_select_retry` (`achado=sim` = corrida
   salva, nada a fazer; `achado=nao` = evento do motor sem o e-mail depois de 5 s — sem (C) aberto, quase sempre matrícula
   apagada; ver os três casos acima). Com só `achado=nao`, ou sem linha nenhuma, **no (C)**, é quase certamente a corrida
   do envio: ver *Reconhecer um (C) aberto pela corrida* acima e a coluna `antes_do_envio` da consulta abaixo. Desde a
   v32/v33 aparecem também `passo=ob_suppression_complaint` e `passo=ob_leads_unsubscribe` (`gravado=sim` = foi a edge que
   suprimiu/descadastrou quem reclamou depois do fim da cadência; com `natureza=`, o erro).
   Corrigir a causa e seguir para o passo 3.
3. **Reenviar pelo painel do Resend** as mensagens do período (Webhooks → endpoint → reenviar). Os dois canos usam a
   mesma chave e o `ingest_outbound_event` ignora duplicado, então reenviar é seguro para o `outbound_events` (o
   `ob_activities` ganha uma linha repetida por evento reenviado). Priorize `email.bounced` e `email.complained` (consulta
   por tipo abaixo).
4. Se o texto disser que o sistema externo também não recebeu, conferir a página de status do Resend.

Desde a 11.0 (12/11) a linha 4 do aviso separa os dois casos e o 🟢 não promete reenvio. Reenviar pelo painel repete o
`ob_activities` dos eventos que já tinham sido aplicados (sem dedupe); o `email_outbox` não rebaixa status.

```sql
-- o que o aviso diria agora (sem gravar nada)
select * from ob_resend_webhook_parado(now(), exists (select 1 from ob_alert_state where alert_key = 'resend_webhook_parado'));
-- os limites
select * from ob_resend_webhook_parado_limites();
-- por hora: eventos do email_events sem o par do nosso cano em 30 min (vazio = o nosso cano registrou tudo a tempo).
-- Inclui o warm-up se ele voltar (o ingest o descarta de propósito): filtre como a função se aparecer.
select date_trunc('hour', e.created_at) as hora, count(*) as externo,
       count(*) filter (where o.id is null or o.created_at > e.created_at + interval '30 minutes') as faltou_30min
  from (values ('email.sent'), ('email.delivered'), ('email.opened'), ('email.clicked'), ('email.bounced'),
               ('email.delivery_delayed'), ('email.received'), ('email.complained'), ('email.suppressed')) t(tipo)
  cross join lateral (select * from email_events e where e.event_type = t.tipo
                         and e.created_at >= now() - interval '2 days' and e.created_at < now() - interval '30 minutes') e
  left join outbound_events o on o.dedupe_key = e.dedupe_key
 group by 1
having count(*) filter (where o.id is null or o.created_at > e.created_at + interval '30 minutes') > 0
 order by 1;
-- o que se perdeu, POR TIPO, sem endereço (review ME2): eventos do email_events das últimas 24 h, com mais de 30 min,
-- sem o par do nosso webhook. Para o ⚪, troque now() pela hora da abertura + 24 h. Se houver email.bounced ou
-- email.complained: reenviar esses eventos pelo painel do Resend antes que o lead receba o próximo toque.
select e.event_type, count(*) as sem_par, min(e.created_at) as mais_antigo
  from (values ('email.sent'), ('email.delivered'), ('email.opened'), ('email.clicked'), ('email.bounced'),
               ('email.complained'), ('email.delivery_delayed'), ('email.received'), ('email.suppressed')) t(tipo)
  cross join lateral (select * from email_events e where e.event_type = t.tipo
                         and e.created_at >= now() - interval '24 hours' and e.created_at < now() - interval '30 minutes') e
 where not exists (select 1 from outbound_events o where o.dedupe_key = e.dedupe_key)
 group by 1 order by 2 desc;
-- (C) por tipo, sem endereço: eventos nossos das últimas 24 h, com mais de 30 min, sem o reflexo no email_outbox, e
-- quantos chegaram ANTES de o motor gravar o envio (a corrida de ago/set). Bounce/reclamação aqui = a pessoa pode não
-- ter saído da cadência: reenviar esses eventos pelo painel do Resend (o webhook reaplica no e-mail e chama o ob_stop_*).
select o.event_type, count(*) as sem_reflexo, count(*) filter (where o.created_at < x.sent_at) as antes_do_envio,
       min(o.created_at) as mais_antigo
  from outbound_events o
  join email_outbox x on x.resend_email_id = o.provider_message_id
 where o.event_type in ('delivered', 'bounced', 'complained') and o.provider = 'resend' and o.channel = 'email'
   and o.created_at >= now() - interval '24 hours' and o.created_at < now() - interval '30 minutes'
   and case o.event_type when 'delivered' then x.delivered_at is null when 'bounced' then x.bounced_at is null
            else coalesce(x.status, '') not in ('complained', 'replied') end
 group by 1 order by 2 desc;
-- os erros que a edge registrou desde a v30, e (v31) as novas tentativas do select (achado=sim / achado=nao)
-- (query_logs, janela de até 24 h):
--   select timestamp, event_message from logs where source = 'function_logs'
--      and event_message like '%resend-webhook passo=%' order by timestamp desc limit 50
```

**O lado (C) — K10.2, no ar desde 12/11 14:22 (tarefa 11.0).** Cobre o caso "grava o `outbound_events` e falha no resto",
em que o bounce definitivo não para a cadência: ver a linha *Abre* acima e a calibração do (C). Fica sem vigia: o
`ob_activities` e os `ob_stop_*` falharem com o `email_outbox` gravado (o (C) lê o `email_outbox`; o erro desses passos
fica só nos registros da edge v30, `passo=ob_activities_insert` / `ob_stop_on_bounce` / `ob_stop_on_complaint`).

**Rollback da 11.0.** `../motor/alertas_11_rollback.sql` (md5 `33d1e75d…`; parte do estado da 11.0, chave `0df5d69d…` e
motivo `87741e39…`): troca inversa âncora-aborta, gerada da migração, que volta a chave a `d0bd532b…` (só A e B, os
textos da 10.0) e o motivo a `30d968d5…` (o 🟢 da 10b). Testado 2× numa transação desfeita em 12/11 16:08 (rollback →
mutantes → reaplica a 11.0 → rollback; `ROLLBACK-TESTE 1/2 alertas_11 ok` no `query_logs`). Se a chave estiver aberta
só pelo (C), a rodada seguinte fecha ⚪ pelo motivo da 10b. A edge: republicar a v29 (o espelho
`fase2/resend-webhook.index.ts` na revisão anterior à 11.0, md5 `5b01b891…`); a v30 só registra, e a chave não depende dela.
**Rollback da 12.0 (só a edge; review M3).** Os arquivos estão ao lado do espelho, idênticos ao que esteve publicado
(conferidos byte a byte com o `get_edge_function` de cada versão):

- `fase2/resend-webhook.v32.rollback.ts` (md5 `da27bd4d…`) — volta à v32: tira o descadastro da v33, mantém a espera e a
  supressão;
- `fase2/resend-webhook.v30.rollback.ts` (md5 `b2898c8c…`) — volta à v30: `not_found` imediato e silencioso, e a
  reclamação só suprime e descadastra com a matrícula ativa.

Republicar pela ferramenta MCP `deploy_edge_function` (`name` `resend-webhook`, `verify_jwt=false`, um arquivo
`index.ts` com o conteúdo do arquivo de rollback), fora das janelas proibidas, e conferir o md5 do publicado com
`fase2/resend-webhook.confere_publicado.py`. Depois, copiar o arquivo de rollback sobre `fase2/resend-webhook.index.ts`,
para o espelho continuar sendo o publicado. Nenhuma função do banco depende da v31/v32/v33; as supressões e os
descadastros que elas gravaram ficam (`ob_suppression.origem='resend_webhook_reclamacao'`; os leads, pela linha
`passo=ob_leads_unsubscribe gravado=sim` dos registros, que traz o `email_id`).

**Rollback da 10.0.** `../motor/alertas_10_rollback.sql` (depois do da 11.0; parte do estado da 10b; repetível, testado 2× numa transação desfeita
às 17:07:58 de 11/11): volta a fonte `email` a `561c2823…` e o motivo a `2fd40e72…` e renomeia as duas funções novas com
sufixo do relógio, fechadas. Se a chave estiver aberta, a rodada seguinte fecha ⚪ "A condição deixou de aparecer, sem
prova de solução." (postado).

### Higiene de e-mail (tarefa 4.0): supressão de domínio morto e aviso de reclamação — NO AR desde 06/11

> Código: `motor/alertas_04_higiene_email.sql` (trechos 1–4). Plano: `motor/tasks/prd-alertas-acionaveis/4_task.md`.
> Carga inicial aplicada em 06/11 16:22:57 UTC (opção A da Karime, relatório `4_carga_inicial_ensaio.md`).

**O que roda.** O cron **`ob_email_higiene`** (jobid **127**, `*/10 * * * *`, `select public.ob_email_higiene_tick(false)`)
lê os `email.bounced` e `email.complained` novos a partir de um cursor (`ob_email_higiene_cursor`), com 1 min de
margem para o webhook. Em cada rodada:

- bounce de domínio morto (`ob_bounce_categoria` = `invalido_dominio`) **suprime o domínio inteiro** em
  `ob_suppression` (`type='domain'`, `reason='bounce'`, `origem='dominio_morto'`) quando houve bounce desse tipo
  dele pela **us-east-1** nos 90 dias. Senão suprime **só o endereço** (`type='email'`,
  `origem='dominio_morto_endereco'`, `detalhe->>'excecao'` diz por quê):
  - `provedor_publico` / `dominio_luby` / `revisado_manual`: o domínio está em `ob_dominios_publicos`;
  - `entrega_recente`: o domínio recebeu e-mail nos 30 dias antes do bounce ou depois dele. **Desde 09/11 (tarefa 9.0,
    decisão K4 da Karime) o endereço só é suprimido no 2º envio com bounce `invalido_dominio` dele em 30 dias**
    (`ob_email_endereco_limites()` = 2 envios / 30 dias; `ob_email_endereco_decisao(excecao, n)`). O 1º fica no
    `email_events`, e a rodada do 2º o relê (de uma janela antes do bounce mais antigo dela até o fim). Envio repetido
    (mesmo `provider_message_id`) conta 1; bounce de outra categoria ou de outro endereço do domínio não conta. A
    supressão gravada no 2º leva `detalhe->>'bounces_endereco'`.
    ⚠️ **O estado "aguardando o 2º bounce" não fica gravado em lugar nenhum.** O 1º sai na `lista` do retorno da rodada
    (`aguardar_2o_bounce`), mas o pg_cron guarda só `"1 row"` em `return_message`, e
    `ultimo_resultado->'enderecos_aguardando_2o_bounce'` é só o **contador da última rodada** (sobrescrito a cada 10 min).
    Nenhuma das consultas de estado nem a das supressões novas diz quem está aguardando agora, quem recebeu depois ou
    quem virou 2º bounce: isso só se mede **recalculando pelo `email_events`** (consulta *quem aguarda o 2º bounce*, em
    **Consultar**). Limites conhecidos da regra:
    - **bounces isolados a mais de 30 dias nunca suprimem**: um endereço morto num domínio que segue recebendo, tocado
      por campanhas de um e-mail só com mais de 30 dias entre elas, dá um bounce por campanha para sempre (cerebrae.com,
      bounce em 03/09, e tcrest.com, em 28/08, já estão assim: um envio novo conta 1 de novo). Pelos dados é raro (1 dos
      107 pares passou de 30 dias, com 68); numa cadência de vários e-mails, o 2º toque resolve;
    - **a janela mede `email_events.created_at`, a hora em que o alimentador GRAVOU o evento**, não a do bounce. Um
      backfill (como o de 08/10) grava de uma vez eventos de horas diferentes e encurta o intervalo aparente: só pode
      levar a suprimir antes, nunca depois;
    - a higiene só lê `invalido_dominio`: tcrest.com tem ainda 5 bounces `bloqueio` (`ContentRejected`, 10/08–11/09) e
      4 entregas até 09/10 — o filtro de conteúdo do destinatário recusa o nosso, e nada aqui trata isso (K9.4: se ele
      for carregado de novo, uma supressão manual evita mais recusas);
  - `so_regiao_sa`: só a sa-east-1 (caixas `lubysoftware.*`/`luby.*`) falhou.
- reclamação de spam vira **um** aviso 🔴 por evento: linha `fired` em `ob_alert_log` com
  `alert_key='spam_complaint:<event_id>'`, `source='ob_email_higiene'`, e um `net.http_post` para a edge
  `ob-engine-alert` com `{mode:'event'}`. Se a chamada falhar, a varredura de 15 min (jobid 38) posta o que ficou
  pendente (`ob_alert_oneshot_claim`).
- o motor não para matrícula: no envio, o `ob_tick` pula o passo de e-mail (`step_skipped`,
  `no_email_or_suppressed`) e a cadência segue. **Não há trava automática por bounce** (desligadas em 06/11).

**Consultar.**

```sql
-- estado da rotina (a última rodada real e o que ela fez)
select ultimo_created_at, ultima_rodada_em, now() - ultima_rodada_em as idade, ultimo_resultado - 'excecoes' as res,
       ultimo_resultado -> 'excecoes' as excecoes from ob_email_higiene_cursor;
select start_time, status, return_message from cron.job_run_details where jobid = 127 order by start_time desc limit 12;
-- um domínio está suprimido? por quê?
select type, value, origem, created_at, detalhe - 'diag' as detalhe from ob_suppression
 where value = 'dominio.com' or (type = 'email' and value like '%@dominio.com');
-- o que a higiene suprimiu, por origem e por dia
select origem, coalesce(detalhe ->> 'excecao', detalhe ->> 'regra') as motivo, detalhe ->> 'fonte' as fonte,
       created_at::date as dia, count(*) from ob_suppression where origem is not null group by 1, 2, 3, 4 order by 4 desc, 1;
-- quem em cadência viva está num domínio suprimido (o próximo e-mail dele será pulado)
select c.name, en.status, count(*) from ob_enrollments en join ob_leads l on l.id = en.lead_id
  join ob_campaigns c on c.id = en.campaign_id
 where en.status in ('active', 'waiting', 'paused_sender')
   and split_part(lower(btrim(l.email)), '@', 2) in (select value from ob_suppression where type = 'domain')
 group by 1, 2 order by 3 desc;
-- quem aguarda o 2º bounce (exceção entrega_recente, 9.0), quem recebeu depois e quem virou 2º bounce desde a 9.0:
-- recalculado pelo email_events, por domínio, SEM endereço. "aguardando" = 1 envio com bounce invalido_dominio nos 30
-- dias até o último, há menos de 30 dias, sem supressão do endereço nem do domínio (inclui o bounce dos últimos ~10 min
-- que a rotina ainda não leu). Só leitura; poucos segundos. Testada em 09/11 21:32 UTC: mt.gov 6 (1 recebeu depois),
-- bitsofstock.com 1, conceptcompany.com 1; 0 viraram 2º bounce.
with ev as materialized (
  select e.endereco, e.dominio, e.ts, coalesce(e.provider_message_id, e.event_id::text) as envio
    from public.ob_email_higiene_eventos_v2(now() - interval '60 days', null, now() - interval '1 minute', 1000000) e
   where e.tipo = 'bounce' and e.categoria = 'invalido_dominio' and e.endereco is not null),
b as materialized (
  select u.endereco, u.dominio, u.ult,
         (select count(distinct v.envio) from ev v where v.endereco = u.endereco and v.ts >= u.ult - interval '30 days') as n30
    from (select endereco, dominio, max(ts) as ult from ev group by 1, 2) u),
ent as materialized (
  select lower(btrim(x.email_to)) as endereco, max(x.created_at) as ult_entrega
    from email_events x where x.event_type = 'email.delivered' and x.created_at > now() - interval '60 days' group by 1),
c as (
  select b.*, ent.ult_entrega,
         public.ob_is_suppressed(b.endereco, 'email') as sup_end, public.ob_is_suppressed(b.dominio, 'domain') as sup_dom
    from b left join ent on ent.endereco = b.endereco)
select dominio,
       count(*) filter (where n30 = 1 and ult > now() - interval '30 days' and not sup_end and not sup_dom)                  as aguardando,
       count(*) filter (where n30 = 1 and ult > now() - interval '30 days' and not sup_end and not sup_dom
                          and ult_entrega > ult)                                                                         as aguardando_receberam_depois,
       count(*) filter (where n30 >= 2 and ult > '2026-11-09 20:20:36+00')                                               as viraram_2o_bounce,
       count(*) filter (where n30 >= 2 and ult > '2026-11-09 20:20:36+00' and sup_end)                                   as viraram_e_suprimidos,
       max(ult) filter (where n30 = 1 and not sup_end and not sup_dom)                                                    as ultimo_bounce
  from c
 group by 1
having count(*) filter (where n30 = 1 and ult > now() - interval '30 days' and not sup_end and not sup_dom) > 0
    or count(*) filter (where n30 >= 2 and ult > '2026-11-09 20:20:36+00') > 0
 order by 2 desc, 1;
```

**Desfazer uma supressão de domínio.** `select ob_desfazer_supressao_dominio('dominio.com');`

- Só remove o que a higiene gravou (`origem='dominio_morto'`). A supressão de outra origem (manual, concorrente…)
  fica, e a função diz isso no `motivo`.
- Na mesma transação, o domínio entra em `ob_dominios_publicos` com `grupo='revisado'`: o próximo bounce dele
  suprime só o endereço.
- Os endereços suprimidos do domínio (`dominio_morto_endereco`) não saem com isso; tirar um endereço é decisão à
  parte (`ob_suppression`, `type='email'`), feita pela Karime no SQL Editor.
- **Tirados em lote pela 9.0 (09/11 20:24 UTC, migração `alertas_09b_tirar_supressao_1_bounce`):** os 10 endereços que
  estavam suprimidos só pela exceção `entrega_recente` com 1 bounce (mt.gov 6, bitsofstock.com, cerebrae.com,
  conceptcompany.com, tcrest.com). As linhas inteiras estão em `ob_email_supressao_desfeita` (lote `k4_2026-11-09`; RLS,
  só `service_role` lê) e voltam com `motor/alertas_09_rollback.sql`. Ficaram suprimidos os 2 com 2 envios em 30 dias
  (flushingbank.com, acante.ai). Nenhuma matrícula foi mexida: ver `motor/tasks/prd-alertas-acionaveis/9_task.md`.
  - **O rollback relê desde a publicação.** Além de recolocar o lote e devolver os corpos, o último passo volta o cursor
    da higiene para **09/11 20:19:00 UTC** (o fim da leitura da última rodada com o corpo antigo; a 9.0 entrou às
    20:20:36), e a rodada seguinte do cron 127 refaz com a regra antiga tudo o que a 9.0 julgou no ar: o endereço que
    ficou aguardando o 2º bounce é suprimido no 1º, como antes. A releitura é idempotente (o que já está suprimido vira
    "já", reclamação já registrada é pulada). Cursor já antes desse ponto não é mexido.
  - **LGPD — pedido de exclusão de um titular que está no lote.** Essa tabela guarda o endereço, e o passo 1 do rollback
    recoloca em `ob_suppression` **tudo** o que está nela. Por isso:
    1. **canal:** só o **SQL Editor do Supabase** (como `postgres`). O `service_role` tem só `select, insert` na tabela,
       e o `execute_sql` do MCP recusa qualquer bloco com `DELETE`;
    2. **ordem:** apagar a linha do titular **antes de qualquer rollback** (e antes de apagar a linha dele em `ob_leads`):
       ```sql
       delete from public.ob_email_supressao_desfeita
        where lote = 'k4_2026-11-09' and lower(linha ->> 'value') = lower('<e-mail do titular>');
       ```
       Conferir com `select count(*) from ob_email_supressao_desfeita where lote = 'k4_2026-11-09';` (10 antes, 9
       depois). O teste do rollback (`motor/alertas_09_rollback.teste.sql`) passa a dizer `lote de volta=9/10`, e é isso
       que se espera;
    3. **prazo do lote (K9.5, decidido pela Karime em 11/11):** apagar o lote inteiro ao fim da
       observação, **20/11**, se a K4 ficar — pelo mesmo canal, gesto dela. Depois disso o rollback não recoloca mais as
       10 supressões (o passo 1 diz "0 recolocadas") e o resto dele segue valendo.
- Proteger um domínio **antes** de ele ser suprimido: `insert into ob_dominios_publicos (dominio, grupo) values
  ('dominio.com', 'revisado') on conflict do nothing;`.

**O que fazer com uma reclamação de spam (🔴 no canal).**

1. O aviso diz a campanha, a caixa e a taxa de reclamação da conta em 7 dias (o Google tolera até 0,3%). O endereço
   da pessoa nunca aparece; quem a tirou da lista e parou a matrícula foi o webhook do Resend (`ob_stop_on_complaint`).
2. Rever texto e lista da campanha. Se vier uma segunda reclamação da mesma campanha, pausar
   (`update ob_campaigns set status='paused' where id='<ID>';`) e decidir com a Karime.
3. Taxa da conta perto de 0,3%: pausar as campanhas de e-mail e avisar a Karime, não esperar.

**Régua de volume.** As reclamações são `fired` e não entram na régua das transições (que filtra
`source in ('engine','email')`). Contar à parte:

```sql
select ts::date dia, count(*) reclamacoes, count(*) filter (where posted_at is not null) postadas
  from ob_alert_log where source = 'ob_email_higiene' and alert_key like 'spam_complaint:%'
   and ts > now() - interval '14 days' group by 1 order by 1 desc;
```

**Regras de operação.**

- **Nunca rodar a carga (`ob_email_higiene_carga(…, false)`) de novo com o cron ligado.** As duas seguram
  `pg_advisory_xact_lock(hashtext('ob_email_higiene'))` (review B5), mas a carga regravaria supressões desfeitas
  nesse meio-tempo. Para recarregar: desligar o cron, ensaio, carga, religar. A carga só grava o cursor se ele não
  existir (`on conflict do nothing`).
- **Ordem de um go-live/recarga:** lista `revisado` → carga → cron. Na ordem inversa, a rotina suprime um domínio
  protegido antes de ele entrar na lista.
- Se o Resend mudar a região de um domínio de envio, atualizar `ob_email_regiao_envio`.
- **Vigia:** o detector da fonte `email` avisa 🟡 `email_higiene_parada` (rotina agendada sem rodada real há 30 min)
  e `email_higiene_disparo` (última rodada sem a credencial `LI_PUSH_SECRET`). Fechamento ⚪ "sem prova de solução".
  A falha transitória de leitura do Vault (`secret_lookup_failed`) não avisa: a varredura de 15 min posta o pendente.
- **Desligar** (emergência): `select cron.unschedule('ob_email_higiene');`. As supressões ficam; o cursor para onde
  estava e, ao religar, a rotina continua de onde parou.

### Vigia e travas: histórico (desligados em 06/11)

Até 06/11 08:50 UTC, o bounce era vigiado por fora do pipeline:

| jobid | nome | agenda | comando | o que fazia |
|---|---|---|---|---|
| 51 | `ob_bounce_watch` | `10 * * * *` | `select public.ob_bounce_watch(2.0, 200, false, '12 hours')` | postava no Discord, a cada 12 h, toda campanha ativa acima de 2% **na vida inteira** (77% dos avisos de outubro) |
| 48 | `ob_bounce_guard_ailegacy_lote2` | `5 * * * *` | `SELECT public.ob_bounce_guard('5506f36a-37be-45cb-9445-1e84345c9f45', 3.0, 200)` | **pausava** a campanha acima de 3%, sem avisar ninguém |
| 49 | `ob_bounce_guard_cto_us` | `5 * * * *` | `select public.ob_bounce_guard('cf72dce0-b364-495a-83de-d855f6326d89', 3.0, 100)` | idem |
| 52 | `ob_bounce_guard_wagner_signals_nsm` | `5 * * * *` | `SELECT public.ob_bounce_guard_since('658d6c1b-3ed8-496b-8240-9180f3b08b91', '2026-10-03 01:11:54.468153+00'::timestamptz, 3.0, 100)` | idem, contando desde uma data |
| 62 | `ob_bounce_guard_tp_email` | `5 * * * *` | `select public.ob_bounce_guard_since('47930768-aedb-47ce-87bd-c023cf855a59', '2026-10-15 19:14:49.730241+00'::timestamptz, 3.0, 100)` | idem |

As travas pausaram 8 vezes sem chegar ao canal. **Pausada por trava em 06/11:** *Wagner Signals - Nearsmarter*
(trava 52, 06/10 16:05). A *Talent Pool US (email)* foi pausada 3 vezes pela trava 62 e está ativa. Nenhuma campanha
foi reativada nem pausada pela 3.0.

**Rollback** (gesto da Karime no SQL Editor): reagendar o vigia com `select cron.schedule('ob_bounce_watch', '10 * * * *',
$$select public.ob_bounce_watch(2.0, 200, false, '12 hours')$$);` — ⚠️ **a primeira rodada dele posta de uma vez
todas as campanhas ativas acima de 2% na vida inteira** (o estado dele, que era a trava de repetição, foi limpo em 06/11:
pelo ensaio, 6 a 9 mensagens) — e, se quiser, deixar a fonte `email` vazia de novo
(patch reverso em `ob_alert_reconcile_v2`, `10357d91…` → `f3ba30ac…`, descrito no espelho). ⚠️ **Religar uma trava é
decisão de negócio**: ela pausa campanha sozinha, ao contrário do que foi decidido em 05/11. ⚠️ O rollback da edge para a
v17 (abaixo) deixa o bounce **sem aviso nenhum**: a v17 não chama a fonte `email`, e o vigia está desligado.

## Como funcionava até a v17 (referência para o rollback)
1. Cron **`ob_engine_alert`** (jobid 38, `*/15 * * * *`) chama a edge **`ob-engine-alert`** (gate `x-li-secret`).
2. A edge chama a RPC **`ob_engine_alert_reconcile()`**, que:
   - roda o detector **`ob_engine_alerts()`** (conjunto de problemas AGORA; 0 linhas = saudável),
   - faz o **diff** contra `ob_alert_state` (o que já estava aberto),
   - devolve só as **transições** (`open` / `recover`), atualiza o estado e loga em `ob_alert_log`.
3. A edge posta no Discord só as transições com **`notify=true`** (embed vermelho=erro / amarelo=warn / verde=recuperado).
4. **Em seguida, no mesmo ciclo,** a edge varre os eventos de **ciclo de vida** do engajamento que
   ainda não chegaram ao Discord (`ob_eng_lifecycle_claim()`) e posta os pendentes — é a
   **retentativa** da faixa 2. Ver a seção *Ciclo de vida* abaixo.

**Robustez:** se o Discord falhar na hora de uma abertura, a edge desfaz aquela abertura no `ob_alert_state`
para ela **reabrir** no próximo ciclo (não perde alerta). Na faixa 2 a simetria é exata: a edge
*reivindica* o evento antes de postar e, se o Discord recusar, chama `ob_eng_lifecycle_unclaim()` —
o evento volta para a fila e sai no ciclo seguinte. Dois detalhes que o review da 8.0 acrescentou: o
`fetch` **lança** em falha de rede (que é como o Discord costuma cair visto de uma edge), então ele
roda dentro de `try/catch` com timeout de 15s — sem isso o throw matava a request antes do desfazer, e
o evento ficava com `posted_at` carimbado sem embed nenhum. E o desfazer é **parcial por lote de 10**:
o que o Discord já aceitou fica postado, senão o ciclo seguinte duplicaria esses embeds. Quando o POST das transições falha, a edge **não
tenta** a faixa 2 no mesmo ciclo (o Discord acabou de recusar; reivindicar para devolver seria churn).

## Condições (17 desde 06/11 21:08; 18 com a 20, OpenRouter, desde 21/12) e o que notifica

> A tabela lista as do motor; a 19 é o cold call (`cold-call/014`); a 20 (OpenRouter, desde 21/12/2026) está no fim
> da tabela e em *OpenRouter: saldo, falha da conta e sonda*. **A 6 e a 9 saíram em 06/11 21:08 (tarefa 6.0):**
> a numeração ficou a histórica (o detector pula do 5 para o 7 e do 8 para o 10). Os ramos 5, 8 e 14 mudaram na tarefa 5.0
> de `prd-alertas-acionaveis` (06/11, `../motor/alertas_05_calendario_campanha_parada.sql`); ver *Calendário de
> envio (tarefa 5.0)* abaixo.

| # | alert_key | Notifica? | Dispara quando |
|---|---|---|---|
| 1 | `send_error:linkedin` | ❌ registra | enrollments em `error` (conta LI) nas últimas 2h |
| 2 | `send_error:email` | ❌ registra | enrollments em `error` (sender e-mail) nas últimas 2h |
| 3 | `email_bounce` | ❌ registra | enrollments em `bounced` nas últimas 2h |
| 4 | `li_account_down:<conta>` | 🔴 sim | `ob_sender_health` flag `disconnected_recent` (conta Unipile caiu) |
| 5 | `sender_stuck:<canal>:<conta>` | 🟡 sim | **desde 06/11 (tarefa 5.0):** remetente inativo (LinkedIn `not active`, e-mail `status <> 'active'`) com matrícula viva (`active`/`waiting`) **de campanha `active`**; o detalhe diz quantas pessoas e nomeia até 3 campanhas ("e mais N"). Fila só de campanha pausada/arquivada não abre (as 1.335 do Daniel, 05/11) |
| 6 | ~~`webhook_silent:email_inbound`~~ | 🗑️ removido em 06/11 | ~~warm-up enviando mas 0 respostas processadas há 2h~~ — o warm-up parou em 28/09; a sonda de respostas está na fonte `email` (`email_respostas_mudas`) |
| 7 | `webhook_silent:unipile` | 🔴 sim | `li_webhook_raw` sem evento há >6h (com campanha LI ativa, janela útil) |
| 8 | `campaign_stale:<id>` | 🔴 sim | **desde 06/11 (tarefa 5.0 + ajuste A1 do review), título "Campanha sem envio":** campanha `active` em que **algum TIPO de envio pendente** (e-mail, convite, mensagem/inmail, visita, curtida, comentário; `ob_motor_pendentes_por_tipo`, fora as esperas legítimas do `ob_tick`) passou **uma janela de horas de envio** (`ob_motor_limite_sem_envio`: **uma janela + 1 h** desde 06/11 20:56, decisão K1) sem envio **daquele tipo** desde `greatest(último envio do tipo, desde do status 'active')`. E-mail na janela da campanha; LinkedIn na janela do **mercado** da conta; × dias UTC do tick. O detalhe diz o tipo ("envio parado: convites (92 pendente(s), …)"). Antes: >26h de relógio por campanha |
| 9 | ~~`resend_down`~~ | 🗑️ removido em 06/11 | ~~≥2 falhas de envio de warm-up (via Resend) em 30min~~ — sem warm-up não há o que medir; substituir a sonda "Resend com falha" ficou fora do escopo (PRD) |
| 10 | `batch_stuck` | 🔴 sim | ≥1 linha em `email_outbox.status='batching'` há >45min, em dia útil (cron `ob_drain_email` / edge `email-push-batch`) |
| 11 | `eng_account_down:<conta>` | 🔴 sim | conta de rotina **ativa** com alvo `active` esperando por ela e um de **três** defeitos: PAUSADA em `li_senders`, DESCONECTADA nas 24h, ou com o **balde de leitura morto** (`read_tokens < 1` e `read_tokens_refilled_at` nulo — nesse estado ela nunca varre) |
| 12 | `eng_error:<rotina>` | 🔴 sim | **taxa** de falha de reação ≥30% com ≥5 tentativas nas últimas 2h, **agregada por rotina**, lida do append-only `ob_eng_events` e **ignorando os no-op do RF-15** (`payload->>'noop'` não nulo) |
| 13 | `eng_stale:<rotina>` | 🔴 sim | rotina `active` há >4h, janela da **mesma** conta aberta **agora e** há ≥4h hoje, publicação aprovada e nunca tentada esperando, cota do dia sobrando — e **nenhuma reação há 4h** |
| 14 | `campaign_starved:<id>` | 🔴 sim | campanha `active`, **dentro da janela da campanha** (`ob_in_window`), com **fila vencida** (`overdue_15m>0`) que já espera **há ≥3h**, **0 envio real há ≥3h** e **algum sender com fila e folga de cap**. **Desde 06/11 (tarefa 5.0):** só é avaliada com o motor enviando agora e **≥3 horas de envio na janela de hoje**, e abre com **≥3 horas de envio** desde `greatest(abertura de hoje, último envio, desde do status 'active')`. **Retenção:** aberta, campanha `active` e **sem envio do tipo parado** (lido do detalhe, "envio parado: …") desde `opened_at` → continua emitida enquanto a regra não é avaliável (janela fechada, fim de semana, 3 primeiras horas da janela seguinte); fecha com envio do tipo parado (🟢) ou campanha fora de `active` (⚪). Janela da campanha com menos de 3 h nunca fica avaliável (não abre) |
| 15 | `li_engage_error:<conta>` | 🔴 sim | **taxa** de falha ≥30% com ≥5 tentativas nas últimas 2h, medida **por (conta, AÇÃO)** e agregada numa linha por conta; lida do append-only `ob_activities`. Conta como falha o `li_engage_failed` **sem** `payload.noop`. **Além disso, abre na 1ª ocorrência, sem limiar,** quando a conta **recusa** (`li_engage_deferred` com `payload.conta_recusou`: 429, 401/403, 4xx de `type` novo) — porque cada recusa já esgota a cota do dia daquela ação. O 4xx de `type` desconhecido traz status, `type` e corpo no embed |
| 16 | `li_comment_uncertain:<conta>` | 🔴 sim | comentário em `uncertain` há **>1h** sem reconciliar, ancorado em `payload.incerto_desde` (**nunca** `updated_at`, que o `reconcile_miss` reescreve a cada busca) |
| 17 | `li_comment_watch:<conta>` | 🔴 sim | a leitura das respostas parou. **Quatro sinais:** checagem vencida há >2h com a janela da conta aberta há ≥2h; **3+ despachos com ZERO leitura provada**; aviso de resposta pendente há >1h; agenda encerrada como `sem_leitura_provada` nas últimas 24h |
| 18 | `li_engage_sem_progresso:<id>` | 🔴 sim | **a campanha não grava NADA no registro há >3h** (`ob_li_engagements`, `created_at`/`updated_at`) **e** tem ao menos uma matrícula `active`/`waiting` em passo de **curtir ou comentar**, com a janela da conta aberta há ≥2h e **nenhuma linha no ledger** para (matrícula, passo). Exige que a campanha já tenha gravado ao menos uma linha alguma vez |
| 20 | `openrouter_saldo` · `openrouter_config:<código>` · `openrouter_sonda_parada` (· `openrouter_checagem_falhou`) | 🔴/🟡 sim | **desde 21/12/2026 (tarefa 13.0):** saldo da conta do OpenRouter acabando; falha de configuração nas chamadas de IA do motor (sem crédito, chave, modelo…); a sonda de saldo parou. Regras e o que fazer em *OpenRouter: saldo, falha da conta e sonda* |

**As condições 15-18 valem para os passos de engajamento da CADÊNCIA** (`ob_li_engagements`), não para
a rotina v1 (`ob_eng_*`, condições 11-13). São subsistemas diferentes, com ledgers diferentes.
**Enquanto a chave `li_engagement_steps` estiver desligada em toda campanha, as quatro são inertes.**

**Por que a 17 tem o sinal "3+ despachos sem leitura provada", e não só "checagem vencida".** O
`watch_dispatched` **avança a agenda no disparo** (contrato #151): se a edge devolve 502 ou o `pg_net`
não entrega, a checagem é consumida e reagendada — ela **nunca fica vencida**. Sem esse segundo sinal o
alerta pegaria só "nada roda" (segredo sumido, cron desligado) e seria cego para "roda mas nada volta".
Era exatamente o buraco m7 do review da 6.0: o `ob_li_comment_watch` devolve `{ok:false,
motivo:'secret_ausente'}` e só faz `raise warning`, e o `cron.job_run_details` marca `succeeded` do
mesmo jeito — **a falha não chegava a ninguém**.

**Por que a 18 não olha `next_run_at`, nem o relógio da MATRÍCULA.** O tick **reagenda** a matrícula a
cada 2-15 min quando o `prepare` devolve no-op, então a fila nunca fica "vencida" e nem a 14
(`campaign_starved`) nem a 8 (`campaign_stale`) abrem. É o buraco M2 do review da 5.0 (decisão 10a):
sem a 18, a chave do OpenRouter ficar sem crédito **para a campanha em silêncio, para sempre**.
Mas a primeira versão ancorava no **último evento da matrícula** e isso abria no instante em que ela
*chegava* ao passo: numa cadência `convite → espera 3 dias → comentar`, ao entrar no passo o último
evento é o convite de 3 dias atrás e ainda não existe linha (o preparo é assíncrono) — 🔴 dizendo
"parada há 72h" para uma matrícula que chegou há segundos. **Subir o limiar não resolvia** (com uma
espera de 3 dias a âncora já nasce velha) e `ob_enrollments` não guarda quando a matrícula entrou no
passo. A âncora certa é **o relógio da CAMPANHA**: a falha que a 18 persegue é sistêmica e para a
campanha inteira, então "há quanto tempo esta campanha não grava nada" é um relógio que existe e é
verdadeiro. Uma matrícula que chega ao passo numa campanha saudável não abre nada, porque a campanha
acabou de gravar.
⚠️ **Limite conhecido e deliberado:** campanha que **nunca** gravou uma linha (quebrada desde o minuto
zero) não abre por aqui — ela aparece com o registro vazio no resumo de ativação e no status. Num canal
🔴 vale mais errar para menos (#85) do que abrir em toda campanha recém-ativada.

### Calendário de envio (tarefa 5.0, NO AR desde 06/11/2026) — ramos 5, 8 e 14

> Código: `../motor/alertas_05_calendario_campanha_parada.sql` (migração `alertas_05_calendario_campanha_parada`).
> Ajustes do review: `../motor/alertas_05b_review_ajustes.sql` (migração `alertas_05b_review_ajustes`). Rollback das duas:
> `../motor/alertas_05_rollback.sql`. Suíte: `../motor/alertas_05_calendario_campanha_parada.test.sql` (64 asserções);
> mutantes: `…mutantes.py` (15 da 05 + 17 da 05b).
> Plano e números: `../motor/tasks/prd-alertas-acionaveis/5_task.md`.

**Horas de envio.** Os alertas de campanha parada contam o tempo só nas horas em que a campanha **pode** enviar:
a janela dela (`timezone`, `active_days`, `start_hour`–`end_hour`, o mesmo predicado do `ob_in_window`) **e** os
dias UTC em que o tick dos canais dela roda. Os dias saem do 5º campo de `cron.job.schedule` de `ob_tick_email` /
`ob_tick_linkedin` (`ob_motor_dias_envio`; hoje `1-5` nos dois). Por isso: sábado e domingo valem zero, mesmo nas
campanhas de 7 dias; sexta 19h–22h em Nova York (já sábado em UTC) vale zero; domingo 19h–22h em Nova York (segunda
em UTC) conta. Se o agendamento não puder ser lido (erro de leitura, nome ausente ou duplicado, tick desligado,
formato que o parser não entende), a função conta **seg–sex** e emite `raise warning` com a causa — a falha nunca
fica calada. Lookback máximo de 7 dias.

**Ramo 8 (`campaign_stale`, "Campanha sem envio") — por TIPO de envio desde o ajuste A1 (06/11 20:19).** Para cada
tipo com **envio pendente** (`ob_motor_pendentes_por_tipo`), o relógio é o último envio **daquele tipo** (com piso no
`desde` do status `active`), e o ramo abre quando algum tipo passou `ob_motor_limite_sem_envio(janela)` horas de envio
sem envio próprio. Um envio de **outro** tipo não zera a contagem: em 06/11 19:45 a Talent Pool US (offer), com 92
convites em laço, fechou 🟢 "voltou a enviar" por causa de UMA mensagem de convite antigo aceito — era o relógio por
campanha. O detalhe nomeia os tipos parados ("envio parado: convites (92 pendente(s), 30h de janela de envio sem
enviar, limite 10h, último em 03/11 20:13 UTC)"), e é desse texto que o `ob_alert_motivo` lê o tipo para o 🟢 ("A
campanha voltou a enviar o que estava parado.", só com envio do tipo; `ob_motor_envio_parado_voltou`). Multicanal: o
e-mail parado não fica escondido pelo LinkedIn que envia, e o inverso.

"Pendente" = matrícula viva cujo próximo passo é de envio e vence: **e-mail** até agora + 15 min (com a janela da
campanha fechada, até a próxima abertura + 15 min, onde o `ob_tick` estaciona o e-mail); **LinkedIn** até agora + 50
min (fora da janela da conta o tick sonda a cada 45 min). **Fora** as esperas em que o `ob_tick` segura o passo do
LinkedIn (cópia das regras do tick de md5 `066a986c…`, que a suíte prende — asserção 18): mensagem com convite enviado
e não aceito; prazo em dias (`content.days`) **só** de mensagem/inmail, fora o 1º grau (`FIRST%` ou `DISTANCE_1`); sem
`li_outbox` o tick cria a linha agora, então o prazo conta de agora. Não abre para cadência que só espera prazo, aceite
ou `end`.

**K1 (decisão da Karime, 06/11): o limite é UMA JANELA + 1 h**, na função `ob_motor_limite_sem_envio(janela)` — o
único lugar dele (`select p_janela_horas + 1`, migração `alertas_05c_limite_janela_mais_1h`, 20:56 UTC). Com "uma
janela", a campanha que manda um lote por dia na abertura da janela ficava com margem igual à duração do lote: bastava
o lote do dia seguinte atrasar uma rodada para sair o par abre/🟢. Reprodução de 30 dias: 1,23–1,55 aberturas por dia
útil com "+1 h" (1,27–1,86 com "uma janela"); a meta da 5.0 (≤ 1) **não foi atingida** e fica para a medição da 7.0.
Números: `5_task.md` (5.5). Rollback: `../motor/alertas_05c_rollback.sql`.

**Ramo 14 (`campaign_starved`).** As portas de antes, mais: a regra só é **avaliável** com o motor enviando agora e
com **≥3 horas de envio desde a abertura da janela de hoje**, e abre com **≥3 horas de envio** desde
`greatest(abertura de hoje, último envio, desde do status 'active')`. **Retenção (RF-18):** chave já aberta, campanha
`active` e nenhum envio **do tipo parado** (o detalhe guarda "envio parado: convites, e-mails") desde `opened_at` → o
ramo continua emitindo a chave enquanto a regra não é avaliável (janela fechada, fim de semana, 3 primeiras horas da
janela seguinte). Uma mensagem com os convites parados não encerra a retenção. É a única leitura de `ob_alert_state`
dentro do detector, de propósito. **Janela da campanha com menos de 3 h** (review B1): a regra nunca fica avaliável, o
14 não abre nela; se a janela for encurtada com uma chave aberta, a chave fica retida até sair um envio do tipo parado
ou a campanha sair de `active`. Hoje a menor janela ativa é de 9 h.

**Ramo 5 (`sender_stuck`).** Só conta matrícula viva de campanha `active`, e o detalhe nomeia até 3 campanhas
(LinkedIn e e-mail; chave pela conta ou pela caixa). Lê `li_senders`/`email_senders` direto (530 ms → 11 ms).

**Janelas.** E-mail: a da campanha (o `ob_tick` usa `ob_in_window`). **LinkedIn: a do MERCADO da conta**
(`li_market_config`, o que o `ob_tick` usa via `ob_li_in_window`) — o mercado `us` é **9–19** Nova York seg–sex, não
9–18 como as campanhas (review M2.4: a versão anterior deste texto dizia que coincidiam; não coincidem). Com contas de
mercados diferentes, conta o mercado que soma mais horas. Para o ramo 14 (campanha inteira), as horas são as do canal
que soma mais (aproximação da união).

**Dias do tick.** `ob_motor_dias_envio` lê o 5º campo de `cron.job`; avisa (`raise warning`) se não conseguir ler
(seg–sex), se o tick restringir hora, dia do mês ou mês, e se `cron.timezone` não for GMT/UTC (hoje `GMT`: os dias são
UTC). Os quatro caminhos de falha são testados numa cópia em `pg_temp` (asserções 07–11).

**Relógio da reativação.** `ob_campaign_status_visto.desde`, mantido pelo reconcile v2 antes de cada rodada
(precisão de 15 min). ⚠️ Semeado em 06/11 com `coalesce(updated_at, created_at)`: para campanha que não mudou de
status desde então, é um **limite inferior** (review B6 da 2.0).

**Limites conhecidos.**
- "Pendente" replica regras do `ob_tick`. A asserção 18 da suíte cai quando o md5 do `ob_tick` muda: aí revisar
  `ob_motor_pendentes_por_tipo` antes de aceitar a nova régua.
- Sem histórico de matrícula, a reprodução de 30 dias só dá limite superior para o ramo 8 por tipo (ver `5_task.md`).

**Condição 14 × condição 8.** A 14 é o alerta rápido do mesmo dia (fila vencida, caps livres, 3 horas de envio);
a 8 é o de uma janela inteira mais 1 h, e é a única que pega o laço de reagendamento (a fila gira e nunca fica vencida).
"Toda 1º grau" não dispara: o `ob_tick` pula o convite de 1º grau e avança a matrícula.

**Consultas.**

```sql
-- dias do tick que o alerta está usando (warning no log se caiu no padrão seg–sex)
select public.ob_motor_dias_envio('email') as email, public.ob_motor_dias_envio('linkedin') as linkedin;
-- por campanha ativa: pendência, último envio, horas de envio paradas e o limite do ramo 8
-- por campanha ativa e TIPO pendente: último envio do tipo, horas de envio sem enviar e o limite do ramo 8
select c.name, tp.rotulo, p.n as pendentes, u.ultimo,
       round(h.horas, 1) as horas_sem_envio, public.ob_motor_limite_sem_envio(h.janela) as limite_8
  from ob_campaigns c
  left join ob_campaign_status_visto sv on sv.campaign_id = c.id and sv.status = 'active'
  cross join lateral public.ob_motor_pendentes_por_tipo(c.id) p
  join public.ob_motor_tipos_envio() tp on tp.familia = p.familia
  cross join lateral (select max(a.created_at) as ultimo from ob_activities a
                       where a.campaign_id = c.id and a.event_type = any(tp.eventos)) u
  cross join lateral public.ob_motor_horas_envio_canal(c.id, tp.canal,
                       coalesce(greatest(u.ultimo, sv.desde), c.created_at), now()) h
 where c.status = 'active' order by h.horas desc;
```

**Rollback.** `../motor/alertas_05_rollback.sql` (review B4): patch âncora-aborta reverso, com os trechos antigos embutidos — aceita o detector da 05b (`4274e8ef…`) ou da 05 (`640a430e…`) e volta a `e3d4dba6…`, e o `ob_alert_motivo` a `e8b32cf4…`, conferindo md5, atributos e grants. A migração do `cold-call/014` é uma emenda e não tem o corpo inteiro. As `ob_motor_*` podem ficar: nada mais as chama. Testar antes numa transação que termina em `raise`.

**Falhas de envio individuais (1-3) NÃO notificam** (pedido da Karime — lotariam o Discord). Ficam
**registradas** em `ob_alert_state`/`ob_alert_log` e, na origem, em `ob_enrollments` (`status`, `error_at`, `error_reason`).
O mesmo valor vale para **reação**: falha individual não posta nada — só o agregado da condição 12.
Notificação *por reação* está **fora do escopo** pelo PRD do engajamento.

**A condição 10 já estava no banco e não estava neste documento** (achado da 8.0): o runbook dizia 9
condições e `ob_engine_alerts()` tinha 10. Conferir a definição viva antes de confiar na tabela.

### Por que as 3 condições do engajamento erram para MENOS
Este canal é 🔴. Alarme falso não é barulho — é perda de confiança no canal, e depois do terceiro
"não era nada" ninguém abre. No engajamento o silêncio **legítimo** é o caso comum (RF-15: "sem ação
não é erro"): lead que não publica, teto do dia consumido (RF-07 *adia*), janela fechada, alvo
exaurido. Por isso:

- **`eng_account_down` não é redundante com a 4.** A condição 4 exige `flag='disconnected_recent'`, e
  esse flag do `ob_sender_health` só existe quando `li_senders.active = true`. Conta **pausada** cai em
  `'inactive'`; e a 5 (`inactive_with_queue`) conta fila em `ob_enrollments`, que rotina de engajamento
  **não tem** (ela é standalone). Antes da 11, pausar um sender deixava a rotina muda para sempre, sem
  um único alerta. Para uma conta desconectada as duas disparam — overlap deliberado: a 4 diz "a conta
  caiu", a 11 diz "a rotina X está cega e N leads esperam". O **terceiro** motivo (balde morto) é o
  que fecha o buraco de uma conta **recém-adicionada**: `read_tokens` e `read_tokens_refilled_at` são
  nullable e sem default, e o `ob_li_reserve_read` só escreve quando o saldo já é ≥1 — sendo ele o
  único escritor do `refilled_at`. Conta nova fica com saldo 0 **para sempre**: nunca varre, nunca
  reage, e antes disto nada alertava (ela está `active` e conectada, e o `eng_stale` exige fila
  aprovada, que só existe se a varredura rodou).
- **`eng_error` vem de `ob_eng_events`, não do ledger.** O ledger é reescrito no retry, então um
  `failed` que virou `reacted` desaparece dele. O piso de 5 tentativas existe para matar o "1 de 1 =
  100%". **Não confundir com a meta do PRD** (falha < 5%): aquela se mede na rotina inteira
  (`ob_eng_health.failure_pct`, que o `ob_eng_status` devolve); esta é operacional, em 2h, e existe
  para apontar conta restrita ou segredo quebrado. E **no-op do RF-15 não é falha**: a `unipile-push`
  devolve 200 em `account_unavailable`/`post_not_found` mas grava `failed` no ledger — sem o filtro por
  `payload->>'noop'`, conta desconectada daria 100% e um lead que apagou os posts abriria 🔴 sem
  defeito nenhum.
- **`eng_stale` é a sentinela de morte silenciosa** — cron desagendado, edge quebrada, segredo
  trocado, balde de leitura nunca semeado. Nenhum desses dá erro em lugar nenhum. Ela só abre com
  trabalho **comprovadamente** na fila; o predicado é de propósito mais estrito que o do
  `ob_eng_tick`, e o `detail` aponta conta com o balde morto. **Mas ela não vigia a varredura**, e isso
  é estrutural: a fila que ela exige é PRODUZIDA pela varredura, então uma varredura que nunca roda
  deixa a fila vazia e a condição muda. Quem cobre esse lado é a 11 (terceiro motivo) — uma condição
  que depende do produto de uma etapa não pode vigiar aquela etapa.

## Histórico: o warm-up era a sonda end-to-end do e-mail (até 06/11/2026)
> **Histórico.** O warm-up parou de enviar em 28/09, e os ramos 6 e 9 ficaram sem o que medir. Desde 06/11 21:08
> (tarefa 6.0) eles saíram do detector, o cron 37 foi desagendado, e a sonda de respostas passou a ler o tráfego
> real (`email_respostas_mudas`, fonte `email`). O texto abaixo descreve como era.

O loop do warm-up manda via Resend o tempo todo e recebe de volta pelo `email-inbound` (Resend Receiving).
O `warmup_log` registra os dois lados — `open`=envio, `reply`=processado pelo email-inbound. Por isso os
sinais de **webhook inbound mudo** (6) e **Resend com falha** (9) saem **sem editar o `email-inbound`**
(edge crítico). Único edge tocado: **`warmup-send` v3**, que passou a carimbar `sent_at` nas FALHAS
(pra o `resend_down` contar falhas com timestamp).

**Gotcha:** "sem envio de warm-up há X min" NÃO serve pra `resend_down` — o warm-up cumpre a cota diária
e para de propósito. Por isso o `resend_down` conta **falhas**, não ausência de sucesso.

## Faixa 2 — ciclo de vida da rotina de engajamento (one-shot)

Começar, pausar, parar e encerrar uma rotina **não são problemas, são decisões** — não têm "abriu" e
"recuperou". Então não passam pelo reconcile: saem **uma vez**, em embed **azul**, no ato do gesto.

| Evento | `alert_key` | Quem grava | Posta? |
|---|---|---|---|
| iniciar | `eng_lifecycle:activated:<rotina>` | `ob_eng_activate` | ▶️ sim |
| pausar | `eng_lifecycle:paused:<rotina>` | `ob_eng_stop` (modo `pausar`) | ⏸️ sim |
| parar | `eng_lifecycle:stopped:<rotina>` | `ob_eng_stop` (modo `encerrar`) | ⏹️ sim |
| encerrar por duração | `eng_lifecycle:completed:<rotina>` | `ob_eng_tick` (RF-13) | 🏁 sim |
| editar | `eng_lifecycle:edited:<rotina>` | os três `ob_eng_edit_*` | **não** — é auditoria |

**`edited` não posta, e isso é decisão explícita:** ele sai em toda edição de duração, reação, teto,
conta e lead; postar viraria spam a cada ajuste. A lista de quem posta vive em **um lugar só**,
`ob_eng_lifecycle_notifiable()` — lida tanto por quem dispara quanto por quem varre.

**Como chega lá:** `ob_eng_lifecycle_log()` grava a linha em `ob_alert_log` (`transition='fired'`,
`severity='info'`) e, se o evento for notificável, dispara `net.http_post` para a edge com
`{"mode":"event"}`. O corpo **não carrega o evento** — a edge lê as linhas pendentes do próprio
`ob_alert_log`, então o embed nunca pode divergir da auditoria.

- **A auditoria nunca depende do Discord.** O insert acontece sempre; webhook fora do ar só deixa
  `posted_at` NULL, e o ciclo de 15 min reenvia. Falha ao enfileirar também não derruba o gesto — um
  pause tem de pausar de qualquer jeito (o aviso vai para o log do Postgres).
- **`ob_alert_log.posted_at` só significa algo para estas linhas** — e, desde a edge v19 (06/11), para as
  transições do reconcile v2 que o Discord aceitou (`ob_alert_marcar_postado`). Outros subsistemas (`ob_bounce_watch`,
  `ob_bounce_guard`, até 06/11/2026) gravavam `transition='fired'` nesta tabela e ficaram com `posted_at` NULL de
  propósito — quem postava aquelas era outro código. É por isso que a claim filtra por
  `alert_key like 'eng_lifecycle:%'` e **nunca** por `transition='fired'` sozinho.
- **Eventos com mais de 24h não são entregues.** Um "rotina pausada" que chega três dias depois não é
  alerta, é confusão; se o Discord passar o dia fora, esses eventos ficam só na auditoria.

## Medição dos objetivos (tarefa 7.0) — consultas prontas

As cinco réguas do PRD para a observação de 2 semanas: **09/11 a 20/11/2026** (duas semanas úteis; janela
`[2026-11-09 00:00, 2026-11-21 00:00)` UTC; o fim de semana 07–08/11 é a observação da 5.0). O arquivo com as consultas inteiras é
`../motor/alertas_07_medicao.sql`: cada uma começa por um CTE `p` com a janela `[ini, fim)` em UTC. Dia útil =
segunda a sexta em UTC. Conferidas em 06/11 contra a contagem à mão do dia (ver `qa_report.md`).

| # | Objetivo (meta) | Consulta | Fonte da verdade |
|---|---|---|---|
| M1 | mensagens no canal: média ≤ 4 por dia útil, **com o resumo** (como a reprodução) | transições `open`/`escalate`/`recover` das fontes `engine` e `email` **com `posted_at`** + disparo único postado (`spam_complaint`, `eng_lifecycle`) + **1 resumo por dia útil** em que havia alerta aberto há mais de 3 dias às 12:05 (a reconstrução da M3); devolve `por_dia_util` e `por_dia_util_sem_resumo` | `ob_alert_log.posted_at` (registro do que o Discord aceitou, desde a v19); o resumo não grava no log: prova do post na resposta das 12:05 (M3) |
| M2 | 100% dos fechamentos com motivo; nenhum 🟢 de janela, pausa ou prazo | `recover` das duas fontes com `motivo_classe` e `motivo`; `suspeitos` = 🟢 com texto de janela/pausa/prazo vencido ("passou de 7 dias", nunca "7 dias" solto: o 🟢 de bounce diz "em 7 dias"); tem de dar 0; e a lista dos 🟢 para ler um a um. Teste: `../motor/alertas_07_medicao.teste.sql` | `ob_alert_log.motivo_classe`, `motivo` |
| M3 | 0 alerta aberto há mais de 3 dias fora do resumo | para as 12:05 UTC de cada dia útil, as chaves notificáveis abertas há mais de 3 dias (reconstruídas do log) × a resposta do resumo (`alertas`, `listados`, `cortados`, `posted`) | `ob_alert_log` + `net._http_response` (**só 6 h**: conferir no mesmo dia, entre 12:10 e 18:00 UTC) + status 200 da chamada das 12:05 no `query_logs` |
| M4 | 0 envio para domínio já suprimido | `email_outbox.sent_at` × `ob_suppression` (`type='domain'`, `created_at` antes do envio), por domínio, só contagem | `email_outbox`, `ob_suppression` |
| M5 | ≥ 99% das rodadas com sucesso por fonte | rodadas do cron 38 (`cron.job_run_details`) × respostas **200** da edge nas chamadas dos minutos 00/15/30/45 (`query_logs`, `function_edge_logs`, 24 h por consulta; a edge devolve 500 se a RPC de qualquer fonte falha, então 200 ⇒ as duas ok) e, nas últimas 6 h, `fontes.engine.ok`/`fontes.email.ok` no corpo | `cron.job_run_details`, `query_logs`, `net._http_response` |

⚠️ **Limites das réguas:** a M3 e a parte "por fonte" da M5 dependem do corpo da resposta, que o `pg_net` guarda só 6 h —
quem mede tem de rodar no mesmo dia (proposta para a Karime: gravar o resultado do resumo e de cada rodada numa tabela
de histórico). A M2 não pega um 🟢 com texto certo e prova errada (o 🟢 falso das 19:45 de 06/11 dizia "A campanha
voltou a enviar" — corrigido às 20:19 pela 05b): ler os 🟢 um a um. Suíte de banco que cruza uma rodada do cron 38 derruba
a rodada (07:15 de 06/11, deadlock): rodar suíte fora dos minutos 59–01, 14–16, 29–31 e 44–46.

## Comandos
- **Testar o canal:** `POST /functions/v1/ob-engine-alert` body `{"test":true}` (header `x-li-secret`).
  ⚠️ **posta de verdade** no canal.
- **Saúde do próprio pipeline** (o `cron.job_run_details` marca `succeeded` mesmo com a edge em 500 — o
  cron só enfileira o `net.http_post`):
  ```sql
  -- últimas 6 h (é o que o pg_net guarda): o corpo do erro vem no content
  select created, status_code, left(content, 120) from net._http_response
   where content like '%transitions%' or content like '%statement timeout%' order by created desc limit 20;
  -- tempo da chamada que a edge faz (só conta as que terminaram)
  select calls, round(mean_exec_time) media_ms, round(max_exec_time) max_ms from extensions.pg_stat_statements
   where query like '%"ob_engine_alert_reconcile"()%';
  ```
  Por dia, no `query_logs`: `from logs where source='function_edge_logs'` filtrando
  `log_attributes['request.pathname']` por `ob-engine-alert` e agrupando `log_attributes['response.status_code']`.
  Se o 500 voltar com `statement timeout`, o detector passou de 30 s: medir ramo a ramo antes de subir o limite.
  **Na v18** a resposta traz o status de cada fonte (`fontes.engine.ok`, `fontes.email.ok`, `error` quando falha)
  e a faixa de disparo único (`oneshot`). Status: 200 tudo certo · 502 o Discord recusou · 500 defeito nosso
  (RPC que falhou ou desfazer que falhou — o corpo diz qual):
  ```sql
  select created, status_code,
         content::jsonb #>> '{fontes,engine,ok}' as engine_ok, content::jsonb #>> '{fontes,email,ok}' as email_ok,
         content::jsonb ->> 'transitions' as transicoes, left(content, 160) as corpo
    from net._http_response where content like '%"fontes"%' order by created desc limit 20;
  -- última rodada boa por fonte (a mesma conta que o resumo diário faz)
  select source, ultima_rodada_em, now() - ultima_rodada_em as idade, abertos, transicoes from ob_alert_fonte_rodada;
  -- tempo das RPCs da v18
  select query, calls, round(mean_exec_time) media_ms, round(max_exec_time) max_ms from extensions.pg_stat_statements
   where query like '%ob_alert_reconcile_engine_v2%' or query like '%ob_alert_reconcile_email%';
  ```
- **Resumo diário agora (posta de verdade):** `POST /functions/v1/ob-engine-alert` body `{"mode":"digest"}`.
  Ver antes, sem postar: `select * from ob_alert_digest(3);`.
- **Fechamentos e o motivo de cada um:**
  ```sql
  select ts, alert_key, motivo_classe, motivo from ob_alert_log where transition = 'recover' order by ts desc limit 20;
  -- o que um fechamento diria agora, sem fechar nada
  select * from ob_alert_motivo('<alert_key>', 'engine', '<opened_at>');
  ```
- **Status visto das campanhas** (relógio da reativação): `select * from ob_campaign_status_visto order by desde desc;`.
- **Mensagens por dia e família** (meta da feature: no máximo 4 por dia útil). Desconta o que o Discord recusou
  (`discord_recusou_em`, review B3: a abertura recusada se repete no ciclo seguinte e contaria duas vezes); subida
  e descida sem mensagem (`reescalate`, `deescalate`) já ficam fora pelo filtro de `transition`:
  Só as fontes que postam (`engine`, `email`): os fechamentos das fontes aposentadas (`ob_bounce_watch` em 06/11,
  `warmup` na 6.0) são `notify=false` e nunca vão ao canal (review M2):
  ```sql
  select ts::date dia, split_part(alert_key, ':', 1) familia, transition, count(*) from ob_alert_log
   where ts > now() - interval '14 days' and transition in ('open', 'escalate', 'recover')
     and source in ('engine', 'email')
     and discord_recusou_em is null
   group by 1, 2, 3 order by 1 desc, 4 desc;
  -- desde a edge v19 (06/11), a régua exata é o que foi marcado como postado:
  select ts::date dia, split_part(alert_key, ':', 1) familia, transition, count(*) from ob_alert_log
   where ts > now() - interval '14 days' and source in ('engine', 'email') and posted_at is not null
   group by 1, 2, 3 order by 1 desc, 4 desc;
  ```
  (As linhas de antes de 06/11 06:50 não têm `discord_recusou_em`; para elas a contagem é a de antes. As de antes da
  v19 não têm `posted_at`. Transição de chave `notify=false` fica de fora só na segunda consulta.)
- **O que o Discord recusou** (abertura e escalada voltam no ciclo seguinte; fechamento recusado é a mensagem
  perdida — a operadora viu a abertura e não o fechamento):
  ```sql
  select ts, transition, alert_key, motivo_classe, motivo, discord_recusou_em from ob_alert_log
   where discord_recusou_em is not null order by ts desc limit 20;
  ```
- **Histerese de um alerta** (o maior nível avisado e as subidas/descidas que não postaram):
  ```sql
  select alert_key, severity, nivel_avisado, opened_at from ob_alert_state where alert_key = '<alert_key>';
  select ts, transition, severity_antes, severity, antes from ob_alert_log
   where alert_key = '<alert_key>' and transition in ('escalate', 'reescalate', 'deescalate') order by ts;
  ```
- **Nota para a tarefa 5.0 (review B6):** o `desde` de `ob_campaign_status_visto` foi semeado em 06/11 04:28 com
  `coalesce(updated_at, created_at)`, e nenhum gatilho mantém `ob_campaigns.updated_at` (a parada de emergência
  `UPDATE … SET status='paused'` não mexe nele). Para campanha que mudou de status pouco antes da semeadura, o
  `desde` pode ser anterior ao início real do status. Dali em diante a própria tabela registra as mudanças, com
  precisão de 15 min. A 5.0 deve tratar o `desde` semeado como limite inferior, não como a hora exata.

### Rollback para a v18 (desfazer só a v19)
Reimplantar `../motor/edge-functions/ob-engine-alert/index.v18.ts` (md5 `a58df8a7…`, `verify_jwt=false`). A v18 não
chama `ob_alert_marcar_postado` (que fica no banco, sem uso); `posted_at` volta a não ser gravado nas transições do
reconcile.

### Rollback para a v17
A v17 só usa o que já existia (`ob_engine_alert_reconcile()`, `ob_eng_lifecycle_claim`/`_unclaim`), que a 2.0 não
tocou. O estado (`ob_alert_state`) é o mesmo nas duas: nada se perde na troca.
1. Reimplantar a edge com `../motor/edge-functions/ob-engine-alert/index.v17.ts` (md5 `90f1e08d…`, `verify_jwt=false`)
   e conferir o publicado com `npx supabase functions download ob-engine-alert --project-ref pbvjsixlqnuzcnqahbxu`.
2. `select cron.unschedule('ob_alert_digest');` — a v17 não conhece `{mode:"digest"}` e o trataria como uma rodada
   do cron às 12:05, cinco minutos depois da do jobid 38.
3. Fazer a troca entre duas rodadas (minutos 00/15/30/45). Na v17, `ob_alert_fonte_rodada` deixa de ser atualizada
   e `ob_campaign_status_visto` fica parada — a 5.0 depende dela, então o rollback depois da 5.0 pede conferir a 5.0.
   A v17 também não grava `nivel_avisado` nem `antes`, e o desfazer dela não marca `discord_recusou_em`. Na volta
   para a v18 nada quebra: estado aberto pela v17 tem `nivel_avisado` nulo, e o reconcile v2 usa o nível atual no
   lugar dele.
Testado em 06/11/2026 (ver `motor/tasks/prd-alertas-acionaveis/2_task.md`).
- **Ver problemas agora:** `select * from ob_engine_alerts();`
- **Ver abertos:** `select * from ob_alert_state order by opened_at;`
- **Histórico (caiu/voltou):** `select ts, transition, alert_key, detail from ob_alert_log order by ts desc limit 50;`
- **Ciclo de vida pendente de Discord:**
  ```sql
  select id, ts, alert_key, title from ob_alert_log
   where transition='fired' and posted_at is null
     and starts_with(alert_key,'eng_lifecycle:') order by ts;
  ```
  (`edited` aparece aqui para sempre — é auditoria, não fila.)
- **Forçar o reenvio do ciclo de vida:** `POST /functions/v1/ob-engine-alert` body `{"mode":"event"}`.
  É idempotente: posta só o que ainda não foi postado.
- **Pausar os alertas:** `select cron.unschedule('ob_engine_alert');` — e o resumo diário:
  `select cron.unschedule('ob_alert_digest');`
- **Parar o acompanhamento das respostas a comentários** (tarefa 6.0 de `prd-comentarios-linkedin`; **não é alerta
  de saúde**, mas é o outro cron que avisa no Discord): `select cron.unschedule('ob_li_comment_watch');`. Não pausa
  campanha nem apaga nada; as respostas deixam de ser lidas e avisadas até reagendar pelo
  `engajamento/030_ob_li_comment_watch_cron.sql`. **O cron não olha a chave `li_engagement_steps`:** desligá-la não
  para a leitura. De uma conta só: `li_senders.active = false` (as checagens dela ficam devidas, e o aviso pendente sai
  sem o texto). Ver o que ele faria agora, sem ler nada: `select public.ob_li_comment_watch(50, true);` — o dry-run
  também confere o segredo (`ok:false` com `secret_ausente` se o `LI_PUSH_SECRET` sumir do Vault), mas não vê outra
  execução em curso nem linha travada. Avisos que ainda vão sair e os abandonados (prazo de 3 dias ou opt-out):
  ```sql
  select id, unipile_account_id, lead_replied_at, payload->>'aviso_falhas' as falhas,
         payload->>'aviso_abandonado' as abandonado from ob_li_engagements
   where action='comment' and status='done' and lead_replied_at is not null and reply_notified_at is null;
  ```
  Última checagem que terminou sem leitura provada (edge fora do ar, segredo trocado ou sem tempo nas três tentativas):
  ```sql
  select id, unipile_account_id, done_at, payload->>'watch_despachos' as despachos from ob_li_engagements
   where action='comment' and payload->>'watch_encerrado' = 'sem_leitura_provada';
  ```
  Desde 2026-09-21 **isso tem alerta automático**: a condição 17 (`li_comment_watch`), que pega tanto "nada roda"
  quanto "roda mas nada volta". Ver *O que fazer em cada alerta dos passos novos*, abaixo.
- **Mudar de canal:** setar env `OB_ENGINE_ALERT_DISCORD_WEBHOOK` na edge (default = `DISCORD_WEBHOOK_URL`).
- **Ajustar limiares:** editar `ob_engine_alerts()` (as 2h de "webhook mudo", uma janela + 1 h de horas de envio da campanha stale — `ob_motor_limite_sem_envio` —,
  os ≥5/30% do `eng_error`, as 4h do `eng_stale`, as **3h do `campaign_starved`**, etc.).
  ⚠️ O detector é um `union all` único — **acrescentar/editar condição = reescrever a função inteira**.
  A definição viva a partir da 8.0 é `../motor/ob_engine_alerts_campanha_parada.sql` (**18 condições**).
  O jeito seguro de acrescentar a 19ª é o da `engajamento/032`: **patch âncora-aborta**, que lê o corpo
  vivo, confere o md5, recorta o `;` terminador e anexa o ramo novo — assim as anteriores ficam
  byte a byte iguais por construção, e a migration **aborta sozinha** se outra frente tiver mexido.

## O que fazer em cada alerta dos passos novos (15-18)

Todos são por **conta** (15-17) ou por **campanha** (18), e todos **recuperam sozinhos** quando a causa some.

| Alerta | Primeira coisa a olhar | Ação |
|---|---|---|
| `li_engage_error:<conta>` | O `detail` traz a taxa **de cada ação** (`visit 0/12 · comment 3/5 <<`); o `<<` marca a que estourou. Se vier **"A CONTA RECUSOU"**, houve 429/401/403 — e **aquela ação já está travada até a virada do dia nessa conta**. Se vier **"RESPOSTA NOVA DA UNIPILE"**, é um `type` que o motor não conhece: **leia o status, o `type` e o corpo no embed**, é para isso que ele abre na 1ª | `type` novo → virar contrato (`engajamento/README.md`) e classificá-lo na decisão 4 (já viraram: `422 errors/invalid_recipient` é do **lead** desde 21/12/2026 — a visita é pulada, sem trava e sem este alerta, #188). 429 → é ritmo: baixar `daily_comment_cap`/`daily_step_like_cap`/`daily_visit_cap` da conta. 401/403 → reconectar a conta na Unipile. Taxa alta numa ação só, sem recusa → olhar o motivo em `ex:` (texto reprovado pelo validador é bug de quem enfileirou) |
| `li_comment_uncertain:<conta>` | `select id, post_url, payload->>'incerto_desde', payload->>'reconcile_buscas' from ob_li_engagements where status='uncertain';` | O `reconcile` tenta 3 buscas em 1h e então desiste (`failed`). **A vaga do post fica queimada de propósito** (RF-27). Se o comentário tiver saído, ele está público e **não** está na lista de remoção — conferir o post à mão e, se preciso, remover manualmente |
| `li_comment_watch:<conta>` | O `detail` diz **qual** dos quatro sinais disparou | "checagem vencida" → conferir `select cron.job_run_details` do `ob_li_comment_watch` e rodar `select public.ob_li_comment_watch(50, true)` (o dry-run acusa `secret_ausente`). "sem leitura provada" → a edge `ob-li-engage` está respondendo? ver `net._http_response`. "aviso pendente" → o `discord_webhook_url` do mercado da conta está preenchido? |
| `li_engage_sem_progresso:<campanha>` | **A campanha inteira parou de gravar no registro** e há matrícula parada em curtir/comentar. O preparo está devolvendo no-op. Três causas prováveis: **barreira de IA fora do ar** (chave do OpenRouter sem crédito), **balde de leitura vazio** na conta, **conta indisponível na leitura** | Conferir a chave do OpenRouter primeiro (é a causa que não deixa rastro nenhum). Balde: `select unipile_account_id, read_tokens, read_tokens_refilled_at from li_senders;`. Última escrita da campanha: `select max(greatest(created_at, updated_at)) from ob_li_engagements where campaign_id = '<ID>';`. Enquanto não resolver, **pausar a campanha** evita o giro |

## Parada de emergência dos passos de engajamento

Na ordem, do mais contido para o mais amplo:

```sql
-- 1) parar UMA campanha (o gesto normal; não apaga nada, o que já saiu continua público)
update ob_campaigns set status='paused' where id='<CAMPAIGN_ID>';

-- 2) parar só os COMENTÁRIOS de uma conta (alavanca manual, NÃO expira)
update li_senders set daily_comment_cap = 0 where unipile_account_id = '<CONTA>';
--    idem para visita e curtida: daily_visit_cap / daily_step_like_cap

-- 3) parar a leitura das respostas (some o aviso de resposta no Discord)
select cron.unschedule('ob_li_comment_watch');
```

⚠️ **NUNCA desligue a chave `li_engagement_steps` de uma campanha no ar.** Não é uma pausa: o `ob_tick`
volta a tratar os passos novos como `linkedin_step_deferred`, ou seja, **pula o passo e AVANÇA a
matrícula**. O lead perde o toque em silêncio e não há como voltar atrás. Para parar, use o item 1.

⚠️ Zerar `daily_comment_cap` é diferente da **trava do dia** automática: a trava esgota só a cota
daquele dia em `li_sender_engagement_usage` e zera sozinha na virada no fuso da conta; o teto zerado
**não expira** e só volta quando alguém o restaura. Antes de mexer no teto de uma conta, **liste toda
campanha que a usa** — a conta é compartilhada.

## OpenRouter: saldo, falha da conta e sonda (tarefa 13.0, NO AR desde 21/12/2026)

**Por quê.** A falta de crédito no OpenRouter parou 12 mensagens de LinkedIn (21/10 e 23/11) e o motor gravou só
"LLM sem campo util": ninguém soube a causa. Desde 21/12 as edges de IA do motor gravam a causa real, cada chamada vai
para um registro, uma sonda lê o saldo de hora em hora e a peça **20) OPENROUTER** do detector (fonte `engine`, cron 38)
avisa. Ficha: `../motor/tasks/prd-alertas-acionaveis/13_task.md`.

### As chaves e o que fazer

| Chave | Sev. | Abre quando | O que fazer |
|---|---|---|---|
| `openrouter_saldo` | 🟡/🔴 | última leitura `credits` boa da sonda com saldo abaixo do limite: 🟡 cobre < 7 dias do gasto médio; 🔴 cobre < 2 dias (**só com ≥ 3 dias de leitura**) ou < US$ 5. Gasto/dia = soma das subidas de `total_usage` nos últimos 7 dias ÷ o intervalo (recarga não vira gasto negativo); com < 24 h de leitura, só o piso vale | Recarregar em openrouter.ai → Credits. O gasto é da **conta inteira** (todas as chaves da organização), não só do motor. Some quando a leitura volta acima do limite: 🟢 só se houve **recarga** (`total_credits` subiu depois da abertura); sem recarga, ⚪ |
| `openrouter_config:<código>` | 🔴 (`pedido_recusado` 🟡) | 1ª falha de natureza `configuracao` em `ob_ia_chamadas` nas últimas 24 h sem `ok` posterior do mesmo alvo; segue aberta enquanto houver falha pendente (7 dias) **ou mensagem esperando** com o código (fim de semana não fecha). Uma chave por código, juntando as edges | Por código: `sem_credito` → recarregar; `limite_da_chave`/`orcamento` → subir o limite da chave/guardrail no OpenRouter; `chave_recusada` → trocar `OPENROUTER_API_KEY` (Edge Function Secrets); `modelo_indisponivel` → trocar o modelo do prompt (`prompt_configs.llm_model`) ou conferir a política de dados; `secret_ausente` → criar o secret. O texto diz a edge, o modelo, o HTTP, quantas mensagens esperam e o efeito por edge (`ob_openrouter_efeito`) |
| `openrouter_config:pedido_recusado` | 🟡 | ≥ 2 pessoas distintas recusadas pelo provedor (conteúdo/formato/parâmetro) nas últimas 24 h; as recusas das triagens (`ob-eng-scan-posts`, `ob-li-engage`) **não contam** (D2) | O mais provável é o próprio prompt da campanha: revisar o prompt. Não tirar a pessoa. Na copy cada recusa **conta tentativa** (6 no LinkedIn, 3 no e-mail → a pessoa sai da cadência com erro) |
| `openrouter_sonda_parada` | 🟡 | sem leitura boa de nenhuma fonte há ≥ 3 h, ou sem leitura boa do **saldo** (`credits`) há ≥ 3 h, ou as 3 últimas leituras com erro | 401 → trocar a chave; 403 em `/credits` → a conta passou a exigir chave de gestão (`OPENROUTER_MANAGEMENT_KEY` nos Secrets); `secret_ausente`/`secret_lookup_failed` → `LI_PUSH_SECRET` no Vault/Secrets; o resto → conferir o cron `ob_ia_saldo` (150), o `LI_PUSH_SECRET` e a edge `ob-ia-saldo` |
| `openrouter_checagem_falhou` | 🟡 | uma seção da própria checagem deu erro (ex.: tabela da sonda sumiu); as outras seções seguem | Vigia da vigia: ler o texto (traz o SQLSTATE) e conferir `ob_ia_saldo`/`ob_ia_chamadas` |

**Fechamento (motivo, `ob_alert_motivo`).** 🟢 só com prova: para `openrouter_config` dos códigos **da conta**
(`sem_credito`, `limite_da_chave`, `orcamento`, `chave_recusada`, `secret_ausente`), um `ok` de **qualquer** edge depois da
última falha (D1; se uma edge falhar de novo, reabre); `modelo_indisponivel` exige `ok` da mesma edge e modelo;
`pedido_recusado`, `ok` do mesmo prompt. Parte dos alvos → ⚪ "N de M"; sem chamada → ⚪. Saldo: 🟢 com recarga depois da abertura.
Sonda: leitura do saldo depois da abertura (só a `key` → ⚪). `openrouter_saldo` 🔴 e `openrouter_config:sem_credito` 🔴 podem
abrir juntos (fatos diferentes, mesma ação — aceito).

**Falha passageira não avisa** (K13.5): `limite_de_requisicoes` (429), `provedor_fora` (5xx), `tempo_esgotado`,
`falha_de_rede`, `orcamento_em_voo` (402 com `Retry-After`), `resposta_sem_campo` (inclui o corte por `max_tokens`). Ficam
no registro. ⚠️ Um prompt apontado para modelo com raciocínio pode ter **toda** chamada cortada pelo `max_tokens` (1024 no
LinkedIn, 1500 no e-mail, 1024 na análise de perfil) e isso não avisa (O4): rever o teto antes de trocar o modelo.

### Limites (funções, mudam sem tocar o detector)

- `ob_openrouter_saldo_limites()`: `dias_amarelo` 7, `dias_vermelho` 2, `piso_usd` 5, `horas_minimas` 24, `dias_janela` 7,
  `dias_minimos_vermelho` 3.
- `ob_openrouter_config_limites()`: `horas_janela` 24, `dias_espera` 7, `pessoas_minimas_recusa` 2.
- `ob_openrouter_sonda_limites()`: `horas_sem_leitura` 3, `leituras_com_erro` 3.
- (`…_14c()` são as versões antigas, sem EXECUTE, guardadas para o rollback.)

### A sonda

Cron **150 `ob_ia_saldo`** (`34 * * * *`) → `ob_ia_saldo_kick()` (lê o `LI_PUSH_SECRET` do Vault; distingue
`secret_ausente` × `secret_lookup_failed` e **grava a linha** em vez de lançar) → edge **`ob-ia-saldo`** (`x-li-secret`,
`verify_jwt=false`, falha fechada) → `GET /api/v1/credits` e `/api/v1/key` do OpenRouter com a `OPENROUTER_API_KEY` (não
gastam crédito) → `ob_ia_saldo_gravar` → tabela **`ob_ia_saldo`** (uma linha por fonte: `credits` com `total_credits`,
`total_usage`, `saldo`; `key` com o limite e o uso **da chave**). A chave não vai a log nem a tabela. A sonda também chama
`ob_ia_limpar()` (retenção). Saldo em 21/12: US$ 42,51 (`/credits` responde 200 com a chave de inferência; conta de
organização, sem chave de gestão — K13.4: nada a fazer).

A edge **`openrouter-credits-alert`** (v4, fora do repo, sem cron, secret `OPENROUTER_MANAGEMENT_KEY` ausente) **não** faz
parte disto: se for ligada, postaria no Discord por fora do canal do motor. Aposentar ou manter é decisão da Karime.

### O registro `ob_ia_chamadas` e o freio

- Uma linha por chamada ao OpenRouter das edges `gen-li-copy`, `gen-email-copy`, `ob-profile-insights`, `ob-eng-scan-posts`,
  `ob-li-engage` (não o `preview`) e `ob-cx-ai`, pela RPC `ob_ia_chamada_registrar` (só `service_role`). Colunas: `ts`, `edge`,
  `acao` (o prompt), `modelo`, `http`, `codigo`, `natureza` (`ok`/`configuracao`/`transitorio`, por `ob_ia_natureza`),
  `limit_source`, `retry_after_s`, `tokens_in/out`, `max_tokens`, `custo`, `ref_id` (id interno). **Nenhum texto de lead,
  prompt ou resposta.** Retenção 30 dias. Código novo exige mudar juntos `ob_ia_natureza` (e o CHECK), as edges e o harness.
- **K13.2 — falha da conta não leva a pessoa a erro.** `sem_credito`, `limite_da_chave`, `orcamento`, `chave_recusada`,
  `modelo_indisponivel`, `secret_ausente`: no LinkedIn a `gen-li-copy` não soma `li_outbox.attempts`; no e-mail a
  `gen-email-copy` desconta a tentativa que o `ob_tick` somou. O passo espera e volta sozinho quando a conta voltar.
  (Corrida conhecida no e-mail: se o tick redisparar antes de a edge anterior terminar, 1 tentativa "vaza".)
- **Freio** (`ob_ia_freio(edge, modelo, janela)`): depois de uma falha da conta, a edge não chama o OpenRouter por 15 min
  (qualquer modelo; `modelo_indisponivel` só aquele modelo); vencida a janela, **uma** chamada de prova por vez (vaga de
  2 min em `ob_ia_freio_sonda`); um `ok` da edge solta. Só `gen-li-copy` e `gen-email-copy` têm freio; as outras chamam no
  ritmo delas (cada falha vira linha e mantém o aviso aberto; um 402 não cobra).
- A `ob-profile-insights` numa falha não prende ninguém: a mensagem sai **sem** a análise de perfil.

### Conferir a saúde (consultas prontas, sem dado de lead)

```sql
-- causas por edge nas últimas 24 h
select edge, natureza, codigo, count(*), max(ts) from ob_ia_chamadas
 where ts > now() - interval '24 hours' group by 1,2,3 order by 1,2,3;

-- falhas de configuração abertas agora (o que o aviso vê)
select edge, modelo, codigo, http, limit_source, count(*), min(ts), max(ts) from ob_ia_chamadas
 where natureza = 'configuracao' and ts > now() - interval '1 day' group by 1,2,3,4,5;

-- últimas leituras da sonda (saldo e chave)
select id, ts, fonte, http, codigo, saldo, total_usage, usage_daily from ob_ia_saldo order by id desc limit 6;

-- gasto/dia da conta inteira, pelo método do aviso: soma das SUBIDAS de total_usage entre leituras consecutivas
-- (recarga não vira gasto negativo; leitura com total_usage menor conta 0), atribuída ao dia da leitura que subiu.
-- O 1º dia cobre só desde a 1ª leitura (21/12 17:08 UTC); o ritmo do aviso usa a soma ÷ o intervalo coberto (7 dias).
select date_trunc('day', ts) dia, round(sum(greatest(total_usage - anterior, 0)), 4) gasto_usd, count(*) leituras
  from (select ts, total_usage, lag(total_usage) over (order by ts, id) anterior
          from ob_ia_saldo where fonte = 'credits' and codigo = 'ok') l
 where anterior is not null
 group by 1 order by 1 desc limit 7;

-- quem está esperando por falha da conta (por código: passos do LinkedIn e e-mails parados)
select * from public.ob_openrouter_esperando();

-- o que o detector diria agora
select * from public.ob_openrouter_alerts();

-- o cron da sonda rodou?
select start_time, status, return_message from cron.job_run_details
 where jobid = 150 order by start_time desc limit 5;
```

### Rollback (em ordem, do mais recente; cada arquivo confere o md5 de partida e aborta se não bater)

1. `../motor/alertas_14e_openrouter_edges_rollback.sql` — texto/fechamento por edge e D1–D3 (volta à 14d). MCP.
2. `../motor/alertas_14d_openrouter_ajustes_rollback.sql` — volta à 14c (o índice parcial fica). MCP.
3. `../motor/alertas_14c_openrouter_alertas_rollback.sql` — tira a peça 20 do detector (`b6a79aac` → `95932fce`) e os
   ramos do motivo. MCP. ⚠️ Os três, aplicados com aviso `openrouter_*` aberto, **postam ⚪ no Discord** no ciclo seguinte.
4. Edges, pela ordem inversa de publicação: `ob-li-engage` `index.v21.rollback.ts` e `ob-cx-ai` `ob-cx-ai.v18.rollback.ts`
   (CLI da Karime: > 120 KB); `ob-eng-scan-posts` `.v20`/`.v19.rollback.ts`, `ob-profile-insights` `.v23.rollback.ts`,
   `gen-li-copy` `.v48`/`.v47.rollback.ts`, `gen-email-copy` `.v25`/`.v24.rollback.ts` (MCP). Conferir publicado = arquivo
   pelo md5.
5. `../motor/alertas_14b_openrouter_freio_rollback.sql` — freio de volta a por edge+modelo, sem prova única. MCP.
6. `../motor/alertas_14_openrouter_rollback.sql` — **usa DROP** (SQL Editor, não pelo MCP; não ensaiado): para o cron
   150 e apaga `ob_ia_chamadas`, `ob_ia_saldo`, `ob_ia_freio_sonda` e as funções. Só depois das edges (passo 4), senão
   elas chamam RPCs que sumiram (seguem enviando, mas sem registro e sem freio).

### Desempenho e o "aquecer depois do patch"

**Não adianta aquecer o detector depois de um patch.** A 1ª execução lenta que se viu na B1 é **cache frio**
(blocos lidos do disco) e acontece em quase toda rodada, com o corpo novo ou o antigo (10,1 s com o `95932fce`). O teto é
o `statement_timeout` de **30 s** de `ob_alert_reconcile_engine_v2`; o reconcile já tem média de 10 s e máximo de 28,1 s
(anterior à 13.0). A peça 20 soma ~5–7 ms sem falha pendente e até ~1,2–1,3 s no frio com falha pendente
(`ob_openrouter_esperando()` lê `email_outbox` sem índice; o índice parcial `email_outbox (status) where
status='awaiting_copy'` é decisão da Karime).

**Medir de verdade depois de um patch** (review C, M2). `ob_alert_fonte_rodada` não guarda duração, e o
`cron.job_run_details` do jobid 38 mede só o enfileiramento do `net.http_post` (milissegundos): nenhum dos dois mostra a
lentidão. A duração está em dois lugares:

```sql
-- 1) o reconcile da fonte engine (onde mora o detector), acumulado desde o último reset do pg_stat_statements
select calls, round(mean_exec_time) media_ms, round(max_exec_time) max_ms, round(stddev_exec_time) desvio_ms,
       round(shared_blks_read::numeric / nullif(calls, 0)) blocos_disco_por_chamada
  from pg_stat_statements
 where query ilike '%ob_alert_reconcile_engine_v2%' and query not ilike '%pg_stat_statements%';
-- 21/12/2026 22:05 UTC: 4.386 chamadas, média 10.041 ms, máximo 28.131 ms, desvio 4.498 ms, ~15,6 mil blocos do disco
-- por chamada. É acumulado: para ver o efeito de um patch, anotar calls/média antes e comparar depois de algumas rodadas.
```

```sql
-- 2) cada rodada da edge ob-engine-alert — SQL do Logs Explorer / query_logs do MCP (ClickHouse, não Postgres;
--    fonte function_edge_logs; janela ≤ 24 h).
--    O tempo é da edge inteira: fonte engine + fonte email, em sequência.
select timestamp, log_attributes['response.status_code'] as status, log_attributes['execution_time_ms'] as ms
  from logs where source = 'function_edge_logs' and event_message like '%ob-engine-alert%'
 order by timestamp desc limit 8
-- 21/12 de 20:15 a 22:00 UTC: 200 em todas, 5,1 a 19,9 s por rodada.
```

Um `statement_timeout` (30 s) aparece como **erro da edge** (status 500 nesta consulta e `canceling statement due to
statement timeout` no `postgres_logs`), não como erro do cron. Se o máximo do reconcile passar de ~25 s ou surgir 500,
tratar o custo do detector inteiro.

**Rodar suíte/mutantes destas funções:** fora do minuto 34 (sonda) e de :00/:15/:30/:45 até +3 min (as suítes
seguram `ob_ia_saldo`). Suíte vigente: `../motor/alertas_14e_openrouter_edges.test.sql` (configuração e motivo) e
`alertas_14d_openrouter_ajustes.test.sql` (saldo e sonda; histórica nas asserções da D1).

## Peças / fontes (repo `v2/implementacoes/`)
- `fase2/ob_engine_alerts.sql` — tabelas `ob_alert_state`/`ob_alert_log` + histórico das condições. ⚠️ **o detector ali é o de 9 condições, de 29/07: NÃO reaplique** (apagaria 9 condições vivas). O detector vivo é o do `motor/ob_engine_alerts_campanha_parada.sql` (18 condições, a partir da 8.0).
- **Tarefa 13.0 (OpenRouter, 21/12/2026):** `motor/alertas_14_openrouter_registro.sql`, `…_saldo.sql`, `…_saldo_cron.sql`,
  `alertas_14b_openrouter_freio.sql`, `alertas_14c_openrouter_alertas.sql` (peça 20), `alertas_14d_openrouter_ajustes.sql`,
  `alertas_14e_openrouter_edges.sql`, cada um com `_rollback.sql`; suítes `.test.sql` (vigente: 14e; 14c e 14d históricas),
  mutantes `.mutantes.py`, reprodução de 21/10 e 23/11 em `alertas_14c_openrouter_alertas.reproducao.sql`; edge
  `fase2/edge-functions/ob-ia-saldo/index.ts`; harness `fase2/edge-functions/openrouter-falhas*.harness.mjs`. Ficha:
  `motor/tasks/prd-alertas-acionaveis/13_task.md`.
- `motor/ob_engine_alerts_campanha_parada.sql` — **detector vivo**, espelho do `prosrc`: desde 21/12/2026 18:20 UTC
  **`b6a79aac…`, 18 peças** (a 20, OpenRouter, entrou antes da 19). Histórico: **(17 condições)** md5 **`85efb7fe…`** desde 06/11/2026 21:08 UTC, tarefa 6.0, sem os ramos 6 e 9; `4274e8ef…` das 20:19, ajustes do review da 5.0; `640a430e…` das 19:17; antes `e3d4dba6…`). `motor/alertas_06_sonda_respostas.sql` (migração da 6.0), `alertas_06_rollback.sql`, `alertas_06_sonda_respostas.test.sql` (44 asserções), `.mutantes.py` (12) e `.ensaio.sql`; `alertas_05c_limite_janela_mais_1h.sql` (K1) e `alertas_05c_rollback.sql`. `motor/alertas_05_calendario_campanha_parada.sql` (migração da 5.0: calendário, ramos 5/8/14, motivo) , `alertas_05b_review_ajustes.sql` (ajustes do review), `alertas_05_rollback.sql` e `…test.sql` (65 asserções desde 06/11, a régua dos ramos 5, 8 e 14). A suíte antiga `motor/ob_engine_alerts_campanha_parada.test.sql` (14 asserções do ramo 14 de setembro) testa a regra anterior e falha por construção desde a 5.0.
- `engajamento/032_ob_engine_alerts_li_engage.sql` — o **patch âncora-aborta** que levou de 14 a 18 condições (`b1671827…` → `b8a9f22c…`). `…032_….test.sql` — 45 asserções. ⚠️ **superado pela `033` nas condições 15 e 18**; não reaplique sozinho.
- `engajamento/033_ob_engine_alerts_li_engage_v2_review.sql` — a correção do review (`b8a9f22c…` → `684c0890…`): recorta 1-14 e 16-17 do corpo vivo e reescreve só a 15 e a 18. `…033_….test.sql` — **50 asserções**, com a regressão do C1 (matrícula recém-chegada ao passo não abre), do M1 (uma recusa abre) e do M2 (taxa por ação).
- `fase2/ob_alert_reconcile_unified.sql` — o reconcile genérico por `source` (motor + warm-up). Segue no ar e é o que
  a v17 e o `warmup-alert` (cron 37, desagendado em 06/11) usavam.
- `motor/alertas_02_reconcile_v2.sql` — **reconcile v2** (tarefa 2.0): `ob_alert_reconcile_v2`/`_aplicar`, os
  wrappers `ob_alert_reconcile_engine_v2`/`ob_alert_reconcile_email`, `ob_alert_motivo`, `ob_campaign_status_visto`,
  `ob_alert_fonte_rodada`, `ob_alert_oneshot_claim`/`_unclaim`, `ob_alert_digest`. Suíte `alertas_02_reconcile_v2.test.sql`
  (127 asserções) e mutantes `alertas_02_reconcile_v2.mutantes.sql`/`.py`.
- `motor/alertas_03_fonte_email_bounce.sql` — **fonte `email`** (tarefa 3.0): `ob_email_health_alerts`,
  `ob_email_envios_bounces`, `ob_email_bounce_limites`, `ob_alert_nivel_banda`, `ob_alert_num_texto`, o ramo de bounce
  de `ob_alert_motivo`, a fonte no reconcile v2 e o desligamento do vigia e das travas. Suíte
  `alertas_03_fonte_email_bounce.test.sql` (69 asserções, modo pré/pós) e mutantes `.mutantes.sql`/`.py` (34, em 3 lotes).
  Trecho 3 (review): `ob_bounce_guard_since` só para `service_role`, texto de borda da conta e `ob_alert_marcar_postado`.
- `motor/edge-functions/ob-engine-alert/index.ts` — edge **v19** publicada (espelho byte a byte; v19 = marcação de
  `posted_at`, review M2 da 3.0); `index.v18.ts` e `index.v17.ts` — as anteriores exatas, para o rollback;
  `index.unit.test.mjs` — harness Node da v19 (58); `index.mutantes.mjs` — 26 mutantes.
- `fase2/ob-engine-alert.index.ts` — a **v17** (igual a `index.v17.ts`, em CRLF no checkout): transições + modo de evento
  (`{"mode":"event"}`) + varredura de retentativa. `engajamento/ob-engine-alert.unit.test.mjs` segue testando ela.
- `fase2/warmup-send.index.ts` — v3 (carimba `sent_at` nas falhas).
- `engajamento/012_ob_eng_alerts.sql` — as 3 condições `eng_*`, `posted_at`, a whitelist e claim/unclaim.
- `engajamento/012_ob_eng_alerts.test.sql` — 60 asserções (banco) · `engajamento/ob-engine-alert.unit.test.mjs` — 32 (edge, webhook mockado).
- Reusa views existentes: `ob_sender_health`, `ob_campaign_health` (Fase 1 de métricas) e `ob_eng_health` (engajamento).
- `motor/alertas_07_reproducao_30d.sql` — reprodução de 30 dias da fonte `email` com a função publicada (tarefa 7.0);
  `motor/alertas_07_medicao.sql` — as consultas M1–M5 da observação de 2 semanas; `motor/tasks/prd-alertas-acionaveis/qa_report.md`
  — o fechamento (reprodução por família, objetivos, placar das suítes 1.0–6.0, conferência de crons e md5).
- `motor/alertas_08_email_events_parado.sql` — a vigia do alimentador do `email_events` (tarefa 8.0, K3):
  `ob_email_events_parado_limites`, `ob_email_events_parado` e os patches da fonte `email` e do motivo.
  `alertas_08_email_events_parado.test.sql` (38 asserções, regra da 8.0: cai por construção desde a 8.0b), `.mutantes.py` (14 de comportamento + 3 de guarda),
  `.reproducao.sql` (60 dias com as funções publicadas) e `alertas_08_rollback.sql`.
- `motor/alertas_08b_evento_sem_par.sql` — a regra "evento sem par" (tarefa 8.0b, K8.1): limites novos, a chave e o
  motivo. `alertas_08b_evento_sem_par.test.sql` (36 asserções), `.mutantes.py` (14 + 3 de guarda), `.reproducao.sql`
  (03/06 até agora, conferida com a função) e `alertas_08b_rollback.sql` (repetível; volta à regra da 8.0).
- `motor/alertas_10_resend_webhook_parado.sql` — a vigia do nosso `resend-webhook` (tarefa 10.0): limites, a chave e os
  patches da fonte `email` e do motivo; `alertas_10b_motivo_so_sem_registro.sql` — a correção do 🟢 do lado (B).
  `alertas_10_resend_webhook_parado.test.sql` (45 asserções), `.mutantes.py` (24 de comportamento + 3 de guarda; a
  correção 10b com mais 1 + 2), `.reproducao.sql` (03/06 até agora, em pedaços de 1 mês, conferida com a função) e
  `alertas_10_rollback.sql` (repetível; parte da 10b).
- `motor/alertas_11_lado_c_fechamento.sql` — o lado (C) e o fechamento "N de M" (tarefa 11.0): patches da chave e do
  motivo. `alertas_11_lado_c_fechamento.test.sql` (37 asserções), `.mutantes.py` (21 de comportamento + 3 de guarda, com o
  teste do rollback), `.reproducao.sql` (por lado, com o motivo vivo e now() = o fechamento) e `alertas_11_rollback.sql`.
  Edge: `fase2/resend-webhook.index.ts` (v30, os logs da K10.1; v31 em 12/11 19:03, a espera da corrida do envio,
  K11.1; v32 às 19:21, a supressão de quem reclamou, OB4; **v33** às 19:56:03, o descadastro, K12.2 (a) — tarefa 12.0,
  md5 `9e357af6…`); rollback `fase2/resend-webhook.v32.rollback.ts` e `fase2/resend-webhook.v30.rollback.ts`; harness
  local `fase2/resend-webhook.harness.ts` (importa o trecho e o arquivo inteiro do espelho; desde o review, uma seção
  ponta a ponta contra a v30), os mutantes `fase2/resend-webhook.mutantes.py`, a conferência
  `fase2/resend-webhook.confere_publicado.py` e a saída `fase2/resend-webhook.harness.saida.txt` (`deno check
  --no-config` dos dois, o harness 59/59 e 23 de 23 mutantes do harness mortos).
