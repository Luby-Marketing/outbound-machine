# Tarefa 5.0: Calendário de envio e regras de campanha parada

**Status:** no ar — observação do fim de semana pendente (publicada em 06/11/2026 19:17 UTC; ajustes do review
publicados às 20:19 UTC, `alertas_05b_review_ajustes`; decisão K1 — "uma janela + 1 h" — às 20:56 UTC,
`alertas_05c_limite_janela_mais_1h`; ver *Ajustes do review*, *Decisão K1* e *Pendências*)

## Visão geral

Fazer "campanha sem envio" (ramo 8), "fila vencida sem envio" (ramo 14) e "remetente inativo com fila" (ramo 5)
só abrirem quando há algo a fazer. Isso acaba com:

- os alertas de sábado;
- o "parada" da campanha que só espera um prazo ou o passo `end`;
- o "recuperado" quando a janela fecha;
- o susto logo depois de reativar uma campanha;
- a fila contada em campanha pausada.

O caso real que hoje só o ramo 8 pega (laço de reagendamento, como na Auto Lenders) continua coberto. As
campanhas de 7 dias ficam como estão (decisão de 05/11): é o alerta que passa a saber em que dias o motor envia.
Cobre RF-16 a RF-20.

<skills>
### Conformidade com skills

- `outbound-campaigns:motor-outbound-base` → `contrato-motor.md` (tipos de passo, `ob_in_window`, verdade de
  envio).
- `supabase-postgres-best-practices`.
- Agente `.claude/agents/task-reviewer.md`.
</skills>

<requirements>
- `ob_motor_dias_envio(p_canal)` lê o 5º campo do agendamento de `ob_tick_email` e `ob_tick_linkedin` em
  `cron.job` (aceita `*`, `a-b` e listas). Se não conseguir ler, usa seg–sex e emite `raise warning`, nunca
  falha calado.
- `ob_motor_horas_envio(p_campaign_id, p_desde, p_ate)` dá as horas na interseção da janela da campanha
  (`timezone`, `active_days`, `start_hour`–`end_hour`) com os dias UTC em que o tick dos canais dela roda. Lookback
  máximo de 7 dias.
- **Ramo 8:** campanha `active`; matrícula viva cujo próximo passo é de envio, com `next_run_at <= now()+15 min`;
  relógio em `greatest(last_dispatch_at, desde do status ativo)`; abre com horas de envio ≥ duração de uma janela.
- **Ramo 14:** os predicados de hoje, mais horas de envio desde a abertura da janela de hoje ≥ 3, mais o relógio
  da reativação, mais **retenção**: chave já aberta, campanha `active` e nenhum envio real desde `opened_at` →
  continua emitida fora das horas de envio.
- **Ramo 5:** só matrícula viva de campanha `active`; o detalhe nomeia até 3 campanhas.
- `ob_alert_motivo` ganha "sem envio pendente" e "cadência terminou" para os ramos 8 e 14.
- **Patch âncora-aborta** sobre o corpo vivo de `ob_engine_alerts` (md5 conferido no início). Os ramos não tocados
  ficam byte a byte iguais, provado por recorte e md5.
- **Custo:** o detector do motor não pode ficar mais lento no pico do que antes da tarefa (medir antes e depois
  pelo `pg_stat_statements` do wrapper). Se `ob_motor_horas_envio` passar de ~300 ms, trocar fatias por
  interseção de intervalos por dia.
</requirements>

## Subtarefas

- [x] 5.1 Medir o custo do detector no pico (baseline) e registrar o md5 vivo. — md5 vivo `e3d4dba64da9901519fe4bf9e8af90ee`
  (19 ramos) conferido às 18:23 UTC; `ob_alert_motivo` `e8b32cf47efdad1c90394c48806daf76`. Wrapper
  `ob_alert_reconcile_engine_v2` no `pg_stat_statements`: 55 chamadas desde a v18, média **10.703 ms**, máx.
  **19.729 ms**, mín. 1.622 ms (total 588.666 ms às 19:11). Detector sozinho, banco calmo: 1,3–1,5 s (7,0 s a frio).
- [x] 5.2 `ob_motor_dias_envio` e `ob_motor_horas_envio`, com suíte própria (inclui domingo 19h–22h em NY = segunda
  em UTC e virada de horário de verão). — interseção de intervalos por dia desde o início (não fatias): 9 janelas ×
  9 dias UTC no pior caso; custo por chamada na casa de 1–3 ms. Asserções 01–16 da suíte.
- [x] 5.3 Reescrever os ramos 5, 8 e 14 no patch âncora-aborta, com prova de md5 dos demais ramos.
- [x] 5.4 Ensaio: rodar o detector novo e o vivo no mesmo instante e explicar cada diferença.
- [x] 5.5 Reprodução aproximada: passar as aberturas de 30 dias de `ob_alert_log` (65 do ramo 8, 37 do 14) pelos
  filtros novos e contar quantas sobrevivem, com o motivo de cada descarte.
- [~] 5.6 Publicar, medir o custo no pico e observar um fim de semana inteiro (sábado e domingo sem alerta de
  calendário para campanha sem problema). — **publicado**; custo das primeiras rodadas medido; **fim de semana de
  07–08/11 pendente** (consultas prontas abaixo).
- [x] 5.7 Espelhar em `motor/alertas_05_calendario_campanha_parada.sql`; atualizar
  `motor/ob_engine_alerts_campanha_parada.sql` (detector vivo), runbook e INDEX (novo md5).

## O que foi feito

### Objetos

| Objeto | md5 de `prosrc` | O que é |
|---|---|---|
| `ob_motor_dias_cron(text)` | `51b56a884735231ceee1cdd021b8429d` | parser do 5º campo do cron (`*`, `a`, `a-b`, listas, `/n`; 7 = domingo); `NULL` se não entender |
| `ob_motor_dias_envio(text)` | `d2177863392e2e30e05113af6d051c97` | dias UTC do `ob_tick_<canal>` em `cron.job`; seg–sex + `raise warning` com a causa (leitura falhou ≠ nome ausente/duplicado ≠ tick desligado ≠ formato) |
| `ob_motor_canais_campanha(uuid)` | `05c063e9c11906efeb1d49162d2b3b21` | canais da sequência ativa; sem passo de envio, os dois |
| `ob_motor_horas_janela(...)` | `ccacf008ac7ca64488448ce4a3861525` | a conta pura (janela local × dias UTC do tick, lookback de 7 dias) |
| `ob_motor_horas_envio(uuid, timestamptz, timestamptz)` | `c610dbf2ed404155f3353011bb0fddd9` | a mesma conta para uma campanha |
| `ob_motor_pendente_ate(uuid)` | `bd228dabecb1acca2f80b7cac6b0f78f` | limite de vencimento de "envio pendente" |
| `ob_motor_envios_pendentes(uuid)` | `cacba3962c52e6f3aaec10e31d6e23cf` | matrículas com envio pendente (fonte única do ramo 8 e do motivo) |
| `ob_alert_motivo(...)` | `e8b32cf4…` → **`a69594bea67d5766d7a4d68dc4cf62d7`** | patch âncora-aborta: "sem envio pendente" usa `ob_motor_envios_pendentes` |
| `ob_engine_alerts()` | `e3d4dba6…` → **`640a430e81df940e65617a08a8463735`** | patch âncora-aborta dos ramos 5, 8 e 14 |

As 7 `ob_motor_*` são só leitura e só `service_role` (asserção 46). O detector segue `SECURITY DEFINER`,
`volatile`, `search_path=public`, mesmo dono e mesmos grants (conferido pela própria migração antes e depois).

### Decisões tomadas na execução (desvios do texto da techspec)

1. **"Envio pendente" não é só `next_run_at <= now()+15 min`.** Medido no banco às 18:25: com a janela fechada o
   `ob_tick` estaciona o e-mail em `ob_next_sending_day(0, …)` (próxima abertura), e o ramo fecharia toda noite com
   "sem envio pendente" e reabriria de manhã. E o LinkedIn reagenda **a mesma mensagem** a cada 2 h enquanto o
   convite não é aceito (e a cada 6 h enquanto o prazo `content.days` não vence): numa campanha só esperando aceite,
   ~12% das matrículas estão sempre "vencendo nos próximos 15 min". A techspec abriria nesse caso (era o caso real
   do Networking BR nos EUA – Tiago, 4 aberturas em outubro). Por isso `ob_motor_envios_pendentes` = passo de envio
   vencendo até agora + 15 min (com a janela fechada, até a próxima abertura + 15 min), **fora** a espera de aceite
   e o prazo em dias — as duas regras copiadas do `ob_tick` (gate de aceite e "D+1 / wait_days no fuso do mercado
   do sender"). RF-17 pede exatamente isso. Fonte única, usada pelo ramo 8 e pelo `ob_alert_motivo`.
2. **A retenção do ramo 14 vale também nas 3 primeiras horas da janela seguinte**, não só "fora das horas de envio".
   Sem isso a chave fecharia ⚪ às 9h de segunda (a regra ainda não é avaliável) e reabriria às 12h — duas mensagens
   para o mesmo problema. RF-18 diz "até a próxima janela mostrar se voltou". Asserção 32 e mutante M4.
3. **O ramo 5 deixou de ler `ob_sender_health`** (que calcula `ob_li_budget` de toda conta): lê `li_senders` /
   `email_senders` com a mesma regra de "inativo". Mesma chave. 530 ms → 11 ms.
4. **Detalhes novos**, todos sem dado de lead: o 8 diz as horas de envio sem envio, o limite (uma janela) e desde
   quando ("último envio em" / "ativa desde", em UTC); o 14 diz "PARADA há Nh de janela de envio" ou, retido, "fora
   do horário de envio: o aviso segue aberto até a próxima janela mostrar se a campanha voltou a enviar"; o 5 diz
   quantas pessoas e até 3 campanhas. O título do 8 passou a "Campanha sem envio" (sem "há >26h"). Chaves abertas
   antes guardam o título antigo (o reconcile só reescreve o título quando a severidade muda).
5. **`ob_alert_motivo` já tinha "sem envio pendente" e "cadência terminou"** (vieram na 2.0); o que mudou foi a
   pendência, e o texto ganhou "um aceite" ("só aguarda um prazo, um aceite ou o fim da cadência").

### Prova dos ramos não tocados (5.3)

Na própria migração (aborta se qualquer uma falhar) e de novo na suíte (asserção 44):

- md5 do corpo vivo `e3d4dba6…` conferido antes;
- os três trechos recortados por posição e conferidos por md5 antes da troca: ramo 5 `7d930783…`, ramo 8
  `cfd3fd00…`, ramo 14 com o cabeçalho de comentário `d0444eb4…`;
- **prova reversa**: trocar os três trechos novos pelos antigos devolve `e3d4dba6…`;
- 19 peças no `split` por `E'\n  union all\n'`; as **15 peças sem trecho trocado** (1–4, 6, 7, 9–12, 15–19, incluído
  o ramo 19 do cold call `fd262020…`) com o md5 de antes; a peça 13 (eng_stale) idêntica até o cabeçalho do 14, e o
  texto depois do ramo 14 idêntico ao de antes.

### Suíte e mutantes

- `motor/alertas_05_calendario_campanha_parada.test.sql` (md5 do arquivo `2aa0274b8a30fb6803db93bb9d23773e`, 30.514
  bytes): **46/46** antes de publicar (rodada junto da migração na mesma transação, md5 da migração rodada
  `55f153af0cd974898663fcd1372ef8d5` = arquivo) e de novo depois de publicar (ver *Publicação*). Cobre: dias do cron,
  horas (sábado/domingo, domingo 19h–22h NY = segunda UTC, sexta 19h–22h NY = sábado UTC, 5 × 7 dias, horário de
  verão de 01/11, lookback), canais, pendência (laço, end, prazo, aceite, prazo em dias), e como fixture cada falso
  positivo documentado — sábado/domingo, TP email esperando `end`, abertura de janela da Partner Network, reativação
  (8 e 14), matrícula de campanha pausada no `sender_stuck` — e o verdadeiro positivo (laço de reagendamento), a
  retenção (janela fechada, 3 primeiras horas, fim com envio, fim com pausa, fim quando volta a ser avaliável), os
  motivos de fechamento e a forma do detector.
- `motor/alertas_05_calendario_campanha_parada.mutantes.py` (gera o runner; `--fatia a b`): **15/15 mutantes
  mortos**, M0 46/46 nas duas rodadas (M1–M8 e M9–M15). Cada mutante mata pelo menos uma asserção que não é de md5.

| Mutante | Caíram |
|---|---|
| M1 pendência sem limite de horário | 19, 24, 40 |
| M2 sem a espera de aceite | 20, 27 |
| M3 ramo 8 sem o relógio da reativação | 25 |
| M4 avaliável sem as 3 horas da janela de hoje | 32 |
| M5 retenção mesmo com a regra avaliável | 33 |
| M6 retenção ignora envio depois da abertura | 34 |
| M7 ramo 14 sem o relógio da reativação | 30 |
| M8 ramo 5 conta campanha pausada | 36, 37 |
| M9 dias do cron sem 7 = domingo | 03 |
| M10 horas sem os dias do tick | 07, 09, 13 |
| M11 lookback de 30 dias | 12, 13 |
| M12 motivo sem a pendência nova | 39, 40 |
| M13 pendente_ate sem a próxima abertura | 17, 18, 26 |
| M14 sem a espera de prazo em dias | 20, 27 |
| M15 ramo 8 sem o limite de uma janela | 25 |

Limite: o caminho de **falha** de `ob_motor_dias_envio` (seg–sex + warning) não tem asserção — provocá-lo exigiria
mexer no `cron.job` dos ticks, que é proibido; hoje o valor de fallback é igual ao real (`1-5`). Fica por leitura de
código.

### Ensaio 5.4 (06/11 19:10:47 UTC, sem gravar, migração do arquivo `55f153af…`)

Detector vivo copiado para `pg_temp`, migração aplicada na mesma transação, os dois rodados alternados:

| | vivo | novo |
|---|---|---|
| Linhas | 2 | 1 |
| Tempo (3 rodadas) | 1.494 · 1.344 · 1.336 ms | 917 · 888 · 896 ms |
| Ramo 5 | 530 ms | 11 ms |
| Ramo 8 | 192 ms (2 linhas) | 84 ms (1 linha) |
| Ramo 14 | 53 ms | 214 ms |

Diferenças, uma a uma:

- **`campaign_stale` · Talent Pool US (offer)** — **continua aberto**, com detalhe novo: "13h de janela de envio sem
  nenhum envio (limite: uma janela, 9h) · último envio em 05/11 14:23 UTC · 94 pessoa(s) com envio pendente". Por
  quê: o último envio real foi a mensagem de 05/11 14:23 UTC (09:23 em NY); de lá até agora são 8,6 h de janela na
  quinta + 4,4 h na sexta = 13 h de envio, mais que uma janela (9 h). E há envio pendente de verdade: **92 convites**
  com o próximo passo `linkedin_invite`, todos vencendo nos próximos minutos, e o último convite saiu em 03/11 —
  conferido às 18:4x: as 5 contas dessas matrículas estão com `flag='ok'` e o limite do dia e da semana sobrando
  (15/15 a 30/30 por dia). É o desenho do laço de reagendamento (o tick devolve o convite a cada poucos minutos sem
  enviar), o verdadeiro positivo que o ramo 8 existe para pegar. As outras ~600 matrículas são mensagens esperando o
  aceite do convite e não contam (com a regra da techspec, sem a exceção de aceite, seriam 131 "pendentes"). Não
  mexi na campanha. O título guardado no estado continua "Campanha sem envio há >26h" (só muda com a severidade).
- **`campaign_stale` · Talent Pool US (email)** — **fecha** na 1ª rodada depois de publicar, ⚪ Encerrado: "Sem envio
  pendente: quem segue na campanha só aguarda um prazo, um aceite ou o fim da cadência." É o falso positivo
  documentado (as 165 matrículas vivas esperando o passo `end`; aberto desde 04/11 23:00). **Uma mensagem ⚪ no
  canal.**
- Ramos 5 e 14: nada aberto nem a abrir agora, nos dois.

### Reprodução 5.5 (aberturas de 06/10 22:00 a 05/11 22:00 UTC)

Arquivo: `motor/alertas_05_calendario_campanha_parada.reproducao.sql` (só leitura; a conta é a do arquivo, em
`pg_temp`). Deduplicadas por chave e minuto: **63 do ramo 8 e 37 do 14** (a contagem de 05/11, 65/37, foi feita
noutro instante; a janela de 30 dias andou). Pendência e status visto não têm histórico: entram por evidência, caso
a caso.

| Ramo | Aberturas | Descartadas pelo calendário | Descartadas por evidência | Sobrevivem |
|---|---|---|---|---|
| 8 `campaign_stale` | 63 | **44** — todas de sábado/domingo (UTC): menos de uma janela de horas de envio desde o último envio (sexta e o fim de semana somam 0,0–9,98 h, sempre < janela) | **8** — TP email 15/10 (reativação, `contexto-e-decisoes.md`); TP email 28/10 e 04/11 (esperando o `end`; depois de 28/10 só 3 envios em 7 dias); Graco 13/10 (cadência terminando: a última matrícula fechou em 14/10 13:00); Networking BR nos EUA – Tiago 08/10, 14/10, 27/10 e 29/10 (LinkedIn só com mensagem nos 7 dias antes e depois, nenhum convite: espera de aceite; terminou em 160 expiradas por convite não aceito) | **11** |
| 14 `campaign_starved` | 37 | **26** — 20 de fim de semana (fora das horas de envio: o tick não roda no sábado/domingo UTC) e 6 na abertura da janela (ICP4 07, 08, 09 e 23/10, ICP1 23/10, TP offer 23/10, todas às 13:00 UTC = 9h em NY, com 0 h de janela no dia) | **1** — TP email 15/10 (reativação) | **10** |

Sobreviventes (21): ramo 8 — SFS 07/10, LoansOps A 07/10, LoansOps B 07/10, Money20/20 Advisory 07/10, Graco 09/10,
PN ICP5 21/10 (verdadeiro positivo: 16 dias sem envio, 61 matrículas com envio pendente até hoje), PN ICP6 22/10,
Credit OS 22/10, PN ICP3 27/10 e 29/10, PN ICP2 28/10; ramo 14 — PN ICP3/ICP4/ICP5/ICP6 09/10, PN
ICP1/ICP3/ICP4/ICP5/ICP6 30/10 18:00 e TP offer 30/10. Nenhuma em sábado ou domingo. Nenhuma retenção juntou
aberturas (as reaberturas do mesmo dia eram de chaves cuja 1ª abertura já caiu no calendário).

**Média: 21 aberturas em 22 dias úteis = 0,95 por dia útil** (meta ≤ 1). Antes: 100. A conta é conservadora: nas
sobreviventes de e-mail a pendência não pôde ser provada (SFS, LoansOps, Money20/20, Graco 09/10 e Credit OS
mandaram um lote por dia na abertura da janela e pularam um dia; sem histórico de matrícula não dá para dizer se
era prazo ou travamento), então contei como abertura.

Observação para a Karime (sem mudança de limiar): em 30/10 18:00 cinco campanhas da Partner Network abriram o 14
juntas — uma causa só (contas compartilhadas). Agrupar por conta tiraria 4 das 21; fica como proposta para a 7.0.

## Publicação (5.6)

| Quando (UTC) | O quê | Resultado |
|---|---|---|
| 06/11 19:17:28 | `apply_migration` `alertas_05_calendario_campanha_parada` (version **`20261106191728`**) | `statements` com 1 elemento, md5 **`55f153af0cd974898663fcd1372ef8d5`** (38.102 bytes) = arquivo; md5 de `prosrc` de todas as funções iguais aos do ensaio; atributos do detector iguais (`secdef`, `v`, `search_path=public`, grants `postgres`/`service_role`) |
| 19:18 | suíte do arquivo contra o banco (envelope com md5) | **46/46**, arquivo `2aa0274b…` (30.514 bytes) |
| 19:20 | espelho do detector reconstruído localmente | corpo 684c0890 (git) + emenda do 014 = `e3d4dba6…`; + trechos do arquivo = **`640a430e…`** = banco |
| 19:30 | 1ª rodada do cron 38 com o detector novo | **200**; fonte `engine` 1 transição: **⚪ Encerrado `campaign_stale` Talent Pool US (email)**, "Sem envio pendente: quem segue na campanha só aguarda um prazo, um aceite ou o fim da cadência." — postada (`posted_at` 19:30:10.999, Discord 204), exatamente a prevista no ensaio; fonte `email` 0 transições. Fica aberto só o `campaign_stale` da Talent Pool US (offer), detalhe "14h de janela de envio sem nenhum envio…" |

**Custo do wrapper no pico (`pg_stat_statements`).** Retrato antes: 55 chamadas, 588.666 ms (média 10.703 ms, máx. 19.729
ms). Às 19:32: 57 chamadas, 602.364 ms — as rodadas das 19:15 (detector antigo) e 19:30 (novo) somaram 13.698 ms,
média 6.849 ms, abaixo da média do dia. Na rodada das 19:30 o RPC da fonte `engine` começou às 19:30:01,1 e o post
saiu às 19:30:11,0, então ele levou **menos de 9,9 s** com o banco no pico (a média de antes era 10,7 s). Uma rodada
só não decide; a medida firme é o ensaio no mesmo instante (−33%, 1,34 s → 0,89 s, ramos 5 −519 ms, 8 −108 ms,
14 +161 ms). A medição de 2 semanas é da 7.0; o retrato para subtrair é **57 chamadas / 602.364 ms às 19:32**.

## Ajustes do review (06/11, `5_task_review.md`: aprovado com ajustes)

Migração **`alertas_05b_review_ajustes`** (version **`20261106201937`**), patch âncora-aborta sobre o estado publicado
da 05 — aborta se qualquer um destes md5 de `prosrc` não for o vivo: detector `640a430e…`, `ob_alert_motivo`
`a69594be…`, `ob_motor_dias_envio` `d2177863…`, `ob_motor_horas_envio` `c610dbf2…`, `ob_motor_envios_pendentes`
`cacba396…`.

| Ponto | O que mudou |
|---|---|
| **A1** (bug) | Ramo 8 e o 🟢 do `ob_alert_motivo` medidos **por tipo de envio pendente** (e-mail → `email_sent`; convite → `li_invite_sent`; mensagem/inmail → `li_message_sent`; visita, curtida, comentário): o relógio de cada tipo é o último envio **daquele tipo** (piso no `desde` do status `active`). O detalhe diz o tipo ("envio parado: convites (92 pendente(s), 30h de janela de envio sem enviar, limite 10h, último em 03/11 20:13 UTC)") e o 🟢 "A campanha voltou a enviar o que estava parado." só sai com envio de um tipo listado ali (`ob_motor_envio_parado_voltou`). A retenção do ramo 14 termina pela mesma regra. Em 19:45 a TP offer tinha fechado 🟢 por UMA mensagem de convite antigo aceito, com os 92 convites ainda em laço — era o relógio por campanha. |
| **M2** | Pendência alinhada ao `ob_tick` vivo (md5 `066a986c…`, preso pela asserção 18): `DISTANCE_1` é 1º grau; prazo em dias só em mensagem/inmail; matrícula sem `li_outbox` conta prazo a partir de agora (o tick cria a linha); LinkedIn pendente até agora + 50 min (sondagem de 45 min fora da janela). Horas do LinkedIn na **janela do mercado da conta** (`li_market_config`; `us` = 9–19 NY, não 9–18), `ob_motor_horas_envio_canal`. Runbook corrigido. |
| **B1** | Janela da campanha < 3 h: o 14 nunca fica avaliável (não abre; chave aberta fica retida até envio do tipo ou ⚪). Documentado no runbook. |
| **B2** | `ob_motor_dias_envio`: fallback seg–sex testado numa cópia em `pg_temp` (cron ilegível, hora/dia do mês/mês restritos), e `raise warning` se `cron.timezone` não for GMT/UTC (asserções 07–11). |
| **B3** | Fixture com remetente de e-mail no ramo 5 (caixa real pausada, só pela FK; nada gravado). |
| **B4** | `motor/alertas_05_rollback.sql`: volta detector a `e3d4dba6…` e motivo a `e8b32cf4…` (aceita detector da 05b ou da 05), com os trechos embutidos, md5 de chegada, atributos e grants conferidos. Simulado localmente (05 → 05b → volta = `e3d4dba6`) e testado no banco numa transação desfeita (ver abaixo). |
| **B5/B6** | Runbook: ">26h" substituído; texto de "um lote por dia" (abre no dia seguinte, na hora do último envio da véspera). Suíte antiga `ob_engine_alerts_campanha_parada.test.sql` marcada HISTÓRICA no cabeçalho. |
| **K1** | **Limiar não mudou.** "Uma janela" agora mora num lugar só: `ob_motor_limite_sem_envio(p_janela_horas)` = `select p_janela_horas`; "uma janela + 1 h" = trocar o corpo para `select p_janela_horas + 1`. Números das duas margens abaixo — decisão da Karime. |

**md5 de `prosrc` (antes → depois).** `ob_engine_alerts` `640a430e81df940e65617a08a8463735` → **`4274e8ef1a53cdb82778795690e891f6`**
(40.608 caracteres; prova reversa: trocar `r8b`/`r14b` de volta dá `640a430e`; as 16 peças sem trecho trocado com o md5
de antes; peças 8, 13 e 14 mudam). `ob_alert_motivo` `a69594be…` → trecho do resolvido (`daa60658…`) trocado pelo do
tipo. Reescritas: `ob_motor_envios_pendentes`, `ob_motor_horas_envio`, `ob_motor_dias_envio`. Novas:
`ob_motor_tipos_envio`, `ob_motor_limite_sem_envio`, `ob_motor_pendentes_por_tipo`, `ob_motor_horas_envio_canal`,
`ob_motor_envio_parado_voltou`. `statements[1]` da migração = md5 **`5069f2d9cd4183539d1509f2f2cd9f34`** (44.107 bytes) = arquivo.

**Suíte** `alertas_05_calendario_campanha_parada.test.sql` reescrita: **64/64** contra o banco depois de publicar
(fixtures novas: C12 laço de convite + mensagem enviada há 10 min; C13 multicanal; CD 1º grau/prazo/sem `li_outbox`;
CM janela do mercado 9–19 NY = 10 h; C9d retenção com envio de outro tipo; B2 fallbacks em `pg_temp`; B3 e-mail no
ramo 5; 18 pino do `ob_tick`; 59/60 md5 das peças; 62 = 12 funções `ob_motor_*`).

**Mutantes** (`.mutantes.py`, aplicados sobre a 05b): **17/17 mortos**, M0 64/64.

| Mutante | Caiu em |
|---|---|
| M1 pendência sem limite de horário | 25, 32, 52 |
| M2 sem a espera de aceite | 26, 35 |
| M3 ramo 8 sem o relógio da reativação | 33 |
| M4 avaliável sem as 3 h da janela de hoje | 42 |
| M5 retenção com a regra avaliável | 43 |
| M6 retenção ignora envio do tipo parado | 45 |
| M7 ramo 14 sem o relógio da reativação | 40 |
| M8 fallback de `dias_envio` quebrado | 08, 09 |
| M9 LinkedIn na janela da campanha | 22 |
| M10 `DISTANCE_1` não é 1º grau | 28 |
| M11 🟢 com qualquer envio (relógio por campanha) | 56 |
| M12 prazo em dias em qualquer passo LinkedIn | 28 |
| M13 sem `li_outbox` não segura o prazo | 28 |
| M14 ramo 8 sem o limite de uma janela | 33, 37 |
| M15 ramo 8 com relógio por campanha (A1) | 36, 37, 57 |
| M16 "voltou" com qualquer tipo (A1) | 44, 56 |
| M17 pendência LinkedIn em 15 min | 36 |

Os 15 mutantes da 05 (calendário puro e ramo 5) rodaram às 19:03–19:07; essas peças não mudaram (asserções 60 e 63).

**Ensaio 05b (20:17 UTC, mesmo instante, sem gravar).** Única diferença entre vivo e novo: o `campaign_stale` da
**Talent Pool US (offer)** volta a ser emitido — "envio parado: convites (92 pendente(s), 30h de janela de envio sem
enviar, limite 10h, último em 03/11 20:13 UTC)". Estado do motor antes: nenhuma chave aberta (o 🟢 das 19:45). Tempo
do detector (3 execuções): vivo 1.594/1.428/1.104 ms, novo 1.465/1.259/1.144 ms.

**Reprodução 5.5 refeita dos dois lados, para as duas margens** (aberturas de 06/10 22:00 a 05/11 22:00 UTC, 22 dias
úteis). Lado A — **o que some**: das 63 aberturas antigas do ramo 8, 44 de fim de semana e 8 por evidência (as mesmas
da primeira reprodução); ramo 14 inalterado (10 sobrevivem, nenhuma abertura nova). Lado B — **o que aparece**: o
relógio por tipo pode abrir onde o antigo (por campanha) não abria; sem histórico de pendência, é contado por
intervalos sem envio de cada tipo com a campanha `active`:

| | uma janela (vivo) | uma janela + 1 h |
|---|---|---|
| intervalos fechados por tipo que passam o limite, abertura nova | 13 | 7 |
| idem, com abertura antiga no mesmo período | 17 (15 sem a reativação e o `end` da TP email) | 17 (15) |
| intervalos em aberto, com pendência e campanha ativa | 3 (PN pausada 04/11 14:07; Wagner pausada 06/10) | 2 |
| descartados: só mensagens (espera de aceite) | 23 | 22 |
| descartados: tipo que terminou (sem pendência depois) | 18 | 18 |
| **limite superior** (ramo 8 + 10 do ramo 14) | 31 + 10 = **41 → 1,86/dia útil** | 24 + 10 = **34 → 1,55/dia útil** |
| **limite inferior** (antigas que sobrevivem + `sender_stuck` + 14) | **28 → 1,27/dia útil** | **27 → 1,23/dia útil** |

**A meta de ≤ 1 abertura por dia útil não fecha em nenhuma das duas margens, nem no limite inferior** (o 0,95 da
primeira reprodução usava o relógio por campanha, que escondia tipos parados — é o defeito A1). A diferença entre as
margens é pequena (0,04 no inferior, 0,31 no superior): mais da metade das aberturas são de tipos parados de verdade
(convite em laço, e-mail sem caixa), não de lote atrasado. Não mudei limiar (K1). O agrupamento por conta (30/10 18:00,
cinco campanhas da Partner Network juntas) continua como proposta para a 7.0.

**Publicação (05b).** `apply_migration` às **20:19:37 UTC** (fora de :00/:15/:30/:45). Suíte pós-publicação 64/64;
atributos do detector e do motivo iguais (`secdef`, `v`, `search_path=public`, grants `postgres`/`service_role`).
Retrato do wrapper para subtrair: **60 chamadas / 611.339 ms às 20:19:58**. 1ª rodada do cron 38 depois: ver abaixo.

**1ª rodada do cron 38 depois da 05b (20:30 UTC).** Job `succeeded`, edge **200** (20:30:00,3). Fonte `engine` 1 transição:
**🔴 aberto `campaign_stale` Talent Pool US (offer)** às 20:30:01,6, "envio parado: convites (92 pendente(s), 30h de janela
de envio sem enviar, limite 10h, último em 03/11 20:13 UTC)" — postado (`posted_at` 20:30:03,6), exatamente o do
ensaio. Nenhuma outra fonte transicionou. Estado do motor: só essa chave aberta. Custo da rodada: 61 chamadas /
612.953 ms (+1.614 ms sobre o retrato das 20:19:58). md5 vivos depois: detector `4274e8ef…`, `ob_alert_motivo`
**`7a8577167bb18d7e0004a45dbfc735c6`**.

**Rollback testado no banco (20:32 UTC)**, `alertas_05_rollback.sql` (md5 `b7a267b1…`) executado dentro de um `do`
que termina em `raise`: antes detector `4274e8ef` / motivo `7a857716`; depois **`e3d4dba6` / `e8b32cf4`** (os de antes
da 5.0), sem erro de âncora nem de atributo; desfeito pelo `raise` e conferido que o vivo continua `4274e8ef` / `7a857716`.

## Decisão K1 da Karime (06/11): limite do ramo 8 = "uma janela + 1 h"

A Karime respondeu "Janela + 1 h". Aplicado numa migração própria, para o rollback ficar separado do resto:

| | |
|---|---|
| Migração | `alertas_05c_limite_janela_mais_1h` (`20261106205625`), `statements[1]` md5 **`e984bce6212115b89953708b855e2829`** = `motor/alertas_05c_limite_janela_mais_1h.sql` (4.118 car.) |
| Função | `ob_motor_limite_sem_envio(numeric)`: `select p_janela_horas` → **`select p_janela_horas + 1`**; md5 `1cd86005660318bea553314585d87b91` → **`ee20aee4096e228bed32bdcdedfa7829`**. Patch âncora-aborta no md5 vivo, prova reversa, atributos e grants iguais (`{postgres=X, service_role=X}`, `immutable`, `search_path=public`); comentário da função atualizado ("Decisão K1 da Karime em 06/11/2026: uma janela + 1 h") |
| Ensaio (20:55, mesmo instante) | único efeito ao vivo: o detalhe do `campaign_stale` da Talent Pool US (offer) passa de "limite 10h" para "limite 11h" (janela do mercado `us` 9–19 = 10 h, + 1). Ela tem 30 h de janela sem convite, então segue aberta |
| Rodadas depois | 21:00 e 21:15: edge 200, **0 transições**; a chave da TP offer continua aberta (`opened_at` 20:30:01, `last_seen_at` 21:15:00), detalhe "31h de janela de envio sem enviar, limite 11h" |
| Suíte | `alertas_05_calendario_campanha_parada.test.sql` (md5 do arquivo `9703ec24fe565fc53527204719d9a19d`, 43.481 bytes): a 17 passa a esperar `limite(9) = 10`; a 30, "limite 24h" (janela 0–23 + 1); asserção nova **65** com a fixture C14 na borda (janela de 23 h, último e-mail há 24 h 30 min = 23,5 h de envio): **não abre** com "+ 1 h" e abriria com "uma janela". Nenhuma outra fixture do ramo 8 fica entre uma janela e uma janela + 1 h (todas passam de 40 h ou ficam abaixo de 2 h). As 59/60 foram ajustadas aos 17 ramos da 6.0. **65/65** depois de publicar (21:13 UTC, `query_logs` `MUTANTES_VIVO alertas_05 · suite md5=9703ec24…`) |
| Mutantes do ramo 8 sobre os corpos vivos | `motor/alertas_05_calendario_campanha_parada.mutantes_vivo.py` (o runner antigo reaplica a 05b sobre `640a430e`, que não existe mais): M3 relógio sem reativação → cai **33**; M14 sem limite → **33, 37, 65**; M15 relógio por campanha → **36, 37, 57**; **M18 limite de volta a "uma janela" → 17, 30, 65**. 4/4 mortos, todos por asserção de comportamento |
| Rollback | `motor/alertas_05c_rollback.sql` (bloco `do` md5 `d7008a59…`), testado às 21:10 numa transação desfeita: volta a `1cd86005…` e `limite(9) = 9` |

**Números (reprodução 5.5 dos dois lados, acima):** com "uma janela + 1 h", **1,23 a 1,55 aberturas por dia útil**
(contra 1,27 a 1,86 com "uma janela"). **A meta de ≤ 1 por dia útil fica registrada como NÃO atingida**; o volume real
se mede nas 2 semanas da 7.0.

## Pendências

- **Observação do fim de semana 07–08/11 (5.6, E2E).** O critério: nenhum alerta de calendário para campanha sem
  problema no sábado e no domingo, e a abertura de janela de segunda sem "parada" no minuto da abertura. Consultas:

  ```sql
  -- 1) transições das famílias 5/8/14 de sexta 22:00 a segunda 15:00 UTC (esperado: nenhuma abertura no sábado/domingo)
  select ts, transition, alert_key, severity, left(detail, 140) as detalhe, motivo_classe, left(motivo, 120) as motivo
    from ob_alert_log
   where source = 'engine'
     and split_part(alert_key, ':', 1) in ('campaign_stale', 'campaign_starved', 'sender_stuck')
     and ts >= '2026-11-06 22:00Z' and ts < '2026-11-09 15:00Z'
   order by ts;
  -- 2) rodadas do pipeline no período: todas com rodada boa da fonte engine
  select ultima_rodada_em, abertos, transicoes from ob_alert_fonte_rodada where source = 'engine';
  -- 3) custo do wrapper desde a publicação (subtrair o retrato pós-publicação: calls 57 e 602.364 ms às 19:32)
  select calls, round(total_exec_time::numeric) as total_ms, round(mean_exec_time::numeric) as media_ms,
         round(max_exec_time::numeric) as max_ms
    from extensions.pg_stat_statements
   where query ilike 'WITH pgrst_source AS (SELECT "pgrst_call".* FROM "public"."ob_alert_reconcile_engine_v2"()%';
  ```
  Resultado esperado no sábado/domingo: **nenhuma chave das famílias 5/8/14 abre** para campanha sem problema
  (o tick não roda no sábado/domingo UTC, então não há hora de envio para contar). O `campaign_stale` da Talent Pool
  US (offer), aberto na 1ª rodada depois da 05b, **segue aberto** no fim de semana (ninguém envia convite) e, se o laço
  continuar na segunda, segue aberto ou **reabre de verdade** (se tiver fechado ⚪ por pausa e a campanha voltar) —
  isso é verdadeiro positivo, não defeito. Ele só fecha 🟢 com **convite** enviado; uma mensagem não fecha. Se
  alguma campanha de 7 dias abrir no fim de semana, é defeito. (Retrato do custo para subtrair: 60 chamadas /
  611.339 ms às 20:19:58.)
- **Abertura de janela real**: segunda 09/11, 14:00–17:00 UTC (9h–12h em NY) — nenhum `campaign_starved` antes das
  17:00 UTC (3 horas de envio) para campanha que enviou na sexta. Na segunda, o ramo 8 pode abrir para um tipo
  parado de verdade (convite em laço, e-mail sem caixa) assim que somar uma janela de horas de envio sem envio
  daquele tipo — conferir pelo detalhe "envio parado: …" que o tipo nomeado tem pendência real.
- ~~**K1 (Karime)**~~: decidido em 06/11 — "uma janela + 1 h", no ar desde 20:56 UTC (ver *Decisão K1*).
- **Rollback** pronto em `motor/alertas_05_rollback.sql`, testado no banco numa transação desfeita (20:32): chega a
  `e3d4dba6` / `e8b32cf4`.
- **Talent Pool US (offer)**: o alerta aberto é real (92 convites em laço com limite sobrando). Investigar o motivo do
  laço é do dono da campanha, não desta tarefa.
- **Suíte antiga `motor/ob_engine_alerts_campanha_parada.test.sql`** (14 asserções do 14 de setembro) testa a regra
  velha do ramo 14 (abre na abertura da janela) e passa a falhar por construção; a régua do ramo 14 agora é a
  `alertas_05…test.sql`.

## Detalhes de implementação

Ver `techspec.md` → "Regra nova do `campaign_stale`", "Regra nova do `campaign_starved`", "`sender_stuck`",
"Principais decisões" (dias lidos do `cron.job`; retenção pelo estado) e "Riscos conhecidos" (custo das horas).
Casos reais para fixture em `contexto-e-decisoes.md` → "`campaign_stale`" e "`campaign_starved`".

## Critérios de sucesso

- **Falsos positivos documentados** não abrem: ✅ na suíte (asserções 09, 23, 24, 25, 27, 28, 30, 37) e na reprodução
  (0 aberturas no fim de semana; 0 na abertura de janela; TP email `end` e reativação descartadas).
  - sábado e domingo nas campanhas de 5 e de 7 dias;
  - a TP email esperando `end`;
  - a abertura de janela às 10h (Partner Network);
  - a reativação da TP email em 15/10;
  - matrícula de campanha pausada no `sender_stuck`.
- **Verdadeiro positivo documentado** abre: ✅ laço de reagendamento (suíte; ao vivo, TP offer — e continua aberto
  com uma mensagem enviada, asserções do C12).
- `campaign_starved` aberto continua aberto quando a janela fecha e só fecha com envio real ("voltou a enviar") ou
  com a campanha fora de `active` (⚪): ✅ asserções 31–35 e 41–42.
- Reprodução: no máximo 1 abertura de campanha parada por dia útil, em média: ❌ **não atingido** depois do ajuste A1
  — 1,27 a 1,86/dia útil com "uma janela", **1,23 a 1,55 com "uma janela + 1 h", o limite escolhido pela Karime em
  06/11 (K1)** (o 0,95 da 1ª reprodução usava o relógio por campanha, que escondia tipos parados). A medição de 2
  semanas fica para a 7.0.
- Detector do motor sem piora de custo no pico: ✅ no ensaio (−33%, mesmo instante); rodadas reais em *Publicação*.

## Testes da tarefa

- [x] Testes unitários: calendário (dias do cron, janela, fuso, DST, lookback), relógio da reativação.
- [x] Testes de integração: suíte `motor/alertas_05_calendario_campanha_parada.test.sql`, com cada falso positivo e
  o verdadeiro positivo acima como fixture, retenção do ramo 14 e a prova de md5 dos ramos não tocados.
- [ ] Testes E2E: observação de um fim de semana real e de uma abertura de janela real. — **pendente** (07–09/11).

## Arquivos relevantes

- `motor/ob_engine_alerts_campanha_parada.sql` (detector vivo), `cold-call/014_*` (ramo 19, não tocar)
- `motor/alertas_02_reconcile_v2.sql` (`ob_campaign_status_visto`, `ob_alert_motivo`)
- novos: `motor/alertas_05_calendario_campanha_parada.sql`, `.test.sql`, `.mutantes.py`, `.ensaio.sql`,
  `.reproducao.sql`; `motor/alertas_05b_review_ajustes.sql` (ajustes do review); `motor/alertas_05_rollback.sql`
- banco: `ob_campaign_health`, `ob_sender_health`, `ob_in_window`, `cron.job`
