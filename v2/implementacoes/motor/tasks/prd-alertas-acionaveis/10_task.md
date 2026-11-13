# Tarefa 10.0: Aviso "o nosso resend-webhook parou" (o cano próprio da fonte `email`)

**Status:** no ar — observação pendente. Publicada em 11/11/2026 16:31:13 UTC (`alertas_10_resend_webhook_parado`) e
corrigida às 16:51:26 UTC (`alertas_10b_motivo_so_sem_registro`, só o 🟢 do lado dos envios); rodadas do cron 38 de 16:45
a 18:15 sem transição na fonte `email`. A observação acompanha a da 7.0/8.0 (até 20/11). Tarefa aprovada pela Karime em
11/11 ("ok"). **Review** (`10_task_review.md`, 11/11): aprovado com ajustes, sem achado crítico nem alto; ajustes de
documentação aplicados em 11/11 (seção *Ajustes do review*, no fim); decisões K10.1–K10.3 tomadas pela Karime em 12/11 ("ok" às três: K10.1 opção (a); K10.2 e K10.3 na tarefa 11.0).

## Visão geral

A 8.0b avisa quando o cano **externo** (`email_events`, gravado pelo sistema da Karime) para: compara o `outbound_events`
(o nosso `resend-webhook`) com o `email_events` pela chave comum. Se o **nosso** webhook para, não sobra evento nosso sem
par e a 8.0b fica muda — e nada mais avisava. O que depende do nosso cano: o `email_outbox` (status, entregas, aberturas,
cliques, bounces — o relatório de status das campanhas), o `ob_activities`, o `ob_stop_on_bounce` (bounce definitivo
tira a pessoa da cadência) e o `ob_stop_on_complaint`, além da própria 8.0b.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` (contrato do motor, item 13).
- `supabase-postgres-best-practices`.
</skills>

<requirements>
- Chave nova na fonte `email` (`ob_email_health_alerts`), 🟡 `warn` com `notify`, texto em pt-BR para leiga: o que
  parou, desde quando, o que fica cego, o que fazer, quando fecha. Sem endereço, sem nome de lead (LGPD).
- Regra candidata: o espelho da 8.0b (eventos do `email_events` sem o par no `outbound_events`), comparada com uma que
  não dependa do cano externo (e-mails do motor sem evento nosso); combinação aceita.
- Reprodução histórica: aberturas, duração, se pega o 24/07, ruído; custo do pior caso.
- Limites numa função `*_limites()`. Índice novo, gatilho ou mudança em tabela viva: propor, não aplicar.
- Não mexer em campanha, matrícula, remetente, supressão, crons de tick nem nas edges `resend-webhook` e
  `ob-engine-alert`.
</requirements>

## Subtarefas

- [x] 10.1 Levantamento (só leitura): o que o `resend-webhook` grava, a forma do histórico, as falhas do nosso cano.
- [x] 10.2 Regras candidatas medidas e escolhidas.
- [x] 10.3 Funções novas e patches âncora-aborta da fonte `email` e do motivo; suíte, mutantes, reprodução, rollback.
- [x] 10.4 Publicar e conferir (md5, suíte do arquivo, cron 38, cron 127); correção 10b.
- [x] 10.5 Docs: runbook, INDEX, contrato do motor (item 13), `CLAUDE.md`, `tasks.md`.

## O que os dados mostraram (10.1)

**O que o `resend-webhook` grava (v29, igual ao espelho `fase2/resend-webhook.index.ts`).** Para todo `email.*` com
`svix-id`: `ingest_outbound_event` → `outbound_events` (`provider='resend'`, `channel='email'`, `dedupe_key =
'resend:' || svix-id`, `on conflict do nothing`; descarta tags `warmup`/`ops-alert`, e-mail do `warmup_log` e caixas do
warm-up dos dois lados). Em `try/catch`: falha nesse passo não impede o resto. Depois, só para `delivered`, `opened`,
`clicked`, `bounced`, `complained`, `failed` e `delivery_delayed`: `email_outbox` (status sem rebaixar,
`delivered_at`/`opened_at`/`clicked_at`/`bounced_at`, `bounce_type`, `error_message` no `failed`, `provider_message_id`),
`ob_activities` (um registro por evento) e, no bounce definitivo, `ob_stop_on_bounce`; na reclamação,
`ob_stop_on_complaint`. O `email.sent` só vai para o `outbound_events`. O `ob_tick` lê o status do `email_outbox`.

**Atraso típico entre o envio e o 1º evento nosso** (`email_outbox.sent_at` × primeiro `outbound_events` do
`provider_message_id`; 75.833 envios desde junho): p50 1,1–2,0 s por mês; p99 12–153 s; máximo desde agosto **5 min
31 s**; 1 envio sem evento nenhum (uma fixture de teste de 15/09, `example.invalid`); nenhum acima de 30 min desde agosto.
Em julho (13 envios de teste), 2 envios de 23/07 tiveram o 1º evento do `outbound_events` só em 24/07 (13:47 e 19:21).

**Eventos e envios por hora** (12/10 → 08/11): o motor envia de segunda a sexta das 11 h às 02 h UTC (mediana 47–103
envios por hora entre 12 h e 23 h; 0 das 03 h às 10 h; 0 no fim de semana). O nosso cano (8.0): mediana 111–275
eventos/h em dia útil 12–24 h, 3–6 de madrugada, 0–3 no fim de semana; desde 10/08 todo intervalo de 24 h teve ≥ 4
eventos.

**Quando o nosso cano falhou** (eventos do `email_events` sem o par no `outbound_events`, ou com o par mais de 30 min
depois, de 03/06 a 11/11, fora o que o ingest descarta de propósito):

| Dia | Eventos | O que foi |
|---|---|---|
| **sex 24/07** | 3 atrasados ao mesmo tempo (até **8 h 27 min**: `email.sent` de 13:16 → 21:43; `opened` 14:13 → 21:40; `opened` 16:19 → 18:01) | o caso que a regra tinha de pegar. ⚠️ Em 24/07 o `outbound_events` ainda vinha do **worker do n8n** — o `resend-webhook` só assumiu o feed em 27/07 —, e o `ob_activities`, que já vinha do `resend-webhook`, chegou na hora. É o mesmo cano (a mesma tabela e os mesmos leitores) que a chave vigia hoje |
| sex 14/08 | 4 que nunca chegaram (09:42 `delivery_delayed` de um e-mail de campanha, 11:16 `received`, 11:18–11:20 `sent`/`delivered` de um encaminhamento) | perda real e pequena do nosso cano |
| seg 21/09 | 1 que nunca chegou (`email.sent` de campanha) | isolado |

Os outros eventos sem par do `email_events` (~78 mil de 28/07 a 28/09, 1 em 26/10) são do warm-up, que o ingest descarta
de propósito (99,99% pela regra "caixa do warm-up dos dois lados"). Desde que o warm-up parou (29/09), **0** sem par.

## As regras medidas (10.2)

- **(A) o espelho da 8.0b:** ≥ N eventos que o `email_events` recebeu em `[t − 24 h, t − 30 min)` sem o par no
  `outbound_events` gravado antes de t, fora o que o ingest descarta e tipos fora de `email.*`.
- **(B) sem o cano externo:** ≥ N e-mails do motor (`email_outbox.sent_at`) na mesma janela sem nenhum evento nosso
  (`outbound_events` pelo `provider_message_id`).
- **A ou B** (retenção enquanto qualquer uma tiver ≥ 1).

| Regra (N = 3, 30 min, 24 h) | Aberturas de 03/06 a 11/11 | Pega 24/07? | Pega os dois canos mortos? |
|---|---|---|---|
| A | 24/07 17:00, 14/08 12:00 | sim | não |
| B | nenhuma (máx. 2 ao mesmo tempo, em 23/07, era do n8n) | não (os envios de 24/07 tiveram evento em segundos) | sim, quando o motor envia |
| **A ou B (publicada)** | **24/07 17:00, 14/08 12:00** | **sim** | **sim** |

**N:** 3 é o máximo que pega o 24/07 (3 eventos ao mesmo tempo, de 16:49 a 18:01); com N = 4 só abriria o 14/08; com
N = 2, A abriria o 24/07 às 15:00 e B o 23/07 às 23:45 (artefato da época do n8n).

**Tempo até avisar** (simulação de 1.416 instantes de morte do nosso cano, de hora em hora, 10/09 → 08/11, o cano externo
seguindo como foi; 1º ponto de 15 min em que a regra abriria):

| Regra | médio | máximo | dia útil (médio / máx.) | fim de semana (médio / máx.) |
|---|---|---|---|---|
| A | 2,4 h | 23,8 h | 1,4 / 16,3 h | 4,8 / 23,8 h |
| B | 12,9 h | 62,8 h | 3,9 / 17,8 h | 33,2 / 62,8 h |
| **A ou B** | **2,4 h** | **23,8 h** | **1,3 / 9,8 h** | **4,8 / 23,8 h** |

Arquivo: `motor/alertas_10_resend_webhook_parado.simulacao.sql` (md5 `34510f357a322d366fd3b0edff2ebc59`, 4.840 bytes;
review MI3). A 1ª medição (11/11 ~14:40) foi um bloco avulso; o arquivo é o mesmo SQL e, rodado de novo dele nos ajustes do
review, deu exatamente a tabela acima (`[ARQUIVO 10.0 simulacao … md5=34510f35…]`). Aproximação registrada no cabeçalho
(não confere a janela de 24 h entre os 3 eventos). Com os dois canos mortos, só B vale (dia útil 3,9 h em média, até
62,8 h num fim de semana). **Decisão:** A ou B — pega o 24/07, o ruído da
reprodução é o 14/08 (perda real), e cobre o caso que nenhuma outra chave cobre. Não mudou nada do que a Karime já vê no
Discord além de uma chave 🟡 nova que abriu 2 vezes em 5 meses; por isso segui sem parar.

## O que foi feito (10.3–10.4)

**Migração `alertas_10_resend_webhook_parado`** (`20261111163113`, aplicada às 16:31:13 UTC). `statements[1]` md5
**`2b4cebd708fe62f4ff2f431e428e10d4`** (26.006 bytes) = `motor/alertas_10_resend_webhook_parado.sql` (LF). Guarda: aborta
se a fonte `email`, o motivo, a 8.0b, o detector ou o `ob_tick` não estiverem no md5 de partida, se as funções novas
existirem ou se já houver estado da chave. Conferência no fim: os 4 corpos novos, 14 peças intocadas e os grants.

**Migração `alertas_10b_motivo_so_sem_registro`** (`20261111165126`, 16:51:26 UTC). `statements[1]` md5
**`097b56b689bdd1f3d627a287c04dca1f`** (6.147 bytes) = arquivo. Ver *Desvios* 2.

| Função | Antes | Depois | O quê |
|---|---|---|---|
| `ob_resend_webhook_parado_limites()` | — | **`38601f1995b029eeb5d84528db7c0025`** | nova, `immutable`, `search_path=''`: 3 eventos, 30 min, 24 h |
| `ob_resend_webhook_parado(timestamptz, boolean)` | — | **`d0bd532bf9002de39d300686eee377da`** | nova, `stable`, invoker, `search_path=public`: a chave. (A) pelo `idx_email_events_type_time` (um tipo por vez) e o índice único `outbound_events_dedupe_key_key`; (B) por caixa (`email_senders` × `idx_email_outbox_sender_day`) e os eventos nossos de 25 h pelo `idx_outbound_events_prov` |
| `ob_email_health_alerts(timestamptz, jsonb, jsonb)` | `561c28239bde84ace02390aacea854d9` | **`0ad45f1cb9d9aec5e61c1c594a46f8ca`** | patch âncora-aborta: a chave depois da `email_events_parado`, retenção por `v_abertos ? 'resend_webhook_parado'` |
| `ob_alert_motivo(text, text, timestamptz)` | `2fd40e72c50afa2d8a3a50eb718d4724` | `8b143e3e55a61f0024f447ab941702ae` (10) → **`30d968d5c1ddcc6307d31958f0b164cd`** (10b) | o ramo da chave antes do `else` final |
| `ob_email_events_parado` · `_limites` · `ob_engine_alerts` · `ob_tick` · `ingest_outbound_event` · higiene · reconcile · digest | `252f5a92` · `1df3d105` · `85efb7fe` · `066a986c` · `5db1047a` · … | iguais | conferidos pela migração e pela suíte |

As duas funções novas só têm `EXECUTE` para `service_role`. Nenhum índice novo, nenhum gatilho, nenhuma tabela mexida.
As edges não mudaram (a `ob-engine-alert` posta as transições de qualquer chave da fonte).

**O aviso** (🟡 `warn`, `notify`). Título: "O nosso webhook do Resend parou de registrar os eventos de e-mail". Texto (5
linhas): (1) "N evento(s) do Resend que o sistema externo gravou na tabela email_events nas últimas 24 h não chegaram ao
nosso webhook depois de 30 min (o mais antigo é de DD/MM às HH:MI UTC)." e/ou "N e-mail(s) que o motor enviou nas últimas
24 h estão há mais de 30 min sem nenhum evento do Resend no nosso webhook (o mais antigo saiu em …)" — com ", e o sistema
externo também não gravou evento nenhum deles." quando é o caso; (2) o último evento que o nosso webhook registrou (e "o
problema pode estar no próprio Resend" quando nenhum dos dois canos recebeu); (3) o que fica cego; (4) "O que fazer: no
painel do Resend, em Webhooks, conferir se o endpoint do nosso webhook (resend-webhook) está ativo…"; (5) quando fecha.

**Fechamento.** 🟢 "O nosso webhook voltou a registrar os eventos que faltavam (o primeiro chegou em DD/MM às HH:MI UTC).
O andamento das campanhas se atualiza com os eventos que o Resend reenviar." — com um evento nosso gravado depois da
abertura que seja o par de um evento do `email_events` daquela janela ou o evento de um e-mail que estava **sem** evento
nosso na abertura. ⚪ "Encerrado sem prova de solução: os eventos e os e-mails sem registro saíram da janela de 24 h sem
chegar ao nosso webhook."

## Reprodução (obrigatória)

`motor/alertas_10_resend_webhook_parado.reproducao.sql` (md5 **`89657fbb26c69d6e5a7f726c2aecf724`**, 11.439 bytes):
contagens (A) e (B) em cada ponto de 15 min sobre os candidatos (só quem teve o par/1º evento mais de 30 min depois, ou
nunca), estado simulado, fechamento pelo `ob_alert_motivo` vivo, conferência com a função publicada nos pontos em que
(A, B) muda, no anterior e numa quarta 15:00 por semana. Rodada depois de publicar a 10b, em 6 pedaços de ~1 mês
(`set_config('repro10.periodo', …)` no envelope; cortes sem candidato por perto), 18:22–18:28 UTC (`query_logs`
`%ARQUIVO 10.0 repro-pos%`):

| Pedaço | Pontos | Candidatos A / B | Aberturas | Conferência |
|---|---|---|---|---|
| 03/06–01/07 | 2.689 | 0 / 0 | 0 | 4 pontos, 0 dif. |
| 01/07–01/08 | 2.977 | 3 / 2 | **sex 24/07 17:00 → 21:45** (4,75 h; máx. A = 3, B = 1); 🟢 "o primeiro chegou em 24/07 às 18:01" | 21, 0 |
| 01/08–01/09 | 2.977 | 4 / 0 | **sex 14/08 12:00 → sáb 15/08 11:30** (23,5 h; máx. A = 4); ⚪ | 12, 0 |
| 01/09–01/10 | 2.881 | 1 / 1 | 0 (21/09 e a fixture de 15/09, 1 cada) | 13, 0 |
| 01/10–01/11 | 2.977 | 0 / 0 | 0 | 4, 0 |
| 01/11–11/11 18:15 | 1.034 | 0 / 0 | 0 | 2, 0 |

**2 aberturas em 15.535 pontos; 56 pontos conferidos com a função, 0 diferenças.**

**Antes de publicar** (migração da 10 + reprodução na mesma transação, o período inteiro): o `execute_sql` devolveu
"Request timed out", mas o backend **terminou** e o resultado está no `query_logs` (14:56:27, 15:10, 15:54, 16:06, 16:09,
16:21, 16:24; a simulação levou 70–99 s): as mesmas **2 aberturas** em 15.516–15.522 pontos, e a conferência com a função
em 55 pontos (14:56) e depois 7 + 19 + 13 + 17 por faixa, **0 diferenças**; a mais lenta 1,65 s. Com o motivo da 10
(`8b143e3e`), os dois fechamentos saíram 🟢 — 24/07 "às 17:06" e **14/08 "às 12:32"**, este errado (os 4 eventos nunca
chegaram): um evento novo de um e-mail que já tinha registro. A rodada de julho às 16:34 (já com a 10 no ar) mostrou o
mesmo; corrigido na 10b, e depois dela 14/08 fecha ⚪. (Numa das rodadas, 16:21, "candidatos A=11": eventos dos últimos
minutos ainda sem o par no instante da leitura, depois do último ponto; não mudam nenhum ponto.)

**Custo.** A chave: ~0,7 s na 1ª chamada de cada conexão (compilação do plpgsql e plano; medido no review: 720 ms com
10.621 buffers em cache) e 14–25 ms nas seguintes (11/11 18:30); a fonte `email` inteira 343 ms (68 ms na 2ª chamada); o
motivo 15 ms. O `rpc/ob_alert_reconcile_email` do cron 38: p50 1,9 s e máx. 2,7 s nas 8 rodadas depois de publicar (review
OB2). O teto por RPC é 30 s (`statement_timeout` próprio de `ob_alert_reconcile_email` e `ob_alert_reconcile_engine_v2`,
conferido no `pg_proc`), com o `lock_timeout` de 8 s do `authenticator` (conferido no `pg_roles`) valendo.
Pior caso medido numa chamada histórica a frio: 1,15 s (02/09 15:00); com o cache frio de meses (05/11 15:00, a 1ª
chamada da sessão), 4,7 s, dos quais ~1,2 s do (B) (1.298 leituras de disco) e ~0,4 s do (A) a quente. Ao vivo as 24 h
estão quentes (a 8.0b lê as mesmas linhas a cada rodada). As 7 rodadas do cron 38 depois de publicar (16:45 → 18:15)
levaram 8,3–21,8 s na edge, todas 200 — a faixa de antes (10–24 s desde a manhã). **Proposta (não aplicada):** se o custo
apertar, `create index concurrently on outbound_events (provider_message_id) where provider = 'resend' and channel =
'email'` (fora de migração, como o `idx_email_events_sent_created_pmid` da 3.0) troca o conjunto de 25 h do (B) por uma
busca por envio; a tabela é gravada pelo nosso webhook o tempo todo, então é decisão da Karime.

## Suíte e mutantes

**Suíte** `motor/alertas_10_resend_webhook_parado.test.sql` (45 asserções; md5 **`0e91907a00608855ff7e2f8378fc01d3`**,
35.526 bytes). Fixtures em março/abril de 2032 no `email_events` (tipo `email.zzt10`), no `outbound_events` e no
`email_outbox` (`zzt10-…@example.invalid`, na matrícula/passo/caixa de uma linha existente). Cobre: limites; (A) abre e
o texto (5 linhas, LGPD), retenção, bordas dos 30 min, do par em `p_agora` e das 24 h (sábado de madrugada); o que não
conta (par atrasado já chegado, tags `warmup`/`ops-alert`, `warmup_log`, caixa do warm-up dos dois lados — e conta com
um lado só —, tipo fora de `email.*`, maiúsculas); (B) abre sozinho com o texto dos dois canos e a hipótese do Resend,
(A)+(B) juntos sem ela, evento antes do `sent_at` vale, evento em `p_agora` não, lemlist e resend/LinkedIn não são nossos,
bordas do (B); fonte `email` e reconcile de ponta a ponta (abre 🟡, retém, fecha 🟢 com a hora certa, estado limpo, uma
linha por chave); motivo ⚪, um evento qualquer não prova, um e-mail que já tinha registro não prova (10b), 🟢 com o de um
e-mail sem registro, o ramo vizinho `email_events_parado` intacto; prova reversa da fonte (`561c2823`) e do motivo
(`2fd40e72`, desfazendo 10 e 10b de uma vez); md5 de 14 corpos; atributos e grants; crons; números só dos limites.

| Rodada | Quando | Placar | Prova (`query_logs`) |
|---|---|---|---|
| antes de publicar a 10 (migração + suíte, mesma transação) | 14:52:19 e 15:06:33 | **44/44** | `[ARQUIVO 10.0 suite-pre mig md5=2b4cebd7… sui md5=a4622337…]` e `… sui md5=514a89c3…] PLACAR alertas_10: 44/44 ok` (a 2ª com a asserção 21 reforçada) |
| antes de publicar a 10b (10b + suíte de 45, M0 do runner) | 16:50:35 | **45/45** | `MUTANTE alertas_10b mig md5=097b56b6… · M0 (sem mutação): PLACAR alertas_10: 45/45 ok` |
| depois de publicar (envelope do arquivo) | 17:05:30 | **45/45** | `[ARQUIVO 10.0 suite10 md5=0e91907a00608855ff7e2f8378fc01d3 bytes=35526] PLACAR alertas_10: 45/45 ok` |

**Mutantes** (`motor/alertas_10_resend_webhook_parado.mutantes.py`, sobre a migração da 10 sem a conferência; 4 lotes de
7 + guardas, 15:21–15:39 UTC, e o M20 de novo às 15:51; `query_logs` `%MUTANTE alertas_10%`, um `raise warning` por mutante). A 38 (md5) cai com qualquer mutante de corpo; "pego"
é cair outra. **24/24 de comportamento mortos, 3/3 de guarda abortam:**

| Mutante | Caíram (além da 38) |
|---|---|
| M1/M2 (A) bordas 30 min / 24 h | 08 / 10 |
| M3/M4 (A) par em `p_agora` vale / par depois vale | 09 / 09, 11, 22–27 |
| M5/M6/M8 (A) sem o filtro de tag / caixas / `warmup_log` | 13, 14 |
| M7 (A) caixa de um lado só basta · M9 tipos fora de `email.*` · M10 sem `lower()` | 14 · 13, 14 · 13, 14 |
| M11/M12 (B) bordas · M13 evento em `p_agora` vale · M14 qualquer provider | 33 / 34 · 20 · 21 |
| M15 sem retenção · M16 só (A) · M17 (A) e (B) juntos | 06, 09, 10, 19–21, 23, 26, 27, 34 · 16–21, 33, 34 · 25 asserções |
| M18 texto dos dois canos invertido · M19 🔴 · M20 números fixos (2ª rodada, 15:48) | 16, 18 · 02, 24, 25 · 42 |
| M21 motivo sem prova · M22 qualquer evento depois · M23 fonte sem retenção · M24 mínimo 4 | 29–31, 37 · 30, 31, 37 · 23, 26, 27, 36 · 19 asserções |
| G1 partida da fonte · G2 âncora do motivo · G3 M15 com conferência | abortam na guarda / no patch / na conferência |

M20 escapou na 1ª rodada (a 42 achava `l.horas_busca, l.minutos_sem_par,` no texto do (B)); a 42 passou a contar as duas
ocorrências e a recusar `, 24, 30,` — morto na 2ª rodada. **10b** (`motor/alertas_10b_motivo_so_sem_registro.mutantes.py`,
16:50:36): M25 (a 10b sem efeito, o lado (B) da 10) cai **31, 45** (+ 37, 38); G4 (partida do motivo) e G5 (âncora)
abortam. (A 1ª rodada, 16:40, deu o mesmo placar mas "caíram nenhuma": o gerador tinha virado o `\n` do `E'…'` da regex
numa quebra de linha de verdade, e `\d` virou `d` — a lista nunca casava.)

**Suítes antigas com md5 da fonte ou do motivo** (só os esperados, comentário "11/11 (tarefa 10.0)"; rodadas do arquivo
depois de publicar a 10b, `query_logs` `%ARQUIVO 10.0 s0%`):

| Suíte | md5 do arquivo (LF) | Placar | Hora |
|---|---|---|---|
| 08b `alertas_08b_evento_sem_par.test.sql` (30 e a prova reversa 29: desfazer a 8.0b dá agora `4276281c…`, a 8.0 + o ramo novo) | `0ce0d40e7f09d930129a58efa59c76c7` | **36/36** | 17:23:26 |
| 09 `alertas_09_endereco_2o_bounce.test.sql` (P03) | `578e236c559be1b01e7ee309fadaea7a` | **23/23** | 17:25:40 |
| 06 `alertas_06_sonda_respostas.test.sql` (39) | `7413dde6457d51c302be04e090775471` | **48/48** | 17:34:38 |
| 04 `alertas_04_higiene_email.test.sql` (P01) | `641af73821723844726edb07cf5aad3c` | **59/59** | 17:51:38 |
| 03 `alertas_03_fonte_email_bounce.test.sql` (P01; 1ª rodada `4bb21195…` 68/69 às 17:55:47, ver *Desvios* 4) | `dc4eda00f757015e1b7f46456e7ea68e` | **69/69** (modo pós) | 18:22:25 |
| 02 `alertas_02_reconcile_v2.test.sql` (P01) | `c0757c00813ba9d8537aebf333e55ce2` | **127/127** | 18:06:53 |

## Rollback

`motor/alertas_10_rollback.sql` (md5 **`3865ea6a6000082dcf2a05a5d3a8d507`**): parte do estado da 10b (guarda nos 4 md5),
troca inversa âncora-aborta na fonte (→ `561c2823`) e no motivo (→ `2fd40e72`), e as duas funções novas **renomeadas**
com sufixo `_rb10_<relógio>` e fechadas (o `apply_migration` recusa `DROP`; o nome livre deixa a 10 reaplicável).
**Testado às 17:07:58 numa transação desfeita, duas vezes** (rollback → reaplica 10 + 10b → rollback): as duas vezes
fonte `561c2823`, motivo `2fd40e72`, renomeadas 2 e depois 4 com `{postgres=X/postgres}`, a fonte rodando, e o motivo da
chave caindo em "A condição deixou de aparecer, sem prova de solução." (o que a rodada seguinte postaria se a chave
estivesse aberta). Prova: `ROLLBACK-TESTE alertas_10 ok` no `query_logs`.

## Publicação e as rodadas seguintes

- 10: `apply_migration` às **16:31:13** UTC; logo depois a chave vazia ao vivo (0 linhas). 10b às **16:51:26**.
- **Cron 38** de 16:45 a 18:15 (7 rodadas): `succeeded`, edge **200** (8,3–21,8 s), `ob_alert_fonte_rodada` `email` com 0
  abertos e 0 transições; `resend_webhook_parado` não abriu. As únicas linhas novas do `ob_alert_log` são da fonte
  `engine` (`campaign_stale` da Talent Pool US offer, abriu 17:00 e fechou 🟢 17:15), sem relação com esta tarefa.
- **Cron 127** de 16:40 a 18:20: todas `succeeded` (`1 row`).

## Desvios

1. **A 10 entrou às 16:31:13, dentro do ":30 ± 2".** A rodada das 16:30 já tinha terminado (edge 200 às 16:30:23, 23,6 s);
   não houve sobreposição. A 10b entrou às 16:51:26 (fora das faixas).
2. **Correção depois de publicar (10b).** A reprodução de julho, rodada já com a 10 no ar, mostrou o 🟢 de 24/07 citando um
   evento novo de um e-mail que já tinha registro (17:06). O lado (B) do motivo passou a aceitar só e-mail **sem** evento
   nosso na abertura; asserção 45 nova e M25. A chave e a fonte não mudaram.
3. **A reprodução não coube numa chamada.** A leitura dos 5 meses do `outbound_events` leva ~25 s a frio e o
   `execute_sql` devolve "Request timed out" aos ~60 s (o backend seguiu e terminou: o resultado está no `query_logs`);
   a versão final ficou em 6 pedaços de ~1 mês pelo `repro10.periodo` (o arquivo é o mesmo, o período vem do envelope). O rótulo da faixa da conferência saiu "01/01/00 a 01/01/00" (formato `YY` de 2000 e 2100): cosmético,
   o arquivo ficou como rodou.
4. **A C02 da suíte 03 caiu na 1ª rodada (68/69)**: as fixtures dela gravam bounces só no `email_events`, sem o par do
   nosso cano — a chave nova acusa isso, de propósito. A C02 passou a ignorar `resend_webhook_parado` (como já ignorava
   `email_higiene_parada`); 69/69 de novo do arquivo.
5. **(B) não exclui o warm-up.** Os e-mails do motor levam remetente com nome ("Fulano <…>"), e o ingest só descarta pelo
   par de caixas com o endereço puro; nenhum envio do motor ficou sem evento por isso desde junho. Se um dia o motor
   mandar com a tag `warmup`/`ops-alert`, (B) acusaria.

## Pendências e decisões abertas

- **Observação real** até 20/11, com a da 7.0/8.0. Se abrir: ler o texto (qual lado, se o externo também não recebeu),
  conferir o painel do Resend e os registros da edge `resend-webhook` (runbook, *O nosso webhook do Resend parou*).
- **Para a Karime (opcional):** o índice proposto em *Custo* só se o tempo da fonte `email` apertar (o review recomenda
  não aplicar agora).
- **Sem vigia:** o `resend-webhook` gravar o `outbound_events` mas falhar no `email_outbox`/`ob_activities`/`ob_stop_*`
  (o resto não confere `error` do supabase-js e a resposta é 200) não abre esta chave — o par existe. K10.2, aprovada em 12/11 (tarefa 11.0).
- **K10.1 — o `resend-webhook` conferir o `error` dos `rpc`/`update` (review ME1, ME3).** Hoje um erro do banco some em
  silêncio e a edge responde 200 (o Resend não reenvia). Opções: (a) só registrar com `console.error` — barato, e esta
  chave e o (C) leem o efeito; (b) responder 500 para o Resend reenviar — repete o `ob_activities`, que não tem dedupe;
  (c) deixar como está. **Recomendação do review: (a).** Mexe na edge. **Decidida em 12/11: (a)**, na tarefa 11.0.
- **K10.2 — lado (C): evento nosso sem reflexo no `email_outbox` (review ME3).** "Evento nosso de `delivered`/`bounced`/
  `complained` há mais de 30 min sem o reflexo no `email_outbox`" cobre o caso "grava o `outbound_events` e falha no
  resto", em que o bounce definitivo não para a cadência e esta chave fica calada. Leitura no banco, ruído zero medido
  em 30 dias (0 de 23.052 `delivered` sem `delivered_at`; 0 de 697 `bounced` sem `bounced_at`). **Recomendação do
  review: tarefa nova, junto da observação.** **Aprovada em 12/11**: tarefa 11.0.
- **K10.3 — o 🟢 só com todos de volta, ou "N de M chegaram" (review ME2).** Hoje o 🟢 sai com o primeiro dos eventos que
  faltavam. É mudança de corpo do motivo; **recomendação do review: junto da K10.2.** **Aprovada em 12/11**: tarefa 11.0, que escolhe a forma.
- **Texto do aviso e do 🟢 (review ME1, ME3): muda na próxima alteração do corpo**, não agora. A linha 4 do aviso
  ("Quando ele voltar, o Resend tenta reenviar sozinho…") e o 🟢 ("…com os eventos que o Resend reenviar") só valem
  quando a edge responde erro; com 200 sem gravar, nada volta sozinho. A linha 3 ("o motor não fica sabendo…") vai para
  o condicional ("pode deixar de saber…"). Até lá, o runbook separa os dois casos.

## Critérios de sucesso

- 24/07 abre: ✅ às 17:00 UTC (fecha 🟢 às 21:45, primeiro evento que faltava às 18:01). Ali o `outbound_events` ainda
  vinha do worker do n8n: prova a lógica de tabela, não o modo de falha do `resend-webhook` atual (review OB5).
- Ruído: ✅ 1 outra abertura em 5 meses (14/08, perda real de 4 eventos); 0 desde que o warm-up parou.
- Os dois canos mortos ao mesmo tempo também avisam: ✅ lado (B) (asserções 16–17, simulação).
- Detector do motor, `ob_tick`, a 8.0b, crons, campanhas, matrículas, remetentes, supressões e edges intocados: ✅ md5
  (conferência da migração, asserção 38), `cron.job` e nenhuma republicação.
- Rodadas reais depois de publicar sem abrir: ✅ 16:45 → 18:15.

## Arquivos relevantes

- novos: `motor/alertas_10_resend_webhook_parado.sql`, `.test.sql`, `.mutantes.py`, `.reproducao.sql`, `.simulacao.sql`,
  `motor/alertas_10b_motivo_so_sem_registro.sql`, `.mutantes.py`, `motor/alertas_10_rollback.sql`
- suítes com md5 atualizado: `motor/alertas_02_reconcile_v2.test.sql`, `alertas_03_fonte_email_bounce.test.sql`,
  `alertas_04_higiene_email.test.sql`, `alertas_06_sonda_respostas.test.sql`, `alertas_08b_evento_sem_par.test.sql`,
  `alertas_09_endereco_2o_bounce.test.sql`
- docs: `fase2/ALERTAS-MOTOR-RUNBOOK.md`, `INDEX.md`,
  `plugins/outbound-campaigns/skills/motor-outbound-base/references/contrato-motor.md` (item 13), `CLAUDE.md` (raiz),
  `tasks.md`
- review: `10_task_review.md`

## Ajustes do review (11/11/2026; só documentação e o arquivo da simulação — nada no banco)

- **ME1** — runbook: *O que fazer* separa "a edge responde erro (401/500/timeout) → o Resend reenvia sozinho" de "a edge
  responde 200 sem gravar → o erro do `rpc` do ingest é descartado, não há reenvio; reenviar pelo painel do Resend". O
  texto do aviso e o 🟢 em `ob_alert_motivo` **não mudam agora** (ver *Pendências*).
- **ME2** — runbook: o ⚪ desta chave = perda permanente (bounces definitivos e reclamações daquela janela não pararam a
  cadência); consulta por tipo, sem endereço, com a ação "reenviar bounce e reclamação pelo painel"; o 🟢 sai com **um**
  dos eventos que faltavam, não com todos; com a retenção em 1, a chave pode ficar aberta até 24 h depois do conserto.
- **ME3** — runbook e esta ficha: as consequências que só valem com a edge inteira parada passaram para o condicional
  (com só o ingest falhando, o `email_outbox` segue); o lado (C) registrado como proposta K10.2 (não implementar).
- **MI1** — runbook: parágrafo "os dois vigias juntos" (formato do `dedupe_key` mudando = as duas chaves abertas com
  diagnósticos opostos; com o externo parado, só o (B) cobre o nosso cano, cego até ~62 h no fim de semana; a 8.0b
  fechando ⚪ com esta aberta não quer dizer que o externo voltou).
- **MI2** — rollback às 17:07:58 (runbook); custo da chave ~0,7 s na 1ª chamada de cada conexão e 14–25 ms nas seguintes;
  teto dos RPCs do cron 38 de 30 s com `lock_timeout` de 8 s; a ressalva do n8n no 24/07 no `CLAUDE.md`, runbook, INDEX,
  contrato e aqui.
- **MI3** — a simulação dos 1.416 instantes salva em `motor/alertas_10_resend_webhook_parado.simulacao.sql` e rodada de
  novo do arquivo (mesmos números).
- **OB1 (registro)** — a publicação da 10 às 16:31:13, dentro do ":30 ± 2", foi desvio de protocolo **sem efeito**: a
  edge da rodada das 16:30 terminou às 16:30:23.90 e a migração entrou 49 s depois, sem chamada em voo; a rodada das
  16:45 foi normal (review OB1).
- **OB7 (registro, fora do escopo)** — no `resend-webhook`, o teste `Array.isArray(tags) && tags.some(t => t?.value ===
  "warmup")` nunca é verdadeiro (o Resend manda `tags` como objeto: 3.261/3.261); quem isola o warm-up é o `ilike` do
  ingest e o `warmup_log`. A paridade do (A) não é afetada. Nada a fazer nesta tarefa.
