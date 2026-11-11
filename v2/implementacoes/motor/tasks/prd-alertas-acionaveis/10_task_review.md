# Review: Task 10.0 - Aviso "o nosso resend-webhook parou" (`resend_webhook_parado`, fonte `email`)

**Revisor**: AI Code Reviewer
**Data**: 2026-11-11
**Arquivo da task**: 10_task.md (chave publicada às 16:31:13 UTC, `alertas_10_resend_webhook_parado` `20261111163113`;
correção do 🟢 às 16:51:26 UTC, `alertas_10b_motivo_so_sem_registro` `20261111165126`; observação até 20/11)
**Status**: APROVADO COM OBSERVAÇÕES (aprovar com ajustes). Nenhum furo crítico ou alto. A regra detecta o que diz e
não faz barulho. Medi isso de três jeitos: 0 eventos sem par desde 01/10, 0 envios sem evento em 60 dias (fora uma
fixture antiga) e 149 aberturas simuladas sem nenhum 🟢 falso. O custo cabe com folga e o protocolo de publicação não
teve efeito. Os ajustes são de **texto e runbook**. O aviso e o runbook prometem que "o Resend reenvia sozinho", mas no
modo de falha real do nosso cano ele não reenvia (ME1). O ⚪ marca uma perda permanente e não diz o que fazer (ME2).
Fica ainda uma proposta para a Karime: a falha mais danosa do webhook segue sem vigia (ME3).

Escala: **MA** alto · **ME** médio · **MI** baixo · **OB** observação.

## Resumo

A chave faz o que a ficha diz. Conferi no corpo vivo (`d0bd532b…`, motivo `30d968d5…`, fonte `0ad45f1c…`) e nos dados:

- **(A) espelha o ingest.** O filtro do warm-up usa a mesma expressão do `ingest_outbound_event` (`5db1047a…`):
  `ilike` no texto de `payload->data->tags`, `warmup_log` e as caixas dos dois lados. Os dois lados guardam o payload no
  mesmo formato: `tags` é **objeto** em 3.261/3.261 eventos dos últimos 2 dias, tanto no `email_events` quanto no
  `outbound_events`. Os tipos de evento dos dois canos são os mesmos em 45 dias (8 tipos `email.*`, contagens iguais
  fora a sobra do warm-up até 28/09). Desde 01/10 há **1** evento do `email_events` sem par, o do warm-up de 26/10, e
  **0** no sentido contrário.
- **(B) não acusa à toa.** Em 60 dias o motor fez 44.070 envios. Só **1** ficou sem evento nosso: a fixture de 15/09
  (`example.invalid`), fora da janela. O 1º evento demorou no máximo **3 min 51 s** e nenhum passou de 30 min. Todo
  envio tem `resend_email_id` e caixa em `email_senders`.
- **Os dois pareamentos coincidem.** A 8.0b pareia por `'resend:' || provider_event_id` e a 10 por
  `outbound_events.dedupe_key`. Hoje dão o mesmo resultado: 0 diferenças em 233.853 eventos nossos desde 01/06.
- **A 10b fecha o 🟢 falso.** Rodei o motivo vivo como se a chave tivesse aberto em 149 instantes dos últimos 45 dias,
  o que inclui as falhas do alimentador de 08/10 e 16/10: **149/149 ⚪, 0 🟢**. Nenhum ruído normal prova solução. A
  reprodução pós-10b do `query_logs` (18:24:30) mostra 24/07 🟢 "às 18:01" (com o motivo da 10, `8b143e3e`, às 16:34:30,
  era "às 17:06") e 14/08 ⚪ (18:25:25).
- **Hoje:** `ob_resend_webhook_parado(now(), true)` devolve 0 linhas (com retenção, que é o limiar 1). Não há linha da
  chave em `ob_alert_state` nem em `ob_alert_log` (18:53).

## Como conferi

| O quê | Como | Resultado |
|---|---|---|
| Corpos vivos | `md5(prosrc)` de 11 funções | chave `d0bd532b`, limites `38601f19`, fonte `0ad45f1c`, motivo `30d968d5`; intocados `252f5a92`, `85efb7fe`, `066a986c`, `5db1047a`, `10357d91`, `f6338b6f`, `7730e9fe`; ACL das novas `{postgres=X,service_role=X}` |
| Paridade do filtro (A) × ingest | corpo do `ingest_outbound_event`; `jsonb_typeof(payload->data->tags)` nos dois lados | mesma expressão; tags = objeto nos dois (3.261/3.261) |
| Tipos e pares | `email_events` × `outbound_events` (45 d, por tipo); sem par nos dois sentidos desde 01/10 | mesmos 8 tipos; 1 sem par (warm-up 26/10) / 0 |
| Chave de pareamento | `dedupe_key` × `'resend:' \|\| provider_event_id` (desde 01/06); `email_events.dedupe_key` nulo | 0/233.853 diferem; coluna **nullable**, 0 nulos hoje |
| (B) em 60 dias | envios × 1º evento nosso por `provider_message_id` | 44.070 envios, 1 sem evento (fixture 15/09), 0 > 30 min, máx. 3 min 51 s |
| Cegueira do (B) | maior intervalo até 3 envios depois de um instante (60 d) | **62 h 13 min** (sex 16/10 21:50 → seg 19/10 12:03) |
| Pior caso do (A) | maior intervalo até 3 eventos do `email_events` (desde 29/09) | **23 h 44 min** (sáb 04/10 09:48 → dom 05/10 09:03) |
| 2ª metade do webhook | 30 d: `delivered`/`bounced` nossos × `email_outbox.delivered_at`/`bounced_at` | 23.052 → 0 sem `delivered_at`; 697 → 0 sem `bounced_at`; 0 reclamações |
| 🟢 falso da 10b | `ob_alert_motivo('resend_webhook_parado','email',t)` em 48 + 101 instantes (45 d) | 149 ⚪, 0 🟢 |
| Código do `resend-webhook` | `fase2/resend-webhook.index.ts` linhas 96–180 | o `rpc` do ingest e os passos seguintes não conferem `error`; a resposta é sempre 200 (ME1, ME3) |
| Protocolo 16:31 | `cron.job_run_details`, `net._http_response`, `function_edge_logs`, `edge_logs` | sem sobreposição (OB1) |
| Custo | `explain analyze` da chave, da fonte e do motivo; `edge_logs.response.origin_time` do `rpc/ob_alert_reconcile_email` | ver OB2 |
| Placar e reprodução | `query_logs` 16:30–18:50 (`%ARQUIVO 10.0%`, `%PLACAR%`, `%REPRO 10.0%`, `%ROLLBACK-TESTE%`) | 45/45 às 17:05:30 (`0e91907a…`); rollback 17:07:58; suítes antigas totais; 6 pedaços da reprodução 18:23–18:28 |
| LGPD | texto da chave e do motivo; `raise` da reprodução e do motivo | só contagens, datas e a chave; nenhum endereço (OB6) |

## Arquivos Revisados

| Arquivo | Status | Problemas |
|---------|--------|-----------|
| `motor/alertas_10_resend_webhook_parado.sql` (`2b4cebd7…` = `statements[1]`) | ⚠️ Problemas (texto) | ME1 (linha 254), ME3 (linha 253) |
| `motor/alertas_10b_motivo_so_sem_registro.sql` (`097b56b6…` = `statements[1]`) | ✅ OK | ME2 (semântica do 🟢 parcial, herdada da 10) |
| `motor/alertas_10_resend_webhook_parado.test.sql` (`0e91907a…`) | ✅ OK | 0 |
| `motor/alertas_10_resend_webhook_parado.mutantes.py` / `alertas_10b_…mutantes.py` | ✅ OK (placar no `query_logs`: M25 cai 31, 37, 38, 45) | 0 |
| `motor/alertas_10_resend_webhook_parado.reproducao.sql` (`89657fbb…`) | ✅ OK | MI3 (a simulação do tempo até avisar não está em arquivo) |
| `motor/alertas_10_rollback.sql` (`3865ea6a…`) | ✅ OK | 0 |
| `motor/alertas_03_fonte_email_bounce.test.sql` (C02) e 02/04/06/08b/09 (só md5) | ✅ OK | OB4 |
| `fase2/ALERTAS-MOTOR-RUNBOOK.md` (*O nosso webhook do Resend parou*) | ⚠️ Problemas | ME1, ME2, MI1, MI2 |
| `CLAUDE.md` (Health alerts), `INDEX.md`, contrato item 13, `tasks.md` | ✅ OK com ressalva | MI2 (24/07 sem a ressalva do n8n no `CLAUDE.md`) |
| `motor/tasks/prd-alertas-acionaveis/10_task.md` | ✅ OK | MI2, MI3 |

## Problemas Encontrados

### 🔴 Problemas Críticos

Nenhum. Medi o ruído pelos dois lados e pelo motivo, e ele é zero. A chave não mexe em campanha, matrícula, remetente,
supressão, cron nem edge. Nenhum endereço aparece no texto, no motivo ou nos `raise`.

### 🟠 Problemas Altos

Nenhum.

### 🟡 Problemas Médios

**ME1 — "O Resend reenvia sozinho" não vale para o modo de falha que o nosso cano realmente teve.**
`alertas_10_resend_webhook_parado.sql` linha 254 (linha 4 do aviso), o 🟢 do motivo ("…com os eventos que o Resend
reenviar") e o runbook (*O que fazer*: "Quando o webhook volta, o Resend reenvia os eventos que falharam").

`fase2/resend-webhook.index.ts`, linhas 96–120:

```ts
try {
  if (svixId && ...) {
    await sb.rpc("ingest_outbound_event", { event: {...} });   // o { error } é descartado
  }
} catch (e) { console.error("ingest_outbound_event(resend) falhou (ignorado):", String(e)); }
...
return j({ ok: true, type, ... });   // sempre 200
```

O supabase-js não lança exceção quando o PostgREST devolve erro. É a lição do `CLAUDE.md`. Então um erro no ingest
(timeout, `lock_timeout` de 8 s, mudança de esquema, constraint) some sem log de erro, e a edge responde **200**. O
Resend só reenvia quando recebe não-2xx: 401 de assinatura, 500, timeout ou edge fora do ar. Os únicos eventos que o
nosso cano perdeu de vez na era do `resend-webhook` (14/08 com 4, 21/09 com 1) têm a cara exata desse modo: se a edge
tivesse respondido erro, o Resend teria reenviado.

Hoje, quando isso acontece:

- o aviso diz para esperar o reenvio, e nada volta;
- a chave fica aberta até os eventos perdidos saírem da janela de 24 h, mesmo depois do conserto;
- ela fecha ⚪, sem que ninguém tenha reenviado nada pelo painel.

Correção (texto e runbook; a edge não muda nesta tarefa):

1. Na linha 4 do aviso e no runbook, separar dois casos:
   - *a edge respondendo erro (401/500/sem resposta) no painel do Resend*: o Resend reenvia sozinho por algumas horas;
   - *a edge respondendo 200 (entregas "Succeeded" no painel) mas sem gravar*: nada volta sozinho. Corrigir a causa e
     reenviar pelo painel (Webhooks → endpoint → reenviar as mensagens do período). A chave é a mesma, e o ingest
     ignora duplicado.
2. Tirar do 🟢 o "com os eventos que o Resend reenviar" ou trocar por "com os eventos que chegarem".
3. **Proposta para a Karime (fora do escopo, a edge é intocável aqui):** no `resend-webhook`, conferir o `error` do
   `rpc` do ingest e registrá-lo com `console.error`. Responder 500 nesse caso faria o Resend reenviar, mas repetiria o
   `ob_activities` (sem dedupe). Por isso fica como decisão dela.

**ME2 — O ⚪ desta chave quer dizer "perdemos eventos de vez", e ninguém é avisado do que fazer. O 🟢 sai com perda
parcial.** `ob_alert_motivo` (ramo `resend_webhook_parado`) e o runbook (linha *Fecha*).

- **⚪.** A chave fecha ⚪ quando os eventos e envios que faltavam saem da janela de 24 h sem par. No negócio isso
  significa que bounce definitivo, reclamação ou entrega daquele período **nunca** chegaram ao motor: o
  `ob_stop_on_bounce` e o `ob_stop_on_complaint` não rodaram para eles. O texto ("saíram da janela… sem chegar ao nosso
  webhook") está certo, mas não leva a nenhuma ação. O runbook não traz uma consulta do que se perdeu por tipo, nem
  manda reenviar pelo painel.
- **🟢 parcial.** O 🟢 sai assim que **um** dos eventos contados na abertura chega (`min(o.created_at)`). A frase "voltou
  a registrar os eventos que faltavam" sugere que chegaram todos. Numa queda mais longa que o prazo de reenvio do
  Resend, uns voltam e outros não, e o 🟢 esconde os que não voltaram. No histórico não houve caso parcial: 24/07 voltou
  tudo e 14/08 nada.
- **Retenção depois do conserto.** Com retenção em 1, a chave pode ficar aberta até 24 h **depois** de o webhook
  voltar, enquanto um evento perdido continua na janela. O runbook não avisa. Quem olha o canal pode achar que o
  conserto não funcionou.

Correção:

1. No runbook, ao lado do ⚪, pôr uma consulta de leitura que conta por tipo os eventos do `email_events` da janela
   aberta sem par no `outbound_events`, sem endereço. A instrução que acompanha: "se houver `email.bounced` ou
   `email.complained`, reenviar pelo painel do Resend antes que o lead receba o próximo toque".
2. Explicar a retenção pós-conserto.
3. Na próxima mudança de corpo do motivo: escrever "N de M chegaram" no 🟢, ou dar 🟢 só quando chegaram todos e ⚪
   com "N de M não chegaram" no caso contrário.

Consulta sugerida para o runbook (grupo por tipo, sem endereço):

```sql
-- eventos do email_events das últimas 24 h, com mais de 30 min, sem o par do nosso webhook, por tipo
select e.event_type, count(*) as sem_par, min(e.created_at) as mais_antigo
  from (values ('email.sent'), ('email.delivered'), ('email.opened'), ('email.clicked'), ('email.bounced'),
               ('email.complained'), ('email.delivery_delayed'), ('email.received'), ('email.suppressed')) t(tipo)
  cross join lateral (select * from email_events e where e.event_type = t.tipo
                         and e.created_at >= now() - interval '24 hours' and e.created_at < now() - interval '30 minutes') e
 where not exists (select 1 from outbound_events o where o.dedupe_key = e.dedupe_key)
 group by 1 order by 2 desc;
```

**ME3 — A falha mais danosa do nosso webhook continua sem vigia, e o texto do aviso afirma consequências que nem sempre
valem.** A ficha registra isso em *Fora do escopo*. Trago aqui porque é a pergunta 1 e porque o fechamento custa pouco.

- **Grava o `outbound_events` e falha no resto.** Nas linhas 124–176 do `resend-webhook`, o `select` do
  `email_outbox`, o `update`, o `insert` em `ob_activities` e os `rpc` `ob_stop_on_bounce`/`ob_stop_on_complaint` não
  conferem `error`, e a resposta é 200. Um timeout no `select` vira `not_found`. Nesses casos o par existe, a chave fica
  calada e o Resend não reenvia. É exatamente o caso em que "quem der bounce definitivo continua recebendo".
- **O contrário.** Se só o ingest falhar, a chave abre e diz "o motor não fica sabendo de entrega, abertura, clique,
  bounce nem reclamação", mas o `email_outbox` continua sendo atualizado (o passo do feed é blindado).
- **Medi o custo de vigiar.** Em 30 dias, dos 23.052 `delivered` nossos, **0** ficaram sem `email_outbox.delivered_at`.
  Dos 697 `bounced`, **0** ficaram sem `bounced_at`. Um lado (C), "evento nosso de `delivered`/`bounced`/`complained`
  há mais de 30 min sem o reflexo no `email_outbox`", teria ruído zero hoje.

Correção: (a) agora, no texto do aviso, passar a frase das consequências para o condicional ("pode deixar de saber…").
Hoje ela está na linha 253 do arquivo, então vai na próxima mudança de corpo, e no runbook já. (b) Levar o lado (C) à
Karime como tarefa nova. A edge fica intocada: o (C) é leitura no banco.

### 🟢 Problemas Minor

**MI1 — Os dois vigias podem abrir juntos com diagnósticos opostos. O runbook não fala desse caso nem do "externo já
parado".**

- **Abertura dupla.** A 8.0b e a 10 só funcionam enquanto a chave de pareamento for a mesma nos dois canos. Se o
  formato do `dedupe_key` mudar de um lado, as duas chaves 🟡 abrem ao mesmo tempo: "o sistema externo parou" e "o
  nosso webhook parou", com os dois canos vivos. Isso acontece se o alimentador externo começar a gravar outro formato ou
  `null` (a coluna é nullable), se o nosso webhook trocar o `resend:${svixId}`, ou se o endpoint dele no Resend assinar
  um tipo `email.*` que o nosso não assina. Hoje está tudo igual (0/233.853, 0 nulos, mesmos 8 tipos).
- **Externo parado antes.** Com a 8.0b aberta, o (A) fica sem dados e a cobertura do nosso cano passa a depender só do
  (B). O (B) fica cego de madrugada e no fim de semana: até **62 h 13 min** medidos, de sexta 21:50 a segunda 12:03. Nos
  testes da 8.0b, o externo ficou parado cerca de 29 h em 5 semanas (08/10 26 h, 16/10 2,75 h, 29/10 0,5 h). Além
  disso, se o nosso cano morrer **depois** do externo, a 8.0b fecha ⚪ quando os eventos nossos saírem da janela, com o
  externo ainda parado.
- **Texto atual.** A linha 3 do aviso ("O aviso de que o sistema externo parou também fica mudo") e o runbook ("Com os
  dois canos mortos, só B") estão certos, mas incompletos. O runbook só cita a média de fim de semana do (B) (33,2 h). O
  máximo de 62,8 h só aparece na ficha.

Correção (runbook): um parágrafo "os dois vigias juntos" com três itens:

1. as duas abertas ao mesmo tempo = conferir primeiro a chave dos dois lados (`select dedupe_key … limit 5` dos dois,
   sem endereço);
2. a 8.0b aberta = a 10 vale só nos horários de envio do motor, até ~63 h no fim de semana;
3. a 8.0b fechando ⚪ com a 10 aberta não quer dizer que o externo voltou.

**MI2 — Pequenas divergências nos docs.**

- Runbook, *Rollback*: diz "testado 2× … às 17:05"; o `query_logs` dá **17:07:57–58**, e a ficha está certa.
- Runbook e ficha, *Custo*: "a chave 14–25 ms" é a 2ª chamada. A 1ª de cada conexão leva ~0,7 s (`explain analyze`:
  720 ms com 10.621 buffers em cache, contra 24 ms na repetição; é a compilação do plpgsql e o plano). Não pesa, mas
  "14–25 ms" não é o caso do cron.
- "Longe dos 8 s do `authenticator`" (runbook da 8.0b, repetido no raciocínio desta): desde 05/11
  (`ob_engine_alert_reconcile_statement_timeout`), `ob_alert_reconcile_email` e `ob_alert_reconcile_engine_v2` têm
  `statement_timeout=30s`. Esse é o teto real por RPC. O `lock_timeout` de 8 s do `authenticator` continua valendo, e
  ele é o que pega numa suíte rodando junto (OB4).
- `CLAUDE.md`: "it opens only on 24/07 (our feed up to 8 h 27 min late)". Em 24/07 quem gravava o `outbound_events` era o
  worker do n8n, não o `resend-webhook`. A ficha e o runbook ressalvam isso; o `CLAUDE.md`, não. Basta "(the
  `outbound_events` feed, then still n8n, up to 8 h 27 min late)".
- Runbook: o máximo do (B) no fim de semana (62,8 h) não aparece (MI1).

**MI3 — A simulação do "tempo até avisar" (1.416 instantes) não está em arquivo.** A ficha e o runbook citam médias e
máximos dela (2,4 h / 23,8 h; B 12,9 h / 62,8 h), mas não há script no repo. Conferi os extremos por conta própria. O (A)
leva no máximo 23 h 44 min até 3 eventos, mais a rodada do cron. O (B) leva no máximo 62 h 13 min até 3 envios, mais
30 min e a rodada. Os dois batem com 23,8 h e 62,8 h. As médias não conferi. Correção: salvar o SQL da simulação junto da
reprodução, ou marcar os números como "medição avulsa, sem arquivo".

### 🔵 Observações

**OB1 — O desvio de protocolo da publicação (16:31:13, dentro do ":30 ± 2") não teve efeito.** O envelope da rodada
das 16:30 tem estas marcas:

| Momento | O quê | Fonte |
|---|---|---|
| 16:30:00.16 → .26 | job 38 (só enfileira) | `cron.job_run_details` |
| 16:30:00.27 → .46 | job 127 | `cron.job_run_details` |
| 16:30:01.6 | início do RPC do engine (18.328 ms) | `edge_logs` |
| 16:30:19.98 | início do RPC email (3.806 ms) | `edge_logs` |
| 16:30:23.80 | `oneshot_claim` (80 ms) | `edge_logs` |
| 16:30:23.90 | fim da edge (23.584 ms) | `function_edge_logs` |

Resposta gravada: 200, email `ok:true`, 0 transições (`net._http_response`).

A migração entrou **49 s** depois de a edge terminar, sem nenhuma chamada em voo. A rodada das 16:45 foi normal: email
`ok:true`, RPC de 1.903 ms. Fica registrado como desvio de protocolo, sem consequência. A reprodução das 16:34, os
mutantes da 10b às 16:40 e 16:50 e todas as suítes do dia caíram fora de :00/:15/:30/:45.

**OB2 — O custo cabe com folga.**

- `rpc/ob_alert_reconcile_email` (`edge_logs.response.origin_time`): nas 24 h antes de publicar, p50 **2,15 s** e
  máx. **4,5 s** (87 rodadas). Depois, p50 **1,9 s** e máx. **2,7 s** (8 rodadas). O teto é 30 s.
- A quente: a chave leva 24 ms, a fonte 2,07 s na 1ª chamada da sessão (2.030 leituras de disco) e o motivo 272 ms.
- A edge inteira leva 8,3–21,8 s. O motor responde por ~18 s disso; a fonte email, por 2–4 s.
- O índice em `outbound_events (provider_message_id)` fica como proposta e **não deve ser aplicado** agora.

**OB3 — O (B) não abre hoje por motivo legítimo.** Não há envio de teste interno, warm-up ou `ops-alert` no
`email_outbox`. A única linha sem evento é a fixture `example.invalid` de 15/09, que ficou **gravada** em produção
(quem gravou não foi esta tarefa) e está fora da janela. O risco do desvio 5 (motor mandando com tag `warmup`) seria, na
verdade, um aviso parcialmente verdadeiro: o `outbound_events` deixaria de receber os eventos daquele e-mail.

**OB4 — A C02 da suíte 03 e a interação das suítes com o cron.**

- A C02 exclui a chave pelo nome exato (`not in ('email_higiene_parada', 'resend_webhook_parado')`), não por prefixo.
  Ela continua prendendo "nenhuma chave de campanha" na família de bounce, e a chave nova tem a suíte dela. Não esconde
  regressão.
- O cron 38 não enxerga as fixtures de nenhuma suíte: elas vivem numa transação que termina em `raise` (MVCC). O
  contato real é a trava. O `ob_alert_reconcile_v2_aplicar('email', …)` das suítes 10, 02 e 03 trava a linha `email` de
  `ob_alert_fonte_rodada`, e o `ob_alert_reconcile_v2` pega a trava consultiva da fonte. Uma suíte rodando às :00, :15,
  :30 ou :45 faria o RPC do cron esperar até o `lock_timeout` de 8 s e falhar naquela rodada.
- O cabeçalho da suíte 10 já manda rodar fora desses minutos, e todas as rodadas de 11/11 respeitaram isso
  (17:05, 17:23, 17:25, 17:34, 17:51, 17:55, 18:06, 18:22).

**OB5 — 24/07 e a validade da regra para o webhook atual (pergunta 1).** O 24/07 prova a lógica **de tabela**: um evento
do `email_events` sem par no `outbound_events` por mais de 30 min. Essa lógica não depende de quem grava a tabela, e a
chave lê exatamente a tabela que os leitores de hoje leem. O 24/07 não prova o modo de falha do `resend-webhook` atual.
A prova desse modo vem de três fontes:

- das perdas reais de 14/08 e 21/09, que são justamente o modo do ME1;
- da simulação de morte total;
- da suíte.

Não houve queda total real do `resend-webhook` para validar ao vivo. A ficha e o runbook dizem isso com a ressalva
certa.

**OB6 — LGPD ok.** O título é fixo. O detalhe tem só contagens, horários UTC e o nome das tabelas e da edge. O motivo
tem só o horário. O `raise warning` do motivo leva só a chave. A mensagem final da reprodução tem contagens, datas e md5.
Nenhuma saída gravada contém endereço.

**OB7 — Fora do escopo, para o registro.** No `resend-webhook` (linhas 84–91), o teste
`Array.isArray(tags) && tags.some(t => t?.value === "warmup")` nunca é verdadeiro, porque o Resend manda `tags` como
**objeto** (3.261/3.261). Quem isola o warm-up de fato é o `ilike` do ingest e o `warmup_log`. Como o (A) usa o mesmo
`ilike`, a paridade da chave não é afetada.

## ✅ Destaques Positivos

- **Os dois lados se complementam e foram medidos antes de escolher.** O (A) pega a falha parcial a qualquer hora com o
  externo vivo. O (B) pega os dois canos mortos. A tabela "pega 24/07 / pega os dois mortos" e a escolha de N = 3 têm
  dado por trás.
- **O 🟢 falso foi achado pela própria reprodução e corrigido no mesmo dia (10b)**, com asserção nova (45) e mutante
  (M25) que cai nela. É o tipo de prova que os reviews anteriores pediam.
- **Os limites estão num lugar só**: `ob_resend_webhook_parado_limites()`, `immutable`, com `search_path=''`. A
  asserção 42 recusa números fixos no texto, e o M20 escapou só na 1ª rodada.
- **Âncora-aborta com prova reversa e conferência de 18 corpos na migração.** O rollback é repetível e foi testado duas
  vezes, troca o `DROP` por renomear e deixa a 10 reaplicável.
- **A reprodução foi conferida com a função publicada** em 56 pontos, sem nenhuma diferença. O "Request timed out" do
  MCP foi resolvido pelo `query_logs` e pelos pedaços de ~1 mês, sem perder a prova.
- **O texto do aviso é para leiga e diferencia os casos**: (A), (B), os dois, e a hipótese do Resend só quando nenhum
  cano recebeu e o (A) é zero.

## Conformidade com Padrões

| Padrão | Status |
|--------|--------|
| Padrões do repo (âncora-aborta, espelho = `statements[1]`, só leitura em produção, pt-BR, limites em `*_limites()`) | ✅ |
| Postgres (`search_path` fixo, grants mínimos, volatilidade, sem índice/gatilho novo, sem `DROP`) | ✅ |
| Regra de negócio (pega 24/07, ruído = perda real, dois canos mortos) | ✅ |
| Texto acionável (o que fazer, quando fecha) | ⚠️ ME1, ME2, ME3 |
| Cobertura das falhas do nosso cano | ⚠️ ME3 (registrado como fora do escopo) |
| LGPD | ✅ |
| Testes (suíte 45/45 do arquivo, mutantes 24/24 + 25, suítes antigas totais, reprodução conferida) | ✅ (MI3: a simulação sem arquivo) |
| Protocolo de publicação | ⚠️ desvio registrado, sem efeito (OB1) |
| Docs e skill | ✅ números batem (3, 30 min, 24 h; 03/06 → 11/11; 24/07 e 14/08); ⚠️ MI1, MI2 |

## Decisões da Karime (separadas do que o executor corrige sozinho)

- **K10.1 — O `resend-webhook` passar a conferir o `error` dos `rpc`/`update` (ME1, ME3).** Hoje um erro do banco some
  em silêncio e a edge responde 200. Há três opções:
  - (a) só registrar com `console.error`: barato, e a chave e o (C) leem o efeito;
  - (b) responder 500 para o Resend reenviar: repete o `ob_activities`, que não tem dedupe;
  - (c) deixar como está.

  Recomendo **(a)**. Mexe na edge, por isso é dela.
- **K10.2 — Lado (C): evento nosso sem reflexo no `email_outbox` (ME3).** É leitura no banco, com ruído zero medido em
  30 dias, e cobre o caso "bounce definitivo continua recebendo". Recomendo como tarefa nova da observação.
- **K10.3 — 🟢 só com todos de volta, ou "N de M" (ME2).** É mudança de corpo do motivo e pode ir junto da K10.2.

## O que o executor corrige sozinho

- **ME1:** a linha 4 do aviso e o 🟢 entram na próxima mudança de corpo. Agora: o runbook separa "200 sem gravar"
  (reenviar pelo painel) de "erro na edge" (o Resend reenvia).
- **ME2:** a consulta por tipo, a instrução do ⚪ e a retenção pós-conserto no runbook.
- **ME3:** no runbook, a frase das consequências no condicional, e a K10.2 registrada na ficha.
- **MI1:** o parágrafo "os dois vigias juntos" no runbook.
- **MI2:** o horário do rollback (17:07), a 1ª chamada (~0,7 s), o teto de 30 s, a ressalva do n8n no `CLAUDE.md` e o
  máximo de 62,8 h no runbook.
- **MI3:** salvar o SQL da simulação, ou marcá-la como avulsa.

## Recomendações

1. **Antes de a chave abrir pela primeira vez de verdade:** o ME1 e o ME2 no runbook. Sem isso, o primeiro aviso real
   manda esperar um reenvio que não vem e fecha ⚪ sem ninguém reenviar os bounces perdidos.
2. Levar a K10.1 e a K10.2 à Karime junto da observação até 20/11.
3. MI1 e MI2 nos docs.
4. MI3, quando houver tempo.

## Veredito

**APROVADO COM OBSERVAÇÕES (aprovar com ajustes).** A chave está no ar e certa nas bordas. Medi o ruído pelos três
caminhos e ele é zero: (A) 1 evento sem par desde 01/10, que o filtro descarta; (B) 0 envios em 60 dias, fora a fixture;
🟢 0 falsos em 149 aberturas simuladas. O custo cabe com folga (RPC email ≤ 2,7 s, teto de 30 s). A publicação fora do
protocolo não se sobrepôs à rodada. Não precisa sair do ar.

Os ajustes exigidos são de texto e runbook. O ME1 e o ME2 vêm antes do primeiro aviso real: hoje o aviso promete um
reenvio automático que o modo de falha real do nosso cano não produz. O ME3 e as K10.1–K10.3 são decisões da Karime.

**Não verifiquei:**

- as médias da simulação de 1.416 instantes, porque ela não está em arquivo (só os extremos, MI3);
- os 24/24 mutantes da 10 rodada a rodada (li a tabela da ficha e o M25 da 10b no `query_logs`);
- o painel do Resend: quais tipos cada endpoint assina e o prazo de reenvio. A paridade dos tipos eu medi pelos dados.
