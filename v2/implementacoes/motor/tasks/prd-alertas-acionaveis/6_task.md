# Tarefa 6.0: Sonda de respostas de e-mail e aposentadoria do warm-up

**Status:** no ar — observação pendente (publicada em 06/11/2026 21:08:34 UTC, migração `alertas_06_sonda_respostas`;
ajustes do review às 21:57:32 UTC, `alertas_06b_sonda_cano_proprio` — a sonda passou a ler `messages_received` e
`email_outbox`; observação de uma semana real até 13/11; ver *Ajustes do review* e *Pendências*)

## Visão geral

Trocar as sondas que dependiam do warm-up, mortas desde 28/09, pelo tráfego real: se as respostas de e-mail
pararem de chegar num período em que, pelo volume enviado, seria muito improvável não haver nenhuma, abre um
alerta vermelho. Os ramos do warm-up saem do detector, e o cron do alerta do warm-up é desligado. Cobre RF-25, RF-26
e o resto de RF-31.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base`.
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- `email_respostas_mudas` na fonte `email` (`ob_email_health_alerts`), com os valores iniciais da techspec:
  - dia útil, entre 14h e 23h UTC;
  - zero `email.received` em 24 h;
  - pelo menos 400 `email.sent` nas 48 h anteriores.

  **Calibrar pela reprodução de 60 dias** antes de publicar. Meta: no máximo um alarme falso por mês. Registrar os
  valores finais e a curva na tarefa.
- `ob_alert_motivo`: "respostas voltaram a chegar" (🟢).
- **Remover** os ramos 6 (`webhook_silent:email_inbound`) e 9 (`resend_down`) de `ob_engine_alerts` por patch
  âncora-aborta, sobre o corpo deixado pela 5.0, com prova de md5 dos demais ramos.
- `cron.unschedule('warmup_health_alert')` (37). A função e a edge do warm-up ficam, sem agendamento.
- O estado legado da fonte `warmup` é limpo pelo reconcile v2 da fonte aposentada, chamado direto em SQL.
- Fora do escopo (PRD): substituir a sonda "Resend com falha".
</requirements>

## Subtarefas

- [x] 6.1 Reprodução de 60 dias da sonda com uma grade de parâmetros (horas sem resposta × envios mínimos);
  escolher o par que cumpre a meta e documentar. — par da techspec mantido (24 h × 400), ver *Reprodução*.
- [x] 6.2 Acrescentar `email_respostas_mudas` à fonte `email` e o motivo de fechamento.
- [x] 6.3 Patch âncora-aborta removendo os ramos 6 e 9, com prova de md5.
- [x] 6.4 Publicar, desligar o cron 37 e limpar o estado `warmup`.
- [x] 6.5 Espelhar em `motor/alertas_06_sonda_respostas.sql`; atualizar o runbook (a seção "A sacada: o warm-up é
  a sonda" passa a histórico) e o INDEX (md5 novo do detector).

## Detalhes de implementação

Ver `techspec.md` → "Sonda de respostas (valores iniciais…)", "Fluxo" e "Testes E2E → Reprodução histórica".
Volume de referência: 241 `email.received` em 30 dias, ≈11 por dia útil, ≈1% dos envios
(`contexto-e-decisoes.md`).

### O que foi feito

**Migração `alertas_06_sonda_respostas`** (`20261106210834`, aplicada às 21:08:34 UTC). `statements[1]` md5
**`4bd3d51e7d0b0c425068a9e07db00561`** (22.932 caracteres) = `motor/alertas_06_sonda_respostas.sql` (23.134 bytes, LF).
Guarda no início: aborta se `ob_engine_alerts`, `ob_alert_motivo`, `ob_email_health_alerts` ou
`ob_alert_reconcile_v2` não estiverem no md5 da 5.0, ou se o cron 37 não estiver agendado.

| Função | Antes | Depois | O quê |
|---|---|---|---|
| `ob_email_respostas_limites()` | — | `9da026db3aecb308f1de961b2b56bc50` | nova, `immutable`, `search_path=''`: o **único lugar dos limites** (24 h, 400 envios, 48 h, 14–23 h UTC, seg–sex) |
| `ob_email_respostas_mudas(timestamptz, boolean)` | — | `e322ef28eb2c0a5265bb5d5b7c257a40` | nova, `stable`, invoker, `search_path=public`: a chave `email_respostas_mudas`. `p_aberta` = retenção |
| `ob_email_health_alerts(timestamptz, jsonb, jsonb)` | `08bcde6da9c8e6be2e6dd50a3be066ef` | `83fc5bdffe3994e22f2315292b1a38b4` | patch âncora-aborta: acrescenta a sonda depois do vigia da higiene, com `p_aberta = v_abertos ? 'email_respostas_mudas'` (o mesmo estado da histerese) |
| `ob_alert_motivo(text, text, timestamptz)` | `7a8577167bb18d7e0004a45dbfc735c6` | `c0489bf434a0987beb397713ea71a597` | patch âncora-aborta (2 trechos): 🟢 "As respostas de e-mail voltaram a chegar (a primeira em DD/MM às HH:MI UTC)." com `email.received` depois de `opened_at`; senão ⚪ "Encerrado sem prova de solução: nenhuma resposta de e-mail chegou desde o aviso." |
| `ob_engine_alerts()` | `4274e8ef1a53cdb82778795690e891f6` (19 ramos) | **`85efb7fe788471b59bcbeeb408e77154`** (17 ramos, 39.519 car.) | sem os ramos 6 e 9 |
| `ob_tick(boolean,integer,boolean,text[])` | `066a986c4aecb2dc61daae7a534b951c` | igual | não tocado (asserção 39) |
| `warmup_health_alerts()` | `fda57e4e1988a830a078248ac0b5dd74` | igual | fica, sem agendamento |

Cada patch confere o md5 de partida, conta a âncora (1 vez), faz a prova reversa (desfazer a troca dá o md5 de antes),
grava por `pg_get_functiondef` + `replace` e confere o md5 gravado e os atributos e grants (`secdef`, volatilidade,
`proconfig`, dono, `proacl`). As duas funções novas só têm `EXECUTE` para `service_role` (e o dono).

**Prova das peças não tocadas (detector).** O patch quebra o corpo `4274e8ef` em 19 peças (`E'\n  union all\n'`),
confere o md5 de **cada uma das 19** contra a lista embutida, confere que as peças 6 e 9 são byte a byte os trechos
`$r6$`/`$r9$` da migração (md5 `bc7aeb51…` e `ab6705f8…`), e monta o corpo novo com as peças 1–5, 7–8 e 10–19. Depois:
o corpo novo tem 17 peças, cada uma com o md5 da peça de antes na mesma ordem, e reinserir `$r6$`/`$r9$` nas posições
6 e 9 dá **`4274e8ef`** de volta. As 17 peças (md5): `ca6373c9 · 840910c3 · 03f05259 · b47af131 · b64ea6bc (5) ·
700fa68c (7) · 075ea0b1 (8) · 5fe98c30 (10) · 7a1ccc3f · abd85cec · e869847c · 1575b8ae (14) · 46e49454 · 9f00c075 ·
194b6434 · b8d9857b · fd262020 (19)`. A mesma prova está na suíte (36, 37) e foi refeita sobre o banco publicado.
O espelho `motor/ob_engine_alerts_campanha_parada.sql` dá `85efb7fe` no corpo entre os marcadores.

A numeração dos comentários dos ramos ficou a histórica (renumerar mudaria o md5 das peças): o detector pula do 5
para o 7 e do 8 para o 10.

**Fim do warm-up.** Na mesma migração e nesta ordem (review B5 da 2.0): `cron.unschedule('warmup_health_alert')`; a
migração aborta se sobrar job com esse nome ou com `functions/v1/warmup-alert` no comando; **depois**
`ob_alert_reconcile_v2('warmup')`, com aborto se alguma transição tiver `notify` ou se sobrar linha `warmup` em
`ob_alert_state`. A fonte `warmup` já estava vazia (as últimas linhas fecharam em 20/08), então a limpeza não teve o
que fechar. Prova depois da publicação: 0 jobs `warmup_health_alert`/jobid 37, 0 linhas `source='warmup'`;
`ob_engine_alert` (38), `ob_alert_digest` (80), `ob_email_higiene` (127), `ob_tick_email` (34) e `ob_tick_linkedin`
(33) ativos. Comando do cron 37 guardado no rollback (md5 do comando `30ba7a0c…`, agendamento `0 14,16,18,20,22 * * 1-5`).

### Reprodução de 60 dias (6.1) — 1ª versão, sobre o `email_events` (superada pelos *Ajustes do review*)

> ⚠️ **O diagnóstico abaixo estava errado** (review A1). O `email_events` não é gravado pelo `resend-webhook`: é um
> alimentador externo (`axios`, fora do Supabase, `rpc/ingest_email_event_v1`). O silêncio de 07–08/10 foi **esse
> alimentador parado** de ~03h a ~19h UTC de 08/10 (0 linhas no `email_events`, 2.408 no `outbound_events` e 15
> respostas em `messages_received` de 04h a 18h); os nossos canos e o stop-on-reply estavam em dia. A reprodução com as
> fontes certas está em *Ajustes do review*.

**Dados.** De 24/08 a 06/11, os `email.received` caem de ~270/dia útil (warm-up) para **5 a 15 por dia útil** depois de
28/09, com 800–2.000 `email.sent`/dia útil. Fim de semana: 1 a 20 respostas e quase nenhum envio.

**Grade** (`motor/alertas_06_sonda_respostas.reproducao.sql`; a cada 15 min de 07/09 20:00 a 06/11 20:00, faixa da
techspec; um episódio = um silêncio, retido até a próxima resposta):

| horas sem resposta \ envios mínimos | 0 | 200 | 400 | 600 | 800 | 1.000 | 1.200 |
|---|---|---|---|---|---|---|---|
| 12 | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| 16 | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| 18 | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| 20 | 1 | 1 | 1 | 1 | 1 | 1 | 1 |
| **24** | 1 | 1 | **1** | 1 | 1 | 1 | 1 |
| 30 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

A abertura é sempre a mesma: o silêncio de **07/10 16:41 → 08/10 19:59 UTC** (27,3 h, 904 envios no intervalo).
~~É verdadeira: o webhook do Resend entregou tarde.~~ **Não era o recebimento:** as linhas do `email_events` de 07/10
23h a 08/10 16h entraram com 7 a 28 h de atraso porque o **alimentador externo** parou; o `messages_received` (o nosso
`email-inbound`) registrou 13 respostas na hora, e o `outbound_events` (o nosso `resend-webhook`) 12, com atraso 0.

**Curva de margem.** Fora desse episódio, o **maior silêncio dentro da faixa (dia útil, 14h–23h59 UTC) foi de 9,4 h**
(26/10), seguido de 8,8 h (03/11) e 8,1 h (02/11, 19/10). Os silêncios mais longos fora dela são os do fim de semana
(21–23 h, sábado→segunda de manhã) e as noites de dia útil (14–17 h), que a faixa de horário e o dia útil já cortam.
Com 24 h a folga sobre o pior silêncio real é de ~2,5×.

**Par escolhido: o da techspec, 24 h sem resposta × 400 envios nas 48 h anteriores.** A meta (≤ 1 alarme falso por
mês) fecha com **0 falsos em 60 dias**; o critério de sucesso (≤ 2 aberturas em 60 dias, cada uma explicada) fecha com
1, explicada. Não mudei limiar. Um H menor (12–16 h) teria avisado o 08/10 mais cedo (14:00 em vez de 16:45) com o
mesmo zero de falsos, mas a folga cairia para ~1,3–1,7× o pior silêncio real — isso é decisão da Karime, e o limiar
mora num lugar só (`ob_email_respostas_limites()`).

**Reprodução exata com a função publicada** (ensaio, passo 5: `ob_email_respostas_mudas` a cada 15 min por 60 dias,
5.764 pontos, estado simulado com retenção): **1 abertura, 08/10 16:45**, fechada às **20:00** com o motivo
**🟢 "As respostas de e-mail voltaram a chegar (a primeira em 08/10 às 19:59 UTC)."**; nada aberto no fim. 399 ms.

### Ensaio (vivo × novo, mesmo instante, 20:52 UTC)

`motor/alertas_06_sonda_respostas.ensaio.sql`, um `do` que termina em `raise` (migração, `cron.unschedule` e limpeza
desfeitos). md5 do arquivo da migração no ensaio: `4bd3d51e…` (23.134 bytes).
- **Motor:** vivo 1 chave, novo 1 chave (o `campaign_stale` da Talent Pool US offer), 0 diferenças. Os ramos 6 e 9 não
  emitiam nada (o warm-up não envia).
- **Fonte `email`:** as 2 chaves do ICP B nos dois, 0 diferenças; a sonda não emite (última resposta 15:53).
- **Próxima rodada** (reconcile v2 de `engine` e `email` dentro do ensaio): **0 transições**.
- **Warm-up:** 0 linhas antes e depois; cron 37 desagendado dentro do ensaio.

### Custo antes e depois

| Medida | Antes | Depois |
|---|---|---|
| `ob_engine_alerts()` a quente (ensaio, 2 rodadas alternadas) | 1.127 / 1.114 ms | 1.113 / 1.125 ms |
| `ob_email_health_alerts(now())` a quente | 71 / 70 ms | 71 / 73 ms |
| `ob_email_respostas_mudas` | — | 0,5 ms com resposta recente (uma leitura de índice); 11,6 ms no silêncio (08/10 17:00, conta os envios) |
| rodada real (pelo `edge_logs`, fim da RPC `email` − fim da `engine`) | 20:30 2,05 s · 21:00 1,84 s | 21:15 2,33 s |

### Suíte e mutantes

**Suíte** `motor/alertas_06_sonda_respostas.test.sql` (44 asserções; md5 do arquivo **`4d2c489cb3c55fbd2b5f22f349c8891b`**,
20.117 bytes). Fixtures de e-mail em 2032 (nada real nessas janelas) e de warm-up agora (3 linhas `zzt-a06`, que fariam
os ramos 6 e 9 antigos disparar — asserções 32/33 provam que a fixture está viva executando os trechos antigos).
Cobre: limites; bordas de 24 h (24 h e 1 s abre, 24 h exatas não), de envios (399 não, 400 sim, envio em t − 24 h não
conta, em t − 72 h conta), de horário (13h45 não, 14h00 e 23h45 sim, 00h00 não), fim de semana (sábado e domingo não;
segunda depois de fim de semana sem envio não); retenção (00h00, sábado e pelo estado); fim da retenção com resposta;
motivo 🟢/⚪ e da fonte `warmup`; detector da fonte `email` (mesmo texto, uma linha por chave); reconcile de ponta a
ponta (abre 🔴 com notify, segue aberta no sábado, fecha 🟢 "voltaram a chegar", estado limpo); detector do motor sem
as duas chaves com a fixture viva, 17 ramos com o md5 de antes, prova reversa `4274e8ef`, sem `warmup_log`; md5 dos
corpos (inclui `ob_tick` e `warmup_health_alerts` intocados); atributos e grants; crons; fonte `warmup` vazia.

| Rodada | Quando | Placar | Prova |
|---|---|---|---|
| antes de publicar (M0 do runner: migração + suíte na mesma transação) | 21:06:53 | **44/44** | `query_logs`: `MUTANTES alertas_06 · mig md5=4bd3d51e… · suite md5=4d2c489c…` |
| depois de publicar (envelope do arquivo) | 21:09:57 | **44/44** | `query_logs`: `[ARQUIVO alertas_06 md5=4d2c489cb3c55fbd2b5f22f349c8891b bytes=20117] PLACAR alertas_06: 44/44` |

A 1ª rodada do runner (21:03) caiu inteira na asserção 40 por um literal de array mal escrito
(`'{search_path=""}'`); corrigido para `array['search_path=""']` antes da rodada que vale.

**Mutantes** (`motor/alertas_06_sonda_respostas.mutantes.py`, runner sobre o texto da migração; a 39, md5 dos corpos,
cai com qualquer mutante de corpo — "pego" é cair outra):

| Mutante | Caíram (além da 39) |
|---|---|
| M1 sem a faixa de horário | 09, 12 |
| M2 sem o dia útil | 14, 25 |
| M3 sem a retenção na sonda | 13, 16, 24, 29 |
| M4 envios mínimos estritos (>) | 03, 04, 08, 10, 11, 23, 26, 27, 28, 29, 30 |
| M5 silêncio estrito | 05 |
| M6 envios contados até agora (inclui o período mudo) | 07 |
| M7 motivo 🟢 sem prova | 21 |
| M8 fonte `email` sem a sonda | 23, 24, 26, 27, 28, 29, 30 |
| M9 fonte `email` sem a retenção pelo estado | 24, 29 |
| M10 detector mantém o ramo 9 (guardas desligadas) | 34, 36, 37, 38 |
| M11 (guarda) detector mantém o ramo 9 | a migração aborta: "18 peças depois do patch (esperado 17)" |
| M12 (guarda) limpeza sem desagendar o cron 37 | a migração aborta: "o alerta do warm-up continua agendado" |

**10/10 mortos por asserção de comportamento, 2/2 recusados pela guarda.**

**Suíte da 5.0** (`motor/alertas_05_calendario_campanha_parada.test.sql`, que prendia o md5 das peças do detector):
59 e 60 ajustadas aos 17 ramos (os ramos 8/13/14 da 5.0 são agora as posições 7/11/12), junto com a decisão K1 (17, 30
e a 65 nova; ver `5_task.md`). **65/65** no banco publicado (21:13:58, `query_logs` `MUTANTES_VIVO alertas_05 · suite
md5=9703ec24…`), com os mutantes do ramo 8 mortos.

### Publicação e o que mudou no estado dos alertas

- `apply_migration` às **21:08:34 UTC** (fora de :00/:15/:30/:45 e de 12:00–12:10).
- **Rodada das 21:15** (1ª depois): cron 38 `succeeded`, edge **200**, `fontes.engine.ok` e `fontes.email.ok`,
  **0 transições**, nada postado. Estado igual ao de antes: `campaign_stale` da Talent Pool US (offer) aberto (🔴,
  desde 20:30:01; "31h de janela de envio sem enviar, limite 11h") e as duas chaves `email` do ICP B
  (`bounce_invalido` 🔴, `bounce_bloqueio` 🟡, desde 09:00). Nenhuma linha nova em `ob_alert_log` desde 20:50.
  `email_respostas_mudas` não abriu (a última resposta chegou às 15:53).
- **Cron 37:** desagendado (0 linhas em `cron.job` com o nome ou o jobid). A última execução dele foi às 20:00.

### Rollback

`motor/alertas_06_rollback.sql` (bloco `do` md5 `e08c13f697545544167607d59398d7b2`; arquivo `bc9b730d…`): âncora no md5
da 6.0 e conferência do md5 de chegada para cada função — detector reinserindo `$r6$`/`$r9$` (→ `4274e8ef`), motivo
(→ `7a857716`), fonte `email` (→ `08bcde6d`) — e reagenda o `warmup_health_alert` com o agendamento e o comando de
antes. **Testado às 21:10** num `do` que termina em `raise`, junto com o da 05c: chegou a `4274e8ef` (19 ramos) /
`7a857716` / `08bcde6d` / `1cd86005`, cron recriado com o comando `30ba7a0c…`, detector e fonte `email` rodando;
desfeito pelo `raise`, e o vivo seguiu `85efb7fe` / `c0489bf4` / `83fc5bdf` / `ee20aee4`, sem cron 37.

### Ajustes do review (06/11 21:57 UTC, `alertas_06b_sonda_cano_proprio`)

O review (`6_task_review.md`) aprovou a remoção dos ramos 6 e 9, o cron 37, o motivo e a K1, e pediu mudanças na
sonda (A1, A2, M2, B1–B3). O que foi feito:

**Migração** `alertas_06b_sonda_cano_proprio` (`20261106215732`), `statements[1]` md5
**`bcfe90d83396c58577415aa9267eed9b`** (10.544 car.) = `motor/alertas_06b_sonda_cano_proprio.sql` (10.650 bytes, LF).
Guarda nos 4 md5 de partida; uma função `pg_temp._a06b_patch` faz cada troca âncora-aborta (cada trecho 1 vez, prova
reversa, md5 gravado, atributos e grants iguais); no fim, aborta se a fonte `email` mudou ou se a sonda ainda tiver
`from email_events`.

| Função | Antes | Depois | O quê |
|---|---|---|---|
| `ob_email_respostas_mudas` | `e322ef28…` | **`7a8132360b23f8e0cebaf62869083cb1`** | **A1:** resposta = `messages_received` (canal e-mail, `reply_at`); **A2:** envios = `email_outbox.sent_at`; "O que fazer" aponta o cano vigiado; comentário corrigido |
| `ob_email_respostas_limites` | `9da026db…` | **`449fc410b7815087a04f43027cb4fa55`** | só o comentário (os valores ficam: 24 h, 400, 48 h, 14–23 h UTC, seg–sex) |
| `ob_alert_motivo` | `c0489bf4…` | **`d7e585e96624d038f5efa6e23bf0b688`** | o 🟢 lê a resposta em `messages_received` |
| `ob_email_health_alerts` | `83fc5bdf…` | igual | a fonte `email` não muda |
| `ob_engine_alerts` | `85efb7fe…` | igual | |

**A1 — a hora de chegada.** No banco, o único escritor de `messages_received` é o `ob_register_inbound`, que grava
`reply_at = now()` na inserção, com `ON CONFLICT (reply_key) DO NOTHING`: `reply_at` é a hora em que a resposta chegou
ao motor. Por isso a sonda usa `reply_at`, não `updated_at` (que difere do `reply_at` em 47 das 605 linhas de e-mail,
por atualizações posteriores feitas fora dessa função). **Índice:** `idx_messages_received_reply_at
(reply_at desc)` já existia, e a tabela tem 981 linhas; nenhum índice novo.

**A2 — o custo dos envios.** Contagem de 48 h: `email_outbox.sent_at` 4–8 ms, `ob_activities` `email_sent` 22–28 ms, os
dois com 1.973 envios. Escolhido `email_outbox`.

**Ensaio (21:51, mesmo instante, desfeito):** fonte `email` com as mesmas chaves e detalhes antes e depois (as 2 do ICP
B), próxima rodada da fonte `email` sem transição, sonda nova 0,5 ms com resposta recente e 11,5 ms no silêncio
(contando envios). **Reprodução exata de 60 dias com a função nova (5.764 pontos, retenção simulada): 0 aberturas.**

**Calibração com as fontes próprias (para a Karime; publicado segue 24 h × 400).** Taxa de resposta medida de 29/09 a
05/11: **0,976%** dos envios (`messages_received` e-mail ÷ `email_outbox`). Maior silêncio de resposta em dia útil,
14h00–23h59 UTC, em 60 dias: **12,8 h** (21/09, segunda), depois 10,2 h (14/09), 9,4 h (26/10) e 8,8 h (03/11).
Reprodução por grade (aberturas em 60 dias) e chance de zero respostas por acaso numa janela de H horas com o volume
exatamente no mínimo, P(0) = e^(−0,00976 × mínimo × H/48):

| H \ mínimo de envios em 48 h | 400 (publicado) | 1.000 | 1.200 |
|---|---|---|---|
| 12 h | 0 aberturas · P(0) 37,7% | 0 · 8,7% | 0 · 5,3% |
| 16 h | 0 · 27,2% | 0 · 3,9% | 0 · 2,0% |
| **24 h (publicado)** | **0 · 14,2%** | 0 · 0,76% | 0 · 0,29% |

Leitura: o histórico não distingue os pares (0 aberturas em todos), porque o volume real ficou sempre bem acima do
mínimo (dia útil com p10 de ~420 envios). P(0) é o pior caso de volume baixo (fim de ano, Thanksgiving): com 400, 1
dia útil em 7 nesse regime daria falso; com 1.000–1.200, menos de 1%. O 12 h fica a 0,8 h do pior silêncio real
(12,8 h, numa segunda em que só não abriu porque o fim de semana não tinha volume). Decisão da Karime (K2 e K5 do
review); trocar é só o corpo de `ob_email_respostas_limites()`.

**Simulação de morte do cano** (745 instantes T0, de hora em hora, de 29/09 00:00 a 30/10 00:00; a partir de T0 nenhuma
resposta chega a `messages_received` e o motor segue enviando; primeiro ponto de 15 min em até 7 dias em que a sonda
abriria):

| H × mínimo | sem aviso | atraso médio | atraso máximo |
|---|---|---|---|
| 12 h × 400 | 0/745 | 32,0 h | 97 h |
| 12 h × 1.000 | 0/745 | 35,9 h | 122 h |
| 12 h × 1.200 | 0/745 | 39,0 h | 122 h |
| 16 h × 400 | 0/745 | 35,4 h | 101 h |
| 16 h × 1.000 | 0/745 | 39,0 h | 125 h |
| 16 h × 1.200 | 0/745 | 42,3 h | 125 h |
| **24 h × 400 (publicado)** | **0/745** | **32,9 h** | **101 h** |
| 24 h × 1.000 | 0/745 | 46,7 h | 133 h |
| 24 h × 1.200 | 0/745 | 51,2 h | 133 h |

Na 1ª versão (envios lidos do alimentador, que morria junto), o review achou 139/745 sem aviso. O atraso longo é o de
morte na sexta à tarde: o aviso sai na terça, quando a janela de 48 h volta a ter envio do motor.

**M2 — suíte** `motor/alertas_06_sonda_respostas.test.sql` (48 asserções, md5 do arquivo
**`6a70cc05e14105efeed6722253fd2a27`**, 24.404 bytes): as fixtures de resposta passam a `messages_received` e as de
envio a `email_outbox` (numa matrícula de teste de campanha `[TESTE 6.0]` pausada); a **30** agora ajusta o
`opened_at` da chave para `t6` e confere o texto inteiro do 🟢 com a resposta de 14/04 16:00 (antes passava com a
fixture do S1); a **17** ficou como "sem envio do motor no fim de semana" e ganhou a irmã **46**; fixtures do A1 e A2 em
janeiro de 2032:
- **45/46 (A2):** o alimentador e as respostas morrem na sexta; segunda 15h ainda não abre, terça 15h abre pelos envios
  do motor, sem nenhum `email.sent` no `email_events`;
- **47 (A1):** `messages_received` mudo há 53 h e o `email_events` recebendo `email.received` a cada 2 h: abre;
- **48 (A1, inverso):** resposta no motor há 1 h e o `email_events` mudo há 7 dias: não abre.

| Rodada | Quando | Placar | Prova |
|---|---|---|---|
| antes de publicar (M0: 06b + suíte na mesma transação) | 21:56 | **48/48** | `query_logs` `MUTANTES alertas_06b · mig md5=bcfe90d8… · suite md5=6a70cc05…` |
| depois de publicar (envelope do arquivo) | 22:06:08 | **48/48** | `[ARQUIVO md5=6a70cc05e14105efeed6722253fd2a27 bytes=24404] PLACAR alertas_06: 48/48` (`raise warning` `ARQUIVO alertas_06 v06b`) |

**Publicação (06b).** `apply_migration` às **21:57:32 UTC**; `statements[1]` = arquivo (`bcfe90d8…`); md5 vivos
`7a813236` / `449fc410` / `d7e585e9`, fonte `email` `83fc5bdf` e detector `85efb7fe` intocados. **Rodada das 22:00**
(o `pg_net` despachou às 22:02): cron 38 `succeeded`, edge **200**, as duas fontes ok, **0 transições**; estado igual
(`campaign_stale` da TP offer e as 2 chaves do ICP B, `last_seen_at` 22:02); 0 linhas novas em `ob_alert_log` desde
21:55. A sonda não abre agora (última resposta registrada às 15:53; silêncio de ~6 h).

**Rollback (06b)** `motor/alertas_06b_rollback.sql` (md5 do arquivo `3ab91158…`; do `create function` ao fim
`095fae9b…`, 6.243 bytes): mesma função de patch com os pares trocados, âncora no md5 da 06b e conferência final.
**Testado às 22:03** num `do` que termina em `raise`: voltou a `e322ef28` / `9da026db` / `c0489bf4`, sonda e fonte
`email` rodando; desfeito, o vivo seguiu na 06b. Depois dele, `alertas_06_rollback.sql` desfaz a 6.0 (testado às 21:10).

**Mutantes** (`motor/alertas_06b_sonda_cano_proprio.mutantes.py`; a 39, md5, cai com qualquer mutante de corpo):

| Mutante | Caíram (além da 39) |
|---|---|
| MA1 respostas de volta ao `email_events` | 04, 05, 18, 19, 30, 31, **47, 48** |
| MA2 envios de volta ao `email_events` | 03, 04, 08, 10, 11, 23, 26–30, **46** |
| MA1m motivo 🟢 lendo o `email_events` | **20, 30** |
| MA1g (guarda) respostas de volta ao `email_events` | a migração aborta: "a sonda ainda lê o email_events" |

**B1** — docs que davam o inbound como coberto pelo ramo 6: `v2/ARQUITETURA-v3-outbound-email.md` (riscos, item 4),
`fase2/webhooks-outbound-events-feed-e-desligamento-n8n.md` (poller desligado; nota nova sobre o alimentador externo do
`email_events`) e `INDEX.md` (warm-up "PARADO desde 28/09"; linha dos alertas). **B2** — fechamento à mão no runbook.
**B3** — conferido: as respostas do warm-up não entram em `messages_received` (em 14–18/09, com 216–278
`email.received`/dia do warm-up no `email_events`, o `messages_received` teve 3–20 por dia); o warm-up voltar não
mascara mais a sonda. **Proposta, não feita:** chave `email_events_parado` (o `outbound_events` recebendo e o
`email_events` parado), à espera da Karime dizer de quem é o alimentador.

### Desvios

1. **Retenção da sonda.** A techspec não a descreve, mas sem ela a chave sumiria às 00h UTC ou no sábado e fecharia
   ⚪ sem a recepção ter voltado. Aberta, fica emitida até chegar resposta; por isso o fechamento real é sempre 🟢 com
   prova, e o ⚪ só aparece se o estado sumir por outro caminho.
2. **Leitura da faixa e da janela de envios.** "Entre 14h e 23h UTC" = `extract(hour) between 14 and 23` (14h00 a
   23h59, como os ramos antigos); "400 envios nas 48 h anteriores a essas 24 h" = `[agora − 72 h, agora − 24 h)`.
3. **Hora de chegada.** ~~A sonda usa `email_events.created_at`~~ — desde a 06b, `messages_received.reply_at`, que é
   a hora em que o `email-inbound` registrou a resposta (review A1).
4. **O ramo `webhook_silent` do `ob_alert_motivo` continua lendo o `warmup_log`** para `email_inbound`. Ficou de
   propósito (patch mínimo); a chave não abre mais, então ele não é chamado. O `ob_alert_digest` segue aceitando a
   fonte `warmup` (vazia), sem efeito.
5. **Runner antigo da 5.0** (`alertas_05_calendario_campanha_parada.mutantes.py`) reaplica a 05b sobre `640a430e`, que
   não existe mais; os mutantes do ramo 8 rodaram pelo `…mutantes_vivo.py` novo.

## Pendências

- **Observação de uma semana real (E2E), até 13/11.** Critério: nenhuma abertura indevida de `email_respostas_mudas`;
  se abrir, conferir se a recepção parou de fato. Consultas:

  ```sql
  -- 1) transições da sonda (esperado: nenhuma, ou uma explicada por atraso/queda real da recepção)
  select ts, transition, severity, left(detail, 200) as detalhe, motivo_classe, motivo
    from ob_alert_log where alert_key = 'email_respostas_mudas' order by ts;
  -- 2) a margem do dia: maior silêncio de resposta dentro da faixa (dia útil, 14h–23h59 UTC), por dia
  with p as (select t, (select max(reply_at) from messages_received
                         where channel = 'email' and reply_at < t) as ultima
               from generate_series(date_trunc('hour', now() - interval '7 days'), now(), interval '15 minutes') t
              where extract(isodow from t at time zone 'UTC') between 1 and 5
                and extract(hour from t at time zone 'UTC') between 14 and 23)
  select (t at time zone 'UTC')::date as dia, round(max(extract(epoch from t - ultima) / 3600)::numeric, 1) as max_silencio_h
    from p group by 1 order by 1;
  -- 3) nenhum agendamento do warm-up de alerta e a fonte warmup vazia
  select (select count(*) from cron.job where jobname = 'warmup_health_alert' or command like '%warmup-alert%') as crons,
         (select count(*) from ob_alert_state where source = 'warmup') as estado;
  ```
- **Suítes da 3.0 e da 4.0** prendem o md5 de `ob_email_health_alerts` (`08bcde6d`) e de `ob_alert_motivo`: as
  asserções de md5 delas passam a cair por construção desde a 6.0 (a da 3.0 já caía desde a 5.0 no motivo). Atualizar
  os esperados ao rodar todas as suítes na 7.0.
- **Cron 36 `warmup_tick`** (`1,11,21,…,51 11-23 * * 1-5`, edge `warmup-send`) continua ativo, embora o warm-up não
  envie desde 28/09. Fora do escopo da 6.0 (só o alerta saiu); fica para a Karime decidir.
- ~~Limite da sonda~~: resolvido na 06b — a sonda lê `messages_received` (o `email-inbound`).
- **Decisões da Karime** (números em *Ajustes do review*) — **respondidas em 09/11/2026:**
  - K2, mínimo de envios: **fica 400** (1.000 deixaria o aviso de quebra real ~14 h mais lento em média; tabela de
    morte do cano acima). Nada muda em produção.
  - K5, horas sem resposta: **fica 24 h**.
  - K3, alimentador externo do `email_events`: **é da Karime e fica**; o aviso `email_events_parado` vira a tarefa 8.0.
  - K4, cron 36: **desagendado** pela migração `alertas_06c_desagendar_warmup_tick` (`20261109131833`, 09/11 13:18 UTC, `statements[1]` `083a2da4…` = arquivo; religar =
    `motor/alertas_06c_rollback.sql`).
- **Suítes da 3.0 e da 4.0:** marcar no cabeçalho "md5 esperado desatualizado desde a 6.0" ao rodá-las na 7.0 (B4).

## Critérios de sucesso

- Reprodução de 60 dias: no máximo 2 aberturas em 60 dias com o par escolhido, cada uma explicada: ✅ **0
  aberturas** com as fontes próprias (06b). A 1ª versão abria 1 vez, em 08/10, pelo alimentador externo parado, não
  pelo recebimento (review A1).
- Simulação (fixture sem `email.received` e com volume de envio) abre; com uma resposta, fecha "respostas voltaram":
  ✅ asserções 27–31 (reconcile de ponta a ponta) e 20.
- O detector do motor não tem mais os ramos 6 e 9; os demais mantêm o md5: ✅ asserções 34–38 e a guarda da migração;
  prova reversa `4274e8ef`.
- Nenhum cron do warm-up de alerta agendado; nenhuma linha `source='warmup'` em `ob_alert_state`: ✅ asserções 42–43 e
  conferência depois da publicação.

## Testes da tarefa

- [x] Testes unitários: bordas do par escolhido (envios mínimos e horas sem resposta); fim de semana não abre.
- [x] Testes de integração: suíte `motor/alertas_06_sonda_respostas.test.sql`, com abrir, fechar e a prova de md5
  (44/44 antes e depois de publicar; 10 mutantes de comportamento e 2 de guarda).
- [ ] Testes E2E: observação de uma semana real sem abertura indevida. — **pendente** (até 13/11).

## Arquivos relevantes

- `motor/alertas_03_fonte_email_bounce.sql` (fonte `email`), `motor/alertas_05_calendario_campanha_parada.sql`
  (corpo-base do patch)
- `fase2/warmup_health_alerts.sql`, `fase2/ALERTAS-MOTOR-RUNBOOK.md`
- novos: `motor/alertas_06_sonda_respostas.sql`, `.test.sql`, `.mutantes.py`, `.ensaio.sql`, `.reproducao.sql`,
  `motor/alertas_06_rollback.sql`
