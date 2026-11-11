# Review: Task 5.0 - Calendário de envio e regras de campanha parada

**Revisor**: AI Code Reviewer
**Data**: 2026-11-06
**Arquivo da task**: 5_task.md (publicada às 19:17:28 UTC; observação do fim de semana 07–08/11 pendente)
**Status**: APROVADO COM AJUSTES · **A1 precisa ser corrigido antes de a 5.6 ser dada como concluída**

## Resumo

O que está no banco é o que está no repo, byte a byte:

- a migração `20261106191728` tem `statements[1]` com md5 `55f153af…`, igual ao arquivo;
- os 9 corpos têm os md5 declarados;
- o espelho do detector dá `640a430e…`, igual ao banco;
- só os ramos 5, 8 e 14 mudaram, e isso foi provado de forma independente, sem usar os trechos da migração (ver
  *Como conferi*).

O calendário faz o que promete. Na amostra de 30 dias que refiz, nenhuma abertura nova cai em sábado ou domingo. A
suíte (46/46 nos bytes do arquivo) e os 15 mutantes estão certos: cada mutante cai por uma asserção que não é a de
md5. O custo melhorou: a rodada das 19:45 levou 1,4 s.

O problema está no **relógio** do ramo 8, não no calendário. O relógio é **por campanha**: qualquer envio da campanha
zera a contagem, inclusive um envio de **outro tipo** que não o pendente. Isso já aconteceu em produção, 28 minutos
depois da publicação:

1. às 19:41:03 a Talent Pool US (offer) mandou **uma mensagem** (convite aceito);
2. às 19:45:01 o reconcile fechou o `campaign_stale` da campanha como **🟢 "A campanha voltou a enviar."**, e o aviso
   foi postado no Discord às 19:45:03;
3. o laço continua: **81 convites** prontos e **11 presos no lookup**, reagendados a cada 2–3 min. As 5 contas têm
   limite sobrando (15–30 por dia, 55–150 por semana). O último convite saiu em 03/11 20:13.

O verdadeiro positivo documentado da tarefa, que o ensaio 5.4 e o *Publicação* dão como "continua aberto", fechou com
um 🟢 falso (A1).

A reprodução 5.5 está certa no que mede: refiz 63/37 → 44 e 26 descartadas pelo calendário. Mas ela só mede um lado:
conta quais aberturas antigas a regra nova descarta, e não quais aberturas **novas** a regra nova cria. "Uma janela de
horas de envio" (9 h) cabe em 24 h de relógio, menos que as 26 h de antes. Nos 30 dias, achei um caso que abriria e
cinco campanhas de um envio por dia exatamente no limite (M1). A média vai a cerca de 1,0 por dia útil, no teto da
meta.

Os ajustes, em resumo:

- **Alto:**
  - A1: o relógio do ramo 8 e o 🟢 do motivo são por campanha, não pelo tipo de envio pendente.
- **Médio:**
  - M1: a reprodução só conta aberturas que somem, e a regra tem margem zero para campanha de um envio por dia;
  - M2: a pendência copia o `ob_tick` sem nada que avise quando o `ob_tick` mudar, e já diverge dele em 4 pontos
    pequenos.
- **Baixos:** B1–B6.
- **Decisões da Karime:** K1 e K2.

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Publicado = arquivo | `md5(statements[1])` de `20261106191728` × `tr -d '\r' \| md5sum` do `.sql` | `55f153af0cd974898663fcd1372ef8d5` nos dois (37.906 car. / 38.102 bytes; o arquivo já é LF) |
| Corpos | `md5(prosrc)` no `pg_proc` | `ob_engine_alerts` `640a430e…`, `ob_alert_motivo` `a69594be…`, as 7 `ob_motor_*` com os md5 da tabela do `5_task.md` |
| Grants e atributos | `proacl`, `prosecdef`, `provolatile`, `proconfig` | 7 `ob_motor_*`: `{postgres=X, service_role=X}`, não `secdef`, `search_path=public`, `dias_cron` imutável e o resto `stable`. Detector e motivo seguem `secdef` com `search_path=public` |
| **Ramos intactos (prova independente)** | Corpo `684c0890…` tirado do `git show HEAD:` do espelho; trechos 5, 8 e 14 recortados dele com as âncoras da migração; trechos novos recortados do corpo vivo por âncoras próprias; troca local | trechos antigos `7d930783` / `cfd3fd00` / `d0444eb4` (iguais às guardas). **Vivo com os trechos antigos de volta = `e3d4dba64da9901519fe4bf9e8af90ee`**. O diff `684c0890 → e3d4dba6` é só o ramo 19 do cold call. Os trechos novos do banco são idênticos aos `$r5$/$r8$/$r14$` do arquivo. Das 19 peças do `split`, as 15 sem trecho trocado (1–4, 6, 7, 9–12, 15–19) têm o md5 de antes |
| Motivo (prova reversa) | `replace(prosrc vivo, trecho novo, trecho antigo)` no banco | `e8b32cf47efdad1c90394c48806daf76`; o trecho novo aparece 1 vez |
| Suíte | `query_logs` (`postgres_logs`) × `md5sum` local | `[ARQUIVO md5=2aa0274b… bytes=30514] PLACAR alertas_05: 46/46` às 19:19:27, igual ao arquivo |
| Mutantes | `query_logs` `MUTANTES alertas_05` | 19:03 (M1–M8) e 19:07 (M9–M15), com a migração `55f153af` e a suíte `2aa0274b`: M0 46/46 nos dois lotes, e os 15 caem pelas asserções da tabela do `5_task.md`. Às 18:57 houve uma rodada com uma suíte anterior (`9c516f85`, 44/46, asserções 12 e 13), corrigida antes |
| Reprodução 5.5 | refeita com a `ob_motor_horas_janela` publicada, não com a cópia em `pg_temp` | igual: ramo 8 63 = 44 (todas sábado/domingo) + 19; ramo 14 37 = 20 fora + 6 `hoje<3` + 11. Conferi a lista das 11 + 10 sobreviventes e as 8 + 1 descartadas por evidência contra o `5_task.md`. 22 dias úteis confirmados |
| Aberturas novas (M1) | `ob_activities` (6 tipos de envio, 05/10 a 05/11) → intervalos entre envios por campanha → `ob_motor_horas_janela` | 246 intervalos > 3 h; 35 alcançam uma janela; **6 com ≤ 26 h de relógio** (o ramo 8 antigo não abriria). Detalhe no M1 |
| `ob_tick` vivo (pendência) | `prosrc` do `ob_tick(boolean,integer,boolean,text[])` (md5 `066a986c…`), linhas 537–760 | gate de aceite (717–733) e "D+1 / wait_days" (735–750) copiados certo; 4 divergências no M2 |
| TP offer (A1) | `ob_activities`, `ob_enrollments × li_outbox`, `ob_li_budget` das 5 contas, `ob_alert_log` | ver A1 |
| Custo | `pg_stat_statements` do wrapper; `ob_engine_alerts()` 3× num `do` que termina em `raise` (19:42) | wrapper: 57 → 58 chamadas, **1.413 ms** na rodada das 19:45. Detector: 15,1 s na 1ª chamada da sessão (frio), depois 1,21 s e 1,22 s. As 27 pendências levam 81 ms e as 27 contas de horas, 9 ms. O wrapper tem `statement_timeout=30s` no `proconfig`; os 8 s do `authenticator` não se aplicam (o máximo antes da tarefa, 19,7 s, passou) |
| Dias do tick | `cron.job`, `cron.timezone`, `cron.job_run_details` | `*/2 * * * 1-5` e `1-59/2 * * * 1-5`, ativos; `cron.timezone = GMT`. Último tick de e-mail de sexta 30/10 às 23:58 UTC, primeiro de segunda 02/11 às 00:00 UTC: os dias são mesmo UTC |
| Rodadas reais | `cron.job_run_details` 38, `net._http_response`, `ob_alert_log` | 19:15 e 19:30: 200. Às 19:30, ⚪ TP email (previsto). Às 19:45, **🟢 TP offer** (A1) |
| Resíduo meu | — | só leitura e um `do` que termina em `raise exception`. Nada mudou no banco |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_05_calendario_campanha_parada.sql` | ⚠️ Problemas | A1 (relógio do ramo 8 e motivo), M1 (limite exato), M2 (pendência) |
| `motor/alertas_05_calendario_campanha_parada.test.sql` (46) | ⚠️ Problemas | lacunas do A1, M1 e M2; B2 e B3 |
| `motor/alertas_05_calendario_campanha_parada.mutantes.py` (15) | ✅ OK | 0 |
| `motor/alertas_05_calendario_campanha_parada.ensaio.sql` | ✅ OK | 0 (bate com as rodadas das 19:15 e 19:30) |
| `motor/alertas_05_calendario_campanha_parada.reproducao.sql` | ⚠️ Problemas | M1 (só um lado) |
| `motor/ob_engine_alerts_campanha_parada.sql` (espelho) | ✅ OK | 0 (corpo `640a430e`, 40.088 car.) |
| `v2/implementacoes/INDEX.md` | ✅ OK | 0 (md5 batem com o banco) |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` | ⚠️ Problemas | B4, B5 |
| `motor/tasks/prd-alertas-acionaveis/5_task.md` | ⚠️ Problemas | A1 (resultado esperado do fim de semana), M1 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum. A mudança só mexe em alerta: não envia, não pausa e não toca em matrícula.

### 🟠 Problemas Altos

**A1 — O relógio do ramo 8 e o 🟢 do `ob_alert_motivo` são por campanha, então o laço de convites fecha como "voltou a
enviar" quando sai uma mensagem.**

Onde está:

- `alertas_05…sql:470-478`: o relógio do ramo 8 é `max(a.created_at)` dos 6 tipos de envio da campanha inteira;
- `ob_alert_motivo`, ramo `campaign_stale`/`campaign_starved`: o 🟢 vale para qualquer envio depois de `opened_at`.

O que aconteceu hoje:

| UTC | Evento |
|---|---|
| 03/11 20:13 | último `li_invite_sent` da Talent Pool US (offer) |
| 05/11 14:23 | último envio antes do aviso (mensagem) |
| 06/11 19:30 | `campaign_stale` aberto: "14h de janela de envio sem nenhum envio … 94 pessoa(s) com envio pendente" |
| 06/11 19:41:03 | **1** `li_message_sent` (convite aceito) |
| 06/11 19:45:01 | `recover`, **`resolvido`, "A campanha voltou a enviar."**, postado às 19:45:03 |

Estado às 19:4x:

- 81 convites `active`, com `network_distance` conhecido e `li_queued`, vencendo entre 19:39 e 19:42;
- 11 convites com `network_distance` nulo (o lookup volta a cada 3 min);
- 602 mensagens esperando aceite (não contam, certo).

As 5 contas têm `ob_li_budget` com folga: 15–30 convites por dia e 55–150 por semana. Uma delas não convida desde
26/08, e as outras desde 22/10, 23/10 e 03/11. **Nada foi resolvido.** A mensagem é o efeito de um convite antigo
aceito.

Consequências:

- o caso que a tarefa existe para pegar (laço de reagendamento, RF-17) fica escondido enquanto sair ao menos um envio
  de outro tipo por janela. Numa campanha de convite → mensagem, os aceites pingam ~1 por dia;
- o detector vira um pisca-pisca: abre depois de 9 h de janela sem envio nenhum, fecha 🟢 na próxima mensagem;
- o 🟢 contradiz a regra da 2.0 ("🟢 exige prova positiva lida no banco"): a prova é de outra coisa;
- a mesma raiz vale para campanha **multicanal**: o e-mail parado fica escondido pelo LinkedIn que envia, e o inverso.
  A retenção do ramo 14 também acaba com "qualquer envio" (`last_dispatch_at <= opened_at`);
- o `5_task.md` está desatualizado. *Pendências* diz "Resultado esperado no sábado/domingo: só o `campaign_stale` da
  Talent Pool US (offer) segue aberto". Hoje às 19:45 ele fechou, e se o laço continuar ele reabre na segunda por
  volta de 19:40 UTC (5,7 h de janela de segunda somadas a 3,3 h de sexta). Quem fizer a observação vai ler essa
  reabertura de segunda como defeito do calendário.

Não é regressão: o `> 26 h` de antes tinha o mesmo relógio por campanha. Mas o critério de sucesso "verdadeiro
positivo documentado abre (ao vivo, TP offer)" não se sustentou nem meia hora.

**Correção proposta:** medir o relógio pelo tipo que está pendente.

1. Em `ob_motor_envios_pendentes`, ou numa irmã `ob_motor_pendentes_por_tipo(uuid) returns table(tipo text, n int)`,
   devolver a pendência por tipo de passo.
2. No ramo 8, para cada tipo pendente, o último envio **do evento daquele tipo**:
   - `email` → `email_sent`;
   - `linkedin_invite` → `li_invite_sent`;
   - `linkedin_message`/`linkedin_inmail` → `li_message_sent`;
   - `linkedin_visit` → `li_profile_visited`;
   - `linkedin_react_post` → `li_post_liked`;
   - `linkedin_comment_post` → `li_post_commented`.
3. O ramo abre se **algum** tipo pendente passou uma janela de horas de envio sem envio próprio. A chave continua por
   campanha, e o detalhe diz o tipo ("convites: 81 pendentes, último em 03/11 20:13 UTC").
4. No `ob_alert_motivo`, o 🟢 de `campaign_stale` passa a exigir envio do tipo que estava parado. Para isso, guardar o
   tipo no detalhe ou recalcular. Sem isso fica ⚪ "sem prova de solução" (mesma regra do `li_account_down`).
5. Na suíte, fixture "laço de convite + mensagem enviada há 10 min": o ramo 8 segue aberto e o motivo não dá 🟢.
   Mutante: relógio por campanha.
6. Ramo 14: avaliar se a retenção deve acabar só com envio do canal da fila vencida (decisão K2).
7. Atualizar o resultado esperado do fim de semana no `5_task.md`: nenhuma chave da família aberta no sábado e no
   domingo; a reabertura da TP offer na segunda à tarde, se o laço continuar, é o comportamento certo.

### 🟡 Problemas Médios

**M1 — A reprodução 5.5 só conta um lado, e a regra tem margem zero para campanha de um envio por dia.**

Onde: `alertas_05…reproducao.sql` e `alertas_05…sql:482`.

A reprodução parte das aberturas antigas e conta quantas a regra nova descarta. Ela não procura as aberturas que só a
regra nova faz. E elas existem: uma janela de 9 h de envio cabe em **24 h** de relógio, menos que as 26 h de antes.
Nos intervalos entre envios dos 30 dias, os que alcançam a janela com ≤ 26 h de relógio:

| Campanha | Último envio → próximo (UTC) | Horas de envio | Abriria? |
|---|---|---|---|
| Partner Network US – ICP2 | 02/11 14:02:11 → 03/11 15:47:04 | 10,75 (janela 9) | **sim**: o limite cai por volta de 14:03 de 03/11, e as rodadas de 14:15 a 15:45 abrem; fecha 🟢 às 16:00 |
| AI Legacy Modernization – ICP | 06/10 13:12:01 → 07/10 13:12:01 | 9,0001 | só se uma rodada cair no segundo entre o limite e o envio |
| Partner Network US – ICP6 | 08/10, 27/10, 28/10, 29/10 → dia seguinte, sempre 13:00–13:01 | 8,9997–9,0008 | idem: um envio por dia, na abertura |
| CTOs em Transição — US | 19/10 12:03 → 20/10 12:13 | 11,17 (janela 11) | não: o limite cai às 12:03, e entre ele e o envio das 12:13 não há rodada |

Com a pendência confirmada só por evidência, isso dá pelo menos **+1** abertura: ~22 em 22 dias úteis, ~1,0 por dia,
no teto da meta e não abaixo dela. O risco que fica é estrutural. Uma campanha que manda um lote por dia na abertura da
janela (cap diário cheio cedo) fica com a margem igual à duração do lote. Basta o lote do dia seguinte atrasar além de
uma rodada de :15 (fila do `pg_net`, balde de fichas, a semana da virada do horário de verão, como em 02→03/11) para
sair o par abre/🟢. O runbook diz que esse caso "abre o 8 no fim do dia" (`ALERTAS-MOTOR-RUNBOOK.md:468`). Não é isso:
ele abre **no dia seguinte, na hora do último envio da véspera**, se o lote ainda não saiu.

**Correção:**

- dar margem ao limite, por exemplo `h.horas >= (c.end_hour - c.start_hour) + 1` (uma janela e uma hora). Com isso a
  Credit OS 22/10 (9,8 h) sai das sobreviventes e a PN ICP2 03/11 continua (10,75);
- refazer a 5.5 **dos dois lados**: (a) as aberturas antigas que somem; (b) os intervalos entre envios que a regra
  nova abriria e a antiga não. A consulta da seção *Como conferi* serve;
- registrar a nova média no `5_task.md`.

Decisão K1.

**M2 — "Envio pendente" copia o `ob_tick` à mão, sem nada que avise quando o `ob_tick` mudar, e já diverge em 4
pontos.**

Onde: `alertas_05…sql:254-297` × `ob_tick` vivo (`066a986c…`).

1. **1º grau:** o tick trata como 1º grau `LIKE 'FIRST%'` **ou** `= 'DISTANCE_1'` (linhas 625–626). A pendência só
   olha `FIRST%`, então um `DISTANCE_1` com prazo seria contado como espera legítima. Hoje há 0 linhas `DISTANCE_1`
   em `li_outbox` (329 `FIRST_DEGREE`).
2. **Prazo em dias:** o tick só segura `message`/`inmail` (linha 698). A pendência aplica `content.days` a **qualquer**
   `linkedin_*`, inclusive convite e passos de engajamento. Hoje nenhum passo ativo desses tipos tem `days`; só 10
   `linkedin_message` têm.
3. **Sem `li_outbox`:** com `lo` nulo, a conta de prazo dá nulo e a matrícula conta como pendente. O tick cria a linha
   agora e segura por 6 h se `days > 0` e não é 1º grau. É transitório (uma rodada do tick).
4. **Janela do LinkedIn:** o tick usa `ob_li_in_window(conta)`, a janela do **mercado** em `li_market_config`, e não a
   da campanha. O runbook (`:463-465`) diz "hoje as duas coincidem (9–18 Nova York)". Não coincidem: o mercado `us` é
   **9–19**, e as campanhas de LinkedIn ativas (TP offer) são 9–18. O efeito é pequeno (1 h por dia de envio que não
   conta como hora de envio; erra para menos), mas o texto está errado, e para conta `br` em campanha de Nova York a
   diferença é de 2–3 h por dia.

**Correção:**

- (1) e (2): copiar as duas condições como estão no tick (`network_distance` `FIRST%` ou `DISTANCE_1`; prazo só para
  `linkedin_message`/`linkedin_inmail`);
- (3): aceitar e anotar;
- (4): corrigir o texto do runbook, e de preferência usar a janela do mercado das contas da campanha em
  `ob_motor_horas_envio` quando o canal for LinkedIn;
- acrescentar à suíte uma asserção que **prende o md5 do `prosrc` do `ob_tick`** (`066a986c…`), com a mensagem "o
  `ob_tick` mudou: reveja `ob_motor_envios_pendentes`". É barato, e transforma a limitação que o runbook já admite
  (`:466-467`) em aviso em vez de promessa.

### 🟢 Problemas Minor

**B1 — Retenção do ramo 14 para janela curta.** Uma campanha com janela de menos de 3 h nunca fica avaliável
(`hoje >= 3` não chega), então o ramo 14 nunca abre nela. Se a janela for encurtada com uma chave aberta, a chave fica
retida até sair um envio ou a campanha sair de `active`. Hoje a menor janela ativa é de 9 h. Anotar no runbook.

**B2 — O caminho de falha de `ob_motor_dias_envio` dá para testar sem mexer no `cron.job`.** O `5_task.md` diz que
provocar a falha "exigiria mexer no `cron.job` dos ticks". Não exige: basta uma cópia do corpo vivo em `pg_temp`, com
`replace('from cron.job j', 'from pg_temp._job j')` e uma tabela temporária com 0 linhas, 2 linhas, `active=false` ou
`schedule='0 9 * * MON-FRI'`. Assim se provam as 4 saídas seg–sex (a mesma técnica usada para provar o `secret_lookup_failed`
na suíte `010` de `conexoes/`). Outros dois pontos de leitura:

- a função ignora o `cron.timezone`, que hoje é `GMT` e é o que faz os dias serem UTC;
- a função ignora os campos 3 e 4 do agendamento (dia do mês e mês), que no cron se combinam por OU com o dia da
  semana.

Basta um `raise warning` quando `cron.timezone` não for `GMT`/`UTC` ou quando os campos 3 e 4 não forem `*`.

**B3 — O ramo 5 não tem fixture de e-mail.** As asserções 36–38 só usam `li_senders`. O lado `email_senders`
(`status <> 'active'`, chave pelo `from_email`) não é exercitado. Basta uma caixa `zzt50` com `status='paused'` e uma
matrícula numa campanha ativa.

**B4 — O rollback do runbook aponta para um lugar que não tem o corpo.** `ALERTAS-MOTOR-RUNBOOK.md:489-490` diz que o
corpo `e3d4dba6…` é "recuperável de `supabase_migrations.schema_migrations` da `ob_cold_call_014…`". A `014`
(`20261014143017`, 10.058 car.) é uma **emenda**: não contém o texto dos ramos 5 e 14. O corpo inteiro só sai de
`684c0890` (git) + emenda, ou da troca reversa sobre o corpo vivo, que reconstruí: md5 `e3d4dba6` confirmado.
Correção: guardar o corpo `e3d4dba6` num arquivo de rollback (por exemplo `motor/alertas_05_rollback_e3d4dba6.sql`,
patch âncora-aborta reverso com os três trechos antigos) e apontar o runbook para ele.

**B5 — Textos antigos no runbook.** `:705` ainda fala em "> 26h de campanha stale". `:468-469` descreve o limite de
um envio por dia como "abre no fim do dia" (ver M1).

**B6 — A suíte antiga `motor/ob_engine_alerts_campanha_parada.test.sql` falha por construção** (o `5_task.md` já
anota). Marcar o arquivo como histórico no cabeçalho, ou trocar as asserções do ramo 14 por um ponteiro para a
`alertas_05…test.sql`, para ninguém tomar a falha dela como regressão.

## Respostas aos pontos do orquestrador

1. **Ramos intactos:** provado de forma independente, sem usar os trechos da migração. Os trechos antigos saíram do
   git e os novos do corpo vivo, e a troca reversa dá `e3d4dba6`. As 15 peças sem trecho trocado têm o md5 de antes,
   e o resto do diff `684c0890 → e3d4dba6` é só o ramo 19. Os trechos novos do banco são os do arquivo.
2. **Recusa da suíte:** as asserções recusam pelo motivo certo. Conferi:
   - cada fixture contra o caminho do código;
   - 23 (só o `end`) e 24 (prazo de 2 dias) passam pela pendência, não pelo calendário;
   - 28 (janela aberta há 1 h) passa por `horas_paradas < 3`. O `hoje >= 3` só decide a retenção, porque
     `horas_paradas ≤ hoje` sempre; o M4 o prende pela 32, como declarado;
   - 33 passa pela regra avaliável sem fila (o M5 a derruba);
   - o `ob_campaign_health` inclui as fixtures (sem `ob_campaign_senders`), senão a 29 cairia.

   Nenhuma fixture morta. Lacunas: A1 (envio de outro tipo), M1 (limite exato), M2 (`ob_tick` mudou), B2 (falha do
   cron) e B3 (ramo 5 de e-mail).
3. **Furos de lógica:**
   - pendência × `ob_tick`: M2;
   - fallback seg–sex: certo e com causa por mensagem, mas ignora `cron.timezone` e os campos 3 e 4 (B2);
   - fuso e janela por campanha: certos, inclusive domingo 19–22 h em Nova York (= segunda UTC), sexta 19–22 h (=
     sábado UTC) e a virada do horário de verão. A exceção é a janela do LinkedIn, que é a do mercado (M2.4);
   - ticks em minutos alternados: não afetam; só o 5º campo entra, e os dois são `1-5`;
   - multicanal: A1;
   - retenção: não esconde parada (só segura a chave), mas acaba com qualquer envio da campanha (A1) e prende chave
     em janela curta (B1);
   - custo: melhor que antes (1,4 s às 19:45; detector morno 1,2 s, frio 15 s, dentro dos 30 s do wrapper).
4. **Reprodução 5.5:** os números do lado que ela mede batem (63 = 44 + 19; 37 = 20 + 6 + 11; 21 sobreviventes em 22
   dias úteis). Falta o outro lado (M1): ~+1 abertura, média ~1,0.
5. **Espelho e docs:**
   - espelho = banco (`640a430e`);
   - INDEX = banco;
   - runbook com B4, B5 e M2.4;
   - o `5_task.md` precisa do resultado esperado do fim de semana corrigido (A1).

## Decisões da Karime (separadas do que o executor faz sozinho)

- **K1 — Margem do limite do ramo 8 (M1):**
  - (a) manter "uma janela", aceitando o par abre/🟢 quando o lote diário atrasa;
  - (b) "uma janela + 1 h";
  - (c) "uma janela e meia".

  Recomendo (b): tira o caso de margem zero e mantém 10 das 11 sobreviventes do ramo 8 (só a Credit OS 22/10, com
  9,8 h, sai).
- **K2 — Retenção do ramo 14 e 🟢 do ramo 8 por tipo (A1):** o fim da retenção e o 🟢 passam a exigir envio **do tipo
  que estava parado**? Recomendo que sim nos dois. Sem isso o canal recebe 🟢 de coisa que não foi resolvida.

## O que o executor corrige sozinho

- A1: relógio do ramo 8 por tipo pendente e 🟢 do motivo pelo mesmo tipo, com fixture e mutante. Também o resultado
  esperado do fim de semana no `5_task.md` e no runbook.
- M1: refazer a 5.5 dos dois lados e aplicar a margem que a Karime escolher.
- M2: as duas condições copiadas do tick, a asserção que prende o md5 do `ob_tick` e o texto da janela do LinkedIn.
- B2, B3: asserções novas (cópia em `pg_temp` do `ob_motor_dias_envio`; caixa de e-mail inativa).
- B4, B5, B6: arquivo de rollback `e3d4dba6`, os textos do runbook e o cabeçalho da suíte antiga.
- Tudo numa migração âncora-aborta nova, com `640a430e` e `a69594be` como md5 de partida e a prova reversa contra eles.

## ✅ Destaques Positivos

- **A prova dos ramos intactos é refazível por terceiros.** Ela fecha partindo só do git e do banco, sem confiar nos
  trechos da migração: o que o método da 8.0 pedia.
- O calendário está certo nos casos difíceis, e os casos estão na suíte como unidade, com números conferíveis à mão:
  - domingo 19–22 h em Nova York = segunda UTC;
  - sexta 19–22 h = sábado UTC;
  - a virada do horário de verão de 01/11;
  - o lookback de 7 dias.
- O desvio 1 foi bem achado e bem medido. A techspec teria aberto toda noite (o e-mail estacionado fora da janela) e
  na espera de aceite do LinkedIn. O executor leu o `ob_tick` em vez de confiar no texto e trouxe as duas regras.
- `ob_motor_dias_envio` separa as causas da falha, cada uma com seu `raise warning`. É a lição do `catch {}` do
  CLAUDE.md aplicada.
- O ramo 5 deixou de calcular `ob_li_budget` por conta: 530 ms → 11 ms, com a mesma regra de "inativo" da view
  (conferida em `pg_get_viewdef`).
- A retenção do ramo 14 resolve o "recuperou porque a janela fechou" sem estado novo: só lê `ob_alert_state`, que
  perde a linha no fechamento, então chave fechada não é retida.
- Os mutantes estão bem escolhidos (cada um cai por uma asserção de comportamento) e são auditáveis por
  `query_logs`, com os md5 da migração e da suíte na própria linha.
- Detalhes sem dado de lead: nome de campanha, horas, contagens e o nome de exibição da conta, como antes.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões de Código (CLAUDE.md: dry-run, espelho byte a byte, sem `catch` calado, patch âncora-aborta) | ✅ |
| TypeScript/Node.js | — (sem edge nova) |
| Postgres (search_path fixo, grants mínimos, `stable`/`immutable`, sem DROP) | ✅ |
| Logging / observabilidade | ⚠️ B2 (`cron.timezone`, campos 3 e 4 sem aviso) |
| Regra de negócio (RF-16..RF-20) | ⚠️ A1 (verdadeiro positivo escondido por envio de outro tipo), M1 (margem) |
| Testes | ✅ 46/46 nos bytes do arquivo, 15/15 mutantes; lacunas em A1, M1, M2, B2 e B3 |

## Recomendações

1. **A1 antes de dar a 5.6 por concluída.** Antes da observação de sábado, corrigir no `5_task.md` o resultado
   esperado: nenhuma chave da família aberta no fim de semana; a TP offer volta a abrir na segunda à tarde se o laço
   continuar, e isso não é defeito do calendário.
2. Levar à Karime a K1 e a K2. Depois, uma migração âncora-aborta com A1, M1 e M2, e suíte e mutantes estendidos.
3. Refazer a 5.5 dos dois lados (M1) e registrar a média nova.
4. Avisar o dono da Talent Pool US (offer): 81 convites em laço com limite sobrando e 11 presos no lookup. O alerta foi
   fechado por engano às 19:45.
5. Runbook e rollback: B4 e B5. Suíte antiga: B6.

## Veredito

**APROVADO COM AJUSTES.** O calendário está no ar, igual ao repo, provado ramo a ramo e mais barato que antes. A meta
do fim de semana (nada abre no sábado e no domingo) deve se cumprir.

O relógio do ramo 8 continua sendo o de antes, por campanha. Por isso o único verdadeiro positivo ao vivo fechou como
🟢 "voltou a enviar" 28 minutos depois da publicação, com o laço intacto. A meta de volume fica em ~1,0 por dia útil
quando se contam as aberturas que só a regra nova cria. **A1 e M1 entram antes de a 5.6 ser marcada como feita.**
