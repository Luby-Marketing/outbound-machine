# QA — fechamento de `prd-alertas-acionaveis` (tarefa 7.0)

> Motor `ob_*`, Supabase `nearsmart` (`pbvjsixlqnuzcnqahbxu`). Conferido contra o banco em **06/11/2026, 22:13–23:40 UTC**.
> **Situação: no ar — observação de 2 semanas pendente** (**09/11 a 20/11/2026**, duas semanas úteis; o fim de semana 07–08/11 é a observação da 5.0; a última publicação foi a
> 06b, às 21:57 UTC).
> A 7.0 **não mudou nada em produção**: nenhuma migração, nenhuma edge, nenhum cron. Mudaram só arquivos do repo (suítes,
> runbook, INDEX, contrato do motor, `CLAUDE.md`) e entraram dois arquivos de leitura (reprodução e medição).
> Nenhum e-mail ou nome de lead aparece aqui: só chaves com id de campanha, nomes de campanha, contagens e domínios da Luby.

## 1. Conferência final (7.4)

### md5 dos corpos vivos (`md5(prosrc)`, 22:13 UTC)

| Função | md5 | Situação |
|---|---|---|
| `ob_engine_alerts()` | `85efb7fe788471b59bcbeeb408e77154` | 17 ramos (6.0); espelho `motor/ob_engine_alerts_campanha_parada.sql` |
| `ob_alert_motivo(text,text,timestamptz)` | `d7e585e96624d038f5efa6e23bf0b688` | 06b |
| `ob_email_health_alerts(timestamptz,jsonb,jsonb)` | `83fc5bdffe3994e22f2315292b1a38b4` | 6.0 |
| `ob_email_respostas_mudas(timestamptz,boolean)` | `7a8132360b23f8e0cebaf62869083cb1` | 06b |
| `ob_email_respostas_limites()` | `449fc410b7815087a04f43027cb4fa55` | 06b (24 h × 400 envios) |
| `ob_motor_limite_sem_envio(numeric)` | `ee20aee4096e228bed32bdcdedfa7829` | 05c (K1: uma janela + 1 h) |
| `ob_tick(boolean,integer,boolean,text[])` | `066a986c4aecb2dc61daae7a534b951c` | **intocado** |
| `ob_alert_reconcile_v2(text)` · `_aplicar` · `_engine_v2()` · `_email()` | `10357d91…` · `f6338b6f…` · `112b2518…` · `7730e9fe…` | 2.0/3.0 |
| `ob_alert_digest(integer)` · `ob_alert_oneshot_claim` · `_unclaim` · `ob_alert_desfazer` · `ob_alert_marcar_postado` | `d4773d05…` · `f86af2ae…` · `9047a52d…` · `f40e0689…` · `10c5bda6…` | 2.0/3.0 |
| `ob_bounce_categoria` · `ob_email_bounces` | `0b00db0a…` · `5ad0a0cb…` | 1.0 (01b) |
| `ob_email_higiene_tick` · `_vigia` · `_carga` (2 e 3 args) · `_eventos_v2` · `ob_desfazer_supressao_dominio` | `b556affc…` · `c0c5cbec…` · `a8bffb70…`/`e0106b0a…` · `8da6fbf1…` · `3a75f470…` | 4.0 |
| `ob_motor_horas_envio` · `_dias_envio` · `_pendentes_por_tipo` · `_envio_parado_voltou` · `_horas_janela` · `_dias_cron` | `b5af48aa…` · `59bf13b4…` · `c93e3894…` · `be9c9c7a…` · `ccacf008…` · `51b56a88…` | 5.0/05b |
| rollback e aposentadas: `ob_alert_reconcile`, `ob_engine_alert_reconcile`, `ob_eng_lifecycle_claim/_unclaim`, `warmup_health_alerts` | `7f288798…`, `d6d6b515…`, `d66a2d7f…`/`6902ea49…`, `fda57e4e…` | intactas, sem uso |

### Migrações do pacote e espelhos

20 migrações de `20261105220058` (`ob_engine_alert_reconcile_statement_timeout`) a `20261106215732` (`alertas_06b_sonda_cano_proprio`),
nenhuma depois. O `statements[1]` foi **achado byte a byte** num espelho em **18 de 20** (script que procura, em cada
início de linha dos `.sql`, um trecho do tamanho do statement com o mesmo md5, em LF). As duas que faltam: a v1 da 1.0
(abaixo) e a de 05/11 (`5f304c9f…`, 1.115 caracteres), cujo espelho `fase2/ob_engine_alert_reconcile_statement_timeout.sql`
tem o mesmo SQL com outro cabeçalho (review MI4).

| Migração | `statements[1]` | Espelho |
|---|---|---|
| `alertas_01b` … `alertas_02d` | `1fe28121`, `e21f34fa`, `9b631397`, `ecddb85a`, `e905a885` | `alertas_01_bounce_categoria.sql@220`, `alertas_02_reconcile_v2.sql@95/801/822/859` |
| `alertas_03` / `03b` / `03c` | `0577184e`, `71bafa3a`, `ebbac275` | `alertas_03_fonte_email_bounce.sql@72/453/645` |
| `alertas_04` … `04e` | `b00abba0`, `1ddfe2c4`, `8c5c2f6f`, `cda4223c`, `8d29c82e` | `alertas_04_higiene_email.sql@89/794/1506/1581/1782` |
| `alertas_05` / `05b` / `05c` / `06` / `06b` | `55f153af`, `5069f2d9`, `e984bce6`, `4bd3d51e`, `bcfe90d8` | o arquivo inteiro de cada uma (md5 do arquivo = do statement) |

A v1 da 1.0 (`20261106031804`, `7a2b4f90…`) não está em arquivo: foi substituída pela 01b, como o cabeçalho do espelho
registra. **Edge `ob-engine-alert`:** versão de plataforma **22** (= v19), `updated_at` 06/11 12:13:35 UTC — a mesma
publicação conferida na 3.0 contra o espelho `motor/edge-functions/ob-engine-alert/index.ts` (`21c49e7b…`); nenhuma
republicação depois. A conferência byte a byte da edge exige `supabase functions download` (CLI, gesto da Karime).

### Agendamentos (RF-31)

| jobid | nome | agenda | ativo | md5 do comando | situação |
|---|---|---|---|---|---|
| 33 | `ob_tick_linkedin` | `1-59/2 * * * 1-5` | ✅ | `c2986702…` | não tocado |
| 34 | `ob_tick_email` | `*/2 * * * 1-5` | ✅ | `93716bf6…` | não tocado |
| 36 | `warmup_tick` | `1,11,21,31,41,51 11-23 * * 1-5` | ✅ | `548dcf55…` | não tocado (decisão pendente) |
| 38 | `ob_engine_alert` | `*/15 * * * *` | ✅ | `5a393b7e…` (segredo pelo Vault) | intacto |
| 80 | `ob_alert_digest` | `5 12 * * 1-5` | ✅ | `696ff94d…` (= o da review da 2.0) | dentro |
| 127 | `ob_email_higiene` | `*/10 * * * *` | ✅ | `ea538937…` | dentro |
| 37, 48, 49, 51, 52, 62 | warm-up, 4 travas, vigia | — | — | — | **fora** (0 linhas em `cron.job`) |

Nenhum comando de cron traz segredo no texto.

## 2. Reprodução de 30 dias (7.1)

Janela **07/10 00:00 → 06/11 00:00 UTC** (30 dias, **22 dias úteis** seg–sex UTC). Mensagem = o que vai ao canal:
abertura, "Piorou" e fechamento com `notify`, disparo único e resumo diário. Subidas e descidas que só mexem no estado
(`reescalate`, `deescalate`) não contam.

### Fonte `email` — exata

`motor/alertas_07_reproducao_30d.sql` (md5 `5d6e0e7c…`, 5.737 bytes): `ob_email_health_alerts(t, estado, status)`
**publicada** chamada a cada 15 min de 30/09 a 06/11 22:00 (7 dias de aquecimento do estado), com o estado da própria
simulação e as transições do reconcile v2 copiadas da regra viva (`ob_alert_reconcile_v2_aplicar`); status da campanha
em `t` como na 3.0 (pausada/arquivada/encerrada hoje conta como ativa até 1 dia depois do último envio). 14 pedaços
contíguos, `md5_fonte = 83fc5bdf…` em todos, 10–26 s cada.

| Família | Abre | Piorou | Fecha | Mensagens |
|---|---|---|---|---|
| `resend_conta_bounce` | 1 (20/10 18:45) | 1 (21/10 18:30) | 1 (12/10) | **3** |
| `bounce_invalido:*` | 3 | 0 | 5 | **8** |
| `bounce_bloqueio:*` | 5 | 1 | 5 | **11** |
| `email_respostas_mudas` (sonda, 6.0) | 0 | 0 | 0 | **0** |
| `email_higiene_*` (vigia, só ao vivo) | — | — | — | 0 (não reproduzível) |
| **total** | | | | **22 → 1,00 por dia útil** (1 delas num sábado, 24/10) |

Mesmo resultado da 3.0 (21 em 22 dias úteis, janela 8 h deslocada: a diferença é o fechamento das 04:30 de 07/10, que
cai nesta janela e não na dela). Antes, o vigia postou **421** mensagens no mesmo período.

> **09/11 (tarefa 8.0, review MI6):** os números desta seção são da fonte `email` **`83fc5bdf…`** (antes da 8.0). O
> `alertas_07_reproducao_30d.sql` avalia a fonte **publicada**; refeito com a da 8.0 (`561c2823…`), ele soma a abertura
> e o fechamento de `email_events_parado` em 08/10 (2 mensagens com `notify`, a parada real do alimentador): fonte
> `email` **24** mensagens (1,09 por dia útil) e o total da reprodução **+2**. Medido pelo review da 8.0; os números
> acima não foram reescritos.

> **09/11 (tarefa 8.0b, decisão K8.1):** desde 18:49 a chave `email_events_parado` compara evento a evento (3+ do nosso
> cano sem o par no `email_events` há mais de 30 min, nas últimas 24 h). A fonte `email` não mudou (`561c2823…`), mas o
> que ela emite em 08/10 mudou: refeita com a 8.0b, a reprodução desta seção teria a abertura de `email_events_parado`
> em **08/10 05:30** e o fechamento em **09/10 07:30** (2 mensagens, as mesmas 2 da nota acima, em outros horários). Na
> janela de 30 dias (07/10 → 06/11) entram também **16/10** (16:30 → 19:15) e **29/10** (14:00 → 14:30): **+4** mensagens sobre a nota acima (+6 sobre os 22),
> fonte `email` **28** (1,27 por dia útil). Contagem pela reprodução da 8.0b (`motor/alertas_08b_evento_sem_par.reproducao.sql`),
> não pelo `alertas_07_reproducao_30d.sql`, que não foi refeito.

**Semana de 19/10 (objetivo "nenhum risco de conta sem aviso"):** 🟡 em **20/10 18:45** e 🔴 "Piorou" em **21/10 18:30**;
a conta passou de 4% em 22/10 por volta das 17:00 (3.0) — aviso **~46 h antes**, "Piorou" ~22 h antes. ✅

**Estado no fim (06/11 22:00):** a reprodução tem 5 chaves abertas — a conta 🟡, inválido 🔴 e bloqueio 🟡 do ICP B
(`61d40a8b…`) e inválido e bloqueio 🟡 da Sem Porte (`bf7ff8f9…`). O vivo tem só as 2 do ICP B (inválido 🔴, bloqueio
🟡). A diferença é a histerese: a fonte viva nasceu vazia em 06/11 08:50 e só abre acima do limite exato; a reprodução
carrega desde outubro chaves que seguem entre "fecha abaixo de" e "abre em" (conta entre 2,5% e 3%). As do ICP B batem.

### Fonte `engine` — calendário aproximado, demais famílias pelo log

| Família | Como | Aberturas | Mensagens (abre + fecha) |
|---|---|---|---|
| `campaign_stale` / `campaign_starved` / `sender_stuck` (5.0, K1 "uma janela + 1 h") | reprodução 5.5 refeita dos dois lados na 5.0 (aberturas reais de `ob_alert_log` pelos filtros novos + intervalos sem envio por tipo; janela 06/10 22:00 → 05/11 22:00, 2 h antes desta) | **27–34** (limite inferior–superior) | **até 54–68** (no máximo 2 × as aberturas: 2 seguiam abertas no fim, e entram fechamentos de aberturas anteriores a 06/10; recontado, ~52–68) |
| `cold_call_enrich` (regra igual) | log real | 3 (as 3 num fim de semana) | **5** |
| `li_account_down`, `webhook_silent:unipile`, `batch_stuck`, `eng_*`, `li_engage_*`, `li_comment_*` | log real | 0 | **0** |
| `webhook_silent:email_inbound`, `resend_down` (ramos 6 e 9) | removidos | — | 0 |

### Disparo único e resumo

- **Reclamação de spam:** 0 `email.complained` na janela → **0**.
- **Resumo diário:** em todos os 22 dias úteis havia, na reprodução, ao menos um alerta aberto há mais de 3 dias (os de
  bounce de outubro ficam abertos por semanas: inválido `8298632b…` de 07/10 a 24/10, bloqueio da Sem Porte desde 19/10,
  a conta desde 20/10) → **22** (1 por dia útil).

### Total por dia útil (meta ≤ 4)

| | Mensagens em 22 dias úteis | Por dia útil |
|---|---|---|
| fonte `email` (exata) | 22 | 1,00 |
| campanha parada (aproximada) | até 54–68 | até 2,45–3,09 |
| cold call | 5 | 0,23 |
| resumo diário | 22 | 1,00 |
| **total** | **até 103–117** (~101–117) | **até 4,68–5,32** (~4,59–5,32) ❌ |
| total sem o resumo | até 81–95 | até 3,68–4,32 |
| **antes** (log real: vigia 421 + motor 215) | 636 | 28,9 |

**Meta não atingida na reprodução.** Causa: (1) campanha parada — a maior parte das aberturas são tipos parados de
verdade (convite em laço, e-mail sem caixa), não lote atrasado (5.0), e cada abertura gera também um fechamento; (2) o
resumo diário sai todo dia útil, porque a histerese deixa avisos de bounce abertos por semanas. A K1 foi decidida
sabendo disso (`campaign_stale` 1,23–1,55 aberturas por dia útil contra a meta da 5.0 de ≤ 1). **Não mudei limite.**
Propostas para a Karime (nenhuma aplicada):
- **P1** fechamento ⚪ de campanha parada sem mensagem própria (só no log e no resumo do dia seguinte): tiraria até ~1,2–1,5
  por dia útil;
- **P2** agrupar campanha parada por conta/caixa (em 30/10 18:00 cinco campanhas da Partner Network abriram juntas, uma
  causa só): tiraria ~4 aberturas no mês;
- **P3** o resumo diário não contar como mensagem na meta (ele é a lista, não um aviso) ou sair só quando a lista mudar;
- **P4** manter tudo e decidir pela observação de 2 semanas, que mede o volume real (a reprodução de calendário é
  aproximada e conservadora).

### Fim dos falsos positivos de calendário

Na reprodução 5.5, **0 aberturas de campanha parada em sábado, domingo ou fora das horas de envio** (44 do ramo 8 e 20 do
14 eram de fim de semana; 6 do 14 na abertura da janela) ✅. O `cold_call_enrich` (fora do escopo do calendário) abriu as
3 vezes em fim de semana.

## 3. Objetivos do PRD — situação em 06/11

| Objetivo | Meta | Número medido | Situação |
|---|---|---|---|
| Volume | ≤ 4 mensagens por dia útil | reprodução **até 4,68–5,32** (até 3,68–4,32 sem o resumo; a M1 mede as duas); 06/11 (dia da virada, parcial): 6 transições postadas + 2 do vigia antigo (01:10) + o resumo | ❌ na reprodução; **observação de 2 semanas pendente** |
| Risco de conta | aviso antes dos 4% na semana de 19/10 | 🟡 ~46 h e 🔴 ~22 h antes | ✅ |
| Nenhum falso "Recuperado" | 100% com motivo; nenhum 🟢 de janela/pausa/prazo | 06/11: 3 fechamentos, 3 com motivo (100%); **1 🟢 falso às 19:45** (Talent Pool US offer: uma mensagem fechou "voltou a enviar" com o laço de convites — review A1 da 5.0, corrigido às 20:19 pela 05b); depois da 05b, 0 | ⚠️ corrigido; observação pendente |
| Nada esquecido | todo alerta aberto > 3 dias no resumo | 06/11: 1 devia aparecer (`cold_call_enrich:pendente_48h`, aberto desde 01/11); chamada das 12:05 respondeu 200 em 867 ms; o corpo (listados) já tinha saído do `pg_net` | ⚠️ não provado por byte; observação pendente |
| Calendário | 0 alerta de campanha parada em dia/hora sem envio | reprodução: 0 | ✅ (reprodução); observação do fim de semana 07–08/11 pendente |
| Lista mais limpa | 0 envio para domínio suprimido | 59 domínios suprimidos desde 16:22:57; **402 envios** até 22:40, **0** para esses domínios | ✅ parcial (24 h da 4.0 fecham em 07/11 16:23) |
| Detector saudável | ≥ 99% das rodadas com sucesso | 06/11 00:00–22:15: **89/90 = 98,9%**; a única falha (07:15, 500 por deadlock) foi causada pela suíte da 2.0 cruzando a rodada; sem ela, 100% | ⚠️ observação pendente |

**Custo** (`pg_stat_statements`, acumulado desde 06/11): RPC `email` média 1,15 s, máx. 4,8 s (72 chamadas); RPC
`engine` média 9,9 s, máx. 19,9 s (71); edge inteira até 25,3 s (21:45). O teto é 30 s por RPC; a K3 (fonte `email`
≤ 2 s no p95, nenhuma falha por tempo) pede o p95 das 2 semanas, que `pg_stat_statements` não dá — medir pelo
`execution_time_ms` das rodadas no `query_logs`.

## 4. Consultas de medição (7.2) e teste delas

`motor/alertas_07_medicao.sql` (M1–M5), copiadas no runbook (*Medição dos objetivos*). Teste unitário: rodadas sobre
**06/11** contra a contagem à mão do `ob_alert_log` do dia (listagem linha a linha):

| Régua | Consulta | À mão |
|---|---|---|
| M1 mensagens postadas | 6 | 6 (13:30 ⚪, 15:15 🔴 Piorou, 16:30 🔴, 19:30 ⚪, 19:45 🟢, 20:30 🔴; as 2 aberturas das 09:00 são de antes da v19 e não têm `posted_at`) ✅ |
| M1 com o resumo (review MA2, 23:38) | 7 mensagens = 6 sem o resumo + 1 resumo · 1 dia útil · `por_dia_util` 7,00 · `por_dia_util_sem_resumo` 6,00 | 1 resumo devido (o da M3: `cold_call_enrich:pendente_48h` às 12:05) ✅ |
| M2 fechamentos com motivo / 🟢 / suspeitos | 3 / 1 / 0 | 3 com motivo; 1 🟢 (19:45) — o texto certo com a prova errada não é pego pela régua (ver o limite no runbook) ✅ |
| M2 com um 🟢 de bounce real (review MA1, `motor/alertas_07_medicao.teste.sql`, 23:33) | padrão novo (`passou de 7 dias`): 4 fechamentos, 4 com motivo, 3 🟢, **2 suspeitos** (as 2 fixturas erradas de propósito) · padrão antigo (`7 dias`): 3 suspeitos, **inclusive o 🟢 de bounce** | o 🟢 gerado pelo `ob_alert_motivo` vivo — "A taxa voltou para 0,00% em 7 dias (0 de 390 envios), abaixo do limite de atenção de 2%." — não sai como suspeito com o padrão novo e sairia com o antigo ✅ `TESTE M2 OK` |
| M3 deviam aparecer no resumo | 1 | 1 (`cold_call_enrich:pendente_48h`), igual à prévia da 2.0 às 06:43 ✅ |
| M4 envios para domínio suprimido | 0 | 0 de 402 envios desde a carga (o review contou 403 até 22:40 e 445 depois: diferença de borda) ✅ |
| M5 rodadas do cron 38 | 91 enfileiradas | 90 chamadas do cron até 22:15 no `function_edge_logs`, 89 com 200 ✅ |

## 5. Suítes 1.0–6.0 contra o estado final (integração)

Cada suíte rodou **do arquivo** pelo envelope `do $wrap$` (`raise warning '[ARQUIVO 7.0 alertas_NN md5=…]'` + o placar no
erro), um envio de cada vez, fora dos minutos das rodadas do cron 38. md5 conferidos no `query_logs` (`postgres_logs`,
`%ARQUIVO 7.0%`). Nenhuma suíte deixa resíduo (todas terminam em `raise`).

**Atualizações nas suítes (só repo):**
- **md5 presos:** 02 P01 (`ob_alert_motivo` `e8b32cf4` → `d7e585e9`), 03 P01 (`ob_email_health_alerts` `08bcde6d` → `83fc5bdf` e
  motivo → `d7e585e9`), 04 P01 (fonte `email` → `83fc5bdf`). Com comentário "06/11 (tarefa 7.0)" no ponto da asserção.
- **Asserções que a regra nova tornou obsoletas** (caíram na 1ª rodada; nenhuma é regressão):
  - **02 M01, M02, M08–M11** — a 5.0/05b mudou a regra de fechamento de campanha parada (🟢 exige envio do **tipo** parado,
    lido do detalhe do aviso; "sem envio pendente" vem antes da janela; o texto ganhou "um aceite"). Com as fixturas da 2.0
    (sem aviso com tipo e com o próximo envio daqui a 1 dia) todas dão ⚪ "Sem envio pendente". Passaram a provar o
    invariante que sobra — **nunca 🟢 sem a prova do tipo** — e a M08 o texto novo; o 🟢 da regra nova é provado pela 53 e
    pela 57 da suíte da 5.0, e "outro tipo não fecha 🟢" pela 56. **Refeito na 3ª rodada (review MA3/MI9):** M01, M02 e M11
    rodam com o aviso (tipo parado) no estado, num sub-bloco que se desfaz sozinho, e voltam ao texto exato — M01/M11 🟢
    "A campanha voltou a enviar o que estava parado."; M02 (e-mail ANTES da abertura) cai no portão da pendência, e com a
    regra errada (qualquer envio do tipo) daria 🟢; as fixturas de M09/M10 têm o e-mail vencendo (envio pendente) e voltam
    aos dois textos que só elas cobriam ("A janela de envio da campanha fechou…" e "…a fila deixou de atender às
    condições do alerta."). Teste de fumaça das 5 com as mesmas fixturas às 23:36: os 5 textos esperados.
  - **03 D13, C02, C06** — desde a 4.0b o detector da fonte `email` também emite o vigia da higiene
    (`email_higiene_parada`), que é "ao vivo" para qualquer `p_agora` no futuro e lê o cursor real: nas janelas de 2031 da
    suíte ele aparece sempre (D13 contou 9 linhas em vez de 8; C02 e C06 viram a chave a mais). As três tiram **só a chave
    `email_higiene_parada`** (3ª rodada, review MI3: antes era o prefixo `email_higiene%`, que esconderia também
    `email_higiene_disparo`); o vigia tem a régua dele no bloco V da suíte da 4.0 (59/59).

| Suíte | md5 do arquivo (LF) | 1ª rodada (06/11) | Rodada final | Prova |
|---|---|---|---|---|
| 1.0 `alertas_01_bounce_categoria.test.sql` | `b553aa88…` (32.094 B) | **79/79** (22:40:01) | — | `query_logs` 22:39:59 / 22:40:01 |
| 2.0 `alertas_02_reconcile_v2.test.sql` | `8adbe5ae…` → **`9c0883ba…`** (66.377 B) | 121/127 (22:50:48; M01, M02, M08–M11) | 2ª: **127/127** (23:20:52, `9c0883ba…`) · 3ª (review MA3/MI9): **`243f892c…`** (67.647 B) **127/127** (23:39:17) | `query_logs` 23:20:40 / 23:20:52 · 3ª: 23:39:06 / 23:39:17 |
| 3.0 `alertas_03_fonte_email_bounce.test.sql` | `8067e650…` → **`80ca0197…`** (66.052 B) | 66/69 (22:55:43, modo pós; D13, C02, C06) | 2ª: **69/69** (23:25:47, modo pós, `80ca0197…`) · 3ª (review MI3): **`364364ed…`** (66.139 B) **69/69** (23:50:58, modo pós) | `query_logs` 23:25:39 / 23:25:47 · 3ª: 23:50:47 / 23:50:58 |
| 4.0 `alertas_04_higiene_email.test.sql` | `06fbcb1c…` (61.434 B) | **59/59** (23:05:49) | — | `query_logs` 23:05:31 / 23:05:49 |
| 5.0 `alertas_05_calendario_campanha_parada.test.sql` | `9703ec24…` (43.481 B) | **65/65** (22:36:47, tick hoje, fuso Etc/GMT+10) | — | `query_logs` 22:36:34 / 22:36:47 |
| 6.0 `alertas_06_sonda_respostas.test.sql` | `6a70cc05…` (24.404 B) | **48/48** (22:38:16) | — | `query_logs` 22:38:10 / 22:38:16 |
| histórica `ob_engine_alerts_campanha_parada.test.sql` | — | não rodada (marcada histórica: testa a regra de setembro do ramo 14, cai por construção desde a 5.0) | — | — |

## 6. E2E

- `{test:true}`: rodado na 2.0 (06/11 04:46:48, 200, Discord 204). Não repeti (posta de verdade no canal).
- **Resumo diário real:** 06/11 12:05:01, edge 200 em 867 ms, com 1 alerta previsto (`cold_call_enrich:pendente_48h`). O corpo
  da resposta (`listados`, `posted`) já não estava no `pg_net` às 22 h.
- **Fechamento real com motivo:** 06/11 13:30:02, ⚪ "Encerrado sem solução: o pedido de telefone passou de 7 dias sem retorno
  do Apollo." (`posted_at` gravado); 19:30:01 ⚪ "Sem envio pendente…" (Talent Pool US email); 19:45:01 🟢 "A campanha voltou a
  enviar." (o 🟢 falso corrigido pela 05b).
- **Capturas do canal:** não tenho acesso ao Discord. **Pendente:** a Karime conferir no canal as mensagens acima (o formato
  🟡/🔴/🟢/⚪ com o motivo na 1ª linha) e o próximo resumo (segunda, 09/11, 12:05 UTC).

## 7. Decisões da Karime (respondidas em 09/11/2026, salvo a 6 e a 7)

1. **Mínimo de envios da sonda de respostas: fica 400** (09/11). Subir para 1.000 deixaria o aviso de uma quebra real
   mais lento (média 32,9 h → 46,7 h, máximo 101 h → 133 h, `6_task.md`), em troca de P(0 resposta por acaso) 14,2% →
   0,76% só em dia de volume baixo. Nenhuma mudança em produção (`ob_email_respostas_limites` segue `449fc410…`).
2. **Horas sem resposta: fica 24 h** (09/11).
3. **Alimentador externo do `email_events`: é da Karime e fica** (09/11). Aprovado o aviso que abre quando a
   `outbound_events` recebe eventos e a `email_events` fica 1 hora sem nenhum → **tarefa 8.0** (`8_task.md`).
   **Feito em 09/11 13:50:41 UTC** (migração `alertas_08_email_events_parado`): chave `email_events_parado` (🟡) na fonte
   `email`, 60 min sem evento no `email_events` com ≥ 10 no `outbound_events` resend/e-mail; reprodução de 60 dias com 1
   abertura (08/10 11:15 → 19:45 UTC, a parada real de 03:36 a 19:36); fonte `email` `561c2823…`, motivo `87067e8b…`. O
   mínimo de 10 eventos é ajustável num lugar só (`ob_email_events_parado_limites()`); a tabela de atraso por N está no
   `8_task.md`.
4. **Cron 36 `warmup_tick`: desagendar** (09/11) → migração `alertas_06c_desagendar_warmup_tick` (comando guardado
   no arquivo; religar = `motor/alertas_06c_rollback.sql`).
5. **K4 da 4.0 (`entrega_recente`): só suprimir o endereço no 2º bounce** (09/11, opção b) → **tarefa 9.0**.
   **Feito em 09/11 20:20:36 UTC** (migração `alertas_09_endereco_2o_bounce`): na exceção `entrega_recente`, o endereço só é
   suprimido no 2º envio com bounce `invalido_dominio` dele em 30 dias (`ob_email_endereco_limites()`); e às 20:24:17
   (`alertas_09b_tirar_supressao_1_bounce`) saíram da supressão os 10 endereços que estavam lá só por essa exceção com 1
   bounce (ficaram 2, com 2 bounces em 30 dias). Rematrícula dos afetados: decisão da Karime (`9_task.md`).
6. **Região de envio nos EUA:** adiada pela Karime para o fim ("será por último").
7. **Meta de volume** (seção 2): P1–P4 em aberto; decidir pela observação de 09/11 a 20/11.

## 8. Observações pendentes (datas)

- **Fim de semana 07–08/11 e segunda 09/11** (5.0): nenhum alerta de campanha parada no sábado/domingo; consultas em `5_task.md`.
- **24 h com zero envio para domínio suprimido**, a fechar em **07/11 16:23 UTC** (4.0): M4 de 06/11 16:22:57 a 07/11 16:23.
- **Semana até 13/11** (6.0): nenhuma abertura indevida de `email_respostas_mudas`; consultas em `6_task.md`.
- **2 semanas, 09/11 a 20/11** (7.0): M1–M5 do runbook (janela `[2026-11-09, 2026-11-21)` UTC, já nas consultas). M3 e a parte por fonte da M5 só no mesmo dia (6 h do `pg_net`).
- **Tarefa 8.0** (`email_events_parado`): nenhuma abertura indevida até 20/11; se abrir, conferir se o alimentador parou de fato (consultas em `8_task.md`).
- **Conferência no canal** (seção 6).

## 9. Achados da 7.0 (sem mudança em produção)

- **Vigia da higiene "ao vivo" no futuro:** `ob_email_higiene_vigia(p_agora)` só se cala para `p_agora` mais de 5 min no
  passado; para qualquer `p_agora` futuro ele lê o cursor real e emite `email_higiene_parada`. Em produção `p_agora` é sempre
  `now()`, então não há efeito; só as suítes com fixturas no futuro o veem (03, acima). Proposta (baixa): também se calar com
  `p_agora > now() + 5 min`.
- **As réguas que dependem do corpo da resposta** (M3, M5 por fonte) não têm histórico além de 6 h. Proposta: gravar o
  resultado de cada rodada e de cada resumo numa tabela de histórico (`ob_alert_fonte_rodada` guarda só a última).
- **Suíte que cruza a rodada do cron 38 derruba a rodada** (07:15 de 06/11). Registrado no runbook.
